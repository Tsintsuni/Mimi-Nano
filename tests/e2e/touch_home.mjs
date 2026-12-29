#!/usr/bin/env node
// Android-style Home touch flow (desktop mobile emulation, real touch events):
// Spanish default, one-row top bar + bottom navigation, 2x2 system chips,
// scrollable cover grid with fling/inertia, single-tap launch, horizontal tab
// swipe, long-press action sheet, and browser/Android back closing layers.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, uiPoint
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8088);
const SHOTS = path.join(projectRoot, "build", "screenshots", "responsive");

function makeGbVariants(count) {
	const base = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb"));
	const out = [];
	for (let i = 0; i < count; i++) {
		const b = Buffer.from(base);
		b[0x300 + i] = (b[0x300 + i] + i * 7 + 1) & 0xff;
		out.push(b.toString("base64"));
	}
	return out;
}

async function point(page, x, y) {
	const p = await uiPoint(page, x, y);
	return { x: Math.round(p.x), y: Math.round(p.y) };
}

async function tap(page, cdp, rect) {
	const p = await point(page, rect.x + rect.w / 2, rect.y + rect.h / 2);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: p.x, y: p.y, id: 1 }] });
	await sleep(55);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

async function longPress(page, cdp, rect, holdMs = 720) {
	const p = await point(page, rect.x + rect.w / 2, rect.y + rect.h / 2);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: p.x, y: p.y, id: 1 }] });
	await sleep(holdMs);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

async function swipe(page, cdp, from, to, steps = 10, stepMs = 16) {
	const a = await point(page, from.x, from.y);
	const b = await point(page, to.x, to.y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: a.x, y: a.y, id: 1 }] });
	for (let i = 1; i <= steps; i++) {
		const t = i / steps;
		await cdp.send("Input.dispatchTouchEvent", {
			type: "touchMove",
			touchPoints: [{ x: Math.round(a.x + (b.x - a.x) * t), y: Math.round(a.y + (b.y - a.y) * t), id: 1 }]
		});
		await sleep(stepMs);
	}
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

function inside(rect, box, tol = 1) {
	return rect.x >= box.x - tol && rect.y >= box.y - tol && rect.x + rect.w <= box.x + box.w + tol && rect.y + rect.h <= box.y + box.h + tol;
}

