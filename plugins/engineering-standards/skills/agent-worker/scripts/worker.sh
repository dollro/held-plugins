#!/usr/bin/env bash
# Host automation for one tracker-driven worker in an existing omp sandbox.
#
#   bash worker.sh prepare <values.json>   configure the sandbox, install the pinned runner and a user unit; starts nothing
#   bash worker.sh check   <values.json>   read-only verification (WORKER_CHECK_LIVE=1 adds a bounded model call)
#   bash worker.sh start   <values.json>   owner-approved start (WORKER_START_APPROVED=<worker.name>)
#   bash worker.sh stop    <values.json>   stop the unit, then verify nothing managed remains in the sandbox
#   bash worker.sh restart <values.json>   stop, then start (same approval)
#
# values.json: see ../templates/values.example.json. It is parsed as data and
# never sourced; key files are referenced by path, never printed. The sandbox
# must already exist (created by /sbx): this script never creates, recreates,
# removes or stops a sandbox, and never touches another worker's files.
#
# Optional environment (no extra values fields):
#   WORKER_START_APPROVED   must equal worker.name for start/restart
#   WORKER_STOP_GRACE       seconds the runner may finish tasks in flight on stop (default 90)
#   WORKER_CHECK_LIVE=1     check makes one 16-token call to the small model
#   WORKER_MCP_NAME         MCP server name in the workspace .mcp.json (default plan)
#   WORKER_MCP_MERGE=1      consent to add that server to an existing .mcp.json (backup kept)
#   WORKER_SSH_AUTH_SOCK    long-lived ssh-agent socket for the unit (default: systemd user agent sockets under XDG_RUNTIME_DIR; the per-login SSH_AUTH_SOCK is never used)
#   WORKER_GATEWAY_UNIT     user unit the worker unit should start after (default cliproxyapi.service, used only if it exists)
#
# Output lines start with OK, WARN, FAIL or INFO. Exit codes: 0 ok, 1 usage or
# error, 2 check failed, 3 approval missing, 4 owner action needed (printed).
set -uo pipefail
shopt -u patsub_replacement 2>/dev/null || true

RUNNER_VERSION=0.12.0
RUNNER_TARBALL="https://registry.npmjs.org/@itsaplan/runner/-/runner-${RUNNER_VERSION}.tgz"
# Pinned: the registry's dist.integrity of @itsaplan/runner 0.12.0. A different
# tarball is refused, whatever the registry says today.
RUNNER_INTEGRITY="sha512-bxvdOQD+UUKtUfJe5sn+0WbO9AMKLrqayH/uBnVIf1JDUnc57UaLgd0rUTp/13v814W37/X2a9ihDQ+IPqFjKA=="

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPL="$(dirname "$SCRIPT_DIR")/templates"
LIB="$SCRIPT_DIR/worker_lib.py"

ok()   { echo "OK    $*"; }
warn() { echo "WARN  $*"; WARNS=$((WARNS+1)); }
fail() { echo "FAIL  $*"; FAILS=$((FAILS+1)); }
info() { echo "INFO  $*"; }
die()  { echo "FAIL  $*"; exit 1; }
WARNS=0 FAILS=0 OWNER_ACTION=0

usage() { sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1; }

# --- values (data only) -----------------------------------------------------

