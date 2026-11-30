"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const flush = () => new Promise(resolve => setTimeout(resolve, 10));
const epoch = "a".repeat(32);
const prefs = (overrides = {}) => ({ numbers_hidden: true, time_hidden: false, language: "zh", language_initialized: true, revision: 1, numbers_revision: 0, time_revision: 0, epoch, ...overrides });

function page(fetchImpl, { theme = true, realTheme = false } = {}) {
  const handlers = new Map(), nodes = new Map(), intervals = [];
  function node() { return { hidden: false, disabled: false, textContent: "", children: [], addEventListener() {}, append(...x) { this.children.push(...x); }, replaceChildren(...x) { this.children = x; } }; }
  for (const id of ["log-privacy", "log-entries", "log-empty", "log-error", "log-status", "refresh-log"]) nodes.set(id, node());
  const listeners = (name, fn) => handlers.set(name, [...(handlers.get(name) || []), fn]);
  const window = { location: { hash: "", pathname: "/logs.html", search: "" }, addEventListener: listeners,
    dispatchEvent(event) { for (const fn of handlers.get(event.type) || []) fn(event); } };
  let numbers = true, time = true;
  if (theme && !realTheme) window.hourlyPrivacy = { isNumbersHidden: () => numbers, isTimeHidden: () => time,
    forceHidden() { this.applyShared(true, true); }, applyShared(n, t) { numbers = n; time = t; window.dispatchEvent({ type: "hourly:privacy-change" }); } };
  const events = [];
  listeners("hourly:display-preferences", e => events.push(e.detail));
  const storage = new Map();
  window.localStorage = { getItem: key => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, value) };
  window.matchMedia = () => ({ matches: false, addEventListener() {} });
  window.location.href = "http://127.0.0.1:8765/logs.html";
  window.history = { replaceState() {} };
  const context = { window, document: { hidden: false, documentElement: { dataset: {} }, addEventListener() {}, getElementById: id => nodes.get(id), createElement: node, querySelectorAll: () => [node()] },
    localStorage: window.localStorage, sessionStorage: { getItem: () => "" }, history: { replaceState() {} },
    URL, URLSearchParams, Date, JSON, Number, AbortController, CustomEvent: class { constructor(type, options = {}) { this.type = type; this.detail = options.detail; } },
    setInterval: fn => intervals.push(fn), setTimeout, clearTimeout, fetch: fetchImpl };
  if (realTheme) vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/theme.js"), "utf8"), context);
  vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../static/logs.js"), "utf8"), context);
  return { window, nodes, intervals, events };
}
const result = value => ({ ok: true, json: async () => value });
const entry = { timestamp: "2026-01-01T01:00:00Z", state: "connected", provider: "script", message: "private 123" };

test("authenticated preferences synchronize language and mask log messages", async () => {
  const p = page(async url => url === "/api/display-preferences" ? result(prefs()) : result({ entries: [entry] }));
  await flush(); await flush();
  assert.equal(p.events.at(-1).language, "zh");
  assert.equal(p.nodes.get("log-privacy").hidden, true);
  assert.equal(p.nodes.get("log-entries").children[0].children[1].textContent, "***");
  assert.equal(p.nodes.get("log-entries").children[0].children[0].children[1].textContent, "VPN 已连接");
});

test("missing privacy controller cannot reveal logs even with old browser settings", async () => {
  let calls = 0;
  const p = page(async () => { calls++; return result({ entries: [entry] }); }, { theme: false });
  await flush();
  assert.equal(calls, 0);
  assert.equal(p.nodes.get("log-privacy").hidden, false);
  assert.equal(p.nodes.get("log-entries").children.length, 0);
});

test("external hide beats a delayed read without sending a duplicate write", async () => {
  let getCount = 0, resolveOld, postCount = 0, state = prefs();
  const p = page(async (url, options = {}) => {
    if (url === "/api/session") return result({ csrf_token: "csrf" });
    if (url === "/api/display-preferences" && options.method === "POST") {
      postCount++;
      return result(state);
    }
    if (url === "/api/display-preferences") {
      if (++getCount === 1) return result(prefs());
      if (getCount === 2) return new Promise(resolve => { resolveOld = resolve; });
      return result(state);
    }
    return result({ entries: [entry] });
  });
  await flush(); await flush();
  assert.equal(p.nodes.get("log-privacy").hidden, true);
  p.intervals[0](); await flush();
  p.window.dispatchEvent({ type: "hourly:external-privacy-hide", detail: { time_hidden: true } });
  assert.equal(p.nodes.get("log-privacy").hidden, false);
  await flush();
  resolveOld(result(prefs())); await flush();
  assert.equal(p.nodes.get("log-privacy").hidden, false);
  assert.equal(p.nodes.get("log-entries").children.length, 0);
  state = prefs({ time_hidden: true, revision: 2, time_revision: 1 });
  p.intervals[0](); await flush();
  state = prefs({ time_hidden: false, revision: 3, time_revision: 2 });
  p.intervals[0](); await flush();
  assert.equal(p.nodes.get("log-privacy").hidden, true);
  assert.equal(postCount, 0);
});

