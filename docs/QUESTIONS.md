# Open Questions / User Decisions Needed

Only open items live here. Resolved items are summarized at the bottom.

## Open

1. **Permanent HTTPS host for the installed PWA / library.** The WebAPK
   installed on the moto g34 is bound to the temporary HTTPS origin used for
   its installation (a quick tunnel exposing only `build/web`; ROMs are never
   served through it). The service worker precaches the whole app (engine,
   all four cores, icons) so the installed app and its IndexedDB library work
   offline, but Chrome only checks for app updates / keeps the WebAPK stable
   while that exact origin exists. For long-term use, choose a stable HTTPS
   host (or re-install from a new HTTPS origin and re-import the library
   there - storage is origin-scoped).

2. **Public distribution license review.** Nestopia (GPL-2.0), Gambatte
   (GPL-2.0), Snes9x (Snes9x license), mGBA (MPL-2.0). Fine for local
   personal use; before publishing binaries or a hosted build, confirm you
   are comfortable with the source-offer obligations and attribution.

3. **Physical gamepad verification.** No Bluetooth/USB controller was
   available on the dev machine or the moto g34. Keyboard input, touch
   gamepad and the controller remapping screen are tested; the Godot
   Gamepad API path itself is untested with real hardware. Connect a gamepad
   to the phone (or Edge on desktop) to verify, or accept it as untested.

## Resolved during the build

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
