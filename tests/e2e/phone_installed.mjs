#!/usr/bin/env node
// Installed-PWA verification on the real phone (HTTPS origin, WebAPK):
//  - launched from the home-screen icon into standalone mode
//  - orange icons / manifest / theme color
//  - shared library with the 103 imported D:\ROM titles
//  - touch play, touch pause, rotation mid-game, exit
//  - airplane-mode offline cold start from the home-screen icon + offline play
// Injects the same snapshot shim the app ships behind ?mimi_test=1, built
// only from the production MimiBridge APIs (getDebugState/getJsMetrics/
// listRoms/__mimiSessionSnapshot).
// Usage: node tests/e2e/phone_installed.mjs
// Writes build/screenshots/phone/installed_report.json + installed_*.png.
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";
import { Checks } from "./lib.mjs";
import {
	projectRoot, ADB, DEVICE, adb, adbTap, sleep, uiDump, currentFocus, phoneScreenshot, decodePng, tapRect, findRect
} from "./phone_lib.mjs";

const require = createRequire(new URL("../../package.json", import.meta.url));
const { chromium } = require("playwright-core");

const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const reportPath = path.join(shotDir, "installed_report.json");
const report = { startedAt: new Date().toISOString(), pkg: "", launcher: {}, steps: [], checks: [] };

function setRotation(portrait) {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", portrait ? "0" : "1"]);
}
function setAirplane(on) {
	adb(["shell", "cmd", "connectivity", "airplane-mode", on ? "enable" : "disable"]);
}
function airplaneOn() {
	const out = adb(["shell", "settings", "get", "global", "airplane_mode_on"]);
	return String(out).trim() === "1";
}
function webapkPackages() {
	return adb(["shell", "pm", "list", "packages"]).split("\n")
		.map((l) => l.replace(/^package:/, "").trim())
		.filter((l) => l.startsWith("org.chromium.webapk"));
}
// The phone can keep older WebAPK shells for other sites (or an earlier Mimi
// install). Identify Mimi's newest WebAPK by looking for "Mimi Nano" in the
// APK and picking the most recently installed one.
function findMimiWebapk() {
	if (process.env.MIMI_WEBAPK_PKG) return process.env.MIMI_WEBAPK_PKG;
	let best = null;
	for (const p of webapkPackages()) {
		try {
			const path = adb(["shell", "pm", "path", p]).trim().replace(/^package:/, "");
			if (!path) continue;
			const buf = execFileSync(ADB, ["-s", DEVICE, "exec-out", "cat", path], { maxBuffer: 256 * 1024 * 1024, timeout: 30000 });
			if (buf.indexOf(Buffer.from("Mimi Nano", "utf8")) < 0) continue;
			const dump = adb(["shell", "dumpsys", "package", p]);
			const m = dump.match(/lastUpdateTime=([^\n]+)/);
			const stamp = m ? m[1].trim() : "";
			if (!best || stamp > best.stamp) best = { pkg: p, stamp };
		} catch (e) { /* ignore unreadable APK */ }
	}
	return best ? best.pkg : (webapkPackages()[0] || "");
}

async function connectStandalone() {
	let browser;
	try { browser = await chromium.connectOverCDP("http://127.0.0.1:9222"); } catch (e) { return { browser: null, page: null, info: null }; }
	for (const ctx of browser.contexts()) {
		for (const p of ctx.pages()) {
			try {
				const info = await p.evaluate(() => ({ href: location.href, standalone: matchMedia("(display-mode: standalone)").matches }));
				if (info.standalone) return { browser, page: p, info };
			} catch (e) { /* ignore */ }
		}
	}
	return { browser, page: null, info: null };
}

async function injectShim(page) {
	await page.evaluate(() => {
		if (window.__mimiTest && window.__mimiTest.__shim) return;
		window.__mimiTest = {
			__shim: true,
			snapshot: function () {
				var state = {}, metrics = {}, sess = {}, lib = [];
				try { state = JSON.parse(window.MimiBridge.getDebugState()); } catch (e) { state = {}; }
				try { metrics = JSON.parse(window.MimiBridge.getJsMetrics()); } catch (e) { metrics = {}; }
				try { sess = window.__mimiSessionSnapshot ? window.__mimiSessionSnapshot() : {}; } catch (e) { sess = {}; }
				try { lib = JSON.parse(window.MimiBridge.listRoms()); } catch (e) { lib = []; }
				var snap = {};
				for (var k in state) snap[k] = state[k];
				for (k in metrics) snap[k] = metrics[k];
				for (k in sess) snap[k] = sess[k];
				snap.bridgePing = "pong";
				snap.library_count = lib.length;
				snap.library_ready = true;
				return snap;
			}
		};
	});
}

