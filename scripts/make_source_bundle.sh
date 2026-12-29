#!/usr/bin/env bash
# Build the "corresponding source" archive for a deployed commit.
# Usage: bash scripts/make_source_bundle.sh [git-ref] [output-dir]
# Produces <output-dir>/mimi-nano-source-<short-sha>.tar.gz containing:
#   - the repo source at the commit (no build/, .godot/, node_modules/)
#   - the four patched core source trees that built the deployed WASM modules
# The archive is served from /source/ on the public Pages site and contains no
# ROMs or compiled core binaries.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REF="${1:-HEAD}"
OUT_DIR="${2:-$REPO_ROOT/build/source}"
BUILD_ROOT="${MIMI_NANO_BUILD:-$HOME/mimi-nano-build}"
SRC="$BUILD_ROOT/src"
SHORT="$(git -C "$REPO_ROOT" rev-parse --short=12 "$REF")"
FULL="$(git -C "$REPO_ROOT" rev-parse "$REF")"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/mimi-nano-$SHORT/cores" "$OUT_DIR"
echo "[source] archiving repo at $FULL"
git -C "$REPO_ROOT" archive --format=tar "$REF" | tar -xf - -C "$STAGE/mimi-nano-$SHORT"

for pair in "nestopia:nestopia" "snes9x:snes9x" "mgba:mgba" "gambatte:gambatte-libretro"; do
	id="${pair%%:*}"
	dir="${pair#*:}"
	[ -d "$SRC/$dir" ] || { echo "[source] ERROR: missing core checkout $SRC/$dir (run build_cores.sh deps)" >&2; exit 1; }
	echo "[source] copying core source $id ($dir)"
	mkdir -p "$STAGE/mimi-nano-$SHORT/cores/$id"
	tar -C "$SRC/$dir" --exclude=.git --exclude='*.o' --exclude='*.bc' --exclude='*.a' -cf - . | tar -xf - -C "$STAGE/mimi-nano-$SHORT/cores/$id"
done

cat > "$STAGE/mimi-nano-$SHORT/SOURCE_README.txt" <<EOF
Corresponding source for Mimi Nano deployed build
=================================================
Repository commit: $FULL

Contents:
  mimi-nano/         source tree of Mimi Nano at the deployed commit
                     (UI, web bridge/worker, native/web host shim, patches,
                     scripts, build docs, license texts)
  mimi-nano/cores/   complete patched sources of the four emulator cores
                     matching the deployed WASM modules:
                     nestopia, snes9x, mgba, gambatte-libretro

The core trees are the pinned commits in native/web/core_sources.json with
the patches in native/web/patches/ already applied. Build them with
scripts/build_cores.sh (Emscripten SDK 3.1.46) and the web export with
scripts/export_web.ps1. See docs/build.md and THIRD_PARTY_NOTICES.md.

No ROMs, BIOS files, save data, compiled core modules or build outputs are in
this archive.
EOF

NAME="mimi-nano-source-$SHORT.tar.gz"
tar -C "$STAGE" -czf "$OUT_DIR/$NAME" "mimi-nano-$SHORT"
cat > "$OUT_DIR/version.json" <<EOF
{"commit":"$FULL","short":"$SHORT","source":"source/$NAME"}
EOF
echo "[source] wrote $OUT_DIR/$NAME ($(du -h "$OUT_DIR/$NAME" | cut -f1))"
