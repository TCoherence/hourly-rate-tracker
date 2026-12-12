"use strict";

window.hourlyAppearance = {};
window.hourlyAppearance.connect = function (authHeaders, currentCsrf, dashboard = {}) {
  const get = id => document.getElementById(id);
  const root = document.documentElement;
  const dialog = get("appearance-dialog");
  const controls = { palette: get("appearance-palette"), pet: get("appearance-pet"), mode: get("appearance-mode") };
  const themeControl = get("appearance-theme"), advanced = get("appearance-advanced");
  const library = get("appearance-library"), packList = get("appearance-pack-list");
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
  const defaultMotion = { enabled: true, tired_after: 2, spent_after: 4, interval_seconds: 8 };
  const motion = {
    enabled: get("appearance-enabled"), interval_seconds: get("appearance-interval"),
    tired_after: get("appearance-tired"), spent_after: get("appearance-spent"),
  };
  const motionPanel = get("appearance-motion"), previewToggle = get("motion-preview");
  const canAdjust = () => !!catalog?.motion && (window.hourlyOfflineAppearance || !dashboard.inDemo?.());
  const validMotion = () => draft && draft.tired_after < draft.spent_after;
  let rotatingSince = null;
  const donkeyActions = { work: ["typing", "look", "notes"], rest: ["flower", "coffee", "phone", "stretch"] };
  const stages = ["ready", "tired", "spent"];
  const retryAt = new Map();
  let mood = "idle", workStage = null, previewPose = "work", previewAction = 0;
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
    limit: ["已达到 32 个主题包的上限。请先移除不用的主题包。", "You have 32 imported packs. Remove an unused pack to make room."],
    selection: ["这个外观选项已不可用，请重新打开外观。", "This option is unavailable. Reopen Appearance to refresh it."],
    save: ["暂时无法保存外观，请重试。", "Appearance could not be saved. Please try again."],
    imported: ["已导入。预览后点击「应用外观」。", "Imported. Preview the result and choose Apply."],
    duplicate: ["主题包已存在，已切换到预览。", "Already imported. Previewing your existing pack."],
    removed: ["已移除主题包。", "Pack removed."],
    in_use: ["主题包正在使用。请先换用其他配色和桌宠并应用。", "This pack is in use. Switch to a different palette and pet and choose Apply first."],
    stale: ["外观已更新，请检查后重试。", "Appearance has changed. Review the current selection and try again."],
    motion: ["累趴时间应晚于低电量时间。", "Wiped out must come after Low battery."],
    invalid_file: ["主题目录中有异常文件，未移除。", "The pack folder contains unexpected files. Nothing was removed."],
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
    for (const [key, control] of Object.entries(motion)) {
      control.disabled = value || !canAdjust() || (key.endsWith("_after") && !draft?.enabled);
    }
    get("motion-defaults").disabled = value || !canAdjust();
    previewToggle.disabled = value || !canAdjust() || !validMotion();
    get("appearance-apply").disabled = value || !catalog || !validMotion() ||
      !Object.keys(draft).some(key => draft[key] !== base[key]);
    get("appearance-import").disabled = value || !catalog || !!window.hourlyOfflineAppearance;
    packList.querySelectorAll("button").forEach(button => { button.disabled = value || !catalog; });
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
    if (/^\/api\/appearance\/assets\/([a-z][a-z0-9-]{0,31}|[a-f0-9]{64})\/[A-Za-z0-9_-]{1,48}\.(png|gif)$/.test(path)) return path;
    return window.hourlyOfflineAppearance && /^data:image\/(png|gif);base64,[A-Za-z0-9+/=]+$/.test(path) ? path : null;
  }

  function actions(pet, pose) {
    return [pet?.poses?.[pose], ...(pet?.variants?.[pose] || [])].map(raster)
      .filter(path => path && !(retryAt.get(path) > Date.now()));
  }

  function hasAlternates(pet, pose) {
    return pet?.poses?.idle ? (pet.variants?.[pose]?.length || 0) > 0 : Boolean(donkeyActions[pose]);
  }

  function mascot(svg, image, pet, pose, index = 0) {
    const idle = raster(pet?.poses?.idle), choices = actions(pet, pose);
    const source = choices.length ? choices[index % choices.length] : idle;
    const animated = source?.endsWith(".gif") || source?.startsWith("data:image/gif;");
    const path = animated && reduceMotion.matches ? idle : source;
    const vectorActions = donkeyActions[pose];
    const vectorAction = vectorActions ? vectorActions[index % vectorActions.length] : "";
    if (svg.dataset.action !== vectorAction) svg.dataset.action = vectorAction;
    svg.dataset.mood = pose === "idle" ? "neutral" : pose;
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
      const failed = image.getAttribute("src");
      if (failed && failed !== fallback) {
        retryAt.set(failed, Date.now() + 30000);
        if (image === liveImage) { renderLivePet(); return; }
      }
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
    const prefs = selected.motion || defaultMotion;
    const actionInterval = prefs.interval_seconds * 1000;
    const slot = reduceMotion.matches ? 0 : Math.floor(Date.now() / actionInterval);
    const alternate = prefs.enabled && !reduceMotion.matches && workStage && actions(selected.pet, workStage).length > 0;
    // Alternate with normal work without skipping any of its variants.
    mascot(liveDonkey, liveImage, selected.pet, alternate && slot % 2 ? workStage : mood,
      alternate ? Math.floor(slot / 2) : slot);
  }

  function localizedName(item) {
    return root.dataset.language === "en" ? item.name : (item.name_zh || item.name);
  }

  function renderMotionOptions() {
    motionPanel.hidden = !canAdjust();
    if (motionPanel.hidden) return;
    const offsets = Array.from({ length: 24 }, (_, i) => (i + 1) / 2);
    for (const [key, control] of Object.entries(motion)) {
      if (key === "enabled") { control.checked = draft.enabled; continue; }
      const speed = key === "interval_seconds";
      const values = speed ? [4, 8, 16, 32] : offsets;
      control.replaceChildren(...values.map(value => new Option(
        speed ? localized(value + " 秒", value + " sec") : localized("标准 + " + value + " 小时", "Target + " + value + " h"),
        String(value))));
      control.value = String(draft[key]);
    }
    const hint = get("motion-hint");
    hint.dataset.error = String(!validMotion());
    hint.textContent = !validMotion() ? localized(...messages.motion) :
      reduceMotion.matches ? localized("已开启减少动态效果，轮换已暂停。", "Reduce Motion is on. Rotation is paused.") :
      localized("所有主题共用。只改变动作，不改变计时或工时。", "Applies to every theme. Tracking and hours stay unchanged.");
  }

  function previewArtwork() {
    const pet = catalog.pets[draft.pet];
    const playing = rotatingSince !== null;
    const slot = playing ? Math.max(0, Math.floor((Date.now() - rotatingSince) / (draft.interval_seconds * 1000))) : 0;
    const alternate = playing && stages.includes(previewPose);
    const pose = alternate && slot % 2 ? "work" : previewPose;
    const index = playing ? (alternate ? Math.floor(slot / 2) : slot) : (reduceMotion.matches ? 0 : previewAction);
    positions.forEach(button => button.setAttribute("aria-pressed", String(button.dataset.petPose === pose)));
    previewDonkey.setAttribute("viewBox", pose === "docked" ? "48 0 82 65" : "0 0 150 78");
    nextAction.hidden = playing || reduceMotion.matches || !hasAlternates(pet, previewPose);
    mascot(previewDonkey, previewImage, pet, pose, index);
  }

  function renderPreview() {
    if (!catalog || !draft) return;
    const palette = catalog.palettes[draft.palette], pet = catalog.pets[draft.pet];
    themeControl.value = themes.find(theme => theme.palette === draft.palette && theme.pet === draft.pet)?.id || "";
    panel.dataset.scheme = scheme(draft.mode);
    paint(panel, palette, draft.mode);
    renderMotionOptions();
    const available = stages.filter(key => draft.enabled && !reduceMotion.matches && raster(pet.poses?.[key]));
    get("stage-note").hidden = !available.length;
    get("stage-note").textContent = localized("计时中 · 每日标准工时 / +" + draft.tired_after + " 小时 / +" + draft.spent_after + " 小时",
      "While tracking · Daily target / +" + draft.tired_after + " h / +" + draft.spent_after + " h");
    if (stages.includes(previewPose) && !available.includes(previewPose)) {
      previewPose = "work";
      previewAction = 0;
    }
    for (const button of positions) {
      const pose = button.dataset.petPose;
      button.hidden = stages.includes(pose) && !available.includes(pose);
    }
    previewToggle.hidden = reduceMotion.matches || !(available.length || hasAlternates(pet, "work") || hasAlternates(pet, "rest"));
    if (previewToggle.hidden || !validMotion()) rotatingSince = null;
    previewToggle.textContent = rotatingSince === null ? localized("预览轮换", "Preview rotation") : localized("停止预览", "Stop preview");
    previewToggle.setAttribute("aria-pressed", String(rotatingSince !== null));
    previewArtwork();
    const credit = get("appearance-credit");
    credit.textContent = [palette, pet].map(item => [item?.author, item?.license].filter(Boolean).join(" · "))
      .filter((value, index, items) => value && items.indexOf(value) === index).join(" / ");
    credit.hidden = !credit.textContent;
    setBusy(busy);
  }

  function previewPack(id) {
    if (catalog.palettes[id]) draft.palette = id;
    if (catalog.pets[id]) draft.pet = id;
    previewAction = 0;
    pairedSelection = Boolean(catalog.palettes[id] && catalog.pets[id]);
    if (!pairedSelection) advanced.open = true;
    updateOptions();
  }

  async function removePack(id, name) {
    if (busy || !window.confirm(localized(
      `移除「${name}」？恢复时需要重新导入 ZIP。`,
      `Remove “${name}”? You'll need to import the ZIP again to restore it.`
    ))) return;
    setMessage("error");
    setMessage("message");
    setBusy(true);
    try {
      const body = { id, epoch: catalog.epoch, revision: catalog.revision };
      const value = await request("/api/appearance/remove", JSON.stringify(body));
      if (accept(value)) {
        catalog = value;
        updateDraftBase(value);
        updateOptions();
      } else await refreshCatalog();
      setMessage("message", "removed");
    } catch (error) {
      setMessage("error", error.message);
      if (["in_use", "selection", "stale"].includes(error.message)) await refreshCatalog();
    } finally { setBusy(false); }
  }

  function packName(id, item) {
    const name = localizedName(item);
    const duplicate = catalog.imported_packs?.includes(id) && [catalog.palettes, catalog.pets].some(options =>
      Object.entries(options).some(([other, value]) => other !== id && localizedName(value) === name)
    );
    return duplicate ? name + " · " + id.slice(0, 8) : name;
  }

  function updateLibrary() {
    const ids = catalog.imported_packs || [];
    library.hidden = !ids.length || !!window.hourlyOfflineAppearance;
    if (library.hidden) { packList.replaceChildren(); return; }
    get("appearance-library-count").textContent = `(${ids.length})`;
    get("appearance-in-use").hidden = !ids.some(id => id === base.palette || id === base.pet);
    const button = (label, name, action) => {
      const item = document.createElement("button");
      item.type = "button";
      item.className = "secondary-button";
      item.textContent = label;
      item.setAttribute("aria-label", label + " " + name);
      item.addEventListener("click", action);
      return item;
    };
    packList.replaceChildren(...ids.map(id => {
      const palette = catalog.palettes[id], pet = catalog.pets[id];
      const name = packName(id, palette || pet);
      const row = document.createElement("li"), label = document.createElement("div"), detail = document.createElement("small");
      detail.textContent = [palette && localized("配色", "Palette"), pet && localized("桌宠", "Pet")].filter(Boolean).join(" + ");
      label.textContent = name;
      label.append(detail);
      row.append(label, button(localized("预览", "Preview"), name, () => previewPack(id)));
      if (id === base.palette || id === base.pet) {
        const status = document.createElement("small");
        status.textContent = localized("使用中", "In use");
        row.append(status);
      } else {
        row.append(button(localized("移除", "Remove"), name, () => removePack(id, name)));
      }
      return row;
    }));
  }

  function updateOptions() {
    if (!catalog || !draft) return;
    for (const [key, values] of [["palette", catalog.palettes], ["pet", catalog.pets]]) {
      controls[key].replaceChildren(...Object.entries(values).map(([id, item]) => new Option(packName(id, item), id)));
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
    themeControl.replaceChildren(...themes.map(theme => new Option(packName(theme.id, theme), theme.id)), custom);
    for (const [key, control] of Object.entries(controls)) control.value = draft[key];
    updateLibrary();
    renderPreview();
  }

  function choice(value) {
    return { ...value.selection, mode: value.selection.mode || window.hourlyTheme.current(),
      ...(canAdjust() ? value.motion : defaultMotion) };
  }

  function updateDraftBase(value, reset = false) {
    const next = choice(value);
    if (!draft || reset) draft = { ...next };
    else for (const key of Object.keys(next)) {
      if (pairedSelection && (key === "palette" || key === "pet")) continue;
      if (draft[key] === base[key]) draft[key] = next[key];
      else if (key in motion && next[key] !== base[key] && draft[key] !== next[key]) {
        draft[key] = next[key];
        setMessage("error", "stale");
      }
    }
    // A pack in the unsaved preview may have been removed in another window.
    if (!value.palettes[draft.palette] || !value.pets[draft.pet]) {
      if (!value.palettes[draft.palette]) draft.palette = next.palette;
      if (!value.pets[draft.pet]) draft.pet = next.pet;
      pairedSelection = false;
      previewAction = 0;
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
    const thresholdsChanged = selected && ["enabled", "tired_after", "spent_after"].some(key => selected.motion?.[key] !== value.motion?.[key]);
    selected = value;
    if (changed) renderLive();
    if (thresholdsChanged) dashboard.refreshStage?.();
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
    motionPanel.open = false;
    // A slow or failed catalog response must not leave a live draft visible
    // when the same dialog is reopened for demo mode.
    motionPanel.hidden = true;
    get("stage-note").hidden = true;
    positions.forEach(button => { if (stages.includes(button.dataset.petPose)) button.hidden = true; });
    rotatingSince = null;
    library.open = false;
    library.hidden = true;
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
    rotatingSince = null;
    previewAction = 0;
    controls.palette.value = draft.palette = theme.palette;
    controls.pet.value = draft.pet = theme.pet;
    renderPreview();
  });
  for (const [key, control] of Object.entries(controls)) {
    control.addEventListener("change", () => {
      if (!draft || busy) return;
      if (key !== "mode") pairedSelection = false;
      if (key === "pet") { previewAction = 0; rotatingSince = null; }
      draft[key] = control.value;
      renderPreview();
    });
  }
  for (const button of positions) {
    button.addEventListener("click", () => {
      rotatingSince = null;
      previewPose = button.dataset.petPose;
      previewAction = 0;
      positions.forEach(item => item.setAttribute("aria-pressed", String(item === button)));
      renderPreview();
    });
  }
  nextAction.addEventListener("click", () => { previewAction++; renderPreview(); });
  for (const [key, control] of Object.entries(motion)) {
    control.addEventListener("change", () => {
      if (!canAdjust() || busy || !draft) return;
      draft[key] = key === "enabled" ? control.checked : Number(control.value);
      if (key === "enabled" && !draft.enabled && !validMotion()) {
        draft.tired_after = base.tired_after;
        draft.spent_after = base.spent_after;
      }
      if (key.endsWith("_after") && !reduceMotion.matches && catalog.pets[draft.pet].poses?.[key.split("_")[0]]) {
        previewPose = key.split("_")[0];
      }
      rotatingSince = null;
      renderPreview();
    });
  }
  get("motion-defaults").addEventListener("click", () => {
    if (!canAdjust() || busy || !draft) return;
    Object.assign(draft, defaultMotion);
    rotatingSince = null;
    renderPreview();
  });
  previewToggle.addEventListener("click", () => {
    if (!canAdjust() || busy || !draft) return;
    if (rotatingSince === null) {
      const pet = catalog.pets[draft.pet];
      if (!stages.includes(previewPose) && !hasAlternates(pet, previewPose)) {
        previewPose = (draft.enabled && stages.find(key => pet.poses?.[key])) || (hasAlternates(pet, "work") ? "work" : "rest");
      }
      rotatingSince = Date.now();
    } else rotatingSince = null;
    renderPreview();
  });
  get("appearance-apply").addEventListener("click", async () => {
    if (busy || !validMotion()) return;
    const changed = keys => Object.keys(keys).filter(key => draft[key] !== base[key]);
    const patch = Object.fromEntries(changed(controls).map(key => [key, draft[key]]));
    const edited = changed(motion);
    if (canAdjust() && edited.length) {
      patch.motion = Object.fromEntries(edited.map(key => [key, draft[key]]));
      patch.expected_motion = Object.fromEntries(edited.map(key => [key, base[key]]));
    }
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
    } catch (error) {
      setMessage("error", error.message);
      if (error.message === "stale") await refreshCatalog();
    }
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
      previewPack(value.imported);
      setMessage("message", value.duplicate ? "duplicate" : "imported");
    } catch (error) { setMessage("error", error.message); }
    finally { setBusy(false); }
  });

  function redraw() { renderLive(); if (dialog.open) renderPreview(); }
  setInterval(() => {
    if (!document.hidden && !reduceMotion.matches && selected && (workStage || hasAlternates(selected.pet, mood))) renderLivePet();
    if (!document.hidden && dialog.open && rotatingSince !== null && draft) previewArtwork();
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
    setMood(value, stage) {
      const next = value === "neutral" ? "idle" : value;
      const nextStage = next === "work" && stages.includes(stage) ? stage : null;
      if (mood !== next || workStage !== nextStage) {
        mood = next;
        workStage = nextStage;
        renderLive();
      }
    },
  };
};
