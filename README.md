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

- Touch-first UI for phones (480x270 pixel canvas, Press Start 2P, orange
  Picotron palette), English and Mexican Spanish (`es_MX`) live switching.
- Per-system on-screen gamepad (multi-touch, D-pad sliding, haptics, MENU
  pause, opacity/scale/safe-area aware, auto/on/off) plus keyboard and
  gamepad support with per-core remapping.
- Home tabs SYSTEMS / RECENT / FAVORITES, add games via the Android file
  picker (multiple files and ZIPs), manage/delete games, storage usage.
- Per-game SRAM, 4 save-state slots with thumbnails, rewind carousel with
  captured keyframes, live per-core options (cached definitions), stackable
  WebGL shaders (default "No shaders"), Flash Guard bypass.
- PWA: offline app shell + cores via service worker (one online visit is
  enough), install prompt row, update row when a new build waits, Android
  back-gesture guard (pauses/resumes, closes overlays), auto-pause + wake lock
  handling on backgrounding, airplane-mode play from IndexedDB.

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

## Install on an Android phone (dev server over USB)

`http://localhost` is a secure context, so the service worker, IndexedDB and
Web Audio all work over `adb reverse`:

```powershell
$adb = "C:\Users\Laptop\AppData\Local\Android\Sdk\platform-tools\adb.exe"
node scripts/serve.mjs 8060 build/web          # keep running
& $adb reverse tcp:8060 tcp:8060
& $adb shell am start -a android.intent.action.VIEW -d "http://localhost:8060/" com.android.chrome
```

Rotate to landscape, unlock the phone and use Chrome's menu -> "Add to Home
screen" for a standalone shortcut. A full WebAPK install (no browser bars)
requires a reachable HTTPS origin; ask the user before exposing any tunnel or
public host (storage is origin-scoped: switching origins loses the imported
library). See `docs/android-test.md`.

## Tests

```powershell
# headless models/config/i18n/touch layout
& "E:\Godot\Godot_v4.8-stable_win64_console.exe" --headless --path . -s tests/run_tests.gd
# Node core smoke tests + browser E2E + optional real-phone matrix
powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1
powershell -ExecutionPolicy Bypass -File scripts\test_all.ps1 -Phone   # needs adb forward/reverse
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
- In browser mode with the Chrome toolbars visible, the page is very wide
  (about 3:1); the default `pixel` screen size uses a crisp 2x integer canvas
  (about 75% of the page height). Installed/fullscreen or SCREEN SIZE = Fill
  uses more of the screen.
- Build scripts assume the development machine paths listed in `AGENTS.md`
  (Godot at `E:\Godot`, Emscripten in WSL Ubuntu).
- **Licenses:** Nestopia and Gambatte are GPL-2.0, Snes9x uses the Snes9x
  license and mGBA is MPL-2.0. Local personal use and local test servers are
  fine; review `docs/third_party.md` before distributing a hosted build or
  binaries.
