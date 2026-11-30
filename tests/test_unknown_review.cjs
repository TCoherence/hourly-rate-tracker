"use strict";
// Synthetic intervals only; none of these tests reads local records.
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { unknownEditableRange, unknownEditableRanges, unknownOnlyEntry, nightPauseUnknownLabel, partitionUnknownReviewSegments, isOtherUnknownReviewSegment, hasCoveredUnknown } = require("../static/manual.js");
const { nightPauseUnknownLabel: timelineNightPauseUnknownLabel, unknownCorrectionLabel } = require("../static/app.js");

test("unknown review offers only whole minutes fully inside the interval", () => {
  const part = {state:"unknown", source:"vpn", start:"2026-11-15T09:00:15-08:00", end:"2026-11-15T10:15:44-08:00"};
  assert.deepEqual(unknownEditableRange(part, "2026-11-15", "America/Los_Angeles"), {start:"09:01", end:"10:15"});
  assert.deepEqual(unknownEditableRange(part, "2026-11-15", "America/Los_Angeles", Date.parse("2026-11-15T09:30:00-08:00")/1000), {start:"09:01", end:"09:30"});
  assert.equal(unknownEditableRange({...part, end:"2026-11-15T09:00:58-08:00"}, "2026-11-15", "America/Los_Angeles"), null);
});

test("corrections-only entries are not mistaken for empty work intervals", () => {
  assert.equal(unknownOnlyEntry({kind:"intervals", intervals:[], unknown_corrections:[{state:"nonwork"}]}), true);
  assert.equal(unknownOnlyEntry({kind:"intervals", intervals:[{start:"09:00", end:"10:00"}], unknown_corrections:[{state:"work"}]}), false);
  assert.equal(unknownOnlyEntry({kind:"daily_total", hours:0}), false);
  assert.equal(unknownOnlyEntry(null), false);
});

test("review supports midnight and ended sleep unknown, never known or deliberate pauses", () => {
  const part = {state:"unknown", source:"sleep_unknown", start:"2026-11-15T23:30:00-08:00", end:"2026-11-16T00:00:00-08:00"};
  assert.deepEqual(unknownEditableRange(part, "2026-11-15", "America/Los_Angeles"), {start:"23:30", end:"24:00"});
  assert.equal(unknownEditableRange({...part, source:"night_paused"}, "2026-11-15", "America/Los_Angeles"), null);
  assert.equal(unknownEditableRange({...part, state:"connected"}, "2026-11-15", "America/Los_Angeles"), null);
  assert.equal(unknownEditableRange(part, "2026-11-15", "invalid/timezone"), null);
});

test("clock-change days expose only the backend-verified unambiguous portions", () => {
  const vpn = {state:"unknown", source:"vpn", start:"2026-11-01T00:00:00-07:00", end:"2026-11-01T09:00:00-08:00"};
  const safe = [{start:"00:00",end:"00:59"},{start:"02:00",end:"24:00"}];
  assert.deepEqual(unknownEditableRanges(vpn,"2026-11-01","America/Los_Angeles",null,safe), [
    {start:"00:00",end:"00:59"},{start:"02:00",end:"09:00"}
  ]);
  const later = {...vpn,start:"2026-11-01T09:00:00-08:00",end:"2026-11-02T00:00:00-08:00"};
  assert.deepEqual(unknownEditableRanges(later,"2026-11-01","America/Los_Angeles",null,safe), [{start:"09:00",end:"24:00"}]);
  assert.deepEqual(unknownEditableRanges(later,"2026-11-01","America/Los_Angeles",null,[]), []);
  assert.deepEqual(unknownEditableRanges(later,"2026-11-01","America/Los_Angeles",null,[{start:"bad",end:"24:00"}]), []);
  assert.deepEqual(unknownEditableRanges(later,"2026-11-01","America/Los_Angeles",null,undefined), [{start:"09:00",end:"24:00"}]);
});

