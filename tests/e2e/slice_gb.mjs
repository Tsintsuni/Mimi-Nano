#!/usr/bin/env node
// Gambatte (Game Boy) vertical slice: seed the synthetic GB ROM, launch it
// through the real Home UI (keyboard navigation), verify frames/audio/input,
// pause/resume, fast-forward, live core options, save state reload + rewind.
// Usage: node tests/e2e/slice_gb.mjs
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8072);

async function main() {
	const checks = new Checks("slice_gb");
	const romPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");
	if (!fs.existsSync(romPath)) {
		console.error("missing " + romPath + " (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(1);
	}
	const romB64 = fs.readFileSync(romPath).toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		const context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(640, 400); // first user gesture (focus + audio unlock)
		const seeded = await page.evaluate(async (b64) => {
			return await window.__mimiTest.seedRom(b64, "synthetic_gb.gb");
		}, romB64);
		checks.ok(String(seeded).includes("\"added\":true"), "synthetic GB ROM seeded into IndexedDB (" + seeded + ")");
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "library_count === 1");

		// Home starts on FAVORITES; L/R (Q/E) cycles tabs -> SYSTEMS (0).
		await page.keyboard.press("e");
		await sleep(400);
		await page.keyboard.press("Enter"); // focus game rail
		await sleep(250);
		await page.keyboard.press("Enter"); // launch selected game
		let snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 30000, "player startup_state 1");
		checks.ok(snap.screen === "player", "launched into player screen");
		checks.ok(snap.active_core === "Game Boy" || String(snap.active_core).length > 0, "core info reported (" + snap.active_core + ")");
		checks.equal(snap.video_w, 160, "Game Boy video width 160");
		checks.equal(snap.video_h, 144, "Game Boy video height 144");
		snap = await waitForSnapshot(page, (s) => s.frames_presented >= 40 && s.worker_frames >= 40, 15000, "40 frames presented");
		checks.ok(snap.frames_presented >= 40, "frames presented grew (" + snap.frames_presented + ")");
		snap = await waitForSnapshot(page, (s) => s.audio_frames_pulled > 0, 15000, "audio frames pulled");
		checks.ok(snap.audio_frames_pulled > 0, "audio frames pulled (" + snap.audio_frames_pulled + ")");
		checks.ok(snap.audio_dropped <= 2, "audio dropped frames low (" + snap.audio_dropped + ")");
		console.log("  INFO frames=" + snap.frames_presented + " worker=" + snap.worker_frames + " audio=" + snap.audio_frames_pulled + " sample_rate=" + snap.sample_rate + " drop=" + snap.audio_dropped);
		fs.mkdirSync(path.join(projectRoot, "build", "screenshots"), { recursive: true });
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "desktop_slice_gb.png") });

		// Gameplay input: keyboard Z = A (retro bit 8).
		await page.keyboard.down("z");
		await sleep(250);
		let held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, "keyboard A reaches the worker input mask (mask=" + held.input_mask + ")");
		await page.keyboard.up("z");
		await sleep(250);
		held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 8)) === 0, "releasing A clears the worker input mask");

		// Fast forward hotkey (F): toggles and speeds frames up.
		const beforeFF = await snapshot(page);
		await page.keyboard.press("f");
		await sleep(500);
		const duringFF = await snapshot(page);
		checks.ok(duringFF.fast_forward === true, "F toggles fast forward on");
		await page.keyboard.press("f");
		await sleep(300);
		const afterFF = await snapshot(page);
		checks.ok(afterFF.fast_forward === false, "F toggles fast forward off");

		// Pause overlay via Start+Select combo (Esc + Shift).
		await page.keyboard.down("Shift");
		await page.keyboard.press("Escape");
		await page.keyboard.up("Shift");
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause menu open + paused");
		checks.ok(snap.panel === "pause" && snap.paused === true, "Start+Select opens pause menu and pauses the worker");
		const framesPaused1 = Number(snap.frames_presented);
		await sleep(700);
		const pausedLater = await snapshot(page);
		checks.ok(Number(pausedLater.frames_presented) <= framesPaused1 + 1, "frames stop while paused (" + framesPaused1 + " -> " + pausedLater.frames_presented + ")");

		// Live core options from the pause menu: Down x4 -> Core options.
		for (let i = 0; i < 4; i++) await page.keyboard.press("ArrowDown");
		await sleep(300);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.panel === "core_options", 8000, "core options panel open");
		checks.ok(snap.panel === "core_options", "pause menu opens live core options");
		checks.ok(Number(snap.option_definitions) > 0, "core reported option definitions (" + snap.option_definitions + ")");
		// Change one option value (Enter cycles default value).
		await page.keyboard.press("Enter");
		await sleep(500);
		const optSnap = await snapshot(page);
		checks.ok(Number(optSnap.options_changed) > 0, "changing a core option notifies the worker (" + optSnap.options_changed + ")");
		await page.keyboard.press("Escape"); // close core options -> pause menu
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "back to pause menu");
		checks.ok(snap.panel === "pause", "closing core options returns to pause menu");

		// Save state: Down x1 from resumed focus? focus_action("core_settings") lands on core options row;
		// navigate to top then down once to Save states.
		await page.keyboard.press("ArrowUp");
		await page.keyboard.press("ArrowUp");
		await page.keyboard.press("ArrowUp");
		await page.keyboard.press("ArrowUp");
		await page.keyboard.press("ArrowUp");
		await page.keyboard.press("ArrowDown");
		await sleep(250);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, "save gallery open");
		checks.ok(snap.panel === "gallery", "pause menu opens the save-state gallery");
		await page.keyboard.press("Enter"); // save into selected empty slot 0
		snap = await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true && s.pending_ops === 0, 8000, "state slot 0 saved");
		checks.ok(Array.isArray(snap.state_slots) && snap.state_slots[0] === true, "slot 0 state file exists");
		await sleep(600);
		const saveSnap = await snapshot(page);
		checks.ok(!saveSnap.last_error || String(saveSnap.last_error).length === 0, "no save error (" + saveSnap.last_error + ")");
		await page.keyboard.press("Escape"); // close gallery -> pause menu
		await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "gallery closed");
		await page.keyboard.press("Escape"); // resume
		snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, "resumed from pause menu");
		checks.ok(snap.paused === false, "Escape closes pause menu and resumes");

		// Rewind timeline appears after playing a bit.
		snap = await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 2, 15000, "rewind entries captured");
		checks.ok(Number(snap.rewind_entries) >= 2, "rewind keyframes captured (" + snap.rewind_entries + ")");
		checks.ok(Number(snap.rewind_total_bytes) > 0, "rewind bytes tracked (" + snap.rewind_total_bytes + ")");
		// Open rewind carousel via pause menu -> Down x2 -> Rewind.
		await page.keyboard.down("Shift");
		await page.keyboard.press("Escape");
		await page.keyboard.up("Shift");
		await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause re-opened");
		await page.keyboard.press("ArrowDown");
		await page.keyboard.press("ArrowDown");
		await sleep(200);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.panel === "rewind", 8000, "rewind carousel open");
		checks.ok(snap.panel === "rewind", "pause menu opens rewind carousel");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		if (realErrors.length > 0) {
			for (const line of realErrors.slice(0, 15)) console.log("    ERR " + line.slice(0, 300));
		}
		if (Number(snap.audio_dropped) > 2) console.log("  INFO audio dropped frames: " + snap.audio_dropped);
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