load_values() {
  local f=$1 mode
  VALUES_FILE=$f
  [ -f "$f" ] || die "values file not found: $f"
  mode=$(stat -c %a "$f"); (( (8#$mode & 022) == 0 )) || die "values file $f is writable by group or others"
  local -a v
  mapfile -d '' -t v < <(python3 "$LIB" values "$f")
  [ "${#v[@]}" -eq 18 ] && [ "${v[17]}" = END ] || die "values file rejected (see message above)"
  GW_PORT=${v[0]} GW_VERSION=${v[1]} GW_KEY_FILE=${v[2]} NAME=${v[3]} SANDBOX=${v[4]} WORKSPACE=${v[5]}
  TRACKER_URL=${v[6]} TRACKER_HOST=${v[7]} TRACKER_PORT=${v[8]} TRACKER_KEY_FILE=${v[9]}
  AUTHOR_NAME=${v[10]} AUTHOR_EMAIL=${v[11]} MAIN_MODEL=${v[12]} SMALL_MODEL=${v[13]}
  MAX_COST=${v[14]} MAX_TIME=${v[15]} RUN_TIMEOUT=${v[16]}
  UNIT="agent-worker-$NAME.service"
  UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  STATE="${XDG_STATE_HOME:-$HOME/.local/state}/agent-workers/$NAME"
  GRACE=${WORKER_STOP_GRACE:-90}
  [[ $GRACE =~ ^[0-9]{1,4}$ ]] || die "WORKER_STOP_GRACE must be seconds"
  MCP_NAME=${WORKER_MCP_NAME:-plan}
  [[ $MCP_NAME =~ ^[A-Za-z][A-Za-z0-9_-]{0,30}$ ]] || die "WORKER_MCP_NAME must be a plain server name"
  GATEWAY_UNIT=${WORKER_GATEWAY_UNIT:-cliproxyapi.service}
  [[ $GATEWAY_UNIT =~ ^[A-Za-z0-9@._-]+\.service$ ]] || die "WORKER_GATEWAY_UNIT must be a unit name"
}

# --- sandbox access ------------------------------------------------------------
# Remote commands are fixed script text; every datum travels as an argument or
# on stdin, never inside the script text.

sx()  { timeout "${SX_TIMEOUT:-120}" sbx exec "$SANDBOX" "$@" </dev/null; }
sxi() { timeout "${SX_TIMEOUT:-120}" sbx exec -i "$SANDBOX" "$@"; }

# put <abs path> <mode>: stdin to a file inside the sandbox, atomically; new directories are 0700.
put() {
  sxi sh -c 'umask 077; d=$(dirname -- "$1"); mkdir -p -- "$d" || exit 1; t="$1.tmp.$$"; cat > "$t" && chmod "$2" "$t" && mv -f -- "$t" "$1"' sh "$1" "$2"
}
put_line() { printf '%s\n' "$2" | put "$1" "${3:-600}"; }

state_init() {
  umask 077
  mkdir -p "$STATE" || die "cannot create $STATE"
  chmod 700 "$STATE"
  exec 8>"$STATE/ops.lock"
  flock -n 8 || die "another worker.sh operation is running for $NAME"
}

require_tools() {
  local t miss=()
  for t in sbx python3 curl systemctl flock timeout stat base64 openssl git; do command -v "$t" >/dev/null || miss+=("$t"); done
  [ ${#miss[@]} -eq 0 ] || die "missing on the host: ${miss[*]}"
  SBX=$(command -v sbx)
  [[ $SBX =~ ^/[A-Za-z0-9._/+-]+$ ]] || die "sbx path $SBX has characters this script will not put in a unit file"
}

# key_file_ok <path> <label>: owner-only, one line without whitespace; content never printed.
key_file_ok() {
  local f=$1 label=$2 mode
  [ -f "$f" ] && [ ! -L "$f" ] || { fail "$label key file missing or a symlink: $f"; return 1; }
  [ "$(stat -c %u "$f")" = "$(id -u)" ] || { fail "$label key file $f is not owned by you"; return 1; }
  mode=$(stat -c %a "$f"); (( (8#$mode & 077) == 0 )) || { fail "$label key file $f has mode $mode; chmod 600"; return 1; }
  LC_ALL=C awk 'NR == 1 { ok = length($0) > 0 && length($0) <= 512 && $0 ~ "^[A-Za-z0-9._~+/=:-]+$" } END { exit !(NR == 1 && ok) }' "$f" \
    || { fail "$label key file $f must hold one token with no whitespace or control characters"; return 1; }
  ok "$label key file $f (mode $mode)"
}

# --- sandbox state ------------------------------------------------------------------

check_sandbox() {
  local info agent mounted others
  info=$(sbx ls --json 2>/dev/null | python3 "$LIB" sandbox-info "$SANDBOX" "$WORKSPACE") \
    || { fail "sandbox $SANDBOX does not exist (or sbx is not signed in). Create it with /sbx first; this script never creates one"; return 1; }
  agent=$(sed -n 's/^agent=//p' <<<"$info"); mounted=$(sed -n 's/^mounted=//p' <<<"$info"); others=$(sed -n 's/^others=//p' <<<"$info")
  [ "$agent" = omp ] || { fail "sandbox $SANDBOX runs agent '$agent', not omp"; return 1; }
  ok "sandbox $SANDBOX (omp)"
  case $mounted in
    yes) ok "workspace $WORKSPACE is mounted in the sandbox" ;;
    no) fail "sandbox $SANDBOX does not mount $WORKSPACE; its workspaces differ (sbx ls --json). Not changing it"; return 1 ;;
    *) fail "sbx does not list the sandbox's workspaces; cannot confirm the mount of $WORKSPACE"; return 1 ;;
  esac
  [ "${1:-}" = stop ] && return 0
  [ -z "$others" ] || { fail "other sandbox(es) also mount $WORKSPACE: $others"; return 1; }
  local gitdir common
  gitdir=$(git -C "$WORKSPACE" rev-parse --path-format=absolute --git-dir 2>/dev/null) || { fail "workspace is not a Git worktree"; return 1; }
  common=$(git -C "$WORKSPACE" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || { fail "cannot determine shared Git directory"; return 1; }
  [ "$gitdir" != "$common" ] || { fail "workspace is the main checkout, not a separate worktree"; return 1; }
  return 0
}

load_remote_facts() {
  H=$(sx sh -c 'printf %s "$HOME"') && [[ $H =~ ^/[A-Za-z0-9._/-]+$ ]] || { fail "cannot determine a plain HOME inside the sandbox"; return 1; }
  AGENT_DIR=$(sx sh -c 'printf %s "${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}"') && [[ $AGENT_DIR =~ ^/[A-Za-z0-9._/-]+$ ]] || { fail "cannot determine omp's agent directory inside the sandbox"; return 1; }
  CFG="$H/.config/omp-worker"
  LAUNCHER="$H/.local/bin/omp-worker"
  RUNNER_DIR="$H/.local/share/itsaplan-runner/$RUNNER_VERSION"
}

sandbox_prereqs() {
  local miss
  miss=$(sx sh -c 'for t in node flock sha512sum awk grep sed tr cut tar curl git sleep; do command -v "$t" >/dev/null 2>&1 || printf "%s " "$t"; done') || { fail "cannot run commands in the sandbox"; return 1; }
  [ -z "$miss" ] || { fail "missing inside the sandbox: $miss"; return 1; }
  sx sh -c 'for p in /usr/local/bin/omp /opt/omp/omp; do [ -x "$p" ] && exit 0; done; exit 1' || { fail "no omp binary in the sandbox (/usr/local/bin/omp)"; return 1; }
  ok "sandbox tools present (node, flock, sha512sum, tar, curl, git, omp)"
}

# ensure_rule <resource>: sandbox-scoped allow rule; prepare adds it when absent.
ensure_rule() {
  if sbx policy ls "$SANDBOX" --wide 2>/dev/null | grep -qF -- "$1"; then ok "network rule for $1"
  elif [ "$ACTION" = prepare ]; then
    if sbx policy allow network --sandbox "$SANDBOX" "$1" >/dev/null 2>&1; then ok "added sandbox-scoped allow rule for $1 (belongs in the repo kit; a recreate drops it)"
    else fail "could not add network rule $1 (sbx policy allow network --sandbox $SANDBOX $1)"; fi
  else warn "no network rule for $1 found in 'sbx policy ls $SANDBOX --wide' (the probes below decide)"; fi
}

# --- prepare --------------------------------------------------------------------------

install_runner() {
  local want have
  want=$(sx cat "$RUNNER_DIR/.integrity" 2>/dev/null)
  have=$(sx sh -c 'IFS= read -r want < "$1/.cli.sha512" 2>/dev/null; [ -n "$want" ] && [ "$(sha512sum "$1/dist/cli.js" 2>/dev/null | cut -d" " -f1)" = "$want" ] && echo good' sh "$RUNNER_DIR" 2>/dev/null)
  if [ "$want" = "$RUNNER_INTEGRITY" ] && [ "$have" = good ]; then ok "runner $RUNNER_VERSION already installed and intact"; return 0; fi
  inner_state
  [ "$INNER_STATE" = clean ] || { fail "the runner is running or the sandbox is not clean ($INNER_OUT); stop it before replacing its bundle"; return 1; }
  if sx test -e "$RUNNER_DIR"; then
    fail "existing runner directory $RUNNER_DIR is not verified; inspect it and move it aside with the owner's approval"
    return 1
  fi
  local tmp="$STATE/runner-$RUNNER_VERSION.tgz" got
  curl -fsSL --proto '=https' --max-time 120 -o "$tmp" "$RUNNER_TARBALL" || { fail "download of $RUNNER_TARBALL failed"; rm -f "$tmp"; return 1; }
  got="sha512-$(openssl dgst -sha512 -binary "$tmp" | base64 -w0)"
  if [ "$got" != "$RUNNER_INTEGRITY" ]; then fail "runner tarball integrity mismatch (got $got); refusing to install"; rm -f "$tmp"; return 1; fi
  ok "runner tarball matches the pinned integrity"
  sxi sh -c 'set -e; umask 022; d=$(dirname -- "$1"); mkdir -p -- "$d"; t=$(mktemp -d "$d/.agent-worker.XXXXXX")
    trap '\''rm -rf -- "$t"'\'' EXIT
    tar -xzf - -C "$t" --strip-components=1 --no-same-owner --no-same-permissions
    [ -f "$t/dist/cli.js" ]
    sha512sum "$t/dist/cli.js" | cut -d" " -f1 > "$t/.cli.sha512"
    printf "%s\n" "$2" > "$t/.integrity"
    chmod -R go-w "$t"; [ ! -e "$1" ]; mv -- "$t" "$1"' sh "$RUNNER_DIR" "$RUNNER_INTEGRITY" <"$tmp" \
    || { fail "installing the runner in the sandbox failed"; rm -f "$tmp"; return 1; }
  rm -f "$tmp"
  ok "runner $RUNNER_VERSION installed at $RUNNER_DIR (checksum recorded)"
}

configure_models() {
  local cur wanted
  wanted=$(python3 "$LIB" models-yml "$NAME" "$GW_PORT" "$H" "$MAIN_MODEL" "$SMALL_MODEL") || return 1
  cur=$(sx sh -c 'cat "$1" 2>/dev/null; true' sh "$AGENT_DIR/models.yml")
  if [ -n "$cur" ] && [ "$cur" != "$wanted" ] && [[ $(head -n1 <<<"$cur") != "# managed by agent-worker ($NAME);"* ]]; then
    echo "FAIL  $AGENT_DIR/models.yml exists and is not managed by this worker; preserve it and move it aside only with the owner's approval. Required provider:"
    sed 's/^/        /' <<<"$wanted"
    OWNER_ACTION=1; return 1
  fi
  if [ "$cur" = "$wanted" ]; then ok "models.yml: provider 'fleet' current"; return 0; fi
  [ -z "$cur" ] || sx cp -p "$AGENT_DIR/models.yml" "$AGENT_DIR/models.yml.bak-agent-worker"
  printf '%s\n' "$wanted" | put "$AGENT_DIR/models.yml" 600 && ok "models.yml: provider 'fleet' written (gateway on host.docker.internal:$GW_PORT, key read from $CFG/gateway.key)"
}

# config_get <key> <dict|list>: CONFIG_JSON = omp's answer, only when the call
# succeeded and the answer is a JSON object whose "value" is null or of that
# kind. Anything else must never be merged over (and so replace) the config.
config_get() {
  local out
  out=$(sx omp config get "$1" --json 2>/dev/null) || { fail "omp config get $1 failed; existing settings left untouched"; return 1; }
  python3 -c 'import json, sys
kind = {"dict": dict, "list": list}[sys.argv[1]]
try:
    d = json.loads(sys.stdin.read())
except ValueError:
    sys.exit(1)
sys.exit(0 if isinstance(d, dict) and "value" in d and (d["value"] is None or isinstance(d["value"], kind)) else 1)' "$2" <<<"$out" \
    || { fail "omp config get $1 returned empty or invalid JSON; existing settings left untouched"; return 1; }
  CONFIG_JSON=$out
}

configure_roles() {
  local roles enabled new
  sx sh -c 'f="${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}/config.yml"; [ -f "$f" ] && [ ! -e "$f.bak-agent-worker" ] && cp -p "$f" "$f.bak-agent-worker"; true'
  config_get modelRoles dict || return 1; roles=$CONFIG_JSON
  config_get enabledModels list || return 1; enabled=$CONFIG_JSON
  new=$(python3 "$LIB" roles merge "$roles" "$MAIN_MODEL" "$SMALL_MODEL") || return 1
  enabled=$(python3 "$LIB" enabled merge "$enabled") || return 1
  sx omp config set modelRoles "$new" >/dev/null || { fail "omp config set modelRoles failed"; return 1; }
  sx omp config set enabledModels "$enabled" >/dev/null || { fail "omp config set enabledModels failed"; return 1; }
  ok "omp model roles: default/slow/plan = fleet/$MAIN_MODEL, smol/judge = fleet/$SMALL_MODEL; other roles untouched"
}

# detect_ssh_sock: a stable per-user agent socket for the unit. The caller's
# SSH_AUTH_SOCK is ephemeral (per login) and is never used; set
# WORKER_SSH_AUTH_SOCK to a long-lived socket, or run a systemd user agent.
detect_ssh_sock() {
  local c rt="${XDG_RUNTIME_DIR:-/nonexistent}"
  if [ -n "${WORKER_SSH_AUTH_SOCK:-}" ]; then
    [ -S "$WORKER_SSH_AUTH_SOCK" ] && [[ $WORKER_SSH_AUTH_SOCK =~ ^/[A-Za-z0-9._/@+-]+$ ]] && { printf '%s' "$WORKER_SSH_AUTH_SOCK"; return 0; }
    return 1
  fi
  for c in "$rt/openssh_agent" "$rt/gcr/ssh" "$rt/ssh-agent.socket"; do
    [ -S "$c" ] && [[ $c =~ ^/[A-Za-z0-9._/@+-]+$ ]] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

render_unit() {
  local t deps="" ssh="" sock
  t=$(<"$TPL/agent-worker.service")
  if systemctl --user cat "$GATEWAY_UNIT" >/dev/null 2>&1; then deps=$'Wants='"$GATEWAY_UNIT"$'\nAfter='"$GATEWAY_UNIT"$'\n'; fi
  sock=$(detect_ssh_sock) || { echo "no stable ssh-agent socket (a systemd user agent socket, or WORKER_SSH_AUTH_SOCK=<long-lived socket>); the per-login SSH_AUTH_SOCK is not used" >&2; return 1; }
  ssh=$'Environment=SSH_AUTH_SOCK='"$sock"$'\n'
  t=${t//@NAME@/$NAME}; t=${t//@SANDBOX@/$SANDBOX}; t=${t//@SBX@/$SBX}; t=${t//@HOME@/$H}
  t=${t//@GRACE@/$GRACE}; t=${t//@TIMEOUT@/$((GRACE + 60))}
  t=${t//@GATEWAY_DEPS@/$deps}; t=${t//@SSH_ENV@/$ssh}
  printf '%s\n' "$t"
}

install_unit() {
  local want cur="$UNIT_DIR/$UNIT" out
  want=$(render_unit 2>"$STATE/unit.warn") || { fail "cannot render unit: $(<"$STATE/unit.warn")"; return 1; }
  mkdir -p "$UNIT_DIR"
  if [ -f "$cur" ] && [ "$(<"$cur")" = "$want" ]; then ok "unit $UNIT current"
  else
    if [ -f "$cur" ]; then
      [[ $(head -n1 "$cur") == "# Managed by agent-worker (worker.sh prepare), worker $NAME."* ]] || { fail "unit $cur is not managed by this worker; not overwriting"; return 1; }
      cp -p "$cur" "$STATE/$UNIT.bak-$(date +%Y%m%d%H%M%S)"; info "previous unit backed up in $STATE"
    fi
    printf '%s\n' "$want" > "$cur.tmp" && chmod 644 "$cur.tmp" && mv -f "$cur.tmp" "$cur" || { fail "cannot write $cur"; return 1; }
    systemctl --user daemon-reload || warn "systemctl --user daemon-reload failed"
    ok "unit $UNIT installed (not enabled, not started)"
  fi
  out=$(systemd-analyze --user verify "$cur" 2>&1) && ok "systemd-analyze verify passed" || warn "systemd-analyze verify: $out"
}

do_prepare() {
  check_sandbox || return 1
  key_file_ok "$GW_KEY_FILE" gateway || true
  key_file_ok "$TRACKER_KEY_FILE" tracker || true
  [ "$FAILS" -eq 0 ] || return 1
  load_remote_facts && sandbox_prereqs || return 1
  if sx test -d "$CFG"; then
    local owner
    owner=$(sx sh -c 'cat "$1/name" 2>/dev/null' sh "$CFG")
    [ "$owner" = "$NAME" ] || { fail "$CFG exists but is not managed by worker $NAME; not changing it"; return 1; }
    if sx test -x "$LAUNCHER"; then
      inner_state
      [ "$INNER_STATE" = clean ] || { fail "worker is running or its state cannot be verified ($INNER_OUT); not changing it"; return 1; }
    else
      # Interrupted first prepare: no launcher to ask. Resume only when nothing managed runs.
      orphan_state
      [ "$ORPHAN_STATE" = clean ] && ! unit_busy || { fail "$CFG belongs to $NAME without a launcher, and a clean state cannot be established ($ORPHAN_STATE; unit $(unit_state)); not resuming. Stop the worker unit and any runner first"; return 1; }
      info "resuming an interrupted prepare: no launcher, no managed runner, lock free"
    fi
  fi
  ensure_rule "localhost:$GW_PORT"
  ensure_rule "$TRACKER_HOST:$TRACKER_PORT"
  [ "$FAILS" -eq 0 ] || return 1
  sx sh -c 'umask 022; mkdir -p -- "$1/.local/bin"; umask 077; mkdir -p -- "$2/bin"; chmod 700 "$2"' sh "$H" "$CFG" || { fail "cannot create directories in the sandbox"; return 1; }
  put_line "$CFG/name" "$NAME" 600 || return 1
  tr -d '\r\n' <"$GW_KEY_FILE" | { cat; echo; } | put "$CFG/gateway.key" 600 && ok "gateway client key installed (mode 600)" || return 1
  tr -d '\r\n' <"$TRACKER_KEY_FILE" | { cat; echo; } | put "$CFG/tracker.key" 600 && ok "tracker key installed (mode 600)" || return 1
  local real
  real=$(sx sh -c 'for p in /usr/local/bin/omp /opt/omp/omp; do [ -x "$p" ] && { printf %s "$p"; exit 0; }; done') || return 1
  put_line "$CFG/cwd" "$WORKSPACE" 600 && put_line "$CFG/url" "$TRACKER_URL" 600 && \
    put_line "$CFG/real-omp" "$real" 600 && put_line "$CFG/cli" "$RUNNER_DIR/dist/cli.js" 600 \
    || { fail "cannot write worker metadata"; return 1; }
  sx sh -c '[ -s "$1" ] || { umask 077; od -An -tx1 -N16 /dev/urandom | tr -d " \n" > "$1"; echo >> "$1"; }' sh "$CFG/instance-id" || { fail "cannot create instance id"; return 1; }
  python3 "$LIB" runner-json "$TRACKER_URL" "$WORKSPACE" "$MAX_COST" "$MAX_TIME" "$RUN_TIMEOUT" | put "$CFG/runner.json" 600 \
    && ok "runner.json written (no key in it; the launcher supplies it from the key file)" \
    || { fail "cannot write runner configuration"; return 1; }
  put "$LAUNCHER" 755 <"$TPL/omp-worker.sh" && put "$CFG/bin/omp" 755 <"$TPL/omp-wrapper.sh" && ok "launcher $LAUNCHER and serialising omp wrapper installed"
  install_runner || return 1
  sx sh -c 'cp -- "$1/.cli.sha512" "$2/cli.sha512"; chmod 600 "$2/cli.sha512"' sh "$RUNNER_DIR" "$CFG" || { fail "cannot record the runner checksum"; return 1; }
  sx "$LAUNCHER" selftest >/dev/null && ok "launcher selftest passed" || { fail "launcher selftest failed"; return 1; }
  configure_models || { [ "$OWNER_ACTION" -eq 0 ] && fail "cannot configure models"; return 4; }
  configure_roles || { fail "cannot configure model roles"; return 1; }
  sx git config --global user.name "$AUTHOR_NAME" && sx git config --global user.email "$AUTHOR_EMAIL" \
    && ok "git author set inside the sandbox" || { fail "cannot set git author"; return 1; }
  mcp_step prepare
  install_unit || true
  [ "$FAILS" -eq 0 ] || return 1
  info "prepared. Nothing was started or enabled. Next: bash worker.sh check <values.json>; after the owner agrees, start."
  [ "$OWNER_ACTION" -eq 0 ] || return 4
}

mcp_step() {
  local out rc
  out=$(python3 "$LIB" mcp "$1" "$WORKSPACE/.mcp.json" "$MCP_NAME" "$TRACKER_URL" "${WORKER_MCP_MERGE:-0}" "$STATE/backups"); rc=$?
  echo "$out"
  case $rc in
    0) git -C "$WORKSPACE" check-ignore -q .mcp.json 2>/dev/null || warn ".mcp.json is not git-ignored in $WORKSPACE; do not commit it" ;;
    4) OWNER_ACTION=1; [ "$1" = check ] && FAILS=$((FAILS+1)) ;;
    *) FAILS=$((FAILS+1)) ;;
  esac
}

# --- check ---------------------------------------------------------------------------------

probe() { # <mode: nokey|key|live|tracker> -> http code
  case $1 in
    nokey) sx sh -c 'curl -sS -m 20 -o /dev/null -w "%{http_code}" "http://host.docker.internal:$1/v1/models"' sh "$GW_PORT" ;;
    key) sx sh -c 'IFS= read -r k < "$1/gateway.key" || exit 2
        printf "header = \"Authorization: Bearer %s\"\n" "$k" | curl -sS -m 20 -o /dev/null -w "%{http_code}" -K - "http://host.docker.internal:$2/v1/models"' sh "$CFG" "$GW_PORT" ;;
    live) sx sh -c 'IFS= read -r k < "$1/gateway.key" || exit 2
        umask 077; out=$(mktemp) || exit 2; trap '\''rm -f "$out"'\'' EXIT
        code=$(printf "header = \"Authorization: Bearer %s\"\nheader = \"anthropic-version: 2023-06-01\"\nheader = \"content-type: application/json\"\n" "$k" |
          curl -sS -m 60 -o "$out" -w "%{http_code}" -K - -d "$3" "http://host.docker.internal:$2/v1/messages")
        if [ "$code" = 200 ]; then
          node -e "try { const b=JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\")); if (!b.content?.some(x => x.type === \"text\" && x.text)) process.exit(1); } catch (_) { process.exit(1); }" "$out" || { printf invalid; exit 0; }
        fi
        printf %s "$code"' sh "$CFG" "$GW_PORT" \
          "$(printf '{"model":"%s","max_tokens":16,"messages":[{"role":"user","content":"Reply with OK"}]}' "$SMALL_MODEL")" ;;
    tracker) sx sh -c 'IFS= read -r k < "$1/tracker.key" || exit 2
        printf "header = \"Authorization: Bearer %s\"\nheader = \"Accept: application/json, text/event-stream\"\nheader = \"Content-Type: application/json\"\n" "$k" |
          curl -sS -m 20 -o /dev/null -w "%{http_code}" -K - -d "$3" "$2/mcp"' sh "$CFG" "$TRACKER_URL" \
          '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"agent-worker-check","version":"1"}}}' ;;
  esac
}

