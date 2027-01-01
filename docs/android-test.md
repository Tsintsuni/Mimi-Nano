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

- **Permanent HTTPS origin.** Resolved by publishing the static PWA to
  GitHub Pages (`https://tsintsuni.github.io/Mimi-Nano/`); the installed
  WebAPK now points at that stable origin, and updates keep the IndexedDB
  library (see the Follow-up 35 section below and `docs/QUESTIONS.md`).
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
- **Resolved by the GitHub Pages deployment below:** that temporary tunnel was
  replaced by the permanent public HTTPS origin
  `https://tsintsuni.github.io/Mimi-Nano/` (GitHub Pages, `main` source +
  orphan `gh-pages` static build); the old tunnel WebAPKs were uninstalled and
  the PWA was reinstalled from Pages as
  `org.chromium.webapk.a51174e7cb6ba3df4_v2`. The corresponding source and
  license texts are served from the same origin.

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

## Follow-up 35 - Android-style touch Home, es_MX priority, hold transport, A/V sync, GitHub Pages

Date: 2026-12-28 evening. Device unchanged (moto g34 5G `ZY32JL6FX5`,
Android 17, Chrome 159.0.8154.112, 720x1600, 280 dpi, dpr 1.75, arm64-v8a).
App code commit `d84af60` (Pages origin `https://tsintsuni.github.io/Mimi-Nano/`).

### Spanish-first UI

- `Locale.FALLBACK_LOCALE = "es_MX"`; `_resolve_initial()` uses `MIMI_LOCALE`,
  then saved `Config.locale`, then always `es_MX` (OS locale no longer selects
  English). `post_export.mjs` patches `<html lang="es-MX">` and
  `manifest.lang = "es-MX"`.
- New keys in `src/i18n/strings.csv`: `touch.menu/select/start/rewind/
  fast_forward`, `home.add_short`, `home.sheet_play/favorite_add/
  favorite_remove/cancel`; `SEL`/`INICIO`/`REBOBINAR`/`MENÚ`/`AV. RÁPIDO`
  are drawn from the catalog, not hardcoded.
- Verified by `pwa_smoke` (32/32: default `es_MX`, html lang), `touch_home`
  (fresh profile with browser `en-US` still starts in `es_MX`), and
  `phone_controls` (phone starts `es_MX`).

### Android-style Home on the phone (`touch_home.mjs` 33/33, `phone_controls.mjs`)

- Top bar: `Mimi | Buscar | Agregar | Ajustes` in one 56 px row (font 11 with
  22 px padding at 387 px wide; 10/20 at 336 px); all buttons >=48 px and
  non-overlapping. No footer ADD GAMES row (the header Agregar opens the
  picker; empty library still shows the full-width empty CTA).
- Bottom navigation bar: `Sistemas / Recientes / Favoritos`, three 56 px tabs
  (125 px wide at 411 px) inside the safe area; tabs sit at y=858 in the
  411x914 test viewport / bottom of the 411x817 standalone window. Old header
  tab row and hint label are removed from Home.
- `Sistemas` tab: all available systems are a 2x2 grid of large chips with
  counts (`GB 32`, `GBA 39`, `NES`, `SNES`, 104 px strip -> each 48 px high)
  on portrait and a single 4-chip row on landscape; tapping a chip selects it
  (selected chip keeps its highlight; no second tap needed to focus games).
- Game grid: scrollable cover tiles in both orientations (portrait 3 cols
  122x163 at 411 px; landscape 5 cols with centered tile widths). Touch drag
  + fling with inertia (phone: one fling moved 371 px and settled; desktop
  `touch_home`: 0 -> 342 px). Single tap launches any tile immediately
  (no select-then-tap); tested launching an unselected scrolled tile on the
  phone into Gambatte. Horizontal swipe changes tabs (phone SYSTEMS ->
  RECIENTES -> back, and Android back returns to Sistemas). Long press
  (>=550 ms) opens a bottom `MimiModal` sheet with `Jugar / Añadir o quitar
  de favoritos / Cancelar` (52 px buttons, ~280 px tall at bottom, outside tap
  or Android back closes only the sheet). Favorites state persists.
- Android back guard: Home reports `has_back_action()` for modals or non-
  SYSTEMS tabs; verified with `adb shell input keyevent 4`: tab 1 -> 0 stays
  in the app, sheet open -> closes sheet only; SYSTEMS root drops the guard.
- Empty-state text in Spanish now wraps correctly (4 lines, measured 64 px;
  previously `max_lines_visible=0` hid it), empty FAVORITES shows its hint.
