#!/usr/bin/env node
// Phase 4 full-loop E2E: empty home -> import (real hidden <input type=file>)
// plain GB + ZIP duplicate + corrupt/unsupported handling -> launch from Home
// -> frames/audio -> save state -> load state -> rewind restore -> reload
// persistence (state, recent, favorite) -> SRAM flow -> delete via Settings ->
// remove all traces.
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, clickUiRect, acceptQuickResumeIfShown
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8073);

// --- minimal STORE zip writer (method 0, no extras, CRC32) ------------------
const CRC_TABLE = (() => {
	const table = new Uint32Array(256);
	for (let n = 0; n < 256; n++) {
		let c = n;
		for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
		table[n] = c >>> 0;
	}
	return table;
})();
function crc32(buf) {
	let c = 0xFFFFFFFF;
	for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xFF] ^ (c >>> 8);
	return (c ^ 0xFFFFFFFF) >>> 0;
}
function makeZip(entries) {
	const localParts = [];
	const centralParts = [];
	let offset = 0;
	for (const entry of entries) {
		const name = Buffer.from(entry.name, "utf8");
		const data = entry.data;
		const crc = crc32(data);
		const local = Buffer.alloc(30);
		local.writeUInt32LE(0x04034b50, 0);
		local.writeUInt16LE(20, 4);
		local.writeUInt16LE(0, 6);
		local.writeUInt16LE(0, 8); // stored
		local.writeUInt32LE(crc, 14);
		local.writeUInt32LE(data.length, 18);
		local.writeUInt32LE(data.length, 22);
		local.writeUInt16LE(name.length, 26);
		local.writeUInt16LE(0, 28);
		localParts.push(local, name, data);
		const central = Buffer.alloc(46);
		central.writeUInt32LE(0x02014b50, 0);
		central.writeUInt16LE(20, 4);
		central.writeUInt16LE(20, 6);
		central.writeUInt16LE(0, 8);
		central.writeUInt16LE(0, 10);
		central.writeUInt32LE(crc, 16);
		central.writeUInt32LE(data.length, 20);
		central.writeUInt32LE(data.length, 24);
		central.writeUInt16LE(name.length, 28);
		central.writeUInt32LE(offset, 42);
		centralParts.push(central, name);
		offset += local.length + name.length + data.length;
	}
	const centralBuf = Buffer.concat(centralParts);
	const eocd = Buffer.alloc(22);
	eocd.writeUInt32LE(0x06054b50, 0);
	eocd.writeUInt16LE(entries.length, 8);
	eocd.writeUInt16LE(entries.length, 10);
	eocd.writeUInt32LE(centralBuf.length, 12);
	eocd.writeUInt32LE(offset, 16);
	return Buffer.concat([...localParts, centralBuf, eocd]);
}

async function pressAddGamesByTouch(page, files) {
	const st = await snapshot(page);
	const rect = st.ui && st.ui.add_button_rect;
	if (!rect || !(rect.w > 0)) throw new Error("ADD GAMES button rect missing: " + JSON.stringify(st.ui));
	const [chooser] = await Promise.all([
		page.waitForEvent("filechooser", { timeout: 8000 }),
		clickUiRect(page, rect)
	]);
	await chooser.setFiles(files);
}

async function openEmptyAddGames(page, files) {
	const [chooser] = await Promise.all([
		page.waitForEvent("filechooser", { timeout: 8000 }),
		pressAddGamesByTouchWithoutFiles(page)
	]);
	await chooser.setFiles(files);
}

async function pressAddGamesByTouchWithoutFiles(page) {
	const st = await snapshot(page);
	const rect = st.ui && st.ui.add_button_rect;
	if (!rect || !(rect.w > 0)) throw new Error("empty ADD GAMES button rect missing: " + JSON.stringify(st.ui));
	await clickUiRect(page, rect);
}