# gateway_identity_ok: the listener behind GW_PORT is the managed gateway.
# The unit must be active, and gateway.sh verify-owner (managed unit, verified
# binary, systemd MainPID, /proc/PID/exe, loopback listener) must pass. Fails
# closed; no key is sent anywhere before this passes.
gateway_identity_ok() {
  local out
  [ "$(systemctl --user show -p ActiveState --value "$GATEWAY_UNIT" 2>/dev/null)" = active ] \
    || { fail "gateway unit $GATEWAY_UNIT is not active; not sending the worker key (gateway.sh start)"; return 1; }
  out=$(bash "${GATEWAY_SH:-$SCRIPT_DIR/gateway.sh}" verify-owner "$VALUES_FILE" 2>&1) \
    || { fail "gateway ownership not verified ($(tail -n1 <<<"$out")); not sending the worker key to an unverified listener"; return 1; }
  ok "gateway listener on 127.0.0.1:$GW_PORT is the verified managed service $GATEWAY_UNIT"
}

do_check() {
  local gw_ok=0 code roles enabled np st en
  check_sandbox || return 2
  key_file_ok "$GW_KEY_FILE" gateway || true
  key_file_ok "$TRACKER_KEY_FILE" tracker || true
  load_remote_facts || return 2
  sx test -x "$LAUNCHER" || { fail "worker not prepared in sandbox (run prepare)"; return 2; }
  ensure_rule "localhost:$GW_PORT"; ensure_rule "$TRACKER_HOST:$TRACKER_PORT"
  sx "$LAUNCHER" selftest >/dev/null && ok "in-sandbox tools and /proc process control available" || fail "launcher selftest fails: stop could not verify processes"
  st=$(sx sh -c 'stat -c "%a" "$1/gateway.key" "$1/tracker.key" "$1" 2>/dev/null | tr "\n" " "' sh "$CFG")
  [ "$st" = "600 600 700 " ] && ok "sandbox key files 600, directory 700" || fail "sandbox key file or directory permissions are '$st' (expected '600 600 700 ')"
  sx sh -c 'IFS= read -r w < "$1/cli.sha512" 2>/dev/null; IFS= read -r c < "$1/cli" 2>/dev/null; [ -n "$w" ] && [ "$(sha512sum "$c" 2>/dev/null | cut -d" " -f1)" = "$w" ] && [ "$(cat "$(dirname "$(dirname "$c")")/.integrity" 2>/dev/null)" = "$2" ]' sh "$CFG" "$RUNNER_INTEGRITY" \
    && ok "runner $RUNNER_VERSION bundle matches the pinned integrity record" || fail "runner bundle missing or changed since install"
  np=$(sx sh -c 'printf "%s,%s" "${NO_PROXY:-}" "${no_proxy:-}"')
  [[ $np != *host.docker.internal* ]] && ok "host.docker.internal goes through the sandbox proxy (not in NO_PROXY)" || fail "NO_PROXY contains host.docker.internal; the gateway is unreachable through the sbx rule"
  gateway_identity_ok && gw_ok=1
  code=$(probe nokey); [ "$code" = 401 ] && ok "gateway answers 401 without a key" || fail "gateway without key: HTTP $code (expected 401; 000/403 = not listening or no rule)"
  if [ "$gw_ok" = 1 ]; then
    code=$(probe key); [ "$code" = 200 ] && ok "gateway lists models with the worker key" || fail "gateway with the worker key: HTTP $code"
  else fail "skipped the authenticated gateway probe: gateway identity not verified"; fi
  if [ "$gw_ok" != 1 ]; then fail "skipped the live model call: gateway identity not verified"
  elif [ "${WORKER_CHECK_LIVE:-0}" = 1 ]; then
    code=$(probe live); [ "$code" = 200 ] && ok "bounded live call to $SMALL_MODEL succeeded" || fail "bounded live call to $SMALL_MODEL: HTTP $code (model listing alone proves nothing about the upstream login)"
  else info "no live model call (WORKER_CHECK_LIVE=1 adds one); a model listing does not prove the upstream login"; fi
  code=$(probe tracker)
  case $code in 200|202) info "tracker MCP answered HTTP $code; verify the worker identity with a read-only MCP call" ;; *) fail "tracker MCP answered HTTP $code; check the API base path and worker credentials" ;; esac
  roles=$(sx omp config get modelRoles --json 2>/dev/null); enabled=$(sx omp config get enabledModels --json 2>/dev/null)
  python3 "$LIB" roles check "$roles" "$MAIN_MODEL" "$SMALL_MODEL" >/dev/null && python3 "$LIB" enabled check "$enabled" >/dev/null \
    && ok "omp model roles and enabledModels point at fleet/*" || fail "omp model roles or enabledModels differ from the values (run prepare)"
  [ "$(sx sh -c 'cat "$1" 2>/dev/null' sh "$AGENT_DIR/models.yml")" = "$(python3 "$LIB" models-yml "$NAME" "$GW_PORT" "$H" "$MAIN_MODEL" "$SMALL_MODEL")" ] \
    && ok "models.yml matches the managed fleet provider" || fail "models.yml differs from the managed fleet provider"
  mcp_step check
  [ "$(sx git config --global user.email)" = "$AUTHOR_EMAIL" ] && ok "git author email set in the sandbox" || fail "git author email differs in the sandbox"
  local sock; sock=$(detect_ssh_sock) || sock=""
  if [ -z "$sock" ]; then fail "no stable ssh-agent socket on the host (WORKER_SSH_AUTH_SOCK): git push from the sandbox will fail"
  elif SSH_AUTH_SOCK=$sock sbx exec -e GIT_TERMINAL_PROMPT=0 "$SANDBOX" git -C "$WORKSPACE" ls-remote --exit-code origin HEAD </dev/null >/dev/null 2>&1; then ok "git can reach origin from the sandbox over SSH (host key verification stays on)"
  else fail "git ls-remote origin fails from the sandbox (load a key into the agent: ssh-add -l; check the git kit and host key)"; fi
  if [ -f "$UNIT_DIR/$UNIT" ]; then
    [ "$(<"$UNIT_DIR/$UNIT")" = "$(render_unit 2>/dev/null)" ] && ok "unit $UNIT matches the current render" || fail "unit $UNIT differs from the current render; do not start it"
    systemd-analyze --user verify "$UNIT_DIR/$UNIT" >/dev/null 2>&1 && ok "systemd-analyze verify passed" || fail "systemd-analyze verify reports problems"
  else fail "unit $UNIT not installed"; fi
  en=$(systemctl --user is-enabled "$UNIT" 2>/dev/null); info "unit enabled state: ${en:-unknown}; active state: $(systemctl --user show -p ActiveState --value "$UNIT" 2>/dev/null)"
  loginctl show-user "$(id -un)" -p Linger 2>/dev/null | grep -q 'Linger=yes' && ok "linger enabled (user services survive logout)" || info "linger is off: user services stop at logout; loginctl enable-linger is a separate owner decision"
  inner_state
  info "sandbox runner: $INNER_OUT"
  if [ "$INNER_STATE" = unknown ]; then fail "runner lock or managed processes are inconsistent or unreadable: run 'worker.sh stop' (never kill by hand)"
  elif [ "$INNER_STATE" = running ] && ! unit_active; then fail "a runner runs in the sandbox but the unit is not active (orphan): worker.sh stop"; fi
  [ "$FAILS" -eq 0 ] || return 2
  [ "$OWNER_ACTION" -eq 0 ] || return 4
  return 0
}

