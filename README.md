# Mimi Nano

An installable Progressive Web App (PWA) libretro frontend for Android Chrome
and desktop Chromium, built with Godot 4.8 Web export (single-threaded, GL
Compatibility / WebGL2, no SharedArrayBuffer/COOP/COEP, no GDExtension) and
single-threaded Emscripten core modules running in a Web Worker.

Supported systems and cores (the only four):

| System | Core | Module id | Extensions |
| --- | --- | --- | --- |
| Game Boy / Game Boy Color | Gambatte | `gambatte` | `.gb`, `.gbc` |
| Game Boy Advance | mGBA | `mgba` | `.gba` |
| NES | Nestopia | `nestopia` | `.nes`, `.unf` |
| SNES | Snes9x (modern) | `snes9x` | `.sfc`, `.smc` |

Zipped (`.zip`) single-ROM imports work too. All ROM data stays on the device
(IndexedDB); nothing is uploaded anywhere.

## Features

- Responsive touch-first UI that fills the phone window in portrait and
  landscape (CSS-pixel logical canvas, safe-area insets, Press Start 2P,
  orange Picotron palette, >= 48 CSS px primary targets). Mexican Spanish
  (`es_MX`) is the default UI language; English is one tap away in Settings.
- Android-style touch Home: one compact top bar (Buscar / Agregar / Ajustes),
  bottom navigation tabs (Sistemas / Recientes / Favoritos), a 2x2 system
  chip grid, and a continuously scrollable cover grid with fling/inertia.
  Single tap any game tile to launch it directly; drag vertically to browse;
  swipe horizontally to change tabs; hold a tile for a bottom action sheet
  (Jugar / Añadir o quitar de favoritos / Cancelar). Android/browser back
  closes the sheet/search or returns to Sistemas without leaving the app.
- Orange checkerboard PWA icon (`icon.svg`) rasterized by
  `scripts/make_icons.py` into the manifest icon set (144/192/512 + maskable)
  and installed as a standalone WebAPK on Android (orientation `any`,
  orange theme/status bar).
- Per-system on-screen gamepad (multi-touch, D-pad sliding, haptics,
  opacity/scale/safe-area aware, auto/on/off) that never covers the game
  picture: portrait shows the video at the top with all controls in a deck
  below it; landscape reserves a top transport strip (shoulders, Select/Start,
  centered Rebobinar/Menú/Avance rápido) and left/right panels for the D-pad
  and face buttons, with the video aspect-fit in the control-free centre.
  Hold **Rebobinar** to scrub backwards continuously through captured
  keyframes (release resumes from that point), tap **Menú** for pause, hold
  **Avance rápido** for 4x speed (audio muted). Transport controls stay
  >=36 px away from D-pad/face; short accidental taps are ignored. Keyboard
  and gamepad support with per-core remapping.
- Audio/video sync: PCM chunks are scheduled with a small adaptive lookahead
  (`interactive` AudioContext) and, when the device reports a deep output
  latency (moto g34: ~192 ms), the matching game frames are held so picture
  and sound reach the user together instead of letting audio trail by
  150-300 ms. Underruns self-heal with a small adaptive cushion.
- Home tabs SYSTEMS / RECENT / FAVORITES, add games via the Android file
  picker (multiple files and ZIPs), manage/delete games, storage usage.
- Per-game SRAM, 4 save-state slots with thumbnails, rewind carousel with
  captured keyframes, live per-core options (cached definitions), stackable
  WebGL shaders (default "No shaders"), Flash Guard bypass.
- PWA: offline app shell + cores via service worker (one online visit is
  enough), orange launcher icon, Home/Settings INSTALL APP prompt, update row
  when a new build waits, Android back-gesture guard (pauses/resumes, closes
  overlays), auto-pause + wake lock handling on backgrounding, airplane-mode
  cold start from the home-screen icon with the IndexedDB library intact and
  games playable offline.

## Quick start (desktop)

```powershell
# one-time: core modules (WSL Ubuntu + emsdk 3.1.46) - see docs/build.md
wsl -d Ubuntu -- bash -lc "cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all"
# export Web/PWA build into build/web
powershell -ExecutionPolicy Bypass -File scripts/export_web.ps1
# serve locally
node scripts/serve.mjs 8060 build/web
# open http://localhost:8060/  (?mimi_debug=1 = developer overlay)
```

## Install from GitHub Pages (public repository + public PWA)

The repository is public and its static PWA is published at:

**https://tsintsuni.github.io/Mimi-Nano/**

`scripts/deploy_pages.ps1` runs the web export, builds the corresponding-source
archive (repo source + the four pinned/patched core trees), verifies that
`build/web` contains no ROMs/archives/tests, and force-pushes only the static
site to an orphan `gh-pages` branch (one deploy commit, `.nojekyll`,
`licenses/`, `licenses.html`, `version.json`, `source/`). The app itself never
uploads or serves ROMs. Install from Chrome on Android (Home's INSTALAR
APLICACIÓN button or Chrome menu → Instalar aplicación), then import ROMs
once on that HTTPS origin; later updates keep the IndexedDB library.

