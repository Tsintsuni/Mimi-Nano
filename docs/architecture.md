# Mimi Nano - Architecture

This document describes how the shipped implementation works. `AGENTS.md`
holds the rules/contracts, `PLAN.md` the build history, `docs/build.md` the
toolchain commands.

## High-level diagram

```
Android Chrome / Desktop Chromium (HTTP localhost or HTTPS)
└─ Godot 4.8 Web export (single-threaded, GL Compatibility / WebGL2, no GDExtension)
   ├─ GDScript UI: App, Home, Settings, ControllerSettings, CoreSettings, Player,
   │               PauseMenu, SaveGallery, RewindCarousel, CoreOptionsPanel,
   │               ShaderPanel, TouchGamepad, autoloads (Config, Locale, Controls,
   │               Sfx, InputMode, Library, CoreOptions)
   ├─ SessionBridge ── WebHost (src/web/web_host.gd) ── WebBridge (src/web/web_bridge.gd)
   │                                                        └─ window.MimiBridge (web/mimi_bridge.js)
   └─ window.MimiBridge (main thread, classic script loaded in <head>)
        ├─ IndexedDB "mimi-nano": stores "roms" (keyPath id, full ROM ArrayBuffer) and "meta"
        ├─ import pipeline (hidden <input type=file>, ZIP reader, DecompressionStream)
        ├─ latest RGBA frame slot, bounded Int16 audio queue, state/thumb/SRAM buffers
        ├─ browser services: audio unlock, wake lock, back-guard history sentinel,
        │  visibility seq, vibrate, safe-area probe, install prompt, debug/test hooks
        └─ Worker lifecycle (one Worker per game session)
             └─ web/mimi_worker.js (classic worker)
                  ├─ importScripts("cores/<id>.js") -> createMimiCore() factory
                  ├─ Emscripten module = native/web/web_host.cpp + ONE statically linked core
                  ├─ performance.now() pacing loop, input, options, save states, SRAM snapshots
                  └─ rewind ring (raw serialized states + downscaled RGBA thumbnails)
```

Core modules (built by `scripts/build_cores.sh`, gitignored in `build/cores/`):

| Core | Module files | Emscripten libretro source | Native payload |
| --- | --- | --- | --- |
| Nestopia | `cores/nestopia.js` + `.wasm` | `libretro/nestopia` (`libretro/Makefile`) | `nestopia_libretro_emscripten.bc` |
| Snes9x | `cores/snes9x.js` + `.wasm` | `libretro/snes9x` (`libretro/Makefile`) | `snes9x_libretro_emscripten.bc` |
| mGBA | `cores/mgba.js` + `.wasm` | `libretro/mgba` (CMake, `BUILD_LIBRETRO=ON`, `LIBRETRO_STATIC=ON`) | `mgba_libretro.bc` |
| Gambatte | `cores/gambatte.js` + `.wasm` | `libretro/gambatte-libretro` (`Makefile.libretro`) | `gambatte_libretro_emscripten.bc` |

Each module exports the same C API (`mimi_core_*`, see `native/web/web_host.h`)
and the same Emscripten factory `createMimiCore`.

## C++ host shim (`native/web/web_host.cpp`)

- Single-threaded global state; no pthreads, no Godot types.
- Startup order: `retro_set_environment` -> `retro_init` -> callback setters
  (video/audio/input) -> `retro_get_system_info` -> `retro_load_game` ->
  `retro_set_controller_port_device(0..7, RETRO_DEVICE_JOYPAD)` ->
  `retro_get_system_av_info`.
- ROM bytes are written to MEMFS `/user/game.<ext>`; the game info passes
  `path` always and `data`/`size` too unless `need_fullpath`.
- Environment dispatcher switches on the **raw** command value (libretro's
  `GET_INPUT_BITMASKS`, `GET_TARGET_REFRESH_RATE`, ... constants already
  include `RETRO_ENVIRONMENT_EXPERIMENTAL`). Every unknown command logs once
  `UNSUPPORTED env=<n> core=<name>` and returns `false`. `SET_HW_RENDER` returns
  false and records an error. Options: v0 variables (`SET_VARIABLES` /
  `SET_VARIABLE`), v1 (`SET_CORE_OPTIONS` / `_INTL`), v2 (`SET_CORE_OPTIONS_V2`
  / `_INTL`), `GET_VARIABLE`, `GET_VARIABLE_UPDATE`, `GET_CORE_OPTIONS_VERSION`
  = 2. Definitions are exported as JSON in the same shape as Mimi's native host.
- Video: preallocated RGBA8888 buffer, accepts 0RGB1555 / XRGB8888 / RGB565 /
  XRGB2101010, converts to opaque (alpha 255) RGBA, honors pitch, guards the
  buffer (grows up to 2048x2048 only outside callbacks; larger frames are
  skipped once with a log line). Duplicate frames (`data == nullptr`) only
  bump `framesPresented`.
- Audio: linear interleaved Int16 stereo buffer sized from `sample_rate`
  (2 seconds, capped), appended by `audio_sample_batch` / `audio_sample`,
  cleared by `mimi_core_audio_clear()` after JS copies it.
- Save states / SRAM: thin wrappers around `retro_serialize_size`,
  `retro_serialize`, `retro_unserialize`, `retro_get_memory_size/data`.

Unsupported env commands seen in smoke tests (all optional for these cores):
Gambatte: `GET_VFS_INTERFACE`(65581), `SET_FASTFORWARDING_OVERRIDE`(64),
`GET_RUMBLE_INTERFACE`(23), `SET_MEMORY_MAPS`(65572),
`SET_SUPPORT_ACHIEVEMENTS`(65578). mGBA: 65581, `SET_AUDIO_BUFFER_STATUS_CALLBACK`
(62), `SET_MINIMUM_AUDIO_LATENCY`(63), 65572, 65578, 23. Nestopia: 65581,
`SET_CORE_OPTIONS_DISPLAY`(55), 65572. Snes9x: `SET_SUBSYSTEM_INFO`(34), 55,
65578.

### Core build notes / patches (`native/web/patches/`)

- `nestopia/0001-emscripten-platform.patch`: adds the `platform=emscripten`
  block (`TARGET := nestopia_libretro_emscripten.bc`, `STATIC_LINKING = 1`).
- `snes9x/0001-emscripten-libretro-common.patch`: includes libretro-common
  helpers in static Emscripten archives (other static frontends provide them).
- `gambatte/0001-emscripten-libretro-common.patch`: same for Gambatte's
  `Makefile.common` static-linking guard.
- mGBA builds via `emcmake cmake`; `mgba/0001-emscripten-no-pthreads.patch`
  disables `USE_PTHREADS` on Emscripten (no SharedArrayBuffer). Both GBA and
  GB cores are compiled because the libretro port references GB symbols.
- Link flags: `-sMODULARIZE=1 -sEXPORT_NAME=createMimiCore
  -sENVIRONMENT=web,worker,node -sALLOW_MEMORY_GROWTH=1 -sFORCE_FILESYSTEM=1
  -sINVOKE_RUN=0 --no-entry -sSTACK_SIZE=1048576
  -sINITIAL_MEMORY=33554432` + exported `_mimi_core_*`/`_malloc`/`_free` +
  runtime methods `ccall,cwrap,UTF8ToString,stringToUTF8,lengthBytesUTF8,FS`.
  `build/cores/package.json` (`{"type":"commonjs"}`) lets Node `require()` the
  classic-script modules despite the repo's `"type":"module"`.

