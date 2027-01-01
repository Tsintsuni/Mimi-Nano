#!/usr/bin/env node
// Real-phone responsive check (moto g34 5G, Chrome over adb, localhost):
// portrait and landscape layouts fill the window, touch targets are large,
// rotation mid-game keeps the session alive, and overlay/settings/keyboard
// screens fit. Uses debug rects (CSS logical px) and real CDP touches.
// Prereq: the four fixture ROMs already imported on localhost (phone_matrix).
import fs from "node:fs";
import path from "node:path";
import { Checks } from "./lib.mjs";
import {
	projectRoot, connectPhone, waitPhone, sleep, evalSnap, tapRect, touch, uiPointPhone,
	phoneScreenshot, adb, ensureLandscape, restoreAutoRotation, freshLoadPhone, findRect, currentFocus
} from "./phone_lib.mjs";

const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const reportPath = path.join(shotDir, "phone_report.json");

function setRotation(portrait) {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", portrait ? "0" : "1"]);
}

async function tapPoint(page, cdp, pt, holdMs = 70, id = 1) {
	const p = await uiPointPhone(page, pt.x, pt.y);
	await touch(cdp, "touchStart", [{ x: p.x, y: p.y, id }]);
	await sleep(holdMs);
	await touch(cdp, "touchEnd", []);
	await sleep(150);
}

function inside(r, box, tol = 1.5) {
	return r.x >= box.x - tol && r.y >= box.y - tol && r.x + r.w <= box.x + box.w + tol && r.y + r.h <= box.y + box.h + tol;
}
function overlaps(a, b) {
	return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
}
function center(b) { return { x: b.x + b.w / 2, y: b.y + b.h / 2 }; }

function padLayout(checks, label, buttons, safe, minSize) {
	let ok = buttons.length > 0, tiny = "", out = "", ov = "";
	for (const b of buttons) {
		if (b.w + 0.01 < minSize || b.h + 0.01 < minSize) { ok = false; tiny = b.id + " " + b.w.toFixed(0) + "x" + b.h.toFixed(0); }
		if (!inside(b, safe, 2.0)) { ok = false; out = b.id; }
	}
	for (let i = 0; i < buttons.length; i++) for (let j = i + 1; j < buttons.length; j++) if (overlaps(buttons[i], buttons[j])) { ok = false; ov = buttons[i].id + "/" + buttons[j].id; }
	checks.ok(ok, label + (tiny ? " tiny " + tiny : "") + (out ? " outside " + out : "") + (ov ? " overlap " + ov : ""));
}

async function pauseByTouch(page, cdp) {
	const s = await evalSnap(page);
	const btn = findRect(s.ui.touchpad_buttons, (b) => b.id === "pause");
	await tapRect(page, cdp, btn, 70);
	const p = await waitPhone(page, (x) => x.panel === "pause" && x.paused === true && x.ui && x.ui.pause_buttons && x.ui.pause_buttons.length === 9, 6000, "pause menu");
	await sleep(340);
	return p;
}
async function tapPause(page, cdp, id) {
	const s = await evalSnap(page);
	const b = findRect(s.ui.pause_buttons, (b) => b.id === id);
	if (!b) throw new Error("missing pause button " + id);
	await tapRect(page, cdp, b, 70);
}

