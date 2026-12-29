#!/usr/bin/env bash
# Refresh the third-party license texts shipped with the PWA from the pinned
# core checkouts (WSL build tree) and the font license in this repository.
# Usage: bash scripts/refresh_licenses.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${MIMI_NANO_BUILD:-$HOME/mimi-nano-build}/src"
OUT="$REPO_ROOT/web/licenses"
mkdir -p "$OUT"

cp "$SRC/nestopia/COPYING" "$OUT/GPL-2.0.txt"
cp "$SRC/gambatte-libretro/COPYING" "$OUT/GPL-2.0-gambatte.txt"
cp "$SRC/snes9x/LICENSE" "$OUT/Snes9x.txt"
cp "$SRC/mgba/LICENSE" "$OUT/MPL-2.0.txt"
cp "$REPO_ROOT/assets/fonts/PressStart2P-OFL.txt" "$OUT/PressStart2P-OFL.txt"
cp "$REPO_ROOT/LICENSE" "$OUT/Mimi-Nano-GPL-2.0.txt"

# libretro.h license header (zlib-style permissive notice).
awk '/^\/\*!/{p=1} p{print} /\*\//{if(p) exit}' "$REPO_ROOT/native/web/libretro.h" > "$OUT/libretro.h-LICENSE.txt"

# Godot Engine notices embedded in index.js/index.wasm (MIT and third-party).
if [ -f "$REPO_ROOT/web/licenses/Godot-COPYRIGHT.txt" ]; then
	: # fetched separately (not part of a core checkout)
fi

echo "[licenses] wrote $(ls "$OUT" | wc -l) files to web/licenses"
