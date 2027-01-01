#!/usr/bin/env bash
# Build the four Mimi Nano Emscripten core modules (our host shim + one core).
# Run inside WSL Ubuntu after installing emsdk 3.1.46 (see AGENTS.md section 4).
# Usage:
#   bash scripts/build_cores.sh deps             clone/pin/apply patches for all cores
#   bash scripts/build_cores.sh core <id>        build one cached core lib + link module
#   bash scripts/build_cores.sh all              build all four modules
#   bash scripts/build_cores.sh clean [id|all]   remove generated modules (and core objects)
# Outputs: <repo>/build/cores/<id>.js and <id>.wasm (gitignored).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_ROOT="${MIMI_NANO_BUILD:-$HOME/mimi-nano-build}"
SRC_DIR="$BUILD_ROOT/src"
OUT_DIR="$REPO_ROOT/build/cores"
SOURCES_JSON="$REPO_ROOT/native/web/core_sources.json"
PATCH_DIR="$REPO_ROOT/native/web/patches"
SHIM_DIR="$REPO_ROOT/native/web"
CORE_IDS="nestopia snes9x mgba gambatte"
EMSDK_ENV="${EMSDK_ENV:-$HOME/emsdk/emsdk_env.sh}"
CMAKE_BIN="${MIMI_CMAKE_BIN:-$HOME/tools/cmake-3.31.5-linux-x86_64/bin}"

log() { printf '[build_cores] %s\n' "$*"; }
die() { printf '[build_cores] ERROR: %s\n' "$*" >&2; exit 1; }

need_sdk() {
	if [ -f "$EMSDK_ENV" ]; then
		# shellcheck disable=SC1090
		source "$EMSDK_ENV" >/dev/null 2>&1 || true
	fi
	command -v em++ >/dev/null 2>&1 || die "em++ not found. Install emsdk 3.1.46 at ~/emsdk (see AGENTS.md 0.3)."
	local ver
	ver="$(emcc --version | head -n 1)"
	case "$ver" in
		*3.1.46*) ;;
		*) die "emsdk 3.1.46 required, found: $ver (pin is intentional; document any change in AGENTS.md)" ;;
	esac
}

json_field() {
	python3 - "$SOURCES_JSON" "$1" "$2" <<'PY'
import json
import sys
path, core_id, field = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "r", encoding="utf-8") as fh:
    data = json.load(fh)
for core in data["cores"]:
    if core["id"] == core_id:
        val = core.get(field, "")
        if isinstance(val, list):
            print("\n".join(val))
        else:
            print(val)
        sys.exit(0)
sys.exit(1)
PY
}

