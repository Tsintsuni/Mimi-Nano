# AGENTS.md - Mimi Nano, a Web/PWA Libretro Front-End

Read this file fully before touching anything. It is written so a small, fast,
less capable model can follow it without guessing. When this file and your
instinct disagree, this file wins. When this file is silent, ask the user
instead of inventing an answer.

Then read `PLAN.md` in this directory. It is the ordered checklist of work.
Find the first unfinished phase and follow it step by step. Do not skip phases
and do not start a phase until the previous phase's exit criteria pass.

---

## 1. What this project is

Mimi Nano is an **installable Progressive Web App** for Android Chrome (and
desktop Chromium browsers) that runs four libretro emulator cores compiled to
WebAssembly. It is built with **Godot 4.8 Web export (GL Compatibility /
WebGL2)** and reuses the frontend of the existing Mimi project, trimmed for
the web.

Supported systems and cores (the only four):

| System | Core | Module id | Extensions |
| --- | --- | --- | --- |
| NES | Nestopia (`nestopia_libretro`) | `nestopia` | `.nes`, `.unf` |
| SNES | Snes9x current/libretro "modern" (`snes9x_libretro`) | `snes9x` | `.sfc`, `.smc` |
| Game Boy Advance | mGBA (`mgba_libretro`) | `mgba` | `.gba` |
| Game Boy / Game Boy Color | Gambatte (`gambatte_libretro`) | `gambatte` | `.gb`, `.gbc` |

Software video and audio only. Single-threaded Godot Web export. No threads,
no `SharedArrayBuffer`, no `COOP`/`COEP` headers, no GDExtension. The game runs
in a Web Worker so emulation is not tied to the Godot render loop.

The frontend is a trimmed copy of Mimi (`E:\Proyecto\mimi`, commit `a82bb13`):
480x270 logical canvas, Picotron-inspired pixel theme, 16-color palette,
English + Mexican Spanish (`en`, `es_MX`), controller-first and touch-first UI,
home (Systems / Recent / Favorites), player, pause menu, save-state gallery,
rewind carousel, settings, core options, and the shader/Flash Guard chain
(defaulting to "No shaders").

Target Android device: Motorola moto g34 5G (`fogos`), Android 17 / Chrome 159,
720x1600 physical screen, arm64-v8a.

**Out of scope for v1 (do not build or port these):**
- Any other emulator core; hardware rendering; Vulkan/OpenGL core contexts.
- GDExtension, native Windows/Linux exports, `LibretroHost` C++ class in Godot.
- Core downloader/updates, `core_manifest.json`, signatures, BIOS/firmware
  checker/importer, game add-ons (DLC/updates), disc/PS2/PS3/Vita/Wii/Wii U
  handling, console core picker, per-console core selection, Wii controller
  panel, Cemu screen-layout panel, box art (local or online), physical
  folder scanning/file explorer, favorites folders/organizer, and EXIT APP.
  (Per-game libretro cheats were added in Follow-up 39; see section 11.)
- Desktop-only networking features, multitap, retro achievements, netplay.

When something is not listed as in scope, it is out of scope. Ask the user
before expanding scope.

---

## 2. How to work (protocol)

1. Read `AGENTS.md` and `PLAN.md` at the start of every work session.
2. Work on exactly one phase at a time, in order. Inside a phase, do the
   numbered tasks in order. Keep each change small enough to verify.
3. After each task, run that task's check command. If it fails, fix it before
   moving on. If it fails twice on the same step, stop, write what you tried,
   the exact error and the options you see into `docs/QUESTIONS.md`, and ask
   the user. Do not silently work around it or change the architecture.
4. Leave the repository in a state that imports/exports at the end of every
   task. Never leave half-deleted files with broken `preload()`s.
5. Record completion by editing `PLAN.md` checkboxes and adding a short line
   to the **Progress log** there: date, phase/task, command run, observed result.
6. If architecture, an interface, or a stored format changes, update this
   file (`AGENTS.md`) and `PLAN.md` in the same change. Keep this file honest.
7. Do not commit ROMs, BIOS files, saves, states, core sources, generated core
   modules (`*.js`/`*.wasm` under `build/cores/`), `build/`, `.godot/`, or
   `node_modules/`. They are all in `.gitignore`.
8. Commit locally only when a task or phase is green (small commits). Never
   push anywhere. Do not touch git history of `E:\Proyecto\mimi`.

---

## 3. Golden rules (never break these)

1. **`E:\Proyecto\mimi` is read-only reference.** Never modify, create, delete
   or "fix" anything there. All work happens in `E:\Proyecto\mimi-nano`.
2. **No native Godot extension on web.** Godot talks only to the GDScript
   `WebHost` facade. `WebHost` talks only to `window.MimiBridge` (JS) and the
   worker. Only the Emscripten module inside the Web Worker calls `retro_*`.
3. **Single-threaded Godot web export.** `variant/thread_support=false`,
   `variant/extensions_support=false`, no `SharedArrayBuffer`, no COOP/COEP
   requirement. Do not use `Thread`, `WorkerThreadPool`, or blocking waits in
   runtime code. `JavaScriptBridge` calls are synchronous only on the main
   thread and must be short.
4. **Never block on the worker.** `Atomics.wait` is forbidden (no SAB). All
   requests to the worker are asynchronous messages with request ids. Startup
   uses the existing `get_startup_status()` polling handshake (`0 pending`,
   `1 ready`, `2 failed`).
5. **Binary boundary rules** (see section 6.3):
   - JS -> GDScript buffers: only via `JavaScriptObject` + `is_js_buffer()` +
     `js_buffer_to_packed_byte_array()`.
   - GDScript -> JS: never pass a `PackedByteArray` or big array as a JS
     argument. Use small scalars, JSON strings, or base64 strings.
   - ROM bytes never enter GDScript. The JS bridge owns the ROM bytes in
     IndexedDB and hands them to the worker. GDScript only sees metadata.
6. **Storage rules.** Runtime data never goes into `res://`. Godot `user://`
   (IDBFS/IndexedDB) stores config, metadata, saves and save states. ROM
   binaries live in JS-owned IndexedDB (`mimi-nano` database, `roms` store).
   Call `JavaScriptBridge.force_fs_sync()` after important `user://` writes
   (config changes, saves, states, SRAM). Headless tests never touch the
   network or real ROMs unless explicitly gated by an environment variable.
7. **Do not guess APIs.** Godot 4.8 docs, the core repo's own Makefile/README,
   and a tiny experiment beat memory. If a Godot, Emscripten, libretro or core
   API is unclear: test it with a 10-line probe, or write the exact question
   in `docs/QUESTIONS.md` and ask the user. Never invent an API.
8. **Small steps, measured.** One change, one build/check, then the next.
   Never produce a large unverified change set. Measure (frames, fps, audio
   drops, sizes) before claiming performance.
9. **Keep the UI contract.** Internal canvas stays 480x270 (nearest filtered;
   window-resolution GameSurface for game video as in Mimi). Colors come from
   `MimiPalette`/theme only. No hardcoded user-visible English: every string
   goes into `src/i18n/strings.csv` with both `en` and `es_MX`; use
   `Locale.t(...)`. Every interactive control must work with touch and with
   controller/keyboard. New/changed strings and layouts must pass the TextFit
   checks in both locales.
10. **Hot paths stay lean.** No allocations per frame in C++ libretro
    callbacks (preallocate buffers); no `print()` spam per frame; no
    `load()`/`get_node()` in `_process`; reuse the `ImageTexture` while frame
    size is unchanged; never queue unbounded audio/frame/state data. Drop old
    frames and cap audio queues (section 6.4).
11. **All four cores must keep working.** A change that fixes one core must not
    break the other three. Run the Node core smoke tests for all four at the
    end of any host/worker change.
12. **Ask the user before** exposing a dev server publicly (tunnels/hosts),
    adding dependencies outside the paths listed here, changing the four-core
    scope, or shipping GPL core binaries to a public host.

---

## 4. Environment and commands

Verify tools before relying on them. If a listed path is missing, stop and tell
the user; do not install random alternatives.

| Item | Location / value |
| --- | --- |
| Godot 4.8 (CLI, use this in scripts) | `E:\Godot\Godot_v4.8-stable_win64_console.exe` |
| Godot 4.8 (GUI) | `E:\Godot\Godot_v4.8-stable_win64.exe` |
| Target project | `E:\Proyecto\mimi-nano` |
| Read-only reference project | `E:\Proyecto\mimi` (Mimi commit `a82bb13`; untracked `native/thirdparty/godot-cpp/` is pre-existing) |
| Godot export templates dir | `C:\Users\Laptop\AppData\Roaming\Godot\export_templates\4.8.stable` |
| WSL distro | `wsl -d Ubuntu` (x86_64; has `make`, `gcc`, `g++`, `git`, `python3`; no emsdk/cmake/ninja initially) |
| Emscripten SDK (to install) | `~/emsdk` inside WSL Ubuntu, pinned to **3.1.46** (RetroArch web player pin) |
| Node / npm | Node v22.23.5, npm/npx on PATH |
| Windows Python | Python 3.13 on PATH |
| Desktop Chromium for tests | Edge: `C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe` |
| Android phone (ADB serial) | `ZY32JL6FX5` (Motorola moto g34 5G, Android 17, Chrome 159, 720x1600, arm64) |
| adb (not on PATH) | `C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe` |
| Local test ROMs (never commit) | `D:\ROM\NES`, `D:\ROM\SNES`, `D:\ROM\GameBoy`, `D:\ROM\GameBoyColor`, `D:\ROM\GameBoyAdvance` (mostly `.zip`) |
| Reference only, never shipped | `C:\Users\Laptop\Downloads\2026-12-27_RetroArch.7z` |

Known gaps to close in Phase 0 (re-verify; the user may have installed them):
- The `4.8.stable` templates directory contains Windows templates but **no
  `web_*.zip`**. Download the official Godot 4.8-stable export templates
  (`.tpz`, a zip) and extract the `templates/web_*.zip` files plus
  `version.txt` into that directory without deleting existing templates.
  Canonical URL pattern (verify with `curl -I` first; if it 404s, find the
  official 4.8-stable download page or ask the user):
  `https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_export_templates.tpz`
- Emscripten is not installed. Install 3.1.46 in WSL (Phase 0).

### Commands

Godot project checks (PowerShell):

```powershell
$godot = "E:\Godot\Godot_v4.8-stable_win64_console.exe"
& $godot --headless --path "E:\Proyecto\mimi-nano" --import
& $godot --headless --path "E:\Proyecto\mimi-nano" -s tests/run_tests.gd
```

Godot Web export (use the exported preset name; see `export_presets.cfg`):

```powershell
& $godot --headless --path "E:\Proyecto\mimi-nano" --export-release "Web" "build\web\index.html"
```

WSL / Emscripten:

```powershell
wsl -d Ubuntu -- bash -lc "source ~/emsdk/emsdk_env.sh >/dev/null 2>&1 && emcc --version"
wsl -d Ubuntu -- bash -lc "cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"
```

Local server, phone over USB (secure context: `http://localhost` is exempt
from HTTPS requirements):

```powershell
node scripts/serve.mjs 8060 build/web
$adb = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
& $adb devices
& $adb reverse tcp:8060 tcp:8060
& $adb shell am start -a android.intent.action.VIEW -d "http://localhost:8060/" com.android.chrome
```

- The phone must be **unlocked** for UI/interaction tests. Check with
  `& $adb shell dumpsys window | Select-String "mAwake="`.
- `adb reverse` works with the phone in airplane mode (USB only) - that is how
  we test service-worker offline mode on the device.
