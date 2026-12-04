"""Fixed pay is independent of unknown work; uncertainty is retained."""
from datetime import date, datetime
import unittest
from zoneinfo import ZoneInfo

from backend.domain.core import calendar_month, summarize


ZONE = ZoneInfo('America/Los_Angeles')
SETTINGS = {'annual_salary': 208800, 'timezone': str(ZONE), 'workdays': [0, 1, 2, 3, 4]}


def at(value):
    return datetime.fromisoformat(value).replace(tzinfo=ZONE).timestamp()


def work(day, hours):
    start = at(day + 'T09:00')
    return [{'ts': start + offset, 'state': 'connected'}
            for offset in range(0, int(hours * 3600) + 1, 30)]


class UnknownIncomeTests(unittest.TestCase):
    def test_elapsed_unknown_workdays_are_paid_but_not_recorded_as_work(self):
        rows = work('2026-11-09', 8)
        result = summarize(rows, SETTINGS, 'week', at('2026-11-12T18:00'))
        self.assertEqual(result['income'], 4 * 800)
        self.assertEqual(result['work_hours'], 8)
        self.assertEqual(result['actual_rate'], 400)
        self.assertEqual(result['recorded_days'], 1)
        days = {d['date']: d for d in result['period_days']}
        self.assertEqual(days['2026-11-11']['status'], 'unknown')
        self.assertEqual(days['2026-11-11']['unknown_hours'], 24)
        self.assertEqual(days['2026-11-11']['income'], 800)
        self.assertIsNone(days['2026-11-11']['actual_rate'])
        self.assertEqual(days['2026-11-12']['unknown_hours'], 18)
        self.assertEqual(result['unknown_hours'], 16 + 24 + 24 + 18)
        self.assertTrue(any(s['state'] == 'unknown' for s in result['timeline']))
        month = calendar_month(rows, SETTINGS, date(2026, 11, 1), at('2026-11-12T18:00'))
        future = next(d for d in month if d['date'] == '2026-11-13')
        self.assertEqual((future['status'], future['unknown_hours'], future['income']), ('future', 0, 0))

    def test_unknown_workday_earns_salary_without_dividing_by_zero(self):
        today = summarize([], SETTINGS, 'today', at('2026-11-09T12:00'))
        self.assertEqual(today['income'], 800)
        self.assertEqual(today['work_hours'], 0)
        self.assertEqual(today['unknown_hours'], 12)
        self.assertIsNone(today['actual_rate'])
        self.assertFalse(today['rate_floor_applied'])
        # Existing one-hour floor applies only to positive work, not zero.
        half = summarize(work('2026-11-09', .5), SETTINGS, 'today', at('2026-11-09T10:00'))
        self.assertEqual(half['actual_rate'], 800)
        self.assertTrue(half['rate_floor_applied'])

    def test_night_and_manual_pause_exclude_unknown_even_without_samples(self):
        settings = {**SETTINGS, 'night_pause_enabled': True,
                    'night_pause_start': '00:00', 'night_pause_end': '09:00',
                    'manual_pauses': [{'start': at('2026-11-12T10:00'),
                                       'end': at('2026-11-12T11:00')}]}
        result = summarize([], settings, 'today', at('2026-11-12T12:00'))
        self.assertEqual(result['unknown_hours'], 2)  # 09–10 and 11–12.
        self.assertEqual(result['work_hours'], 0)
        # The same accounting applies when VPN explicitly reports unknown.
        start = at('2026-11-12T00:00')
        samples = [{'ts': start + offset, 'state': 'unknown'} for offset in range(0, 12 * 3600 + 1, 30)]
        observed = summarize(samples, settings, 'today', at('2026-11-12T12:00'))
        self.assertEqual(observed['unknown_hours'], 2)
        # Explicit manual work overrides the automatic night pause.
        manual = [{'date': '2026-11-12', 'kind': 'intervals', 'intervals': [],
                   'unknown_corrections': [{'id': 'b' * 32, 'start': '07:00', 'end': '08:00',
                                            'state': 'work'}]}]
        corrected = summarize(samples, settings, 'today', at('2026-11-12T12:00'), manual_entries=manual)
        self.assertEqual(corrected['unknown_hours'], 2)
        self.assertEqual(corrected['work_hours'], 1)

    def test_unknown_hours_follow_elapsed_seconds_across_dst(self):
        for day, following, expected in [('2026-03-08', '2026-03-09', 23),
                                         ('2026-11-01', '2026-11-02', 25)]:
            with self.subTest(day=day):
                result = summarize([], SETTINGS, 'month', at(following + 'T00:00'))
                entry = next(item for item in result['period_days'] if item['date'] == day)
                self.assertEqual(entry['unknown_hours'], expected)

    def test_sleep_pause_and_individual_corrections_remove_only_their_unknown_spans(self):
        now = at('2026-11-12T12:00')
        sleeps = [{'start': at('2026-11-12T10:00'), 'end': at('2026-11-12T11:00'),
                   'state': 'unknown', 'last_sample_ts': None}]
        manual = [{'date': '2026-11-12', 'kind': 'intervals', 'intervals': [],
                   'unknown_corrections': [{'id': 'a' * 32, 'start': '08:00', 'end': '09:00',
                                            'state': 'work'}]}]
        result = summarize([], SETTINGS, 'today', now, manual_entries=manual, sleep_intervals=sleeps)
        self.assertEqual(result['unknown_hours'], 10)
        self.assertEqual(result['work_hours'], 1)
        self.assertEqual(result['income'], 800)

    def test_past_daily_total_confirms_day_without_altering_other_unknown_days(self):
        manual = [{'date': '2026-11-10', 'kind': 'daily_total', 'hours': 6}]
        result = summarize([], SETTINGS, 'week', at('2026-11-11T12:00'), manual_entries=manual)
        days = {d['date']: d for d in result['period_days']}
        self.assertEqual(days['2026-11-10']['unknown_hours'], 0)
        self.assertEqual(days['2026-11-10']['work_hours'], 6)
        self.assertEqual(days['2026-11-09']['unknown_hours'], 24)
        self.assertEqual(result['unknown_hours'], 36)
        self.assertEqual(result['income'], 2400)

    def test_missing_salary_for_unknown_paid_day_remains_unpriced(self):
        settings = {**SETTINGS, 'annual_salary': None,
                    'salary_history': [{'effective_from': '2026-11-10', 'annual_salary': 208800}]}
        result = summarize(work('2026-11-10', 8), settings, 'week', at('2026-11-10T18:00'))
        self.assertTrue(result['salary_incomplete'])
        self.assertIsNone(result['income'])
        self.assertIsNone(result['actual_rate'])


if __name__ == '__main__':
    unittest.main()
