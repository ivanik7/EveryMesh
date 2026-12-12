// EveryMesh web flasher. Plain ES module, no framework.
// Data: firmware/manifest.json (written by web/scripts/manifest.mjs at deploy).
// ESP: esptool-js over Web Serial (loaded on demand from vendor/).
// nRF52840: UF2 download + reboot-to-bootloader over Web Serial.

import { STRINGS, detectLang } from "./i18n.js";

const MANIFEST_URL = "firmware/manifest.json";
const FIRMWARE_BASE = "firmware/";

const state = {
  lang: detectLang(),
  manifest: null,
  error: null,
  selected: null,
  query: "",
  busy: false,
};

const $ = (sel, root = document) => root.querySelector(sel);

function t(key, vars = {}) {
  const v = STRINGS[state.lang][key] ?? STRINGS.en[key] ?? key;
  return typeof v === "string" ? v.replace(/\{(\w+)\}/g, (_, k) => vars[k] ?? "") : v;
}
function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}
function loc(obj) {
  if (!obj) return "";
  return typeof obj === "string" ? obj : obj[state.lang] || obj.en || obj.ru || "";
}
const hex = (n) => n.toString(16);
const fileUrl = (f) => FIRMWARE_BASE + f.path;
const serialOk = () => "serial" in navigator && window.isSecureContext;

// ---------------------------------------------------------------- shell

function setLang(lang) {
  state.lang = lang;
  try { localStorage.setItem("lang", lang); } catch {}
  renderStatic();
  renderList();
  if (!state.busy) renderPanel();
}

function renderStatic() {
  document.documentElement.lang = state.lang;
  document.title = t("title");
  for (const el of document.querySelectorAll("[data-i18n]")) el.textContent = t(el.dataset.i18n);
  for (const el of document.querySelectorAll("[data-i18n-placeholder]")) el.placeholder = t(el.dataset.i18nPlaceholder);
  for (const b of document.querySelectorAll("[data-lang]")) b.classList.toggle("active", b.dataset.lang === state.lang);

  const warn = $("#serial-warning");
  warn.hidden = serialOk();
  warn.textContent = window.isSecureContext ? t("noSerial") : t("noSecure");

  const m = state.manifest;
  const info = $("#buildinfo");
  if (m?.build) {
    const b = m.build;
    const parts = [`${esc(t("build"))}: <b class="mono">${esc(b.version)}</b>`];
    if (b.date) parts.push(esc(new Date(b.date).toLocaleString(state.lang)));
    let links = "";
    if (b.commitUrl) links += `<a href="${esc(b.commitUrl)}">${esc(t("commit"))} ${esc(b.commit.slice(0, 7))}</a>`;
    if (b.releaseUrl) links += `<a href="${esc(b.releaseUrl)}">${esc(b.tag || t("release"))}</a>`;
    if (b.runUrl) links += `<a href="${esc(b.runUrl)}">${esc(t("run"))}</a>`;
    info.innerHTML = parts.join(" · ") + links;
    if (b.repoUrl) $("#repo-link").href = b.repoUrl;
  } else info.textContent = "";
  $("#android-link").innerHTML = m?.android ? `<a href="${esc(fileUrl(m.android))}" download>${esc(t("android"))}</a>` : "";
}

// ---------------------------------------------------------------- board list

function matches(b, q) {
  if (!q) return true;
  const fam = state.manifest.families[b.family]?.name || b.family;
  const hay = [b.name, b.vendor, b.id, fam, ...(b.aliases || [])].join(" ").toLowerCase();
  return q.toLowerCase().split(/\s+/).every((w) => hay.includes(w));
}

function renderList() {
  const list = $("#board-list");
  const m = state.manifest;
  if (!m) {
    list.innerHTML = "";
    return;
  }
  const groups = new Map();
  for (const b of m.boards.filter((b) => matches(b, state.query))) {
    if (!groups.has(b.family)) groups.set(b.family, []);
    groups.get(b.family).push(b);
  }
  if (!groups.size) {
    list.innerHTML = `<div class="empty muted">${esc(t("noBoards"))}</div>`;
    return;
  }
  const order = (f) => m.families[f]?.order ?? 99;
  let html = "";
  for (const [fam, boards] of [...groups].sort((a, b) => order(a[0]) - order(b[0]))) {
    html += `<div class="family">${esc(m.families[fam]?.name || fam)}</div>`;
    for (const b of boards) {
      const badge = b.verified ? "" : `<span class="badge">${esc(t("unverified"))}</span>`;
      html += `<button type="button" class="board${b.id === state.selected ? " active" : ""}" data-id="${esc(b.id)}">
        <div>${esc(b.name)}${badge}</div>${b.vendor ? `<div class="vendor">${esc(b.vendor)}</div>` : ""}</button>`;
    }
  }
  list.innerHTML = html;
}

