#!/usr/bin/env node
// Settings touch-gesture E2E (portrait mobile emulation, real CDP touches):
// drag/fling starting on rows never activates them; tap direct-toggles
// 2-option rows; 3+ options open a single-choice bottom sheet; horizontal
// swipe steps values; left-edge swipe backs out of screens/overlays/pickers;
// Manage Games and Controller Mapping lists scroll with fling and their
// overlays/sub-screens work by touch too.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, uiPoint
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8089);
const SHOTS = path.join(projectRoot, "build", "screenshots", "responsive");

function makeGbVariants(count) {
	const base = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb"));
	const out = [];
	for (let i = 0; i < count; i++) {
		const b = Buffer.from(base);
		b[0x300 + i] = (b[0x300 + i] + i * 5 + 3) & 0xff;
		out.push(b.toString("base64"));
	}
	return out;
}

async function pagePoint(page, x, y) {
	const p = await uiPoint(page, x, y);
	return { x: Math.round(p.x), y: Math.round(p.y) };
}

async function tapUi(page, cdp, x, y, holdMs = 55) {
	const p = await pagePoint(page, x, y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: p.x, y: p.y, id: 1 }] });
	await sleep(holdMs);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
	await sleep(140);
}

async function tapRect(page, cdp, rect, holdMs = 55) {
	await tapUi(page, cdp, rect.x + rect.w / 2, rect.y + rect.h / 2, holdMs);
}

async function swipeUi(page, cdp, from, to, steps = 12, stepMs = 16) {
	const a = await pagePoint(page, from.x, from.y);
	const b = await pagePoint(page, to.x, to.y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: a.x, y: a.y, id: 1 }] });
	await sleep(20);
	for (let i = 1; i <= steps; i++) {
		const t = i / steps;
		await cdp.send("Input.dispatchTouchEvent", {
			type: "touchMove",
			touchPoints: [{ x: Math.round(a.x + (b.x - a.x) * t), y: Math.round(a.y + (b.y - a.y) * t), id: 1 }]
		});
		await sleep(stepMs);
	}
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
	await sleep(80);
}

function rowById(snap, id) {
	return (snap.ui.row_rects || []).find((r) => r.id === id) || null;
}

function pointIn(rect, fx = 0.5, fy = 0.5) {
	return { x: rect.x + rect.w * fx, y: rect.y + rect.h * fy };
}

async function scrollMainToTop(page, cdp, snap) {
	for (let i = 0; i < 5; i++) {
		const s = await snapshot(page);
		if (s.ui.scroll_vertical <= 0) return s;
		const r = s.ui.scroll_rect;
		await swipeUi(page, cdp, pointIn(r, 0.5, 0.25), pointIn(r, 0.5, 0.85), 8, 16);
		await sleep(420);
	}
	return await snapshot(page);
}

async function scrollMainUntilVisible(page, cdp, id) {
	let s = await snapshot(page);
	for (let i = 0; i < 10; i++) {
		const row = rowById(s, id);
		const sr = s.ui.scroll_rect;
		if (row && row.y >= sr.y - 2 && row.y + row.h <= sr.y + sr.h + 2) return s;
		// Scroll down by dragging up inside the list.
		const r = s.ui.scroll_rect;
		await swipeUi(page, cdp, pointIn(r, 0.5, 0.78), pointIn(r, 0.5, 0.28), 8, 16);
		await sleep(500);
		s = await snapshot(page);
	}
	return s;
}