- Work from WSL: keep cloned core sources, emsdk and build directories under
  the WSL home (`~/mimi-nano-build/`, `~/emsdk`), not under `/mnt/e` (slow,
  permission differences). Only read the repo from `/mnt/e` and copy final
  outputs to `E:\Proyecto\mimi-nano\build\cores\`.

---

## 5. Repository layout (target)

```
E:\Proyecto\mimi-nano\
├─ AGENTS.md, PLAN.md, README.md
├─ project.godot, export_presets.cfg, .gitignore, icon.svg
├─ assets/                  # open-licensed font + icons copied from Mimi
├─ src/                     # GDScript frontend (trimmed Mimi + web host)
│  ├─ autoload/             # Config, Locale, Controls, Sfx, InputMode, Library, CoreOptions
│  ├─ core/                 # core_catalog.gd, storage.gd, rom_format.gd (pure import rules)
│  ├─ i18n/strings.csv      # single source of UI copy (en, es_MX)
│  ├─ theme/                # palette.gd, theme_factory.gd
│  ├─ web/                  # web_host.gd, web_bridge.gd, js_env.gd (GDScript side)
│  └─ ui/                   # app, home, player, settings, components, models
├─ web/                     # hand-written web runtime (tracked)
│  ├─ mimi_bridge.js        # main-thread JS bridge (window.MimiBridge)
│  ├─ mimi_worker.js        # classic Web Worker; loads one core module per session
│  ├─ head_include.html     # injected into exported index.html <head>
│  ├─ icons/                # 144/180/192/512/maskable PNGs
│  └─ offline.html          # localized fallback offline page (Phase 5)
├─ native/
│  └─ web/                  # tracked C++ host shim + build helpers (no core sources)
│     ├─ libretro.h         # copy of E:\Proyecto\mimi\native\thirdparty\libretro\libretro.h (do not edit)
│     ├─ web_host.cpp / web_host.h
│     ├─ core_sources.json  # repo URLs + pinned commit hashes + license fields
│     └─ patches/           # optional per-core patches (tracked, applied by build script)
├─ scripts/                 # build_cores.sh, export_web.ps1, post_export.mjs, serve.mjs
├─ tests/                   # headless Godot tests, Node core tests, e2e Playwright tests
├─ docs/                    # architecture.md, build.md, android-test.md, third_party.md, QUESTIONS.md
└─ build/                   # GITIGNORED outputs: build/cores/, build/web/, build/test_roms/
```

Tracked vs generated:
- `web/` and `native/web/` are source and are committed (small).
- `build/cores/<core>.js` and `<core>.wasm` are generated by `scripts/build_cores.sh`
  and are **never committed**. `scripts/export_web.ps1` copies them into the
  export and fails loudly with instructions if any of the four is missing.
- Exported app lives in `build/web/` (gitignored).
- Test ROMs extracted for local tests live in `build/test_roms/` (gitignored).

Script rules: every script is re-runnable, idempotent, prints what it does, and
exits non-zero with a clear message on failure (PowerShell:
`$ErrorActionPreference = "Stop"` and check `$LASTEXITCODE` after native
commands). No secrets in the repo.

---

## 6. Architecture and contracts

### 6.1 Runtime components

```
Android Chrome / Desktop Chromium (HTTPS or http://localhost)
└─ Godot 4.8 Web export (single-threaded, WebGL2, GL Compatibility)
   ├─ GDScript UI: App, Home, Settings, Player, Pause, SaveGallery, Rewind,
   │               CoreOptionsPanel, ShaderPanel, TouchGamepad, autoloads
   ├─ SessionBridge  (existing Mimi class, adapted)
   │    └─ WebHost (src/web/web_host.gd)  -- mimics the LibretroHost API
   │         └─ WebBridge (GDScript wrapper around window.MimiBridge)
   └─ window.MimiBridge (web/mimi_bridge.js, main thread)
        ├─ hidden <input type="file"> ROM picker + IndexedDB "mimi-nano" (roms)
        ├─ latest RGBA frame slot / bounded audio queue / state results / logs
        ├─ browser services: audio unlock, wake lock, vibrate, visibility,
        │  safe-area probe, install prompt, back guard, PWA update helpers
        └─ Worker lifecycle: one Worker per game session
             └─ mimi_worker.js
                  ├─ importScripts("cores/<id>.js") -> createMimiCore() factory
                  ├─ Emscripten module = our host shim + ONE statically linked core
                  ├─ pacing loop, input, core options, save states, SRAM snapshots
                  └─ rewind ring (raw states + downscaled RGBA thumbnails)
```

Rules:
- **One worker per session.** Created on `start_session`, terminated in
  `stop_session`. No worker reuse across games (simplest and frees WASM memory).
- **One core per module.** Each of the four modules is built by linking
  `native/web/web_host.cpp` with that core's `*_libretro_emscripten.bc`.
  All modules export the same factory name (`createMimiCore`) and C API; they
  are never loaded in the same JS context at the same time.
- **Core path names in GDScript** stay logical catalog names/base names from
  `core_catalog.gd` (`nestopia_libretro`, `snes9x_libretro`, `mgba_libretro`,
  `gambatte_libretro`). `WebHost` maps the base name to module id/files
  (`cores/nestopia.js|wasm`, etc.). Never build real filesystem paths for cores.
- **No `LibretroHost` class.** Remove `native/` GDExtension references, the
  `mimi_libretro.gdextension` manifest, and any `LibretroHost` type annotations
  from GDScript. Replace them with `WebHost`.
- **`JavaScriptBridge` only exists in web exports.** All calls to it live in
  `src/web/` and are guarded so headless Godot tests of pure models still work.
  On non-web (if you run the editor headlessly), `WebHost` returns safe
  errors; never call `JavaScriptBridge` when `not OS.has_feature("web")`.

### 6.2 WebHost API contract

`WebHost` (`src/web/web_host.gd`, `class_name WebHost extends RefCounted`)
exposes the subset of Mimi's `LibretroHost` API that the kept UI uses. Keep
these names/semantics so `SessionBridge`, `Player`, `SaveGallery`,
`RewindCarousel`, `CoreOptionsPanel` and tests carry over with minimal edits.
Callers must still be checked with grep when porting.

Lifecycle / config:
- `set_preferred_hw_render(backend: String)` -> no-op (always software; store).
- `set_target_refresh_rate(hz: float)`, `set_ui_language(locale: String)`,
  `set_rewind_enabled(enabled: bool)`, `set_rewind_budget_bytes(bytes: int)`,
  `set_rewind_interval_frames(frames: int)` - buffer before start; forward
  after start. Defaults: 60 Hz, current locale, rewind enabled, 32 MiB budget,
  interval 30 frames (existing Config/Library callers may override).
- `start_session(core_path: String, rom_path: String, content_key: String = "") -> Error`
  - Validates core id (from catalog), extracts game id from `rom_path` (format
  `rom://<sha256>` or `content_key`), asks `MimiBridge.startSession(json)`.
  - Returns `OK` once the request is accepted (never waits for loading).
  - `get_startup_status()` returns `{ "state": 0, "error": "" }` while
  pending, `{ "state": 1, "error": "" }` when ready, and
  `{ "state": 2, "error": "<diagnostic>" }` on failure. `is_running()` is
  true only once state is 1 (and false after `stop_session`).
- `stop_session()` - posts stop and immediately terminates the worker, clears
  all queues/callbacks, sets running false. Safe to call repeatedly.
- `is_running() -> bool`, `is_paused() -> bool`
- `set_paused(paused: bool)`, `reset()`, `set_fast_forward(enabled: bool)`,
  `is_fast_forward() -> bool`
- `get_status() -> Dictionary` - include at least:
  `running`, `paused`, `fast_forward`, `frame_rate`, `capabilities`
  (`{save_states, rewind, cheats=true, disk_control=false, fast_forward=true}`),
  `geometry`, `sample_rate`, `width`, `height`, `frames`, `fps`,
  `audio_buffered_frames`, `audio_dropped_frames`, `audio_pushed_frames`,
  `rewind_entries`, `rewind_total_bytes`, `rewind_checkpoint_only=false`,
  `pending_ops`, `last_error`.
- `get_core_info() -> Dictionary` -> `{ "name": ..., "version": ... }`
  (from `retro_get_system_info`, available after startup ready).

Video / audio:
- `poll_video() -> Texture2D` - call once per frame. If a new worker frame
  arrived, convert RGBA8 bytes to an `Image`, update/reuse an `ImageTexture`
  (recreate only when dimensions change) and return it. If no new frame,
  return `null` (callers keep showing the previous texture). Frames are opaque
  (alpha 255).
- `get_video_geometry() -> Dictionary` - `{ "base_width": int,
  "base_height": int, "max_width": int, "max_height": int,
  "aspect_ratio": float, "revision": int }`. `revision` increments on change.
  Comes from `retro_get_system_av_info` and geometry env updates.
- `pull_audio(max_frames: int) -> PackedVector2Array` - pops up to
  `max_frames` stereo frames from the WebHost audio queue, converted from
  interleaved Int16 to `Vector2(left/32768.0, right/32768.0)`. Never returns
  more than `max_frames`.
- `get_audio_sample_rate() -> int` (from `retro_get_system_av_info.timing.sample_rate`),
  `get_audio_pushed_frames() -> int`, `get_audio_dropped_frames() -> int`.

Input:
- `set_input_button(port: int, button: int, pressed: bool)` - libretro joypad
  id `0..15`; diffed by SessionBridge already; forward to worker (post only
  changed values; SessionBridge handles diffing, WebHost just sends).
- `set_input_axis(port: int, stick: int, axis: int, value: int)` (`-32768..32767`)
- `set_input_pointer(port: int, slot: int, active: bool, x: int, y: int)` and
  `clear_input_pointers(port: int = 0)` - not used by these four cores; keep
  no-op/safe stubs so Player/SessionBridge call sites compile.
- `clear_input()` - releases all buttons/axes in worker (used on blur/modal).

Core options:
- `set_core_option(key: String, value: String)` - before start: buffer in an
  options dict sent with the start message; after start: post `set_option`.
- `get_core_options() -> Dictionary` - effective overrides/values map.
- `get_core_option_definitions() -> Array` - definitions reported by the core
  at/after load, same shape as Mimi's native host output:
  `{ "key", "label", "info", "category_key", "category_label", "default",
  "values": [ {"value", "label"}, ... ] }`. Empty until startup ready.
  Mirror the exact JSON-shape construction from
  `E:\Proyecto\mimi\native\src\libretro_host.cpp` (`register_option_definitions*`,
  around the `"key"`/`"values"` assignments).
- `notify_options_changed()` - post `options_changed`; worker calls the shim's
  set-variables-updated flag so the core sees `GET_VARIABLE_UPDATE = true`
  once, then false.
- `start_option_probe(core_path) -> Error`, `get_option_probe_status() ->
  Dictionary`, `stop_option_probe()` - **not supported on web**. Return
  `ERR_UNAVAILABLE`, status `{ "state": 2, "error": "option_probe_unsupported" }`.
  `CoreOptions`/Settings must never block on probing; they use the last
  definitions cache written when a session started (see 6.6).

Save states / rewind / SRAM:
- `save_state(path: String) -> Error` - path is a `user://...` state file path
  chosen by `StateStore`. Returns `ERR_FILE_CANT_WRITE` only if path is
  unusable; otherwise records the request, posts `serialize {id}` to the
  worker, creates a zero-byte placeholder at `path` (so `StateStore.has_slot`
  is true immediately) and returns `OK`. When the worker returns state bytes,
  WebHost writes them atomically to `path` and calls `force_fs_sync()`.
  Track in-flight operations in `get_status()["pending_ops"]`; set
  `last_error` on failure. `flush_save_ram()` triggers an SRAM snapshot.
- `load_state(path: String) -> Error` - reads bytes via `FileAccess`; returns
  `ERR_FILE_NOT_FOUND` if missing; base64-encodes and posts `unserialize {id,
  dataB64}`; returns `OK`. If a pending save exists for the path, queue the
  load after it. Restore is applied before the next emulated frame; ack
  errors surface in `get_status()["last_error"]` and messages.
- Rewind (managed in the worker, section 6.4):
  - `get_rewind_entries() -> Array` of `{ "frame": int, "bytes": int,
    "raw_bytes": int, "compressed": bool(false in v1), "has_thumbnail": bool,
    "thumbnail_width": int, "thumbnail_height": int, "thumbnail_bytes": int }`
    ordered oldest -> newest. Cached from worker updates; safe to call often.
  - `get_rewind_thumbnail(frame: int) -> Dictionary` - returns
    `{ "width", "height", "data": PackedByteArray(RGBA8) }` if cached, else
    `{}` and requests it from the worker (next poll fills cache). Do not block.
  - `load_rewind(index: int) -> Error` - async `rewind_load {index}`; returns
    `ERR_UNAVAILABLE` while not running or index out of range. Worker
    unserializes, drops newer entries, updates entries and SRAM.
  - `clear_rewind()`, `is_rewind_enabled() -> bool`,
    `get_rewind_budget_bytes() -> int`, `get_rewind_interval_frames() -> int`.
- `drain_messages() -> PackedStringArray` - core `SET_MESSAGE` texts (and
  worker errors/warnings) since last call.
- `drain_log() -> PackedStringArray` - dev diagnostics from the shim/log queue
  since last call (SessionBridge prints them every 30 polls; keep it quiet).
- `drain_rumble_events() -> Array` - empty array in v1.

Frame metric:
- `get_flash_metric() -> Dictionary` -> `{frame, mean_luma, bright_area,
  red_area}` from the newest frame presented by `poll_video()` (the worker
  computes it with `web/flash_metric.js` and attaches it to each `frame`
  message so the bridge delay queue keeps metric and video aligned).
  `reset_flash_metric()` clears the cache and sends worker `flash_reset`.

Cheats (Follow-up 39; all four cores implement `retro_cheat_set/reset`):
- `apply_cheats(codes: PackedStringArray)` - strips/dedupes to 128 non-empty
  codes; before the session is ready they are buffered and sent as `cheats` in
  the `start` message; once running, posts `cheats_apply {codes}`. The worker
  resets then sets each code in order (and re-applies after reset, state load
  and rewind load).
- `supports_cheats() -> bool` - true; `capabilities.cheats` is true once the
  worker reports it.

Other stubs required because copied Player/SessionBridge code still calls them:
- `has_disk_control() -> bool` false; `get_disk_control_info() -> {}`;
  `disk_set_index(index) -> Error` / `disk_set_ejected(ejected) -> Error`
  return `ERR_UNAVAILABLE`; `read_memory_region(region) -> PackedByteArray`
  empty; `flush_save_ram()` as above.

### 6.3 Binary boundary rules (Godot <-> JS)

Documented Godot 4.8 behavior you can rely on:
- Calling JS functions through `JavaScriptBridge.get_interface("MimiBridge")`
  auto-converts int, float, bool and String arguments. Anything else (objects,
  arrays, functions) becomes a `JavaScriptObject` wrapper.
- A JS method returning an `ArrayBuffer`, typed array or `DataView` arrives in
  GDScript as a `JavaScriptObject`. Convert it with:
  ```gdscript
  if JavaScriptBridge.is_js_buffer(js_value):
      var bytes: PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(js_value)
  ```
- `JavaScriptBridge.create_callback(callable)` callbacks receive exactly one
  `Array` argument (the JS `arguments`) and must be kept referenced. Keep
  callbacks to a minimum; prefer pull-style calls from GDScript.

Rules that follow from this:
- **JS -> GDScript:** frames, audio chunks, state bytes, rewind thumbnails,
  imported metadata. Ask for them with bridge getters that return buffers, or
  receive `ArrayBuffer` in a JS object; always check `is_js_buffer` and convert.
- **GDScript -> JS:** scalars, JSON strings, and base64 strings only. Use
  `Marshalls.raw_to_base64(bytes)` for state/SRAM uploads. Never pass
  `PackedByteArray`, `Array`, `Dictionary` or `Image` to a JS method expecting
  data; dictionaries must be `JSON.stringify(...)`d first.
- **ROM bytes:** JS owns them end to end. `MimiBridge` reads picked files
  (and unzips archives), hashes with `crypto.subtle.digest("SHA-256", ...)`,
  stores `{data: ArrayBuffer}` in IndexedDB, and exposes metadata as a JSON
  string. GDScript `Library` only consumes that JSON.
- **Audio/video never round-trip through JS strings.** Worker -> bridge keeps
  binary buffers in JS; GDScript pulls via buffer getters.

### 6.4 Worker protocol, timing and queues

`web/mimi_worker.js` is a classic worker (`new Worker("mimi_worker.js")`,
`importScripts`). Messages are JSON objects; binary data travels as
transferable `ArrayBuffer`s in the listed field.

Main -> Worker:

| type | payload | notes |
| --- | --- | --- |
| `start` | `core` (`nestopia`...), `jsUrl` (`cores/<id>.js`), `wasmDir`, `romName`, `romExt`, `romData` (ArrayBuffer, transfer), `options` (dict), `sramData` (ArrayBuffer or null, transfer) | First message. Worker `importScripts(jsUrl)`, instantiates `createMimiCore({ locateFile })`, calls `_mimi_core_init`, applies `options` via `_mimi_core_set_option` (before load), copies ROM into WASM memory via `_malloc`, calls `_mimi_core_load_rom`, restores SRAM if present, reads system/av info, then replies `started`. |
| `input_button` | `port`, `button`, `pressed` | forwarded to `_mimi_core_set_button` |
| `input_axis` | `port`, `stick`, `axis`, `value` | forwarded to `_mimi_core_set_axis` |
| `clear_input` | - | release all buttons in host shim |
| `set_option` | `key`, `value` | `_mimi_core_set_option` |
| `options_changed` | - | `_mimi_core_notify_options_changed` |
| `set_paused` | `paused` | pause stops running `retro_run` frames; messages still handled |
| `set_fast_forward` | `enabled` | run up to 4 consecutive frames per tick |
| `reset` | - | `_mimi_core_reset` |
| `serialize` | `id` | reply `state_data {id, data}` |
| `unserialize` | `id`, `dataB64` | decode base64 -> bytes -> `_mimi_core_unserialize`; reply `state_loaded {id, ok}` |
| `rewind_config` | `enabled`, `budgetBytes`, `intervalFrames` | applied live |
| `rewind_load` | `index` | restore keyframe, drop newer entries, reply updated entries |
| `rewind_clear` | - | clear ring |
| `rewind_thumbnail` | `frame` | reply `rewind_thumbnail {frame, width, height, data}` or `{frame, found:false}` |
| `flush_sram` | - | reply `sram {data}` if non-empty |
| `flash_reset` | - | reset the worker FlashMetric history/frame counter (state load, rewind, reset, mode change) |
| `stop` | - | `_mimi_core_deinit`, then `self.close()`; main also terminates worker |

Worker -> Main:

| type | payload | notes |
| --- | --- | --- |
| `started` | `sampleRate`, `fps`, `width`, `height`, `maxWidth`, `maxHeight`, `aspectRatio`, `systemName`, `systemVersion`, `options` (definitions array), `capabilities`, `frameSerial` | Options definitions captured from env callbacks; registry sanitized. |
| `start_error` | `message` | Startup failed (bad core/ROM/unsupported format). |
| `frame` | `width`, `height`, `serial`, `flash` (`{frame, mean_luma, bright_area, red_area}`), `data` (ArrayBuffer RGBA8, transfer) | At most one per tick (newest frame). Bridge keeps only the latest unconsumed frame; its queued slot carries the matching `flash` metric for `getFrameMeta().flash`. |
| `audio` | `frames` (stereo frames), `data` (ArrayBuffer Int16 interleaved L,R, transfer) | Batch >= ~512 stereo frames or end of tick. |
| `state_data` | `id`, `data` (ArrayBuffer) | Bridge stores result for WebHost to pull and write. |
| `state_loaded` | `id`, `ok`, `error` | result of unserialize / rewind_load |
| `rewind_entries` | `entries` (array as in WebHost contract) | Sent on start and whenever entries change (capture, load, clear). |
| `rewind_thumbnail` | `frame`, `found`, `width`, `height`, `data` (ArrayBuffer RGBA8) | Response to request. |
| `sram` | `data` (ArrayBuffer, may be empty) | Worker detected SRAM change; main bridge saves it to `user://saves/<key>.srm`. |
| `message` | `text` | `SET_MESSAGE`/`SET_MESSAGE_EXT` strings |
| `log` | `text` | Startup/unsupported-env diagnostics (first occurrence only per env command) |
| `error` | `message` | Fatal runtime error; main marks session failed and shows a modal |

Pacing (worker):
- Get target fps and sample rate from `retro_get_system_av_info` after load.
- Drive `retro_run()` with a `performance.now()` deadline schedule: run due
  frames in small batches per tick (normal max 2 frames/tick, fast-forward max
  4), advance the deadline by `1000.0 / fps` per frame, and if the worker has
  fallen behind by more than ~250 ms reset the deadline to now (drop missed
  frames instead of spiraling). Yield after each tick (`setTimeout(tick, 0)` or
  equivalent) so input/messages are processed. While paused or before start,
  run zero frames.
- Never run an unbounded `while (due) retro_run()` loop.
- Frame buffer: host shim converts the core's pixel format to opaque RGBA8888
  in a preallocated buffer. After running due frames in a tick, if any frame
  was produced, copy `width*height*4` bytes from WASM (`HEAPU8.slice`) and
  post once with transfer. Duplicate-frame callbacks (`data == nullptr`) still
  count as a presented frame for pacing, but do not need to be re-posted
  unless this is the first frame or the dimensions changed.
- Audio: host shim accumulates Int16 stereo samples from `audio_sample_batch`
  (and `audio_sample`) in a preallocated ring/vector. Worker posts batched
  chunks (>= 512 stereo frames, or remaining at end of tick) with transfer.
- Main thread queue caps: latest frame wins (replace older unconsumed frame);
  audio queue holds at most `sampleRate * 1.5` stereo frames; when full, drop
  the oldest frames and increment `audio_dropped_frames`. State/thumbnail
  results wait in small maps keyed by id/frame; clear them on stop.
- `document.visibilitychange`: when hidden, Player pauses the session via the
  bridge; worker timers may throttle while hidden - on resume reset the pacing
  deadline to now (no catch-up burst) and stay paused until the user resumes.

Rewind (worker, v1 raw states):
- After start, if rewind config is enabled, capture a keyframe every
  `intervalFrames` frames (default 30) and one on pause edge if needed; skip
  if `serialize_size() == 0`.
- Keyframe = serialize bytes + downscaled RGBA thumbnail (max 120x68, nearest
  or simple box filter; alpha 255) + frame number. Store in an array ring;
  evict oldest while `sum(state bytes + thumbnail bytes) > budgetBytes`.
  `bytes` in entries counts stored state bytes; `thumbnail_bytes` counts the
  RGBA thumbnail. `raw_bytes` = state size.
- `rewind_load(index)` calls unserialize; drops all entries with a newer frame;
  reports updated entries. `rewind_clear` empties the ring.
- These four cores have small states (KB to low MB); raw storage is fine for
  v1. Do not add compression libraries unless profiling proves a need.

### 6.5 Persistence and storage layout

Godot `user://` (IDBFS/IndexedDB, persisted by the browser; requires normal
non-incognito browsing; call `JavaScriptBridge.force_fs_sync()` after writes):
- `user://config.json` - existing `Config` autoload (atomic writes via
  `Storage`, unknown keys preserved, invalid values fall back).
- `user://saves/<game_key>.srm` - SRAM/RAM snapshot per game (game_key =
  library entry id, the ROM SHA-256 hex).
- `user://saves/<game_key>.rtc` - optional RTC region if the core reports one.
- `user://states/...` - existing `StateStore` files (4 slots per game,
  collision-safe key from system + `rom://<id>` path, `.stateN` bytes +
  `.stateN.png` thumbnail + `.meta.json` metadata).
- `user://cache/core_options/<core>.json` - last received option definitions
  for Settings (web schema `{ "version": 1, "core": "<id>", "definitions":
  [...] }`; validate on read, ignore corrupt files).
- `user://shaders.json` / `user://shader_profiles.json` - only if shader
  profiles are kept (default scaler `none`).

JS-owned IndexedDB (`mimi-nano` database created/opened by `mimi_bridge.js`):
- Store `roms` (keyPath `id`): `{ id: sha256hex, name: originalFileName,
  title, ext, system, size, addedAt, data: ArrayBuffer }`.
- Optional stores for future use are allowed only via a documented schema
  bump; record schema changes in `docs/architecture.md`.
- Request `navigator.storage.persist()` after the first successful import;
  expose `navigator.storage.estimate()` usage/quota to Settings via bridge.

Persistence rules:
- `Library` loads ROM metadata at startup through `MimiBridge.listRoms()` (JSON
  string). Treat the JS IndexedDB as the source of truth for imported ROMs;
  keep recent/favorites in `Config` as Mimi does, storing the `rom://<id>`
  path. Reconcile stored recent/favorites against existing rom ids.
- Delete game = delete IndexedDB rom record + its `user://saves/<id>.*` and
  `user://states/<id>*` files + remove from recent/favorites + sync. Confirm
  before deleting (`ConfirmModal`).
- Import is atomic per file: only after the metadata record is stored does the
  library refresh. Deduplicate by SHA-256 (skip duplicates, report count).
- ZIP import: extract matching ROM entries in JS (CompressionStream /
  DecompressionStream "deflate-raw" in modern Chrome, or a small pure-JS
  inflate); enforce limits: max 64 MiB per extracted ROM, skip entries with
  unsupported extensions, skip/unzip only regular files, never trust paths
  (we never write extracted entries to disk paths). If Godot-side unzip is
  attempted instead, it must be verified on web before relying on it; the JS
  path is the default.
- First launch or empty library: Home shows a localized prompt and an
  "ADD GAMES" action. Also expose "ADD GAMES" from Settings and the home
  header so it is reachable by touch and gamepad.

### 6.6 Core modules (Emscripten)

- Toolchain: emsdk **3.1.46** in WSL Ubuntu (RetroArch web player pin). If a
  core fails to build with it, record the exact error in
  `docs/QUESTIONS.md`; do not silently switch versions. Any version change
  needs a note in `docs/third_party.md` and `AGENTS.md`.
- Sources: upstream `libretro/nestopia`, `libretro/snes9x` (current "modern"
  libretro repo, not snes9x2005/2010), `libretro/mgba`,
  `libretro/gambatte-libretro`. Record repo URL + commit hash + license for
  each in `native/web/core_sources.json` and `docs/third_party.md`.
- Build each static core lib with its own makefile:
  `emmake make -f Makefile.libretro platform=emscripten -j$(nproc)`.
  Output names vary; check the build output (usually
  `<core>_libretro_emscripten.bc`/`.a`). If a repo lacks an `emscripten`
  platform block, inspect `libretro/libretro-fceumm` `Makefile.libretro`
  `platform=emscripten` for the canonical block and add it as a tracked patch
  in `native/web/patches/<core>/` applied by `scripts/build_cores.sh`. Do not
  leave hand-edited unrecorded changes in cloned core repos.
- Link with our shim (`native/web/web_host.cpp`) to one module per core:
  `em++ -std=c++17 -O2 web_host.cpp <core>.bc -o build/cores/<id>.js`
  with at least:
  `-sMODULARIZE=1 -sEXPORT_NAME=createMimiCore -sENVIRONMENT=worker,node,web`
  `-sALLOW_MEMORY_GROWTH=1 -sFORCE_FILESYSTEM=1 -sINVOKE_RUN=0 --no-entry`
  `-sEXPORTED_FUNCTIONS=[_malloc,_free,<all _mimi_* exports>]`
  `-sEXPORTED_RUNTIME_METHODS=[ccall,cwrap,UTF8ToString,HEAPU8,HEAP16,HEAP32,FS]`
  Verify flag spelling with `em++ --help` or a tiny probe; keep flags in
  `scripts/build_cores.sh` so all four modules are built consistently.
  Never build with pthreads (`-pthread`), asyncify, or WasmFS for v1.
- Host shim (`native/web/web_host.cpp`) implements the libretro host side and
  is statically linked with the core. Reference (read-only):
  `E:\Proyecto\mimi\native\src\environment_dispatch.cpp`,
  `software_video.cpp`, `audio/*`, `input/input_bridge.*`,
  `E:\Proyecto\mimi\native\thirdparty\libretro\libretro.h`.
  Requirements:
  - `retro_set_environment` callback switch over the libretro environment enum
    (mask the experimental bit when switching). **Every command is either
    handled correctly or logged once as `UNSUPPORTED env=<n> core=<name>` and
    returns `false`.** Never return true for something not actually done.
  - Must handle for these cores: pixel format (`0RGB1555`, `XRGB8888`,
    `RGB565`; convert all to opaque RGBA8888), `GET_CAN_DUPE` (true),
    `SET_GEOMETRY`, `SET_SYSTEM_AV_INFO`, `GET_SYSTEM_DIRECTORY` /
    `GET_SAVE_DIRECTORY` / `GET_CORE_ASSETS_DIRECTORY` (return a MEMFS path
    like `/user`, create it at init), `GET_LOG_INTERFACE`, core options
    (v0 `SET_VARIABLES`, v1 `SET_CORE_OPTIONS`/`_INTL`, v2
    `SET_CORE_OPTIONS_V2`/`_INTL`, `GET_CORE_OPTIONS_VERSION` = 2,
    `GET_VARIABLE`, `GET_VARIABLE_UPDATE`, `SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK`,
    `SET_CORE_OPTIONS_DISPLAY`), `SET_MESSAGE` / `SET_MESSAGE_EXT`,
    `GET_INPUT_BITMASKS` (true; support `RETRO_DEVICE_ID_JOYPAD_MASK` queries),
    `GET_LANGUAGE` (map `en`/`es_MX` to libretro languages), `GET_VARIABLE`
    returning the current override or default. If a core registers options,
    keep definitions in memory and expose them as JSON.
  - Unknown/unsupported env commands return false and log once.
  - No hardware render: `SET_HW_RENDER` must return false. If a core asks,
    startup fails with a clear message (none of the four should).
  - Callbacks registered with `retro_set_video_refresh`, `retro_set_audio_sample`,
    `retro_set_audio_sample_batch`, `retro_set_input_poll`,
    `retro_set_input_state` must be allocation-free per frame; preallocate
    frame/audio buffers at init/load.
  - Startup order (matches RetroArch):
    `retro_set_environment` -> `retro_init` ->
    setters for video/audio/input -> `retro_get_system_info` ->
    `retro_load_game` -> `retro_set_controller_port_device(0..3,
    RETRO_DEVICE_JOYPAD)` -> `retro_get_system_av_info` -> run.
  - Load ROM bytes from a JS-side buffer: JS copies bytes into WASM memory
    (`_malloc`), calls `_mimi_core_load_rom(ptr, size, extCStr)`; the shim
    writes the file to MEMFS (`/user/game.<ext>` with `FORCE_FILESYSTEM`) and
    calls `retro_load_game` with a `retro_game_info` (path always set; `data`
    + `size` set as well when the core can use it; if `need_fullpath`, pass
    path only). Always record/report the libretro system info (name, version).
  - Exported C API (C linkage, `EMSCRIPTEN_KEEPALIVE`, same for all cores):
    - `int mimi_core_init(void)` / `void mimi_core_deinit(void)`
    - `int mimi_core_load_rom(const uint8_t *data, size_t size, const char *ext)`
      (1 = ok, 0 = fail; sets state for diagnostics)
    - `void mimi_core_run(void)` (one `retro_run`)
    - `void mimi_core_reset(void)`
    - `void mimi_core_set_button(int port, int button, int pressed)`
    - `void mimi_core_set_axis(int port, int stick, int axis, int value)`
    - `void mimi_core_clear_input(void)`
    - `void mimi_core_set_option(const char *key, const char *value)`
    - `void mimi_core_notify_options_changed(void)`
    - `const char *mimi_core_get_options_json(void)` (definitions array;
      pointer valid until next call; JS copies with `UTF8ToString`)
    - `const char *mimi_core_get_info_json(void)` (system name/version,
      sample rate, fps, geometry, capabilities, last error; called once after
      load and on error; document exact fields in the C++ header)
    - Frame accessors: `const uint8_t *mimi_core_frame_ptr(void)`,
      `int mimi_core_frame_width(void)`, `int mimi_core_frame_height(void)`,
      `unsigned mimi_core_frame_serial(void)` (increments each new frame).
    - Audio accessors: `const int16_t *mimi_core_audio_ptr(void)`,
      `int mimi_core_audio_frames(void)` (stereo frames available),
      `void mimi_core_audio_clear(void)`.
    - `size_t mimi_core_serialize_size(void)`,
      `size_t mimi_core_serialize(uint8_t *buf, size_t cap)` (returns bytes
      written or 0), `int mimi_core_unserialize(const uint8_t *buf, size_t size)`
    - `int mimi_core_sram_size(void)`, `size_t mimi_core_read_sram(uint8_t *buf,
      size_t cap)`, `int mimi_core_write_sram(const uint8_t *buf, size_t size)`
      (uses `RETRO_MEMORY_SAVE_RAM`; return 0 if the core has none).
    - `const char *mimi_core_take_log_json(void)` (JSON array of log lines +
      messages since last call, clears queue; or separate exact helpers -
      keep it documented in `web_host.h`).
  - Video conversion: handle libretro pitch (in pixels) and formats; force
    alpha 255 (libretro video is opaque). `refresh_rgba`-style scratch buffer
    guard: allocate for `max_width * max_height * 4` with a safe fallback of
    1024x512; if a reported frame exceeds the buffer, fail gracefully (log,
    skip frame, never write past the buffer).
  - SRAM persistence is host/worker-driven (section 6.4): the worker reads SRAM
    after start (to send any initial data? no - it restores SRAM passed in
    `start`), then every ~60 emulated frames and on pause/stop compares SRAM
    bytes with the last snapshot (size + hash/bytes; cheap) and posts `sram`
    when changed. GDScript `WebHost` writes `user://saves/<game_key>.srm`
    atomically + `force_fs_sync()`. Note: `RTC` region optional in v1; if not
    implemented, note it in docs.
  - Core options cache: when a session reaches startup ready, WebHost stores
    the definitions in memory and `SessionBridge` writes
    `user://cache/core_options/<core>.json` on the main thread (no
    WorkerThreadPool, no probe). On the next launch, if the running core
    reports no definitions yet, Settings can show the cached ones. Live pause
    panel uses the host's definitions and calls `set_core_option` +
    `notify_options_changed` (already the Mimi flow). Apply persisted options
    as `set_core_option` calls before `start_session`; WebHost buffers them
    and sends them in `start`.

---

## 7. Product rules

### 7.1 Frontend reuse from Mimi (what to keep)

Port these Mimi files/folders from `E:\Proyecto\mimi\src` and adapt them
(delete native-only branches, replace `LibretroHost` with `WebHost`, remove
references to dropped features):
- `theme/palette.gd`, `theme/theme_factory.gd`, `assets/fonts/*` (Press Start
  2P + license), icon.
- `i18n/strings.csv`, autoloads `config.gd`, `locale.gd`, `controls.gd`,
  `sfx.gd`, `input_mode.gd`.
- `src/core/storage.gd`, `src/core/core_catalog.gd` (trim to four cores).
- `src/ui/models/`: keep and adapt `controller_bindings.gd`, `flash_guard.gd`,
  `game_geometry.gd`, `game_key.gd`, `keyboard_model.gd`, `nav_repeat.gd`,
  `recent_games.gd`, `favorite_games.gd`, `screen_fit.gd`,
  `shader_library.gd`, `text_fit.gd`. `cheat_model.gd` is a trimmed
  retro-only model added in Follow-up 39 (see section 11). Drop models for
  removed features (`azahar_data`, `cemu_title`, `disc_image`,
  `favorite_folders`, `file_explorer_model`, `game_art`, `ps3_package`,
  `screen_layout`, `vita_sfo`, `wii_controller_profile`).
- `src/ui/app.gd/.tscn`, `src/ui/home/*`, `src/ui/player/*` (player.gd,
  session_bridge.gd, state_store.gd, pause_menu.gd, save_gallery.gd,
  rewind_carousel.gd, player_launch.gd/.tscn, game_post_process.gd; drop
  cemu/dolphin/nonpdrm stores), `src/ui/settings/*` (settings, controller
  settings, core settings; drop console cores, addons, rom folders, firmware
  import), `src/ui/components/*` (card_button, action_hints, choice_row,
  mimi_modal, confirm_modal, path_field, virtual_keyboard, touch_gamepad,
  pixel_backdrop, screen_wipe, option_row, core_options_panel, shader_panel,
  sfx_feedback, folder_icon? only if used; Nano has its own `cheats_panel.gd`
  from Follow-up 39; drop disc_panel, players_panel, screen_layout_panel,
  wii_controller_panel, file_explorer, favorite_organizer).
- Shaders `.gdshader` used by `game_post_process.gd`/`shader_library.gd`.

Every deleted/renamed symbol must be checked: run `--headless --import` and
`grep` for the name before and after. Do not port a file and leave broken
`preload`s.

### 7.2 Core catalog and library (web version)

`src/core/core_catalog.gd` becomes the single source of truth for the four
cores/systems, trimmed from Mimi:
- Cores: `nestopia` (name "Nestopia", base `nestopia_libretro`, systems
  `["NES"]`), `snes9x` (base `snes9x_libretro`, `["SNES"]`), `mgba` (base
  `mgba_libretro`, `["Game Boy Advance"]`), `gambatte` (base
  `gambatte_libretro`, `["Game Boy"]`). All: `firmware: "none"`,
  `hw: []`, `save_states: true`, `rewind: true`, `cheats: true`,
  `disk_control: false`. No alternates. No recommended options unless proven
  needed (document any).
- Systems: `"Game Boy"` -> `gb,gba`? **No:** `"Game Boy"` extensions
  `["gb","gbc"]` -> `gambatte_libretro`; `"Game Boy Advance"` `["gba"]` ->
  `mgba_libretro`; `"NES"` `["nes","unf"]` -> `nestopia_libretro`; `"SNES"`
  `["sfc","smc"]` -> `snes9x_libretro`. System order:
  `["Game Boy", "Game Boy Advance", "NES", "SNES"]`.
  Keep only those entries in `SYSTEM_DEFS`, `SYSTEM_ORDER`, `FOLDER_MAP`
  (for classification if helpful), and drop `FIRMWARE`/unneeded tables or
  keep empty.
- No `CORE_MANIFEST`, signatures, downloads, or hardware backends.
`Library` (autoload, web version) is backed by `MimiBridge.listRoms()` JSON
produced by `mimi_bridge.js`:
- Each entry: `{ "id": "<sha256hex>", "title": "<clean title>",
  "original_name": "<file name>", "ext": "nes|unf|sfc|smc|gba|gb|gbc",
  "system": "<system name>", "size": <bytes>, "added_at": <unix seconds>,
  "path": "rom://<id>", "core": "<core base name>" }`.
- `Library` keeps the public methods used by Home/App/Player:
  grep `Library\.` in the ported files and implement every used method
  (`get_games_for_system`, `get_total_games`, `get_core_name`,
  `resolve_core`, `record_recent`, `get_recent_games`,
  `get_visible_favorites`, `toggle_favorite`, `apply_recommended_options`,
  `get_recommended_rewind_bytes`, etc.). Unknown/removed methods should be
  removed from callers, not stubbed silently.
- Title cleanup: filename without extension; keep readable characters; trim.
- Import/classification rules live in a pure model (`src/core/rom_format.gd`)
  and are unit-tested (extensions -> system -> core, archive entry picking,
  size caps, title cleanup). The browser-side unzip/hash/storage lives in
  `mimi_bridge.js` (section 6.5).
- `Config.rom_roots`, folder scanning, `rom_resolver.gd` (native miniz),
  `recent_games` path reconciliation against scanned folders: remove/adapt.
  Recent/favorites store `rom://<id>` strings and are validated against the
  current rom list.

### 7.3 Settings (web version)

Keep and adapt from Mimi's Settings, in both locales, with concise single-line
help copy:
- LANGUAGE, SCREEN SIZE (`display_mode`: pixel/fill/stretch), ASPECT MODE
  (`aspect_mode`: core/raw/4:3/16:9), UI SOUND, UI EFFECTS.
- TOUCH CONTROLS (`auto|on|off`), TOUCH OPACITY (30..100), TOUCH SCALE
  (80..130), TOUCH HAPTICS (bool). Add to `Config` with validation/defaults and
  tests. Defaults: opacity 65, scale 100, haptics true.
- FLASH PROTECTION (`Config.flash_guard`: `off|standard|strong`, default
  `standard`; per-game inherit/override in ShaderPanel via
  `Config.shader_profiles[key].flash_guard`).
- CORE OPTIONS (per core id, showing cached definitions; if no cache exists
  yet, a localized hint that launching a game once loads them).
- CONTROLLER MAPPING (physical gamepads; reuse `controller_settings.gd` and
  `controller_bindings.gd`).
- SHADERS (existing default shader editor, scaler default `none`).
- GAMES: ADD GAMES (file picker), MANAGE GAMES (list with size, delete with
  `ConfirmModal`), STORAGE (usage/quota + persistence status; button to
  request persistent storage if not granted), EXPORT SAVES and IMPORT SAVES
  (ZIP with `mimi-backup.json`, `saves/<romId>.srm`,
  `states/<romId>/slotN.state|.png`; import matches installed games by ROM
  SHA-256, previews new/replaced counts in `ConfirmModal` and only writes on
  confirm; see `src/ui/models/save_backup.gd`,
  `src/core/save_backup_service.gd`, `web/mimi_bridge.js` backup hooks).
- INSTALL APP (when `beforeinstallprompt` was captured; otherwise localized
  hint to use Chrome's "Add to Home screen"), UPDATE APP (visible when
  `JavaScriptBridge.pwa_needs_update()` is true; calls `pwa_update()`).
- BACK and ABOUT/LICENSES (localized short text + bundled licenses).

Remove rows/screens for: EXIT APP, language-independent console core picker,
core manager/downloader, firmware/BIOS, ROM folders, add-ons, online box art,
graphics backend/Wii/Cemu panels, and any setting that cannot work on web.
Home keeps SYSTEMS / RECENT / FAVORITES tabs (L/R or Q/E or tap), favorite
toggle (X/C or FAV badge), search, and state restore; favorites folders,
organizer, box art layers and the separate ArtSurface are dropped (cards use
the title-card style with transparent-background-free normal cards).

### 7.4 Touch and Android rules

- Touch is the primary input on the phone. Every screen and action reachable
  by touch; every action also reachable by gamepad/keyboard (reuse
  `ActionHints`, `InputMode`).
- Per-system on-screen controls (no analog sticks, no L2/R2, no unused
  buttons):
  - NES: D-pad, A, B, Start, Select, Pause.
  - Game Boy / GBC: D-pad, A, B, Start, Select, Pause.
  - SNES: D-pad, A, B, X, Y, L, R, Start, Select, Pause.
  - GBA: D-pad, A, B, L, R, Start, Select, Pause.
- Put the layout in a pure, headless-testable model
  (`src/ui/models/touch_layout.gd`): inputs = system, canvas 480x270, safe
  insets, scale; outputs = buttons `{id, rect, shape/label}`. Minimum hit
  size >= 36x36 canvas units for every button (primary face buttons and D-pad
  arms >= 40x40 where possible), no overlaps between buttons, left thumb
  cluster bottom-left (D-pad) and right thumb cluster bottom-right (face
  buttons), shoulder L/R as wide bars near the top corners for SNES/GBA,
  Start/Select as small pills near the bottom center (or top center if space
  is better), Pause button clearly separated at top center. Layout must fit
  inside `canvas - safe insets`.
- Multi-touch: read raw `InputEventScreenTouch`/`InputEventScreenDrag` by
  finger index; sliding a thumb from one D-pad direction or face button to
  another updates presses; releasing outside releases; only consume touches
  that begin on gamepad controls (leave other touches for UI/menus); ignore
  touches while a modal/pause overlay is open; release everything on focus
  loss, modal open, or app hidden.
- Visual/haptic feedback: pressed buttons visibly change (palette accent or
  highlight); if `Config.touch_haptics` and `MimiBridge.vibrate(8)` works,
  vibrate once on each new press (never continuously). Opacity and scale
  come from `Config`. Controls are hidden when `touch_controls=off` and, in
  `auto`, when a physical controller/keyboard is the active input mode.
- Browser/Android integration (all in `mimi_bridge.js`, exposed as small
  polled getters/flags to GDScript):
  - Audio unlock on first user gesture (`pointerdown`/`touchend`/`keydown`):
    resume/suspend any suspended Web Audio context Godot uses if needed; the
    first tap in the UI must enable sound. In Godot 4.8 Web exports, default
    playback on web is stream-like (`audio/general/default_playback_type.web`
    resolves to 1 = `PLAYBACK_TYPE_STREAM` in a default project). Verify
    `AudioStreamGenerator` works on the device in Phase 3; if audio is silent
    or broken, set the AudioPlayer's `playback_type` to
    `AudioServer.PLAYBACK_TYPE_STREAM` (1) and/or the project setting
    `audio/general/default_playback_type.web=1` (STREAM; enum values verified
    in 4.8: DEFAULT=0, STREAM=1, SAMPLE=2). Document the finding.
  - Visibility: when `document.visibilityState` becomes hidden during
    gameplay, pause the game. On return remain paused and reset the worker
    pacing deadline (no catch-up burst).
  - Screen wake lock: request `navigator.wakeLock.request("screen")` while
    playing/unpaused; release on pause/exit/hidden; re-acquire when visible
    and playing if permitted. Ignore failures.
  - Back gesture/button: install a history sentinel while a sub-screen or game
    is active (bridge `setBackGuard(true/false)`); on `popstate` set a
    `backRequested` flag (re-push the sentinel) that GDScript polls: close
    open modal first, else pause an active game, else go back to the previous
    screen; at Home root guard is off so browser back leaves the app.
  - Install: capture `beforeinstallprompt` (preventDefault), store it,
    `promptInstall()` calls `prompt()`; track `appinstalled`; expose
    `canInstall()`, `isStandalone()`.
  - PWA updates: use `JavaScriptBridge.pwa_needs_update()`/`pwa_update()`
    and the `pwa_update_available` signal in a small autoload/App hook; show
    a localized Settings action/status.
  - Safe area: probe `env(safe-area-inset-*)` via a hidden DOM element and
    return `{left, top, right, bottom}` in CSS pixels; convert to canvas
    units when applying touch layout margins. Zeros are a valid result.
  - Haptics: `navigator.vibrate(ms)` wrapper returning bool.
- PWA requirements: manifest name "Mimi Nano", short_name "Mimi Nano",
  display standalone, orientation landscape, theme/background colors from the
  palette, icons 144/180/512 + maskable, `start_url: "./"`, `scope: "./"`,
  offline page localized. Service worker precaches every runtime file,
  including `web/cores/*.js|*.wasm`, `mimi_worker.js`, `mimi_bridge.js`.
  No COOP/COEP headers.
- Shell/head include: don't hand-write a shell from scratch. Start from the
  HTML Godot 4.8 generates (or Godot's 4.8 default full-size shell) and keep
  all placeholders/manifest/SW tags intact; add our `<script
  src="mimi_bridge.js"></script>`, CSS (dark ink background, no
  overscroll/zoom/selection/callout/context menu, `touch-action: none` on
  canvas), and minimal handlers. Verify the generated `index.html` still
  registers the SW and links the manifest after export.

### 7.5 Localization and UI copy

- `src/i18n/strings.csv` is the single source of UI copy (columns
  `keys,en,es_MX`). No user-visible English literals in scenes/scripts. Add
  all new keys (import, delete, storage, install, update, touch settings,
  web errors, option probe hint, etc.) to both locales.
- Keep Mimi's i18n tests (catalog completeness, placeholders match across
  locales, no empty values, TextFit width checks for static labels at body
  sizes 8/9/10) and update expected counts/removed keys.
- Errors that can appear at startup come from the worker as text; map known
  error codes/keys to localized messages where possible; fall back to showing
  the raw diagnostic on a second line.

### 7.6 Shaders / Flash Guard

Keep the shader library/pipeline (`shader_library.gd`, `game_post_process.gd`,
`shader_panel.gd`, `GamePostProcess` in App); default scaler is `none`
("No shaders") so plain video costs no scaler pass. Flash Guard is fully
implemented on web: `web/flash_metric.js` runs Mimi's 32x18 squared-luma /
saturated-red metric in the worker for every frame, the metric travels with
the frame through the bridge delay queue, `WebHost.get_flash_metric()` exposes
it, and `Player._update_flash_guard()` feeds `FlashGuard.on_metric()` into
`App.set_game_flash_exposure()` -> `GamePostProcess.set_exposure()`. The
guard pass stays unbuilt/bypassed while exposure is 1.0 or mode is `off`.
Reset guard + worker metric on state load, rewind restore, reset, guard-mode
change and exit; scaler/effect changes keep the current envelope (avoids a
one-frame brightening when toggling shaders on a paused frame). If the chain
breaks on a WebGL/Android device, document it instead of silently disabling
Protección de destellos for users who rely on it.

---

## 8. Testing and verification

Tests run sequentially (they may share `user://`). Every test script exits
with code 0 on success, non-zero on failure, prints a one-line summary, and
cleans up generated `user://` files. Never use the real network in tests.

1. **Headless Godot pure tests** (`tests/run_tests.gd` and scene tests):
   - Pure models: core catalog (4 cores/systems), RomFormat classification,
     Config defaults/validation, RecentGames/FavoriteGames with `rom://` paths,
     TouchLayout geometry/hit testing for all 4 systems and insets, TextFit
     strings, GameGeometry, ScreenFit, NavRepeat, ShaderLibrary (if kept),
     Storage, GameKey.
   - These must run with
     `godot --headless --path . -s tests/run_tests.gd` without browser, ROMs,
     worker or JS bridge. `WebHost` on non-web returns safe errors.
2. **Node core module tests** (`tests/web/node/smoke_core.mjs`): run one
   Emscripten module in Node (factory from `build/cores/<id>.js`, pass
   `locateFile` to the .wasm), load a ROM, run >= 120 frames, assert:
   - load ok, system info name/version non-empty, fps/sample rate sane,
     frame dimensions expected for the system, at least two frames differ
     (or frame serial advances), audio frames > 0 (and not all zeros), state
     size > 0, serialize -> unserialize ok and re-serialize size matches,
     options definitions JSON parses (non-empty keys/values with defaults),
     SRAM accessors return sane sizes (write/read round-trip in memory),
     deinit returns cleanly.
   - Fixtures: synthetic GB ROM (port Mimi's generator from
     `tests/ui_touch_test.gd` `_make_gb_rom`) for Gambatte/mGBA; for
     NES/SNES/GBA use local ROMs via env vars:
     `MIMI_TEST_NES_ROM`, `MIMI_TEST_SNES_ROM`, `MIMI_TEST_GBA_ROM` (extract
     from `D:\ROM\...` into `build/test_roms/` for local runs). If an env var
     is missing, the script must fail for the full-suite mode (flag
     `--require-all`) or print `SKIP` for that core when run individually.
3. **Browser E2E tests** (`tests/e2e/` with `playwright-core`, launched with
   Edge/Chrome `executablePath`, headless, mobile viewport/touch context for
   phone-like runs): start `scripts/serve.mjs` against `build/web`, drive the
   real app through `?mimi_test=1`:
   - Test hook: only when the URL has `mimi_test=1`, `mimi_bridge.js` exposes
     `window.__mimiTest.snapshot()` returning a plain object updated from
     GDScript via `MimiBridge.setDebugState(json)` plus JS metrics:
     `{ screen, locale, library_count, active_game, core, startup_state,
     frames_presented, worker_frames, audio_frames_pulled, audio_dropped,
     last_error, rewind_entries, pending_ops, offline_ready, standalone,
     update_available }`. With `mimi_debug=1`, draw the same data (fps,
     frames, audio drops, core, screen, last error) in a small in-canvas
     overlay so the phone can be inspected without devtools.
   - E2E scenarios: app loads; import synthetic GB ROM through the real
     hidden `<input type="file">` (`page.setInputFiles`); launch it from Home
     (touch tap); snapshot reaches `startup_state=1`, `frames_presented`
     grows, `audio_frames_pulled > 0`; touch gamepad press changes input
     (frame changes or host input readback via debug state); pause/resume;
     save state then reload page and load state; rewind entries appear and
     restore; SRAM persists across reload; recent/favorites persist; delete
     game; offline reload after SW install (Phase 5).
   - Coordinate taps may be used, but prefer real DOM file input and real
     pointer/touch events. If a test hook method is needed for setup (e.g.,
     launching the selected game), expose it under `?mimi_test=1` only and
     document it in `docs/architecture.md`.
4. **Phone checks** (manual + scripted helper, recorded in
   `docs/android-test.md`): unlock phone, `adb reverse tcp:8060 tcp:8060`,
   open `http://localhost:8060/?mimi_debug=1` in Chrome, verify UI, touch,
   import from Android file picker (real file chosen by user or pushed to
   phone with `adb push` to `/sdcard/Download/`), audio, performance, all four
   cores with real ROMs, save/load, rewind, persistence after reloading,
   airplane-mode offline launch (SW cache; adb reverse still works).
   Screenshots: `adb exec-out screencap -p > build/screenshots/phone_<name>.png`
   (create `build/screenshots/`, gitignored) or Playwright screenshots for
   desktop. Check en and es_MX on key screens for overflow.
5. **Performance targets on the moto g34**: all four cores at 59-60 fps,
   audio drop count 0 (or rare, documented), no frame hitch > 50 ms during
   normal play, memory stable over 2 minutes. Measure with the debug overlay
   stats over >= 30 s per core; record numbers in `docs/android-test.md`.
   If below target, profile (worker frames vs presented frames, audio queue,
   frame conversion/transfer, JS bridge calls per frame) before optimizing.
6. **Never claim success without evidence.** Paste command + summary counts
   or device observation in the PLAN progress log.

---

## 9. Definition of done for any task

1. The project imports/parses (`godot --headless --import`) and (if Phase >= 1)
   exports (`scripts/export_web.ps1` or the Godot export command) without new
   errors/warnings in the log.
2. The task's check passes (headless test, Node test, E2E test, or phone
   verification as specified in PLAN.md).
