"""Shared display preferences never require or mutate real work data."""
import http.client
import json
import os
import tempfile
import threading
import unittest
from pathlib import Path

from backend.application import Application
from backend.http import LocalServer, handler_for


class DisplayPreferencesTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.app = Application(self.temp.name, detector=lambda _: ("disabled", "test"))
        self.server = LocalServer(("127.0.0.1", 0), handler_for(self.app))
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .01}, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)
        self.app.close()
        self.temp.cleanup()

    def request(self, method, body=None, *, auth=True, csrf=True, origin=True):
        port = self.server.server_address[1]
        headers = {"Host": f"127.0.0.1:{port}"}
        if auth: headers["X-Session-Token"] = self.app.session_token
        if csrf: headers["X-CSRF-Token"] = self.app.token
        headers["Origin"] = f"http://127.0.0.1:{port}" if origin else "https://example.invalid"
        if body is not None:
            body = dict(body)
            current = self.app.display_preferences()
            body.setdefault("expected_epoch", current["epoch"])
            if body.get("numbers_hidden") is False: body.setdefault("expected_numbers_revision", current["numbers_revision"])
            if body.get("time_hidden") is False: body.setdefault("expected_time_revision", current["time_revision"])
            body = json.dumps(body)
            headers["Content-Type"] = "application/json"
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
        try:
            conn.request(method, "/api/display-preferences", body, headers)
            reply = conn.getresponse()
            return reply.status, json.loads(reply.read())
        finally:
            conn.close()

    def test_requires_auth_and_csrf_and_updates_only_requested_fields(self):
        self.assertEqual(self.request("GET", auth=False)[0], 401)
        self.assertEqual(self.request("POST", {"numbers_hidden": False}, csrf=False)[0], 403)
        self.assertEqual(self.request("POST", {"numbers_hidden": False}, origin=False)[0], 403)
        status, initial = self.request("GET")
        self.assertEqual(status, 200)
        self.assertTrue(initial["numbers_hidden"] and initial["time_hidden"])
        status, first = self.request("POST", {"numbers_hidden": False})
        self.assertEqual(status, 200)
        self.assertFalse(first["numbers_hidden"])
        self.assertTrue(first["time_hidden"])
        _, second = self.request("POST", {"time_hidden": False})
        self.assertFalse(second["numbers_hidden"] or second["time_hidden"])
        self.assertGreater(second["revision"], first["revision"])
        self.assertEqual(self.request("POST", {"numbers_hidden": "false"})[0], 400)

    def test_language_migration_is_atomic_and_restarts_rehide_private_values(self):
        _, migrated = self.request("POST", {"initialize_language": "zh"})
        self.assertEqual(migrated["language"], "zh")
        _, unchanged = self.request("POST", {"initialize_language": "en"})
        self.assertEqual(unchanged["language"], "zh")
        _, updated = self.request("POST", {"language": "en", "numbers_hidden": False, "time_hidden": False})
        self.assertTrue(updated["language_initialized"])
        language_file = Path(self.temp.name) / "display-preferences.json"
        self.assertEqual(os.stat(language_file).st_mode & 0o777, 0o600)
        before = self.app.store.export_snapshot()
        self.app.close()
        self.app = Application(self.temp.name, detector=lambda _: ("disabled", "test"))
        after = self.app.store.export_snapshot()
        prefs = self.app.display_preferences()
        self.assertEqual(prefs["language"], "en")
        self.assertTrue(prefs["numbers_hidden"] and prefs["time_hidden"])
        self.assertNotEqual(prefs["epoch"], updated["epoch"])
        self.assertEqual(before["observations"], after["observations"])
        self.assertEqual(before["manual_entries"], after["manual_entries"])

    def test_hide_invalidates_stale_reveal_per_dimension(self):
        initial = self.app.display_preferences()
        epoch = initial["epoch"]
        hidden = self.app.display_preferences({"numbers_hidden": True, "expected_epoch": epoch})
        self.assertGreater(hidden["numbers_revision"], initial["numbers_revision"])
        with self.assertRaises(ValueError):
            self.app.display_preferences({"numbers_hidden": False, "expected_epoch": epoch,
                "expected_numbers_revision": initial["numbers_revision"]})
        current = self.app.display_preferences()
        self.assertTrue(current["numbers_hidden"])
        self.app.display_preferences({"time_hidden": False, "expected_epoch": epoch,
            "expected_time_revision": initial["time_revision"]})
        self.assertFalse(self.app.display_preferences()["time_hidden"])

    def test_restarted_service_rejects_old_reveal(self):
        initial = self.app.display_preferences()
        self.app.close()
        self.app = Application(self.temp.name, detector=lambda _: ("disabled", "test"))
        with self.assertRaises(ValueError):
            self.app.display_preferences({"numbers_hidden": False, "expected_epoch": initial["epoch"],
                "expected_numbers_revision": initial["numbers_revision"]})
        self.assertTrue(self.app.display_preferences()["numbers_hidden"])

    def test_partial_updates_are_serialized(self):
        barrier = threading.Barrier(3)
        def update(patch):
            barrier.wait()
            current = self.app.display_preferences()
            patch.update(expected_epoch=current["epoch"])
            if patch.get("numbers_hidden") is False: patch["expected_numbers_revision"] = current["numbers_revision"]
            if patch.get("time_hidden") is False: patch["expected_time_revision"] = current["time_revision"]
            self.app.display_preferences(patch)
        first = threading.Thread(target=update, args=({"numbers_hidden": False},))
        second = threading.Thread(target=update, args=({"time_hidden": False},))
        first.start(); second.start(); barrier.wait(); first.join(); second.join()
        prefs = self.app.display_preferences()
        self.assertFalse(prefs["numbers_hidden"] or prefs["time_hidden"])
        self.assertEqual(prefs["revision"], 2)


if __name__ == "__main__":
    unittest.main()
