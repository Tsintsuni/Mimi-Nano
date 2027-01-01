#!/usr/bin/env node
// Save backup E2E (desktop Chromium): export SRAM + save-state ZIP from
// Settings (real download), verify archive contents, modify/delete local
// data, import with preview/cancel/confirm, verify the restored SRAM and
// state slot after relaunch, then import the same ZIP on a fresh profile
// (new save/state counts) and reject an invalid file.
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, clickUiRect, acceptQuickResumeIfShown
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8096);

function crc32(buf) {
	let c = 0xFFFFFFFF;
	for (let i = 0; i < buf.length; i++) {
		c ^= buf[i];
		for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
	}
	return (c ^ 0xFFFFFFFF) >>> 0;
}

function readZip(filePath) {
	const buf = fs.readFileSync(filePath);
	let eocd = -1;
	for (let pos = buf.length - 22; pos >= Math.max(0, buf.length - 22 - 65535); pos--) {
		if (buf.readUInt32LE(pos) === 0x06054b50) { eocd = pos; break; }
	}
	if (eocd < 0) throw new Error("ZIP EOCD not found");
	const total = buf.readUInt16LE(eocd + 10);
	const cdOffset = buf.readUInt32LE(eocd + 16);
	const entries = new Map();
	let p = cdOffset;
	for (let i = 0; i < total; i++) {
		if (buf.readUInt32LE(p) !== 0x02014b50) throw new Error("bad central directory entry");
		const method = buf.readUInt16LE(p + 10);
		const crc = buf.readUInt32LE(p + 16);
		const compSize = buf.readUInt32LE(p + 20);
		const uncompSize = buf.readUInt32LE(p + 24);
		const nameLen = buf.readUInt16LE(p + 28);
		const extraLen = buf.readUInt16LE(p + 30);
		const commentLen = buf.readUInt16LE(p + 32);
		const localOffset = buf.readUInt32LE(p + 42);
		const name = buf.toString("utf8", p + 46, p + 46 + nameLen);
		const localNameLen = buf.readUInt16LE(localOffset + 26);
		const localExtraLen = buf.readUInt16LE(localOffset + 28);
		const dataStart = localOffset + 30 + localNameLen + localExtraLen;
		const comp = buf.subarray(dataStart, dataStart + compSize);
		let data;
		if (method === 0) data = Buffer.from(comp);
		else if (method === 8) data = zlib.inflateRawSync(comp);
		else throw new Error("unsupported method " + method + " for " + name);
		if (crc32(data) !== crc) throw new Error("CRC mismatch for " + name);
		if (data.length !== uncompSize) throw new Error("size mismatch for " + name);
		entries.set(name, data);
		p += 46 + nameLen + extraLen + commentLen;
	}
	return entries;
}

async function pauseGame(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	return await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause menu");
}

async function clickPauseAction(page, id) {
	const snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.ui && s.ui.pause_buttons, 8000, "pause buttons");
	const rect = (snap.ui.pause_buttons || []).find((b) => b.id === id);
	if (!rect) throw new Error("pause button missing: " + id + " in " + JSON.stringify(snap.ui.pause_buttons));
	await clickUiRect(page, rect);
}

async function exitGame(page) {
	const now = await snapshot(page);
	if (!(now && now.panel === "pause" && now.paused === true)) await pauseGame(page);
	await clickPauseAction(page, "exit");
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after exit");
}

async function launchFirstGame(page) {
	let snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && Array.isArray(s.ui.tab_rects), 8000, "home");
	if (snap.ui.tab !== 0) {
		await clickUiRect(page, snap.ui.tab_rects[0]);
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.tab === 0 && s.ui.game_rects && s.ui.game_rects.length > 0, 8000, "SYSTEMS tab");
	}
	await sleep(250);
	snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.game_rects && s.ui.game_rects.length > 0, 8000, "home game card");
	await clickUiRect(page, snap.ui.game_rects[0]);
	await acceptQuickResumeIfShown(page);
	snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player startup");
	await waitForSnapshot(page, (s) => s.frames_presented >= 15, 15000, "game frames");
	return snap;
}