3. No regression in the other cores or previously passing tests.
4. New/changed copy exists in `en` and `es_MX`, fits, and the catalog test
   passes.
5. `PLAN.md` checkboxes and progress log updated. `AGENTS.md` updated if a
   contract/architecture/format changed.

## 10. When stuck

1. Re-read the relevant section here and in `PLAN.md`.
2. Check the Godot 4.8 docs via `https://docs.godotengine.org/en/4.8/` and the
   core repo's own Makefile/README; do not guess.
3. Make the smallest possible probe: a 10-line Node script for a WASM module,
   a tiny GDScript scene for a Godot API, a `console.log` in the browser.
4. If still stuck after two attempts: write to `docs/QUESTIONS.md`:
   what you tried, the exact error/output, and the options you see. Ask the
   user. Do not silently swap libraries, versions, or architecture.

---

## 11. Implementation notes (final state, contract drift from sections 5-8)

These notes record where the shipped implementation refined or added to the
spec above. They are authoritative over the earlier sections when they differ.

### Files added beyond the section 5 tree
- `web/mimi.css` (page/canvas CSS: 100% viewport, no touch callouts/scroll),
  `web/head_include.html` (documentation copy of the head snippet; the export
  preset `html/head_include` stores the snippet inline because Godot expects
  raw text, not a path: `<meta name=theme-color>`, `mobile-web-app-capable`,
  `link mimi.css`, `script mimi_bridge.js`).