async function main() {
	const checks = new Checks("settings_touch");
	fs.mkdirSync(SHOTS, { recursive: true });
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let page = null;
	try {
		const context = await newContext(browser, { width: 411, height: 914, mobile: true, deviceScaleFactor: 1.75 });
		page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		const cdp = await context.newCDPSession(page);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		const variants = makeGbVariants(14);
		for (let i = 0; i < variants.length; i++) {
			await page.evaluate(async ([b64, name]) => { await window.__mimiTest.seedRom(b64, name); }, [variants[i], `Juego ${String(i + 1).padStart(2, "0")}.gb`]);
		}
		let snap = await waitForSnapshot(page, (s) => s.library_count === 14, 15000, "seeded library");

		// ---- open Settings by touch --------------------------------------
		await tapRect(page, cdp, snap.ui.settings_rect);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language" && s.ui.row_rects, 8000, "settings opened");
		await sleep(300);
		snap = await snapshot(page);
		checks.ok(snap.locale === "es_MX", "fresh profile defaults to es_MX");
		checks.ok(snap.ui.row_rects.every((r) => r.h >= 54), "Settings rows are at least 54px tall for touch (" + Math.min(...snap.ui.row_rects.map((r) => r.h)).toFixed(0) + "px)");
		checks.ok(snap.ui.help_rect && snap.ui.help_rect.h >= 30, "Settings help band is tall enough for two readable lines (" + (snap.ui.help_rect ? snap.ui.help_rect.h : 0) + "px)");
		checks.ok(!!snap.ui.help_text && snap.ui.help_text.length > 0, "help text is visible for the focused row");

		// ---- drag starting on a row scrolls, never activates -------------
		const scrollRect = snap.ui.scroll_rect;
		const rowStart = rowById(snap, "ui_sound");
		checks.ok(!!rowStart, "ui_sound row is available as drag start");
		const yStart = Math.min(scrollRect.y + scrollRect.h - 20, Math.max(scrollRect.y + 20, rowStart.y + rowStart.h * 0.5));
		await swipeUi(page, cdp, { x: scrollRect.x + scrollRect.w * 0.6, y: yStart }, { x: scrollRect.x + scrollRect.w * 0.6, y: scrollRect.y + 18 }, 14, 16);
		await sleep(650);
		snap = await snapshot(page);
		checks.ok(snap.ui.scroll_vertical > 120, "vertical drag starting on a row scrolls the list with fling (" + snap.ui.scroll_vertical + "px)");
		checks.ok(snap.locale === "es_MX", "drag starting on a row does not activate or change it");
		checks.ok(snap.ui.focus_id === "language", "drag starting on a row does not trigger a row action (focus remains language; got " + snap.ui.focus_id + ")");

		snap = await scrollMainToTop(page, cdp, snap);
		checks.ok(snap.ui.scroll_vertical === 0, "dragging down/flinging reaches and clamps at the top (" + snap.ui.scroll_vertical + "px)");

		// Drag at the top edge (content cannot move) and return to the start
		// point before releasing in one continuous touch: the row under the
		// finger must not activate.
		snap = await snapshot(page);
		const langRow = rowById(snap, "language");
		const lx = langRow.x + langRow.w * 0.5;
		const ly = langRow.y + langRow.h * 0.5;
		const bStart = await pagePoint(page, lx, ly);
		const bFar = await pagePoint(page, lx, ly + 40);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: bStart.x, y: bStart.y, id: 1 }] });
		await sleep(25);
		for (let i = 1; i <= 6; i++) {
			await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: bFar.x, y: Math.round(bStart.y + (bFar.y - bStart.y) * (i / 6)), id: 1 }] });
			await sleep(15);
		}
		for (let i = 1; i <= 6; i++) {
			await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: bStart.x, y: Math.round(bFar.y + (bStart.y - bFar.y) * (i / 6)), id: 1 }] });
			await sleep(15);
		}
		await sleep(180);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await sleep(350);
		snap = await snapshot(page);
		checks.ok(snap.locale === "es_MX" && snap.ui.picker_open === false && snap.ui.scroll_vertical === 0, "a clamped drag that returns to its start never activates the row (locale stays es_MX)");
		checks.ok(snap.ui.focus_id === "language", "focus returns to the pre-drag row after a clamped drag (got " + snap.ui.focus_id + ")");

		// ---- direct toggle for 2-option rows ------------------------------
		snap = await snapshot(page);
		await tapRect(page, cdp, rowById(snap, "language"));
		snap = await waitForSnapshot(page, (s) => s.locale === "en", 4000, "language toggled by tap");
		checks.ok(snap.locale === "en" && snap.ui.picker_open === false, "tapping a 2-option row (LANGUAGE) toggles directly without a picker");
		checks.equal(snap.ui.focus_id, "language", "tap focuses the activated row");
		await sleep(150);
		snap = await snapshot(page);
		await tapRect(page, cdp, rowById(snap, "language"));
		snap = await waitForSnapshot(page, (s) => s.locale === "es_MX", 4000, "language toggled back");
		checks.ok(snap.locale === "es_MX", "tapping the 2-option row toggles back to es_MX");

		// ---- bottom-sheet picker for 3+ options --------------------------
		snap = await snapshot(page);
		await tapRect(page, cdp, rowById(snap, "aspect_mode"));
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === true && s.ui.picker && s.ui.picker.options_ready !== false && s.ui.picker.count === 4, 4000, "aspect picker opened");
		checks.ok(snap.ui.picker.count === 4, "tapping ASPECT MODE opens a 4-option bottom sheet");
		checks.ok((snap.ui.picker.option_rects || []).length === 4 && snap.ui.picker.option_rects.every((r) => r.h >= 52), "picker options are large touch rows (>=52px)");
		checks.ok(snap.ui.picker.panel_rect.y + snap.ui.picker.panel_rect.h >= snap.ui_size[1] - snap.ui_insets.bottom - 12, "picker is anchored as a bottom sheet");
		await sleep(250);
		await page.screenshot({ path: path.join(SHOTS, "settings_picker_portrait.png") });
		checks.ok(snap.ui.picker.selected === 0, "picker marks the current ASPECT MODE value (core)");
		await tapRect(page, cdp, snap.ui.picker.option_rects[3]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === false && s.ui.values && s.ui.values.aspect_mode === "16:9", 4000, "aspect picked 16:9");
		checks.ok(snap.ui.values.aspect_mode === "16:9", "one tap on 16:9 selects it in the picker");
		checks.equal(snap.ui.focus_id, "aspect_mode", "closing the picker restores focus to the row");
		await sleep(200);

		// ---- horizontal swipe on a value row steps the value -------------
		snap = await snapshot(page);
		const aspectRow = rowById(snap, "aspect_mode");
		await swipeUi(page, cdp, pointIn(aspectRow, 0.72, 0.5), { x: aspectRow.x + aspectRow.w * 0.3, y: aspectRow.y + aspectRow.h * 0.5 }, 7, 16);
		snap = await waitForSnapshot(page, (s) => s.ui.values && s.ui.values.aspect_mode === "core", 3000, "aspect swiped left");
		checks.ok(snap.ui.values.aspect_mode === "core", "swiping left on a value row advances to the next value");
		await swipeUi(page, cdp, pointIn(aspectRow, 0.3, 0.5), { x: aspectRow.x + aspectRow.w * 0.72, y: aspectRow.y + aspectRow.h * 0.5 }, 7, 16);
		snap = await waitForSnapshot(page, (s) => s.ui.values && s.ui.values.aspect_mode === "16:9", 3000, "aspect swiped right");
		checks.ok(snap.ui.values.aspect_mode === "16:9", "swiping right on a value row steps to the previous value");
		checks.equal(snap.ui.focus_id, "aspect_mode", "horizontal swipe keeps focus on the swiped row");

		// ---- edge swipe closes the picker without selecting --------------
		await sleep(250);
		snap = await snapshot(page);
		await tapRect(page, cdp, rowById(snap, "aspect_mode"));
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === true, 4000, "picker reopened");
		const plist = snap.ui.picker.list_rect;
		await swipeUi(page, cdp, { x: plist.x + 10, y: plist.y + Math.min(80, plist.h * 0.4) }, { x: plist.x + 130, y: plist.y + Math.min(80, plist.h * 0.4) }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === false, 4000, "picker edge closed");
		checks.ok(snap.ui.picker_open === false && snap.ui.values.aspect_mode === "16:9", "left-edge swipe closes the picker without changing the value");
		await sleep(200);

		// ---- Manage Games overlay: drag scroll + edge back ---------------
		snap = await scrollMainUntilVisible(page, cdp, "manage_games");
		await tapRect(page, cdp, rowById(snap, "manage_games"));
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.manage_open === true && s.ui.manage_scroll_rect, 5000, "manage overlay opened");
		checks.ok(snap.ui.manage_scroll_rect.h > 100, "Manage Games overlay list is visible");
		await sleep(200);
		snap = await snapshot(page);
		const mrect = snap.ui.manage_scroll_rect;
		await swipeUi(page, cdp, pointIn(mrect, 0.55, 0.78), pointIn(mrect, 0.55, 0.28), 10, 16);
		await sleep(500);
		snap = await snapshot(page);
		checks.ok(snap.ui.manage_scroll_vertical > 20, "dragging on a game row in Manage Games scrolls without opening delete (" + snap.ui.manage_scroll_vertical + "px)");
		checks.ok(snap.ui.confirm_open === false, "drag in Manage Games never triggers the delete confirmation");
		await sleep(200);
		await swipeUi(page, cdp, { x: mrect.x + 10, y: mrect.y + mrect.h * 0.5 }, { x: mrect.x + 130, y: mrect.y + mrect.h * 0.5 }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.manage_open === false, 4000, "manage overlay edge closed");
		checks.ok(snap.ui.manage_open === false && snap.screen === "settings", "left-edge swipe closes Manage Games back to Settings");
		await sleep(250);

		// ---- About overlay: edge back ------------------------------------
		snap = await scrollMainUntilVisible(page, cdp, "about");
		await tapRect(page, cdp, rowById(snap, "about"));
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.about_open === true && s.ui.about_scroll_rect, 5000, "about overlay opened");
		const arect = snap.ui.about_scroll_rect;
		await sleep(160);
		await swipeUi(page, cdp, { x: arect.x + 10, y: arect.y + arect.h * 0.4 }, { x: arect.x + 130, y: arect.y + arect.h * 0.4 }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.about_open === false, 4000, "about overlay edge closed");
		checks.ok(snap.ui.about_open === false, "left-edge swipe closes About/Licenses back to Settings");
		await sleep(250);

		// ---- Core options sub-screen: edge back restores focus -----------
		snap = await scrollMainUntilVisible(page, cdp, "core_options");
		await tapRect(page, cdp, rowById(snap, "core_options"));
		snap = await waitForSnapshot(page, (s) => s.screen === "core_settings" && s.ui && s.ui.scroll_rect, 5000, "core settings opened by touch");
		await sleep(250);
		snap = await snapshot(page);
		checks.ok(snap.screen === "core_settings", "tapping CORE OPTIONS opens its sub-screen");
		checks.ok(snap.ui.core_rects && snap.ui.core_rects.length === 4 && snap.ui.core_rects.every((r) => r.h >= 54), "core rows are large touch targets (" + JSON.stringify((snap.ui.core_rects || []).map((r) => r.h)) + ")");
		const crect = snap.ui.scroll_rect;
		await sleep(200);
		await swipeUi(page, cdp, { x: crect.x + 10, y: crect.y + Math.min(90, crect.h * 0.4) }, { x: crect.x + 130, y: crect.y + Math.min(90, crect.h * 0.4) }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "core_options", 5000, "back from core settings");
		checks.ok(snap.screen === "settings" && snap.ui.focus_id === "core_options", "edge swipe returns from Core Options and restores the Settings row focus");
		await sleep(250);

		// ---- Controller Mapping sub-screen: drag scroll, picker, capture --
		snap = await scrollMainUntilVisible(page, cdp, "controller_mapping");
		await tapRect(page, cdp, rowById(snap, "controller_mapping"));
		snap = await waitForSnapshot(page, (s) => s.screen === "controller_settings" && s.ui && s.ui.rows_scroll_rect, 5000, "controller settings opened");
		checks.ok(snap.screen === "controller_settings", "tapping CONTROLLER MAPPING opens the remap screen");
		checks.ok((snap.ui.row_rects || []).every((r) => r.h >= 54), "controller remap rows are at least 54px tall");
		const rrect = snap.ui.rows_scroll_rect;
		await sleep(250);
		await swipeUi(page, cdp, pointIn(rrect, 0.55, 0.72), pointIn(rrect, 0.55, 0.25), 10, 16);
		await sleep(550);
		snap = await snapshot(page);
		checks.ok(snap.ui.rows_scroll_vertical > 60, "dragging on a remap row scrolls the list (" + snap.ui.rows_scroll_vertical + "px)");
		checks.ok(snap.ui.capture_open === false, "scrolling a remap list never opens the capture modal");
		// Profile picker modal opens by touch and closes with an edge swipe.
		await tapRect(page, cdp, snap.ui.profile_rect);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === true && s.ui.picker_scroll_rect, 4000, "profile picker opened");
		checks.ok(snap.ui.picker_open === true, "tapping the profile row opens the profile picker");
		const prect = snap.ui.picker_scroll_rect;
		await sleep(200);
		await swipeUi(page, cdp, { x: prect.x + 10, y: prect.y + Math.min(80, prect.h * 0.4) }, { x: prect.x + 130, y: prect.y + Math.min(80, prect.h * 0.4) }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === false, 4000, "profile picker edge closed");
		checks.ok(snap.ui.picker_open === false, "left-edge swipe closes the profile picker modal");
		await sleep(200);
		// Capture modal closes with an edge swipe.
		snap = await snapshot(page);
		const firstRow = snap.ui.row_rects.find((r) => r.y >= rrect.y - 2 && r.y + r.h <= rrect.y + rrect.h + 2);
		await tapRect(page, cdp, firstRow);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.capture_open === true, 4000, "capture modal opened");
		checks.ok(snap.ui.capture_open === true, "tapping a remap row opens the capture modal");
		await sleep(200);
		await swipeUi(page, cdp, { x: 12, y: 300 }, { x: 130, y: 300 }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.capture_open === false, 4000, "capture modal edge closed");
		checks.ok(snap.ui.capture_open === false, "left-edge swipe cancels the capture modal");
		await sleep(200);
		// Edge swipe back from the remap screen.
		await swipeUi(page, cdp, { x: rrect.x + 10, y: rrect.y + rrect.h * 0.5 }, { x: rrect.x + 130, y: rrect.y + rrect.h * 0.5 }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "controller_mapping", 5000, "back from controller settings");
		checks.ok(snap.screen === "settings" && snap.ui.focus_id === "controller_mapping", "edge swipe leaves Controller Mapping and restores Settings focus");
		await sleep(300);

		// ---- Shader editor overlay: drag scroll / picker / edge back -----
		snap = await scrollMainUntilVisible(page, cdp, "shaders");
		await tapRect(page, cdp, rowById(snap, "shaders"));
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.shader_open === true, 5000, "shader editor opened");
		checks.ok(snap.ui.shader_open === true, "tapping SHADERS opens the shader editor overlay");
		await sleep(300);
		snap = await snapshot(page);
		const shPanel = snap.ui.shader_panel || {};
		checks.ok((shPanel.rows || []).length >= 1, "shader editor exposes touch rows (" + JSON.stringify((shPanel.rows || []).slice(0, 2)) + ")");
		// The scaler row opens the picker for 3+ shader options by touch.
		if (shPanel.rows && shPanel.rows.length > 0) await tapRect(page, cdp, shPanel.rows[0]);
		const pickerMaybe = await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === true && s.ui.picker.count >= 3, 3000, "shader picker opened").catch(() => null);
		checks.ok(!!pickerMaybe, "tapping the shader scaler row opens a single-choice picker");
		if (pickerMaybe) {
			const opt = pickerMaybe.ui.picker.option_rects[0];
			await tapRect(page, cdp, opt);
			await waitForSnapshot(page, (s) => s.ui && s.ui.picker_open === false, 3000, "shader picker option selected");
			checks.ok(true, "picking a shader option closes the picker");
		}
		await sleep(300);
		// Edge swipe anywhere on the shader panel list closes it.
		snap = await snapshot(page);
		const shScroll = (snap.ui.shader_panel || {}).scroll_rect || { x: 20, y: 200, w: 370, h: 300 };
		await swipeUi(page, cdp, { x: shScroll.x + 10, y: shScroll.y + Math.min(60, shScroll.h * 0.4) }, { x: shScroll.x + 140, y: shScroll.y + Math.min(60, shScroll.h * 0.4) }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.shader_open === false, 5000, "shader overlay edge closed");
		checks.ok(snap.screen === "settings" && snap.ui.shader_open === false, "left-edge swipe closes the shader editor");
		await sleep(300);

		// ---- edge swipe back from Settings to Home -----------------------
		snap = await snapshot(page);
		const sr2 = snap.ui.scroll_rect;
		await swipeUi(page, cdp, { x: sr2.x + 10, y: sr2.y + sr2.h * 0.5 }, { x: sr2.x + 140, y: sr2.y + sr2.h * 0.5 }, 9, 16);
		snap = await waitForSnapshot(page, (s) => s.screen === "home", 5000, "home after settings edge back");
		checks.ok(snap.screen === "home", "left-edge swipe backs out of Settings to Home");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 8)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 900)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