## JS bridge API (`window.MimiBridge`, `web/mimi_bridge.js`)

All methods are synchronous except where stated; complex values are JSON
strings; binary buffers are returned as `ArrayBuffer`/typed arrays and must be
converted in GDScript with `JavaScriptBridge.is_js_buffer()` +
`js_buffer_to_packed_byte_array()`.

Library / storage:
- `ping() -> "pong"`
- `getQueryFlag(name) -> bool` (`mimi_test`, `mimi_debug`)
- `listRoms() -> JSON` array of metadata (`id, name, title, original_name,
  ext, system, size, addedAt, added_at, core, core_id, path="rom://<id>"`),
  never includes `data`. Cache refreshed asynchronously; `getLibraryRev()`
  increments on change, `isLibraryReady()` flips once loaded.
- `pickRomFiles() -> JSON {ok}`: creates/clicks a hidden
  `<input type=file multiple accept="*/*">` (accept is `*/*` because Android's
  DocumentsUI filters by MIME type and unknown ROM extensions disappear from
  the picker with an extension list; the importer validates extensions and
  reports `unsupported_format`/`skippedUnsupported` instead); import then runs
  asynchronously. Must be called from a user gesture.
- `getImportStatus() -> JSON {busy,total,done,added,skippedDuplicates,
  skippedUnsupported,errors:[{name,code,detail}],lastAddedId}`. Error codes:
  `too_large`, `unsupported_format`, `encrypted_zip`, `corrupt_zip`,
  `zip64_unsupported`, `no_rom_in_zip`, `unsupported_zip_method`, `read_failed`.
- `deleteRom(id)`, `getRomMeta(id)`, `getTotalRomBytes()`,
  `refreshLibrary()`, `getStorageEstimate() -> JSON {usage,quota,persisted,
  supported}`, `requestPersist()`.

Import pipeline details: plain file cap 64 MiB, archive cap 128 MiB, single
supported ROM entry per ZIP (stored method 0 or deflate via
`DecompressionStream("deflate-raw")` with a 64 MiB output cap), reject
encrypted/ZIP64/corrupt archives, skip `__MACOSX/`, directories and dotfiles,
SHA-256 dedupe against existing records, `navigator.storage.persist()` after
first import. Title = filename without extension, `_` -> space, trimmed.

Session:
- `startSession(json) -> JSON {ok, error?}`; json = `{core (module id),
  romId, romName, romExt, locale, options: {key:value}, sramB64, rewind:
  {enabled, budgetBytes, intervalFrames}}`. Reads ROM bytes from IndexedDB,
  creates `new Worker("mimi_worker.js")`, posts `start` with transferred
  buffers. Returns before the worker is ready; poll state.
- `stopSession()`: posts `stop` and immediately terminates the worker, clears
  queues/maps.
- `getSessionState() -> JSON {hasSession, startupState, startupError, running,
  paused, fastForward, workerFrames, framesTaken, audioPushedFrames,
  audioDroppedFrames, audioQueuedFrames, sampleRate, fps, geometry:{base_width,
  base_height, max_width, max_height, aspect_ratio}, capabilities:{saveStates,
  rewind, cheats, diskControl}, coreInfo:{name, version}, pendingOps,
  lastError, rewindEntries:[{frame, bytes, raw_bytes, compressed,
  has_thumbnail, thumbnail_width, thumbnail_height, thumbnail_bytes}],
  rewindTotalBytes, optionDefinitions:[...], optionsChangedCount,
  frameAvailable, sramPending}`
- `getFrameMeta() -> JSON {available,width,height,serial}` and
  `takeFrameBuffer() -> ArrayBuffer` (clears the slot; call meta then buffer in
  one GDScript call). Latest frame wins.
- `takeAudio(maxFrames) -> ArrayBuffer` (Int16 interleaved stereo) or null.
- `sessionCommand(json)` posts a worker command (adds local bookkeeping for
  `set_paused`, `set_fast_forward`, `set_option`, `clear_input`).
- `inputButton(port, button, pressed)`, `inputAxis(port, stick, axis, value)`
  (also updates `inputMask` for diagnostics/tests).
- `stateResultInfo(id) -> JSON {ready,ok,bytes,error}`, `takeStateBuffer(id) ->
  ArrayBuffer|null` (deletes the entry), `dropStateResult(id)`.
- `thumbInfo(frame) -> JSON {cached,found,width,height}`,
  `takeThumbBuffer(frame) -> ArrayBuffer|null`, `thumbRequest(frame)`.
- `pollSessionEvents() -> JSON {messages:[],logs:[],errors:[]}` (drained).
- `sramPendingInfo() -> JSON {available,bytes}`, `takeSramBuffer()`.
- `rtcPendingInfo() -> JSON {available,bytes}`, `takeRtcBuffer()` (RTC region,
  follow-up 38).
- `setAudioLatencyMode(mode)` (`sync|balanced|low_latency`) and snapshot
  `audio_latency_mode` (follow-up 38).
- Library portability: `libraryExportFinish(filename)`,
  `libraryExportStatus()`, `pickLibraryFile()`, `libraryImportStatus()`,
  `libraryImportCommit()`, `libraryImportDiscard()` (follow-up 38).

Browser services:
- `getVisibilitySeq()`, `isHidden()`, `setWakeLock(on)`, `setBackGuard(on)`,
  `takeBackRequest()`, `vibrate(ms) -> 0|1`, `getSafeArea() -> JSON {left,top,
  right,bottom}` (CSS px), `canInstall() -> 0|1`, `promptInstall()`,
  `isStandalone()`, `wasInstalled()`, `isAudioUnlocked()`.

Debug/test hooks (only `window.__mimiTest` with `?mimi_test=1`):
- `snapshot()`: merges GDScript debug state (`setDebugState` from App:
  screen, locale, library_count, active_game, core, panel, state_slots,
  sram_size_on_disk, touch_controls, wake_lock_on, back_guard_on, settings /
  home / player `ui` extras, ...), JS metrics (`hidden, visibility, dpr,
  viewport, standalone, jsErrors, safeArea, href, online`), and
  `__mimiSessionSnapshot()` (`has_session, startup_state, startup_error,
  running, paused, fast_forward, worker_frames, frames_taken,
  audio_pushed_frames, audio_dropped_frames, audio_queued_frames, sample_rate,
  core_fps, video_w, video_h, active_core, frame_available, pending_ops,
  last_error, rewind_entries, rewind_total_bytes, options_changed,
  option_definitions, worker_errors, input_mask, input_events`).
- `seedRom(base64, name, ext?) -> Promise<JSON>` stores a ROM directly in
  IndexedDB (test convenience).
- `writeSramBase64(b64)`, `readSramBase64(id)`, `takeSramRead(id) ->
  JSON {ready, dataB64}`: core SRAM test hooks.
- `window.MimiBridge.setDebugState(json)`: GDScript publishes the debug state.
- `mimi_debug=1`: App draws a small developer overlay with the same values.

