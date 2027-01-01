#!/usr/bin/env node
// Android/browser integration checks on desktop Edge: visibility auto-pause +
// wake-lock state, back-gesture guard while playing / paused / in Settings,
// live language switch, install prompt hook, touch_controls=on shows the pad
// without touch, Settings focus/scroll state restore, and offline PWA reload.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, acceptQuickResumeIfShown
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8077);

async function press(page, keys, waitMs = 110) {
	for (const key of keys) {
		await page.keyboard.press(key);
		await sleep(waitMs);
	}
}

async function pauseCombo(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
}

async function rescueToHome(page) {
	for (let attempt = 0; attempt < 4; attempt++) {
		let s = await snapshot(page);
		if (s.screen === "home") return;
		if (s.screen === "settings") {
			await press(page, ["Escape"]);
		} else if (s.screen === "player") {
			if (s.panel === "" || s.panel === "gallery" || s.panel === "rewind" || s.panel === "shaders" || s.panel === "core_options") {
				if (s.panel === "") {
					await pauseCombo(page);
					await sleep(300);
				}
				s = await snapshot(page);
				if (s.panel && s.panel !== "pause") { await press(page, ["Escape"]); await sleep(300); }
			}
			await page.keyboard.press("Escape");
			await sleep(300);
			await pauseCombo(page);
			await sleep(300);
			for (let i = 0; i < 8; i++) { await page.keyboard.press("ArrowDown"); await sleep(40); }
			await page.keyboard.press("Enter");
			await sleep(500);
		} else {
			await sleep(400);
		}
	}
}

