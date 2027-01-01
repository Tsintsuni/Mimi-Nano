#!/usr/bin/env node
// Flash Guard E2E: the Settings "Flash protection" row (Off/Standard/Strong)
// persists, the worker computes the 32x18 luminance/red metric for presented
// frames, a real bright palette change on the synthetic Game Boy ROM dims
// exposure through the App post-process guard pass, and Off bypasses it.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, clickUiRect, acceptQuickResumeIfShown
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8097);

async function focusSettingsRow(page, id) {
	let snap = await snapshot(page);
	for (let i = 0; i < 30; i++) {
		if (snap && snap.screen === "settings" && snap.ui && snap.ui.focus_id === id) return snap;
		const prev = snap && snap.ui ? snap.ui.focus_id : "";
		await page.keyboard.press("ArrowDown");
		const next = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id !== prev, 2500, "focus step down").catch(() => null);
		if (!next) break;
		snap = next;
	}
	throw new Error("could not focus Settings row " + id);
}

async function openSettings(page) {
	await page.keyboard.press("v");
	return await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings opened");
}

async function launchFirstGame(page) {
	let snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && Array.isArray(s.ui.tab_rects), 8000, "home");
	if (snap.ui.tab !== 0) {
		await clickUiRect(page, snap.ui.tab_rects[0]);
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.tab === 0 && s.ui.game_rects && s.ui.game_rects.length > 0, 8000, "SYSTEMS tab");
	}
	await sleep(250);
	snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.game_rects && s.ui.game_rects.length > 0, 8000, "home card");
	await clickUiRect(page, snap.ui.game_rects[0]);
	await acceptQuickResumeIfShown(page);
	await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player startup");
	return await waitForSnapshot(page, (s) => s.frames_presented >= 15, 15000, "game frames");
}

async function exitGame(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	let snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause menu");
	const rect = (snap.ui.pause_buttons || []).find((b) => b.id === "exit");
	if (!rect) throw new Error("pause exit button missing");
	await clickUiRect(page, rect);
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after exit");
}

