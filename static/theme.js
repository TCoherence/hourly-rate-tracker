(() => {
  "use strict";

  const storageKey = "hourly-rate-theme";
  const privacyKey = "hourly-privacy-hidden";
  const privacyV2Key = "hourly-privacy-v2";
  const privacyIntentKey = "hourly-privacy-hide-intent";
  // No browser, embedded WebKit, or offline page may reveal private values
  // until this running local service has confirmed the shared preferences.
  let numbersHidden = true;
  let timeHidden = true;
  let privacyStorageAvailable = true;
  function parsePrivacy(value) {
    if (typeof value !== "string") return null;
    try {
      const parsed = JSON.parse(value);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)
          && typeof parsed.numbers === "boolean" && typeof parsed.time === "boolean") {
        return { numbers: parsed.numbers, time: parsed.time };
      }
    } catch (_) { /* Invalid stored preferences are handled conservatively. */ }
    return null;
  }
  try {
    const raw = window.localStorage.getItem(privacyV2Key);
    const saved = parsePrivacy(raw);
    const legacy = window.localStorage.getItem(privacyKey);
    // A corrupted v2 record must not reveal numbers accidentally.
    // Previously saved reveal choices are intentionally not trusted at boot.
    if (raw === null && legacy === "1") {
      window.localStorage.setItem(privacyV2Key, JSON.stringify({ numbers: true, time: true }));
    }
  } catch (_) { privacyStorageAvailable = false; }
  const fallback = new URLSearchParams(window.location.search).get("privacy");
  if (fallback === "1" || fallback === "numbers" || fallback === "time") {
    // A navigation fallback may only add protections. It must never reveal a
    // different dimension already hidden in the saved browser preference.
    numbersHidden = numbersHidden || fallback !== "time";
    timeHidden = timeHidden || fallback !== "numbers";
    // A prior navigation may have carried the preference while storage was
    // unavailable; retain it once storage is usable again.
    try {
      window.localStorage.setItem(privacyV2Key, JSON.stringify({ numbers: numbersHidden, time: timeHidden }));
      window.localStorage.setItem(privacyKey, "1");
      privacyStorageAvailable = true;
    } catch (_) { privacyStorageAvailable = false; }
  }
  function fallbackValue() {
    return numbersHidden && timeHidden ? "1" : numbersHidden ? "numbers" : timeHidden ? "time" : "";
  }
  function applyPrivacy(numbers, time, persist) {
    numbersHidden = Boolean(numbers);
    timeHidden = Boolean(time);
    const anyHidden = numbersHidden || timeHidden;
    document.documentElement.dataset.privacyReady = anyHidden ? "false" : "true";
    document.documentElement.dataset.privacy = anyHidden ? "hidden" : "shown";
    document.documentElement.dataset.privacyNumbers = numbersHidden ? "hidden" : "shown";
    document.documentElement.dataset.privacyTime = timeHidden ? "hidden" : "shown";
    if (persist) {
      try {
        window.localStorage.setItem(privacyV2Key, JSON.stringify({ numbers: numbersHidden, time: timeHidden }));
        // Old open tabs only understand one switch. Keep them conservative.
        window.localStorage.setItem(privacyKey, anyHidden ? "1" : "0");
        privacyStorageAvailable = true;
      } catch (_) { privacyStorageAvailable = false; }
      if (!anyHidden && new URLSearchParams(window.location.search).has("privacy")) {
        const url = new URL(window.location.href); url.searchParams.delete("privacy");
        window.history.replaceState(null, "", url.pathname + url.search + url.hash);
      }
    }
    window.dispatchEvent(new CustomEvent("hourly:privacy-change", { detail: { hidden: anyHidden, numbersHidden: numbersHidden, timeHidden: timeHidden } }));
  }
  function requestPrivacy(patch) {
    // Hiding is immediate; revealing waits for an authenticated server reply.
    if (patch.numbers_hidden === true || patch.time_hidden === true) {
      applyPrivacy(numbersHidden || patch.numbers_hidden === true,
                   timeHidden || patch.time_hidden === true, false);
      try { window.localStorage.setItem(privacyIntentKey, JSON.stringify({
        numbers_hidden: patch.numbers_hidden === true, time_hidden: patch.time_hidden === true,
        nonce: String(Date.now()) + Math.random()
      })); } catch (_) { /* Local hide still applies. */ }
    }
    if (window.hourlyDisplayPreferences) {
      window.hourlyDisplayPreferences.update(patch).catch(() => applyPrivacy(true, true, false));
    }
  }
  window.hourlyPrivacy = {
    isHidden: () => numbersHidden || timeHidden,
    setHidden: hidden => requestPrivacy({ numbers_hidden: hidden, time_hidden: hidden }),
    isNumbersHidden: () => numbersHidden,
    isTimeHidden: () => timeHidden,
    setNumbersHidden: hidden => requestPrivacy({ numbers_hidden: hidden }),
    setTimeHidden: hidden => requestPrivacy({ time_hidden: hidden }),
    applyShared: (numbers, time) => applyPrivacy(numbers, time, false),
    forceHidden: () => applyPrivacy(true, true, false),
    canPersist: () => privacyStorageAvailable,
    fallbackValue: fallbackValue,
  };
  // Before the first paint, hide sensitive elements if the user previously chose privacy mode.
  document.documentElement.dataset.privacyReady = numbersHidden || timeHidden ? "false" : "true";
  document.documentElement.dataset.privacy = numbersHidden || timeHidden ? "hidden" : "shown";
  document.documentElement.dataset.privacyNumbers = numbersHidden ? "hidden" : "shown";
  document.documentElement.dataset.privacyTime = timeHidden ? "hidden" : "shown";
  window.addEventListener("storage", event => {
    if (event.key !== privacyIntentKey || !event.newValue) return;
    try {
      const value = JSON.parse(event.newValue);
      const patch = {};
      if (value.numbers_hidden === true) patch.numbers_hidden = true;
      if (value.time_hidden === true) patch.time_hidden = true;
      if (!Object.keys(patch).length) return;
      applyPrivacy(numbersHidden || !!patch.numbers_hidden, timeHidden || !!patch.time_hidden, false);
      window.dispatchEvent(new CustomEvent("hourly:external-privacy-hide", { detail: patch }));
    } catch (_) { /* Ignore invalid events. */ }
  });
  const media = window.matchMedia("(prefers-color-scheme: dark)");
  const validPreference = value => ["system", "light", "dark"].includes(value);
  let preference = "system";
  let control;

  try {
    const saved = window.localStorage.getItem(storageKey);
    if (validPreference(saved)) preference = saved;
  } catch (_) {
    // Theme switching also works when browser storage is unavailable.
  }

  function applyTheme() {
    document.documentElement.dataset.theme = preference === "system"
      ? (media.matches ? "dark" : "light") : preference;
    document.documentElement.dataset.themePreference = preference;
    if (control) control.value = preference;
  }

  // This script runs before the stylesheet to avoid a light first frame.
  applyTheme();

  function onSystemChange() {
    if (preference === "system") applyTheme();
  }
  if (media.addEventListener) media.addEventListener("change", onSystemChange);
  else media.addListener(onSystemChange);

  window.addEventListener("storage", event => {
    if (event.key !== storageKey && event.key !== null) return;
    preference = validPreference(event.newValue) ? event.newValue : "system";
    applyTheme();
  });

  document.addEventListener("DOMContentLoaded", () => {
    control = document.getElementById("theme-mode");
    if (!control) return;
    control.value = preference;
    control.addEventListener("change", () => {
      if (!validPreference(control.value)) return;
      preference = control.value;
      applyTheme();
      try {
        window.localStorage.setItem(storageKey, preference);
      } catch (_) {
        // Keep the selected appearance for this page even without storage.
      }
    });
  });
})();
