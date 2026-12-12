"""Combine the local stores, collector and dashboard operations."""
from __future__ import annotations

import hashlib
import json
import os
import re
import secrets
import stat
import threading
import time
from datetime import date, datetime, timedelta
from functools import lru_cache
from zoneinfo import ZoneInfo

from backend.appearance import Appearance
from backend.browser_auth import BrowserGrants, write_private_json
from backend.domain.core import summarize, calendar_month, history_day, unique_wall_timestamp, workday_stage
from backend.storage.binary_backup import restore_sqlite_file
from backend.storage.exporting import serialize_backup, validate_backup
from backend.storage.store import DEFAULTS, Store, _manual_date, _manual_minute
from backend.tracking import vpn
from backend.tracking.collector import Collector, iso
from backend.tracking.power import PowerMonitor
from backend.tracking.screen_monitor import DisplayMonitor


@lru_cache(maxsize=1024)
def _unknown_safe_local_ranges(day, zone):
    """Ranges whose minute boundaries map to unique, continuous instants.

    A wall-clock minute at a timezone transition can be repeated or missing.
    Keep only ranges whose endpoints are unambiguous and each adjacent pair
    is exactly one real minute apart. This is conservative at transition
    edges and never assigns a correction to the wrong occurrence.
    """
    midnight = datetime.combine(day, datetime.min.time())

    instants = [unique_wall_timestamp(midnight + timedelta(minutes=offset), zone) for offset in range(1441)]
    ranges = []
    for minute in range(1440):
        left, right = instants[minute:minute + 2]
        if left is None or right is None or right - left != 60:
            continue
        if ranges and ranges[-1][1] == minute:
            ranges[-1] = (ranges[-1][0], minute + 1)
        else:
            ranges.append((minute, minute + 1))
    return tuple(ranges)


def _unknown_safe_range_payload(day, zone):
    def clock(value):
        return f"{value // 60:02d}:{value % 60:02d}"
    return [{"start": clock(begin), "end": clock(end)}
            for begin, end in _unknown_safe_local_ranges(day, zone)]


