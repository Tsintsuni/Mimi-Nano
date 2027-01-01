#!/usr/bin/env node
// Dumps the core option definitions reported by the four pinned modules into
// tests/fixtures/core_options_en.json. The fixture is the source for the es_MX
// translation table (src/core/core_options_i18n.gd) and lets headless tests
// assert that every label/info/value has a Spanish translation.
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");
const require = createRequire(import.meta.url);

const CORES = [
	{ id: "gambatte", rom: "synthetic_gb.gb", ext: "gb" },
	{ id: "mgba", rom: "gba_test.gba", ext: "gba" },
	{ id: "nestopia", rom: "nes_test.nes", ext: "nes" },
	{ id: "snes9x", rom: "snes_test.sfc", ext: "sfc" }
];

async function main() {
	const out = {};
	for (const spec of CORES) {
		const romPath = path.join(projectRoot, "build", "test_roms", spec.rom);
		if (!fs.existsSync(romPath)) throw new Error("missing fixture " + romPath);
		const factory = require(path.join(projectRoot, "build", "cores", spec.id + ".js"));
		const M = await factory({
			locateFile: (p) => path.join(projectRoot, "build", "cores", p),
			print: () => {},
			printErr: () => {}
		});
		M._mimi_core_init();
		const rom = fs.readFileSync(romPath);
		const p = M._malloc(rom.length);
		M.HEAPU8.set(rom, p);
		const ok = M.ccall("mimi_core_load_rom", "number", ["number", "number", "string"], [p, rom.length, spec.ext]);
		M._free(p);
		if (ok !== 1) throw new Error("load failed for " + spec.id);
		const defs = JSON.parse(M.UTF8ToString(M._mimi_core_get_options_json()));
		out[spec.id] = defs;
		M._mimi_core_deinit();
		console.log("[dump_core_options] " + spec.id + ": " + defs.length + " definitions");
	}
	const target = path.join(projectRoot, "tests", "fixtures", "core_options_en.json");
	fs.mkdirSync(path.dirname(target), { recursive: true });
	fs.writeFileSync(target, JSON.stringify(out, null, 1) + "\n", "utf8");
	console.log("[dump_core_options] wrote " + target);
}

main().catch((err) => {
	console.error(err && err.stack ? err.stack : String(err));
	process.exit(1);
});
