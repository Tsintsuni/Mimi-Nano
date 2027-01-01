#!/usr/bin/env node
// Follow-up 38 E2E (desktop): RTC persistence, quick resume, rewind settings,
// audio latency modes, per-game core options and es_MX core option labels.
// Usage: node tests/e2e/features_flow.mjs
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, clickUiRect
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8096);

function sha256(buf) {
	return crypto.createHash("sha256").update(buf).digest("hex");
}

// Minimal stored/deflate ZIP reader (central directory) for the save-backup check.
import zlib from "node:zlib";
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
		const method = buf.readUInt16LE(pos + 10);
		const compSize = buf.readUInt32LE(pos + 20);
		const nameLen = buf.readUInt16LE(pos + 28);
		const extraLen = buf.readUInt16LE(pos + 30);
		const commentLen = buf.readUInt16LE(pos + 32);
		const localOffset = buf.readUInt32LE(pos + 42);
		const name = buf.subarray(pos + 46, pos + 46 + nameLen).toString("utf8");
		const lName = buf.readUInt16LE(localOffset + 26);
		const lExtra = buf.readUInt16LE(localOffset + 28);
		const start = localOffset + 30 + lName + lExtra;
		const raw = buf.subarray(start, start + compSize);
		out.set(name, method === 8 ? zlib.inflateRawSync(raw) : Buffer.from(raw));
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

async function closeSettings(page) {
	await page.keyboard.press("Escape");
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after settings");
	await sleep(250);
}

async function backHome(page) {
	await waitForSnapshot(page, (s) => s.screen === "home", 12000, "back home");
	await sleep(300);
}

async function pauseGame(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	return await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause menu");
}

async function pressDown(page, count) {
	for (let i = 0; i < count; i++) {
		await page.keyboard.press("ArrowDown");
		await sleep(55);
	}
}

async function exitPlayer(page) {
	await pauseGame(page);
	await pressDown(page, 8);
	await sleep(200);
	await page.keyboard.press("Enter");
	await backHome(page);
}

async function openCoreOptionsFromPause(page) {
	await pauseGame(page);
	await pressDown(page, 4);
	await sleep(150);
	await page.keyboard.press("Enter");
	return await waitForSnapshot(page, (s) => s.panel === "core_options" && s.ui && s.ui.core_options_scope, 8000, "core options panel");
}

async function launchFirstGame(page) {
	let snap = await snapshot(page);
	for (let i = 0; i < 4 && !(snap.ui && snap.ui.tab === 0); i++) {
		await page.keyboard.press("e");
		await sleep(280);
		snap = await snapshot(page);
	}
	if (!snap.ui.focus_games) {
		await page.keyboard.press("Enter");
		await sleep(300);
	}
	await page.keyboard.press("Enter");
	return await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player ready");
}

