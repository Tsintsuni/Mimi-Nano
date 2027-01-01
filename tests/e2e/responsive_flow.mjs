#!/usr/bin/env node
// Responsive touch-first UI flow on mobile emulation: portrait (411x914) and
// landscape (914x411) with real touch events. Verifies the UI fills the
// window, controls are large enough to tap (>= 48 logical px), Home uses a
// paged cover grid in portrait, the player lays out a touch deck below the
// video in portrait, rotation keeps the emulation session alive, and every
// overlay (pause, gallery, rewind, shaders, core options, confirm, keyboard,
// Settings/Controller/Core screens, install CTA) lays out inside the screen.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, uiPoint, acceptQuickResumeIfShown
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8085);
const SHOTS = path.join(projectRoot, "build", "screenshots", "responsive");

async function press(page, keys, waitMs = 90) {
	for (const key of keys) {
		await page.keyboard.press(key);
		await sleep(waitMs);
	}
}

function centerOf(rect) { return { x: rect.x + rect.w / 2, y: rect.y + rect.h / 2 }; }

async function tapRect(page, cdp, rect) {
	const c = centerOf(rect);
	const p = await uiPoint(page, c.x, c.y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(p.x), y: Math.round(p.y), id: 1 }] });
	await sleep(70);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

function byId(list, id) { return (list || []).find((b) => b.id === id) || null; }

function inside(rect, box, tol = 1.0) {
	return rect.x >= box.x - tol && rect.y >= box.y - tol && rect.x + rect.w <= box.x + box.w + tol && rect.y + rect.h <= box.y + box.h + tol;
}

function overlaps(a, b) {
	return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
}

function layoutOk(checks, label, buttons, safe, minSize) {
	let ok = buttons.length > 0;
	let tiny = "";
	let outside = "";
	let overlap = "";
	for (const b of buttons) {
		if (b.w + 0.01 < minSize || b.h + 0.01 < minSize) { ok = false; tiny = `${b.id} ${b.w.toFixed(0)}x${b.h.toFixed(0)}`; }
		if (!inside(b, safe, 1.5)) { ok = false; outside = `${b.id} (${b.x.toFixed(0)},${b.y.toFixed(0)},${b.w.toFixed(0)}x${b.h.toFixed(0)})`; }
	}
	for (let i = 0; i < buttons.length; i++) {
		for (let j = i + 1; j < buttons.length; j++) {
			if (overlaps(buttons[i], buttons[j])) { ok = false; overlap = `${buttons[i].id}/${buttons[j].id}`; }
		}
	}
	checks.ok(ok, label + (tiny ? " tiny:" + tiny : "") + (outside ? " outside:" + outside : "") + (overlap ? " overlap:" + overlap : ""));
}

