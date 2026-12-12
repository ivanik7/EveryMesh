# Web flasher

https://ivanik7.github.io/EveryMesh/ — static site in `web/`, deployed by
`.github/workflows/pages.yml`. ESP boards are flashed from the browser over
Web Serial (esptool-js); nRF52840 boards get their `.uf2`, instructions for
the UF2 drive and a "reboot to bootloader" button.

## What the existing flashers do (and what we took)

**Meshtastic** (github.com/meshtastic/web-flasher, flasher.meshtastic.org;
Nuxt app):

* Device list from `api.meshtastic.org/resource/deviceHardware` with a
  bundled JSON fallback; per device: slug, display name, architecture,
  vendor tags, support tier, partition scheme. Picker = vendor/arch pills +
  text search; deep links `?device=`.
* Firmware from their own CDN (`release.meshtastic.org`, R2) with per-board
  JSON manifests (files, md5, sizes, partition offsets). Not from GitHub
  release URLs: those send no CORS headers.
* ESP via esptool-js: `Transport(port)`, `ESPLoader.main()`, `writeFlash`
  with `compress: true`, `flashMode/flashFreq: 'keep'`, progress from
  `reportProgress`. **Update** = app only at the app0 offset (0x10000),
  `eraseAll: false`; **full erase** = factory image at 0x0, `eraseAll: true`,
  with a "back up your keys" warning. RTS pulse to reset afterwards. A
  "1200 bps reset" button (open at 1200, close).
* nRF52: UF2 drag-and-drop. "Enter DFU" sends a Meshtastic admin message
  (works only from Meshtastic firmware), else double-tap RST. Text warns
  that the auto reboot after the copy looks like a failed transfer / eject.
  Bootloader updates write the file to the drive with the File System
  Access API.
* "Your browser does not support Web Serial … use Chrome or Edge".

**MeshCore** (github.com/meshcore-dev/flasher.meshcore.io; plain Vue, no
build): one static `config.json` with devices (maker, name, type
`esp32`/`nrf52`, firmware entries with file-name regexes per action
`flash-wipe`/`flash-update`/`download`); files proxied from GitHub releases
through their own origin (again CORS). ESP: esptool-js with
`flashSize/Mode/Freq: 'keep'`, address 0x0 for the merged "wipe" image else
0x10000, `after('hard_reset')`, "put the device in download mode" hint on
failure, "do not full-erase when updating, it deletes your identity". nRF:
Adafruit nrfutil **serial DFU** implemented in JS (1200-baud touch, then
SLIP/HCI packets of the DFU .zip); `.uf2` only as a download. "Chrome or
Edge on desktop"; Android through a WebUSB serial polyfill.

**Our choices**

* Same origin for firmware: the Pages workflow copies the CI artifacts into
  `firmware/` next to the site, so `fetch()` works without a proxy.
* One generated manifest (`firmware/manifest.json`) instead of a curated
  device API: built by scanning the artifact files, so a board added to
  `build.yml` shows up on the next deploy. `web/boards.json` only adds
  display names, vendor, notes, the instruction key and the verified flag.
* ESP modes as in both flashers: **Update** = `*-app-0x10000.bin` at
  0x10000 without erase (EveryMesh keeps its settings in other sectors);
  **Full install** = `*-full.bin` at 0x0 with `eraseAll`, behind a confirm.
  Flash params `keep` (our images already carry DIO/80 MHz/size).
  The detected chip must match the board's family (Meshtastic does not
  check this). The download is checked against the manifest's SHA-256
  (Meshtastic checks HTTP status only).
* nRF52840: UF2 only (no serial DFU: our images are UF2, and the stock
  Meshtastic bootloaders all offer the drive). The reboot button sends
  `uf2\r\n` (EveryMesh console) and then does the 1200-baud touch
  (Meshtastic / MeshCore / Adafruit core); double-tap RESET is the fallback.
  Board-specific `.uf2`: the page shows the base address read from the file
  (0x26000 = S140 6.1.1, 0x27000 = S140 7.3.0).
* Not done (yet): writing the UF2 to the drive via the File System Access
  API, Web Serial polyfill for Android, flash verify (MD5 after write).

## Layout

```
web/
  boards.json            hand-maintained metadata (families, boards, variants)
  package.json           one dependency: esptool-js (exact version, lockfile)
  scripts/build.mjs      src/ + node_modules/esptool-js/bundle.js -> <out>/
  scripts/manifest.mjs   artifacts -> <site>/firmware/<id>/ + manifest.json
  src/index.html, app.js, i18n.js (ru/en), style.css, favicon.svg
```

No bundler: the site is plain ES modules; esptool-js's `bundle.js` (pako
inlined) is copied to `vendor/esptool-js.js` and imported only when an ESP
board is flashed.

Board ids come from the file names:

| File | Meaning |
|---|---|
| `everymesh-<id>-app-0x10000.bin` | ESP app; chip read from the image header (`chip_id`) |
| `everymesh-<id>-full.bin` | ESP merged image for 0x0 |
| `everymesh-<id>.uf2` | nRF52 UF2; base address and family read from block 0 |
| `everymesh-<id>-<variant>.uf2` | extra build (variants in `boards.json`, e.g. `bringup`) |
| `everymesh-<id>.bin` | anything else: download only |
| `everymesh-android.apk` | the app, linked in the footer |

`.elf` files are not published. A board missing from `boards.json` gets a
name derived from its id, "unverified", and its family's generic
instructions.

## Deploy (`pages.yml`)

Runs after a successful **Build** of a push (or manual run) on `main` in
this repo, or by hand (`workflow_dispatch`, optional `run_id`; default = the
latest successful push build on main). It checks out the built commit,
builds the site, downloads that run's `everymesh-*` artifacts
(`actions/download-artifact` with `run-id` + token), writes the manifest
(version = `git describe --tags`, commit, run link, release tag if the
commit is tagged) and deploys with `upload-pages-artifact` /
`deploy-pages`. Repository setting needed once: Settings → Pages → Source:
**GitHub Actions**.

## Local test

```sh
cd web && npm ci
node scripts/build.mjs /tmp/site
node scripts/manifest.mjs --artifacts <dir with everymesh-* files> --site /tmp/site
python3 -m http.server -d /tmp/site 8000   # http://localhost:8000 (Web Serial needs localhost or HTTPS)
```