## Worker protocol (`web/mimi_worker.js`)

Classic worker; one core module loaded per worker; messages handled in
`handleMessage` (messages arriving before `started` are queued):

Main -> Worker: `start {core, jsUrl, wasmDir, romName, romExt, locale,
romData(transfer), options, sramData?(transfer), rewind:{enabled,budgetBytes,
intervalFrames}}`, `input_button {port,button,pressed}`, `input_axis
{port,stick,axis,value}`, `clear_input`, `set_option {key,value}`,
`options_changed`, `set_paused {paused}`, `set_fast_forward {enabled}`,
`reset`, `serialize {id}`, `unserialize {id,dataB64}`, `rewind_config
{enabled,budgetBytes,intervalFrames}`, `rewind_load {id,index}`, `rewind_clear`,
`rewind_thumbnail {frame}`, `flush_sram`, `write_sram
{id,dataB64}` (test), `read_sram {id}` (test), `stop`.

Worker -> Main: `started {sampleRate,fps,width,height,maxWidth,maxHeight,
aspectRatio,systemName,systemVersion,options,capabilities:{saveStates,rewind,
cheats,diskControl},frameSerial,rewindEnabled}`, `start_error {message}`,
`frame {width,height,serial,data(transfer)}`, `audio {frames,data(transfer)}`,
`state_data {id,data(transfer)}`, `state_error {id,error}`, `state_loaded
{id,ok,error}`, `rewind_entries {entries,totalBytes}`, `rewind_thumbnail
{frame,found,width,height,data?}`, `sram {data(transfer)}`, `sram_value
{id,dataB64}`, `sram_written {id,bytes}`, `message {text}`, `log {text}`,
`error {message}`.

Pacing: a single timer per next frame deadline (`scheduleTick(delayMs)` /
`nextTickDelay()`, follow-up 38; previously a `setTimeout(tick, 1)` poll);
deadline schedule `performance.now()`. While paused no frame timer and no
log-poll interval are scheduled (the worker sleeps until a message wakes it).
Normal: at most 2 frames per tick, `frameInterval = 1000/fps`. Fast-forward:
at most 4 frames per tick with `frameInterval/4` steps (4x speed). If more
than 250 ms behind, the deadline resets to now (drops missed frames, no
catch-up burst). After running, the newest non-duplicate frame (by serial) is
copied out of WASM and posted once; audio is copied and posted at the end of
each tick with frames > 0. `stats {ticks, logPolls}` is posted once per
second while awake (snapshot `worker_tick_count`, `worker_log_poll_count`).

Queue caps: main thread keeps only the latest unconsumed video frame; audio
queue holds at most `1.5 * sampleRate` stereo frames, dropping oldest chunks
and counting `audioDroppedFrames`; rewind budget counts state bytes +
thumbnail bytes; shim log/message queues are capped.

Rewind (worker, v1 raw): captures every `intervalFrames` (default 30) and on
the rising edge of pause; skips frames with `serialize_size() == 0`; state =
`mimi_core_serialize` bytes; thumbnail = nearest-downscaled opaque RGBA frame
(max 120x68); evicts oldest while `total > budgetBytes` (keeps at least one).
`rewind_load(index)` unserializes, drops newer entries, sets `emuFrames =
entry.frame` and `lastCapturedFrame = entry.frame`, snapshots SRAM, posts
entries, replies `state_loaded`. Restore/clear drops nothing else because
thumbnails are requested lazily and cached on the main thread.

SRAM: worker reads SRAM (RETRO_MEMORY_SAVE_RAM) at start as the baseline,
then compares every 30 emulated frames, on pause edge, on `flush_sram`, on
stop and after `unserialize`/`rewind_load`; changed bytes are posted as `sram`.
Main thread writes `user://saves/<romId>.srm` atomically and syncs IDBFS.
At start, `sramData` (from `user://saves/<romId>.srm`) is written back into
the core before the first frame.

Errors: `start_error` terminates the worker (`worker.terminate()`) and marks
startup state 2; runtime exceptions post `error` and shut down; the bridge
keeps `errors` for `pollSessionEvents`.

## GDScript side

- `WebHost` (`src/web/web_host.gd`) mirrors the subset of Mimi's
  `LibretroHost` used by the ported UI: lifecycle, config (`set_preferred_hw
  render` no-op/adds, `set_target_refresh_rate`, `set_ui_language`,
  rewind setters), `start_session(core_path, rom_path, content_key="")` mapping
  `*_libretro` -> module id, `poll_video()` (reuses one `ImageTexture` per
  frame size, returns null when no new frame), `pull_audio(max_frames)` (Int16
  LE -> `Vector2`), input, core options (`set_core_option` buffers before
  start, `notify_options_changed`, readings), save/load state (placeholder
  file on save, async write, load queued behind pending save, `pending_ops`),
  rewind (entries cache, lazy thumbnail cache, `load_rewind`, `clear_rewind`),
  `drain_messages/log`, `get_flash_metric()` / `reset_flash_metric()` (32x18
  worker metric attached to each presented frame; reset sends `flash_reset`
  and clears the host cache), stubs (cheats/disk/pointers). Off-web every method returns safe empty/unavailable
  values (`start_session` -> `ERR_UNAVAILABLE`, startup state 2
  `web_bridge_unavailable`). `CoreCatalog` owns the core table;
  `module_id_for_core` currently maps base names `*_libretro`/ids to module
  ids.
- `SessionBridge` (`src/ui/player/session_bridge.gd`): polls startup, video,
  audio; throttled geometry/capability/message polls; caches option
  definitions to `user://cache/core_options/<core base>.json` once per core
  when a session becomes ready (no WorkerThreadPool on web); audio generator
  is created lazily with `AudioStreamPlayer.playback_type =
  AudioStreamPlayer.PLAYBACK_TYPE_STREAM`.
- `CoreOptions` autoload: overrides in `Config.core_options`; version 1 cache
  schema `{version:1, core:"<base>", definitions:[...]}` via `Storage`;
  `start_probe/poll_probe` report unsupported on web.
- `Library` autoload: refreshes metadata from `MimiBridge.listRoms()` (polled
  revision every 0.25 s), classifies via `RomFormat`, builds per-system
  sorted lists, resolves logical cores (catalog base names), keeps
  recent/favorites in `Config` (`rom://<id>` paths), polls import status and
  exposes `start_import()` (user gesture) / `delete_game(id)` (removes roms
  record, `user://saves/<id>.srm/.rtc`, `user://states/<key>.*`, recent and
  favorites). `set_games_for_test()` injects synthetic entries for headless
  tests.
- `Player` (`src/ui/player/player.gd`): compact port of Mimi's player: launch
  overlay, start-error `MimiModal` with localized keys (`web.error_*`) + raw
  diagnostic, video to App's `GameSurface` through `video_sink`, keyboard and
  physical pad mapping (cached tables), Start+Select (or Guide/L3+R3) escape
  combo, STREAM generator audio, onboarding hint, recent record two
  presented frames after startup-ready, pause menu, gallery, rewind carousel,
  live core options, shader panel, confirm modal, touch gamepad with per-system
  layout, `request_back()` for Android back, `on_app_hidden()` auto-pause,
  `get_audio_stats()` / `get_debug_summary()` for tests.
