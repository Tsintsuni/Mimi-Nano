# Mimi Nano - Real Phone Testing (moto g34 5G)

## Device

| Field | Value |
| --- | --- |
| Model | Motorola moto g34 5G (`moto_g34_5G`) |
| Codename | `fogos` |
| Serial (adb) | `ZY32JL6FX5` |
| Android | 17 (SDK 37) |
| CPU ABI | `arm64-v8a` |
| Display | 720x1600 physical, 280 dpi, ~1.75 DPR, landscape tested (1600x720) |
| Browser | Chrome for Android 159.0.8154.112 |
| adb | `C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe` |

Notes:

- The phone must be unlocked and awake for touch tests
  (`adb shell dumpsys window | grep mAwake=` / `mCurrentFocus`). It was
  PIN-locked during early setup; it was unlocked for the real-device runs.
- Rotation was forced to landscape during the tests:
  `adb shell settings put system accelerometer_rotation 0; adb shell settings
  put system user_rotation 1` (restore with `accelerometer_rotation 1;
  user_rotation 0`).
- `svc power stayon true` keeps the screen awake while USB is connected.

## Setup

```powershell
$adb = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
# dev server on the PC (existing background server on 8060 works too)
node scripts/serve.mjs 8060 build/web
# phone reaches the PC server over USB and exposes Chrome DevTools to the PC
& $adb -s ZY32JL6FX5 reverse tcp:8060 tcp:8060
& $adb -s ZY32JL6FX5 forward tcp:9222 localabstract:chrome_devtools_remote
# push local ROM fixtures (never committed) and make Android index them
& $adb -s ZY32JL6FX5 shell "mkdir -p /sdcard/Download/MimiNano"
foreach ($f in "synthetic_gb.gb","nes_test.nes","snes_test.sfc","gba_test.gba") {
  & $adb -s ZY32JL6FX5 push "build\test_roms\$f" /sdcard/Download/MimiNano/
  & $adb -s ZY32JL6FX5 shell content call --uri content://media --method scan_file --arg "/sdcard/Download/MimiNano/$f"
}
```

Two Android-specific findings from real-device runs:

1. **MediaStore indexing:** files copied with `adb push` do not appear in
   DocumentsUI (Downloads) until scanned (`content call ... scan_file`).
   Real downloads/copies through Android apps are indexed automatically.
2. **`accept` lists hide ROMs:** Android's DocumentsUI filters by MIME type
   and unknown ROM extensions are invisible when `<input accept=".nes,...">`
   is used ("Sin elementos"). Mimi Nano uses `accept="*/*"` and validates in
   the importer (see `docs/architecture.md`).

Also, Chrome's DevTools socket does not answer while the Android file picker
(`DocumentsUI`) is in the foreground; the picker is driven with
`adb shell input` + `uiautomator dump`, and CDP resumes once the picker
closes. Unrelated Chrome tabs popped camera/microphone permission dialogs
above the picker; `phone_lib.mjs` dismisses them with "No permitir".

## Automated device run

`tests/e2e/phone_matrix.mjs` (uses `tests/e2e/phone_lib.mjs`) attaches to the
phone's Chrome via `connectOverCDP`, locks/lifts landscape
(`ensureLandscape()`), wipes site data for a clean start, reloads so the
service worker controls the page, then:

1. For each missing ROM: taps the Home ADD GAMES button (empty-state or
   footer, located from `ui.add_button_rect`), opens the real Android file
   picker, navigates Descargas -> MimiNano (if needed), scrolls the short
   landscape list until the file row sits between the chips and breadcrumb,
   taps the file once (single-tap picker selection), and waits for the
   library count to grow.
2. For each of Game Boy (Gambatte), Game Boy Advance (mGBA), NES (Nestopia)
   and SNES (Snes9x): selects the system card by touch, launches by tapping
   the game card, checks video geometry/frames/audio/touch layout/wake lock,
   measures 30 s of performance (500 ms samples), drives multi-touch D-pad +
   A (real `Input.dispatchTouchEvent` through CDP), pauses with the touch
   MENU button, resumes by tapping Reanudar, toggles fast forward in the
   pause menu and applies it with Reanudar, saves and loads save-state slot 1
   with touch, restores from the rewind carousel, resets with confirmation,
   and exits to Home. A failed core reloads the page to recover to Home.
