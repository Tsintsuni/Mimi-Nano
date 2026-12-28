#!/usr/bin/env node
// Runs the Node smoke test for all four core modules sequentially.
// Usage: node tests/web/node/run_all.mjs [--require-all]
// ROM fixtures come from env vars (MIMI_TEST_*_ROM) or build/test_roms/.
import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");
const requireAll = process.argv.includes("--require-all");
const romDir = path.join(projectRoot, "build", "test_roms");

function firstExisting(candidates) {
	for (const c of candidates) {
		if (c && fs.existsSync(c)) return c;
	}
	return "";
}

const cores = [
	{
		id: "gambatte",
		rom: firstExisting([process.env.MIMI_TEST_GB_ROM, path.join(romDir, "synthetic_gb.gb")]),
		optional: true
	},
	{
		id: "mgba",
		rom: firstExisting([process.env.MIMI_TEST_GBA_ROM, path.join(romDir, "gba_test.gba")]),
		optional: false
	},
	{
		id: "nestopia",
		rom: firstExisting([process.env.MIMI_TEST_NES_ROM, path.join(romDir, "nes_test.nes")]),
		optional: false
	},
	{
		id: "snes9x",
		rom: firstExisting([process.env.MIMI_TEST_SNES_ROM, path.join(romDir, "snes_test.sfc")]),
		optional: false
	}
];

// Ensure the synthetic GB ROM exists when gambatte has no env ROM.
if (!cores[0].rom || cores[0].rom === path.join(romDir, "synthetic_gb.gb")) {
	const mk = path.join(__dirname, "make_gb_rom.mjs");
	spawnSync(process.execPath, [mk], { stdio: "inherit" });
	cores[0].rom = path.join(romDir, "synthetic_gb.gb");
}

let failures = 0;
let passes = 0;
const summaries = [];
for (const core of cores) {
	if (!core.rom) {
		if (requireAll) {
			console.error("[run_all] FAIL missing ROM for " + core.id + " (set MIMI_TEST_*_ROM env var)");
			failures++;
		} else {
			console.log("[run_all] SKIP " + core.id + " (no ROM fixture)");
		}
		continue;
	}
	const res = spawnSync(process.execPath, [path.join(__dirname, "smoke_core.mjs"), "--core", core.id, "--rom", core.rom], {
		encoding: "utf8",
		timeout: 300000
	});
	const out = (res.stdout || "") + (res.stderr || "");
	for (const line of out.split(/\r?\n/)) {
		if (line.startsWith("PASS ") || line.startsWith("FAIL ") || line.startsWith("[smoke]") || line.startsWith("[core log]") || line.startsWith("[run_all]")) {
			console.log(line);
		}
	}
	const passLine = out.split(/\r?\n/).find((l) => l.startsWith("PASS "));
	if (res.status === 0 && passLine) {
		passes++;
		try {
			const json = JSON.parse(passLine.slice(("PASS " + core.id + " ").length, passLine.lastIndexOf(" time_ms=")));
			summaries.push(json);
		} catch (err) { /* ignore */ }
	} else {
		failures++;
		if (!out.includes("FAIL ")) console.error("[run_all] FAIL " + core.id + " exited " + res.status + "\n" + out.slice(-1500));
	}
}
console.log("[run_all] " + passes + " passed, " + failures + " failed, " + (cores.length - passes - failures) + " skipped");
if (failures === 0 && summaries.length > 0) {
	for (const s of summaries) {
		console.log("[run_all] " + s.core + ": " + s.systemName + " " + s.geometry + " fps=" + s.fps + " sr=" + s.sampleRate + " options=" + s.options + " state=" + s.stateSize + "B sram=" + s.sramSize + "B audio=" + s.audioFrames + "f unsupported=" + s.unsupported);
	}
}
process.exit(failures > 0 ? 1 : 0);
