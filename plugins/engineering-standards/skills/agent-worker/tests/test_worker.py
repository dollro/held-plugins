"""Isolated tests for worker configuration and managed shutdown."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import select
import socket
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "scripts" / "worker_lib.py"
LAUNCHER = ROOT / "templates" / "omp-worker.sh"
WORKER = ROOT / "scripts" / "worker.sh"
GATEWAY = ROOT / "scripts" / "gateway.sh"


def run(*args, **kwargs):
    return subprocess.run(args, text=True, capture_output=True, **kwargs)


class WorkerConfigTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def lib(self, *args):
        return run("python3", str(LIB), *map(str, args))

    def test_invalid_values_are_rejected_without_traceback(self):
        values = self.root / "values.json"
        values.write_text("[]")
        result = self.lib("values", values)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("values file must be a JSON object", result.stderr)
        self.assertNotIn("Traceback", result.stderr)

    def test_tracker_prefix_and_credentials_are_preserved_safely(self):
        values = json.loads((ROOT / "templates" / "values.example.json").read_text())
        path = self.root / "values.json"
        path.write_text(json.dumps(values))
        result = self.lib("values", path)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("https://tracker.example.com/api", result.stdout.split("\0"))
        values["worker"]["tracker_url"] = "https://user:secret@tracker.example.com/api"
        path.write_text(json.dumps(values))
        result = self.lib("values", path)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("secret", result.stdout + result.stderr)
        values["worker"]["tracker_url"] = "https://[invalid"
        path.write_text(json.dumps(values))
        result = self.lib("values", path)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("Traceback", result.stderr)

    def test_worker_budgets_are_enforced_and_rendered(self):
        values = json.loads((ROOT / "templates" / "values.example.json").read_text())
        path = self.root / "values.json"
        for cost, duration, timeout in ((0, 5, 6), (1, 5, 5), (1, True, 6)):
            with self.subTest(cost=cost, duration=duration, timeout=timeout):
                values["worker"].update(max_cost_usd=cost, max_time_minutes=duration, timeout_minutes=timeout)
                path.write_text(json.dumps(values))
                self.assertNotEqual(self.lib("values", path).returncode, 0)
        result = self.lib("runner-json", "https://tracker.example.com/api", "/tmp/work", "1.5", "12", "15")
        self.assertEqual(result.returncode, 0, result.stderr)
        runner = json.loads(result.stdout)
        self.assertEqual(runner["timeoutMs"], 900000)
        self.assertEqual(runner["args"], ["--max-time", "12m", "--max-cost", "1.5"])

    def test_existing_mcp_config_requires_consent_and_preserves_servers(self):
        path = self.root / ".mcp.json"
        before = '{"mcpServers":{"other":{"command":"example"}}}\n'
        path.write_text(before)
        args = ("mcp", "prepare", path, "plan", "https://tracker.example.com/api")
        refused = self.lib(*args, "0", self.root / "backups")
        self.assertEqual(refused.returncode, 4, refused.stdout + refused.stderr)
        self.assertEqual(path.read_text(), before)
        accepted = self.lib(*args, "1", self.root / "backups")
        self.assertEqual(accepted.returncode, 0, accepted.stdout + accepted.stderr)
        result = json.loads(path.read_text())["mcpServers"]
        self.assertEqual(result["other"], {"command": "example"})
        self.assertEqual(result["plan"]["url"], "https://tracker.example.com/api/mcp")
        self.assertEqual(result["plan"]["headers"]["Authorization"], "Bearer ${ITSAPLAN_API_KEY}")
        backups = list((self.root / "backups").iterdir())
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_text(), before)
        self.assertEqual(backups[0].stat().st_mode & 0o777, 0o600)

    def test_mcp_array_and_name_collision_are_left_untouched(self):
        path = self.root / ".mcp.json"
        for original in ('[]', '{"mcpServers":{"plan":{"command":"unrelated"}}}'):
            with self.subTest(original=original):
                path.write_text(original)
                result = self.lib("mcp", "prepare", path, "plan", "https://tracker.example.com/api", "1", self.root / "backups")
                self.assertEqual(result.returncode, 4, result.stdout + result.stderr)
                self.assertEqual(path.read_text(), original)
                self.assertNotIn("Traceback", result.stderr)

    def test_gateway_install_does_not_change_an_unmanaged_install(self):
        config_dir = self.root / "config"
        auth_dir = self.root / "data" / "auth"
        config_dir.mkdir()
        auth_dir.mkdir(parents=True)
        auth_dir.chmod(0o755)
        config = config_dir / "config.yaml"
        config.write_text("unmanaged: true\n")
        values = json.loads((ROOT / "templates" / "values.example.json").read_text())
        values["gateway"]["client_key_file"] = str(self.root / "key")
        path = self.root / "values.json"
        path.write_text(json.dumps(values))
        env = dict(os.environ, GATEWAY_UNIT_DIR=str(self.root / "units"),
                   GATEWAY_CONFIG_DIR=str(config_dir), GATEWAY_DATA_DIR=str(self.root / "data"))
        result = run("bash", str(GATEWAY), "install", str(path), env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(config.read_text(), "unmanaged: true\n")
        self.assertEqual(auth_dir.stat().st_mode & 0o777, 0o755)

    def test_gateway_stop_refuses_unmanaged_service(self):
        unit_dir = self.root / "unit"
        unit_dir.mkdir()
        unit = unit_dir / "cliproxyapi.service"
        unit.write_text("[Service]\nExecStart=/bin/true\n")
        values = json.loads((ROOT / "templates" / "values.example.json").read_text())
        values["gateway"]["client_key_file"] = str(self.root / "key")
        path = self.root / "values.json"
        path.write_text(json.dumps(values))
        env = dict(os.environ, GATEWAY_UNIT_DIR=str(unit_dir),
                   GATEWAY_CONFIG_DIR=str(self.root / "config"), GATEWAY_DATA_DIR=str(self.root / "data"))
        result = run("bash", str(GATEWAY), "stop", str(path), env=env)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to stop an unrelated service", result.stdout + result.stderr)
        self.assertEqual(unit.read_text(), "[Service]\nExecStart=/bin/true\n")


class WorkerShutdownTests(unittest.TestCase):
    def test_stop_reaps_managed_runner_but_not_unrelated_process(self):
        with tempfile.TemporaryDirectory() as root:
            home = Path(root)
            cfg = home / ".config" / "omp-worker"
            cfg.mkdir(parents=True)
            cli = home / "runner.js"
            cli.write_text("process.on('SIGTERM', () => process.exit(0)); setInterval(() => {}, 1000); console.log('READY');\n")
            values = {"name": "atlas1", "cwd": root, "url": "https://tracker.example.com/api",
                      "cli": str(cli), "instance-id": "123456789abcdef0", "tracker.key": "test-token",
                      "cli.sha512": hashlib.sha512(cli.read_bytes()).hexdigest(), "runner.json": "{}"}
            for name, value in values.items():
                (cfg / name).write_text(value + "\n")
            env = dict(os.environ, HOME=root)
            unrelated = subprocess.Popen(["sleep", "30"])
            worker = subprocess.Popen(["sh", str(LAUNCHER), "run"], env=env,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                ready, _, _ = select.select([worker.stdout], [], [], 10)
                self.assertTrue(ready, "runner did not report readiness")
                self.assertEqual(worker.stdout.readline().strip(), "READY")
                status = run("sh", str(LAUNCHER), "status", env=env)
                self.assertEqual(status.returncode, 0, status.stdout + status.stderr)
                stopped = run("sh", str(LAUNCHER), "stop", "2", env=env, timeout=15)
                self.assertEqual(stopped.returncode, 0, stopped.stdout + stopped.stderr)
                worker.wait(timeout=5)
                self.assertIsNone(unrelated.poll())
                self.assertEqual(run("sh", str(LAUNCHER), "status", env=env).returncode, 1)
            finally:
                if worker.poll() is None:
                    worker.terminate()
                    worker.wait(timeout=5)
                unrelated.terminate()
                unrelated.wait(timeout=5)
                if worker.stdout:
                    worker.stdout.close()
                if worker.stderr:
                    worker.stderr.close()


class WorkerHostFunctionTests(unittest.TestCase):
    """worker.sh sourced with every external command replaced by a stub."""

    def bash(self, body, **env):
        script = f'source "{WORKER}"\n' + body
        return run("bash", "-c", script, env=dict(os.environ, **env))

    def test_failed_start_stops_unit_and_fails_closed_if_unverified(self):
        stubs = (
            'LOG=""; WARNS=0; FAILS=0; GRACE=1; UNIT=u.service; LAUNCHER=l; SANDBOX=s\n'
            'systemctl() { echo "systemctl $*" >&2; [ "$2" = stop ] && STATE_UNIT=${STUCK:-inactive}; [ "$2" = show ] && echo "$STATE_UNIT"; return 0; }\n'
            'sx() { echo "sx $*" >&2; return "${STOP_RC:-0}"; }\n'
            'inner_state() { INNER_STATE=${INNER:-clean}; INNER_OUT=x; }\n'
        )
        good = self.bash(stubs + 'STATE_UNIT=active halt_after_failed_start', INNER="clean")
        self.assertIn("systemctl --user stop u.service", good.stderr)
        self.assertIn("nothing can claim tasks", good.stdout)
        bad = self.bash(stubs + 'STATE_UNIT=active INNER=running halt_after_failed_start')
        stuck = self.bash(stubs + 'STATE_UNIT=active STUCK=active halt_after_failed_start')
        self.assertIn("could NOT verify", stuck.stdout)
        self.assertIn("could NOT verify", bad.stdout)

    def test_config_get_refuses_failed_empty_or_invalid_answers(self):
        for answer, rc in (("", 0), ("not json", 0), ('{"key":"k"}', 0), ('{"value":[1]}', 0), ('{"value":{}}', 1)):
            with self.subTest(answer=answer, rc=rc):
                result = self.bash(f'FAILS=0\nsx() {{ printf %s \'{answer}\'; return {rc}; }}\nconfig_get modelRoles dict; echo "rc=$?"')
                self.assertIn("rc=1", result.stdout)
        ok = self.bash('FAILS=0\nsx() { printf %s \'{"value":{"a":"b"}}\'; }\nconfig_get modelRoles dict; echo "rc=$? $CONFIG_JSON"')
        self.assertIn('rc=0 {"value":{"a":"b"}}', ok.stdout)

    def test_interrupted_prepare_checks_the_actual_runner_lock(self):
        with tempfile.TemporaryDirectory() as root:
            lock = Path(root) / "runner.lock"
            lock.touch()
            script = 'NAME=unique-test-worker; CFG="$TEST_CFG"\nsx() { "$@"; }\norphan_state; echo "$ORPHAN_STATE"'
            self.assertEqual(self.bash(script, TEST_CFG=root).stdout.strip(), "clean")
            with lock.open("a") as holder:
                fcntl.flock(holder, fcntl.LOCK_EX | fcntl.LOCK_NB)
                self.assertEqual(self.bash(script, TEST_CFG=root).stdout.strip(), "runner lock held")

    def test_unknown_unit_state_is_not_treated_as_stopped(self):
        result = self.bash('unit_state() { return 1; }\nunit_busy; echo "rc=$?"')
        self.assertIn("rc=0", result.stdout)

    def test_unit_never_embeds_callers_ssh_socket(self):
        with tempfile.TemporaryDirectory() as root:
            ephemeral = Path(root) / "agent.1234"
            stable = Path(root) / "openssh_agent"
            with socket.socket(socket.AF_UNIX) as session_sock, socket.socket(socket.AF_UNIX) as service_sock:
                session_sock.bind(str(ephemeral))
                result = self.bash("detect_ssh_sock; echo rc=$?", SSH_AUTH_SOCK=str(ephemeral), XDG_RUNTIME_DIR=root)
                self.assertIn("rc=1", result.stdout)
                self.assertNotIn(str(ephemeral), result.stdout)
                service_sock.bind(str(stable))
                result = self.bash("detect_ssh_sock; echo rc=$?", SSH_AUTH_SOCK=str(ephemeral), XDG_RUNTIME_DIR=root)
                self.assertIn(str(stable), result.stdout)
                self.assertNotIn(str(ephemeral), result.stdout)

    def test_gateway_identity_requires_active_unit_and_verify_owner(self):
        with tempfile.TemporaryDirectory() as root:
            fake = Path(root) / "gateway.sh"
            fake.write_text('[ "$1" = verify-owner ] && [ "$2" = vals.json ] && exit "${OWNER_RC:-0}"; exit 9\n')
            stubs = (f'GATEWAY_SH={fake}; VALUES_FILE=vals.json; GATEWAY_UNIT=g.service; GW_PORT=1; FAILS=0\n'
                     'systemctl() { echo "${ACTIVE:-active}"; }\n')
            probe = stubs + "gateway_identity_ok >/dev/null; echo rc=$?"
            self.assertIn("rc=0", self.bash(probe).stdout)
            # a 401-answering impostor is not enough: ownership failure or inactive unit refuses
            self.assertIn("rc=1", self.bash(probe, OWNER_RC="2").stdout)
            self.assertIn("rc=1", self.bash(probe, ACTIVE="inactive").stdout)


class LauncherLockTests(unittest.TestCase):
    def prepare(self, root):
        cfg = Path(root) / ".config" / "omp-worker"
        cfg.mkdir(parents=True)
        cli = Path(root) / "runner.js"
        cli.write_text("console.log('READY');\n")
        values = {"name": "w", "cwd": root, "url": "https://t.example.com/api", "cli": str(cli),
                  "instance-id": "0123456789abcdef", "tracker.key": "tok",
                  "cli.sha512": hashlib.sha512(cli.read_bytes()).hexdigest(), "runner.json": "{}"}
        for name, value in values.items():
            (cfg / name).write_text(value + "\n")
        return cfg

    def test_start_waits_out_a_status_probe_but_not_a_real_holder(self):
        with tempfile.TemporaryDirectory() as root:
            cfg = self.prepare(root)
            lock = cfg / "runner.lock"
            lock.touch()
            env = dict(os.environ, HOME=root, OMP_WORKER_LOCK_WAIT="3")
            probe = subprocess.Popen(["flock", str(lock), "sleep", "1"])
            try:
                started = run("sh", str(LAUNCHER), "run", env=env, timeout=15)
                self.assertEqual(started.returncode, 0, started.stderr)
                self.assertIn("READY", started.stdout)
            finally:
                probe.wait(timeout=5)
            holder = subprocess.Popen(["flock", str(lock), "sleep", "5"])
            try:
                refused = run("sh", str(LAUNCHER), "run", env=dict(env, OMP_WORKER_LOCK_WAIT="1"), timeout=15)
                self.assertEqual(refused.returncode, 75)
            finally:
                holder.terminate()
                holder.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