3. Android behaviors on Game Boy: system back key pauses the game and a
   second back resumes; the HOME key backgrounds Chrome (the bridge's JS
   `visibilitychange` handler pauses the worker while rAF is suspended;
   wake lock released) and returning re-opens the pause menu in sync;
   Settings opens from the AJUSTES tab, switches es_MX <-> en live and closes
   back to Home.
4. Airplane mode: enables airplane mode, reloads from the service worker
   cache, verifies all four games still load from IndexedDB, launches and
   plays Game Boy offline (frames + audio), exits, and disables airplane
   mode. Auto-rotate is restored at the end.

Run:

```powershell
# server on 8060 serving build/web must be running, adb reverse/forward set
node tests/e2e/phone_matrix.mjs
node tests/e2e/phone_shader.mjs   # baseline vs full shader stack + 30 s perf
```

Output: `build/phone_matrix.log`, `build/screenshots/phone/phone_report.json`,
and screenshots under `build/screenshots/phone/` (gitignored).

## Results

### 30 s performance per core (landscape, Chrome browser mode)

Measured by `phone_matrix.mjs`: 30 s of normal play per core after touch
launch, sampling `frames_presented` / `emu_frames` / audio counters every
500 ms (`emu_frames` is the emulated frame count reported by the worker; the
presented count is frames uploaded to `GameSurface`). Audio is streamed by
the bridge's Web Audio scheduler (`audio_mode = web_audio`), not by Godot's
`AudioStreamGenerator`.

| Core | System | Geometry | Core fps (emulated) | Presented fps | Audio frames played | Audio drops | Max gap without new frame |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Gambatte | Game Boy | 160x144 | 59.7 | 55.1 | 989,171 | 0 | 0 |
| mGBA | Game Boy Advance | 240x160 | 59.7 | 54.3 | 2,002,484 | 0 | 0 |
| Nestopia | NES | 256x224 | 60.1 | 55.0 | 1,430,445 | 0 | 0 |
| Snes9x | SNES | 256x224 | 60.1 | 56.6 | 964,417 | 0 | 0 |

- Core fps is on target (59.7-60.1 vs 59.7-60.1 av_info). Presented fps sits
  around 54-57 in browser mode with the debug/test hooks, typical Chrome
  Android WebGL compositing on the moto g34; audio keeps a healthy scheduled
  lead (~70-250 ms) and drops stay 0.
- Fast forward (pause menu toggle + Resume): 236-243 emulated fps (~4x) on
  all four cores; opening the pause menu turns it off again.
- Touch gamepad (CDP `Input.dispatchTouchEvent` into the page): D-pad right
  (bit 7) + A (bit 8) held simultaneously reach the core (`input_mask=384`),
  release clears to 0; pause via touch MENU pauses the worker (frames stop)
  and releases the wake lock; Resume by touch continues.
- Save state slot 1 saved with touch and loaded back with confirmation
  (`ui.gallery_confirm`); rewind carousel restored from captured keyframes;
  Reset asks for confirmation (App `panel="confirm"`), completes without error
  and returns to the pause menu; Exit returns Home with `has_session=false`,
  zero frames/audio queued and wake lock released.
- Import: the four ROM fixtures were pushed to `/sdcard/Download/MimiNano`,
  MediaStore-scanned, and imported one at a time through the real Android
  DocumentsUI picker opened by tapping AGREGAR JUEGOS (single-tap selection;
  the landscape list shows about one row so the script scrolls between
  files). All four were classified to the right core
  (gambatte/mgba/nestopia/snes9x) and listed by `MimiList`/`MimiBridge.listRoms`.

### Android behaviors (moto g34)

