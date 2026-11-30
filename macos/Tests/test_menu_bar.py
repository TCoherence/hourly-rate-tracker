"""Opt-in native menu smoke test; shows a temporary window, never real data.

HOURLY_MENUBAR_TEST=1 python3 -m unittest discover -s macos/Tests -p test_menu_bar.py
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "requires macOS and swiftc")
@unittest.skipUnless(os.environ.get("HOURLY_MENUBAR_TEST") == "1", "opt in on a macOS graphical session")
class MenuBarSmokeTest(unittest.TestCase):
    def test_visibility_and_state_menu(self):
        source = (ROOT / "macos/Sources/main.swift").read_text()
        for before, after in [
            ("private let model = FloatingPetModel()", "let model = FloatingPetModel()"),
            ("private var pet: FloatingPetWindowController!", "var pet: FloatingPetWindowController!"),
            ("private var statusItem: NSStatusItem?", "var statusItem: NSStatusItem?"),
            ("private var stateItem: NSMenuItem?", "var stateItem: NSMenuItem?"),
            ("private var petVisibilityItem: NSMenuItem?", "var petVisibilityItem: NSMenuItem?"),
            ("private var hideHint: NSPopover?", "var hideHint: NSPopover?"),
            ("private var hideFallback: NSPanel?", "var hideFallback: NSPanel?"),
            ("private func installMenu()", "func installMenu()"),
            ("private func showPet()", "func showPet()"),
            ("private func hidePet()", "func hidePet()"),
            ("private func setMenuState(", "func setMenuState("),
        ]:
            self.assertEqual(source.count(before), 1, before)
            source = source.replace(before, after)
        self.assertEqual(source.count("\nMainActor.assumeIsolated {"), 1)
        source = source.split("\nMainActor.assumeIsolated {")[0]
        with tempfile.TemporaryDirectory(prefix="hourly-menu-test-") as directory:
            root = Path(directory)
            delegate = root / "AppDelegate.swift"
            delegate.write_text(source)
            binary = root / "menu-bar-smoke"
            cache = Path(tempfile.gettempdir()) / "hourly-rate-swift-cache"
            cache.mkdir(exist_ok=True)
            command = ["swiftc", "-module-cache-path", str(cache),
                       *(str(ROOT / ("macos/Sources/" + name)) for name in
                         ("AppInstanceLock.swift", "FloatingPet.swift", "ServiceBridge.swift", "ServiceLauncher.swift")),
                       str(delegate), str(ROOT / "macos/Tests/MenuBarSmoke.swift"), "-o", str(binary)]
            compiled = subprocess.run(command, capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("MENU_BAR_SMOKE_OK", result.stdout)
            print(result.stdout.strip())
