#!/usr/bin/env bash
# Set up and tear down Docker Sandboxes (sbx) for Claude Code or omp on a repo,
# a git worktree or a private clone. Non-interactive: it prepares and checks
# the sandbox; the human attaches with the printed `sbx run --name` line.
#
#   sandbox.sh preflight [--agent claude|omp]
#   sandbox.sh harness [--agent claude|omp] [--out <dir>] [--yes]
#   sandbox.sh create [--agent claude|omp] [--omp-version <x.y.z>]
#                     [--branch <type>/<name>] [--base <branch>] [--path <dir>]
#                     (no --branch/--path from the main checkout: worktree
#                      ../<repo>-sbx on branch sbx/idle, reused if it exists)
#                     [--kit <dir>] [--clone] [--recreate]
#                     [--stack [--docker-size 40g] [--memory 12g]]
#                     [--no-git-auth] [--host-key '<alg> <base64>'] [--no-harness]
#   sandbox.sh check  <sandbox-name>
#   sandbox.sh done   <sandbox-name> [--force]
#   sandbox.sh ask    <sandbox-name> [--new] [--read-only] [--cloud] [--json]
#                     [--max-turns N (claude)] [--max-cost USD (omp)]
#                     [--timeout 60m] [prompt | stdin]
#
# --agent defaults to claude; the sandbox name starts with the agent
# (claude-<dir>, omp-<dir>). check and ask read the agent of an existing
# sandbox from `sbx ls`. Output lines start with OK, WARN, FAIL, INFO or
# ATTACH. Exit codes:
# 0 ok, 1 usage/error, 2 preflight failed, 3 no kit found,
# 4 git auth prerequisite missing (fix printed; or pass --no-git-auth),
# 5 harness selection needs review (edit harness.selection.json, then --yes),
# 6 another sandbox already mounts the worktree (create only),
# 7 sandbox busy: a session already runs there, or another ask (ask only),
# 8 omp has no credential binding in sbx (create only; fix printed).
set -uo pipefail

# Docker's contributed kits that pin a git host's SSH key in the sandbox; the
# host's ssh-agent is forwarded by sbx (ssh.agentForwardingEnabled).
# Pinned: the repo's default branch holds schemaVersion 3 kits, which must not be
# composed with our v2 kits (sbx create accepts the mix, sbx kit add refuses it).
# https://github.com/docker/sbx-kits-contrib/issues/550
KITS_REPO="git+https://github.com/docker/sbx-kits-contrib.git"
KITS_REF="c279c9da843e51b135a5be3750ffcdf8078485b4"
KITS_SOURCE="github.com/docker/sbx-kits-contrib.git"   # must match a kit.allowedSources prefix
KITS_PREFIX="github.com/docker/"

# Personal kit with the host's harness (sandbox.sh harness): one per agent,
# chosen by set_agent below.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR=$(dirname "$SCRIPT_DIR")
# Agent kit for --agent omp (Claude Code is a built-in sbx agent), and the
# images it runs on: --stack needs the one with a Docker engine.
OMP_KIT="$SKILL_DIR/kits/omp"
OMP_IMAGE=docker.io/sbx/shell-image:latest
OMP_IMAGE_STACK=docker.io/sbx/shell-docker-image:latest

ok()   { echo "OK    $*"; }
warn() { echo "WARN  $*"; }
fail() { echo "FAIL  $*"; }
info() { echo "INFO  $*"; }
die()  { fail "$*"; exit 1; }

# set_agent claude|omp: which agent's harness kit, config directory and wording
# the commands below use. AGENT_CFG is expanded by a shell inside the sandbox.
set_agent() {
  case $1 in
    claude)
      AGENT=claude AGENT_LABEL="Claude Code" AGENT_BIN=claude AGENT_SUFFIX="" AGENT_HOME="~/.claude"
      AGENT_CFG='${CLAUDE_CONFIG_DIR:-$HOME/.claude}'
      HARNESS_KIT=${SBX_HARNESS_KIT:-${XDG_CONFIG_HOME:-$HOME/.config}/sbx-kits/claude-harness}
      HARNESS_PY="$SCRIPT_DIR/harness.py" ;;
    omp)
      AGENT=omp AGENT_LABEL="omp" AGENT_BIN=omp AGENT_SUFFIX=" --agent omp" AGENT_HOME="~/.omp"
      AGENT_CFG='${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}'
      HARNESS_KIT=${SBX_OMP_HARNESS_KIT:-${XDG_CONFIG_HOME:-$HOME/.config}/sbx-kits/omp-harness}
      HARNESS_PY="$SCRIPT_DIR/harness_omp.py" ;;
    *) die "unknown agent '$1': claude or omp" ;;
  esac
}
set_agent claude

# sandbox_agent <name>: the AGENT column of `sbx ls` (claude, omp, ...).
sandbox_agent() {
  sbx ls --json 2>/dev/null | python3 -c 'import json,sys
n=sys.argv[1]
try: d=json.load(sys.stdin)
except Exception: sys.exit(0)
for b in d.get("sandboxes") or []:
    if b.get("name")==n: print(b.get("agent",""))' "$1"
}
# use_agent_of <sandbox>: switch to the agent that existing sandbox runs.
use_agent_of() {
  local a; a=$(sandbox_agent "$1")
  case $a in
    claude|omp) set_agent "$a" ;;
    "") ;;
    *) die "sandbox $1 runs agent '$a'; this script handles claude and omp" ;;
  esac
}

