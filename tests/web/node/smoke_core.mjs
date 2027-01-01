#!/usr/bin/env node
// Node smoke test for one Emscripten core module (our shim + one libretro core).
// Usage: node tests/web/node/smoke_core.mjs --core <id> --rom <path> [--frames 600]
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");
const require = createRequire(import.meta.url);

function parseArgs(argv) {
	const out = { core: "", rom: "", frames: 600, coresDir: path.join(projectRoot, "build", "cores") };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		if (a === "--core") out.core = argv[++i] || "";
		else if (a === "--rom") out.rom = argv[++i] || "";
		else if (a === "--frames") out.frames = Number(argv[++i]) || 600;
		else if (a === "--cores-dir") out.coresDir = path.resolve(argv[++i] || "");
	}
	return out;
}

class SmokeFailure extends Error {}

function check(cond, msg) {
	if (!cond) throw new SmokeFailure(msg);
}

function sha256(buf) {
	return crypto.createHash("sha256").update(buf).digest("hex").slice(0, 16);
}

export async function runSmoke(coreId, romPath, opts = {}) {
	const framesWanted = opts.frames || 600;
	const coresDir = opts.coresDir || path.join(projectRoot, "build", "cores");
	const jsPath = path.join(coresDir, coreId + ".js");
	if (!fs.existsSync(jsPath)) throw new SmokeFailure("module not found: " + jsPath);
	const wasmPath = path.join(coresDir, coreId + ".wasm");
	if (!fs.existsSync(wasmPath)) throw new SmokeFailure("wasm not found: " + wasmPath);
	if (!romPath || !fs.existsSync(romPath)) throw new SmokeFailure("rom not found: " + romPath);

	const factory = require(jsPath);
	const Module = await factory({
		locateFile: (p) => path.join(coresDir, p),
		print: () => {},
		printErr: (text) => { if (String(text).trim()) console.error("[core stderr] " + text); }
	});
	const M = Module;
	const ccall = M.cwrap("mimi_core_load_rom", "number", ["number", "number", "string"]);

	const ext = path.extname(romPath).replace(/^\./, "").toLowerCase();
	const romBytes = fs.readFileSync(romPath);
	const romPtr = M._malloc(romBytes.length);
	check(romPtr !== 0, "malloc for rom failed");
	M.HEAPU8.set(romBytes, romPtr);

	// ---- init ----
	const initOk = M._mimi_core_init();
	check(initOk === 1, "mimi_core_init returned " + initOk);
	M._mimi_core_set_language("en");

	// ---- load ----
	const loadOk = ccall(romPtr, romBytes.length, ext);
	M._free(romPtr);
	check(loadOk === 1, "mimi_core_load_rom failed: " + JSON.parse(M.UTF8ToString(M._mimi_core_get_info_json())).lastError);

	const info = JSON.parse(M.UTF8ToString(M._mimi_core_get_info_json()));
	check(!!info.systemName, "systemName empty");
	check(!!info.systemVersion, "systemVersion empty");
	check(info.fps >= 50 && info.fps <= 65, "fps out of range: " + info.fps);
	check(info.sampleRate >= 32000, "sampleRate too low: " + info.sampleRate);
	check(info.baseWidth > 0 && info.baseHeight > 0, "invalid base geometry");
	check(info.maxWidth >= info.baseWidth && info.maxHeight >= info.baseHeight, "invalid max geometry");
	check(info.supportsSerialize === true, "core does not support serialization (save states/rewind need it)");

	const optDefs = JSON.parse(M.UTF8ToString(M._mimi_core_get_options_json()));
	check(Array.isArray(optDefs), "options JSON is not an array");
	for (const def of optDefs) {
		check(typeof def.key === "string" && def.key.length > 0, "option definition missing key");
		check(Array.isArray(def.values) && def.values.length > 0, "option " + def.key + " has no values");
		check(typeof def.default === "string", "option " + def.key + " default is not a string");
		check(def.values.some((v) => v.value === def.default), "option " + def.key + " default not in values");
	}

	// ---- run frames ----
	let frameSerial = 0;
	let framesPresented = 0;
	let audioFramesTotal = 0;
	let audioNonZero = false;
	let audioPeak = 0;
	const frameHashes = new Map();
	let alphaOk = true;
	let lastW = 0;
	let lastH = 0;
	const sampleEvery = Math.max(1, Math.floor(framesWanted / 6));
	for (let f = 0; f < framesWanted; f++) {
		M._mimi_core_run();
		const af = M._mimi_core_audio_frames();
		if (af > 0) {
			audioFramesTotal += af;
			const aptr = M._mimi_core_audio_ptr() >>> 1;
			const samples = M.HEAP16.subarray(aptr, aptr + af * 2);
			for (let i = 0; i < samples.length; i++) {
				const v = samples[i];
				if (v !== 0) {
					audioNonZero = true;
					const av = Math.abs(v);
					if (av > audioPeak) audioPeak = av;
				}
			}
			M._mimi_core_audio_clear();
		}
		const serial = M._mimi_core_frame_serial();
		if (serial !== frameSerial) {
			frameSerial = serial;
		}
		if (f === 0 || f % sampleEvery === 0 || f === framesWanted - 1) {
			const w = M._mimi_core_frame_width();
			const h = M._mimi_core_frame_height();
			check(w > 0 && h > 0, "frame " + f + ": invalid frame size " + w + "x" + h);
			lastW = w;
			lastH = h;
			const ptr = M._mimi_core_frame_ptr();
			check(ptr !== 0, "frame pointer null");
			const bytes = M.HEAPU8.subarray(ptr, ptr + w * h * 4);
			// opaque alpha check
			for (let i = 3; i < bytes.length; i += 4) {
				if (bytes[i] !== 255) { alphaOk = false; break; }
			}
			frameHashes.set(sha256(bytes), { frame: f, w, h });
		}
	}
	const infoAfter = JSON.parse(M.UTF8ToString(M._mimi_core_get_info_json()));
	framesPresented = infoAfter.framesPresented;
	check(frameSerial >= framesWanted * 0.9, "frame serial did not advance enough: " + frameSerial + "/" + framesWanted);
	check(framesPresented >= framesWanted * 0.9, "framesPresented too low: " + framesPresented);
	check(alphaOk, "frame has non-opaque alpha byte (must be 255)");
	// Nestopia's default composite NTSC filter outputs 602x224; the app recommends
	// disabling that filter (256x240) but the module also accepts the default.
	check(lastW >= 128 && lastW <= 768 && lastH >= 64 && lastH <= 512, "unexpected frame geometry " + lastW + "x" + lastH);
	check(audioFramesTotal > 0, "no audio frames produced");
	check(audioNonZero, "audio frames are all zero");
	const distinctFrames = frameHashes.size;
	if (distinctFrames < 2) console.error("[smoke] WARN: only " + distinctFrames + " distinct frame hash over " + framesWanted + " frames");

	// ---- logs/messages ----
	const logObj = JSON.parse(M.UTF8ToString(M._mimi_core_take_log_json()));
	const logs = Array.isArray(logObj.logs) ? logObj.logs : [];
	const unsupported = logs.filter((l) => l.indexOf("UNSUPPORTED env=") === 0);
	check(Array.isArray(logObj.messages), "messages missing in log JSON");

	// ---- core options ----
	const optionValues = JSON.parse(M.UTF8ToString(M._mimi_core_get_option_values_json()));
	check(typeof optionValues === "object" && optionValues !== null, "option values JSON invalid");

	// ---- save state ----
	const stateSize = M._mimi_core_serialize_size();
	check(stateSize > 0, "serialize_size is 0");
	let state1 = null;
	let state2 = null;
	{
		const buf = M._malloc(stateSize);
		const n1 = M._mimi_core_serialize(buf, stateSize);
		check(n1 > 0 && n1 <= stateSize, "serialize returned " + n1 + " (size " + stateSize + ")");
		state1 = Buffer.from(M.HEAPU8.subarray(buf, buf + n1));
		// run 30 more frames, serialize again
		for (let i = 0; i < 30; i++) M._mimi_core_run();
		const n2 = M._mimi_core_serialize(buf, stateSize);
		check(n2 > 0, "second serialize failed");
		state2 = Buffer.from(M.HEAPU8.subarray(buf, buf + n2));
		M._free(buf);
	}
	// unwind audio produced during the extra frames
	M._mimi_core_audio_clear();
	// restore state1
	{
		const p = M._malloc(state1.length);
		M.HEAPU8.set(state1, p);
		const ok = M._mimi_core_unserialize(p, state1.length);
		M._free(p);
		M._mimi_core_audio_clear();
		check(ok === 1, "unserialize returned " + ok);
	}
	// run a few frames after restore and re-serialize
	for (let i = 0; i < 5; i++) M._mimi_core_run();
	M._mimi_core_audio_clear();
	let state3Len = 0;
	{
		const sizeNow = M._mimi_core_serialize_size();
		const buf = M._malloc(sizeNow);
		state3Len = M._mimi_core_serialize(buf, sizeNow);
		M._free(buf);
	}
	check(state3Len > 0 && Math.abs(state3Len - state1.length) <= Math.max(64, state1.length * 0.01),
		"reserialized size changed too much: " + state3Len + " vs " + state1.length);
	check(!state1.equals(state2), "state did not change after 30 frames");

	// ---- invalid unserialize must fail cleanly ----
	{
		const junk = Buffer.from([1, 2, 3, 4, 5, 6, 7, 8]);
		const p = M._malloc(junk.length);
		M.HEAPU8.set(junk, p);
		const ok = M._mimi_core_unserialize(p, junk.length);
		M._free(p);
		M._mimi_core_audio_clear();
		// After a rejected unserialize the core may or may not accept empty/garbage; it must not crash.
		if (ok === 1) console.error("[smoke] WARN: junk unserialize was accepted");
		// Re-load state1 so the core is back in a known state.
		const p2 = M._malloc(state1.length);
		M.HEAPU8.set(state1, p2);
		M._mimi_core_unserialize(p2, state1.length);
		M._free(p2);
		M._mimi_core_audio_clear();
	}

	// ---- SRAM ----
	const sramSize = M._mimi_core_sram_size();
	let sramChecked = "none";
	if (sramSize > 0) {
		const orig = Buffer.alloc(sramSize);
		const buf = M._malloc(sramSize);
		const rn = M._mimi_core_read_sram(buf, sramSize);
		check(rn === sramSize, "read_sram returned " + rn + " expected " + sramSize);
		Buffer.from(M.HEAPU8.subarray(buf, buf + sramSize)).copy(orig);
		M.HEAPU8.set(orig, buf);
		check(M._mimi_core_write_sram(buf, sramSize) === sramSize, "write_sram failed");
		const orig2 = Buffer.alloc(sramSize);
		M._mimi_core_read_sram(buf, sramSize);
		Buffer.from(M.HEAPU8.subarray(buf, buf + sramSize)).copy(orig2);
		check(orig.equals(orig2), "sram read/write round-trip mismatch");
		M._free(buf);
		sramChecked = "ok(" + sramSize + " bytes)";
	}

	// ---- RTC (RETRO_MEMORY_RTC) ----
	const rtcSize = M._mimi_core_rtc_size();
	let rtcChecked = "none";
	if (rtcSize > 0) {
		const buf = M._malloc(rtcSize);
		const rn = M.ccall("mimi_core_read_rtc", "number", ["number", "number"], [buf, rtcSize]);
		check(rn === rtcSize, "read_rtc returned " + rn + " expected " + rtcSize);
		const orig = Buffer.from(M.HEAPU8.subarray(buf, buf + rtcSize));
		for (let i = 0; i < rtcSize; i++) M.HEAPU8[buf + i] = (i * 11 + 5) & 0xff;
		check(M._mimi_core_write_rtc(buf, rtcSize) === rtcSize, "write_rtc failed");
		for (let i = 0; i < 20; i++) M._mimi_core_run();
		M._mimi_core_audio_clear();
		const buf2 = M._malloc(rtcSize);
		check(M._mimi_core_read_rtc(buf2, rtcSize) === rtcSize, "second read_rtc failed");
		for (let i = 0; i < rtcSize; i++) {
			check(M.HEAPU8[buf2 + i] === ((i * 11 + 5) & 0xff), "rtc write did not persist at byte " + i);
		}
		// restore original bytes and check invalid sizes are rejected
		M.HEAPU8.set(orig, buf);
		M._mimi_core_write_rtc(buf, rtcSize);
		check(M._mimi_core_write_rtc(buf, rtcSize + 1) === 0, "write_rtc accepted oversized buffer");
		M._free(buf2);
		M._free(buf);
		rtcChecked = "ok(" + rtcSize + " bytes)";
	} else {
		const buf = M._malloc(8);
		check(M._mimi_core_read_rtc(buf, 8) === 0, "read_rtc should be empty when rtcSize is 0");
		check(M._mimi_core_write_rtc(buf, 8) === 0, "write_rtc should be rejected when rtcSize is 0");
		M._free(buf);
		rtcChecked = "none";
	}

	// ---- reset + deinit ----
	M._mimi_core_reset();
	M._mimi_core_run();
	M._mimi_core_audio_clear();
	M._mimi_core_deinit();

	const summary = {
		core: coreId,
		systemName: info.systemName,
		systemVersion: info.systemVersion,
		geometry: info.baseWidth + "x" + info.baseHeight,
		maxGeometry: info.maxWidth + "x" + info.maxHeight,
		lastFrame: lastW + "x" + lastH,
		fps: Number(info.fps.toFixed(3)),
		sampleRate: Math.round(info.sampleRate),
		frames: frameSerial,
		framesPresented,
		distinctFrameHashes: distinctFrames,
		audioFrames: audioFramesTotal,
		audioPeak,
		options: optDefs.length,
		optionValues: Object.keys(optionValues).length,
		stateSize,
		sramSize,
		sram: sramChecked,
		rtcSize,
		rtc: rtcChecked,
		unsupported: unsupported.length
	};
	return { summary, logs, unsupported, optDefs };
}

