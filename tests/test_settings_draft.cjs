"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { captureSettingsDraft, savedSettingsBaseline, supportedSettingsProvider, supportsHolidayCalendar, configureHolidayControls, addHolidaySettings, holidayOverride, holidayMonthDays, trendValue } = require("../static/app.js");

function settingsForm() {
  const elements = {};
  for (const key of ["annual_salary", "currency", "timezone", "provider", "service_id", "status_script_path", "night_pause_start", "night_pause_end", "theoretical_daily_hours", "screen_alert_hours"]) elements[key] = { value: key };
  for (const key of ["tracking_enabled", "pause_on_sleep", "night_pause_enabled", "screen_alert_enabled"]) elements[key] = { checked: false };
  const days = [{ checked: true }, { checked: false }];
  const form = { elements, querySelectorAll: () => days };
  const cells = { ".salary-effective-date": {value:"2026-01-01"}, ".salary-period-amount": {value:"100000"} };
  const history = { children: [{querySelector: selector => cells[selector]}] };
  return {form, history, cells, days};
}

test("settings drafts capture checkbox, date and salary edits without tracking immediate actions", () => {
  const s = settingsForm(), initial = captureSettingsDraft(s.form, s.history);
  s.form.elements.autostart = { checked: true };
  assert.deepEqual(captureSettingsDraft(s.form, s.history), initial);
  s.cells[".salary-period-amount"].value = "150000";
  assert.notDeepEqual(captureSettingsDraft(s.form, s.history), initial);
  assert.equal(initial.salary_history[0][1], "100000");
  s.cells[".salary-period-amount"].value = "100000";
  s.days[1].checked = true;
  assert.notDeepEqual(captureSettingsDraft(s.form, s.history), initial);
});

test("saving visible settings retains unsaved hidden salary and time drafts", () => {
  const s = settingsForm(), original = captureSettingsDraft(s.form, s.history);
  s.form.elements.annual_salary.value = "200000";
  s.form.elements.night_pause_start.value = "01:00";
  s.form.elements.timezone.value = "UTC";
  const submitted = captureSettingsDraft(s.form, s.history);
  const after = savedSettingsBaseline(original, submitted, true, true);
  assert.equal(after.annual_salary, original.annual_salary);
  assert.equal(after.night_pause_start, original.night_pause_start);
  assert.equal(after.timezone, "UTC");
  assert.notDeepEqual(after, submitted);
  assert.deepEqual(savedSettingsBaseline(after, submitted, false, false), submitted);
});

test("edits made during an in-flight save remain unsaved", () => {
  const s = settingsForm(), initial = captureSettingsDraft(s.form, s.history);
  s.form.elements.timezone.value = "UTC";
  const submitted = captureSettingsDraft(s.form, s.history);
  s.form.elements.timezone.value = "Europe/Paris";
  const baseline = savedSettingsBaseline(initial, submitted, false, false);
  assert.notDeepEqual(captureSettingsDraft(s.form, s.history), baseline);
});

test("verified system is available while unknown old providers cannot be saved", () => {
  for (const value of ["script", "system", "verified_system", "disabled", "cisco"]) assert.equal(supportedSettingsProvider(value), true);
  for (const value of ["", "unknown-legacy-provider", "__proto__"]) assert.equal(supportedSettingsProvider(value), false);
});

test("holiday calendar and individual adjustments are protected settings drafts", () => {
  const s = settingsForm();
  s.form.elements.holiday_calendar = { value: "none" };
  s.form.elements.holiday_overrides_json = { value: "[]" };
  const before = captureSettingsDraft(s.form, s.history);
  s.form.elements.holiday_calendar.value = "us_federal";
  s.form.elements.holiday_overrides_json.value = JSON.stringify(holidayOverride([], "2026-11-27", "paid_holiday"));
  const submitted = captureSettingsDraft(s.form, s.history);
  assert.notDeepEqual(before, submitted);
  s.form.elements.holiday_overrides_json.value = JSON.stringify(holidayOverride(JSON.parse(s.form.elements.holiday_overrides_json.value), "2026-11-28", "workday"));
  assert.notDeepEqual(captureSettingsDraft(s.form, s.history), savedSettingsBaseline(before, submitted, false, false));
  assert.deepEqual(holidayOverride(JSON.parse(submitted.holiday_overrides_json), "2026-11-27", null), []);
});

test("holiday month grid follows Monday-first and handles leap dates and year boundaries", () => {
  const leap = holidayMonthDays("2028-02");
  assert.equal(leap.length, 42);
  assert.ok(leap.includes("2028-02-29"));
  assert.ok(!holidayMonthDays("2027-02").includes("2027-02-29"));
  assert.equal(holidayMonthDays("2026-11")[6], "2026-11-01");
  assert.ok(holidayMonthDays("0001-01").includes("0001-01-01"));
  assert.deepEqual(holidayMonthDays("2026-13"), []);
});

test("paid holiday rate remains visible with unknown work shown as an estimate", () => {
  const day = { status:"unknown", day_kind:"paid_holiday", rate_status:"ready", work_hours:0, paid_leave_hours:8, actual_rate:100 };
  assert.equal(trendValue(day, "actual_rate"), 100);
  assert.equal(trendValue(day, "work_hours"), 0);
  assert.equal(trendValue({ ...day, status:"future" }, "actual_rate"), null);
  assert.equal(trendValue({ ...day, rate_status:"missing_salary", actual_rate:null }, "actual_rate"), null);
});

test("older service without holiday settings accepts ordinary changes without unsupported fields", () => {
  const oldDashboardSettings = { timezone:"UTC", workdays:[0, 1, 2, 3, 4] };
  const select = {}, calendarPanel = {}, restartNotice = {};
  const supported = configureHolidayControls(oldDashboardSettings, select, calendarPanel, restartNotice);
  assert.equal(supported, false);
  assert.equal(select.disabled, true);
  assert.equal(calendarPanel.hidden, true);
  assert.equal(restartNotice.hidden, false);
  const payload = addHolidaySettings({ timezone:"Europe/Paris" }, supported, "us_federal", [{date:"2026-11-26",kind:"paid_holiday"}]);
  assert.deepEqual(payload, {timezone:"Europe/Paris"});
  // Simulate the legacy server's strict settings-key validation.
  const allowed = new Set(Object.keys(oldDashboardSettings));
  assert.ok(Object.keys(payload).every(key => allowed.has(key)));
  assert.equal(supportsHolidayCalendar({ holiday_calendar:"none" }), false);
  assert.equal(supportsHolidayCalendar({ holiday_overrides:[] }), false);
  const modern = { holiday_calendar:"none", holiday_overrides:[] };
  assert.equal(supportsHolidayCalendar(modern), true);
  assert.equal(configureHolidayControls(modern, select, calendarPanel, restartNotice), true);
  assert.equal(select.disabled, false);
  assert.equal(calendarPanel.hidden, false);
  assert.equal(restartNotice.hidden, true);
  assert.deepEqual(addHolidaySettings({}, true, "us_federal", [{date:"2026-11-26",kind:"paid_holiday"}]), {
    holiday_calendar:"us_federal", holiday_overrides:[{date:"2026-11-26",kind:"paid_holiday"}],
  });
});
