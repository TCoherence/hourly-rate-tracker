"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const version = fs.readFileSync(path.join(__dirname, "../VERSION"), "utf8").trim();
const flush = () => new Promise(resolve => setImmediate(resolve));
const response = value => ({ ok: true, json: async () => value });
const snapshot = mode => ({
  service: { version, revision: 2 },
  mode, summary: { actual_rate: mode === "live" ? 666 : 123, work_hours: 7 },
  settings: { tracking_enabled: true, currency: "USD", timezone: "UTC" },
  collector: { state: "connected", message: "private VPN" }, privacy: { storage_path: "private path" }
});

// Drive the complete dashboard script with delayed requests and minimal DOM
// elements. The fake API never contacts a real service or browser store.
function page({ hidden = false } = {}) {
  const nodes = new Map(), requests = [], writes = [], downloads = [];
  function node() {
    return {
      dataset: {}, events: {}, classList: { toggle() {}, remove() {} },
      addEventListener(type, fn) { this.events[type] = fn; },
      click() { this.events.click(); },
      setAttribute(k, v) { this[k] = v; }, getAttribute(k) { return this[k]; },
      replaceChildren() {}, append() {}, before() {}, contains() { return false; }, querySelectorAll() { return []; }
    };
  }
  function get(id) {
    if (!nodes.has(id)) nodes.set(id, node());
    return nodes.get(id);
  }
  get("dashboard-results").hidden = true;
  get("settings-form").elements = { holiday_calendar: node(), provider: node(), pause_on_sleep: node(), service_id: node() };
  for (const mode of ["live", "demo"]) get(mode).dataset.mode = mode;
  const document = {
    ...node(), documentElement: node(), getElementById: get, querySelector: get,
    createElement: node, createTextNode: node,
    querySelectorAll: key => key === "[data-mode]" ? [get("live"), get("demo")] : []
  };
  const window = {
    hourlyClientVersion: version,
    ...node(), location: { search: "", hash: "" }, dispatchEvent() {},
    hourlyPrivacy: {
      isHidden: () => hidden, isNumbersHidden: () => hidden, isTimeHidden: () => hidden,
      canPersist: () => true, forceHidden() {},
      setNumbersHidden: value => writes.push(value), setTimeHidden: value => writes.push(value)
    }
  };
  function fetch(url) {
    if (url === "/api/display-preferences") return response({
      numbers_hidden: hidden, time_hidden: hidden, revision: 0, numbers_revision: 0,
      time_revision: 0, epoch: "a".repeat(32)
    });
    return new Promise(resolve => requests.push({ url, resolve }));
  }
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/app.js"), "utf8"), {
    document, window, URLSearchParams, URL: { createObjectURL: file => downloads.push(file) },
    AbortController, history: { replaceState() {} }, fetch,
    setTimeout, clearTimeout, setInterval() {}, CustomEvent: class {}
  });
  return { get, window, requests, writes, downloads };
}

test("an incompatible service is flagged even when the release number has not changed", async () => {
  for (const [service, hidden] of [[undefined, false], [{ version, revision: 1 }, false],
    [{ version: "0.2.0", revision: 2 }, false], [{ version, revision: 2 }, true]]) {
    const { get, requests } = page();
    requests[0].resolve(response({ ...snapshot("live"), service }));
    await flush();
    assert.equal(get("service-notice").hidden, hidden);
  }
});

test("demo from an older service cannot display live data", async () => {
  const { get, requests } = page();
  requests[0].resolve(response(snapshot("live")));
  await flush();
  get("demo").click();
  requests[1].resolve(response({ ...snapshot("demo"), service: undefined }));
  await flush();
  assert.equal(get("service-notice").hidden, false);
  assert.equal(get("dashboard-results").hidden, true);
});

test("mode changes conceal previous data immediately, through errors and privacy events", async () => {
  const { get, window, requests } = page();
  requests[0].resolve(response(snapshot("live")));
  await flush();
  assert.equal(get("dashboard-results").hidden, false);
  assert.equal(get("actual-rate").textContent, "666.00");
  get("demo").click();
  assert.equal(get("dashboard-results").hidden, true);
  assert.equal(get("open-manual").disabled, true);
  assert.equal(get(".logs-link").hidden, true);
  window.events["hourly:privacy-change"]();
  assert.equal(get("dashboard-results").hidden, true);
  requests[1].resolve({ ok: false, status: 500 });
  await flush();
  assert.equal(get("dashboard-results").hidden, true);
  assert.equal(get("error-banner").hidden, false);
  get("demo").click();
  requests[2].resolve(response(snapshot("live")));
  await flush();
  assert.equal(get("dashboard-results").hidden, true);
  get("demo").click();
  requests[3].resolve(response(snapshot("demo")));
  await flush();
  assert.equal(get("dashboard-results").hidden, false);
  assert.equal(get("actual-rate").textContent, "123.00");
  assert.doesNotMatch(get("storage-path").textContent + get("collector-message").textContent, /private/);
  window.events["hourly:manual-change"]();
  requests[4].resolve({ status: 403 });
  await flush();
  assert.equal(get("dashboard-results").hidden, true);
});

test("out-of-order auth and JSON replies cannot replace the latest dashboard", async () => {
  const { get, requests } = page();
  let delayed;
  requests[0].resolve({ ok: true, json: () => new Promise(resolve => { delayed = resolve; }) });
  await flush();
  get("demo").click();
  get("live").click();
  get("demo").click();
  requests[3].resolve(response(snapshot("demo")));
  await flush();
  requests[2].resolve({ status: 401 });
  delayed(snapshot("live"));
  await flush();
  assert.equal(get("dashboard-results").hidden, false);
  assert.equal(get("error-banner").hidden, true);
  assert.equal(get("actual-rate").textContent, "123.00");
});

test("demo toggles are local and switching back honors both live privacy masks", async () => {
  const { get, requests, writes } = page({ hidden: true });
  requests[0].resolve(response(snapshot("live")));
  await flush();
  assert.equal(get("actual-rate").textContent, "***");
  get("demo").click();
  requests[1].resolve(response(snapshot("demo")));
  await flush();
  for (const id of ["privacy-toggle", "privacy-time-toggle"]) get(id).click();
  assert.equal(get("actual-rate").textContent, "***");
  assert.equal(get("work-hours").textContent, "***");
  for (const id of ["privacy-toggle", "privacy-time-toggle"]) get(id).click();
  assert.equal(get("actual-rate").textContent, "123.00");
  assert.equal(get("work-hours").textContent, "7");
  assert.deepEqual(writes, []);
  get("live").click();
  assert.equal(get("dashboard-results").hidden, true);
  requests[2].resolve(response(snapshot("live")));
  await flush();
  assert.equal(get("actual-rate").textContent, "***");
  assert.equal(get("work-hours").textContent, "***");
  assert.equal(get(".logs-link").hidden, false);
});

test("late local exports never start a download or replace the demo with an authorization error", async () => {
  const { get, requests, downloads } = page();
  requests[0].resolve(response(snapshot("live")));
  await flush();
  get("export-json").click();
  get("export-csv").click();
  let finish;
  requests[1].resolve({ ok: true, blob: () => new Promise(resolve => { finish = resolve; }) });
  await flush();
  get("demo").click();
  requests[3].resolve(response(snapshot("demo")));
  await flush();
  requests[2].resolve({ status: 401 });
  finish("private export");
  await flush();
  assert.deepEqual(downloads, []);
  assert.equal(get("dashboard-results").hidden, false);
  assert.equal(get("toast").hidden, true);
  assert.equal(get("error-banner").hidden, true);
});