function select(id) {
  if (state.busy) return;
  state.selected = id;
  history.replaceState(null, "", "#" + encodeURIComponent(id));
  renderList();
  renderPanel();
}

// ---------------------------------------------------------------- panel

function renderPanel() {
  const panel = $("#panel");
  if (state.error) {
    panel.innerHTML = `<p class="status err">${esc(t("loadError", { error: state.error }))}</p>`;
    return;
  }
  if (!state.manifest) {
    panel.innerHTML = `<p class="muted">${esc(t("loading"))}</p>`;
    return;
  }
  const b = state.manifest.boards.find((x) => x.id === state.selected);
  if (!b) {
    panel.innerHTML = `<p class="muted">${esc(t("pick"))}</p>`;
    return;
  }
  const fam = state.manifest.families[b.family] || { name: b.family, kind: "download" };
  let html = `<h2>${esc(b.name)}</h2>
    <p class="meta muted">${esc([b.vendor, fam.name, b.id].filter(Boolean).join(" · "))}
      ${b.verified ? "" : `<span class="badge">${esc(t("unverified"))}</span>`}</p>`;
  if (!b.verified) html += `<div class="note warn">${esc(t("unverifiedLong"))}</div>`;
  if (!b.known) html += `<p class="muted">${esc(t("unknownBoard"))}</p>`;
  if (b.notes) html += `<div class="note">${esc(loc(b.notes))}</div>`;

  if (b.kind === "esp") html += espPanel(b);
  else if (b.kind === "uf2") html += uf2Panel(b);
  else html += `<p>${esc(t("dlOnly"))}</p>${bootSteps(b)}`;
  html += filesSection(b);
  panel.innerHTML = html;

  if (b.kind === "esp") wireEsp(b);
  if (b.kind === "uf2") wireUf2(b);
}

function bootSteps(b) {
  const steps = t("boot")[b.bootloader] || t("boot")[state.manifest.families[b.family]?.bootloader] || [];
  return `<ul class="boot">${steps.map((s) => `<li>${esc(s)}</li>`).join("")}</ul>`;
}

function fileLabel(kind) {
  return t("f_" + kind) || kind;
}

function filesSection(b) {
  const rows = [];
  for (const [kind, f] of Object.entries(b.files)) rows.push([fileLabel(kind), f]);
  for (const [v, files] of Object.entries(b.variants || {})) {
    for (const f of Object.values(files)) rows.push([`${t("variant")}: ${loc(state.manifest.variants?.[v]) || v}`, f]);
  }
  if (!rows.length) return "";
  return `<h3>${esc(t("downloads"))}</h3><ul class="files">${rows
    .map(
      ([label, f]) => `<li><a href="${esc(fileUrl(f))}" download>${esc(f.name)}</a> <span class="muted">(${(f.size / 1024).toFixed(0)} KiB)</span>
      <div class="muted">${esc(label)}</div><span class="sha mono">${esc(t("sha"))}: ${esc(f.sha256)}</span></li>`,
    )
    .join("")}</ul>`;
}

// ---------------------------------------------------------------- ESP

function espPanel(b) {
  const hasFull = !!b.files.full;
  const hasApp = !!b.files.app;
  const def = hasApp ? "update" : "full";
  const mode = (value, title, hint, enabled) => `
    <label class="mode${enabled ? "" : " disabled"}">
      <input type="radio" name="mode" value="${value}" ${value === def && enabled ? "checked" : ""} ${enabled ? "" : "disabled"}>
      <span><b>${esc(title)}</b><small>${esc(hint)}</small></span>
    </label>`;
  return `
    <h3>${esc(t("espMode"))}</h3>
    <div class="modes">
      ${mode("update", t("espUpdate"), t("espUpdateHint"), hasApp)}
      ${mode("full", t("espFull"), hasFull ? t("espFullHint") : t("espFullMissing"), hasFull)}
    </div>
    ${bootSteps(b)}
    <div class="row">
      <button type="button" class="btn" id="flash" ${serialOk() ? "" : "disabled"}>${esc(t("flash"))}</button>
      <label>${esc(t("baud"))}
        <select id="baud">${[115200, 230400, 460800, 921600].map((r) => `<option ${r === 460800 ? "selected" : ""}>${r}</option>`).join("")}</select>
      </label>
    </div>
    <div class="progress" hidden><div></div></div>
    <p class="status" id="status"></p>
    <details class="log"><summary>${esc(t("log"))}</summary><pre id="log"></pre></details>`;
}

