"""Isolated security tests for scripts/gateway.sh (no real service, key or network)."""
import hashlib
import http.server
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import threading
import unittest

GATEWAY = Path(__file__).resolve().parents[1] / "scripts" / "gateway.sh"
KEY = "k" * 40
MARKER = "# managed-by: agent-worker gateway.sh"


def elf_header():
    machine = b"\x3e\x00" if platform.machine() in ("x86_64", "AMD64") else b"\xb7\x00"
    return b"\x7fELF\x02\x01\x01" + b"\x00" * 9 + b"\x02\x00" + machine + b"\x00" * 24


class Listener(http.server.ThreadingHTTPServer):
    def __init__(self):
        self.seen = []
        outer = self

        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                outer.seen.append(self.headers.get("Authorization"))
                self.send_response(401)
                self.end_headers()

            do_POST = do_GET

            def log_message(self, *a):
                pass

        super().__init__(("127.0.0.1", 0), H)


@unittest.skipUnless(platform.system() == "Linux" and os.getuid() != 0, "Linux, non-root only")
class GatewaySecurityTests(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.root = Path(t.name)
        self.home = self.root / "home"
        self.data = self.root / "data"
        self.cfg = self.root / "cfg"
        self.unit = self.home / ".config/systemd/user"
        self.bin = self.root / "fakebin"
        for d in (self.home, self.data / "auth", self.cfg, self.unit, self.bin):
            d.mkdir(parents=True, mode=0o700, exist_ok=True)
        self.server = Listener()
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.key_file = self.root / "client.key"
        self.key_file.write_text(KEY + "\n")
        self.key_file.chmod(0o600)
        (self.unit / "cliproxyapi.service").write_text(MARKER + "\n")
        self.values = self.root / "values.json"
        self.values.write_text(json.dumps({"gateway": {
            "port": self.port, "version": "8.1.38", "client_key_file": str(self.key_file)}}))
        self.rel = self.data / "releases/8.1.38"
        self.rel.mkdir(parents=True, mode=0o700)
        self.invoked = self.root / "invoked"

    def install_binary(self, good):
        exe = self.rel / "cli-proxy-api"
        exe.write_bytes(elf_header() + f"\n#!/bin/sh\ntouch {self.invoked}\n".encode())
        exe.chmod(0o700)
        digest = hashlib.sha256(exe.read_bytes()).hexdigest() if good else "0" * 64
        (self.rel / "binary.sha256").write_text(f"{digest}  cli-proxy-api\n")

    def fake(self, name, body):
        p = self.bin / name
        p.write_text("#!/bin/sh\n" + body)
        p.chmod(0o700)

    def run_gw(self, action, **extra_env):
        env = dict(os.environ, HOME=str(self.home), PATH=f"{self.bin}:{os.environ['PATH']}",
                   GATEWAY_DATA_DIR=str(self.data), GATEWAY_CONFIG_DIR=str(self.cfg),
                   GATEWAY_UNIT_DIR=str(self.unit), XDG_CONFIG_HOME=str(self.home / ".config"), **extra_env)
        return subprocess.run(["bash", str(GATEWAY), action, str(self.values)], env=env,
                              text=True, capture_output=True, timeout=60)

    def unknown_listener_fakes(self):
        # Service claims a main PID that is not the listener, and not the verified binary.
        self.fake("systemctl", 'case "$*" in *show-environment*) exit 0;; esac\n'
                  'printf "ActiveState=active\\nMainPID=%d\\n" $$\n')
        self.fake("ss", f'echo "LISTEN 0 5 127.0.0.1:{self.port} 0.0.0.0:* users:((\\"python3\\",pid=999999,fd=3))"\n')

    def test_unverified_executable_is_never_invoked(self):
        self.install_binary(good=False)
        (self.cfg / "config.yaml").write_text(MARKER + "\n")
        result = self.run_gw("check")
        self.assertEqual(result.returncode, 2)
        self.assertFalse(self.invoked.exists())
        self.assertIn("not running upstream --check-config", result.stdout)
        self.assertNotIn("upstream --check-config rejected", result.stdout)

    def test_unknown_listener_never_receives_the_key(self):
        self.install_binary(good=True)
        self.unknown_listener_fakes()
        for action in ("check", "smoke"):
            result = self.run_gw(action)
            self.assertEqual(result.returncode, 2, action)
            self.assertNotIn(KEY, result.stdout + result.stderr)
        self.assertEqual([h for h in self.server.seen if h and KEY in h], [])
        self.assertFalse(self.invoked.exists())

    def test_verify_owner_fails_for_unknown_listener_without_key(self):
        self.install_binary(good=True)
        self.unknown_listener_fakes()
        result = self.run_gw("verify-owner")
        self.assertEqual(result.returncode, 2)
        self.assertEqual(self.server.seen, [])

    @unittest.skipUnless(shutil.which("ss") and shutil.which("node"), "ss and node required")
    def test_verify_owner_accepts_only_the_verified_process(self):
        exe = self.rel / "cli-proxy-api"
        shutil.copy(shutil.which("node"), exe)
        exe.chmod(0o700)
        digest = hashlib.sha256(exe.read_bytes()).hexdigest()
        (self.rel / "binary.sha256").write_text(f"{digest}  cli-proxy-api\n")
        program = ("require('http').createServer((q,r)=>{r.writeHead(200,{'Content-Type':'application/json'});"
                   "r.end(JSON.stringify({content:[{type:'text',text:'OK'}]}))})"
                   ".listen(0,'127.0.0.1',function(){console.log(this.address().port)})")
        proc = subprocess.Popen([str(exe), "-e", program], stdout=subprocess.PIPE, text=True)
        self.addCleanup(proc.stdout.close)
        self.addCleanup(proc.wait)
        self.addCleanup(proc.kill)
        self.port = int(proc.stdout.readline())
        values = json.loads(self.values.read_text())
        values["gateway"]["port"] = self.port
        self.values.write_text(json.dumps(values))
        self.fake("systemctl", f'printf "ActiveState=active\\nMainPID={proc.pid}\\n"\n')
        self.assertEqual(self.run_gw("verify-owner").returncode, 0)
        proxy = f"http://127.0.0.1:{self.server.server_address[1]}"
        result = self.run_gw("smoke", http_proxy=proxy, HTTP_PROXY=proxy,
                             all_proxy=proxy, ALL_PROXY=proxy, no_proxy="", NO_PROXY="")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.server.seen, [])
        self.fake("ss", f'echo "LISTEN 0 5 0.0.0.0:{self.port} 0.0.0.0:* users:((\\"x\\",pid={proc.pid},fd=3))"\n')
        self.assertEqual(self.run_gw("verify-owner").returncode, 2)
        self.assertEqual(self.server.seen, [])

    def test_symlink_lock_target_stays_intact(self):
        target = self.root / "precious"
        target.write_text("keep me")
        (self.data / ".gateway.lock").symlink_to(target)
        self.fake("curl", "exit 22\n")
        result = self.run_gw("install")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(target.read_text(), "keep me")
        self.assertTrue((self.data / ".gateway.lock").is_symlink())

    def test_existing_lock_is_not_truncated(self):
        lock = self.data / ".gateway.lock"
        lock.write_text("data")
        self.fake("curl", "exit 22\n")
        self.run_gw("install")
        self.assertEqual(lock.read_text(), "data")


if __name__ == "__main__":
    unittest.main()
