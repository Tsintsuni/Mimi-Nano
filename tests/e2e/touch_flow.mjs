#!/usr/bin/env node
// Touch-first Android-style flow on mobile emulation (1600x720 landscape,
// hasTouch): real CDP touch events drive Home tabs/cards and the on-screen
// gamepad (multi-touch, sliding between D-pad directions, pause button,
// haptics path, system-specific layout for SNES when the fixture exists).
// All tap coordinates come from the responsive debug rects (UI logical px),
// mapped to page CSS px through the canvas rect.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, uiPoint
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8075);

function buttonRect(snap, id) {
	const list = (snap.ui && snap.ui.touchpad_buttons) || [];
	for (const b of list) {
		if (b.id === id) return { x: b.x, y: b.y, w: b.w, h: b.h };
	}
	return null;
}

function centerOf(rect) {
	return { x: rect.x + rect.w / 2, y: rect.y + rect.h / 2 };
}

async function uiTouch(cdp, page, x, y, id = 1) {
	const p = await uiPoint(page, x, y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(p.x), y: Math.round(p.y), id }] });
	await sleep(70);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

async function tapUiRect(cdp, page, rect) {
	const c = centerOf(rect);
	await uiTouch(cdp, page, c.x, c.y);
}

function findRect(list, pred) {
	for (const r of list || []) if (pred(r)) return r;
	return null;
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
		snap = await waitForSnapshot(page, (s) => s.library_count === expectedGames && s.ui && s.ui.tab_rects && s.ui.tab_rects.length === 3, 20000, "roms seeded + home laid out");

		// Home starts on FAVORITES; tap the SYSTEMS tab with a real touch.
		await sleep(350);
		await tapUiRect(cdp, page, snap.ui.tab_rects[0]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0 && s.ui.system_rects && s.ui.system_rects.length > 0, 6000, "touch tap switches to SYSTEMS tab");
		checks.equal(snap.ui.tab, 0, "touch tap on the SYSTEMS tab switches Home tab");
		checks.ok(snap.ui.tab_rects.every((r) => r.h >= 44), "HOME tabs are large touch targets (>=44px high)");
		await sleep(300);
		// Tap the selected game card (from debug rects) to launch.
		snap = await snapshot(page);
		let selectedGame = findRect(snap.ui.game_rects, (r) => r.selected);
		checks.ok(!!selectedGame, "selected game card exposes a debug rect");
		await tapUiRect(cdp, page, selectedGame);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "launched with a touch tap on the game card");
		checks.equal(snap.screen, "player", "touch tap on a game card launches the game");
		checks.ok(String(snap.active_core) === "Gambatte", "launched the Game Boy core (" + snap.active_core + ")");
		snap = await waitForSnapshot(page, (s) => s.frames_presented >= 20 && s.ui && s.ui.touchpad_visible === true, 15000, "frames + touch gamepad visible");
		checks.ok(snap.ui.touchpad_visible === true, "touch gamepad becomes visible after touch activity");
		checks.equal(snap.ui.touchpad_system, "Game Boy", "touch gamepad uses the Game Boy layout");
		const gbIds = (snap.ui.touchpad_buttons || []).map((b) => b.id).sort().join(",");
		checks.equal(gbIds, "a,b,down,fast_forward,left,pause,rewind,right,select,start,up", "Game Boy layout button set");
		checks.ok((snap.ui.touchpad_buttons || []).every((b) => b.w >= 48 && b.h >= 48), "landscape touch controls are >= 48px");
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "touch_gb_gamepad.png") });

		// Multi-touch: hold D-pad right + A, slide right -> down, release.
		const right = centerOf(buttonRect(snap, "right"));
		const down = centerOf(buttonRect(snap, "down"));
		const aBtn = centerOf(buttonRect(snap, "a"));
		const pRight = await uiPoint(page, right.x, right.y);
		const pDown = await uiPoint(page, down.x, down.y);
		const pA = await uiPoint(page, aBtn.x, aBtn.y);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pRight.x), y: Math.round(pRight.y), id: 1 }] });
		await sleep(80);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pRight.x), y: Math.round(pRight.y), id: 1 }, { x: Math.round(pA.x), y: Math.round(pA.y), id: 2 }] });
		await sleep(300);
		let held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 7)) !== 0, "D-pad right reaches the core (mask=" + held.input_mask + ")");
		checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, "A reaches the core at the same time (multi-touch)");
		checks.ok((held.ui.touchpad_pressed || []).includes(7) && (held.ui.touchpad_pressed || []).includes(8), "gamepad reports both buttons pressed");
		// Slide finger 1 from right to down (finger 2 keeps holding A).
		await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: Math.round(pDown.x), y: Math.round(pDown.y), id: 1 }, { x: Math.round(pA.x), y: Math.round(pA.y), id: 2 }] });
		await sleep(300);
		held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 5)) !== 0 && (Number(held.input_mask) & (1 << 7)) === 0, "sliding the D-pad switches right -> down in the core (mask=" + held.input_mask + ")");
		checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, "the second finger keeps A pressed while sliding");
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await sleep(350);
		held = await snapshot(page);
		checks.equal(Number(held.input_mask), 0, "releasing all touches clears every core button");

		// Touch pause button opens the overlay and pauses the worker.
		await tapUiRect(cdp, page, buttonRect(held, "pause"));
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "touch pause opens the pause menu");
		checks.ok(snap.panel === "pause" && snap.paused === true, "touching MENU pauses the game and opens the pause menu");
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "touch_gb_pause.png") });
		// Resume with Escape, then touch the game area (not a control) ->
		// touch mode again, gamepad visible.
		await page.keyboard.press("Escape");
		snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, "resumed");
		checks.ok(snap.paused === false, "Escape resumes the game");
		const video = snap.video_rect || { x: 0, y: 0, w: 1600, h: 720 };
		await uiTouch(cdp, page, video.x + video.w * 0.5, video.y + video.h * 0.5);
		await sleep(400);
		snap = await snapshot(page);
		checks.ok(snap.ui.touchpad_visible === true, "touching the game area restores the touch gamepad in auto mode");
		// Pause + EXIT using the pause menu buttons via real touches.
		const pauseBtn = buttonRect(snap, "pause");
		await tapUiRect(cdp, page, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause opened again");
		const exitBtn = findRect(snap.ui.pause_buttons, (b) => b.id === "exit");
		checks.ok(!!exitBtn, "pause menu exposes tappable button rects");
		await sleep(300);
		await tapUiRect(cdp, page, exitBtn);
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "back home");

		// SNES layout (uses the real Snes9x core when the local fixture exists).
		if (fs.existsSync(snesPath)) {
			await sleep(500);
			snap = await snapshot(page);
			const snesIndex = (snap.ui.systems || []).indexOf("SNES");
			const snesCard = findRect(snap.ui.system_rects, (r) => r.index === snesIndex);
			checks.ok(!!snesCard && snesCard.w >= 80, "SNES system card is a large touch target");
			await tapUiRect(cdp, page, snesCard);
			snap = await waitForSnapshot(page, (s) => s.ui && s.ui.system_name === "SNES", 6000, "SNES system selected by touch");
			await sleep(300);
			snap = await snapshot(page);
			const snesGame = findRect(snap.ui.game_rects, (r) => r.selected);
			checks.ok(!!snesGame, "SNES game card rect present");
			await tapUiRect(cdp, page, snesGame);
			snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.ui && s.ui.touchpad_system === "SNES", 45000, "SNES launched via touch");
			checks.equal(snap.ui.touchpad_system, "SNES", "SNES launch shows the SNES touch layout");
			const snesIds = (snap.ui.touchpad_buttons || []).map((b) => b.id).sort().join(",");
			checks.equal(snesIds, "a,b,down,fast_forward,l,left,pause,r,rewind,right,select,start,up,x,y", "SNES layout includes X/Y and L/R plus transport controls");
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
