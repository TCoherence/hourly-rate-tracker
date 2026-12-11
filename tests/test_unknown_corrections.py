"""Local unknown decisions never rewrite observations or unrelated intervals."""
from datetime import datetime
from http.server import BaseHTTPRequestHandler
import json
from tempfile import TemporaryDirectory
import threading
import unittest
from unittest.mock import patch
import urllib.error
import urllib.request
from zoneinfo import ZoneInfo

from backend.application import Application
from backend.http import LocalServer, handler_for
from backend.storage.binary_backup import snapshot_file
from backend.domain.core import summarize
from backend.storage.exporting import serialize_backup, validate_backup

ZONE = ZoneInfo('America/Los_Angeles')
DAY = '2026-11-19'
def at(h, m=0, s=0, *, day=19):
    return datetime(2026, 11, day, h, m, s, tzinfo=ZONE).timestamp()


class UnknownCorrectionTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.app = Application(self.temp.name, detector=lambda _: ('disabled', 'test'))
        self.app.store.save_settings({'timezone': str(ZONE), 'annual_salary': 104000})
        self.now = at(12, day=20)

    def tearDown(self):
        self.app.close()
        self.temp.cleanup()

    def snapshot(self, day=DAY):
        with patch('time.time', return_value=self.now):
            return self.app.history_day(day)

    def add(self, start, end, state='work', snapshot=None, day=DAY):
        snapshot = snapshot or self.snapshot(day)
        with patch('time.time', return_value=self.now):
            return self.app.resolve_unknown({'date': day, 'start': start, 'end': end,
                                             'state': state, 'revision': snapshot['unknown_revision']})

    def remove(self, snapshot, ident, day=DAY):
        with patch('time.time', return_value=self.now):
            return self.app.resolve_unknown({'date': day, 'id': ident, 'revision': snapshot['unknown_revision']}, delete=True)

    def samples_with_gap(self):
        for ts in range(int(at(9)), int(at(12)) + 1, 15):
            self.app.store.record(ts, 'unknown' if at(10) <= ts < at(11) else 'connected')
        self.app.store.sync(at(12))

    def test_partial_resolution_preserves_known_unknown_and_raw_and_individual_undo(self):
        self.samples_with_gap()
        raw = self.app.store.published_samples()
        first = self.add('10:15', '10:45')
        ident = first['unknown_corrections'][0]['id']
        second = self.add('10:45', '11:00', 'nonwork', first)
        self.assertEqual(len(second['unknown_corrections']), 2)
        self.assertEqual(self.app.store.published_samples(), raw)
        by_source = [(p['start'][11:16], p['end'][11:16], p['state'], p['source']) for p in second['segments']]
        self.assertIn(('10:00', '10:15', 'unknown', 'vpn'), by_source)
        self.assertIn(('10:15', '10:45', 'connected', 'unknown_correction'), by_source)
        self.assertIn(('10:45', '11:00', 'disconnected', 'unknown_correction'), by_source)
        with patch('time.time', return_value=self.now):
            total = summarize(raw, self.app.store.settings(), 'week', self.now, self.app.store.manual_entries(), [])
        self.assertAlmostEqual(total['work_hours'], 2.5)
        after = self.remove(second, ident)
        self.assertEqual(len(after['unknown_corrections']), 1)
        self.assertEqual(after['unknown_corrections'][0]['state'], 'nonwork')
        self.assertEqual(self.app.store.published_samples(), raw)

    def test_recorded_nonwork_resolves_only_selected_unknown_without_changing_fixed_salary(self):
        with patch('time.time', return_value=self.now):
            before = summarize([], self.app.store.settings(), 'week', self.now, [], [])
        day = next(d for d in before['days'] if d['date'] == DAY)
        self.assertEqual(day['status'], 'unknown')
        result = self.add('09:00', '10:00', 'nonwork')
        with patch('time.time', return_value=self.now):
            after = summarize([], self.app.store.settings(), 'week', self.now, self.app.store.manual_entries(), [])
        day = next(d for d in after['days'] if d['date'] == DAY)
        self.assertEqual(day['status'], 'partial')
        self.assertEqual(day['work_hours'], 0)
        self.assertEqual(after['income'], before['income'])
        self.assertAlmostEqual(before['unknown_hours'] - after['unknown_hours'], 1)
        self.assertTrue(any(p['state'] == 'unknown' for p in result['segments']))
        self.remove(result, result['unknown_corrections'][0]['id'])
        self.assertEqual(self.app.store.manual_entries(), [])

    def test_revision_conflicts_and_late_samples_do_not_write(self):
        snapshot = self.snapshot()
        self.app.store.record(at(9, 30), 'connected')
        with self.assertRaisesRegex(ValueError, '采样记录已变化'):
            self.add('09:00', '10:00', snapshot=snapshot)
        self.assertEqual(self.app.store.manual_entries(), [])
        snapshot = self.snapshot()
        self.app.store.save_settings({'currency': 'EUR'})
        with self.assertRaisesRegex(ValueError, '变化'):
            self.add('09:00', '10:00', snapshot=snapshot)
        self.assertEqual(self.app.store.manual_entries(), [])

    def test_future_active_and_overlapping_ranges_rejected(self):
        for stamp in (at(9, day=20), at(9, 0, 15, day=20), at(9, 1, day=20)):
            self.app.store.record(stamp, 'unknown')
        self.app.store.sync(at(9, 1, day=20))
        self.now = at(9, 3, day=20)
        day = '2026-11-20'
        snap = self.snapshot(day)
        with self.assertRaisesRegex(ValueError, '已同步'):
            self.add('09:00', '09:02', snapshot=snap, day=day)
        result = self.add('09:00', '09:01', snapshot=snap, day=day)
        with self.assertRaisesRegex(ValueError, '不再完全未知'):
            self.add('09:00', '09:01', snapshot=result, day=day)
        self.assertEqual(len(self.app.store.manual_entries()[0]['unknown_corrections']), 1)

    def test_ordinary_edits_and_deletes_preserve_local_resolutions_and_prevent_total_mix(self):
        snap = self.add('09:00', '10:00')
        with patch('time.time', return_value=self.now):
            self.app.store.save_manual_entries([{'date': DAY, 'kind': 'intervals', 'intervals': [{'start': '11:00', 'end': '12:00'}]}], now=self.now)
            self.assertEqual(len(self.app.store.manual_entries()[0]['unknown_corrections']), 1)
            self.app.delete_manual_entry(DAY)
            preserved = self.app.store.manual_entries()[0]
            self.assertEqual(preserved['intervals'], [])
            self.assertEqual(len(preserved['unknown_corrections']), 1)
            with self.assertRaisesRegex(ValueError, '未知时段'):
                self.app.store.save_manual_entries([{'date': DAY, 'kind': 'daily_total', 'hours': 8}], now=self.now)
            self.app.store.save_manual_entries([{'date': DAY, 'kind': 'intervals_override', 'intervals': [{'start': '08:00', 'end': '09:00'}]}], now=self.now)
            snap = self.app.history_day(DAY)
            self.app.resolve_unknown({'date': DAY, 'id': snap['unknown_corrections'][0]['id'], 'revision': snap['unknown_revision']}, delete=True)
            self.app.delete_manual_entry(DAY)
            self.assertEqual(self.app.store.manual_entries(), [])
            self.app.store.save_manual_entries([{'date': DAY, 'kind': 'daily_total', 'hours': 8}], now=self.now)

    def test_total_estimate_reports_unavailable_and_dst_safe_ranges_are_available(self):
        self.app.store.save_manual_entries([{'date': DAY, 'kind': 'daily_total', 'hours': 8}], now=self.now)
        self.assertFalse(self.snapshot()['unknown_correction_available'])
        with self.assertRaisesRegex(ValueError, '估算'):
            self.add('09:00', '10:00')
        dst = self.snapshot('2026-11-01')
        self.assertTrue(dst['unknown_correction_available'])
        self.assertTrue(dst['unknown_has_clock_change'])
        self.assertEqual(dst['unknown_safe_ranges'], [{'start': '00:00', 'end': '00:59'},
                                                       {'start': '02:00', 'end': '24:00'}])

    def test_fall_clock_change_accepts_only_unique_continuous_ranges(self):
        day = '2026-11-01'
        before = self.app.store.export_snapshot()
        for start, end in [('00:00', '09:00'), ('00:30', '02:30'),
                           ('01:00', '01:30'), ('01:30', '02:30'), ('00:59', '01:00')]:
            with self.subTest(start=start, end=end):
                with self.assertRaisesRegex(ValueError, '重复|不存在|跨越'):
                    self.add(start, end, day=day)
                self.assertEqual(self.app.store.export_snapshot(), before)
        saved = self.add('09:00', '24:00', day=day)
        self.assertEqual([(c['start'], c['end']) for c in saved['unknown_corrections']], [('09:00', '24:00')])
        saved = self.add('00:00', '00:59', day=day, snapshot=saved)
        saved = self.add('02:00', '09:00', day=day, snapshot=saved)
        settings = self.app.store.settings()
        result = summarize([], settings, 'month', self.now, self.app.store.manual_entries())
        actual = next(item for item in result['period_days'] if item['date'] == day)
        self.assertAlmostEqual(actual['work_hours'], 22 + 59 / 60)
        for item in list(saved['unknown_corrections']):
            saved = self.remove(saved, item['id'], day)
        self.assertEqual(saved['unknown_corrections'], [])
        self.assertEqual(self.app.store.export_snapshot()['observations'], before['observations'])

    def test_spring_clock_change_rejects_gap_and_crossing_but_accepts_later_range(self):
        day = '2026-03-08'
        snapshot = self.snapshot(day)
        self.assertEqual(snapshot['unknown_safe_ranges'], [{'start': '00:00', 'end': '01:59'},
                                                            {'start': '03:00', 'end': '24:00'}])
        for start, end in [('01:00', '03:30'), ('02:00', '02:30'), ('01:59', '03:00')]:
            with self.subTest(start=start, end=end), self.assertRaisesRegex(ValueError, '重复|不存在|跨越'):
                self.add(start, end, day=day)
        saved = self.add('09:00', '10:00', day=day)
        self.assertEqual(saved['unknown_corrections'][0]['start'], '09:00')

    def test_json_and_sqlite_roundtrip_and_restart(self):
        expected = self.add('09:00', '10:00', 'nonwork')['unknown_corrections']
        with patch('time.time', return_value=self.now):
            payload = json.loads(serialize_backup(self.app.store.export_snapshot(), self.now))
            safe = validate_backup(payload)
            backup = snapshot_file(self.app.store)
            with TemporaryDirectory() as other:
                target = Application(other, detector=lambda _: ('disabled', 'test'))
                try:
                    target.store.restore_snapshot(safe)
                    self.assertEqual(target.store.manual_entries()[0]['unknown_corrections'], expected)
                    target.restore_sqlite_backup(backup)
                    self.assertEqual(target.store.manual_entries()[0]['unknown_corrections'], expected)
                    target.close()
                    target = Application(other, detector=lambda _: ('disabled', 'test'))
                    self.assertEqual(target.store.manual_entries()[0]['unknown_corrections'], expected)
                finally:
                    target.close()
            backup.unlink()

    def test_legacy_confirmation_on_a_missing_clock_time_stays_readable_and_undoable(self):
        day = "2026-03-08"
        original = [{"id": "a"*32, "start": "02:30", "end": "03:30", "state": "work"},
                    {"id": "b"*32, "start": "10:00", "end": "11:00", "state": "work"}]
        self.app.store.set_unknown_corrections(day, original)
        with patch("time.time", return_value=self.now):
            payload = json.loads(serialize_backup(self.app.store.export_snapshot(), self.now))
            self.app.store.restore_snapshot(validate_backup(payload))
        detail = self.snapshot(day)
        self.assertEqual(detail["unknown_corrections"], original)
        self.assertEqual(detail["unresolved_unknown_ids"], ["a"*32])
        self.assertFalse(detail["unknown_correction_available"])
        self.assertEqual(self.app.store.manual_entries()[0]["unknown_corrections"], original)
        self.assertEqual([part["start"][11:16] for part in detail["segments"]
                          if part["source"] == "unknown_correction"], ["10:00"])
        updated = self.remove(detail, "a"*32, day)
        self.assertTrue(updated["unknown_correction_available"])
        self.assertEqual(updated["unknown_corrections"], original[1:])

    def test_note_only_container_can_be_backed_up_after_last_resolution_is_removed(self):
        result = self.add('09:00', '10:00')
        entry = self.app.store.manual_entries()[0]
        entry['note'] = 'keep this note'
        with self.app.store.lock, self.app.store.db:
            self.app.store.db.execute('UPDATE manual_entries SET payload=? WHERE date=?', (json.dumps(entry), DAY))
        result = self.snapshot()
        self.remove(result, result['unknown_corrections'][0]['id'])
        saved = self.app.store.manual_entries()[0]
        self.assertEqual(saved['note'], 'keep this note')
        self.assertEqual(saved['intervals'], [])
        with patch('time.time', return_value=self.now):
            payload = json.loads(serialize_backup(self.app.store.export_snapshot(), self.now))
            self.assertEqual(validate_backup(payload)['manual_entries'][0]['note'], 'keep this note')
            backup = snapshot_file(self.app.store)
            with TemporaryDirectory() as other:
                target = Application(other, detector=lambda _: ('disabled', 'test'))
                try:
                    target.restore_sqlite_backup(backup)
                    self.assertEqual(target.store.manual_entries()[0]['note'], 'keep this note')
                finally:
                    target.close()
            backup.unlink()

    def test_raw_unknown_covered_by_previous_day_override_is_read_only(self):
        self.app.store.save_manual_entries([{'date': DAY, 'kind':'intervals_override',
                                             'intervals':[{'start':'09:00','end':'10:00'}]}], now=self.now)
        snap = self.snapshot()
        self.assertTrue(snap['unknown_overridden'])
        self.assertEqual(snap['unknown_overridden'][0]['start'][11:16], '00:00')
        with self.assertRaisesRegex(ValueError, '不再完全未知'):
            self.add('11:00', '12:00', snapshot=snap)
        self.assertEqual(self.app.store.manual_entries()[0]['kind'], 'intervals_override')

    def test_daily_override_reports_daytime_unknown_not_nightly_pause(self):
        self.app.store.save_settings({'night_pause_enabled': True, 'night_pause_start': '00:00', 'night_pause_end': '09:00'})
        self.app.store.save_manual_entries([{'date': DAY, 'kind': 'intervals_override',
                                             'intervals': [{'start': '10:00', 'end': '11:00'}]}], now=self.now)
        before = self.app.store.export_snapshot()
        snap = self.snapshot()
        self.assertEqual([(p['start'][11:16], p['end'][11:16]) for p in snap['unknown_overridden']],
                         [('09:00', '10:00'), ('10:00', '11:00'), ('11:00', '00:00')])
        self.assertTrue(any(p['state'] == 'unknown' and p['source'] == 'vpn'
                            for p in snap['raw_segments']))
        self.assertTrue(any(p['source'] == 'manual_override' and p['state'] == 'connected'
                            and p['start'][11:16] == '10:00' and p['end'][11:16] == '11:00'
                            for p in snap['segments']))
        self.assertEqual(self.app.store.export_snapshot(), before)

    def test_day_override_reports_covered_sleep_unknown_but_not_sleep_pause(self):
        self.app.store.save_settings({'pause_on_sleep': False})
        for ts in range(int(at(9)), int(at(12)) + 1, 15):
            self.app.store.record(ts, 'connected')
        self.app.store.sync(at(12))
        self.app.store.begin_sleep(at(10), 'unknown', None)
        self.app.store.end_sleep(at(11))
        self.app.store.save_manual_entries([{'date': DAY, 'kind':'intervals_override',
                                             'intervals':[{'start':'09:00','end':'12:00'}]}], now=self.now)
        ranges = self.snapshot()['unknown_overridden']
        self.assertTrue(any(p['start'][11:16] == '10:00' and p['end'][11:16] == '11:00' for p in ranges))
        self.app.store.save_settings({'pause_on_sleep': True})
        ranges = self.snapshot()['unknown_overridden']
        self.assertFalse(any(p['start'][11:16] == '10:00' and p['end'][11:16] == '11:00' for p in ranges))

    def test_independent_resolution_retains_priority_and_undo_reveals_day_override(self):
        self.add('09:00', '10:00')
        self.app.store.save_manual_entries([{'date': DAY, 'kind':'intervals_override',
                                             'intervals':[{'start':'08:00','end':'09:00'}]}], now=self.now)
        snap = self.snapshot()
        self.assertTrue(any(p['source'] == 'unknown_correction' and p['state'] == 'connected'
                            and p['start'][11:16] == '09:00' for p in snap['segments']))
        removed = self.remove(snap, snap['unknown_corrections'][0]['id'])
        self.assertTrue(any(p['source'] == 'manual_override' and p['state'] == 'disconnected'
                            and p['start'][11:16] == '09:00' for p in removed['segments']))

    def test_night_unknown_can_be_explicitly_confirmed_as_work(self):
        self.app.store.save_settings({'night_pause_enabled': True, 'night_pause_start':'00:00', 'night_pause_end':'09:00'})
        snap = self.add('02:00', '03:00', 'work')
        self.assertEqual(snap['unknown_corrections'][0]['state'], 'work')
        self.assertTrue(any(p['source'] == 'unknown_correction' and p['state'] == 'connected' for p in snap['segments']))

    def test_closed_unknown_sleep_can_be_resolved_but_open_or_paused_sleep_cannot(self):
        self.app.store.save_settings({'pause_on_sleep': False})
        self.app.store.begin_sleep(at(9), 'unknown', None)
        self.app.store.end_sleep(at(10))
        snap = self.add('09:15', '09:30')
        self.assertEqual(snap['unknown_corrections'][0]['state'], 'work')
        self.app.store.begin_sleep(at(11), 'unknown', None)
        with self.assertRaisesRegex(ValueError, '尚未结束'):
            self.add('11:00', '11:15')
        self.app.store.end_sleep(at(12))
        self.app.store.save_settings({'pause_on_sleep': True})
        with self.assertRaisesRegex(ValueError, '不再完全未知'):
            self.add('11:00', '11:15')

    def test_day_rollover_invalidates_old_snapshot_and_dst_still_allows_undo(self):
        self.now = at(23, 59, day=19)
        snap = self.snapshot()
        self.now = at(0, 1, day=20)
        with self.assertRaisesRegex(ValueError, '变化'):
            self.add('09:00', '10:00', snapshot=snap)
        self.app.store.save_settings({'timezone': 'UTC'})
        dst_day = '2026-11-01'
        snap = self.add('09:00', '10:00', day=dst_day)
        ident = snap['unknown_corrections'][0]['id']
        # A full restore is atomic and intentionally brings its matching
        # settings along; an ordinary timezone-only edit is rejected.
        with self.assertRaisesRegex(ValueError, '已有未知时段确认'):
            self.app.store.save_settings({'timezone': str(ZONE)})
        self.remove(snap, ident, dst_day)
        self.app.store.save_settings({'timezone': str(ZONE)})
        self.app.store.save_settings({'timezone': 'UTC'})
        snap = self.add('09:00', '10:00', day=dst_day)
        ident = snap['unknown_corrections'][0]['id']
        # Simulate an imported older/custom database to check the undo escape
        # hatch independently of the new timezone-change guard.
        with self.app.store.lock, self.app.store.db:
            settings = self.app.store._get('settings')
            settings['timezone'] = str(ZONE)
            self.app.store._set('settings', settings)
        snap = self.snapshot(dst_day)
        self.assertTrue(snap['unknown_correction_available'])
        removed = self.remove(snap, ident, dst_day)
        self.assertEqual(removed['unknown_corrections'], [])

    def test_timezone_change_blocked_before_side_effects_until_confirmations_removed(self):
        before = self.add('09:00', '10:00')
        raw = self.app.store.published_samples()
        old_settings = self.app.store.settings()
        with self.assertRaisesRegex(ValueError, '已有未知时段确认'):
            self.app.collector.settings({'timezone': 'UTC', 'tracking_enabled': True, 'provider': 'script',
                               'status_script_path': '/tmp/example-status'})
        self.assertEqual(self.app.store.settings(), old_settings)
        self.assertEqual(self.app.store.published_samples(), raw)
        self.assertEqual(self.app.store.sleep_intervals(), [])
        # Re-submitting the existing zone and unrelated setting changes work.
        self.app.store.save_settings({'timezone': str(ZONE), 'currency': 'EUR'})
        current = self.snapshot()
        self.remove(current, current['unknown_corrections'][0]['id'])
        self.app.store.save_settings({'timezone': 'UTC'})
        self.assertEqual(self.app.store.settings()['timezone'], 'UTC')

    def test_timezone_guard_returns_actionable_http_error(self):
        self.add('09:00', '10:00')
        server = LocalServer(('127.0.0.1', 0), BaseHTTPRequestHandler)
        server.RequestHandlerClass = handler_for(self.app)
        thread = threading.Thread(target=server.serve_forever, kwargs={'poll_interval': .01}, daemon=True)
        thread.start()
        origin = 'http://127.0.0.1:' + str(server.server_address[1])
        request = urllib.request.Request(origin + '/api/settings',
            data=json.dumps({'timezone': 'UTC'}).encode(), method='POST',
            headers={'Content-Type':'application/json', 'Origin':origin,
                     'X-Session-Token':self.app.session_token, 'X-CSRF-Token':self.app.token})
        try:
            with self.assertRaises(urllib.error.HTTPError) as context:
                urllib.request.build_opener(urllib.request.ProxyHandler({})).open(request, timeout=5)
            self.assertEqual(context.exception.code, 400)
            self.assertEqual(json.load(context.exception)['error'], '已有未知时段确认，请先逐条撤销这些确认，再修改时区。')
        finally:
            server.shutdown(); server.server_close(); thread.join(timeout=5)

    def test_dashboard_count_and_atomic_restore_with_different_timezone(self):
        self.add('09:00', '10:00')
        with patch('time.time', return_value=self.now):
            self.assertEqual(self.app.dashboard('today')['unknown_correction_count'], 1)
            self.assertEqual(self.app.dashboard('today', demo=True)['unknown_correction_count'], 0)
            payload = validate_backup(json.loads(serialize_backup(self.app.store.export_snapshot(), self.now)))
        with TemporaryDirectory() as other:
            target = Application(other, detector=lambda _: ('disabled', 'test'))
            try:
                target.store.save_settings({'timezone': 'UTC'})
                target.store.set_unknown_corrections('2026-11-18', [{'id':'a'*32, 'start':'08:00', 'end':'09:00', 'state':'work'}])
                # Replacing the entire dataset includes matching settings, so
                # this is not the dangerous timezone-only edit.
                target.store.restore_snapshot(payload)
                self.assertEqual(target.store.settings()['timezone'], str(ZONE))
                self.assertEqual(target.store.manual_entries()[0]['date'], DAY)
            finally:
                target.close()