function makeUi() {
  const status = $("#status");
  const bar = $(".progress");
  const log = $("#log");
  return {
    status(msg, cls = "") {
      status.textContent = msg;
      status.className = "status " + cls;
      this.log(msg);
    },
    progress(frac) {
      bar.hidden = false;
      bar.firstElementChild.style.width = `${Math.round(frac * 100)}%`;
    },
    log(line) {
      log.textContent += line + "\n";
      log.scrollTop = log.scrollHeight;
    },
  };
}

async function fetchFirmware(f, ui) {
  ui.status(t("stepDownload", { file: f.name }));
  const res = await fetch(fileUrl(f), { cache: "no-cache" });
  if (!res.ok) throw new Error(`${f.name}: HTTP ${res.status}`);
  const data = new Uint8Array(await res.arrayBuffer());
  if (f.sha256 && crypto.subtle) {
    const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", data));
    const got = [...digest].map((x) => x.toString(16).padStart(2, "0")).join("");
    if (got !== f.sha256) throw new Error(t("stepHashBad", { file: f.name }));
  }
  ui.log(`${f.name}: ${data.length} bytes, sha256 ok`);
  return data;
}

const normChip = (s) => String(s || "").toUpperCase().replace(/[^A-Z0-9]/g, "");

function wireEsp(b) {
  $("#flash").addEventListener("click", async () => {
    const full = $('input[name="mode"]:checked')?.value === "full";
    if (full && !confirm(t("confirmFull"))) return;
    const f = full ? b.files.full : b.files.app;
    const baudrate = Number($("#baud").value);
    const ui = makeUi();
    const btn = $("#flash");
    btn.disabled = true;
    btn.textContent = t("flashing");
    state.busy = true;
    let transport = null;
    try {
      const data = await fetchFirmware(f, ui);
      ui.status(t("stepConnect"));
      const port = await navigator.serial.requestPort();
      const { ESPLoader, Transport } = await import("./vendor/esptool-js.js");
      transport = new Transport(port, true);
      const terminal = { clean() {}, writeLine: (l) => ui.log(l), write: (l) => ui.log(l) };
      const loader = new ESPLoader({ transport, baudrate, romBaudrate: 115200, terminal });
      const desc = await loader.main();
      const chip = loader.chip?.CHIP_NAME || desc;
      ui.status(t("stepChip", { chip: desc }));
      const want = state.manifest.families[b.family]?.chip;
      if (want && normChip(chip) !== normChip(want)) throw new Error(t("chipMismatch", { chip, want }));
      ui.log(t("cancelHint"));
      if (full) ui.status(t("stepErase"));
      let erased = !full;
      await loader.writeFlash({
        fileArray: [{ data, address: f.offset }],
        flashMode: "keep",
        flashFreq: "keep",
        flashSize: "keep",
        eraseAll: full,
        compress: true,
        reportProgress: (_i, written, total) => {
          if (!erased) {
            erased = true;
            ui.status(t("stepWrite", { file: f.name, offset: hex(f.offset) }));
          }
          ui.progress(written / total);
        },
      });
      if (!full) ui.log(t("stepWrite", { file: f.name, offset: hex(f.offset) }));
      ui.progress(1);
      ui.status(t("stepReset"));
      await loader.after("hard_reset");
      ui.status(t("done"), "ok");
    } catch (e) {
      console.warn(e);
      if (e?.name === "NotFoundError") ui.status(""); // port dialog cancelled
      else {
        ui.status(t("failed", { error: e?.message || e }), "err");
        ui.log(t("espBoot"));
      }
    } finally {
      try { await transport?.disconnect(); } catch {}
      state.busy = false;
      btn.disabled = false;
      btn.textContent = t("flash");
    }
  });
}

