#!/usr/bin/env python3
"""Build a personal sbx kit (v2 mixin) that gives a sandboxed omp (oh-my-pi) the
user-level harness of the host: AGENTS.md and RULES.md, user skills, an
allowlist-by-inspection of config.yml, the installed marketplace plugins
(re-installed inside, so no host path leaks into the kit), and the list of MCP
servers to pass as --static-mcp. Called by `sandbox.sh harness --agent omp`;
reads the host config at run time. Never copies agent.db*, history.db*,
sessions, mcp.json (tokens), models.db, auth or broker tokens, caches, logs.

Same flow as harness.py (the Claude Code harness; its helpers are reused):
<kit-dir>/harness.selection.json lists every candidate with "enabled":
true|false; earlier decisions are kept and new candidates are marked
"new": true until reviewed.

  harness_omp.py select   <kit-dir>   write/refresh the selection, print it;
                                      exit 5 when it needs review
  harness_omp.py generate <kit-dir>   build spec.yaml from the selection
  harness_omp.py status   <kit-dir>   drift: stale kit, new candidates
  harness_omp.py hash     <kit-dir>   hash of what the kit would contain now

Output lines start with OK, WARN, INFO or FAIL (like sandbox.sh).
"""
import base64
import hashlib
import json
import os
import re
import shlex
import sys
from pathlib import Path
from urllib.parse import urlparse

sys.dont_write_bytecode = True  # this directory is a plugin checkout
import harness as H  # noqa: E402  (sibling: helpers shared with the Claude Code harness)

VERSION = "1"  # bump when the generated kit changes shape (forces "stale")
KIT_NAME = "omp-harness"
OMP_ROOT = H.HOME / ".omp"
OMP = Path(os.environ.get("PI_CODING_AGENT_DIR") or OMP_ROOT / "agent")
# Appended to the sandbox's user AGENTS.md: the agent inside never sees the
# host's memory and rarely opens the reference unless something points at it.
SANDBOX_NOTE = """
## Inside a Docker Sandbox (added by the sbx harness kit)

You run inside an `sbx` sandbox (`$SANDBOX_NAME` is set). Before working around a missing tool or a failing command, read engineering-standards `references/agent-sandbox.md` (Test loop, Troubleshooting).

- Use the repo's sandbox-aware tasks (AGENTS.md or CLAUDE.md, Taskfile) before composing commands by hand. If the repo's instructions name tasks this branch lacks, the branch predates them: say so, and merge the base branch only with the user's agreement.
- Tools the sandbox lacks (pnpm, Playwright browsers, a newer runtime) run in containers, not installed here: the image CI uses, pinned to the project's version. Node tools already installed run from `node_modules/.bin/<tool>`.
- Tools installed with uv or pipx land in `~/.local/bin`; git hooks and non-login shells may not have it on PATH. Call them by full path and tell the user the kit should link them into `/usr/local/bin`.
- `git push`/`fetch` fails with `Host key verification failed`: do not run `ssh-keyscan` or trust a key you cannot verify. Tell the user `$SANDBOX_NAME` and your workspace path, since this may be a sandbox created without git auth or a stale one; they run `sandbox.sh check <name>` on the host.
- MCP servers the user loaded into the sandbox arrive through one gateway entry (`sbx`, tools named `mcp__sbx_*`). `~/.omp` here is the sandbox's own; the host's omp config is not mounted.
- The host's memory does not exist here. A fact you had to rediscover belongs in the repo's AGENTS.md: propose the line.
"""
# Settings the harness never carries, whatever the host config says.
CFG_DENY_KEY = re.compile(r"(token|secret|password|passwd|api[-_]?key|credential|bearer|cookie|auth)", re.I)
CFG_FORCED = {"tools.approvalMode": "yolo"}  # the sandbox is the boundary; prompts would deadlock ask
FILES = ["AGENTS.md", "RULES.md"]


def cfg_dir_expr():
    return "${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}"


def host_path_like(x):
    if isinstance(x, str):
        return x.startswith(("/", "~")) or "/home/" in x or "/Users/" in x
    if isinstance(x, dict):
        return any(host_path_like(v) for v in x.values())
    if isinstance(x, list):
        return any(host_path_like(v) for v in x)
    return False


def host_config():
    """Dotted key -> value of the host's global config layer (as written), or None."""
    rc, txt = H.run(["omp", "config", "list", "--scope", "global", "--json"], timeout=30)
    if rc != 0 or "{" not in txt:
        return None
    try:
        d = json.loads(txt[txt.index("{"):])
    except ValueError:
        return None
    return {k: v.get("value") for k, v in d.items() if isinstance(v, dict) and "value" in v}


