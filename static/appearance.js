"use strict";

window.hourlyAppearance = {};
window.hourlyAppearance.connect = function (authHeaders, currentCsrf) {
  const get = id => document.getElementById(id);
  const root = document.documentElement;
  const dialog = get("appearance-dialog");
  const controls = { palette: get("appearance-palette"), pet: get("appearance-pet"), mode: get("appearance-mode") };
  const themeControl = get("appearance-theme"), advanced = get("appearance-advanced");
  const opener = get("open-appearance"), liveDonkey = get("work-donkey"), liveImage = get("work-pet-image");
  const panel = get("appearance-preview"), previewImage = get("appearance-pet-image"), file = get("appearance-file");
  const nextAction = get("appearance-next-action");
  const previewDonkey = liveDonkey.cloneNode(true);
  previewDonkey.removeAttribute("id");
  get("appearance-mascot").prepend(previewDonkey);
  const positions = Array.from(get("appearance-poses").querySelectorAll("[data-pet-pose]"));
  const prefersDark = window.matchMedia("(prefers-color-scheme: dark)");
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
  const retiredEpochs = new Set();
  const colorKeys = ["background", "surface", "text", "accent", "hours", "rate"];
  const keys = [...colorKeys, ...[0, 1, 2, 3, 4].map(index => "heat-" + index)];
  const zipLimit = 12 * 1024 * 1024;
  let selected, catalog, base, draft, loadPending = false, busy = false;
  let themes = [], pairedSelection = false;
  let migrationEpoch;
  // Use the same wall-clock slots as the Mac widget so both views rotate together.
  const actionInterval = 8000;
  const donkeyActions = { work: ["typing", "look", "notes"], rest: ["flower", "coffee", "phone", "stretch"] };
  let mood = "idle", previewPose = "work", previewAction = 0;
  const messages = {
    unavailable: ["暂时无法读取外观。请确认本机服务已更新并运行。", "Appearance is unavailable. Check that the local service is up to date and running."],
    zip: ["请选择有效的 ZIP 主题包。", "Choose a valid ZIP theme pack."],
    manifest: ["主题包需要有效的 theme.json，版本须为 1。", "The pack needs a valid version 1 theme.json."],
    palette: ["配色需要完整的浅色和深色配置。", "The palette needs complete light and dark colors."],
    contrast: ["配色对比度太低。请提高文字、强调色和图表颜色的对比度。", "Increase the contrast of text, accent, and chart colors."],
    pet: ["桌宠需要一张待机 PNG，其他动作可用 PNG 或 GIF。", "A pet needs an idle PNG. Other actions can use PNG or GIF."],
    variants: ["工作和休息各可添加 1–3 个不同素材。", "Work and rest can each have one to three distinct alternate images."],
    files: ["ZIP 中的素材和 theme.json 声明不一致。", "The ZIP files do not match theme.json."],
    image: ["素材无法读取，或尺寸、帧数超出限制。", "An image is invalid or exceeds the size or frame limits."],
    size: ["主题包最多 12 MiB，单张图最多 3 MiB。", "Theme packs are limited to 12 MiB, with 3 MiB per image."],
    limit: ["已达到 32 个导入主题包的上限。", "The library already has 32 imported packs."],
    selection: ["这个外观选项已不可用，请重新打开外观。", "This option is unavailable. Reopen Appearance to refresh it."],
    save: ["暂时无法保存外观，请重试。", "Appearance could not be saved. Please try again."],
    imported: ["已导入。预览后点击「应用外观」。", "Imported. Preview the result and choose Apply."],
  };
  const localized = (zh, en) => root.dataset.language === "en" ? en : zh;

  function setMessage(kind, code) {
    const node = get("appearance-" + kind);
    node.dataset.code = code || "";
    node.textContent = code ? localized(...(messages[code] || messages.unavailable)) : "";
    node.hidden = !code;
  }

  function setBusy(value) {
    busy = value;
    Object.values(controls).forEach(control => { control.disabled = value || !catalog; });
    themeControl.disabled = value || !catalog;
    get("appearance-apply").disabled = value || !catalog || !draft || !Object.keys(controls).some(key => draft[key] !== base[key]);
    get("appearance-import").disabled = value || !catalog || !!window.hourlyOfflineAppearance;
  }

  function scheme(mode) {
    return mode === "system" ? (prefersDark.matches ? "dark" : "light") : mode;
  }

  function paint(node, palette, mode) {
    const colors = palette?.colors?.[scheme(mode)];
    keys.forEach((key, index) => {
      const value = index < colorKeys.length ? colors?.[key] : colors?.heatmap?.[index - colorKeys.length];
      if (/^#[\da-f]{6}$/i.test(value || "")) node.style.setProperty("--appearance-" + key, value);
      else if (node === panel) node.style.setProperty("--appearance-" + key, "initial");
      else node.style.removeProperty("--appearance-" + key);
    });
    return Boolean(colors);
  }

  function raster(path) {
    if (typeof path !== "string") return null;
    if (/^\/api\/appearance\/assets\/(cat|rain-cafe|[a-f0-9]{64})\/[A-Za-z0-9_-]{1,48}\.(png|gif)$/.test(path)) return path;
    return window.hourlyOfflineAppearance && /^data:image\/(png|gif);base64,[A-Za-z0-9+/=]+$/.test(path) ? path : null;
  }

  function actions(pet, pose) {
    return [pet?.poses?.[pose], ...(pet?.variants?.[pose] || [])].map(raster).filter(Boolean);
  }

  function hasAlternates(pet, pose) {
    return pet?.poses ? (pet.variants?.[pose]?.length || 0) > 0 : Boolean(donkeyActions[pose]);
  }

  function mascot(svg, image, pet, pose, index = 0) {
    const idle = raster(pet?.poses?.idle), choices = actions(pet, pose);
    const source = choices.length ? choices[index % choices.length] : idle;
    const animated = source?.endsWith(".gif") || source?.startsWith("data:image/gif;");
    const path = animated && reduceMotion.matches ? idle : source;
    const vectorActions = donkeyActions[pose];
    const vectorAction = vectorActions ? vectorActions[index % vectorActions.length] : "";
    if (svg.dataset.action !== vectorAction) svg.dataset.action = vectorAction;
    svg.dataset.mood = { docked: "neutral", idle: "neutral" }[pose] || pose;
    svg.dataset.active = String(pose === "work");
    image.dataset.docked = String(pose === "docked");
    image.dataset.fallback = idle || "";
    if (image.dataset.requested !== (path || "")) {
      image.dataset.requested = path || "";
      if (path) image.src = path;
      else image.removeAttribute("src");
      image.hidden = !path;
      svg.toggleAttribute("hidden", !!path);
    }
  }
  for (const [svg, image] of [[liveDonkey, liveImage], [previewDonkey, previewImage]]) {
    image.addEventListener("error", () => {
      const fallback = image.dataset.fallback;
      if (fallback && image.getAttribute("src") !== fallback) image.src = fallback;
      else { image.hidden = true; svg.removeAttribute("hidden"); }
    });
  }

  function renderLive() {
    if (!selected) return;
    const mode = selected.selection.mode || window.hourlyTheme.current();
    if (selected.selection.mode) window.hourlyTheme.applyShared(mode);
    root.toggleAttribute("data-custom-palette", paint(root, selected.palette, mode));
    renderLivePet();
  }

  function renderLivePet() {
    if (!selected) return;
    mascot(liveDonkey, liveImage, selected.pet, mood, reduceMotion.matches ? 0 : Math.floor(Date.now() / actionInterval));
  }

  function localizedName(item) {
    return root.dataset.language === "en" ? item.name : (item.name_zh || item.name);
  }

  function renderPreview() {
    if (!catalog || !draft) return;
    const palette = catalog.palettes[draft.palette], pet = catalog.pets[draft.pet];
    themeControl.value = themes.find(theme => theme.palette === draft.palette && theme.pet === draft.pet)?.id || "";
    panel.dataset.scheme = scheme(draft.mode);
    paint(panel, palette, draft.mode);
    previewDonkey.setAttribute("viewBox", previewPose === "docked" ? "48 0 82 78" : "0 0 150 78");
    nextAction.hidden = reduceMotion.matches || !hasAlternates(pet, previewPose);
    mascot(previewDonkey, previewImage, pet, previewPose, reduceMotion.matches ? 0 : previewAction);
    const credit = get("appearance-credit");
    credit.textContent = [palette, pet].map(item => [item?.author, item?.license].filter(Boolean).join(" · "))
      .filter((value, index, items) => value && items.indexOf(value) === index).join(" / ");
    credit.hidden = !credit.textContent;
    setBusy(busy);
  }

  function updateOptions() {
    if (!catalog || !draft) return;
    for (const [key, values] of [["palette", catalog.palettes], ["pet", catalog.pets]]) {
      controls[key].replaceChildren(...Object.entries(values).map(([id, item]) => new Option(localizedName(item), id)));
    }
    themes = [
      { id: "donkey", palette: "original", pet: "donkey", name: "Donkey Hours", name_zh: "小驴想下班" },
      ...Object.keys(catalog.palettes).filter(id => id in catalog.pets).map(id => ({ id, palette: id, pet: id, ...catalog.palettes[id] })),
    ];
    if (catalog.palettes["sea-glass"] && catalog.pets.cat) {
      themes.splice(1, 0, { id: "cat", palette: "sea-glass", pet: "cat", ...catalog.pets.cat });
    }
    const custom = new Option(localized("自定义搭配", "Custom mix"), "");
    custom.disabled = true;
    themeControl.replaceChildren(...themes.map(theme => new Option(localizedName(theme), theme.id)), custom);
    for (const [key, control] of Object.entries(controls)) control.value = draft[key];
    renderPreview();
  }

  function choice(value) {
    return { ...value.selection, mode: value.selection.mode || window.hourlyTheme.current() };
  }

  function updateDraftBase(value, reset = false) {
    const next = choice(value);
    if (!draft || reset) draft = { ...next };
    else for (const key of Object.keys(controls)) {
      if ((!pairedSelection || key === "mode") && draft[key] === base[key]) draft[key] = next[key];
    }
    base = next;
  }

  function accept(value) {
    if (!value?.selection || typeof value.epoch !== "string" || !Number.isSafeInteger(value.revision)) return false;
    if (selected && value.epoch !== selected.epoch) {
      if (retiredEpochs.has(value.epoch)) return false;
      retiredEpochs.add(selected.epoch);
    } else if (selected && value.revision < selected.revision) return false;
    const changed = !selected || selected.epoch !== value.epoch || selected.revision !== value.revision;
    selected = value;
    if (changed) renderLive();
    return true;
  }

  async function request(path, body, type = "application/json") {
    const options = { cache: "no-store", credentials: "same-origin" };
    if (body === undefined) options.headers = authHeaders();
    else {
      options.method = "POST";
      options.headers = authHeaders({ "Content-Type": type, "X-CSRF-Token": await currentCsrf() });
      options.body = body;
    }
    const response = await fetch(path, options);
    const value = await response.json();
    if (!response.ok) throw new Error(response.status === 413 ? "size" : value.error || "unavailable");
    return value;
  }

  async function refreshCatalog(reset = false) {
    if (loadPending) return;
    loadPending = true;
    if (reset) setBusy(true);
    try {
      const value = await request("/api/appearance");
      if (!accept(value)) return;
      catalog = value;
      updateDraftBase(value, reset);
      updateOptions();
    } catch (error) {
      if (!catalog) setMessage("error", error.message);
    } finally {
      loadPending = false;
      if (reset) setBusy(false);
    }
  }

  opener.addEventListener("click", () => {
    if (dialog.open || document.querySelector("dialog[open]")) return;
    catalog = base = draft = null;
    pairedSelection = false;
    advanced.open = false;
    previewPose = "work";
    previewAction = 0;
    positions.forEach(button => button.setAttribute("aria-pressed", String(button.dataset.petPose === previewPose)));
    setMessage("error");
    setMessage("message");
    get("appearance-example").hidden = !!window.hourlyOfflineAppearance;
    dialog.showModal();
    refreshCatalog(true);
  });
  themeControl.addEventListener("change", () => {
    const theme = themes.find(item => item.id === themeControl.value);
    if (!draft || busy || !theme) return;
    pairedSelection = true;
    previewAction = 0;
    controls.palette.value = draft.palette = theme.palette;
    controls.pet.value = draft.pet = theme.pet;
    renderPreview();
  });
  for (const [key, control] of Object.entries(controls)) {
    control.addEventListener("change", () => {
      if (!draft || busy) return;
      if (key !== "mode") pairedSelection = false;
      if (key === "pet") previewAction = 0;
      draft[key] = control.value;
      renderPreview();
    });
  }
  for (const button of positions) {
    button.addEventListener("click", () => {
      previewPose = button.dataset.petPose;
      previewAction = 0;
      positions.forEach(item => item.setAttribute("aria-pressed", String(item === button)));
      renderPreview();
    });
  }
  nextAction.addEventListener("click", () => { previewAction++; renderPreview(); });
  get("appearance-apply").addEventListener("click", async () => {
    if (busy || !draft) return;
    const patch = Object.fromEntries(Object.entries(draft).filter(([key, value]) => value !== base[key]));
    if (!Object.keys(patch).length) return;
    if (pairedSelection && ("palette" in patch || "pet" in patch)) {
      patch.palette = draft.palette;
      patch.pet = draft.pet;
    }
    setMessage("error");
    setBusy(true);
    try {
      accept(await request("/api/appearance", JSON.stringify(patch)));
      dialog.close();
    } catch (error) { setMessage("error", error.message); }
    finally { setBusy(false); }
  });
  get("appearance-import").addEventListener("click", () => file.click());
  file.addEventListener("change", async () => {
    const zip = file.files[0];
    file.value = "";
    if (!zip || busy) return;
    setMessage("error");
    setMessage("message");
    if (zip.size > zipLimit) { setMessage("error", "size"); return; }
    setBusy(true);
    try {
      const value = await request("/api/appearance/import", zip, "application/zip");
      if (!accept(value)) return;
      catalog = value;
      updateDraftBase(value);
      if (catalog.palettes[value.imported]) draft.palette = value.imported;
      if (catalog.pets[value.imported]) draft.pet = value.imported;
      previewAction = 0;
      pairedSelection = Boolean(catalog.palettes[value.imported] && catalog.pets[value.imported]);
      if (!pairedSelection) advanced.open = true;
      updateOptions();
      setMessage("message", "imported");
    } catch (error) { setMessage("error", error.message); }
    finally { setBusy(false); }
  });

  function redraw() { renderLive(); if (dialog.open) renderPreview(); }
  setInterval(() => {
    if (!document.hidden && !reduceMotion.matches && selected && hasAlternates(selected.pet, mood)) renderLivePet();
  }, 500);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) renderLivePet(); });
  for (const media of [prefersDark, reduceMotion]) {
    if (media.addEventListener) media.addEventListener("change", redraw);
    else media.addListener(redraw);
  }
  window.addEventListener("hourly:language-change", () => {
    if (!dialog.open) return;
    updateOptions();
    for (const kind of ["error", "message"]) setMessage(kind, get("appearance-" + kind).dataset.code);
  });
  window.addEventListener("hourly:display-preferences", event => {
    const value = event.detail.appearance;
    if (!value || !accept(value)) return;
    const localMode = window.hourlyTheme.current();
    if (!value.selection.mode && localMode !== "system" && migrationEpoch !== value.epoch && !window.hourlyOfflineAppearance) {
      migrationEpoch = value.epoch;
      request("/api/appearance", JSON.stringify({ initialize_mode: localMode })).then(accept, () => {});
    }
    if (dialog.open && !busy && (catalog?.revision !== value.revision || catalog?.epoch !== value.epoch)) {
      refreshCatalog();
    }
  });
  return {
    setMood(value) {
      const next = value === "neutral" ? "idle" : value;
      if (mood !== next) { mood = next; renderLive(); }
    },
  };
};
