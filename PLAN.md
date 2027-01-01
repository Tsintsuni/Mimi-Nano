# PLAN.md - Ordered Build Plan for Mimi Nano

This is the work checklist for `E:\Proyecto\mimi-nano`. Read `AGENTS.md`
first; it contains the rules, contracts and tool paths. This file tells you
what to do, in what order, and how to prove it is done.

How to use this file:

1. Find the first phase whose **Phase exit criteria** are not all checked.
2. Work through its tasks in order. Each task has one `- [x]` checkbox. Tick
   it only after its "Done when" check passes and you have pasted the command
   plus a one-line result into the **Progress log** at the bottom.
3. Never start a phase before the previous phase's exit criteria pass. Never
   do two tasks at once. Small steps, measured.
4. If a task reveals that `AGENTS.md` is wrong or incomplete, stop and tell
   the user (write it in `docs/QUESTIONS.md`). Do not silently improvise a
   different architecture. If the change is approved and affects a contract,
   update `AGENTS.md`, `PLAN.md` and `docs/architecture.md` together.
5. Work in small local commits (never push). Commit when a task or a coherent
   group of tasks is green.
6. Never modify `E:\Proyecto\mimi` (read-only reference).
7. Never commit ROMs, BIOS files, saves, states, `build/`, `.godot/`,
   `node_modules/`, or generated core modules (`build/cores/*.js|*.wasm`).
8. Always run tests sequentially: `godot` headless tests, Node tests, E2E
   tests one after another (they may share `user://`, ports or build files).

## Phase overview

| Phase | Goal | Exit evidence |
| --- | --- | --- |
| 0 | Toolchain ready | Godot 4.8 Web templates present, emsdk 3.1.46 works in WSL, phone reachable via adb |
| 1 | Skeleton app exports as an installable PWA, loads on desktop Edge and phone; persistence probes, audio unlock, debug overlay, test hook, Playwright smoke | `export_web.ps1` green; Edge + phone show app; `pwa_smoke.mjs` green; persistence + audio verified on phone |
| 2 | C++ libretro web host shim + Gambatte WASM module + Node core smoke test | `smoke_core.mjs` passes for Gambatte; module files exist in `build/cores/` |
| 3 | Worker + bridge + `WebHost` + Gambatte vertical slice on desktop and phone; Mimi frontend foundation ported; remaining three cores built and smoke-tested | slice E2E passes on all four cores; Node smoke passes all four; phone plays all four |
| 4 | Web library + import, Home, SRAM, save states, rewind, core options UI | Playwright E2E library/save/rewind/import flow green; headless model tests green |
| 5 | Touch-first gamepad, full pruned Settings, controller remap, shaders, Android/PWA polish, i18n audit | UI suites green; offline + install/update flows; en/es_MX captures fit |
| 6 | Hardening, performance on moto g34, docs/licenses, clean reproducible build scripts | 4-core matrix complete on phone; perf numbers recorded; fresh build works; docs complete |

---

# Phase 0 - Toolchain and environment

Goal: everything needed to build and test exists and is proven before writing
app code. Nothing in this phase changes app behavior.

## 0.1 Verify baseline tools and protected reference

- [x] **Verify baseline tools.** Record versions and paths.

```powershell
& "E:\Godot\Godot_v4.8-stable_win64_console.exe" --version
node --version
npm --version
python --version
git --version
Test-Path "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
Test-Path "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
$adb = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
& $adb devices -l
& $adb -s ZY32JL6FX5 shell getprop ro.product.model
& $adb -s ZY32JL6FX5 shell getprop ro.build.version.release
```

- If the phone says `unauthorized`, unlock it and accept the USB debugging
  prompt. If it says `offline`, reconnect USB and re-run `adb devices`.
- Record Mimi's status without changing anything:
  `git -C E:\Proyecto\mimi status --short` (untracked
  `native/thirdparty/godot-cpp/` is pre-existing).
- Done when: versions are pasted into the Progress log and the phone is
  listed as `device`.

## 0.2 Install Godot 4.8 Web export templates

- [x] **Install Web export templates.**

The directory `C:\Users\Laptop\AppData\Roaming\Godot\export_templates\4.8.stable`
currently has Windows templates but no `web_*.zip`. Do not delete existing
templates.

1. Check for an existing template archive or download the official
   Godot 4.8-stable export templates (`.tpz` is a ZIP). Verify the URL exists
   before downloading a large file:

```powershell
$dst = "C:\Users\Laptop\AppData\Roaming\Godot\export_templates\4.8.stable"
Get-ChildItem $dst | Select-Object Name, Length
curl.exe -I -L "https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz"
```

2. If the URL 404s, find the official Godot 4.8-stable download page or ask
   the user for the `.tpz` location. Do not use unofficial mirrors.
3. Extract only the needed files into the templates directory: `version.txt`
   and every `templates/web_*.zip` (expected names include `web_debug.zip`,
   `web_release.zip`, `web_nothreads_debug.zip`, `web_nothreads_release.zip`;
   the exact names are whatever the archive contains - list them).

```powershell
$tpz = "C:\Users\Laptop\AppData\Local\Temp\opencode\godot_export_templates.tpz"
$tmp = "C:\Users\Laptop\AppData\Local\Temp\opencode\tpz_extract"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
curl.exe -L -o $tpz "https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz"
tar.exe -xf $tpz -C $tmp
Get-ChildItem "$tmp\templates" | Select-Object Name, Length
Copy-Item "$tmp\templates\web_*.zip" $dst
# version.txt: only copy if identical or missing; compare first
Get-Content "$tmp\templates\version.txt"
```

- Done when: `Get-ChildItem $dst` lists the `web_*.zip` templates and the
  export in Phase 1.4 produces no "export templates not found" error.
  Record which exact template files were added.

## 0.3 Install Emscripten 3.1.46 in WSL Ubuntu

- [x] **Install emsdk 3.1.46.** Keep emsdk and core source/build trees under
  the WSL home (`~/emsdk`, `~/mimi-nano-build`), never under `/mnt/e`.

```powershell
wsl -d Ubuntu -- bash -lc "test -d ~/emsdk || git clone https://github.com/emscripten-core/emsdk.git ~/emsdk"
wsl -d Ubuntu -- bash -lc "cd ~/emsdk && ./emsdk install 3.1.46 && ./emsdk activate 3.1.46"
wsl -d Ubuntu -- bash -lc "source ~/emsdk/emsdk_env.sh >/dev/null 2>&1 && emcc --version | head -n 1 && em++ --version | head -n 1 && which emmake"
```

- Expected first line: `emcc (Emscripten gcc/clang-like replacement ...) 3.1.46 ...`.
- If `emsdk install` fails for missing system packages, capture the exact
  error in `docs/QUESTIONS.md` and ask the user before installing system
  packages with sudo.
- Do not change the pinned version. Any change needs a note in
  `AGENTS.md` and `docs/third_party.md`.
- Done when: `emcc --version` prints `3.1.46` inside WSL and the command is
  in the log.

## 0.4 Nano repo hygiene

- [x] **Prepare the Nano git repository.** If `E:\Proyecto\mimi-nano` is not a
  git repo yet, run `git init` there (never in `E:\Proyecto\mimi`). Create
  `.gitignore` (Phase 1.1) before the first commit. Do not commit anything
  from `E:\Proyecto\mimi` except the planned small source/assets copies
  (font + license, palette/theme code) in later phases; record the origin
  commit `a82bb13` in `docs/third_party.md`.

**Phase 0 exit criteria**

- [x] Godot 4.8 Web templates exist in `4.8.stable`.
- [x] emsdk 3.1.46 works in WSL.
- [x] Phone `ZY32JL6FX5` is visible to adb.
- [x] Nano is a git repo; Mimi is untouched.

---

# Phase 1 - Skeleton app, Web export, PWA baseline and phone smoke

Goal: a minimal Godot project exports to `build/web/`, serves locally, loads
on desktop Edge and on the phone through `adb reverse`, and proves the web
foundations we depend on: `JavaScriptBridge` calls, IDBFS `user://`
persistence, JS IndexedDB store, audio unlock, debug overlay, test hook and
Playwright harness.

Everything UI-wise in this phase is a temporary **probe screen**; it is
replaced by the real Mimi UI in Phase 3.

## 1.1 Repository basics

- [x] **Create `.gitignore` and `README.md` stub.**
  - `.gitignore` must ignore: `build/`, `.godot/`, `node_modules/`, `*.log`,
    `*.tmp`, `.DS_Store`, `Thumbs.db`, ROM/archive extensions
    (`*.nes`, `*.unf`, `*.sfc`, `*.smc`, `*.gb`, `*.gbc`, `*.gba`, `*.zip`,
    `*.7z`), and `docs/QUESTIONS.local.md` if you use one. Do NOT ignore
    `*.uid`, `*.import` or `export_presets.cfg` (Godot expects them tracked).
  - `README.md`: short description + "see AGENTS.md and PLAN.md".
  - Done when: `git status` shows only intended files.

## 1.2 Minimal `project.godot` and probe scene

- [x] **Create `project.godot`.** Start from Mimi's `project.godot`
  (`E:\Proyecto\mimi\project.godot`, read-only) but strip:
  - the `MCPRuntimeServer` autoload and any `addons/godot_mcp_toolkit`
    plugin entries (do not copy the addon at all);
  - `mimi_libretro.gdextension` references (none in Nano);
  - autoloads that do not exist yet in Nano (add them in Phase 3 as files
    are ported).
  Set: application name "Mimi Nano", main scene `res://src/ui/app.tscn`,
  renderer `gl_compatibility`, window size 1280x720, headless-friendly.
  Keep `config/features` matching Godot 4.8.
  - Done when: `& $godot --headless --path E:\Proyecto\mimi-nano --import`
    exits 0 with no script errors.

- [x] **Create probe `src/ui/app.gd` + `src/ui/app.tscn`.** A plain `Control`
  root with one `Label` showing:
  - the value returned by `MimiBridge.ping()` (only when
    `OS.has_feature("web")`; otherwise show `non-web`);
  - an IDBFS persistence probe: read `user://probe.json` counter, increment
    and write it, call `JavaScriptBridge.force_fs_sync()` (guarded), and show
    both the loaded and new value;
  - an IndexedDB probe: call a bridge round-trip (`putProbe`/`getProbe`) and
    show the result;
  - a "TAP ME" button that triggers an audible beep after the first tap
    (see 1.8).
  This temporary screen is replaced by the real App in Phase 3. Keep the
  code small and delete it when replaced.
  - Done when: runs headless (`--headless --path . --quit-after 5`?) with no
    parse errors. (Headless cannot exercise web calls; guard them.)

## 1.3 Icons and palette constants

- [x] **Create PWA icons.** Produce PNGs in `web/icons/`:
  `icon_144.png`, `icon_180.png`, `icon_192.png`, `icon_512.png`,
  `icon_maskable_512.png`. Simple pixel-art "N" or gamepad on an opaque ink
  background; maskable icon must keep artwork inside the central 80% safe
  zone (no transparent outer edges for maskable). Use a throwaway Godot
  script with `Image.create`/`save_png` or Python stdlib; do not commit the
  generator unless useful (`scripts/make_icons.gd` is fine to track).
  - Done when: files exist with those exact dimensions.

- [x] **Record palette colors for manifest/CSS.** Copy the 16 colors from
  `E:\Proyecto\mimi\src\theme\palette.gd` into `web/head_include.html`
  comments or `docs/architecture.md` so manifest `theme_color` (accent
  orange) and `background_color` (ink) match `MimiPalette`.

## 1.4 Web export preset

- [x] **Create a valid "Web" export preset in `export_presets.cfg`.**
  Opening the project once in the Godot 4.8 editor and adding a Web preset
  (Project > Export > Add > Web) writes valid option names. Then set:
  - `variant/thread_support = false` (single-threaded template)
  - `variant/extensions_support = false`
  - `export_path = "build/web/index.html"`
  - `export_filter = "all_resources"` with exclude filter for
    `addons/*,tests/*,docs/*,native/*,scripts/*,web/*,build/*,node_modules/*`
  - `html/canvas_resize_policy` so the canvas fills the window
  - `html/focus_canvas_on_start = true`
  - `progressive_web_app/enabled = true` with name "Mimi Nano", short_name
    "Mimi Nano", display standalone, orientation landscape, icons from
    `web/icons/` (sizes 144, 180, 192, 512 + maskable 512), theme/background
    colors from 1.3, `ensure_cross_origin_isolation_headers = false`
  - `html/head_include` pointing at `res://web/head_include.html` (verify in
    the generated `build/web/index.html` that custom markup actually landed
    in `<head>`; if Godot 4.8 expects inline text vs a path, follow what the
    editor wrote).
  - Exact option keys: trust the editor-generated file over memory.
  - Done when: a first `--export-release "Web" "build\web\index.html"` writes
    `index.html`, `index.js`, `index.wasm`, `index.pck` and PWA files
    (list the directory and paste names in the log).

## 1.5 HTML head include and CSS

