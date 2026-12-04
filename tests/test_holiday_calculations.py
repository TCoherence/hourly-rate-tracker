"""Paid-leave accounting must not fabricate observed work or extra annual pay."""
from datetime import date, datetime, timedelta
from pathlib import Path
import sys
import unittest
from zoneinfo import ZoneInfo

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from backend.domain.core import calendar_month, summarize
from backend.domain.holidays import day_kind

ZONE = ZoneInfo('America/Los_Angeles')
SETTINGS = {'annual_salary': 208800, 'timezone': str(ZONE),
            'workdays': [0, 1, 2, 3, 4], 'theoretical_daily_hours': 8,
            'holiday_calendar': 'us_federal', 'holiday_overrides': []}


def stamp(value):
    return datetime.fromisoformat(value).replace(tzinfo=ZONE).timestamp()


def observations(day, hours=8):
    begin = stamp(day + 'T09:00')
    return [{'ts': begin + second, 'state': 'connected'}
            for second in range(0, int(hours * 3600) + 1, 30)]


class PaidHolidayCalculationTests(unittest.TestCase):
    def test_unrecorded_holiday_has_reference_rate_without_inventing_work(self):
        result = summarize([], SETTINGS, 'today', stamp('2026-11-26T12:00'))
        day = result['period_days'][0]
        self.assertEqual(result['recorded_days'], 0)
        self.assertEqual(result['work_hours'], 0)
        self.assertEqual(result['paid_leave_hours'], 8)
        self.assertEqual(result['rate_denominator_hours'], 8)
        self.assertEqual(result['income'], 800)
        self.assertEqual(result['actual_rate'], result['theoretical_rate'])
        self.assertEqual(day['status'], 'unknown')
        self.assertEqual(day['day_kind'], 'paid_holiday')
        self.assertEqual(day['rate_status'], 'ready')
        self.assertEqual(day['work_hours'], 0)
        self.assertEqual(day['actual_rate'], 100)

    def test_worked_holiday_uses_only_unworked_standard_time_as_paid_leave(self):
        rows = observations('2026-11-26', hours=2)
        result = summarize(rows, SETTINGS, 'today', stamp('2026-11-26T12:00'))
        self.assertEqual(result['income'], 800)
        self.assertEqual(result['work_hours'], 2)
        self.assertEqual(result['paid_leave_hours'], 6)
        self.assertEqual(result['rate_denominator_hours'], 8)
        self.assertEqual(result['actual_rate'], 100)
        self.assertEqual(result['period_days'][0]['paid_leave_hours'], 6)
        self.assertEqual(result['period_days'][0]['rate_denominator_hours'], 8)
        self.assertEqual(result['period_days'][0]['scheduled_hours'], 0)

    def test_holiday_at_and_above_standard_hours_does_not_add_leave(self):
        for hours, expected_rate in ((8, 100), (12, 800 / 12)):
            with self.subTest(hours=hours):
                result = summarize(observations('2026-11-26', hours), SETTINGS,
                                   'today', stamp('2026-11-26T23:00'))
                self.assertEqual(result['work_hours'], hours)
                self.assertEqual(result['paid_leave_hours'], 0)
                self.assertEqual(result['rate_denominator_hours'], hours)
                self.assertEqual(result['income'], 800)
                self.assertAlmostEqual(result['actual_rate'], expected_rate)
                self.assertEqual(result['period_days'][0]['paid_leave_hours'], 0)

    def test_work_on_other_days_does_not_reduce_holiday_credit(self):
        rows = observations('2026-11-23', hours=8) + observations('2026-11-26', hours=2)
        result = summarize(rows, SETTINGS, 'week', stamp('2026-11-29T18:00'))
        self.assertEqual(result['work_hours'], 10)
        self.assertEqual(result['paid_leave_hours'], 6)
        self.assertEqual(result['rate_denominator_hours'], 16)
        self.assertEqual(result['income'], 4000)
        self.assertEqual(result['actual_rate'], 250)
        self.assertEqual(sum(day['paid_leave_hours'] for day in result['period_days']), 6)

    def test_holiday_credit_matches_daily_monthly_and_annual_summaries(self):
        settings = {**SETTINGS, 'holiday_calendar': 'none',
                    'holiday_overrides': [{'date': '2026-11-26', 'kind': 'paid_holiday'}]}
        rows = observations('2026-11-26', hours=2)
        now = stamp('2026-11-27T18:00')
        day = next(item for item in calendar_month(rows, settings, date(2026, 11, 1), now)
                   if item['date'] == '2026-11-26')
        for period in ('week', 'month', 'year'):
            with self.subTest(period=period):
                result = summarize(rows, settings, period, now)
                self.assertEqual(result['work_hours'], 2)
                self.assertEqual(result['paid_leave_hours'], 6)
                self.assertEqual(result['rate_denominator_hours'], 8)
                self.assertEqual(day['actual_rate'], 100)
                # Each wider period includes additional fixed-salary weekdays.
                self.assertEqual(result['income'], sum(item['income'] for item in result['period_days']))
                self.assertEqual(result['actual_rate'], result['income'] / 8)

    def test_short_week_has_four_workdays_and_one_paid_holiday(self):
        rows = sum((observations(day) for day in
                    ('2026-11-23', '2026-11-24', '2026-11-25', '2026-11-27')), [])
        result = summarize(rows, SETTINGS, 'week', stamp('2026-11-29T18:00'))
        self.assertEqual(result['work_hours'], 32)
        self.assertEqual(result['paid_leave_hours'], 8)
        self.assertEqual(result['rate_denominator_hours'], 40)
        self.assertEqual(result['scheduled_hours'], 32)
        self.assertEqual(result['income'], 4000)
        self.assertEqual(result['actual_rate'], 100)
        self.assertEqual(sum(day['income'] for day in result['period_days']), result['income'])
        self.assertEqual(sum(day['paid_leave_hours'] for day in result['period_days']), 8)

    def test_annual_paid_days_distribute_salary_once(self):
        # Recorded zero-hour workdays still earn their ordinary day salary;
        # paid holidays earn theirs without requiring VPN or manual records.
        start, end = date(2026, 1, 1), date(2027, 1, 1)
        manual = []
        day = start
        while day < end:
            if day_kind(day, SETTINGS) == 'workday' and day != date(2026, 12, 31):
                manual.append({'date': day.isoformat(), 'kind': 'daily_total', 'hours': 0})
            day += timedelta(days=1)
        begin = stamp('2026-12-31T09:00')
        rows = [{'ts': begin + offset, 'state': 'disconnected'} for offset in (0, 30)]
        result = summarize(rows, SETTINGS, 'year', stamp('2026-12-31T23:59'), manual)
        self.assertAlmostEqual(result['income'], SETTINGS['annual_salary'])
        self.assertAlmostEqual(result['theoretical_rate'], 100)
        self.assertEqual(result['paid_leave_hours'], 11 * 8)
        self.assertAlmostEqual(sum(day['income'] for day in result['period_days']), result['income'])

    def test_future_holiday_never_receives_income_or_paid_leave(self):
        now = stamp('2026-11-25T12:00')
        result = summarize([], SETTINGS, 'week', now)
        self.assertEqual(result['income'], 2400)  # Monday through Wednesday, not future Thanksgiving.
        self.assertEqual(result['paid_leave_hours'], 0)
        days = calendar_month([], SETTINGS, date(2026, 11, 1), now)
        thanksgiving = next(day for day in days if day['date'] == '2026-11-26')
        self.assertEqual(thanksgiving['day_kind'], 'paid_holiday')
        self.assertEqual(thanksgiving['status'], 'future')
        self.assertEqual(thanksgiving['income'], 0)
        self.assertEqual(thanksgiving['paid_leave_hours'], 0)

    def test_holiday_without_salary_is_unknown_pay_not_zero(self):
        result = summarize([], {**SETTINGS, 'annual_salary': None}, 'today', stamp('2026-11-26T12:00'))
        self.assertIsNone(result['income'])
        self.assertIsNone(result['actual_rate'])
        self.assertEqual(result['rate_status'], 'missing_salary')
        self.assertEqual(result['period_days'][0]['rate_status'], 'missing_salary')
        self.assertEqual(result['paid_leave_hours'], 8)

    def test_previous_workday_skips_paid_holidays(self):
        result = summarize(observations('2026-11-25'), SETTINGS, 'today', stamp('2026-11-27T18:00'))
        self.assertEqual(result['period_comparison']['start'], '2026-11-25')
        self.assertEqual(result['period_comparison']['actual_rate'], 100)

    def test_previous_complete_week_includes_unrecorded_holiday(self):
        rows = observations('2026-11-23')
        result = summarize(rows, SETTINGS, 'week', stamp('2026-11-30T12:00'))
        previous = result['period_comparison']
        self.assertEqual(previous['start'], '2026-11-23')
        self.assertEqual(previous['paid_leave_hours'], 8)
        self.assertEqual(previous['rate_denominator_hours'], 16)
        self.assertEqual(previous['actual_rate'], 250)

    def test_previous_complete_week_accounts_for_work_on_holiday(self):
        rows = observations('2026-11-23') + observations('2026-11-26', 2)
        result = summarize(rows, SETTINGS, 'week', stamp('2026-11-30T12:00'))
        previous = result['period_comparison']
        self.assertEqual(previous['paid_leave_hours'], 6)
        self.assertEqual(previous['rate_denominator_hours'], 16)
        self.assertEqual(previous['actual_rate'], 250)

    def test_personal_overrides_turn_weekend_into_workday_and_preset_into_workday(self):
        settings = {**SETTINGS, 'holiday_overrides': [
            {'date': '2026-11-26', 'kind': 'workday'},
            {'date': '2026-11-28', 'kind': 'workday'}]}
        rows = observations('2026-11-26') + observations('2026-11-28')
        result = summarize(rows, settings, 'week', stamp('2026-11-29T18:00'))
        self.assertEqual(result['paid_leave_hours'], 0)
        self.assertEqual(result['work_hours'], 16)
        self.assertAlmostEqual(result['income'], 6 * 208800 / 262)
        self.assertAlmostEqual(result['actual_rate'], (6 * 208800 / 262) / 16)
        self.assertEqual([d['day_kind'] for d in result['period_days'] if d['date'] in
                          ('2026-11-26', '2026-11-28')], ['workday', 'workday'])

    def test_salary_change_is_applied_per_holiday_date(self):
        settings = {**SETTINGS,
                    'salary_history': [{'effective_from': '2026-11-27', 'annual_salary': 417600}],
                    'holiday_overrides': [{'date': '2026-11-27', 'kind': 'paid_holiday'}]}
        result = summarize([], settings, 'week', stamp('2026-11-27T18:00'))
        self.assertEqual(result['income'], 4800)
        self.assertEqual(result['paid_leave_hours'], 16)
        self.assertEqual(result['actual_rate'], 300)
        holidays = [day for day in result['period_days'] if day['day_kind'] == 'paid_holiday']
        self.assertEqual([day['actual_rate'] for day in holidays], [100, 200])

    def test_short_theoretical_day_does_not_apply_observed_work_floor_to_leave(self):
        settings = {**SETTINGS, 'theoretical_daily_hours': 0.25}
        result = summarize([], settings, 'today', stamp('2026-11-26T12:00'))
        self.assertEqual(result['paid_leave_hours'], 0.25)
        self.assertEqual(result['rate_denominator_hours'], 0.25)
        self.assertEqual(result['actual_rate'], result['theoretical_rate'])
        self.assertFalse(result['rate_floor_applied'])
        self.assertFalse(result['period_days'][0]['rate_floor_applied'])

    def test_short_holiday_with_full_work_does_not_trigger_one_hour_floor(self):
        settings = {**SETTINGS, 'theoretical_daily_hours': 0.25}
        result = summarize(observations('2026-11-26', 0.25), settings,
                           'today', stamp('2026-11-26T12:00'))
        self.assertEqual(result['paid_leave_hours'], 0)
        self.assertEqual(result['rate_denominator_hours'], 0.25)
        self.assertEqual(result['actual_rate'], result['theoretical_rate'])
        self.assertFalse(result['rate_floor_applied'])
        self.assertFalse(result['period_days'][0]['rate_floor_applied'])

    def test_rolling_window_prorates_first_partial_holiday_across_dst(self):
        start = stamp('2025-03-09T12:00')  # 23-hour spring-forward day: 12 hours remain.
        now = start + 365 * 24 * 3600
        settings = {**SETTINGS, 'holiday_calendar': 'none',
                    'holiday_overrides': [{'date': '2025-03-09', 'kind': 'paid_holiday'}]}
        result = summarize([], settings, 'rolling_year', now)
        first = result['period_days'][0]
        self.assertEqual(first['date'], '2025-03-09')
        self.assertAlmostEqual(first['paid_leave_hours'], 8 * 12 / 23)
        self.assertAlmostEqual(result['paid_leave_hours'], first['paid_leave_hours'])
        self.assertAlmostEqual(result['income'], sum(day['income'] for day in result['period_days']))
        self.assertAlmostEqual(first['actual_rate'], (208800 / 262) / 8)

    def test_rolling_window_prorates_then_subtracts_work_in_first_holiday(self):
        start = stamp('2025-03-09T12:00')
        now = start + 365 * 24 * 3600
        settings = {**SETTINGS, 'holiday_calendar': 'none',
                    'holiday_overrides': [{'date': '2025-03-09', 'kind': 'paid_holiday'}]}
        rows = [{'ts': start + second, 'state': 'connected'} for second in range(0, 7201, 30)]
        result = summarize(rows, settings, 'rolling_year', now)
        first = result['period_days'][0]
        standard = 8 * 12 / 23
        self.assertAlmostEqual(first['work_hours'], 2)
        self.assertAlmostEqual(first['paid_leave_hours'], standard - 2)
        self.assertAlmostEqual(first['rate_denominator_hours'], standard)
        self.assertAlmostEqual(result['paid_leave_hours'], first['paid_leave_hours'])
        self.assertAlmostEqual(result['actual_rate'], result['income'] / standard)
        self.assertAlmostEqual(first['actual_rate'], (208800 / 262) / 8)

    def test_rolling_partial_holiday_retains_existing_whole_day_manual_estimate(self):
        start = stamp('2025-03-09T12:00')
        now = start + 365 * 24 * 3600
        settings = {**SETTINGS, 'holiday_calendar': 'none',
                    'holiday_overrides': [{'date': '2025-03-09', 'kind': 'paid_holiday'}]}
        manual = [{'date': '2025-03-09', 'kind': 'daily_total', 'hours': 8}]
        result = summarize([], settings, 'rolling_year', now, manual_entries=manual)
        first = result['period_days'][0]
        # A daily total contains no intervals to clip; keep the pre-existing
        # whole-day estimate and do not invent a distribution within the day.
        self.assertEqual(first['work_hours'], 8)
        self.assertEqual(first['paid_leave_hours'], 0)
        self.assertEqual(result['work_hours'], 8)
        self.assertEqual(result['rate_denominator_hours'], 8)
        self.assertAlmostEqual(result['income'], sum(day['income'] for day in result['period_days']))


if __name__ == '__main__':
    unittest.main()
