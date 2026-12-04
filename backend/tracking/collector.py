"""Own the sampler, its power events, and tracking settings."""
from __future__ import annotations

import json
import logging
import queue
import re
import threading
import time
from datetime import datetime
from zoneinfo import ZoneInfo

from backend.domain.core import MAX_SAMPLE_GAP, night_pause_state
from backend.storage.legacy_compat import legacy_provider_for_log
from backend.storage.store import resolve_local_adapter, validate_settings
from backend.tracking import vpn
from backend.tracking.screen_alerts import ScreenAlertTracker

SYNC_SECONDS = 60
POLL_SECONDS = 15
COLLECTOR_LOG = logging.getLogger("hourly_rate.collector")


def iso(ts):
    return datetime.fromtimestamp(ts, ZoneInfo("UTC")).isoformat() if ts is not None else None


def _parse_log_timestamp(value):
    """Accept historical compact offsets on Python 3.10 as well as ISO offsets."""
    # Python 3.10's fromisoformat accepts +00:00 but not the +0000 output
    # emitted by the logging formatter. Normalize before parsing either form.
    value = re.sub(r"([+-]\d{2})(\d{2})$", r"\1:\2", value)
    if value.endswith("Z"):
        value = value[:-1] + "+00:00"
    return datetime.fromisoformat(value)