# --- start / stop --------------------------------------------------------------------------

# inner_state: INNER_OUT/INNER_RC from the in-sandbox status; INNER_STATE is
# clean (nothing running, lock free), running, or unknown (inconsistent, or
# sbx could not run it: never treated as clean).
inner_state() {
  INNER_OUT=$(sx "$LAUNCHER" status 2>&1); INNER_RC=$?
  case $INNER_OUT in
    "runner=none managed=0 unverified=0 lock=free") INNER_STATE=clean ;;
    runner=[0-9]*) [ "$INNER_RC" -eq 0 ] && INNER_STATE=running || INNER_STATE=unknown ;;
    *) INNER_STATE=unknown ;;
  esac
}

# orphan_state: ORPHAN_STATE=clean only when, without a launcher, no process
# carries this worker's tag (any instance id), no runner.lock is held and
# no process runs the recorded runner bundle path. Anything else is not clean.
orphan_state() {
  ORPHAN_STATE=$(sx sh -c 'n=$1; c=$2
    for e in /proc/[0-9]*/environ; do
      [ -r "$e" ] || continue
      grep -qazF -e "AGENT_WORKER_MANAGED=$n." "$e" 2>/dev/null && { echo "managed process ${e#/proc/}"; exit 0; }
    done
    if [ -e "$c/runner.lock" ]; then ( exec 9>>"$c/runner.lock" && flock -n 9 ) 2>/dev/null || { echo "runner lock held"; exit 0; }; fi
    if [ -s "$c/cli" ]; then
      IFS= read -r cli < "$c/cli"
      for cmd in /proc/[0-9]*/cmdline; do
        [ -r "$cmd" ] || continue
        tr "\000" "\n" < "$cmd" | grep -qxF -- "$cli" && { echo "runner process exists"; exit 0; }
      done
    fi
    echo clean' sh "$NAME" "$CFG" 2>/dev/null) || ORPHAN_STATE=unknown
  [ -n "$ORPHAN_STATE" ] || ORPHAN_STATE=unknown
}

unit_state() { systemctl --user show -p ActiveState --value "$UNIT" 2>/dev/null; }
unit_busy() { case $(unit_state) in inactive|failed) return 1 ;; *) return 0 ;; esac; }

