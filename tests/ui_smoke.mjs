// Invoked by python3 -m scripts.check_ui. Chrome speaks the DevTools protocol
// over private pipes. Commands are sequential and open no debugging port.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { readFileSync } from "node:fs";
import { setTimeout as sleep } from "node:timers/promises";

const { url, chrome, profile, yesterday } = JSON.parse(readFileSync(0, "utf8"));
const confirmations = [];
const browser = spawn(chrome, [
  "--headless=new", "--no-first-run", "--no-default-browser-check", "--disable-sync",
  "--disable-background-networking", "--disable-component-update", "--disable-extensions",
  "--remote-debugging-pipe", "--user-data-dir=" + profile, "about:blank",
], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
const closed = once(browser, "close");
const output = browser.stdio[4].setEncoding("utf8")[Symbol.asyncIterator]();
let buffer = "", id = 0, sessionId;

async function send(method, params = {}) {
  browser.stdio[3].write(JSON.stringify({ id: ++id, sessionId, method, params }) + "\0");
  while (true) {
    while (!buffer.includes("\0")) {
      const { done, value } = await output.next();
      if (done) throw Error("Chrome exited during " + method);
      buffer += value;
    }
    const end = buffer.indexOf("\0");
    const response = JSON.parse(buffer.slice(0, end));
    buffer = buffer.slice(end + 1);
    if (response.method === "Page.javascriptDialogOpening") {
      // A synchronous confirm blocks the pending click until Chrome receives our reply.
      assert.equal(response.params.type, "confirm");
      assert(response.params.message.startsWith(yesterday + "\n"), "Unexpected confirmation");
      confirmations.push(response.params.message);
      browser.stdio[3].write(JSON.stringify({
        id: 0, sessionId, method: "Page.handleJavaScriptDialog", params: { accept: true },
      }) + "\0");
    }
    if (response.id !== id) continue;
    if (response.error) throw Error(method + ": " + response.error.message);
    return response.result;
  }
}

async function run(expression) {
  const reply = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  if (reply.exceptionDetails) throw Error(reply.exceptionDetails.exception?.description || reply.exceptionDetails.text);
  return reply.result.value;
}

async function until(condition) {
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline) {
    if (await run(condition)) return;
    await sleep(50);
  }
  throw Error("Timed out waiting for " + condition);
}

async function checkPrivacy() {
  await until('!el("dashboard-results").hidden && !el("privacy-toggle").disabled');
  assert(await run('el("theory-currency").title === "JPY" && el("theory-rate").textContent === "***"'));
  assert(await run('document.querySelector("[data-mode=demo]").click(); el("dashboard-results").hidden'));
  await until('!el("dashboard-results").hidden && el("theory-currency").title === "USD"');
  assert(await run('el("open-settings").disabled && el("open-manual").disabled && el("export-csv").disabled'));
  assert(!await run('/JPY|424242|Asia\\/Tokyo/.test(document.body.innerText)'));
  for (const [button, field] of [["privacy-toggle", "theory-rate"], ["privacy-time-toggle", "work-hours"]]) {
    await run(`el("${button}").click()`);
    assert.equal(await run(`el("${field}").textContent`), "***");
    await run(`el("${button}").click()`);
    assert.notEqual(await run(`el("${field}").textContent`), "***");
  }
  await run('document.querySelector("[data-mode=live]").click()');
  await until('!el("dashboard-results").hidden && el("theory-currency").title === "JPY"');
  assert(await run('el("theory-rate").textContent === "***" && el("work-hours").textContent === "***"'));
  console.log("Live and demo privacy remain independent");
}

async function openAppearance() {
  await run('el("open-appearance").click()');
  await until('el("appearance-dialog").open && !el("appearance-theme").disabled');
}

async function checkAppearance() {
  await openAppearance();
  const themes = await run('[...el("appearance-theme").options].map(o => o.value).filter(Boolean)');
  for (const name of ["donkey", "cat", "rain-cafe", "jungle-monkey", "sky-pup", "aurora-penguin"]) {
    assert(themes.includes(name), "Missing theme " + name);
    await run(`select("appearance-theme", "${name}")`);
    for (const pose of ["ready", "tired", "spent"]) {
      await run(`document.querySelector("[data-pet-pose=${pose}]").click()`);
      assert(await run(`(async () => {
        const image = el("appearance-pet-image");
        await image.decode();
        return image.src.endsWith("/${name}/${pose}.gif") && image.clientWidth > 0 &&
          image.clientWidth <= el("appearance-mascot").clientWidth;
      })()`), name + " " + pose);
    }
  }
  await run('document.querySelector("[data-pet-pose=work]").click()');
  const first = await run('el("appearance-pet-image").src');
  await run('el("appearance-next-action").click()');
  assert.notEqual(await run('el("appearance-pet-image").src'), first);
  await setMotion("reduce");
  await until('el("appearance-next-action").hidden && el("appearance-pet-image").src.endsWith("/idle.png")');
  // Give Chrome a frame to finish the media-query change before switching back.
  await run('new Promise(resolve => requestAnimationFrame(() => resolve(true)))');
  await setMotion("no-preference");
  await until('!el("appearance-next-action").hidden && !el("appearance-apply").disabled');
  await run('el("appearance-motion").querySelector("summary").click()');
  assert(await run('el("appearance-motion").open && el("appearance-interval").clientWidth > 0'));
  await run('select("appearance-tired", "4")');
  assert(await run('el("appearance-apply").disabled'), "Equal fatigue thresholds must be rejected");
  await run('select("appearance-tired", "1.5"); select("appearance-interval", "4")');
  await run('el("motion-preview").click()');
  await until('el("motion-preview").ariaPressed === "true" && el("appearance-pet-image").src.endsWith("/work.gif")');
  await run('el("motion-preview").click()');
  await run('el("appearance-apply").click()');
  await until('!el("appearance-dialog").open && el("work-pet-image").src.includes("/aurora-penguin/") && el("work-pet-image").naturalWidth > 0');
  await openAppearance();
  const saved = '[el("appearance-theme").value, el("appearance-tired").value, el("appearance-interval").value]';
  assert.deepEqual(await run(saved), ["aurora-penguin", "1.5", "4"]);
  await run('el("appearance-dialog").close(); document.querySelector("[data-mode=demo]").click()');
  await until('!el("dashboard-results").hidden && el("theory-currency").title === "USD"');
  await openAppearance();
  assert(await run('el("appearance-motion").hidden && !el("stage-note").innerText.includes("+1.5")'),
    "The demo must not show live motion preferences");
  await run('document.querySelector("[data-pet-pose=rest]").click()');
  await until('el("appearance-pet-image").src.endsWith("/rest.gif") && el("appearance-pet-image").naturalWidth > 0');
  await run('el("appearance-dialog").close(); document.querySelector("[data-mode=live]").click()');
  await until('!el("dashboard-results").hidden && el("theory-currency").title === "JPY"');
  await openAppearance();
  assert.deepEqual(await run(saved), ["aurora-penguin", "1.5", "4"]);
  await run('el("appearance-dialog").close()');
  console.log("Six themes, 18 milestone animations, rotation, motion preferences and Reduce Motion passed");
}