- `scripts/make_icons.py` (stdlib PNG writer for `web/icons/*.png`, `icon.png`),
  `scripts/test_all.ps1` (sequential full sweep; `-Phone` adds the device
  matrix), `tests/e2e/lib.mjs` (server/Edge/Checks helpers),
  `tests/e2e/phone_lib.mjs` (real-phone CDP + adb helpers).
- `src/core/rom_format.gd` (pure extension/ZIP-name classification),
  `src/core/core_options_cache.gd` (schema v1, `user://cache/core_options/`),
  `src/ui/models/touch_layout.gd` (pure per-system layout/hit testing).
- Godot export writes the service worker as `index.service.worker.js` and the
  manifest as `index.manifest.json` (copied/patched to `manifest.json` by
  `post_export.mjs`).

### Web export, service worker, PWA
- `export_presets.cfg` "Web": single-threaded, extensions off, PWA enabled
  (standalone, landscape), `html/canvas_resize_policy=2` (adaptive),
  `html/focus_canvas_on_start=true`, `progressive_web_app/offline_page` =
  `web/offline.html`.
- Godot 4.8's SW has `CACHED_FILES` (precache, required for offline
  navigation) and `CACHEABLE_FILES` (runtime optional cache). `post_export.mjs`
  moves `index.wasm`/`index.pck` into `CACHED_FILES`, empties
  `CACHEABLE_FILES`, adds `mimi_bridge.js`, `mimi_css`, `mimi_worker.js`,
  `offline.html`, icons and all `cores/*.js|wasm` to `CACHED_FILES` (so one
  online load makes the app fully playable offline), and patches the
  navigation lookup to fall back to `cache.match("index.html")` for `/` or
  `/?query` requests (stock template matches the exact URL only).
