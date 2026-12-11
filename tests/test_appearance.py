"""Exercise shared appearance without opening the user's data directory."""
import http.client
from io import BytesIO
import json
from pathlib import Path
import stat
import tempfile
import threading
import unittest
import zipfile

from backend.application import Application
from backend.http import LocalServer, handler_for
from backend.appearance import ASSET_DIR, Appearance, CAT_DIR, PackError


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

    def test_rain_cafe_assets_validate_as_an_importable_theme(self):
        appearance = self.app.appearance
        directory = ASSET_DIR / "rain-cafe"
        manifest = json.loads((directory / "theme.json").read_bytes())
        assets = set(manifest["pet"].values()) | {name for names in manifest["variants"].values() for name in names}
        imported = appearance.import_zip(self.pack(manifest, {name: (directory / name).read_bytes() for name in assets}))
        ident = imported["imported"]
        for pet_id in ("rain-cafe", ident):
            for name in assets:
                self.assertTrue(appearance.asset(pet_id, name).startswith((b"GIF", b"\x89PNG")))
        current = appearance.select({"pet": "rain-cafe", "palette": "rain-cafe"})
        self.assertEqual(current["pet"]["variants"]["work"], [
            "/api/appearance/assets/rain-cafe/notes.gif", "/api/appearance/assets/rain-cafe/window.gif"])
        self.assertEqual(current["palette"]["name_zh"], "雨天咖啡馆")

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
        self.assertEqual(request("GET", "/api/appearance/assets/rain-cafe/sip.gif")[0], 200)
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

    @staticmethod
    def pack(manifest, files, folder=""):
        buffer = BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr(folder + "theme.json", json.dumps(manifest))
            for name, data in files.items():
                archive.writestr(folder + name if isinstance(name, str) else name, data)
        return buffer.getvalue()
