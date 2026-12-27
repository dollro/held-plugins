#!/usr/bin/env python3
"""Data handling for worker.sh: values validation and JSON/YAML generation.

Everything here treats its inputs as data. Nothing is evaluated, and the
values file is never sourced. Output lines of the `mcp` subcommand start with
OK, WARN, FAIL or INFO like worker.sh.
"""
import json
import math
import os
import re
import shutil
import sys
import time
import urllib.parse

CONTROL = re.compile(r"[\x00-\x1f\x7f]")
SANDBOX_RX = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$")
NAME_RX = re.compile(r"^[a-z][a-z0-9-]{0,30}$")
MODEL_RX = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,100}$")
HOST_RX = re.compile(r"^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$")
EMAIL_RX = re.compile(r"^[^\s<>@]+@[^\s<>@]+$")
VERSION_RX = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
SENTINEL = "# managed by agent-worker"


def die(msg):
    print(f"values: {msg}", file=sys.stderr)
    sys.exit(1)


def text(obj, key, where, maxlen=512):
    value = obj.get(key)
    if not isinstance(value, str) or not value or len(value) > maxlen:
        die(f"{where}.{key} must be a non-empty string up to {maxlen} characters")
    if CONTROL.search(value):
        die(f"{where}.{key} must not contain control characters")
    return value


def abs_path(obj, key, where):
    value = text(obj, key, where, 4096)
    if not value.startswith("/") or "/../" in value + "/" or value.endswith("/.."):
        die(f"{where}.{key} must be an absolute path without '..' segments")
    return os.path.normpath(value)


def matching(obj, key, where, rx, what):
    value = text(obj, key, where, 200)
    if not rx.match(value):
        die(f"{where}.{key} must be {what}")
    return value


def cmd_values(path):
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as exc:
        die(f"cannot read {path}: {exc}")
    if not isinstance(data, dict):
        die("values file must be a JSON object")
    gw, wk = data.get("gateway"), data.get("worker")
    if not isinstance(gw, dict) or not isinstance(wk, dict):
        die("top-level 'gateway' and 'worker' objects are required")
    port = gw.get("port")
    if isinstance(port, bool) or not isinstance(port, int) or not 1024 <= port <= 65535:
        die("gateway.port must be an integer from 1024 to 65535")
    version = matching(gw, "version", "gateway", VERSION_RX, "x.y.z")
    gw_key = abs_path(gw, "client_key_file", "gateway")
    name = matching(wk, "name", "worker", NAME_RX, "lowercase letters, digits and '-', starting with a letter (31 characters at most)")
    sandbox = matching(wk, "sandbox", "worker", SANDBOX_RX, "an sbx sandbox name (letters, digits, '.', '_', '-')")
    workspace = abs_path(wk, "workspace", "worker")
    tracker_key = abs_path(wk, "tracker_key_file", "worker")
    raw = text(wk, "tracker_url", "worker", 300)
    if re.search(r"\s", raw):
        die("worker.tracker_url must not contain whitespace")
    try:
        parsed = urllib.parse.urlsplit(raw)
        host = parsed.hostname or ""
        tport = parsed.port
    except ValueError:
        die("worker.tracker_url is malformed or has an invalid port")
    if parsed.scheme not in ("https", "http") or not HOST_RX.match(host) or parsed.username or parsed.password or parsed.query or parsed.fragment:
        die("worker.tracker_url must be http(s)://host[:port][/base] without credentials, query or fragment")
    if parsed.scheme == "http" and host != "host.docker.internal":
        die("worker.tracker_url must use https (plain http only for host.docker.internal)")
    url = raw.rstrip("/")
    tport = tport or (443 if parsed.scheme == "https" else 80)
    author = text(wk, "git_author_name", "worker", 100)
    email = matching(wk, "git_author_email", "worker", EMAIL_RX, "an email address")
    main = matching(wk, "main_model", "worker", MODEL_RX, "a model id")
    small = matching(wk, "small_model", "worker", MODEL_RX, "a model id")
    cost, duration, timeout = wk.get("max_cost_usd"), wk.get("max_time_minutes"), wk.get("timeout_minutes")
    if isinstance(cost, bool) or not isinstance(cost, (int, float)) or not 0.01 <= cost <= 10000 or not math.isfinite(cost):
        die("worker.max_cost_usd must be a number between 0.01 and 10000")
    if any(isinstance(n, bool) or not isinstance(n, int) for n in (duration, timeout)) or not 1 <= duration < timeout <= 10080:
        die("worker time limits must be integer minutes: 1 <= max_time_minutes < timeout_minutes <= 10080")
    fields = [str(port), version, gw_key, name, sandbox, workspace, url, host, str(tport),
              tracker_key, author, email, main, small, str(cost), str(duration), str(timeout), "END"]
    sys.stdout.write("".join(f + "\0" for f in fields))