# omp_host_version: the host's omp version as x.y.z; fails without omp.
omp_host_version() {
  local v; v=$(omp --version 2>/dev/null | head -1)
  v=${v#omp/}; v=${v//[[:space:]]/}
  [[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && printf '%s\n' "$v"
}

# omp_cred_check [fail]: the host half of omp's Anthropic login. A kit that is
# not built in only gets the stored credential through a binding in sbx's
# credentials.yaml, fixed at creation. Sets OMP_CRED_KIND (oauth|apikey|none);
# returns 1 without a binding (printed as WARN, or FAIL with "fail"). Never
# writes the binding.
OMP_CRED_KIND=none
omp_cred_check() {
  local say=warn row f="${XDG_CONFIG_HOME:-$HOME/.config}/sbx/credentials.yaml" rc=0
  [ "${1:-}" = fail ] && say=fail
  row=$(sbx secret ls --service anthropic 2>/dev/null | awk 'NR>1 && /anthropic/')
  if [ -z "$row" ]; then
    OMP_CRED_KIND=none
    warn "no anthropic credential stored on the host, so omp inside has no login. API key: sbx secret set anthropic. Subscription: sign in once from a claude sandbox (sbx run claude)"
  elif [[ $row == *oauth* ]]; then
    OMP_CRED_KIND=oauth
    ok "anthropic login on the host: subscription (oauth); only sentinels enter the sandbox"
  else
    OMP_CRED_KIND=apikey
    ok "anthropic credential on the host: API key; the sandbox proxy swaps it in"
  fi
  if awk '/^bindings:/{b=1; next} /^[^ #]/{b=0} b && /^  anthropic:/{f=1} END{exit !f}' "$f" 2>/dev/null; then
    ok "credential binding for anthropic in $f"
  else
    $say "no credential binding for anthropic in $f: sbx withholds the credential from a kit that is not built in ('Note: no binding authorizes anthropic'), so omp inside cannot reach the model, and bindings are fixed at creation. Approve it when sbx asks (an interactive sbx create of the omp kit walks through it), or add this yourself (subscription login; this script never writes it):"
    info "  bindings:"
    info "    anthropic:"
    info "      oauth:"
    info "        domains: [api.anthropic.com, platform.claude.com]"
    rc=1
  fi
  return $rc
}

# omp_preflight: prerequisites of --agent omp; returns 1 when local kits are off.
omp_preflight() {
  local v; v=$(omp_host_version)
  if [ -n "$v" ]; then ok "host omp $v (the sandbox gets this version; --omp-version overrides)"
  else warn "no omp on the host: create needs --omp-version <x.y.z>, and the harness cannot read your omp config"; fi
  [ -f "$OMP_KIT/spec.yaml" ] && ok "agent kit $OMP_KIT" || { fail "agent kit missing: $OMP_KIT"; return 1; }
  omp_cred_check || true
  local_kits_allowed
}

# omp_kit_prepare <version|""> <stack 0|1>: fills OMP_KARGS (kit arguments of
# the agent kit) and checks the login prerequisites; exits when one is missing.
OMP_KARGS=()
omp_kit_prepare() {
  local ver=$1 stack=$2 image=$OMP_IMAGE
  [ -f "$OMP_KIT/spec.yaml" ] || die "agent kit missing: $OMP_KIT"
  if [ -z "$ver" ]; then
    ver=$(omp_host_version) || die "no omp on the host to take the version from; pass --omp-version <x.y.z>"
  fi
  [[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "omp version '$ver' is not x.y.z"
  OMP_KARGS=(--kit-arg "omp.version=$ver")
  if [ "$stack" -eq 1 ]; then image=$OMP_IMAGE_STACK; OMP_KARGS+=(--kit-arg "omp.image=$image"); fi
  sbx kit validate "$OMP_KIT" "${OMP_KARGS[@]}" >/dev/null 2>&1 \
    && ok "agent kit $OMP_KIT: omp $ver on $image" \
    || die "agent kit invalid: sbx kit validate $OMP_KIT ${OMP_KARGS[*]}"
  local_kits_allowed || exit 1
  omp_cred_check fail || exit 8
}

sbx_exists() { sbx ls -q 2>/dev/null | grep -qx "$1"; }
sbx_workspace() {  # first (primary) workspace of a sandbox
  sbx ls --json 2>/dev/null | python3 -c 'import json,sys
n=sys.argv[1]
for b in json.load(sys.stdin).get("sandboxes",[]):
    if b["name"]==n and b.get("workspaces"): print(b["workspaces"][0])' "$1"
}

# sbx_mounts: "<sandbox>\t<workspace>" per workspace of every sandbox; nothing
# when sbx ls fails or its JSON does not parse.
sbx_mounts() {
  sbx ls --json 2>/dev/null | python3 -c 'import json,sys
try: d=json.load(sys.stdin)
except Exception: sys.exit(0)
for b in d.get("sandboxes") or []:
    for w in b.get("workspaces") or []: print(b.get("name",""), w, sep="\t")' 2>/dev/null
}

abspath() { (cd "$1" 2>/dev/null && pwd -P) || printf '%s\n' "${1%/}"; }

# mounts_check <sandbox> <workspace> [create]: one sandbox per worktree, checked
# against all sandboxes, not just the named one. Warns when another sandbox
# mounts the same worktree (create refuses: FAIL, return 1) and when any sandbox
# mounts this repo's main checkout directly instead of a worktree. A workspace
# equal to the repo's .git is the shared second mount of every linked worktree,
# no conflict; clone-mode sandboxes (remote sandbox-<name>) work on a private
# copy and are skipped. Prints an OK only in check mode.
mounts_check() {
  local self=$1 mode=${3:-check} ws root n w hit=0 k v
  ws=$(abspath "$2")
  root=$(cd "$ws" 2>/dev/null && main_root) || return 0
  root=$(abspath "$root")
  local -A checkout=(["$root"]=1)
  while read -r k v; do
    [ "$k" = worktree ] && checkout[$(abspath "$v")]=1
  done < <(git -C "$root" worktree list --porcelain 2>/dev/null)
  while IFS=$'\t' read -r n w; do
    [ -n "$n" ] && [ -n "$w" ] || continue
    w=$(abspath "$w")
    [ "$w" = "$root/.git" ] && continue
    [ -n "${checkout[$w]:-}" ] || continue
    git -C "$root" remote get-url "sandbox-$n" >/dev/null 2>&1 && continue
    local fix="Make sure its work is committed and pushed, then: sbx rm $n"
    if [ "$n" != "$self" ] && [ "$w" = "$ws" ]; then
      hit=1
      if [ "$mode" = create ]; then
        fail "sandbox $n already mounts $w: two agents in one worktree overwrite each other's files. $fix; or attach to it: sbx run --name $n"
        return 1
      fi
      warn "sandbox $n also mounts $w: two agents in one worktree overwrite each other's files. $fix"
    fi
    if [ "$w" = "$root" ]; then
      hit=1
      warn "sandbox $n mounts the main checkout $w directly, not a worktree: its branch switches and commits change the host's checkout. $fix (work in a worktree: /sbx <type>/<name>)"
    fi
  done < <(sbx_mounts)
  [ $hit -eq 0 ] && [ "$mode" = check ] && ok "workspace: no other sandbox mounts $ws, none mounts the main checkout"
  return 0
}

main_root() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || return 1
  dirname "$common"
}

find_kit() {
  local root=$1 kits
  mapfile -t kits < <(find "$root/.sbx" -mindepth 2 -maxdepth 2 -name spec.yaml 2>/dev/null | sort)
  [ "${#kits[@]}" -eq 1 ] && dirname "${kits[0]}" && return 0
  [ "${#kits[@]}" -gt 1 ] && { fail "several kits under $root/.sbx; pass --kit"; return 1; }
  return 1
}

kit_env() {  # prints KEY=VALUE for environment.variables of a v2 kit
  awk '
    /^environment:/ {env=1; next}
    env && /^[^ #]/ {env=0}
    env && /^  variables:/ {vars=1; next}
    env && vars && /^  [^ ]/ {vars=0}
    env && vars && /^    [A-Za-z_][A-Za-z0-9_]*:/ {
      line=$0; sub(/^    /,"",line); key=line; sub(/:.*/,"",key)
      val=line; sub(/^[^:]*:[ ]*/,"",val); sub(/[ ]+#.*$/,"",val); gsub(/^"|"$/,"",val)
      print key "=" val
    }' "$1/spec.yaml"
}

default_base() {
  if git show-ref -q --verify refs/heads/develop || git show-ref -q --verify refs/remotes/origin/develop; then
    echo develop
  else
    git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || git branch --show-current
  fi
}

# remote_info <dir>: "<proto> <host> <port> <remote> <path>" for the push URL of
# origin (or the first remote). proto is ssh, https or other; port may be "-".
remote_info() {
  local r url proto=other host=- port=- path=-
  if git -C "$1" remote 2>/dev/null | grep -qx origin; then r=origin
  else r=$(git -C "$1" remote 2>/dev/null | head -1); fi
  [ -n "$r" ] || return 1
  url=$(git -C "$1" remote get-url --push "$r" 2>/dev/null) || return 1
  if [[ $url =~ ^(ssh|git\+ssh|ssh\+git)://([^@/]+@)?([^:/]+)(:([0-9]+))?/(.*)$ ]]; then
    proto=ssh; host=${BASH_REMATCH[3]}; port=${BASH_REMATCH[5]:--}; path=${BASH_REMATCH[6]}
  elif [[ $url =~ ^https?://([^@/]+@)?([^:/]+)(:[0-9]+)?/(.*)$ ]]; then
    proto=https; host=${BASH_REMATCH[2]}; path=${BASH_REMATCH[4]}
  elif [[ $url != *://* && $url =~ ^([^@/:]+@)?([^/:]+):(.+)$ ]]; then
    proto=ssh; host=${BASH_REMATCH[2]}; path=${BASH_REMATCH[3]}
  fi
  host=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')
  echo "$proto $host $port $r ${path:--}"
}

# git_auth_prepare <dir> <host-key>: checks what `git push` from the sandbox
# needs and fills GIT_KIT with --kit/--kit-arg for sbx create. Exits 4 when a
# prerequisite blocks creation.
GIT_KIT=()
git_auth_prepare() {
  local ws=$1 given=$2 ri proto host port r path
  GIT_KIT=()
  ri=$(remote_info "$ws") || { info "no git remote: no git auth set up"; return 0; }
  read -r proto host port r path <<<"$ri"
  case $proto in
    https)
      if [ "$host" = github.com ]; then
        if [ -n "$(sbx secret ls --service github -q 2>/dev/null)" ]; then ok "git over HTTPS to github.com: github secret is set (the proxy injects it)"
        else warn "git over HTTPS to github.com needs the github secret on the host: sbx secret set github --command 'gh auth token' (or: sbx secret set github)"; fi
      else
        warn "remote $r is HTTPS to $host: git over HTTPS cannot authenticate through the sandbox proxy (git sends Basic auth, the proxy injects only placeholders). Switch to SSH, then create again with --recreate: git remote set-url $r git@$host:${path}"
      fi
      return 0 ;;
    ssh) ;;
    *) info "remote $r is neither SSH nor HTTPS: no git auth set up"; return 0 ;;
  esac

  local real cport
  real=$(ssh -G "$host" 2>/dev/null | awk '$1=="hostname"{print $2; exit}')
  cport=$(ssh -G "$host" 2>/dev/null | awk '$1=="port"{print $2; exit}')
  [ "$port" = - ] && port=${cport:-22}
  if [ -n "$real" ] && [ "$real" != "$host" ]; then
    warn "remote $r uses the SSH alias '$host' (-> $real) from your ~/.ssh/config, which the sandbox does not have; use the real host (git remote set-url $r git@$real:${path}) and --recreate, or push from the host"
    return 0
  fi
  if [ "$port" != 22 ]; then
    warn "remote $r uses SSH port $port; the host-key kits pin port 22 only, so push from the host or see agent-sandbox.md (Git hosts)"
    return 0
  fi

  # Kit source must be allowed, or sbx create refuses the kit.
  local allowed
  allowed=$(sbx settings get --json kit.allowedSources 2>/dev/null | python3 -c 'import json,sys
src, add = sys.argv[1], sys.argv[2]
v = json.load(sys.stdin).get("value") or []
if any(e == "*" or src.startswith(e) for e in v): print("yes")
else: print(json.dumps(v + [add], separators=(",", ":")))' "$KITS_SOURCE" "$KITS_PREFIX" 2>/dev/null)
  case $allowed in
    yes) ok "kit source $KITS_PREFIX allowed (kit.allowedSources)" ;;
    "") warn "could not read kit.allowedSources; if sbx refuses the kit, allow $KITS_PREFIX" ;;
    *) fail "kit source $KITS_PREFIX not allowed. Run on the host: sbx settings set kit.allowedSources '$allowed'   (or pass --no-git-auth)"; exit 4 ;;
  esac

  if [ "$(sbx settings get ssh.agentForwardingEnabled 2>/dev/null)" = false ]; then
    warn "ssh-agent forwarding is off: sbx settings set ssh.agentForwardingEnabled true && sbx daemon restart"
  fi
  local rc=0; ssh-add -l >/dev/null 2>&1 || rc=$?
  case $rc in
    0) ok "ssh-agent holds $(ssh-add -l 2>/dev/null | wc -l | tr -d ' ') key(s); it is forwarded when you attach" ;;
    1) warn "ssh-agent holds no key: ssh-add ~/.ssh/<key> before attaching (inside: Permission denied (publickey))" ;;
    *) warn "no ssh-agent reachable (SSH_AUTH_SOCK): start one and ssh-add your key in the terminal you attach from" ;;
  esac

  if [ "$host" = github.com ]; then
    # The kit fetches GitHub's published keys from api.github.com/meta.
    GIT_KIT=(--kit "$KITS_REPO#ref=$KITS_REF&dir=github-ssh")
    ok "git over SSH to github.com: github-ssh kit (pins GitHub's published host keys)"
    return 0
  fi

  local known scanned key fp src pick
  # shellcheck disable=SC2016  # awk program, not shell
  pick='!/^#/ && NF>=3 {k[$2]=$2" "$3} END{if("ssh-ed25519" in k) print k["ssh-ed25519"]; else for(t in k){print k[t]; exit}}'
  known=$(ssh-keygen -F "$host" 2>/dev/null | awk "$pick")
  scanned=$(ssh-keyscan -T 5 -t ed25519 "$host" 2>/dev/null | awk "$pick")
  if [ -n "$given" ]; then key=$given; src="--host-key"
  elif [ -n "$known" ]; then key=$known; src="your known_hosts"
  elif [ -n "$scanned" ]; then key=$scanned; src="ssh-keyscan"
  else fail "could not get the SSH host key of $host; pass --host-key 'ssh-ed25519 AAAA...' (from the server's /etc/ssh/ssh_host_ed25519_key.pub) or --no-git-auth"; exit 4; fi
  if [ -n "$scanned" ] && [ "${scanned%% *}" = "${key%% *}" ] && [ "$scanned" != "$key" ]; then
    fail "host key of $host from $src differs from what the server answers now (rotated key or man-in-the-middle). Verify out of band, then pass --host-key"; exit 4
  fi
  [[ $key =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))\ [A-Za-z0-9+/]+=*$ ]] \
    || { fail "host key '$key' is not '<alg> <base64>'"; exit 4; }
  fp=$(printf '%s %s\n' "$host" "$key" | ssh-keygen -lf - 2>/dev/null | awk '{print $2}')
  if [ "$src" = ssh-keyscan ]; then
    warn "host key of $host from ssh-keyscan (trust on first use): ${key%% *} $fp. Compare with the server's: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub"
  else
    ok "host key of $host from $src: ${key%% *} $fp"
  fi
  GIT_KIT=(--kit "$KITS_REPO#ref=$KITS_REF&dir=gitlab-ssh" --kit-arg "host=$host" --kit-arg "hostKey=$key")
  ok "git over SSH to $host: gitlab-ssh kit (pins this host key; your ssh-agent signs)"
}

# git_check <sandbox> <dir>: is the remote's host key pinned / the secret set?
git_check() {
  local name=$1 ws=$2 ri proto host port r path
  ri=$(remote_info "$ws") || return 0
  read -r proto host port r path <<<"$ri"
  case $proto in
    ssh)
      local out
      out=$(sbx exec "$name" sh -c "awk -v h='$host' '\$1==h{f=1} END{if(f) print \"pinned\"}' /home/agent/.ssh/known_hosts 2>/dev/null" </dev/null 2>/dev/null | tail -1)
      if [ "$out" = pinned ]; then ok "git: SSH host key of $host pinned in the sandbox (test inside: ssh -T git@$host)"
      else
        local dir=gitlab-ssh args=" --kit-arg host=$host --kit-arg \"hostKey=\$(ssh-keyscan -t ed25519 $host 2>/dev/null | grep -v '^#' | cut -d' ' -f2,3)\""
        [ "$host" = github.com ] && { dir=github-ssh; args=""; }
        warn "git: no SSH host key for $host in the sandbox, so git push fails with 'Host key verification failed'. Add the kit (recreates the container, keeps its state): sbx kit add $name \"$KITS_REPO#ref=$KITS_REF&dir=$dir\"$args"
      fi ;;
    https)
      if [ "$host" = github.com ]; then
        if [ -n "$(sbx secret ls --service github -q 2>/dev/null)" ]; then ok "git: github secret set"
        else warn "git: no github secret; on the host: sbx secret set github --command 'gh auth token'"; fi
      else warn "git: HTTPS remote to $host cannot authenticate from the sandbox; switch $r to SSH (git@$host:${path}) and add the gitlab-ssh kit"; fi ;;
  esac
}

