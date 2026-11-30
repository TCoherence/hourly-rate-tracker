"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { timezoneHasUnknownCorrections } = require("../static/app.js");

test("time-zone warning reflects local confirmations without blocking older services", () => {
  assert.equal(timezoneHasUnknownCorrections({ unknown_correction_count: 1 }), true);
  assert.equal(timezoneHasUnknownCorrections({ unknown_correction_count: 10 }), true);
  assert.equal(timezoneHasUnknownCorrections({ unknown_correction_count: 0 }), false);
  assert.equal(timezoneHasUnknownCorrections({}), false);
  assert.equal(timezoneHasUnknownCorrections(null), false);
  assert.equal(timezoneHasUnknownCorrections({ unknown_correction_count: -1 }), false);
  assert.equal(timezoneHasUnknownCorrections({ unknown_correction_count: "1" }), false);
});

test("the time-zone warning and save error have English text", () => {
  let translations;
  const window = { hourlyI18n: { register(value) { translations = value; } } };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/dashboard-translations.js"), "utf8"), { window });
  assert.ok(translations["已有未知时段确认，暂不能修改时区，以免改变已确认的历史。其他设置仍可保存。"]);
  assert.ok(translations["已有未知时段确认，请先逐条撤销这些确认，再修改时区。"]);
});
