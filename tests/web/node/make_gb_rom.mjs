#!/usr/bin/env node
// Generates the synthetic Game Boy ROM used by the Gambatte smoke tests.
// Ported from E:\Proyecto\mimi\tests\ui_touch_test.gd `_make_gb_rom()`.
// The program rotates BGP (background palette) so consecutive frames differ.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");

function hexBytes(hex) {
	const out = new Uint8Array(hex.length / 2);
	for (let i = 0; i < out.length; i++) {
		out[i] = parseInt(hex.substr(i * 2, 2), 16);
	}
	return out;
}

export function makeGbRom(opts = {}) {
	const rom = new Uint8Array(0x8000);
	const entry = hexBytes("00C35001");
	rom.set(entry, 0x100);
	const logo = hexBytes("CEED6666CC0D000B03730083000C000D0008111F8889000EDCCC6EE6DDDDD999BBBB67636E0EECCCDDDC999FBBB9333E");
	rom.set(logo, 0x104);
	const title = new TextEncoder().encode(opts.rtc ? "MIMI RTC" : (opts.sram ? "MIMI SRAM" : "MIMI E2E"));
	rom.set(title, 0x134);
	rom[0x143] = 0x00;
	// Cart type: 0x00 ROM only; 0x03 MBC1+RAM+BATTERY for the SRAM variant;
	// 0x10 MBC3+TIMER+RAM+BATTERY for the RTC variant (real-time clock memory;
	// this is the Pokemon Gold/Silver cartridge type both cores recognize).
	rom[0x147] = opts.rtc ? 0x10 : (opts.sram ? 0x03 : 0x00);
	rom[0x148] = 0x00;
	rom[0x149] = opts.rtc ? 0x03 : (opts.sram ? 0x02 : 0x00); // 32 KiB / 8 KiB / none
	rom[0x14a] = 0x01;
	rom[0x14b] = 0x33;
	rom[0x14c] = 0x00;
	let checksum = 0;
	for (let a = 0x134; a < 0x14d; a++) {
		checksum = (checksum - rom[a] - 1) & 0xff;
	}
	rom[0x14d] = checksum;
	const program = hexBytes("F331FEFF3E91E0403EE4E0471E001C7BE04706FF0520FD18F5");
	rom.set(program, 0x150);
	for (const vec of [0x40, 0x48, 0x50, 0x58, 0x60]) rom[vec] = 0xd9;
	return Buffer.from(rom);
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
	const outDir = path.join(projectRoot, "build", "test_roms");
	fs.mkdirSync(outDir, { recursive: true });
	const outPath = path.join(outDir, "synthetic_gb.gb");
	fs.writeFileSync(outPath, makeGbRom());
	console.log("[make_gb_rom] wrote " + outPath + " (" + fs.statSync(outPath).size + " bytes)");
	const sramPath = path.join(outDir, "synthetic_gb_sram.gb");
	fs.writeFileSync(sramPath, makeGbRom({ sram: true }));
	console.log("[make_gb_rom] wrote " + sramPath + " (" + fs.statSync(sramPath).size + " bytes)");
	const rtcPath = path.join(outDir, "synthetic_gb_rtc.gb");
	fs.writeFileSync(rtcPath, makeGbRom({ rtc: true }));
	console.log("[make_gb_rom] wrote " + rtcPath + " (" + fs.statSync(rtcPath).size + " bytes)");
}
