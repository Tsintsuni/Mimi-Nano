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

- **Permanent HTTPS origin.** The WebAPK install/offline run used a temporary
  HTTPS tunnel (serving only `build/web`); the installed PWA keeps working
  offline after that tunnel is gone (SW precache + IndexedDB), but updates and
  a stable origin require a permanent HTTPS host (see `docs/QUESTIONS.md`
  item 1). Browser-mode Chrome toolbars still consume screen height on
  `http://localhost` (411x761 CSS portrait vs 411x817 standalone).
- **Physical gamepad** (Bluetooth/USB) - none available.
- **Long-run memory stability (2 minutes)** - the matrix measures 30 s per
  core; memory is not sampled continuously (Chrome's `performance.memory`
  only reports the JS heap, not WASM linear memory).
- Real game saves/playthroughs beyond the short fixture captures; SRAM
  persistence is covered by the desktop E2E hook test (`library_flow.mjs`).
- Phone screen rotation back to auto after tests: run
  `adb shell settings put system accelerometer_rotation 1` and
  `user_rotation 0` if you want the phone back in auto-rotate.

## Follow-up - responsive UI, orange icon, installed WebAPK, real 103-ROM library

Date: 2026-12-28. Device unchanged (moto g34 5G `ZY32JL6FX5`, Android 17,
Chrome 159.0.8154.112, 720x1600, 280 dpi, dpr 1.75, arm64-v8a).

### Responsive layout (portrait + landscape)

- New `Ui` autoload (`src/autoload/ui.gd`) exposes the window size in CSS
  pixels (the UI logical unit on web), safe-area insets, density and
  orientation helpers. `App` renders the UI SubViewport at physical
  resolution (`size_2d_override` = CSS px, `size_2d_override_stretch` true),
  so text and controls are native-resolution and fill the window with no
  480x270 letterboxing. `Config.display_mode` is always `responsive` (legacy
  values sanitize); `Config.body_text_size` defaults to 12.
- Theme: Press Start 2P 12 px body / 11 px small / 16 px title / 18 px brand;
  buttons and rows >= 48 px. Home landscape: header + all four systems in a
  row + horizontal game rail; portrait: 2-row header + 3-wide system window +
  paged 3-column cover grid (9/page). Player: portrait = aspect-fit video band
  at the top (411 x 370 px for GB, 411 x 274 for GBA) + touch deck below
  (D-pad 61 px cells, A/B 74 px, shoulders/MENU row, SEL/START 128x56);
  landscape = aspect-fit centered video (425.55 x 383 px) + overlay controls
  (D-pad 64 px cells, A/B 74 px, MENU 96x48, Select/Start, shoulders on
  SNES/GBA). Overlays adapt: pause menu 1 column portrait (383x90/91 px
  buttons) / 2-column landscape, gallery 2x2 portrait, rewind 3 cards,
  shader panel bottom sheet (42% portrait / 40% landscape / 32% compact),
  keyboard 10 columns with 44 px compact action buttons, settings lists
  48-52 px rows.
