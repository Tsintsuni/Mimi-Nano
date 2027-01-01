#!/usr/bin/env node
// Follow-up 39 E2E (desktop + touch): on-demand UI SubViewport redraws.
// Verifies the UI stops repainting while idle on Home, Settings, gameplay,
// pause menu and gallery; input/focus/touch/inertia/sweep animations still
// request redraws; touch scrolling settles and stops.
// Usage: node tests/e2e/ui_redraw.mjs
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, uiPoint, clickUiRect
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8101);
const SHOTS = path.join(projectRoot, "build", "screenshots");

function requireFixture(rel) {
	const p = path.join(projectRoot, rel);
	if (!fs.existsSync(p)) {
		console.error("missing " + p + " (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(2);
	}
	return p;
}

async function idleDelta(page, waitMs = 1100) {
	const a = await snapshot(page);
	await sleep(waitMs);
	const b = await snapshot(page);
	return {
		a, b,
		deltaOnce: Number(b.ui_once_count) - Number(a.ui_once_count),
		deltaContinuous: Number(b.ui_continuous_frames) - Number(a.ui_continuous_frames),
		continuous: !!b.ui_continuous,
		mode: Number(b.ui_update_mode),
	};
}

async function touchDrag(cdp, from, to, steps = 12, stepMs = 16) {
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(from.x), y: Math.round(from.y), id: 1 }] });
	for (let i = 1; i <= steps; i++) {
		const t = i / steps;
		await cdp.send("Input.dispatchTouchEvent", {
			type: "touchMove",
			touchPoints: [{ x: Math.round(from.x + (to.x - from.x) * t), y: Math.round(from.y + (to.y - from.y) * t), id: 1 }]
		});
		await sleep(stepMs);
	}
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