# api_check <dir>: can the agent read pull/merge requests and pipelines? Agents
# move an issue to review only on a green pipeline, so the sandbox needs the git
# host's API, not just git push. Looks for a gateway server (harness static-mcp)
# whose URL points at the remote's host; a stdio server or a host API kit
# (gitlab/github kit with glab/gh) cannot be detected and is mentioned instead.
# For github.com it tries gh inside the sandbox: the github service secret is
# the working route (GitHub's remote MCP server needs a pre-registered OAuth app).
api_check() {
  local ws=$1 name=${2:-} ri proto host port r path s url hit="" servers
  ri=$(remote_info "$ws") || return 0
  read -r proto host port r path <<<"$ri"
  [ "$host" = - ] && return 0
  servers=$(paste -sd, "$HARNESS_KIT/static-mcp.txt" 2>/dev/null)
  for s in ${servers//,/ }; do
    url=$(sbx mcp inspect "$s" 2>/dev/null | awk '/^URL:/{print $2; exit}')
    case $url in
      *"://$host"/*|*"://$host":*) hit=$s ;;
      *githubcopilot.com*|*api.github.com*) [ "$host" = github.com ] && hit=$s ;;
    esac
    [ -n "$hit" ] && break
  done
  if [ -n "$hit" ]; then ok "git host API: MCP server $hit reaches $host (merge request and pipeline status)"; return 0; fi
  if [ "$host" = github.com ]; then
    if [ -n "$name" ] && sbx exec "$name" gh api "repos/${path%.git}" --jq .full_name </dev/null >/dev/null 2>&1; then
      ok "git host API: gh in the sandbox reaches api.github.com (pull request and check status)"
    else
      warn "git host API: gh api fails inside, so the agent cannot read pull request or check status on github.com. On the host: sbx secret set github (fine-grained token, paste at the prompt); an empty value shows up as 'resolved empty' or 'empty credential' in the sbx daemon log. See agent-sandbox.md, Merge request and pipeline status. Ignore if the workflow never asks the agent to."
    fi
    return 0
  fi
  local add="sbx mcp add <name> --url https://$host/api/v4/mcp"
  warn "git host API: no gateway MCP server for $host (static-mcp: ${servers:-none}), so the agent cannot read merge request or pipeline status before moving an issue to review. On the host: $add (OAuth stays on the host), enable it in $HARNESS_KIT/harness.selection.json and run sandbox.sh harness --yes; for the running sandbox now: sbx mcp load <name> --sandbox <sandbox>. Ignore if a stdio server or the gitlab/github kit covers it."
}

# branch_check <dir>: does the checked-out branch lack sandbox setup (kit, compose
# overlays, Taskfiles, CLAUDE.md) that the base branch already has? Then the agent
# inside works around tasks its CLAUDE.md does not mention yet.
branch_check() {
  local ws=$1 base ref n
  base=$(cd "$ws" && default_base) || return 0
  for ref in "origin/$base" "$base"; do git -C "$ws" rev-parse -q --verify "$ref^{commit}" >/dev/null && break; ref=""; done
  [ -n "$ref" ] || return 0
  [ "$(git -C "$ws" branch --show-current)" = "$base" ] && return 0
  n=$(git -C "$ws" rev-list --count "HEAD..$ref" -- .sbx ':(glob)**/Taskfile.yml' ':(glob)**/*sbx*.yml' ':(glob)**/CLAUDE.md' 2>/dev/null) || return 0
  if [ "${n:-0}" -gt 0 ]; then
    warn "branch: $ref has $n commit(s) touching the kit, sandbox overlays, Taskfiles or CLAUDE.md that this branch lacks (git log HEAD..$ref -- .sbx '**/Taskfile.yml' '**/CLAUDE.md'); merge $ref first or the agent inside misses them"
  else ok "branch: has the sandbox setup of $ref"; fi
}

# harness_status: prints one line about the harness kit. Returns 0 current,
# 1 stale (host config changed), 2 missing, 5 new candidates to review.
harness_status() {
  local rc=0 res
  res=$(python3 "$HARNESS_PY" status "$HARNESS_KIT" 2>/dev/null) || rc=$?
  case $rc in
    0) ok "harness kit $HARNESS_KIT matches your $AGENT_LABEL config and selection" ;;
    1) warn "harness kit $HARNESS_KIT is stale (your $AGENT_HOME config or the selection changed). Run: sandbox.sh harness$AGENT_SUFFIX" ;;
    2) info "no $AGENT_LABEL harness kit at $HARNESS_KIT: the sandbox gets a bare $AGENT_LABEL. Run: sandbox.sh harness$AGENT_SUFFIX (/sbx harness$AGENT_SUFFIX)" ;;
    5) warn "harness: new since the last selection: ${res#NEW }. Review with: sandbox.sh harness$AGENT_SUFFIX" ;;
    *) warn "harness: could not check $HARNESS_KIT" ;;
  esac
  return $rc
}

