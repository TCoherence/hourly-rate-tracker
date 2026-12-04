"""ServiceBridge integration checks against temporary loopback servers only."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


ROOT = Path(__file__).resolve().parents[2]


class MockServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, path, mode):
        super().__init__(("127.0.0.1", 0), Handler)
        self.path = path
        self.mode = mode
        self.token = "mock-session-one"
        self.csrf = "mock-csrf-one"
        self.paused = False
        self.tracking_enabled = mode not in ("enable", "unconfigured", "unverified", "verified", "script-valid", "script-missing")
        self.posts = []
        self.settings_posts = []
        self.rejected = False
        self.redirects_received = 0
        self.redirect_target = None
        self.write_access()

    def write_access(self):
        temporary = self.path / "access.pending"
        fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump({"port": self.server_port, "session_token": self.token,
                       "pair_token": "mock-pair"}, stream)
        os.replace(temporary, self.path / "access.json")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, code, body):
        payload = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def allowed(self):
        return self.headers.get("X-Session-Token") == self.server.token

    def do_GET(self):
        if self.server.mode == "sink":
            self.server.redirects_received += 1
            return self.reply(200, {})
        if self.server.mode == "unauthorized" or not self.allowed():
            return self.reply(401, {})
        if self.server.mode == "redirect":
            self.send_response(302)
            self.send_header("Location", self.server.redirect_target)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/api/session":
            return self.reply(200, {"csrf_token": self.server.csrf})
        if self.path == "/api/dashboard?period=today":
            service_id = "11111111-2222-3333-4444-555555555555"
            provider = ("disabled" if self.server.mode == "unconfigured" else
                        "verified_system" if self.server.mode in ("unverified", "verified") else
                        "script" if self.server.mode in ("script-valid", "script-missing") else "system")
            script = self.server.path / "mock-status"
            if self.server.mode == "script-valid" and not script.exists():
                script.write_text("#!/bin/sh\nprintf 'connected\\n'\n")
                script.chmod(0o700)
            summary = {"actual_rate": 100, "theoretical_rate": 100, "work_hours": 0}
            if self.server.mode == "normal":
                today = {"date": "2027-01-01", "actual_rate": 80, "work_hours": 6.9, "status": "partial"}
                summary.update(actual_rate=80, theoretical_rate=125, work_hours=6.9, delta_percent=-36, period_days=[today], heatmap_recent_days=[
                    {"date": "2026-12-30", "actual_rate": 130, "work_hours": 6, "status": "observed"},
                    {"date": "2026-12-31", "actual_rate": 100, "work_hours": 9.2, "status": "observed"},
                    today,
                    {"date": "2027-01-02", "actual_rate": None, "work_hours": 0, "status": "future"},
                ])
            return self.reply(200, {
                "settings": {"tracking_enabled": self.server.tracking_enabled, "theoretical_daily_hours": 8,
                             "currency": "USD", "provider": provider, "service_id": service_id,
                             "status_script_path": str(script)},
                "collector": {"state": "connected", "manual_paused": self.server.paused, "night_paused": False},
                "summary": summary,
                "vpn_verification": {"service_id": service_id, "verified": self.server.mode == "verified"},
            })
        self.reply(404, {})

    def do_POST(self):
        expected_origin = f"http://127.0.0.1:{self.server.server_port}"
        try:
            value = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
        except (ValueError, json.JSONDecodeError):
            self.server.rejected = True
            return self.reply(400, {})
        if (self.path not in ("/api/manual-pause", "/api/settings") or not self.allowed()
                or self.headers.get("X-CSRF-Token") != self.server.csrf
                or self.headers.get("Origin") != expected_origin
                or self.headers.get("Content-Type") != "application/json"):
            self.server.rejected = True
            return self.reply(403, {})
        if self.path == "/api/settings":
            if value != {"tracking_enabled": True}:
                self.server.rejected = True
                return self.reply(400, {})
            self.server.settings_posts.append(value)
            self.server.tracking_enabled = True
            return self.reply(200, {"ok": True})
        if set(value) != {"paused"} or type(value["paused"]) is not bool:
            self.server.rejected = True
            return self.reply(400, {})
        self.server.paused = value["paused"]
        self.server.posts.append(value["paused"])
        # Exercise session rotation between the pause and subsequent request.
        if len(self.server.posts) == 1:
            self.server.token = "mock-session-two"
            self.server.csrf = "mock-csrf-two"
            self.server.write_access()
        self.reply(200, {"ok": True})


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "requires macOS and swiftc")
class ServiceBridgeIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="hourly-bridge-test-")
        cls.root = Path(cls.temp.name)
        cls.binary = cls.root / "bridge-smoke"
        result = subprocess.run([
            "swiftc", "-module-cache-path", str(cls.root / "module-cache"),
            str(ROOT / "macos/Sources/ServiceBridge.swift"),
            str(ROOT / "macos/Tests/ServiceBridgeSmoke.swift"), "-o", str(cls.binary),
        ], capture_output=True, text=True, timeout=120)
        if result.returncode:
            cls.temp.cleanup()
            raise RuntimeError("Could not compile isolated Swift bridge test: " + result.stderr)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.data = tempfile.TemporaryDirectory(dir=self.root)
        self.servers = []
        self.threads = []

    def tearDown(self):
        for server in self.servers:
            server.shutdown()
            server.server_close()
        for thread in self.threads:
            thread.join(timeout=5)
        self.data.cleanup()

    def server(self, mode):
        # Separate access files even if the redirect sink is present.
        directory = Path(self.data.name) / str(len(self.servers))
        directory.mkdir(mode=0o700)
        server = MockServer(directory, mode)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self.servers.append(server)
        self.threads.append(thread)
        return server

    def run_bridge(self, server, mode):
        result = subprocess.run([str(self.binary), str(server.path), mode], capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), "OK")

    def test_dashboard_pause_resume_and_session_rotation(self):
        server = self.server("normal")
        self.run_bridge(server, "normal")
        self.assertEqual(server.posts, [True, False])
        self.assertFalse(server.rejected)

    def test_real_application_pause_resume_is_idempotent_and_persisted(self):
        # Exercise the actual HTTP handler and SQLite store with a fake detector.
        # The directory, session credentials and listener are all disposable.
        from datetime import datetime, timedelta, timezone
        from backend.application import Application
        from backend.http import LocalServer, handler_for

        directory = Path(self.data.name) / "application"
        app = Application(directory, detector=lambda _: ("connected", "fixture"))
        app.store.save_settings({"timezone": "UTC", "provider": "script",
                                 "status_script_path": "/tmp/fake-status",
                                 "tracking_enabled": True})
        date = (datetime.now(timezone.utc).date() - timedelta(days=1)).isoformat()
        app.store.save_manual_entries([{"date": date, "kind": "intervals",
                                        "intervals": [{"start": "01:00", "end": "02:00"}],
                                        "note": "synthetic"}])
        app.collector.sample()
        app.collector.sync()
        previous = app.store.export_snapshot()
        server = LocalServer(("127.0.0.1", 0), handler_for(app))
        thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": .01}, daemon=True)
        thread.start()
        access = directory / "access.json"
        try:
            fd = os.open(access, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as stream:
                json.dump({"port": server.server_address[1], "session_token": app.session_token,
                           "pair_token": app.pair_token}, stream)
            server.path = directory
            self.run_bridge(server, "real-app")
            after = app.store.export_snapshot()
            self.assertEqual(after["manual_entries"], previous["manual_entries"])
            self.assertEqual(after["observations"][:len(previous["observations"])], previous["observations"])
            # The pause samples the simulated VPN, while resume records an
            # unknown boundary and takes a fresh sample. Duplicate requests
            # must not add further pause intervals or observations.
            added = after["observations"][len(previous["observations"]):]
            self.assertEqual([item["state"] for item in added],
                             ["connected", "unknown", "connected"])
            pauses = after["settings"]["manual_pauses"]
            self.assertEqual(len(pauses), 1)
            self.assertIsNotNone(pauses[0]["end"])
            self.assertGreaterEqual(pauses[0]["end"], pauses[0]["start"])
            # After resume the same collector can still take and publish a
            # further simulated VPN sample, independent of the boundaries.
            app.collector.sample()
            app.collector.sync()
            sampled = app.store.export_snapshot()["observations"]
            self.assertEqual(len(sampled), len(after["observations"]) + 1)
            self.assertEqual(sampled[-1]["state"], "connected")
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)
            app.close()
        # Reopening the same temporary database preserves both the user's
        # existing records and the completed pause interval.
        reopened = Application(directory, detector=lambda _: ("connected", "fixture"))
        try:
            restored = reopened.store.export_snapshot()
            self.assertEqual(restored["manual_entries"], previous["manual_entries"])
            self.assertEqual(restored["settings"]["manual_pauses"], pauses)
            self.assertEqual(restored["observations"][:len(sampled)], sampled)
            # Closing a live collector deliberately records an unknown stop
            # boundary so the last connected sample cannot be extrapolated.
            self.assertEqual(restored["observations"][-1]["state"], "unknown")
        finally:
            reopened.close()

    def test_unauthorized_is_reported(self):
        server = self.server("unauthorized")
        self.run_bridge(server, "unauthorized")

    def test_redirect_is_not_followed_and_no_token_is_sent(self):
        sink = self.server("sink")
        server = self.server("redirect")
        server.redirect_target = f"http://127.0.0.1:{sink.server_port}/capture"
        self.run_bridge(server, "redirect")
        self.assertEqual(sink.redirects_received, 0)

    def test_configured_source_enables_with_only_a_partial_settings_patch(self):
        server = self.server("enable")
        self.run_bridge(server, "enable")
        self.assertEqual(server.settings_posts, [{"tracking_enabled": True}])
        self.assertFalse(server.rejected)

    def test_source_setup_and_verification_are_required_before_offering_start(self):
        for mode in ("unconfigured", "unverified", "script-missing"):
            with self.subTest(mode=mode):
                server = self.server(mode)
                self.run_bridge(server, "source-missing")
                self.assertEqual(server.settings_posts, [])
        for mode in ("verified", "script-valid"):
            with self.subTest(mode=mode):
                server = self.server(mode)
                self.run_bridge(server, "source-ready")
                self.assertEqual(server.settings_posts, [])


if __name__ == "__main__":
    unittest.main()
