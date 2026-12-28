# Open Questions / User Decisions Needed

Only open items live here. Resolved items are summarized at the bottom.

## Open

1. **HTTPS origin for real PWA installation (WebAPK) and update testing.**
   `http://localhost` (over `adb reverse`) is a secure context, so the
   service worker, offline cache, IndexedDB, Web Audio and the app itself all
   work on the phone. Chrome's install prompt (`beforeinstallprompt`) and a
   silent service-worker update check normally require a publicly reachable
   **HTTPS** origin. Storage is origin-scoped: switching from
   `http://localhost:8060` to an HTTPS origin starts with an empty library
   (ROMs stay on the old origin). Options:
   - Keep localhost only for personal/dev use (current state: app runs in
     Chrome, "Add to Home screen" creates a shortcut; offline works after
     one load).
   - Provide/approve an HTTPS host or tunnel (e.g. a private host, Tailscale
     Funnel, Cloudflare Tunnel) and tell me the URL; I can then run the
     install + update E2E on the phone. Not done because exposing a host or
     tunnel needs your approval.
   - Also note the GPL/MPL licenses of the bundled cores before any public
     hosting (see `docs/third_party.md`) - not legal advice.

2. **Public distribution license review.** Nestopia (GPL-2.0), Gambatte
   (GPL-2.0), Snes9x (Snes9x license), mGBA (MPL-2.0). Fine for local
   personal use; before publishing binaries or a hosted build, confirm you
   are comfortable with the source-offer obligations and attribution.

3. **Physical gamepad verification.** No Bluetooth/USB controller was
   available on the dev machine or the moto g34. Keyboard input, touch
   gamepad and the controller remapping screen are tested; the Godot
   Gamepad API path itself is untested with real hardware. Connect a gamepad
   to the phone (or Edge on desktop) to verify, or accept it as untested.

4. **Phone fullscreen layout.** In a normal Chrome tab with the URL bar and
   bottom toolbar visible, the page is about 3:1 (817x271 CSS) and the
   default `pixel` screen size renders a crisp 2x 480x270 canvas that fills
   about 75% of the page height (about 44% of the width). Setting SCREEN
   SIZE = Fill or running installed/fullscreen uses more of the screen. This
   matches Mimi's `pixel` contract; tell me if you want the phone default to
   be `fill` instead.

## Resolved during the build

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
- **Default shader profile showed "Vecino más cercano".** `sanitize_profile`
  defaulted a missing `scaler.id` to `nearest`, so an empty stored default
  sanitized to nearest instead of "No shaders"; now defaults to `none` and
  tests cover `sanitize_profile({})`.