- `mimi_bridge.js` posts `"claim"` to `registration.active` once
  `navigator.serviceWorker.ready` resolves so the first visit becomes
  controlled without a second reload.
- Manifest is patched with short_name, `scope`, `theme_color` #000000
  (pure black system bars; splash `background_color` stays ink #12141c),
  192 and maskable 512 icons.
- Install: bridge captures `beforeinstallprompt` (`canInstall()` 1/0,
  `promptInstall()`); Settings INSTALL APP shows `settings.install_hint` when
  no prompt is captured (normal browser tab) and calls `prompt()`
  (`settings.install_prompt` status) when captured. UPDATE APP row is visible
  only when `update_available` (`JavaScriptBridge.pwa_needs_update()` /
  `pwa_update_available`), calls `pwa_update()`.

### Bridge API additions beyond section 6.3
- `getQueryFlag(name)`, `getLibraryRev()`, `isLibraryReady()`,
  `refreshLibrary()`, `getRomMeta(id)`, `getTotalRomBytes()`,
  `listRoms()` entries include `id, name, title, original_name, ext, system,
  size, addedAt, added_at, core, core_id, path="rom://<id>"` (never `data`).
- `getImportStatus()` shape and error codes `too_large`, `unsupported_format`,
  `encrypted_zip`, `corrupt_zip`, `zip64_unsupported`, `no_rom_in_zip`,
  `unsupported_zip_method`, `read_failed`. Caps: plain file 64 MiB, zip 128
  MiB, inflated ROM 64 MiB, one ROM per zip, reject encrypted/ZIP64/corrupt,
  skip `__MACOSX/`, directories, dotfiles; sha256 dedupe; calls
  `navigator.storage.persist()` after the first import.
- **File input `accept="*/*"`**: Android's DocumentsUI filters by MIME type
  and hides unknown extensions (`.nes/.gb/.sfc/...`) when an accept list is
  present ("Sin elementos"). The importer validates extensions and reports
  `unsupported_format` / `skippedUnsupported` instead.
- `takeFrameBuffer()` clears the pending frame; `getFrameMeta()` must be read
  immediately before it. `takeAudio(maxFrames)` returns Int16 interleaved
  stereo. `stateResultInfo(id)` / `takeStateBuffer(id)` / `dropStateResult(id)`.
  `thumbInfo(frame)` / `takeThumbBuffer(frame)` / `thumbRequest(frame)`.
  `pollSessionEvents()` returns `{messages, logs, errors}` (drained).
  `sramPendingInfo()` / `takeSramBuffer()`.
- Browser services: `getVisibilitySeq()`, `isHidden()`, `setWakeLock(on)`,
  `setBackGuard(on)`, `takeBackRequest()`, `vibrate(ms)` (returns 0/1),
  `getSafeArea()`, `canInstall()`, `promptInstall()`, `isStandalone()`,
  `wasInstalled()`, `isAudioUnlocked()`, `getStorageEstimate()`,
  `requestPersist()`, `setDebugState(json)`, `getDebugState()`.
- IndexedDB `mimi-nano` v1: `roms` (keyPath `id`), `meta` (keyPath `key`).
  Godot IDBFS database is `/userfs`.
- With `?mimi_test=1`: `window.__mimiTest.seedRom(base64, name, ext?)`,
  `writeSramBase64(b64)`, `readSramBase64(id)`, `takeSramRead(id)`,
  `snapshot()`; `MimiBridge.putProbe/getProbe/takeProbe` exist regardless.

### Snapshot / debug state keys
- `MimiBridge.getDebugState()` returns only the GDScript-published JSON.
  `snapshot()` merges: GDScript state (`screen, locale, library_count,
  recent_count, favorite_count, recent_paths, favorite_paths, active_game,
  active_rom_id, core, startup_state, frames_presented, worker_frames,
  audio_frames_pulled, audio_dropped, last_error, rewind_entries,
  pending_ops, offline_ready, standalone, update_available, boot_count,
  touch_controls, wake_lock_on, back_guard_on, panel, state_slots,
  sram_size_on_disk, fit_rect {x,y,w,h} in Godot logical units, ui`), JS
  metrics (`hidden, visibility, dpr, viewport, jsErrors, safeArea, href,
  online, safeArea, bridgePing, library_ready, library_rev, ...`) and the
  bridge session snapshot (`has_session, startup_state, startup_error,
  running, paused, fast_forward, worker_frames, frames_taken,
  audio_pushed_frames, audio_dropped_frames, audio_queued_frames,
  sample_rate, core_fps, video_w, video_h, active_core, frame_available,
  pending_ops, last_error, rewind_entries, rewind_total_bytes,
  options_changed, option_definitions, worker_errors, input_mask,
  input_events`). Note the JS metrics key `viewport` overwrites the GDScript
  `viewport` in `snapshot()`; use `getDebugState()` for the Godot logical
  viewport.
- Per-screen `ui`: Home `{tab, focus_games, game_index, recent_index,
  favorite_index, game_count, message_key, system_index, system_count,
  system_name}`; Player `{error_visible, error_key, error_raw,
  touchpad_visible, touchpad_system, touchpad_buttons[{id,x,y,w,h}],
  touchpad_pressed, touchpad_pause_down, touchpad_fingers,
  touchpad_finger_pause, input_mode, input_touch_active}`; Settings
  `{focus_id, manage_open, about_open, confirm_open, shader_open,
  manage_items, status_key, install_visible, update_visible}`.
- `?mimi_debug=1` shows a compact English developer overlay (2 wrapped lines
  at 1600x720, font 12, on the root canvas).

### Worker timing, queues, rewind, SRAM
- Pacing: `setTimeout(tick, 1)`; normal runs at most 2 frames per tick,
  fast-forward at most 4 frames per tick stepping `frameInterval / 4` (4x);
  deadline resets to now if more than 250 ms behind (no catch-up burst);
  paused/stopped runs zero frames. Newest non-duplicate frame is posted once
  per tick; audio posted at the end of each tick when frames > 0.
- Main-thread audio queue caps at `1.5 * sampleRate` stereo frames and drops
  oldest chunks (counted in `audioDroppedFrames`).
- Rewind is raw state bytes (no zstd) + RGBA thumbnail <= 120x68; capture
  every `intervalFrames` (default 30) and on pause rising edge; `rewind_load`
  truncates newer entries and re-bases emulated frames; restore/clear bumps
  no epoch because thumbnails are fetched lazily.
- SRAM is compared against a baseline every 30 emulated frames, on pause
  rising edge, `flush_sram`, stop and after `unserialize`/`rewind_load`;
  changed bytes post `sram`; main writes `user://saves/<romId>.srm` and syncs
  IDBFS. Stored SRAM is written back into the core before frame 0.
- Core option definitions are cached once per core in
  `user://cache/core_options/<core base>.json` (schema v1: `{version:1,
  core, definitions}`) when a session becomes ready; no option probing on web
  (`start_probe` unsupported).
- `GET_VARIABLE`/`GET_VARIABLE_UPDATE` implement v2 semantics; the shim
  switches on the RAW env command value (the `RETRO_ENVIRONMENT_EXPERIMENTAL`
  bit is part of constants like `GET_INPUT_BITMASKS` and must not be masked
  off).
- Nestopia recommends `nestopia_blargg_ntsc_filter=disabled` (the default
  composite filter produces 602x224; disabled yields 256x224). No other core
  has recommended options.
- Unsupported env commands logged once per core: Gambatte 65581, 64, 23,
  65572, 65578; mGBA 65581, 62, 63, 65572, 65578, 23; Nestopia 65581, 55,
  65572; Snes9x 34, 55, 65578.

### Audio
- `SessionBridge._ensure_audio()` forces `AudioStreamPlayer.playback_type =
  AudioStreamPlayer.PLAYBACK_TYPE_STREAM` (1) before assigning the
  `AudioStreamGenerator` and calling `play()`; without it Godot logs "trying
  to play a sample from a stream that cannot be sampled" and stays silent.
  `project.godot` also sets `audio/general/default_playback_type.web=1`.
  Generator `buffer_length` is 0.25 s on web (0.1 s otherwise).
- **Phone audio uses direct Web Audio scheduling in the bridge**
  (`audioMode: "web_audio"`): Godot's non-threaded worklet bridge only keeps
  ~one 128-frame chunk in flight via postMessage and dropped ~45% of chunks
  on the moto g34, so `mimi_bridge.js` now schedules worker PCM chunks as
  `AudioBufferSourceNode`s 140 ms ahead of `AudioContext.currentTime` (drop
  only beyond 600 ms ahead, counted in `audioDroppedFrames`), flushing on
  pause/stop/FF. Worker skips audio while `fastForward` and clears the core
  audio buffer on pause/FF. `WebHost.uses_web_audio()` /
  `get_audio_played_frames()` feed `SessionBridge.audio_pulled_frames` and
  `takeAudio()` returns null in that mode; without `AudioContext` the bridge
  falls back to the bounded queue + Godot generator (`audioMode: "godot"`).
  Session snapshot keys `audio_mode`, `audio_played_frames`,
  `audio_ahead_ms` were added. Phone result: ~32.9 k frames/s for Gambatte,
  0 drops, ~250 ms ahead.

### Shaders / Flash Guard
- `ShaderLibrary.default_profile()` and the sanitize fallback use scaler
  `none` ("No shaders"); an empty stored profile (`sanitize_profile({})`,
  e.g. `Config.get_shader_default()` before any global preference is saved)
  also sanitizes to `none` (previously a missing `scaler.id` defaulted to
  `nearest`, so the in-game panel showed "Vecino más cercano" on first open);
  `_same_as_default()` treats `none`/`nearest` with no effects as default.
  `layers_for` appends the fixed Flash Guard pass unless the effective mode is
  `off`; `GamePostProcess` leaves it unbuilt while exposure is 1.0 and reuses
  it once dimmed.
- Follow-up 37 wires the real metric: `web/flash_metric.js` (32x18, 2x2
  samples/cell, squared sRGB linear luma, saturated red, 0.08 rise thresholds)
  runs in `mimi_worker.js` on the frame heap pointer and rides each `frame`
  message; `WebHost.poll_video()` stores the presented frame's metric and
  `Player` updates `FlashGuard`/`App` exposure; `reset_flash_metric` sends
  `flash_reset` on state load/rewind/reset/mode change/exit. Settings has a
  Flash protection row (Off/Standard/Strong, default Standard) and ShaderPanel
  keeps the per-game inherit/override row. Verified on WebGL2:
  `tests/web/node/flash_metric.mjs` 13/13, `tests/e2e/flash_guard.mjs` 23/23
  (real synthetic-GB palette flash dims Strong exposure and reaches the App
  post-process; Off stays 1.0/bypassed), and `tests/e2e/media_settings.mjs`
  (paused frame still changes for bilinear/scale2x and returns byte-identical
  on "No shaders" because scaler changes no longer reset the envelope).

### Touch-first UI
- `TouchLayout` (`src/ui/models/touch_layout.gd`) + `PlayerLayout`
  (`src/ui/models/player_layout.gd`): coordinates are UI logical units (CSS
  pixels on web = the window size reported by the `Ui` autoload), not a
  480x270 canvas. Portrait player: aspect-fit full-width video band at the
  top (`PlayerLayout.video_rect`) and a touch deck below (`deck_rect`) with
  shoulders/pause top row, D-pad left and A/B right (>= 64 px), Select/Start
  wide bottom row. Landscape player: aspect-fit centered video; overlay
  D-pad 64 px cells, A/B 74 px, MENU 96x48, shoulders 116x52, Select/Start
  84x52/72x52 (compact browser landscape 817x327 keeps >= 44 px; full
  landscape >= 48 px). Scale 80..130, opacity 30..100. `TouchGamepad` uses
  `Ui` + `set_video_rect()`; tests override via `test_size_override`,
  `test_safe_css_override`, `test_video_rect_override`, `refresh_layout()`.
- `TouchGamepad` tracks fingers by index, slides D-pad/face presses, calls
  `MimiBridge.vibrate(8)` on each new press when `touch_haptics`, and emits
  `pause_requested` after updating state (so `Player` can pause synchronously).
- `PauseMenu` ignores item activations for 220 ms after opening
  (`OPEN_GUARD_MS`) so a touch release on MENU cannot trigger Resume.
- `InputMode` ignores Godot's emulated mouse events from touch
  (`InputEventMouseButton.device == -1`) so `touch_active` is not cleared.
- `ConfirmModal` sets explicit left/right focus neighbors between Cancel and
  Confirm (Cancel focused first).
- `Settings`: fresh visit from Home starts on LANGUAGE; returning from a
  sub-screen (`controller_settings`, `core_settings`) restores the semantic
  focus row via `restore_state`; overlays/back are handled by `request_back()`.
- `Player` uses the game title (from `Library.get_game_by_path`) as the
  gallery/shader label stem, falling back to the ROM stem.
- Responsive UI (`src/autoload/ui.gd` `Ui`): the UI SubViewport renders at
  the fitted physical window resolution with `size_2d_override` equal to the
  window CSS pixels (logical coords are CSS px, 1:1 with the page) and
  `size_2d_override_stretch` true, positioned at the ScreenFit rect. `Ui`
  exposes `size`, `insets` (safe-area from `MimiBridge.getJsMetrics()`),
  `density`, `physical`, `safe_rect()`, `content_rect()`,
  `is_portrait/is_landscape/is_short (<360 high)/is_narrow (<560 wide)` and
  emits `changed`. `Config.display_mode` is always `"responsive"` (legacy
  `pixel|fill|stretch` values sanitize to it); `Config.body_text_size`
  defaults to 12 (11..13). Theme sizes: `FONT_SIZE=12`,
  `SMALL_FONT_SIZE=11`, `TITLE_FONT_SIZE=16`, `BRAND_FONT_SIZE=18`,
  `BUTTON_HEIGHT=48`, `ROW_HEIGHT=48` (`MimiThemeFactory.button_box()`
  padding). Home: landscape header + systems row + horizontal game rail;
  portrait 2-row header + 3-wide system window + paged 3-column cover grid
  (9 games/page) and a large ADD GAMES button grounded in the empty state
  (empty hint label height measured with `TextFit.required_height`,
  `max_lines_visible=0`). Player: portrait video band + touch deck /
  landscape video with overlay gamepad. Overlays are orientation-aware:
  PauseMenu single column portrait and 2-column grid only on landscape height
  < 480; Gallery 4-col landscape / 2x2 portrait; Rewind 5/3 cards; ShaderPanel
  bottom sheet at 42% (portrait) / 40% (landscape) / 32% (compact) of the
  window so the live game stays visible above it in landscape; CoreOptionsPanel
  full safe area; VirtualKeyboard 10-col keys with 3-col portrait / 5-col
  landscape specials and 44 px compact action rows; Settings/Controller/Core
  lists with 48-52 px rows. Labels use manual wrapping through
  `TextFit.wrap_text()`/`required_height()` instead of `autowrap_mode` inside
  containers (avoiding inflated minimum heights); `ChoiceRow` minimum is
  (64, 24) and wraps two lines on narrow screens. `MimiBridge.getJsMetrics()`
  reports `screen_size` (never `screen`, which clashes with App's `screen`).
  Debug state exposes `ui_size`, `ui_insets`, `ui_orientation`, `ui_density`,
  `ui_root_scale`, plus screen rects: Home `tab_rects`, `system_rects`,
  `game_rects`, `settings_rect`, `search_rect`, `install_rect`, `geom`,
  `keyboard`, `library_empty`, `systems`, `install_visible`; Player
  `video_rect`, `touchpad_buttons`, `pause_buttons`, `gallery_buttons`,
  `gallery_slots`, `rewind_buttons`, `shader_buttons`, `core_options_buttons`,
  `confirm_modal`; Settings `row_rects/scroll_rect/back_rect`;
  ControllerSettings/CoreSettings rects. The `fit_rect` + `viewport` mapping
  still exists for tests; on web the UI fills the window so it is normally
  the identity. Installed WebAPK uses full height (411x817 CSS portrait,
  914x411 landscape); browser Chrome toolbars reduce the page (411x761 /
  817x327 CSS).

### Tests delivered
- Headless: `tests/run_tests.gd` -> `tests/run_tests_case.gd` (run via
  `root.add_child` so autoload names resolve) covering catalog, rom format,
  config, recent/favorites, WebHost offline, core option cache, library
  sorting/history, models, StateStore, TouchLayout, TouchGamepad, and
  localization catalog checks (validate_catalog, en/es_MX placeholder parity,
  every dotted literal in `src/` resolves, no unused keys except
  `shader.param_*`). `src/i18n/strings.csv` was pruned to the 262 keys the
  Nano UI references.
- Node: `tests/web/node/run_all.mjs --require-all` runs Gambatte (synthetic
  GB), mGBA, Nestopia and Snes9x real ROM fixtures from `build/test_roms/`.
- Browser E2E on desktop Edge (`tests/e2e/`): `pwa_smoke`, `slice_gb`,
  `library_flow`, `touch_flow` (mobile 1600x720, CDP touch multi-touch/slide),
  `core_matrix` (all four cores), `android_polish` (visibility, back guard,
  install prompt, offline reload), `error_flows` (aborted wasm fetch, bad ROM,
  corrupt zip), `stress` (10 launch/exit cycles, pause/save loops, reload
  mid-game, early cancel), `media_settings` (controller remap screen, settings
  shaders editor, live in-game shader preview), `captures` (en/es_MX
  screenshots). E2E uses fresh contexts; deliberate failure tests block or
  filter expected errors.
- Test hooks added for phone automation: Home `ui.add_button_rect`,
  `ui.system_name/system_index/system_count`; App debug `fit_rect`; bridge
  `takeHiddenPause()`, `audioOutputSupported()`, session snapshot keys
  `audio_mode`, `audio_played_frames`, `audio_ahead_ms`.
- Background auto-pause: JS `visibilitychange` pauses the worker directly
  (`autoPauseHiddenSession` + `hiddenPause`) because rAF stops while hidden
  on Android Chrome; App consumes `takeHiddenPause()` on return and opens the
  pause overlay. A DevTools debugger attached to Android Chrome suppresses
  `visibilitychange`/`document.hidden` entirely while the activity is
  backgrounded (rAF still stops), so `App._process` also treats a main-loop
  gap >= 1500 ms (`_last_frame_ms` -> `_on_frame_gap()`) as a background
  return and calls `Player.on_app_hidden()` (pauses the worker immediately,
  opens the pause menu, releases the wake lock).
- Android real-device test gotchas (`tests/e2e/phone_lib.mjs`): ROMs pushed
  with `adb push` must be MediaStore-scanned before DocumentsUI lists them;
  the DocumentsUI landscape list shows ~1 row so scroll between picks;
  Chrome DevTools is unresponsive while DocumentsUI is foreground; dismiss
  unrelated camera/mic permission prompts (`No permitir`); the phone
  occasionally rotated back to portrait after HOME in testing, so the phone
  tests re-apply `accelerometer_rotation=0, user_rotation=1`
  (`ensureLandscape()`) and restore auto-rotate at the end.
- Fast forward in the pause menu only flips `Player._fast_forward_toggle`;
  the host receives FF after Resume (while any modal is open
  `_update_fast_forward` keeps the host at false). Pause menu row centers
  (canvas 480x270): resume ~32, gallery ~58, rewind ~83, shaders ~108, core
  options ~132, fast forward ~157, reset ~181, exit ~205. The in-game
  ShaderPanel is a bottom sheet whose "Usar predeterminado" / "Cerrar"
  buttons sit at canvas y ~241 (x ~122 / ~352). Shader choice rows wrap
  around, so scripts should read `Player` debug `ui.shader_scaler`,
  `ui.shader_effects`, `ui.shader_focus` (`row:<n>` / `button:<name>`) and
  navigate until the wanted value is reached instead of counting key presses.
  Worker frame messages carry `emu` (emulated frame count) and snapshots
  expose `emu_frames`; `worker_frames` counts posted frame messages (at most
  one per tick), which under-reports fast-forward speed.
- `tests/e2e/phone_matrix.mjs` and `phone_shader.mjs` cover the real phone;
  `scripts/test_all.ps1 -Phone` runs the matrix after the desktop suites.

### Responsive UI, orange icon, installed WebAPK, real 103-ROM library (2026-12-28)
- **Responsive UI:** `src/autoload/ui.gd` (`Ui`) is the single window model:
  logical units are CSS pixels (same as the window), with safe-area `insets`
  from `MimiBridge.getJsMetrics()` (`screen_size`, never `screen`), `size`,
  `density`, `physical`, `safe_rect()`, `content_rect()`, `is_portrait`,
  `is_landscape`, `is_short` (< 360 high), `is_narrow` (< 560 wide) and a
  `changed` signal. `App` renders the UI SubViewport at physical resolution
  (`size_2d_override` = CSS px, stretch true) so there is no 480x270
  letterbox. `Config.display_mode` is always `"responsive"` (legacy values
  sanitize); `Config.body_text_size` defaults to 12 (11..13). Theme sizes:
  FONT_SIZE 12, SMALL_FONT_SIZE 11, TITLE_FONT_SIZE 16, BRAND_FONT_SIZE 18,
  BUTTON_HEIGHT 48, ROW_HEIGHT 48. Home: landscape header + all systems row +
  horizontal game rail; portrait 2-row header + 3-wide system window + paged
  3-column cover grid; empty hint height via `TextFit.required_height` with
  `max_lines_visible=0`; INSTALL APP stays visible on an empty library too.
  Player: `PlayerLayout` (portrait top video band + touch deck; landscape
  aspect-fit video + overlay gamepad). Overlays responsive: pause 1-col
  portrait / 2-col landscape height < 480; gallery 2x2/4-col; rewind 3/5
  cards; ShaderPanel bottom sheet 42%/40%/32%; CoreOptionsPanel safe area;
  keyboard 10-col keys (3-col portrait / 5-col landscape specials, 44 px
  compact action rows); Settings/Controller/Core lists 48-52 px rows. Use
  `TextFit.wrap_text()`/`required_height()` instead of `autowrap_mode` inside
  containers; `ChoiceRow` minimum (64, 24) wraps two lines on narrow screens.
  Debug state exposes `ui_size`, `ui_insets`, `ui_orientation`, `ui_density`,
  `ui_root_scale` and per-screen rects (Home `tab_rects`, `system_rects`,
  `game_rects`, `settings_rect`, `search_rect`, `install_rect`, `geom`,
  `keyboard`; Player `video_rect`, `touchpad_buttons`, `pause_buttons`,
  `gallery_buttons`, `gallery_slots`, `rewind_buttons`, `shader_buttons`,
  `core_options_buttons`, `confirm_modal`; Settings `row_rects`, `scroll_rect`,
  `back_rect`; Controller/CoreSettings rects).
- **Orange icon:** `icon.svg` (root, orange checkerboard) is the single
  source; `scripts/make_icons.py` rasterizes `icon.png` (256) and
  `web/icons/icon_{144,180,192,512}.png` + `icon_maskable_512.png` from it.
  `web/.gdignore` was removed so Godot re-imports icons. `post_export.mjs`
  patches `index.html` (viewport-fit=cover, apple meta, dark color-scheme,
  `<meta name="google" content="notranslate">`) and the manifest
  (`id`/`scope` "./", `start_url` "./index.html", name/short_name Mimi Nano,
  display standalone, orientation any, theme_color #ff8a2b,
  background_color #12141c, icons curated to the four `icons/icon_*.png`
  files — never Godot's `index.*.png`).
- **Phone tooling:** `phone_lib.mjs` `uiDump()` removes `/sdcard/ui.xml`
  before dumping and retries (avoids stale launcher nodes) and XML-unescapes
  `&amp;` etc.; `connectPhone()` foregrounds Chrome Main (not the WebAPK
  host), prefers the matching tab with `__mimiTest`, and `MIMI_PHONE_URL`
  selects origin. Launcher icons are found by scanning home pages after HOME
  (Mimi icon on page 1 of the moto launcher). Installed PWA tests inject a
  `window.__mimiTest` shim built only from production bridge APIs
  (`getDebugState`, `getJsMetrics`, `listRoms`, `__mimiSessionSnapshot`).
  Multiple WebAPKs can exist (`org.chromium.webapk.a53530f70f21586cc_v2` is
  Mimi's newest; find it by scanning APK bytes for "Mimi Nano" + newest
  `lastUpdateTime`).
- **DocumentsUI picker:** real zips live under
  `/sdcard/Download/MimiNano/roms/<Folder>/` and MediaStore-scanned. Rows
  scrolled under the translucent bars are still reported by uiautomator but
  not tappable: only y 395..1282 rows count, and the list is scrolled with
  slow short drags (~4 rows, duration 1400 ms) so no row is skipped by fling
  momentum. Multi-select long-press + taps + `Seleccionar` works for folders;
  `phone_import_roms.mjs` falls back to deterministic single-file taps when
  <= 12 titles remain (selecting 5 rows occasionally lost one tap).
- **Installed PWA verification:** `phone_installed.mjs` (44/44) launches the
  WebAPK from the home-screen icon (standalone 411x817 portrait; landscape
  817x383 because system bars take width/height), verifies orange icon/
  manifest/cache (26 precache entries, cache key
  `Mimi Nano-sw-cache-1798496940|2521467`), shared 103-title library, touch
  play/pause/rotation/exit, then enables airplane mode, force-stops Chrome +
  WebAPK, relaunches from the home-screen icon and plays a GBA title offline
  (frames + audio + pause + landscape + exit), restoring network afterwards.
  A temporary HTTPS tunnel (tunnelmole) exposed only `build/web`; it never
  served ROMs (build/web has 0 ROM/archive files).
- **Verification (2026-12-28):** headless `run_tests` 302; desktop suites
  `pwa_smoke` 31/31, `slice_gb` 26/26, `library_flow` 46/46, `touch_flow`
  26/26, `android_polish` 34/34, `error_flows` 16/16, `stress` 10/10,
  `media_settings` 11/11, `responsive_flow` 79/79 (new), `core_matrix` 76/76;
  real phone `phone_matrix` 149/149 (responsive UI; 59.7-60.1 worker fps,
  55.0-55.9 presented, 0 drops), `phone_responsive` 34/34, `phone_shader`
  12/12 landscape + 12/12 portrait, `phone_import_roms` 103/103 on HTTPS
  origin (Game Boy 32, NES 10, SNES 22, GBA 39), `phone_roms` 103/103 unique
  titles launched (8/8), `phone_installed` 44/44. Final export `index.pck`
  574,224 B, `index.wasm` 32,012,415 B, `index.html` 5,978 B, SW cache key
  above. Desktop captures refreshed (45 PNG en/es_MX) and phone screenshots
  under `build/screenshots/phone/`.

## Follow-up 35 - Android-style touch Home, es_MX priority, hold transport controls, A/V sync, public GitHub Pages deployment

- **Spanish first:** `Locale.FALLBACK_LOCALE = "es_MX"` and `_resolve_initial()` returns `es_MX` for fresh installs regardless of browser/OS locale; English is only used when selected in Settings (or `MIMI_LOCALE=en`). `index.html` lang and the manifest lang are patched to `es-MX` by `post_export.mjs`. New copy keys: `touch.menu/select/start/rewind/fast_forward`, `home.add_short`, `home.sheet_*`.
- **Home (`home.gd`, `home_layout.gd`, `home_header.gd`, `home_carousel.gd`):** one-row top bar (`Buscar`, `Agregar`, `Ajustes`; widths are measured for Press Start 2P with the 10 px button margins), bottom navigation tabs (`Sistemas/Recientes/Favoritos`, 56 px, safe-area aware), 2x2 system chips with counts in portrait (one 4-chip row in landscape), and a continuously scrollable cover grid for both orientations (portrait 3 columns, landscape 5/6 columns). Touch gestures: vertical fling with inertia (`_scroll_offset/_scroll_velocity`, `SCROLL_FRICTION`), horizontal swipe changes tabs, single tap launches a tile directly (`_on_game_card_pressed` -> `_launch_game_index`), hold >=550 ms opens a bottom action sheet (`MimiModal`; Jugar / Anadir-Quitar favorito / Cancelar; outside tap or back closes), grid stays clipped in `GameRow`. Home exposes `is_modal_open()`, `has_back_action()`, `request_back()`; App asks `has_back_action()` so the browser back guard is active only for modals or non-SYSTEMS tabs (SYSTEMS root drops the guard). A `_refresh_back_guard` walks up to App. Empty hints/favorites render correctly (`max_lines_visible=-1`, measured 64+ px height for es_MX).
- **Transport controls (`touch_layout.gd`, `touch_gamepad.gd`, `player.gd`, `web_host.gd`, `mimi_worker.js`):** every touch deck gets `rewind`, `pause`, `fast_forward` in a top dock, ordered and centered; landscape buttons sit between (or below, on narrow windows) L/R shoulders; portrait uses transport row + separate L/R row on SNES/GBA; clusters start 20 px below the dock (>=37 px measured gap on the phone). Labels are localized via `label_key` (`REBOBINAR`, `MENU`, `AV. RAPIDO`, ...). TouchGamepad treats them as press-release controls and emits `transport_pressed/released`; `reset_state()` releases held transport. Hold fast-forward sets 4x speed with audio muted; hold rewind sends `rewind_start`, the worker restores keyframes backwards every ~70 ms after a 180 ms tap guard (one `retro_run` per restore for a visible frame, audio cleared), and `rewind_stop` trims newer entries and resumes. Short rewind taps do nothing; opening pause/hiding the app cancels held transport.
- **Audio/video sync (`web/mimi_bridge.js`):** measured on the moto g34: `AudioContext.outputLatency` is ~192 ms for active output (baseLatency ~80 ms; independent of latencyHint/sampleRate). The old fixed 140 ms scheduling lead therefore put audio >300 ms behind video. New scheduler computes lead = max(12 ms, 36 ms - outputLatency) + adaptive boost (starts 15 ms on coarse pointers, grows 15 ms per real underrun up to 95 ms, no decay); trims sustained backlog; drift-corrects gently; updates metrics `audio_ahead_ms` (newest chunk start), `audio_output_latency_ms`, `audio_pipeline_ms`, `video_delay_ms`. Frames are queued in `frameQueue` and released at `dueAt = arrival + max(0, pipeline - 20 ms display allowance)` so video and sound reach the user together; queue flushes immediately on fast-forward/rewind. Worker ignores in-flight audio while paused/FF/rewinding. Phone measurements: lead avg ~55 ms, pipeline ~245 ms, video delay ~225 ms (residual one display allowance ~20 ms), drops 0, underruns after warm-up +0. Desktop headless: pipeline ~85 ms, video delay ~65 ms.
- **Public source + Pages (`LICENSE`, `THIRD_PARTY_NOTICES.md`, `web/licenses*`, `scripts/make_source_bundle.sh`, `scripts/deploy_pages.ps1`):** repo is GPL-2.0 with full upstream notices in `web/licenses/` and `licenses.html`; `/source/mimi-nano-source-<short>.tar.gz` on the site contains the repo tree at the deployed commit plus the four pinned/patched core trees (no `.git`, ROMs or compiled cores); `version.json` records commit/source path. `deploy_pages.ps1` exports, verifies 0 forbidden files/4 core modules, requires a clean tree, pushes main, and force-pushes only `build/web` to orphan `gh-pages` with `.nojekyll`, `licenses/`, `source/`. Site: `https://tsintsuni.github.io/Mimi-Nano/` (subpath SW scope verified, 35 precache entries, offline reload works). New Pages WebAPK: `org.chromium.webapk.a51174e7cb6ba3df4_v2`; old tunnel WebAPKs uninstalled. Pages install tested on phone; 103 real ROMs re-imported on the Pages origin with `phone_import_roms.mjs`.
- **Tests:** new desktop `touch_home.mjs` (33 checks: default es_MX/lang, bottom nav, 2x2 chips, fling scroll, one-tap launch, horizontal tab swipe, long-press sheet, favorite, back guard layers) and `transport_flow.mjs` (24 checks: transport geometry/separation, audio lead/pipeline/drop/under-run, video delay alignment, hold FF at ~240 emu fps, short-tap guard, hold rewind scrub/trim/resume, pause/exit). New phone `phone_controls.mjs` (same flows on the moto g34 with measured audio/video pipeline + rotation + Android back via adb); `phone_shader.mjs` threshold updated for low adaptive lead. Existing suites updated for new ids, default es_MX and Home layout. `scripts/test_all.ps1` includes the two new desktop suites.

### Follow-up 35b - controller layout never overlaps the game screen (portrait + landscape)

- **Portrait stale-draw cause:** idle gameplay renders the UI SubViewport with `UPDATE_DISABLED`; `TouchGamepad._rebuild_layout()` only called `queue_redraw()`, so the cached UI texture showed the transport buttons at the early 4:3 fallback video band (308 px) even after the real frame arrived (Game Boy 370 px) - the drawn row covered the bottom of the picture while hit rects were already below it. `TouchGamepad._mark_dirty()` now calls `queue_redraw()` plus `_request_ui_redraw()` up the tree; all layout/config/locale/state redraws use it. Debug exposes `touchpad_dirty_requests`; `transport_flow` asserts >0 and that every portrait control lies strictly below `video_rect`.
- **Landscape non-overlap layout:** `PlayerLayout.landscape_regions(size, insets)` reserves a 54-56 px top strip and left/right panels (148-198 px based on safe width, max 34% each, centre kept >=140 px) and `PlayerLayout.video_rect()` fits the video only inside the centre rect. `TouchLayout._build_landscape` puts L/R shoulders at the top corners, SEL/START beside them, and the Rebobinar/Menú/Avance rápido dock centered in the top strip (all widths shrink to fit down to 44 px, 48 px on primary phones); D-pad lives centered in the left panel and the SNES diamond / diagonal A-B pair in the right panel. No button intersects the centre video rect at any tested size/inset/scale (914x411, 817x271, 568x320; insets 0/32/48; scale 80/100/130). Phone 817x327 landscape video: 303.3x273 at (256.8,54); desktop 914x411 4:3 video fits the centre rect. Tests updated: headless `run_tests` 304 checks (landscape aspect/centre/no-panel-intersection + all layout buttons exclude video rect), `responsive_flow` 80 checks, `transport_flow` 27 checks, `phone_controls` 41 checks, `phone_responsive` 35 checks, `phone_installed` 50 checks.
- **Background auto-pause timing:** App frame-gap detection threshold lowered from 1500 ms to 900 ms because Chrome Android can keep rendering ~1 s into the HOME transition with DevTools attached; phone_matrix 149/149 passes again (including background/foreground auto-pause).
- **Home chips:** portrait systems strip increased to 104 px so each of the 2x2 chips is 48 px high (`phone_responsive` 35/35).

Final verification (2026-12-29): `scripts/test_all.ps1` ALL SUITES PASSED
(`run_tests` 304, `pwa_smoke` 32, `slice_gb` 26, `library_flow` 46,
`touch_flow` 26, `android_polish` 35, `error_flows` 16, `stress` 10,
`media_settings` 11, `responsive_flow` 80, `touch_home` 33,
`transport_flow` 27, `core_matrix` 76; core smoke 4/4). Phone suites on the
final build: `phone_controls` 41/41 (portrait audio pipeline 254.2 ms vs
video delay 234.2 ms, residual 20 ms), `phone_responsive` 35/35,
`phone_matrix` 149/149, `phone_shader` 12/12 landscape + 12/12 portrait,
`phone_installed` 51/51, `phone_roms` 103/103 unique titles.


## Follow-up 36 - pure black PWA system bars, gesture-first Settings touch UI, English Select/Start labels, Spanish README (2026-12-29)

- **Black PWA border:** `web/head_include.html`, the inline snippet in
  `export_presets.cfg`, `web/offline.html` and `web/mimi.css`/manifest use
  `theme-color`/`theme_color` `#000000` while splash `background_color`
  remains `#12141c`; in-app orange accents are unchanged. Chrome status bar
  follows the page meta immediately; the Android navigation bar follows the
  WebAPK manifest metadata, so the old WebAPK was uninstalled and reinstalled
  from Pages (`org.chromium.webapk.aa27dcb50f148b24c_v2`) to get both bars
  pure black; the shared 103-title IndexedDB library survived. `pwa_smoke`
  and `phone_installed` assert `#000000` and sample portrait/landscape
  screenshots for pure-black status/navigation bars.
- **Gesture-first Settings (`touch_gesture.gd`, `touch_scroll.gd`,
  `option_picker_sheet.gd`, `edge_swipe_back.gd`):** Settings, Core Options,
  Controller Mapping, Shaders, Manage Games, About/Licenses and the
  shader/core-option panels share a touch layer that captures raw
  `ScreenTouch`/`ScreenDrag` and swallows Godot's emulated mouse events over
  the active list. Vertical drag anywhere (including on a row) scrolls with
  fling inertia, clamps at both ends and draws a slim scroll-position cue;
  drags never focus or activate rows, and focus returns to the pre-drag row.
  Two-option `ChoiceRow`/`OptionRow` toggle directly on tap; three-or-more
  open a single-choice bottom sheet (56 px rows, wrapped labels, check marker,
  scrollable, tap outside or Close cancels) and horizontal swipe on a value
  row steps it. Left-edge swipe right backs out of screens, sub-screens,
  overlays, pickers and modals (modals without a list use `EdgeSwipeBack`).
  Settings rows are 52-56 px, help text wraps to two readable lines in
  portrait/normal landscape (compact landscape stays single-line), overlays
  and panels are touch-scrollable, and keyboard/gamepad focus and cycling are
  unchanged. `OptionPickerSheet` is added to the active screen root and sets
  `mimi_option_picker_open` meta so every scroller underneath ignores input
  while it is open; screen `request_back()` closes it first.
- **Controller labels:** `touch.select` is `SELECT` and `touch.start` is
  `START` in both locales (was `SEL`/`INICIO` in es_MX); controller mapping
  rows use `Select` and `Start` in both locales. Landscape Select/Start pills
  were widened (62-92 / 56-84 px) and the meta label shrinks to 8 px if a
  compact target is narrower. Debug `touchpad_buttons` include localized
  `label`; layout and phone tests check SELECT/START in both orientations.
- **Spanish README:** `README.md` is fully translated to Spanish (features,
  quick start, Pages install, Android USB install, tests, docs, limitations).
- **Verification:** desktop `scripts/test_all.ps1` ALL SUITES PASSED:
  `run_tests` 373 checks, core smoke 4/4, `pwa_smoke` 32, `slice_gb` 26,
  `library_flow` 46, `touch_flow` 26, `android_polish` 35, `error_flows` 16,
  `stress` 10, `media_settings` 11, new `settings_touch` 48,
  `responsive_flow` 80, `touch_home` 33, `transport_flow` 27,
  `core_matrix` 76. Phone (moto g34 5G, Chrome 159): `phone_responsive`
  42/42, `phone_controls` 43/43 (labels SELECT/START, audio lead avg 58 ms,
  output latency 191.7 ms, pipeline 249.7 ms, video delay 229.7 ms, drops 0,
  underruns +1), `phone_installed` 58/58 (portrait and landscape black bars,
  SELECT/START labels in es_MX, 103-title library, offline cold start).
  Pages deployed commit `5b945aaa710f` with source archive
  `/source/mimi-nano-source-5b945aaa710f.tar.gz`; `phone_responsive.mjs`
  covers on-device Settings drag/fling, bottom-sheet selection, picker edge
  close and Settings edge back. See `docs/android-test.md`.

## Follow-up 37 - save export/import and real Flash Guard metric (2026-12-29)

- **Save backups:** `src/ui/models/save_backup.gd` (pure manifest validation,
  canonical archive paths, imported-game matching by ROM SHA-256, new/replaced
  counts, slot metadata merge, dated filename) plus
  `src/core/save_backup_service.gd` (collect `user://saves/<id>.srm` + state
  slots/thumbnails, stage base64 entries through `MimiBridge.backupExport*`,
  take extracted import buffers through `MimiBridge.backupImportTakeFile`,
  write via `Storage` and `StateStore` under local game keys, sync IDBFS).
  `web/mimi_bridge.js` builds/downloads a stored ZIP
  (`MimiNano-Saves-YYYYMMDD-HHMM.zip`) and parses picked backup ZIPs with
  manifest/path/duplicate/encryption/method/CRC/size/cap checks (256 MiB
  archive+uncompressed cap, 32 MiB per file, 4 MiB thumbnails, 4096 entries).
  Settings adds EXPORT SAVES and IMPORT SAVES: import previews matched/
  skipped games and new/replaced saves/states in `ConfirmModal`, cancels
  without writing, and discards pending data on cancel/error. No ROM, config
  or core files are included. Strings are localized en/es_MX; new rows keep
  52-56 px touch targets, gesture scrolling and keyboard/gamepad focus.
- **Flash Guard:** `web/flash_metric.js` mirrors Mimi's native `FlashMetric`
  (32x18, 2x2 samples/cell, squared sRGB linear luma, saturated red, 0.08
  rise thresholds) and is loaded with `importScripts` by `mimi_worker.js`;
  the worker computes it on the frame heap offset and attaches `flash` to
  each `frame` message, so the bridge's delayed frame queue carries the
  matching metric. `WebHost` stores the presented metric
  (`get_flash_metric`/`reset_flash_metric` + worker `flash_reset`), `Player`
  feeds it to `FlashGuard` and applies gain via the existing
  `flash_exposure_apply` -> `GamePostProcess.set_exposure`, resetting on
  state load/rewind/reset/guard-mode change/exit. Settings adds Flash
  protection (Off/Standard/Strong, default Standard; bottom-sheet picker on
  touch); per-game inherit/override remains in ShaderPanel. Scaler/effect
  changes keep the current envelope (no one-frame brightening of paused
  frames). `scripts/post_export.mjs` copies/precaches `flash_metric.js`.
- **Verification:** `scripts/test_all.ps1` ALL SUITES PASSED: `run_tests`
  402 checks (new SaveBackup/FlashGuard checks), `flash_metric` 13/13, core
  smoke 4/4, `pwa_smoke` 32, `slice_gb` 26, `library_flow` 46, `touch_flow`
  26, `android_polish` 35, `error_flows` 16, `stress` 10, `media_settings`
  11, `settings_touch` 48, new `flash_guard` 23/23, new `save_backup` 46/46
  (real download/FileChooser: export manifest+SRAM+state+PNG, preview
  replace/new counts, cancel, confirm restore SRAM/state after relaunch,
  fresh-profile new import with a renamed ROM file, invalid ZIP rejected),
  `responsive_flow` 80, `touch_home` 33, `transport_flow` 27,
  `core_matrix` 76.
- **Phone / Pages:** `phone_responsive` 42/42 on the local build; phone Flash
  protection bottom-sheet selection and real Strong dimming matched the App
  exposure; a real adb tap exported
  `/sdcard/Download/MimiNano-Saves-20261229-1802.zip` (1,293,711 B) to Android
  Downloads (CDP-synthetic touches are ignored by Chrome for blob downloads);
  selecting it in DocumentsUI previewed 5 matched games (2 replaced saves, 1
  new state, 4 replaced states), confirmation restored 2 saves + 5 states, and
  relaunching the game delivered the restored SRAM to the core with state slot
  0 present (phone feature verification 15/15). Pages deployed final commit
  `f4b84b5` (`version.json` and `flash_metric.js` verified live).

## Follow-up 38 - RTC, quick resume, audio latency modes, per-game options, library ZIP, rewind settings, es_MX core options, sleep-when-paused worker (2026-12-31)

- **RTC (RETRO_MEMORY_RTC):** shim exports `mimi_core_rtc_size/read_rtc/write_rtc`; info JSON adds `supportsRtc`, `rtcSize`. Worker restores `rtcData` at start, snapshots RTC beside SRAM (every 30 emulated frames, pause edge, `flush_sram`, `unserialize`, `rewind_load`, stop) and posts `rtc {data}` only when bytes change. Bridge `rtcPendingInfo()/takeRtcBuffer()`; `WebHost` writes `user://saves/<id>.rtc` atomically and throttles IDBFS sync (<= once per 5 s during play, forced on stop). Save backups carry optional `saves/<id>.rtc` (`rtc_size` in the manifest; old manifests without it still load; importing a backup deletes that game's quick-resume snapshot). Test hooks `writeRtcBase64(b64)`/`readRtcBase64(id)`/`takeRtcRead(id)`; `make_gb_rom.mjs` writes `synthetic_gb_rtc.gb` (cart 0x10 MBC3+TIMER+RAM+BATTERY) which exposes RTC on Gambatte (8 B) and mGBA (48 B); Nestopia has none and Snes9x reports 0 for the test ROM. Gambatte savestates store RTC `baseTime` as 32-bit `unsigned long`, so real unix-second timestamps (high bytes zero) round-trip through save states; arbitrary 64-bit patterns truncate.
- **Rewind settings:** `Config.rewind_enabled` (true), `rewind_interval_frames` (15/30/60, default 30), `rewind_budget_mb` (16/32/64, default 32). Settings rows Rebobinar / Detalle de rebobinado / Memoria de rebobinado; `SessionBridge` passes them at start, live changes go through `WebHost.set_rewind_*` -> `rewind_config`. Worker `started` reports `rewindEnabled/rewindBudgetBytes/rewindIntervalFrames` (snapshot keys `rewind_enabled`, `rewind_budget_bytes`, `rewind_interval_frames`).
- **Audio latency mode:** `Config.audio_latency_mode` = `sync` (default; full video delay matching the audio pipeline), `balanced` (half delay), `low_latency` (no video delay, minimum scheduling lead). Settings row Latencia de audio; App calls `MimiBridge.setAudioLatencyMode(mode)` on boot and on config change. Bridge scales `audioSyncDelayMs` by `AUDIO_LATENCY_MODES` (`sync` 1, `balanced` 0.5, `low_latency` 0), flushes the frame queue on change and reports `audio_latency_mode` in session snapshots.
- **Quick resume:** `Config.quick_resume` (default true). `StateStore.resume_state_path()/resume_meta_path()` = `user://states/<key>.resume.state|.json` (outside the 4 gallery slots, never in save backups; `Library.delete_game` removes them via the `key.` prefix). Capture: `Player.exit_to_library()` first saves the state (bounded 800 ms; `get_status()` drains the worker reply), writes meta and only then tears down; `on_app_hidden()` refreshes it after auto-pause. Launch: Home checks `has_resume_state()` and opens the ResumeSheet (`home.resume_title/continue/new`; Continue emits `play_requested`; Start fresh deletes the snapshot and emits `play_fresh_requested`; long-press Play skips the sheet and continues directly). `Player.resume_on_load` (set by App) loads the snapshot once the session runs. Debug `ui.resume_loaded`, `resume_available`, `resume_capture_pending`, `resume_load_pending`; App debug `resume_files`.
- **Per-game core options:** `Config.game_core_options` = `{<romSha256>: {key: value}}` (sanitized). Precedence game > global > recommended > default (`CoreOptions.get_effective_values(..., game_id)`, `apply_overrides(host, core_path, game_id)`, `set_game_override/clear_game_overrides/clear_for_game`; `Library.delete_game` clears them). The live `CoreOptionsPanel` gets a scope row (global/game) when opened with a `game_id`; it opens in global scope showing stored/global values (not the running core's per-game override), switching to game overlays live host + per-game overrides; Reset clears the active scope. Settings Core Options stays global. Debug `ui.core_options_scope`, `core_options_scope_rect`, `core_options_values`, `core_options_first_label`.
- **es_MX core options:** `tests/fixtures/core_options_en.json` (generated by `tests/web/node/dump_core_options.mjs` from the four modules) + `scripts/gen_core_options_i18n.py` (translation tables; fails on missing label/info/value; palette/console names kept) -> `src/core/core_options_i18n.gd` (`localize(core_key, definitions, locale)`). Definitions stay English in the cache and stored options keep core values; panels localize for display; `en` returns definitions unchanged.
- **Library portability:** Settings Exportar/Importar biblioteca. Bridge downloads `MimiNano-Library-YYYYMMDD-HHMM.zip` (stored ZIP: `mimi-library.json` + `roms/<sha256>.<ext>`, caps 1024 games / 64 MiB per ROM / 512 MiB total / 520 MiB archive). Import validates the manifest, extracts and SHA-256-verifies every ROM in JS (`libraryExportFinish/Status`, `pickLibraryFile`, `libraryImportStatus`, `libraryImportCommit`, `libraryImportDiscard`); GDScript previews new vs already-installed games (`src/ui/models/library_backup.gd`, `src/core/library_backup_service.gd`) and commits straight into IndexedDB (`commit {started,done,ok,error,added,skippedDuplicates}`); duplicates skipped, writes only after confirm. Debug `ui.library_plan`, `library_last_export`, `library_last_import`, pending flags.
- **Back guard fix:** disabling the guard defers `history.back()` one tick (30 ms) so a guard re-armed in the same frame (Home sheet closes and launches the game) keeps the sentinel; the popstate from our own step-back is counted and ignored (`pendingSilentBacks`). Prevents a stale back request pausing a just-launched game and stray history navigation.
- **Worker wakeups / battery:** pacing schedules one timer timed to the next frame deadline (`scheduleTick(delay)`), replacing the 1 ms poll; while paused neither the frame timer nor the log-poll interval runs (the worker sleeps until messages arrive); `unpause`, `set_fast_forward`, `rewind_start`, state loads and `start` wake it. Diagnostics `stats {ticks, logPolls}` posted once per second while awake; snapshot keys `worker_tick_count`, `worker_log_poll_count`.
- **Tests:** `tests/web/node/rtc_test.mjs` (6 checks), `tests/e2e/features_flow.mjs`, `tests/e2e/library_portability.mjs`, headless run_tests additions (rewind/latency/quick-resume config, per-game precedence, es_MX table, SaveBackup RTC, LibraryBackup model, resume files). `acceptQuickResumeIfShown()` in `tests/e2e/lib.mjs` accepts the sheet in older suites; Settings row index assumptions updated (controller_mapping 15, core_options 14, add_games 17, manage_games 18, install 23).

## Follow-up 39 - on-demand UI SubViewport redraw and per-game cheats (2026-12-31)

- **On-demand UI redraw (battery):** the UI SubViewport is request-driven.
  `Ui.redraw_sink` is set by App to `App.request_ui_redraw()`; every node
  calls `Ui.request_redraw()` (plus its own `queue_redraw()` when custom
  drawn). `App._process_ui_gating()` renders `UPDATE_ONCE` per request,
  `UPDATE_ALWAYS` only while `ScreenWipe` is visible or a screen's
  `needs_continuous_ui_redraw()` returns true (none do today), and
  `UPDATE_DISABLED` at rest. `src/ui/components/ui_input_watcher.gd` is the
  last child of the UI SubViewport and requests a repaint for every input
  event (never consumes it); App also requests on config/locale/library/
  focus/window changes and when a bridge back request is handled. Explicit
  requests cover timer/animation paths: `TouchScroll` (drag, fling, 1 s cue
  fade, then `set_process(false)` and one inactive-cue repaint),
  `CardButton` (selection plays a 0.8 s rainbow sweep then settles on static
  `MimiPalette.ACCENT`, process off), Home (clock change, grid scroll
  inertia, install CTA change), Settings (`request_ui_redraw()` is now
  `Ui.request_redraw()`, help/status expiry, backup/library/import polls),
  ControllerSettings capture timeout, SaveGallery pending save and
  RewindCarousel timeline polls, Player launch/onboarding/core message.
  Debug state adds `ui_update_mode`, `ui_continuous`,
  `ui_continuous_frames`, `ui_once_count`, `ui_redraw_requests`. No change to
  the window-resolution GameSurface/post-process path.
- **Cheat C API / worker:** `native/web/web_host.cpp` exports
  `mimi_core_cheat_reset()` (libretro `retro_cheat_reset`) and
  `mimi_core_cheat_set(index, enabled, code)` (`retro_cheat_set`); both are
  on the exported function list in `scripts/build_cores.sh` and all four
  modules were rebuilt with emsdk 3.1.46. Worker `start` accepts `cheats`
  (enabled code strings, <=128) and a new `cheats_apply {codes}` message runs
  reset + set for each non-empty code in order (works with cores that ignore
  the per-index enabled flag); cheats are re-applied after `reset`,
  `unserialize` and `rewind_load`. Worker replies
  `cheats_applied {count, supported}`; `started.capabilities.cheats` is true
  when both exports exist. Bridge `startSession` forwards `cheats`,
  session snapshot/state expose `cheats_applied` and `cheats_supported`.
  `WebHost.apply_cheats(codes)` sanitizes/caps to 128 codes, buffers before
  the session is ready (sent with `start` via `SessionBridge.start_session`
  `cheat_codes`), and posts `cheats_apply` live once running;
  `supports_cheats()` is true and UI capabilities report `cheats: true`.
- **Cheat files / persistence:** `web/mimi_bridge.js` adds a hidden `.cht`
  file input (`data-mimi-cheat-input`, `accept="*/*"` for Android
  DocumentsUI, max 256 KiB UTF-8) with `pickCheatFile()`,
  `cheatImportStatus()`, `takeCheatText()`, `cheatImportDiscard()` (errors
  `cancelled`, `too_large`, `empty`, `read_failed`); parsing stays in
  GDScript. `src/ui/models/cheat_model.gd` is a pure retro-only model:
  entries `{name, code, enabled}`, `MAX_ENTRIES=128`,
  `MAX_CODE_LENGTH=8192`, `sanitize_entry/profile/map`,
  `add_entry/toggle_entry/remove_entry/merge_entries`, `enabled_codes`,
  `has_enabled`, `parse_cht` (RetroArch `cheats=N`, `cheatN_desc/code/enable`,
  unquote, `\n` unescape), `game_key_for_path` (ROM id after `rom://`).
  `Config.cheats` = `{ "<romSha256>": { "entries": [...] } }` (sanitized,
  empty profiles dropped); `Config.get_cheats/get_cheat_entries/set_cheats/
  clear_cheats`; `Library.delete_game` clears the game's profile.
- **Cheats UI:** `src/ui/components/cheats_panel.gd` (open/close/
  request_back/handle_input/profile_changed/closed) is opened from the pause
  menu row id `cheats` ("Trucos", placed after `core_settings`, so the pause
  menu has 9 actions). Rows are `name: On/Off` toggle + Remove; actions are
  Import `.cht`, Add cheat, Close; Add opens a dialog with Name (optional)
  and Code fields backed by `VirtualKeyboard`, with validation errors
  (empty/duplicate/full). It uses `TouchScroll` (blockers: dialog, keyboard),
  responds to `Ui.changed`, keeps gamepad/keyboard focus, and commits every
  change to `Config` immediately; `profile_changed(entries)` makes Player
  call `host.apply_cheats(CheatModel.enabled_codes(entries))` live.
  Player loads enabled codes before `start_session`, includes the panel in
  modal/subpanel/back/close handling, and closes it on exit. Debug:
  `ui.cheat_entries`, `cheats_panel_open`, `cheat_toggle_buttons`,
  `cheat_remove_buttons`, `cheat_action_buttons`, `cheat_add_open`,
  `cheat_keyboard_open`, `cheat_add_buttons`, `cheat_status`,
  `cheat_dialog_status`, `cheat_name`, `cheat_code`, `cheat_title_text`,
  `cheat_toggle_labels`, `cheat_import_text`, `cheat_add_text`,
  `cheat_name_text`, `cheat_code_text`; App `panel` = `cheats`. 25 new
  `player.cheats`/`cheat.*` keys in `src/i18n/strings.csv` (en + es_MX).
- **Tests:** headless `_test_cheats` (CheatModel + Config) in
  `tests/run_tests.gd`; Node `tests/web/node/cheat_test.mjs` (18 checks:
  exports present, cheat calls don't crash, frames continue on Gambatte and
  mGBA); E2E `tests/e2e/ui_redraw.mjs`, `tests/e2e/cheats_flow.mjs`; phone
  `tests/e2e/phone_battery.mjs` extended with idle/playing/paused UI redraw
  and CPU checks and new `tests/e2e/phone_cheats.mjs` (touch add/toggle/
  remove, real DocumentsUI `.cht` import, Android back layers, persistence).
  `scripts/test_all.ps1` runs `cheat_test.mjs`, `ui_redraw.mjs` and
  `cheats_flow.mjs`. Existing pause-menu tests updated for 9 buttons.
