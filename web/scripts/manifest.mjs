#!/usr/bin/env node
// Lay out firmware files next to the site and write firmware/manifest.json.
//
//   node web/scripts/manifest.mjs --artifacts <dir> --site <dir> [--boards web/boards.json]
//        [--repo owner/name] [--commit sha] [--version v1.2-3-gabc] [--tag v1.2]
//        [--run-id 123] [--branch main] [--date ISO]
//
// <dir> is scanned recursively (actions/download-artifact puts every artifact
// in its own folder). Recognised files:
//   everymesh-<id>-app-0x10000.bin  ESP app image (chip read from the image header)
//   everymesh-<id>-full.bin         ESP merged image for 0x0
//   everymesh-<id>.uf2              nRF52 UF2 (base address and family read from block 0)
//   everymesh-<id>-<variant>.uf2    extra build of <id> (<variant> listed in boards.json)
//   everymesh-<id>.bin              anything else: download only
//   everymesh-android.apk           the Android app
// .elf files are not published (too big, debug only; they stay in the CI run).
// Files are copied to <site>/firmware/<id>/; the manifest paths are relative
// to <site>/firmware/. No dependencies, Node >= 18.

import { createHash } from "node:crypto";
import { copyFileSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const args = parseArgs(process.argv.slice(2));
if (!args.artifacts || !args.site) {
  console.error("usage: manifest.mjs --artifacts <dir> --site <dir> [--boards boards.json] [--repo o/r] [--commit sha] [--version v] [--tag t] [--run-id n] [--branch b] [--date iso]");
  process.exit(2);
}
const here = dirname(fileURLToPath(import.meta.url));
const meta = JSON.parse(readFileSync(args.boards || join(here, "..", "boards.json"), "utf8"));
const outDir = resolve(args.site, "firmware");
mkdirSync(outDir, { recursive: true });

// ESP image header chip_id (esp_image_header_t, offset 12) -> family.
const ESP_CHIP_IDS = { 0: "esp32", 2: "esp32s2", 5: "esp32c3", 9: "esp32s3", 12: "esp32c2", 13: "esp32c6", 16: "esp32h2", 18: "esp32p4", 23: "esp32c5" };
const ESP_FLASH_SIZES = ["1MB", "2MB", "4MB", "8MB", "16MB", "32MB", "64MB", "128MB"];
const UF2_FAMILIES = { 0xada52840: "nrf52840", 0x1b57745f: "nrf52833" };

const TOKENS = { heltec: "Heltec", lilygo: "LilyGO", ttgo: "TTGO", rak: "RAK", seeed: "Seeed", xiao: "XIAO", wio: "Wio", tbeam: "T-Beam", diy: "DIY", promicro: "Pro Micro", lora: "LoRa", wifi: "WiFi", kit: "Kit" };
const VENDORS = { heltec: "Heltec", lilygo: "LilyGO", ttgo: "LilyGO", t: "LilyGO", rak: "RAKwireless", seeed: "Seeed", xiao: "Seeed", wio: "Seeed", elecrow: "Elecrow", thinknode: "Elecrow", station: "B&Q Consulting" };

const boards = new Map();
let android = null;

for (const file of walk(resolve(args.artifacts))) {
  const name = basename(file);
  if (!name.startsWith("everymesh-")) continue;
  const stem = name.slice("everymesh-".length);
  let m;
  if (name === "everymesh-android.apk") {
    android = publish(file, "android");
  } else if ((m = stem.match(/^(.+)-app-0x([0-9a-f]+)\.bin$/i))) {
    const b = board(m[1]);
    const f = publish(file, m[1]);
    f.offset = parseInt(m[2], 16);
    Object.assign(f, espHeader(file));
    b.files.app = f;
    b.detected = f.family || b.detected;
  } else if ((m = stem.match(/^(.+)-full\.bin$/))) {
    const f = publish(file, m[1]);
    f.offset = 0;
    board(m[1]).files.full = f;
  } else if ((m = stem.match(/^(.+)\.uf2$/))) {
    let id = m[1];
    let variant = null;
    for (const v of Object.keys(meta.variants || {})) {
      if (id.endsWith("-" + v)) {
        variant = v;
        id = id.slice(0, -v.length - 1);
      }
    }
    const f = publish(file, id);
    Object.assign(f, uf2Header(file));
    const b = board(id);
    if (variant) (b.variants[variant] ||= {}).uf2 = f;
    else b.files.uf2 = f;
    b.detected = f.family || b.detected;
  } else if ((m = stem.match(/^(.+)\.(bin|hex)$/))) {
    board(m[1]).files.bin = publish(file, m[1]);
  }
}

const list = [...boards.values()]
  .filter((b) => Object.keys(b.files).length || Object.keys(b.variants).length)
  .map(finish)
  .sort((a, b) => (meta.families[a.family]?.order ?? 99) - (meta.families[b.family]?.order ?? 99) || a.name.localeCompare(b.name));

if (!list.length) {
  console.error(`no firmware files found under ${args.artifacts}`);
  process.exit(1);
}

const repo = args.repo || process.env.GITHUB_REPOSITORY || "ivanik7/EveryMesh";
const commit = args.commit || process.env.GITHUB_SHA || null;
const runId = args["run-id"] || null;
const manifest = {
  schema: 1,
  generated: new Date().toISOString(),
  build: {
    repo,
    repoUrl: `https://github.com/${repo}`,
    version: args.version || (commit ? commit.slice(0, 7) : "dev"),
    tag: args.tag || null,
    commit,
    commitUrl: commit ? `https://github.com/${repo}/commit/${commit}` : null,
    releaseUrl: args.tag ? `https://github.com/${repo}/releases/tag/${args.tag}` : `https://github.com/${repo}/releases`,
    runId,
    runUrl: runId ? `https://github.com/${repo}/actions/runs/${runId}` : null,
    branch: args.branch || null,
    date: args.date || null,
  },
  families: meta.families,
  variants: meta.variants || {},
  android,
  boards: list,
};
writeFileSync(join(outDir, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
console.log(`manifest: ${list.length} boards -> ${join(outDir, "manifest.json")}`);
for (const b of list) console.log(`  ${b.family.padEnd(9)} ${b.id.padEnd(28)} ${Object.keys(b.files).join(",")}${b.known ? "" : "  (not in boards.json)"}`);

// ---------------------------------------------------------------------------

function board(id) {
  if (!boards.has(id)) boards.set(id, { id, files: {}, variants: {}, detected: null });
  return boards.get(id);
}

function finish(b) {
  const m = meta.boards[b.id];
  let family = m?.family || b.detected;
  if (!family) family = b.files.uf2 ? "nrf52840" : b.files.app || b.files.full ? guessEspFamily(b.id) : "other";
  if (!meta.families[family]) family = "other";
  if (b.detected && m?.family && b.detected !== m.family) {
    console.warn(`warning: ${b.id}: boards.json says ${m.family}, the image says ${b.detected}`);
  }
  const fam = meta.families[family];
  return {
    id: b.id,
    name: m?.name || nameFromId(b.id),
    vendor: m?.vendor ?? vendorFromId(b.id),
    family,
    kind: fam.kind,
    verified: m?.verified ?? false,
    known: !!m,
    bootloader: m?.bootloader || fam.bootloader,
    aliases: m?.aliases || [],
    notes: m?.notes || null,
    files: b.files,
    variants: b.variants,
  };
}

function publish(src, id) {
  const dir = join(outDir, id);
  mkdirSync(dir, { recursive: true });
  const name = basename(src);
  copyFileSync(src, join(dir, name));
  const data = readFileSync(src);
  return {
    path: `${id}/${name}`,
    name,
    size: data.length,
    sha256: createHash("sha256").update(data).digest("hex"),
  };
}

function espHeader(file) {
  const h = readFileSync(file).subarray(0, 24);
  if (h.length < 24 || h[0] !== 0xe9) return {};
  const chipId = h[12] | (h[13] << 8);
  return {
    family: ESP_CHIP_IDS[chipId] || null,
    flashSize: ESP_FLASH_SIZES[h[3] >> 4] || null,
  };
}

function uf2Header(file) {
  const h = readFileSync(file).subarray(0, 32);
  if (h.length < 32 || h.readUInt32LE(0) !== 0x0a324655 || h.readUInt32LE(4) !== 0x9e5d5157) return {};
  const flags = h.readUInt32LE(8);
  const familyId = flags & 0x2000 ? h.readUInt32LE(28) : null;
  return {
    base: "0x" + h.readUInt32LE(12).toString(16),
    familyId: familyId === null ? null : "0x" + familyId.toString(16),
    family: familyId === null ? null : UF2_FAMILIES[familyId] || null,
  };
}

function guessEspFamily(id) {
  const s = id.toLowerCase();
  for (const f of ["esp32s3", "esp32c3", "esp32c6"]) if (s.replace(/-/g, "").includes(f)) return f;
  return "esp32";
}

function nameFromId(id) {
  return id
    .split("-")
    .map((t) => {
      if (TOKENS[t]) return TOKENS[t];
      if (/^esp32s3$/.test(t)) return "ESP32-S3";
      if (/^esp32/.test(t) || /^(sx|rak|nrf)\d/.test(t) || /^[a-z]\d+[a-z]?$/.test(t)) return t.toUpperCase().replace(/^NRF/, "nRF");
      return t.charAt(0).toUpperCase() + t.slice(1);
    })
    .join(" ");
}

function vendorFromId(id) {
  const first = id.split("-")[0].replace(/\d+$/, "");
  return VENDORS[first] || "";
}

function* walk(dir) {
  for (const e of readdirSync(dir).sort()) {
    const p = join(dir, e);
    const st = statSync(p);
    if (st.isDirectory()) yield* walk(p);
    else if (st.isFile()) yield p;
  }
}

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    if (!argv[i].startsWith("--")) continue;
    const k = argv[i].slice(2);
    const v = i + 1 < argv.length && !argv[i + 1].startsWith("--") ? argv[++i] : "true";
    out[k] = v;
  }
  return out;
}