async function main() {
	const checks = new Checks("responsive_flow");
	fs.mkdirSync(SHOTS, { recursive: true });
	const gbB64 = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb")).toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let page = null;
	try {
		// ---------- 1. Empty home in portrait: big full-width ADD GAMES --------
		{
			const ctx = await newContext(browser, { width: 411, height: 914, mobile: true, deviceScaleFactor: 1.75 });
			const p = await ctx.newPage();
			const logs = {};
			attachLogs(p, logs);
			await p.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
			await waitForApp(p, 60000);
			const s = await waitForSnapshot(p, (x) => x.ui && x.ui.library_empty === true && x.ui.add_button_rect && x.ui.add_button_rect.w > 0, 8000, "empty home laid out");
			checks.ok(s.ui_size[0] === 411 && s.ui_size[1] === 914, "portrait logical canvas matches CSS viewport (" + JSON.stringify(s.ui_size) + ")");
			checks.ok(s.ui_orientation === "portrait", "UI reports portrait orientation");
			checks.ok(s.fit_rect.w === 411 && s.fit_rect.h === 914, "UI canvas fills the window (no letterboxing)");
			const add = s.ui.add_button_rect;
			checks.ok(add.w >= 300 && add.h >= 48 && add.x >= 8 && add.x + add.w <= 403, "empty-state ADD GAMES fills the portrait body width and is >= 48px high (" + JSON.stringify(add) + ")");
			checks.ok((s.ui.tab_rects || []).every((r) => r.h >= 44 && r.w >= 100), "portrait Home tabs are three wide, >= 44px high targets");
			checks.ok((s.ui.tab_rects || []).every((r) => inside(r, { x: 0, y: 0, w: 411, h: 914 })), "Home tabs fit inside the portrait window");
			await p.screenshot({ path: path.join(SHOTS, "portrait_home_empty.png") });
			const errs = (logs.errors || []).filter((l) => !/favicon\.ico/.test(l));
			checks.ok(errs.length === 0, "portrait empty home has no console errors");
			await ctx.close();
		}

		// ---------- 2. Main mobile portrait flow -------------------------------
		const context = await newContext(browser, { width: 411, height: 914, mobile: true, deviceScaleFactor: 1.75 });
		page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		const cdp = await context.newCDPSession(page);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 60000);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Synthetic GB.gb"); }, gbB64);
		let snap = await waitForSnapshot(page, (s) => s.library_count === 1 && s.ui && s.ui.library_empty === false, 15000, "rom seeded");

		// Import CTA: dispatch a fake beforeinstallprompt and check Home shows a
		// tappable INSTALL APP button that calls prompt().
		await page.evaluate(() => {
			const ev = new Event("beforeinstallprompt");
			ev.prompt = () => { window.__mimiPrompted = true; };
			ev.userChoice = Promise.resolve({ outcome: "accepted" });
			window.dispatchEvent(ev);
		});
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.install_visible === true && s.ui.install_rect && s.ui.install_rect.w > 0, 6000, "install CTA visible");
		checks.ok(snap.ui.install_rect.h >= 44 && snap.ui.install_rect.w >= 300, "portrait INSTALL APP CTA is a large full-width button");
		await tapRect(page, cdp, snap.ui.install_rect);
		await waitForSnapshot(page, (s) => s.ui && s.ui.message_key === "settings.install_prompt", 5000, "install prompt invoked");
		checks.equal(await page.evaluate(() => window.__mimiPrompted === true), true, "tapping the Home INSTALL APP CTA calls prompt()");

		// Pause layout: settings via the header button (touch), keyboard reach.
		await tapRect(page, cdp, snap.ui.settings_rect);
		await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language" && s.ui.row_rects, 8000, "settings opened by touch");
		await sleep(450);
		snap = await snapshot(page);
		checks.ok(snap.ui.row_rects.length >= 14, "Settings exposes all rows (" + snap.ui.row_rects.length + ")");
		checks.ok(snap.ui.row_rects.every((r) => r.h >= 48 && r.w >= 350), "Settings rows are full-width >= 48px targets");
		checks.ok(snap.ui.back_rect && snap.ui.back_rect.h >= 48 && snap.ui.back_rect.w >= 350, "Settings BACK is a full-width 48px row");
		checks.ok(snap.ui.row_rects.every((r) => r.x >= 0 && r.x + r.w <= 411), "Settings rows fit the portrait width");
		// Touch a 3-option ChoiceRow: opens the bottom sheet; one tap selects.
		const tcRow = snap.ui.row_rects.find((r) => r.id === "touch_controls");
		checks.ok(!!tcRow, "TOUCH CONTROLS row rect present");
		const pickTouch = async (optionIndex, expected) => {
			await tapRect(page, cdp, tcRow);
			const open = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === true && s.ui.picker && s.ui.picker.count === 3, 4000, "touch controls picker");
			await tapRect(page, cdp, open.ui.picker.option_rects[optionIndex]);
			return await waitForSnapshot(page, (s) => s.touch_controls === expected && s.ui && s.ui.picker_open === false, 4000, "touch controls " + expected);
		};
		await pickTouch(1, "on");
		await pickTouch(2, "off");
		await pickTouch(0, "auto");
		checks.ok(true, "tapping TOUCH CONTROLS opens the single-choice sheet and selects auto -> on -> off -> auto");
		await sleep(300);
		// Focus-follow: every row reachable with D-pad and scrolled into view.
		await press(page, Array(16).fill("ArrowUp"), 50);
		await waitForSnapshot(page, (s) => s.ui.focus_id === "language", 5000, "focus reset to language");
		let reachOk = true;
		let hiddenRow = "";
		const seen = new Set();
		let prevFocus = (await snapshot(page)).ui.focus_id;
		seen.add(prevFocus);
		for (let i = 0; i < 18; i++) {
			await page.keyboard.press("ArrowDown");
			await sleep(90);
			const s = await waitForSnapshot(page, (x) => x.ui.focus_id !== prevFocus, 2500, "focus moved down").catch(() => null);
			if (!s) { await sleep(50); const last = await snapshot(page); if (last.ui.focus_id === prevFocus) break; continue; }
			prevFocus = s.ui.focus_id;
			seen.add(prevFocus);
			const row = (s.ui.row_rects || []).find((r) => r.id === prevFocus);
			const sc = s.ui.scroll_rect;
			if (prevFocus && prevFocus !== "back" && row && sc) {
				if (row.y < sc.y - 1 || row.y + row.h > sc.y + sc.h + 1) { reachOk = false; hiddenRow = prevFocus; }
			}
		}
		checks.ok(reachOk && seen.size >= 18, "all Settings rows are reachable by D-pad and scrolled into view" + (hiddenRow ? " (hidden " + hiddenRow + ")" : "") + " seen=" + seen.size);
		await page.screenshot({ path: path.join(SHOTS, "portrait_settings.png") });
		// Focus is near the end; go back to language, then 10 rows down to CONTROLLER MAPPING.
		await press(page, Array(20).fill("ArrowUp"), 40);
		await waitForSnapshot(page, (s) => s.ui.focus_id === "language", 5000, "focus back to language");
		for (let i = 0; i < 15; i++) {
			const before = (await snapshot(page)).ui.focus_id;
			await page.keyboard.press("ArrowDown");
			await sleep(60);
			await waitForSnapshot(page, (s) => s.ui.focus_id !== before, 2500, "focus down " + i).catch(() => {});
		}
		snap = await waitForSnapshot(page, (s) => s.ui.focus_id === "controller_mapping", 4000, "controller mapping focused");
		const cmRow = snap.ui.row_rects.find((r) => r.id === "controller_mapping");
		await tapRect(page, cdp, cmRow);
		await waitForSnapshot(page, (s) => s.screen === "controller_settings" && s.ui && s.ui.row_rects && s.ui.row_rects.length > 0, 8000, "controller settings opened by touch");
		await sleep(450);
		snap = await snapshot(page);
		checks.ok(snap.ui.row_rects.every((r) => r.h >= 48 && r.w >= 350), "controller remap rows are full-width >= 48px targets");
		checks.ok(snap.ui.back_rect && snap.ui.back_rect.h >= 48, "controller remap BACK button is >= 48px");
		checks.ok(snap.ui.row_rects.every((r) => r.x >= 0 && r.x + r.w <= 411), "controller remap rows fit the portrait width");
		checks.ok(snap.ui.row_rects.some((r) => r.y >= 0 && r.y + r.h <= 914), "controller remap rows are visible in the portrait window");
		await page.screenshot({ path: path.join(SHOTS, "portrait_controller.png") });
		await tapRect(page, cdp, snap.ui.back_rect);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui.focus_id === "controller_mapping", 6000, "back to settings with focus restored");
		checks.ok(true, "tapping controller BACK returns to Settings with focus restored");
		// Core options list in portrait.
		await sleep(250);
		await press(page, ["ArrowUp"], 120);
		await waitForSnapshot(page, (s) => s.ui.focus_id === "core_options", 4000, "core options row focused");
		await press(page, ["Enter"], 100);
		await waitForSnapshot(page, (s) => s.screen === "core_settings" && s.ui && s.ui.core_rects && s.ui.core_rects.length === 4, 6000, "core settings");
		await sleep(450);
		snap = await snapshot(page);
		checks.ok(snap.ui.core_rects.every((r) => r.h >= 48 && r.w >= 350), "core list rows are full-width >= 48px targets");
		checks.ok(snap.ui.back_rect && snap.ui.back_rect.h >= 48, "core list BACK button >= 48px");
		await tapRect(page, cdp, snap.ui.back_rect);
		await waitForSnapshot(page, (s) => s.screen === "settings", 6000, "back from core list");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.tab_rects && s.ui.tab_rects.length === 3, 6000, "home from settings");
		await sleep(400);
		snap = await snapshot(page);
		checks.ok(snap.ui_size[0] === 411, "still portrait after Settings round-trip");
		// Home restores its tab; switch to SYSTEMS with a touch for the search test.
		await tapRect(page, cdp, snap.ui.tab_rects[0]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0 && s.ui.game_count === 1 && s.ui.system_rects && s.ui.system_rects.length > 0, 6000, "systems tab active");
		checks.ok(snap.ui.geom.portrait === true, "Home uses the portrait composition");
		const sysSel = snap.ui.system_rects.find((r) => r.selected);
		checks.ok(sysSel && sysSel.w >= 110 && sysSel.h >= 48 && sysSel.y + sysSel.h <= snap.ui.geom.body.y, "portrait system card is large and above the grid");
		const gridRects = snap.ui.game_rects || [];
		checks.ok(gridRects.length === 1 && gridRects[0].w >= 110 && gridRects[0].h >= 140, "portrait game card is a large cover tile (" + (gridRects[0] ? gridRects[0].w + "x" + gridRects[0].h : "none") + ")");
		await page.screenshot({ path: path.join(SHOTS, "portrait_home_systems.png") });

		// Search keyboard in portrait: touch keys, Clear, Accept.
		await tapRect(page, cdp, snap.ui.search_rect);
		await waitForSnapshot(page, (s) => s.ui.search_open === true && s.ui.keyboard && s.ui.keyboard.keys && s.ui.keyboard.keys.length >= 26, 6000, "keyboard open");
		await sleep(350);
		snap = await snapshot(page);
		const kb = snap.ui.keyboard;
		checks.ok(kb.keys.every((k) => k.w >= 30 && k.h >= 40), "keyboard keys are >= 30x40 touch targets (" + JSON.stringify(kb.keys[0]) + ")");
		checks.ok(kb.accept && kb.accept.h >= 44 && kb.accept.w >= 120 && kb.cancel.h >= 44, "keyboard Accept/Cancel are large buttons");
		checks.ok(inside(kb.panel, { x: 0, y: 0, w: 411, h: 914 }), "keyboard panel fits the portrait window");
		await page.screenshot({ path: path.join(SHOTS, "portrait_keyboard.png") });
		const zKey = kb.keys.find((k) => k.text === "z");
		await tapRect(page, cdp, zKey);
		await tapRect(page, cdp, zKey);
		await tapRect(page, cdp, kb.accept);
		snap = await waitForSnapshot(page, (s) => s.ui.search_open === false && s.ui.game_count === 0, 6000, "search filtered to zero games");
		checks.ok(true, "typing 'zz' and accepting filters the library to zero matches");
		await tapRect(page, cdp, snap.ui.search_rect);
		await waitForSnapshot(page, (s) => s.ui.search_open === true && s.ui.keyboard && s.ui.keyboard.clear && s.ui.keyboard.clear.w > 0, 6000, "keyboard reopen");
		await sleep(300);
		snap = await snapshot(page);
		await tapRect(page, cdp, snap.ui.keyboard.clear);
		await tapRect(page, cdp, snap.ui.keyboard.accept);
		snap = await waitForSnapshot(page, (s) => s.ui.search_open === false && s.ui.game_count === 1, 6000, "search cleared");
		checks.ok(true, "clearing the query restores the library");

		// Launch via touch.
		await tapRect(page, cdp, (snap.ui.game_rects || []).find((r) => r.selected) || snap.ui.game_rects[0]);
		await acceptQuickResumeIfShown(page);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 10 && s.ui && s.ui.touchpad_visible === true, 40000, "player portrait ready");
		const romId = snap.active_rom_id;
		checks.ok(romId && romId.length === 64, "player launched from the portrait grid");
		// Portrait deck geometry.
		const pv = snap.video_rect;
		checks.ok(Math.abs(pv.w - 411) < 1.5 && pv.y >= 8 && pv.y + pv.h <= 914 * 0.6, "portrait video uses the full width at the top (" + JSON.stringify(pv) + ")");
		const padButtons = snap.ui.touchpad_buttons || [];
		const deckSafe = { x: 0, y: pv.y + pv.h + 4, w: 411, h: 914 - (pv.y + pv.h + 4) };
		layoutOk(checks, "portrait touch deck: 9 controls >= 48px, no overlap, inside the deck below the video", padButtons, deckSafe, 48);
		const dpadRight = byId(padButtons, "right");
		const faceA = byId(padButtons, "a");
		const pillStart = byId(padButtons, "start");
		const pauseBtn = byId(padButtons, "pause");
		checks.ok(dpadRight.x < 205 && faceA.x > 205 && faceA.w >= 60, "portrait D-pad is left, face buttons right and large");
		checks.ok(pillStart.y + pillStart.h > 860 && pillStart.w >= 100, "portrait Start/Select pills sit at the bottom of the deck");
		checks.ok(pauseBtn.y < dpadRight.y && Math.abs(pauseBtn.x + pauseBtn.w / 2 - 205.5) < 4, "portrait MENU button is centered at the top of the deck");
		checks.ok(padButtons.every((b) => !overlaps(b, pv)), "no portrait touch control covers the game video");
		await page.screenshot({ path: path.join(SHOTS, "portrait_player.png") });
		// Multi-touch in the portrait deck.
		const pRight = await uiPoint(page, dpadRight.x + dpadRight.w / 2, dpadRight.y + dpadRight.h / 2);
		const pA = await uiPoint(page, faceA.x + faceA.w / 2, faceA.y + faceA.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pRight.x), y: Math.round(pRight.y), id: 1 }] });
		await sleep(60);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pRight.x), y: Math.round(pRight.y), id: 1 }, { x: Math.round(pA.x), y: Math.round(pA.y), id: 2 }] });
		await sleep(300);
		let held = await snapshot(page);
		checks.ok((Number(held.input_mask) & (1 << 7)) !== 0 && (Number(held.input_mask) & (1 << 8)) !== 0, "portrait multi-touch reaches the core (mask=" + held.input_mask + ")");
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await sleep(250);

		// ---------- Pause menu (portrait) ------------------------------------
		await tapRect(page, cdp, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true && s.ui.pause_buttons && s.ui.pause_buttons.length === 8, 8000, "pause menu portrait");
		const pbs = snap.ui.pause_buttons;
		checks.ok(pbs.every((b) => b.h >= 48 && b.w >= 300 && b.x >= 8 && b.x + b.w <= 403), "portrait pause buttons are full-width >= 48px targets");
		checks.ok(new Set(pbs.map((b) => Math.round(b.x))).size === 1, "portrait pause menu is a single column");
		checks.ok(pbs.every((b, i) => i === 0 || b.y >= pbs[i - 1].y + pbs[i - 1].h - 1), "portrait pause buttons do not overlap");
		await page.screenshot({ path: path.join(SHOTS, "portrait_pause.png") });
		await tapRect(page, cdp, byId(pbs, "resume"));
		await waitForSnapshot(page, (s) => s.panel === "" && s.paused === false, 6000, "resumed by touch");

		// ---------- Save gallery + confirm (portrait) -------------------------
		await tapRect(page, cdp, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause again");
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "gallery"));
		snap = await waitForSnapshot(page, (s) => s.panel === "gallery" && (s.ui.gallery_slots || []).length === 4, 8000, "gallery portrait");
		const slots = snap.ui.gallery_slots;
		const slotCols = new Set(slots.map((r) => Math.round(r.x)));
		const slotRows = new Set(slots.map((r) => Math.round(r.y)));
		checks.ok(slots.every((r) => r.w >= 150 && r.h >= 150) && slotCols.size === 2 && slotRows.size === 2, "portrait gallery is a 2x2 grid of large cards");
		checks.ok(inside({ x: slots[0].x, y: slots[0].y, w: 1, h: 1 }, { x: 0, y: 0, w: 411, h: 914 }) && slots.every((r) => r.x + r.w <= 411), "gallery cards fit the portrait width");
		const gbtns = snap.ui.gallery_buttons;
		checks.ok(gbtns.length === 4 && gbtns.every((b) => b.h >= 48 && b.w >= 150), "portrait gallery actions are a 2x2 grid of wide buttons");
		// Save slot 1 (empty -> saves immediately), then load it via confirm.
		await tapRect(page, cdp, slots[0]);
		snap = await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true && s.pending_ops === 0, 10000, "slot 1 saved by touch");
		checks.ok(true, "tapping slot 1 saves a state");
		await sleep(500);
		snap = await snapshot(page);
		const slots2 = snap.ui.gallery_slots || slots;
		await tapRect(page, cdp, slots2[0]);
		snap = await waitForSnapshot(page, (s) => s.ui.gallery_confirm === true && s.ui.confirm_modal && s.ui.confirm_modal.confirm && s.ui.confirm_modal.confirm.w > 0, 6000, "load confirm modal");
		const cm = snap.ui.confirm_modal;
		checks.ok(cm.cancel && cm.cancel.h >= 48 && cm.confirm.h >= 48 && cm.cancel.w >= 120, "load confirmation buttons are >= 48px high");
		checks.ok(inside(cm.confirm, { x: 0, y: 0, w: 411, h: 914 }) && inside(cm.cancel, { x: 0, y: 0, w: 411, h: 914 }), "confirmation buttons fit the portrait window");
		await page.screenshot({ path: path.join(SHOTS, "portrait_gallery_confirm.png") });
		await tapRect(page, cdp, cm.confirm);
		snap = await waitForSnapshot(page, (s) => s.ui.gallery_confirm === false && s.panel === "gallery", 8000, "state loaded and confirm closed");
		checks.ok(true, "confirming loads the state and returns to the gallery");
		await tapRect(page, cdp, byId(snap.ui.gallery_buttons, "back"));
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "gallery back to pause");
		await sleep(350); // pause open guard (touch release safety)
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "resume"));
		await waitForSnapshot(page, (s) => s.panel === "" && s.paused === false, 6000, "resumed after gallery");

		// ---------- Rewind (portrait) -----------------------------------------
		await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 2, 15000, "rewind entries");
		await tapRect(page, cdp, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause for rewind");
		await sleep(350);
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "rewind"));
		snap = await waitForSnapshot(page, (s) => s.panel === "rewind" && s.ui.rewind_buttons && s.ui.rewind_buttons.length === 4, 8000, "rewind portrait");
		const rbtns = snap.ui.rewind_buttons;
		checks.ok(rbtns.every((b) => b.h >= 48 && b.w >= 150), "portrait rewind actions are 2x2 wide buttons");
		checks.ok(new Set(rbtns.map((b) => Math.round(b.x))).size === 2 && new Set(rbtns.map((b) => Math.round(b.y))).size === 2, "portrait rewind actions form a 2x2 grid");
		await page.screenshot({ path: path.join(SHOTS, "portrait_rewind.png") });
		await tapRect(page, cdp, byId(rbtns, "restore"));
		await waitForSnapshot(page, (s) => s.panel === "" && s.paused === false, 8000, "rewind restored");
		checks.ok(true, "tapping Restore in the portrait rewind carousel resumes gameplay");

		// ---------- Shaders bottom sheet (portrait) ---------------------------
		await tapRect(page, cdp, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause for shaders");
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "shaders"));
		snap = await waitForSnapshot(page, (s) => s.panel === "shaders" && s.ui.shader_buttons && s.ui.shader_buttons.length === 2, 8000, "shader sheet portrait");
		const sbtn = snap.ui.shader_buttons;
		checks.ok(sbtn.every((b) => b.h >= 48 && b.w >= 300), "portrait shader sheet buttons are full-width >= 48px");
		checks.ok(snap.ui.shader_focus.startsWith("row:"), "shader sheet focuses the scaler row");
		const videoDuringShader = snap.video_rect;
		await press(page, ["ArrowRight", "ArrowRight"], 250);
		await waitForSnapshot(page, (s) => s.ui.shader_scaler === "bilinear", 5000, "scaler changed to bilinear by keyboard");
		checks.ok(true, "shader scaler cycles live from the portrait sheet");
		await press(page, ["ArrowLeft", "ArrowLeft"], 250);
		await waitForSnapshot(page, (s) => s.ui.shader_scaler === "none", 5000, "scaler back to none");
		await page.screenshot({ path: path.join(SHOTS, "portrait_shaders.png") });
		await tapRect(page, cdp, byId(sbtn, "close"));
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "shader sheet closed by touch");
		checks.ok(snap.video_rect.w === videoDuringShader.w, "game video rect unchanged after closing the shader sheet");
		await sleep(350); // pause open guard (touch release safety)

		// ---------- Core options (portrait) -----------------------------------
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "core_settings"));
		snap = await waitForSnapshot(page, (s) => s.panel === "core_options" && s.ui.core_options_buttons && s.ui.core_options_buttons.length === 2, 8000, "core options portrait");
		const cob = snap.ui.core_options_buttons;
		checks.ok(cob.every((b) => b.h >= 48 && b.w >= 300), "portrait core options buttons are full-width >= 48px");
		const changedBefore = Number(snap.options_changed || 0);
		await press(page, ["Enter"], 250);
		await waitForSnapshot(page, (s) => Number(s.options_changed) > changedBefore, 5000, "core option changed");
		checks.ok(true, "Enter changes the focused core option");
		await page.screenshot({ path: path.join(SHOTS, "portrait_core_options.png") });
		await tapRect(page, cdp, byId(cob, "close"));
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "core options closed by touch");
		await sleep(350); // pause open guard

		// ---------- Reset confirm + Exit (portrait) ---------------------------
		let ps = await snapshot(page);
		await tapRect(page, cdp, byId(ps.ui.pause_buttons, "reset"));
		snap = await waitForSnapshot(page, (s) => s.ui.confirm_modal && s.ui.confirm_modal.source === "player" && s.ui.confirm_modal.confirm && s.ui.confirm_modal.confirm.w > 0, 6000, "reset confirm modal");
		const rc = snap.ui.confirm_modal;
		checks.ok(rc.cancel.h >= 48 && rc.confirm.h >= 48 && rc.cancel.w >= 100, "reset confirmation buttons are >= 48px high");
		await tapRect(page, cdp, rc.cancel);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && !(s.ui.confirm_modal && s.ui.confirm_modal.confirm), 5000, "reset cancelled");
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "reset"));
		snap = await waitForSnapshot(page, (s) => s.ui.confirm_modal && s.ui.confirm_modal.confirm, 5000, "reset confirm again");
		await tapRect(page, cdp, snap.ui.confirm_modal.confirm);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true && !(s.ui.confirm_modal && s.ui.confirm_modal.confirm), 8000, "reset confirmed");
		checks.ok(true, "Reset asks for confirmation and completes back to the pause menu");
		await sleep(350); // pause menu re-opened after the reset
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "exit"));
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.active_game === "" && s.frames_presented >= 0, 8000, "home after exit");
		checks.ok(snap.screen === "home" && snap.ui && snap.ui.tab === 0, "EXIT returns to Home (SYSTEMS tab restored)");

		// ---------- Rotation during gameplay ----------------------------------
		await sleep(400);
		snap = await snapshot(page);
		const sysRect = (snap.ui.system_rects || []).find((r) => r.selected) || (snap.ui.system_rects || [])[0];
		await tapRect(page, cdp, sysRect);
		await sleep(250);
		snap = await snapshot(page);
		let gameRect = (snap.ui.game_rects || []).find((r) => r.selected) || (snap.ui.game_rects || [])[0];
		if (!(await snapshot(page)).ui.focus_games) {
			// Tapping the system card focused the games; tap the selected game.
		}
		await tapRect(page, cdp, gameRect);
		await acceptQuickResumeIfShown(page);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 10, 40000, "relaunch for rotation");
		const rotRom = snap.active_rom_id;
		await page.setViewportSize({ width: 914, height: 411 });
		snap = await waitForSnapshot(page, (s) => s.ui_size && s.ui_size[0] === 914 && s.ui_size[1] === 411 && s.ui_orientation === "landscape" && s.video_rect && s.video_rect.w > 100 && s.video_rect.h > 100, 8000, "rotated to landscape");
		checks.ok(snap.screen === "player" && snap.startup_state === 1 && snap.active_rom_id === rotRom, "rotating to landscape keeps the running session");
		const landVideo = snap.video_rect;
		checks.ok(landVideo.y >= 20 && landVideo.y + landVideo.h <= 411 && landVideo.h < 411 && Math.abs(landVideo.x - (914 - landVideo.w) / 2) < 1.5, "landscape video is aspect-fit in the control-free centre region (" + JSON.stringify(landVideo) + ")");
		const framesAtRotate = Number(snap.frames_presented);
		await sleep(900);
		const afterRotate = await snapshot(page);
		checks.ok(Number(afterRotate.frames_presented) > framesAtRotate + 5, "frames keep presenting after rotation (" + framesAtRotate + " -> " + afterRotate.frames_presented + ")");
		const landPad = afterRotate.ui.touchpad_buttons || [];
		layoutOk(checks, "landscape touch controls after rotation: >= 48px, no overlap, inside the window", landPad, { x: 0, y: 0, w: 914, h: 411 }, 48);
		checks.ok(landPad.every((b) => !overlaps(b, landVideo)), "landscape touch controls never overlap the game video (top strip + side panels)");
		await page.screenshot({ path: path.join(SHOTS, "landscape_player.png") });
		// Pause menu in landscape: 2x4 grid.
		await tapRect(page, cdp, byId(landPad, "pause"));
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.ui.pause_buttons && s.ui.pause_buttons.length === 8, 8000, "landscape pause");
		const lpbs = snap.ui.pause_buttons;
		checks.ok(lpbs.every((b) => b.h >= 48 && b.w >= 300), "landscape pause buttons are >= 48px high and wide");
		checks.ok(new Set(lpbs.map((b) => Math.round(b.x))).size === 2, "landscape pause menu is a 2-column grid");
		checks.ok(lpbs.every((b) => b.x >= 0 && b.x + b.w <= 914 && b.y >= 0 && b.y + b.h <= 411), "landscape pause grid fits the window");
		await page.screenshot({ path: path.join(SHOTS, "landscape_pause.png") });
		await tapRect(page, cdp, byId(lpbs, "resume"));
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed in landscape");
		// Rotate back to portrait.
		await page.setViewportSize({ width: 411, height: 914 });
		snap = await waitForSnapshot(page, (s) => s.ui_size && s.ui_size[0] === 411 && s.ui_size[1] === 914 && s.video_rect && Math.abs(s.video_rect.w - 411) < 1.5, 8000, "rotated back to portrait");
		checks.ok(snap.screen === "player" && snap.startup_state === 1 && snap.active_rom_id === rotRom, "rotating back to portrait keeps the session");
		layoutOk(checks, "portrait touch deck after rotating back: >= 48px, inside the deck below the video", snap.ui.touchpad_buttons || [], { x: 0, y: snap.video_rect.y + snap.video_rect.h + 4, w: 411, h: 914 - (snap.video_rect.y + snap.video_rect.h + 4) }, 48);
		// Exit via pause menu touch in portrait.
		const ppause = byId(snap.ui.touchpad_buttons, "pause");
		await tapRect(page, cdp, ppause);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause after rotate back");
		await tapRect(page, cdp, byId(snap.ui.pause_buttons, "exit"));
		snap = await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home final");

		// ---------- Landscape Home / Settings / keyboard -----------------------
		await page.setViewportSize({ width: 914, height: 411 });
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui_size && s.ui_size[0] === 914 && s.ui_orientation === "landscape" && s.ui.geom && s.ui.geom.portrait === false, 8000, "landscape home");
		checks.ok(snap.ui.geom.compact === false, "914x411 is the full landscape layout (not compact)");
		const rail = snap.ui.game_rects || [];
		checks.ok(rail.length >= 1 && rail[0].w >= 100 && rail[0].h >= 130, "landscape game rail shows large cover cards");
		await page.screenshot({ path: path.join(SHOTS, "landscape_home.png") });
		snap = await snapshot(page);
		await tapRect(page, cdp, snap.ui.settings_rect);
		await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.row_rects, 8000, "landscape settings");
		await sleep(450);
		snap = await snapshot(page);
		checks.ok(snap.ui.row_rects.every((r) => r.w >= 850 && r.h >= 48), "landscape Settings rows span the window at >= 48px");
		checks.ok(snap.ui.row_rects.every((r) => r.x >= 0 && r.x + r.w <= 914), "landscape Settings rows fit the window");
		await page.screenshot({ path: path.join(SHOTS, "landscape_settings.png") });
		// Open the virtual keyboard in landscape.
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home", 6000, "home for landscape keyboard");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.search_rect && s.ui.search_rect.w > 0, 4000, "home ui");
		await tapRect(page, cdp, snap.ui.search_rect);
		await waitForSnapshot(page, (s) => s.ui.search_open === true && s.ui.keyboard && s.ui.keyboard.keys && s.ui.keyboard.keys.length >= 26, 6000, "landscape keyboard");
		await sleep(350);
		snap = await snapshot(page);
		const lkb = snap.ui.keyboard;
		checks.ok(lkb.keys.every((k) => k.w >= 60 && k.h >= 36), "landscape keyboard keys are wide and tall enough (" + JSON.stringify(lkb.keys[0]) + ")");
		checks.ok(lkb.accept && lkb.accept.h >= 44 && lkb.accept.w >= 300 && lkb.cancel.h >= 44, "landscape keyboard Accept/Cancel are wide buttons");
		checks.ok(inside(lkb.panel, { x: 0, y: 0, w: 914, h: 411 }), "landscape keyboard fits the window");
		await page.screenshot({ path: path.join(SHOTS, "landscape_keyboard.png") });
		await tapRect(page, cdp, lkb.cancel);
		await waitForSnapshot(page, (s) => s.ui.search_open === false, 5000, "keyboard cancelled");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors during the responsive flow (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 8)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try {
			const ls = await snapshot(page);
			console.log("  last snapshot: " + JSON.stringify({ screen: ls.screen, panel: ls.panel, gallery_confirm: ls.gallery_confirm, confirm_modal: ls.ui && ls.ui.confirm_modal, gallery_slots: ls.ui && ls.ui.gallery_slots, state_slots: ls.state_slots, keys: Object.keys(ls).length }));
		} catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
