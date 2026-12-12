"""Run the browser smoke test with no production data, VPN or browser profile."""
from datetime import datetime, timedelta
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
from zoneinfo import ZoneInfo

from backend.application import Application
from backend.http import LocalServer, handler_for
from scripts.build_frontend import ROOT


def main():
    chrome = (os.environ.get("CHROME_BIN") or shutil.which("google-chrome")
              or shutil.which("chromium") or "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    if not shutil.which(chrome):
        raise SystemExit("Chrome not found. Set CHROME_BIN to your Chrome or Chromium executable.")
    with tempfile.TemporaryDirectory(prefix="hourly-ui-") as temp:
        root = Path(temp)
        app = Application(root / "data", detector=lambda _: ("disabled", "synthetic"))
        try:
            app.store.save_settings({"currency": "JPY", "annual_salary": 424242, "timezone": "Asia/Tokyo"})
            yesterday = (datetime.now(ZoneInfo("Asia/Tokyo")).date() - timedelta(days=1)).isoformat()
            before = app.store.export_snapshot()
            with LocalServer(("127.0.0.1", 0), handler_for(app)) as server:
                thread = threading.Thread(target=server.serve_forever, args=(0.05,), daemon=True)
                thread.start()
                try:
                    # Pass the temporary session only over stdin, never a process argument or log.
                    url = f"http://127.0.0.1:{server.server_port}/#access={app.session_token}"
                    subprocess.run(["node", "tests/ui_smoke.mjs"], cwd=ROOT, check=True, timeout=75,
                                   input=json.dumps({"url": url, "chrome": chrome, "profile": str(root / "profile"),
                                                     "yesterday": yesterday}), text=True)
                finally:
                    server.shutdown()
                    thread.join(timeout=5)
            restored = {"date": yesterday, "kind": "daily_total", "hours": 8, "note": "synthetic-8"}
            if app.store.export_snapshot() != {**before, "manual_entries": [restored]}:
                raise AssertionError("Expected only the restored day and no edit history in the temporary database")
            if not app.display_numbers_hidden or not app.display_time_hidden:
                raise AssertionError("Live privacy settings were not restored")
        finally:
            app.close()


if __name__ == "__main__":
    main()