- `Ui` autoload (`src/autoload/ui.gd`): responsive window model. Reads the
  JS metrics (`MimiBridge.getJsMetrics()`: viewport CSS px, dpr, safe-area
  insets, `screen_size`, orientation) and exposes `size`, `insets`, `density`,
  `physical`, `safe_rect()`, `content_rect()`, `is_portrait`, `is_landscape`,
  `is_short` (< 360 high), `is_narrow` (< 560 wide), emitting `changed` on
  resize/orientation changes. All screens lay out in these CSS-px logical
  units; `App` renders the UI SubViewport at physical resolution with
  `size_2d_override` = CSS px (`size_2d_override_stretch` true) over the
  window-resolution `GameSurface`.
- `App`: responsive UI SubViewport + theme, `GameSurface` + `GamePostProcess`,
  home backdrop holder (no box-art layer - title cards only), screen routing
  (home/settings/controller_settings/core_settings/player), capture harness
  (`MIMI_CAPTURE_*`), debug state publisher (`setDebugState` every 0.25 s when
  changed), `?mimi_debug=1` overlay, IDBFS boot probe (`user://probe_boot.json`
  counter when `mimi_test=1`), visibility polling (auto-pause + wake lock),
  back-request polling -> current screen
  `request_back()`/`_pop_screen()`, `JavaScriptBridge.pwa_update_available`
  flag, wake lock state.
- `TouchLayout` pure model + `TouchGamepad` component: orientation-aware
  layouts (landscape overlay around the video / portrait deck below the
  aspect-fit video band via `PlayerLayout`), safe-area insets in CSS px,
  scale 80..130, opacity 30..100, multi-touch by finger index, sliding,
  haptics on new press (`Config.touch_haptics` via `MimiBridge.vibrate(8)`),
  pause emits `pause_requested` after state is consistent; `PauseMenu`
  ignores activations for 220 ms after opening so the MENU touch release
  cannot hit Resume.
- `InputMode`: ignores Godot's emulated mouse events from touch
  (`device == -1`) so `touch_active` stays true and the auto touch gamepad
  stays visible.
- Settings screen: gesture-scrolled list of ChoiceRow/Button rows (language,
  aspect mode, UI sound, UI effects, touch controls/opacity/scale/haptics,
  flash guard, core options, controller mapping, shaders, add games, manage
  games, export saves, import saves, install app, update app, about/licenses,
  BACK). Overlays: manage games (list + delete confirm + storage usage),
  about/licenses text, ConfirmModal, ShaderPanel. Save backups use the pure
  `src/ui/models/save_backup.gd` manifest/plan model plus
  `src/core/save_backup_service.gd`: `Export saves` stages base64 files through
  `MimiBridge.backupExport*` and downloads a stored ZIP (`mimi-backup.json`,
  `saves/<romId>.srm`, `states/<romId>/slotN.state|.png`); `Import saves` uses
  a hidden file input, validates manifest/path/CRC/caps in JS, previews
  matched/unmatched and new/replaced counts in ConfirmModal, then writes via
  `Storage`/`StateStore` under local game keys and syncs IDBFS. ROMs,
  config and cores are never included. Focus/scroll state returned via `get_settings_state()` and
  restored through `restore_state` when returning from sub-screens.
  `TouchScroll` (raw ScreenTouch/ScreenDrag with fling inertia, clamped
  drag-anywhere scrolling, tap-vs-drag slop, horizontal value swipe, slim
  scroll cue, emulated-mouse suppression and focus restore) wraps every
  Settings-family list and overlay list; `OptionPickerSheet` opens for
  ChoiceRow/OptionRow with 3+ options (2-option rows toggle directly) and
  blocks underlying scrollers through root meta `mimi_option_picker_open`;
  `EdgeSwipeBack` handles list-less modals. Left-edge swipe right invokes
  `request_back()`/close callbacks.
- `CoreSettings`: lists the four catalog cores with cached definition counts;
  opens `CoreOptionsPanel.open_static`; empty cache shows the localized
  "launch a game with X once" hint.
- Touch geometry (CSS px logical, portrait deck): shoulders/pause top row,
  D-pad 3x3 grid of 64 px cells with a dead center, A/B cluster 74 px face
  buttons (>= 64 px), Select/Start 128x56 bottom row. Landscape overlay:
  D-pad 64 px cells left, A/B 74 px right, MENU 96x48 top center, Select/Start
  62-92x52 / 56-84x52, shoulders 116x52 corners; compact browser landscape (height
  < 360) keeps every target >= 44 px. Also see the responsive `Ui` section
  above.

## Storage

Godot `user://` (IDBFS/IndexedDB; `Storage` operates on `user://` paths
directly and `Config.flush_web_fs()`/`JavaScriptBridge.force_fs_sync()` is
called after writes):
- `user://config.json` (+ `.bak`): Config autoload. Keys: `locale`,
  `touch_controls` (auto|on|off), `touch_opacity` 30..100 (65), `touch_scale`
  80..130 (100), `touch_haptics` (true), `ui_sound` (off|low|medium|high),
  `ui_effects`, `body_text_size` 11..13 (12), `display_mode` (always
  `responsive`; legacy `pixel|fill|stretch` sanitize to it),
  `aspect_mode` (core|raw|4:3|16:9), `pause_hint_seen`, `controller_bindings`,
  `core_options`, `recent_games`, `favorite_games`, `shader_default`,
  `shader_profiles`, `flash_guard`. Unknown keys preserved; invalid values fall
  back; write failures roll back in-memory changes.
- `user://saves/<romId>.srm`: core SRAM (written atomically when changed;
  exported/imported by save backups).
- `user://states/<key>.stateN/.png/.meta.json`: save slots (StateStore key =
  sanitized game title + 8-hex digest of `system|rom_path`; imported slots map
  to the local installed game key and merge metadata so untouched slots keep
  their timestamps).
- `user://cache/core_options/<core base>.json`: option definitions (schema v1).
- `user://probe_boot.json`: test-only boot counter.
- `user://shader` profiles live inside config (`shader_default`,
  `shader_profiles`).

JS IndexedDB `mimi-nano` version 1: `roms` (keyPath `id`, record `{id (sha256
hex), name, title, ext, system, size, addedAt, data: ArrayBuffer}`) and `meta`
(keyPath `key`; probe/test values).

## Audio

- `AudioStreamGenerator` on web triggered
  `AudioStreamPlayer ... trying to play a sample from a stream that cannot be
  sampled` and was silent unless the player is forced to stream mode.
  `SessionBridge._ensure_audio()` now sets
  `_audio_player.playback_type = AudioStreamPlayer.PLAYBACK_TYPE_STREAM` (1)
  before `play()`; project.godot also sets
  `audio/general/default_playback_type.web=1`. Generator `buffer_length` is
  0.25 s on web (0.1 s otherwise).