local_kits_allowed() {
  if [ "$(sbx settings get kit.allowLocalKits 2>/dev/null)" = false ]; then
    fail "local kits are disabled (kit.allowLocalKits=false). Run on the host: sbx settings set kit.allowLocalKits true"
    return 1
  fi
}

# harness_check <sandbox>: did the harness kit reach this sandbox, is it current?
harness_check() {
  local name=$1 stamp kit_sha log
  [ -f "$HARNESS_KIT/spec.yaml" ] || { harness_status; return 0; }
  harness_status || true
  kit_sha=$(head -1 "$HARNESS_KIT/harness.sha256" 2>/dev/null)
  stamp=$(sbx exec "$name" sh -c "cat \"$AGENT_CFG/.sbx-harness.sha256\" 2>/dev/null" </dev/null 2>/dev/null | tail -1)
  if [ -z "$stamp" ]; then
    warn "harness: not in sandbox $name. Add it (recreates the container, keeps its state): sbx kit add $name $HARNESS_KIT"
    return 0
  fi
  if [ "$stamp" = "$kit_sha" ]; then ok "harness in sandbox matches the kit"
  else warn "harness in sandbox $name is older than the kit. Update it: sbx kit add $name $HARNESS_KIT (or --recreate)"; fi
  log=$(sbx exec "$name" sh -c "grep \"^FAIL\" \"$AGENT_CFG/.sbx-harness.log\" 2>/dev/null" </dev/null 2>/dev/null)
  if [ -n "$log" ]; then
    while IFS= read -r l; do warn "harness install: ${l#FAIL  }"; done <<<"$log"
    info "blocked hosts: sbx policy log $name, then add them to networkAllow in $HARNESS_KIT/harness.selection.json and rerun sandbox.sh harness$AGENT_SUFFIX --yes; private GitHub marketplaces need: sbx secret set github --command 'gh auth token'"
  fi
}

