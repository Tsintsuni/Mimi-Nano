# Third-Party Notices

Mimi Nano is free software distributed under the GNU General Public License
version 2 (see `LICENSE`). It is built on the following third-party components;
their license texts are in `web/licenses/` and are published with the web app
at `/licenses/`.

Mimi Nano is not affiliated with or endorsed by the upstream projects or
rights holders below.

## Emulator cores

The deployed PWA embeds these four cores compiled to WebAssembly from the
exact commits pinned in `native/web/core_sources.json`:

| Core | System | Upstream | Commit | License | Local patch |
| --- | --- | --- | --- | --- | --- |
| Nestopia (libretro) | NES | https://github.com/libretro/nestopia | `f7f5868259ded630f4d6a6cb5837d11425b37864` | GPL-2.0 (`GPL-2.0.txt`) | `native/web/patches/nestopia/0001-emscripten-platform.patch` |
| Snes9x (libretro) | SNES | https://github.com/libretro/snes9x | `af870e0e46e02c64818d02db221040cc06d4aafc` | Snes9x license (`Snes9x.txt`) | `native/web/patches/snes9x/0001-emscripten-libretro-common.patch` |
| mGBA (libretro) | Game Boy Advance | https://github.com/libretro/mgba | `0756cfb071bf1031b60777cfa02efa360a015c32` | MPL-2.0 (`MPL-2.0.txt`) | `native/web/patches/mgba/0001-emscripten-no-pthreads.patch` |
| Gambatte (libretro) | Game Boy / Game Boy Color | https://github.com/libretro/gambatte-libretro | `5ab5012179b54dd2f8c142f324d3e714c98cecac` | GPL-2.0 (`GPL-2.0-gambatte.txt`) | `native/web/patches/gambatte/0001-emscripten-libretro-common.patch` |

mGBA's MPL-2.0 is compatible with GPL-2.0 under MPL-2.0 section 3.3 (secondary
license). The Snes9x license permits free redistribution and requires its
copyright notice to accompany binary distributions.

## Corresponding source

The complete source code for the deployed build is available:

- Source repository: https://github.com/Tsintsuni/Mimi-Nano
- The deployed commit hash is printed in `version.json` at the site root.
- The four patched core source trees matching the deployed WASM modules are
  available in the `source/` directory of the deployed site and in the
  matching GitHub release, together with `native/web/`, `web/`, `scripts/`,
  `project.godot`, `export_presets.cfg` and the build instructions in
  `docs/build.md`.

Build the deployed modules with `scripts/build_cores.sh all` (Emscripten SDK
3.1.46) and the site with `scripts/export_web.ps1`.

## Engine, runtime and assets

| Component | License | Notes |
| --- | --- | --- |
| Godot Engine 4.8 (web export runtime in `index.js`/`index.wasm`) | MIT and third-party notices in `Godot-COPYRIGHT.txt` | https://godotengine.org |
| Emscripten runtime (linked into core modules) | MIT / University of Illinois NCSA | https://emscripten.org |
| libretro API header (`native/web/libretro.h`) | zlib-style permissive (`libretro.h-LICENSE.txt`) | https://www.libretro.com |
| Press Start 2P font | SIL Open Font License 1.1 (`PressStart2P-OFL.txt`) | The Press Start 2P Project Authors |

## JavaScript development dependency (not shipped)

- `playwright-core` (Apache-2.0) is used only by the local test scripts.

## ROMs, saves and box art

No ROMs, BIOS/firmware, saves, screenshots of copyrighted games, core sources
or compiled core binaries are committed to this repository or served by the
public PWA. Games are imported into the browser's local IndexedDB by the user.