test("night-pause annotations retain separately confirmable unknown VPN and sleep intervals", () => {
  const vpn = {state:"unknown", source:"vpn", pause_rule:"night", start:"2026-11-15T01:00:00-08:00", end:"2026-11-15T02:00:00-08:00"};
  const sleep = {...vpn, source:"sleep_unknown"};
  for (const [segment, expected] of [[vpn, "夜间暂停 · 未计入工时"], [sleep, "夜间暂停 · 未计入工时"]]) {
    assert.equal(nightPauseUnknownLabel(segment), expected);
    assert.equal(timelineNightPauseUnknownLabel(segment), expected);
    assert.deepEqual(unknownEditableRange(segment, "2026-11-15", "America/Los_Angeles"), {start:"01:00", end:"02:00"});
    assert.doesNotMatch(expected, /01:00|02:00/); // labels contain no work-time data
  }
  assert.equal(nightPauseUnknownLabel({...vpn, pause_rule:undefined}), null);
  assert.equal(timelineNightPauseUnknownLabel({...vpn, pause_rule:undefined}), null);
  const manualPause = {...vpn, source:"manual_paused"};
  assert.equal(nightPauseUnknownLabel(manualPause), null);
  assert.equal(timelineNightPauseUnknownLabel(manualPause), null);
  assert.equal(unknownEditableRange(manualPause, "2026-11-15", "America/Los_Angeles"), null);
  const confirmed = {...vpn, source:"unknown_correction", state:"connected"};
  assert.equal(timelineNightPauseUnknownLabel(confirmed), null);
  assert.equal(unknownCorrectionLabel(confirmed), "未知时段 · 确认为工作");
});

test("night pauses are grouped separately while daytime unknown and night overrides remain available", () => {
  const night = {state:"unknown", source:"vpn", pause_rule:"night", start:"2026-11-15T00:00:00-08:00", end:"2026-11-15T09:00:00-08:00"};
  const daytime = {state:"unknown", source:"vpn", start:"2026-11-15T09:00:00-08:00", end:"2026-11-15T10:00:00-08:00"};
  const paused = {...night, source:"manual_paused"};
  const before = JSON.stringify([night, daytime, paused]);
  const groups = partitionUnknownReviewSegments([night, daytime, paused]);
  assert.deepEqual(groups.ordinary, [daytime]);
  assert.deepEqual(groups.night, [night]);
  assert.deepEqual(unknownEditableRanges(groups.night[0], "2026-11-15", "America/Los_Angeles", null, [{start:"00:00",end:"24:00"}]), [{start:"00:00",end:"09:00"}]);
  assert.equal(JSON.stringify([night, daytime, paused]), before);
});

test("covered-unknown warnings respect the backend's night-pause exclusion", () => {
  const raw = [{state:"unknown",start:"2026-11-15T00:00:00-08:00",end:"2026-11-15T09:00:00-08:00"}];
  const segments = [{source:"manual_override",start:raw[0].start,end:raw[0].end}];
  assert.equal(hasCoveredUnknown({raw_segments:raw, segments, unknown_overridden:[]}), false);
  assert.equal(hasCoveredUnknown({raw_segments:raw, segments, unknown_overridden:[{start:raw[0].start,end:raw[0].end}]}), true);
  assert.equal(hasCoveredUnknown({raw_segments:raw, segments}), true); // old service fallback
  assert.equal(hasCoveredUnknown({raw_segments:raw, segments:[]}), false);
});

test("explicit sleep pauses are not presented as unsupported unknown gaps", () => {
  for (const source of ["sleep_paused", "night_paused", "manual_paused"]) {
    const paused = {state:"unknown", source};
    assert.equal(isOtherUnknownReviewSegment(paused), false);
    assert.deepEqual(partitionUnknownReviewSegments([paused]), {ordinary:[], night:[]});
    assert.equal(unknownEditableRange(paused, "2026-11-15", "America/Los_Angeles"), null);
  }
  const uncertainSleep = {state:"unknown", source:"sleep_unknown", start:"2026-11-15T01:00:00-08:00", end:"2026-11-15T02:00:00-08:00"};
  assert.equal(isOtherUnknownReviewSegment(uncertainSleep), false);
  assert.deepEqual(partitionUnknownReviewSegments([uncertainSleep]).ordinary, [uncertainSleep]);
  assert.deepEqual(unknownEditableRange(uncertainSleep, "2026-11-15", "America/Los_Angeles"), {start:"01:00", end:"02:00"});
  assert.equal(isOtherUnknownReviewSegment({state:"unknown",source:"future_source"}), true);
});