class Application:
    def __init__(self, directory, detector=vpn.detect, power_monitor_factory=PowerMonitor, display_monitor_factory=DisplayMonitor):
        self.store = Store(directory)
        self.appearance = Appearance(self.store.path)
        self.token = secrets.token_urlsafe(32)
        self.session_token = secrets.token_urlsafe(32)
        self.pair_token = secrets.token_urlsafe(32)
        self.auth_lock = threading.RLock()
        self.browser_grants = BrowserGrants(self.store.path)
        self.lock = threading.RLock()
        self.display_preferences_path = self.store.path / "display-preferences.json"
        self.display_language, self.display_language_initialized = self._read_display_language()
        self.display_numbers_hidden = True
        self.display_time_hidden = True
        self.display_revision = 0
        self.display_numbers_revision = 0
        self.display_time_revision = 0
        self.display_epoch = secrets.token_hex(16)
        self.cache_lock = threading.Lock()
        self.cache = {}
        self.demo_samples = None
        self.demo_key = None

        self.collector = Collector(self.store, self.lock, self._invalidate_summary,
                                   detector, power_monitor_factory, display_monitor_factory)

    def _invalidate_summary(self):
        with self.cache_lock:
            self.cache.clear()

    def close(self):
        self.collector.close()

    def _reset_after_restore(self, provider):
        self.collector.reset_after_restore(provider)
        self._invalidate_summary()

    def restore_sqlite_backup(self, uploaded):
        with self.lock, self.store.lock:
            result, provider = restore_sqlite_file(self.store, uploaded)
            self._reset_after_restore(provider)
            return result

    def _read_display_language(self):
        """Read only a small private regular file; never follow a symlink."""
        try:
            fd = os.open(self.display_preferences_path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
            with os.fdopen(fd, "r", encoding="utf-8") as stream:
                info = os.fstat(stream.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or info.st_size > 4096:
                    return "system", False
                value = json.load(stream)
            if isinstance(value, dict) and value.get("language") in ("system", "zh", "en"):
                return value["language"], True
            return "system", False
        except (OSError, ValueError, UnicodeError):
            return "system", False

    def display_preferences(self, patch=None):
        """Share display choices, failing closed on every service startup."""
        with self.lock:
            if patch is not None:
                if (not isinstance(patch, dict) or not patch or set(patch) - {"numbers_hidden", "time_hidden", "language", "initialize_language", "expected_epoch", "expected_numbers_revision", "expected_time_revision"}
                        or ("language" in patch and "initialize_language" in patch)):
                    raise ValueError("显示设置无效")
                # A queued reveal must never leak across a backend restart.
                if (not isinstance(patch.get("expected_epoch"), str) or
                        not secrets.compare_digest(patch["expected_epoch"], self.display_epoch)):
                    raise ValueError("服务已重启，请重新确认显示设置")
                if not set(patch) & {"numbers_hidden", "time_hidden", "language", "initialize_language"}:
                    raise ValueError("显示设置无效")
                if any(key in patch and type(patch[key]) is not bool for key in ("numbers_hidden", "time_hidden")):
                    raise ValueError("显示设置无效")
                flags = {patch[key] for key in ("numbers_hidden", "time_hidden") if key in patch}
                if len(flags) > 1:
                    raise ValueError("请分别更新两项显示设置")
                for key, expected, current in (("numbers_hidden", "expected_numbers_revision", self.display_numbers_revision),
                                               ("time_hidden", "expected_time_revision", self.display_time_revision)):
                    if patch.get(key) is False and (type(patch.get(expected)) is not int or patch[expected] != current):
                        raise ValueError("显示设置已变化，请重新确认")
                for key in ("language", "initialize_language"):
                    if key in patch and (not isinstance(patch[key], str) or patch[key] not in ("system", "zh", "en")):
                        raise ValueError("显示设置无效")
                set_language = "language" in patch or ("initialize_language" in patch and not self.display_language_initialized)
                language = patch.get("language", patch.get("initialize_language", self.display_language)) if set_language else self.display_language
                initialized = self.display_language_initialized or set_language
                if set_language and (language != self.display_language or not self.display_language_initialized):
                    write_private_json(self.display_preferences_path, {"language": language})
                numbers = patch.get("numbers_hidden", self.display_numbers_hidden)
                clock = patch.get("time_hidden", self.display_time_hidden)
                if ((numbers, clock, language, initialized) != (self.display_numbers_hidden, self.display_time_hidden, self.display_language, self.display_language_initialized)
                        or any(patch.get(key) is True for key in ("numbers_hidden", "time_hidden"))):
                    self.display_numbers_hidden, self.display_time_hidden, self.display_language = numbers, clock, language
                    self.display_language_initialized = initialized
                    self.display_revision += 1
                    if "numbers_hidden" in patch: self.display_numbers_revision += 1
                    if "time_hidden" in patch: self.display_time_revision += 1
            return {"numbers_hidden": self.display_numbers_hidden, "time_hidden": self.display_time_hidden,
                    "language": self.display_language, "language_initialized": self.display_language_initialized,
                    "revision": self.display_revision, "epoch": self.display_epoch,
                    "numbers_revision": self.display_numbers_revision, "time_revision": self.display_time_revision,
                    "appearance": self.appearance.snapshot()}

    def manual_entries(self):
        with self.lock:
            result = self.store.manual_snapshot()
            result["today"] = datetime.fromtimestamp(time.time(), ZoneInfo(result["timezone"])).date().isoformat()
            return result

    def restore_backup(self, payload):
        """Preserve a private rollback file before atomically replacing local data."""
        incoming = validate_backup(payload, directory=self.store.path)
        with self.lock:
            now = time.time()
            old = serialize_backup(self.store.export_snapshot(), now)
            path = self.store.path / ("before-restore-" + datetime.fromtimestamp(now, ZoneInfo("UTC")).strftime("%Y%m%d-%H%M%S") + "-" + secrets.token_hex(6) + ".json")
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            try:
                with os.fdopen(fd, "wb") as output:
                    output.write(old)
                    output.flush()
                    os.fsync(output.fileno())
            except Exception:
                path.unlink(missing_ok=True)
                raise
            self.store.restore_snapshot(incoming)
            self._reset_after_restore(incoming["settings"]["provider"])
        return {"ok": True, "rollback_path": str(path), "tracking_enabled": False}

    def save_manual_entries(self, entries):
        with self.lock:
            now = time.time()
            settings = self.store.settings()
            zone = ZoneInfo(settings["timezone"])
            today = datetime.fromtimestamp(now, zone).date().isoformat()
            active = self.collector.active_tracking(now, settings)
            # The opt-in snapshot metadata is request-only; do not persist it.
            # Older clients retain the original whole-run protection.
            snapshot_edits = []
            if isinstance(entries, list):
                cleaned = []
                for item in entries:
                    if not isinstance(item, dict):
                        cleaned.append(item)
                        continue
                    item = dict(item)
                    marker = item.pop("active_run_start", None)
                    sequence = item.pop("active_snapshot_seq", None)
                    snapshot_zone = item.pop("active_timezone", None)
                    snapshot_settings = item.pop("active_settings_revision", None)
                    if marker is not None or sequence is not None or snapshot_zone is not None or snapshot_settings is not None:
                        if (item.get("date") != today or item.get("kind") != "intervals_override"
                                or not isinstance(marker, str) or type(sequence) is not int or sequence < 0
                                or snapshot_zone != settings["timezone"]
                                or snapshot_settings != hashlib.sha256(json.dumps(settings, sort_keys=True).encode()).hexdigest()
                                or not active or marker != active["start"]):
                            raise ValueError("自动记录状态或时区已变化，请重新读取工作历史；草稿仍在")
                        cutoff = item.get("edit_cutoff")
                        start = datetime.combine(datetime.fromtimestamp(now, zone).date(), datetime.min.time(), zone).timestamp()
                        published = self.store.published_samples(start, now)
                        status = self.store.sync_status()
                        watermark = int(min(now, max((row["ts"] for row in published), default=start)) // 60) * 60
                        if (type(cutoff) is not int or cutoff > watermark or sequence > status["published_seq"]
                                or self.store.has_samples_after_before(sequence, cutoff)):
                            raise ValueError("记录快照已变化，请重新读取工作历史；草稿仍在")
                        snapshot_edits.append(item)
                    cleaned.append(item)
                entries = cleaned
            includes_tail = isinstance(entries, list) and any(isinstance(entry, dict) and entry.get("present_end") is not None for entry in entries)
            if includes_tail:
                # Recheck while holding the collector lock: a stale browser
                # snapshot must never write a manual tail over an active run.
                if not self.collector.can_add_manual_tail(now, settings, active):
                    raise ValueError("自动记录状态已变化，请重新检查工作历史；草稿仍在")
            if active and isinstance(entries, list):
                previous = next((e for e in self.store.manual_entries() if e["date"] == today), None)
                for entry in entries:
                    if not isinstance(entry, dict) or entry.get("date") != today:
                        continue
                    if previous and previous["kind"] == "intervals_override" and entry.get("kind") != "intervals_override":
                        raise ValueError("当前连接仍在记录，请先撤销当天修正，再使用补充")
                    if entry.get("kind") == "intervals_override":
                        cutoff = entry.get("edit_cutoff")
                        if type(cutoff) is int and cutoff > active["locked_from_ts"] and entry not in snapshot_edits:
                            raise ValueError("当前连接仍在记录，不能修正进行中的时段；请重新打开工作历史")
                        protected = cutoff if entry in snapshot_edits else active["locked_from_ts"]
                        if previous and previous["kind"] == "intervals_override" and (previous.get("edit_cutoff") is None or type(protected) is not int or previous["edit_cutoff"] > protected):
                            raise ValueError("当前连接包含先前修正，请等待连接结束后再修改")
            def check_power_before_commit():
                if self.collector.power_change_pending():
                    raise ValueError("自动记录状态已变化，请重新检查工作历史；草稿仍在")
            if includes_tail or snapshot_edits:
                self.store.save_manual_entries(entries, now=now, precommit=check_power_before_commit)
            else:
                self.store.save_manual_entries(entries, now=now)
            self._invalidate_summary()
            return self.manual_entries()

    def delete_manual_entry(self, day, edit_revision=None):
        with self.lock:
            self.store.delete_manual_entry(day, edit_revision)
            self._invalidate_summary()
            return self.manual_entries()

    def change_manual_history(self, body, *, clear=False):
        """Only restore a server-owned snapshot, under the collector's lock."""
        fields = {"date", "edit_revision"} if clear else {"date", "edit_revision", "id"}
        if (not isinstance(body, dict) or set(body) != fields
                or not all(isinstance(v, str) for v in body.values())
                or not re.fullmatch(r"[0-9a-f]{64}", body["edit_revision"])
                or (not clear and not re.fullmatch(r"[0-9a-f]{32}", body["id"]))):
            raise ValueError("请重新读取当天的修改记录。")
        with self.lock:
            day = body["date"]
            selected = _manual_date(day)
            now = time.time()
            settings = self.store.settings()
            zone = ZoneInfo(settings["timezone"])
            today = datetime.fromtimestamp(now, zone).date()
            if selected > today:
                raise ValueError("请选择今天或过去的日期")
            if clear:
                self.store.clear_manual_history(day, body["edit_revision"])
            else:
                def check(previous, restored):
                    current = time.time()
                    if selected == today:
                        active = self.collector.active_tracking(current, settings)
                        if not self.collector.can_add_manual_tail(current, settings, active):
                            raise ValueError("请先暂停计时，或等自动计时结束后再恢复今天的版本。")
                        if restored and (restored["kind"] == "daily_total"
                                or (restored["kind"] == "intervals_override" and
                                    restored.get("edit_cutoff", current + 1) > current)):
                            raise ValueError("此版本包含今天尚未结束的时段，请明天再恢复。")
                    self._check_restored_corrections(selected, previous, restored, settings, current)
                    if self.collector.power_change_pending():
                        raise ValueError("睡眠状态正在变化，请重新读取后再修正")

                self.store.restore_manual_version(day, body["id"], body["edit_revision"], check=check, now=now)
                self._invalidate_summary()
            return self.manual_entries()

    def _check_restored_corrections(self, selected, previous, restored, settings, now):
        # A once-unknown gap might have acquired real observations since the
        # edit. Check reintroduced confirmations against the raw timeline.
        existing = (previous or {}).get("unknown_corrections", [])
        additions = [item for item in (restored or {}).get("unknown_corrections", []) if item not in existing]
        if not additions:
            return
        zone = ZoneInfo(settings["timezone"])
        midnight = datetime.combine(selected, datetime.min.time(), zone)
        start, end = midnight.timestamp(), (midnight + timedelta(days=1)).timestamp()
        sequence = self.store.sync_status()["published_seq"]
        sleeps = self.store.sleep_intervals(start)
        raw = history_day(self.store.published_samples(start - 45, end + 45), settings, selected,
                          now, manual_entries=[], sleep_intervals=sleeps)
        for item in additions:
            a, b = _manual_minute(item["start"]), _manual_minute(item["end"], end=True)
            begin, finish = (midnight + timedelta(minutes=a)).timestamp(), (midnight + timedelta(minutes=b)).timestamp()
            if (finish > now or not any(lo <= a < b <= hi for lo, hi in _unknown_safe_local_ranges(selected, zone))
                    or self.store.has_samples_after_before(sequence, finish + 1e-6)
                    or not any(part["state"] == "unknown" and part["source"] in ("vpn", "sleep_unknown")
                               and datetime.fromisoformat(part["start"]).timestamp() <= begin
                               and datetime.fromisoformat(part["end"]).timestamp() >= finish
                               and (part["source"] != "sleep_unknown" or any(
                                   s["end"] is not None and s["start"] <= begin and s["end"] >= finish for s in sleeps))
                               for part in raw["segments"])):
                raise ValueError("原先的未知时段已变化，请核对当天记录后手动修正。")

    def demo(self, now, timezone):
        """Deterministic synthetic observations, held only in memory, never in the DB."""
        tz = ZoneInfo(timezone)
        current = datetime.fromtimestamp(now, tz)
        key = (current.date(), timezone)
        if self.demo_key == key:
            return self.demo_samples
        first = current.date() - timedelta(days=84)
        result = []
        for offset in range(85):
            day = first + timedelta(days=offset)
            # An intentional two-day coverage gap, not fake vacation.
            if offset in (29, 30):
                continue
            start = datetime(day.year, day.month, day.day, tzinfo=tz)
            finish = start + timedelta(days=1)
            stamp, stop = start.timestamp(), finish.timestamp()
            end_hour = 16.7 + ((offset * 7) % 17) / 10
            while stamp <= stop:
                local = datetime.fromtimestamp(stamp, tz)
                hour = local.hour + local.minute / 60 + local.second / 3600
                if day.weekday() < 5:
                    working = 8.7 <= hour < end_hour or (offset % 4 == 0 and 20.2 <= hour < 21.1)
                else:
                    working = offset % 3 == 0 and 14 <= hour < 16.1
                result.append({"ts": stamp, "state": "connected" if working else "disconnected"})
                stamp += 30
        self.demo_key, self.demo_samples = key, result
        return result

    def dashboard(self, period, demo=False):
        now = time.time()
        # Keep the preview independent of local settings, including timezone,
        # pause rules and adapter paths. The same settings drive both the
        # summary and the presentation returned to the browser.
        settings = dict(DEFAULTS, annual_salary=180000, timezone="UTC") if demo else self.store.settings()
        sync = {"published_seq": 0} if demo else self.store.sync_status()
        manual = [] if demo else self.store.manual_entries()
        sleeps = [] if demo else self.store.sleep_intervals(now - 370 * 86400)
        key = (period, demo, sync["published_seq"], int(now // 60), json.dumps(settings, sort_keys=True),
               json.dumps(manual, sort_keys=True), json.dumps(sleeps, sort_keys=True))
        with self.cache_lock:
            summary = self.cache.get(key)
        if summary is None:
            if demo:
                samples = self.demo(now, settings["timezone"])
            else:
                # 370 days retains a boundary observation for all supported periods.
                samples = self.store.published_samples(now - 370 * 86400)
            summary = summarize(samples, settings, period, now, manual_entries=manual, sleep_intervals=sleeps)
            with self.cache_lock:
                if len(self.cache) > 20:
                    self.cache.clear()
                self.cache[key] = summary
        if demo:
            return {"mode": "demo", "summary": summary, "settings": settings,
                    "unknown_correction_count": 0, "vpn_verification": None,
                    "demo_salary": settings["annual_salary"],
                    "collector": {"state": "disabled", "message": "演示模式", "pending_count": 0},
                    "power_monitor": {"available": False}, "screen_monitor": {"available": False},
                    "screen_alerts": [], "privacy": {"storage_path": "", "external_upload": False},
                    "csrf_token": None}
        collector = self.collector.dashboard_status(now, settings, sync)
        # Appearance can change while today's pay summary remains cached.
        # Keep demo data and the cache independent of this display choice.
        motion = self.appearance.motion()
        stage = workday_stage(summary["period_days"][-1]["work_hours"], summary["theoretical_daily_hours"],
                              tired_after=motion["tired_after"], spent_after=motion["spent_after"]) if motion["enabled"] else None
        summary = {**summary, "pet_stage": stage}
        return {"mode": "live", "summary": summary, "settings": settings,
                "unknown_correction_count": sum(len(item.get("unknown_corrections", [])) for item in manual),
                "vpn_verification": self.store.verification(settings["service_id"]),
                "demo_salary": None, "collector": collector, "power_monitor": self.collector.power_status(),
                "screen_monitor": self.collector.screen_monitor_state,
                "screen_alerts": self.collector.screen_alerts(settings),
                "privacy": {"storage_path": str(self.store.path), "sync_target": "仅此 Mac（127.0.0.1）",
                            "external_upload": False}, "csrf_token": self.token}

    def history_month(self, month):
        settings = self.store.settings()
        if len(month) != 7 or month[4] != '-' or not (month[:4] + month[5:]).isdigit():
            raise ValueError("请选择有效月份")
        first = datetime.strptime(month + '-01', '%Y-%m-%d').date()
        now = time.time()
        zone = ZoneInfo(settings['timezone'])
        today = datetime.fromtimestamp(now, zone).date()
        if first > today.replace(day=1) or first.year == 9999:
            raise ValueError("请选择今天或之前的月份")
        next_first = first.replace(year=first.year + 1, month=1) if first.month == 12 else first.replace(month=first.month + 1)
        start = datetime(first.year, first.month, 1, tzinfo=zone).timestamp()
        end = min(now, datetime(next_first.year, next_first.month, 1, tzinfo=zone).timestamp() + 45)
        return {"days": calendar_month(self.store.published_samples(start - 45, end), settings, first, now,
                                       self.store.manual_entries(), self.store.sleep_intervals(start)),
                "month": month}

    def history_day(self, day):
        try:
            parsed = date.fromisoformat(day)
        except (TypeError, ValueError):
            raise ValueError("请选择有效日期") from None
        with self.lock:
            return self._history_day_locked(day, parsed)

    def _history_day_locked(self, day, parsed):
        settings = self.store.settings()
        zone = ZoneInfo(settings["timezone"])
        now = time.time()
        if parsed.isoformat() != day or parsed >= date.max or parsed > datetime.fromtimestamp(now, zone).date():
            raise ValueError("请选择今天或过去的日期")
        start = datetime.combine(parsed, datetime.min.time(), zone).timestamp()
        end = min(now, datetime.combine(parsed + timedelta(days=1), datetime.min.time(), zone).timestamp() + 45)
        with self.store.lock:
            sleeps = [s for s in self.store.sleep_intervals(start) if s["start"] < end]
            active = self.collector.active_tracking(now, settings) if parsed == datetime.fromtimestamp(now, zone).date() else None
            snapshot = self.store.manual_snapshot()
            manual = snapshot["entries"]
            sync = self.store.sync_status()
            result = history_day(self.store.published_samples(start - 45, end), settings, parsed, now,
                                 manual, sleeps, sync['pending_count'])
            if active:
                previous = next((e for e in manual if e["date"] == day), None)
                cutoff = result["edit_cutoff"]
                active["save_blocked"] = bool(previous and previous["kind"] == "intervals_override" and
                    (previous.get("edit_cutoff") is None or cutoff is None or previous["edit_cutoff"] > cutoff))
                if active["save_blocked"]:
                    active["message"] = "当前连接包含先前修正，为保留已有调整，请在连接结束后重新打开工作历史再修改。"
                if cutoff is not None:
                    # A newly connected run may begin after the latest published
                    # sample; never describe its earlier unknown gap as live.
                    active["locked_from"] = datetime.fromtimestamp(max(cutoff, active["locked_from_ts"]), zone).isoformat()
                active.pop("locked_from_ts")
                result["active_snapshot_seq"] = sync["published_seq"]
                result["active_settings_revision"] = hashlib.sha256(json.dumps(settings, sort_keys=True).encode()).hexdigest()
            result["active_tracking"] = active
            result["edit_revision"] = snapshot["edit_revisions"].get(day, snapshot["empty_edit_revision"])
            result["manual_history"] = [
                {key: value for key, value in item.items() if key != "backup"}
                for item in reversed(self.store.manual_history(day))]
            result["history_restore_available"] = (
                parsed < datetime.fromtimestamp(now, zone).date()
                or self.collector.can_add_manual_tail(now, settings, active))
            result["active_snapshot_edit_supported"] = True
            entry = next((item for item in manual if item["date"] == day), None)
            safe_ranges = _unknown_safe_local_ranges(parsed, zone)
            reason = ("当天使用每日总时长估算，请先撤销估算再修正未知时段。" if entry and entry["kind"] == "daily_total" else
                      "旧确认的时间重复或不存在，请先撤销标出的确认。" if result["unresolved_unknown_ids"] else
                      "当天没有可安全表达的完整分钟。" if not safe_ranges else "")
            result["unknown_corrections"] = entry.get("unknown_corrections", []) if entry else []
            result["unknown_correction_available"] = not reason
            result["unknown_correction_reason"] = reason
            result["unknown_safe_ranges"] = _unknown_safe_range_payload(parsed, zone)
            result["unknown_has_clock_change"] = safe_ranges != ((0, 1440),)
            if result["unknown_has_clock_change"]:
                # A regular interval may span a clock change if both endpoints
                # are unique. Preview elapsed minutes using the service's zone.
                midnight = datetime.combine(parsed, datetime.min.time(), zone)
                result["manual_clock_ranges"] = [
                    {"start": a, "end": b, "offset": (midnight + timedelta(minutes=a)).utcoffset().total_seconds() / 60}
                    for a, b in safe_ranges]
            result["unknown_revision"] = self._unknown_revision(day, settings, sync["published_seq"], now, result["edit_revision"])
            # Allows a newly loaded frontend to detect a still-running older
            # service before attempting the backwards-compatible tail request.
            result["present_manual_tail_supported"] = True
            return result

    def _unknown_revision(self, day, settings, sequence, now, edit_revision):
        """Version a day without invalidating it for harmless later samples."""
        zone = ZoneInfo(settings["timezone"])
        selected = date.fromisoformat(day)
        start = datetime.combine(selected, datetime.min.time(), zone).timestamp()
        end = datetime.combine(selected + timedelta(days=1), datetime.min.time(), zone).timestamp()
        sleeps = [item for item in self.store.sleep_intervals(start) if item["start"] < end]
        context = {"day": day, "today": datetime.fromtimestamp(now, zone).date().isoformat(),
                   "sequence": sequence, "settings": settings, "sleeps": sleeps,
                   "manual_revision": edit_revision}
        digest = hashlib.sha256(json.dumps(context, ensure_ascii=False, sort_keys=True,
                                           separators=(",", ":")).encode()).hexdigest()
        return f"{sequence}:{digest}"

    def resolve_unknown(self, body, *, delete=False):
        """Resolve one currently unknown span, without altering VPN samples."""
        expected = {"date", "id", "revision"} if delete else {"date", "start", "end", "state", "revision"}
        if not isinstance(body, dict) or set(body) != expected:
            raise ValueError("未知时段修正字段无效")
        day, revision = body["date"], body["revision"]
        if not isinstance(day, str) or not isinstance(revision, str) or not re.fullmatch(r"[0-9]{1,19}:[a-f0-9]{64}", revision):
            raise ValueError("请重新读取当天的未知时段")
        with self.lock:
            now = time.time()
            settings = self.store.settings()
            zone = ZoneInfo(settings["timezone"])
            try:
                selected = date.fromisoformat(day)
            except (TypeError, ValueError):
                raise ValueError("请选择有效日期") from None
            if selected.isoformat() != day or selected >= date.max or selected > datetime.fromtimestamp(now, zone).date():
                raise ValueError("请选择今天或过去的日期")
            sequence = int(revision.split(":", 1)[0])
            snapshot = self.history_day(day)
            expected = self._unknown_revision(day, settings, sequence, now, snapshot["edit_revision"])
            if sequence > self.store.sync_status()["published_seq"] or not secrets.compare_digest(revision, expected):
                raise ValueError("当天记录或设置已变化，请重新读取后再修正")
            if self.collector.power_change_pending():
                raise ValueError("睡眠状态正在变化，请重新读取后再修正")
            if not delete and not snapshot["unknown_correction_available"]:
                raise ValueError(snapshot["unknown_correction_reason"])
            corrections = list(snapshot["unknown_corrections"])
            if delete:
                ident = body["id"]
                if not isinstance(ident, str) or not re.fullmatch(r"[a-f0-9]{32}", ident):
                    raise ValueError("未知时段修正编号无效")
                kept = [item for item in corrections if item["id"] != ident]
                if len(kept) == len(corrections):
                    raise ValueError("该修正已变化，请重新读取后重试")
                corrections = kept
            else:
                start, end = _manual_minute(body["start"]), _manual_minute(body["end"], end=True)
                if end <= start or body["state"] not in ("work", "nonwork"):
                    raise ValueError("请选择有效的未知时段和修正类型")
                if not any(a <= start < end <= b for a, b in _unknown_safe_local_ranges(selected, zone)):
                    raise ValueError("所选时间包含重复、不存在或跨越时钟变化的时段，请选择页面显示的可修正范围。")
                day_start = datetime.combine(selected, datetime.min.time(), zone)
                begin_ts = (day_start + timedelta(minutes=start)).timestamp()
                end_ts = (day_start + timedelta(minutes=end)).timestamp()
                if end_ts > now or (snapshot["edit_cutoff"] is not None and end_ts > snapshot["edit_cutoff"]):
                    raise ValueError("只能修正已同步且已经过去的未知时段")
                # A late or not-yet-published sample may redefine the selected
                # interval, so never overwrite it based on an older snapshot.
                if self.store.has_samples_after_before(sequence, end_ts + 1e-6):
                    raise ValueError("采样记录已变化，请重新读取后再修正")
                matched = next((part for part in snapshot["segments"] if part["state"] == "unknown"
                                and part["source"] in ("vpn", "sleep_unknown")
                                and datetime.fromisoformat(part["start"]).timestamp() <= begin_ts
                                and datetime.fromisoformat(part["end"]).timestamp() >= end_ts), None)
                if matched is None:
                    raise ValueError("所选范围不再完全未知，请重新读取后再修正")
                if matched["source"] == "sleep_unknown" and not any(
                        item["end"] is not None and item["start"] <= begin_ts and item["end"] >= end_ts
                        for item in self.store.sleep_intervals(begin_ts)):
                    raise ValueError("这段睡眠尚未结束，请唤醒后再修正")
                if len(corrections) >= 200:
                    raise ValueError("当天未知时段修正已达上限")
                corrections.append({"id": secrets.token_hex(16), "start": body["start"], "end": body["end"], "state": body["state"]})
            def check_power():
                if self.collector.power_change_pending():
                    raise ValueError("睡眠状态正在变化，请重新读取后再修正")
            self.store.set_unknown_corrections(day, corrections, precommit=check_power,
                                               edit_revision=snapshot["edit_revision"])
            self._invalidate_summary()
            return self.history_day(day)
