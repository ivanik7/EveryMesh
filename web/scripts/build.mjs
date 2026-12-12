#!/usr/bin/env node
// Copy the static site (web/src) and the pinned esptool-js browser bundle into
// <out> (default web/dist). No bundler: the site is plain ES modules.
//   npm ci && node scripts/build.mjs [out]
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const web = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const out = resolve(process.argv[2] || join(web, "dist"));
const esptool = join(web, "node_modules", "esptool-js");
const version = JSON.parse(readFileSync(join(esptool, "package.json"), "utf8")).version;

rmSync(out, { recursive: true, force: true });
mkdirSync(join(out, "vendor"), { recursive: true });
cpSync(join(web, "src"), out, { recursive: true });
// bundle.js inlines pako and atob-lite: one same-origin file, no import map.
cpSync(join(esptool, "bundle.js"), join(out, "vendor", "esptool-js.js"));
cpSync(join(esptool, "LICENSE"), join(out, "vendor", "esptool-js.LICENSE"));
writeFileSync(join(out, "vendor", "VERSIONS"), `esptool-js ${version}\n`);
writeFileSync(join(out, ".nojekyll"), "");
console.log(`site -> ${out} (esptool-js ${version})`);