- Phone screenshots: `build/screenshots/phone/controls_home.png`,
  `controls_home_systems.png`, `controls_home_scrolled.png`,
  `controls_favorite_sheet.png`, `controls_portrait_player.png` (revised:
  transport row below the video), `controls_rewinding.png` and updated
  landscape screenshot `controls_landscape_player.png`; desktop
  `build/screenshots/responsive/portrait_home_android*.png`,
  `portrait_home_favorite_sheet.png`.

### Audio/video sync: root cause and fix

- **Measured root cause:** on the moto g34 Chrome reports
  `AudioContext.baseLatency ≈ 0.080 s` and, once audio is actually playing,
  `AudioContext.outputLatency ≈ 0.192 s` (192 ms) regardless of
  `latencyHint` (`interactive/balanced/playback/0.02`) or sampleRate
  (44.1/48/24 kHz; tested with silent oscillators). That latency is the
  device/Chrome audio path. The previous bridge scheduled PCM a fixed 140 ms
  ahead on top of it, so sound trailed the picture by ~300-330 ms.
- **New scheduler (`web/mimi_bridge.js`):** adaptive low lookahead
  (`base = clamp(max(12 ms, 36 ms - outputLatency), 12..80 ms) + boost`;
  coarse pointers start with a 15 ms boost, every real underrun adds 15 ms up
  to 95 ms and is kept for the session; backlog trim at pipeline excess;
  gentle playback-rate drift correction ±2%). Audio chunks arriving while
  paused/fast-forward/rewinding are ignored. Metrics exposed in snapshots:
  `audio_ahead_ms` (start of newest chunk), `audio_output_latency_ms`,
  `audio_pipeline_ms`, `audio_underruns`, `audio_chunks`, `video_delay_ms`.
- **Video delayed to match:** worker frames enter a bounded `frameQueue` with
  `dueAt = arrival + max(0, min(320, audioPipelineMs - 20 ms display
  allowance))`; `getFrameMeta/takeFrameBuffer` release only due frames.
  Fast-forward/rewind flush the queue immediately. On devices with smaller
  outputLatency the delay shrinks automatically.
- **Phone measurements (`phone_controls.mjs`, 24 samples over 3 s of
  Gambatte):** `avgAheadMs=62.5`, `maxAheadMs=105`,
  `avgOutputLatencyMs=191.7`, `avgPipelineMs=254.2`,
  `avgVideoDelayMs=234.2`, residual `pipeline - videoDelay = 20 ms`
  (≈ one display frame), audio drops `0`, underruns after warm-up `+1`
  (2 -> 3; 2 during initial buffering; other runs measured 53-78 ms average
  lead / 245-270 ms pipeline with +0 underruns after warm-up). The transport
  test also held fast-forward, rewind and rotation on the same session.
- **Desktop headless (`transport_flow.mjs`):** outputLatency 42 ms,
  average lead 43-59 ms (old policy 70-160 ms), pipeline 85-101 ms, video
  delay ≈ pipeline-20 ms (65-81 ms), drops 0, underruns 0-1.
- Phone audio limitation: A/V are aligned within the 20 ms allowance, but
  touch-to-visible/audible response still includes the 192 ms device output
  path on this model; a shorter hardware path would need a native wrapper or
  a different device.

### Hold-to-rewind and hold-to-fast-forward transport

- `TouchLayout` adds `rewind`, `pause` (MENU), `fast_forward` to every
  system in a top dock: portrait order Rebobinar | Menú | Avance rápido
  (123x52 each at 411 px, centered; SNES/GBA shoulders move to a separate
  row 12 px below), landscape order centered between shoulders (100x48 at
  817x327) or a second row on narrow safe widths. Labels shrink to fit
  (`REBOBINAR`, `MENÚ`, `AV. RÁPIDO`, `SEL`, `INICIO`). Measured minimum gap
  from transport to D-pad/face: 37 px portrait, 130 px landscape (phone);
  all controls >=44/48 px, no overlaps, inside the window.
- Hold **Avance rápido**: 4x emulation while held, audio cleared; phone
  measured ~244-250 emulated fps; release returns to 1x. Hold **Rebobinar**:
  after a 180 ms accidental-tap guard, the worker restores keyframes
  backwards every ~70 ms (one frame rendered per restore so the screen
  visibly scrubs), timeline continues to update; release trims newer
  keyframes, clears audio and resumes forward (phone test: 595 -> 544
  frames mid-hold, entries 20 -> 14 trimmed, 394 -> 437 resumed frames).
  Short quick taps (<180 ms) do nothing. Opening pause/background/focus loss
  cancels held transport.
