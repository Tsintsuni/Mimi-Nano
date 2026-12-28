#!/usr/bin/env node
// Real-library boot smoke on the phone (HTTPS origin, Chrome tab with
// ?mimi_test=1 sharing the installed PWA's storage): launches EVERY imported
// D:\ROM title (103 zips -> 103 library games) through the real Home touch UI
// (portrait), verifies the selected core boots, presents frames and plays
// audio, pauses with the touch pad pause button and exits back to Home, then
// moves to the next card with the ArrowRight D-pad action.
// Writes build/screenshots/phone/roms_report.json incrementally.
// Prereq: tests/e2e/phone_import_roms.mjs completed; phone on Home.
import fs from "node:fs";
import path from "node:path";
import { Checks } from "./lib.mjs";
import {
	projectRoot, connectPhone, waitPhone, sleep, evalSnap, tapRect, adb, phoneScreenshot, findRect
} from "./phone_lib.mjs";

const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const reportPath = path.join(shotDir, "roms_report.json");
const manifest = JSON.parse(fs.readFileSync(path.join(projectRoot, "build", "roms_manifest.json"), "utf8"));
const SYSTEMS = [
	{ system: "NES", core: "Nestopia" },
	{ system: "SNES", core: "Snes9x" },
	{ system: "Game Boy", core: "Gambatte" },
	{ system: "Game Boy Advance", core: "mGBA" }
];
const ONLY = process.env.MIMI_ROMS_ONLY ? process.env.MIMI_ROMS_ONLY.split(",").map((s) => s.trim()).filter(Boolean) : null;
const report = { startedAt: new Date().toISOString(), expected: manifest.total, systems: {}, launchedIds: [], failures: [], recovered: [], notes: [] };

function saveReport() {
	try { fs.writeFileSync(reportPath, JSON.stringify(report, null, 2)); } catch (e) { /* ignore */ }
}
function setPortrait() {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", "0"]);
}
async function lib(page) {
	return await page.evaluate(async () => JSON.parse(await window.MimiBridge.listRoms()).map((r) => ({ id: r.id, name: r.name, title: r.title, system: r.system, size: r.size })));
}

let cdpGlobal = null;

async function ensureHomeClean(page) {
	for (let i = 0; i < 4; i++) {
		const s = await evalSnap(page);
		if (s && s.screen === "home" && s.ui && s.ui.tab_rects && s.has_session === false) return s;
		if (s && s.screen === "player") {
			if (s.panel === "pause" && s.ui && s.ui.pause_buttons) {
				const b = findRect(s.ui.pause_buttons, (x) => x.id === "exit");
				if (b) { await tapRect(page, cdpGlobal, b, 70); await sleep(900); continue; }
			}
			const pb = s.ui && s.ui.touchpad_buttons ? findRect(s.ui.touchpad_buttons, (x) => x.id === "pause") : null;
			if (pb) { await tapRect(page, cdpGlobal, pb, 70); await sleep(900); continue; }
		}
		await page.keyboard.press("Escape").catch(() => {});
		await sleep(500);
	}
	const s = await evalSnap(page);
	if (!s || s.screen !== "home") throw new Error("could not reach clean Home (screen=" + (s && s.screen) + ", panel=" + (s && s.panel) + ")");
	return s;
}

async function selectSystemsTab(page) {
	let s = await evalSnap(page);
	if (!s || !s.ui || !s.ui.tab_rects) s = await waitPhone(page, (x) => x.screen === "home" && x.ui && x.ui.tab_rects, 8000, "home tabs");
	if (s.ui.tab !== 0) {
		await tapRect(page, cdpGlobal, s.ui.tab_rects[0], 70);
		s = await waitPhone(page, (x) => x.ui && x.ui.tab === 0 && x.ui.system_rects && x.ui.system_rects.length > 0, 7000, "SYSTEMS tab");
		await sleep(450);
	}
	return s;
}

async function selectSystem(page, systemName) {
	await selectSystemsTab(page);
	let snap = await evalSnap(page);
	for (let i = 0; i < 12; i++) {
		if (snap.ui.system_name === systemName) return snap;
		const names = snap.ui.systems || [];
		const targetIdx = names.indexOf(systemName);
		const cur = Number(snap.ui.system_index || 0);
		const card = findRect(snap.ui.system_rects, (r) => r.index === targetIdx) ||
			findRect(snap.ui.system_rects, (r) => r.index === cur + (targetIdx > cur ? 1 : -1)) ||
			(snap.ui.system_rects || [])[(snap.ui.system_rects || []).length - 1];
		if (!card) break;
		await tapRect(page, cdpGlobal, card, 70);
		await sleep(550);
		snap = await evalSnap(page);
	}
	if (snap.ui.system_name !== systemName) throw new Error("could not select " + systemName + " (at " + snap.ui.system_name + ")");
	return snap;
}