- **Phone finding: Godot's non-threaded web audio bridge starves on phones.**
  Without SharedArrayBuffer/COOP/COEP the generated `index.audio.worklet.js`
  runs in `start_nothreads` mode: the worklet posts a `read` message for each
  128-frame chunk and the main thread answers with a `chunk`. On the moto g34
  a ~17 ms main-loop frame only let ~54% of chunks round-trip, so the
  `AudioStreamGenerator` drained at ~17.5-18 k frames/s instead of 32.8 k —
  the bridge audio queue overflowed (~400 k frames dropped in 30 s) and the
  output skipped chunks. This is independent of the core's sample rate
  (observed at 32 040, 32 768 and 48 000 Hz).
- **Fix: direct Web Audio scheduling in the bridge (`audioMode:
  "web_audio"`).** When `window.AudioContext` exists, the bridge converts each
  worker `audio` PCM chunk (Int16 stereo) into an `AudioBuffer` at the core's
  sample rate and schedules it on an `AudioBufferSourceNode` connected to
  `ctx.destination`:
  - `audioOut.nextTime` is anchored 140 ms ahead of `ctx.currentTime` on
    start/resume (`AUDIO_LEAD_SEC`), re-anchored to +40 ms when it falls
    behind (`AUDIO_MIN_LEAD_SEC`), and chunks are dropped only if the
    scheduled horizon exceeds 600 ms (`AUDIO_MAX_AHEAD_SEC`, counted in
    `audioDroppedFrames`). The browser's audio thread plays the scheduled
    buffers, so 17-25 ms main-thread frames no longer cause underruns.
  - The browser resamples 32 768/32 040/48 000 Hz buffers to the device mix
    rate (48 kHz on the phone) natively.
  - `set_paused(true)` flushes scheduled sources and resets the timeline
    (`MimiBridge.audioPause` via the `set_paused` session command);
    `startSession`/`stopSession` also stop scheduled sources. Fast-forward
    skips audio entirely (the worker clears the core audio buffer and does
    not post `audio` messages while `fastForward`), so FF never builds a
    backlog. On resume the next chunk re-anchors 140 ms ahead.
  - `audioPushedFrames` counts chunks handed to Web Audio,
    `audioPlayedFrames` counts scheduled frames (reported through
    `WebHost.uses_web_audio()` / `get_audio_played_frames()` and mirrored
    into `SessionBridge.audio_pulled_frames`); `takeAudio()` returns null in
    this mode. When `AudioContext` is unavailable the bridge falls back to
    the bounded `audioChunks` queue + Godot generator (`audioMode:
    "godot"`).
- Verified on the moto g34: Gambatte 32 768 Hz core now plays
  32.2-33.5 k frames/s, `audio_dropped` stays 0 over 30 s, scheduled ahead
  220-285 ms, presented 56-61 fps. Desktop E2E (`slice_gb`, `core_matrix`,
  `library_flow`) still passes with the same session-state counters.

## Shaders / Flash Guard

- `ShaderLibrary.default_profile()` uses scaler `none` ("No shaders");
  `layers_for` adds the fixed Flash Guard layer unless the effective mode is
  `off`. `GamePostProcess` keeps the guard bypassed (no viewport/shader built)
  while exposure is 1.0 and reuses the built pass when exposure drops.
- `web/flash_metric.js` ports Mimi's native `FlashMetric` to the worker: a
  32x18 grid sampled at 2x2 points per cell, squared sRGB linear luma,
  saturated-red energy and per-cell rise thresholds of 0.08. The metric
  (`{frame, mean_luma, bright_area, red_area}`) rides with each `frame`
  message and the bridge's delayed frame queue, so the presented frame and
  metric stay aligned. `Player` feeds `WebHost.get_flash_metric()` into
  `FlashGuard.on_metric()` and applies the gain through
  `App.set_game_flash_exposure()` -> `GamePostProcess.set_exposure()`. Guard
  reset (`reset_flash_metric` + exposure 1.0) happens on state load, rewind
  restore, reset, guard-mode change and exit; scaler/effect changes keep the
  current envelope so paused/static frames do not brighten for one frame.
  Settings exposes `Flash protection` (Off/Standard/Strong, default Standard)
  and ShaderPanel keeps the per-game inherit/override row in Shaders.
- Verified by `tests/web/node/flash_metric.mjs` (13 checks, reference math,
  offset, reset), headless `run_tests.gd` FlashGuard envelope checks, rendered
  `tests/e2e/flash_guard.mjs` (23 checks: Settings cycles, worker luminance on
  real frames, Strong dims exposure on a real palette flash and App post-process
  receives it, Off stays 1.0/bypassed), and `tests/e2e/media_settings.mjs`
  (paused frame changes for bilinear/sharp/scale2x and returns byte-identical
  on No shaders).

## PWA / offline

- Export preset `Web` (Godot 4.8): `variant/thread_support=false`,
  `variant/extensions_support=false`, PWA enabled with `web/icons/icon_144`,
  `_180`, `_512`; `ensure_cross_origin_isolation_headers=false`;
  `html/head_include` inline snippet loads `mimi.css` and `mimi_bridge.js`
  (Godot's option is raw text; `web/head_include.html` documents the same
  snippet). `icon.svg` at the project root is the orange pixel-art source;
  `scripts/make_icons.py` rasterizes `icon.png` (256) and
  `web/icons/icon_{144,180,192,512}.png` + `icon_maskable_512.png` from it.
  `web/.gdignore` was removed so Godot imports the updated icons.
- `scripts/post_export.mjs` copies runtime files, icons, offline page and
  `build/cores/*` into `build/web`, patches `index.html` (viewport with
  `viewport-fit=cover`, dark color-scheme, apple-mobile-web-app meta,
  `<meta name="google" content="notranslate">` to suppress Chrome's
  translate prompt in tabs and the installed PWA), patches the manifest
  (`id:"./"`, `start_url:"./index.html"`, `scope:"./"`, name/short_name
  `Mimi Nano`, `display:"standalone"`, `orientation:"any"`, orange
  `theme_color:"#000000"` (pure black system bars), dark `background_color:"#12141c"`, curated icon
  list pointing only at `icons/icon_{144,192,512}.png` and
  `icons/icon_maskable_512.png`), rewrites the generated
  service worker `CACHED_FILES` to precache the whole app: HTML/JS/wasm/pck,
  audio worklets, runtime JS/CSS, icons, offline page, all core JS+WASM (26
  files), empties `CACHEABLE_FILES`, and patches the navigation lookup so a
  navigation to `/` or `/?query` falls back to `cache.match("index.html")`
  (Godot's stock template only matches the exact request URL, breaking
  offline reloads of `/`). Godot's `CACHE_VERSION` changes with each export,
  so a new build reinstalls the precache and replaces the old cache.
- `web/mimi_bridge.js` posts `claim` to the active service worker once
  `navigator.serviceWorker.ready` resolves so the first visit becomes
  controlled without an extra reload.
- Offline reload verified in `tests/e2e/android_polish.mjs`: precache
  complete after first load, offline reload boots Home with the library
  metadata intact.
- Install prompt: bridge captures `beforeinstallprompt`, `canInstall()`,
  `promptInstall()`; Settings INSTALL APP row shows a hint when no prompt is
  available and calls `prompt()` when captured (verified with a synthetic
  event). UPDATE APP row appears only when `JavaScriptBridge.pwa_needs_update()`
  is true and calls `pwa_update()`; `App` listens to `pwa_update_available`.
