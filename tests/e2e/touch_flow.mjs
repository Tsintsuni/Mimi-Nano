#!/usr/bin/env node
// Touch-first Android-style flow on mobile emulation (1600x720 landscape,
// hasTouch): real CDP touch events drive Home tabs/cards and the on-screen
// gamepad (multi-touch, sliding between D-pad directions, pause button,
// haptics path, system-specific layout for SNES when the fixture exists).
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8075);
// 1600x720 window, display_mode pixel -> integer scale 2, canvas 960x540 at (320, 90).
const SCALE = 2;
const OFF_X = 320;
const OFF_Y = 90;

function pagePoint(x, y) {
	return { x: OFF_X + x * SCALE, y: OFF_Y + y * SCALE };
}

function buttonRect(snap, id) {
	const list = (snap.ui && snap.ui.touchpad_buttons) || [];
	for (const b of list) {
		if (b.id === id) return { x: b.x, y: b.y, w: b.w, h: b.h };
	}
	return null;
}

function centerOf(rect) {
	return pagePoint(rect.x + rect.w / 2, rect.y + rect.h / 2);
}

async function touchTap(cdp, pt) {
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: pt.x, y: pt.y, id: 1 }] });
	await sleep(70);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

async function main() {
	const checks = new Checks("touch_flow");
	const gbPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");
	const snesPath = path.join(projectRoot, "build", "test_roms", "snes_test.sfc");
	const gbB64 = fs.readFileSync(gbPath).toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		const context = await newContext(browser, { width: 1600, height: 720, mobile: true, deviceScaleFactor: 2 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		const cdp = await context.newCDPSession(page);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		let snap = await snapshot(page);
		checkViewport(checks, snap);
		// Seed GB (and SNES if fixture exists).
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Synthetic GB.gb"); }, gbB64);
		let expectedGames = 1;
		if (fs.existsSync(snesPath)) {
			const snesB64 = fs.readFileSync(snesPath).toString("base64");
			await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "snes_test.sfc"); }, snesB64);
			expectedGames = 2;
		}
		snap = await waitForSnapshot(page, (s) => s.library_count === expectedGames, 20000, "roms seeded");

		// Home starts on FAVORITES; tap the SYSTEMS tab with a real touch.
		// (Tabs are centered: with en labels "Systems" spans canvas x 144..204.)
		await sleep(400);
		await touchTap(cdp, pagePoint(174, 12));
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0, 6000, "touch tap switches to SYSTEMS tab");
		checks.equal(snap.ui.tab, 0, "touch tap on the SYSTEMS tab switches Home tab");
		await sleep(300);
		// Game Boy card: system card row then the game rail at canvas y=96..192.
		// Tap the selected game card (center x=240, y=96+48).
		await touchTap(cdp, pagePoint(240, 144));
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "launched with a touch tap on the game card");
		checks.equal(snap.screen, "player", "touch tap on a game card launches the game");
		checks.ok(String(snap.active_core) === "Gambatte", "launched the Game Boy core (" + snap.active_core + ")");
		snap = await waitForSnapshot(page, (s) => s.frames_presented >= 20 && s.ui && s.ui.touchpad_visible === true, 15000, "frames + touch gamepad visible");
		checks.ok(snap.ui.touchpad_visible === true, "touch gamepad becomes visible after touch activity");
		checks.equal(snap.ui.touchpad_system, "Game Boy", "touch gamepad uses the Game Boy layout");
		const gbIds = (snap.ui.touchpad_buttons || []).map((b) => b.id).sort().join(",");
		checks.equal(gbIds, "a,b,down,left,pause,right,select,start,up", "Game Boy layout button set");
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "touch_gb_gamepad.png") });

		// Multi-touch: hold D-pad right + A, slide right -> down, release.
		const right = centerOf(buttonRect(snap, "right"));
		const down = centerOf(buttonRect(snap, "down"));
		const aBtn = centerOf(buttonRect(snap, "a"));
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: right.x, y: right.y, id: 1 }] });
		await sleep(80);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: right.x, y: right.y, id: 1 }, { x: aBtn.x, y: aBtn.y, id: 2 }] });
		await sleep(300);
		let held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 7)) !== 0, "D-pad right reaches the core (mask=" + held.input_mask + ")");
		checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, "A reaches the core at the same time (multi-touch)");
		checks.ok((held.ui.touchpad_pressed || []).includes(7) && (held.ui.touchpad_pressed || []).includes(8), "gamepad reports both buttons pressed");
		// Slide finger 1 from right to down (finger 2 keeps holding A).
		await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: down.x, y: down.y, id: 1 }, { x: aBtn.x, y: aBtn.y, id: 2 }] });
		await sleep(300);
		held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 5)) !== 0 && (Number(held.input_mask) & (1 << 7)) === 0, "sliding the D-pad switches right -> down in the core (mask=" + held.input_mask + ")");
		checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, "the second finger keeps A pressed while sliding");
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await sleep(350);
		held = await snapshot(page);
		checks.equal(Number(held.input_mask), 0, "releasing all touches clears every core button");

		// Touch pause button opens the overlay and pauses the worker.
		const pauseBtn = centerOf(buttonRect(held, "pause"));
		await touchTap(cdp, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "touch pause opens the pause menu");
		checks.ok(snap.panel === "pause" && snap.paused === true, "touching MENU pauses the game and opens the pause menu");
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "touch_gb_pause.png") });
		// Touch the Resume button (first button in the pause panel): derive its
		// window position from the fixed panel geometry (panel x=16..464, y=2..242).
		// Safer: keyboard Escape resumes; afterwards a touch restores touch mode.
		await page.keyboard.press("Escape");
		snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, "resumed");
		checks.ok(snap.paused === false, "Escape resumes the game");
		// Touch the game area (not a control) -> touch mode again, gamepad visible.
		await touchTap(cdp, pagePoint(240, 135));
		await sleep(400);
		snap = await snapshot(page);
		checks.ok(snap.ui.touchpad_visible === true, "touching the game area restores the touch gamepad in auto mode");
		// Pause + task switch via pause menu EXIT using keyboard (navigates menu overlay).
		await touchTap(cdp, centerOf(buttonRect(snap, "pause")));
		await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause opened again");
		for (let i = 0; i < 8; i++) { await page.keyboard.press("ArrowDown"); await sleep(60); }
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "back home");

		// SNES layout (uses the real Snes9x core when the local fixture exists).
		if (fs.existsSync(snesPath)) {
			await sleep(500);
			// SYSTEMS tab (Home state restored to SYSTEMS with Game Boy system index 0).
			// Move to the SNES system card with a touch tap on the right-hand system card area,
			// or simply use keyboard E/R cycling: touch the SNES system card (second system card).
			// System cards: 5 visible slots anchored around center; with 2 systems the selected
			// card slot is index 2 (center) when index 0. Tapping the right neighbor card (slot 3)
			// selects SNES.
			const cardW = 88, gap = 8, totalW = 5 * cardW + 4 * gap;
			const startX = (480 - totalW) / 2;
			const neighborX = startX + 3 * (cardW + gap) + cardW / 2;
			await touchTap(cdp, pagePoint(neighborX, 26 + 27));
			await sleep(400);
			await touchTap(cdp, pagePoint(240, 144));
			snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.ui && s.ui.touchpad_system === "SNES", 45000, "SNES launched via touch");
			checks.equal(snap.ui.touchpad_system, "SNES", "SNES launch shows the SNES touch layout");
			const snesIds = (snap.ui.touchpad_buttons || []).map((b) => b.id).sort().join(",");
			checks.equal(snesIds, "a,b,down,l,left,pause,r,right,select,start,up,x,y", "SNES layout includes X/Y and L/R");
			snap = await waitForSnapshot(page, (s) => s.frames_presented >= 20, 20000, "SNES frames");
			checks.ok(snap.frames_presented >= 20, "Snes9x renders frames after a touch launch (" + snap.frames_presented + ")");
			await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "touch_snes_gamepad.png") });
		} else {
			console.log("  SKIP SNES touch layout (no local snes_test.sfc fixture)");
		}

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		if (realErrors.length > 0) {
			for (const line of realErrors.slice(0, 10)) console.log("    ERR " + line.slice(0, 240));
		}
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

function checkViewport(checks, snap) {
	checks.ok(Array.isArray(snap.viewport) && snap.viewport[0] === 1600 && snap.viewport[1] === 720, "mobile landscape viewport 1600x720 (" + JSON.stringify(snap.viewport) + ")");
}

main();