```powershell
powershell -ExecutionPolicy Bypass -File scripts\deploy_pages.ps1
```

Licensing: Mimi Nano is GPL-2.0 (`LICENSE`); third-party notices and license
texts are in `THIRD_PARTY_NOTICES.md` and `/licenses/` on the site, and the
exact corresponding source for each deployed build is in `/source/` (also
referenced from `version.json`).

## Install on an Android phone (dev server over USB)

`http://localhost` is a secure context, so the service worker, IndexedDB and
Web Audio all work over `adb reverse`:

```powershell
$adb = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
node scripts/serve.mjs 8060 build/web          # keep running
& $adb reverse tcp:8060 tcp:8060
& $adb shell am start -a android.intent.action.VIEW -d "http://localhost:8060/" com.android.chrome
```

The UI fills the browser window in both orientations (no letterboxed
480x270 canvas). A full WebAPK install (home-screen icon, standalone window,
status bar theme color) requires a reachable HTTPS origin; `localhost` only
shows the browser tab. For testing, a temporary HTTPS tunnel may expose only
the static PWA in `build/web` (never ROMs - ROMs stay on the phone and are
imported through the Android file picker on the HTTPS origin). Storage is
origin-scoped: ROMs imported on one origin are not visible on another,
so import the library on the origin you install from. Once the first online
load has installed the service worker, the installed app launches and plays
offline (airplane mode) from the home-screen icon. See `docs/android-test.md`.

## Tests

```powershell
# headless models/config/i18n/touch layout
& "E:\Godot\Godot_v4.8-stable_win64_console.exe" --headless --path . -s tests/run_tests.gd
# Node core smoke tests + browser E2E + optional real-phone matrix
powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1
powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1 -Phone   # needs adb forward/reverse
# real-phone suites (see docs/android-test.md):
#   phone_matrix.mjs (fixtures, 30 s perf), phone_responsive.mjs (portrait/
#   landscape/rotation), phone_shader.mjs (landscape or MIMI_PHONE_ORIENTATION),
#   phone_controls.mjs (new Android Home gestures, audio sync metrics,
#   hold-to-rewind/fast-forward on real touch), phone_import_roms.mjs
#   (D:\ROM library through the picker), phone_roms.mjs (boot every imported
#   title), phone_installed.mjs (WebAPK from the home-screen icon + offline)
```

Individual suites and fixture notes are in `docs/build.md` and
`docs/core-matrix.md`; the real-device results and performance numbers are in
`docs/android-test.md`.

## Documentation

- `AGENTS.md` - rules, contracts, architecture invariants for contributors.
- `PLAN.md` - phased build checklist and progress log.
- `docs/architecture.md` - runtime design: bridge API, worker protocol, storage.
- `docs/build.md` - toolchain, core builds, export, tests.
- `docs/android-test.md` - moto g34 5G setup, checklist, results, perf numbers.
- `docs/core-matrix.md` - per-core test results on desktop and phone.
- `docs/third_party.md` - licenses and origin of every third-party component.
- `docs/QUESTIONS.md` - open questions / user decisions needed.

## Limitations

- Single-threaded WebAssembly; no SharedArrayBuffer, COOP/COEP not required.
- Software video only; four cores only (no N64/PS1/PSP/DS/etc.); no box art,
  cheats, firmware, core downloads, folders or online services.
- Core option labels/descriptions come from the cores themselves (English).
- Responsive UI: the Godot canvas renders at the fitted physical window
  resolution with CSS-pixel logical coordinates; typography is 12/11/16 px
  Press Start 2P, buttons/rows are 48 px and the touch deck scales per
  orientation. Browser-mode Chrome toolbars still reduce the height of a
  normal tab, but the UI uses the whole page (installed/fullscreen uses the
  whole screen).
- Build scripts assume the development machine paths listed in `AGENTS.md`
  (Godot at `E:\Godot`, Emscripten in WSL Ubuntu).
- **Licenses:** Mimi Nano is distributed under GPL-2.0. Nestopia and
  Gambatte are GPL-2.0, Snes9x uses the Snes9x license and mGBA is MPL-2.0;
  all notices/texts ship in `THIRD_PARTY_NOTICES.md` and `/licenses/`, and
  the corresponding source archive of each Pages deployment is served from
  `/source/` (see `docs/third_party.md`). No ROMs, BIOS, saves or compiled
  cores are committed to the repository.
- **Android audio latency:** Chrome on the moto g34 reports
  `AudioContext.outputLatency` ≈ 192 ms for active output (device/hardware
  path, independent of `latencyHint`). The frontend cannot make sound leave
  the speaker sooner; it delays the matching video frames by the measured
  pipeline minus one display allowance so gameplay and sound stay in sync.
  On devices with lower output latency the video delay shrinks automatically.