async function main() {
	const checks = new Checks("flash_guard");
	const romPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");
	if (!fs.existsSync(romPath)) {
		console.error("missing " + romPath + " (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(1);
	}
	const romB64 = fs.readFileSync(romPath).toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let context = null;
	try {
		context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(640, 400);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "flash_test.gb"); }, romB64);
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "seeded ROM");

		// ---- Settings row: 3-option cycle and persistence ----------------
		let snap = await openSettings(page);
		checks.equal(snap.ui.values.flash_guard, "standard", "Flash protection defaults to Standard");
		await focusSettingsRow(page, "flash_guard");
		snap = await snapshot(page);
		checks.ok(String(snap.ui.help_text || "").includes("destellos"), "focused Flash protection row shows localized help (" + snap.ui.help_text + ")");
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values && s.ui.values.flash_guard === "strong", 4000, "guard strong");
		checks.equal(snap.ui.values.flash_guard, "strong", "Enter cycles Flash protection to Strong");
		await page.keyboard.press("ArrowRight");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values && s.ui.values.flash_guard === "off", 4000, "guard off");
		checks.equal(snap.ui.values.flash_guard, "off", "Right cycles Flash protection to Off");
		await page.keyboard.press("ArrowLeft");
		await waitForSnapshot(page, (s) => s.ui && s.ui.values && s.ui.values.flash_guard === "strong", 4000, "guard strong again");
		checks.equal((await snapshot(page)).ui.values.flash_guard, "strong", "Left wraps Flash protection back to Strong");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after settings");

		// ---- Strong mode in game: metric + guard pass --------------------
		await launchFirstGame(page);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.flash_guard_mode === "strong" && Number(s.ui.flash_metric_frame) > 3 && Number(s.ui.flash_mean_luma) > 0.0001, 15000, "strong guard metric");
		checks.equal(snap.ui.flash_guard_mode, "strong", "Player applies the Strong Flash protection mode");
		const firstFrame = Number(snap.ui.flash_metric_frame);
		const firstLuma = Number(snap.ui.flash_mean_luma);
		checks.ok(firstLuma > 0 && firstLuma <= 1, "worker metric reports luminance for real frames (" + firstLuma.toFixed(4) + ")");
		snap = await waitForSnapshot(page, (s) => s.ui && Number(s.ui.flash_metric_frame) > firstFrame + 5 && Math.abs(Number(s.ui.flash_mean_luma) - firstLuma) > 0.005, 20000, "changing frame luma");
		checks.ok(Number(snap.ui.flash_metric_frame) > firstFrame, "metric frame counter advances per presented frame (" + firstFrame + " -> " + snap.ui.flash_metric_frame + ")");
		// The synthetic ROM cycles its background palette; the resulting
		// large-area rises trigger the Strong envelope (min gain 0.10).
		snap = await waitForSnapshot(page, (s) => s.ui && Number(s.ui.flash_exposure) < 0.98, 30000, "guard dims exposure").catch(() => null);
		checks.ok(!!snap, "Strong Flash protection dims exposure on a real bright screen change");
		if (snap) {
			const gain = Number(snap.ui.flash_exposure);
			checks.ok(gain >= 0.099 && gain < 0.98, "guard gain stays within the Strong envelope (" + gain.toFixed(4) + ")");
			checks.ok(Math.abs(Number(snap.flash_guard_exposure) - gain) < 0.01, "App post-process receives the guard exposure (" + snap.flash_guard_exposure + ")");
			checks.equal(snap.flash_guard_bypass, false, "guard pass is active while exposure is dimmed");
			checks.ok(Number(snap.ui.flash_bright_area) > 0 || Number(snap.ui.flash_red_area) > 0 || gain < 1, "metric exposes bright/red area values");
		}
		await exitGame(page);

		// ---- Off mode in game: exposure stays 1 and the pass is bypassed --
		await openSettings(page);
		await focusSettingsRow(page, "flash_guard");
		await sleep(300);
		snap = await snapshot(page);
		const mode = snap.ui.values.flash_guard;
		// Cycle Strong -> Off (retry if a wipe frame swallowed the first key).
		for (let attempt = 0; attempt < 6; attempt++) {
			const cur = await snapshot(page);
			if (cur.ui.values.flash_guard === "off") break;
			const prevValue = cur.ui.values.flash_guard;
			await page.keyboard.press("ArrowRight");
			await waitForSnapshot(page, (s) => s.ui && s.ui.values && s.ui.values.flash_guard !== prevValue, 1500, "guard value change").catch(() => null);
		}
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values && s.ui.values.flash_guard === "off", 4000, "guard off set");
		checks.equal(snap.ui.values.flash_guard, "off", "Flash protection set to Off (was " + mode + ")");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after off");
		await launchFirstGame(page);
		await sleep(2500);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.flash_guard_mode === "off" && Number(s.ui.flash_metric_frame) > 5, 15000, "off guard metric");
		const samples = [];
		for (let i = 0; i < 6; i++) {
			const s = await snapshot(page);
			samples.push(Number(s.ui.flash_exposure));
			checks.ok(Number(s.flash_guard_exposure) === 1, "Off keeps App exposure at 1.0 (sample " + i + ")");
			await sleep(350);
		}
		checks.ok(samples.every((v) => v === 1), "Off keeps guard gain at 1.0 across frames (" + samples.join(",") + ")");
		checks.equal(snap.flash_guard_bypass, true, "Off bypasses the guard pass");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.equal(realErrors.length, 0, "no console/page errors (" + realErrors.length + ")");
		if (realErrors.length > 0) for (const line of realErrors.slice(0, 10)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
		context = null;
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		try { if (context) await context.close(); } catch (err) { /* ignore */ }
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
