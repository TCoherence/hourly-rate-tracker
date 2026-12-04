"""Editing the published part of an active run must preserve its live tail."""
from datetime import datetime
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zoneinfo import ZoneInfo

from backend.application import Application

ZONE = ZoneInfo('America/Los_Angeles')
DAY = '2026-11-15'
def at(h, m=0, s=0):
    return datetime(2026, 11, 15, h, m, s, tzinfo=ZONE).timestamp()


class ActiveSnapshotEditTests(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.app = Application(self.tmp.name, detector=lambda _: ('disabled', 'test'))
        self.app.store.save_settings({'timezone': str(ZONE), 'provider': 'script',
                                      'status_script_path': '/tmp/example-status', 'tracking_enabled': True})
        for offset in range(0, 181, 15):
            self.observe(at(9) + offset)
        self.app.store.sync(at(9, 3))
        self.observe(at(9, 3, 15))

    def tearDown(self):
        self.app.close()
        self.tmp.cleanup()

    def observe(self, ts, state='connected'):
        self.app.store.record(ts, state)
        self.app.collector.last_checked, self.app.collector.state = ts, state

    def snapshot(self, now=at(9, 3, 20)):
        with patch('time.time', return_value=now):
            return self.app.history_day(DAY)

    def entry(self, snapshot):
        return {'date': DAY, 'kind': 'intervals_override',
                'intervals': [{'start': '09:00', 'end': '09:02'}],
                'edit_cutoff': snapshot['edit_cutoff'], 'edit_revision': snapshot['edit_revision'],
                'active_run_start': snapshot['active_tracking']['start'],
                'active_snapshot_seq': snapshot['active_snapshot_seq'],
                'active_timezone': snapshot['timezone'],
                'active_settings_revision': snapshot['active_settings_revision']}

    def save(self, entry, now=at(9, 3, 20)):
        with patch('time.time', return_value=now):
            return self.app.save_manual_entries([entry])

    def test_correction_only_applies_to_published_snapshot_then_auto_continues(self):
        snapshot = self.snapshot()
        self.assertTrue(snapshot['active_snapshot_edit_supported'])
        self.assertEqual(snapshot['edit_cutoff'], at(9, 3))
        self.assertEqual(snapshot['editable_intervals'], [{'start': '09:00', 'end': '09:03'}])
        before = self.app.store.recent_samples(at(8), at(10))
        self.observe(at(9, 3, 30))  # a new, unpublished sample while the user edits
        self.save(self.entry(snapshot), at(9, 3, 31))
        self.app.store.sync(at(9, 3, 31))
        detail = self.snapshot(at(9, 3, 35))
        self.assertTrue(any(p['start'][11:16] == '09:02' and p['state'] == 'disconnected' and p['source'] == 'manual_override' for p in detail['segments']))
        self.assertTrue(any(p['start'][11:16] == '09:03' and p['state'] == 'connected' and p['source'] == 'vpn' for p in detail['segments']))
        self.assertEqual(self.app.store.recent_samples(at(8), at(10))[1:], before)
        self.app.delete_manual_entry(DAY)
        self.assertEqual(self.app.store.manual_entries(), [])
        self.assertTrue(any(p['start'][11:16] == '09:00' and p['end'][11:19] == '09:03:30' and p['state'] == 'connected'
                            for p in self.snapshot(at(9, 3, 35))['segments']))

    def test_rejects_stale_pause_reconnect_settings_and_late_samples(self):
        snapshot = self.snapshot()
        entry = self.entry(snapshot)
        self.app.store.record(at(9, 2, 45), 'connected')
        with self.assertRaisesRegex(ValueError, '快照已变化'):
            self.save(entry)
        self.assertEqual(self.app.store.manual_entries(), [])
        # A freshly opened editor is invalidated if the connection changes.
        snapshot = self.snapshot()
        self.observe(at(9, 3, 25), 'unknown')
        with self.assertRaisesRegex(ValueError, '状态或时区'):
            self.save(self.entry(snapshot), at(9, 3, 26))
        self.assertEqual(self.app.store.manual_entries(), [])

    def test_previous_correction_and_its_tail_can_be_edited_without_resurrection(self):
        with patch('time.time', return_value=at(9, 3, 20)):
            self.app.store.save_manual_entries([{'date': DAY, 'kind': 'intervals_override',
                'edit_cutoff': int(at(9, 1)), 'edit_revision': self.app.store.manual_revision(DAY),
                'intervals': [{'start':'09:00', 'end':'09:02'}], 'present_end':'09:02'}], now=at(9, 3, 20))
        snapshot = self.snapshot()
        self.assertFalse(snapshot['active_tracking']['save_blocked'])
        entry = self.entry(snapshot)
        entry['intervals'] = [{'start':'09:00', 'end':'09:01'}]
        self.save(entry)
        detail = self.snapshot()
        self.assertTrue(any(p['start'][11:16] == '09:01' and p['state'] == 'disconnected' for p in detail['segments']))
        self.assertFalse(any(p['start'][11:16] == '09:01' and p['state'] == 'connected' for p in detail['segments']))

    def test_pause_sleep_rule_change_and_concurrent_edit_reject_old_snapshot(self):
        snapshot = self.snapshot()
        entry = self.entry(snapshot)
        with patch('time.time', return_value=at(9, 3, 22)):
            self.app.collector.set_manual_pause(True)
        with self.assertRaisesRegex(ValueError, '状态或时区'):
            self.save(entry, at(9, 3, 23))
        self.assertEqual(self.app.store.manual_entries(), [])

    def test_sleep_event_or_changed_configuration_rejects_snapshot(self):
        snapshot = self.snapshot()
        entry = self.entry(snapshot)
        self.app.collector.power_events.put(('sleep', at(9, 3, 21), 'connected', at(9, 3, 15)))
        with self.assertRaisesRegex(ValueError, '状态或时区'):
            self.save(entry, at(9, 3, 22))
        self.app.collector.power_events.get_nowait()
        self.app.store.save_settings({'pause_on_sleep': False})
        with self.assertRaisesRegex(ValueError, '状态或时区'):
            self.save(entry, at(9, 3, 22))
        self.assertEqual(self.app.store.manual_entries(), [])

    def test_older_client_still_cannot_override_an_active_run(self):
        snapshot = self.snapshot()
        entry = self.entry(snapshot)
        for key in ('active_run_start', 'active_snapshot_seq', 'active_timezone', 'active_settings_revision'):
            del entry[key]
        with self.assertRaisesRegex(ValueError, '进行中'):
            self.save(entry)
        self.assertEqual(self.app.store.manual_entries(), [])

    def test_stale_manual_revision_and_next_day_are_rejected(self):
        snapshot = self.snapshot()
        entry = self.entry(snapshot)
        self.app.store.save_manual_entries([{'date':DAY, 'kind':'intervals',
            'intervals':[{'start':'08:00', 'end':'08:10'}]}], now=at(9,3,20))
        with self.assertRaisesRegex(ValueError, '当天记录已发生变化'):
            self.save(entry)
        self.assertEqual(self.app.store.manual_entries()[0]['kind'], 'intervals')
        tomorrow = datetime(2026, 11, 16, 0, 0, tzinfo=ZONE).timestamp()
        with self.assertRaisesRegex(ValueError, '状态或时区'):
            self.save(entry, tomorrow)


if __name__ == '__main__':
    unittest.main()
