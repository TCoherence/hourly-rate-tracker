"""Cross-process UI lock checks; never share the real app's bundle ID."""
import os
from pathlib import Path
import plistlib
import select
import shutil
import subprocess
import sys
import tempfile
import unittest
import uuid

ROOT = Path(__file__).resolve().parents[1]
SWIFTC = shutil.which('swiftc')


@unittest.skipUnless(sys.platform == 'darwin' and SWIFTC, 'requires macOS and swiftc')
class MacAppInstanceLockTests(unittest.TestCase):
    def test_competing_processes_and_secure_new_home(self):
        identifier = 'test.hourlyrate.lock.' + uuid.uuid4().hex
        with tempfile.TemporaryDirectory(prefix='hourly-ui-lock-test-') as tmp:
            tmp = Path(tmp)
            contents = tmp / 'LockProbe.app' / 'Contents'
            executable = contents / 'MacOS' / 'LockProbe'
            executable.parent.mkdir(parents=True)
            (contents / 'Info.plist').write_bytes(plistlib.dumps({
                'CFBundleIdentifier': identifier,
                'CFBundleExecutable': 'LockProbe',
                'CFBundleName': 'LockProbe',
                'CFBundlePackageType': 'APPL',
            }))
            cache = tmp / 'swift-cache'
            cache.mkdir()
            subprocess.run([SWIFTC, '-module-cache-path', str(cache),
                            str(ROOT / 'macos/Sources/AppInstanceLock.swift'),
                            str(ROOT / 'macos/Tests/AppInstanceLockProbe.swift'),
                            '-o', str(executable)], check=True, capture_output=True, text=True, timeout=90)
            first_tmp, second_tmp = tmp / 'first-temp', tmp / 'second-temp'
            first_tmp.mkdir()
            second_tmp.mkdir()
            lock_dir = tmp / 'isolated-locks'
            base_env = {**os.environ, 'HOURLY_RATE_TEST_BUNDLE_ID': identifier,
                        'HOURLY_RATE_TEST_LOCK_DIR': str(lock_dir)}
            first_env = {**base_env, 'TMPDIR': str(first_tmp)}
            second_env = {**base_env, 'TMPDIR': str(second_tmp)}
            first = None
            try:
                # Resolve the actual production default without writing there.
                # TMPDIR differs between processes; HOME is left untouched.
                path_a = subprocess.run([str(executable), 'path'], env=first_env,
                                        check=True, capture_output=True, text=True, timeout=10).stdout
                path_b = subprocess.run([str(executable), 'path'], env=second_env,
                                        check=True, capture_output=True, text=True, timeout=10).stdout
                self.assertTrue(path_a.strip() and path_a == path_b,
                                'default lock directory must not depend on TMPDIR')
                self.assertEqual(Path(path_a.strip()).parts[-3:],
                                 ('Library', 'Application Support', 'org.hourlyrate.ui-locks'))
                first = subprocess.Popen([str(executable), 'hold'], env=first_env,
                                         stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.PIPE, text=True)
                ready, _, _ = select.select([first.stdout], [], [], 10)
                self.assertTrue(ready, 'first test process did not acquire its lock')
                self.assertEqual(first.stdout.readline(), 'ACQUIRED\n')
                self.assertIsNone(first.poll())
                second = subprocess.run([str(executable), 'probe'], env=second_env,
                                        check=True, capture_output=True, text=True, timeout=10)
                self.assertEqual(second.stdout, 'BUSY\n')
                first.communicate(input='release\n', timeout=10)
                self.assertEqual(first.returncode, 0)
                third = subprocess.run([str(executable), 'probe'], env=second_env,
                                       check=True, capture_output=True, text=True, timeout=10)
                self.assertEqual(third.stdout, 'ACQUIRED\n')

                # A new account can lack both Library and Application Support.
                fake_home = tmp / 'fresh-home'
                fake_home.mkdir(mode=0o700)
                home_env = {**base_env, 'HOURLY_RATE_TEST_FAKE_HOME': str(fake_home)}
                fresh = subprocess.run([str(executable), 'home-probe'], env=home_env,
                                       check=True, capture_output=True, text=True, timeout=10)
                self.assertEqual(fresh.stdout, 'ACQUIRED\n')
                private_dir = fake_home / 'Library' / 'Application Support' / 'org.hourlyrate.ui-locks'
                self.assertTrue(private_dir.is_dir())
                self.assertEqual(private_dir.stat().st_mode & 0o777, 0o700)
                self.assertTrue((private_dir / (identifier + '.ui.lock')).is_file())

                # Neither parent may redirect lock creation via a symlink.
                for symlink_at in ('Library', 'Application Support'):
                    with self.subTest(symlink_at=symlink_at):
                        bad_home = tmp / ('bad-home-' + symlink_at.replace(' ', '-'))
                        target = tmp / ('unrelated-' + symlink_at.replace(' ', '-'))
                        bad_home.mkdir(mode=0o700)
                        target.mkdir(mode=0o700)
                        if symlink_at == 'Library':
                            (bad_home / 'Library').symlink_to(target, target_is_directory=True)
                        else:
                            library = bad_home / 'Library'
                            library.mkdir(mode=0o700)
                            (library / 'Application Support').symlink_to(target, target_is_directory=True)
                        bad_env = {**base_env, 'HOURLY_RATE_TEST_FAKE_HOME': str(bad_home)}
                        bad = subprocess.run([str(executable), 'home-probe'], env=bad_env,
                                             check=True, capture_output=True, text=True, timeout=10)
                        self.assertEqual(bad.stdout, 'REFUSED\n')
                        self.assertEqual(list(target.iterdir()), [])
            finally:
                if first is not None and first.poll() is None:
                    first.kill()
                    first.communicate(timeout=10)
                # TemporaryDirectory removes the isolated lock file only after
                # every test process has exited; the real app path is untouched.


if __name__ == '__main__':
    unittest.main()
