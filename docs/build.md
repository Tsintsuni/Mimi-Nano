# Mimi Nano - Build Guide

Everything needed to rebuild the four core modules and the Godot Web/PWA
export from a clean checkout. Pinned versions live in `AGENTS.md` and
`native/web/core_sources.json`; update those files if a tool version changes.

## 1. Toolchain

| Tool | Version | Path used here |
| --- | --- | --- |
| Godot (editor/console build) | 4.8.stable | `E:\Godot\Godot_v4.8-stable_win64_console.exe` |
| Godot Web export templates | 4.8.stable | `%APPDATA%\Godot\export_templates\4.8.stable\{version.txt,web_debug.zip,web_release.zip,web_nothreads_debug.zip,web_nothreads_release.zip}` |
| Node.js | 22.x (v22.23.5 tested) | `node` on PATH |
| npm | 10.x | `npm` on PATH |
| Python (icons only) | 3.13 | `python` on PATH |
| Microsoft Edge (Playwright target) | installed | `C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe` |
| WSL Ubuntu | 20.04+ | `wsl -d Ubuntu` |
| Emscripten (emsdk) | 3.1.46 | `~/emsdk` in WSL |
| CMake (mGBA only) | 3.31.5 | `~/tools/cmake-3.31.5-linux-x86_64/bin` in WSL |
| Android platform-tools (adb) | SDK | `C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe` |

One-time template setup (already done on the dev machine): extract the
official `Godot_v4.8-stable_export_templates.tpz` and copy `version.txt` and
every `web_*.zip` into `%APPDATA%\Godot\export_templates\4.8.stable`. Do not
delete the Windows templates already there.

One-time WSL setup:

```powershell
wsl -d Ubuntu -- bash -lc "test -d ~/emsdk || git clone https://github.com/emscripten-core/emsdk.git ~/emsdk"
wsl -d Ubuntu -- bash -lc "cd ~/emsdk && ./emsdk install 3.1.46 && ./emsdk activate 3.1.46"
wsl -d Ubuntu -- bash -lc "source ~/emsdk/emsdk_env.sh >/dev/null 2>&1 && emcc --version | head -1"
# cmake 3.31.5 linux-x86_64 unpacked at ~/tools/cmake-3.31.5-linux-x86_64
```

`npm install` at the repo root installs `playwright-core` (dev dependency,
used with the installed Edge; no browser download).

## 2. Build the core modules (WSL)

```powershell
wsl -d Ubuntu -- bash -lc "source ~/emsdk/emsdk_env.sh >/dev/null 2>&1 && cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"
```

`scripts/build_cores.sh` commands:

- `deps` - clone `https://github.com/libretro/{nestopia,snes9x,mgba,gambatte-libretro}`
  into `~/mimi-nano-build/src/<dir>`, `git reset --hard` to the commit pinned
  in `native/web/core_sources.json`, and apply `native/web/patches/<id>/*.patch`
  (idempotent: skips patches already applied).
