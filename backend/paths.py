"""Paths shared by the source checkout and the bundled local service."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Capture at import. A still-running server can read updated static files
# from disk long before its Python modules are reloaded.
SERVICE_INFO = {"version": (ROOT / "VERSION").read_text(encoding="ascii").strip(), "revision": 1}
SERVICE_IDENTITY = "{version}/{revision}".format(**SERVICE_INFO)