unit_active() { [ "$(systemctl --user show -p ActiveState --value "$UNIT" 2>/dev/null)" = active ]; }

do_start() {
  [ "${WORKER_START_APPROVED:-}" = "$NAME" ] || {
    echo "FAIL  start needs the owner's explicit approval: the runner polls the tracker and may claim queued work immediately."
    echo "INFO  after the owner agrees: WORKER_START_APPROVED=$NAME bash worker.sh start <values.json>"
    return 3
  }
  WORKER_CHECK_LIVE=1 do_check || { echo "FAIL  not starting: fix the checks above"; return 2; }
  unit_busy && die "unit $UNIT is active, transitioning or has unknown state (stop first, or use restart)"
  inner_state
  [ "$INNER_STATE" = clean ] || die "sandbox is not clean ($INNER_OUT): run worker.sh stop first"
  systemctl --user start "$UNIT" || { fail "systemctl --user start $UNIT failed"; halt_after_failed_start; return 1; }
  local i
  for i in $(seq 1 45); do
    sleep 1
    inner_state
    if unit_active && [ "$INNER_STATE" = running ]; then
      ok "runner started in $SANDBOX (unit $UNIT). It may claim queued work now. Stop: bash worker.sh stop <values.json>"
      info "not enabled at boot; reboot recovery is untested. Enable only after the owner tests it: systemctl --user enable $UNIT"
      return 0
    fi
  done
  fail "runner did not come up in 45s; inspect the service journal for details"
  halt_after_failed_start
  return 1
}