- **Portrait + landscape non-overlap fix (follow-up request):** initial phone
  screenshots showed the transport row drawn over the bottom of the Game Boy
  picture even though layout rects were below it. Cause: during idle
  gameplay the UI SubViewport is `UPDATE_DISABLED`; `TouchGamepad._rebuild_layout()`
  only called `queue_redraw()`, so the cached UI texture kept the buttons
  drawn with the early 4:3 fallback video band (308 px) after the real
  10:9/3:2 frame arrived (`video_rect` 370 px). `TouchGamepad._mark_dirty()`
  now requests an App UI redraw (`_request_ui_redraw`) on every layout/state
  or locale change, so drawn positions match input hit rects (debug exposes
  `touchpad_dirty_requests`; `transport_flow` asserts >0, and asserts every
  portrait control is below the video band).
  Landscape was redesigned the same way: `PlayerLayout.landscape_regions()`
  reserves a 54-56 px top strip (L/R shoulders, SEL/START, centered
  Rebobinar/Menú/Avance rápido dock) and 148-198 px left/right side panels
  (D-pad left, face cluster right); the game video fits only the centre rect
  between them (`video_rect` no longer fills full height: on the phone
  817x327 landscape it is 303.3x273 at x=256.8,y=54; desktop 914x411 4:3
  video fits the centre region). `TouchLayout` landscape tests now assert
  every button stays outside the video rect for all sizes/insets/scales, and
  phone/desktop UI tests assert no control overlaps the video in either
  orientation. Portrait transport dock: 123x52 buttons, 37 px gap to
  gameplay controls (phone controls start below y=378 video bottom);
  landscape: 100x48 transport buttons, 130-153 px gap to gameplay clusters,
  all controls inside the window.
- Player transport test `transport_flow.mjs` 27/27 (desktop) and
  `phone_controls.mjs` 41/41 (portrait + landscape non-overlap + Android
  back).

### GitHub Pages, public repo, licenses and corresponding source

- GitHub repo `Tsintsuni/Mimi-Nano` is public. Site:
  `https://tsintsuni.github.io/Mimi-Nano/` (orphan `gh-pages`, one commit
  per deploy, `.nojekyll`). Only `build/web` is published; `deploy_pages.ps1`
  verifies 0 ROM/archive/test/log files and all four core modules present.
- `LICENSE` GPL-2.0; `THIRD_PARTY_NOTICES.md`; `web/licenses/` with
  GPL-2.0 (Nestopia), GPL-2.0 (Gambatte), Snes9x, MPL-2.0 (mGBA),
  Godot-COPYRIGHT, PressStart2P-OFL and libretro.h license; `web/licenses.html`
  is a public Spanish/English license page. `post_export.mjs` copies and
  precaches them; Settings -> Acerca de / licencias already lists license
  summaries.
- Each deploy runs `scripts/make_source_bundle.sh` (WSL) to archive the
  committed repo plus the four pinned/patched core source trees
  (`mimi-nano-source-<short>.tar.gz`, ~20 MB, no `.git`, ROMs or compiled
  cores) and publishes it at `/source/` with `version.json` (commit, short,
  source path). `scripts/deploy_pages.ps1` refuses dirty trees.
- Live Pages probe (desktop Edge, `pages_smoke` 11/11): html/manifest
  es-MX, SW scope `https://tsintsuni.github.io/Mimi-Nano/`, cache
  `Mimi Nano-sw-cache-1798515967|2474788` (35 precache entries, subpath
  URLs for engine and all cores), `licenses.html` + `licenses/GPL-2.0.txt`
  200, source archive 20,911,541 bytes 200, `version.json` matches deployed
  commit, offline reload renders Home from SW cache, 0 console errors.
- Phone install: opened `https://tsintsuni.github.io/Mimi-Nano/?mimi_test=1`
  in Chrome, tapped Home's INSTALAR APLICACIÓN (install CTA) -> Android
  "Instalar aplicación" dialog -> Instalar. New WebAPK
  `org.chromium.webapk.a51174e7cb6ba3df4_v2` (firstInstallTime
  2026-12-28 21:48:49), orange icon. Old tunnel WebAPKs
  `org.chromium.webapk.ae2d71fe349506625_v2` and
  `org.chromium.webapk.a53530f70f21586cc_v2` were uninstalled (unrelated
  `org.chromium.webapk.ae69aa23a06b303d6_v2` left untouched).