async function launchFirstGame(page) {
	await page.keyboard.press("e");
	await sleep(350);
	await page.keyboard.press("Enter");
	await sleep(200);
	await page.keyboard.press("Enter");
	await acceptQuickResumeIfShown(page);
	await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player startup");
}

async function pauseGame(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause menu");
}

async function resumeGame(page) {
	await page.keyboard.press("Escape");
	await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, "resumed");
}

async function exitGame(page) {
	await pauseGame(page);
	for (let i = 0; i < 8; i++) await page.keyboard.press("ArrowDown");
	await sleep(250);
	await page.keyboard.press("Enter");
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "back home from pause");
}

async function main() {
	const checks = new Checks("library_flow");
	const romDir = path.join(projectRoot, "build", "test_roms");
	const gbPath = path.join(romDir, "synthetic_gb.gb");
	const sramPath = path.join(romDir, "synthetic_gb_sram.gb");
	if (!fs.existsSync(gbPath) || !fs.existsSync(sramPath)) {
		console.error("missing synthetic GB fixture (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(1);
	}
	const gbData = fs.readFileSync(gbPath);
	const zipPath = path.join(romDir, "library_flow.zip");
	fs.writeFileSync(zipPath, makeZip([{ name: "nested/Synthetic.gb", data: gbData }, { name: "readme.txt", data: Buffer.from("ignore") }]));
	const corruptZip = path.join(romDir, "corrupt.zip");
	fs.writeFileSync(corruptZip, Buffer.from("this is not really a zip archive"));
	const txtPath = path.join(romDir, "notes.txt");
	fs.writeFileSync(txtPath, "not a rom");
	const idHex = (await import("node:crypto")).createHash("sha256").update(gbData).digest("hex");

	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		const context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(640, 360);
		let snap = await snapshot(page);
		checks.equal(snap.library_count, 0, "fresh profile starts with an empty library");
		checks.equal(snap.screen, "home", "home screen is showing");
		checks.ok(snap.locale === "es_MX", "default locale is es_MX (" + snap.locale + ")");

		// 1. Empty-state ADD GAMES button opens the real file picker.
		await openEmptyAddGames(page, [gbPath]);
		snap = await waitForSnapshot(page, (s) => s.library_count === 1 && s.ui && s.ui.library_empty === false, 20000, "first game imported");
		checks.equal(snap.library_count, 1, "tapping the empty-state ADD GAMES button imports a plain GB ROM");
		let status = JSON.parse(await page.evaluate(() => window.MimiBridge.getImportStatus()));
		checks.equal(status.added, 1, "import status reports 1 added");
		checks.ok(/^[0-9a-f]{64}$/.test(status.lastAddedId), "imported ROM gets a sha256 id");
		checks.equal(status.lastAddedId, idHex, "sha256 id matches file content");

		// 2. Footer ADD GAMES: duplicate plain + duplicate zip + corrupt zip + unsupported.
		await pressAddGamesByTouch(page, [gbPath, zipPath, corruptZip, txtPath]);
		await waitForSnapshot(page, (s) => {
			try {
				const st = JSON.parse(document ? "{}" : "{}");
				return true;
			} catch (err) { return true; }
		}, 2000, "noop").catch(() => {});
		let importDone = false;
		for (let i = 0; i < 80 && !importDone; i++) {
			await sleep(150);
			status = JSON.parse(await page.evaluate(() => window.MimiBridge.getImportStatus()));
			importDone = status.busy === false && status.total >= 4;
		}
		checks.equal(status.total, 4, "second import processed all 4 files");
		checks.equal(status.added, 0, "no new game added from duplicates/invalid files");
		checks.equal(status.skippedDuplicates, 2, "plain ROM and zip entry deduped by sha256");
		checks.equal(status.skippedUnsupported, 2, "corrupt zip and unsupported text rejected");
		const codes = (status.errors || []).map((e) => e.code).sort().join(",");
		checks.ok(codes.includes("corrupt_zip"), "corrupt zip reported as corrupt_zip (" + codes + ")");
		checks.ok(codes.includes("unsupported_format"), "txt file reported as unsupported_format (" + codes + ")");
		await sleep(500);
		snap = await snapshot(page);
		checks.equal(snap.library_count, 1, "library still has exactly one game");

		// 3. Launch the synthetic GB from Home.
		await launchFirstGame(page);
		snap = await waitForSnapshot(page, (s) => s.frames_presented >= 30 && s.audio_frames_pulled > 0, 20000, "frames+audio");
		checks.ok(snap.frames_presented >= 30, "frames presented after launch (" + snap.frames_presented + ")");
		checks.ok(snap.audio_frames_pulled > 0, "audio frames pulled (" + snap.audio_frames_pulled + ")");
		checks.equal(snap.video_w, 160, "GB frame width 160");
		checks.equal(snap.active_rom_id, idHex, "active game identity is the sha256 id");

		// 4. Save state slot 0.
		await pauseGame(page);
		await page.keyboard.press("ArrowDown"); // gallery row
		await sleep(200);
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, "gallery open");
		await page.keyboard.press("Enter"); // save into empty slot 0
		snap = await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true, 8000, "slot 0 file written");
		checks.ok(snap.state_slots[0] === true, "slot 0 state placeholder exists after save");
		await sleep(900);
		snap = await snapshot(page);
		checks.equal(snap.pending_ops, 0, "save state operation finished (pending_ops 0)");
		checks.ok(!snap.last_error, "save state had no error (" + snap.last_error + ")");
		// Load slot 0 back (confirm modal: ArrowRight -> confirm, Enter).
		await page.keyboard.press("Enter"); // slot has state -> confirm modal
		await sleep(350);
		await page.keyboard.press("ArrowRight");
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.panel === "gallery" && s.pending_ops === 0, 8000, "state loaded");
		checks.equal(snap.panel, "gallery", "confirm loads the slot and returns to gallery");
		await sleep(400);
		snap = await snapshot(page);
		checks.ok(!snap.last_error, "load state had no error (" + snap.last_error + ")");
		await page.keyboard.press("Escape"); // gallery -> pause
		await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "gallery closed to pause");
		await page.keyboard.press("Escape"); // resume
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, "resumed after gallery");

		// 5. Rewind: play a bit, pause, open rewind, move to older frame, restore.
		await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 3, 15000, "rewind entries");
		await pauseGame(page);
		await page.keyboard.press("ArrowDown");
		await page.keyboard.press("ArrowDown");
		await sleep(200);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.panel === "rewind", 8000, "rewind panel open");
		checks.equal(snap.panel, "rewind", "rewind carousel opens from the pause menu");
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "desktop_rewind.png") });
		await page.keyboard.press("ArrowLeft");
		await sleep(250);
		await page.keyboard.press("ArrowLeft");
		await sleep(250);
		await page.keyboard.press("Enter"); // restore
		snap = await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 8000, "rewind restored + resumed");
		checks.ok(snap.paused === false && snap.panel === "", "restoring a rewind frame resumes gameplay");
		await sleep(500);
		snap = await snapshot(page);
		checks.ok(!snap.last_error, "rewind restore had no error (" + snap.last_error + ")");
		checks.ok(Number(snap.rewind_total_bytes) > 0, "rewind bytes tracked (" + snap.rewind_total_bytes + ")");

		// Recent history was recorded; favorite the game from home.
		await exitGame(page);
		snap = await snapshot(page);
		checks.equal(snap.screen, "home", "EXIT from the pause menu returns Home");
		checks.ok(snap.recent_count === 1 && snap.recent_paths[0] === "rom://" + idHex, "recent history recorded the launched game");
		// SYSTEMS tab: press e (Home resets to FAVORITES after exit), focus + favorite with C (mimi_x).
		await page.keyboard.press("e");
		await sleep(300);
		await page.keyboard.press("c");
		await sleep(400);
		snap = await snapshot(page);
		checks.ok(snap.favorite_count === 1 && snap.favorite_paths[0] === "rom://" + idHex, "C toggles favorite on the selected game");

		// 6. Reload: IDB library, metadata, recent/favorite, thumbnails/meta survive.
		await page.reload({ waitUntil: "load" });
		await waitForApp(page, 90000);
		snap = await waitForSnapshot(page, (s) => s.library_count === 1, 20000, "library restored after reload");
		checks.ok(snap.recent_count === 1 && snap.favorite_count === 1, "recent and favorite entries persisted across reload");
		await launchFirstGame(page);
		await waitForSnapshot(page, (s) => s.frames_presented >= 20 && s.audio_frames_pulled > 0, 20000, "relaunch frames+audio");
		snap = await snapshot(page);
		checks.ok(Array.isArray(snap.state_slots) && snap.state_slots[0] === true, "save-state slot 0 persisted across reload");
		await pauseGame(page);
		await page.keyboard.press("ArrowDown");
		await sleep(200);
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, "gallery after reload");
		await page.keyboard.press("Enter"); // load slot 0 -> confirm
		await sleep(350);
		await page.keyboard.press("ArrowRight");
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.panel === "gallery" && s.pending_ops === 0, 8000, "state loaded after reload");
		await sleep(400);
		snap = await snapshot(page);
		checks.ok(!snap.last_error, "loading the persisted slot succeeds (" + snap.last_error + ")");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "gallery closed");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false, 8000, "resumed");
		await exitGame(page);

		// 7. SRAM flow with the SRAM-enabled synthetic ROM: it sorts after
		//    "MIMI E2E" and is imported while Home is on SYSTEMS with the game rail
		//    focused, so Right + Enter launches it deterministically.
		const sramData = fs.readFileSync(sramPath);
		const sramId = (await import("node:crypto")).createHash("sha256").update(sramData).digest("hex");
		await waitForSnapshot(page, (s) => s.ui && s.ui.library_empty === false && s.ui.add_button_rect && s.ui.add_button_rect.w > 0 && s.ui.add_button_rect.w < 250, 8000, "home library synced");
		await pressAddGamesByTouch(page, [sramPath]);
		snap = await waitForSnapshot(page, (s) => s.library_count === 2 && s.ui && s.ui.library_empty === false && s.ui.system_count === 1, 20000, "sram game imported");
		await sleep(300);
		await page.keyboard.press("ArrowRight");
		await sleep(250);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "sram game running");
		checks.equal(snap.active_rom_id, sramId, "launched the SRAM-enabled synthetic ROM");
		await waitForSnapshot(page, (s) => s.frames_presented >= 15, 15000, "sram game frames");
		const pattern = Buffer.alloc(8192);
		for (let i = 0; i < pattern.length; i++) pattern[i] = (i * 7 + 3) & 0xFF;
		const patternB64 = pattern.toString("base64");
		await page.evaluate((b64) => window.__mimiTest.writeSramBase64(b64), patternB64);
		snap = await waitForSnapshot(page, (s) => Number(s.sram_size_on_disk) === 8192, 12000, "SRAM written to user://saves");
		checks.equal(Number(snap.sram_size_on_disk), 8192, "SRAM change is persisted to user://saves/<id>.srm");
		await page.evaluate(() => window.__mimiTest.readSramBase64(41));
		let sramRead = null;
		for (let i = 0; i < 40 && sramRead === null; i++) {
			await sleep(120);
			const raw = await page.evaluate(() => window.__mimiTest.takeSramRead(41));
			const parsed = JSON.parse(raw);
			if (parsed.ready) sramRead = parsed.dataB64;
		}
		checks.equal(sramRead, patternB64, "worker read_sram returns the written bytes");
		// Reload + relaunch via Home search (fresh Home starts on FAVORITES).
		await page.reload({ waitUntil: "load" });
		await waitForApp(page, 90000);
		await waitForSnapshot(page, (s) => s.library_count === 2, 20000, "library restored (2 games)");
		await page.mouse.click(40, 40); // safe corner: just a user gesture
		await page.keyboard.press("e"); // FAVORITES -> SYSTEMS
		await sleep(350);
		await page.keyboard.press("Enter"); // focus game rail (index 0 = MIMI E2E)
		await sleep(250);
		await page.keyboard.press("ArrowRight"); // select index 1 = MIMI SRAM
		await sleep(250);
		await page.keyboard.press("Enter"); // launch
		await acceptQuickResumeIfShown(page);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "sram game relaunched");
		checks.equal(snap.active_rom_id, sramId, "relaunched the SRAM game after reload");
		await sleep(700);
		await page.evaluate(() => window.__mimiTest.readSramBase64(42));
		let sramAfterReload = null;
		for (let i = 0; i < 40 && sramAfterReload === null; i++) {
			await sleep(120);
			const raw = await page.evaluate(() => window.__mimiTest.takeSramRead(42));
			const parsed = JSON.parse(raw);
			if (parsed.ready) sramAfterReload = parsed.dataB64;
		}
		checks.equal(sramAfterReload, patternB64, "SRAM is restored into the core after a reload");
		await exitGame(page);

		// 8. Delete the SRAM game from Settings -> Manage games (with confirmation).
		let cur = await snapshot(page);
		checks.equal(cur.screen, "home", "home after exiting the second game");
		await page.keyboard.press("v"); // mimi_y = Settings
		await waitForSnapshot(page, (s) => s.screen === "settings", 8000, "settings opened");
		for (let i = 0; i < 18; i++) {
			await page.keyboard.press("ArrowDown");
			await sleep(70);
		}
		snap = await snapshot(page);
		console.log("  INFO settings before manage: " + JSON.stringify(snap.ui));
		await page.keyboard.press("Enter");
		await sleep(600);
		snap = await snapshot(page);
		console.log("  INFO settings manage open: " + JSON.stringify(snap.ui));
		await page.screenshot({ path: path.join(projectRoot, "build", "screenshots", "desktop_manage_games.png") });
		await page.keyboard.press("Enter"); // delete first game -> confirm modal
		await sleep(450);
		snap = await snapshot(page);
		console.log("  INFO settings confirm: " + JSON.stringify(snap.ui));
		await page.keyboard.press("ArrowRight");
		await page.keyboard.press("Enter");
		await sleep(900);
		snap = await snapshot(page);
		console.log("  INFO settings after delete: " + JSON.stringify(snap.ui) + " library=" + snap.library_count);
		await page.keyboard.press("Escape"); // close manage overlay
		await sleep(350);
		await page.keyboard.press("Escape"); // back to home
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.library_count === 1, 12000, "one game deleted");
		checks.equal(snap.library_count, 1, "Manage games delete removes one imported game");
		const roms = JSON.parse(await page.evaluate(() => window.MimiBridge.listRoms()));
		checks.equal(roms.length, 1, "IndexedDB roms store has one record left");
		checks.equal(roms[0].id, sramId, "remaining IDB record is the SRAM game");
		checks.ok(!(snap.favorite_paths || []).includes("rom://" + idHex), "deleted game removed from favorites (" + JSON.stringify(snap.favorite_paths) + ")");
		checks.ok(!(snap.recent_paths || []).includes("rom://" + idHex), "deleted game removed from recent (" + JSON.stringify(snap.recent_paths) + ")");
		checks.ok((snap.recent_paths || []).includes("rom://" + sramId), "other recent entry kept");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		if (realErrors.length > 0) {
			for (const line of realErrors.slice(0, 15)) console.log("    ERR " + line.slice(0, 300));
		}
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