# idle_ff <worktree> <base>: bring the idle branch up to the base branch, so a
# kit fix committed on the base reaches the sandbox on --recreate. sbx/idle is
# never pushed and holds no work, so a fast-forward is always safe; anything
# else (other branch checked out, local changes, diverged) is left alone.
idle_ff() {
  local ws=$1 base=$2
  [ "$(git -C "$ws" branch --show-current 2>/dev/null)" = "sbx/idle" ] || return 0
  git -C "$ws" merge-base --is-ancestor "$base" HEAD 2>/dev/null && return 0
  if [ -n "$(git -C "$ws" status --porcelain 2>/dev/null)" ]; then
    warn "sbx/idle is behind $base but $ws has local changes: not fast-forwarded"
  elif git -C "$ws" merge -q --ff-only "$base" 2>/dev/null; then
    ok "sbx/idle fast-forwarded to $base ($(git -C "$ws" rev-parse --short HEAD))"
  else
    warn "sbx/idle has diverged from $base: not fast-forwarded (git -C $ws log $base..sbx/idle)"
  fi
}

# policy_check <name>: requests the network policy blocked for this sandbox,
# e.g. a kit install step whose download host is missing from the allow list.
# Install steps that pipe a failed download into sh still exit 0, so this is
# often the only trace. The log outlives --recreate: compare LAST SEEN.
policy_check() {
  local name=$1 kit=${2:-} rows host
  rows=$(sbx policy log "$name" --type network 2>/dev/null | awk -v n="$name" '
    /^Blocked requests:/ {b=1; next}
    /^[A-Za-z ]+requests:/ {b=0}
    b && $1==n {print $3 " (last seen " $(NF-2) " " $(NF-1) ", " $NF "x)"}')
  if [ -z "$rows" ]; then ok "network: no blocked requests"; return; fi
  while IFS= read -r r; do
    host=${r%%:*}
    if [ "$AGENT" = omp ] && [[ $host =~ ^(hyper\.charm\.land|zenmux\.ai|api\.venice\.ai|api\.kilo\.ai|api\.commandcode\.ai|coding-intl\.dashscope\.aliyuncs\.com|catalog\.stencil\.so)$ ]]; then
      info "network: blocked $r: omp refreshing its model catalog for providers this sandbox does not use; harmless, leave it blocked"
    elif [ -n "$kit" ] && grep -qE "^[[:space:]]*-[[:space:]]*\"?${host//./\\.}\"?[[:space:]]*(#.*)?$" "$kit/spec.yaml" 2>/dev/null; then
      info "network: blocked $r, now in the kit's allow list (entry from before the last --recreate?)"
    else
      warn "network: blocked $r; if the work needs it, add the host to the kit's permissions.network.allow and --recreate"
    fi
  done <<< "$rows"
}

# verify_check <name> <kit>: runs each line of <kit>/verify.txt inside the
# sandbox (e.g. `uv --version`), so a tool the kit failed to install shows up
# here instead of in the agent's first session.
verify_check() {
  local name=$1 kit=$2 line
  [ -f "$kit/verify.txt" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in ''|'#'*) continue ;; esac
    if sbx exec "$name" bash -lc "$line" </dev/null >/dev/null 2>&1; then ok "kit tool: $line"
    else warn "kit tool fails in sandbox: $line (install step failed? sbx policy log $name)"; fi
  done < "$kit/verify.txt"
}

cmd_harness() {
  local out="" yes=""
  while [ $# -gt 0 ]; do
    case $1 in
      --out) out=$2; shift 2 ;;
      --agent) set_agent "${2:?}"; shift 2 ;;
      --yes) yes=--yes; shift ;;
      *) die "unknown option $1" ;;
    esac
  done
  out=${out:-$HARNESS_KIT}
  command -v python3 >/dev/null || die "python3 is required"
  local anc=$out
  while [ ! -d "$anc" ] && [ "$anc" != / ]; do anc=$(dirname "$anc"); done
  if git -C "$anc" rev-parse --show-toplevel >/dev/null 2>&1; then
    die "$out is inside a git repository; the harness kit is personal, keep it outside any repo (--out)"
  fi
  local rc=0
  python3 "$HARNESS_PY" select "$out" $yes || rc=$?
  [ $rc -eq 5 ] && exit 5
  [ $rc -eq 0 ] || die "harness selection failed"
  local res; res=$(python3 "$HARNESS_PY" generate "$out") || { echo "$res"; exit 1; }
  grep -v '^PRIVATE_GITHUB=' <<<"$res"
  if grep -q '^PRIVATE_GITHUB=1' <<<"$res"; then
    if [ -n "$(sbx secret ls --service github -q 2>/dev/null)" ]; then ok "github secret is set: the proxy authenticates private GitHub marketplaces"
    else warn "private GitHub marketplaces fail to clone in the sandbox without the github secret: sbx secret set github --command 'gh auth token'"; fi
  fi
  sbx kit validate "$out" >/dev/null 2>&1 && ok "kit valid (sbx kit validate)" || die "kit invalid: sbx kit validate $out"
  local_kits_allowed || exit 1
  info "selection: $out/harness.selection.json (change it, then: sandbox.sh harness$AGENT_SUFFIX --yes)"
  if [ "$AGENT" = omp ]; then
    info "sandbox.sh create$AGENT_SUFFIX adds this kit and --static-mcp automatically (--no-harness to skip); existing sandbox: sbx kit add <name> $out"
  else
    info "sandbox.sh create adds this kit, --skills off and --static-mcp automatically (--no-harness to skip); existing sandbox: sbx kit add <name> $out"
  fi
}

cmd_preflight() {
  local rc=0
  while [ $# -gt 0 ]; do
    case $1 in
      --agent) set_agent "${2:?}"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  if ! command -v sbx >/dev/null; then
    fail "sbx not installed: https://github.com/docker/sbx-releases/releases (Linux: sudo apt install ./DockerSandboxes-linux-<arch>-<build>.deb)"
    exit 2
  fi
  ok "sbx $(sbx version 2>/dev/null | awk '{print $3}')"
  if sbx daemon status 2>/dev/null | grep -qi 'running'; then ok "daemon running"
  elif sbx daemon start -d >/dev/null 2>&1 && sbx daemon status 2>/dev/null | grep -qi 'running'; then
    ok "daemon was stopped: started it (sbx daemon start -d)"
  else fail "daemon not running and could not be started: sbx daemon start -d (log: sbx daemon status)"; rc=2; fi
  if [ $rc -eq 0 ]; then
    if sbx ls >/dev/null 2>&1; then ok "signed in"
    else fail "not signed in: run 'sbx login' in a terminal and confirm the code in the browser"; rc=2; fi
  fi
  git rev-parse --show-toplevel >/dev/null 2>&1 || { fail "not inside a git repository"; rc=2; }
  if [ $rc -eq 0 ] && [ "$AGENT" = omp ]; then omp_preflight || rc=2; fi
  [ $rc -eq 0 ] && { harness_status || true; }
  exit $rc
}