// ---------------------------------------------------------------- nRF52 / UF2

function sdLabel(base) {
  if (base === "0x26000") return t("sdV6");
  if (base === "0x27000") return t("sdV7");
  return t("sdUnknown");
}

function uf2Panel(b) {
  const f = b.files.uf2;
  const base = f?.base || "?";
  return `
    <h3>${esc(t("uf2Title"))}</h3>
    <p>${esc(t("uf2Intro"))}</p>
    <div class="note warn">${esc(t("uf2Warn", { base, sd: sdLabel(base) }))}</div>
    <ol class="steps">
      <li>${esc(t("uf2Step1"))}
        ${f ? `<div class="row"><a class="btn" href="${esc(fileUrl(f))}" download>${esc(f.name)}</a></div>` : ""}</li>
      <li>${esc(t("uf2Step2"))}
        <div class="row"><button type="button" class="btn secondary" id="reboot" ${serialOk() ? "" : "disabled"}>${esc(t("reboot"))}</button></div>
        <p class="muted">${esc(t("rebootHint"))}</p>
        <p class="status" id="status"></p>
        ${bootSteps(b)}</li>
      <li>${esc(t("uf2Step3"))}</li>
    </ol>
    <p class="muted">${esc(t("uf2Back"))}</p>
    <div class="progress" hidden><div></div></div>
    <details class="log"><summary>${esc(t("log"))}</summary><pre id="log"></pre></details>`;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// EveryMesh: console command "uf2\r\n". Meshtastic/MeshCore/Adafruit core:
// open at 1200 baud and drop DTR ("1200-baud touch"). Either makes the board
// reset into the UF2 bootloader and disappear from the port.
async function rebootToBootloader(port, ui) {
  let gone = false;
  try {
    await port.open({ baudRate: 115200 });
    await port.setSignals({ dataTerminalReady: true, requestToSend: false }).catch(() => {});
    const w = port.writable.getWriter();
    await w.write(new TextEncoder().encode("\r\nuf2\r\n"));
    w.releaseLock();
    ui.log("sent: uf2");
    await sleep(400);
  } catch (e) {
    ui.log(`uf2 command: ${e.message || e}`);
  }
  try { await port.close(); } catch { gone = true; }
  await sleep(300);
  try {
    await port.open({ baudRate: 1200 });
    await port.setSignals({ dataTerminalReady: true }).catch(() => {});
    await sleep(100);
    await port.setSignals({ dataTerminalReady: false }).catch(() => {});
    await sleep(100);
    await port.close();
    ui.log("1200-baud touch done");
  } catch (e) {
    // The port vanished after the uf2 command: the board already rebooted.
    ui.log(`1200-baud touch: ${e.message || e}`);
    gone = true;
  }
  return gone;
}

function wireUf2() {
  $("#reboot").addEventListener("click", async () => {
    const ui = makeUi();
    const btn = $("#reboot");
    btn.disabled = true;
    state.busy = true;
    try {
      ui.status(t("stepConnect"));
      const port = await navigator.serial.requestPort();
      const gone = await rebootToBootloader(port, ui);
      ui.status(gone ? t("rebootGone") : t("rebootSent"), "ok");
    } catch (e) {
      if (e?.name === "NotFoundError") ui.status("");
      else ui.status(t("failed", { error: e?.message || e }), "err");
    } finally {
      state.busy = false;
      btn.disabled = false;
    }
  });
}

// ---------------------------------------------------------------- init

async function init() {
  for (const b of document.querySelectorAll("[data-lang]")) b.addEventListener("click", () => setLang(b.dataset.lang));
  $("#search").addEventListener("input", (e) => {
    state.query = e.target.value.trim();
    renderList();
  });
  $("#board-list").addEventListener("click", (e) => {
    const btn = e.target.closest(".board");
    if (btn) select(btn.dataset.id);
  });
  renderStatic();
  renderPanel();
  try {
    const res = await fetch(MANIFEST_URL, { cache: "no-cache" });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    state.manifest = await res.json();
  } catch (e) {
    state.error = e.message || String(e);
  }
  const want = decodeURIComponent(location.hash.slice(1)) || new URLSearchParams(location.search).get("board");
  if (state.manifest?.boards.some((b) => b.id === want)) state.selected = want;
  renderStatic();
  renderList();
  renderPanel();
}

init();
