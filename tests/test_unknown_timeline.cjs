"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { unknownCorrectionLabel } = require("../static/app.js");

test("resolved unknown intervals are labeled as manual decisions rather than VPN observations", () => {
  const work = unknownCorrectionLabel({ source: "unknown_correction", state: "connected" });
  const nonwork = unknownCorrectionLabel({ source: "unknown_correction", state: "disconnected" });
  assert.equal(work, "未知时段 · 确认为工作");
  assert.equal(nonwork, "未知时段 · 确认为非工作");
  assert.equal(unknownCorrectionLabel({ source: "vpn", state: "connected" }), null);
  assert.equal(unknownCorrectionLabel({ source: "unknown_correction", state: "unknown" }), null);

  let translations;
  const window = { hourlyI18n: { register(value) { translations = value; } } };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/dashboard-translations.js"), "utf8"), { window });
  assert.equal(translations[work], "Unknown interval · confirmed as work");
  assert.equal(translations[nonwork], "Unknown interval · confirmed as non-work");
});