- Real library re-imported on the Pages origin through DocumentsUI
  (`MIMI_PHONE_URL=https://tsintsuni.github.io/Mimi-Nano`, 103 zips staged in
  `/sdcard/Download/MimiNano/roms/<Folder>/`): 103/103 (NES 10, SNES 22,
  Game Boy 32 = 21 GB + 11 GBC, GBA 39), 0 import errors. Import helper now
  deduplicates uiautomator duplicate rows, settles the folder-open animation,
  retries vanished rows, and falls back to DocumentsUI search (literal
  substring query from the longest filename phrase) when scrolling flakes;
  `MIMI_IMPORT_SINGLE=0/1` can force batch/single modes.

### Real 103-title boot matrix and final phone suites

- **All 103 real titles booted (`phone_roms.mjs`, Pages origin,
  `https://tsintsuni.github.io/Mimi-Nano`):** every single-ROM zip from
  `D:\ROM` was imported through DocumentsUI (NES 10, SNES 22, Game Boy 32 =
  21 GB + 11 GBC, GBA 39; 0 import errors) and launched through the
  Android-style Home (tap the system chip, tap a game tile), waited for
  `startup_state=1` + frames + audio, paused with the touch Menú button and
  exited via pause menu. **103/103 unique titles, 0 failures, 0 retries**
  (`PASS phone_roms: 8/8`, `build/screenshots/phone/roms_report.json`).
- **Installed WebAPK (`phone_installed.mjs` 51/51 on the Pages origin, commit `d2a5bf3`):**
  standalone window 411x817 portrait, `es_MX`, bottom nav, 103-title library,
  transport dock, audio pipeline 297 ms vs video delay 277 ms, rotation (standalone 817x383 landscape: video 365.6x329 at x=225.7,y=54,
  11 controls in the top strip + side panels with 0 overlaps), pause/exit,
  then airplane mode + cold start from the home-screen icon with all 103
  titles and an offline GBA (mGBA) launch; offline service worker cache 35
  entries (`Mimi Nano-sw-cache-1798524634|2485433`).
- **Full phone matrix (`phone_matrix.mjs` 149/149, default 30 s perf):**
  includes Synthetic GB/NES/SNES/GBA import via DocumentsUI, portrait and
  landscape controls/layout, audio/video pipeline, touch input reaching cores,
  pause/resume/wake lock, fast forward, background HOME auto-pause and resume,
  Settings (language switch, back), airplane-mode service-worker reload and
  offline play. Present/fps (worker/presented): Gambatte 59.7/55.9, mGBA
  59.7/57.1, Nestopia 60.1/55.2, Snes9x 60.1/55.5; 0 audio drops.
- **Responsive (`phone_responsive.mjs` 35/35):** portrait/landscape layouts,
  system cards (2x2 chips, 48 px high), home grid, keyboard, pause grid,
  rotation mid-game; landscape video in control-free centre region; no touch
  control overlaps the game video in either orientation.
- **Audio/video sync + transport (`phone_controls.mjs` 41/41):** recorded
  below; portrait audio pipeline 254 ms vs video delay 234 ms, residual 20 ms.

### Final desktop verification (current build)

`powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1` -> **ALL
SUITES PASSED**: `godot --import`; headless `run_tests` 304/304; Node core
smoke 4/4 (Gambatte, mGBA, Nestopia, Snes9x); `pwa_smoke` 32/32;
`slice_gb` 26/26; `library_flow` 46/46; `touch_flow` 26/26;
`android_polish` 35/35; `error_flows` 16/16; `stress` 10/10;
`media_settings` 11/11; `responsive_flow` 80/80; `touch_home` 33/33;
`transport_flow` 27/27; `core_matrix` 76/76. Phone: `phone_controls` 41/41,
`phone_responsive` 35/35, `phone_matrix` 149/149 (30 s perf per core),
`phone_shader` 12/12 landscape and 12/12 portrait, `phone_installed` 51/51,
`phone_roms` 103/103 unique titles (8/8 checks).


### Final Pages deployment (commit `d2a5bf3caca6`)

- Published `build/web` (44 files, 61,237,407 bytes, 0 ROM/archive/log files;
  all four core `.js`/`.wasm` modules present) to orphan `gh-pages` with
  corresponding source `/source/mimi-nano-source-d2a5bf3caca6.tar.gz` (20 MB
  compressed, repo tree + four pinned/patched core source trees).
- Live Pages probe (`pages_smoke` 11/11 on desktop Edge): es-MX html/manifest,
  SW scope `https://tsintsuni.github.io/Mimi-Nano/`, cache
  `Mimi Nano-sw-cache-1798524634|2485433` (35 precache entries, all subpath
  URLs), `version.json` matches `d2a5bf3caca6`, `licenses.html` +
  `licenses/GPL-2.0.txt` 200, source archive 20,929,183 bytes 200, offline
  reload renders Home, 0 console errors.
