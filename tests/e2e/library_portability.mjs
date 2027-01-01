#!/usr/bin/env node
// Library portability E2E (desktop): export installed ROMs + metadata as a ZIP
// from Settings, reject re-importing the same library, import it into a fresh
// profile with preview/cancel/confirm, launch an imported game, and reject a
// tampered archive (SHA-256 mismatch).
// Usage: node tests/e2e/library_portability.mjs
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8097);

function sha256(buf) {
	return crypto.createHash("sha256").update(buf).digest("hex");
}

const CRC_TABLE = (() => {
	const table = new Uint32Array(256);
	for (let n = 0; n < 256; n++) {
		let c = n;
		for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
		table[n] = c >>> 0;
	}
	return table;
})();

function crc32(u8) {
	let crc = 0xFFFFFFFF;
	for (let i = 0; i < u8.length; i++) crc = CRC_TABLE[(crc ^ u8[i]) & 0xFF] ^ (crc >>> 8);
	return (crc ^ 0xFFFFFFFF) >>> 0;
}

// Stored-only ZIP writer (enough for library archives).
function makeStoredZip(entries) {
	const locals = [];
	const centrals = [];
	let offset = 0;
	for (const entry of entries) {
		const name = Buffer.from(entry.name, "utf8");
		const data = Buffer.from(entry.data);
		const crc = crc32(data);
		const local = Buffer.alloc(30 + name.length);
		local.writeUInt32LE(0x04034b50, 0);
		local.writeUInt16LE(20, 4);
		local.writeUInt16LE(0x0800, 6);
		local.writeUInt16LE(0, 8);
		local.writeUInt16LE(0, 10);
		local.writeUInt16LE(0x21, 12);
		local.writeUInt32LE(crc, 14);
		local.writeUInt32LE(data.length, 18);
		local.writeUInt32LE(data.length, 22);
		local.writeUInt16LE(name.length, 26);
		local.writeUInt16LE(0, 28);
		name.copy(local, 30);
		const central = Buffer.alloc(46 + name.length);
		central.writeUInt32LE(0x02014b50, 0);
		central.writeUInt16LE(20, 4);
		central.writeUInt16LE(20, 6);
		central.writeUInt16LE(0x0800, 8);
		central.writeUInt16LE(0, 10);
		central.writeUInt16LE(0, 12);
		central.writeUInt16LE(0x21, 14);
		central.writeUInt32LE(crc, 16);
		central.writeUInt32LE(data.length, 20);
		central.writeUInt32LE(data.length, 24);
		central.writeUInt16LE(name.length, 28);
		central.writeUInt32LE(offset, 42);
		name.copy(central, 46);
		locals.push(local, data);
		centrals.push(central);
		offset += local.length + data.length;
	}
	const centralBuf = Buffer.concat(centrals);
	const end = Buffer.alloc(22);
	end.writeUInt32LE(0x06054b50, 0);
	end.writeUInt16LE(entries.length, 8);
	end.writeUInt16LE(entries.length, 10);
	end.writeUInt32LE(centralBuf.length, 12);
	end.writeUInt32LE(offset, 16);
	return Buffer.concat([...locals, centralBuf, end]);
}

// Stored/deflate ZIP reader using the central directory.
function readZip(buf) {
	const out = new Map();
	let eocd = -1;
	for (let i = buf.length - 22; i >= Math.max(0, buf.length - 70000); i--) {
		if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
	}
	if (eocd < 0) throw new Error("no EOCD");
	const count = buf.readUInt16LE(eocd + 10);
	let pos = buf.readUInt32LE(eocd + 16);
	for (let i = 0; i < count; i++) {
		if (buf.readUInt32LE(pos) !== 0x02014b50) throw new Error("bad central header");
		const method = buf.readUInt16LE(pos + 10);
		const compSize = buf.readUInt32LE(pos + 20);
		const nameLen = buf.readUInt16LE(pos + 28);
		const extraLen = buf.readUInt16LE(pos + 30);
		const commentLen = buf.readUInt16LE(pos + 32);
		const localOffset = buf.readUInt32LE(pos + 42);
		const name = buf.subarray(pos + 46, pos + 46 + nameLen).toString("utf8");
		const localNameLen = buf.readUInt16LE(localOffset + 26);
		const localExtra = buf.readUInt16LE(localOffset + 28);
		const dataStart = localOffset + 30 + localNameLen + localExtra;
		const raw = buf.subarray(dataStart, dataStart + compSize);
		if (method !== 0) throw new Error("unsupported method " + method + " for " + name);
		out.set(name, Buffer.from(raw));
		pos += 46 + nameLen + extraLen + commentLen;
	}
	return out;
}