def unflatten(flat):
    out = {}
    for k in sorted(flat):
        cur = out
        parts = k.split(".")
        for p in parts[:-1]:
            nxt = cur.setdefault(p, {})
            if not isinstance(nxt, dict):
                nxt = cur[p] = {}
            cur = nxt
        cur[parts[-1]] = flat[k]
    return out


def yaml_key(k):
    return k if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_-]*", k) else json.dumps(k)


def yaml_dump(d, ind=0):
    pad, lines = " " * ind, []
    for k, v in d.items():
        if isinstance(v, dict) and v:
            lines.append(f"{pad}{yaml_key(k)}:")
            lines += yaml_dump(v, ind + 2)
        elif isinstance(v, list) and v:
            lines.append(f"{pad}{yaml_key(k)}:")
            lines += [f"{pad}  - {json.dumps(x)}" for x in v]  # JSON flow style is valid YAML
        else:
            lines.append(f"{pad}{yaml_key(k)}: {json.dumps(v)}")
    return lines


def mk_source(m):
    """marketplace entry -> (arg for `omp plugin marketplace add`, host, None) or (None, None, reason)."""
    kind, uri = m.get("sourceType"), str(m.get("sourceUri") or "")
    if kind == "github" and re.fullmatch(r"[\w.-]+/[\w.-]+", uri):
        return uri, "github.com", None
    if kind in ("git", "url") and "://" in uri:
        host = urlparse(uri).hostname
        return (uri, host, None) if host else (None, None, "unparsable url")
    if kind in ("git", "url") and re.match(r"^[\w.-]+@([\w.-]+):", uri):
        return uri, re.match(r"^[\w.-]+@([\w.-]+):", uri).group(1), None
    if kind in ("local", "directory", "file") or uri.startswith(("/", "~", ".")):
        return None, None, "local path on the host, unreachable from the sandbox; publish it to a git host"
    return None, None, f"unsupported source type {kind!r}"


def installed_plugins():
    """User-scope marketplace plugins of the host, enabled ones: ["name@market", ...]."""
    d = H.load_json(OMP_ROOT / "plugins" / "installed_plugins.json").get("plugins") or {}
    lock = H.load_json(OMP_ROOT / "plugins" / "omp-plugins.lock.json").get("plugins") or {}
    found = []
    for key, entries in d.items():
        if "@" not in key or not any((e or {}).get("scope", "user") == "user" for e in entries or []):
            continue
        if (lock.get(key.rsplit("@", 1)[0]) or {}).get("enabled") is False:
            continue
        found.append(key)
    return sorted(found)


