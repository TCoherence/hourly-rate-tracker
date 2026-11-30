"""Exercise synthetic SwiftUI artwork without touching the real service."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "requires macOS and swiftc")
@unittest.skipUnless(os.environ.get("HOURLY_WINDOW_EVENTS_TEST") == "1", "opt in on a macOS graphical session")
class DonkeyAnimationRenderTest(unittest.TestCase):
    def test_typing_changes_pose_without_fading_the_artwork(self):
        with tempfile.TemporaryDirectory(prefix="hourly-pet-alpha-") as directory:
            binary = Path(directory) / "animation-render"
            compiled = subprocess.run([
                "swiftc", "-module-cache-path", str(Path(directory) / "cache"),
                str(ROOT / "macos/Sources/FloatingPet.swift"),
                str(ROOT / "macos/Tests/DonkeyAnimationRender.swift"), "-o", str(binary),
            ], capture_output=True, text=True, timeout=120)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            rendered = subprocess.run([str(binary)], capture_output=True, text=True, timeout=20)
            self.assertEqual(rendered.returncode, 0, rendered.stderr)
            self.assertIn("DONKEY_ANIMATION_RENDER_OK", rendered.stdout)