cmd_create() {
  local branch="" base="" path="" kit="" clone=0 recreate=0 stack=0 dsize=40g mem=12g gitauth=1 hostkey="" harness=1 ompver=""
  while [ $# -gt 0 ]; do
    case $1 in
      --branch) branch=$2; shift 2 ;;
      --agent) set_agent "${2:?}"; shift 2 ;;
      --omp-version) ompver=$2; shift 2 ;;
      --base) base=$2; shift 2 ;;
      --path) path=$2; shift 2 ;;
      --kit) kit=$2; shift 2 ;;
      --clone) clone=1; shift ;;
      --recreate) recreate=1; shift ;;
      --stack) stack=1; shift ;;
      --docker-size) dsize=$2; shift 2 ;;
      --memory) mem=$2; shift 2 ;;
      --no-git-auth) gitauth=0; shift ;;
      --host-key) hostkey=$2; shift 2 ;;
      --no-harness) harness=0; shift ;;
      *) die "unknown option $1" ;;
    esac
  done

  local root; root=$(main_root) || die "not inside a git repository"
  if [ -z "$kit" ]; then
    kit=$(find_kit "$root") || { fail "no sandbox kit (.sbx/<name>/spec.yaml) in $root"; exit 3; }
  fi
  kit=$(cd "$kit" && pwd)
  sbx kit validate "$kit" >/dev/null 2>&1 && ok "kit $kit" || die "kit invalid: sbx kit validate $kit"
  [ "$AGENT" = omp ] && omp_kit_prepare "$ompver" "$stack"

  # Before any worktree exists, so a missing prerequisite leaves nothing behind.
  # Worktrees and the clone share the main checkout's remotes.
  if [ $gitauth -eq 1 ]; then git_auth_prepare "$root" "$hostkey"
  else GIT_KIT=(); info "git auth skipped (--no-git-auth): push from the host"; fi

  local HKIT=()
  if [ $harness -eq 1 ]; then
    harness_status || true
    if [ -f "$HARNESS_KIT/spec.yaml" ]; then
      local_kits_allowed || exit 1
      if [ "$AGENT" = omp ]; then
        HKIT=(--kit "$HARNESS_KIT")
      else
        # The kit carries the selected skills, so the shared sbx skills store stays out.
        HKIT=(--kit "$HARNESS_KIT" --skills off)
      fi
      local mcp; mcp=$(paste -sd, "$HARNESS_KIT/static-mcp.txt" 2>/dev/null)
      [ -n "$mcp" ] && HKIT+=(--static-mcp "$mcp")
    fi
  else info "harness skipped (--no-harness)"; fi

  local repo; repo=$(basename "$root")
  local ws extra=() name
  if [ $clone -eq 1 ]; then
    ws=$root
    name="${AGENT}-${repo}-clone"
  else
    if [ -n "$branch" ]; then
      local short=${branch##*/}
      ws="$(dirname "$root")/${repo}-${short}"
      [ -e "$ws" ] && die "$ws already exists; use --path $ws to sandbox it"
      if git -C "$root" show-ref -q --verify "refs/heads/$branch"; then
        git -C "$root" worktree add -q "$ws" "$branch" || die "git worktree add failed"
        ok "worktree $ws on existing branch $branch"
      else
        base=${base:-$(cd "$root" && default_base)}
        git -C "$root" worktree add -q -b "$branch" "$ws" "$base" || die "git worktree add failed"
        ok "worktree $ws on new branch $branch from $base"
      fi
    elif [ -z "$path" ] && [ "$(abspath "$(git rev-parse --show-toplevel)")" = "$(abspath "$root")" ]; then
      # From the main checkout: one sandbox, one worktree. The idle branch has
      # no upstream and is never pushed; issues get their own branches inside.
      ws="$(dirname "$root")/${repo}-sbx"
      if [ -e "$ws" ]; then
        git -C "$root" worktree list --porcelain | grep -qxF "worktree $(abspath "$ws")" \
          || die "$ws exists and is not a worktree of this repo; move it or pass --path <dir>"
        ws=$(abspath "$ws")
        ok "worktree $ws exists (on $(git -C "$ws" branch --show-current 2>/dev/null || echo 'detached HEAD')): reusing it"
        idle_ff "$ws" "${base:-$(cd "$root" && default_base)}"
      elif git -C "$root" show-ref -q --verify refs/heads/sbx/idle; then
        git -C "$root" worktree add -q "$ws" sbx/idle || die "git worktree add failed"
        ok "worktree $ws on existing branch sbx/idle"
        idle_ff "$ws" "${base:-$(cd "$root" && default_base)}"
      else
        base=${base:-$(cd "$root" && default_base)}
        git -C "$root" worktree add -q --no-track -b sbx/idle "$ws" "$base" || die "git worktree add failed"
        ok "worktree $ws on new branch sbx/idle from $base (no upstream, never pushed)"
      fi
    else
      # --path, or plain create from inside a linked worktree. --path <main
      # checkout> is the only way to mount the main checkout itself (check warns).
      ws=${path:-$(git rev-parse --show-toplevel)}
      ws=$(cd "$ws" && pwd)
    fi
    name="${AGENT}-$(basename "$ws")"
    if [ -f "$ws/.git" ]; then
      extra=("$root/.git")
      info "linked worktree: mounting $root/.git as a second, writable workspace"
    fi
  fi
  name=$(echo "$name" | tr -c 'A-Za-z0-9.\n-' '-')
  if [ $clone -eq 0 ]; then mounts_check "$name" "$ws" create || exit 6; fi

  if sbx_exists "$name"; then
    if [ $recreate -eq 1 ]; then
      sbx rm -f "$name" >/dev/null 2>&1 && ok "removed old sandbox $name"
    else
      warn "sandbox $name already exists (kit and mounts are fixed at creation); pass --recreate to rebuild it"
      git_check "$name" "$ws"
      harness_check "$name"
      echo "ATTACH: sbx run --name $name"
      exit 0
    fi
  fi

  local sizing=() envsz=()
  if [ $stack -eq 1 ]; then
    # Sizes are fixed at creation; the default 10 GB Docker disk is too small for a full stack.
    sizing=(-m "$mem")
    envsz=(DOCKER_SANDBOXES_DOCKER_SIZE="$dsize" DOCKER_SANDBOXES_ROOT_SIZE=30g)
    info "stack mode: Docker disk $dsize, memory $mem"
  fi
  info "creating sandbox $name (first creation runs the kit's install steps; can take minutes)"
  local AG=(claude) AKARGS=()
  if [ "$AGENT" = omp ]; then AG=("$OMP_KIT"); AKARGS=("${OMP_KARGS[@]}"); fi
  if [ $clone -eq 1 ]; then
    env "${envsz[@]}" sbx create --name "$name" "${sizing[@]}" --clone "${AG[@]}" --kit "$kit" "${HKIT[@]}" "${GIT_KIT[@]}" "${AKARGS[@]}" "$ws" >/dev/null || die "sbx create failed"
  else
    env "${envsz[@]}" sbx create --name "$name" "${sizing[@]}" "${AG[@]}" --kit "$kit" "${HKIT[@]}" "${GIT_KIT[@]}" "${AKARGS[@]}" "$ws" "${extra[@]}" >/dev/null || die "sbx create failed"
  fi
  ok "sandbox $name created"
  if [ $stack -eq 1 ]; then
    local df; df=$(sbx exec "$name" sh -c "df -h /var/lib/docker | awk 'NR==2{print \$2}'" </dev/null 2>/dev/null | tail -1)
    ok "docker disk in sandbox: ${df:-unknown}"
    local ov; ov=$(cd "$ws" && git ls-files | grep -E '(^|/)(compose|local|docker-compose)[^/]*\.sbx\.ya?ml$' | head -1)
    if [ -n "$ov" ]; then ok "compose overlay for the sandbox: $ov"
    else warn "no compose overlay (*.sbx.yml): containers inside will not reach external services; see agent-sandbox.md, Stack inside the sandbox"; fi
  fi
  KIT=$kit WS=$ws cmd_check "$name"
}