async function main() {
	const checks = new Checks("android_polish");
	const gbPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");
	const gbB64 = fs.readFileSync(gbPath).toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		const context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(40, 40);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "synthetic_gb.gb"); }, gbB64);
		await waitForSnapshot(page, (s) => s.library_count === 1, 20000, "seeded");
		await press(page, ["e"]);
		await sleep(300);
		await press(page, ["Enter"]);
		await sleep(200);
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player ready");
		await waitForSnapshot(page, (s) => s.frames_presented >= 10, 10000, "frames");

		// ---- wake lock on while playing --------------------------------
		let snap = await waitForSnapshot(page, (s) => s.wake_lock_on === true, 5000, "wake lock requested while playing");
		checks.equal(snap.wake_lock_on, true, "wake lock is requested while playing unpaused");
		checks.equal(snap.back_guard_on, true, "back guard sentinel active during gameplay");

		// ---- visibility hidden -> auto pause ---------------------------
		await page.evaluate(() => {
			Object.defineProperty(document, "hidden", { configurable: true, get: () => true });
			Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" });
			document.dispatchEvent(new Event("visibilitychange"));
		});
		snap = await waitForSnapshot(page, (s) => s.hidden === true && s.panel === "pause" && s.paused === true, 6000, "hidden auto-pauses");
		checks.ok(snap.panel === "pause" && snap.paused === true, "hiding the page auto-pauses the game into the pause menu");
		checks.equal(snap.wake_lock_on, false, "wake lock released while hidden/paused");
		const framesHidden = Number(snap.frames_presented);
		await sleep(500);
		checks.ok(Number((await snapshot(page)).frames_presented) <= framesHidden + 1, "frames stop while hidden");

		// ---- visible again -> stays paused -----------------------------
		await page.evaluate(() => {
			Object.defineProperty(document, "hidden", { configurable: true, get: () => false });
			Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "visible" });
			document.dispatchEvent(new Event("visibilitychange"));
		});
		await sleep(700);
		snap = await snapshot(page);
		checks.ok(snap.hidden === false && snap.paused === true && snap.panel === "pause", "returning to the page stays paused until the user resumes");
		await page.keyboard.press("Escape");
		snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed manually");
		checks.equal(snap.wake_lock_on, true, "wake lock requested again after manual resume");

		// ---- Android back gesture while playing -> pause ---------------
		await page.evaluate(() => { history.back(); });
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 6000, "back gesture pauses gameplay");
		checks.ok(snap.paused === true && snap.panel === "pause", "back gesture pauses an active game");
		// ---- back gesture while paused -> resume/close overlay ---------
		await page.evaluate(() => { history.back(); });
		snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "back gesture closes pause menu");
		checks.ok(snap.paused === false && snap.panel === "", "back gesture closes the pause menu and resumes");

		// ---- exit to home: guard off, wake lock off --------------------
		await pauseCombo(page);
		await sleep(350);
		for (let i = 0; i < 8; i++) { await page.keyboard.press("ArrowDown"); await sleep(60); }
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.back_guard_on === false && s.wake_lock_on === false, 8000, "home after exit");
		checks.ok(snap.back_guard_on === false && snap.wake_lock_on === false, "home root releases back guard and wake lock");

		// ---- Settings: back guard, language live switch, install prompt --
		await press(page, ["v"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings opened");
		checks.equal(snap.ui.focus_id, "language", "Settings opens with focus on LANGUAGE");
		checks.equal(snap.locale, "es_MX", "fresh profile starts in es_MX");
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.locale === "en", 5000, "locale switched to en");
		checks.ok(true, "LANGUAGE row live-switches the locale to en");
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.locale === "es_MX", 5000, "locale switched back to es_MX");
		checks.ok(true, "LANGUAGE row cycles back to es_MX");
		// Install row (index 23 from language: 14 rows before it incl. the
		// latency/quick-resume/rewind choices and library export/import).
		await press(page, Array(23).fill("ArrowDown"), 55);
		await sleep(200);
		snap = await snapshot(page);
		checks.equal(snap.ui.focus_id, "install", "D-pad down reaches the INSTALL APP row");
		checks.equal(snap.ui.install_visible, true, "INSTALL APP row visible in browser");
		checks.equal(snap.ui.update_visible, false, "UPDATE APP row hidden when no update is waiting");
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.status_key === "settings.install_hint", 3000, "install hint without prompt");
		checks.equal(snap.ui.status_key, "settings.install_hint", "without beforeinstallprompt the row shows the localized hint");
		await sleep(2800);
		await page.evaluate(() => {
			const ev = new Event("beforeinstallprompt");
			ev.prompt = () => { window.__mimiPrompted = true; };
			ev.userChoice = Promise.resolve({ outcome: "accepted" });
			window.dispatchEvent(ev);
		});
		await sleep(200);
		checks.equal(await page.evaluate(() => window.MimiBridge.canInstall()), 1, "captured beforeinstallprompt enables canInstall");
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.status_key === "settings.install_prompt", 3000, "install prompt invoked");
		checks.equal(await page.evaluate(() => window.__mimiPrompted === true), true, "tapping INSTALL APP calls prompt() on the captured event");
		await sleep(2800);

		// ---- touch_controls = on shows the pad without touch -----------
		await press(page, Array(19).fill("ArrowUp"), 55); // install(23) -> touch_controls(4)
		await sleep(200);
		checks.equal((await snapshot(page)).ui.focus_id, "touch_controls", "Up navigation returns to TOUCH CONTROLS");
		await press(page, ["Enter"]); // auto -> on
		await waitForSnapshot(page, (s) => s.touch_controls === "on", 4000, "touch controls on");
		checks.ok(true, "TOUCH CONTROLS row switches to on");
		await press(page, ["Escape"]);
		await waitForSnapshot(page, (s) => s.screen === "home", 6000, "back home from settings");
		await sleep(300);
		// Home state was restored (SYSTEMS tab, game rail focused) -> launch immediately.
		await press(page, ["Enter"]);
		await acceptQuickResumeIfShown(page);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.ui && s.ui.touchpad_visible === true, 40000, "pad visible with touch_controls=on");
		checks.equal(snap.ui.touchpad_visible, true, "touch_controls=on shows the gamepad even in keyboard mode");
		// exit back to home
		await pauseCombo(page);
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause for exit");
		await sleep(300);
		for (let i = 0; i < 8; i++) { await page.keyboard.press("ArrowDown"); await sleep(60); }
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home again");
		await sleep(300);
		// A fresh Settings visit starts at LANGUAGE.
		await press(page, ["v"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings again");
		checks.equal(snap.ui.focus_id, "language", "a fresh Settings visit starts on LANGUAGE");
		await press(page, Array(4).fill("ArrowDown"), 70);
		await sleep(200);
		checks.equal((await snapshot(page)).ui.focus_id, "touch_controls", "D-pad reaches TOUCH CONTROLS");
		await press(page, ["Enter"]); // on -> off
		await waitForSnapshot(page, (s) => s.touch_controls === "off", 4000, "touch controls off");
		await press(page, ["Enter"]); // off -> auto
		await waitForSnapshot(page, (s) => s.touch_controls === "auto", 4000, "touch controls auto");
		checks.ok(true, "TOUCH CONTROLS cycles on -> off -> auto");
		// Settings -> Core options sub-screen and back restores the focus row.
		await press(page, Array(4).fill("ArrowUp"), 60);
		await press(page, Array(14).fill("ArrowDown"), 55);
		await sleep(200);
		checks.equal((await snapshot(page)).ui.focus_id, "core_options", "navigates to CORE OPTIONS row");
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.screen === "core_settings", 8000, "core settings screen");
		await press(page, ["Escape"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "core_options", 8000, "settings restored focus");
		checks.equal(snap.ui.focus_id, "core_options", "returning from a Settings sub-screen restores the semantic focus row");

		// ---- Back gesture from Settings returns Home ---------------
		await page.evaluate(() => { history.back(); });
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.back_guard_on === false, 6000, "back gesture closes settings");
		checks.ok(snap.screen === "home" && snap.back_guard_on === false, "back gesture in Settings returns Home and drops the guard");

		// ---- Offline PWA reload ----------------------------------------
		const cacheComplete = await page.evaluate(async () => {
			const deadline = Date.now() + 30000;
			while (Date.now() < deadline) {
				const keys = await caches.keys();
				for (const key of keys) {
					const cache = await caches.open(key);
					const names = ["index.html", "index.js", "index.wasm", "index.pck", "mimi_bridge.js", "mimi_worker.js", "cores/gambatte.wasm", "cores/nestopia.wasm", "cores/snes9x.wasm", "cores/mgba.wasm", "offline.html", "icons/icon_512.png"];
					let all = true;
					for (const n of names) if (!(await cache.match(n))) { all = false; break; }
					if (all) return true;
				}
				await new Promise((r) => setTimeout(r, 300));
			}
			return false;
		});
		checks.ok(cacheComplete, "service worker cache holds the app shell + all four core modules");
		// One controlled reload caches index.wasm/index.pck through the SW.
		await page.reload({ waitUntil: "load" });
		await waitForApp(page, 90000);
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "library after controlled reload");
		const shellCached = await page.evaluate(async () => {
			const keys = await caches.keys();
			for (const key of keys) {
				const cache = await caches.open(key);
				const a = await cache.match("index.wasm");
				const b = await cache.match("index.pck");
				if (a && b) return true;
			}
			return false;
		});
		checks.ok(shellCached, "index.wasm and index.pck are cached for offline starts");
		await context.setOffline(true);
		await page.reload({ waitUntil: "load", timeout: 90000 }).catch(() => {});
		let offlineOk = false;
		try {
			await page.waitForFunction(() => window.__mimiTest && window.__mimiTest.snapshot && window.__mimiTest.snapshot().screen === "home", null, { timeout: 90000 });
			offlineOk = true;
		} catch (err) { offlineOk = false; }
		checks.ok(offlineOk, "offline reload boots the app from the service worker cache");
		if (offlineOk) {
			const offSnap = await snapshot(page);
			checks.equal(offSnap.library_count, 1, "imported library and metadata still load offline");
			checks.equal(await page.evaluate(() => window.MimiBridge.getSessionState() !== ""), true, "bridge works offline");
		}
		await context.setOffline(false);

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line) && !/net::ERR_INTERNET_DISCONNECTED|Failed to load resource|Network error|navigation preload/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		if (realErrors.length > 0) for (const line of realErrors.slice(0, 8)) console.log("    ERR " + line.slice(0, 220));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 700)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