def cmd_sandbox_info(name, workspace):
    try:
        data = json.load(sys.stdin)
    except ValueError:
        sys.exit(1)
    boxes = data.get("sandboxes") or []
    found = [b for b in boxes if b.get("name") == name]
    if not found:
        sys.exit(1)
    box = found[0]
    spaces = box.get("workspaces") or []
    print(f"agent={box.get('agent', '')}")
    print("mounted=" + ("unknown" if not spaces else "yes" if workspace in spaces else "no"))
    others = [b.get("name", "") for b in boxes if b.get("name") != name and workspace in (b.get("workspaces") or [])]
    print("others=" + ",".join(others))


def cmd_runner_json(url, cwd, cost, duration, timeout):
    sys.stdout.write(json.dumps({
        "url": url,
        "agent": "omp",
        "cwd": cwd,
        "concurrency": 1,
        "timeoutMs": int(timeout) * 60000,
        "args": ["--max-time", f"{duration}m", "--max-cost", cost],
    }, indent=2) + "\n")


def parse_json_arg(raw, kind):
    try:
        value = json.loads(raw) if raw.strip() else kind()
    except ValueError:
        die("cannot parse current omp setting")
    if not isinstance(value, kind):
        value = kind()
    return value


def roles_wanted(main, small):
    return {"default": f"fleet/{main}", "slow": f"fleet/{main}", "plan": f"fleet/{main}",
            "smol": f"fleet/{small}", "judge": f"fleet/{small}"}


def cmd_roles(mode, current_raw, main, small):
    # `omp config get modelRoles --json` answers {"key":..., "value": {...}}
    cur = parse_json_arg(current_raw, dict).get("value") or {}
    want = roles_wanted(main, small)
    if mode == "check":
        bad = [k for k, v in want.items() if cur.get(k) != v]
        print(",".join(bad))
        sys.exit(1 if bad else 0)
    for k, v in want.items():
        if k in cur and cur[k] != v:
            print(f"INFO  model role {k}: {cur[k]} -> {v}", file=sys.stderr)
    cur.update(want)
    print(json.dumps(cur, separators=(",", ":")))


def cmd_enabled(mode, current_raw):
    cur = parse_json_arg(current_raw, dict).get("value") or []
    if not isinstance(cur, list):
        cur = []
    if mode == "check":
        sys.exit(0 if "fleet/*" in cur else 1)
    if "fleet/*" not in cur:
        cur.append("fleet/*")
    print(json.dumps(cur, separators=(",", ":")))


def cmd_models_yml(name, port, home, main, small):
    lines = [
        f"{SENTINEL} ({name}); rerun worker.sh prepare instead of editing",
        "providers:",
        "  fleet:",
        f"    baseUrl: http://host.docker.internal:{port}",
        "    api: anthropic-messages",
        "    auth: apiKey",
        "    authHeader: true",
        f'    apiKey: "!cat {home}/.config/omp-worker/gateway.key"',
        "    models:",
    ]
    for model in dict.fromkeys([main, small]):
        lines.append(f"      - id: {model}")
        if "haiku-4-5" in model:
            lines.append("        maxTokens: 64000")  # upstream rejects omp's inferred 65536
    sys.stdout.write("\n".join(lines) + "\n")