- Installed WebAPK updated to `d2a5bf3` and re-verified: `phone_installed`
  51/51, including portrait/landscape non-overlap and airplane-mode cold start
  with the 103-title library.


## Follow-up 36 - pure black system bars, gesture-first Settings, English Select/Start labels, Spanish README (2026-12-29)

- **Black PWA border:** `web/head_include.html`, `export_presets.cfg`,
  `web/offline.html`, `web/mimi.css` and `scripts/post_export.mjs` set
  `theme-color` / manifest `theme_color` to `#000000`; splash
  `background_color` remains `#12141c` and in-app orange accents are
  unchanged. Chrome's status bar followed the new meta immediately, but the
  WebAPK shell kept `rgba(255,138,43,1)` in its WebAPK metadata
  (`chrome://webapks` showed the old theme and its manual update stayed
  Pending), so the navigation bar remained orange. The old WebAPK
  (`org.chromium.webapk.a51174e7cb6ba3df4_v2`) was uninstalled and reinstalled
  from the Pages origin (`?mimi_test=1` -> Home INSTALAR APLICACI?N ->
  Android "Instalar" dialog) as
  `org.chromium.webapk.aa27dcb50f148b24c_v2` (firstInstallTime
  2026-12-29 10:26:26); the shared 103-title IndexedDB library survived.
  Verified on screenshots: portrait and landscape status/navigation bars are
  `[0,0,0]` (old build sampled `[255,138,43]` on the bottom/right bar).
  `pwa_smoke` 32/32 asserts meta `#000000`; `phone_installed` asserts
  `#000000`, splash `#12141c` and black-bar pixels in portrait and landscape.
- **Gesture-first Settings:** new pure `touch_gesture.gd` (tested headless),
  `touch_scroll.gd` touch layer, `option_picker_sheet.gd` bottom sheet and
  `edge_swipe_back.gd`. Applied to Settings, Manage Games, About/Licenses,
  Core Options (+ its panel/category/description), Controller Mapping (+ its
  profile picker) and Shaders (+ its panel). Dragging anywhere over a row
  scrolls with fling inertia and clamps at the ends; drags never activate or
  focus a row (pre-drag focus is restored), and emulated mouse events over the
  active list are suppressed so a clamped drag that returns to its start cannot
  press a row. Taps within 10 px slop activate; 2-option rows toggle directly;
  3+ option rows open a scrollable single-choice bottom sheet with 52-56 px
  rows, wrapped labels and a `> ` selected marker; one tap selects. Horizontal
  swipe on a value row steps values. Swiping right from the list's left edge
  backs out of Settings/sub-screens/overlays/pickers/modals; Android back
  closes the picker first. Settings rows are 56 px (48-52 in compact
  landscape), help text wraps to two 11 px lines in portrait/normal landscape
  (32/28 px band) and remains single-line in compact landscape. Keyboard,
  gamepad and mouse behavior is unchanged.
- **Select/Start labels:** `touch.select` = `SELECT` and `touch.start` =
  `START` in en and es_MX; `controls.action_select` = `Select` and
  `controls.action_start` = `Start` in both locales. Landscape Select/Start
  pills widened and meta labels shrink to 8 px if needed; `touchpad_buttons`
  debug entries now include the localized `label`.
- **README:** `README.md` fully translated to Spanish.
- **Desktop (commit `5b945aaa710f` detailed):**
  `powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1` ->
  **ALL SUITES PASSED**: `godot --import`; `run_tests` 373/373; core smoke
  4/4; `pwa_smoke` 32/32; `slice_gb` 26/26; `library_flow` 46/46;
  `touch_flow` 26/26; `android_polish` 35/35; `error_flows` 16/16;
  `stress` 10/10; `media_settings` 11/11; `settings_touch` 48/48;
  `responsive_flow` 80/80; `touch_home` 33/33; `transport_flow` 27/27;
  `core_matrix` 76/76. `settings_touch` covers drag-over-row fling without
  activation, clamped drag returning to start, direct 2-option toggle, 4-option
  bottom sheet selection + focus restore, horizontal value swipes, picker edge
  close, Manage Games drag/edge back, About edge back, Core Options edge back,
  Controller Mapping drag/picker/capture edges, Shader panel picker/edge and
  Settings edge back to Home.
