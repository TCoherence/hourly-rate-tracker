"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { trackingMood } = require("../static/app.js");

test("the web mascot follows the native app's tracking expressions", () => {
  assert.equal(trackingMood({state: "connected"}, true, true), "work");
  assert.equal(trackingMood({state: "connected", manual_paused: true}, true, true), "rest");
  assert.equal(trackingMood({state: "connected", night_paused: true}, true, true), "sleep");
  assert.equal(trackingMood({state: "connected", night_paused: true, manual_paused: true}, true, true), "rest");
  assert.equal(trackingMood({state: "connected", night_paused: true}, false, true), "neutral");
  assert.equal(trackingMood({state: "disconnected"}, true, true), "neutral");
  assert.equal(trackingMood({state: "unknown"}, true, true), "neutral");
  assert.equal(trackingMood({state: "connected"}, true, false), "neutral");
});
