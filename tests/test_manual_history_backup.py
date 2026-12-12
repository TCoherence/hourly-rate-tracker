"""Daily revision backups use disposable SQLite databases and synthetic records."""
from contextlib import closing
from datetime import datetime, timezone
import json
import sqlite3
import tempfile
import unittest

from backend.application import Application
from backend.storage.binary_backup import snapshot_file
from backend.storage.exporting import json_backup, serialize_backup, validate_backup
from backend.storage.store import HISTORY_LIMIT


DAY = "2024-01-15"
LATER = "2024-01-16"
STAMP = int(datetime(2024, 1, 15, 1, 30, tzinfo=timezone.utc).timestamp())
SUPPLEMENT = {"date": DAY, "note": "synthetic", "kind": "intervals",
              "intervals": [{"start": "00:15", "end": "00:45"}]}
OVERRIDE = {"date": DAY, "note": "", "kind": "intervals_override", "intervals": [],
            "edit_cutoff": STAMP, "tail_intervals": [{"start": "02:00", "end": "03:00"}]}


def change(index, **fields):
    return {"id": f"{index:032x}", "changed_at": STAMP + index, "timezone": "UTC",
            "action": "save", "entry": None, "backup": None, **fields}


class ManualHistoryBackupTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.app = Application(temp.name, detector=lambda _: ("disabled", "test"))
        self.addCleanup(self.app.close)
        self.store = self.app.store
        self.store.save_settings({"timezone": "America/Los_Angeles"})
        self.store.record(STAMP, "connected")

    def test_deleted_date_round_trips_both_formats_in_original_timezone(self):
        # The legacy absolute cutoff falls on the previous day in Los Angeles.
        # History retains the zone at the time of the edit, even after deletion.
        history = {DAY: [change(1), change(2, entry=SUPPLEMENT),
                         change(3, action="delete", entry=OVERRIDE, backup=SUPPLEMENT)]}
        snapshot = self.store.export_snapshot()
        encoded = serialize_backup({**snapshot, "manual_history": history}, STAMP + 5)
        backup = json.loads(encoded)
        self.assertEqual(backup["version"], 1)
        self.app.restore_backup(backup)
        self.assertEqual(self.store.export_snapshot()["manual_history"], history)
        path = snapshot_file(self.store)
        self.store.save_manual_entries([SUPPLEMENT])
        self.app.restore_sqlite_backup(path)
        restored = self.store.export_snapshot()
        self.assertEqual(restored["manual_entries"], [])
        self.assertEqual(restored["manual_history"], history)
        self.assertEqual(restored["observations"], snapshot["observations"])
        self.assertEqual(json.loads(serialize_backup(restored, STAMP + 6))["manual_history"], history)

    def test_legacy_backups_clear_unrelated_history_and_allow_future_edits(self):
        self.store.save_manual_entries([SUPPLEMENT])
        legacy = json_backup(self.store.export_snapshot(), STAMP + 6)
        legacy.pop("manual_history", None)
        self.assertNotIn("manual_history", validate_backup(legacy))
        path = snapshot_file(self.store)
        with closing(sqlite3.connect(path)) as source, source:
            source.execute("DROP TABLE manual_history")
        for kind in ("json", "sqlite"):
            with self.subTest(kind=kind):
                self.store.delete_manual_entry(DAY)
                self.assertTrue(self.store.export_snapshot()["manual_history"])
                if kind == "json":
                    self.app.restore_backup(legacy)
                else:
                    self.app.restore_sqlite_backup(path)
                self.assertFalse(self.store.export_snapshot().get("manual_history"))
                self.assertEqual(self.store.manual_entries(), [SUPPLEMENT])
                self.store.save_manual_entries([{**SUPPLEMENT, "note": "edited"}])
                self.assertEqual(self.store.export_snapshot()["manual_history"][DAY][-1]["entry"], SUPPLEMENT)

    def test_edits_and_independent_confirmations_survive_both_backup_formats(self):
        self.store.save_manual_entries([SUPPLEMENT])
        confirmation = {"id": "b" * 32, "start": "03:00", "end": "04:00", "state": "work"}
        self.store.set_unknown_corrections(DAY, [confirmation])
        self.store.set_unknown_corrections(DAY, [])
        self.store.save_manual_entries([{**SUPPLEMENT, "kind": "intervals_override"}])
        self.store.delete_manual_entry(DAY)
        history = self.store.manual_history(DAY)
        self.assertEqual([v["action"] for v in history], ["save", "confirm", "unconfirm", "save", "delete"])
        self.assertEqual(history[2]["entry"]["unknown_corrections"], [confirmation])
        self.assertEqual(history[-1]["backup"], SUPPLEMENT)
        before = self.store.export_snapshot()
        encoded = serialize_backup(before, STAMP + 1)
        path = snapshot_file(self.store)
        for kind in ("json", "sqlite"):
            with self.subTest(kind=kind):
                self.store.clear_manual_history(DAY, self.store.manual_revision(DAY))
                if kind == "json":
                    self.app.restore_backup(json.loads(encoded))
                else:
                    self.app.restore_sqlite_backup(path)
                self.assertEqual(self.store.manual_history(DAY), history)
                self.assertEqual(self.store.manual_entries(), [SUPPLEMENT])
                self.assertEqual(self.store.export_snapshot()["observations"], before["observations"])

    def test_json_rejects_invalid_history_before_making_a_rollback_copy(self):
        before = self.store.export_snapshot()
        backup = json_backup(before, STAMP + 6)
        malformed = [
            None, [], {"2024-02-30": [change(1)]}, {DAY: []},
            {DAY: [change(i) for i in range(HISTORY_LIMIT + 1)]},
            {DAY: [change(1), change(1)]}, {DAY: [change(1)], LATER: [change(1)]},
            {DAY: [change(1, id="F" * 32)]}, {DAY: [change(1, changed_at=True)]},
            {DAY: [change(1, changed_at=float("inf"))]}, {DAY: [change(1, timezone="Invalid/Zone")]},
            {DAY: [change(1, action="other")]}, {DAY: [change(1, extra=True)]},
            {DAY: [change(1, entry={**SUPPLEMENT, "date": LATER})]},
            {DAY: [change(1, entry={**SUPPLEMENT, "intervals": [{"start": "12:01", "end": "12:00"}]})]},
            {DAY: [change(1, backup=SUPPLEMENT)]},
            {DAY: [change(1, entry=SUPPLEMENT, backup=SUPPLEMENT)]},
            {DAY: [change(1, entry=OVERRIDE, backup=OVERRIDE)]},
            {DAY: [change(1, entry=OVERRIDE, backup={**SUPPLEMENT, "date": LATER})]},
            {DAY: [change(1, entry=OVERRIDE, timezone="America/Los_Angeles")]},
        ]
        for index, value in enumerate(malformed):
            with self.subTest(case=index), self.assertRaises(ValueError):
                self.app.restore_backup({**backup, "manual_history": value})
        self.assertEqual(before, self.store.export_snapshot())
        self.assertFalse(list(self.store.path.glob("before-restore-*")))

    def test_sqlite_rejects_bad_history_or_lookalike_legacy_schema(self):
        before = self.store.export_snapshot()
        for case in ("missing_other_table", "legacy_with_extra_index", "wrong_date", "duplicate_id", "duplicate_key"):
            path = snapshot_file(self.store)
            with closing(sqlite3.connect(path)) as source, source:
                if case == "missing_other_table":
                    # Same object count as a legacy DB, different missing table.
                    source.execute("DROP TABLE manual_entries")
                elif case == "legacy_with_extra_index":
                    source.execute("DROP TABLE manual_history")
                    source.execute("CREATE INDEX extra ON observations(state)")
                elif case == "wrong_date":
                    source.execute("INSERT INTO manual_history VALUES (?,?)",
                                   (LATER, json.dumps([change(1, entry=SUPPLEMENT)])))
                elif case == "duplicate_key":
                    payload = json.dumps([change(1)]).replace('"action":', '"action":"delete","action":')
                    source.execute("INSERT INTO manual_history VALUES (?,?)", (DAY, payload))
                else:
                    source.executemany("INSERT INTO manual_history VALUES (?,?)",
                                       [(day, json.dumps([change(1)])) for day in (DAY, LATER)])
            with self.subTest(case=case), self.assertRaises(ValueError):
                self.app.restore_sqlite_backup(path)
        self.assertEqual(before, self.store.export_snapshot())
        self.assertFalse(list(self.store.path.glob("before-restore-*")))