async function togglePrivacy(button, hidden) {
  await until(`!el("${button}").disabled`);
  await run(`el("${button}").click()`);
  await until(`el("${button}").ariaPressed === "${hidden}" && !el("privacy-reveal-time-settings").disabled`);
}

async function checkHistory() {
  await send("Page.enable");
  await togglePrivacy("privacy-toggle", false);
  await togglePrivacy("privacy-time-toggle", false);
  await run(`window.field = name => el("manual-form").elements[name];
    window.edit = (element, value) => {
      element.value = value;
      element.dispatchEvent(new Event("change", { bubbles: true }));
    };
    window.changes = () => document.querySelector(".manual-changes");
    el("open-manual").click();`);
  await until('changes() && !field("date").disabled');
  await run(`edit(field("date"), "${yesterday}")`);
  await until(`changes() && field("date").value === "${yesterday}" && !field("kind").disabled`);
  await run('edit(field("kind"), "daily_total")');
  const ready = count => until(`changes()?.querySelector("summary").innerText.includes("(${count})") &&
    !field("kind").disabled && el("manual-dialog").open && field("date").value === "${yesterday}"`);
  for (const [count, hours] of [[1, 8], [2, 10]]) {
    await run(`document.querySelector('[data-manual-hours="${hours}"]').click();
      field("note").value = "synthetic-${hours}";
      field("note").dispatchEvent(new Event("input", { bubbles: true }));
      el("save-manual").click()`);
    await ready(count);
  }
  const compare = async (before, after, showNotes) => {
    await run('if (!changes().open) changes().querySelector("summary").click()');
    const columns = await run('[...changes().querySelectorAll(".manual-change-compare > div")].map(c => c.innerText)');
    assert.equal(columns.length, 2);
    for (const [i, value] of [before, after].entries()) {
      assert.match(columns[i], new RegExp(`\\b${value} (hours|小时)`));
      assert.equal(columns[i].includes("synthetic-" + value), showNotes);
    }
  };
  await compare(8, 10, true);
  await run('changes().querySelector(".manual-change-actions .secondary-button").click()');
  await ready(3);
  assert.equal(confirmations.length, 1);
  assert.equal(await run('field("hours").value'), "8");
  await run('el("close-manual").click()');
  await togglePrivacy("privacy-toggle", true);
  await togglePrivacy("privacy-time-toggle", true);
  await run('el("open-manual").click()');
  await until('el("manual-loading").hidden && el("manual-dialog").open && !!changes()');
  await run(`edit(document.querySelector(".manual-privacy-date-jump input"), "${yesterday}")`);
  assert(await run('!changes().clientWidth && !el("save-manual").clientWidth && el("manual-calendar-days").clientWidth > 0'));
  await run('document.querySelector(".manual-privacy-notice button").click()');
  await ready(3);
  await compare(10, 8, false);
  await run('const picker = changes().querySelector("select"); edit(picker, picker.options[1].value)');
  await compare(8, 10, false);
  assert(!await run('el("manual-dialog").innerText.includes("synthetic-")'));
  await run('changes().querySelector(".manual-change-actions .text-button").click()');
  await ready(0);
  assert.equal(confirmations.length, 2);
  assert(await run('field("hours").value === "8" && !changes().querySelector("select")'));
  await run('el("close-manual").click()');
  await togglePrivacy("privacy-time-toggle", true);
  console.log("Edit history comparison, restore, privacy masking and clearing passed");
}

function setMotion(value) {
  return send("Emulation.setEmulatedMedia", { features: [{ name: "prefers-reduced-motion", value }] });
}

const watchdog = setTimeout(() => browser.kill("SIGKILL"), 60000);
try {
  const { targetId } = await send("Target.createTarget", { url: "about:blank" });
  ({ sessionId } = await send("Target.attachToTarget", { targetId, flatten: true }));
  await setMotion("no-preference");
  await send("Page.navigate", { url });
  await until('document.readyState === "complete" && !!document.getElementById("open-appearance")');
  await run(`window.el = id => document.getElementById(id);
    window.select = (id, value) => {
      el(id).value = value;
      el(id).dispatchEvent(new Event("change", { bubbles: true }));
    };`);
  await checkPrivacy();
  await checkHistory();
  await checkAppearance();
} finally {
  browser.kill();
  await closed;
  clearTimeout(watchdog);
}
