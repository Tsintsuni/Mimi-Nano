#!/usr/bin/env node
// Settings media screens on desktop Edge: controller remapping screen opens
// and returns with focus restore; the default Shaders editor opens from
// Settings; the in-game ShaderPanel live-preview changes the paused WebGL
// game frame when switching from "No shaders" to a filtering scaler, without
// console/shader errors.
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8082);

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

function hash(buf) {
	return crypto.createHash("sha256").update(buf).digest("hex").slice(0, 16);
}

async function main() {
	const checks = new Checks("media_settings");
	const gbB64 = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb")).toString("base64");
	const shotDir = path.join(projectRoot, "build", "screenshots", "captures");
	fs.mkdirSync(shotDir, { recursive: true });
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
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "seeded");

		// ---- Settings: Controller mapping screen ----------------------------
		await press(page, ["v"]);
		await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings");
		await press(page, Array(15).fill("ArrowDown"), 60); // language(0)+15 -> controller_mapping(15)
		await sleep(200);
		checks.equal((await snapshot(page)).ui.focus_id, "controller_mapping", "controller mapping row reachable");
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.screen === "controller_settings", 8000, "controller settings opened");
		checks.equal((await snapshot(page)).screen, "controller_settings", "CONTROLLER MAPPING opens the remap screen");
		await sleep(500);
		await page.screenshot({ path: path.join(shotDir, "en_controller_mapping.png") });
		await press(page, ["Escape"]);
		let snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "controller_mapping", 8000, "controller settings back");
		checks.equal(snap.ui.focus_id, "controller_mapping", "leaving controller mapping restores the Settings focus row");

		// ---- Settings: default Shaders editor -------------------------------
		await press(page, ["ArrowDown"]); // shaders row (12)
		await sleep(200);
		checks.equal((await snapshot(page)).ui.focus_id, "shaders", "shaders row reachable in Settings");
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.shader_open === true, 8000, "default shader editor open");
		checks.ok(snap.ui.shader_open === true, "SHADERS opens the default shader editor from Settings");
		await sleep(500);
		await page.screenshot({ path: path.join(shotDir, "en_settings_shaders.png") });
		await press(page, ["Escape"]);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.shader_open === false && s.ui.focus_id === "shaders", 8000, "shader editor closed");
		checks.equal(snap.ui.focus_id, "shaders", "closing the shader editor returns focus to the SHADERS row");
		await press(page, ["Escape"]);
		await waitForSnapshot(page, (s) => s.screen === "home", 6000, "home");

		// ---- In-game ShaderPanel live preview --------------------------------
		await sleep(300);
		await press(page, ["e"]);
		await sleep(300);
		await press(page, ["Enter"]);
		await sleep(180);
		await press(page, ["Enter"]);
		await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player ready");
		await waitForSnapshot(page, (s) => s.frames_presented >= 20 && s.audio_frames_pulled > 0, 15000, "frames+audio");
		// Pause to freeze the frame, then open Shaders (pause focus starts on Resume).
		await pauseCombo(page);
		await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 6000, "paused");
		await sleep(320);
		await press(page, ["ArrowDown", "ArrowDown", "ArrowDown"], 120); // -> shaders row (3)
		await press(page, ["Enter"]);
		snap = await waitForSnapshot(page, (s) => s.panel === "shaders", 8000, "in-game shader panel");
		checks.equal(snap.panel, "shaders", "pause menu opens the in-game ShaderPanel");
		await sleep(500);
		const shotA = await page.screenshot({ path: path.join(shotDir, "en_shader_none.png") });
		// Focus is the scaler row; Right cycles none -> nearest -> bilinear -> sharp -> scale2x...
		await page.keyboard.press("ArrowRight"); // nearest (still non-filtered)
		await sleep(200);
		await page.keyboard.press("ArrowRight"); // bilinear (sprite filtered shader)
		await sleep(600);
		const shotB = await page.screenshot({ path: path.join(shotDir, "en_shader_bilinear.png") });
		checks.ok(hash(shotA) !== hash(shotB), "switching No shaders -> Bilinear visibly changes the paused game frame (WebGL shader active)");
		// Keep cycling to a stronger scaler to make sure more shaders compile.
		await page.keyboard.press("ArrowRight"); // sharp bilinear
		await sleep(300);
		await page.keyboard.press("ArrowRight"); // scale2x
		await sleep(600);
		const shotC = await page.screenshot({ path: path.join(shotDir, "en_shader_scale2x.png") });
		checks.ok(hash(shotC) !== hash(shotA), "Scale2x shader renders a different frame");
		// Back to No shaders: then the frame must equal the original paused frame again.
		for (let i = 0; i < 4; i++) { await page.keyboard.press("ArrowLeft"); await sleep(200); }
		await sleep(700);
		const shotD = await page.screenshot();
		checks.ok(hash(shotD) === hash(shotA), "returning to No shaders restores the exact original frame (bypass works)");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "back to pause");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false, 6000, "resumed");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page/shader errors (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 10)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 600)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