def say(kind, msg):
    print(f"{kind:<5} {msg}")


def atomic_write(path, payload, mode):
    tmp = f"{path}.tmp.{os.getpid()}"
    fd = os.open(tmp, os.O_CREAT | os.O_EXCL | os.O_WRONLY, mode)
    with os.fdopen(fd, "w") as fh:
        fh.write(payload)
    os.chmod(tmp, mode)  # the caller's umask must not hide the file from the sandbox user
    os.replace(tmp, path)


def cmd_mcp(mode, path, name, url, consent, backup_dir):
    """Project .mcp.json: create if absent; never overwrite; fail closed on a collision."""
    want = {"type": "http", "url": url + "/mcp", "headers": {
        "Authorization": "Bearer ${ITSAPLAN_API_KEY}",
        "X-Itsaplan-Run-Id": "${ITSAPLAN_RUN_ID}"}}
    snippet = json.dumps({"mcpServers": {name: want}}, indent=2)
    if os.path.islink(path):
        say("FAIL", f"{path} is a symlink; not touching it. Merge this server yourself:\n{snippet}")
        sys.exit(4)
    if not os.path.exists(path):
        if mode == "check":
            say("FAIL", f"{path} does not exist; run prepare")
            sys.exit(2)
        atomic_write(path, json.dumps({"mcpServers": {name: want}}, indent=2) + "\n", 0o644)
        say("OK", f"created {path} with server '{name}' (key and run id come from the runner's environment)")
        return
    try:
        with open(path, encoding="utf-8") as fh:
            current = json.load(fh)
        if not isinstance(current, dict):
            raise ValueError("MCP config is not an object")
        servers = current.get("mcpServers", {})
        if not isinstance(servers, dict):
            raise ValueError("mcpServers is not an object")
    except (OSError, ValueError) as exc:
        say("FAIL", f"{path} is not a usable MCP config ({exc}); not touching it. Needed server:\n{snippet}")
        sys.exit(4)
    same = [k for k, v in servers.items() if v == want]
    if same:
        say("OK", f"{path} already has the worker's tracker server ('{same[0]}')")
        return
    if name in servers:
        say("FAIL", f"{path} already defines a different server '{name}'; not overwriting. Resolve by hand (or set WORKER_MCP_NAME to another name). Needed entry:\n{snippet}")
        sys.exit(4)
    if mode == "check":
        say("FAIL", f"{path} has no server for the worker's tracker")
        sys.exit(2)
    if consent != "1":
        say("INFO", f"{path} exists. To add the tracker server rerun prepare with WORKER_MCP_MERGE=1 (a backup is kept), or add it yourself:\n{snippet}")
        sys.exit(4)
    os.makedirs(backup_dir, mode=0o700, exist_ok=True)
    backup = os.path.join(backup_dir, f"mcp.json.bak-{time.strftime('%Y%m%d%H%M%S')}")
    shutil.copy2(path, backup)
    os.chmod(backup, 0o600)
    servers[name] = want
    current["mcpServers"] = servers
    atomic_write(path, json.dumps(current, indent=2) + "\n", os.stat(path).st_mode & 0o777)
    say("OK", f"added server '{name}' to {path}; previous file kept at {backup}")


def main(argv):
    cmds = {
        "values": (cmd_values, 1), "sandbox-info": (cmd_sandbox_info, 2), "runner-json": (cmd_runner_json, 5),
        "roles": (cmd_roles, 4), "enabled": (cmd_enabled, 2), "models-yml": (cmd_models_yml, 5),
        "mcp": (cmd_mcp, 6),
    }
    if len(argv) < 2 or argv[1] not in cmds or len(argv) - 2 != cmds[argv[1]][1]:
        print("usage: worker_lib.py <values|sandbox-info|runner-json|roles|enabled|models-yml|mcp> ...", file=sys.stderr)
        return 64
    cmds[argv[1]][0](*argv[2:])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