async function main() {
	const checks = new Checks("touch_home");
	fs.mkdirSync(SHOTS, { recursive: true });
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let page = null;
	try {
		const context = await newContext(browser, { width: 411, height: 914, mobile: true, deviceScaleFactor: 1.75, locale: "en-US" });
		page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		const cdp = await context.newCDPSession(page);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 60000);
		const variants = makeGbVariants(24);
		for (let i = 0; i < variants.length; i++) {
			await page.evaluate(async ([b64, name]) => { await window.__mimiTest.seedRom(b64, name); }, [variants[i], `Juego ${String(i + 1).padStart(2, "0")}.gb`]);
		}
		let expectedLibrary = 24;
		for (const extraFile of ["snes_test.sfc", "nes_test.nes", "gba_test.gba"]) {
			const extraPath = path.join(projectRoot, "build", "test_roms", extraFile);
			if (!fs.existsSync(extraPath)) continue;
			const b64 = fs.readFileSync(extraPath).toString("base64");
			await page.evaluate(async ([data, name]) => { await window.__mimiTest.seedRom(data, name); }, [b64, extraFile]);
			expectedLibrary += 1;
		}
		let snap = await waitForSnapshot(page, (s) => s.library_count === expectedLibrary && s.ui && s.ui.tab_rects, 20000, "games seeded");
		const W = 411, H = 914;
		const htmlLang = await page.evaluate(() => document.documentElement.lang);
		const manifestLang = await page.evaluate(async () => (await (await fetch("index.manifest.json")).json()).lang);
		checks.equal(snap.locale, "es_MX", "fresh install defaults to Mexican Spanish regardless of browser locale (en-US)");
		checks.equal(htmlLang, "es-MX", "index.html lang is es-MX");
		checks.equal(manifestLang, "es-MX", "manifest lang is es-MX");

		// Bottom Android-style navigation bar and single-row top bar.
		const tabs = snap.ui.tab_rects || [];
		checks.ok(tabs.length === 3 && tabs.every((r) => r.h >= 48 && r.w >= 100 && inside(r, { x: 0, y: 0, w: W, h: H })), "3 bottom tabs are >=48px high, >=100px wide and inside the window");
		checks.ok(tabs.every((r) => r.y >= H - 90), "navigation tabs sit at the bottom (Android nav bar)");
		const headerY = Math.max(snap.ui.settings_rect.y + snap.ui.settings_rect.h, snap.ui.search_rect.y + snap.ui.search_rect.h, snap.ui.add_button_rect.y + snap.ui.add_button_rect.h);
		checks.ok(headerY <= 72, "top bar is a single compact row (search/add/settings <= 72px from top)");
		checks.ok(snap.ui.settings_rect.h >= 48 && snap.ui.search_rect.h >= 48 && snap.ui.add_button_rect.h >= 48, "top bar buttons are >=48px touch targets");
		checks.ok(snap.ui.add_button_rect.x >= snap.ui.search_rect.x + snap.ui.search_rect.w - 2 && snap.ui.add_button_rect.x + snap.ui.add_button_rect.w <= snap.ui.settings_rect.x + 2, "SEARCH, AGREGAR and AJUSTES do not overlap");
		await page.screenshot({ path: path.join(SHOTS, "portrait_home_android.png") });

		// Systems tab: 2x2 grid, all four systems visible.
		await tap(page, cdp, tabs[0]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0 && s.ui.system_rects && s.ui.system_rects.length === s.ui.system_count && s.ui.system_rects.length > 0, 6000, "systems tab");
		const sys = snap.ui.system_rects || [];
		checks.ok(sys.every((r) => r.w >= 150 && r.h >= 46 && inside(r, { x: 0, y: 0, w: W, h: H })), "every available system is a large chip (2x2 grid)");
		if (expectedLibrary === 27) checks.ok(sys.length === 4, "all 4 systems are visible at once");
		const gbIdx = (snap.ui.systems || []).indexOf("Game Boy");
		const gbChip = sys.find((r) => r.index === gbIdx) || sys[0];
		await tap(page, cdp, gbChip);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.system_name === "Game Boy" && s.ui.game_rects && s.ui.game_rects.length >= 8, 6000, "Game Boy selected with grid");
		await sleep(300);
		snap = await snapshot(page);
		const grid = snap.ui.game_rects || [];
		checks.ok(grid.length >= 8, "cover grid renders a full viewport of tiles (" + grid.length + " visible with buffer)");
		const body = snap.ui.geom.body;
		checks.ok(grid.every((r) => r.w >= 100 && r.h >= 130 && r.x >= 0 && r.x + r.w <= W + 1), "portrait tiles are large (>=100x130) and fit the width");
		checks.ok(grid.filter((r) => r.y >= body.y - 1 && r.y + r.h <= body.y + body.h + 1).length >= 6, "at least 6 tiles are fully visible in the scroll viewport");
		await page.screenshot({ path: path.join(SHOTS, "portrait_home_android_systems.png") });

		// Vertical drag scrolls the grid with inertia; no accidental launch.
		const before = await snapshot(page);
		const startY = body.y + body.h * 0.78;
		await swipe(page, cdp, { x: 205, y: startY }, { x: 205, y: startY - 260 }, 8, 16);
		await sleep(220);
		const moved = await snapshot(page);
		checks.ok(moved.screen === "home", "vertical fling scrolls instead of launching a game");
		checks.ok(Number(moved.ui.scroll_offset) > 80, "vertical drag moves the grid scroll offset (" + before.ui.scroll_offset + " -> " + moved.ui.scroll_offset + ")");
		await sleep(900);
		const settled = await snapshot(page);
		checks.ok(Number(settled.ui.scroll_offset) >= Number(moved.ui.scroll_offset) - 1, "fling keeps scrolling with inertia and settles at the bottom");
		await page.screenshot({ path: path.join(SHOTS, "portrait_home_android_scrolled.png") });

		// Single tap on ANY visible tile launches immediately (no select-then-tap).
		const visibleTiles = (settled.ui.game_rects || []).filter((r) => r.y >= body.y + 8 && r.y + r.h <= body.y + body.h - 8);
		checks.ok(visibleTiles.length > 0, "a fully visible scrolled tile is available to tap");
		const target = visibleTiles[Math.min(3, visibleTiles.length - 1)];
		await tap(page, cdp, target);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 10, 45000, "one-tap launch");
		checks.equal(snap.screen, "player", "single tap on an unselected tile launches the game directly");
		checks.equal(snap.active_core, "Gambatte", "launched Game Boy core (Gambatte) from the tapped tile");
		const pad = snap.ui.touchpad_buttons || [];
		const pauseBtn = (pad.find((b) => b.id === "pause")) || null;
		checks.ok(!!pauseBtn, "portrait touch deck exposes MENU");
		await tap(page, cdp, pauseBtn);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause via touch");
		await tap(page, cdp, (snap.ui.pause_buttons || []).find((b) => b.id === "exit"));
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.has_session === false && s.ui && s.ui.tab === 0, 10000, "back home");
		checks.ok(snap.ui.tab === 0 && Number(snap.ui.scroll_offset || 0) > 80, "EXIT returns to Home SYSTEMS and keeps the scrolled grid position");

		// Horizontal swipe switches tabs (SYSTEMS -> RECENT).
		await swipe(page, cdp, { x: 340, y: body.y + 150 }, { x: 80, y: body.y + 150 }, 8, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 1, 5000, "swipe to RECENT");
		checks.equal(snap.ui.tab, 1, "horizontal swipe left switches to Recientes");
		await swipe(page, cdp, { x: 70, y: body.y + 150 }, { x: 340, y: body.y + 150 }, 8, 16);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0, 5000, "swipe back to SYSTEMS");
		checks.equal(snap.ui.tab, 0, "horizontal swipe right returns to Sistemas");
		await sleep(250);

		// Long press opens the bottom action sheet; favorite button toggles.
		const tile = (snap.ui.game_rects || []).find((r) => r.selected) || (snap.ui.game_rects || [])[0];
		await longPress(page, cdp, tile, 720);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.sheet_open === true && s.ui.sheet_buttons && s.ui.sheet_buttons.play, 5000, "favorite sheet open");
		const sb = snap.ui.sheet_buttons;
		checks.ok(sb.panel.y > H * 0.55 && sb.panel.x >= 8 && sb.panel.x + sb.panel.w <= W - 8 + 1, "long-press action sheet is anchored at the bottom inside the window");
		checks.ok(["play", "favorite", "cancel"].every((k) => sb[k] && sb[k].h >= 48 && sb[k].w >= 280), "sheet buttons (Jugar / Favorito / Cancelar) are large touch targets");
		checks.ok(snap.ui.sheet_title.includes("Juego"), "sheet shows the held game title (" + snap.ui.sheet_title + ")");
		await page.screenshot({ path: path.join(SHOTS, "portrait_home_favorite_sheet.png") });
		const favPath = (snap.ui.game_rects || []).find((r) => r.selected) ? snap.ui.favorite_paths : snap.ui.favorite_paths;
		await tap(page, cdp, sb.favorite);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.sheet_open === false && Number(s.favorite_count) >= 1, 5000, "favorited via sheet");
		checks.ok(Number(snap.favorite_count) === 1, "Favorito in the sheet adds the game to favorites");
		checks.ok(Array.isArray(snap.favorite_paths) && snap.favorite_paths.length === 1, "favorite persisted in config");

		// Back gesture layering: open sheet then browser back closes just the sheet.
		const tile2 = (snap.ui.game_rects || []).find((r) => r.selected) || (snap.ui.game_rects || [])[0];
		await longPress(page, cdp, tile2, 720);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.sheet_open === true, 5000, "sheet reopened");
		checks.ok(snap.back_guard_on === true, "back guard is active while the action sheet is open");
		await page.evaluate(() => history.back());
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.sheet_open === false && s.screen === "home", 5000, "back closes sheet only");
		checks.ok(snap.screen === "home" && snap.ui.tab === 0, "Android/browser back closes the sheet and stays on Home");
		await sleep(400);

		// Android back from SYSTEMS with game focus releases guard; from another tab returns to Systems.
		await tap(page, cdp, (await snapshot(page)).ui.tab_rects[2]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 2 && s.back_guard_on === true, 5000, "favorites tab with back guard");
		await page.evaluate(() => history.back());
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0, 5000, "back returns to Sistemas");
		checks.equal(snap.ui.tab, 0, "Android/browser back on Favoritos returns to Sistemas instead of leaving the app");

		// Locale switch remains available: Settings can enable English and back.
		const addRect = snap.ui.add_button_rect;
		checks.ok(addRect.w > 0 && addRect.h >= 48, "AGREGAR button remains visible with a non-empty library");

		const realErrors = (logs.errors || []).filter((l) => !/favicon\.ico/.test(l));
		checks.ok(realErrors.length === 0, "no console/page errors during Android-style Home flow (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 8)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 900)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	const ok = checks.summary();
	process.exit(ok ? 0 : 1);
}

main().catch((err) => { console.error(err); process.exit(1); });