- **Phone (moto g34 5G, Chrome 159, local build/web over adb reverse):**
  `phone_responsive` 42/42 (adds portrait Settings 56 px rows, 32 px help band,
  bottom-sheet picker screenshot/selection/restore, picker edge close, drag
  fling 184 px without toggling ui_sound, edge back to Home),
  `phone_controls` 43/43 (SELECT/START labels in portrait and landscape;
  audio lead avg 58 ms, output latency 191.7 ms, pipeline 249.7 ms, video delay
  229.7 ms, residual 20 ms, drops 0, underruns +1; FF 245 emu fps; rewind
  589 -> 545; portrait gap 37 px, landscape gap 153 px, video 303.3x273 at
  (256.8,54) in 817x327). `phone_installed` 58/58 on the Pages origin:
  WebAPK `org.chromium.webapk.aa27dcb50f148b24c_v2`, standalone 411x817,
  es_MX, 103-title library, portrait/landscape black status and navigation
  bars `[0,0,0]`, SELECT/START labels on the installed touch deck, Game Boy
  frames animating (39.61% pixel diff after retrying slow intro screens),
  landscape video 365.6x329 at (225.7,54), pause/exit, airplane mode cold
  start from the home-screen icon with all 103 titles and offline GBA play.
  Rotation left back to auto (`accelerometer_rotation=1`), airplane off.
- **Pages deployment (commit `5b945aaa710f`):** `build/web` 44 files,
  61,290,152 bytes, 0 forbidden files; `version.json` matches
  `5b945aaa710f`; source archive
  `/source/mimi-nano-source-5b945aaa710f.tar.gz` 20,949,240 bytes HTTP 200;
  manifest theme `#000000`, background `#12141c`; live `phone_installed`
  58/58 and phone tests above run against the deployed build.

## Follow-up 37 - save backups and Flash Guard verification

- **Desktop:** `scripts\test_all.ps1` -> **ALL SUITES PASSED** after adding
  save backups and the real Flash Guard metric: `run_tests` 402/402 (incl.
  SaveBackup manifest/plan/merge and FlashGuard envelope checks),
  `flash_metric` 13/13, core smoke 4/4, `pwa_smoke` 32/32, `slice_gb` 26/26,
  `library_flow` 46/46, `touch_flow` 26/26, `android_polish` 35/35,
  `error_flows` 16/16, `stress` 10/10, `media_settings` 11/11,
  `settings_touch` 48/48, new `flash_guard` 23/23, new `save_backup` 46/46,
  `responsive_flow` 80/80, `touch_home` 33/33, `transport_flow` 27/27,
  `core_matrix` 76/76.
- **Phone (moto g34 5G, Chrome 159, local build/web over adb reverse):**
  `phone_responsive` 42/42 on the build with the new Flash protection and
  Export/Import saves rows (portrait rows >= 54 px, bottom-sheet option rows
  >= 52 px, gesture scrolling/edges unchanged). On-device Flash Guard check:
  the 3-option bottom sheet selected Fuerte/Estándar, real Game Boy palette
  frames produced luminance and dimmed exposure matching the App post-process
  (`0.4053` / `0.3378`), and Off stayed at 1.0/bypassed in desktop E2E.
  A real on-device tap (adb) exported
  `/sdcard/Download/MimiNano-Saves-20261229-1802.zip` (1,293,711 bytes);
  Chrome's download flow ignores CDP-synthetic touches for blob downloads,
  while real touches succeed. Selecting that downloaded ZIP in DocumentsUI
  opened the import preview (5 matched games, 2 replaced saves, 1 new state,
  4 replaced states), confirmation restored 2 saves + 5 states, and relaunching
  the game fed the restored battery save into the core with state slot 0
  present (phone feature verification 15/15).
- **Pages deployment (final commit `f4b84b5`):** `scripts\deploy_pages.ps1`
  exported the build (code commit `61e3fdb` plus verification notes),
  verified 0 forbidden files, published `https://tsintsuni.github.io/Mimi-Nano/`
  with `version.json` commit `f4b84b5cbe0a`,
  `/source/mimi-nano-source-f4b84b5cbe0a.tar.gz` and `flash_metric.js`
  (HTTP 200).

## Follow-up 38 - RTC, quick resume, latency modes, per-game options, library ZIP, rewind settings, es_MX core options, battery (2026-12-31)

### Desktop (headless Edge, final build/web)

- `scripts\test_all.ps1` on the final export (after the stats-counter
  rebuild and re-export): exit 0, **ALL SUITES PASSED** - every suite listed in
  the "Full desktop sweep" bullet below, including `features_flow` 58/58 and
  `library_portability` 40/40.
- `node tests/web/node/rtc_test.mjs`: 6/6. Synthetic MBC3+TIMER cartridge
  (`synthetic_gb_rtc.gb`, header 0x147 = 0x10) exposes RTC on Gambatte (8 B)
  and mGBA (48 B); write/read/persist round-trip holds after 20 frames; the
  plain GB ROM reports 0 B and rejects RTC access.
