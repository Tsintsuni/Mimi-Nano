#!/usr/bin/env node
// Four-core browser matrix on desktop Edge: for each of Nestopia (NES),
// Snes9x (SNES), mGBA (GBA) and Gambatte (GB) run the real exported app,
// launch through Home, and verify video/fps/audio/input/fast-forward/pause/
// save state/load state/rewind/exit. Local ROM fixtures only (never committed).
// Run: node tests/e2e/core_matrix.mjs [--require-all]
// ROM paths: MIMI_TEST_NES_ROM, MIMI_TEST_SNES_ROM, MIMI_TEST_GBA_ROM,
// MIMI_TEST_GB_ROM (defaults under build/test_roms/).
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8076);
const requireAll = process.argv.includes("--require-all");

const romDir = path.join(projectRoot, "build", "test_roms");
function firstExisting(candidates) {
	for (const c of candidates) if (c && fs.existsSync(c)) return c;
	return "";
}

const CORES = [
	{ id: "nes", core: "Nestopia", system: "NES", rom: firstExisting([process.env.MIMI_TEST_NES_ROM, path.join(romDir, "nes_test.nes")]), name: "nes_test.nes", width: [256, 602], height: [224, 240] },
	{ id: "snes", core: "Snes9x", system: "SNES", rom: firstExisting([process.env.MIMI_TEST_SNES_ROM, path.join(romDir, "snes_test.sfc")]), name: "snes_test.sfc", width: [256, 512], height: [224, 239] },
	{ id: "gba", core: "mGBA", system: "Game Boy Advance", rom: firstExisting([process.env.MIMI_TEST_GBA_ROM, path.join(romDir, "gba_test.gba")]), name: "gba_test.gba", width: [240], height: [160] },
	{ id: "gb", core: "Gambatte", system: "Game Boy", rom: firstExisting([process.env.MIMI_TEST_GB_ROM, path.join(romDir, "synthetic_gb.gb")]), name: "synthetic_gb.gb", width: [160], height: [144] }
];

async function press(page, keys, waitMs = 120) {
	for (const key of keys) {
		await page.keyboard.press(key);
		await sleep(waitMs);
	}
}

async function pauseCombo(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	await sleep(120);
}

