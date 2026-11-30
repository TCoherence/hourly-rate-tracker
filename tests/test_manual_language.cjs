"use strict";

const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { createDraftUndo } = require("../static/draft-undo.js");

test("language changes do not make a moving-present draft dirty or destroy undo", () => {
  let lang = "zh";
  const dictionary = {};
  const context = {
    window: { hourlyI18n: {
      register(values) { Object.assign(dictionary, values); },
      t(key) { return lang === "en" ? dictionary[key] || key : key; },
      language() { return lang; }
    } },
    module: { exports: {} }, JSON, Date, Intl, Number, Array, Object, Math, Error, String, RegExp
  };
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/manual.js"), "utf8"), context);
  const { draftFingerprint, activeSnapshotTitle } = context.module.exports;
  const original = { date: "2026-11-23", kind: "intervals_override", note: "do not overwrite",
    intervals: [{start:"08:00", end:"10:01"}], present: true };
  const edited = {...original, intervals: [{start:"08:30", end:"10:02"}]};
  const baseline = draftFingerprint(original, true);
  const undo = createDraftUndo(); undo.record(original, edited);
  lang = "en";
  assert.equal(draftFingerprint({...original, intervals:[{start:"08:00", end:"10:05"}]}, true), baseline);
  assert.notEqual(draftFingerprint(edited, true), baseline);
  assert.deepEqual(undo.peek(original.date), original);
  assert.equal(dictionary["至今"], "Present");
  assert.equal(dictionary["夜间暂停 · VPN 状态未知"], "Night pause · VPN status unknown");
  assert.equal(dictionary["夜间暂停 · 睡眠时段状态未知"], "Night pause · sleep-period status unknown");
  assert.equal(dictionary["夜间暂停的未知时段符合条件时仍可手动确认。"], "Unknown time during night pause can still be confirmed manually when eligible.");
  assert.equal(activeSnapshotTitle(2), "Interval 2 · Automatically tracking · Present");
  assert.equal(dictionary["，其后的记录按实际状态保留。"], "; later records are preserved according to their actual status. ");
  assert.equal(dictionary["截止后的记录按实际状态保留。"], "Records after the cutoff are preserved according to their actual status. ");
  lang = "zh";
  assert.equal(activeSnapshotTitle(2), "第 2 段 · 正在自动记录 · 至今");
  assert.equal(draftFingerprint(original, true), baseline);
  assert.deepEqual(undo.peek(original.date), original);
});