async function waitSnap(page, pred, timeoutMs, label) {
	const deadline = Date.now() + timeoutMs;
	let last = null;
	while (Date.now() < deadline) {
		try {
			const s = await page.evaluate(() => {
				try {
					var state = JSON.parse(window.MimiBridge.getDebugState());
					var metrics = JSON.parse(window.MimiBridge.getJsMetrics());
					var sess = window.__mimiSessionSnapshot ? window.__mimiSessionSnapshot() : {};
					var lib = JSON.parse(window.MimiBridge.listRoms());
					var snap = {};
					for (var k in state) snap[k] = state[k];
					for (k in metrics) snap[k] = metrics[k];
					for (k in sess) snap[k] = sess[k];
					snap.library_count = lib.length;
					return snap;
				} catch (e) { return null; }
			});
			last = s;
			if (s && pred(s)) return s;
		} catch (e) { last = { error: String(e).slice(0, 200) }; }
		await sleep(250);
	}
	throw new Error("timeout waiting for " + label + "; last=" + JSON.stringify(last).slice(0, 600));
}

async function waitForStandaloneHome(timeoutMs, label) {
	const deadline = Date.now() + timeoutMs;
	let lastErr = "";
	while (Date.now() < deadline) {
		if (!/chrome|webapk/i.test(currentFocus())) { await sleep(1000); continue; }
		const { browser, page, info } = await connectStandalone();
		if (page) {
			try {
				await injectShim(page);
				const s = await waitSnap(page, (x) => x.screen === "home" && x.ui && x.ui.tab_rects, Math.min(45000, Math.max(5000, deadline - Date.now())), label);
				return { browser, page, snap: s, info };
			} catch (err) {
				lastErr = err.message;
				if (browser) await browser.close().catch(() => {});
			}
		} else if (browser) {
			await browser.close().catch(() => {});
		}
		await sleep(1000);
	}
	throw new Error("standalone page not ready (" + label + "): " + lastErr.slice(0, 300));
}

async function launchFromLauncher(pkg) {
	adb(["shell", "input", "keyevent", "3"]);
	await sleep(2200);
	let found = null;
	for (let p = 0; p < 6 && !found; p++) {
		const nodes = uiDump();
		found = nodes.find((n) => n.text === "Mimi Nano" || (n.desc || "").includes("Mimi Nano")) || null;
		if (!found) { adb(["shell", "input", "swipe", "680", "900", "90", "900", "280"]); await sleep(1000); }
	}
	if (!found) {
		// Open the app drawer (swipe up from the bottom) and look again.
		adb(["shell", "input", "swipe", "360", "1450", "360", "350", "300"]);
		await sleep(1300);
		const nodes = uiDump();
		found = nodes.find((n) => n.text === "Mimi Nano" || (n.desc || "").includes("Mimi Nano")) || null;
	}
	if (found) {
		const shot = path.join(shotDir, "installed_launcher_icon.png");
		phoneScreenshot(shot);
		adbTap(found.cx, found.cy, 80);
		await sleep(4500);
		return { via: "launcher-icon", label: found.text || found.desc, bounds: found.bounds, screenshot: path.basename(shot), focus: currentFocus() };
	}
	adb(["shell", "monkey", "-p", pkg, "-c", "android.intent.category.LAUNCHER", "1"]);
	await sleep(4000);
	return { via: "monkey-fallback", focus: currentFocus() };
}

