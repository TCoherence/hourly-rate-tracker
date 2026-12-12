"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

// Run the same wall-clock slots used by the Swift timeline, without waiting
// for a real workday or accessing a browser's shared preferences.
function petPage(poses, variants, preferences) {
  const elements = new Map();
  function node() {
    return {
      events: {}, dataset: {}, style: { removeProperty() {} },
      addEventListener(key, handler) { this.events[key] = handler; },
      cloneNode: node, prepend() {}, querySelectorAll() { return []; },
      removeAttribute(key) { delete this[key]; },
      getAttribute(key) { return this[key]; },
      toggleAttribute(key, state) { this[key] = state; }
    };
  }
  const get = id => {
    if (!elements.has(id)) elements.set(id, node());
    return elements.get(id);
  };
  const motion = node(), document = { ...node(), documentElement: node(), getElementById: get };
  const window = { ...node(), hourlyTheme: { current: () => "system" },
    matchMedia: query => query.includes("reduced-motion") ? motion : node() };
  let now = 0, tick;
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/appearance.js"), "utf8"),
    { window, document, Date: { now: () => now }, setInterval(fn) { tick = fn; } });
  const connection = window.hourlyAppearance.connect();
  window.events["hourly:display-preferences"]({ detail: { appearance: {
    epoch: "test", revision: 0, selection: {}, pet: { poses, variants }, motion: preferences
  } } });
  const image = get("work-pet-image");
  return { ...connection, image, motion, svg: get("work-donkey"),
    at(seconds) { now = seconds * 1000; tick(); return image.src; } };
}

test("workday milestones alternate without dropping a work action or overriding a pause", () => {
  const base = "/api/appearance/assets/cat/";
  const poses = Object.fromEntries(["work", "ready", "tired", "spent", "rest", "sleep"].map(key => [key, base + key + ".gif"]));
  poses.idle = base + "idle.png";
  const pet = petPage(poses, { work: [base + "notes.gif", base + "clock.gif"] });
  pet.setMood("work", "ready");
  assert.deepEqual([0, 8, 16, 24, 32, 40].map(pet.at),
    [poses.work, poses.ready, base + "notes.gif", poses.ready, base + "clock.gif", poses.ready]);
  for (const stage of ["tired", "spent"]) {
    pet.setMood("work", stage);
    assert.equal(pet.at(40), poses[stage]);
  }
  for (const [mood, expected] of [["rest", poses.rest], ["sleep", poses.sleep], ["neutral", poses.idle]]) {
    pet.setMood(mood, "spent");
    assert.equal(pet.at(40), expected);
  }
  pet.setMood("work", "ready");
  pet.motion.matches = true;
  pet.motion.events.change();
  assert.equal(pet.image.src, poses.idle);
});

test("missing artwork keeps the donkey working, then retries without a reload", () => {
  const ready = "/api/appearance/assets/donkey/ready.gif";
  const pet = petPage({ ready });
  pet.setMood("work", "ready");
  assert.equal(pet.at(9), ready);
  pet.image.events.error();
  assert.equal(pet.svg.dataset.mood, "work");
  assert.equal(pet.at(25), undefined);
  assert.equal(pet.at(41), ready);
  pet.setMood("work", "spent");
  assert.equal(pet.at(41), undefined);
  assert.equal(pet.svg.dataset.mood, "work");
});

test("users can pick the work and rest rotation interval and turn off milestones", () => {
  const base = "/api/appearance/assets/cat/";
  const poses = { idle: base + "idle.png", ready: base + "ready.gif", work: base + "work.gif", rest: base + "rest.gif" };
  const variants = { work: [base + "notes.gif"], rest: [base + "stretch.gif"] };
  for (const interval of [4, 8, 16, 32]) {
    for (const enabled of [true, false]) {
      const pet = petPage(poses, variants, { enabled, interval_seconds: interval });
      pet.setMood("work", "ready");
      assert.equal(pet.at(interval - 0.1), poses.work);
      assert.equal(pet.at(interval), enabled ? poses.ready : variants.work[0]);
      assert.equal(pet.at(interval * 2), enabled ? variants.work[0] : poses.work);
      pet.setMood("rest", "ready");
      assert.equal(pet.at(interval), variants.rest[0]);
    }
  }
});