- Back gesture: bridge installs a history sentinel while App requests a guard
  (non-home screens or Home search modal); `popstate` sets the request flag
  and re-pushes the sentinel; App polls `takeBackRequest()` and routes to
  Player `request_back()` (close modal/subpanel, else pause/resume) or pops
  Settings sub-screens; at Home root the guard is off.
- Visibility: bridge increments `visibilitySeq` on `visibilitychange`; App
  polls, calls `Player.on_app_hidden()` (opens pause overlay + worker paused,
  releases wake lock), and on return keeps the game paused. **Real-phone
  finding:** Chrome suspends requestAnimationFrame while the page is hidden,
  so GDScript's poll cannot run in the background. The bridge therefore
  pauses the worker itself in the `visibilitychange` handler
  (`autoPauseHiddenSession`: posts `set_paused:true`, stops scheduled Web
  Audio, sets `s.hiddenPause`) and `App._poll_web_services` consumes
  `takeHiddenPause()` on return to open the pause overlay via
  `Player.on_app_hidden()` and release the wake lock. Wake lock is requested
  while playing unpaused and released on pause/exit/hidden.

## Test hooks and E2E notes

- `MIMI_E2E_PORT` overrides the port for each E2E script (defaults 8071-8082).
- E2E scripts run against `build/web` via `scripts/serve.mjs` with installed
  Edge (`playwright-core`, no browser download). Each creates a fresh browser
  context (isolated IndexedDB/IDBFS/SW cache).
- Touch flow uses CDP `Input.dispatchTouchEvent` on a 1600x720 mobile context
  (`hasTouch`, DPR 2): real touch taps on tabs/cards, multi-touch pitch/face
  buttons, D-pad slide, MENU pause.
- `window.__mimiTest` does not exist without `?mimi_test=1` (checked by
  `pwa_smoke`). Production APIs (`MimiBridge.getDebugState()`,
  `getJsMetrics()`, `getSessionState()`, `listRoms()`, and the global
  `window.__mimiSessionSnapshot`) work on every page; the phone installed-PWA
  test injects a snapshot shim built only from them for the WebAPK page
  (whose start URL has no `?mimi_test=1`).
- Responsive E2E on desktop: `tests/e2e/responsive_flow.mjs` drives mobile
  portrait (411x915-ish) and landscape viewports (817x327 compact and full
  landscape), checking window-filling UI, >= 48 px touch targets, Home
  portrait grid / landscape rail, player video band + touch deck vs overlay,
  rotation mid-game, pause/gallery/rewind/shader/keyboard/settings layouts
  and English/Spanish fit (79 checks). `tests/e2e/captures.mjs` regenerates
  the en/es_MX screenshots at 1280x720 and 1920x1200.
- Real-phone runs (`tests/e2e/phone_lib.mjs`, `phone_matrix.mjs`,
  `phone_shader.mjs`, `phone_responsive.mjs`, `phone_import_roms.mjs`,
  `phone_roms.mjs`, `phone_installed.mjs`) attach to the phone's Chrome with
  `chromium.connectOverCDP("http://127.0.0.1:9222")` after
  `adb forward tcp:9222 localabstract:chrome_devtools_remote`; the page is
  served over `adb reverse tcp:8060 tcp:8060` (localhost origin) or through a
  temporary HTTPS tunnel exposing only `build/web` (installed WebAPK +
  HTTPS-origin library). Because the UI fills the window, UI logical
  coordinates are CSS pixels and `uiPointPhone`/`tapRect` map directly.
  `connectPhone()` prefers the matching tab that exposes `__mimiTest`, and
  brings Chrome browser UI (not the WebAPK host) to the foreground.
  The Android picker is driven with `adb shell input` and `uiautomator dump`
  (Chrome DevTools is unresponsive while DocumentsUI is in front). Files
  copied with `adb push` must be MediaStore-scanned (`content call --uri
  content://media --method scan_file --arg <path>`) before DocumentsUI lists
  them; list rows scroll under the translucent top bar (uiautomator still
  reports them), so only rows with bounds inside y 395..1282 are tappable and
  the picker is scrolled with slow short drags (~4 rows) so no row is skipped
  by fling momentum. See `docs/android-test.md`.
- `phone_matrix.mjs` (149 checks with the responsive UI, fixtures on
  localhost) covers 30 s perf per core, touch input, pause/save/gallery/
  rewind/reset/exit, Settings, airplane-mode offline play and Android back /
  HOME auto-pause. `phone_responsive.mjs` (34 checks) covers portrait /
  landscape layout, >= 48 px touch deck, rotation mid-game, overlay sizes,
  keyboard sizes. `phone_shader.mjs` (12 checks, run with
  `MIMI_PHONE_ORIENTATION=landscape|portrait`) covers live shader stacks and
  30 s perf. `phone_import_roms.mjs` imports the 103 `D:\ROM` titles through
  DocumentsUI multi-select on the HTTPS origin; `phone_roms.mjs` boots every
  imported title through Home (frames + audio + core + touch pause/exit);
  `phone_installed.mjs` launches the installed WebAPK from the home-screen
  icon, verifies standalone/icon/library/rotation, then cuts the network
  (airplane mode) and cold-starts the installed app from the icon again to
  play offline.

## Follow-up 35 - touch Home, audio/video sync, hold transport, Pages + licenses

- **Default locale:** `Locale.FALLBACK_LOCALE = "es_MX"`; `_resolve_initial()`
  only honors `MIMI_LOCALE`, saved `Config.locale`, then defaults to `es_MX`
  (never OS English). `post_export.mjs` patches `<html lang="es-MX">` and
  `manifest.lang = "es-MX"`.
- **Home:** `HomeLayout.compute_geometry` uses a single 56 px (48 compact)
  top bar, a bottom nav bar (`nav`), message band above it and optional
  install button; `geom.grid` is portrait 3 columns / landscape 5-6 columns.
  `Home._scroll_offset/_scroll_velocity` drive a virtualized grid
  (`_render_grid`), `InputEventScreenDrag` flings it with inertia, a
  horizontal swipe changes tabs, single tap launches any tile, a >=550 ms
  hold opens the `MimiModal` bottom sheet (Jugar / Favorito / Cancelar).
  `Home.request_back()` closes the sheet/search, returns to Sistemas or drops
  focus; `has_back_action()` keeps the browser back guard on only for modals
  and non-SYSTEMS tabs. `HomeLayout` hides the old hint/footer rows and keeps
  `AddButton` in the top bar.
