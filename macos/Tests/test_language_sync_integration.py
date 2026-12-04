"""Exercise actual native language presentation against a disposable service."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "requires macOS and swiftc")
@unittest.skipUnless(os.environ.get("HOURLY_MENUBAR_TEST") == "1", "opt in on a macOS graphical session")
class LanguageSyncIntegrationTest(unittest.TestCase):
    def test_shared_language_updates_native_menu_and_pet(self):
        from backend.application import Application
        from backend.http import LocalServer, handler_for

        with tempfile.TemporaryDirectory(prefix="hourly-language-integration-") as temporary:
            root = Path(temporary)
            delegate = (ROOT / "macos/Sources/main.swift").read_text()
            for before, after in [
                ("private let model = FloatingPetModel()", "let model = FloatingPetModel()"),
                ("private var pet: FloatingPetWindowController!", "var pet: FloatingPetWindowController!"),
                ("private var client: ServiceBridge?", "var client: ServiceBridge?"),
                ("private var webView: WKWebView?", "var webView: WKWebView?"),
                ("private var statusItem: NSStatusItem?", "var statusItem: NSStatusItem?"),
                ("private var petVisibilityItem: NSMenuItem?", "var petVisibilityItem: NSMenuItem?"),
                ("private func installMenu()", "func installMenu()"),
                ("private func showPet()", "func showPet()"),
                ("private func refreshDisplayPreferences()", "func refreshDisplayPreferences()"),
                ("private func applyDisplayPreferences(", "func applyDisplayPreferences("),
                ("private func hideDisplayValues()", "func hideDisplayValues()"),
            ]:
                self.assertEqual(delegate.count(before), 1, before)
                delegate = delegate.replace(before, after)
            self.assertEqual(delegate.count("\nMainActor.assumeIsolated {"), 1)
            (root / "AppDelegate.swift").write_text(delegate.split("\nMainActor.assumeIsolated {")[0])
            binary = root / "language-sync"
            cache = Path(tempfile.gettempdir()) / "hourly-rate-swift-cache"
            cache.mkdir(exist_ok=True)
            compiled = subprocess.run([
                "swiftc", "-module-cache-path", str(cache),
                *(str(ROOT / ("macos/Sources/" + name)) for name in
                  ("AppInstanceLock.swift", "FloatingPet.swift", "ServiceBridge.swift", "ServiceLauncher.swift")),
                str(root / "AppDelegate.swift"), str(ROOT / "macos/Tests/LanguageSyncIntegration.swift"),
                "-o", str(binary),
            ], capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            directory = root / "data"
            app = Application(directory, detector=lambda _: ("connected", "synthetic"))
            before = app.store.export_snapshot()
            server = LocalServer(("127.0.0.1", 0), handler_for(app))
            thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": .01}, daemon=True)
            thread.start()
            try:
                fd = os.open(directory / "access.json", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                with os.fdopen(fd, "w", encoding="utf-8") as stream:
                    json.dump({"port": server.server_address[1], "session_token": app.session_token,
                               "pair_token": app.pair_token}, stream)
                result = subprocess.run([str(binary), str(directory)], capture_output=True, text=True, timeout=20,
                                        env={**os.environ, "HOURLY_RATE_PREVIEW_ISOLATED": "1"})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("LANGUAGE_SYNC_INTEGRATION_OK", result.stdout)
                self.assertIn("APPEARANCE_SYNC_INTEGRATION_OK", result.stdout)
                self.assertEqual(before, app.store.export_snapshot())
                self.assertEqual(app.display_preferences()["language"], "en")
            finally:
                server.shutdown()
                server.server_close()
                thread.join(timeout=5)
                app.close()