# halt_worker: stop the unit, then the runner from inside; 0 only when both
# are verified gone (unit not active, runner lock free, nothing managed).
halt_worker() {
  local out rc=0
  if unit_busy; then
    systemctl --user stop "$UNIT" && ok "unit $UNIT stopped (its ExecStop ran the in-sandbox stop)" || { fail "systemctl --user stop failed or timed out"; rc=1; }
  else info "unit $UNIT not active"; fi
  # Always verify from inside; also cleans a runner orphaned by an earlier host-side stop.
  out=$(SX_TIMEOUT=$((GRACE + 60)) sx "$LAUNCHER" stop "$GRACE" 2>&1) || rc=1
  sed 's/^/      /' <<<"$out"
  inner_state
  [ "$INNER_STATE" = clean ] || rc=1
  ! unit_busy || rc=1
  return "$rc"
}

halt_after_failed_start() {
  if halt_worker; then info "unit stopped and verified: no runner remains, nothing can claim tasks"
  else fail "could NOT verify the worker is stopped after the failed start: it may still claim tasks. Run worker.sh stop and inspect before anything else"; fi
}

do_stop() {
  load_remote_facts || return 1
  sx test -x "$LAUNCHER" || die "no launcher in the sandbox: nothing this script manages"
  if halt_worker; then
    ok "verified: no runner, no managed process, runner lock free"
    info "a task in flight at stop was interrupted; cancellation and retry behaviour on the tracker side are not verified by this script"
  else
    fail "could not verify a clean stop. Nothing was force-killed outside the verified set; inspect the sandbox (sbx exec $SANDBOX $LAUNCHER status)"
    return 1
  fi
}