- **Transport:** `TouchLayout` adds `rewind`, `pause`, `fast_forward` to
  every system layout; labels use `label_key` resolved through `Locale` in
  `TouchGamepad._draw()` (font shrinks down to 8 px to fit). Portrait
  transport row sits above an optional separate L/R row. Landscape
  is non-overlapping: `PlayerLayout.landscape_regions()` returns a top strip
  (shoulders + SEL/START + centered transport dock) and left/right side
  panels (D-pad / face), and `PlayerLayout.video_rect()` fits the game only
  inside the centre rect. `TouchGamepad._mark_dirty()` asks App to repaint
  the SubViewport (`_request_ui_redraw`) whenever the layout or state changes
  so the cached idle UI texture cannot keep stale button positions over the
  picture (debug counter `touchpad_dirty_requests`). `TouchGamepad` emits
  `transport_pressed/released`; `Player` gates hold FF (4x, muted) and hold
  rewind (worker `rewind_start`/`rewind_stop`; `stepRewind()` restores
  backwards every 70 ms after a 180 ms tap guard, runs one frame per restore
  for the visible picture, clears audio; stop truncates newer entries).
  App's frame-gap background detection threshold is 900 ms (Chrome Android
  can keep rendering ~1 s into the HOME transition with a debugger attached).
- **A/V sync:** `web/mimi_bridge.js` `scheduleWebAudio` computes
  `audioAheadMs` as chunk start lead, `audioOutputLatencyMs`,
  `audioPipelineMs`, and sets `audioSyncDelayMs = max(0, min(320,
  pipeline - 20))`; worker frame messages enter `frameQueue` with
  `dueAt = now + audioSyncDelayMs` and `getFrameMeta/takeFrameBuffer` promote
  due frames. Fast-forward/rewind/pause flush the queue immediately; audio
  messages received while paused/FF/rewinding are ignored. `mimi_worker.js`
  handles `rewind_start`/`rewind_stop` and `stepRewind`, while the bridge
  tracks `rewindHeld` for snapshots. Adaptive lead: `base = clamp(max(12ms,
  36ms - outputLatency), ...) + boost` (coarse-pointer initial boost 15 ms,
  +15 ms per real underrun, max 95 ms), drift correction ±2%, backlog trim.
- **Licenses / deployment:** `LICENSE` GPL-2.0, `THIRD_PARTY_NOTICES.md`,
  `web/licenses/*.txt` + `web/licenses.html` copied and precached by
  `post_export.mjs`; `scripts/deploy_pages.ps1` requires a clean tree, runs
  `export_web.ps1`, builds `/source/mimi-nano-source-<short>.tar.gz` via
  `scripts/make_source_bundle.sh` (committed tree + pinned core trees),
  writes `version.json`/`.nojekyll`, checks 0 forbidden files, pushes main and
  force-pushes only `build/web` to orphan `gh-pages`. Live site:
  `https://tsintsuni.github.io/Mimi-Nano/`.

### Follow-up 35b - controller layout never overlaps the game screen
- Portrait: stale cached SubViewport drawing fixed by `TouchGamepad._mark_dirty()` requesting App redraw; transport and all controls sit below the video deck (123x52 transport row, 37 px gap).
- Landscape: `PlayerLayout.landscape_regions()` reserves a top strip (shoulders/SEL/START + centered Rebobinar/Menú/Avance rápido) and left/right panels (D-pad/face); `video_rect` fits only the centre rect, so controls never overlap the picture. Phone landscape 817x327 video 303.3x273 at (256.8,54), transport dock gap 153 px.
- App background frame-gap threshold 900 ms so Chrome HOME/return auto-pause works reliably; portrait Home system chips 104 px strip (48 px per chip).
- Verification: headless 304; responsive_flow 80; transport_flow 27; phone_controls 41; phone_responsive 35; phone_matrix 149/149.

## Follow-up 38 - RTC, quick resume, latency modes, per-game options, library ZIP, rewind settings, es_MX core options, sleeping worker

- **RTC:** shim `mimi_core_rtc_size/read_rtc/write_rtc` over `RETRO_MEMORY_RTC`; `info` JSON `supportsRtc/rtcSize`. Worker `rtc` messages mirror `sram` (baseline at start, compare every 30 emulated frames, pause edge, `flush_sram`, `unserialize`, `rewind_load`, stop); `start` accepts `rtcData(transfer)`. Bridge `rtcPendingInfo()/takeRtcBuffer()`, session fields `rtcPending`; test hooks `writeRtcBase64/readRtcBase64/takeRtcRead`. `WebHost` writes `user://saves/<id>.rtc`; SRAM/RTC runtime writes share `_write_saved_bytes()` with a 5 s IDBFS sync throttle (forced on `stop_session`).
- **Rewind settings:** Config `rewind_enabled`, `rewind_interval_frames` (15/30/60), `rewind_budget_mb` (16/32/64); Settings rows `rewind_enabled/rewind_interval/rewind_memory`; `SessionBridge.start_session` -> `WebHost.set_rewind_*`; worker `started` includes `rewindEnabled/rewindBudgetBytes/rewindIntervalFrames`.
- **Audio latency:** Config `audio_latency_mode` `sync|balanced|low_latency`; App -> `MimiBridge.setAudioLatencyMode`; bridge `AUDIO_LATENCY_MODES = {sync:1, balanced:0.5, low_latency:0}` scales `audioSyncDelayMs`, `chooseAudioLead` caps the base lead to `AUDIO_MIN_LEAD_SEC` in `low_latency`, `setAudioLatencyMode` flushes the frame queue, snapshots expose `audio_latency_mode`.
- **Quick resume:** `StateStore` resume files `user://states/<key>.resume.state|.json`; Player exits via bounded capture (`_start_quick_resume_capture`/`_update_quick_resume_capture`, drains `get_status()` to collect the worker state result), `on_app_hidden` refreshes it. Home ResumeSheet (`ui.resume_sheet_open/title/buttons`) with Continue / Start fresh / Cancel; signals `play_requested` (continue) and `play_fresh_requested`. Player debug `resume_loaded/resume_available/resume_capture_pending/resume_load_pending`; App debug `resume_files`.
- **Per-game options:** `Config.game_core_options`; `CoreOptions.get_effective_values(core_path, defs, game_id)` / `apply_overrides(host, core_path, game_id)`; live CoreOptionsPanel scope row (opens global; game scope includes per-game + live host values); Reset clears the active scope; `Library.delete_game` drops the game's overrides.
- **es_MX options:** `tests/fixtures/core_options_en.json`, `scripts/gen_core_options_i18n.py`, `src/core/core_options_i18n.gd` `localize()`; panels render localized copies.
- **Library ZIP:** bridge `libraryExportFinish/Status` (`MimiNano-Library-YYYYMMDD-HHMM.zip`, stored entries `mimi-library.json` + `roms/<sha256>.<ext>`), `pickLibraryFile`, `libraryImportStatus` (validates manifest, scores ROMs by size + SHA-256), `libraryImportCommit` (writes IndexedDB, refreshes library cache), `libraryImportDiscard`; GDScript `LibraryBackup` model + `LibraryBackupService`; Settings rows `export_library/import_library`, debug `library_plan/library_last_export/library_last_import`.
- **Back guard:** deferred `history.back()` (30 ms) when disabling, cancelled if re-enabled, own popstate counted via `pendingSilentBacks`.
- **Worker sleep / battery:** one timer per next frame deadline (`scheduleTick(delayMs)`, `nextTickDelay`), no timer/log interval while paused; `stats {ticks, logPolls}` posted once per second while awake -> snapshot `worker_tick_count`, `worker_log_poll_count`.
- **Tests:** `tests/web/node/rtc_test.mjs`, `tests/e2e/features_flow.mjs` (RTC, quick resume, rewind settings, latency modes, per-game options, es_MX options, RTC backup, battery counters), `tests/e2e/library_portability.mjs`; lib helper `acceptQuickResumeIfShown`.

