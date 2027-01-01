#!/usr/bin/env node
// Follow-up 39 E2E (desktop): per-game cheats manager from the pause menu.
// Adds a cheat with the virtual keyboard, toggles it (worker live apply count),
// imports real .cht files through the hidden file input, rejects garbage,
// removes entries, persists across a page reload and relaunch.
// Usage: node tests/e2e/cheats_flow.mjs
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, clickUiRect, uiPoint
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8102);

function requireFixture(rel) {
	const p = path.join(projectRoot, rel);
	if (!fs.existsSync(p)) {
		console.error("missing " + p + " (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(2);
	}
	return p;
}

function byId(list, id) {
	return (list || []).find((b) => b.id === id);
}

async function goSystemsAndLaunch(page) {
	let snap = await snapshot(page);
	for (let i = 0; i < 4 && !(snap.ui && snap.ui.tab === 0); i++) {
		await page.keyboard.press("e");
		await sleep(300);
		snap = await snapshot(page);
	}
	if (snap.ui && !snap.ui.focus_games) {
		await page.keyboard.press("Enter");
		await sleep(300);
	}
	await page.keyboard.press("Enter");
	await page.waitForFunction(() => {
		const s = window.__mimiTest && window.__mimiTest.snapshot ? window.__mimiTest.snapshot() : null;
		return s && (s.screen === "player" || (s.ui && s.ui.resume_sheet_open === true));
	}, null, { timeout: 15000 });
	const pre = await snapshot(page);
	if (pre.ui && pre.ui.resume_sheet_open === true) {
		await sleep(260);
		await page.keyboard.press("Enter");
	}
	return await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && Number(s.frames_presented) >= 5, 40000, "player ready");
}

async function pauseGame(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	return await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true && s.ui && s.ui.pause_buttons && s.ui.pause_buttons.length === 9, 8000, "pause menu");
}

async function openCheatsFromPause(page) {
	// focus starts on Resume (index 0); cheats is index 5.
	for (let i = 0; i < 5; i++) {
		await page.keyboard.press("ArrowDown");
		await sleep(70);
	}
	await page.keyboard.press("Enter");
	return await waitForSnapshot(page, (s) => s.panel === "cheats" && s.ui && s.ui.cheats_panel_open === true, 8000, "cheats panel");
}