async function main() {
	const checks = new Checks("phone_responsive");
	const report = { device: {}, notes: [], layout: {} };
	fs.mkdirSync(shotDir, { recursive: true });
	const { browser, page, cdp } = await connectPhone();
	try {
		setRotation(true);
		await sleep(2200);
		await freshLoadPhone(page, "http://localhost:8060/?mimi_test=1");
		let snap = await waitPhone(page, (s) => s.screen === "home" && s.ui && s.ui.tab_rects && s.offline_ready === true && Number(s.library_count) >= 4, 90000, "home portrait");
		await sleep(600);
		report.notes.push({ portrait: { viewport: snap.viewport, ui: snap.ui_size, insets: snap.ui_insets, dpr: snap.dpr, insets0: snap.ui_insets } });
		checks.ok(snap.ui_orientation === "portrait" && snap.ui_size[0] <= 500, "portrait logical canvas matches the phone window (" + JSON.stringify(snap.ui_size) + ")");
		checks.ok(snap.fit_rect && snap.fit_rect.w === snap.ui_size[0] && snap.fit_rect.h === snap.ui_size[1], "UI canvas fills the window (no 16:9 letterboxing)");
		const W = snap.ui_size[0], H = snap.ui_size[1];
		checks.ok((snap.ui.tab_rects || []).length === 3 && snap.ui.tab_rects.every((r) => r.h >= 44 && r.w >= 100 && inside(r, { x: 0, y: 0, w: W, h: H })), "portrait Home tabs are three wide, >= 44px high targets inside the window");
		checks.ok(snap.ui.settings_rect && snap.ui.settings_rect.h >= 44 && snap.ui.search_rect && snap.ui.search_rect.h >= 44, "portrait SEARCH and SETTINGS buttons are >= 44px high");
		checks.ok(Number(snap.library_count) >= 4, "fixture library available on localhost (" + snap.library_count + ")");
		phoneScreenshot(path.join(shotDir, "responsive_portrait_home.png"));

		// SYSTEMS tab via real touch, check system card + grid tile size.
		await tapRect(page, cdp, snap.ui.tab_rects[0], 70);
		snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0 && s.ui.system_rects && s.ui.system_rects.length > 0 && s.ui.game_rects && s.ui.game_rects.length > 0, 7000, "systems tab");
		await sleep(500);
		snap = await evalSnap(page);
		const sys = (snap.ui.system_rects || []).find((r) => r.selected) || snap.ui.system_rects[0];
		const tile = (snap.ui.game_rects || []).find((r) => r.selected) || snap.ui.game_rects[0];
		checks.ok(sys && sys.w >= 100 && sys.h >= 48 && sys.y + sys.h <= snap.ui.geom.body.y + 2, "portrait system card is large and sits above the game grid (" + sys.w + "x" + sys.h + ")");
		checks.ok(tile && tile.w >= 100 && tile.h >= 130 && tile.x >= 0 && tile.x + tile.w <= W, "portrait game card is a large cover tile (" + tile.w + "x" + tile.h + ")");
		phoneScreenshot(path.join(shotDir, "responsive_portrait_home_systems.png"));

		// Select Game Boy (index 0) and launch the fixture through the grid.
		const gbIndex = (snap.ui.systems || []).indexOf("Game Boy");
		const gbRect = findRect(snap.ui.system_rects, (r) => r.index === gbIndex);
		if (gbRect && snap.ui.system_name !== "Game Boy") { await tapRect(page, cdp, gbRect, 70); await sleep(500); snap = await evalSnap(page); }
		const launchTile = (snap.ui.game_rects || []).find((r) => r.selected) || snap.ui.game_rects[0];
		await tapRect(page, cdp, launchTile, 70);
		snap = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 15 && s.ui && s.ui.touchpad_visible === true, 45000, "portrait player ready");
		const romId = snap.active_rom_id;
		report.layout.portrait_player = { ui: snap.ui_size, video: snap.video_rect, buttons: snap.ui.touchpad_buttons };
		const pv = snap.video_rect;
		checks.ok(pv.w >= W - 2 && pv.y <= 16 && pv.y + pv.h <= H * 0.62, "portrait game video fills the top width (" + JSON.stringify(pv) + ")");
		const pad = snap.ui.touchpad_buttons || [];
		const deck = { x: 0, y: pv.y + pv.h + 4, w: W, h: H - (pv.y + pv.h + 4) };
		padLayout(checks, "portrait touch deck: controls >= 48px, no overlap, inside the deck below the video", pad, deck, 48);
		checks.ok(pad.every((b) => !overlaps(b, pv)), "no portrait touch control covers the video");
		const dpadRight = findRect(pad, (b) => b.id === "right");
		const faceA = findRect(pad, (b) => b.id === "a");
		checks.ok(dpadRight.x < W / 2 && faceA.x > W / 2 && faceA.w >= 64, "portrait D-pad is left and A/B are large on the right");
		await sleep(400);
		phoneScreenshot(path.join(shotDir, "responsive_portrait_player.png"));
		// Multi-touch in the portrait deck.
		let p1 = await uiPointPhone(page, center(dpadRight).x, center(dpadRight).y);
		let p2 = await uiPointPhone(page, center(faceA).x, center(faceA).y);
		await touch(cdp, "touchStart", [{ x: p1.x, y: p1.y, id: 1 }]);
		await sleep(70);
		await touch(cdp, "touchStart", [{ x: p1.x, y: p1.y, id: 1 }, { x: p2.x, y: p2.y, id: 2 }]);
		await sleep(320);
		let held = await evalSnap(page);
		checks.ok((Number(held.input_mask) & (1 << 7)) !== 0 && (Number(held.input_mask) & (1 << 8)) !== 0, "portrait multi-touch reaches the core (mask=" + held.input_mask + ")");
		await touch(cdp, "touchEnd", []);
		await sleep(250);

		// Portrait pause menu.
		let ps = await pauseByTouch(page, cdp);
		const pbs = ps.ui.pause_buttons;
		checks.ok(pbs.every((b) => b.h >= 48 && b.w >= W - 60), "portrait pause buttons are full-width >= 48px targets");
		checks.ok(new Set(pbs.map((b) => Math.round(b.x))).size === 1, "portrait pause menu is one column");
		checks.ok(pbs.every((b) => inside(b, { x: 0, y: 0, w: W, h: H })), "portrait pause buttons fit the window");
		phoneScreenshot(path.join(shotDir, "responsive_portrait_pause.png"));
		await tapPause(page, cdp, "resume");
		await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, "resumed portrait");
		await sleep(300);

		// ---- rotate to landscape while the game is running -----------------
		const framesBefore = Number((await evalSnap(page)).frames_presented);
		setRotation(false);
		snap = await waitPhone(page, (s) => s.ui_orientation === "landscape" && s.ui_size && s.ui_size[0] > s.ui_size[1] && s.video_rect && s.video_rect.w > 80 && s.video_rect.h > 80, 9000, "rotated to landscape");
		checks.ok(snap.screen === "player" && snap.startup_state === 1 && snap.active_rom_id === romId, "rotating to landscape keeps the running session");
		const W2 = snap.ui_size[0], H2 = snap.ui_size[1];
		const lv = snap.video_rect;
		checks.ok(Math.abs(lv.x - (W2 - lv.w) / 2) < 2 && lv.y >= 20 && lv.y + lv.h <= H2 + 1 && lv.h < H2, "landscape video is aspect-fit in the centre region between controls (" + JSON.stringify(lv) + ")");
		await sleep(1000);
		const afterRot = await evalSnap(page);
		checks.ok(Number(afterRot.frames_presented) > framesBefore + 4, "frames keep presenting after rotation (" + framesBefore + " -> " + afterRot.frames_presented + ")");
		const lpad = afterRot.ui.touchpad_buttons || [];
		report.layout.landscape_player = { ui: afterRot.ui_size, video: afterRot.video_rect, buttons: lpad };
		padLayout(checks, "landscape touch controls: >= 44px (48px on full landscape), no overlap, inside the window", lpad, { x: 0, y: 0, w: W2, h: H2 }, H2 >= 380 ? 48 : 44);
		checks.ok(lpad.every((b) => !overlaps(b, lv)), "landscape touch controls never overlap the game video");
		await sleep(300);
		phoneScreenshot(path.join(shotDir, "responsive_landscape_player.png"));
		// Landscape pause (2x4 grid).
		ps = await pauseByTouch(page, cdp);
		const lpbs = ps.ui.pause_buttons;
		checks.ok(lpbs.every((b) => b.h >= 44 && b.w >= 300), "landscape pause buttons are large (" + Math.round(lpbs[0].w) + "x" + Math.round(lpbs[0].h) + ")");
		checks.ok(new Set(lpbs.map((b) => Math.round(b.x))).size === 2, "landscape pause menu is a 2-column grid");
		checks.ok(lpbs.every((b) => inside(b, { x: 0, y: 0, w: W2, h: H2 })), "landscape pause grid fits the window");
		phoneScreenshot(path.join(shotDir, "responsive_landscape_pause.png"));
		await tapPause(page, cdp, "resume");
		await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, "resumed landscape");
		await sleep(300);

		// ---- rotate back to portrait mid-game ------------------------------
		const f2 = Number((await evalSnap(page)).frames_presented);
		setRotation(true);
		snap = await waitPhone(page, (s) => s.ui_orientation === "portrait" && s.ui_size && s.ui_size[0] < 520 && s.video_rect && s.video_rect.w >= s.ui_size[0] - 2, 9000, "rotated back to portrait");
		checks.ok(snap.screen === "player" && snap.startup_state === 1 && snap.active_rom_id === romId, "rotating back to portrait keeps the session");
		await sleep(900);
		const backSnap = await evalSnap(page);
		checks.ok(Number(backSnap.frames_presented) > f2 + 4, "frames keep presenting after rotating back (" + f2 + " -> " + backSnap.frames_presented + ")");
		const pad2 = backSnap.ui.touchpad_buttons || [];
		const pv2 = backSnap.video_rect;
		padLayout(checks, "portrait deck restored after rotation: >= 48px, inside the deck", pad2, { x: 0, y: pv2.y + pv2.h + 4, w: backSnap.ui_size[0], h: backSnap.ui_size[1] - (pv2.y + pv2.h + 4) }, 48);
		// Exit cleanly.
		await sleep(300);
		await pauseByTouch(page, cdp);
		await tapPause(page, cdp, "exit");
		snap = await waitPhone(page, (s) => s.screen === "home" && s.has_session === false && s.ui && s.ui.tab_rects, 10000, "home after exit");
		checks.ok(snap.screen === "home" && snap.ui_orientation === "portrait", "Exit returns to the portrait Home");

		// ---- portrait Settings ---------------------------------------------
		await tapRect(page, cdp, snap.ui.settings_rect, 70);
		await waitPhone(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language" && s.ui.row_rects, 8000, "portrait settings");
		await sleep(500);
		snap = await evalSnap(page);
		checks.ok(snap.ui.row_rects.every((r) => r.h >= 54 && r.w >= 330 && r.x >= 0 && r.x + r.w <= snap.ui_size[0] + 1), "portrait Settings rows are full-width >= 54px targets");
		checks.ok(snap.ui.back_rect && snap.ui.back_rect.h >= 48 && snap.ui.back_rect.w >= 330, "portrait Settings BACK is a full-width 48px row");
		checks.ok(snap.ui.help_rect && snap.ui.help_rect.h >= 30, "portrait Settings help band fits readable wrapped text");
		await sleep(200);
		phoneScreenshot(path.join(shotDir, "responsive_portrait_settings.png"));
		const swipeSettings = async (from, to, steps = 9) => {
			const a = await uiPointPhone(page, from.x, from.y);
			const b = await uiPointPhone(page, to.x, to.y);
			await touch(cdp, "touchStart", [{ x: a.x, y: a.y, id: 1 }]);
			for (let i = 1; i <= steps; i++) {
				const t = i / steps;
				await touch(cdp, "touchMove", [{ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, id: 1 }]);
				await sleep(16);
			}
			await touch(cdp, "touchEnd", []);
			await sleep(160);
		};
		// Tap a 3+ option row: single-choice bottom sheet replaces cycling.
		const aspectRow = snap.ui.row_rects.find((r) => r.id === "aspect_mode");
		const aspectBefore = snap.ui.values.aspect_mode;
		const soundBefore = snap.ui.values.ui_sound;
		await tapRect(page, cdp, aspectRow, 70);
		let pickerSnap = await waitPhone(page, (s) => s.ui && s.ui.picker_open === true && s.ui.picker && s.ui.picker.count === 4, 5000, "phone Settings picker");
		checks.ok(pickerSnap.ui.picker.option_rects.every((r) => r.h >= 52), "phone Settings bottom sheet options are >= 52px rows");
		phoneScreenshot(path.join(shotDir, "responsive_portrait_settings_picker.png"));
		const originalIndex = pickerSnap.ui.picker.selected;
		const pickedIndex = (originalIndex + 1) % 4;
		await tapRect(page, cdp, pickerSnap.ui.picker.option_rects[pickedIndex], 70);
		await waitPhone(page, (s) => s.ui && s.ui.picker_open === false && s.ui.values && s.ui.values.aspect_mode !== aspectBefore, 5000, "phone aspect picked");
		checks.ok(true, "one tap in the phone bottom sheet selects a different ASPECT MODE");
		// Edge swipe closes a reopened picker without changing the value.
		await sleep(200);
		await tapRect(page, cdp, aspectRow, 70);
		pickerSnap = await waitPhone(page, (s) => s.ui && s.ui.picker_open === true && s.ui.picker.selected === pickedIndex, 4000, "phone picker reopened");
		const pl = pickerSnap.ui.picker.list_rect;
		await swipeSettings({ x: pl.x + 10, y: pl.y + Math.min(80, pl.h * 0.4) }, { x: pl.x + 130, y: pl.y + Math.min(80, pl.h * 0.4) });
		await waitPhone(page, (s) => s.ui && s.ui.picker_open === false && s.ui.values.aspect_mode !== aspectBefore, 4000, "phone picker edge closed");
		checks.ok(true, "left-edge swipe closes the phone picker without changing the value");
		// Restore the original aspect mode for later suites.
		await sleep(200);
		await tapRect(page, cdp, aspectRow, 70);
		pickerSnap = await waitPhone(page, (s) => s.ui && s.ui.picker_open === true, 4000, "phone picker restore");
		await tapRect(page, cdp, pickerSnap.ui.picker.option_rects[originalIndex], 70);
		await waitPhone(page, (s) => s.ui && s.ui.picker_open === false && s.ui.values && s.ui.values.aspect_mode === aspectBefore, 5000, "phone aspect restored");
		// Drag starting on a row scrolls with fling and never toggles the row.
		await sleep(250);
		snap = await evalSnap(page);
		const sr = snap.ui.scroll_rect;
		const startRow = snap.ui.row_rects.find((r) => r.id === "ui_sound") || snap.ui.row_rects[2];
		const sy = Math.min(sr.y + sr.h - 20, Math.max(sr.y + 20, startRow.y + startRow.h / 2));
		await swipeSettings({ x: sr.x + sr.w * 0.6, y: sy }, { x: sr.x + sr.w * 0.6, y: sr.y + 16 }, 12);
		await sleep(600);
		const scrolledSnap = await evalSnap(page);
		checks.ok(scrolledSnap.ui.scroll_vertical > 80, "phone Settings drag starting on a row scrolls with fling (" + scrolledSnap.ui.scroll_vertical + "px)");
		checks.ok(scrolledSnap.locale === "es_MX" && scrolledSnap.ui.values && scrolledSnap.ui.values.ui_sound === soundBefore, "phone drag starting on a row never activates or changes it");
		phoneScreenshot(path.join(shotDir, "responsive_portrait_settings_scrolled.png"));
		// Left-edge swipe backs out of Settings to Home.
		await sleep(200);
		const sr2 = (await evalSnap(page)).ui.scroll_rect;
		await swipeSettings({ x: sr2.x + 10, y: sr2.y + sr2.h * 0.5 }, { x: sr2.x + 140, y: sr2.y + sr2.h * 0.5 });
		await waitPhone(page, (s) => s.screen === "home", 6000, "home from portrait settings via edge swipe");
		checks.ok(true, "left-edge swipe backs out of phone Settings to Home");
		await sleep(500);

		// ---- portrait keyboard ---------------------------------------------
		snap = await evalSnap(page);
		await tapRect(page, cdp, snap.ui.search_rect, 70);
		await waitPhone(page, (s) => s.ui && s.ui.search_open === true && s.ui.keyboard && s.ui.keyboard.keys && s.ui.keyboard.keys.length >= 26, 6000, "portrait keyboard");
		await sleep(500);
		snap = await evalSnap(page);
		const kb = snap.ui.keyboard;
		checks.ok(kb.keys.every((k) => k.w >= 30 && k.h >= 40), "portrait keyboard keys are >= 30x40px (" + kb.keys[0].w + "x" + kb.keys[0].h + ")");
		checks.ok(kb.accept && kb.accept.h >= 48 && kb.accept.w >= 120 && kb.cancel && kb.cancel.h >= 48, "portrait keyboard Accept/Cancel are large buttons");
		checks.ok(inside(kb.panel, { x: 0, y: 0, w: snap.ui_size[0], h: snap.ui_size[1] }), "portrait keyboard panel fits the window");
		phoneScreenshot(path.join(shotDir, "responsive_portrait_keyboard.png"));
		await page.keyboard.press("Escape");
		await waitPhone(page, (s) => s.ui && s.ui.search_open === false, 5000, "portrait keyboard closed");
		await sleep(400);

		// ---- landscape keyboard --------------------------------------------
		setRotation(false);
		snap = await waitPhone(page, (s) => s.ui_orientation === "landscape" && s.ui && s.ui.search_rect && s.ui.search_rect.h > 0 && s.screen === "home", 9000, "landscape home");
		await sleep(500);
		snap = await evalSnap(page);
		await tapRect(page, cdp, snap.ui.search_rect, 70);
		await waitPhone(page, (s) => s.ui && s.ui.search_open === true && s.ui.keyboard && s.ui.keyboard.keys && s.ui.keyboard.keys.length >= 26, 6000, "landscape keyboard");
		await sleep(500);
		snap = await evalSnap(page);
		const lkb = snap.ui.keyboard;
		checks.ok(lkb.keys.every((k) => k.w >= 50 && k.h >= 34), "landscape keyboard keys are wider (" + lkb.keys[0].w + "x" + lkb.keys[0].h + ")");
		checks.ok(lkb.accept && lkb.accept.h >= 44 && lkb.accept.w >= 300, "landscape keyboard Accept/Cancel are wide buttons");
		checks.ok(inside(lkb.panel, { x: 0, y: 0, w: snap.ui_size[0], h: snap.ui_size[1] }), "landscape keyboard panel fits the window");
		phoneScreenshot(path.join(shotDir, "responsive_landscape_keyboard.png"));
		await page.keyboard.press("Escape");
		await waitPhone(page, (s) => s.ui && s.ui.search_open === false, 5000, "landscape keyboard closed");

		try {
			let existing = {};
			if (fs.existsSync(reportPath)) existing = JSON.parse(fs.readFileSync(reportPath, "utf8"));
			existing.responsive = report;
			fs.writeFileSync(reportPath, JSON.stringify(existing, null, 2));
		} catch (e) { /* ignore */ }
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await evalSnap(page)).slice(0, 700)); } catch (e) { /* ignore */ }
	} finally {
		try { restoreAutoRotation(); } catch (e) { /* ignore */ }
		await browser.close().catch(() => {});
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