class Collector:
    def __init__(self, store, lock, invalidate_summary, detector, power_monitor_factory, display_monitor_factory):
        self.store = store
        self.lock = lock
        self._invalidate_summary = invalidate_summary
        self.detector = (lambda settings: vpn.detect(settings, compatibility_dir=self.store.path)) if detector is vpn.detect else detector
        self.stop_event = threading.Event()
        self.collector_wake = threading.Event()
        self.power_events = queue.SimpleQueue()
        self.system_sleeping = False
        self.power_error = None
        self.state, self.message = "disabled", "采集尚未开启；可先查看演示"
        self.last_checked = None
        self.next_sync = time.time() + SYNC_SECONDS
        self.next_sync_mono = time.monotonic() + SYNC_SECONDS
        self.thread = None
        self._collector_provider = "disabled"
        self._logged_collector = None
        self.power_monitor = power_monitor_factory(self.on_power_event)
        self.display_monitor = display_monitor_factory()
        self.screen_tracker = ScreenAlertTracker(MAX_SAMPLE_GAP)
        self.screen_monitor_state = {"available": False, "message": "等待首次屏幕状态检查；未知时段不会触发提醒。"}

    def reset_screen_tracker(self):
        """Discard an unfinished interval after a restart or database restore."""
        self.screen_tracker = ScreenAlertTracker(MAX_SAMPLE_GAP)

    def _end_screen_candidate(self):
        if self.screen_tracker.alert_id is None:
            # No persisted reminder needs finalizing; do not re-read settings,
            # particularly when handling a failed settings read itself.
            self.screen_tracker.reset([])
            return
        settings = self.store.settings()
        alerts = [dict(item) for item in settings["screen_alerts"]]
        if self.screen_tracker.reset(alerts):
            self.store.save_settings({"screen_alerts": alerts})

    def _safely_end_screen_candidate(self):
        """Reminder failures must not interrupt sleep records or VPN tracking."""
        try:
            self._end_screen_candidate()
        except Exception:
            self.reset_screen_tracker()
            self.screen_monitor_state = {"available": False, "message": "屏幕提醒暂不可用，VPN 计时不受影响。"}

    def _observe_screen(self, settings):
        """Advance only across consecutive, independently confirmed samples."""
        if not settings["screen_alert_enabled"]:
            self.screen_monitor_state = {"available": False, "message": "熄屏提醒已关闭。"}
            self._safely_end_screen_candidate()
            return
        # System sleep boundaries are essential; never infer screen state when
        # that independent monitor has failed or a power event is pending.
        if self.power_monitor.status != "running" or self.power_monitor.error or self.power_error or self.system_sleeping or not self.power_events.empty():
            self.screen_monitor_state = {"available": False, "message": "睡眠状态暂不可用或正在变化；未知时段不会触发提醒。"}
            self._safely_end_screen_candidate()
            return
        asleep = self.display_monitor.read()
        if asleep is None:
            self.screen_monitor_state = {"available": False, "message": self.display_monitor.error or "屏幕状态未知，无法判断熄屏时段。"}
        else:
            self.screen_monitor_state = {"available": True, "message": "屏幕状态检测正常；仅在确认熄屏且自动计时时提醒。"}
        now = time.time()
        paused = bool(settings["manual_pauses"] and settings["manual_pauses"][-1]["end"] is None)
        night_paused, _ = night_pause_state(now, settings)
        eligible = (asleep is True and settings["tracking_enabled"] and self.state == "connected"
                    and not paused and not night_paused and self.power_events.empty())
        alerts = [dict(item) for item in settings["screen_alerts"]]
        if self.screen_tracker.observe(now, time.monotonic(), eligible, settings["screen_alert_hours"], alerts):
            self.store.save_settings({"screen_alerts": alerts})
        if self.screen_tracker.full:
            self.screen_monitor_state = {"available": False, "message": "待确认的熄屏提醒已达到上限，请先确认已有提醒；VPN 计时不受影响。"}

    def screen_alerts(self, settings):
        active = self.screen_tracker.alert_id
        return [{"id": a["id"], "start": iso(a["start"]), "end": iso(a["end"]),
                 "status": a["status"], "active": a["id"] == active}
                for a in settings["screen_alerts"] if a["status"] == "pending"]

    def keep_screen_alert(self, ident):
        if not isinstance(ident, str) or not ident or len(ident) > 64:
            raise ValueError("请选择有效的提醒")
        with self.lock:
            if self.screen_tracker.alert_id == ident:
                raise ValueError("这个时段仍在继续，请先暂停计时或等待它结束。")
            settings = self.store.settings()
            alerts = [dict(item) for item in settings["screen_alerts"]]
            alert = next((item for item in alerts if item["id"] == ident), None)
            if alert is None:
                raise ValueError("未找到这条提醒，请刷新后重试。")
            if alert["status"] != "kept":
                alert["status"] = "kept"
                self.store.save_settings({"screen_alerts": alerts})
            return {"ok": True}

    def on_power_event(self, event, timestamp):
        """Native notifications must never wait for SQLite or the VPN process."""
        if event in ("sleep", "wake") and not self.stop_event.is_set():
            self.power_events.put((event, timestamp, self.state, self.last_checked))
            self.collector_wake.set()

    def process_power_events(self):
        """Persist ordered notifications on the collector thread, then resample."""
        changed = False
        while True:
            try:
                event, timestamp, state, checked = self.power_events.get_nowait()
            except queue.Empty:
                break
            with self.lock:
                settings = self.store.settings()
                if event == "sleep":
                    self.system_sleeping = True
                    self._safely_end_screen_candidate()
                    if settings["tracking_enabled"]:
                        known_state = state if state in ("connected", "disconnected") else "unknown"
                        self.store.begin_sleep(timestamp, known_state, checked)
                else:
                    self.system_sleeping = False
                    self.store.end_sleep(timestamp)
                message = ("Mac 进入睡眠；睡眠工时按设置处理" if event == "sleep"
                           else "Mac 已唤醒；自动恢复检测 VPN")
                COLLECTOR_LOG.info(json.dumps({"event": "power_status", "provider": "system_power",
                                               "state": event, "message": message,
                                               "occurred_at": iso(timestamp)}, ensure_ascii=False))
                changed = True
        if changed:
            self._invalidate_summary()
        return changed

    def recover_power_monitor(self):
        # A failed listener must not leave the independent VPN loop waiting for
        # a wake notification that can no longer arrive.
        if self.system_sleeping and (self.power_monitor.status != "running" or self.power_monitor.error):
            self.system_sleeping = False
            self.power_error = "系统睡眠识别中断；已恢复 VPN 检测，未确认的睡眠时段不做估算"
            with self.lock:
                self.store.abandon_open_sleep()
            return True
        return False

    def power_status(self):
        available = self.power_monitor.status == "running" and not (self.power_error or self.power_monitor.error)
        return {"available": available,
                "message": ("系统睡眠识别已开启，唤醒后自动恢复检测" if available else
                            self.power_error or self.power_monitor.error or "系统睡眠识别暂不可用；采样缺口仍按未知处理")}

    def log_collector(self):
        """Log first observation and changes, using only the adapter's safe status."""
        current = (self._collector_provider, self.state, self.message)
        if current != self._logged_collector:
            COLLECTOR_LOG.info(json.dumps({"event": "vpn_status", "provider": self._collector_provider,
                                           "state": self.state, "message": self.message}, ensure_ascii=False))
            self._logged_collector = current

    def sample(self):
        with self.lock:
            try:
                settings = self.store.settings()
            except Exception:
                # Do not retry a failed settings read in the failure/logging
                # path. A persisted alert retains its last confirmed endpoint.
                self.reset_screen_tracker()
                raise
            self._collector_provider = settings["provider"]
            self.state, self.message = self.detector(settings)
            self.last_checked = time.time() if settings["tracking_enabled"] else None
            if settings["tracking_enabled"]:
                self.store.record(self.last_checked, self.state if self.state in ("connected", "disconnected") else "unknown")
            try:
                self._observe_screen(settings)
            except Exception:
                # Screen monitoring is independent: never turn a successfully
                # sampled VPN state into unknown if a reminder fails.
                self.reset_screen_tracker()
                self.screen_monitor_state = {"available": False, "message": "屏幕提醒暂不可用，VPN 计时不受影响。"}
            self.log_collector()

    def sync(self):
        with self.lock:
            self.store.sync()
            self.next_sync = time.time() + SYNC_SECONDS
            self.next_sync_mono = time.monotonic() + SYNC_SECONDS
            self._invalidate_summary()

    def check_script(self):
        """Read the CLI without changing collection, settings or observations."""
        try:
            settings = self.store.settings()
            state, message = self.detector({"provider": "script", "status_script_path": settings["status_script_path"],
                                            "tracking_enabled": True})
            return {"state": state, "message": message}
        except Exception:
            return {"state": "unknown", "message": "无法读取状态脚本；状态未知"}

    def status_log(self):
        """Expose only recent status events, never arbitrary service output."""
        lines = []
        for name in ("service.log", "autostart-service.log"):
            try:
                with (self.store.path / name).open("rb") as stream:
                    stream.seek(0, 2)
                    offset = max(0, stream.tell() - 128 * 1024)
                    stream.seek(offset)
                    if offset:
                        stream.readline()  # The tail may begin inside a line.
                    lines.extend(stream.read(128 * 1024).decode("utf-8", errors="replace").splitlines())
            except FileNotFoundError:
                continue
        entries = []
        for line in lines:
            timestamp, _, payload = line.partition(" ")
            try:
                parsed_time = _parse_log_timestamp(timestamp)
                event = json.loads(payload)
                if parsed_time.tzinfo is None or not isinstance(event, dict) or not isinstance(event.get("message"), str):
                    continue
                provider = legacy_provider_for_log(event.get("provider"), self.store.path)
                vpn_event = (event.get("event") == "vpn_status"
                             and provider is not None
                             and event.get("state") in ("disabled", "connected", "disconnected", "unknown"))
                power_event = (event.get("event") == "power_status" and event.get("provider") == "system_power"
                               and event.get("state") in ("sleep", "wake"))
                if not (vpn_event or power_event):
                    continue
                if power_event:
                    occurred = _parse_log_timestamp(event.get("occurred_at", ""))
                    if occurred.tzinfo is None:
                        continue
                    parsed_time = occurred
                entries.append((parsed_time.timestamp(), {"timestamp": parsed_time.isoformat(), "provider": event["provider"] if power_event else provider,
                                "state": event["state"], "message": event["message"][:2000]}))
            except (ValueError, TypeError, OverflowError, OSError):
                continue
        entries.sort(key=lambda item: item[0])
        return {"entries": [item[1] for item in entries[-30:]]}

    def settings(self, patch):
        with self.lock:
            if "manual_pauses" in patch or "screen_alerts" in patch:
                raise ValueError("请使用暂停按钮修改手动暂停状态")
            old = self.store.settings()
            # Validate before changing/closing anything.
            new = resolve_local_adapter(validate_settings(patch, old, directory=self.store.path), self.store.path)
            # Do this before closing sleeps or writing a provider boundary.
            self.store.check_unknown_timezone_change(old["timezone"], new["timezone"])
            if new["tracking_enabled"] and new["provider"] == "verified_system" and not self.store.verification(new["service_id"])["verified"]:
                raise ValueError("系统 VPN 需要完成已连接和已断开两次状态核对")
            provider_changed = any(old[k] != new[k] for k in ("provider", "service_id", "status_script_path", "tracking_enabled"))
            if provider_changed:
                # A sleep spanning two collection configurations cannot safely
                # inherit either provider's last known state.
                self.store.abandon_open_sleep()
            if provider_changed and old["tracking_enabled"]:
                self.store.record(time.time(), "unknown")
            self.store.save_settings(new)
            if any(old[k] != new[k] for k in ("provider", "service_id", "status_script_path", "tracking_enabled", "night_pause_enabled", "night_pause_start", "night_pause_end", "timezone", "pause_on_sleep", "screen_alert_enabled", "screen_alert_hours")):
                self._safely_end_screen_candidate()
            if provider_changed:
                self.safe_sample()
            self.sync()
            return new

    def set_manual_pause(self, paused):
        """Persist precise manual pause boundaries without changing VPN samples."""
        if type(paused) is not bool:
            raise ValueError("请选择暂停或恢复计时")
        with self.lock:
            settings = self.store.settings()
            pauses = [dict(item) for item in settings["manual_pauses"]]
            active = bool(pauses and pauses[-1]["end"] is None)
            if paused == active:
                return {"paused": active}
            if paused:
                if not settings["tracking_enabled"]:
                    raise ValueError("请先在设置中启用 VPN 计时")
                # Confirm a boundary immediately, so the most recent work is
                # not lost merely because periodic samples lag behind the click.
                if not self.system_sleeping:
                    self.safe_sample()
                stamp = time.time()
                pauses.append({"start": stamp, "end": None})
            else:
                stamp = max(time.time(), pauses[-1]["start"])
                # Never infer a connected VPN across the manual resume boundary.
                if settings["tracking_enabled"]:
                    self.store.record(stamp, "unknown")
                pauses[-1]["end"] = stamp
            self.store.save_settings({"manual_pauses": pauses})
            if paused:
                self._safely_end_screen_candidate()
            if not paused and settings["tracking_enabled"] and not self.system_sleeping:
                self.safe_sample()
            self.sync()
            self.collector_wake.set()
            return {"paused": paused}

    def verify_vpn(self, body):
        service_id, expected = body.get("service_id", ""), body.get("expected_state")
        if not isinstance(service_id, str) or not vpn.UUID.fullmatch(service_id) or expected not in ("connected", "disconnected"):
            raise ValueError("请选择系统服务及需要核对的状态")
        with self.lock:
            try:
                state, _ = self.detector({"provider": "system", "service_id": service_id, "tracking_enabled": True})
            except Exception:
                state = "unknown"
            if state != expected:
                revoked = self.store.invalidate_verification(service_id)
                message = "状态不匹配或无法读取，旧核对结果已清除；请重新核对连接和断开两种状态。"
                if revoked["tracking_paused"]:
                    message = "自动计时已暂停。" + message
                    self.state, self.message, self.last_checked = "disabled", message, None
                    self.log_collector()
                self.sync()
                return {"state": state, **revoked, "message": message}
            verified = self.store.verify_state(service_id, state)
            return {"state": state, **verified, "tracking_paused": False,
                    "message": "两种状态已核对，可以保存并启用计时。" if verified["verified"] else "此状态核对通过，请在 VPN 正常切换后再核对另一种状态。"}

    def run(self):
        # Explicit unknown boundary prevents backfilling the previous application's downtime.
        try:
            if self.store.settings()["tracking_enabled"]:
                self.store.record(time.time(), "unknown")
        except Exception:
            self.state, self.message = "unknown", "本机记录不可用"
        self.safe_sample()
        try:
            self.sync()
        except Exception:
            self.state, self.message = "unknown", "本机同步不可用"
        while not self.stop_event.is_set():
            self.collector_wake.wait(POLL_SECONDS)
            self.collector_wake.clear()
            if self.stop_event.is_set():
                break
            power_changed = False
            try:
                power_changed = self.process_power_events()
                power_changed = self.recover_power_monitor() or power_changed
            except Exception:
                self.power_error = "系统睡眠记录暂不可用；未确认的睡眠工时不做估算"
            if not self.system_sleeping:
                self.safe_sample()
            if power_changed or time.monotonic() >= self.next_sync_mono:
                try:
                    self.sync()
                except Exception:
                    with self.lock:
                        self.state, self.message = "unknown", "本机同步失败；请检查磁盘空间和数据目录权限"

    def safe_sample(self):
        try:
            self.sample()
        except Exception:
            with self.lock:
                self.state, self.message = "unknown", "记录暂不可用；请检查磁盘空间和数据目录权限"
                self._safely_end_screen_candidate()
                self.log_collector()

    def start(self):
        self.store.abandon_open_sleep()
        self.power_monitor.start()
        self.thread = threading.Thread(target=self.run, name="local-vpn-observer", daemon=True)
        self.thread.start()

    def close(self):
        self.stop_event.set()
        self.collector_wake.set()
        self.power_monitor.stop()
        if self.thread:
            self.thread.join(timeout=7)
        with self.lock:
            self._safely_end_screen_candidate()
            self.store.abandon_open_sleep()
            if self.store.settings()["tracking_enabled"]:
                self.store.record(time.time(), "unknown")
            self.store.sync()
            self.store.close()

    def active_tracking(self, now, settings):
        """Return only the current, freshly confirmed connected run, never extrapolated."""
        checked = self.last_checked
        if (not settings["tracking_enabled"] or self.state != "connected" or self.system_sleeping
                or not self.power_events.empty() or checked is None or not 0 <= now - checked <= MAX_SAMPLE_GAP):
            return None
        pauses = settings.get("manual_pauses", [])
        if pauses and pauses[-1]["end"] is None:
            return None
        # VPN is still sampled during a scheduled pause, but the interval is not
        # accumulating work and must remain editable. A fresh observation from
        # before the end of a pause does not prove post-pause tracking yet.
        paused, resumed = night_pause_state(now, settings)
        checked_paused, _ = night_pause_state(checked, settings)
        if paused or checked_paused:
            return None
        zone = ZoneInfo(settings["timezone"])
        today = datetime.fromtimestamp(now, zone).date()
        start = datetime.combine(today, datetime.min.time(), zone).timestamp()
        sleeps = self.store.sleep_intervals(start)
        if any(s["end"] is None for s in sleeps):
            return None
        wakes = [s["end"] for s in sleeps if s["end"] is not None and start <= s["end"] <= checked]
        pause_end = pauses[-1]["end"] if pauses and pauses[-1]["end"] is not None else start
        lower = max([start, pause_end, *wakes])
        samples = self.store.recent_samples(lower, now)
        if not samples or samples[0]["state"] != "connected" or samples[0]["ts"] != checked:
            return None
        current = checked
        for sample in samples[1:]:
            stamp = sample["ts"]
            if stamp == current:
                continue  # the later inserted observation wins at equal timestamps
            if sample["state"] != "connected" or current - stamp > MAX_SAMPLE_GAP:
                break
            current = stamp
        if resumed is not None:
            current = max(current, resumed)
        locked = max(start, int(current // 60) * 60)
        return {"start": datetime.fromtimestamp(current, zone).isoformat(),
                "last_confirmed": datetime.fromtimestamp(checked, zone).isoformat(),
                "locked_from": datetime.fromtimestamp(locked, zone).isoformat(), "locked_from_ts": locked}

    def power_change_pending(self):
        return not self.power_events.empty()

    def can_add_manual_tail(self, now, settings, active):
        pauses = settings.get("manual_pauses", [])
        manually_paused = bool(pauses and pauses[-1]["end"] is None)
        scheduled_paused, _ = night_pause_state(now, settings)
        sleeping = self.system_sleeping or any(s["end"] is None for s in self.store.sleep_intervals())
        checked = self.last_checked
        confirmed_disconnected = (self.state == "disconnected" and checked is not None
                                  and 0 <= now - checked <= MAX_SAMPLE_GAP)
        unknown = (settings["tracking_enabled"] and not manually_paused and not scheduled_paused
                   and not confirmed_disconnected)
        return not (active or sleeping or unknown or self.power_change_pending())

    def dashboard_status(self, now, settings, sync):
        with self.lock:
            stale = settings["tracking_enabled"] and (self.last_checked is None or now - self.last_checked > 45)
            return {"state": "unknown" if stale else self.state,
                    "message": "采集状态已过期；缺口不会继续计时" if stale else self.message,
                    "night_paused": night_pause_state(now, settings)[0],
                    "manual_paused": bool(settings["manual_pauses"] and settings["manual_pauses"][-1]["end"] is None),
                    "last_checked_at": iso(self.last_checked),
                    "last_synced_at": iso(sync["last_synced_at"]),
                    "next_sync_at": iso(self.next_sync), "pending_count": sync["pending_count"]}

    def reset_after_restore(self, provider):
        """Refresh collector state when the application replaces its records."""
        self.reset_screen_tracker()
        self.state, self.message, self.last_checked = "disabled", "数据已恢复，采集已暂停", None
        self._collector_provider = provider
        self.collector_wake.set()
