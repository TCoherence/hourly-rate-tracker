"""Pause coverage is distinct from observing a VPN or confirming work."""
from datetime import date, datetime
import unittest
from zoneinfo import ZoneInfo

from backend.domain.core import calendar_month, history_day, summarize


ZONE = ZoneInfo("America/Los_Angeles")
SETTINGS = {"annual_salary": 208800, "timezone": str(ZONE)}


def at(value):
    return datetime.fromisoformat(value).replace(tzinfo=ZONE).timestamp()


class PauseWorkStatusTests(unittest.TestCase):
    def test_full_manual_pause_without_samples_does_not_invent_vpn_observation(self):
        start, end = at("2026-11-09T00:00"), at("2026-11-10T00:00")
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": end}]}
        result = summarize([], settings, "month", end)
        day = next(d for d in result["period_days"] if d["date"] == "2026-11-09")
        self.assertEqual((day["status"], day["work_time_status"]), ("unknown", "paused"))
        self.assertEqual((day["work_hours"], day["unknown_hours"], day["observed_hours"]), (0, 0, 0))
        self.assertEqual(day["rate_status"], "no_records")
        self.assertEqual(day["income"], 800)
        self.assertEqual(result["recorded_days"], 0)
        detail = history_day([], settings, date(2026, 11, 9), end)
        self.assertEqual([(p["state"], p["source"]) for p in detail["segments"]], [("unknown", "manual_paused")])
        self.assertEqual([(p["state"], p["source"]) for p in detail["raw_segments"]], [("unknown", "vpn")])
        part = next(p for p in result["timeline"] if p["start"].startswith("2026-11-09T00:00"))
        self.assertEqual((part["state"], part["source"]), ("unknown", "manual_paused"))
        calendar = calendar_month([], settings, date(2026, 11, 1), end)
        self.assertEqual(next(d for d in calendar if d["date"] == "2026-11-09")["work_time_status"], "paused")
        self.assertEqual(next(d for d in calendar if d["date"] == "2026-11-11")["work_time_status"], "future")

    def test_partial_pause_plus_known_nonwork_is_not_a_fully_paused_day(self):
        start, middle, end = (at("2026-11-09T00:00"), at("2026-11-09T01:00"), at("2026-11-09T02:00"))
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": middle}]}
        rows = [{"ts": middle + t, "state": "disconnected"} for t in range(0, 3601, 30)]
        day = summarize(rows, settings, "today", end)["period_days"][0]
        self.assertEqual(day["unknown_hours"], 0)
        self.assertEqual(day["work_time_status"], "known")

    def test_full_pause_with_observed_vpn_retains_observation_and_no_work(self):
        start, end = at("2026-11-09T00:00"), at("2026-11-09T02:00")
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": end}]}
        rows = [{"ts": start + t, "state": "connected"} for t in range(0, 7201, 30)]
        day = summarize(rows, settings, "today", end)["period_days"][0]
        self.assertEqual(day["work_time_status"], "paused")
        self.assertEqual(day["work_hours"], 0)
        self.assertGreater(day["observed_hours"], 0)

    def test_no_samples_and_partial_pause_retains_unknown(self):
        start, middle, end = (at("2026-11-09T00:00"), at("2026-11-09T01:00"), at("2026-11-09T02:00"))
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": middle}]}
        day = summarize([], settings, "today", end)["period_days"][0]
        self.assertEqual((day["work_time_status"], day["unknown_hours"]), ("unknown", 1))

    def test_night_and_manual_rules_can_jointly_cover_elapsed_today(self):
        settings = {**SETTINGS, "night_pause_enabled": True, "night_pause_start": "00:00",
                    "night_pause_end": "09:00", "manual_pauses": [
                        {"start": at("2026-11-09T09:00"), "end": None}]}
        day = summarize([], settings, "today", at("2026-11-09T12:00"))["period_days"][0]
        self.assertEqual((day["status"], day["work_time_status"], day["unknown_hours"]), ("unknown", "paused", 0))
        detail = history_day([], settings, date(2026, 11, 9), at("2026-11-09T12:00"))
        self.assertEqual([(p["source"], p.get("pause_rule")) for p in detail["segments"]],
                         [("vpn", "night"), ("manual_paused", None)])
        self.assertNotIn("pause_rule", detail["raw_segments"][0])

    def test_paused_gaps_end_at_boundaries_and_manual_work_keeps_precedence(self):
        start, middle, end = (at("2026-11-09T00:00"), at("2026-11-09T01:00"), at("2026-11-09T02:00"))
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": middle}]}
        entries = [{"date": "2026-11-09", "kind": "intervals", "intervals": [{"start": "00:15", "end": "00:45"}]}]
        detail = history_day([], settings, date(2026, 11, 9), end, manual_entries=entries)
        self.assertEqual([(p["state"], p["source"]) for p in detail["segments"]],
                         [("unknown", "manual_paused"), ("connected", "manual"),
                          ("unknown", "manual_paused"), ("unknown", "vpn")])
        self.assertEqual([(p["state"], p["source"]) for p in detail["raw_segments"]], [("unknown", "vpn")])

    def test_unknown_sleep_during_nightly_pause_keeps_sleep_source_and_rule(self):
        start, end = at("2026-11-09T00:00"), at("2026-11-09T04:00")
        settings = {**SETTINGS, "pause_on_sleep": False, "night_pause_enabled": True,
                    "night_pause_start": "00:00", "night_pause_end": "09:00"}
        sleeps = [{"start": start, "end": None, "state": "unknown", "last_sample_ts": None}]
        detail = history_day([], settings, date(2026, 11, 9), end, sleep_intervals=sleeps)
        self.assertEqual([(p["source"], p.get("pause_rule")) for p in detail["segments"]], [("sleep_unknown", "night")])

    def test_sleep_pause_and_manual_work_override(self):
        start, end = at("2026-11-09T00:00"), at("2026-11-09T12:00")
        sleeps = [{"start": start, "end": end, "state": "unknown", "last_sample_ts": None}]
        day = summarize([], SETTINGS, "today", end, sleep_intervals=sleeps)["period_days"][0]
        self.assertEqual(day["work_time_status"], "paused")
        manual = [{"date": "2026-11-09", "kind": "intervals", "intervals": [{"start": "09:00", "end": "10:00"}]}]
        corrected = summarize([], SETTINGS, "today", end, manual_entries=manual, sleep_intervals=sleeps)["period_days"][0]
        self.assertEqual((corrected["work_time_status"], corrected["work_hours"]), ("known", 1))
        unpaused = summarize([], {**SETTINGS, "pause_on_sleep": False}, "today", end, sleep_intervals=sleeps)["period_days"][0]
        self.assertEqual((unpaused["work_time_status"], unpaused["unknown_hours"]), ("unknown", 12))

    def test_zero_elapsed_time_is_unknown_not_paused(self):
        start = at("2026-11-09T00:00")
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": None}]}
        day = summarize([], settings, "today", start)["period_days"][0]
        self.assertEqual(day["work_time_status"], "unknown")

    def test_full_pause_across_fall_dst_day_covers_all_25_hours(self):
        start, end = at("2026-11-01T00:00"), at("2026-11-02T00:00")
        self.assertEqual(end - start, 25 * 3600)
        settings = {**SETTINGS, "manual_pauses": [{"start": start, "end": end}]}
        days = summarize([], settings, "month", end)["period_days"]
        day = next(d for d in days if d["date"] == "2026-11-01")
        self.assertEqual((day["work_time_status"], day["unknown_hours"]), ("paused", 0))


if __name__ == "__main__":
    unittest.main()