async function focusSettingsRow(page, id) {
	// Debug state is republished at 4 Hz; wait out a full refresh between moves
	// so the helper never overshoots the target row.
	for (let i = 0; i < 32; i++) {
		const snap = await snapshot(page);
		if (snap && snap.screen === "settings" && snap.ui && snap.ui.focus_id === id) return snap;
		await page.keyboard.press("ArrowDown");
		await sleep(320);
	}
	throw new Error("could not focus Settings row " + id);
}

async function openSettings(page) {
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home before settings");
	await page.keyboard.press("v");
	return await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.focus_id === "language", 8000, "settings open");
}

async function main() {
	const checks = new Checks("library_portability");
	const romDir = path.join(projectRoot, "build", "test_roms");
	const alphaPath = path.join(romDir, "synthetic_gb.gb");
	const betaPath = path.join(romDir, "synthetic_gb_sram.gb");
	if (!fs.existsSync(alphaPath) || !fs.existsSync(betaPath)) {
		console.error("missing synthetic GB fixtures (run: node tests/web/node/make_gb_rom.mjs)");
		process.exit(1);
	}
	const alpha = fs.readFileSync(alphaPath);
	const beta = fs.readFileSync(betaPath);
	const alphaId = sha256(alpha);
	const betaId = sha256(beta);
	const libraryZipPath = path.join(romDir, "library_export_test.zip");
	const tamperedZipPath = path.join(romDir, "library_tampered_test.zip");
	const junkPath = path.join(romDir, "library_junk_test.zip");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		// ---- Profile 1: seed two ROMs and export the library -----------------
		const ctx1 = await newContext(browser, { width: 1280, height: 720, acceptDownloads: true });
		const page1 = await ctx1.newPage();
		const logs1 = {};
		attachLogs(page1, logs1);
		await page1.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page1, 90000);
		await page1.mouse.click(640, 400);
		await page1.evaluate(async ([a, b]) => {
			await window.__mimiTest.seedRom(a, "Alpha.gb");
			await window.__mimiTest.seedRom(b, "Beta.gb");
		}, [alpha.toString("base64"), beta.toString("base64")]);
		let snap = await waitForSnapshot(page1, (s) => s.library_count === 2, 15000, "profile 1 seeded");
		await openSettings(page1);
		await focusSettingsRow(page1, "export_library");
		const downloadPromise = page1.waitForEvent("download", { timeout: 20000 });
		await page1.keyboard.press("Enter");
		const download = await downloadPromise;
		await download.saveAs(libraryZipPath);
		const suggested = download.suggestedFilename();
		checks.ok(/^MimiNano-Library-\d{8}-\d{4}\.zip$/.test(suggested), "export downloads a dated MimiNano-Library ZIP (" + suggested + ")");
		snap = await waitForSnapshot(page1, (s) => s.screen === "settings" && s.ui && s.ui.status_key === "settings.library_export_done", 10000, "export status");
		checks.ok(snap.ui.library_last_export && snap.ui.library_last_export.ok === true, "export reports success in debug state");
		checks.equal(snap.ui.library_last_export.games, 2, "export reports two games");
		checks.equal(snap.ui.library_last_export.mode, "download", "desktop library export uses the ZIP download path");
		checks.ok(fs.existsSync(libraryZipPath) && fs.statSync(libraryZipPath).size > 0, "downloaded library ZIP exists (" + fs.statSync(libraryZipPath).size + " bytes)");

		const zip = readZip(fs.readFileSync(libraryZipPath));
		checks.ok(zip.has("mimi-library.json"), "library ZIP contains mimi-library.json");
		checks.ok(zip.has("roms/" + alphaId + ".gb") && zip.has("roms/" + betaId + ".gb"), "library ZIP stores ROMs under roms/<sha256>.<ext>");
		checks.equal(zip.size, 3, "library ZIP contains only manifest + 2 ROMs (" + zip.size + " entries)");
		checks.ok(zip.get("roms/" + alphaId + ".gb").equals(alpha), "exported Alpha ROM bytes match the original");
		checks.ok(zip.get("roms/" + betaId + ".gb").equals(beta), "exported Beta ROM bytes match the original");
		const manifest = JSON.parse(zip.get("mimi-library.json").toString("utf8"));
		checks.equal(manifest.format, "mimi-nano-library", "library manifest format");
		checks.equal(manifest.version, 1, "library manifest version");
		checks.equal(manifest.games.length, 2, "library manifest lists both games");
		checks.ok(manifest.games.some((g) => g.id === alphaId && g.title === "Alpha" && g.ext === "gb" && g.size === alpha.length), "manifest records Alpha metadata");
		checks.ok(manifest.games.some((g) => g.id === betaId && g.title === "Beta" && g.ext === "gb" && g.size === beta.length), "manifest records Beta metadata");

		// Importing the same library into the same profile: all duplicates.
		await focusSettingsRow(page1, "import_library");
		let [chooser] = await Promise.all([
			page1.waitForEvent("filechooser", { timeout: 8000 }),
			page1.keyboard.press("Enter")
		]);
		await chooser.setFiles([libraryZipPath]);
		snap = await waitForSnapshot(page1, (s) => s.screen === "settings" && s.ui && s.ui.status_key === "settings.library_import_duplicates", 15000, "same-profile import reports duplicates");
		checks.equal(snap.ui.confirm_open, false, "all-duplicate library import does not open the confirm modal");
		checks.equal(snap.library_count, 2, "duplicate library import leaves the library unchanged");
		const realErrors1 = logs1.errors.filter((l) => !/favicon\.ico/.test(l));
		checks.ok(realErrors1.length === 0, "profile 1 had no console/page errors (" + realErrors1.length + ")");
		await ctx1.close();

		// ---- Profile 2: fresh install, import, preview, cancel, confirm ------
		const ctx2 = await newContext(browser, { width: 1280, height: 720, acceptDownloads: true });
		const page2 = await ctx2.newPage();
		const logs2 = {};
		attachLogs(page2, logs2);
		await page2.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page2, 90000);
		await page2.mouse.click(640, 400);
		snap = await waitForSnapshot(page2, (s) => s.library_count === 0, 10000, "fresh profile empty");
		checks.equal(snap.library_count, 0, "fresh profile starts with an empty library");
		await openSettings(page2);
		await focusSettingsRow(page2, "import_library");
		[chooser] = await Promise.all([
			page2.waitForEvent("filechooser", { timeout: 8000 }),
			page2.keyboard.press("Enter")
		]);
		await chooser.setFiles([libraryZipPath]);
		snap = await waitForSnapshot(page2, (s) => s.screen === "settings" && s.ui && s.ui.confirm_open === true, 15000, "library import preview");
		const plan = snap.ui.library_plan || {};
		checks.equal(plan.total_games, 2, "preview sees both games in the ZIP");
		checks.equal(plan.new_games, 2, "preview counts two new games");
		checks.equal(plan.duplicate_games, 0, "preview counts no duplicates on a fresh profile");
		checks.ok(String(snap.ui.confirm_title || "").length > 0 && String(snap.ui.confirm_body || "").length > 0, "confirm modal shows a localized title and body (" + snap.ui.confirm_body + ")");
		// Cancel: nothing is written.
		await page2.keyboard.press("Escape");
		snap = await waitForSnapshot(page2, (s) => s.ui && s.ui.confirm_open === false && s.ui.status_key === "settings.library_import_cancelled", 8000, "library import cancelled");
		checks.equal(snap.library_count, 0, "cancelling the import writes nothing to the library");
		// Confirm.
		await focusSettingsRow(page2, "import_library");
		[chooser] = await Promise.all([
			page2.waitForEvent("filechooser", { timeout: 8000 }),
			page2.keyboard.press("Enter")
		]);
		await chooser.setFiles([libraryZipPath]);
		await waitForSnapshot(page2, (s) => s.screen === "settings" && s.ui && s.ui.confirm_open === true, 15000, "library import preview again");
		await page2.keyboard.press("ArrowRight"); // focus moves from Cancel to Confirm
		await page2.keyboard.press("Enter");
		snap = await waitForSnapshot(page2, (s) => s.library_count === 2 && s.ui && s.ui.status_key === "settings.library_import_done", 20000, "library imported");
		checks.equal(snap.library_count, 2, "confirming adds both games to the library");
		checks.ok(snap.ui.library_last_import && snap.ui.library_last_import.ok === true, "import commit reports success");
		checks.equal(snap.ui.library_last_import.added, 2, "import commit reports 2 added games");
		checks.equal(snap.ui.library_last_import.skippedDuplicates, 0, "import commit reports 0 duplicates");
		const roms = JSON.parse(await page2.evaluate(() => window.MimiBridge.listRoms()));
		const byId = new Map(roms.map((r) => [r.id, r]));
		checks.ok(byId.has(alphaId) && byId.has(betaId), "imported games keep their ROM SHA-256 ids");
		checks.ok(byId.get(alphaId).title === "Alpha" && byId.get(betaId).title === "Beta", "imported games keep their titles");
		checks.equal(byId.get(alphaId).size, alpha.length, "imported Alpha size matches");
		checks.equal(byId.get(betaId).size, beta.length, "imported Beta size matches");

		// Launch an imported game to prove it is playable.
		await page2.keyboard.press("Escape");
		await waitForSnapshot(page2, (s) => s.screen === "home", 8000, "home after import");
		await sleep(300);
		snap = await snapshot(page2);
		for (let i = 0; i < 4 && !(snap.ui && snap.ui.tab === 0); i++) {
			await page2.keyboard.press("e");
			await sleep(280);
			snap = await snapshot(page2);
		}
		if (!snap.ui.focus_games) {
			await page2.keyboard.press("Enter");
			await sleep(280);
		}
		await page2.keyboard.press("Enter");
		snap = await waitForSnapshot(page2, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 20, 40000, "imported game plays");
		checks.ok(byId.has(snap.active_rom_id), "launched game is one of the imported ROMs (" + snap.active_rom_id + ")");
		await page2.keyboard.down("Shift");
		await page2.keyboard.press("Escape");
		await page2.keyboard.up("Shift");
		await waitForSnapshot(page2, (s) => s.panel === "pause", 8000, "pause menu");
		for (let i = 0; i < 8; i++) { await page2.keyboard.press("ArrowDown"); await sleep(50); }
		await page2.keyboard.press("Enter");
		await waitForSnapshot(page2, (s) => s.screen === "home", 12000, "home after playing");

		// Tampered archive: manifest id does not match the ROM bytes.
		const goodManifest = JSON.parse(zip.get("mimi-library.json").toString("utf8"));
		const fakeAlpha = Buffer.from(alpha);
		fakeAlpha[0x200] ^= 0xff;
		checks.ok(sha256(fakeAlpha) !== alphaId, "tampered ROM has a different hash");
		const tampered = makeStoredZip([
			{ name: "mimi-library.json", data: zip.get("mimi-library.json") },
			{ name: "roms/" + alphaId + ".gb", data: fakeAlpha },
			{ name: "roms/" + betaId + ".gb", data: beta }
		]);
		fs.writeFileSync(tamperedZipPath, tampered);
		await openSettings(page2);
		await focusSettingsRow(page2, "import_library");
		[chooser] = await Promise.all([
			page2.waitForEvent("filechooser", { timeout: 8000 }),
			page2.keyboard.press("Enter")
		]);
		await chooser.setFiles([tamperedZipPath]);
		snap = await waitForSnapshot(page2, (s) => s.screen === "settings" && s.ui && s.ui.status_key === "settings.library_import_invalid" && s.ui.library_import_pending === false, 15000, "tampered archive rejected");
		checks.equal(snap.ui.confirm_open, false, "tampered archive never reaches the confirm modal");
		checks.equal(snap.library_count, 2, "tampered archive leaves the library untouched");
		checks.ok(goodManifest.games.length === 2, "original manifest still valid");

		// Not a ZIP at all.
		fs.writeFileSync(junkPath, "definitely not a zip archive");
		await focusSettingsRow(page2, "import_library");
		[chooser] = await Promise.all([
			page2.waitForEvent("filechooser", { timeout: 8000 }),
			page2.keyboard.press("Enter")
		]);
		await chooser.setFiles([junkPath]);
		snap = await waitForSnapshot(page2, (s) => s.screen === "settings" && s.ui && s.ui.status_key === "settings.library_import_invalid" && s.ui.library_import_pending === false, 15000, "junk archive rejected");
		checks.equal(snap.ui.confirm_open, false, "junk file never reaches the confirm modal");
		checks.equal(snap.library_count, 2, "junk file leaves the library untouched");

		const realErrors2 = logs2.errors.filter((l) => !/favicon\.ico/.test(l));
		checks.ok(realErrors2.length === 0, "profile 2 had no console/page errors (" + realErrors2.length + ")");
		for (const line of realErrors2.slice(0, 8)) console.log("    ERR " + line.slice(0, 240));
		await ctx2.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		await browser.close();
		await server.stop();
		try { fs.unlinkSync(tamperedZipPath); } catch (e) { /* ignore */ }
		try { fs.unlinkSync(junkPath); } catch (e) { /* ignore */ }
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