| Check | Result |
| --- | --- |
| System back key while playing | pauses the game and opens the pause menu |
| System back key while paused | closes the pause menu and resumes |
| HOME then return | rendering stops in background (frames 126 -> 126); on return the app auto-pauses with the pause menu open and the wake lock released |
| Wake lock | requested while playing unpaused (`wake_lock_on=true`), released while paused/hidden/at Home |
| Settings | opens from the AJUSTES tab, focuses LANGUAGE, INSTALL APP visible, UPDATE APP hidden, LANGUAGE switches es_MX -> en -> es_MX live, closes back to Home |
| Airplane mode | reload boots from the service-worker cache with all 4 games from IndexedDB, Game Boy launches and plays offline (frames + audio), then exits; airplane mode disabled afterwards |
| Browser viewport | 817x271 CSS (Chrome toolbars visible), dpr 1.75; Godot logical viewport 2170x720; pixel fit 960x540 logical (fitted canvas ~640x360 physical) |

Note: with a DevTools debugger attached, Chrome Android keeps
`document.hidden=false` and fires no `visibilitychange` while the activity is
backgrounded (rAF still stops). The bridge's JS `visibilitychange` auto-pause
is therefore covered by the desktop E2E (`android_polish.mjs`, which toggles
`document.hidden` and dispatches the event), while the phone run verifies the
fallback in `App._process`: a main-loop gap >= 1.5 s pauses the worker and
opens the pause menu on return with the wake lock released.

### Shaders on the phone (`phone_shader.mjs`)

In-game ShaderPanel (bottom sheet, live preview visible above it), 30 s
Game Boy run with the full stack Scale4x + Sharpen + CRT + LCD:

| Check | Result |
| --- | --- |
| Strip hash "No shaders" | `44005fca9369d02b` |
| Strip hash Scale4x | `17738577d33c0692` (differs from No shaders) |
| Strip hash Scale4x + Sharpen + CRT + LCD | `5948072ca3b29fad` (differs from Scale4x alone) |
| Switch back to No shaders (same paused frame) | identical to `44005fca9369d02b` |
| Re-apply the stack | identical to `5948072ca3b29fad` |
| Panel edits | `ui.shader_scaler=scale4x`, `ui.shader_effects=3` confirmed via Player debug state |
| Full-stack 30 s perf | worker 59.7 fps, presented 52.2 fps, audio 0 drops, scheduled lead 75..219 ms |
| Restore | profile reset to No shaders, returned Home |

The strip is physical pixels (620..980, 220..338) of the 1600x720 raw
screencap, decoded in Node (`decodePng`), covering the top of the static game
surface visible above the sheet and below the debug overlay.

### Screenshots (gitignored)

- `build/screenshots/phone/home_empty.png`, `home_with_games.png`
- `build/screenshots/phone/play_{gb,gba,nes,snes}.png`,
  `pause_{gb,gba,nes,snes}.png`, `gallery_empty.png`, `gallery_saved.png`,
  `rewind.png`
- `build/screenshots/phone/settings_top.png`, `settings_bottom.png`
- `build/screenshots/phone/shader_{none,scale4x,stack,reset}_*.png`,
  `shader_stack_play.png`, `shader_final_reset_sheet.png`
- `build/screenshots/phone/phone_report.json` (machine-readable metrics)
- Desktop captures: `build/screenshots/captures/{en,es_MX}_*.png` (32 files)


## Not verified on the phone / limitations

- **WebAPK install + update prompt on a real HTTPS origin** (see
  `docs/QUESTIONS.md` item 1). On `http://localhost` the app runs in a normal
  Chrome tab; browser chrome consumes ~240 of the 720 px height, so the page
  viewport is about 817x271 CSS instead of 1600x720 in fullscreen.
- **Physical gamepad** (Bluetooth/USB) - none available.
- **Long-run memory stability (2 minutes)** - the matrix measures 30 s per
  core; memory is not sampled continuously (Chrome's `performance.memory`
  only reports the JS heap, not WASM linear memory).
- Real game saves/playthroughs beyond the short fixture captures; SRAM
  persistence is covered by the desktop E2E hook test (`library_flow.mjs`).
- Phone screen rotation back to auto after tests: run
  `adb shell settings put system accelerometer_rotation 1` and
  `user_rotation 0` if you want the phone back in auto-rotate.