async function main() {
	const checks = new Checks("ui_redraw");
	const gbPath = requireFixture("build/test_roms/synthetic_gb_rtc.gb");
	const gbB64 = fs.readFileSync(gbPath).toString("base64");
	fs.mkdirSync(SHOTS, { recursive: true });
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let serverRef = server;
	try {
		// ---------- Desktop keyboard/mouse flow ------------------------------
		let context = await newContext(browser, { width: 1280, height: 720 });
		let page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(server.url + "/?mimi_test=1");
		await waitForApp(page);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Cheat Test.gb"); }, gbB64);
		await waitForSnapshot(page, (s) => s.screen === "home" && s.library_ready === true && Number(s.library_count) >= 1, 15000, "home ready");
		await sleep(1800); // screen wipe + initial layout settle

		let idle = await idleDelta(page, 1200);
		checks.equal(idle.continuous, false, "Home is not in continuous redraw mode at rest");
		checks.ok(idle.mode === 0, "Home UI SubViewport is UPDATE_DISABLED at rest (mode=" + idle.mode + ")");
		checks.ok(idle.deltaOnce <= 1, "Home idle does not repaint the UI (delta=" + idle.deltaOnce + ", clock tolerance 1)");
		checks.equal(idle.deltaContinuous, 0, "Home runs no continuous frames while idle");

		// Navigation input asks for one repaint; the selection sweep settles.
		const beforeNav = await snapshot(page);
		await page.keyboard.press("ArrowRight");
		await sleep(250);
		const afterNav = await snapshot(page);
		checks.ok(Number(afterNav.ui_once_count) > Number(beforeNav.ui_once_count), "key navigation requests a UI redraw (" + beforeNav.ui_once_count + " -> " + afterNav.ui_once_count + ")");
		await sleep(1400);
		idle = await idleDelta(page, 900);
		checks.ok(idle.deltaOnce <= 1, "selection sweep settles and redraws stop (delta=" + idle.deltaOnce + ")");
		checks.equal(idle.continuous, false, "selection sweep never switches to continuous redraw");
		await page.screenshot({ path: path.join(SHOTS, "ui_redraw_home.png") });

		// Settings: idle stops; focus move redraws; back to Home stops again.
		await page.keyboard.press("v");
		await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings open");
		await sleep(500);
		idle = await idleDelta(page, 1000);
		checks.ok(idle.deltaOnce <= 1, "Settings does not repaint while idle (delta=" + idle.deltaOnce + ")");
		checks.equal(idle.continuous, false, "Settings is request-driven, not continuous");
		const beforeFocus = await snapshot(page);
		await page.keyboard.press("ArrowDown");
		await sleep(300);
		const afterFocus = await snapshot(page);
		checks.ok(Number(afterFocus.ui_once_count) > Number(beforeFocus.ui_once_count), "Settings focus change requests a redraw");
		checks.ok(afterFocus.ui.focus_id && afterFocus.ui.focus_id !== "language", "Settings focus moved down from language (focus=" + afterFocus.ui.focus_id + ")");
		await sleep(400);
		idle = await idleDelta(page, 900);
		checks.ok(idle.deltaOnce <= 1, "Settings stops repainting after the focus move (delta=" + idle.deltaOnce + ")");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after settings");
		await sleep(500);

		// Launch the synthetic GB game (switch to the Systems tab, focus games).
		await sleep(250);
		let homeSnap = await snapshot(page);
		for (let i = 0; i < 4 && !(homeSnap.ui && homeSnap.ui.tab === 0); i++) {
			await page.keyboard.press("e");
			await sleep(300);
			homeSnap = await snapshot(page);
		}
		if (homeSnap.ui && !homeSnap.ui.focus_games) {
			await page.keyboard.press("Enter");
			await sleep(300);
		}
		await page.keyboard.press("Enter");
		await page.waitForFunction(() => {
			const s = window.__mimiTest && window.__mimiTest.snapshot ? window.__mimiTest.snapshot() : null;
			return s && (s.screen === "player" || (s.ui && s.ui.resume_sheet_open === true));
		}, null, { timeout: 15000 });
		let pre = await snapshot(page);
		if (pre.ui && pre.ui.resume_sheet_open === true) {
			await sleep(250);
			await page.keyboard.press("Enter");
		}
		await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && Number(s.frames_presented) >= 20, 40000, "player running");
		// Let the onboarding hint expire (360 frames ~ 6 s) and frames settle.
		await sleep(7200);
		idle = await idleDelta(page, 1100);
		checks.equal(idle.continuous, false, "gameplay is not in continuous redraw mode");
		checks.ok(idle.mode === 0, "gameplay UI SubViewport is UPDATE_DISABLED at rest (mode=" + idle.mode + ")");
		checks.ok(idle.deltaOnce <= 1, "gameplay does not repaint the UI while idle (delta=" + idle.deltaOnce + ")");

		// Pause menu: static overlay, no continuous redraw, focus moves redraw.
		await page.keyboard.down("Shift");
		await page.keyboard.press("Escape");
		await page.keyboard.up("Shift");
		await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true && s.ui && s.ui.pause_buttons && s.ui.pause_buttons.length === 9, 8000, "pause menu");
		await sleep(400);
		idle = await idleDelta(page, 1000);
		checks.equal(idle.continuous, false, "pause menu is request-driven");
		checks.equal(idle.deltaOnce, 0, "pause menu idle does not repaint the UI (delta=" + idle.deltaOnce + ")");
		const beforeMove = await snapshot(page);
		await page.keyboard.press("ArrowDown");
		await sleep(250);
		const afterMove = await snapshot(page);
		checks.ok(Number(afterMove.ui_once_count) > Number(beforeMove.ui_once_count), "pause menu focus move requests a redraw");
		await sleep(200);
		idle = await idleDelta(page, 800);
		checks.equal(idle.deltaOnce, 0, "pause menu stops after focus move (delta=" + idle.deltaOnce + ")");

		// Save gallery: cards play their selection sweep once then settle.
		await page.keyboard.press("ArrowUp");
		await page.keyboard.press("ArrowDown");
		await sleep(120);
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.panel === "gallery" && s.ui && (s.ui.gallery_slots || []).length === 4, 8000, "gallery open");
		await sleep(1400); // 0.8 s selection sweep + settle
		idle = await idleDelta(page, 900);
		checks.equal(idle.continuous, false, "save gallery is not continuous");
		checks.equal(idle.deltaOnce, 0, "save gallery idle does not repaint (delta=" + idle.deltaOnce + ")");
		const beforeSlot = await snapshot(page);
		await page.keyboard.press("ArrowRight");
		await sleep(420); // input watcher redraw + GDScript debug state refresh (4 Hz)
		const afterSlot = await snapshot(page);
		checks.ok(Number(afterSlot.ui_once_count) > Number(beforeSlot.ui_once_count), "gallery slot change requests a redraw");
		await sleep(1400);
		idle = await idleDelta(page, 800);
		checks.equal(idle.deltaOnce, 0, "gallery settles after slot change (delta=" + idle.deltaOnce + ")");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "gallery closed");
		await sleep(200);
		const realErrors = logs.errors.filter((l) => !/favicon\.ico/.test(l));
		checks.equal(realErrors.length, 0, "no console/page errors in desktop flow (got " + realErrors.length + ")");
		if (realErrors.length) console.log("    " + realErrors.slice(0, 5).join("\n    "));
		await context.close();

		// ---------- Touch flow: Settings drag / fling settles ---------------
		context = await newContext(browser, { mobile: true, width: 411, height: 914, deviceScaleFactor: 2 });
		page = await context.newPage();
		const plogs = {};
		attachLogs(page, plogs);
		await page.goto(server.url + "/?mimi_test=1");
		await waitForApp(page);
		await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.settings_rect, 15000, "mobile home ready");
		await sleep(1500);
		let snap = await snapshot(page);
		const settingsRect = snap.ui.settings_rect;
		const cdp = await context.newCDPSession(page);
		// Tap Settings via raw touch (CDP).
		let pt = await uiPoint(page, settingsRect.x + settingsRect.w / 2, settingsRect.y + settingsRect.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pt.x), y: Math.round(pt.y), id: 1 }] });
		await sleep(60);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.row_rects && s.ui.row_rects.length > 5, 8000, "mobile settings open");
		await sleep(400);
		snap = await snapshot(page);
		const scrollRect = snap.ui.scroll_rect;
		const start = await uiPoint(page, scrollRect.x + scrollRect.w * 0.5, scrollRect.y + scrollRect.h * 0.78);
		const end = await uiPoint(page, scrollRect.x + scrollRect.w * 0.5, scrollRect.y + scrollRect.h * 0.28);
		const beforeDrag = await snapshot(page);
		await touchDrag(cdp, start, end, 10, 14);
		await sleep(140);
		const duringFling = await snapshot(page);
		checks.ok(Number(duringFling.ui_once_count) > Number(beforeDrag.ui_once_count), "touch drag/fling requests UI redraws (" + beforeDrag.ui_once_count + " -> " + duringFling.ui_once_count + ")");
		checks.equal(duringFling.ui_continuous, false, "touch fling uses on-demand redraws, not continuous mode");
		checks.ok(Number(duringFling.ui.scroll_vertical) > 0, "settings list scrolled by touch drag (scroll=" + duringFling.ui.scroll_vertical + ")");
		// Wait for the inertia to finish, then for the 1 s scroll-cue fade.
		let settled = null;
		for (let i = 0; i < 80; i++) {
			const s = await snapshot(page);
			const tm = (s.ui && s.ui.touch_main) || {};
			if (!tm.dragging && Math.abs(Number(tm.velocity || 0)) <= 8) { settled = s; break; }
			await sleep(100);
		}
		checks.ok(settled !== null, "fling inertia ends (velocity 0)");
		await sleep(1450);
		idle = await idleDelta(page, 900);
		checks.ok(idle.deltaOnce <= 1, "touch scroll settles and redraws stop (delta=" + idle.deltaOnce + ", touch=" + JSON.stringify(idle.b.ui.touch_main || {}) + ")");
		checks.equal(idle.continuous, false, "touch scroll never enters continuous mode");
		await page.screenshot({ path: path.join(SHOTS, "ui_redraw_settings_touch.png") });
		// Back home by tapping the Back button.
		snap = await snapshot(page);
		const backRect = snap.ui.back_rect;
		pt = await uiPoint(page, backRect.x + backRect.w / 2, backRect.y + backRect.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pt.x), y: Math.round(pt.y), id: 1 }] });
		await sleep(60);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after settings back");
		await sleep(1200);
		idle = await idleDelta(page, 900);
		checks.ok(idle.deltaOnce <= 1, "Home idle after returning from Settings does not repaint (delta=" + idle.deltaOnce + ")");
		const pErr = plogs.errors.filter((l) => !/favicon\.ico/.test(l));
		checks.equal(pErr.length, 0, "no console/page errors in touch flow (got " + pErr.length + ")");
		await context.close();
		await server.stop();
		serverRef = null;
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		try { await browser.close(); } catch (err) { /* ignore */ }
		if (serverRef) await serverRef.stop();
	}
	const ok = checks.summary();
	process.exit(ok ? 0 : 1);
}

main();
