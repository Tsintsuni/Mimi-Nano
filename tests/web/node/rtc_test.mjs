#!/usr/bin/env node
// RTC persistence test (Node): the synthetic GB ROM with an MBC3+TIMER
// cartridge exposes a real-time clock memory region in both Gambatte and
// mGBA. Asserts the shim's RTC accessors report it, round-trip it and that
// games without a clock report 0 bytes.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { runSmoke } from "./smoke_core.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");
const rtcRom = path.join(projectRoot, "build", "test_roms", "synthetic_gb_rtc.gb");
const plainRom = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");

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

async function main() {
	if (!fs.existsSync(rtcRom) || !fs.existsSync(plainRom)) {
		console.error("missing synthetic ROMs; run node tests/web/node/make_gb_rom.mjs");
		process.exit(2);
	}
	for (const core of ["gambatte", "mgba"]) {
		console.log("[rtc] " + core + " + " + path.basename(rtcRom));
		const { summary } = await runSmoke(core, rtcRom, { frames: 60 });
		check(summary.rtcSize > 0, core + " reports an RTC region (" + summary.rtcSize + " bytes)");
		check(String(summary.rtc).startsWith("ok("), core + " RTC write/read round-trip persists (" + summary.rtc + ")");
	}
	console.log("[rtc] gambatte + " + path.basename(plainRom));
	const plain = await runSmoke("gambatte", plainRom, { frames: 60 });
	check(plain.summary.rtcSize === 0, "game without a clock reports rtcSize 0");
	check(plain.summary.rtc === "none", "game without a clock rejects RTC access");
	console.log("[rtc] " + passed + " passed, " + failed + " failed");
	process.exit(failed === 0 ? 0 : 1);
}

main().catch((err) => {
	console.error("FAIL rtc_test: " + (err && err.stack ? err.stack : String(err)));
	process.exit(1);
});
