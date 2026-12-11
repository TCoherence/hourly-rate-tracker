"""Exercise the actual SwiftUI button action against disposable app data."""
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


@unittest.skipUnless(sys.platform == 'darwin' and shutil.which('swiftc'), 'requires macOS and swiftc')
class FloatingButtonIntegrationTest(unittest.TestCase):
    def test_real_button_pause_resume(self):
        from datetime import datetime, timedelta, timezone
        from backend.application import Application
        from backend.http import LocalServer, handler_for

        with tempfile.TemporaryDirectory(prefix='hourly-floating-button-') as temp:
            root = Path(temp)
            pet = (ROOT / 'macos/Sources/FloatingPet.swift').read_text()
            delegate = (ROOT / 'macos/Sources/main.swift').read_text()
            def replace_once(source, old, new):
                self.assertEqual(source.count(old), 1, old)
                return source.replace(old, new)
            pet = replace_once(pet, 'private struct FloatingPetView: View', 'struct FloatingPetView: View')
            pet = replace_once(pet, 'private var expandedDetails: some View', 'var expandedDetails: some View')
            pet = replace_once(pet, '@Published fileprivate var detailsOpen', '@Published var detailsOpen')
            delegate = replace_once(delegate, 'private let model = FloatingPetModel()', 'let model = FloatingPetModel()')
            delegate = replace_once(delegate, 'private var client: ServiceBridge?', 'var client: ServiceBridge?')
            delegate = replace_once(delegate, 'private func apply(', 'func apply(')
            delegate = replace_once(delegate, 'private func togglePause()', 'func togglePause()')
            self.assertEqual(delegate.count('\nMainActor.assumeIsolated {'), 1)
            delegate = delegate.split('\nMainActor.assumeIsolated {')[0]
            (root / 'FloatingPet.swift').write_text(pet)
            (root / 'AppDelegate.swift').write_text(delegate)
            binary = root / 'button-integration'
            result = subprocess.run(['swiftc', '-module-cache-path', str(root / 'cache'),
                                     str(ROOT / 'macos/Sources/AppInstanceLock.swift'),
                                     str(root / 'FloatingPet.swift'),
                                     str(ROOT / 'macos/Sources/ServiceBridge.swift'),
                                     str(ROOT / 'macos/Sources/ServiceLauncher.swift'),
                                     str(root / 'AppDelegate.swift'),
                                     str(ROOT / 'macos/Tests/FloatingButtonIntegration.swift'),
                                     '-o', str(binary)], capture_output=True, text=True, timeout=120)
            self.assertEqual(result.returncode, 0, result.stderr)
            directory = root / 'data'
            app = Application(directory, detector=lambda _: ('connected', 'fixture'))
            app.store.save_settings({'timezone': 'UTC', 'provider': 'script',
                                     'status_script_path': '/tmp/fake-status', 'tracking_enabled': True})
            date = (datetime.now(timezone.utc).date() - timedelta(days=1)).isoformat()
            app.store.save_manual_entries([{'date': date, 'kind': 'intervals',
                                            'intervals': [{'start': '01:00', 'end': '02:00'}],
                                            'note': 'synthetic'}])
            app.collector.sample()
            app.collector.sync()
            before = app.store.export_snapshot()
            # Simulate a reached milestone independently of the time of day.
            dashboard = app.dashboard
            def after_target(period, demo=False):
                data = dashboard(period, demo)
                return {**data, 'summary': {**data['summary'], 'pet_stage': 'ready'}}
            app.dashboard = after_target
            server = LocalServer(('127.0.0.1', 0), handler_for(app))
            thread = threading.Thread(target=server.serve_forever, kwargs={'poll_interval': .01}, daemon=True)
            thread.start()
            try:
                fd = os.open(directory / 'access.json', os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                with os.fdopen(fd, 'w', encoding='utf-8') as stream:
                    json.dump({'port': server.server_address[1], 'session_token': app.session_token,
                               'pair_token': app.pair_token}, stream)
                result = subprocess.run([str(binary), str(directory)], capture_output=True, text=True, timeout=20)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.strip(), 'FLOATING_BUTTON_OK')
                after = app.store.export_snapshot()
                self.assertEqual(after['manual_entries'], before['manual_entries'])
                self.assertEqual(after['observations'][:len(before['observations'])], before['observations'])
                self.assertEqual([item['state'] for item in after['observations'][len(before['observations']):]],
                                 ['connected', 'unknown', 'connected'])
                pauses = after['settings']['manual_pauses']
                self.assertEqual(len(pauses), 1)
                self.assertIsNotNone(pauses[0]['end'])
            finally:
                server.shutdown()
                server.server_close()
                thread.join(timeout=5)
                app.close()