async function runCore(browser, server, entry, checks) {
	const label = entry.core;
	const context = await newContext(browser, { width: 1280, height: 720 });
	const page = await context.newPage();
	const logs = {};
	attachLogs(page, logs);
	const romB64 = fs.readFileSync(entry.rom).toString("base64");
	await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
	await waitForApp(page, 90000);
	await page.mouse.click(40, 40);
	await page.evaluate(async ({ b64, name }) => { await window.__mimiTest.seedRom(b64, name); }, { b64: romB64, name: entry.name });
	await waitForSnapshot(page, (s) => s.library_count === 1, 20000, label + " seed");
	await press(page, ["e"]);
	await sleep(350);
	await press(page, ["Enter"]);
	await sleep(220);
	await press(page, ["Enter"]);
	let snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 45000, label + " startup ready");
	checks.equal(snap.screen, "player", label + ": launched from Home");
	checks.ok(String(snap.active_core).length > 0, label + ": core reported (" + snap.active_core + ")");
	checks.ok(entry.width.includes(Number(snap.video_w)) && entry.height.includes(Number(snap.video_h)), label + ": video geometry " + snap.video_w + "x" + snap.video_h);
	snap = await waitForSnapshot(page, (s) => s.frames_presented >= 30 && s.audio_frames_pulled > 0, 20000, label + " frames+audio");
	checks.ok(snap.frames_presented >= 30, label + ": frames presented (" + snap.frames_presented + ")");
	checks.ok(snap.audio_frames_pulled > 0, label + ": audio frames pulled (" + snap.audio_frames_pulled + ")");
	// FPS measurement over 3 seconds.
	const f0 = await snapshot(page);
	const t0 = Date.now();
	await sleep(3000);
	const f1 = await snapshot(page);
	const elapsed = (Date.now() - t0) / 1000;
	const presentedFps = (Number(f1.frames_presented) - Number(f0.frames_presented)) / elapsed;
	const workerFps = (Number(f1.worker_frames) - Number(f0.worker_frames)) / elapsed;
	checks.ok(workerFps >= 45, label + ": worker fps >= 45 (" + workerFps.toFixed(1) + ")");
	checks.ok(presentedFps >= 30, label + ": presented fps >= 30 (" + presentedFps.toFixed(1) + ")");
	checks.ok(Number(f1.audio_dropped) <= 3, label + ": audio dropped frames low (" + f1.audio_dropped + ")");
	// Input: A (Z key) press/release.
	await page.keyboard.down("z");
	await sleep(220);
	let held = await snapshot(page);
	checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, label + ": input A reaches the core");
	await page.keyboard.up("z");
	await sleep(200);
	held = await snapshot(page);
	checks.ok((Number(held.input_mask) & (1 << 8)) === 0, label + ": input A release reaches the core");
	// Fast forward toggle.
	await page.keyboard.press("f");
	await sleep(400);
	checks.equal((await snapshot(page)).fast_forward, true, label + ": fast forward toggles on");
	await page.keyboard.press("f");
	await sleep(300);
	checks.equal((await snapshot(page)).fast_forward, false, label + ": fast forward toggles off");
	// Pause / resume.
	await pauseCombo(page);
	snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, label + " pause");
	const pf = Number(snap.frames_presented);
	await sleep(600);
	checks.ok(Number((await snapshot(page)).frames_presented) <= pf + 1, label + ": frames stop while paused");
	// Save state slot 0.
	await press(page, ["ArrowDown", "Enter"], 180);
	await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, label + " gallery");
	await press(page, ["Enter"]);
	snap = await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true && s.pending_ops === 0, 10000, label + " state saved");
	await sleep(700);
	snap = await snapshot(page);
	checks.ok(snap.state_slots[0] === true && !snap.last_error, label + ": save state slot 0 ok" + (snap.last_error ? " (" + snap.last_error + ")" : ""));
	// Load state slot 0 (confirm modal: Right -> Confirm).
	await press(page, ["Enter"]);
	await sleep(350);
	await press(page, ["ArrowRight", "Enter"], 120);
	await waitForSnapshot(page, (s) => s.pending_ops === 0, 10000, label + " state loaded");
	await sleep(350);
	snap = await snapshot(page);
	checks.ok(!snap.last_error, label + ": load state ok" + (snap.last_error ? " (" + snap.last_error + ")" : ""));
	// Back to pause, resume.
	await press(page, ["Escape"]);
	await waitForSnapshot(page, (s) => s.panel === "pause", 8000, label + " pause after gallery");
	await press(page, ["Escape"]);
	await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, label + " resumed");
	// Rewind timeline + restore.
	snap = await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 2, 15000, label + " rewind entries");
	checks.ok(Number(snap.rewind_entries) >= 2, label + ": rewind keyframes captured (" + snap.rewind_entries + ")");
	await pauseCombo(page);
	await press(page, ["ArrowDown", "ArrowDown", "Enter"], 160);
	snap = await waitForSnapshot(page, (s) => s.panel === "rewind", 8000, label + " rewind panel");
	await sleep(400);
	await press(page, ["ArrowLeft", "ArrowLeft"], 150);
	await press(page, ["Enter"]);
	snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 10000, label + " rewind restored");
	checks.ok(snap.paused === false && !snap.last_error, label + ": rewind restore resumes without error" + (snap.last_error ? " (" + snap.last_error + ")" : ""));
	await sleep(500);
	// Exit to Home.
	await pauseCombo(page);
	await page.keyboard.press("ArrowDown");
	for (let i = 0; i < 7; i++) { await sleep(70); await page.keyboard.press("ArrowDown"); }
	await sleep(150);
	await press(page, ["Enter"]);
	snap = await waitForSnapshot(page, (s) => s.screen === "home", 10000, label + " exit home");
	checks.equal(snap.screen, "home", label + ": exit from pause returns Home");
	const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
	checks.ok(realErrors.length === 0, label + ": no console/page errors (" + realErrors.length + ")");
	if (realErrors.length > 0) for (const line of realErrors.slice(0, 6)) console.log("    ERR " + line.slice(0, 220));
	console.log(`  INFO ${label}: ${snap ? entry.system : ""} ${f1.video_w}x${f1.video_h} worker=${workerFps.toFixed(1)}fps presented=${presentedFps.toFixed(1)}fps audio=${f1.audio_frames_pulled}f drop=${f1.audio_dropped} rewind=${f1.rewind_entries}`);
	await context.close();
}

async function main() {
	const checks = new Checks("core_matrix");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		for (const entry of CORES) {
			if (!entry.rom) {
				if (requireAll) checks.ok(false, entry.core + ": missing ROM fixture");
				else console.log("  SKIP " + entry.core + " (no ROM fixture)");
				continue;
			}
			try {
				await runCore(browser, server, entry, checks);
			} catch (err) {
				checks.ok(false, entry.core + " failed: " + (err && err.message ? err.message : String(err)));
			}
		}
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
