"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { heatmapStatus, trendValue, trendUnknownEstimate, trendIncompleteEstimate, trendSegments, trendEstimateLabel, trendUnknownDetail, trendPointTitle, appendTrendSeries } = require("../static/app.js");

test("unknown days show estimated zero work, not a fabricated zero rate", () => {
  const unknown = { status: "unknown", day_kind: "workday", work_hours: 0, paid_leave_hours: 0, actual_rate: null };
  assert.equal(trendValue(unknown, "work_hours"), 0);
  assert.equal(trendValue(unknown, "actual_rate"), null);
  assert.equal(trendValue({ ...unknown, actual_rate: 0 }, "actual_rate"), null);
  assert.equal(trendValue({ ...unknown, status: "future" }, "work_hours"), null);
  assert.equal(trendValue({ ...unknown, status: "observed" }, "work_hours"), 0);
  assert.equal(trendUnknownEstimate({ ...unknown, status: "observed" }), false);
});

test("partial unknown work is an estimate, without mislabeling complete or future records", () => {
  const complete = { status: "observed", work_hours: 8, unknown_hours: 0, actual_rate: 100 };
  const partial = { status: "partial", work_hours: 4, unknown_hours: 3, actual_rate: 200 };
  const unknown = { status: "unknown", work_hours: 0, unknown_hours: 24, actual_rate: null };
  const future = { status: "future", work_hours: 0, unknown_hours: 0, actual_rate: null };
  assert.equal(trendIncompleteEstimate(complete), false);
  assert.equal(trendIncompleteEstimate(partial), true);
  assert.equal(trendIncompleteEstimate({ ...partial, unknown_hours: undefined }), false);
  assert.equal(trendIncompleteEstimate(future), false);
  assert.equal(trendValue(partial, "work_hours"), 4);
  assert.deepEqual(trendSegments([complete, partial, unknown, future], [8, 4, 0, null]), [
    { from: 0, to: 1, estimated: false }, { from: 1, to: 2, estimated: true }
  ]);
  assert.deepEqual(trendSegments([complete, complete], [8, 8]), [{ from: 0, to: 1, estimated: false }]);
});

test("hiding work time does not expose the estimated zero or unknown duration", () => {
  const unknown = { status: "unknown", work_hours: 0, unknown_hours: 24 };
  assert.match(trendEstimateLabel(unknown, false, "work_hours"), /0 小时/);
  assert.doesNotMatch(trendEstimateLabel(unknown, true, "work_hours"), /0|24/);
  assert.doesNotMatch(trendEstimateLabel({ status: "partial", unknown_hours: 3 }, true, "work_hours"), /3/);
  assert.doesNotMatch(trendEstimateLabel(unknown, true, "actual_rate"), /0|24/);
});