- `features_flow.mjs` (58 checks): Settings rows Audio latency / Quick resume /
  Rebobinar / Detalle / Memoria / Exportar-Importar biblioteca; low_latency
  mode reports `video_delay_ms = 0` with `audio_pipeline_ms > 0`, sync mode
  delays video (41 ms measured in headless Edge) and `balanced` scales the
  delay factor 0.5 in the bridge; rewind settings reach the worker
  (`rewind_interval_frames` 60, `rewind_budget_bytes` 64 MiB, `rewind_enabled`
  false -> 0 keyframes); RTC bytes written in session 1 land in
  `user://saves/<id>.rtc` (8 B) and are restored into a freshly launched core
  after Continue; quick-resume sheet (Continue / Start fresh / Cancel, back
  guard, Cancel stays on Home, Start fresh deletes the snapshot); per-game
  core option precedence (game override `auto` wins over global `GBC` only for
  that game; other game starts from `disabled`); live panel shows es_MX label
  "Colorización GB"; save backup ZIP carries `saves/<id>.rtc` with `rtc_size`.
- Battery counters (snapshot `worker_tick_count` / `worker_log_poll_count`),
  measured while a Game Boy session played and then paused:
  - playing 1.6 s: 93 frames presented, **168 worker timer ticks** (~105/s;
    the old 1 ms `setTimeout(tick, 1)` poll woke ~1000 times/s), 3 log polls
    (~2/s);
  - paused (pause overlay open, 1.7 s window after settling): **0 worker
    timer ticks and 0 log polls** - the worker sleeps completely while paused;
  - `features_flow` asserts both (ticks track frame deadlines, pause deltas 0).
- Back guard: disabling the guard defers `history.back()` one tick and ignores
  its own popstate, fixing a stale back request that could pause a game right
  after closing the Home sheet; `touch_home`, `android_polish`, `stress`,
  `features_flow` all pass.
- Full desktop sweep: `run_tests.gd` **471 checks, 0 failed** (new checks for
  rewind/latency/quick-resume config validation, per-game option precedence,
  es_MX table completeness for all four cores, SaveBackup RTC entries,
  LibraryBackup manifest/plan, resume file handling); `rtc_test` 6/6;
  `flash_metric` 13/13; core smoke 4/4 (run_all); `pwa_smoke` 32/32;
  `slice_gb` 26/26; `library_flow` 46/46; `touch_flow` 26/26;
  `android_polish` 35/35; `error_flows` 16/16; `stress` 10/10;
  `media_settings` 11/11; `settings_touch` 48/48; `flash_guard` 23/23;
  `save_backup` 46/46; `responsive_flow` 80/80; `touch_home` 33/33;
  `transport_flow` 27/27; `features_flow` 58/58; `library_portability` 40/40;
  `core_matrix` 76/76 (fixtures present).

### Real phone (moto g34 5G, Chrome 159, local build/web over adb reverse, landscape 817x327, dpr 1.75)

`node tests/e2e/phone_battery.mjs` - **12/12 checks passed**:

- Playback (default `sync` latency mode): `audio_mode=web_audio`,
  `audio_pipeline_ms=250`, `video_delay_ms=230` (A/V sync preserved).
- Playing / 3 s: 230 frames presented, 262 emulated frames, **442 worker
  timer ticks** (~147/s, tied to frame deadlines), 9 log polls (~3/s).
  Instantaneous Chrome CPU (two-sample `top -d 1`): ~150% total (renderer
  `sandboxed_process0` 106%, `privileged_process0` 33%, browser 11%).
- Paused via Android back key, 3 s window: **0 worker timer ticks, 0 log
  polls, 0 frames presented**; Chrome CPU ~137% total (renderer 83%,
  privileged 42%, browser 12%), battery 82% before/after (USB powered, short
  run - battery percentage is not a drain measurement).
- Resumed via back key / 2.5 s: 281 worker ticks and 139 frames -> the loop
  wakes up cleanly after resume.
- Quick resume on device: leaving the game through Menú -> Salir writes the
  snapshot (`resume_files=1`); tapping the tile opens the resume sheet
  (Continue button 761x52 CSS px, a real touch target); tapping Continue
  starts the game with `ui.resume_loaded = true`.
- Per-game/es_MX on device: live Core Options open with `scope=global` and a
  rendered scope row (Global / Este juego), first label
  "Colorización GB" under the default es_MX locale.