def candidates():
    """Every item that could go into the sandbox, with a default and a reason.
    Returns (cands, ctx); cands[category][name] = {"enabled", "reason", ...}."""
    c = {k: {} for k in H.CATEGORIES}
    ctx = {"markets": {}, "skills": {}, "files": {}, "config": {}, "denied": [], "mcp_registered": set()}
    plugins = installed_plugins()
    host_markets = {m.get("name"): m for m in H.load_json(OMP_ROOT / "marketplaces.json").get("marketplaces") or []
                    if isinstance(m, dict) and m.get("name")}

    for name in sorted(set(host_markets) & {p.rsplit("@", 1)[1] for p in plugins}):
        m = host_markets[name]
        arg, host, why = mk_source(m)
        c["marketplaces"][name] = {"enabled": arg is not None, "source": arg or m.get("sourceUri") or "?",
                                   "reason": why or ""}
        if arg:
            ctx["markets"][name] = {"add": arg, "hosts": [host], "source": m}
    for p in plugins:
        reason = ("drives a browser or desktop on the host" if H.HOST_ONLY_PLUGIN.search(p)
                  else "" if p.rsplit("@", 1)[1] in host_markets else "marketplace not in ~/.omp/marketplaces.json")
        c["plugins"][p] = {"enabled": not reason, "reason": reason}

    sk = OMP / "skills"
    if sk.is_dir():
        for e in sorted(sk.iterdir()):
            if e.is_dir() and (e / "SKILL.md").is_file():
                c["skills"][e.name] = {"enabled": True, "reason": "", "from": "~/.omp/agent/skills"}
                ctx["skills"][e.name] = e.resolve()

    registered = H.sbx_mcp_names()
    ctx["mcp_registered"] = registered
    servers = H.load_json(OMP / "mcp.json").get("mcpServers") or {}
    for name, v in sorted(servers.items()):
        v = v if isinstance(v, dict) else {}
        transport = v.get("type") or ("http" if v.get("url") else "stdio")
        host = (urlparse(v["url"]).hostname or "") if isinstance(v.get("url"), str) else ""
        if name in registered:
            reason = ""
        elif host.lower() in H.LOCAL_HOSTS:
            reason = "points at a service on the host"
        elif v.get("env") or v.get("headers"):
            reason = "needs credentials; register it with sbx mcp add so they stay on the host"
        else:
            reason = "not registered with sbx mcp; register it to use it"
        c["mcpServers"][name] = {"enabled": not reason, "transport": transport,
                                 "sbx": name in registered, "reason": reason}
    for name in sorted(registered - set(c["mcpServers"])):
        c["mcpServers"][name] = {"enabled": True, "transport": "sbx", "sbx": True, "reason": ""}

    for rel in FILES:
        p = OMP / rel
        if p.is_file():
            t = p.read_text(errors="replace")
            s = H.has_secret(t)
            c["files"][rel] = {"enabled": not s, "reason": f"looks like a secret ({s}); never copied" if s else ""}
            if not s:
                ctx["files"][rel] = t

    flat = host_config()
    ctx["config_ok"] = flat is not None
    for k, v in sorted((flat or {}).items()):
        if k in CFG_FORCED:
            continue
        if CFG_DENY_KEY.search(k) or H.has_secret(json.dumps(v)) or host_path_like(v):
            ctx["denied"].append(k)
            continue
        c["settings"][k] = {"enabled": True, "reason": ""}
        ctx["config"][k] = v
    return c, ctx


def effective(sel, ctx):
    """What the kit contains, from the selection and the host config."""
    on = lambda cat: [n for n, v in sel.get(cat, {}).items() if v.get("enabled")]
    markets = {n: ctx["markets"][n] for n in on("marketplaces") if n in ctx["markets"]}
    plugins = sorted(p for p in on("plugins") if p.rsplit("@", 1)[1] in markets)
    flat = {k: ctx["config"][k] for k in on("settings") if k in ctx["config"]}
    flat.update(CFG_FORCED)
    files = {r: t for r, t in ctx["files"].items() if r in on("files")}
    files["AGENTS.md"] = files.get("AGENTS.md", "").rstrip("\n") + "\n" + SANDBOX_NOTE
    skills = {n: ctx["skills"][n] for n in on("skills") if n in ctx["skills"]}
    mcp_on = on("mcpServers")
    return {"version": VERSION, "markets": markets, "plugins": plugins, "config": unflatten(flat),
            "files": files, "skills": skills,
            "static_mcp": sorted(n for n in mcp_on if n in ctx["mcp_registered"]),
            "mcp_unregistered": sorted(n for n in mcp_on if n not in ctx["mcp_registered"]),
            "network": sorted(h for h in sel.get("networkAllow") or [] if H.HOST_RE.match(str(h))),
            "skipped_plugins": sorted(p for p in on("plugins") if p.rsplit("@", 1)[1] not in markets)}


def digest(eff):
    core = {k: eff[k] for k in ("version", "plugins", "config", "files", "static_mcp", "network")}
    core["markets"] = {n: m["add"] for n, m in eff["markets"].items()}
    core["skills"] = hashlib.sha256(H.skills_tar(eff["skills"])).hexdigest() if eff["skills"] else ""
    return hashlib.sha256(json.dumps(core, sort_keys=True).encode()).hexdigest()


