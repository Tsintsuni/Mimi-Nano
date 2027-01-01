# Open Questions / User Decisions Needed

Only open items live here. Resolved items are summarized at the bottom.

## Open

1. **Physical gamepad verification.** No Bluetooth/USB controller was
   available on the dev machine or the moto g34. Keyboard input, touch
   gamepad and the controller remapping screen are tested; the Godot
   Gamepad API path itself is untested with real hardware. Connect a gamepad
   to the phone (or Edge on desktop) to verify, or accept it as untested.
2. **Android device audio output latency.** The moto g34 reports ~192 ms
   `AudioContext.outputLatency`; video is delayed to keep A/V in sync, which
   adds the same lag to touch-to-screen response on that device. A lower
   latency audio path would need a native wrapper or a different browser/device
   (on desktop-class output latency the automatic video delay is <70 ms). See
   `docs/android-test.md` for measured numbers. Follow-up 38 adds a Settings
   choice: **Audio latency** = `Sincronizado` (default, full video delay),
   `Equilibrado` (half delay) or `Baja latencia` (no video delay, minimum
   scheduling lead: touch response is immediate but the device's output
   latency is audible as A/V offset).

## Resolved during the build

- **Permanent HTTPS origin + public license compliance (option A).** The user
  made the GitHub repository public (`Tsintsuni/Mimi-Nano`) and chose option A
  (public source + public site). `LICENSE` is GPL-2.0, notices live in
  `THIRD_PARTY_NOTICES.md`, texts in `web/licenses/`, and the site publishes
  `licenses.html`, `/licenses/`, `version.json` and `/source/<corresponding
  source>.tar.gz` (repo source at the deployed commit plus the four pinned,
  patched core source trees). `scripts/deploy_pages.ps1` exports, verifies 0
  ROM/archive files, builds the source archive and force-pushes only
  `build/web` to an orphan `gh-pages` branch. GitHub Pages serves the PWA at
  `https://tsintsuni.github.io/Mimi-Nano/` (subpath scope verified, SW
  precaches 35 entries and reloads offline; see `docs/android-test.md`).
  The old tunnel-only WebAPK packages were uninstalled; the new Pages WebAPK
  is `org.chromium.webapk.a51174e7cb6ba3df4_v2`.

- **Audio lag between gameplay and sound.** Root cause measured on the
  moto g34: Chrome reports `AudioContext.outputLatency` = 192 ms for active
  output (baseLatency 80 ms; independent of sampleRate 44.1/48 kHz and
  latencyHint), while the old bridge scheduled 140 ms ahead on top of that,
  so audio trailed the picture by >300 ms. The bridge now schedules with a
  low adaptive lookahead (avg ~57 ms on phone, avg lead 43 ms on desktop) and
  delays video frames by (audio pipeline - 20 ms display allowance), keeping
  A/V offset near one frame; adaptive boost stops repeated underruns after
  warm-up (drops 0). Desktop headless: pipeline ~85 ms, video delay ~65 ms;
  phone: pipeline ~245 ms, video delay ~225 ms. Measured in
  `transport_flow.mjs` and `phone_controls.mjs` (`docs/android-test.md`).

- **HTTPS origin for real PWA installation (WebAPK) and offline play.** With
  the user's approval a temporary HTTPS tunnel was used to expose only the
  static PWA in `build/web` (never ROMs, cores are part of the static PWA
  and covered by the existing license note). On the moto g34, Chrome
  offered the install prompt; tapping Home's INSTALL APP installed the WebAPK
  (`org.chromium.webapk.a53530f70f21586cc_v2`, orange icon, standalone,
  orientation `any`, theme color `#ff8a2b`). The 103 real ROMs from `D:\ROM`
  were imported on that HTTPS origin through the real DocumentsUI picker.
  Airplane-mode cold start from the home-screen icon boots the app from the
  service-worker cache with all 103 titles listed and a GBA title plays
  offline (see `docs/android-test.md`).
- **Phone fullscreen layout.** Resolved: the UI is now responsive and fills
  the window in portrait and landscape (logical coordinates are CSS pixels,
  safe-area aware); the old fixed 480x270 letterboxed canvas and the
  `pixel|fill|stretch` choice are gone (`Config.display_mode` is always
  `responsive`). In browser mode Chrome toolbars still consume height; the
  installed WebAPK uses the full screen (411x817 CSS portrait vs 411x761 in
  a browser tab).
- **Phone unlock PIN.** The phone was PIN-locked during the early session;
  it was unlocked interactively later, so the real-device tests ran over
  `adb forward`/`adb reverse`.
- **Android file picker hid ROM files.** `<input accept=".nes,...">` made
  Android DocumentsUI show "Sin elementos" because ROM extensions have no
  MIME type; changed the input to `accept="*/*"` and kept validation in the
  importer (verified by importing four ROMs through the real picker).
- **Chrome permission prompts from other tabs.** Unrelated tabs in the same
  Chrome instance popped camera/microphone runtime-permission dialogs above
  DocumentsUI; the phone test helper dismisses them (`No permitir`).
- **PWA offline reload of `/` or `/?query`.** Godot 4.8's generated service
  worker only matched the exact navigation URL; `post_export.mjs` now adds an
  `index.html` fallback and precaches `index.wasm`/`index.pck` so one online
  visit is enough. Verified offline on desktop and phone (airplane mode).
- **AudioStreamGenerator silence on web.** Forcing
  `AudioStreamPlayer.playback_type = PLAYBACK_TYPE_STREAM` before `play()`
  fixed the "cannot be sampled" warning and restored audio.
- **Touch gamepad vanishing after touch.** Godot emulates mouse events from
  touch (`device == -1`); `InputMode` now ignores those so `touch_active`
  stays true.
- **Pause menu opening from MENU touch immediately resumed.** The 220 ms open
  guard in `PauseMenu` prevents the touch release from activating Resume.
- **Text in `strings.csv`.** Pruned the catalog from 633 to 262 referenced
  keys; catalog tests enforce no missing/unused keys, placeholder parity and
  valid glyphs.
- **Phone audio choppy / 400k dropped frames in 30 s.** Godot's non-threaded
  web audio bridge (no SharedArrayBuffer) keeps only ~one 128-frame worklet
  chunk in flight via postMessage; ~17 ms main-thread frames on the moto g34
  let only ~54% of chunks round-trip, so `AudioStreamGenerator` drained at
  ~17.5k instead of 32.8k frames/s. Fixed by scheduling the worker PCM as
  `AudioBufferSourceNode`s 140 ms ahead in `mimi_worker`/`mimi_bridge`
  (`audioMode: "web_audio"`); phone now plays ~32.9k frames/s with 0 drops
  and 70-250 ms scheduled lead (`AudioStreamGenerator` remains as fallback).
- **Background auto-pause on the phone.** With a DevTools debugger attached
  Chrome Android keeps `document.hidden=false` and fires no
  `visibilitychange` while the activity is backgrounded (rAF still stops).
  `App._process` now treats a main-loop gap >= 1.5 s as a background return
  and pauses/opens the pause menu (`_on_frame_gap`), while the JS
  `visibilitychange` `autoPauseHiddenSession` covers normal (non-debugged)
  usage; both paths verified (desktop E2E for visibilitychange, phone for the
  gap path).
- **Default shader profile showed "Vecino mǭs cercano".** `sanitize_profile`
  defaulted a missing `scaler.id` to `nearest`, so an empty stored default
  sanitized to nearest instead of "No shaders"; now defaults to `none` and
  tests cover `sanitize_profile({})`.