// Move the Home selection one step per key press, waiting for the published
// debug snapshot to reflect each move before the next key (App publishes
// debug state at ~4 Hz, so rapid presses would overshoot the target).
async function stepSelection(page, key) {
	const before = await evalSnap(page);
	const startIdx = Number(before && before.ui ? before.ui.game_index : 0);
	await page.keyboard.press(key);
	const deadline = Date.now() + 2500;
	while (Date.now() < deadline) {
		await sleep(80);
		const now = await evalSnap(page);
		if (now && now.ui && Number(now.ui.game_index || 0) !== startIdx) return now;
	}
	throw new Error("keyboard " + key + " did not move game_index from " + startIdx);
}

async function moveSelectionTo(page, target, total) {
	for (let step = 0; step < 200; step++) {
		const s = await evalSnap(page);
		const cur = Number(s.ui && s.ui.game_index !== undefined ? s.ui.game_index : 0);
		if (cur === target) return s;
		const forward = (target - cur + total) % total;
		const backward = (cur - target + total) % total;
		await stepSelection(page, forward <= backward ? "ArrowRight" : "ArrowLeft");
	}
	throw new Error("could not move selection to game index " + target);
}

async function ensureGamesFocus(page) {
	let s = await evalSnap(page);
	if (!s || !s.ui) s = await waitPhone(page, (x) => x.screen === "home" && x.ui, 4000, "home ui");
	if (s.ui.focus_games !== true) {
		const card = findRect(s.ui.system_rects, (r) => r.selected) || (s.ui.system_rects || [])[0];
		if (!card) throw new Error("no selected system card to focus games");
		await tapRect(page, cdpGlobal, card, 70);
		await waitPhone(page, (x) => x.ui && x.ui.focus_games === true, 4000, "games focus");
		await sleep(300);
	}
}

async function exitToHome(page) {
	let s = await evalSnap(page);
	if (s.screen === "home" && s.has_session === false) return s;
	if (!(s.panel === "pause" && s.paused === true)) {
		const pb = findRect(s.ui.touchpad_buttons || [], (b) => b.id === "pause");
		if (!pb) throw new Error("no pause touch button while in player");
		await tapRect(page, cdpGlobal, pb, 70);
		s = await waitPhone(page, (x) => x.panel === "pause" && x.paused === true && x.ui && x.ui.pause_buttons && x.ui.pause_buttons.length >= 4, 7000, "pause for exit");
	}
	await sleep(380);
	const ex = findRect(s.ui.pause_buttons, (b) => b.id === "exit");
	if (!ex) throw new Error("no EXIT button in pause menu");
	await tapRect(page, cdpGlobal, ex, 70);
	return await waitPhone(page, (x) => x.screen === "home" && x.has_session === false, 9000, "home after exit");
}

async function launchSelected(page, expectedCore, expectedSystem) {
	const snap = await evalSnap(page);
	const tile = findRect(snap.ui.game_rects, (r) => r.selected) || (snap.ui.game_rects || [])[0];
	if (!tile) throw new Error("no selected game tile (game_count=" + (snap.ui && snap.ui.game_count) + ")");
	await tapRect(page, cdpGlobal, tile, 70);
	const ready = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 12 && Number(s.audio_frames_pulled) > 0, 45000, "launch " + expectedSystem + "[" + snap.ui.game_index + "]");
	if (String(ready.active_core) !== expectedCore) throw new Error("wrong core: " + ready.active_core + " expected " + expectedCore);
	if (ready.last_error) throw new Error("core error: " + ready.last_error);
	return { ready, index: Number(snap.ui.game_index || 0) };
}