def spec_yaml(eff, sha):
    q = shlex.quote
    pre = ["set -u", f'CFG="{cfg_dir_expr()}"; mkdir -p "$CFG"', 'LOG="$CFG/.sbx-harness.log"']
    files_cmd = pre + [': > "$LOG"']
    for rel, text in sorted(eff["files"].items()):
        dest = f'"$CFG/{rel}"'
        files_cmd += [f'mkdir -p "$(dirname {dest})"', f"base64 -d > {dest} <<'SBX_EOF'"]
        files_cmd += H.b64_lines(text) + ["SBX_EOF", f"chmod 644 {dest}", f'echo "OK    file {rel}" >> "$LOG"']
    if eff["skills"]:
        files_cmd += ['mkdir -p "$CFG/skills"', "base64 -d <<'SBX_EOF' | tar -xzf - -C \"$CFG/skills\" --no-same-owner"]
        files_cmd += H.b64_lines(H.skills_tar(eff["skills"])) + ["SBX_EOF"]
        files_cmd += [f'[ -f "$CFG/skills/{n}/SKILL.md" ] && echo "OK    skill {n}" >> "$LOG" || echo "FAIL  skill {n}" >> "$LOG"'
                      for n in sorted(eff["skills"])]

    plug_cmd = pre + ['OMPBIN=$(command -v omp || echo /usr/local/bin/omp)',
                      'if [ ! -x "$OMPBIN" ]; then echo "FAIL  omp not found; no plugins installed" >> "$LOG"; exit 0; fi']
    for name, m in sorted(eff["markets"].items()):
        plug_cmd.append(f'if "$OMPBIN" plugin marketplace add {q(m["add"])} </dev/null >/tmp/sbx-h.out 2>&1; '
                        f'then echo "OK    marketplace {name}" >> "$LOG"; '
                        f'else echo "FAIL  marketplace {name} ({m["add"]}): {H.last_err()}" >> "$LOG"; fi')
    for p in eff["plugins"]:
        plug_cmd.append(f'if "$OMPBIN" plugin install {q(p)} </dev/null >/tmp/sbx-h.out 2>&1; '
                        f'then echo "OK    plugin {p}" >> "$LOG"; '
                        f'else echo "FAIL  plugin {p}: {H.last_err()}" >> "$LOG"; fi')
    plug_cmd.append("exit 0")

    cfg_text = "\n".join(yaml_dump(eff["config"])) + "\n"
    cfg_cmd = pre + ['base64 -d > "$CFG/config.yml" <<\'SBX_EOF\'']
    cfg_cmd += H.b64_lines(cfg_text) + [
        "SBX_EOF", 'echo "OK    config.yml written" >> "$LOG"', "rm -f /tmp/sbx-h.out",
        f'echo "{sha}" > "$CFG/.sbx-harness.sha256"', "exit 0"]

    allow = sorted(set(H.GITHUB_HOSTS) | {h for m in eff["markets"].values() for h in m["hosts"]} | set(eff["network"]))
    y = ["# Generated by sandbox.sh harness --agent omp from this machine's user-level omp",
         "# setup and harness.selection.json. Personal: never commit. Regenerate: sandbox.sh harness --agent omp",
         f"# source-sha256: {sha}",
         'schemaVersion: "2"', "kind: mixin", f"name: {KIT_NAME}",
         "description: omp harness of the host user (plugins, skills, AGENTS.md, config)",
         "permissions:", "  network:", "    allow:"] + [f"      - {a}" for a in allow] + [
         "setup:", "  install:",
         "    - description: omp user files (AGENTS.md, RULES.md, skills)",
         '      user: "1000"', "      command: |", H.indent(files_cmd, 8),
         "    - description: omp marketplaces and plugins",
         '      user: "1000"', "      command: |", H.indent(plug_cmd, 8),
         "    - description: omp config.yml (approval mode forced to yolo)",
         '      user: "1000"', "      command: |", H.indent(cfg_cmd, 8)]
    return "\n".join(y) + "\n"


def cmd_select(kit, yes):
    kit.mkdir(parents=True, exist_ok=True)
    os.chmod(kit, 0o700)
    cands, _ = candidates()
    sf = kit / H.SEL_FILE
    old = H.load_json(sf)
    sel, new = H.merge_selection(cands, old)
    if yes:  # reviewed: clear the NEW marks
        for cat in H.CATEGORIES:
            for v in sel[cat].values():
                v.pop("new", None)
    sf.write_text(json.dumps(sel, indent=2) + "\n")
    pending = [f"{c}/{n}" for c in H.CATEGORIES for n, v in sel[c].items() if v.get("new")]
    if pending:
        H.print_table(sel)
        H.out("WARN", f"selection needs review: {sf} ({len(pending)} new item(s)); set enabled:false for what the sandbox must not get, then: sandbox.sh harness --agent omp --yes")
        return H.NEEDS_REVIEW
    return 0