async function main() {
	const checks = new Checks("cheats_flow");
	const gbPath = requireFixture("build/test_roms/synthetic_gb_rtc.gb");
	const gbB64 = fs.readFileSync(gbPath).toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let serverRef = server;
	try {
		const context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(server.url + "/?mimi_test=1");
		await waitForApp(page);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Cheat Test.gb"); }, gbB64);
		await waitForSnapshot(page, (s) => s.screen === "home" && s.library_ready === true && Number(s.library_count) >= 1 && s.ui, 15000, "home ready");
		await sleep(300);

		let snap = await goSystemsAndLaunch(page);
		checks.equal(snap.locale, "es_MX", "default locale is Mexican Spanish");
		checks.ok(snap.cheats_supported === true, "worker reports cheat capability for the loaded core");

		await pauseGame(page);
		snap = await snapshot(page);
		checks.ok(byId(snap.ui.pause_buttons, "cheats"), "pause menu exposes the cheats action");

		snap = await openCheatsFromPause(page);
		checks.equal(snap.ui.cheat_title_text, "Trucos", "cheats panel title is localized (es_MX)");
		checks.equal(snap.ui.cheat_import_text, "Importar .cht", "import button is localized (es_MX)");
		checks.equal(snap.ui.cheat_add_text, "Añadir truco", "add button is localized (es_MX)");
		checks.ok(Array.isArray(snap.ui.cheat_entries) && snap.ui.cheat_entries.length === 0, "empty cheat profile for a fresh game");
		const actions = snap.ui.cheat_action_buttons || [];
		checks.ok(["import", "add", "close"].every((id) => byId(actions, id) && byId(actions, id).h >= 44), "import/add/close buttons are >= 44 px high touch targets");

		// ---- Add a cheat via keyboard + virtual keyboard -------------------
		await page.keyboard.press("Enter"); // Add cheat (focused when empty)
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_add_open === true, 6000, "add dialog");
		const addBtns = snap.ui.cheat_add_buttons || [];
		checks.ok(["name", "code", "save", "cancel"].every((id) => byId(addBtns, id) && byId(addBtns, id).h >= 44), "add dialog fields and buttons are >= 44 px high");
		await page.keyboard.press("Enter"); // Name field opens the keyboard
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_keyboard_open === true, 5000, "keyboard for name");
		await sleep(150);
		await page.keyboard.type("Vidas");
		await sleep(150);
		await page.keyboard.press("Enter"); // accept
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_keyboard_open === false && s.ui.cheat_name === "Vidas", 5000, "name accepted");
		checks.equal(snap.ui.cheat_name, "Vidas", "virtual keyboard accepted the cheat name");
		await page.keyboard.press("ArrowDown"); // Name -> Code
		await sleep(120);
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_keyboard_open === true, 5000, "keyboard for code");
		await sleep(150);
		await page.keyboard.type("00A-001-0FF");
		await sleep(150);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_keyboard_open === false && s.ui.cheat_code === "00A-001-0FF", 5000, "code accepted");
		checks.equal(snap.ui.cheat_code, "00A-001-0FF", "virtual keyboard accepted the cheat code");
		checks.ok(snap.ui.cheat_name_text.includes("Vidas") && snap.ui.cheat_code_text.includes("00A-001-0FF"), "dialog field buttons show the entered name and code");

		const saveBtn = byId((await snapshot(page)).ui.cheat_add_buttons, "save");
		checks.ok(saveBtn && saveBtn.w > 0, "save button is visible");
		await clickUiRect(page, saveBtn);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_add_open === false && s.ui.cheat_entries && s.ui.cheat_entries.length === 1 && s.ui.cheat_entries[0].enabled === true, 8000, "cheat saved");
		checks.equal(snap.ui.cheat_entries[0].name, "Vidas", "saved cheat keeps the name");
		checks.equal(snap.ui.cheat_entries[0].code, "00A-001-0FF", "saved cheat keeps the code");
		checks.equal(snap.ui.cheat_toggle_labels[0], "Vidas: Sí", "row label shows On in es_MX");
		snap = await waitForSnapshot(page, (s) => Number(s.cheats_applied) === 1, 6000, "worker applied 1 code");
		checks.ok(Number(snap.cheats_applied) === 1 && snap.cheats_supported === true, "worker applied the enabled cheat live (cheats_applied=1)");

		// ---- Toggle off / on live ------------------------------------------
		await clickUiRect(page, (await snapshot(page)).ui.cheat_toggle_buttons[0]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries[0] && s.ui.cheat_entries[0].enabled === false && Number(s.cheats_applied) === 0, 8000, "cheat toggled off");
		checks.equal(snap.ui.cheat_toggle_labels[0], "Vidas: No", "row label shows Off after toggling");
		await clickUiRect(page, snap.ui.cheat_toggle_buttons[0]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries[0] && s.ui.cheat_entries[0].enabled === true && Number(s.cheats_applied) === 1, 8000, "cheat toggled on");
		checks.equal(snap.ui.cheat_toggle_labels[0], "Vidas: Sí", "row label shows On after toggling back");

		// ---- Import a real .cht file (one duplicate code is skipped) -------
		const chtText = "[Cheats]\ncheats = 3\ncheat0_desc = \"Infinite energy\"\ncheat0_code = \"01A-002-0FF\"\ncheat0_enable = true\ncheat1_desc = \"Debug\"\ncheat1_code = \"02A-003-0FF\"\ncheat1_enable = false\ncheat2_desc = \"Duplicate\"\ncheat2_code = \"00A-001-0FF\"\ncheat2_enable = true\n";
		let chooserPromise = page.waitForEvent("filechooser", { timeout: 8000 });
		await clickUiRect(page, byId((await snapshot(page)).ui.cheat_action_buttons, "import"));
		let chooser = await chooserPromise;
		await chooser.setFiles({ name: "extra.cht", mimeType: "text/plain", buffer: Buffer.from(chtText, "utf8") });
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries.length === 3 && s.ui.cheat_status === "cheat.imported", 10000, "cht imported");
		checks.equal(snap.ui.cheat_entries[1].name, "Infinite energy", "imported cheat 1 name");
		checks.equal(snap.ui.cheat_entries[1].code, "01A-002-0FF", "imported cheat 1 code");
		checks.equal(snap.ui.cheat_entries[2].name, "Debug", "imported cheat 2 name");
		checks.equal(snap.ui.cheat_entries[2].enabled, false, "imported enable=false stays disabled");
		checks.ok(snap.ui.cheat_entries.every((e) => e.code !== "00A-001-0FF" || e.name === "Vidas"), "duplicate code from .cht was skipped");
		checks.equal(snap.ui.cheat_toggle_labels[1], "Infinite energy: Sí", "imported active row label localized");
		checks.equal(snap.ui.cheat_toggle_labels[2], "Debug: No", "imported inactive row label localized");
		snap = await waitForSnapshot(page, (s) => Number(s.cheats_applied) === 2, 6000, "worker applied 2 codes after import");
		checks.ok(Number(snap.cheats_applied) === 2, "enabled count sent to worker after import (2)");

		// ---- Invalid .cht file rejected, entries untouched ------------------
		chooserPromise = page.waitForEvent("filechooser", { timeout: 8000 });
		await clickUiRect(page, byId((await snapshot(page)).ui.cheat_action_buttons, "import"));
		chooser = await chooserPromise;
		await chooser.setFiles({ name: "garbage.cht", mimeType: "text/plain", buffer: Buffer.from("not a cheat file at all\njust text\n", "utf8") });
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_status === "cheat.no_codes", 10000, "invalid cht rejected");
		checks.ok(snap.ui.cheat_status === "cheat.no_codes" && snap.ui.cheat_entries.length === 3, "invalid .cht shows the localized error and keeps entries");

		// ---- Remove entries -------------------------------------------------
		await clickUiRect(page, (await snapshot(page)).ui.cheat_remove_buttons[2]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries.length === 2 && s.ui.cheat_status === "cheat.removed", 8000, "third cheat removed");
		checks.equal(snap.ui.cheat_entries.length, 2, "removing an entry updates the profile");
		await clickUiRect(page, (await snapshot(page)).ui.cheat_remove_buttons[1]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries.length === 1 && Number(s.cheats_applied) === 1, 8000, "second cheat removed");
		checks.equal(snap.ui.cheat_toggle_labels[0], "Vidas: Sí", "remaining cheat still enabled after removals");

		// Escape closes the panel back to the pause menu; Escape resumes.
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 6000, "back to pause");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "" && s.paused === false, 6000, "resumed");

		// ---- Persistence across reload + relaunch ---------------------------
		await page.reload();
		await waitForApp(page);
		await waitForSnapshot(page, (s) => s.screen === "home" && s.library_ready === true && Number(s.library_count) >= 1, 15000, "home after reload");
		await sleep(300);
		snap = await goSystemsAndLaunch(page);
		snap = await waitForSnapshot(page, (s) => s.cheats_supported === true && Number(s.cheats_applied) === 1, 8000, "cheats re-applied on relaunch");
		checks.ok(Number(snap.cheats_applied) === 1, "enabled cheat persisted and was re-applied on relaunch");
		await pauseGame(page);
		snap = await openCheatsFromPause(page);
		checks.equal(snap.ui.cheat_entries.length, 1, "persisted cheat profile loaded from Config after reload");
		checks.equal(snap.ui.cheat_entries[0].name, "Vidas", "persisted cheat name kept");
		checks.equal(snap.ui.cheat_entries[0].enabled, true, "persisted enabled flag kept");

		const realErrors = logs.errors.filter((l) => !/favicon\.ico/.test(l));
		checks.equal(realErrors.length, 0, "no console/page errors (got " + realErrors.length + ")");
		if (realErrors.length) console.log("    " + realErrors.slice(0, 5).join("\n    "));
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