async function main() {
	const checks = new Checks("features_flow");
	const plainPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb");
	const rtcPath = path.join(projectRoot, "build", "test_roms", "synthetic_gb_rtc.gb");
	for (const p of [plainPath, rtcPath]) {
		if (!fs.existsSync(p)) {
			console.error("missing " + p + " (run: node tests/web/node/make_gb_rom.mjs)");
			process.exit(1);
		}
	}
	const plainB64 = fs.readFileSync(plainPath).toString("base64");
	const rtcB64 = fs.readFileSync(rtcPath).toString("base64");
	const plainId = sha256(fs.readFileSync(plainPath));
	const rtcId = sha256(fs.readFileSync(rtcPath));
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let page = null;
	try {
		const context = await newContext(browser, { width: 1280, height: 720, acceptDownloads: true });
		page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(640, 400);
		await page.evaluate(async ([b1, b2]) => {
			await window.__mimiTest.seedRom(b1, "001 Clock GB.gb");
			await window.__mimiTest.seedRom(b2, "002 Plain GB.gb");
		}, [rtcB64, plainB64]);
		let snap = await waitForSnapshot(page, (s) => s.library_count === 2, 15000, "games seeded");
		checks.ok(snap.locale === "es_MX", "fresh profile defaults to es_MX");

		// ---- Settings: new rows exist, values change and persist ----------
		await openSettings(page);
		snap = await snapshot(page);
		const vals = snap.ui.values || {};
		checks.equal(vals.audio_latency_mode, "sync", "default audio latency mode is sync");
		checks.ok(snap.ui.row_rects.some((r) => r.id === "audio_latency") && snap.ui.row_rects.some((r) => r.id === "quick_resume"), "Settings exposes audio latency and quick resume rows");
		checks.ok(snap.ui.row_rects.some((r) => r.id === "rewind_enabled") && snap.ui.row_rects.some((r) => r.id === "rewind_interval") && snap.ui.row_rects.some((r) => r.id === "rewind_memory"), "Settings exposes rewind on/off, detail and memory rows");
		checks.ok(snap.ui.row_rects.some((r) => r.id === "export_library") && snap.ui.row_rects.some((r) => r.id === "import_library"), "Settings exposes export/import library rows");

		await focusSettingsRow(page, "audio_latency");
		await page.keyboard.press("Enter"); // sync -> balanced
		await sleep(120);
		await page.keyboard.press("Enter"); // balanced -> low_latency
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values.audio_latency_mode === "low_latency", 4000, "low_latency stored");
		checks.equal(snap.audio_latency_mode, "low_latency", "bridge receives low_latency mode live");

		await focusSettingsRow(page, "rewind_interval");
		await page.keyboard.press("Enter"); // 30 -> 60
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values.rewind_interval_frames === 60, 4000, "rewind interval 60");
		checks.equal(snap.ui.values.rewind_interval_frames, 60, "rewind detail row cycles 30 -> 60 frames");
		await focusSettingsRow(page, "rewind_memory");
		await page.keyboard.press("Enter"); // 32 -> 64
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values.rewind_budget_mb === 64, 4000, "rewind budget 64 MB");
		checks.equal(snap.ui.values.rewind_budget_mb, 64, "rewind memory row cycles 32 -> 64 MB");
		checks.equal(snap.ui.values.quick_resume, true, "quick resume stays enabled");
		await closeSettings(page);

		// ---- Session 1: RTC game under low_latency + 60-frame rewind ------
		snap = await launchFirstGame(page);
		checks.ok(snap.active_rom_id === plainId || snap.active_rom_id === rtcId, "a seeded game launched (" + snap.active_rom_id + ")");
		await waitForSnapshot(page, (s) => s.frames_presented >= 30, 15000, "frames presented");
		snap = await waitForSnapshot(page, (s) => s.audio_pipeline_ms > 0, 10000, "audio pipeline measured");
		checks.equal(snap.audio_latency_mode, "low_latency", "worker session runs in low_latency mode");
		checks.equal(Number(snap.video_delay_ms), 0, "low_latency mode presents frames with no video sync delay (" + snap.video_delay_ms + " ms)");
		checks.equal(Number(snap.rewind_interval_frames), 60, "worker received 60-frame rewind interval");
		checks.equal(Number(snap.rewind_budget_bytes), 64 * 1024 * 1024, "worker received 64 MB rewind budget");
		checks.equal(snap.rewind_enabled, true, "worker rewind enabled");
		snap = await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 1, 12000, "rewind keyframes captured");
		checks.ok(Number(snap.rewind_total_bytes) > 0 && Number(snap.rewind_total_bytes) <= 64 * 1024 * 1024, "rewind ring stays within its budget (" + snap.rewind_total_bytes + " bytes)");

		// ---- Battery: worker wakeups follow the frame deadline, sleep on pause
		const runA = await snapshot(page);
		await sleep(1600);
		const runB = await snapshot(page);
		const dTicks = Number(runB.worker_tick_count) - Number(runA.worker_tick_count);
		const dFrames = Number(runB.frames_presented) - Number(runA.frames_presented);
		const dLogs = Number(runB.worker_log_poll_count) - Number(runA.worker_log_poll_count);
		checks.ok(dFrames >= 40, "frames keep arriving while measuring worker wakeups (" + dFrames + " frames in 1.6 s)");
		checks.ok(dTicks > 0 && dTicks <= dFrames * 3 + 12, "worker timer ticks track frame deadlines instead of a ~1000/s poll (" + dTicks + " ticks for " + dFrames + " frames)");
		checks.ok(dLogs >= 1 && dLogs <= 6, "log polling runs at ~2 Hz while playing (" + dLogs + " polls in 1.6 s)");
		await pauseGame(page);
		await sleep(350);
		const pausedA = await snapshot(page);
		await sleep(1700);
		const pausedB = await snapshot(page);
		checks.equal(Number(pausedB.worker_tick_count) - Number(pausedA.worker_tick_count), 0, "worker frame-timer ticks stop completely while paused");
		checks.equal(Number(pausedB.worker_log_poll_count) - Number(pausedA.worker_log_poll_count), 0, "worker log polling stops while paused (no wakeups on the pause screen)");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed after pause measurement");

		// es_MX core option labels in the live panel.
		snap = await openCoreOptionsFromPause(page);
		checks.equal(snap.ui.core_options_scope, "global", "live core options start in global scope");
		checks.ok(snap.ui.core_options_scope_rect && snap.ui.core_options_scope_rect.w > 0, "scope row is rendered and exposed for tests");
		checks.equal(snap.ui.core_options_first_label, "Colorización GB", "core option labels are localized to es_MX in the live panel (" + snap.ui.core_options_first_label + ")");
		checks.ok(snap.ui.core_options_values.gambatte_gb_colorization === "disabled", "gambatte colorization defaults to disabled");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause after options");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed");

		// RTC: write clock bytes; the bridge persists them to user://saves/<id>.rtc.
		// A realistic RTC base time (unix seconds, 2026-01-01) in little-endian:
		// Gambatte savestates store baseTime as 32-bit in wasm, so keep the high
		// bytes zero exactly like a real clock value.
		const rtcNow = 1767225600;
		const rtcPattern = Buffer.alloc(8);
		rtcPattern.writeUInt32LE(rtcNow, 0);
		const patternB64 = rtcPattern.toString("base64");
		const isRtcGame = snap.active_rom_id === rtcId;
		if (isRtcGame) {
			await page.evaluate((b64) => window.__mimiTest.writeRtcBase64(b64), patternB64);
			snap = await waitForSnapshot(page, (s) => Number(s.rtc_size_on_disk) === 8, 8000, "rtc file persisted");
			checks.equal(Number(snap.rtc_size_on_disk), 8, "RTC memory was saved to user://saves/<id>.rtc (8 bytes)");
		} else {
			checks.ok(false, "first sorted Game Boy game should be the RTC cartridge (got " + snap.active_rom_id + ")");
		}
		// Quick resume snapshot is captured when leaving the game screen.
		await exitPlayer(page);
		snap = await waitForSnapshot(page, (s) => Number(s.resume_files) >= 1, 8000, "quick resume file written on exit");
		checks.ok(Number(snap.resume_files) >= 1, "leaving a game writes a quick-resume snapshot (" + snap.resume_files + ")");
		checks.equal(snap.ui.resume_sheet_open, false, "normal exit does not open the resume sheet");

		// ---- Session 2: restart in sync mode and continue game 1 ----------
		await openSettings(page);
		await focusSettingsRow(page, "audio_latency");
		// low_latency -> sync (cycles forward and wraps)
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values.audio_latency_mode === "sync", 4000, "sync restored");
		checks.equal(snap.audio_latency_mode, "sync", "audio latency row wraps back to sync");
		await closeSettings(page);

		// Home restores SYSTEMS + rail focus; launch game 1 again -> sheet.
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.resume_sheet_open === true, 6000, "quick resume sheet on relaunch");
		const rsb = snap.ui.resume_sheet_buttons || {};
		checks.ok(rsb.continue && rsb.new && rsb.cancel && rsb.continue.h >= 44 && rsb.new.h >= 44, "resume sheet offers Continue / Start fresh / Cancel as touch-sized buttons");
		checks.ok(String(snap.ui.resume_sheet_title).length > 0, "resume sheet shows the game title (" + snap.ui.resume_sheet_title + ")");
		// Cancel first: closes without launching.
		await page.keyboard.press("ArrowDown");
		await sleep(100);
		await page.keyboard.press("ArrowDown");
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.resume_sheet_open === false, 5000, "resume sheet cancelled");
		checks.ok(snap.screen === "home" && snap.ui.resume_sheet_open === false && !snap.has_session, "Cancel in the resume sheet closes it and stays on Home");
		// Back gesture closes the resume sheet (guard active).
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.resume_sheet_open === true, 5000, "resume sheet reopened");
		checks.equal(snap.back_guard_on, true, "back guard is active while the resume sheet is open");
		await page.evaluate(() => history.back());
		await waitForSnapshot(page, (s) => s.screen === "home" && s.ui && s.ui.resume_sheet_open === false, 5000, "back closes resume sheet");
		await sleep(350);
		// Continue: loads the snapshot.
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.ui && s.ui.resume_sheet_open === true, 5000, "resume sheet again");
		await page.keyboard.press("Enter"); // focus is on Continue
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.ui && s.ui.resume_loaded === true, 40000, "quick resume loaded");
		checks.equal(snap.ui.resume_loaded, true, "Continue loads the quick-resume state after startup");
		await waitForSnapshot(page, (s) => s.frames_presented >= 10, 12000, "frames after resume");
		checks.equal(snap.active_rom_id, rtcId, "resumed the RTC game");
		// RTC bytes were restored into the freshly loaded core.
		await page.evaluate(() => window.__mimiTest.readRtcBase64(1));
		let rtcRead = null;
		for (let i = 0; i < 30; i++) {
			rtcRead = await page.evaluate(() => window.__mimiTest.takeRtcRead(1));
			const parsed = typeof rtcRead === "string" ? JSON.parse(rtcRead) : rtcRead;
			if (parsed && parsed.ready) { rtcRead = parsed; break; }
			await sleep(120);
		}
		checks.ok(rtcRead && rtcRead.ready === true && rtcRead.dataB64 === patternB64, "RTC bytes persisted on disk are restored into the core on relaunch (" + JSON.stringify(rtcRead) + ")");
		// sync mode in this session delays video by the measured audio pipeline.
		snap = await waitForSnapshot(page, (s) => s.audio_pipeline_ms > 0 && Number(s.video_delay_ms) > 0, 12000, "sync video delay active");
		checks.ok(Number(snap.video_delay_ms) > 0, "sync mode delays video to match the audio pipeline (" + snap.video_delay_ms + " ms)");
		checks.equal(snap.audio_latency_mode, "sync", "session runs in sync mode");

		// ---- Per-game core options: override only game 1 -------------------
		snap = await openCoreOptionsFromPause(page);
		checks.equal(snap.ui.core_options_scope, "global", "scope starts global");
		// Move focus: first option row -> category row -> scope row.
		await page.keyboard.press("ArrowUp");
		await sleep(80);
		await page.keyboard.press("ArrowUp");
		await sleep(120);
		await page.keyboard.press("Enter"); // global -> game
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.core_options_scope === "game", 4000, "scope switched to game");
		checks.equal(snap.ui.core_options_scope, "game", "scope row switches to This game");
		await page.keyboard.press("ArrowDown");
		await sleep(80);
		await page.keyboard.press("ArrowDown");
		await sleep(120);
		await page.keyboard.press("Enter"); // disabled -> auto (game override)
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.core_options_values.gambatte_gb_colorization === "auto", 4000, "game override applied");
		checks.equal(snap.ui.core_options_values.gambatte_gb_colorization, "auto", "this-game scope stores gambatte_gb_colorization=auto");
		checks.ok(Number(snap.options_changed) > 0, "per-game option change reaches the worker");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause after options");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed");
		await exitPlayer(page);

		// ---- Session 3: game 2 (next in rail) with global scope ------------
		await page.keyboard.press("ArrowRight");
		await sleep(300);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "game 2 ready");
		checks.equal(snap.active_rom_id, plainId, "ArrowRight launched the other Game Boy game (" + snap.active_rom_id + ")");
		checks.equal(snap.ui.resume_loaded, false, "game 2 starts fresh (no resume snapshot yet)");
		snap = await openCoreOptionsFromPause(page);
		checks.equal(snap.ui.core_options_scope, "global", "game 2 opens in global scope");
		checks.equal(snap.ui.core_options_values.gambatte_gb_colorization, "disabled", "game 1 per-game override does not leak into game 2");
		// Change global: disabled -> auto -> GBC.
		await page.keyboard.press("Enter");
		await sleep(200);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.core_options_values.gambatte_gb_colorization === "GBC", 4000, "global override applied");
		checks.equal(snap.ui.core_options_values.gambatte_gb_colorization, "GBC", "global scope stores gambatte_gb_colorization=GBC");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause after options");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed");
		await exitPlayer(page);

		// ---- Session 4: game 1 "Start fresh" -> global + game precedence ----
		await page.keyboard.press("ArrowLeft");
		await sleep(300);
		await page.keyboard.press("Enter");
		await waitForSnapshot(page, (s) => s.ui && s.ui.resume_sheet_open === true, 6000, "game 1 resume sheet");
		await page.keyboard.press("ArrowDown"); // Continue -> Start fresh
		await sleep(120);
		await page.keyboard.press("Enter");
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "game 1 fresh ready");
		checks.equal(snap.ui.resume_loaded, false, "Start fresh ignores the quick-resume snapshot");
		checks.equal(snap.ui.resume_available, false, "Start fresh deletes the stored resume snapshot");
		snap = await openCoreOptionsFromPause(page);
		checks.equal(snap.ui.core_options_values.gambatte_gb_colorization, "GBC", "global scope shows the GBC override set on game 2");
		await page.keyboard.press("ArrowUp");
		await sleep(80);
		await page.keyboard.press("ArrowUp");
		await sleep(120);
		await page.keyboard.press("Enter"); // global -> game
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.core_options_scope === "game", 4000, "game scope for game 1");
		checks.equal(snap.ui.core_options_values.gambatte_gb_colorization, "auto", "per-game override (auto) wins over the global override (GBC) for game 1");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause after options");
		await page.keyboard.press("Escape");
		await waitForSnapshot(page, (s) => s.paused === false && s.panel === "", 6000, "resumed");
		await exitPlayer(page);

		// ---- Rewind off: worker receives rewind disabled --------------------
		await openSettings(page);
		await focusSettingsRow(page, "rewind_enabled");
		await page.keyboard.press("Enter"); // on -> off
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.values.rewind_enabled === false, 4000, "rewind disabled");
		checks.equal(snap.ui.values.rewind_enabled, false, "rewind row switches off");
		await closeSettings(page);
		await page.keyboard.press("Enter"); // game 1 again -> resume sheet (captured at exit)
		await waitForSnapshot(page, (s) => s.ui && s.ui.resume_sheet_open === true, 6000, "resume sheet for rewind-off session");
		await page.keyboard.press("ArrowDown");
		await sleep(100);
		await page.keyboard.press("Enter"); // Start fresh
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "rewind-off session ready");
		checks.equal(snap.rewind_enabled, false, "worker received rewind_enabled=false");
		await sleep(2200);
		snap = await snapshot(page);
		checks.equal(Number(snap.rewind_entries), 0, "no rewind keyframes are captured while rewind is off");
		await exitPlayer(page);

		// ---- Save backup export includes the RTC bytes ----------------------
		await openSettings(page);
		await focusSettingsRow(page, "export_saves");
		const rtcBackupPath = path.join(projectRoot, "build", "test_roms", "features_saves_backup.zip");
		const backupDownload = page.waitForEvent("download", { timeout: 20000 });
		await page.keyboard.press("Enter");
		const rtcDownload = await backupDownload;
		await rtcDownload.saveAs(rtcBackupPath);
		snap = await waitForSnapshot(page, (s) => s.screen === "settings" && s.ui && s.ui.status_key === "settings.export_done", 12000, "save backup exported");
		const backupZip = readZip(fs.readFileSync(rtcBackupPath));
		const backupManifest = JSON.parse(backupZip.get("mimi-backup.json").toString("utf8"));
		const rtcEntry = (backupManifest.games || []).find((g) => g.rom_id === rtcId);
		checks.ok(rtcEntry && rtcEntry.rtc_size === 8, "save backup manifest records the 8-byte RTC region for the clock cartridge");
		checks.ok(backupZip.has("saves/" + rtcId + ".rtc"), "save backup ZIP contains saves/<id>.rtc");
		checks.ok(backupZip.get("saves/" + rtcId + ".rtc").equals(Buffer.from(patternB64, "base64")), "backed up RTC bytes match the persisted clock value");
		try { fs.unlinkSync(rtcBackupPath); } catch (e) { /* ignore */ }

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 10)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 1200)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