async function main() {
	const args = parseArgs(process.argv.slice(2));
	if (!args.core) {
		console.error("usage: node smoke_core.mjs --core <id> --rom <path>");
		process.exit(2);
	}
	const started = Date.now();
	try {
		const { summary, logs, unsupported, optDefs } = await runSmoke(args.core, args.rom, { frames: args.frames });
		for (const line of logs) {
			if (line.indexOf("UNSUPPORTED env=") === 0 || line.indexOf("ERROR") >= 0) console.log("[core log] " + line);
		}
		if (unsupported.length > 0) console.log("[smoke] WARN: " + unsupported.length + " unsupported environment command(s) requested by core");
		const optKeys = optDefs.map((d) => d.key);
		console.log("[smoke] options(" + optDefs.length + "): " + optKeys.slice(0, 12).join(", ") + (optKeys.length > 12 ? ", ..." : ""));
		if (optDefs.length === 0) console.log("[smoke] WARN: core exposed no option definitions");
		console.log("PASS " + args.core + " " + JSON.stringify(summary) + " time_ms=" + (Date.now() - started));
		process.exit(0);
	} catch (err) {
		if (err instanceof SmokeFailure) {
			console.error("FAIL " + args.core + " " + err.message);
		} else {
			console.error("FAIL " + args.core + " unexpected: " + (err && err.stack ? err.stack : String(err)));
		}
		process.exit(1);
	}
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
	main();
}