# --- main ---------------------------------------------------------------------------------------

[[ ${BASH_SOURCE[0]} != "$0" ]] && return 0   # sourced (tests): functions only
[ $# -eq 2 ] || usage
ACTION=$1
case $ACTION in prepare|check|start|stop|restart) ;; *) usage ;; esac
load_values "$2"
require_tools
state_init
case $ACTION in
  prepare) do_prepare; rc=$? ;;
  check) do_check; rc=$? ;;
  start) check_sandbox >/dev/null || die "sandbox problem; run check"; load_remote_facts || exit 1; do_start; rc=$? ;;
  stop) check_sandbox stop >/dev/null || die "sandbox problem; cannot identify the worker sandbox"; do_stop; rc=$? ;;
  restart)
    [ "${WORKER_START_APPROVED:-}" = "$NAME" ] || { echo "FAIL  restart needs WORKER_START_APPROVED=$NAME (owner approval to poll the tracker)"; exit 3; }
    check_sandbox >/dev/null || die "sandbox problem; run check"
    do_stop && { load_remote_facts && do_start; }; rc=$? ;;
esac
[ "$rc" -eq 0 ] && [ "$FAILS" -gt 0 ] && rc=2
echo "$([ "$rc" -eq 0 ] && echo DONE || echo "EXIT $rc"): $ACTION $NAME ($FAILS failure(s), $WARNS warning(s))"
exit "$rc"