async function openSettings(page) {
	await page.keyboard.press("v");
	return await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings opened");
}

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
	const last = await snapshot(page);
	throw new Error("could not focus Settings row " + id + ": focus=" + JSON.stringify(last.ui.focus_id) + " rows=" + JSON.stringify((last.ui.row_rects || []).map((r) => r.id)));
}

async function readCoreSram(page, token) {
	await page.evaluate((t) => window.__mimiTest.readSramBase64(t), token);
	for (let i = 0; i < 50; i++) {
		const raw = await page.evaluate((t) => window.__mimiTest.takeSramRead(t), token);
		const parsed = JSON.parse(raw);
		if (parsed.ready) return parsed.dataB64;
		await sleep(80);
	}
	return null;
}

async function saveAndExit(page) {
	await pauseGame(page);
	await clickPauseAction(page, "gallery");
	await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, "gallery");
	await page.keyboard.press("Enter");
	await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true && Number(s.pending_ops) === 0, 10000, "state saved");
	await sleep(400);
	await page.keyboard.press("Escape");
	await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause after gallery");
}

async function main() {
	const checks = new Checks("save_backup");
	const romPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb_sram.gb");
	if (!fs.existsSync(romPath)) {
		console.error("missing " + romPath + " (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(1);
	}
	const romBytes = fs.readFileSync(romPath);
	const romB64 = romBytes.toString("base64");
	const romId = crypto.createHash("sha256").update(romBytes).digest("hex");
	const pattern = Buffer.alloc(8192);
	for (let i = 0; i < pattern.length; i++) pattern[i] = (i * 7 + 3) & 0xFF;
	const altPattern = Buffer.alloc(8192);
	for (let i = 0; i < altPattern.length; i++) altPattern[i] = (i * 11 + 91) & 0xFF;
	const outDir = path.join(projectRoot, "build", "test_runs");
	fs.mkdirSync(outDir, { recursive: true });
	const backupPath = path.join(outDir, "MimiNano-Saves-test.zip");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let context1 = null;
	let context2 = null;
	try {
		// ---- profile 1: create data, export, modify, restore --------------
		context1 = await newContext(browser, { width: 1280, height: 720, acceptDownloads: true });
		const page = await context1.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(640, 400);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "backup_sram.gb"); }, romB64);
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "seeded SRAM ROM");
		await launchFirstGame(page);

		// Persist SRAM and a save state in slot 0.
		await page.evaluate((b64) => window.__mimiTest.writeSramBase64(b64), pattern.toString("base64"));
		await waitForSnapshot(page, (s) => Number(s.sram_size_on_disk) === 8192, 12000, "SRAM written to user://saves");
		await saveAndExit(page);
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "" && s.paused === false, 8000, "resumed");
		await exitGame(page);

		// Export from Settings through the real download path.
		let snap = await openSettings(page);
		await focusSettingsRow(page, "export_saves");
		const downloadPromise = page.waitForEvent("download", { timeout: 15000 });
		await page.keyboard.press("Enter");
		const download = await downloadPromise;
		await download.saveAs(backupPath);
		const suggested = download.suggestedFilename();
		checks.ok(/^MimiNano-Saves-\d{8}-\d{4}\.zip$/.test(suggested), "export downloads a dated MimiNano-Saves ZIP (" + suggested + ")");
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.status_key === "settings.export_done", 8000, "export status");
		checks.ok(snap.ui.backup_last_export && snap.ui.backup_last_export.ok === true, "export reports success in debug state");
		checks.equal(snap.ui.backup_last_export.mode, "download", "desktop export uses the direct ZIP download path");
		checks.ok(String(snap.ui.help_text || "").length > 0 && String(snap.ui.help_text).includes("1"), "export help status shows the exported game count (" + snap.ui.help_text + ")");
		checks.ok(fs.existsSync(backupPath) && fs.statSync(backupPath).size > 0, "downloaded backup file exists (" + fs.statSync(backupPath).size + " bytes)");

		const zip = readZip(backupPath);
		const manifest = JSON.parse(zip.get("mimi-backup.json").toString("utf8"));
		checks.equal(manifest.format, "mimi-nano-saves", "backup manifest format");
		checks.equal(manifest.version, 1, "backup manifest version");
		checks.equal(manifest.games.length, 1, "backup manifest lists one game with data");
		checks.equal(manifest.games[0].rom_id, romId, "backup manifest identifies the game by ROM SHA-256");
		checks.equal(manifest.games[0].save_size, 8192, "backup manifest save size");
		checks.equal(manifest.games[0].slots.length, 1, "backup manifest lists slot 0");
		checks.equal(manifest.games[0].slots[0].slot, 0, "backup slot index");
		checks.ok(manifest.games[0].slots[0].state_size > 0 && manifest.games[0].slots[0].has_thumb === true, "backup slot records state size and thumbnail");
		checks.ok(zip.has("saves/" + romId + ".srm"), "backup contains saves/<id>.srm");
		checks.ok(zip.has("states/" + romId + "/slot0.state"), "backup contains states/<id>/slot0.state");
		checks.ok(zip.has("states/" + romId + "/slot0.png"), "backup contains states/<id>/slot0.png");
		checks.ok(zip.size === 4, "backup contains only manifest + save + state + thumbnail (" + zip.size + " entries)");
		checks.ok(zip.get("saves/" + romId + ".srm").equals(pattern), "backup battery save matches user://saves bytes");
		const thumbBytes = zip.get("states/" + romId + "/slot0.png");
		checks.ok(thumbBytes.length > 8 && thumbBytes[0] === 0x89 && thumbBytes[1] === 0x50 && thumbBytes[2] === 0x4e && thumbBytes[3] === 0x47, "backup thumbnail is a PNG");

		// Modify the local save and delete slot 0, then import over it.
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after export");
		await launchFirstGame(page);
		await page.evaluate((b64) => window.__mimiTest.writeSramBase64(b64), altPattern.toString("base64"));
		await sleep(900);
		await pauseGame(page);
		await clickPauseAction(page, "gallery");
		await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, "gallery for delete");
		await page.keyboard.press("v");
		await sleep(350);
		const confirmSnap = await snapshot(page);
		checks.ok(confirmSnap.ui && confirmSnap.ui.confirm_modal && String(confirmSnap.ui.confirm_modal.title || "").length > 0, "delete slot opens the confirmation modal (" + (confirmSnap.ui && confirmSnap.ui.confirm_modal ? confirmSnap.ui.confirm_modal.title : "") + ")");
		await page.keyboard.press("ArrowRight");
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === false, 8000, "slot 0 deleted");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause after deleting slot");
		await exitGame(page);

		await openSettings(page);
		await focusSettingsRow(page, "import_saves");
		let [chooser] = await Promise.all([
			page.waitForEvent("filechooser", { timeout: 8000 }),
			page.keyboard.press("Enter")
		]);
		await chooser.setFiles([backupPath]);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.confirm_open === true, 15000, "import preview modal");
		const plan1 = snap.ui.backup_plan || {};
		checks.equal(plan1.matched_games, 1, "preview matches the installed game");
		checks.equal(plan1.unmatched_games, 0, "preview reports no unmatched games");
		checks.equal(plan1.replaced_saves, 1, "preview reports a replaced battery save");
		checks.equal(plan1.new_saves || 0, 0, "preview reports no new battery save");
		checks.equal(plan1.new_states, 1, "preview reports a new state slot");
		checks.equal(plan1.replaced_states || 0, 0, "preview reports no replaced state slot");
		checks.ok(String(snap.ui.confirm_title || "").length > 0 && String(snap.ui.confirm_body || "").length > 0, "preview confirmation shows title and summary (" + snap.ui.confirm_body + ")");

		// Cancel writes nothing and discards the pending import.
		await page.keyboard.press("Escape");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.confirm_open === false && s.ui.status_key === "settings.import_cancelled", 8000, "import cancelled");
		checks.equal(snap.ui.focus_id, "import_saves", "cancelling import restores focus to the import row");

		// Import again and confirm.
		const chooserAgain = page.waitForEvent("filechooser", { timeout: 8000 });
		await page.keyboard.press("Enter");
		chooser = await chooserAgain;
		await chooser.setFiles([backupPath]);
		await waitForSnapshot(page, (s) => s.ui && s.ui.confirm_open === true, 15000, "import preview again");
		await page.keyboard.press("ArrowRight");
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.status_key === "settings.import_done", 15000, "import done");
		checks.equal(snap.ui.backup_last_import.ok, true, "import reports success");
		checks.equal(snap.ui.backup_last_import.games, 1, "import restored one game");
		checks.equal(snap.ui.backup_last_import.saves, 1, "import restored one battery save");
		checks.equal(snap.ui.backup_last_import.states, 1, "import restored one save state");

		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after import");
		await launchFirstGame(page);
		const restoredSram = await readCoreSram(page, 51);
		checks.ok(restoredSram === pattern.toString("base64"), "relaunched core receives the restored battery save");
		snap = await snapshot(page);
		checks.equal(snap.state_slots[0], true, "restored state slot 0 is present after relaunch");
		checks.equal(snap.sram_size_on_disk, 8192, "restored save on disk is 8192 bytes");
		await exitGame(page);
		const errs1 = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.equal(errs1.length, 0, "profile 1 has no console/page errors");
		await context1.close();
		context1 = null;

		// ---- profile 2: fresh install imports the same ZIP as new data ----
		context2 = await newContext(browser, { width: 1280, height: 720 });
		const page2 = await context2.newPage();
		const logs2 = {};
		attachLogs(page2, logs2);
		await page2.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page2, 90000);
		await page2.mouse.click(640, 400);
		await page2.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "another_name_for_same_rom.gb"); }, romB64);
		await waitForSnapshot(page2, (s) => s.library_count === 1, 15000, "fresh profile seeded same ROM");
		await openSettings(page2);
		await focusSettingsRow(page2, "import_saves");
		[chooser] = await Promise.all([
			page2.waitForEvent("filechooser", { timeout: 8000 }),
			page2.keyboard.press("Enter")
		]);
		await chooser.setFiles([backupPath]);
		snap = await waitForSnapshot(page2, (s) => s.screen === "settings" && s.ui && s.ui.confirm_open === true, 15000, "fresh import preview");
		const plan2 = snap.ui.backup_plan || {};
		checks.equal(plan2.matched_games, 1, "fresh profile matches the same ROM id despite a different filename");
		checks.equal(plan2.new_saves, 1, "fresh profile previews a new battery save");
		checks.equal(plan2.replaced_saves || 0, 0, "fresh profile replaces no battery save");
		checks.equal(plan2.new_states, 1, "fresh profile previews a new state slot");
		checks.equal(plan2.replaced_states || 0, 0, "fresh profile replaces no state slot");
		await page2.keyboard.press("ArrowRight");
		await page2.keyboard.press("Enter");
		await waitForSnapshot(page2, (s) => s.ui && s.ui.status_key === "settings.import_done", 15000, "fresh import done");
		await page2.keyboard.press("Escape");
		await waitForSnapshot(page2, (s) => s.screen === "home", 8000, "fresh home");
		await launchFirstGame(page2);
		checks.ok((await readCoreSram(page2, 61)) === pattern.toString("base64"), "fresh profile core receives the imported battery save");
		snap = await snapshot(page2);
		checks.equal(snap.state_slots[0], true, "fresh profile has the imported state slot after launch");
		await exitGame(page2);

		// Invalid file is rejected without a preview.
		const badPath = path.join(outDir, "not_a_backup.zip");
		fs.writeFileSync(badPath, "this is not a backup archive");
		await openSettings(page2);
		await focusSettingsRow(page2, "import_saves");
		[chooser] = await Promise.all([
			page2.waitForEvent("filechooser", { timeout: 8000 }),
			page2.keyboard.press("Enter")
		]);
		await chooser.setFiles([badPath]);
		snap = await waitForSnapshot(page2, (s) => s.ui && s.ui.status_key === "settings.import_invalid", 15000, "invalid backup status");
		checks.equal(snap.ui.confirm_open, false, "invalid backup never opens the import preview");
		checks.equal(snap.ui.backup_import_pending, false, "invalid backup clears pending import state");
		const errs2 = logs2.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.equal(errs2.length, 0, "profile 2 has no console/page errors");
		await context2.close();
		context2 = null;
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		try { if (context1) await context1.close(); } catch (err) { /* ignore */ }
		try { if (context2) await context2.close(); } catch (err) { /* ignore */ }
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
