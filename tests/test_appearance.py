"""Exercise shared appearance without opening the user's data directory."""
import hashlib
import http.client
from datetime import datetime, timezone
from io import BytesIO
import json
from pathlib import Path
import shutil
import stat
import tempfile
import threading
import unittest
from unittest.mock import patch
import zipfile

from backend.application import Application
from backend.http import LocalServer, handler_for
from backend.appearance import ASSET_DIR, BUILTIN_PACKS, Appearance, CAT_DIR, PackError


class AppearanceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = Application(self.temp.name, detector=lambda _: ("disabled", "synthetic"))
        self.addCleanup(self.app.close)

    def test_independent_selection_and_import_survive_restart_without_work_changes(self):
        before = self.app.store.export_snapshot()
        appearance = self.app.appearance
        self.assertEqual(appearance.snapshot()["selection"], {"palette": "original", "pet": "donkey", "mode": None})
        appearance.select({"palette": "sea-glass", "mode": "dark"})
        raw = self.pack({"version": 1, "name": "A clean test pet", "pet": {"idle": "idle.png", "work": "work.gif"}},
                        {"idle.png": (CAT_DIR / "idle.png").read_bytes(), "work.gif": (CAT_DIR / "work.gif").read_bytes()},
                        folder="My Pack/")
        imported = appearance.import_zip(raw)
        ident = imported["imported"]
        self.assertEqual(imported["selection"]["pet"], "donkey")
        self.assertEqual(appearance.import_zip(raw)["revision"], imported["revision"])
        appearance.select({"pet": ident})
        reopened = Appearance(self.temp.name)
        self.assertEqual(reopened.snapshot()["selection"], {"palette": "sea-glass", "pet": ident, "mode": "dark"})
        self.assertTrue(reopened.asset(ident, "work.gif").startswith(b"GIF"))
        self.assertNotIn("variants", reopened.snapshot()["pet"])
        self.assertEqual(self.app.store.export_snapshot(), before)
        self.assertTrue(self.app.display_preferences()["numbers_hidden"])
        self.assertEqual(Path(self.temp.name, "appearance.json").stat().st_mode & 0o777, 0o600)

    def test_motion_is_private_persistent_and_independent_of_theme_changes(self):
        appearance = self.app.appearance
        defaults = {"enabled": True, "tired_after": 2, "spent_after": 4, "interval_seconds": 8}
        self.assertEqual(appearance.motion(), defaults)
        appearance.select({"motion": {"interval_seconds": 16}, "expected_motion": {"interval_seconds": 8}})
        # Another window can change unrelated fields without reverting the speed.
        appearance.select({"motion": {"tired_after": 1.5, "spent_after": 3},
                           "expected_motion": {"tired_after": 2, "spent_after": 4}})
        appearance.select({"pet": "cat", "mode": "dark"})
        expected = {"enabled": True, "tired_after": 1.5, "spent_after": 3, "interval_seconds": 16}
        self.assertEqual(self.app.display_preferences()["appearance"]["motion"], expected)
        self.assertEqual(Appearance(self.temp.name).motion(), expected)
        with self.assertRaisesRegex(PackError, "^stale$"):
            appearance.select({"motion": {"tired_after": 0.5}, "expected_motion": {"tired_after": 2}})
        self.assertEqual(appearance.motion(), expected)
        path = Path(self.temp.name, "appearance.json")
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        for legacy in [{"pet": "cat"}, {"pet": "cat", "motion": {"interval_seconds": -1}}]:
            path.write_text(json.dumps(legacy))
            reopened = Appearance(self.temp.name)
            self.assertEqual(reopened.motion(), defaults)
            self.assertEqual(reopened.snapshot()["selection"]["pet"], "cat")

    def test_motion_rejects_invalid_values_atomically(self):
        appearance = self.app.appearance
        before = appearance.snapshot()
        for key, value in [("enabled", 1), ("interval_seconds", "8"), ("interval_seconds", 0),
                           ("tired_after", 4), ("tired_after", True), ("tired_after", 0),
                           ("spent_after", 1), ("spent_after", 5.1), ("spent_after", 12.5)]:
            with self.subTest(key=key, value=value), self.assertRaisesRegex(PackError, "^motion$"):
                appearance.select({"pet": "cat", "motion": {key: value},
                                   "expected_motion": {key: before["motion"][key]}})
        self.assertEqual(appearance.snapshot(), before)

    def test_stage_recomputes_on_cached_day_without_changing_work_or_demo(self):
        now = datetime(2026, 1, 21, 19, tzinfo=timezone.utc).timestamp()
        self.app.store.save_settings({"timezone": "UTC", "theoretical_daily_hours": 7.5})
        self.app.store.save_manual_entries([{"date": "2026-01-21", "kind": "intervals",
                                             "intervals": [{"start": "08:00", "end": "17:00"}]}], now=now)
        before = self.app.store.export_snapshot()
        with patch("backend.application.time.time", return_value=now):
            demo = self.app.dashboard("month", demo=True)["summary"]
            summary = self.app.dashboard("month")["summary"]
            self.assertEqual(summary["pet_stage"], "ready")
            for patch_values, stage in [({"tired_after": 1.5}, "tired"),
                                        ({"tired_after": 1, "spent_after": 1.5}, "spent"),
                                        ({"enabled": False}, None)]:
                old = self.app.appearance.motion()
                self.app.appearance.select({"motion": patch_values, "expected_motion": {k: old[k] for k in patch_values}})
                self.assertEqual(self.app.dashboard("month")["summary"], {**summary, "pet_stage": stage})
            self.assertEqual(self.app.dashboard("month", demo=True)["summary"], demo)
        self.assertEqual(self.app.store.export_snapshot(), before)

    def test_repacked_zip_reuses_legacy_install_even_at_limit(self):
        manifest = {"version": 1, "name": "Repacked", "pet": {"idle": "idle.png"}}
        files = {"idle.png": (CAT_DIR / "idle.png").read_bytes()}
        original = self.pack(manifest, files)
        ident = self.app.appearance.import_zip(original)["imported"]
        self.assertEqual(ident, hashlib.sha256(original).hexdigest())
        self.app.appearance.select({"pet": ident})
        reopened = Appearance(self.temp.name)
        repacked = self.pack(dict(reversed(list(manifest.items()))), files | {"LICENSE": b"Example"}, "Theme/")
        with patch("backend.appearance.MAX_PACKS", 1):
            duplicate = reopened.import_zip(repacked)
            self.assertTrue(duplicate["duplicate"])
            self.assertEqual(duplicate["imported"], ident)
            self.assertEqual(duplicate["selection"]["pet"], ident)
            self.assertEqual(duplicate["revision"], 0)
            self.assertEqual(duplicate["imported_packs"], [ident])
            with self.assertRaisesRegex(PackError, "^limit$"):
                reopened.import_zip(self.pack(manifest | {"name": "Changed"}, files))
        changed = reopened.import_zip(self.pack(manifest, {"idle.png": (CAT_DIR / "docked.png").read_bytes()}))
        self.assertNotEqual(changed["imported"], ident)
        self.assertEqual(len(changed["imported_packs"]), 2)

    def test_duplicate_legacy_install_keeps_selected_copy_and_rejects_symlinks(self):
        manifest = {"version": 1, "name": "Installed", "pet": {"idle": "idle.png"}}
        raw = self.pack(manifest, {"idle.png": (CAT_DIR / "idle.png").read_bytes()})
        original = self.app.appearance.import_zip(raw)["imported"]
        folder = self.app.appearance.root / original
        # Simulate a second old ZIP with different metadata and the same content.
        second = "f" * 64
        active = folder.parent / second
        shutil.copytree(folder, active)
        reopened = Appearance(self.temp.name)
        current = reopened.select({"pet": second})
        self.assertEqual(reopened.import_zip(raw)["imported"], second)
        removal = {"id": original, "epoch": current["epoch"], "revision": current["revision"]}
        image = folder / "idle.png"
        image.unlink()
        image.symlink_to(active / image.name)
        with self.assertRaisesRegex(PackError, "^invalid_file$"):
            reopened.remove_pack(removal)
        image.unlink()
        result = reopened.remove_pack(removal)
        self.assertEqual(result["imported_packs"], [second])
        self.assertEqual(result["selection"]["pet"], second)
        self.assertEqual(Appearance(self.temp.name).asset(second, "idle.png"), (CAT_DIR / "idle.png").read_bytes())

    def test_remove_validates_active_components_and_directory_before_mutating(self):
        before = self.app.store.export_snapshot()
        appearance = self.app.appearance
        manifest = {"version": 1, "name": "Mixed", "pet": {"idle": "idle.png"},
                    "palette": json.loads((CAT_DIR / "theme.json").read_bytes())["palette"]}
        raw = self.pack(manifest, {"idle.png": (CAT_DIR / "idle.png").read_bytes()})
        ident = appearance.import_zip(raw)["imported"]
        folder = appearance.root / ident
        for part in ("palette", "pet"):
            appearance.select({part: ident})
            with self.subTest(part=part), self.assertRaisesRegex(PackError, "^in_use$"):
                appearance.remove_pack({"id": ident, "epoch": appearance.epoch, "revision": appearance.revision})
            appearance.select({"palette": "original", "pet": "donkey"})
        valid = {"id": ident, "epoch": appearance.epoch, "revision": appearance.revision}
        for bad in ("original", "cat", "../", "0" * 64, None):
            with self.subTest(bad=bad), self.assertRaisesRegex(PackError, "^selection$"):
                appearance.remove_pack(valid | {"id": bad})
        with self.assertRaisesRegex(PackError, "^stale$"):
            appearance.remove_pack(valid | {"epoch": "previous"})
        extra = folder / "keep.txt"
        extra.write_text("unrelated")
        with self.assertRaisesRegex(PackError, "^invalid_file$"):
            appearance.remove_pack(valid)
        self.assertTrue(extra.is_file())
        extra.unlink()
        with patch("backend.appearance.os.rename", side_effect=OSError), self.assertRaises(OSError):
            appearance.remove_pack(valid)
        self.assertEqual(appearance.revision, valid["revision"])
        self.assertEqual(appearance.asset(ident, "idle.png"), Appearance(self.temp.name).asset(ident, "idle.png"))
        result = appearance.remove_pack(valid)
        self.assertFalse(folder.exists())
        self.assertEqual(result["revision"], valid["revision"] + 1)
        self.assertEqual(Appearance(self.temp.name).snapshot(catalog=True)["imported_packs"], [])
        self.assertEqual(self.app.store.export_snapshot(), before)
        self.assertEqual(appearance.import_zip(raw)["imported"], ident)
        with self.assertRaisesRegex(PackError, "^stale$"):
            appearance.remove_pack(valid)

    def test_invalid_archives_leave_no_partial_import(self):
        manifest = {"version": 1, "name": "A clean test pet", "pet": {"idle": "idle.png"}}
        image = (CAT_DIR / "idle.png").read_bytes()
        symlink = zipfile.ZipInfo("idle.png")
        symlink.create_system = 3
        symlink.external_attr = (stat.S_IFLNK | 0o777) << 16
        cases = [
            (self.pack(manifest, {"idle.png": b"<svg/>"}), "image"),
            (self.pack(manifest, {"idle.png": image, "../outside.png": image}), "zip"),
            (self.pack(manifest, {"idle.png": image, "code.js": b"// invalid pack entry"}), "files"),
            (self.pack(manifest, {symlink: b"./side.png"}), "zip"),
            (self.pack({**manifest, "version": True}, {"idle.png": image}), "manifest"),
            (self.pack({**manifest, "variants": {"work": ["notes.gif"]}}, {"idle.png": image}), "variants"),
            (self.pack({**manifest, "variants": {"idle": ["notes.gif"]}}, {"idle.png": image}), "variants"),
        ]
        for data, code in cases:
            with self.subTest(code=code), self.assertRaisesRegex(PackError, f"^{code}$"):
                self.app.appearance.import_zip(data)
        self.assertFalse(Path(self.temp.name, "appearance-packs").exists())

    def test_all_builtin_assets_validate_as_importable_themes(self):
        appearance = self.app.appearance
        self.assertEqual({path.parent.name for path in ASSET_DIR.glob("*/theme.json")}, set(BUILTIN_PACKS))
        for ident, (palette, _, _) in BUILTIN_PACKS.items():
            with self.subTest(theme=ident):
                directory = ASSET_DIR / ident
                manifest = json.loads((directory / "theme.json").read_bytes())
                assets = {path.name: path.read_bytes() for path in directory.iterdir() if path.suffix in (".png", ".gif")}
                imported = appearance.import_zip(self.pack(manifest, assets))["imported"]
                current = appearance.select({"pet": ident, "palette": palette})
                self.assertEqual(current["palette"]["colors"], manifest["palette"])
                for pose, names in manifest["variants"].items():
                    self.assertEqual(current["pet"]["variants"][pose],
                                     [f"/api/appearance/assets/{ident}/{name}" for name in names])
                for name, raw in assets.items():
                    self.assertEqual(appearance.asset(ident, name), raw)
                    self.assertTrue(appearance.asset(imported, name).startswith((b"GIF", b"\x89PNG")))

    def test_api_protects_import_and_serves_raster_and_shared_selection(self):
        server = LocalServer(("127.0.0.1", 0), handler_for(self.app))
        thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": .01}, daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        port = server.server_address[1]

        def request(method, path, body=None, mime="application/json", authorized=True, csrf=True):
            headers = {"Origin": f"http://127.0.0.1:{port}", "Content-Type": mime}
            if authorized: headers["X-Session-Token"] = self.app.session_token
            if csrf: headers["X-CSRF-Token"] = self.app.token
            connection = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            try:
                connection.request(method, path, body, headers)
                response = connection.getresponse()
                return response.status, response.getheader("Content-Type"), response.read()
            finally:
                connection.close()

        status, _, dashboard = request("GET", "/api/dashboard?period=today")
        self.assertEqual(status, 200)
        service = json.loads(dashboard)["service"]
        self.assertEqual(service, {"version": (ASSET_DIR.parents[1] / "VERSION").read_text().strip(), "revision": 2})
        pets = self.app.appearance.snapshot(catalog=True)["pets"]
        for ident in ["donkey", *BUILTIN_PACKS]:
            for stage in ("ready", "tired", "spent"):
                with self.subTest(ident=ident, stage=stage):
                    url = pets[ident]["poses"][stage]
                    self.assertEqual(request("GET", url)[:2], (200, "image/gif"))
                    self.assertEqual(request("GET", url, authorized=False)[0], 401)
        self.assertEqual(request("GET", "/api/appearance/assets/donkey/work.gif")[0], 404)
        status, _, example = request("GET", "/api/appearance/example.zip")
        self.assertEqual(status, 200)
        with zipfile.ZipFile(BytesIO(example)) as archive:
            manifest = archive.read("theme.json")
            self.assertEqual(manifest, (CAT_DIR / "theme.json").read_bytes())
            content = json.loads(manifest)
            builtins = self.app.appearance.snapshot(catalog=True)
            self.assertEqual(content["palette"], builtins["palettes"]["sea-glass"]["colors"])
            self.assertEqual(set(archive.namelist()), {"theme.json", "LICENSE", *content["pet"].values(),
                                                      *(name for names in content["variants"].values() for name in names)})
        path = "/api/appearance/import"
        self.assertEqual(request("POST", path, example, "application/zip", csrf=False)[0], 403)
        self.assertEqual(request("POST", path, example, "application/zip", authorized=False)[0], 403)
        self.assertEqual(request("POST", path, example, "application/json")[0], 415)
        status, _, body = request("POST", path, example, "application/zip")
        self.assertEqual(status, 200, body)
        value = json.loads(body)
        ident = value["imported"]
        self.assertIn(ident, value["palettes"])
        self.assertIn(ident, value["pets"])
        self.assertTrue(value["pets"][ident]["variants"]["rest"][0].endswith("/stretch.gif"))
        for theme in BUILTIN_PACKS:
            with self.subTest(theme=theme):
                self.assertEqual(request("GET", f"/api/appearance/assets/{theme}/work.gif")[:2], (200, "image/gif"))
        for path in ("unregistered/work.gif", "sky-pup/unknown.gif", "sky-pup/../cat/idle.png"):
            self.assertEqual(request("GET", "/api/appearance/assets/" + path)[0], 404)
        status, _, _ = request("POST", "/api/appearance", json.dumps({"pet": ident}))
        self.assertEqual(status, 200)
        asset = value["pets"][ident]["poses"]["idle"]
        self.assertEqual(request("GET", asset, authorized=False)[0], 401)
        status, mime, data = request("GET", asset)
        self.assertEqual((status, mime), (200, "image/png"))
        self.assertTrue(data.startswith(b"\x89PNG"))
        shared = json.loads(request("GET", "/api/display-preferences")[2])
        self.assertEqual(shared["appearance"]["selection"]["pet"], ident)
        self.assertEqual(shared["appearance"]["selection"]["palette"], "original")
        path = "/api/appearance/remove"
        removal = {"id": ident, **{key: shared["appearance"][key] for key in ("epoch", "revision")}}
        body = json.dumps(removal)
        self.assertEqual(request("POST", path, body, authorized=False)[0], 403)
        self.assertEqual(request("POST", path, body, csrf=False)[0], 403)
        self.assertEqual(request("POST", path, body)[0], 409)
        state = json.loads(request("POST", "/api/appearance", json.dumps({"pet": "donkey"}))[2])
        self.assertEqual(request("POST", path, body)[0], 409)
        removal["revision"] = state["revision"]
        status, _, body = request("POST", path, json.dumps(removal))
        self.assertEqual(status, 200, body)
        self.assertEqual(json.loads(body)["imported_packs"], [])
        self.assertEqual(request("GET", asset)[0], 404)

    @staticmethod
    def pack(manifest, files, folder=""):
        buffer = BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr(folder + "theme.json", json.dumps(manifest))
            for name, data in files.items():
                archive.writestr(folder + name if isinstance(name, str) else name, data)
        return buffer.getvalue()