- Layout fixes found on the phone: empty-state hint height measured with
  `TextFit.required_height` + `max_lines_visible=0` (Spanish 4-line hint was
  clipped to 3 lines); INSTALL APP stays visible on an empty fresh library;
  compact landscape header uses 48 px; compact keyboard action rows are
  44 px; `MimiBridge.getJsMetrics()` reports `screen_size` (renamed from
  `screen`, which clashed with App's `screen`).
- Evidence: `tests/run_tests.gd` 302 checks, 0 failed; desktop
  `responsive_flow.mjs` 79/79 (portrait 411x915-ish and landscape 817x327
  viewports, rotation mid-game, overlays, keyboard, en/es_MX fit); real phone
  `phone_responsive.mjs` 34/34 (portrait browser 411x761, landscape browser
  817x327: fill, >= 48 px portrait deck, pause 1-col portrait / 2-col
  landscape, settings/back rows, keyboard keys 33x64 portrait / 74x58
  landscape with wide Accept/Cancel); `phone_matrix.mjs` 149/149 re-run on
  the responsive UI (fixtures imported via DocumentsUI; 30 s perf: GB
  59.70/55.02 fps, GBA 59.69/55.25, NES 60.09/55.03, SNES 60.12/55.88, 0
  audio drops); `phone_shader.mjs` 12/12 landscape and 12/12 portrait
  (MIMI_PHONE_ORIENTATION=portrait; full stack scale4x+sharpen+crt+lcd
  changes frame hashes, No shaders restores exact hash; 30 s stack: 59.7/52.7
  fps landscape, 59.7/51.9 portrait, 0 drops, Web Audio lead 71..161 ms /
  57..157 ms).
- Desktop screenshots refreshed in `build/screenshots/responsive/` (45
  captures incl. en/es_MX) and phone screenshots
  `build/screenshots/phone/responsive_*.png`.

### Orange icon (`icon.svg` -> PWA/WebAPK)

- `icon.svg` (root) recolored from blue to the orange Mimi accent palette
  (#FF8A2B / #D9660F / #FFE8D1 ...); `scripts/make_icons.py` now rasterizes
  `icon.png` (256) and `web/icons/icon_{144,180,192,512}.png` +
  `icon_maskable_512.png` from that SVG. `web/.gdignore` was removed so Godot
  imports the refreshed icons; stale `.godot/imported/icon_*` removed.
- `post_export.mjs`: manifest uses `name`/`short_name` "Mimi Nano",
  `id`/`scope` "./", `start_url` "./index.html", `display` standalone,
  `orientation` any, `theme_color` #ff8a2b, `background_color` #12141c and
  icons curated to `icons/icon_{144,192,512}.png` +
  `icons/icon_maskable_512.png` (never Godot's stale `index.*.png` copies);
  adds `<meta name="google" content="notranslate">` to suppress Chrome's
  translate prompt.
- Verified: `pwa_smoke` 31/31 (icons/manifest/no test hook without
  `?mimi_test=1`); `phone_installed` checks manifest/theme, icon_512.png has
  131,088 orange pixels and 0 blue pixels, the Android launcher icon is the
  orange checkerboard (`build/screenshots/phone/installed_launcher_icon.png`),
  and the install notification icon was orange.

### Real library: 103 titles from D:\ROM imported on the HTTPS origin

- Staged all single-ROM zips from `D:\ROM` (NES 10, SNES 22, Game Boy 21,
  Game Boy Color 11, Game Boy Advance 39 = 103; `build/roms_manifest.json`)
  to `/sdcard/Download/MimiNano/roms/<Folder>/` over USB and MediaStore-scanned
  them (`content call --uri content://media --method scan_file`). No ROM is in
  the repo, in `build/web`, or served by the tunnel.
- Imported through the real Android DocumentsUI picker on the HTTPS origin:
  multi-select long-press batches for folders, slow short drags (~4 rows) so
  every row passes through the tappable list viewport, and single-file picks
  for the last GBA titles (more deterministic than a 5-row multi-select).
  Picker fixes found on device: `uiautomator` XML escapes `&` as `&amp;` (now
  unescaped in `uiDump`), stale `/sdcard/ui.xml` is removed before each dump,
  and rows scrolled under the translucent top/bottom bars are not tappable.
- Result (`build/screenshots/phone/import_roms_report.json`): library 103/103
  - Game Boy 32 (21 GB + 11 GBC), NES 10, SNES 22, Game Boy Advance 39;
  errors 0. `--fresh` wiped prior fixtures; the final run verified counts.
- Boot smoke `phone_roms.mjs` (real Home touch UI, portrait, Chrome tab
  `?mimi_test=1` sharing the installed origin's storage): **103/103 unique
  titles launched** (8/8 checks; 0 failures, 0 retries). Per system: NES 10
  (Nestopia), SNES 22 (Snes9x), Game Boy 32 (Gambatte), Game Boy Advance 39
  (mGBA); each waited for startup_state=1, >= 12 presented frames and > 0
  audio frames pulled, then paused with the touch MENU button and exited via
  the pause menu; frames 12..26 and audio 7,388..36,194 frames at check time.
  Report: `build/screenshots/phone/roms_report.json`; screenshots
  `roms_<core>_{first,mid}.png`.

### Installed WebAPK on HTTPS and offline cold start (`phone_installed.mjs`)

- An HTTPS quick tunnel (tunnelmole, `https://ylad85-ip-187-188-47-176.
  tunnelmole.net`) exposed only `build/web` (checked: 0 ROM/zip files there).
  Chrome fired `beforeinstallprompt`; Home's INSTALL APP opened Chrome's
  "Instalar aplicacion" dialog and installed the WebAPK
  `org.chromium.webapk.a53530f70f21586cc_v2` (3 WebAPKs exist on the phone:
  an older Mimi build from 09:10 and Akuitsi; `phone_installed.mjs` picks
  Mimi's newest by scanning the APK for "Mimi Nano").
- `phone_installed.mjs` PASS **44/44**:
  - launched from the home-screen icon (`installed_launcher_icon.png`) into
    display-mode standalone;
  - portrait standalone window 411x817 CSS (vs 411x761 in a browser tab),
    logical canvas fills the window; landscape 817x383 CSS (system bars take
    97 px width + 28 px height on the rotated screen);
  - shared library: 103 titles, systems [Game Boy, Game Boy Advance, NES,
    SNES]; INSTALL APP CTA hidden once installed; SW cache
    `Mimi Nano-sw-cache-1798496940|2521467` with 26 precache entries (engine,
    pck, all 4 core js+wasm, icons) and the newest index (notranslate meta);
  - Game Boy title plays in portrait: video 411x369.9 at y=8, 12,725 audio
    frames, pixel diff 40.30% after touch DOWN+A, 21 -> 208 presented
    frames/s sample; portrait pause buttons 383x90/91; rotate to landscape
    keeps the session (frames 251 -> 339), video 425.55x383 centered, 9
    touch controls >= 44 px inside the window; 2-column landscape pause;
    pause -> EXIT returns Home;
  - **offline**: airplane mode ON (`navigator.onLine=false`), Chrome and the
    WebAPK force-stopped, launched again from the home-screen icon: cold
    start from the service worker cache renders the responsive Home at
    411x817 with all 103 titles, 0 JS errors, 26 cache entries; launched
    Advance Wars (GBA, mGBA) offline in portrait (21,008 audio frames, pixel
    diff 36.90%, 15 -> 198 frames/s), touch pause menu opens, rotate to
    landscape keeps the session running, EXIT returns Home; network restored
    afterwards.
  - Report: `build/screenshots/phone/installed_report.json`; screenshots
    `installed_launcher_icon.png`, `installed_portrait_home.png`,
    `installed_portrait_pause.png`, `installed_portrait_game_{a,b}.png`,
    `installed_landscape_game.png`, `installed_landscape_pause.png`,
    `installed_offline_home.png`, `installed_offline_game.png`,
    `installed_offline_landscape_game.png`.
- The tunnel session later ended; the installed PWA's SW cache already held
  the final export (cache key above) and continues to launch/play offline
  from the icon without the tunnel. A permanent HTTPS host is still needed
  for future WebAPK updates (see `docs/QUESTIONS.md`).

### Full suites after the changes

- `scripts/test_all.ps1`: ALL SUITES PASSED - `godot --import`; headless
  `run_tests` 302 checks; Node core smoke 4/4; `pwa_smoke` 31/31;
  `slice_gb` 26/26; `library_flow` 46/46; `touch_flow` 26/26;
  `android_polish` 34/34; `error_flows` 16/16; `stress` 10/10;
  `media_settings` 11/11; `responsive_flow` 79/79; `core_matrix` 76/76.
- Final export: `build/web/index.pck` 574,224 B, `index.wasm` 32,012,415 B,
  `index.html` 5,978 B, `index.service.worker.js` 6,237 B,
  `index.manifest.json` 684 B; manifest icons are the four orange files;
  `build/web` contains no ROM/archive files.
