"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { intervalWindow, intervalZoomWindow, adjustIntervalBoundary } = require("../static/manual.js");

test("zoom provides a two-hour view without changing the allowed range or data", () => {
  const spans = [{start:"09:00", end:"20:00"}];
  const allowed = intervalWindow(spans, 0, 1440);
  assert.deepEqual(intervalZoomWindow(allowed, null), {min:0, max:1440, zoomed:false});
  assert.deepEqual(intervalZoomWindow(allowed, 540), {min:480, max:600, zoomed:true});
  assert.deepEqual(intervalZoomWindow(allowed, 1200), {min:1140, max:1260, zoomed:true});
  assert.deepEqual(spans, [{start:"09:00", end:"20:00"}]);
});

test("zoom and panning stay within midnight, adjacent intervals and a live cutoff", () => {
  assert.deepEqual(intervalZoomWindow({min:0,max:1440}, 0), {min:0,max:120,zoomed:true});
  assert.deepEqual(intervalZoomWindow({min:0,max:1440}, 1440), {min:1320,max:1440,zoomed:true});
  const spans = [{start:"08:00",end:"10:00"}, {start:"11:00",end:"12:00"}];
  const allowed = intervalWindow(spans, 1, 13 * 60);
  assert.deepEqual(intervalZoomWindow(allowed, 500), {min:600,max:720,zoomed:true});
  assert.deepEqual(intervalZoomWindow(allowed, 900), {min:660,max:780,zoomed:true});
  assert.deepEqual(adjustIntervalBoundary(spans, 1, "start", 590, 13 * 60), [600,720]);
  assert.deepEqual(adjustIntervalBoundary(spans, 1, "end", 800, 13 * 60), [660,780]);
});

test("narrow allowed ranges remain full-size and invalid views are rejected", () => {
  assert.deepEqual(intervalZoomWindow({min:600,max:660}, 620), {min:600,max:660,zoomed:false});
  assert.deepEqual(intervalZoomWindow({min:600,max:660}, NaN), {min:600,max:660,zoomed:false});
  assert.throws(() => intervalZoomWindow({min:1,max:1}, 1));
});