test("SVG series keeps partial data solid with a distinct ring and uses dashed lines for fully unknown days", () => {
  const days = [
    { date: "2026-11-01", status: "observed", work_hours: 8, unknown_hours: 0, actual_rate: 100 },
    { date: "2026-11-02", status: "unknown", work_hours: 0, unknown_hours: 24, actual_rate: null },
    { date: "2026-11-03", status: "partial", work_hours: 4, unknown_hours: 3, actual_rate: 200 },
    { date: "2026-11-04", status: "future", work_hours: 0, unknown_hours: 0, actual_rate: null }
  ];
  const create = (tag, attrs, text) => ({ tag, attrs, text, children: [], append(node) { this.children.push(node); } });
  const render = (field, hidden) => {
    const svg = create("svg", {});
    appendTrendSeries(svg, days, days.map(day => trendValue(day, field)), field === "work_hours" ? "trend-work" : "trend-pay",
      i => i * 10, n => 100 - n, create,
      (day, value) => trendPointTitle(day, value, field, hidden, "USD", x => x, String, String, "***"));
    return svg.children;
  };
  const shown = render("work_hours", false), hidden = render("work_hours", true);
  const paths = shown.filter(node => node.tag === "path"), points = shown.filter(node => node.tag === "circle" && node.attrs.class.includes("trend-point"));
  assert.equal(paths.length, 2);
  assert.ok(paths.every(path => path.attrs.class.includes("trend-estimated-line")));
  assert.equal(points.length, 3);
  assert.ok(!points[0].attrs.class.includes("trend-estimated-point"));
  assert.ok(points[1].attrs.class.includes("trend-estimated-point"));
  assert.match(points[1].children[0].text, /按 0 小时估算/);
  assert.ok(!points[2].attrs.class.includes("trend-estimated-point"));
  assert.equal(shown.filter(node => node.attrs.class && node.attrs.class.includes("trend-partial-marker")).length, 1);
  assert.match(points[2].children[0].text, /含未知时段/);
  const hiddenTitle = hidden.filter(node => node.tag === "circle" && node.attrs.class.includes("trend-point"))[1].children[0].text;
  assert.match(hiddenTitle, /\*\*\*/);
  assert.doesNotMatch(hiddenTitle, /0 小时|24 小时/);
  const rates = render("actual_rate", false);
  assert.equal(rates.filter(node => node.tag === "circle" && node.attrs.class.includes("trend-point")).length, 2);
  assert.equal(rates.filter(node => node.tag === "path").length, 0);
  const partialRate = rates.find(node => node.tag === "circle" && node.attrs.class.includes("trend-point") && node.children[0].text.includes("11-03"));
  assert.ok(!partialRate.attrs.class.includes("trend-estimated-point"));
  assert.equal(rates.filter(node => node.attrs.class && node.attrs.class.includes("trend-partial-marker")).length, 1);
});

test("paused-without-samples is a confirmed zero, not unknown, and leaves rate unavailable", () => {
  const paused = { status: "unknown", work_time_status: "paused", work_hours: 0, unknown_hours: 0, actual_rate: null };
  assert.equal(trendUnknownEstimate(paused), false);
  assert.equal(trendIncompleteEstimate(paused), false);
  assert.equal(trendValue(paused, "work_hours"), 0);
  assert.equal(trendValue(paused, "actual_rate"), null);
  assert.equal(heatmapStatus(paused), "known");
  assert.equal(heatmapStatus({ ...paused, work_time_status: "unknown", unknown_hours: 2 }), "unknown");
  assert.equal(heatmapStatus({ ...paused, work_time_status: undefined }), "unknown");
  const title = trendPointTitle({ ...paused, date: "2026-11-01" }, 0, "work_hours", false, "USD", x => x, String, String, "***", false);
  assert.match(title, /暂停期间不计入工时/);
  assert.doesNotMatch(title, /VPN|未知/);
  assert.equal(trendValue({ ...paused, status: "future", work_time_status: "future" }, "work_hours"), null);
  assert.equal(heatmapStatus({ ...paused, status: "future", work_time_status: "future" }), "future");
});

test("partial gaps show duration only when time is visible, independent of salary privacy", () => {
  const day = { date: "2026-11-03", status: "partial", work_hours: 4, unknown_hours: 3 };
  const title = (hideRate, hideTime) => trendPointTitle(day, 200, "actual_rate", hideRate, "USD", x => x, String, String, "***", hideTime);
  assert.match(title(false, false), /另有未知时长 3 小时/);
  assert.match(title(true, false), /\*\*\*.*另有未知时长 3 小时/);
  assert.doesNotMatch(title(false, true), /3 小时/);
  assert.doesNotMatch(title(true, true), /3 小时/);
  assert.match(title(true, true), /\*\*\*.*含未知时段/);
  assert.equal(trendUnknownDetail({ ...day, unknown_hours: 5 / 3600 }, false, x => x), "另有不足 1 分钟未知");
  assert.doesNotMatch(trendUnknownDetail({ ...day, unknown_hours: 5 / 3600 }, true, x => x), /1|5/);
  assert.equal(trendUnknownDetail({ ...day, status: "future" }, false, x => x), "");
});