async function main() {
	const checks = new Checks("phone_roms");
	fs.mkdirSync(shotDir, { recursive: true });
	const { browser, page, cdp } = await connectPhone();
	cdpGlobal = cdp;
	try {
		await page.bringToFront().catch(() => {});
		setPortrait();
		await sleep(2000);
		let snap = await evalSnap(page);
		if (!snap || !snap.ui || !snap.ui.tab_rects) {
			await page.reload({ waitUntil: "load", timeout: 90000 }).catch(() => {});
			snap = await waitPhone(page, (s) => s.screen === "home" && s.ui && s.ui.tab_rects, 60000, "home after reload");
		}
		const library = await lib(page);
		report.libraryRecords = library.length;
		checks.ok(library.length === manifest.total, "library holds all " + manifest.total + " D:\\ROM titles (" + library.length + ")");
		const byId = new Map(library.map((r) => [r.id, r]));
		let shots = 0;
		for (const sec of SYSTEMS) {
			if (ONLY && !ONLY.includes(sec.system)) continue;
			const records = library.filter((r) => r.system === sec.system);
			const expectedCount = manifest.systems[sec.system] || 0;
			const sysReport = { system: sec.system, core: sec.core, expected: expectedCount, total: records.length, passed: 0, failed: 0, titles: [] };
			report.systems[sec.system] = sysReport;
			console.log("== " + sec.system + " (" + records.length + " games, expected " + expectedCount + ")");
			checks.ok(records.length === expectedCount, sec.system + ": " + expectedCount + " library titles (" + records.length + ")");
			await ensureHomeClean(page);
			await selectSystem(page, sec.system);
			await sleep(450);
			await ensureGamesFocus(page);
			for (let index = 0; index < records.length; index++) {
				let ok = false;
				let detail = null;
				for (let attempt = 0; attempt < 2 && !ok; attempt++) {
					try {
						let s = await ensureHomeClean(page);
						if (!s.ui || s.ui.tab !== 0 || s.ui.system_name !== sec.system) {
							await selectSystem(page, sec.system);
							await sleep(450);
						}
						await ensureGamesFocus(page);
						s = await moveSelectionTo(page, index, records.length);
						if (Number(s.ui.game_index || 0) !== index) throw new Error("selection drifted before launch (" + s.ui.game_index + " != " + index + ")");
						const { ready, index: idx } = await launchSelected(page, sec.core, sec.system);
						if (idx !== index) throw new Error("launched game index " + idx + " while target was " + index);
						const game = byId.get(ready.active_rom_id);
						if (!game) throw new Error("launched unknown rom id " + ready.active_rom_id);
						if (game.system !== sec.system) throw new Error("launched " + game.system + " game " + game.title + " while testing " + sec.system);
						if (ready.last_error) throw new Error("core error: " + ready.last_error);
						detail = {
							index: idx, id: game.id, title: game.title, name: game.name, core: ready.active_core,
							video_w: ready.video_w, video_h: ready.video_h, frames: ready.frames_presented, audio: ready.audio_frames_pulled
						};
						if (shots < 8 && (index === 0 || index === Math.floor(records.length / 2))) {
							shots++;
							phoneScreenshot(path.join(shotDir, "roms_" + sec.core.toLowerCase() + "_" + (index === 0 ? "first" : "mid") + ".png"));
						}
						await exitToHome(page);
						// Home restores the pre-launch navigation state (same system/index).
						await waitPhone(page, (x) => x.screen === "home" && x.ui && x.ui.tab === 0 && x.ui.system_name === sec.system && Number(x.ui.game_index || 0) === index, 5000, "home restores system/index");
						ok = true;
						sysReport.passed++;
						sysReport.titles.push({ ...detail, ok: true });
						if (!report.launchedIds.includes(game.id)) report.launchedIds.push(game.id);
					} catch (err) {
						const msg = err && err.message ? err.message : String(err);
						if (attempt === 0) {
							report.recovered.push({ system: sec.system, index, name: records[index].name, error: msg.slice(0, 300) });
							console.log("    retry " + sec.system + "[" + index + "]: " + msg.slice(0, 140));
							try {
								await ensureHomeClean(page);
								await selectSystem(page, sec.system);
								await sleep(450);
								await ensureGamesFocus(page);
							} catch (e2) { /* second attempt will record the failure */ }
						} else {
							detail = msg;
							sysReport.failed++;
							report.failures.push({ system: sec.system, index, name: records[index].name, error: msg.slice(0, 400) });
							sysReport.titles.push({ index, ok: false, name: records[index].name, error: msg.slice(0, 300) });
							console.log("    FAIL " + sec.system + "[" + index + "] " + records[index].name + ": " + msg.slice(0, 170));
							try {
								await ensureHomeClean(page);
								await selectSystem(page, sec.system);
								await sleep(400);
							} catch (e3) { /* ignore */ }
						}
					}
				}
				if ((index + 1) % 5 === 0 || index === records.length - 1) {
					console.log("   " + sec.system + " " + (index + 1) + "/" + records.length + " passed=" + sysReport.passed + " failed=" + sysReport.failed);
					saveReport();
				}
			}
		}
		report.launched = report.launchedIds.length;
		report.ok = report.failures.length === 0 && report.launchedIds.length === (ONLY ? report.launchedIds.length : manifest.total);
		console.log("DONE launched unique titles: " + report.launchedIds.length + "/" + manifest.total + " failures=" + report.failures.length + " recovered=" + report.recovered.length);
		saveReport();
		checks.ok(report.failures.length === 0, "every launched title booted its core with frames and audio (" + report.failures.length + " failures)");
		if (!ONLY) checks.ok(report.launchedIds.length === manifest.total, "all " + manifest.total + " library titles were launched (" + report.launchedIds.length + ")");
		checks.ok(report.recovered.length <= 2, "no systemic launch flakiness (" + report.recovered.length + " retries)");
	} catch (err) {
		console.log("FATAL", err && err.stack ? err.stack : String(err));
		report.fatal = String(err && err.message ? err.message : err);
		checks.ok(false, "test completed without fatal error: " + String(err && err.message ? err.message : err).slice(0, 160));
	} finally {
		report.finishedAt = new Date().toISOString();
		saveReport();
		try { checks.summary(); } catch (e) { /* ignore */ }
		await browser.close().catch(() => {});
	}
	process.exit(report.failures.length === 0 && !report.fatal ? 0 : 1);
}

main();