- **Battery interpretation:** the emulation worker itself consumes zero
  wakeups while paused (and ~7x fewer than the old 1 ms poll while playing).
  Chrome's renderer process still shows high CPU while paused because Godot's
  main loop keeps drawing the WebGL canvas and the pause overlay at display
  rate (Player `needs_continuous_ui_redraw()` is true while a modal is open);
  measured with CDP attached, which adds its own overhead. Redrawing modal
  overlays on demand (UPDATE_ONCE on input/state change instead of
  UPDATE_ALWAYS) is the remaining battery optimisation left for a future
  follow-up; it was not changed here because the overlay widgets rely on
  continuous repaint for focus/scroll feedback.

## Follow-up 39 - on-demand UI redraws and cheats on the moto g34 (2026-12-31)

Build: final Follow-up 39 export (`build/web`, cores rebuilt with the
`mimi_core_cheat_*` exports, emsdk 3.1.46). Commands: `adb reverse tcp:8060
tcp:8060`, `adb forward tcp:9222 localabstract:chrome_devtools_remote`,
`node tests/e2e/phone_battery.mjs`, `node tests/e2e/phone_cheats.mjs`
(817x327 CSS landscape browser, DPR 1.75; suites call `ensureLandscape()`).

- **On-demand UI redraw (`phone_battery.mjs` 19/19):**
  - Home idle (2.2 s): `ui_once_count` delta **0**, `ui_continuous=false`,
    `ui_continuous_frames` delta 0; Chrome CPU (CDP attached) ~118%.
  - Playing (3 s, Gambatte synthetic GB): 468 worker ticks / 239 frames,
    9 log polls, **0 UI redraws** (`ui_once=0`, `ui_continuous=false`,
    `ui_update_mode=0`); Chrome CPU ~139%.
  - Playing idle after the 360-frame onboarding hint (2.5 s): `ui_once=0`,
    `ui_update_mode=0` (SubViewport `UPDATE_DISABLED`); Chrome CPU ~144%
    (two-sample `top -d 1`: sandboxed renderer ~95%, privileged/GPU ~35%,
    browser ~14%).
  - Paused via Android back (3 s): **0 worker ticks, 0 log polls, 0 frames,
    0 UI redraws, 0 continuous frames**, `ui_update_mode=0`; Chrome CPU
    ~140% (renderer ~88%, privileged ~38%, browser ~14%), battery 86%.
  - **Measurement honesty:** the UI SubViewport stops rendering completely
    (Home/playing/paused `ui_once=0`), but Chrome's total CPU% did not drop
    measurably on this device: Godot's root WebGL canvas loop and the
    browser compositor still run every rAF while paused (same overhead noted
    in Follow-up 38). The UI layer saving is real (no UI render target pass),
    but a visible CPU drop would require pausing the root render loop too,
    which was out of scope and risky with WebGL buffer preservation.
- **Cheats on device (`phone_cheats.mjs` 18/18):**
  - Pause menu has the 9th `cheats` action ("Trucos") as a 354x53 touch
    target in 817x327 landscape; the panel shows es_MX copy (title "Trucos",
    buttons "Importar .cht" / "Añadir truco" / "Cerrar", rows like
    "Vidas: Sí"/"Vidas: No", actions >= 44 px and inside the window).
  - Android back layers: back #1 cancels the on-screen keyboard while the add
    dialog stays open; back #2 closes the dialog and keeps the Trucos panel;
    back #3 closes the panel to the pause menu; back #4 resumes.
  - Added a cheat via the on-screen keyboard (`Vidas`, `00A-001-0FF`) with
    CDP key events, saved, and the worker applied it live (`cheats_applied`
    0 -> 1 -> 0 -> 1 across row toggles; `cheats_supported=true`).
  - Real DocumentsUI import from `/sdcard/Download/MimiNano/phone_cheat.cht`
    pushed over USB and indexed by MediaStore: the cheats Import button opens
    the Android picker (switched to portrait while picking because
    DocumentsUI's landscape list hides rows from uiautomator), the search box
    finds `phone_cheat.cht`, selecting it adds 3 entries total (enabled +
    disabled from the file, one duplicate skipped), the worker reports 2
    enabled codes, and touch Remove drops an entry.
  - Exit to Home (quick-resume snapshot), relaunch, Continue: the saved
    profile persists and the worker re-applies 2 enabled codes after the
    relaunch; reopening Trucos shows the persisted entries.
  - Screenshot: `build/screenshots/phone_cheats.png` (gitignored).
- **Note:** `phone_cheats.mjs` leaves no files on the device except the
  pushed `.cht` in `/sdcard/Download/MimiNano/` and restores auto-rotation at
  the end.