apply_patches() {
	local id="$1" target="$2"
	[ -d "$PATCH_DIR/$id" ] || return 0
	local patched=0
	for p in "$PATCH_DIR/$id"/*.patch; do
		[ -e "$p" ] || continue
		if (cd "$target" && git apply --reverse --check "$p" >/dev/null 2>&1); then
			log "$id: patch already applied: $(basename "$p")"
		elif (cd "$target" && git apply --check "$p" >/dev/null 2>&1); then
			log "$id: applying patch: $(basename "$p")"
			(cd "$target" && git apply "$p") || die "git apply failed for $p"
			patched=1
		else
			die "patch $p does not apply to $target (core tree dirty or wrong commit? run deps)"
		fi
	done
}

deps_core() {
	local id="$1"
	local dir repo commit
	dir="$(json_field "$id" dir)"
	repo="$(json_field "$id" repo)"
	commit="$(json_field "$id" commit)"
	[ -n "$dir" ] && [ -n "$repo" ] && [ -n "$commit" ] || die "core_sources.json missing fields for $id"
	mkdir -p "$SRC_DIR"
	local target="$SRC_DIR/$dir"
	if [ ! -d "$target/.git" ]; then
		log "cloning $id from $repo"
		git clone "$repo" "$target" || die "clone failed for $id"
	fi
	(
		cd "$target"
		if ! git cat-file -e "${commit}^{commit}" 2>/dev/null; then
			git fetch --depth 1 origin "$commit" >/dev/null 2>&1 || git fetch origin >/dev/null 2>&1 || die "fetch failed for $id"
		fi
		if ! git cat-file -e "${commit}^{commit}" 2>/dev/null; then
			die "commit $commit not found in $id after fetch"
		fi
		git reset --hard -q "$commit" || die "checkout $commit failed for $id"
	) || exit 1
	apply_patches "$id" "$target"
	log "$id deps ready at $commit ($target)"
}

link_module() {
	local id="$1" corelib="$2"
	mkdir -p "$OUT_DIR"
	local exported_functions='["_malloc","_free","_mimi_core_init","_mimi_core_deinit","_mimi_core_load_rom","_mimi_core_run","_mimi_core_reset","_mimi_core_cheat_reset","_mimi_core_cheat_set","_mimi_core_set_language","_mimi_core_set_target_refresh_rate","_mimi_core_set_button","_mimi_core_set_axis","_mimi_core_clear_input","_mimi_core_set_option","_mimi_core_get_option","_mimi_core_notify_options_changed","_mimi_core_get_options_json","_mimi_core_get_option_values_json","_mimi_core_get_info_json","_mimi_core_take_log_json","_mimi_core_frame_ptr","_mimi_core_frame_width","_mimi_core_frame_height","_mimi_core_frame_serial","_mimi_core_audio_ptr","_mimi_core_audio_frames","_mimi_core_audio_pushed_frames","_mimi_core_audio_dropped_frames","_mimi_core_audio_clear","_mimi_core_serialize_size","_mimi_core_serialize","_mimi_core_unserialize","_mimi_core_sram_size","_mimi_core_read_sram","_mimi_core_write_sram","_mimi_core_rtc_size","_mimi_core_read_rtc","_mimi_core_write_rtc"]'
	local runtime_methods='["ccall","cwrap","UTF8ToString","stringToUTF8","lengthBytesUTF8","FS"]'
	log "linking $id module -> $OUT_DIR/$id.js"
	em++ -std=c++17 -O2 \
		-I "$SHIM_DIR" \
		"$SHIM_DIR/web_host.cpp" "$corelib" \
		-o "$OUT_DIR/$id.js" \
		-sMODULARIZE=1 \
		-sEXPORT_NAME=createMimiCore \
		-sENVIRONMENT=web,worker,node \
		-sALLOW_MEMORY_GROWTH=1 \
		-sFORCE_FILESYSTEM=1 \
		-sINVOKE_RUN=0 \
		--no-entry \
		-sSTACK_SIZE=1048576 \
		-sINITIAL_MEMORY=33554432 \
		-sEXPORTED_FUNCTIONS="$exported_functions" \
		-sEXPORTED_RUNTIME_METHODS="$runtime_methods" || die "link failed for $id"
	[ -f "$OUT_DIR/$id.js" ] || die "missing output $OUT_DIR/$id.js"
	[ -f "$OUT_DIR/$id.wasm" ] || die "missing output $OUT_DIR/$id.wasm"
	# Emitted modules use the classic-script / CommonJS global export; keep
	# Node from treating them as ESM (the repo package.json has "type":"module").
	printf '{"type":"commonjs"}\n' > "$OUT_DIR/package.json"
	log "$id module: $OUT_DIR/$id.js ($(stat -c%s "$OUT_DIR/$id.js") bytes), $OUT_DIR/$id.wasm ($(stat -c%s "$OUT_DIR/$id.wasm") bytes)"
}

build_one() {
	local id="$1"
	need_sdk
	deps_core "$id"
	build_core_lib "$id"
	# Keep the resolved library path: build_core_lib sets CORELIB_RESULT.
	link_module "$id" "$CORELIB_RESULT"
}

CORELIB_RESULT=""
build_core_lib() {
	local id="$1"
	local dir target corelib
	dir="$(json_field "$id" dir)"
	target="$SRC_DIR/$dir"
	[ -d "$target" ] || die "$id source missing; run: bash scripts/build_cores.sh deps"
	case "$id" in
		nestopia)
			corelib="$target/libretro/nestopia_libretro_emscripten.bc"
			log "building nestopia core library"
			( cd "$target/libretro" && emmake make -f Makefile platform=emscripten -j"$(nproc)" ) || die "nestopia make failed"
			;;
		snes9x)
			corelib="$target/libretro/snes9x_libretro_emscripten.bc"
			log "building snes9x core library"
			( cd "$target/libretro" && emmake make -f Makefile platform=emscripten -j"$(nproc)" ) || die "snes9x make failed"
			;;
		gambatte)
			corelib="$target/gambatte_libretro_emscripten.bc"
			log "building gambatte core library"
			( cd "$target" && emmake make -f Makefile.libretro platform=emscripten -j"$(nproc)" ) || die "gambatte make failed"
			;;
		mgba)
			export PATH="$CMAKE_BIN:$PATH"
			command -v cmake >/dev/null 2>&1 || die "cmake not found (expected at $CMAKE_BIN)"
			local cbuild="$BUILD_ROOT/build/mgba"
			mkdir -p "$cbuild"
			log "configuring mgba with emcmake cmake"
			(
				cd "$cbuild"
				emcmake cmake "$target" \
					-DCMAKE_BUILD_TYPE=Release \
					-DBUILD_LIBRETRO=ON \
					-DLIBRETRO_STATIC=ON \
					-DSKIP_LIBRARY=ON \
					-DBUILD_QT=OFF -DBUILD_SDL=OFF \
					-DBUILD_PERF=OFF -DBUILD_TEST=OFF -DBUILD_SUITE=OFF -DBUILD_CINEMA=OFF \
					-DBUILD_HEADLESS=OFF -DBUILD_EXAMPLE=OFF -DBUILD_PYTHON=OFF -DBUILD_MAINTAINER_TOOLS=OFF \
					-DUSE_LUA=OFF -DUSE_ELF=OFF -DUSE_FFMPEG=OFF -DUSE_ZLIB=OFF -DUSE_PNG=OFF \
					-DUSE_SQLITE3=OFF -DUSE_JSON_C=OFF -DUSE_FREETYPE=OFF -DUSE_DISCORD_RPC=OFF \
					-DM_CORE_GBA=ON -DM_CORE_GB=ON \
					-DENABLE_SCRIPTING=OFF -DENABLE_DEBUGGERS=OFF
				emmake make -j"$(nproc)" mgba_libretro
			) || die "mgba cmake build failed"
			corelib="$(find "$cbuild" -name "*_libretro*.bc" -o -name "*_libretro*.a" | head -n 1)"
			[ -n "$corelib" ] || die "mgba core library not found under $cbuild"
			;;
		*)
			die "unknown core id: $id (expected one of: $CORE_IDS)"
			;;
	esac
	[ -f "$corelib" ] || die "$id core library missing after build: $corelib"
	CORELIB_RESULT="$corelib"
	log "$id core library: $corelib ($(stat -c%s "$corelib") bytes)"
}

cmd="${1:-all}"
shift || true
case "$cmd" in
	deps)
		for id in $CORE_IDS; do deps_core "$id"; done
		;;
	core)
		[ $# -ge 1 ] || die "usage: build_cores.sh core <id>"
		build_one "$1"
		;;
	all)
		for id in $CORE_IDS; do build_one "$id"; done
		;;
	clean)
		target="${1:-all}"
		if [ "$target" = "all" ]; then
			rm -f "$OUT_DIR"/*.js "$OUT_DIR"/*.wasm "$OUT_DIR"/*.map
			for id in $CORE_IDS; do
				dir="$(json_field "$id" dir)"
				method="$(json_field "$id" method)"
				if [ "$method" = "make" ] && [ -d "$SRC_DIR/$dir" ]; then
					case "$id" in
						nestopia) ( cd "$SRC_DIR/$dir/libretro" && emmake make -f Makefile clean >/dev/null 2>&1 || true ) ;;
						snes9x) ( cd "$SRC_DIR/$dir/libretro" && emmake make -f Makefile clean >/dev/null 2>&1 || true ) ;;
						gambatte) ( cd "$SRC_DIR/$dir" && emmake make -f Makefile.libretro clean >/dev/null 2>&1 || true ) ;;
					esac
				fi
			done
			rm -rf "$BUILD_ROOT/build/mgba"
		else
			rm -f "$OUT_DIR/$target.js" "$OUT_DIR/$target.wasm" "$OUT_DIR/$target.wasm.map"
			if [ "$target" = "mgba" ]; then rm -rf "$BUILD_ROOT/build/mgba"; fi
		fi
		log "clean done ($target)"
		;;
	-h|--help|help)
		sed -n '1,12p' "$0"
		;;
	*)
		die "unknown command: $cmd (use deps|core <id>|all|clean [id|all])"
		;;
esac
