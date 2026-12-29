#!/usr/bin/env node
// Runtime error UX: a missing core module (route-aborted fetch) and a bad ROM
// both show the localized start-error modal, return Home cleanly, and a later
// launch still works; importing a corrupt ZIP is rejected with a localized
// error code and the library stays intact.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8080);

async function press(page, keys, waitMs = 110) {
	for (const key of keys) {
		await page.keyboard.press(key);
		await sleep(waitMs);
	}
}

async function main() {
	const checks = new Checks("error_flows");
	const gbPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");
	const corruptZip = path.join(projectRoot, "build", "test_roms", "corrupt.zip");
	const gbB64 = fs.readFileSync(gbPath).toString("base64");
	if (!fs.existsSync(corruptZip)) fs.writeFileSync(corruptZip, Buffer.from("this is not really a zip archive"));
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		// Block service workers so the route-abort is a real network failure
		// instead of a hit in the PWA precache.
		const context = await newContext(browser, { width: 1280, height: 720, serviceWorkers: "block" });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		let failWasm = true;
		await page.route("**/cores/gambatte.wasm", (route) => {
			if (failWasm) route.abort("failed");
			else route.continue();
		});
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(40, 40);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "synthetic_gb.gb"); }, gbB64);
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "seeded gb");
		await press(page, ["e"]);
		await sleep(300);
		await press(page, ["Enter"]);
		await sleep(200);
		await press(page, ["Enter"]);
		let snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.panel === "start_error", 30000, "missing wasm error modal");
		checks.equal(snap.panel, "start_error", "missing core module shows the localized start-error modal");
		checks.equal(snap.ui.error_key, "web.error_load_failed", "missing core maps to the localized load-failed message key");
		checks.ok(String(snap.ui.error_raw || "").length > 0, "failure carries a raw diagnostic (" + String(snap.ui.error_raw || "").slice(0, 80) + ")");
		fs.mkdirSync(path.join(projectRoot, "build", "screenshots"), { recursive: true });
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "error_missing_core.png") });
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.back_guard_on === false, 8000, "back home after error");
		checks.equal(snap.screen, "home", "dismissing the error modal returns Home and drops the back guard");

		// Same game launches fine once the core module is reachable again.
		await sleep(400);
		failWasm = false;
		await page.mouse.click(40, 40);
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 30000, "retry launch after error");
		checks.ok(snap.startup_state === 1, "a fresh worker launches successfully after a failed start");
		await waitForSnapshot(page, (s) => s.frames_presented >= 15, 12000, "retry frames");
		checks.ok(true, "frames resume after the retry");
		await page.mouse.click(1280 - 40, 40);
		await page.keyboard.down("Shift");
		await page.keyboard.press("Escape");
		await page.keyboard.up("Shift");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause for exit");
		await sleep(300);
		for (let i = 0; i < 8; i++) { await page.keyboard.press("ArrowDown"); await sleep(60); }
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after retry");

		// Corrupt ROM bytes: worker load failure for Nestopia (bad.nes).
		const badB64 = Buffer.from("this is definitely not a valid nes rom").toString("base64");
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "bad.nes"); }, badB64);
		snap = await waitForSnapshot(page, (s) => s.library_count === 2, 15000, "bad nes seeded");
		// Home is on SYSTEMS with the game rail focused on Game Boy; switch the
		// focus zone up to the system cards, move to the NES card, then launch.
		await sleep(400);
		await page.keyboard.press("ArrowUp");
		await sleep(250);
		await page.keyboard.press("ArrowRight");
		await sleep(300);
		await press(page, ["Enter"]);
		await sleep(200);
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.panel === "start_error", 30000, "bad rom error panel");
		checks.equal(snap.screen, "player", "bad ROM reaches the player error path");
		checks.equal(snap.panel, "start_error", "core load failure shows the localized error modal");
		checks.ok(String(snap.ui.error_raw || "").length > 0, "core load failure carries a diagnostic (" + String(snap.ui.error_raw || "").slice(0, 80) + ")");
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after bad rom");
		checks.equal(snap.screen, "home", "bad ROM error returns Home cleanly");
		await sleep(300);

		// Corrupt ZIP import through Settings -> ADD GAMES shows a localized error code.
		await press(page, ["v"]);
		await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings open");
		await press(page, Array(12).fill("ArrowDown"), 55); // add_games row
		await sleep(200);
		checks.equal((await snapshot(page)).ui.focus_id, "add_games", "ADD GAMES row reachable");
		const [chooser] = await Promise.all([
			page.waitForEvent("filechooser", { timeout: 8000 }),
			page.keyboard.press("Enter")
		]);
		await chooser.setFiles([corruptZip]);
		let status = null;
		for (let i = 0; i < 60; i++) {
			await sleep(150);
			status = JSON.parse(await page.evaluate(() => window.MimiBridge.getImportStatus()));
			if (status.busy === false && status.errors && status.errors.length > 0) break;
		}
		checks.ok(status && status.busy === false, "corrupt zip import finishes");
		checks.equal(status.added, 0, "corrupt zip adds nothing");
		checks.ok((status.errors || []).some((e) => e.code === "corrupt_zip"), "corrupt zip reports error code corrupt_zip");
		await sleep(400);
		checks.equal(Number((await snapshot(page)).library_count), 2, "library unchanged after failed import");
		await press(page, ["Escape"]);
		await waitForSnapshot(page, (s) => s.screen === "home", 6000, "back home from settings");

		// Expected warnings/errors are filtered; no unexpected console errors.
		const expected = [
			/favicon\.ico/, /cores\/gambatte\.wasm/, /ERR_FAILED|net::ERR/, /Failed to load resource/,
			/core: Nestopia|load failed|retro_load_game|Nst|Nestopia/,
			/unhandled exception|abort|RuntimeError/i, /worker/i
		];
		const unexpected = logs.errors.filter((line) => !expected.some((rx) => rx.test(line)));
		checks.ok(unexpected.length === 0, "no unexpected console errors (" + unexpected.length + ")");
		for (const line of unexpected.slice(0, 8)) console.log("    ERR " + line.slice(0, 220));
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
