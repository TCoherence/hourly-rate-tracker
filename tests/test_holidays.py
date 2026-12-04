"""Work-calendar presets, overrides, and compatibility with local backups."""
from datetime import date
import http.client
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from backend.application import Application
from backend.http import LocalServer, handler_for
from backend.storage.binary_backup import validate_sqlite_backup
from backend.storage.exporting import json_backup, validate_backup
from backend.domain.holidays import day_kind, holiday_month, preset_holidays
from backend.storage.store import Store, validate_settings


class HolidayPresetTests(unittest.TestCase):
    def test_us_federal_current_dates_and_cross_year_observation(self):
        dates = preset_holidays(2026, 'us_federal')
        self.assertEqual(dates[date(2026, 1, 1)], 'new_years_day')
        self.assertEqual(dates[date(2026, 1, 19)], 'martin_luther_king_jr_day')
        self.assertEqual(dates[date(2026, 6, 19)], 'juneteenth')
        self.assertEqual(dates[date(2026, 7, 3)], 'independence_day')
        self.assertEqual(dates[date(2026, 11, 26)], 'thanksgiving')
        self.assertEqual(len(dates), 11)
        self.assertEqual(preset_holidays(2021, 'us_federal')[date(2021, 12, 31)], 'new_years_day')
        self.assertNotIn(date(2022, 1, 1), preset_holidays(2022, 'us_federal'))
        self.assertEqual(preset_holidays(2023, 'us_federal')[date(2023, 1, 2)], 'new_years_day')

    def test_federal_historical_introduction_and_supported_range(self):
        self.assertEqual(preset_holidays(1970, 'us_federal'), {})
        self.assertNotIn('martin_luther_king_jr_day', preset_holidays(1985, 'us_federal').values())
        self.assertIn('martin_luther_king_jr_day', preset_holidays(1986, 'us_federal').values())
        self.assertNotIn('juneteenth', preset_holidays(2020, 'us_federal').values())
        self.assertIn('juneteenth', preset_holidays(2021, 'us_federal').values())
        self.assertEqual(preset_holidays(1976, 'us_federal')[date(1976, 10, 25)], 'veterans_day')
        self.assertEqual(preset_holidays(2026, 'none'), {})
        self.assertIsInstance(preset_holidays(9999, 'us_federal'), dict)

    def test_personal_override_wins_without_turning_weekend_into_a_paid_day(self):
        settings = validate_settings({'holiday_calendar':'us_federal', 'holiday_overrides':[
            {'date':'2026-11-26', 'kind':'workday'},
            {'date':'2026-11-27', 'kind':'paid_holiday'},
            {'date':'2026-11-28', 'kind':'workday'},
        ]})
        self.assertEqual(day_kind(date(2026,11,26), settings), 'workday')
        self.assertEqual(day_kind(date(2026,11,27), settings), 'paid_holiday')
        self.assertEqual(day_kind(date(2026,11,28), settings), 'workday')
        self.assertEqual(day_kind(date(2026,11,29), settings), 'off')
        settings['holiday_overrides'] = []
        self.assertEqual(day_kind(date(2026,11,26), settings), 'paid_holiday')
        self.assertEqual(day_kind(date(2026,11,27), settings), 'workday')

    def test_overrides_are_validated_and_sorted(self):
        settings = validate_settings({'holiday_overrides':[
            {'date':'2026-12-31', 'kind':'workday'},
            {'date':'2026-01-01', 'kind':'paid_holiday'},
        ]})
        self.assertEqual([row['date'] for row in settings['holiday_overrides']], ['2026-01-01','2026-12-31'])
        for patch in [
            {'holiday_calendar':'unknown'}, {'holiday_calendar':None},
            {'holiday_overrides':{}}, {'holiday_overrides':[{'date':'2026-02-30','kind':'workday'}]},
            {'holiday_overrides':[{'date':'2026-1-01','kind':'workday'}]},
            {'holiday_overrides':[{'date':'2026-01-01','kind':[]}]},
            {'holiday_overrides':[{'date':'2026-01-01','kind':'unpaid'}]},
            {'holiday_overrides':[{'date':'2026-01-01','kind':'workday','extra':1}]},
            {'holiday_overrides':[{'date':'2026-01-01','kind':'workday'}]*2},
        ]:
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                validate_settings(patch)

    def test_month_preview_is_strict_and_independent_of_personal_settings(self):
        result = holiday_month('2026-11', 'us_federal')
        self.assertIn({'date':'2026-11-26', 'id':'thanksgiving'}, result['holidays'])
        self.assertEqual(holiday_month('2026-11', 'none')['holidays'], [])
        for month in ('2026-00', '2026-13', '2026-1', 'bad', '0000-01'):
            with self.subTest(month=month), self.assertRaises(ValueError):
                holiday_month(month, 'us_federal')
        with self.assertRaises(ValueError):
            holiday_month('2026-11', 'unknown')

    def test_legacy_settings_and_json_backup_roundtrip(self):
        with tempfile.TemporaryDirectory() as directory:
            store = Store(directory)
            try:
                old = store.settings()
                old.pop('holiday_calendar')
                old.pop('holiday_overrides')
                store._set('settings', old)
                store.db.commit()
                self.assertEqual(store.settings()['holiday_calendar'], 'none')
                self.assertEqual(store.settings()['holiday_overrides'], [])
                desired = [{'date':'2026-11-27', 'kind':'paid_holiday'}]
                store.save_settings({'holiday_calendar':'us_federal', 'holiday_overrides': desired})
                payload = json_backup(store.export_snapshot(), 1794330000.0)
                restored = validate_backup(payload, directory=directory)['settings']
                self.assertEqual(restored['holiday_calendar'], 'us_federal')
                self.assertEqual(restored['holiday_overrides'], desired)
                del payload['settings']['holiday_calendar']
                del payload['settings']['holiday_overrides']
                restored_old = validate_backup(payload, directory=directory)['settings']
                self.assertEqual(restored_old['holiday_calendar'], 'none')
                self.assertEqual(restored_old['holiday_overrides'], [])
            finally:
                store.close()

    def test_sqlite_backups_and_settings_change_preserve_tracking_and_samples(self):
        with tempfile.TemporaryDirectory() as directory:
            store = Store(directory)
            try:
                store.save_settings({'provider':'script', 'status_script_path':'/tmp/example-status',
                                     'tracking_enabled':True})
                store.record(1794330000.0, 'connected')
                store.sync(1794330000.0)
                before = store.export_snapshot()['observations']
                previous = store.settings()
                previous.pop('holiday_calendar')
                previous.pop('holiday_overrides')
                store._set('settings', previous)
                store.db.commit()
                with sqlite3.connect(':memory:') as old_backup:
                    store.db.backup(old_backup)
                    safe = validate_sqlite_backup(old_backup, store, 1794331000.0)
                    self.assertEqual(safe['settings']['holiday_calendar'], 'none')
                    self.assertEqual(safe['settings']['holiday_overrides'], [])
                adjustments = [{'date':'2026-11-27','kind':'paid_holiday'}]
                store.save_settings({'holiday_calendar':'us_federal', 'holiday_overrides':adjustments})
                self.assertTrue(store.settings()['tracking_enabled'])
                self.assertEqual(store.export_snapshot()['observations'], before)
                with sqlite3.connect(':memory:') as backup:
                    store.db.backup(backup)
                    safe = validate_sqlite_backup(backup, store, 1794331000.0)
                    self.assertEqual(safe['settings']['holiday_calendar'], 'us_federal')
                    self.assertEqual(safe['settings']['holiday_overrides'], adjustments)
            finally:
                store.close()


class HolidayAPITests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.app = Application(self.temp.name, detector=lambda _: ('unknown', 'test'))
        self.server = LocalServer(('127.0.0.1', 0), handler_for(self.app))
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={'poll_interval':.01}, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)
        self.app.close()
        self.temp.cleanup()

    def request(self, path, auth=True):
        port = self.server.server_address[1]
        headers = {'Host':f'127.0.0.1:{port}'}
        if auth:
            headers['X-Session-Token'] = self.app.session_token
        conn = http.client.HTTPConnection('127.0.0.1', port, timeout=3)
        try:
            conn.request('GET', path, headers=headers)
            result = conn.getresponse()
            return result.status, json.loads(result.read())
        finally:
            conn.close()

    def test_authenticated_preview_and_invalid_month(self):
        url = '/api/holiday-calendar?month=2026-11&calendar=us_federal'
        self.assertEqual(self.request(url, auth=False)[0], 401)
        status, result = self.request(url)
        self.assertEqual(status, 200)
        self.assertIn({'date':'2026-11-26', 'id':'thanksgiving'}, result['holidays'])
        self.assertEqual(self.request('/api/holiday-calendar?month=2026-13&calendar=none')[0], 400)


if __name__ == '__main__':
    unittest.main()