# omp_check <sandbox>: omp-specific half of check: the pinned version, and
# whether the login the host holds reached the sandbox.
omp_check() {
  local name=$1 v hv file
  v=$(sbx exec "$name" omp --version </dev/null 2>/dev/null | tail -1); v=${v#omp/}; v=${v//[[:space:]]/}
  if [ -z "$v" ]; then
    warn "omp in sandbox: omp --version fails (install step failed? sbx policy log $name; then --recreate)"
  else
    hv=$(omp_host_version || true)
    if [ -n "$hv" ] && [ "$hv" != "$v" ]; then info "omp in sandbox $v, on the host $hv (pinned at creation; --recreate to match)"
    else ok "omp in sandbox: $v"; fi
  fi
  omp_cred_check || true
  file=$(sbx exec "$name" sh -c 'test -s "$HOME/.config/sbx-omp/anthropic.json" && echo yes' </dev/null 2>/dev/null | tail -1)
  if [ "$OMP_CRED_KIND" = oauth ]; then
    if [ "$file" = yes ]; then ok "subscription login reached the sandbox (credential file with sentinels; the launcher selects the bearer token)"
    else warn "the host holds a subscription login but no credential file reached the sandbox (the binding was missing at creation?): add the binding, then --recreate"; fi
  elif [ "$OMP_CRED_KIND" = apikey ] && [ "$file" = yes ]; then
    info "credential file present although the host holds an API key: omp prefers the subscription login inside"
  fi
  if [ -n "$(sbx exec "$name" printenv MCP_GATEWAY_URL </dev/null 2>/dev/null | tail -1)" ]; then
    ok "MCP gateway reachable from the sandbox (the launcher registers it as server 'sbx' in the sandbox's ~/.omp/agent/mcp.json)"
  else info "no MCP gateway in the sandbox (sbx mcp load <server> --sandbox $name, or a harness with MCP servers at create)"; fi
}

cmd_check() {
  local name=${1:?sandbox name}
  sbx_exists "$name" || die "no sandbox $name"
  use_agent_of "$name"
  local ws=${WS:-$(sbx_workspace "$name")}   # clone mode: the private clone sits at the same path

  local out
  out=$(sbx exec "$name" sh -c "cd '$ws' && git status -sb 2>&1 | head -1" </dev/null 2>&1 | tail -1)
  case $out in
    "##"*) ok "git in sandbox: $out" ;;
    *) fail "git in sandbox: $out" ;;
  esac
  [ "$AGENT" = omp ] && omp_check "$name"

  local kit=${KIT:-}
  if [ -z "$kit" ]; then
    local root; root=$(cd "$ws" 2>/dev/null && main_root) || root=""
    [ -n "$root" ] && kit=$(find_kit "$root" 2>/dev/null) || true
  fi
  if [ -n "$kit" ]; then
    while IFS='=' read -r key val; do
      [ -z "$key" ] && continue
      got=$(sbx exec "$name" printenv "$key" </dev/null 2>/dev/null | tail -1)
      if [ "$got" = "$val" ]; then ok "env $key"; else warn "env $key is '$got', kit says '$val' (sandbox older than the kit? --recreate)"; fi
      if [[ $val =~ host\.docker\.internal:([0-9]+) ]]; then
        port=${BASH_REMATCH[1]}
        # The sandbox proxy answers 500 itself when the host port has no listener
        # (policy log: "forward ... dial failed") and 403 when policy blocks it.
        resp=$(sbx exec "$name" sh -c "curl -s -m 5 -w '\\n%{http_code}' '$val'" </dev/null 2>/dev/null)
        code=$(printf '%s' "$resp" | tail -1)
        if printf '%s' "$resp" | grep -qiE 'dial|connection refused|no such host' || [ "$code" = "000" ] || [ -z "$code" ]; then
          warn "host service $val not reachable: nothing listening on the host's localhost:$port (start the service on the host)"
        elif [ "$code" = "403" ] && printf '%s' "$resp" | grep -qiE 'approval|policy|blocked|denied'; then
          warn "host service $val blocked by policy: add localhost:$port to the kit's allow list or run: sbx policy allow network localhost:$port"
        else ok "host service $val reachable (HTTP $code)"; fi
      fi
    done < <(kit_env "$kit")
    verify_check "$name" "$kit"
  fi
  policy_check "$name" "$kit"
  mounts_check "$name" "$ws"
  git_check "$name" "$ws"
  api_check "$ws" "$name"
  branch_check "$ws"
  harness_check "$name"
  echo "ATTACH: sbx run --name $name"
}

cmd_done() {
  local name=${1:?sandbox name} force=0
  [ "${2:-}" = "--force" ] && force=1
  sbx_exists "$name" || die "no sandbox $name"
  local ws; ws=$(sbx_workspace "$name")
  local is_wt=0
  [ -f "$ws/.git" ] && is_wt=1
  if [ $is_wt -eq 1 ] && [ $force -eq 0 ]; then
    if [ -n "$(git -C "$ws" status --porcelain)" ]; then die "$ws has uncommitted changes; commit or pass --force"; fi
    local up ahead
    up=$(git -C "$ws" rev-parse --abbrev-ref '@{upstream}' 2>/dev/null) || die "$(git -C "$ws" branch --show-current) has no upstream (not pushed); push or pass --force"
    ahead=$(git -C "$ws" rev-list --count "$up..HEAD")
    [ "$ahead" -gt 0 ] && die "$ahead commit(s) not pushed to $up; push or pass --force"
  fi
  if [ $is_wt -eq 0 ] && [ $force -eq 0 ] && git -C "$ws" remote get-url "sandbox-$name" >/dev/null 2>&1; then
    die "clone-mode sandbox: removing it deletes the sandbox-$name remote and any work not yet taken over. First: git fetch sandbox-$name, then branch or merge from sandbox-$name/<branch>; then done --force"
  fi
  sbx rm -f "$name" >/dev/null 2>&1 && ok "removed sandbox $name"
  if [ $is_wt -eq 1 ]; then
    local root branch
    root=$(cd "$ws" && main_root)
    branch=$(git -C "$ws" branch --show-current)
    if [ $force -eq 1 ]; then git -C "$root" worktree remove --force "$ws"; else git -C "$root" worktree remove "$ws"; fi \
      && ok "removed worktree $ws"
    if git -C "$root" branch -d "$branch" >/dev/null 2>&1; then ok "deleted merged branch $branch"
    else info "kept branch $branch (not merged locally)"; fi
  else
    info "workspace $ws is not a linked worktree; left in place"
  fi
}