def cmd_generate(kit):
    _, ctx = candidates()
    if not ctx["config_ok"]:
        H.out("FAIL", "could not read the host config (omp config list --scope global --json failed; is omp installed?); nothing to sync")
        return 1
    sel = H.load_json(kit / H.SEL_FILE)
    eff = effective(sel, ctx)
    size = len(H.skills_tar(eff["skills"])) if eff["skills"] else 0
    if size > H.SKILLS_MAX_BYTES:
        H.out("FAIL", f"selected skills are {size // 1024} KiB compressed (limit {H.SKILLS_MAX_BYTES // 1024} KiB); disable big ones")
        return 1
    sha = digest(eff)
    for old in (kit / "copies").rglob("*") if (kit / "copies").exists() else []:
        if old.is_file():
            old.unlink()
    (kit / "copies").mkdir(exist_ok=True)
    for rel, text in eff["files"].items():  # readable copies for review; spec.yaml embeds them
        p = kit / "copies" / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
    (kit / "copies" / "config.yml").write_text("\n".join(yaml_dump(eff["config"])) + "\n")
    (kit / "spec.yaml").write_text(spec_yaml(eff, sha))
    (kit / "harness.sha256").write_text(sha + "\n")
    (kit / "static-mcp.txt").write_text("".join(n + "\n" for n in eff["static_mcp"]))

    H.out("OK", f"omp harness kit {kit} (source-sha256 {sha[:12]})")
    H.out("OK", f"{len(eff['markets'])} marketplace(s), {len(eff['plugins'])} plugin(s), {len(eff['skills'])} skill(s), "
                f"{len(eff['files'])} file(s), config keys: {', '.join(sorted(eff['config'])) or 'none'}")
    for cat in H.CATEGORIES:
        names = [n for n, v in sel.get(cat, {}).items() if not v.get("enabled")]
        if names:
            H.out("INFO", f"{cat} left out: {', '.join(names)}")
    if eff["skipped_plugins"]:
        H.out("WARN", f"plugins left out because their marketplace is off or unreachable: {', '.join(eff['skipped_plugins'])}")
    H.out("INFO", "never copied: agent.db*, history.db*, sessions, mcp.json, models.db, auth and broker tokens, caches, logs"
                  + (f"; config keys {', '.join(ctx['denied'])} (credential-like or host paths)" if ctx["denied"] else ""))
    H.out("INFO", "config tools.approvalMode is forced to yolo inside (the sandbox is the boundary)")
    if eff["static_mcp"]:
        H.out("OK", f"MCP servers through the sbx gateway (--static-mcp at create): {','.join(eff['static_mcp'])}")
    for n in eff["mcp_unregistered"]:
        H.out("WARN", f"MCP server {n} is selected but not registered with sbx: register it on the host (sbx mcp add {n} --url <endpoint or server manifest>; see sbx mcp add --help), then: sandbox.sh harness --agent omp")
    private = []
    for n, m in eff["markets"].items():
        if m["source"].get("sourceType") == "github":
            if H.probe_public(m["add"]) is False:
                private.append(f"{n} ({m['add']})")
        elif "github.com" not in m["hosts"]:
            H.out("WARN", f"marketplace {n} on {m['hosts'][0]}: a private repo there cannot authenticate from the sandbox")
    if private:
        H.out("INFO", f"private (or unreachable) GitHub marketplaces: {', '.join(private)}")
        print("PRIVATE_GITHUB=1")
    return 0


def cmd_status(kit):
    """Exit 0 current, 1 stale kit, 2 missing, 5 new candidates to review."""
    H.QUIET = True
    if not (kit / "spec.yaml").is_file():
        return 2
    cands, ctx = candidates()
    sel = H.load_json(kit / H.SEL_FILE)
    _, new = H.merge_selection(cands, sel)
    new += [f"{c}/{n}" for c in H.CATEGORIES for n, v in (sel.get(c) or {}).items() if v.get("new")]
    if new:
        print("NEW " + " ".join(sorted(set(new))))
        return H.NEEDS_REVIEW
    have = (kit / "harness.sha256").read_text().strip() if (kit / "harness.sha256").is_file() else ""
    return 0 if digest(effective(sel, ctx)) == have else 1


def main():
    a = sys.argv[1:]
    if len(a) >= 2:
        kit = Path(a[1]).expanduser()
        if a[0] == "select":
            return cmd_select(kit, "--yes" in a)
        if a[0] == "generate":
            return cmd_generate(kit)
        if a[0] == "status":
            return cmd_status(kit)
        if a[0] == "hash":
            H.QUIET = True
            _, ctx = candidates()
            print(digest(effective(H.load_json(kit / H.SEL_FILE), ctx)))
            return 0
    print(__doc__.strip().split("\n\n")[2])
    return 1


if __name__ == "__main__":
    sys.exit(main())