- `core <id>` - build one core static library and link it with
  `native/web/web_host.cpp` into `build/cores/<id>.js` + `<id>.wasm` (plus
  `build/cores/package.json` `{"type":"commonjs"}` so Node `require()` works
  despite the repo's `"type":"module"`).
- `all` - `core` for nestopia, snes9x, mgba, gambatte.
- `clean [id|all]` - remove generated modules (and core object dirs).

Notes:

- The script refuses any `emcc` that is not 3.1.46. Do not add `-pthread`,
  asyncify or WasmFS.
- mGBA is configured with `emcmake cmake` (`-DBUILD_LIBRETRO=ON
  -DLIBRETRO_STATIC=ON -DM_CORE_GBA=ON -DM_CORE_GB=ON -DUSE_LUA=OFF ...`,
  patch `mgba/0001-emscripten-no-pthreads.patch` turns off pthreads).
- Nestopia/Snes9x/Gambatte use `emmake make` with the patched Emscripten
  platform block (see `native/web/patches/` and `docs/third_party.md`).
- A clean rebuild deletes `~/mimi-nano-build` and `build/cores`, then runs
  `build_cores.sh all` again; the script re-clones and re-applies patches.
- Node smoke tests (`tests/web/node/`) load the same modules and verify all
  four cores without a browser.

## 3. Export the Web/PWA build (Windows)

```powershell
powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1
```

What it does:

1. `godot --headless --path . --import`
2. Removes `build/web` and runs `--export-release "Web" "build\web\index.html"`.
3. Runs `node scripts/post_export.mjs`, which copies `web/mimi_bridge.js`,
   `web/mimi_worker.js`, `web/mimi.css`, `web/offline.html`, `web/icons/*` and
   `build/cores/*` into `build/web`, patches `manifest.json`, and rewrites the
   generated service worker (`CACHED_FILES` gets the full precache list
   including `index.wasm`, `index.pck` and all core modules; `CACHEABLE_FILES`
   is emptied; navigation lookups fall back to `cache.match("index.html")`).
   Pass `-AllowMissingCores` only for UI-only work.

Serve locally:

```powershell
node scripts/serve.mjs 8060 build/web
# http://localhost:8060/  (add ?mimi_debug=1 for the developer overlay,
#                         ?mimi_test=1 for window.__mimiTest)
```

`serve.mjs` sends `Cache-Control: no-store`, the right MIME types
(`application/wasm` for `.wasm`, `application/octet-stream` for `.pck`) and
**no** COOP/COEP headers (the single-threaded build does not need them).

## 3b. Publish to GitHub Pages (licenses + corresponding source)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\deploy_pages.ps1
```

`deploy_pages.ps1` runs `export_web.ps1`, then `scripts/make_source_bundle.sh`
(WSL) to archive the committed repo tree plus the four pinned/patched core
source trees (no `.git`, no ROMs, no compiled cores) into
`build/source/mimi-nano-source-<short>.tar.gz`, writes `version.json`, copies
both into `build/web/source/` + `build/web/version.json`, adds `.nojekyll`,
checks that `build/web` contains no ROM/archive/log files and includes the
four core modules, then publishes only `build/web` on an orphan `gh-pages`
branch (force-pushed, one fresh deploy commit). Push `main` first (or use the
normal git flow) so `/source/` matches the online repo. The site lives at
`https://tsintsuni.github.io/Mimi-Nano/`.

License texts are refreshed from the pinned core checkouts with
`wsl -d Ubuntu -- bash scripts/refresh_licenses.sh`; `scripts/post_export.mjs`
copies `web/licenses.html` and `web/licenses/*.txt` into every build, adds
`lang="es-MX"` to `index.html` and serves `licenses/` from the PWA precache.

`docs/android-test.md` describes the real-phone checks; `scripts/test_all.ps1`
includes `touch_home.mjs` and `transport_flow.mjs` in the desktop sweep.

## 4. Tests

Run sequentially (suites share `user://`, ports or `build/`).

```powershell
# Headless GDScript suite (catalog, config, models, touch layout, localization)
& "E:\Godot\Godot_v4.8-stable_win64_console.exe" --headless --path . -s tests/run_tests.gd

# Node core smoke tests (all four; --require-all fails on missing ROMs)
node tests/web/node/make_gb_rom.mjs          # writes build/test_roms/synthetic_gb.gb (+ _sram.gb, _rtc.gb)
node tests/web/node/run_all.mjs --require-all
node tests/web/node/rtc_test.mjs             # RTC region accessors (Gambatte 8 B, mGBA 48 B)
node tests/web/node/cheat_test.mjs           # cheat_reset/cheat_set exports on Gambatte and mGBA
node tests/web/node/dump_core_options.mjs    # refresh tests/fixtures/core_options_en.json
python scripts/gen_core_options_i18n.py      # regenerate src/core/core_options_i18n.gd (es_MX table)

# Browser E2E on desktop Edge (needs build/web + build/test_roms)
node tests/e2e/pwa_smoke.mjs
node tests/e2e/slice_gb.mjs
node tests/e2e/library_flow.mjs
node tests/e2e/touch_flow.mjs
node tests/e2e/android_polish.mjs
node tests/e2e/error_flows.mjs
node tests/e2e/stress.mjs
node tests/e2e/media_settings.mjs
node tests/e2e/responsive_flow.mjs          # portrait/landscape responsive UI
node tests/e2e/touch_home.mjs                # Android-style Home gestures/sheet/es_MX
node tests/e2e/transport_flow.mjs            # hold FF/rewind + audio/video sync
node tests/e2e/features_flow.mjs             # RTC, quick resume, latency, per-game options, battery counters
node tests/e2e/library_portability.mjs       # library export/import ZIP
node tests/e2e/ui_redraw.mjs                 # on-demand UI redraws idle vs interacting
node tests/e2e/cheats_flow.mjs               # pause-menu cheats: add/toggle/import .cht/remove/persist
node tests/e2e/core_matrix.mjs --require-all
node tests/e2e/captures.mjs                 # writes build/screenshots/captures/*.png
```

Real-phone suites (need the moto g34 on USB with `adb forward tcp:9222
localabstract:chrome_devtools_remote` and the dev server reversed on 8060;
see `docs/android-test.md` for the prerequisites of each):

```powershell
node tests/e2e/phone_matrix.mjs              # fixtures, 30 s perf, full touch flow
node tests/e2e/phone_responsive.mjs          # portrait/landscape, rotation, keyboard
node tests/e2e/phone_shader.mjs              # set MIMI_PHONE_ORIENTATION=portrait|landscape
node tests/e2e/phone_controls.mjs            # Android Home + audio sync + transport hold
node tests/e2e/phone_battery.mjs             # worker wakeups + on-demand UI redraws/CPU, playing vs paused (wipes localhost:8060 data)
node tests/e2e/phone_cheats.mjs              # Trucos touch add/toggle, DocumentsUI .cht import, persistence
$env:MIMI_PHONE_URL = "https://tsintsuni.github.io/Mimi-Nano"  # Pages origin
node tests/e2e/phone_import_roms.mjs [--fresh]   # D:\ROM -> DocumentsUI picker
node tests/e2e/phone_roms.mjs                # boot all 103 imported titles
node tests/e2e/phone_installed.mjs           # WebAPK launcher + offline cold start
```

`phone_import_roms.mjs` supports `MIMI_IMPORT_SINGLE=0` to force multi-select
batches when the single-file fallback is unreliable on that DocumentsUI
build. `phone_installed.mjs` now targets the GitHub Pages WebAPK
(`org.chromium.webapk.a51174e7cb6ba3df4_v2`) and checks the permanent origin,
bottom navigation Home, transport dock and measured A/V sync.

`tests/e2e/phone_lib.mjs` reads `MIMI_PHONE_URL` (default
`http://localhost:8060`); for the HTTPS origin pass it to both the import and
browser scripts. The public PWA is served at
`https://tsintsuni.github.io/Mimi-Nano/` from `build/web` only; its source
archive is `source/mimi-nano-source-<short>.tar.gz` at the site root and
`version.json` records the deployed commit. Never commit or serve ROM files.

`scripts/test_all.ps1` runs the whole sweep in order and stops on the first
failure. Each E2E script starts its own `serve.mjs` on its own port
(`8071`..`8082`, override with `MIMI_E2E_PORT`), launches Edge via
`playwright-core` and uses a fresh browser context (isolated IndexedDB,
IDBFS and service worker cache). Expected errors from deliberate failure
tests are filtered per script; any other console/page error fails the test.

Optional environment variables:

- `MIMI_TEST_GB_ROM`, `MIMI_TEST_NES_ROM`, `MIMI_TEST_SNES_ROM`,
  `MIMI_TEST_GBA_ROM` - override local ROM fixtures (never commit ROMs).
- `MIMI_STRESS_CYCLES` - launch/exit cycles in `stress.mjs` (default 10).
- `MIMI_E2E_PORT` - override the server port for one E2E script.

## 5. Adding or updating a core commit (only within the four-core scope)

1. Build the new pinned commit in WSL, run `tests/web/node/run_all.mjs
   --require-all`, then update `commit` in `native/web/core_sources.json`.
2. If a patch no longer applies, refresh it under
   `native/web/patches/<id>/` and update `docs/third_party.md`.
3. Re-run `build_cores.sh all`, `export_web.ps1`, and `scripts/test_all.ps1`.
4. Record the change in `AGENTS.md`, `PLAN.md` and `docs/third_party.md`.

## 6. Regenerating PWA icons

```powershell
python scripts/make_icons.py
```

`icon.svg` at the project root is the single source of truth (512x512
orange checkerboard Mimi palette). `make_icons.py` parses its `<rect>`
elements and rasterizes `icon.png` (256) plus
`web/icons/icon_{144,180,192,512}.png` and `icon_maskable_512.png` with a
pure-stdlib PNG writer and box-filtered downscale. `web/.gdignore` was
removed so Godot imports the refreshed icons; `scripts/post_export.mjs`
points the manifest only at `icons/icon_{144,192,512}.png` and
`icons/icon_maskable_512.png` (Godot's own `index.*.png` copies are not in
the manifest) and precaches them in the service worker. Re-run
`scripts/export_web.ps1` after regenerating icons.
