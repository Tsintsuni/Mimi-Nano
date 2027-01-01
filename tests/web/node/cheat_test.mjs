#!/usr/bin/env node
// Cheat C API test (Node): the rebuilt modules export mimi_core_cheat_reset and
// mimi_core_cheat_set; applying/clearing codes does not crash or stop frames on
// Gambatte and mGBA (the two cores that run the synthetic GB fixture).
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");
const coresDir = path.join(projectRoot, "build", "cores");
const romPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb_rtc.gb");
const require = createRequire(import.meta.url);

let passed = 0;
let failed = 0;
function check(cond, msg) {
	if (cond) {
		passed++;
		console.log("  ok " + msg);
	} else {
		failed++;
		console.log("  FAIL " + msg);
	}
}

async function testCore(coreId) {
	const jsPath = path.join(coresDir, coreId + ".js");
	const wasmPath = path.join(coresDir, coreId + ".wasm");
	check(fs.existsSync(jsPath) && fs.existsSync(wasmPath), coreId + " module present");
	if (!fs.existsSync(jsPath) || !fs.existsSync(wasmPath) || !fs.existsSync(romPath)) return;
	const factory = require(jsPath);
	const M = await factory({
		locateFile: (p) => path.join(coresDir, p),
		print: () => {},
		printErr: () => {}
	});
	const rom = fs.readFileSync(romPath);
	const romPtr = M._malloc(rom.length);
	M.HEAPU8.set(rom, romPtr);
	check(M._mimi_core_init() === 1, coreId + " init ok");
	const loadOk = M.ccall("mimi_core_load_rom", "number", ["number", "number", "string"], [romPtr, rom.length, "gb"]);
	M._free(romPtr);
	check(loadOk === 1, coreId + " synthetic GB loaded");
	check(typeof M._mimi_core_cheat_reset === "function" && typeof M._mimi_core_cheat_set === "function", coreId + " exports cheat_reset and cheat_set");
	if (typeof M._mimi_core_cheat_set !== "function") { M._mimi_core_deinit(); return; }
	const setCheat = M.cwrap("mimi_core_cheat_set", null, ["number", "number", "string"]);
	for (let i = 0; i < 20; i++) M._mimi_core_run();
	const serialBefore = M._mimi_core_frame_serial() >>> 0;
	M._mimi_core_cheat_reset();
	setCheat(0, 1, "00A-001-0FF");
	setCheat(1, 1, "010A12C0");
	setCheat(2, 0, "");
	check(true, coreId + " applied Game Genie + GameShark codes and empty code without throwing");
	for (let i = 0; i < 40; i++) M._mimi_core_run();
	const serialAfter = M._mimi_core_frame_serial() >>> 0;
	check(serialAfter > serialBefore, coreId + " keeps producing frames with cheats active (" + serialBefore + " -> " + serialAfter + ")");
	M._mimi_core_cheat_reset();
	setCheat(0, 1, "01A-002-0FF\n02A-003-0FF");
	for (let i = 0; i < 20; i++) M._mimi_core_run();
	const serialReset = M._mimi_core_frame_serial() >>> 0;
	check(serialReset > serialAfter, coreId + " runs after reset + multi-line code");
	const info = JSON.parse(M.UTF8ToString(M._mimi_core_get_info_json()));
	check(!info.lastError, coreId + " reports no lastError after cheat calls (" + info.lastError + ")");
	M._mimi_core_deinit();
	check(true, coreId + " deinit clean");
}

async function main() {
	if (!fs.existsSync(romPath)) {
		console.error("missing synthetic GB ROM; run node tests/web/node/make_gb_rom.mjs");
		process.exit(2);
	}
	for (const coreId of ["gambatte", "mgba"]) {
		console.log("[cheat] " + coreId);
		await testCore(coreId);
	}
	console.log("[cheat] " + passed + " passed, " + failed + " failed");
	process.exit(failed === 0 ? 0 : 1);
}

main().catch((err) => {
	console.error("FAIL cheat_test: " + (err && err.stack ? err.stack : String(err)));
	process.exit(1);
});