- [x] **Create `web/head_include.html`.** Contents:
  - meta `viewport` with `width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover` (do not duplicate if Godot's template already prints one; check output);
  - meta `theme-color` with accent orange;
  - `<script src="mimi_bridge.js"></script>` so the bridge is loaded before Godot starts;
  - `<style>`:
    - `html, body { margin:0; padding:0; width:100%; height:100%; overflow:hidden; background:<ink>; overscroll-behavior:none; touch-action:none; -webkit-user-select:none; user-select:none; -webkit-touch-callout:none; -webkit-tap-highlight-color:transparent; }`
    - `canvas { touch-action:none; outline:none; }`
    - CSS custom properties or comments for `env(safe-area-inset-*)`.
  - Done when: `build/web/index.html` contains this CSS and the
    `mimi_bridge.js` script tag, and still links the generated manifest and
    service worker registration.

## 1.6 `web/mimi_bridge.js` probe version

- [x] **Create `window.MimiBridge` with the Phase 1 subset.**
  Plain classic script (no ES modules; served as static file, loaded in
  `<head>`). Must work in desktop Edge, Android Chrome and (for pure helpers)
  Node via `globalThis`.
  - `ping()` -> `"pong"`.
  - Query flags: `getQueryFlag(name)` reads `new URLSearchParams(location.search)`.
  - IndexedDB: open database `mimi-nano` version 1 with store `roms`
    (`keyPath: "id"`). Expose probe-only helpers now:
    `putProbe(value)` -> JSON string result, `getProbe()` -> string or null,
    and (for later phases, minimal now) `listRoms()` -> JSON string,
    `storageEstimate()` -> JSON `{usage, quota, persisted}`, `requestPersist()`.
  - Keep the DB helper functions generic (`_dbOpen()`, `_idbGet`, etc.) so
    later phases add methods without rewriting.
  - Done when: round-trip survives a page reload in Edge and phone.

## 1.7 Scripts: `serve.mjs`, `post_export.mjs`, `export_web.ps1`

- [x] **`scripts/serve.mjs`** (Node, no dependencies):
  - `node scripts/serve.mjs [port] [rootDir]`, defaults port `8060`, root
    `build/web`, bind `127.0.0.1` by default (`--host 0.0.0.0` optional).
  - MIME: `.html` text/html, `.js` text/javascript, `.mjs` text/javascript,
    `.wasm` application/wasm, `.json` application/json, `.png` image/png,
    `.svg` image/svg+xml, `.css` text/css, `.pck` application/octet-stream,
    `.ico` image/x-icon.
  - `Cache-Control: no-store` in dev; path traversal protection; 404 with
    plain text; no COOP/COEP headers (single-threaded build must not need
    them). Log the URL on start.
  - Done when: `Invoke-WebRequest http://127.0.0.1:8060/` returns 200 and
    `.wasm` gets `application/wasm`.

- [x] **`scripts/post_export.mjs`** (Node): after Godot export:
  - verify `build/web/index.html`, `index.js`, `index.wasm`, `index.pck`
    exist;
  - copy `web/mimi_bridge.js` (and later `mimi_worker.js`, `cores/*`, other
    `web/*.js`) into `build/web/`;
  - inspect the generated service worker file(s): read them, find the
    precache list, and add any runtime file missing from it (bridge, worker,
    cores). If the generated SW format is unexpected, fail loudly printing
    the relevant lines - do not silently skip. Update the SW version/cache
    name when entries change (or let Godot's build-name hash handle it; if
    Godot regenerates a fresh SW each export, only ensure entries exist).
  - verify manifest fields (`name`, `short_name`, `start_url`, `scope`,
    `display`, `icons`) and that required icons exist in `build/web/`.
  - print a summary of files/caches and exit non-zero on any failure.
  - Record in `docs/architecture.md` the exact generated file names/structure
    you observed (Godot 4.8), since later phases depend on it.
  - Done when: script exits 0 on a fresh export and fails when a required
    file is removed (test once by pointing it at an empty temp dir).

- [x] **`scripts/export_web.ps1`**:
  - `$ErrorActionPreference = "Stop"`; resolve project root from script path;
  - run `--headless --import`, then
    `--export-release "Web" "build\web\index.html"`, check `$LASTEXITCODE`;
  - run `node scripts/post_export.mjs` (and later the core-module presence
    check added in Phase 3);
  - print output sizes. Re-runnable and idempotent.
  - Done when: `powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1`
    succeeds from any working directory.

## 1.8 Audio unlock + beep on phone

- [x] **Add audio unlock listeners** in `mimi_bridge.js`: on first
  `pointerdown`/`touchend`/`keydown` (capture, once) run registered unlock
  callbacks and attempt to resume any `AudioContext` created by the page
  (expose `onAudioUnlock(cb)` internal list; keep it minimal for now).
- [x] **Probe Godot audio after first tap** on the phone with the "TAP ME"
  beep. Determine the working configuration for `AudioStreamGenerator` /
  `AudioStreamPlayer` on Chrome Android: test default playback type first,
  then `AudioStreamPlayer.playback_type = AudioStream.PLAYBACK_TYPE_STREAM`
  (1) and project setting `audio/general/default_playback_type.web = 1`
  (verified enum: DEFAULT=0, STREAM=1, SAMPLE=2). Record which one worked in
  `docs/architecture.md`.
- Done when: a beep is audible on the phone only after the first tap, and the
  working configuration is recorded.

## 1.9 Debug overlay, test hook and Playwright harness

- [x] **Bridge debug API** in `mimi_bridge.js`:
  - `setDebugState(jsonString)` stores parsed state; `getDebugState()` returns JSON;
  - `getJsMetrics()` -> JSON `{href, hidden: document.hidden, dpr: devicePixelRatio, viewport: [w,h], standalone: matchMedia('(display-mode: standalone)').matches}`;
  - when URL has `mimi_test=1`: create `window.__mimiTest = { snapshot() { ... } }`
    merging debug state + metrics (placeholder keys for now; final key list
    in AGENTS.md section 8.3);
  - `window.__mimiTest` must NOT exist without `mimi_test=1`.
- [x] **Debug overlay** in probe `app.gd`: when `?mimi_debug=1`, show a
  corner label with updated-once-per-second bridge debug state (core,
  startup state, frames, audio drops, last error). This label stays
  developer-only English; it is not user-facing UI.
- [x] **Playwright setup**: create `package.json`
  (`"private": true`, `"type": "module"`), install ONE dev dependency:
  `npm install --save-dev playwright-core` (no browser download; we use the
  installed Edge). Create `tests/e2e/lib.mjs` helpers:
  - `startServer(port, root)` spawns `scripts/serve.mjs`, waits for ready;
  - `launchEdge()` uses `chromium.launch({ executablePath: "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe", headless: true })`;
  - `newPage(browser, { mobile, baseUrl })`; collects console errors/page errors.
  - If `npm install` cannot reach the network, write the exact error in
    `docs/QUESTIONS.md` and ask the user.
- [x] **`tests/e2e/pwa_smoke.mjs`**: against `build/web`:
  - page loads, no console errors, title is set;
  - `MimiBridge.ping() === "pong"`;
  - without `mimi_test=1`, `window.__mimiTest` is undefined; with
    `?mimi_test=1&mimi_debug=1` it exists and `snapshot()` returns an object;
  - manifest `<link rel="manifest">` resolves 200 and parses with name/short_name/icons;
  - `navigator.serviceWorker.ready` resolves;
  - IDB probe write -> reload -> value still present;
  - IDBFS probe: wait for `user://probe.json` counter N, reload, assert
    counter N+1 (allow ~1 s after write for IDBFS flush; if flaky, make the
    probe wait for bridge flag `mimiProbeFlushed` or poll until the value is
    visible from a second page load - document the reliable method).
  - Run: `node tests/e2e/pwa_smoke.mjs`. Done when it exits 0.
- [x] **Add npm scripts** in `package.json`: `"serve": "node scripts/serve.mjs"`,
  `"test:e2e": "node tests/e2e/pwa_smoke.mjs"` (extended in later phases).

## 1.10 Desktop and phone verification

- [x] Desktop: run the export and E2E test; capture one Edge screenshot
  (Playwright `page.screenshot({ path: "build/screenshots/desktop_pwa.png" })`).
- [x] Phone: start server, `adb reverse tcp:8060 tcp:8060`, open
  `http://localhost:8060/?mimi_debug=1` in Chrome. Check: probe screen shows
  bridge ping + counter; tap beep works; reload keeps counter; debug overlay
  shows. Take screenshot to `build/screenshots/` using
  `cmd /c "adb ... exec-out screencap -p > build\screenshots\phone_pwa.png"`
  (use `cmd /c` redirection: PowerShell `>` corrupts binary PNGs).
- [x] Create `docs/android-test.md` with device data, commands, results and
  the unlock prerequisite note.
- Done when: phone shows the probe screen with working ping, persistence and
  sound, and screenshots exist (gitignored).

**Phase 1 exit criteria**

- [x] `scripts/export_web.ps1` produces `build/web/` with PWA manifest, SW
  and `mimi_bridge.js`, precache verified by `post_export.mjs`.
- [x] `tests/e2e/pwa_smoke.mjs` passes on desktop Edge.
- [x] Phone loads `http://localhost:8060/` via `adb reverse`; IDBFS probe
  and IndexedDB probe survive a reload; audio beep works after first tap;
  working audio configuration recorded.
- [x] Debug overlay visible with `?mimi_debug=1`; `__mimiTest.snapshot()`
  exists only with `?mimi_test=1`.
- [x] `docs/android-test.md` and Progress log updated.

---

# Phase 2 - C++ web host shim, Gambatte module and Node smoke test

Goal: prove the hardest native piece (libretro core compiled to WASM) in
isolation, tested from Node, before touching the browser or UI. One module =
our shim + one statically linked core.

## 2.1 Vendored header and core manifest

- [x] **Copy `libretro.h`.** Copy
  `E:\Proyecto\mimi\native\thirdparty\libretro\libretro.h` byte-for-byte to
  `native/web/libretro.h`. Never edit it. Record the sha256.
- [x] **Create `native/web/core_sources.json`** with four entries (id,
  upstream repo URL, pinned commit hash, license, build dir name). Fill the
  commit hashes when you first clone in 2.6; do not leave placeholders at
  the end of the phase. Suggested sources:
  - `nestopia`: `https://github.com/libretro/nestopia`
  - `snes9x`: `https://github.com/libretro/snes9x` (modern libretro repo;
    never snes9x2005/2010)
  - `mgba`: `https://github.com/libretro/mgba`
  - `gambatte`: `https://github.com/libretro/gambatte-libretro`
- [x] **Create `docs/third_party.md`** with a table (core, repo, commit,
  license file path, patches) and notes for Godot (MIT), Press Start 2P (OFL)
  and Mimi origin commit `a82bb13`. Keep it updated as facts are confirmed.

## 2.2 C API header `native/web/web_host.h`

- [x] **Write the header** declaring the C-linkage API from AGENTS.md section
  6.6, with short comments for ownership/lifetimes:
  - lifecycle: `mimi_core_init`, `mimi_core_deinit`, `mimi_core_load_rom`,
    `mimi_core_run`, `mimi_core_reset`;
  - input: `mimi_core_set_button`, `mimi_core_set_axis`,
    `mimi_core_clear_input`;
  - options: `mimi_core_set_option`, `mimi_core_get_option`,
    `mimi_core_notify_options_changed`, `mimi_core_get_options_json`;
  - info/state: `mimi_core_get_info_json`, `mimi_core_take_log_json`;
  - video: `mimi_core_frame_ptr`, `mimi_core_frame_width`,
    `mimi_core_frame_height`, `mimi_core_frame_serial`;
  - audio: `mimi_core_audio_ptr`, `mimi_core_audio_frames`,
    `mimi_core_audio_clear`, `mimi_core_audio_sample_rate`;
  - state/SRAM: `mimi_core_serialize_size`, `mimi_core_serialize`,
    `mimi_core_unserialize`, `mimi_core_sram_size`, `mimi_core_read_sram`,
    `mimi_core_write_sram`.
  - Document that returned `const char*` pointers are owned by the shim and
    valid until the next call of the same getter (JS must copy immediately
    with `UTF8ToString`). Document `mimi_core_get_info_json` fields exactly:
    `systemName`, `systemVersion`, `validExtensions`, `needFullpath`,
    `blockExtract`, `fps`, `sampleRate`, `baseWidth`, `baseHeight`,
    `maxWidth`, `maxHeight`, `aspectRatio`, `pixelFormat`,
    `supportsSerialize`, `supportsSaveRam`, `lastError`.
  - `mimi_core_take_log_json` returns a JSON array of strings (`[]` when
    empty) and clears the queue. Log lines for unsupported env commands are
    `UNSUPPORTED env=<n> core=<systemName>` emitted once per env command.

## 2.3 Host shim: lifecycle, environment dispatcher, files, options, logs

- [x] **Implement the core of `native/web/web_host.cpp`.** Reference
  (read-only): `E:\Proyecto\mimi\native\src\environment_dispatch.cpp`,
  `libretro_host.cpp`, `input/input_bridge.*`. Requirements:
  - All state in one static/global host struct (one core per module).
  - Create MEMFS directories at init: `/user`, `/user/system`, `/user/save`
    with `mkdir` from `<sys/stat.h>` (MEMFS is active because the module is
    linked with `-sFORCE_FILESYSTEM=1`); confirm the directories exist before
    returning path strings.
  - Environment callback (`retro_environment_t`) switches on
    `cmd & ~RETRO_ENVIRONMENT_EXPERIMENTAL`. Handle at minimum:
    - `SET_ROTATION` (record or reject with false if unsupported; these
      cores should not rotate - if they request 90/270 handle or log),
    - `GET_OVERSCAN` (return false or write `true`; be consistent),
    - `GET_CAN_DUPE` (write `true`),
    - `SET_MESSAGE` (queue string), `SET_MESSAGE_EXT` (format
      `"%s: %s"`? keep target + message; queue string),
    - `SET_PERFORMANCE_LEVEL` (ignore/true only if acceptable - better
      return false and it is logged once; check what cores ask),
    - `GET_SYSTEM_DIRECTORY` -> `/user/system`, `GET_SAVE_DIRECTORY` ->
      `/user/save`, `GET_CORE_ASSETS_DIRECTORY` -> `/user`, `SET_PIXEL_FORMAT`
      (accept `0RGB1555`, `XRGB8888`, `RGB565`), `SET_INPUT_DESCRIPTORS`
      (true, no-op storage),
    - `GET_VARIABLE` (look up effective value: JS-set override else default),
      `GET_VARIABLE_UPDATE` (true once after variables changed, then false),
      `SET_VARIABLES` (v0: parse `{key, value}`-style array into definitions),
      `SET_CORE_OPTIONS` (v1), `SET_CORE_OPTIONS_INTL` (v1 localized),
      `SET_CORE_OPTIONS_V2` / `SET_CORE_OPTIONS_V2_INTL` (v2),
      `GET_CORE_OPTIONS_VERSION` (write `2`),
      `SET_CORE_OPTIONS_DISPLAY` and
      `SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK` (store/true, no-op),
    - `GET_LOG_INTERFACE` (write struct with log callback queueing lines),
    - `GET_INPUT_BITMASKS` (write `true`), `GET_LANGUAGE` (map locale:
      `es_MX` -> `RETRO_LANGUAGE_SPANISH`, otherwise `RETRO_LANGUAGE_ENGLISH`),
    - `GET_SAVE_DIRECTORY` etc. as above, `GET_VFS_INTERFACE` (return false
      unless a core requires it - record which cores ask),
    - `SET_HW_RENDER` -> **return false** and set lastError if requested.
  - Every other command: log once `UNSUPPORTED env=<n> core=<name>` and
    return `false`. Never return `true` without doing the work. Note:
    environment may be called before `retro_get_system_info`, so use a
    neutral core name until known, or defer the log line until name known
    (keep a set of logged command numbers; format with current name).
  - Option definitions must be stored in the same JSON shape Mimi's
    `LibretroHost` produces (`key`, `label`, `info`, `category_key`,
    `category_label`, `default`, `values: [{value, label}]`). Read
    `register_option_definitions` in
    `E:\Proyecto\mimi\native\src\libretro_host.cpp` for the exact shape and
    copy it. Sanitize values into a persistent vector/string builder.
  - Capture options requested via `GET_VARIABLE` from each core; log which
    option keys each core actually queries once per session (useful for
    debugging defaults).
- [x] **Implement lifecycle + C exports glue** (may be same file):
  `mimi_core_init()` calls `retro_set_environment` then `retro_init` and
  returns 1/0. Startup order for load: setters for video/audio/input AFTER
  `retro_init` (per Mimi's Mesen-safe order), then `retro_get_system_info`,
  then `retro_load_game`.
- Done when: `web_host.cpp` compiles under WSL with
  `em++ -std=c++17 -O2 -I native/web -fsyntax-only native/web/web_host.cpp`
  (syntax check only until linked with a core).

## 2.4 Host shim: video, audio, input

- [x] **Video conversion.** Reference:
  `E:\Proyecto\mimi\native\src\software_video.*` (pixel formats, pitch in
  pixels, opaque alpha guarantee). In the shim's `video_refresh` callback:
  - Convert any accepted pixel format to opaque RGBA8888 into a preallocated
    `std::vector<uint8_t>` buffer of `max_width * max_height * 4`
    (grow only in `retro_get_system_av_info`/`SET_GEOMETRY` before the run
    loop; cap to sane max e.g. 1024x1024 and fail gracefully if exceeded).
  - Handle `data == nullptr` (dupe frame): count presented frame serial; do
    not overwrite buffer; expose a flag `frame_is_dupe` if useful (worker
    needs to know whether to re-post; see AGENTS 6.4).
  - Update `frame_width`, `frame_height`; bump `frame_serial` on every new
    frame (non-null data) and also keep a `frames_presented` counter
    exposed in info/status. Ensure alpha byte = 255 in all conversions.
  - Respect libretro pitch (`pitch` bytes for XRGB8888/RGBA8888, usually
    `width*4`; for 16-bit formats pitch is bytes).
- [x] **Audio.** Reference `E:\Proyecto\mimi\native\src\audio\*` ring
  behavior. Simpler for single-thread worker: preallocated Int16 interleaved
  stereo ring/vector (e.g. 1 second at max 192 kHz = 192000 stereo frames *
  4 bytes ~768 KB, or cap 96000 if cores report 48k-96k; size from
  `sample_rate` at load/av_info). `audio_sample_batch(data, frames)`
  appends `frames` stereo Int16 pairs (handle overflow by dropping newest
  and counting dropped samples); `audio_sample(l, r)` appends one frame.
  Expose `audio_ptr()` (contiguous buffer; use a simple linear buffer that
  JS copies then calls `mimi_core_audio_clear()`, or ring with two segments;
  linear buffer + clear is easiest) and `audio_frames()`.
- [x] **Input.** Allocation-free atomics not needed (single thread): static
  array `buttons[8]` bitmask, `axes[8][2][2]` int16, pointer stubs
  optional. `input_state(port, device, index, id)`:
  - `RETRO_DEVICE_JOYPAD`: return bit for `id`; support
    `RETRO_DEVICE_ID_JOYPAD_MASK` by returning the full bitmask when
    `retro_input_state` `id == RETRO_DEVICE_ID_JOYPAD_MASK` and bitmask
    support was advertised;
  - `RETRO_DEVICE_ANALOG`: sticks/axes from `axes[]` (clamp);
  - pointers/other devices -> 0.
  - `input_poll` callback is a no-op.
  - Use `retro_set_controller_port_device(port, RETRO_DEVICE_JOYPAD)` for
    ports 0..7 after successful `retro_load_game`.
- [x] Size-guard test: a tiny standalone compile of the shim is enough in
  this phase; behavioral verification comes from Node smoke in 2.9.

## 2.5 Host shim: ROM loading, state/SRAM, info JSON

- [x] **ROM loading**: `mimi_core_load_rom(const uint8_t* data, size_t size,
  const char* ext)` writes bytes to MEMFS `/user/game.<ext>` using
  `fopen/fwrite` (or Emscripten FS), sets `retro_game_info { path =
  "/user/game.<ext>", data = size ? data : nullptr, size, meta = nullptr }`,
  and calls `retro_load_game`. If `system_info.need_fullpath` is true pass
  data nullptr but still write the file; if not need_fullpath pass both data
  and path (verify each core accepts; if a core rejects data+path, pass path
  only - document per-core finding in docs/core-matrix.md).
  - On load success call `retro_get_system_av_info`, allocate frame/audio
    buffers from geometry and timing (fallback 1024x512 frame if geometry
    invalid), return 1. On failure store `lastError` and return 0.
- [x] **Serialize / SRAM**: direct wrappers around `retro_serialize_size`,
  `retro_serialize`, `retro_unserialize`, plus SRAM via
  `retro_get_memory_data/size(RETRO_MEMORY_SAVE_RAM)` (for `sram_size`,
  `read_sram`, `write_sram`; write returns 0 if no save RAM or size
  mismatch; keep semantics documented). Also `mimi_core_reset` wraps
  `retro_reset`.
- [x] **Info JSON**: build in a static `std::string` (rebuilt on request):
  system name/version, valid extensions (from `retro_get_system_info`),
  fps/sample rate (from av_info), geometry, pixel format enum, booleans
  (`supportsSerialize = serialize_size > 0`, `supportsSaveRam = sram size >
  0`), `lastError`. Escape JSON strings with a tiny helper (quotes,
  backslashes, control chars).
- [x] **Log/message queues**: single mutex-free vector<string> for logs and
  messages (single worker thread; callbacks may be called on same thread
  only for these cores - if a core uses threads, do not enable pthreads so
  it cannot; document). `mimi_core_take_log_json` returns a JSON array and
  clears. Core `SET_MESSAGE` strings are also queued in logs or a separate
  field; keep both retrievable (a `messages` array in log JSON or separate
  `mimi_core_take_messages_json`; pick one and document in `web_host.h` and
  AGENTS if contract changes).
- Done when: syntax check passes; symbol list of intended exports exists in
  the source.

## 2.6 `scripts/build_cores.sh` (WSL)

- [x] **Write the build script** at `scripts/build_cores.sh` (LF line
  endings, executable bit not required when run with `bash`). Commands:
  - `bash scripts/build_cores.sh deps` - clone each core repo into
    `~/mimi-nano-build/src/<id>` if missing, `git fetch`, checkout the commit
    from `native/web/core_sources.json`; apply any `native/web/patches/<id>/*.patch`
    with `git apply --check` then `git apply` (idempotent: check
    `git apply --reverse --check` first). Print HEAD hashes.
  - `bash scripts/build_cores.sh core <id>` - `source ~/emsdk/emsdk_env.sh`,
    then in the core repo run
    `emmake make -f Makefile.libretro platform=emscripten -j"$(nproc)"`
    (inspect the repo's `Makefile.libretro` first; if there is no
    `platform=emscripten` block, copy the canonical pattern from
    `libretro/libretro-fceumm`'s Makefile as a tracked patch under
    `native/web/patches/<id>/`). Locate the produced core static library
    (expected `*_libretro_emscripten.bc` or `.a`), then link the module:

    ```bash
    em++ -std=c++17 -O2 \
      -I /mnt/e/Proyecto/mimi-nano/native/web \
      /mnt/e/Proyecto/mimi-nano/native/web/web_host.cpp \
      <core_lib> -o /mnt/e/Proyecto/mimi-nano/build/cores/<id>.js \
      -sMODULARIZE=1 -sEXPORT_NAME=createMimiCore \
      -sENVIRONMENT=worker,node,web \
      -sALLOW_MEMORY_GROWTH=1 -sFORCE_FILESYSTEM=1 -sINVOKE_RUN=0 --no-entry \
      -sEXPORTED_FUNCTIONS='["_malloc","_free", ...all _mimi_core_* exports...]' \
      -sEXPORTED_RUNTIME_METHODS='["ccall","cwrap","UTF8ToString","HEAPU8","HEAP16","HEAP32","FS"]'
    ```

    Verify exact flag spelling with `em++ --help` for 3.1.46 and keep the
    flags in the script (one place). Never add `-pthread`, asyncify or
    WasmFS. Make sure the shim's exported functions are marked
    `EMSCRIPTEN_KEEPALIVE` and listed in `EXPORTED_FUNCTIONS`.
  - `bash scripts/build_cores.sh all`, `clean <id>|all`. Print tool versions,
    output file sizes and exit non-zero with clear message on failure.
  - Note: a module produces `<id>.js` + `<id>.wasm` in `build/cores/`.
    Module loading in Node: `createMimiCore({ locateFile: (p) => path.join(coreDir, p) })`.
- Done when: `bash -n scripts/build_cores.sh` passes.

## 2.7 Build Gambatte

- [x] **Run `bash scripts/build_cores.sh deps` and
  `bash scripts/build_cores.sh core gambatte`.** Record Gambatte's commit and
  license file in `core_sources.json` and `docs/third_party.md`. Fix compile
  or link errors inside the shim; any change to a core tree must live in
  `native/web/patches/gambatte/`.
- Done when: `build/cores/gambatte.js` and `build/cores/gambatte.wasm` exist
  and sizes are recorded in the log.

## 2.8 Node fixtures and core smoke test

- [x] **`tests/web/node/make_gb_rom.mjs`**: port the synthetic GB ROM
  generator from `E:\Proyecto\mimi\tests\ui_touch_test.gd` (`_make_gb_rom`,
  around line 1039): 32 KiB ROM, entry point `00 C3 50 01`, Nintendo logo,
  title `MIMI E2E`, header checksum, program that rotates `BGP` to make
  visually distinct frames. Write `build/test_roms/synthetic_gb.gb`.
- [x] **`tests/web/node/smoke_core.mjs`**: generic Node smoke test.
  Usage: `node tests/web/node/smoke_core.mjs --core <id> --rom <path>`.
  - Loads `build/cores/<id>.js` via dynamic `import()`/`createRequire`,
    passes `locateFile`, awaits the factory.
  - Uses `module.ccall`/`cwrap` to call the C API; reads frame bytes via
    `module.HEAPU8.subarray(ptr, ptr + w*h*4)` copied immediately; reads
    audio via `HEAP16`/`HEAPU8` right after `mimi_core_audio_frames()`.
  - Flow: init -> options (leave defaults) -> load ROM -> info JSON ->
    run 600 frames (at least 120; 600 gives animation change and rewind
    coverage) -> checks:
    - `load ok`, systemName/version non-empty, fps in [50, 65], sampleRate
      >= 32000, width/height match the system bounds (GB 160x144;
      NES 256x240-ish; SNES 256/512 x 224/239; GBA 240x160 - assert
      width/height are within [128..512] and non-zero, and print them);
    - frame serial advances, at least 2 distinct frames (hash/compare bytes
      sampled), all pixels alpha == 255 (sample check over full buffer),
    - audio frames > 0 over the run and not all zero,
    - options JSON parses; if definitions array non-empty each has
      key/default/values; print count and keys (if a core reports zero
      definitions, print a clear `WARN no options` and fail only if that core
      was expected to expose options - investigate, do not hide),
    - serialize_size > 0; serialize -> size bytes -> unserialize(other
      snapshot after running more frames) -> run -> reserialize length
      plausible; `serialize_size` stable; invalid unserialize returns
      non-zero/0 as documented,
    - SRAM accessors: `sram_size` >= 0; if > 0 read/write round-trip on a
      copy (write back original afterwards) and restore state;
    - logs JSON parses; print any `UNSUPPORTED env=` lines (there should be
      none that break these cores; review each),
    - deinit returns and calling factory twice in separate processes works.
  - Exit code 0/1, print one-line summary `PASS <id> ...` / `FAIL <id> ...`.
  - `tests/web/node/run_all.mjs [--require-all]`: runs all four cores
    sequentially with ROMs from env vars or defaults:
    | Core | Env var | Default fixture |
    | --- | --- | --- |
    | gambatte | `MIMI_TEST_GB_ROM` | `build/test_roms/synthetic_gb.gb` |
    | mgba | `MIMI_TEST_GBA_ROM` | required |
    | nestopia | `MIMI_TEST_NES_ROM` | required |
    | snes9x | `MIMI_TEST_SNES_ROM` | required |
    With `--require-all` missing env ROMs fail; without it print `SKIP`.
- [x] **Run Gambatte smoke**:
  `node tests/web/node/smoke_core.mjs --core gambatte --rom build/test_roms/synthetic_gb.gb`.
  Paste summary + geometry + option count + state size in log.
- Done when: Gambatte smoke passes and the script is committed.

**Phase 2 exit criteria**

- [x] `native/web/web_host.cpp` + `web_host.h` + `libretro.h` exist, compile
  with emsdk 3.1.46, and document the full C API.
- [x] `scripts/build_cores.sh core gambatte` reproduces the module from a
  clean `~/mimi-nano-build`.
- [x] Gambatte Node smoke passes with real evidence in the log.
- [x] `core_sources.json` and `docs/third_party.md` have real commit hashes
  and license entries for Gambatte (others can stay unfilled until 3.7, but
  do not invent values).

---

# Phase 3 - Worker/bridge, WebHost, Gambatte vertical slice, frontend port and remaining cores

Goal: the browser runtime and GDScript facade work end to end with Gambatte
on desktop and phone, the real Mimi frontend foundation replaces the probe
screen, and all four cores build and pass Node + browser smoke tests.

## 3.1 `web/mimi_worker.js` and bridge session API

- [x] **Write `web/mimi_worker.js`** (classic worker) implementing AGENTS.md
  section 6.4 exactly:
  - `onmessage` handles `start`, `input_button`, `input_axis`,
    `clear_input`, `set_option`, `options_changed`, `set_paused`,
    `set_fast_forward`, `reset`, `serialize`, `unserialize`,
    `rewind_config`, `rewind_load`, `rewind_clear`, `rewind_thumbnail`,
    `flush_sram`, `stop`.
  - `start`: `importScripts(jsUrl)` (core JS path, e.g.
    `cores/gambatte.js` relative to worker URL; pass absolute URL to be
    safe), await `createMimiCore({ locateFile: (p) => wasmDir + p })`, call
    `mimi_core_init`, apply `options` via `mimi_core_set_option` before load,
    copy `romData` into WASM memory (`_malloc` + `HEAPU8.set` - re-read
    `Module.HEAPU8` after each call that can grow memory), call
    `mimi_core_load_rom(ptr, size, ext)` with NUL-terminated ext via
    `allocateUTF8`/`stringToUTF8` helper (verify with 3.1.46 runtime
    methods), free temp memory, optionally write SRAM via
    `mimi_core_write_sram` (from `sramData`), read info JSON
    (`UTF8ToString(ptr)` immediately), options JSON, post `started` with
    sampleRate, fps, geometry, systemName/version, options, capabilities,
    frame serial; on any failure post `start_error` with a useful message and
    stop running.
  - Pacing loop: `setTimeout` tick; run due frames using `performance.now()`
    deadlines per AGENTS 6.4 (normal max 2 per tick, fast-forward max 4,
    reset deadline if >250 ms behind, zero frames while paused; while paused
    still process messages, because message events run between timers).
  - After running frames in a tick: if a new frame was produced, copy
    `w*h*4` bytes from WASM (`HEAPU8.slice(...)`) and post `frame` once with
    transfer (skip dupe frames unless first/dimensions changed); collect
    audio frames (`mimi_core_audio_ptr`/`frames`, read Int16 pairs via
    `HEAP16` or `HEAPU8`), copy and `mimi_core_audio_clear()`, post `audio`
    when >= 512 stereo frames or at end of tick (not while paused); SRAM
    change check every 60 emulated frames and on pause edge/stop (compare
    size+bytes; post `sram` with transfer when changed); rewind capture in
    JS ring (raw state bytes obtained via `mimi_core_serialize_size` +
    `_malloc` buffer + `mimi_core_serialize` -> copy -> free; thumbnail
    downscale in JS from the latest RGBA frame to <= 120x68; entry shape per
    AGENTS 6.2; evict while over budget; capture on interval and pause edge
    if enabled and `serialize_size > 0`; post `rewind_entries` on changes).
  - `serialize` -> `state_data` with ArrayBuffer transfer; `unserialize`
    decode base64 (write a small decoder or use `atob` loop; test) then
    `mimi_core_unserialize`; reply `state_loaded {id, ok, error}`.
  - `rewind_thumbnail`: reply `rewind_thumbnail {frame, found, width,
    height, data}` (transfer buffer).
  - Catch runtime errors: post `error {message}`, mark session broken.
  - Log/messages: poll `mimi_core_take_log_json()` after start and
    periodically (e.g. once per second or when paused); send new entries as
    `log`/`message` (decide mapping: log lines -> `log`; core SET_MESSAGE
    lines -> `message`; document). `UNSUPPORTED env` lines must be visible
    in logs.
- [x] **Extend `web/mimi_bridge.js` with session + poll API.**
  Requirements:
  - All buffers stay JS-side; GDScript pulls. Freeze the exact API and
    write it into `docs/architecture.md` (and keep tests aligned):
    - `startSession(jsonString)` -> returns JSON `{ok, error?}`. JSON has
      `{core, romId, romName, romExt, options, sramB64, rewind:{enabled,
      budgetBytes, intervalFrames}, jsUrl?, wasmDir?}`. Bridge reads ROM
      ArrayBuffer from IndexedDB, base64-decodes SRAM, creates
      `new Worker("mimi_worker.js")`, posts `start` with transfers.
    - `stopSession()` -> terminates worker, clears queues/maps/timers,
      resets state.
    - `getSessionState()` -> JSON `{startupState:0|1|2, startupError,
      running, paused, fastForward, workerFrames, framesPresented,
      audioPushedFrames, audioDroppedFrames, audioQueuedFrames,
      sampleRate, fps, geometry:{base_width,base_height,max_width,
      max_height,aspect_ratio}, coreInfo:{name,version}, pendingOps,
      lastError, rewindEntries:[...], rewindTotalBytes,
      optionDefinitions:[...], optionsChangedCount}`.
    - Buffers:
      - `frameAvailable()` -> bool / or included in state; `takeFrame()` ->
        ArrayBuffer RGBA8 or null; `takeFrameMeta()` -> JSON
        `{width,height,serial}` (implement as pair so metadata matches the
        buffer: e.g. `takeFrame()` returns `{metaJson, buffer}`? JS object
        return would be JavaScriptObject; prefer two calls atomically:
        bridge stores latest unconsumed frame + meta; `getFrameMeta()`
        returns JSON; `takeFrameBuffer()` returns ArrayBuffer and clears
        pending frame; document that WebHost calls meta then buffer in the
        same call).
      - `takeAudio(maxFrames)` -> ArrayBuffer Int16 interleaved stereo (up to
        maxFrames, oldest first) or null when empty; `audioQueueInfo()` ->
        JSON `{frames, dropped}`.
      - state save results: `takeStateResult(id)`? Simpler: bridge stores
        `stateResults: Map(id, {ok, buffer?, error?})`; expose
        `stateResultInfo(id)` -> JSON `{ready, ok, bytes, error}` and
        `takeStateBuffer(id)` -> ArrayBuffer (deletes map entry). WebHost
        polls pending ids each frame.
      - rewind thumbnails: bridge caches `thumbnails: Map(frame,{w,h,buf})`;
        `thumbInfo(frame)` -> JSON `{cached, found, width, height}`;
        `takeThumbBuffer(frame)` -> ArrayBuffer (keeps cached? if taken,
        WebHost caches in GDScript; deleting on take is fine); worker
        requests via `command({type:"rewind_thumbnail", frame})`; `WebHost`
        only requests when missing and marks in-flight; bridge also
        exposes `thumbRequest(frame)` to post directly.
    - Events/logs: `pollSessionEvents()` -> JSON `{messages:[], logs:[],
      errors:[]}` drained from queues; bridge keeps logs capped (e.g. 200).
    - Commands: `sessionCommand(jsonString)` posts JSON object to worker
      (adds nothing; worker handles `set_paused`, `set_fast_forward`,
      `reset`, `rewind_load`, `rewind_clear`, `rewind_config`, `flush_sram`,
      `set_option`, `options_changed`, `clear_input`, `stop`); plus
      dedicated hot-path methods `inputButton(port, button, pressed)` and
      `inputAxis(port, stick, axis, value)` (send small messages directly).
      For `unserialize`/`serialize` WebHost passes the id; for unserialize
      data as base64 inside the JSON command.
    - Startup: worker posts `started` -> bridge sets startupState 1;
      `start_error` -> startupState 2 + startupError. A worker `error`
      message event or fatal `error` posts -> startupState 2 if not started,
      else `lastError` + error queue.
    - Audio queue cap: `sampleRate * 1.5` stereo frames; when full drop
      oldest and increment dropped counter. Frame slot: latest wins.
  - **Test-only helpers** when `mimi_test=1` on `window.__mimiTest`:
    `seedRom(base64, name)` (store record in IndexedDB, returns JSON
    `{id, ...}`), `writeSramBase64(b64)` (later Phase 4 if needed),
    `snapshot()` merging `getSessionState()`/getDebugState/JS metrics with
    the full key list from AGENTS 8.3. Keep all test-only paths gated so
    normal builds expose only `window.MimiBridge` (plus fetch nothing
    extra).
- Done when: `node --check web/mimi_bridge.js` and
  `node --check web/mimi_worker.js` pass; `docs/architecture.md` contains the
  exact bridge API table and worker message table.

## 3.2 GDScript `js_env.gd`, `web_bridge.gd`, `web_host.gd`

- [x] **`src/web/js_env.gd`** (RefCounted, static helpers): guarded access to
  `JavaScriptBridge` - `is_web()`, `bridge()` (returns JS interface or null),
  `call_bridge(method, args)` wrappers, `eval(js)`, `force_fs_sync()`. No
  `JavaScriptBridge` reference when `not OS.has_feature("web")` is executed
  (the identifier itself is safe in GDScript; just never call it outside web
  when the singleton is absent).
- [x] **`src/web/web_bridge.gd`**: typed wrappers around the exact JS API from
  3.1. JSON parse helpers return safe defaults when non-web. Buffer helpers:
  `buffer_to_bytes(js_value)` using `JavaScriptBridge.is_js_buffer` +
  `js_buffer_to_packed_byte_array`; `bytes_to_base64`/`base64_to_bytes` via
  `Marshalls.raw_to_base64` / `Marshalls.base64_to_raw` (verify these exist
  in 4.8 with a 5-line headless probe before relying on them; if not, write
  a small pure codec and test it).
- [x] **`src/web/web_host.gd`** (`class_name WebHost extends RefCounted`):
  implement the full contract in AGENTS.md section 6.2. Key points:
  - Core id mapping: accept catalog base names (`gambatte_libretro`, etc.)
    and full paths; map `gambatte_libretro` -> `gambatte`, etc. If
    `CoreCatalog` is not ported yet (it arrives in 3.5), keep a single private
    mapping helper `_core_module_id()` in `WebHost` with these four names and
    switch it to `CoreCatalog.core_id()` in task 3.5 (never leave two
    tables); unknown core returns `ERR_INVALID_PARAMETER`/failure startup
    state.
  - Start: build options dict (buffered `set_core_option` calls), SRAM read
    from `user://saves/<game_id>.srm` (base64), rewind config; call
    `MimiBridge.startSession(json)`; store game_id; startup state starts 0.
  - `get_startup_status()`: poll bridge session state; when new state is 1,
    cache core info, geometry, option definitions (and let SessionBridge
    write the cache file); return `{"state": int, "error": String}`.
  - `poll_video()`: check frame availability; `takeFrameMeta()` +
    `takeFrameBuffer()`; convert meta width/height/serial casts to int
    (JSON numbers parse as float); create `Image.create_from_data(w, h,
    false, Image.FORMAT_RGBA8, bytes)`; reuse `ImageTexture` when size
    matches (`texture.update(image)`), else create new; return texture or
    `null` when no new frame (SessionBridge keeps previous).
  - `pull_audio(max_frames)`: `takeAudio(max_frames)` -> bytes -> Int16
    pairs -> `Vector2(l / 32768.0, r / 32768.0)`; return empty when none.
  - Input: track last button/axis per port to avoid duplicate posts? (SessionBridge
    already diffs; still cheap to send.) `clear_input` posts clear.
  - Options: `set_core_option` buffers before start, posts after; live
    `notify_options_changed`; `start_option_probe` returns `ERR_UNAVAILABLE`
    with status state 2 error `option_probe_unsupported`.
  - Save/load state, rewind entries/thumbnails/load/clear, messages/logs/
    rumble, stubs - as AGENTS 6.2. `get_status()` builds a Dictionary with
    the same keys/typed values from bridge state plus local pending ops.
  - Non-web: every method safe; `start_session` returns `ERR_UNAVAILABLE`
    and startup status `{state:2, error:"web_bridge_unavailable"}` (so
    headless tests can instantiate it without crashing).
- [x] **`tests/web_host_test.gd`** (headless, non-web): core id mapping, JSON
  casts, base64 codec, option dict normalization, default status shape,
  `start_session` failure on non-web, `start_option_probe` return code,
  save/load error codes for missing files, rewind getters defaults.
- Done when: headless test passes and script compiles.

## 3.3 Vertical slice on desktop (Gambatte)

- [x] **Temporary slice screen.** Create `src/ui/slice_probe.gd/.tscn` (or
  code in App when URL has `?mimi_slice=1`) that:
  - on ready, if `mimi_test=1`, seeds `synthetic_gb.gb` via
    `window.__mimiTest.seedRom(base64, "synthetic_gb.gb")`? Careful: ROM
    bytes should come from Playwright, not GDScript. Give the slice screen a
    small JS-facing setup helper under `mimi_test`: Playwright calls
    `page.evaluate` with base64 of `build/test_roms/synthetic_gb.gb` to
    call `window.__mimiTest.seedRom(b64, name)`; slice screen then polls
    `MimiBridge.listRoms()` until it finds the game and starts it with
    `WebHost.start_session("gambatte_libretro", "rom://<id>", "<id>")`.
  - displays the polled frame in a `TextureRect` (window-resolution
    `GameSurface` style, aspect correct) and polls startup status until
    ready or failed;
  - plays audio: `AudioStreamPlayer` + `AudioStreamGenerator`(mix_rate =
    host sample rate, buffer_length 0.2 for web) + `playback_type` from the
    Phase 1.8 finding; each `_process`: `push_buffer(host.pull_audio(free))`;
  - pushes keyboard input (arrows -> D-pad, Z/X/A/S -> A/B/Start/Select,
    Enter -> Start, Shift -> Select; check `Controls` later) to
    `set_input_button`;
  - shows debug overlay metrics (fps, frames, audio queued/dropped, startup
    state).
- [x] **`tests/e2e/slice_gambatte.mjs`** (Playwright, uses `tests/e2e/lib.mjs`):
  opens `http://127.0.0.1:<port>/?mimi_test=1&mimi_debug=1&mimi_slice=1`,
  seeds ROM via evaluate, waits for startup state 1, asserts:
  - frames presented > 30 within 2 s and frame texture non-blank (debug state
    includes `frames_presented`, `frame_serial`, `video_w/h`);
  - audio pulled > 0; `audio_dropped` stays 0 (or document);
  - a held key (e.g. Start/A) changes worker `input_button` state (expose
    input readback in debug state) or changes the frame hash;
  - pause stops frame growth; resume continues;
  - `sessionCommand` serialize returns state bytes (size > 0); unserialize
    succeeds; rewind entries appear after ~2 s (interval 30 frames) and
    `rewind_load` succeeds;
  - stop clears state in bridge (state resets, no errors).
- Done when: test exits 0, console has no unexpected errors, paste summary
  into log.

## 3.4 Phone vertical slice (Gambatte) and AudioStreamGenerator finding

- [x] Add a minimal "PICK ROM" button on the slice screen that calls
  `MimiBridge.pickRomFile()` (a hidden `<input type="file">`; for the slice,
  a plain-file-only import is enough: classify by extension, hash, store
  record in IndexedDB, return metadata JSON). Push
  `build/test_roms/synthetic_gb.gb` to `/sdcard/Download/` with adb, pick it
  in Chrome, and start the slice.
- [x] Verify on the phone with `?mimi_debug=1&mimi_slice=1`: video correct
  aspect and colors, audible sound after first tap, fps ~60, pause/resume,
  rotation/back behavior notes. Capture a screenshot.
- [x] Resolve audio: `AudioStreamGenerator` with mix rate 44100/48000 on
  Chrome Android. If silent or crackling: test buffer_length 0.2-0.3,
  `AudioStreamPlayer.playback_type = AudioStreamPlayer.PLAYBACK_TYPE_STREAM`
  (int 1; verify enum constant name in 4.8), and the project setting
  `audio/general/default_playback_type.web` (default 1 stream per probe).
  Record the final configuration + evidence in `docs/architecture.md` and
  docs/android-test.md. Ask the user if multiple attempts fail.
- Done when: phone slice plays synthetic GB ROM with sound and input
  response (touch input for gameplay comes in Phase 5; use an OTG/USB
  keyboard or debug test buttons on the slice screen if available) and
  findings are documented.

## 3.5 Port the Mimi frontend foundation

Port the kept frontend from `E:\Proyecto\mimi` (read-only). Copy files
exactly, then edit imports/references in the same task so the project always
imports clean. Before deleting anything, grep for the symbol across `src/`.
Never copy: `addons/`, `native/` (except `libretro.h` already copied),
`mimi_libretro.gdextension`, or any file for dropped features.

- [x] **Copy theme, font, palette and core helpers.**
  - `assets/fonts/PressStart2P-Regular.ttf`, `PressStart2P-OFL.txt`,
    `assets/fonts/PressStart2P-Regular.ttf.import` (keep import settings).
  - `src/theme/palette.gd`, `src/theme/theme_factory.gd`.
  - `src/core/storage.gd`, `src/core/core_catalog.gd` (then edit, next
    task), `src/ui/models/game_key.gd`.
- [x] **Trim `src/core/core_catalog.gd` to the four cores.** Keep fields
  `id`, `name`, `base`, `systems`, `firmware`, `hw`, `save_states`, `rewind`,
  `cheats`, `disk_control` (all cheats/disk_control false, firmware none,
  hw empty). Entries:
  - `nestopia` / "Nestopia" / `nestopia_libretro` / `["NES"]` (NEW core -
    Mimi has no Nestopia; add it here)
  - `snes9x` / "Snes9x" / `snes9x_libretro` / `["SNES"]`
  - `mgba` / "mGBA" / `mgba_libretro` / `["Game Boy Advance"]` (Mimi also
    lists Game Boy for mGBA; trim to GBA only)
  - `gambatte` / "Gambatte" / `gambatte_libretro` / `["Game Boy"]`
  - `SYSTEM_DEFS`: "Game Boy" `["gb","gbc"]` -> `gambatte_libretro`;
    "Game Boy Advance" `["gba"]` -> `mgba_libretro`; "NES" `["nes","unf"]` ->
    `nestopia_libretro`; "SNES" `["sfc","smc"]` -> `snes9x_libretro`.
    `alternates: []` for all.
  - `SYSTEM_ORDER`: `["Game Boy", "Game Boy Advance", "NES", "SNES"]`.
  - `FOLDER_MAP`: only keys for these systems; drop `FIRMWARE` content
    (empty dict) and all unused helper functions (`get_core_retropad_overrides`
    etc. - grep callers first; if kept, return {}).
  - Keep helper functions used by Library/models (`core_base`, `find_core`,
    `has_core`, ...). Add `core_id(core_path) -> String` returning the module
    id for the four cores and `""` otherwise.
  - Tests: `tests/catalog_test.gd` (adapted) asserts 4 cores, 4 systems,
    mapping, extensions, no stray cores.
- [x] **Copy autoloads and i18n.** `src/autoload/{config,locale,controls,sfx,input_mode}.gd`,
  `src/i18n/strings.csv`. Edit them to remove dropped-feature defaults and
  references (`CoreManager`, `Artwork`, box art, firmware, addons, console
  cores, wav/wii, etc.). `Config` must keep unknown keys and validate
  defaults; add no new keys yet (Phase 5 adds touch/storage-related keys).
  `Locale` must keep the CSV-when-present / translation-resource fallback.
  Remove dropped keystrokes? `Controls` must still register `mimi_*` and
  `ui_*` actions; grep for removed actions (`mimi_rewind`, `mimi_fast_forward`
  can stay as hotkeys). Update `[autoload]` in `project.godot` for the
  autoloads that now exist; `Library` and `CoreOptions` are added in 3.6 /
  Phase 4 (do not add autoloads pointing to missing files).
- [x] **Copy kept pure models** into `src/ui/models/`:
  `controller_bindings.gd`, `flash_guard.gd`, `game_geometry.gd`,
  `keyboard_model.gd`, `nav_repeat.gd`, `recent_games.gd`,
  `favorite_games.gd`, `screen_fit.gd`, `shader_library.gd`, `text_fit.gd`.
  Edit `recent_games.gd`/`favorite_games.gd` only where they assume scanned
  filesystem paths (they must accept `rom://<id>` paths; validation of
  existence moves to Library). Grep each for preloads of dropped files.
  Also copy/adapt `tests/frontend_test.gd` pure-model sections for these
  (TokenFit, GameGeometry, ScreenFit, NavRepeat, ShaderLibrary, Recent/
  Favorite sanitize/dedupe/cap, Config round-trip, ControllerBindings
  catalog coverage) - drop tests for removed models.
- [x] **Copy App shell, models, theme wiring and player.**
  - `src/ui/app.gd/.tscn` (keep 480x270 SubViewport shell, `ScreenFit`,
    `GameSurface`, screen wipes, settings state restore; remove box-art
    layers/`Artwork`, `console_cores`, `addons`, `rom_folders`,
    `firmware_import`, `CoreManager`, `MCPRuntimeServer` references; stub
    `_show_settings` etc. until screens exist).
  - `src/ui/components/`: copy only what's needed now / used later:
    `card_button.gd`, `action_hints.gd`, `choice_row.gd`, `mimi_modal.gd`,
    `confirm_modal.gd`, `path_field.gd` (maybe unused on web; skip unless
    referenced), `virtual_keyboard.gd`, `pixel_backdrop.gd`,
    `screen_wipe.gd`, `option_row.gd`, `sfx_feedback.gd`, `touch_gamepad.gd`
    (temporary copy; rewritten in Phase 5), and the `.gdshader` files used
    by `game_post_process.gd`/`shader_library.gd`. Do NOT copy cheats/disc/
    players/screen_layout/wii/file_explorer/favorite_organizer/folder_icon.
    Remove box-art/art-layer code from `card_button.gd` (title cards only,
    opaque).
  - `src/ui/player/`: `player.gd/.tscn`, `session_bridge.gd`,
    `state_store.gd`, `pause_menu.gd`, `save_gallery.gd`,
    `rewind_carousel.gd`, `player_launch.gd/.tscn`, `game_post_process.gd`.
    Do NOT copy cemu/nonpdrm/dolphin-cheat stores.
  - **`SessionBridge`**: replace `LibretroHost` with `WebHost`; adapt
    `poll_video()` null handling (keep previous texture); remove
    `WorkerThreadPool` core-options cache tasks (call sync cache writer in
    `CoreOptions`); remove `RomResolver`, CIA/PS3/Vita/Cemu/NoNPDrm, BIOS,
    `CoreManager`, hardware backend plumbing (`set_preferred_hw_render`
    stays a no-op call), and `Library` calls that only existed for dropped
    features. Grep `SessionBridge` and `Player` for every removed symbol.
  - **`Player` / `PlayerLaunch`**: drop ZIP planning/add-on sync/disc logic;
    `rom://<id>` path is already extracted; launch starts session directly.
    Keep pause combo Start+Select, touch MENU, gallery/rewind hooks,
    `get_startup_status` polling, error modal on failure, `record_recent`
    at startup-ready (`Library` arrives in 4.3; stub call until then).
  - Keep the temporary slice probe reachable via `?mimi_slice=1` until the
    real launch flow works in Phase 4, then delete it.
- [x] **CoreOptions autoload (web version).** Copy
  `src/autoload/core_options.gd`, then:
  - remove `WorkQueue`/`WorkerThreadPool`/`start_option_probe` logic and
    native cache task; add cache read/write:
    - `user://cache/core_options/<core_id>.json` schema
      `{ "version": 1, "core": "<id>", "definitions": [...] }`.
    - `write_cache(core_id, definitions, force_fs_sync=true)` (atomic via
      `Storage`, validate before write, ignore write failures gracefully);
    - `read_cache(core_id) -> Array` (validate each definition: key,
      default, values array; ignore corrupt);
    - `get_definitions(core_id) -> Array` returns live host definitions if
      available else cache; overrides/apply functions use host API
      `set_core_option` before start; `apply_overrides(host, core_path)` and
      `recommended` options logic (none recommended by default).
  - `tests/core_options_test.gd`: cache schema validation, corrupt file
    handling, override merge/precedence, recommended-before-overrides order.
- Done when: `--headless --import` clean, `tests/run_tests.gd` (concatenating
  the adapted pure tests; create it now with a tiny test runner if Mimi's
  is tied to native) passes; the app boots to a placeholder Home screen
  with no script errors on desktop and phone. Paste counts in log.

## 3.6 Build remaining cores and pass Node smoke for all four

- [x] **Inspect each core's `Makefile.libretro`** for an Emscripten target.
  If missing, add a `platform=emscripten` block modeled on
  `libretro/libretro-fceumm` as a tracked patch under
  `native/web/patches/<id>/` and have `build_cores.sh` apply it. Record
  upstream commit hashes in `core_sources.json` + `docs/third_party.md`
  (with license name read from each repo's LICENSE/COPYING).
- [x] **Build Nestopia, Snes9x, mGBA**: `bash scripts/build_cores.sh all`.
  Confirm four pairs `build/cores/<id>.js` + `<id>.wasm` exist. Fix shim
  issues (options API versions cores use, env commands, pixel formats,
  `need_fullpath` behavior, audio sample rate) in the shim, not in core
  sources; core patches only if strictly required and documented.
- [x] **Prepare local test ROMs** (never commit): copy/extract one real ROM
  per system from `D:\ROM\...` into `build/test_roms/` (`.nes`, `.sfc`,
  `.gba`, plus the synthetic GB and optionally a real `.gb`). Note exact
  source paths in Progress log only, not in repo files. Confirm each file
  loads in Node smoke. (Test ROMs vary; if one fails in a core bug unrelated
  to shim, try another ROM from the same folder and record which file and
  hash was used in the local log; do not commit ROMs or their hashes if
  licensing is unclear - hashes are fine in local notes.)
- [x] **Run Node smoke for all four**:
  ```powershell
  $env:MIMI_TEST_NES_ROM = "build\test_roms\nes_test.nes"
  $env:MIMI_TEST_SNES_ROM = "build\test_roms\snes_test.sfc"
  $env:MIMI_TEST_GBA_ROM = "build\test_roms\gba_test.gba"
  node tests/web/node/run_all.mjs --require-all
  ```
  Fix failures. Paste the four `PASS` lines (geometry, sample rate, fps,
  options count, state size, audio frames) into the log.
- [x] **Update `scripts/export_web.ps1`** to hard-fail with a clear message
  (`run: wsl -d Ubuntu -- bash -lc "cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"`)
  if any of the four `<id>.js`/`<id>.wasm` is missing from `build/cores/`,
  and have `post_export.mjs` copy `build/cores/*` into `build/web/cores/`
  and add every copied file to the service worker precache + SW version.
  Also copy `web/mimi_worker.js`. Re-run export and `pwa_smoke.mjs`.
- Done when: four modules exist, Node smoke `--require-all` passes, export
  includes `cores/*` in SW precache.

## 3.7 Four-core browser slice and phone check

- [x] **Parameterize the slice E2E** (`tests/e2e/slice_gambatte.mjs` ->
  `tests/e2e/slice_all_cores.mjs` or loop inside): for each core, seed a ROM
  (synthetic GB for gambatte; local test ROMs for the others via Playwright
  `setInputFiles` or test-only `seedRom`), start session, assert startup
  ready, frames + distinct frame hashes, audio pulled > 0, input changes
  frame/readback, serialize/unserialize, rewind capture (if
  `serialize_size > 0`), stop, no console errors. Run on desktop Edge.
- [x] **Phone check all four cores**: `adb push` the test ROMs to
  `/sdcard/Download/`, launch slice with `?mimi_debug=1&mimi_slice=1`, pick
  each ROM in the file picker, verify video, audio after first tap, input
  (temporary slice buttons or USB keyboard), fps near 60 (debug overlay),
  pause/resume, clean exit. Record per-core results in
  `docs/android-test.md`. (Touch gamepad is Phase 5.)
- Done when: E2E slice passes for all four on desktop and phone checks are
  recorded.

**Phase 3 exit criteria**

- [x] Worker, bridge session API, and `WebHost` implement the AGENTS.md
  contracts; `docs/architecture.md` documents the exact JS bridge API and
  worker protocol.
- [x] Gambatte vertical slice runs on desktop and phone with audio.
- [x] Mimi frontend foundation is ported, compiles headlessly, boots to the
  placeholder Home, and no dropped-feature references remain (`grep` for
  `LibretroHost`, `WorkerThreadPool`, `Thread.new`, `Artwork`, `CoreManager`,
  `RomResolver`, `console_cores`, `firmware_import`, `rom_folders`, `addons`,
  `cemu`, `dolphin`, `vita`, `ps3`, `cheat`, `boxart` in `src/` - remaining
  hits must be justified/harmless, clean them).
- [x] All four cores build via `scripts/build_cores.sh all` and pass Node
  smoke `--require-all`.
- [x] All four cores pass the browser slice E2E and phone checks.

---

# Phase 4 - Web library, import, Home, SRAM, save states, rewind and options UI

Goal: the real product loop works: import and manage games, browse Home,
launch, save/load states, rewind, persist SRAM and config across reloads.

## 4.1 Pure ROM import rules model

- [x] **Create `src/core/rom_format.gd`** (RefCounted, pure):
  - supported extensions -> system -> core module id (same table as core
    catalog); archive `.zip` handling rules (allowed entry extensions, ignore
    directories/`__MACOSX`/hidden dotfiles, cap 64 MiB per ROM and 128 MiB
    total extracted per archive; only regular files; one ROM per chosen
    entry; deterministic choice when several: first supported entry sorted by
    name);
  - title cleanup: file base name, replace `_` with space, trim, collapse
    spaces; keep readable Unicode; fallback to `"Game"` when empty;
  - `sanitize_metadata(dict) -> Dictionary` validating `id` (64 lowercase
    hex), ext, system, size >= 0, title, original_name.
- [x] **Tests** in `tests/frontend_test.gd` (or `tests/rom_format_test.gd`
  wired into `run_tests.gd`): extension mapping, zip entry picking, caps,
  titles, metadata validation. The JS bridge implements the same rules in
  `mimi_bridge.js`; keep constants identical and note this in
  `docs/architecture.md` (if drift is possible, expose constants from
  `rom_format.gd` only as documentation).

## 4.2 JS import pipeline (files + ZIP) in `mimi_bridge.js`

- [x] **Implement import**:
  - hidden `<input type="file" multiple accept=".nes,.unf,.sfc,.smc,.gb,.gbc,.gba,.zip">`
    created lazily; `pickRomFiles()` clicks it (called from a user tap) and
    returns immediately; `getImportStatus()` -> JSON
    `{busy, total, done, added, skippedDuplicates, skippedUnsupported,
    errors:[...], lastAddedId}`;
  - on change: process files sequentially; for each: read bytes (cap input
    archive at 128 MiB; plain ROM at 64 MiB); if `.zip` parse End Of Central
    Directory + Central Directory entries (ZIP64 optional - if ZIP64
    detected and unsupported, record localized error code
    `zip64_unsupported`; never crash), reject encrypted entries, skip dirs,
    select supported ROM entry per RomFormat rules, inflate with
    `new Response(stream.pipeThrough(new DecompressionStream("deflate-raw"))).arrayBuffer()`
    (or stored method 0 copy); enforce 64 MiB output cap while inflating
    (limiting stream reader recommended);
  - compute SHA-256 via `crypto.subtle.digest("SHA-256", bytes)` (hex id),
    check existing record in `roms` store -> count duplicate and skip;
    build record `{id, name: original file name, title, ext, system, size,
    addedAt: Math.floor(Date.now()/1000), data: ArrayBuffer}` and store
    atomically (single `put`); after first successful import call
    `navigator.storage.persist()` (ignore result) in try/catch;
  - JSON errors use stable error codes where possible (`too_large`,
    `unsupported_format`, `encrypted_zip`, `corrupt_zip`,
    `zip64_unsupported`, `no_rom_in_zip`, `read_failed`) that GDScript maps
    to localized copy; include a short raw detail field; clear the input
    value after import;
  - `listRoms()` returns metadata JSON WITHOUT `data` (id, name, title, ext,
    system, size, addedAt) - never pull ROM buffers into GDScript;
  - `deleteRom(id)` removes record (and any other stores keyed by id later);
    `getRomMeta(id)`, `getTotalRomBytes()`; all JSON-returning async ops
    store results or use polling where GDScript must not await Promises
    (e.g., `deleteRom` can be fire-and-forget with `operationStatus` polled
    or verify via `listRoms` refresh).
- [x] **`pickRomFile()`** (single plain file picker, used by slice/quick
  test) can remain as wrapper over the same pipeline.
- Done when: E2E (4.10) imports synthetic GB plain and zipped (create zip in
  test with Node `zlib`/`ZIPPacker` or Godot) and verifies metadata + dedupe
  + unsupported/corrupt handling.

## 4.3 `Library` autoload (web)

- [x] **Create `src/autoload/library.gd`** (autoload after `CoreOptions`).
  Base on Mimi's `Library` but backed by the bridge:
  - `refresh_async()`/`refresh()`: pull `MimiBridge.listRoms()` JSON, parse,
    sanitize via `RomFormat`, build games list sorted by title; emit
    `changed`; idempotent; debounce repeated calls (e.g. skip if already
    refreshing in same frame). On non-web: empty list.
  - Game dictionary shape used by Home/Player: `{id, path: "rom://<id>",
    title, system, core, ext, size, original_name, added_at}`.
  - Public API needed by ported screens (grep every `Library.` call in copied
    files and implement exactly those): `get_games_for_system(system)`,
    `get_games()`, `get_total_games()`, `get_system_order()`,
    `get_core_name(core_path)`, `resolve_core(path)` (four cores only;
    `rom://id` + Library entry core), `get_game_by_path(path)` /
    `get_game_by_id(id)`, `record_recent(...)`, `get_recent_games()`,
    `get_visible_favorites()`, `toggle_favorite(path)`, `is_favorite(path)`,
    `apply_recommended_options(host, core_path)` (no-op unless catalog has
    recommended options), `get_recommended_rewind_bytes(core_path)` (default
    32 MiB or core override), `delete_game(id)`, `get_saves_dir()` etc.
  - Recent/Favorites stored as `rom://<id>` in `Config.recent_games` /
    `Config.favorite_games` via existing models; validation only requires
    the id to exist in current rom list (missing ids stay hidden, not
    deleted from Config until user changes them - match Mimi behavior).
    Favorites folders/organizer dropped.
  - `record_recent(path, extra_updates={})`: same single-write semantics as
    Mimi (merge optional `pause_hint_seen` update into one Config write).
  - `delete_game(id)`: call bridge delete; delete `user://saves/<id>.*`,
    `user://states/*` for that game (use `GameKey`/StateStore helpers - key
    derivation must be collision-safe for `rom://<id>` paths), remove from
    recent/favorites, refresh, `force_fs_sync()`.
  - Testability: parsing/sanitizing in a pure helper so headless tests cover
    list parsing, sorting, recent/favorite filtering, delete cleanup paths
    (without bridge).
- Done when: headless tests pass; on desktop the bridge list appears in
  Library after refresh.

## 4.4 Home port

- [x] **Port Home** from `src/ui/home/` (`home.gd/.tscn`, layout/header/
  carousel/search scenes+scripts) and `home_layout`, `card_button.gd`
  (title-card only): tab rail SYSTEMS / RECENT / FAVORITES with L/R or Q/E
  or tap; favorites default startup tab; favorite toggle X/C or FAV badge;
  search; empty state localized with ADD GAMES button; launch selected game
  with stored path/core; no art/art surface/folders/organizer.
  - Add an ADD GAMES button in the Home header reachable by touch/gamepad
    always (or on empty state + header).
  - After import completes (poll `getImportStatus()` while on Home, or
    refresh on focus), Library refreshes and Home updates.
- [x] **Port/adapt UI tests**: headless pure tests + `tests/ui_nav_test.gd`
  (tab cycling/wrap, favorite toggle, launch signal) adapted to fake Library
  data. Keep tests fast; no browser needed.
- Done when: `--import` clean; desktop/manual shows imported games and
  launches them from Home into Player.

## 4.5 Launch path and recent recording

- [x] **Wire Home -> Player** for `rom://<id>` entries, core resolved from
  catalog/Library. Ensure `PlayerLaunch`/`SessionBridge` pass `content_key`
  = rom id (used for SRAM/save keys) and call `Library.record_recent` two
  presented frames after startup-ready with `pause_hint_seen` merged.
- [x] **First-run/empty Library**: Home shows localized prompt + ADD GAMES;
  no crashes when Game Boy etc. have zero games.
- [x] **Error modal**: start failure shows localized error modal and returns
  Home without leaking a worker (bridge state reset).
- Done when: manual/E2E launch from Home works for all four cores on
  desktop.

## 4.6 SRAM persistence

- [x] **Load SRAM at start**: `WebHost.start_session` reads
  `user://saves/<game_id>.srm` if present (base64 in start JSON); worker
  writes it via `mimi_core_write_sram` after load (before first frame).
  If the core reports no SRAM, the file stays absent.
- [x] **Save SRAM on change**: worker posts `sram` when snapshot bytes differ
  (every 60 emulated frames, on pause edge, on `flush_sram`, on stop).
  Bridge holds latest SRAM snapshot buffer/meta; `WebHost` checks it in
  `get_status`/`poll_video`/dedicated poll and writes atomically to
  `user://saves/<game_id>.srm` via `Storage` + `force_fs_sync()`. Cap writes
  (do not rewrite identical bytes). `flush_save_ram()` posts `flush_sram` and
  writes the result when it arrives.
- [x] **Test**: extend bridge/worker test hook with test-only
  `__mimiTest.writeSramBase64(b64)` (only with `mimi_test=1`) that calls
  shim `mimi_core_write_sram`; verify the worker posts change, WebHost writes
  the file, and after page reload + relaunch the SRAM is restored (read back
  through a debug-only `readSramBase64()` hook on `__mimiTest`). Also run a
  real battery-backed GB/GBA game manually on desktop/phone if available and
  confirm `.srm` persists across reload.
- Done when: E2E test in 4.10 covers SRAM write + reload + restore.

## 4.7 Save states and gallery

- [x] **Port `state_store.gd`** (if not already done enough in 3.5): state
  keys derived with `GameKey` from `system + rom_path` where `rom_path` is
  `rom://<id>` (legacy fallback paths not needed for web; keep code only if
  harmless). Paths under `user://states/`; 4 slots; metadata JSON
  (`timestamp`, playtime, system, title) + PNG thumbnail (80x45).
- [x] **Port `save_gallery.gd`** and pause menu actions:
  - Save: request serialize through `WebHost.save_state(path)`. After the
    worker returns bytes, WebHost writes state file atomically; thumbnail
    from the latest `GameSurface` frame (resize 80x45, PNG, saved through
    `Image.save_png` to `user://`; web build must include PNG save support -
    verify; if `Image.save_png` fails on web, encode thumbnail in JS canvas
    via bridge instead and document). Write meta JSON. Call
    `force_fs_sync()`. While pending, show localized "saving" state; handle
    failure in status/last_error + modal.
  - Load: `WebHost.load_state(path)`: missing -> `ERR_FILE_NOT_FOUND`; reads
    bytes, base64 -> worker `unserialize`; apply before next frame; show
    error if worker reports `ok:false`.
  - Delete slot, slot cards with thumbnail/timestamp/playtime, tappable and
    controller navigable. Handle crash-safe ordering: write state bytes, then
    thumbnail, then meta.
- [x] **Tests**: headless tests for StateStore naming/metadata (adapted from
  Mimi); E2E in 4.10: save slot, reload page, open gallery, load slot,
  assert restored frame differs from current or state hash matches.
- Done when: E2E save/reload/load passes on desktop; phone check in Phase 6
  matrix.

## 4.8 Rewind UI

- [x] **Port `rewind_carousel.gd`** with web `WebHost`:
  - poll `get_rewind_entries()`; thumbnail cache maps frame -> ImageTexture;
    when missing call `get_rewind_thumbnail(frame)` (returns `{}` and
    requests from worker; next poll fills when bridge delivers); avoid
    requesting the same frame repeatedly while in flight (WebHost tracks
    in-flight set, clears on result/stop/rewind_load).
  - Only show real keyframe thumbnails; fall back to current screen only
    when entry has no thumbnail (AGENTS.md).
  - Scrub with D-pad/stick via `NavRepeat`, touch drag/tap; Restore calls
    `load_rewind(index)` and closes overlay; Clear empties ring.
  - Ensure rewind config is sent before start from `Library` budget
    (`set_rewind_budget_bytes`) and interval 30; capture behavior in worker
    per AGENTS 6.4 (one initial capture after first frame? follow worker spec:
    capture every intervalFrames and pause edge; skip when serialize_size 0).
  - While paused, Player keeps polling rewind timeline so a pause capture
    appears.
- [x] **Tests**: E2E in 4.10: play ~4 s, pause, open rewind, entries >= 2
  with thumbnails, select older entry -> restore -> close -> frame differs;
  status `rewind_total_bytes` <= budget. Headless test for entries parsing /
  thumbnail dict validation (adapted).
- Done when: E2E passes; carousel works with touch and controller.

## 4.9 Core options live panel and cache wiring

- [x] **Port `core_options_panel.gd` + `option_row.gd`** for the pause menu:
  - receives definitions from `WebHost.get_core_option_definitions()` or
    `CoreOptions.get_definitions(core_id)`; shows current values from
    `get_core_options()` merged with defaults; cycle values (left/right or
    tap); changing calls `WebHost.set_core_option(key, value)` +
    `notify_options_changed()` and persists into `Config.core_options` via
    `CoreOptions`; Reset option returns to default.
  - When no definitions are available, show localized hint (launch a game
    once / definitions unavailable).
  - On startup ready, SessionBridge/WebHost writes/refreshes
    `user://cache/core_options/<core_id>.json` (definitions from worker) and
    calls `force_fs_sync()`.
  - Payload strings must use libretro option value strings exactly (values
    can be numeric-looking strings; keep as String).
- [x] **Tests**: E2E open pause -> core options -> change one option ->
  value persisted in Config and bridge reports optionsChangedCount > 0 /
  value readback; relaunch uses override. Headless CoreOptions tests from
  3.5 extended for overrides persisted.
- Done when: E2E passes; no WorkerThreadPool usage remains.

## 4.10 Full-loop Playwright E2E

- [x] **Write `tests/e2e/library_flow.mjs`** covering on desktop Edge
  (headless, mobile-ish viewport 720x1600 DPR 2 as a second run if useful):
  1. fresh profile/context; Home empty state shows localized ADD GAMES;
  2. create a `.zip` in the test containing `build/test_roms/synthetic_gb.gb`
     (Node `zlib`/manual ZIP writer or Godot `ZIPPacker` run headlessly), then
     import BOTH the plain `.gb` and the `.zip` through the real hidden
     `<input type=file>` (`page.setInputFiles` on the file input after
     clicking ADD GAMES) - assert one added (zip duplicate of the same
     content is deduped by SHA-256) and metadata correct in Library/Home;
  3. import an unsupported file and a corrupt zip -> localized error
     status, nothing added;
  4. launch synthetic GB from Home by real touch tap; wait startup ready,
     frames grow, audio pulled > 0;
  5. press touch/button input -> readback changes; pause -> paused; resume;
  6. save state slot 1; reload page; open game -> gallery shows thumbnail +
     timestamp; load slot -> state restored; delete state;
  7. play, pause, open rewind -> entries + thumbnails; restore older entry;
  8. SRAM test hook write -> `.srm` exists logically; reload + relaunch ->
     readback equals written bytes;
  9. recent list contains the game; favorite toggle; reload -> persists;
 10. delete the game via UI (Settings manage screen arrives Phase 5; until
     then use bridge/Library delete via test hook) -> removed from Home,
     IndexedDB, saves/states and recent/favorites.
  Keep test assertions on debug snapshot + bridge state, not pixel-perfect
  screenshots.
- [x] Run all headless Godot tests + Node smoke + E2E sequentially, record
  command summaries in log.

**Phase 4 exit criteria**

- [x] Import (plain + ZIP), dedupe, error codes, delete work and are E2E
  tested.
- [x] Library/Home/launch flow works for all four systems with `rom://<id>`
  paths; recent/favorites persist across reload.
- [x] SRAM, save states (gallery, reload, load), rewind carousel (real
  keyframe thumbnails), and live core options work in E2E.
- [x] No references to dropped Mimi features remain in ported files.
- [x] `tests/e2e/library_flow.mjs`, headless suites and Node core smoke all
  pass; Progress log updated.

---

# Phase 5 - Touch-first UX, Settings, Android/PWA polish, shaders, i18n

Goal: make it feel made for an Android phone: redesigned per-system touch
gamepad, complete pruned Settings in both languages, install/update/offline
behavior, back-gesture/wake-lock/visibility handling, remap, shaders, and an
i18n + layout audit.

## 5.1 Pure touch layout model

- [x] **Create `src/ui/models/touch_layout.gd`** (RefCounted, pure):
  - `build(system: String, opacity: int, scale_percent: int, safe_insets:
    Dictionary) -> Dictionary` returning `{ "buttons": [ { "id": "dpad_up"|
    "a"|"b"|"x"|"y"|"l"|"r"|"start"|"select"|"pause", "libretro_button":
    int (joypad id) or -1, "rect": Rect2 (canvas 480x270 coords), "label":
    String, "group": "dpad"|"face"|"shoulder"|"meta"} ] }`.
  - Systems: "NES" (D-pad, A, B, Start, Select, Pause); "Game Boy"
    (same); "SNES" (D-pad, A, B, X, Y, L, R, Start, Select, Pause); "Game
    Boy Advance" (D-pad, A, B, L, R, Start, Select, Pause). No sticks, no
    L2/R2. Face button labels follow RetroPad physical layout used by
    `Controls`/Player (A bottom, B right/left? Match Mimi's mapping so
    physical and touch agree; document the layout in code comments and
    tests).
  - Geometry rules: D-pad cluster bottom-left, face cluster bottom-right,
    shoulder bars L/R top corners for SNES/GBA (wide short bars), Start/
    Select small pills near bottom center (>= 28 px tall, >= 36 px wide),
    Pause clearly separated at top center (>= 36x36). Every button hit rect
    >= 36x36 canvas units (primary face buttons and D-pad arms >= 40x40
    where possible). No overlapping hit rects (must hold at scale 80..130
    and all safe insets). Layout must fit inside `Rect2(insets.left,
    insets.top, 480 - left - right, 270 - top - bottom)` after converting
    CSS px insets to canvas units (use the fitted canvas scale - clamp
    insets to sane range 0..48 canvas units; landscape phone notches are
    usually left/right).
  - `hit_test(buttons, pos: Vector2) -> int` returns index or -1.
  - `scale` grows/shrinks buttons toward the bottom/side anchors while
    staying inside bounds; `opacity` is passed through for rendering.
- [x] **Tests** `tests/touch_layout_test.gd` wired into `run_tests.gd`:
  all 4 systems x insets `{0,12,24,34,48}` x scales `{80,100,130}`: expected
  button sets, no overlaps, min sizes, inside bounds, hit test corners/center,
  missing/unknown system safe default.
- Done when: headless tests pass.

## 5.2 Rewrite `touch_gamepad.gd`

- [x] **Implement the new touch gamepad component** (replaces the Mimi copy,
  which had sticks/L2/R2):
  - Builds its button list from `TouchLayout.build(current_system, opacity,
    scale, safe_insets)` using the active game's system (passed by Player;
    default hidden until a session starts).
  - Visuals: draw via `_draw()` or lightweight Controls; palette colors only
    (`MimiPalette`), pressed state visibly highlighted (accent), semi
    transparent using opacity; labels use pixel font; no per-frame redraw
    unless state changes.
  - Input: raw multi-touch by finger index. Touches that start inside a
    button rect are tracked by index; sliding a finger from one D-pad
    direction/face button to another updates the pressed button (release old
    libretro button, press new); release/cancel releases; touches starting
    outside the gamepad are ignored (leave them for UI). Ignore all touches
    while any modal/pause overlay is open. Release all and clear tracking on
    focus loss, modal open, visibility hidden, session end, or when hidden.
    Only send changes through Player (which calls `SessionBridge.push_input`
    / host `set_input_button`).
  - Visibility: hidden if `Config.touch_controls == "off"`; in `"auto"`
    hidden when a physical controller/keyboard is the active input mode
    (`InputMode`) unless a touch is already down? (match Mimi's auto rule:
    hidden when controller used; visible on touch); `"on"` always visible
    during gameplay.
  - Haptics: on a new button press (not slide repeats? one per new press),
    if `Config.touch_haptics` call `MimiBridge.vibrate(8)`; ignore failure.
  - Safe area insets from `MimiBridge.getSafeArea()` JSON (0 when non-web);
    refresh on resize/orientation change.
  - Pause button (id `"pause"`) triggers Player pause overlay (not a libretro
    button) and stays visually separate from Start/Select.
  - Coordinates: verify touch positions map correctly from window -> fitted
    canvas -> SubViewport (existing Mimi logic used SubViewport with
    `size_2d_override`; test at 1280x720, 720x1600 portrait/landscape, DPR 2
    in Playwright; fix scaling math if off).
- [x] **Tests** `tests/ui_touch_gamepad_test.tscn` (headless synthetic
  `InputEventScreenTouch`/`ScreenDrag` through the SubViewport): multi-touch
  D-pad + face button simultaneously, slide D-pad direction, release outside,
  ignored touch outside gamepad, pause button emits pause, hidden when modal
  open, settings opacity/scale applied, touch_controls off/on/auto, haptics
  call count via bridge stub. Test at canvas and scaled window sizes.
- [x] **Phone manual verification**: landscape touch play on synthetic GB and
  one game per system, multi-touch, slide, haptics, pause, no stuck buttons.
  Record in docs/android-test.md.
- Done when: headless component tests pass and phone verdict recorded.

## 5.3 Android / PWA integration polish

- [x] **Add remaining browser services to `mimi_bridge.js`** (if not already
  added earlier):
  - `isHidden()` + visibility counter (`visibilitySeq`) updated on
    `visibilitychange`; `onVisibilityChange` polled from App/Player.
  - Wake lock: `setWakeLock(on)` requests `navigator.wakeLock.request("screen")`
    when on + visible; releases on off/hidden; re-acquires on visible;
    ignore errors.
  - Back guard: `setBackGuard(on)` pushes a history sentinel when turned on
    (avoid duplicates), `popstate` sets flag and re-pushes sentinel while
    guard on; `takeBackRequest()` returns and clears the flag. At Home root
    guard is off so browser back leaves the app.
  - `vibrate(ms)`, `getSafeArea()` JSON (`env(safe-area-inset-*)` via probe
    div computed styles, CSS px floats), `canInstall()`, `promptInstall()`,
    `isStandalone()`, `appInstalled()` flag, `storageEstimate()`,
    `requestPersist()`.
  - `pwaUpdateAvailable()` wrapper reading
    `JavaScriptBridge.pwa_needs_update()` is Godot-side; bridge just
    forwards `pwa_update()`? Use `JavaScriptBridge.pwa_needs_update()` /
    `pwa_update()` directly from GDScript guarded by `OS.has_feature("web")`.
- [x] **Wire in App/Player**:
  - Back requests: close open modal -> else if in player pause overlay? ->
    if playing, open pause/back? Per AGENTS: close modal first, else pause an
    active game, else go back to previous screen (settings sub-screen ->
    settings -> home). Poll `takeBackRequest()` each `_process`; set guard on
    when screen != home or game active / modal open; turn off at home root.
  - Visibility: on hidden during gameplay -> auto-pause (call the same pause
    path as the pause button, show pause overlay or keep state paused),
    release wake lock; on visible -> stay paused, session `resetPacing()`
    (worker deadline reset on next run is automatic when behind > 250 ms, but
    add explicit `set_paused` / tick guard to avoid catch-up burst); update
    debug state.
  - Wake lock: request while session running and not paused and visible;
    release on pause/exit/hidden/error.
  - Install: capture `beforeinstallprompt` in bridge; Settings row INSTALL
    APP enabled when `canInstall()`, calls `promptInstall()`, else shows
    localized hint text; hide/mark installed when `isStandalone()`.
  - PWA update: connect `JavaScriptBridge.pwa_update_available` signal when
    `OS.has_feature("web")`; set flag; Settings shows UPDATE APP when
    `JavaScriptBridge.pwa_needs_update()`; confirming calls
    `pwa_update()` (reloads page) - only allow when not in an active game
    (or confirm modal warns). Verify by modifying a file/re-exporting with a
    new SW version and checking flag appears.
  - Orientation/standalone: manifest orientation landscape; ensure CSS +
    viewport-fit cover; no forced JS orientation lock (manifest handles
    installed app; desktop stays resizable).
- [x] **Offline fallback** `web/offline.html`: localized (detect
  `navigator.language` starting `es` -> Spanish else English) static page
  telling the user Mimi Nano is offline and to reconnect; wired via export
  preset `progressive_web_app/offline_page` if the generated SW uses it;
  ensure post_export copies/precaches it. Verify service worker offline:
  airplane-mode test on phone after one online load: app launches, library
  and a previously imported ROM load from IndexedDB, game plays offline;
  SW update flow works after reconnect.
- [x] **Playwright tests** `tests/e2e/android_polish.mjs`: visibility
  auto-pause via `document.visibilityState` override/`page.evaluate` dispatch
  event (test worker paused, wake lock hook called via stub? keep logic
  observable in debug state), back request sequence (dispatch popstate /
  call helper; verify modal close -> pause -> home), install prompt mocked
  via synthetic event (bridge stores and exposes canInstall), safe-area
  probe with stubbed env (or unit-test geometry), update flag when SW
  reports waiting (test via `registration.update`/mock if feasible else
  documented manual).
- Done when: E2E passes and phone flight-mode + back gesture + wake lock
  checks recorded in docs/android-test.md.

## 5.4 Settings port, prune and new screens

- [x] **Port Settings shell** (`settings_layout/content/nav`, `settings.gd`,
  `choice_row.gd`, `option_row.gd` usage already) from Mimi; drop rows and
  screens for EXIT APP, console cores, core manager/download, firmware/BIOS,
  ROM folders, add-ons, online box art, graphics backend, Wii/Cemu panels.
  Keep semantic focus IDs, scroll offset + category filter state restore,
  concise single-line help copy. All rows touch + controller navigable.
- [x] **Rows/sections (final list)**, all with localized labels + help:
  1. LANGUAGE (en / es_MX, live switch)
  2. SCREEN SIZE (`display_mode`: pixel/fill/stretch)
  3. ASPECT MODE (`aspect_mode`: core/raw/4:3/16:9)
  4. UI SOUND (`ui_sound`)
  5. UI EFFECTS (`ui_effects`, rainbow selection etc.)
  6. TOUCH CONTROLS (`touch_controls`: auto/on/off)
  7. TOUCH OPACITY (30..100, default 65, step 5 or 10)
  8. TOUCH SCALE (80..130, default 100, step 5 or 10)
  9. TOUCH HAPTICS (bool, default true)
  10. CORE OPTIONS -> sub-screen listing the four systems/cores with their
      cached definitions (or localized hint to launch a game once if no
      cache exists); editable overrides persisted in `Config.core_options`;
      reset option/per-core reset; updates via `CoreOptions`.
  11. CONTROLLER MAPPING -> existing `controller_settings.gd` +
      `controller_bindings.gd` (5.5)
  12. SHADERS -> default shader editor (`shader_panel.gd` in settings mode)
      with scaler default `none` ("No shaders"); hide if disabled in 5.6.
  13. GAMES -> ADD GAMES (calls `pickRomFiles()`), MANAGE GAMES (list of
      imported games with title/system/size, delete with `ConfirmModal`,
      shows storage usage/quota/persisted from `storageEstimate()`, button
      to request persistent storage if not granted, refresh after actions),
      import status feedback (added/skipped/errors localized).
  14. INSTALL APP (Phase 5.3 behavior)
  15. UPDATE APP (visible when update available)
  16. ABOUT / LICENSES (localized short text + bundled third-party license
      texts; keep concise, scrollable; populated from docs data - do not
      dump huge texts without scroll).
  17. BACK button (kept).
- [x] **Config additions + validation tests**: new keys `touch_controls`
  (enum string), `touch_opacity` (int 30..100), `touch_scale` (int 80..130),
  `touch_haptics` (bool); existing kept keys validated (`display_mode`,
  `aspect_mode`, `boxart_*` dropped defaults ignored/preserved unknown).
  Atomic writes via `Storage` + `force_fs_sync()` on change.
- [x] **Port/adapt Settings tests**: `tests/ui_nav_test.gd` (rows, language,
  screen size, aspect, focus restore), `ui_touch_test.gd`/new
  `ui_settings_touch_test.gd` (tappable rows, new value rows, MANAGE GAMES
  delete confirm), settings focus restore test (from
  `ui_settings_focus_test.gd`), `ui_reorder` etc. dropped.
- Done when: settings suites pass headless; desktop manual walkthrough; all
  rows localized in both languages.

## 5.5 Controller remapping

- [x] **Port `controller_bindings.gd` + `controller_settings.gd/.tscn` +
  capture modal**, trimmed to the four catalog cores (profiles keyed
  `default` + four core base names), duplicate rejection, unbind support
  (if cheap to keep from Mimi; otherwise left as Mimi's current behavior),
  reset to default. `Controls` applies active profile on launch and DEFAULT
  for menus (App activates via `ControllerBindings.profile_for_core`).
- [x] **Web Gamepad verification**: physical gamepad via browser Gamepad
  API works in Edge (Godot maps to joypad events); test with a connected
  controller if available; otherwise headless tests + document untested
  hardware. Touch gamepad unaffected.
- [x] **Tests**: adapted `ui_controller_test.gd` (capture/duplicates/
  inheritance/reset/back), catalog coverage test (4 cores).
- Done when: tests pass; manual controller check recorded.

## 5.6 Shaders on WebGL

- [x] **Port shaders**: `shader_library.gd`, `game_post_process.gd`,
  `shader_panel.gd`, all `.gdshader` files, App hooks (`GamePostProcess`
  below/around GameSurface). Set default `shader_default` scaler to `none`
  ("No shaders") and ensure Flash Guard pass remains bypassed (exposure 1.0,
  no pass built) since `get_flash_metric()` is stubbed. Keep `none` hiding
  effect rows as in Mimi.
- [x] **Verify on WebGL** (desktop Edge and phone): every scaler/effect
  renders; screenshots differ for a representative effect (e.g. CRT or
  LCD); measure fps on phone with `none` (baseline) and with
  `scale2x+crt` (record numbers). **If the post-process chain or any shader
  fails on WebGL/Android**, disable the chain on web per AGENTS 7.6 (default
  none, hide shader editor row, document exact failure in
  docs/architecture.md) instead of shipping broken visuals.
- [x] **Tests**: pure `ShaderLibrary` tests (adapted from Mimi
  `frontend_test`), E2E `tests/e2e/shaders.mjs` (select effect -> pixels
  change -> set back to No shaders -> pixels identical to bypass).
- Done when: tests pass and phone verdict recorded.

## 5.7 Localization and layout audit

- [x] **Collect all new strings** into `src/i18n/strings.csv` (keys,en,es_MX)
  for: import/manage/storage/install/update/touch settings/back guard no UI/
  option cache hint/web error messages/About/licenses headers/offline page
  note. Remove keys for dropped features (or keep only if still referenced;
  run the catalog test with an allowlist of zero unused keys). Both locales
  complete: no empty values, same placeholders, accents intact, glyphs covered
  by Press Start 2P (it has Latin-1 + some; check `Â¿ Â¡ Ã± Ã¡ Ã© Ã­ Ã³ Ãº Ã¼` and
  `â€¦` etc. - use characters the font contains; Mimi's catalog test has the
  glyph rules, reuse them).
- [x] **Port/adapt catalog tests**: complete keys, placeholder parity,
  sentence case/spacing rules from Mimi's tests if practical, TextFit checks
  for fixed-width static labels at body sizes 8, 9, 10; new labels fit their
  rows (TOUCH OPACITY, etc.). Error codes from worker mapped to localized
  messages: add mapping table in GDScript (e.g. `web_error_*` keys) with raw
  detail shown on a second wrapped line.
- [x] **Rendered captures in en and es_MX** (use a capture path similar to
  Mimi: Playwright screenshots at 1280x720 of key screens, and 480x270
  canvas check): home empty, home with games, settings top and bottom,
  core options, manage games, pause, save gallery, rewind carousel, touch
  overlay on a game, install/update rows, error modal. Check for overflow/
  clipping; fix with TextFit/wrapping (static labels must fit or wrap, only
  dynamic paths/titles ellipsize). Store under `build/screenshots/`
  (gitignored); summarize verdict in log.
- Done when: catalog tests pass, no untranslated literals found in grep for
  user-facing `text = "`/`tr(` misuse (scene labels must use Locale keys via
  the Mimi pattern), captures fit both locales.

## 5.8 Runtime error UX

- [x] **Localized error flows**:
  - startup errors from worker `start_error`/`error` -> modal in Player
    (localized mapping + raw detail), stop session, clear worker, return
    Home; works for missing wasm (404), bad ROM, unsupported format.
  - import errors (zip/corrupt/oversize/unsupported) shown in Settings/Home
    import status localized from error codes.
  - missing/invalid state file or rewind load failure -> message, no crash.
  - storage quota exceeded on save/state -> message; `force_fs_sync`
    failures logged not fatal.
- [x] **E2E** `tests/e2e/error_flows.mjs`: use Playwright `page.route` to
  abort a core `.wasm` request -> launching that game shows error modal and
  returns Home cleanly (next launch of another game works); import corrupt
  zip -> localized error; load truncated state file (write via evaluate or
  tamper test hook) -> handled.
- Done when: E2E passes; new strings fit in both locales.

**Phase 5 exit criteria**

- [x] Per-system touch gamepad works on the phone in landscape for all four
  systems (multi-touch, slide, haptics, pause), hidden appropriately, with
  opacity/scale settings.
- [x] Settings complete and pruned, all rows localized in en + es_MX, focus
  restore works, new config keys validated.
- [x] Controller remap and shaders (or documented web disable) verified.
- [x] Back gesture, visibility auto-pause, wake lock, install prompt, PWA
  update, airplane-mode offline play verified on phone/E2E.
- [x] i18n catalog + TextFit tests pass; en/es_MX captures fit.
- [x] All E2E + headless suites green; Progress log updated.

---

# Phase 6 - Hardening, performance, docs, licenses, clean build

Goal: prove all four cores on the real phone, record measurements, harden
failure paths, and make the build reproducible from a clean checkout.

## 6.1 Four-core matrix end to end

- [x] **Desktop E2E** `tests/e2e/core_matrix.mjs`: for each of the four cores
  (using real local ROMs passed via env vars to the test runner, never
  committed): launch from Home, startup ready, frames + distinct frames,
  audio pulled, input response, pause/resume, reset, fast-forward (frames
  advance faster), save state -> change -> load state, rewind entries +
  restore, exit to Home, relaunch works. Skip with clear message if a ROM env
  var is missing; run in local full-suite mode with ROMs.
- [x] **Phone manual matrix** (using real ROMs pushed via adb to
  `/sdcard/Download/` and imported through the real file picker): for each
  system/core check load, video, audio, touch gamepad input, save state,
  load state, reset, fast-forward, rewind carousel, SRAM (if the game saves),
  clean exit, relaunch. Record results + known issues in
  `docs/core-matrix.md` and `docs/android-test.md`. Take at least one
  screenshot per core into `build/screenshots/`.
- Done when: matrix table filled with verdicts and evidence.

## 6.2 Performance on the moto g34

- [x] **Measure** with `?mimi_debug=1` for >= 30 s of normal play per core
  (synthetic GB for Gambatte, one real game per other core): worker fps,
  presented fps, audio dropped frames (must stay 0 or be explained), max
  frame gap, memory (via `performance.memory` if available / Chrome remote
  inspection), and app responsiveness. Record numbers in
  `docs/android-test.md`.
- [x] **Targets** (AGENTS.md section 8.5): 59-60 fps all cores, 0 audio drops
  (or rare, documented), no hitch > 50 ms during normal play, stable memory
  over a 2 minute run. If below target, profile (worker frames vs presented
  frames, audio queue, frame copies/transfers, JSON polls per frame, bridge
  calls) and fix; re-measure and record before/after. Do not claim success
  without numbers.
- [x] **Idle/UI cost check**: home/settings frame time on desktop (Godot
  Monitors or simple instrumentation) stays low; no per-frame JS polls in
  menus; `force_fs_sync` not called every frame.
- Done when: measurements recorded and targets met or gaps documented with
  root cause + next option for the user.

## 6.3 Stress and failure hardening

- [x] **`tests/e2e/stress.mjs`** (desktop Edge):
  - 20 x (launch game -> run 1 s -> exit) cycles: no console errors, no
    growing bridge queues (state resets between sessions), worker terminated
    each time (no stale workers: check via exposed session id/counter),
    subsequent launch still works;
  - close immediately during startup (before `started`) -> retry works;
  - rapid pause/resume and save/load loops (10x) -> consistent;
  - rewind captures until budget eviction -> total bytes <= budget, oldest
    entries evicted;
  - reload during play -> no corrupted config/saves (atomic writes), app
    recovers;
  - simulate `visibilitychange` hidden mid-play -> paused; visible -> stays
    paused; resume works;
  - storage corruption: corrupt `user://config.json` and a cache/state file
    -> app boots with defaults, ignores bad files, no crash.
- [x] Fix any issues found with small changes; re-run all suites.
- Done when: stress E2E passes and results are in the log.

## 6.4 Documentation and licenses

- [x] **`README.md`**: what Mimi Nano is, supported systems/cores table,
  screenshots (optional, from `build/screenshots` not committed unless
  cleanly licensed), quick start (prerequisites, build cores, export, serve,
  open on desktop, install on phone), tests, limitations, license note.
- [x] **`docs/architecture.md`**: final architecture diagram, exact JS bridge
  API (methods, JSON shapes, buffer ownership), worker protocol, WebHost
  contract notes/divergences, storage schemas (IDB `mimi-nano/roms`,
  `user://` files, option cache), pacing/queue caps, test hooks
  (`__mimiTest`, debug overlay), AudioStreamGenerator finding, shader/Flash
  Guard decision, offline/install/update behavior.
- [x] **`docs/build.md`**: toolchain versions/paths, WSL emsdk install,
  pinned core commits + patches, `build_cores.sh`, `export_web.ps1`,
  `serve.mjs`, how to run tests, how to add/update a core commit (only if
  within scope).
- [x] **`docs/android-test.md`**: device info, adb setup/reverse, how to
  unlock phone, test checklist, per-core results, measured performance
  numbers, WebAPK/HTTPS-origin note, screenshots list.
- [x] **`docs/third_party.md`** + in-app ABOUT/LICENSES: Godot 4.8 (MIT),
  Press Start 2P (OFL) with license text copied from Mimi assets, each core
  repo/commit/license text verbatim from its LICENSE/COPYING, emsdk/Emscripten
  note, Mimi origin commit `a82bb13`, any patches. Note the GPL/public
  hosting implication: understand it before exposing a public hosted build;
  local personal use and local test servers are fine (not legal advice -
  tell the user to review licenses before public distribution).
- [x] **`docs/core-matrix.md`**: per-core load/video/audio/input/save/load/
  reset/ff/rewind/SRAM/unload results, known issues.
- [x] **`docs/QUESTIONS.md`**: only open questions; resolved ones summarized
  or removed with note. Add `docs/` links to `README.md`.
- Done when: docs match the actual code/commands (verify commands by running
  them once from a shell).

## 6.5 Clean reproducible build and final test sweep

- [x] **Scripts test runner**: `scripts/test_all.ps1` (or `node
  scripts/test_all.mjs`) runs sequentially: Godot `--import`, headless
  `tests/run_tests.gd` + scene tests, Node `run_all.mjs --require-all` (if
  env ROMs set, else prints SKIP clearly), Playwright E2E suites. Stops on
  first failure, prints one-line summaries.
- [x] **Clean rebuild proof**: remove/rename `~/mimi-nano-build` in WSL and
  `build/cores` + `build/web` on Windows, then run
  `wsl -d Ubuntu -- bash -lc "cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"`
  and `powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1`,
  then `scripts/test_all.ps1`. All four modules build, export verifies, tests
  pass. Record the commands and outputs in log.
- [x] **Git hygiene**: `git status --short` shows no build outputs/ROMs/saves;
  check `git ls-files` for accidental binaries (font/icon PNGs are expected;
  no `.wasm`, no `build/`, no `node_modules/`).
- Done when: clean rebuild + test sweep green and logged.

## 6.6 Final user verification

- [x] Fresh exported build served to desktop Edge and phone (adb reverse for
  dev; if installed PWA/WebAPK test requires HTTPS origin, ask the user
  before exposing any public tunnel or host, then test install + update).
- [x] Verify: first-run empty home -> import game -> play -> touch controls ->
  audio -> pause -> save/load -> rewind -> settings -> offline relaunch.
- [x] Final Progress log entry: date, commit hash, all suites summary counts,
  phone measurements, known limitations (e.g., localhost WebAPK note,
  untested physical gamepad if none available, shader status).
- [x] Give the user a concise summary with file paths, test evidence, and
  limitations.

**Phase 6 exit criteria**

- [x] Four-core matrix complete on desktop and phone with numbers in
  `docs/android-test.md` / `docs/core-matrix.md`.
- [x] Performance targets met or documented with measured evidence.
- [x] Stress E2E and clean rebuild pass; all headless, Node and E2E suites
  green with summaries in the log.
- [x] Docs and licenses complete; user-facing summary delivered.

---

# Appendix A - Mimi reference map (read-only source: `E:\Proyecto\mimi`)

Always read Mimi files before copying; adapt references to dropped features
in the same edit. Commit origin `a82bb13`.

| Mimi path | Nano action |
| --- | --- |
| `project.godot` | Adapt: remove MCP autoload/plugin, native extension; keep 1280x720/GL Compatibility aesthetic settings; add Nano autoloads |
| `src/theme/palette.gd`, `theme_factory.gd` | Copy |
| `assets/fonts/PressStart2P-Regular.ttf`, `PressStart2P-OFL.txt` | Copy |
| `src/i18n/strings.csv` | Copy then prune/adapt/add keys (both locales) |
| `src/autoload/config.gd` | Copy, prune dropped-feature defaults, add touch settings keys |
| `src/autoload/locale.gd` | Copy (keep CSV + translation fallback) |
| `src/autoload/controls.gd` | Copy, prune dropped actions; keep `mimi_*` hotkeys + joypad mapping |
| `src/autoload/sfx.gd`, `input_mode.gd` | Copy |
| `src/autoload/library.gd` | Rewrite web version (bridge-backed, four systems) keeping used API names |
| `src/autoload/core_options.gd` | Adapt: no probe/no WorkerThreadPool; runtime definitions + cache file |
| `src/autoload/core_manager.gd`, `artwork.gd` | Do NOT port |
| `src/core/core_catalog.gd` | Trim to 4 cores/systems; add Nestopia/NES, remove Mesen/others |
| `src/core/storage.gd` | Copy; add `force_fs_sync` hook/helper where needed |
| `src/core/rom_resolver.gd` | Do NOT port (ZIP extraction lives in JS bridge) |
| `src/ui/app.gd/.tscn` | Adapt: keep 480x270 SubViewport shell, ScreenFit, GameSurface, shader chain, wipes; drop art/boxart/CoreManager/etc.; add bridge/back/visibility/install hooks |
| `src/ui/home/*` | Adapt: keep tabs/tiles/search/favorites; drop box-art layers/folders/organizer; add ADD GAMES + empty state |
| `src/ui/player/player.gd/.tscn` | Adapt to WebHost; keep pause/gallery/rewind/touch/onboarding logic after pruning addons/disc/cemu/vita/PS3/dolphin |
| `src/ui/player/session_bridge.gd` | Adapt `LibretroHost` -> `WebHost`; remove option probe tasks, RomResolver, add-on sync, hardware backend plumbing |
| `src/ui/player/state_store.gd` | Copy/adapt keys for `rom://<id>` |
| `src/ui/player/pause_menu.gd`, `save_gallery.gd`, `rewind_carousel.gd` | Copy/adapt to WebHost + web persistence |
| `src/ui/player/player_launch.gd/.tscn` | Trim to direct start (no ZIP plan/add-ons) |
| `src/ui/player/game_post_process.gd` | Copy; verify on WebGL (5.6) |
| `src/ui/player/{cemu_title_store,nonpdrm_store,dolphin_cheat_store}.gd` | Do NOT port |
| `src/ui/settings/settings*.gd/.tscn`, `controller_settings.gd`, `core_settings.gd` | Copy/adapt and prune (5.4) |
| `src/ui/settings/{console_cores,addons_screen,rom_folders_screen,firmware_import_screen}.*` | Do NOT port |
| `src/ui/components/` | Copy only kept components (see 3.5); rewrite `touch_gamepad.gd` in 5.2; do NOT port cheats/disc/players/screen_layout/wii/file_explorer/favorite_organizer/folder_icon |
| `src/ui/models/` | Keep: controller_bindings, flash_guard, game_geometry, game_key, keyboard_model, nav_repeat, recent_games, favorite_games, screen_fit, shader_library, text_fit. Drop: azahar_data, cemu_title, cheat_model, disc_image, favorite_folders, file_explorer_model, game_art, ps3_package, screen_layout, vita_sfo, wii_controller_profile. Add: touch_layout.gd (5.1) |
| `native/thirdparty/libretro/libretro.h` | Copy byte-for-byte to `native/web/libretro.h` |
| `native/src/environment_dispatch.cpp`, `software_video.*`, `audio/*`, `input/input_bridge.*`, `libretro_host.cpp` | Reference only for writing `native/web/web_host.cpp` (no GDExtension, single-threaded, no Godot types) |
| `tests/run_tests.gd`, `tests/frontend_test.gd`, `tests/catalog_test.gd`, `tests/ui_*` | Reference/adapt pure + UI tests; drop suites for removed features |
| `tests/ui_touch_test.gd` `_make_gb_rom()` (~line 1039) | Port algorithm to `tests/web/node/make_gb_rom.mjs` |
| `addons/`, `native/` (rest), `mimi_libretro.gdextension`, `assets/core_manifest.json`, `assets/dolphin/`, `export_presets.cfg` (Windows/Linux) | Do NOT copy |

# Appendix B - Local test fixtures and command cheat sheet

Never commit ROMs or generated files. Local fixtures live under
`build/test_roms/` (gitignored).

| Core | Fixture | Env var | Source |
| --- | --- | --- | --- |
| gambatte | `build/test_roms/synthetic_gb.gb` | `MIMI_TEST_GB_ROM` (optional) | generated by `tests/web/node/make_gb_rom.mjs` |
| mgba | `build/test_roms/gba_test.gba` | `MIMI_TEST_GBA_ROM` | extract one `.gba` from `D:\ROM\GameBoyAdvance` (zip) |
| nestopia | `build/test_roms/nes_test.nes` | `MIMI_TEST_NES_ROM` | extract one `.nes` from `D:\ROM\NES` (zip) |
| snes9x | `build/test_roms/snes_test.sfc` | `MIMI_TEST_SNES_ROM` | extract one `.sfc`/`.smc` from `D:\ROM\SNES` (zip) |

Commands (PowerShell unless noted):

```powershell
$godot = "E:\Godot\Godot_v4.8-stable_win64_console.exe"
$adb   = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
$edge  = "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"

& $godot --headless --path "E:\Proyecto\mimi-nano" --import
& $godot --headless --path "E:\Proyecto\mimi-nano" -s tests/run_tests.gd
& $godot --headless --path "E:\Proyecto\mimi-nano" tests/ui_nav_test.tscn
powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1
node scripts/serve.mjs 8060 build/web
node tests/web/node/run_all.mjs --require-all
node tests/e2e/pwa_smoke.mjs
& $adb devices -l
& $adb reverse tcp:8060 tcp:8060
& $adb shell am start -a android.intent.action.VIEW -d "http://localhost:8060/?mimi_debug=1" com.android.chrome
& $adb shell dumpsys window | Select-String "mAwake="
cmd /c "adb exec-out screencap -p > build\screenshots\phone_shot.png"
```

WSL:

```powershell
wsl -d Ubuntu -- bash -lc "source ~/emsdk/emsdk_env.sh >/dev/null 2>&1 && cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"
```

# Appendix C - Known pitfalls (read before debugging)

1. **`JavaScriptBridge` outside web**: calling it in headless desktop tests
   when `OS.has_feature("web")` is false can return null or error. Guard all
   bridge access through `JsEnv`/`WebBridge`; make `WebHost` return safe
   errors off-web.
2. **JS buffer conversion**: only `ArrayBuffer`/typed arrays/DataView come
   back convertible; check `JavaScriptBridge.is_js_buffer` first. Never pass
   `PackedByteArray`/`Dictionary`/`Array` as JS arguments - use JSON strings,
   scalars, or base64 strings (`Marshalls.raw_to_base64`). Verify codec names
   with a probe.
3. **JS callbacks**: `JavaScriptBridge.create_callback` receives a single
   `Array` argument; keep a reference or it is freed. Prefer pull-polling from
   GDScript over callbacks.
4. **JSON numbers are floats**: cast every int read from `JSON.parse_string`
   (`int(d["width"])`), including frame meta, serials, sample rate, state
   ids. Compare string values carefully (booleans vs `"true"`).
5. **Emscripten memory growth**: never cache `Module.HEAPU8`/`HEAP16` views
   across calls that can allocate/grow memory (`_malloc`, serialize, option
   JSON, file writes). Re-read `Module.HEAPU8` every time, copy bytes out
   immediately (`.slice()`), and free WASM allocations.
6. **Pointers/strings**: `UTF8ToString(ptr)` must be called before the next
   shim call that reuses the string buffer. Use NUL-terminated strings for C
   string args (`stringToUTF8`/alloc helpers; verify exported runtime methods
   in 3.1.46).
7. **Worker + transfers**: after `postMessage(msg, [buf])` the sender's
   buffer is detached; never touch it again. Latest-frame slot on the main
   thread must replace older unconsumed frames (no unbounded queue); audio
   queue capped at ~1.5 s of stereo frames with oldest-drop counter.
8. **No threads in Godot web**: do not port `WorkerThreadPool`/`Thread` uses
   (Mimi's CoreOptionsCacheTask, Library scan, FileExplorer). Do all async
   work in JS workers/promises and poll from GDScript. Check
   `grep -rn "WorkerThreadPool\|Thread\.new\|Mutex\|Semaphore" src/`.
9. **Timers in background tabs**: mobile Chrome throttles/suspends worker
   timers when hidden; auto-pause on visibility hidden, reset pacing deadline
   on resume; never catch-up burst after being behind > 250 ms.
10. **Audio autoplay**: Web Audio stays locked until a user gesture. First
    tap must unlock; test after first tap only. Know which playback type
    works (Phase 1.8/3.4 finding). Keep `pull_audio` chunks bounded by
    `AudioStreamGeneratorPlayback.get_frames_available()`.
11. **IDBFS sync**: `JavaScriptBridge.force_fs_sync()` triggers asynchronous
    IndexedDB flush; in tests wait/verify before reload (poll a cross-page
    marker or allow ~1 s). Call it after config writes, saves, states, SRAM,
    option caches; not per frame. Normal (non-incognito) browser profile is
    required for persistence.
12. **Service worker**: Godot PWA export generates SW/manifest; do not
    hand-write a replacement SW from scratch. `post_export.mjs` must inspect
    actual generated files and add copied runtime files (`mimi_bridge.js`,
    `mimi_worker.js`, `cores/*`, `offline.html`) to precache. Dev server must
    send `no-store` for JS/WASM/PCK or stale SW/app files confuse tests; in
    Playwright use a fresh context per run.
13. **`http://localhost` vs HTTPS**: `localhost` (adb reverse) is a secure
    context for dev (SW, IndexedDB, WebAudio), but Chrome WebAPK installation
    requires a reachable HTTPS origin. Ask the user before exposing any
    tunnel/public host (storage is origin-scoped, so switching origins loses
    data). `file://` will not work.
14. **PowerShell binary redirection**: use `cmd /c "adb exec-out screencap -p
    > file.png"`; PowerShell `>` can corrupt binary output. Check
    `$LASTEXITCODE` after every native exe (`godot`, `adb`, `node`, `npm`).
15. **Phone state**: tests needing UI require the phone unlocked and awake
    (`adb shell dumpsys window | Select-String "mAwake="`); locked/off screen
    means touches do nothing. Keep USB debugging authorized. `adb reverse`
    persists per connection; re-add after replug.
16. **Canvas coordinates**: SubViewport uses 480x270 logical size with
    `size_2d_override_stretch`; touch events carry window positions, so map
    through `ScreenFit`/fitted rect; verify on scaled and DPR 2 cases.
    `touch-action:none` on canvas and body is required for raw touches.
17. **Session startup order**: in the shim follow `retro_set_environment` ->
    `retro_init` -> callback setters -> `retro_get_system_info` ->
    `retro_load_game` -> `retro_set_controller_port_device(ports 0..7,
    JOYPAD)` -> `retro_get_system_av_info`. Some cores register options only
    during load; capture definitions then.
18. **Env dispatch honesty**: unknown env commands must return `false` and
    log once `UNSUPPORTED env=<n> core=<name>`. Never return `true` blindly
    (cores branch on it). `SET_HW_RENDER` must return `false`.
19. **Pixel format + pitch**: handle `0RGB1555`, `XRGB8888`, `RGB565` and
    pitch in pixels; always write alpha 255; guard frame buffer bounds.
20. **Save state async**: `save_state` returns OK before bytes exist; the
    file placeholder is zero-bytes until worker data arrives. UI must show
    pending; `load_state` must not read a zero-byte placeholder. Clean up
    pending maps on stop/failure. State results are matched by request id.
21. **Rewind**: entries/thumbnails are async; avoid duplicate thumbnail
    requests; clear in-flight sets on stop/load/clear; frame numbers are the
    keys. Budget counts state + thumbnail bytes. `serialize_size()==0` means
    no rewind/save states (none of the four should hit this, but keep guard).
22. **Core option definitions**: JSON shapes must match Mimi (`values` as
    array of `{value,label}`, category fields). `GET_VARIABLE` must return the
    effective override or default; `GET_VARIABLE_UPDATE` true once after
    notify. Preserve libretro value strings exactly (e.g. `"enabled"`, not
    bool).
23. **Mimi port drift**: do not copy a Mimi file and leave `preload`s or
    type annotations pointing at `LibretroHost`/dropped models. After each
    port task run `--headless --import` and grep for errors. Godot `.uid`
    files may be generated; keep them with their scripts.
24. **Font/text fit**: Press Start 2P is fixed-width 1em per glyph; measure
    with `TextFit`, never eyeball. Spanish strings are longer; all static
    labels must fit or wrap at body sizes 8/9/10. No user-visible English
    literals; add keys to both locales.
25. **Test ROMs/licenses**: never commit ROMs, extracted cores or third-party
    binaries. Record core commits/licenses truthfully from the repos. Do not
    claim tests ran if env ROMs were missing (use `SKIP` output).

# Progress log

Append one line per completed task/phase:
`YYYY-MM-DD | Phase.Task | command or check | one-line result (counts/paths)`.
Also record phase exit-criteria verdicts with the evidence command.

| Date | Phase.Task | Check | Result |
| --- | --- | --- | --- |
| 2026-12-27 | Plan | AGENTS.md + PLAN.md written | Docs only; no app code yet |
| 2026-12-27 | 0.1-0.4 | baseline tools, templates, emsdk, repo | Godot 4.8 (`E:\Godot\Godot_v4.8-stable_win64_console.exe`), Node v22.23.5, npm, Python 3.13, Edge, adb; `web_*.zip` + version.txt installed in `4.8.stable`; emsdk 3.1.46 + cmake 3.31.5 in WSL Ubuntu; phone `ZY32JL6FX5 device`; git repo initialized in mimi-nano; Mimi untouched (reference commit a82bb13) |
| 2026-12-27 | 1.1-1.10 | `scripts\export_web.ps1`; `node tests/e2e/pwa_smoke.mjs` | build/web exported (index.wasm 32,012,415 B, index.pck ~514 KB, 26-file SW precache incl. all cores); PASS pwa_smoke 28/28; phone loads `http://localhost:8060` via adb reverse (CDP verified) |
| 2026-12-27 | 2.1-2.8 | `bash scripts/build_cores.sh all`; `node tests/web/node/run_all.mjs --require-all` | 4/4 modules built with emsdk 3.1.46 (patches in `native/web/patches/`); PASS gambatte (160x144, 17 opts, 18721 B state), mgba (240x160, 17 opts, 397888 B, 512 B SRAM), nestopia (602x224, 35 opts, 5429 B), snes9x (256x224, 43 opts, 823407 B, 2048 B), 600 frames each |
| 2026-12-27 | 3.1-3.5 | headless `tests/run_tests.gd`; Node smoke | WebHost/WebBridge/bridge/worker online; run_tests 260 checks, 0 failed (catalog, rom format, config, recent/favorites, WebHost offline, option cache, library sorting, models, StateStore, TouchLayout, TouchGamepad, i18n catalog/placeholders/fit) |
| 2026-12-27 | 4.1-4.5 | `slice_gb.mjs`; `library_flow.mjs` | PASS slice_gb 26/26 (launch, frames 160x144, audio, input, FF, pause, live options, save, rewind); PASS library_flow 46/46 (empty home, real file input import, dedupe, corrupt zip/txt errors, save/load/persist, rewind, recent/favorite, SRAM write->disk->reload->core read, delete) |
| 2026-12-27 | 5.1-5.8 | `touch_flow`; `android_polish`; `error_flows`; `stress`; `media_settings`; `captures` | PASS touch_flow 20/20 (mobile 1600x720 CDP touch: tabs, launch, GB+SNES layouts, multi-touch, slide, MENU pause); android_polish 34/34; error_flows 16/16; stress 10/10; media_settings 11/11 (remap screen, shader editor, live WebGL preview, exact restore); captures 45 PNG (32 locale screens en/es_MX + media extras) audited |
| 2026-12-27 | 6.1-6.3 | `core_matrix.mjs --require-all`; `test_all.ps1` | PASS core_matrix 76/76: Nestopia 256x224 59.9/56.9 fps 0 drops; Snes9x 256x224 60.1/56.8 fps 0 drops; mGBA 240x160 59.9/56.6 fps 0 drops; Gambatte 160x144 59.5/56.5 fps 0 drops (worker/presented, headless Edge); `scripts/test_all.ps1`: ALL SUITES PASSED |
| 2026-12-28 | 6.1-6.2, 6.6 | `phone_matrix.mjs`; `phone_shader.mjs` (moto g34 5G, Android 17, Chrome 159.0.8154.112, landscape 1600x720) | PASS phone_matrix 145/145: 4 ROMs imported through the real Android DocumentsUI picker; per core touch launch, 30 s perf (Gambatte 59.7/55.1 fps 0 drops; mGBA 59.7/54.3; Nestopia 60.1/55.0; Snes9x 60.1/56.6), multi-touch D-pad+A, pause/resume, FF 236-243 emulated fps, save/load slot 1, rewind restore, reset, exit; Android back, HOME return auto-pause + wake lock, Settings es_MX<->en, airplane-mode offline boot + play; PASS phone_shader 11/11 (Scale4x+Sharpen+CRT+LCD pixels differ from none and Scale4x, reset identical frame; 30 s stack: 59.7/52.2 fps, 0 audio drops, 75..219 ms lead) |
| 2026-12-28 | 6.5 | clean rebuild + `scripts/test_all.ps1` | Removed `~/mimi-nano-build`, `build/cores` and re-exported; `build_cores.sh all` re-cloned/pinned/patched/built all four from scratch (nestopia.wasm 2,114,126 B, snes9x.wasm 3,032,388 B, mgba.wasm 976,304 B, gambatte.wasm 641,581 B); `run_all --require-all` 4/4 on rebuilt modules; `export_web.ps1` produced build/web (index.pck 514,464 B); `test_all.ps1` ALL SUITES PASSED (run_tests 260, pwa 28, slice 26, library 46, touch 20, android_polish 34, error 16, stress 10, media 11, core_matrix 76); phone matrix 145/145 and phone shader 11/11 also ran on the rebuilt modules |



| 2026-12-28 | Follow-up: responsive UI, orange icon, installed WebAPK, real D:\ROM library | `scripts\export_web.ps1`; `scripts\test_all.ps1`; `run_tests.gd`; `phone_matrix.mjs`; `phone_responsive.mjs`; `phone_shader.mjs` (landscape + `MIMI_PHONE_ORIENTATION=portrait`); `phone_import_roms.mjs` (HTTPS origin); `phone_roms.mjs`; `phone_installed.mjs` | Responsive `Ui` autoload (CSS-px logical units, full-window portrait/landscape, safe areas, >=48px targets; no 480x270 letterbox; empty hint + compact header/keyboard fixes). Orange `icon.svg` rasterized by `make_icons.py`; manifest icons curated; notranslate meta. Desktop ALL SUITES PASSED (run_tests 302, pwa 31, slice 26, library 46, touch 26, android_polish 34, error 16, stress 10, media 11, responsive_flow 79, core_matrix 76). Phone: matrix 149/149 (59.7-60.1 worker / 55.0-55.9 presented fps, 0 drops), responsive 34/34, shader 12/12 + 12/12, import 103/103 on HTTPS origin (GB 32, NES 10, SNES 22, GBA 39), roms 103/103 unique booted (0 failures/retries), installed WebAPK `org.chromium.webapk.a53530f70f21586cc_v2` 44/44 (launcher icon, standalone 411x817/817x383, orange icon 131088 orange/0 blue px, 26-entry cache `1798496940|2521467`, airplane-mode cold start from icon with 103 titles and offline GBA play). `build/web` has 0 ROM/archive files; temporary HTTPS tunnel exposed only build/web. Final export index.pck 574,224 B, index.wasm 32,012,415 B |
| 2026-12-28 | Follow-up 35: Android Home gestures, es_MX default, hold FF/rewind, A/V sync, GPL/Pages | `scripts\test_all.ps1`; `phone_controls.mjs`; `phone_import_roms.mjs`; `phone_installed.mjs`; `deploy_pages.ps1` | Home: bottom nav, 2x2 systems, scrollable grid with inertia, one-tap launch, horizontal tab swipe, long-press sheet, Android back layers; default `es_MX`; video delay follows measured audio pipeline (phone outputLatency 192 ms; lead avg ~55 ms; video delay ~225 ms; drops 0); transport dock holds rewind/FF; GPL-2.0 + notices + `/source/` archive; GitHub Pages public site + new WebAPK `org.chromium.webapk.a51174e7cb6ba3df4_v2`; see `docs/android-test.md` |

| 2026-12-29 | Follow-up 35b: controller layout never overlaps game (portrait + landscape), background auto-pause timing, phone verification | `run_tests.gd`; `scripts\test_all.ps1`; `responsive_flow.mjs`; `transport_flow.mjs`; `phone_controls.mjs`; `phone_responsive.mjs`; `phone_matrix.mjs`; `phone_installed.mjs`; `phone_roms.mjs`; `deploy_pages.ps1` | Portrait: fixed stale UI SubViewport draw (`TouchGamepad._mark_dirty` requests App repaint; debug `touchpad_dirty_requests`) so transport row (123x52, y=394) and all controls render below video (y=8..378); `transport_flow` asserts no control overlaps `video_rect`. Landscape: `PlayerLayout.landscape_regions()` reserves a 54-56 px top strip (shoulders, SEL/START, centered Rebobinar/MenÃº/Avance rÃ¡pido) + 148-198 px side panels (D-pad/face); video fits only the centre rect (phone 817x327: 303.3x273 at 256.8,54; controls never overlap video; transport gap 130-153 px). Home portrait system chips strip 104 px (48 px chips). App frame-gap background threshold 900 ms. Phone: `phone_controls` 41/41 (audio lead avg 62.5 ms, outputLatency 191.7, pipeline 254.2, video delay 234.2, residual 20 ms, drops 0, underruns +1), `phone_responsive` 35/35, `phone_matrix` 149/149 (presented 55.2-57.1 fps), `phone_installed` 50/50, `phone_import_roms` 103/103 on Pages origin, `phone_roms` 103/103 unique (0 failures/retries), `pages_smoke` 11/11. Headless `run_tests` 304 checks; desktop `responsive_flow` 80/80, `transport_flow` 27/27, `touch_home` 33/33. See `docs/android-test.md`, `docs/core-matrix.md`. |
| 2026-12-29 | Follow-up 36: pure black PWA bars, gesture-first Settings, English Select/Start in es_MX, Spanish README | `run_tests.gd`; `scripts\test_all.ps1`; `settings_touch.mjs`; `phone_responsive.mjs`; `phone_controls.mjs`; `phone_installed.mjs`; `deploy_pages.ps1` | `theme-color`/manifest `theme_color` `#000000` (splash ink `#12141c`); old WebAPK uninstalled/reinstalled as `org.chromium.webapk.aa27dcb50f148b24c_v2` to update Android nav bar; status/nav bars sampled `[0,0,0]` in portrait and landscape. New `touch_gesture.gd`/`touch_scroll.gd`/`option_picker_sheet.gd`/`edge_swipe_back.gd`: drag/fling scroll anywhere over Settings lists without activating rows, focus restore, 2-option direct toggle, 3+ option bottom sheet, horizontal value swipe, left-edge back across settings/sub-screens/overlays/pickers/modals, 56 px rows, wrapped help band. Labels: SELECT/START and Select/Start in both locales. README Spanish. Desktop ALL SUITES PASSED: run_tests 373, core smoke 4, pwa 32, slice 26, library 46, touch 26, android_polish 35, error 16, stress 10, media 11, settings_touch 48, responsive_flow 80, touch_home 33, transport_flow 27, core_matrix 76. Phone: phone_responsive 42/42, phone_controls 43/43 (lead 58 ms, output 191.7, pipeline 249.7, video delay 229.7, drops 0), phone_installed 58/58 (black bars, SELECT/START, 103 ROMs offline). Pages commit `5b945aaa710f`, source archive 20,949,240 B. |
| 2026-12-29 | Follow-up 37: save export/import ZIP + Flash Guard metric | `scripts\test_all.ps1`; `flash_metric.mjs`; `flash_guard.mjs`; `save_backup.mjs` | `settings.export_saves/import_saves` and `flash_guard` rows added. Backup: `SaveBackup` manifest/plan + `SaveBackupService` + bridge stored-ZIP download and validated file-input import (CRC/caps, ROM SHA-256 matching, preview new/replaced, cancel/confirm, local-key writes + IDBFS sync). Flash Guard: `web/flash_metric.js` 32x18 metric in worker attached to delayed frames, `WebHost.get/reset_flash_metric`, Player/`GamePostProcess` exposure, Settings Off/Standard/Strong, reset on load/rewind/reset/mode change/exit; scaler changes keep envelope. Desktop ALL SUITES PASSED: run_tests 402, flash_metric 13, core smoke 4, pwa 32, slice 26, library 46, touch 26, android_polish 35, error 16, stress 10, media 11, settings_touch 48, flash_guard 23, save_backup 46, responsive 80, touch_home 33, transport 27, core_matrix 76. Phone: phone_responsive 42/42; Flash protection bottom sheet + Strong dimming matched App exposure; real tap export saved `MimiNano-Saves-20261229-1802.zip` (1,293,711 B) to Android Downloads; DocumentsUI import previewed 5 games (2 replaced saves, 1 new state, 4 replaced states), restored 2 saves + 5 states, relaunch verified restored SRAM and state slot 0 (phone feature verification 15/15). Pages deployed final commit f4b84b5 (`flash_metric.js` 200, `version.json` matches). |

| 2026-12-31 | Follow-up 38: RTC, quick resume, audio latency modes, per-game core options, library export/import ZIP, rewind settings, es_MX core options, battery-friendly worker | `bash scripts/build_cores.sh all`; `node tests/web/node/rtc_test.mjs`; `run_tests.gd`; `scripts\test_all.ps1`; `node tests/e2e/features_flow.mjs`; `node tests/e2e/library_portability.mjs` | Core shim adds RETRO_MEMORY_RTC accessors (4 modules rebuilt); RTC persisted to `user://saves/<id>.rtc` and in save backups; worker restores RTC on relaunch. Settings adds Audio latency (sync/balanced/low_latency), Quick resume, Rewind on/off + 15/30/60 frames + 16/32/64 MB, Export/Import library; live core options scope Global/This game; es_MX translations for all core option labels/infos via generated table. Worker timer now sleeps while paused and wakes on frame deadlines (stats `worker_tick_count`/`worker_log_poll_count`; new e2e asserts ticks stop while paused). Back guard deferred step-back fix. Evidence: `run_tests` 471 checks, 0 failed; `rtc_test` 6/6; `features_flow` 58/58 (RTC, quick resume, latency modes, per-game/es_MX options, rewind settings, RTC backup, battery: 168 ticks/93 frames in 1.6 s playing vs 0 ticks/0 log polls paused); `library_portability` 40/40; `phone_battery` on the moto g34 12/12 (playing 442 ticks/230 frames in 3 s; paused 0 ticks/0 log polls/0 frames; resume continues; quick-resume sheet Continue 761x52; es_MX live options); final `scripts\test_all.ps1` on the re-exported build: exit 0, ALL SUITES PASSED (godot import, run_tests 471, make_gb_rom, rtc_test 6, flash_metric 13, core smoke 4/4, pwa_smoke 32, slice_gb 26, library_flow 46, touch_flow 26, android_polish 35, error_flows 16, stress 10, media_settings 11, settings_touch 48, flash_guard 23, save_backup 46, responsive_flow 80, touch_home 33, transport_flow 27, features_flow 58, library_portability 40, core_matrix 76); phone numbers and desktop/phone battery measurements in `docs/android-test.md` follow-up 38.
| 2026-12-31 | Follow-up 39: on-demand UI SubViewport redraw (battery) + per-game cheats (pause menu) | `bash scripts/build_cores.sh all`; `node tests/web/node/cheat_test.mjs`; `run_tests.gd`; `node tests/e2e/ui_redraw.mjs`; `node tests/e2e/cheats_flow.mjs`; `scripts\test_all.ps1`; `node tests/e2e/phone_battery.mjs`; `node tests/e2e/phone_cheats.mjs` | UI SubViewport renders UPDATE_ONCE per request and UPDATE_DISABLED at rest; `Ui.redraw_sink`/`Ui.request_redraw()`, `ui_input_watcher.gd` requests on every input event, App requests on config/locale/library/focus/window/back, timed paths request explicitly (TouchScroll fling/cue then sleeps, CardButton 0.8 s selection sweep then static accent, Home clock/inertia/install CTA, Settings help/status/polls, ControllerSettings timeout, SaveGallery/rewind polls, Player launch/onboarding/message). Debug keys `ui_update_mode/ui_continuous/ui_continuous_frames/ui_once_count/ui_redraw_requests`. Core cheat API: shim `mimi_core_cheat_reset/cheat_set` exports (4 modules rebuilt), worker `cheats` in start + `cheats_apply`, re-applied after reset/state/rewind, `cheats_applied {count,supported}`, capability `cheats=true`. Bridge `.cht` picker (accept `*/*`, 256 KiB), `startSession` forwards cheats, snapshot `cheats_applied/cheats_supported`; WebHost `apply_cheats` buffered/live; CoreCatalog cheats true for all four. `CheatModel` (retro-only .cht parse/add/toggle/remove/merge, 128 max), `Config.cheats` keyed by ROM id + cleanup on game delete; `CheatsPanel` in pause menu (9 rows, id `cheats` after `core_settings`): per-row toggle/remove, Import `.cht`, Add dialog with VirtualKeyboard, es_MX copy (25 new keys), touch/back/keyboard/gamepad. Evidence: `run_tests` 494 checks 0 failed (new `_test_cheats`); `cheat_test` 18/18 (Gambatte + mGBA cheat calls, frames continue); desktop `scripts\test_all.ps1`: ALL SUITES PASSED (`ui_redraw` 32/32, `cheats_flow` 35/35, `pwa_smoke` 32, `slice_gb` 26, `library_flow` 46, `touch_flow` 26, `android_polish` 35, `error_flows` 16, `stress` 10, `media_settings` 11, `settings_touch` 48, `flash_guard` 23, `save_backup` 46, `responsive_flow` 80, `touch_home` 33, `transport_flow` 27, `features_flow` 58, `library_portability` 40, `core_matrix` 76, core smoke 4/4); phone `phone_battery` 19/19 (Home/playing/paused `ui_once=0`, `ui_update_mode=0`, 0 continuous frames; worker 468 ticks/239 frames in 3 s playing) and `phone_cheats` 18/18 (touch add/toggle/remove, real DocumentsUI `.cht` import from Downloads, Android back layers, persistence after Continue). Chrome CPU on phone stayed ~140% paused because the Godot root WebGL loop/compositor still runs each rAF; documented honestly in `docs/android-test.md`. |