test("preference connection failure hides previously visible logs", async () => {
  let failed = false;
  const p = page(async url => {
    if (url === "/api/display-preferences") { if (failed) throw Error("offline"); return result(prefs()); }
    return result({ entries: [entry] });
  });
  await flush(); await flush();
  assert.equal(p.nodes.get("log-privacy").hidden, true);
  failed = true; p.intervals[0](); await flush();
  assert.equal(p.nodes.get("log-privacy").hidden, false);
  assert.equal(p.nodes.get("log-entries").children.length, 0);
  assert.equal(p.window.hourlyDisplayPreferences.current(), null);
});

test("language changes rerender labels and unknown providers stay generic", async () => {
  const p = page(async url => url === "/api/display-preferences" ? result(prefs()) : result({ entries: [{ ...entry, provider: "unknown-company-provider" }] }));
  await flush(); await flush();
  p.window.hourlyI18n = { language: () => "en", t: value => ({ "VPN 已连接": "VPN connected", "其他来源": "Other source" }[value] || value) };
  p.window.dispatchEvent({ type: "hourly:language-change" });
  await flush();
  const meta = p.nodes.get("log-entries").children[0].children[0].children;
  assert.equal(meta[1].textContent, "VPN connected");
  assert.equal(meta[2].textContent, "Other source");
});

test("a log response arriving after privacy is enabled stays hidden", async () => {
  let resolveLog;
  const p = page(async (url, options = {}) => {
    if (url === "/api/display-preferences" && options.method === "POST") return result(prefs({ time_hidden: true, revision: 2 }));
    if (url === "/api/display-preferences") return result(prefs());
    if (url === "/api/session") return result({ csrf_token: "csrf" });
    return new Promise(resolve => { resolveLog = resolve; });
  });
  await flush();
  p.window.dispatchEvent({ type: "hourly:external-privacy-hide", detail: { time_hidden: true } });
  resolveLog(result({ entries: [entry] }));
  await flush();
  assert.equal(p.nodes.get("log-entries").children.length, 0);
  assert.equal(p.nodes.get("log-privacy").hidden, false);
});

test("ordinary cross-tab privacy state and temporary masking never post to the service", async () => {
  let posts = 0;
  const p = page(async (url, options = {}) => {
    if (url === "/api/display-preferences" && options.method === "POST") { posts++; return result(prefs()); }
    if (url === "/api/display-preferences") return result(prefs({ numbers_hidden: false, time_hidden: false }));
    return result({ entries: [entry] });
  }, { realTheme: true });
  await flush(); await flush();
  p.window.dispatchEvent({ type: "storage", key: "hourly-privacy-v2", newValue: '{"numbers":true,"time":true}' });
  p.window.dispatchEvent({ type: "storage", key: "hourly-privacy-hidden", newValue: "1" });
  p.window.hourlyPrivacy.forceHidden();
  p.window.hourlyPrivacy.applyShared(false, false);
  await flush();
  assert.equal(posts, 0);
});

test("real theme immediately hides only the intended dimension without posting", async () => {
  const posts = [];
  const p = page(async (url, options = {}) => {
    if (url === "/api/session") return result({ csrf_token: "csrf" });
    if (url === "/api/display-preferences" && options.method === "POST") {
      const body = JSON.parse(options.body); posts.push(body);
      return result(prefs({ numbers_hidden: true, time_hidden: false, revision: 2 }));
    }
    if (url === "/api/display-preferences") return result(prefs({ numbers_hidden: false, time_hidden: false }));
    return result({ entries: [entry] });
  }, { realTheme: true });
  await flush(); await flush();
  p.window.dispatchEvent({ type: "storage", key: "hourly-privacy-hide-intent", newValue: JSON.stringify({ numbers_hidden: true, time_hidden: false, nonce: "once" }) });
  assert.equal(p.window.hourlyPrivacy.isNumbersHidden(), true);
  assert.equal(p.window.hourlyPrivacy.isTimeHidden(), false);
  await flush();
  assert.equal(posts.length, 0);
});