## Follow-up 39 - on-demand UI redraw and cheats

### On-demand UI SubViewport redraw

- Contract: the UI SubViewport renders on demand. `App` renders `UPDATE_ONCE`
  when `request_ui_redraw()` marked the UI dirty, `UPDATE_ALWAYS` only while
  `ScreenWipe` is visible (or a screen returns true from
  `needs_continuous_ui_redraw()`, which none currently do), and
  `UPDATE_DISABLED` at rest. `App.request_ui_redraw()` increments
  `_ui_redraw_requests`; `_ui_once_count` counts rendered request frames,
  `_ui_continuous_frames` counts continuous frames. Game video stays on App's
  window-resolution GameSurface and is unaffected.
- Plumbing: `Ui.redraw_sink` (set by App in `_ready`) -> `Ui.request_redraw()`
  for any node. `ui_input_watcher.gd` (last child of the UI SubViewport)
  calls `Ui.request_redraw()` for every input event without consuming it.
  App also requests on `Config.changed`, `Locale.locale_changed`,
  `Library.changed`, SubViewport `gui_focus_changed`, window metrics flips,
  `_set_screen`, and bridge back requests handled in `_process`. Custom
  drawn controls (`TouchScroll`, `TouchGamepad`, `Home`) call
  `queue_redraw()` plus `Ui.request_redraw()`.
- Timed/animated paths request explicitly: `TouchScroll` wakes per gesture
  and runs `_process` only while dragging, flinging or fading the 1 s scroll
  cue (then one inactive-cue repaint and `set_process(false)`); `CardButton`
  runs a 0.8 s rainbow sweep when selected becomes true, then settles on
  `MimiPalette.ACCENT` and stops processing; Home ticks the clock only on a
  minute change and repaints on inertia/install-CTA changes; Settings'
  `request_ui_redraw()` forwards to `Ui.request_redraw()` and `_refresh_help`
  / status expiry / backup+library poll completions request; ControllerSettings
  capture timeout, SaveGallery pending-save completion and RewindCarousel
  timeline changes request; Player launch/onboarding/core-message changes
  request.
- Debug keys (top level): `ui_update_mode` (SubViewport enum: 0 disabled, 1
  once, 4 always), `ui_continuous`, `ui_continuous_frames`, `ui_once_count`,
  `ui_redraw_requests`.
- Test: `tests/e2e/ui_redraw.mjs` (desktop + touch: idle on Home, Settings,
  gameplay, pause menu and gallery produces 0 redraws; input/focus/slot
  changes redraw; touch drag/fling/settle works without continuous mode).
  Phone: `phone_battery.mjs` samples `ui_once_count` and `chromeCpu%` on
  Home, playing (after onboarding), and paused.

### Per-game cheats

- Shim (`native/web/web_host.cpp` / `.h`): exports `mimi_core_cheat_reset()`
  and `mimi_core_cheat_set(index, enabled, code)` wrapping libretro
  `retro_cheat_reset` / `retro_cheat_set`. Both are in the
  `EXPORTED_FUNCTIONS` list in `scripts/build_cores.sh`; all four modules
  (`build/cores/<id>.js|wasm`, gitignored) were rebuilt.
- Worker (`web/mimi_worker.js`): `start.cheats` is an array of enabled code
  strings (cap 128) applied after ROM load; `cheats_apply {codes}` resets and
  sets each non-empty code in order while running/paused (works for cores
  that ignore the per-index flag, e.g. mGBA); re-applied after `reset` and
  after successful `unserialize` / `rewind_load`. Posts
  `cheats_applied {count, supported}`; `started.capabilities.cheats` is
  `typeof M._mimi_core_cheat_set === "function" && typeof
  M._mimi_core_cheat_reset === "function"` (true for all four cores).
- Bridge (`web/mimi_bridge.js`): `startSession` forwards `args.cheats`;
  session state/snapshot expose `cheats_applied` / `cheats_supported` (and
  `cheatsApplied` / `cheatsSupported` in `getSessionState`). `.cht` file
  picker: hidden `input type=file` (`data-mimi-cheat-input`, `accept="*/*"`,
  max 256 KiB) with `pickCheatFile()`, `cheatImportStatus()`,
  `takeCheatText()`, `cheatImportDiscard()`; errors `cancelled`, `too_large`,
  `empty`, `read_failed`. Text parsing stays in GDScript.
- GDScript: `src/ui/models/cheat_model.gd` (pure): profile shape
  `{ "entries": [ { "name", "code", "enabled" } ] }`, `MAX_ENTRIES=128`,
  `MAX_CODE_LENGTH=8192`, RetroArch `.cht` parsing (`cheats=N`,
  `cheatN_desc/code/enable`, quotes, `\n`), add/toggle/remove/merge helpers,
  `enabled_codes`, `game_key_for_path` (ROM SHA-256 id after `rom://`).
  `Config.cheats` maps ROM id -> profile (`get_cheats`,
  `get_cheat_entries`, `set_cheats`, `clear_cheats`); `Library.delete_game`
  calls `Config.clear_cheats(id)`.
- WebHost: `apply_cheats(codes: PackedStringArray)` sanitizes (non-empty,
  cap 128), stores the list, sends it with `start` before the session is
  ready (`SessionBridge.start_session(..., cheat_codes)`), and posts
  `cheats_apply` via `_send_command` once running. `supports_cheats()` is
  true; `_capabilities_for_ui()` reports `cheats` true before a session and
  mirrors the worker capability afterwards. CoreCatalog marks all four cores
  `cheats: true` and `CoreCatalog.supports_cheats` reads it.
- UI: `src/ui/components/cheats_panel.gd` added to Player. Pause menu has a
  9th row `cheats` ("Trucos"), after `core_settings`, disabled by capability
  gating like gallery/rewind. Panel features: toggle rows (`Name: On/Off`),
  Remove per row, Import `.cht` (hidden bridge picker, polls status in
  `_process` only while pending), Add dialog (Name optional, Code required,
  VirtualKeyboard, duplicate/full/empty validation), Close; empty hint;
  localized status line; touch `TouchScroll` blocked while dialog/keyboard
  are open; left-edge/Android back layered (`keyboard -> dialog -> panel`);
  gamepad/keyboard focus. Changes persist immediately to `Config.cheats` and
  emit `profile_changed(entries)`; Player calls
  `host.apply_cheats(CheatModel.enabled_codes(entries))`. Player debug
  exposes `ui.cheat_entries`, `cheats_panel_open`, `cheat_toggle_buttons`,
  `cheat_remove_buttons`, `cheat_action_buttons`, `cheat_add_open`,
  `cheat_add_buttons`, `cheat_keyboard_open`, `cheat_status`,
  `cheat_dialog_status`, `cheat_name`, `cheat_code`, `cheat_title_text`,
  `cheat_toggle_labels`, `cheat_import_text`, `cheat_add_text`,
  `cheat_name_text`, `cheat_code_text`; App `panel` reports `cheats`.
  Strings: `player.cheats` + 24 `cheat.*` keys in en/es_MX.