async function cacheInfo(page) {
	return await page.evaluate(async () => {
		const reg = navigator.serviceWorker ? await navigator.serviceWorker.getRegistration() : null;
		const keys = await caches.keys();
		const entries = [];
		for (const k of keys) {
			const c = await caches.open(k);
			for (const r of await c.keys()) entries.push(new URL(r.url).pathname.replace(/^\/Mimi-Nano\//, ""));
		}
		return {
			active: !!(reg && reg.active), waiting: !!(reg && reg.waiting), controller: !!navigator.serviceWorker.controller,
			cacheKeys: keys, count: entries.length, entries
		};
	}).catch((e) => ({ error: String(e) }));
}

async function diffRatio(aPath, bPath) {
	const a = decodePng(fs.readFileSync(aPath));
	const b = decodePng(fs.readFileSync(bPath));
	let diff = 0;
	const n = a.width * a.height;
	const len = Math.min(a.rgba.length, b.rgba.length);
	for (let i = 0; i < n; i++) {
		const o = i * 4;
		if (o + 2 >= len) break;
		if (Math.abs(a.rgba[o] - b.rgba[o]) + Math.abs(a.rgba[o + 1] - b.rgba[o + 1]) + Math.abs(a.rgba[o + 2] - b.rgba[o + 2]) > 24) diff++;
	}
	return diff / n;
}

async function frameActivity(page, cdp, label) {
	const a = path.join(shotDir, "installed_" + label + "_a.png");
	const b = path.join(shotDir, "installed_" + label + "_b.png");
	phoneScreenshot(a);
	let best = 0;
	for (let attempt = 0; attempt < 3; attempt++) {
		// Tap DOWN then A on the touch pad so menu/title screens visibly move or
		// advance (some titles open on a static language-select screen where
		// START alone does nothing). A slow logo/intro can stay static for more
		// than one second, so sample up to three 1.2 s windows.
		const s = await waitSnap(page, (x) => x.ui && x.ui.touchpad_buttons, 3000, "touchpad for input");
		const down = findRect(s.ui.touchpad_buttons, (b) => b.id === "down");
		const aBtn = findRect(s.ui.touchpad_buttons, (b) => b.id === "a");
		if (down) { await tapRect(page, cdp, down, 70); await sleep(220); }
		if (aBtn) await tapRect(page, cdp, aBtn, 70);
		await sleep(1200);
		phoneScreenshot(b);
		best = Math.max(best, await diffRatio(a, b));
		if (best > 0.002) break;
	}
	return best;
}

async function selectSystem(page, cdp, want) {
	let s = await waitSnap(page, (x) => x.screen === "home" && x.ui && x.ui.tab_rects, 6000, "home for system select");
	if (!s.ui || s.ui.tab !== 0) {
		await tapRect(page, cdp, s.ui.tab_rects[0], 70);
		s = await waitSnap(page, (x) => x.ui && x.ui.tab === 0 && x.ui.system_rects && x.ui.system_rects.length > 0, 8000, "SYSTEMS tab");
		await sleep(450);
	}
	for (let i = 0; i < 10; i++) {
		s = await waitSnap(page, (x) => x.ui && x.ui.system_rects, 3000, "systems");
		if (s.ui.system_name === want) return s;
		const names = s.ui.systems || [];
		const idx = names.indexOf(want);
		const cur = Number(s.ui.system_index || 0);
		const card = findRect(s.ui.system_rects, (r) => r.index === idx) ||
			findRect(s.ui.system_rects, (r) => r.index === cur + (idx > cur ? 1 : -1)) ||
			(s.ui.system_rects || [])[(s.ui.system_rects || []).length - 1];
		if (!card) break;
		await tapRect(page, cdp, card, 70);
		await sleep(550);
	}
	s = await waitSnap(page, (x) => x.ui && x.ui.system_name === want, 2500, "system " + want);
	return s;
}

async function launchFirstGame(page, cdp, system, expectedCore) {
	await selectSystem(page, cdp, system);
	await sleep(450);
	const s = await waitSnap(page, (x) => x.screen === "home" && x.ui && x.ui.game_rects && x.ui.game_rects.length > 0, 6000, "games for " + system);
	const tile = findRect(s.ui.game_rects, (r) => r.selected) || s.ui.game_rects[0];
	await tapRect(page, cdp, tile, 70);
	const ready = await waitSnap(page, (x) => x.screen === "player" && x.startup_state === 1 && x.frames_presented >= 15 && x.ui && x.ui.touchpad_visible === true, 45000, "player " + system);
	if (String(ready.active_core) !== expectedCore) throw new Error("wrong core " + ready.active_core + " expected " + expectedCore);
	if (ready.last_error) throw new Error("core error: " + ready.last_error);
	return ready;
}

async function pauseByTouch(page, cdp) {
	const s = await waitSnap(page, (x) => x.screen === "player" && x.ui && x.ui.touchpad_buttons, 4000, "player pad");
	const btn = findRect(s.ui.touchpad_buttons, (b) => b.id === "pause");
	await tapRect(page, cdp, btn, 70);
	const p = await waitSnap(page, (x) => x.panel === "pause" && x.paused === true && x.ui && x.ui.pause_buttons && x.ui.pause_buttons.length >= 4, 7000, "pause menu");
	await sleep(350);
	return p;
}

async function resumeByTouch(page, cdp) {
	const s = await waitSnap(page, (x) => x.panel === "pause" && x.ui && x.ui.pause_buttons, 2000, "pause menu for resume");
	const b = findRect(s.ui.pause_buttons, (x) => x.id === "resume");
	await tapRect(page, cdp, b, 70);
	return await waitSnap(page, (x) => x.paused === false && x.panel === "", 7000, "resumed");
}

async function exitToHome(page, cdp) {
	let s = await waitSnap(page, (x) => x.screen, 4000, "state");
	if (s.screen === "home") return s;
	if (!(s.panel === "pause" && s.paused === true)) {
		const pb = findRect(s.ui.touchpad_buttons || [], (b) => b.id === "pause");
		if (pb) await tapRect(page, cdp, pb, 70);
		s = await waitSnap(page, (x) => x.panel === "pause" && x.ui && x.ui.pause_buttons && x.ui.pause_buttons.length >= 4, 7000, "pause for exit");
		await sleep(360);
	}
	const ex = findRect(s.ui.pause_buttons, (b) => b.id === "exit");
	await tapRect(page, cdp, ex, 70);
	return await waitSnap(page, (x) => x.screen === "home" && x.has_session === false, 9000, "home after exit");
}

async function main() {
	const checks = new Checks("phone_installed");
	fs.mkdirSync(shotDir, { recursive: true });

	// ---- static icon/manifest checks (built PWA, same bytes served over HTTPS)
	const manifest = JSON.parse(fs.readFileSync(path.join(projectRoot, "build", "web", "index.manifest.json"), "utf8"));
	checks.ok(manifest.display === "standalone" && manifest.orientation === "any", "manifest: standalone display, orientation any (" + manifest.display + ", " + manifest.orientation + ")");	
	checks.ok(manifest.lang === "es-MX" && manifest.start_url === "./index.html" && manifest.scope === "./", "manifest: Spanish default, relative start_url/scope for the /Mimi-Nano/ subpath");
	checks.ok(manifest.theme_color.toLowerCase() === "#000000", "manifest theme color is pure black for the system bars (" + manifest.theme_color + ")");
	checks.ok(manifest.background_color.toLowerCase() === "#12141c", "manifest background keeps dark ink splash (" + manifest.background_color + ")");
	const iconSources = (manifest.icons || []).map((i) => i.src);
	checks.ok(iconSources.includes("icons/icon_192.png") && iconSources.includes("icons/icon_512.png") && iconSources.includes("icons/icon_maskable_512.png"), "manifest uses the regenerated orange icon set (" + iconSources.join(", ") + ")");
	const iconPng = decodePng(fs.readFileSync(path.join(projectRoot, "build", "web", "icons", "icon_512.png")));
	let orange = 0, blue = 0;
	for (let i = 0; i < iconPng.width * iconPng.height; i++) {
		const o = i * 4;
		const r = iconPng.rgba[o], g = iconPng.rgba[o + 1], b = iconPng.rgba[o + 2], a = iconPng.rgba[o + 3];
		if (a < 200) continue;
		if (r > 180 && g > 80 && g < 200 && b < 140) orange++;
		if (b > 150 && r < 130) blue++;
	}
	checks.ok(orange > 50000 && blue < 500, "icon_512.png is orange, not blue (orange px=" + orange + ", blue px=" + blue + ")");
	report.icon = { orangePixels: orange, bluePixels: blue, sources: iconSources };

	const pkgs = webapkPackages();
	report.webapkPackages = pkgs;
	const pkg = findMimiWebapk();
	report.pkg = pkg;
	checks.ok(pkgs.includes(pkg) && pkg.length > 0, "Mimi Nano WebAPK package present (" + pkg + "; packages: " + pkgs.length + ")");

	// Always exercise a real launcher-icon launch first.
	setRotation(true);
	await sleep(1200);
	report.launcher = await launchFromLauncher(pkg);
	checks.ok(report.launcher.via === "launcher-icon", "launched the installed PWA from the home-screen icon (" + JSON.stringify(report.launcher).slice(0, 160) + ")");
	const focusAfterLaunch = currentFocus();
	checks.ok(/webapp|webapk|SameTaskWebApk/i.test(focusAfterLaunch), "launcher icon opened the WebAPK activity (" + focusAfterLaunch + ")");

	// ---- online standalone checks ------------------------------------------
	setRotation(true);
	let { browser, page, snap } = await waitForStandaloneHome(90000, "installed home portrait");
	snap = await waitSnap(page, (x) => x.library_count === 103 && x.ui && x.ui.systems && x.ui.systems.length === 4, 20000, "installed library loaded");
	await sleep(600);
	const metrics0 = await page.evaluate(() => JSON.parse(window.MimiBridge.getJsMetrics()));
	report.steps.push({ phase: "online-portrait-home", metrics: metrics0, ui_size: snap.ui_size, insets: snap.ui_insets });
	checks.ok(metrics0.standalone === true, "display-mode standalone is true");
	const pageOrigin = await page.evaluate(() => ({ origin: location.origin, path: location.pathname }));
	checks.ok(pageOrigin.origin === "https://tsintsuni.github.io" && pageOrigin.path.startsWith("/Mimi-Nano/"), "installed WebAPK runs from the permanent GitHub Pages origin (" + pageOrigin.origin + pageOrigin.path + ")");
	checks.ok(snap.locale === "es_MX", "installed PWA starts in Mexican Spanish (" + snap.locale + ")");
	const instTabs = snap.ui.tab_rects || [];
	checks.ok(instTabs.length === 3 && instTabs.every((r) => r.h >= 48 && r.y > snap.ui_size[1] - 120), "installed Home uses the Android-style bottom navigation bar");
	checks.ok(snap.ui_orientation === "portrait" && snap.ui_size[0] <= 500, "installed app portrait layout uses the full window (" + JSON.stringify(snap.ui_size) + ", viewport " + JSON.stringify(metrics0.viewport) + ")");
	checks.ok(Math.abs(snap.ui_size[1] - metrics0.viewport[1]) <= 1 && Math.abs(snap.ui_size[0] - metrics0.viewport[0]) <= 1, "logical canvas fills the standalone window");
	checks.ok(Number(snap.library_count) === 103, "installed PWA shares the 103-title D:\\ROM library (" + snap.library_count + ")");
	checks.ok(Array.isArray(snap.ui.systems) && snap.ui.systems.length === 4, "library lists all four systems (" + JSON.stringify(snap.ui.systems) + ")");
	checks.ok(snap.ui.install_visible === false, "INSTALL APP call-to-action is hidden once installed");
	const homeShot = path.join(shotDir, "installed_portrait_home.png");
	phoneScreenshot(homeShot);
	report.home_ui = snap.ui;
	const homePng = decodePng(fs.readFileSync(homeShot));
	const pixelAt = (img, x, y) => {
		const i = (Math.max(0, Math.min(img.height - 1, Math.round(y))) * img.width + Math.max(0, Math.min(img.width - 1, Math.round(x)))) * 4;
		return [img.rgba[i], img.rgba[i + 1], img.rgba[i + 2]];
	};
	const statusPx = pixelAt(homePng, homePng.width * 0.5, 30);
	const navPx = pixelAt(homePng, homePng.width * 0.15, homePng.height - 20);
	checks.ok(statusPx.every((v) => v <= 2), "installed portrait status bar is pure black (" + JSON.stringify(statusPx) + ")");
	checks.ok(navPx.every((v) => v <= 2), "installed portrait navigation bar is pure black (" + JSON.stringify(navPx) + ")");

	// Service worker cache completeness (used later by the offline launch).
	let ci = await cacheInfo(page);
	for (let i = 0; i < 30 && !(ci.active && ci.controller && ci.count >= 24); i++) { await sleep(1000); ci = await cacheInfo(page); }
	report.cacheOnline = { active: ci.active, controller: ci.controller, count: ci.count, keys: ci.cacheKeys };
	checks.ok(ci.controller && ci.active && ci.count >= 24, "service worker active and precaching (" + ci.count + " entries)");
	const need = ["index.html", "index.js", "index.wasm", "index.pck", "cores/gambatte.wasm", "cores/mgba.wasm", "cores/snes9x.wasm", "cores/nestopia.wasm", "mimi_bridge.js", "icons/icon_192.png", "icons/icon_maskable_512.png"];
	const missingCache = need.filter((n) => !(ci.entries || []).includes(n));
	checks.ok(missingCache.length === 0, "precache includes the engine, all 4 cores and orange icons" + (missingCache.length ? " missing " + missingCache.join(",") : ""));

	// The latest export carries the notranslate meta and the newer cache key.
	const hasNoTranslate = await page.evaluate(() => !!document.querySelector('meta[name="google"]')).catch(() => false);
	checks.ok(hasNoTranslate, "installed PWA serves the latest export (notranslate meta present)");

	// ---- online play: portrait, pause, rotate mid-game, exit --------------
	let game = await launchFirstGame(page, await cdpFor(page), "Game Boy", "Gambatte");
	report.steps.push({ phase: "online-portrait-game", core: game.active_core, rom: game.active_rom_id, video: game.video_rect, ui_size: game.ui_size });
	checks.ok(game.active_core === "Gambatte" && game.frames_presented >= 15, "launched a Game Boy title inside the installed PWA (" + game.active_rom_id + ")");
	checks.ok(Number(game.audio_frames_pulled) > 0, "audio frames are pulled in the installed PWA (" + game.audio_frames_pulled + ")");
	const gameButtons = (game.ui.touchpad_buttons || []).map((b) => b.id);
	checks.ok(gameButtons.includes("rewind") && gameButtons.includes("fast_forward") && gameButtons.includes("pause"), "installed game touch deck exposes Rebobinar / Men? / Avance r?pido");
	const instSel = findRect(game.ui.touchpad_buttons, (b) => b.id === "select"), instStart = findRect(game.ui.touchpad_buttons, (b) => b.id === "start");
	checks.ok(instSel && instSel.label === "SELECT" && instStart && instStart.label === "START", "installed portrait touch deck labels SELECT and START in es_MX");
	checks.ok(Number(game.audio_output_latency_ms) > 0 && Number(game.video_delay_ms) > 0 && Math.abs(Number(game.video_delay_ms) - (Number(game.audio_pipeline_ms) - 20)) <= 20, "installed PWA aligns video delay with measured audio pipeline (" + game.audio_pipeline_ms + " ms audio, " + game.video_delay_ms + " ms video delay)");
	const vp = game.video_rect || {};
	checks.ok(vp.w >= game.ui_size[0] - 2 && vp.y <= 16 && vp.y + vp.h <= game.ui_size[1] * 0.62, "portrait game video fills the top band (" + JSON.stringify(vp) + ")");
	const act1 = await frameActivity(page, await cdpFor(page), "portrait_game");
	checks.ok(act1 > 0.002, "installed portrait game renders animating frames (pixel diff " + (act1 * 100).toFixed(2) + "%)");
	const fA = Number(game.frames_presented);
	await sleep(1000);
	const fB = Number((await waitSnap(page, (x) => x.frames_presented !== undefined, 2000, "frames")).frames_presented);
	checks.ok(fB > fA + 15, "emulation runs at speed in the installed PWA (" + fA + " -> " + fB + " frames/s)");

	const psP = await pauseByTouch(page, await cdpFor(page));
	report.steps.push({ phase: "online-portrait-pause", buttons: pauseSummary(psP.ui.pause_buttons) });
	checks.ok(psP.ui.pause_buttons.every((b) => b.h >= 48 && b.w >= game.ui_size[0] - 60), "portrait pause menu buttons are large full-width touch targets");
	phoneScreenshot(path.join(shotDir, "installed_portrait_pause.png"));
	await resumeByTouch(page, await cdpFor(page));
	await sleep(300);

	const framesBeforeRot = Number((await waitSnap(page, (x) => x.frames_presented > 0, 3000, "frames")).frames_presented);
	setRotation(false);
	const land = await waitSnap(page, (x) => x.ui_orientation === "landscape" && x.ui_size && x.ui_size[0] > x.ui_size[1] && x.video_rect && x.video_rect.w > 80 && x.video_rect.h > 80, 10000, "rotated landscape in installed PWA");
	checks.ok(land.screen === "player" && land.startup_state === 1 && land.active_rom_id === game.active_rom_id, "rotating to landscape keeps the running session");
	await sleep(1000);
	const landAfter = await waitSnap(page, (x) => x.frames_presented !== undefined, 2000, "frames after rotate");
	checks.ok(Number(landAfter.frames_presented) > framesBeforeRot + 4, "frames continue after rotation (" + framesBeforeRot + " -> " + landAfter.frames_presented + ")");
	const lv = landAfter.video_rect || {};
	checks.ok(Math.abs(lv.x - (landAfter.ui_size[0] - lv.w) / 2) < 2 && lv.y >= 20 && lv.y + lv.h <= landAfter.ui_size[1] + 1 && lv.h < landAfter.ui_size[1], "landscape video is aspect-fit in the centre region between controls (" + JSON.stringify(lv) + ")");
	const lpad = landAfter.ui.touchpad_buttons || [];
	checks.ok(lpad.length >= 8 && lpad.every((b) => b.w >= 44 && b.h >= 44 && b.x >= -1 && b.y >= -1 && b.x + b.w <= landAfter.ui_size[0] + 1 && b.y + b.h <= landAfter.ui_size[1] + 1), "landscape touch controls are >= 44px and inside the window (" + lpad.length + " controls)");
	const landSel = findRect(lpad, (b) => b.id === "select"), landStart = findRect(lpad, (b) => b.id === "start");
	checks.ok(landSel && landSel.label === "SELECT" && landStart && landStart.label === "START", "installed landscape touch deck labels SELECT and START in es_MX");
	checks.ok(lpad.every((b) => !(b.x < lv.x + lv.w && lv.x < b.x + b.w && b.y < lv.y + lv.h && lv.y < b.y + b.h)), "landscape touch controls never overlap the game video (installed standalone)");
	report.steps.push({ phase: "online-landscape-game", ui_size: landAfter.ui_size, video: lv, touch_buttons: lpad.length });
	phoneScreenshot(path.join(shotDir, "installed_landscape_game.png"));
	const landPng = decodePng(fs.readFileSync(path.join(shotDir, "installed_landscape_game.png")));
	const landNavPx = pixelAt(landPng, landPng.width - 20, landPng.height * 0.5);
	const landStatusPx = pixelAt(landPng, landPng.width * 0.5, 15);
	checks.ok(landNavPx.every((v) => v <= 2), "installed landscape navigation bar is pure black (" + JSON.stringify(landNavPx) + ")");
	checks.ok(landStatusPx.every((v) => v <= 2), "installed landscape status bar is pure black (" + JSON.stringify(landStatusPx) + ")");
	const psL = await pauseByTouch(page, await cdpFor(page));
	checks.ok(psL.ui.pause_buttons.length >= 6 && new Set(psL.ui.pause_buttons.map((b) => Math.round(b.x))).size === 2, "landscape pause menu uses the 2-column grid");
	phoneScreenshot(path.join(shotDir, "installed_landscape_pause.png"));
	await resumeByTouch(page, await cdpFor(page));
	await sleep(300);
	const home = await exitToHome(page, await cdpFor(page));
	checks.ok(home.screen === "home" && home.has_session === false, "pause -> EXIT returns to Home");
	report.steps.push({ phase: "online-exit" });

	// ---- offline cold start from the home-screen icon ---------------------
	// Verify the newest cache is complete before cutting the network.
	ci = await cacheInfo(page);
	const missingBeforeOffline = need.filter((n) => !(ci.entries || []).includes(n));
	checks.ok(missingBeforeOffline.length === 0, "cache complete before airplane mode (" + ci.count + " entries)");
	await browser.close().catch(() => {});

	setRotation(true);
	await sleep(500);
	setAirplane(true);
	await sleep(2500);
	checks.ok(airplaneOn(), "airplane mode is ON (no Wi-Fi or cellular network)");
	adb(["shell", "am", "force-stop", "com.android.chrome"]);
	adb(["shell", "am", "force-stop", pkg]);
	await sleep(1500);

	report.launcherOffline = await launchFromLauncher(pkg);
	checks.ok(report.launcherOffline.via === "launcher-icon", "offline launch came from the home-screen icon (" + JSON.stringify(report.launcherOffline).slice(0, 140) + ")");
	const off = await waitForStandaloneHome(90000, "offline installed home");
	browser = off.browser; page = off.page; snap = off.snap;
	snap = await waitSnap(page, (x) => x.library_count === 103 && x.ui && x.ui.systems && x.ui.systems.length === 4, 20000, "offline installed library loaded");
	const metricsOff = await page.evaluate(() => JSON.parse(window.MimiBridge.getJsMetrics()));
	report.steps.push({ phase: "offline-portrait-home", metrics: metricsOff, ui_size: snap.ui_size });
	checks.ok(metricsOff.online === false, "page reports navigator.onLine === false");
	checks.ok(metricsOff.standalone === true, "offline cold start is still in standalone mode");
	checks.ok(snap.screen === "home" && snap.ui && snap.ui.tab_rects && snap.ui_size[0] <= 500, "offline cold start renders the responsive Home UI (" + JSON.stringify(snap.ui_size) + ")");
	checks.ok(Number(snap.library_count) === 103, "offline cold start keeps all 103 imported titles (" + snap.library_count + ")");
	checks.ok(Array.isArray(metricsOff.jsErrors) && metricsOff.jsErrors.length === 0, "offline cold start has no JS errors (" + JSON.stringify((metricsOff.jsErrors || []).slice(0, 2)) + ")");
	phoneScreenshot(path.join(shotDir, "installed_offline_home.png"));
	const offCache = await cacheInfo(page);
	report.cacheOffline = { controller: offCache.controller, count: offCache.count, keys: offCache.cacheKeys };
	checks.ok(offCache.controller === true && offCache.count >= 24, "service worker serves the offline app from cache (" + offCache.count + " entries)");

	// Offline play: Game Boy Advance (mGBA) in portrait, rotate mid-game, exit.
	const offGame = await launchFirstGame(page, await cdpFor(page), "Game Boy Advance", "mGBA");
	report.steps.push({ phase: "offline-portrait-game", core: offGame.active_core, rom: offGame.active_rom_id, video: offGame.video_rect, ui_size: offGame.ui_size });
	checks.ok(offGame.active_core === "mGBA" && offGame.frames_presented >= 15, "offline: launched a GBA title with the cached mGBA core (" + offGame.active_rom_id + ")");
	checks.ok(Number(offGame.audio_frames_pulled) > 0, "offline: audio frames are pulled (" + offGame.audio_frames_pulled + ")");
	const actOff = await frameActivity(page, await cdpFor(page), "offline_game");
	checks.ok(actOff > 0.002, "offline: game renders animating frames (pixel diff " + (actOff * 100).toFixed(2) + "%)");
	const offFramesA = Number(offGame.frames_presented);
	await sleep(1000);
	const offFramesB = Number((await waitSnap(page, (x) => x.frames_presented !== undefined, 2000, "offline frames")).frames_presented);
	checks.ok(offFramesB > offFramesA + 15, "offline: emulation runs at speed (" + offFramesA + " -> " + offFramesB + " frames/s)");
	phoneScreenshot(path.join(shotDir, "installed_offline_game.png"));
	const offPs = await pauseByTouch(page, await cdpFor(page));
	checks.ok(offPs.ui.pause_buttons.length >= 6, "offline: touch pause menu opens");
	await resumeByTouch(page, await cdpFor(page));
	await sleep(250);
	setRotation(false);
	const offLand = await waitSnap(page, (x) => x.ui_orientation === "landscape" && x.ui_size && x.ui_size[0] > x.ui_size[1] && x.screen === "player" && x.startup_state === 1, 10000, "offline rotate landscape");
	checks.ok(offLand.active_rom_id === offGame.active_rom_id && offLand.frames_presented > offFramesB, "offline: rotating to landscape keeps the session running");
	phoneScreenshot(path.join(shotDir, "installed_offline_landscape_game.png"));
	await exitToHome(page, await cdpFor(page));
	checks.ok(true, "offline: pause -> EXIT returns to Home");

	// Restore network + rotation.
	await browser.close().catch(() => {});
	setAirplane(false);
	setRotation(true);
	restoreOnline();
	await sleep(3000);
	report.airplaneRestored = !airplaneOn();

	report.checks = checks.count;
	report.failed = checks.failed;
	const ok = checks.summary();
	fs.writeFileSync(reportPath, JSON.stringify({ ...report, ok, finishedAt: new Date().toISOString() }, null, 2));
	process.exit(ok ? 0 : 1);
}

function restoreOnline() {
	try { adb(["shell", "svc", "wifi", "enable"]); } catch (e) { /* ignore */ }
	try { adb(["shell", "svc", "data", "enable"]); } catch (e) { /* ignore */ }
}
const cdpSessions = new WeakMap();
async function cdpFor(page) {
	// Touch dispatch through a per-page CDP session created lazily.
	if (!cdpSessions.has(page)) cdpSessions.set(page, await page.context().newCDPSession(page));
	return cdpSessions.get(page);
}
function pauseSummary(buttons) {
	return (buttons || []).map((b) => b.id + ":" + Math.round(b.w) + "x" + Math.round(b.h));
}

main().catch(async (err) => {
	console.log("FATAL", err && err.stack ? err.stack : String(err));
	try { setAirplane(false); } catch (e) { /* ignore */ }
	try { adb(["shell", "settings", "put", "system", "accelerometer_rotation", "1"]); } catch (e) { /* ignore */ }
	try { fs.writeFileSync(reportPath, JSON.stringify({ ...report, fatal: String(err && err.stack ? err.stack : err), finishedAt: new Date().toISOString() }, null, 2)); } catch (e) { /* ignore */ }
	process.exit(1);
});