# ask_omp: the omp half of cmd_ask, called from it (reads its locals: name new
# ro json tmo prompt sbxc sfile turns cost). One headless turn,
# `omp -p --mode json --session-id <uuid>`; the uuid is kept on the host like
# Claude Code's session id, and omp opens the conversation under it or starts
# one, so a recreated sandbox continues with an empty history.
ask_omp() {
  [ -n "$turns" ] && warn "omp has no turn limit; --max-turns is ignored. Bound the turn with --timeout (also passed as omp --max-time) or --max-cost <usd>"
  local sid=""; [ $new -eq 0 ] && [ -s "$sfile" ] && sid=$(cat "$sfile")
  if ! [[ $sid =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]; then
    sid=$(python3 -c 'import uuid; print(uuid.uuid4())')
    printf '%s' "$sid" > "$sfile"
  fi
  local args=(-p --mode json --no-title --session-id "$sid" --max-time "$tmo")
  [ -n "$cost" ] && args+=(--max-cost "$cost")
  # Built-in read tools only: no bash, edit or write, and no MCP or extension tools.
  [ $ro -eq 1 ] && args+=(--no-tools --tools read,grep,glob)

  local out err rc
  err=$(mktemp)
  out=$(printf '%s' "$prompt" | timeout "$tmo" "${sbxc[@]}" exec -i "$name" omp "${args[@]}" 2>"$err"); rc=$?
  if [ $rc -eq 124 ]; then
    rm -f "$err"; fail "no reply within $tmo (the turn may still run inside; sbx exec $name pgrep -af omp)"; return 1
  fi
  local events; events=$(printf '%s\n' "$out" | grep '^{')
  if ! printf '%s\n' "$events" | grep -q '"type":"agent_end"'; then
    fail "no reply from omp in $name (exit $rc): $(tail -3 "$err" | tr '\n' ' ')"
    grep -qiE 'login|auth|401|credential|api key' "$err" && info "omp inside has no working Anthropic login: sandbox.sh check $name (credential binding?)"
    rm -f "$err"; return 1
  fi
  rm -f "$err"
  [ $json -eq 1 ] && printf '%s\n' "$events"
  printf '%s\n' "$events" | QUIET=$json python3 -c '
import json, os, sys
sid, end = "", None
for line in sys.stdin:
    try:
        e = json.loads(line)
    except ValueError:
        continue
    if e.get("type") == "session":
        sid = e.get("id") or sid
    elif e.get("type") == "agent_end":
        end = e
msgs = [m for m in (end or {}).get("messages") or [] if m.get("role") == "assistant"]
last = msgs[-1] if msgs else {}
stop = last.get("stopReason") or "no reply"
is_error = not msgs or stop in ("error", "aborted")
if os.environ["QUIET"] == "1":
    sys.exit(1 if is_error else 0)
cost = sum(((m.get("usage") or {}).get("cost") or {}).get("total") or 0 for m in msgs)
text = "".join(b.get("text", "") for b in last.get("content") or [] if b.get("type") == "text")
tag = "FAIL " if is_error else "OK   "
print(f"{tag} session {sid} · {len(msgs)} turn(s) · {stop} · ${cost:.2f}")
print("REPLY:")
print(text or last.get("errorMessage") or "")
sys.exit(1 if is_error else 0)
'
}

# Ask the agent in a sandbox: one headless turn (`claude -p`) that resumes the
# sandbox's ask session, so follow-ups keep context. Prompt from the arguments
# or stdin; it goes in over stdin, never through a shell command line.
cmd_ask() {
  local name="" new=0 cloud=0 ro=0 json=0 turns="" tmo=60m prompt="" cost="" agent_opt=""
  while [ $# -gt 0 ]; do
    case $1 in
      --new) new=1 ;;
      --cloud) cloud=1 ;;
      --read-only) ro=1 ;;
      --json) json=1 ;;
      --max-turns) turns=${2:?}; shift ;;
      --max-cost) cost=${2:?}; shift ;;
      --agent) agent_opt=${2:?}; shift ;;
      --timeout) tmo=${2:?}; shift ;;
      --) shift; prompt="$*"; break ;;
      -*) die "unknown option $1" ;;
      *) if [ -z "$name" ]; then name=$1; else prompt="$*"; break; fi ;;
    esac
    shift
  done
  [ -n "$name" ] || die "usage: sandbox.sh ask <sandbox-name> [options] [prompt]"
  { [ -z "$prompt" ] || [ "$prompt" = "-" ]; } && prompt=$(cat)
  [ -n "$prompt" ] || die "empty prompt"
  command -v python3 >/dev/null || die "python3 needed on the host"

  local sbxc=(sbx); [ $cloud -eq 1 ] && sbxc=(sbx --cloud)
  if [ $cloud -eq 0 ]; then sbx_exists "$name" || die "no sandbox $name"; use_agent_of "$name"
  else set_agent "${agent_opt:-claude}"; fi

  local state=${XDG_STATE_HOME:-$HOME/.local/state}/sbx-ask
  mkdir -p "$state"
  local key=$name; [ $cloud -eq 1 ] && key="cloud-${name//\//_}"
  local sfile="$state/$key.session"
  exec 9>"$state/$key.lock"
  flock -n 9 || { fail "another ask to $name is still running"; exit 7; }

  # A second agent in the same worktree overwrites the first one's files.
  if [ $ro -eq 0 ] && "${sbxc[@]}" exec "$name" pgrep -x "$AGENT_BIN" </dev/null >/dev/null 2>&1; then
    fail "a $AGENT_LABEL session already runs in $name; a second agent would edit the same worktree. Ask with --read-only, message that session instead, or wait until it ends"
    exit 7
  fi
  [ "$AGENT" = omp ] && { ask_omp; exit $?; }

  local sid=""; [ $new -eq 0 ] && [ -s "$sfile" ] && sid=$(cat "$sfile")
  local args=(-p --output-format json)
  if [ $ro -eq 1 ]; then args+=(--permission-mode plan); else args+=(--permission-mode bypassPermissions); fi
  [ -n "$turns" ] && args+=(--max-turns "$turns")

  local out err rc
  err=$(mktemp)
  _ask_run() {
    local a=("${args[@]}"); [ -n "$sid" ] && a+=(--resume "$sid")
    printf '%s' "$prompt" | timeout "$tmo" "${sbxc[@]}" exec -i "$name" claude "${a[@]}" 2>"$err"
  }
  out=$(_ask_run); rc=$?
  if [ -n "$sid" ] && { cat "$err"; printf '%s' "$out"; } | grep -qi 'no conversation found'; then
    warn "session $sid is gone (sandbox recreated?); starting a new one"
    sid=""; out=$(_ask_run); rc=$?
  fi
  [ $rc -eq 124 ] && { rm -f "$err"; fail "no reply within $tmo (the turn may still run inside; sbx exec $name pgrep -af claude)"; exit 1; }
  grep -q 'has not been trusted' "$err" && [ $json -eq 0 ] && warn "workspace not trusted inside: the repo's .claude/settings.json permissions are ignored; attach once (sbx run --name $name) and accept the trust dialog"
  local json_line; json_line=$(printf '%s\n' "$out" | grep '^{' | tail -1)
  if [ -z "$json_line" ]; then
    fail "no reply from claude in $name (exit $rc): $(tail -3 "$err" | tr '\n' ' ')"
    grep -qiE 'login|auth|401' "$err" && info "Claude Code inside is not logged in: attach once (sbx run --name $name) and /login"
    rm -f "$err"; exit 1
  fi
  rm -f "$err"
  [ $json -eq 1 ] && printf '%s\n' "$json_line"
  printf '%s' "$json_line" | SFILE="$sfile" QUIET=$json python3 -c '
import json, os, sys
d = json.load(sys.stdin)
sid = d.get("session_id") or ""
if sid:
    open(os.environ["SFILE"], "w").write(sid)
if os.environ["QUIET"] == "1":
    sys.exit(1 if d.get("is_error") else 0)
tag = "FAIL " if d.get("is_error") else "OK   "
cost = d.get("total_cost_usd")
turns, sub = d.get("num_turns"), d.get("subtype")
print(f"{tag} session {sid} · {turns} turn(s) · {sub}" + (f" · ${cost:.2f}" if cost is not None else ""))
print("REPLY:")
print(d.get("result") or "")
sys.exit(1 if d.get("is_error") else 0)
'
}

case "${1:-}" in
  ask) shift; cmd_ask "$@" ;;
  preflight) shift; cmd_preflight "$@" ;;
  harness) shift; cmd_harness "$@" ;;
  create) shift; cmd_create "$@" ;;
  check) shift; cmd_check "$@" ;;
  done) shift; cmd_done "$@" ;;
  *) awk 'NR > 1 && /^#/ {print; next} NR > 1 {exit}' "$0"; exit 1 ;;
esac
