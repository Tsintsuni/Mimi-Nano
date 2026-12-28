#!/usr/bin/env node
// Real-device matrix on the moto g34 5G (Chrome for Android over adb):
//   1. clean site data, load http://localhost:8060 (adb reverse) with
//      ?mimi_test=1&mimi_debug=1
//   2. import the four ROM fixtures through the REAL Android DocumentsUI
//      file picker (files pushed to /sdcard/Download/MimiNano and scanned
//      into MediaStore; one picker round per ROM, scrolling the short
//      landscape list)
//   3. for Gambatte (GB), Nestopia (NES), Snes9x (SNES) and mGBA (GBA):
//      touch launch from Home, frames/audio, 30 s performance measurement,
//      multi-touch D-pad+button through CDP Input.dispatchTouchEvent, pause
//      via touch MENU, resume via touch, fast-forward, save/load state,
//      rewind restore, reset, exit to Home
//   4. Android behaviors: back key pauses/closes, HOME background auto-pauses
//      and releases wake lock, Settings rows, airplane-mode offline relaunch
// Prereqs: adb forward tcp:9222 localabstract:chrome_devtools_remote,
//          adb reverse tcp:8060 tcp:8060, server serving build/web on 8060,
//          phone unlocked + awake. Writes build/screenshots/phone_*.png and
//          build/screenshots/phone_report.json (metrics used in docs).
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, connectPhone, waitPhone, sleep, evalSnap, canvasTap, touch,
	phoneScreenshot, adb, adbKey, adbTap, uiDump, findUiNode, currentFocus, phoneInfo,
	dismissPermissionDialogs, ensureLandscape, restoreAutoRotation
} from "./phone_lib.mjs";
import { Checks } from "./lib.mjs";

const PERF_MS = Number(process.env.MIMI_PHONE_PERF_MS || 30000);
const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const ROM_NAMES = ["synthetic_gb.gb", "nes_test.nes", "snes_test.sfc", "gba_test.gba"];
const SYSTEMS = [
	{ id: "gb", core: "Gambatte", system: "Game Boy", width: /^160x144/, buttons: ["a", "b", "down", "left", "pause", "right", "select", "start", "up"] },
	{ id: "gba", core: "mGBA", system: "Game Boy Advance", width: /^240x160/, buttons: ["a", "b", "down", "l", "left", "pause", "r", "right", "select", "start", "up"] },
	{ id: "nes", core: "Nestopia", system: "NES", width: /^(256x224|256x240|602x224|602x240)$/, buttons: ["a", "b", "down", "left", "pause", "right", "select", "start", "up"] },
	{ id: "snes", core: "Snes9x", system: "SNES", width: /^(256x224|512x224|512x448|256x239)$/, buttons: ["a", "b", "down", "l", "left", "pause", "r", "right", "select", "start", "up", "x", "y"] }
];

async function readDebugState(page) {
	return await page.evaluate(() => { try { return JSON.parse(window.MimiBridge.getDebugState()); } catch (e) { return null; } });
}

async function canvasPoint(page, cx, cy) {
	const info = await page.evaluate(() => {
		const st = JSON.parse(window.MimiBridge.getDebugState());
		const c = document.querySelector("canvas");
		const r = c.getBoundingClientRect();
		return { left: r.left, top: r.top, width: r.width, height: r.height, lw: st.viewport[0], lh: st.viewport[1], fit: st.fit_rect };
	});
	const sx = info.width / info.lw;
	const sy = info.height / info.lh;
	return { x: info.left + (info.fit.x + (cx / 480) * info.fit.w) * sx, y: info.top + (info.fit.y + (cy / 270) * info.fit.h) * sy };
}

async function tapCanvas(page, cdp, cx, cy, holdMs = 70) {
	return canvasTap(page, cdp, cx, cy, holdMs);
}

async function press(page, keys, waitMs = 120) {
	for (const k of keys) {
		await page.keyboard.press(k);
		await sleep(waitMs);
	}
}

function centerOf(rect) {
	return { x: rect.x + rect.w / 2, y: rect.y + rect.h / 2 };
}

function findButton(snap, id) {
	return (snap.ui.touchpad_buttons || []).find((b) => b.id === id);
}

// ---- real Android DocumentsUI import ---------------------------------------

async function waitPicker(timeoutMs = 15000) {
	const deadline = Date.now() + timeoutMs;
	while (Date.now() < deadline) {
		dismissPermissionDialogs();
		if (currentFocus().includes("documentsui")) return true;
		await sleep(300);
	}
	return false;
}

async function dumpUntil(pred, timeoutMs = 8000) {
	const deadline = Date.now() + timeoutMs;
	let nodes = [];
	while (Date.now() < deadline) {
		dismissPermissionDialogs();
		nodes = uiDump();
		if (pred(nodes)) return nodes;
		await sleep(300);
	}
	return nodes;
}

function hasFile(nodes, names) {
	return names.some((name) => nodes.some((n) => n.text === name));
}

// Import missing ROMs one file at a time through the real Android
// DocumentsUI picker. Single-tap selection in normal mode is reliable; the
// DocumentsUI landscape list shows only ~1 to 2 rows, so scroll until the
// target file row is fully visible between the chips and the breadcrumb.
async function importMissing(page, cdp, checks, names, report) {
	let lib = await page.evaluate(async () => JSON.parse(await window.MimiBridge.listRoms()).map((r) => r.name));
	const missing = names.filter((n) => !lib.includes(n));
	if (missing.length === 0) {
		checks.ok(true, "library already holds all four ROMs (imported in an earlier run)");
		return;
	}
	for (const name of missing) {
		let snap = await evalSnap(page);
		if (snap.screen !== "home") {
			await page.keyboard.press("Escape");
			snap = await waitPhone(page, (s) => s.screen === "home", 6000, "home before import");
			await sleep(300);
		}
		dismissPermissionDialogs();
		await sleep(250);
		const rect = snap.ui && snap.ui.add_button_rect;
		const cx = rect && rect.w ? rect.x + rect.w / 2 : 240;
		const cy = rect && rect.h ? rect.y + rect.h / 2 : 184;
		await tapCanvas(page, cdp, cx, cy, 80);
		const opened = await waitPicker(15000);
		checks.ok(opened, name + ": tapping AGREGAR JUEGOS opens the Android DocumentsUI picker");
		if (!opened) break;
		await sleep(1000);
		let nodes = uiDump();
		let target = null;
		for (let step = 0; step < 10; step++) {
			const inFolder = nodes.some((n) => names.some((nm) => n.text === nm));
			if (!inFolder) {
				const titleInFolder = nodes.some((n) => n.text === "MimiNano" && n.cy < 170);
				if (!titleInFolder) {
					if (!nodes.some((n) => n.text === "MimiNano")) {
						const roots = findUiNode(nodes, "Mostrar raíces");
						if (roots) { adbTap(roots.cx, roots.cy); await sleep(900); nodes = uiDump(); }
						const dl = findUiNode(nodes, "Descargas");
						if (dl) { adbTap(dl.cx, dl.cy); await sleep(1300); nodes = uiDump(); }
					}
					const folder = nodes.filter((n) => n.text === "MimiNano").sort((a, b) => a.cy - b.cy)[0];
					if (folder) { adbTap(folder.cx, folder.cy); await sleep(1400); nodes = uiDump(); }
				}
			}
			target = nodes.find((n) => n.text === name);
			if (target && target.cy >= 325 && target.cy <= 470) break;
			if (target && target.cy > 470) {
				// Slightly too low (under the breadcrumb): scroll a little.
				adb(["shell", "input", "swipe", "700", "460", "700", "390", "400"]);
			} else if (target && target.cy < 325) {
				// Scrolled past it: scroll back down one row.
				adb(["shell", "input", "swipe", "700", "360", "700", "450", "400"]);
			} else {
				// Not in the dump: scroll the list up toward later rows.
				adb(["shell", "input", "swipe", "700", "450", "700", "300", "500"]);
			}
			await sleep(750);
			nodes = uiDump();
			target = nodes.find((n) => n.text === name);
			if (target && target.cy >= 325 && target.cy <= 470) break;
		}
		if (!target) {
			checks.ok(false, name + ": file row visible in DocumentsUI");
			continue;
		}
		if (target.cy < 325 || target.cy > 470) {
			checks.ok(false, name + ": file row positioned inside the list viewport (cy=" + Math.round(target.cy) + ")");
			continue;
		}
		const before = lib.length;
		adbTap(target.cx, target.cy);
		const focusDeadline = Date.now() + 8000;
		while (Date.now() < focusDeadline && currentFocus().includes("documentsui")) await sleep(300);
		snap = await waitPhone(page, (s) => Number(s.library_count) > before, 25000, name + " imported");
		const status = JSON.parse(await page.evaluate(() => window.MimiBridge.getImportStatus()));
		report.import = status;
		checks.ok(Number(snap.library_count) === before + 1 && status.busy === false, name + ": imported via single-tap picker (library=" + snap.library_count + ")");
		lib = await page.evaluate(async () => JSON.parse(await window.MimiBridge.listRoms()).map((r) => r.name));
		await sleep(600);
	}
	phoneScreenshot(path.join(shotDir, "home_with_games.png"));
}

// ---- shared app actions ----------------------------------------------------

async function goHomeSystem(page, cdp, targetSystem) {
	// Make sure the Home app is on the SYSTEMS tab.
	let snap = await evalSnap(page);
	if (!snap.ui || snap.ui.tab !== 0) {
		await tapCanvas(page, cdp, 160, 11);
		snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0, 6000, "SYSTEMS tab");
	}
	for (let i = 0; i < 8; i++) {
		snap = await evalSnap(page);
		const ui = snap.ui || {};
		if (ui.system_name === targetSystem) return snap;
		if (!ui.system_count) {
			// No systems yet (empty library): nothing to select.
			await sleep(300);
			continue;
		}
		// Tap the left or right neighbour card slot (slot centers 144 / 336 at
		// canvas y=53). Falls back to the right slot if the index is unknown.
		const cur = Number(ui.system_index || 0);
		const count = Number(ui.system_count || 0);
		let x = 336;
		const names = ["Game Boy", "Game Boy Advance", "NES", "SNES"];
		const targetIdx = names.indexOf(targetSystem);
		if (names[0] === String(ui.system_name || "") || cur >= 0) {
			if (targetIdx >= 0 && targetIdx < cur) x = 144;
			else if (cur >= count - 1) x = 144;
		}
		await tapCanvas(page, cdp, x, 53);
		await sleep(450);
	}
	snap = await evalSnap(page);
	if (!snap.ui || snap.ui.system_name !== targetSystem) throw new Error("could not select system " + targetSystem + " (selected=" + (snap.ui && snap.ui.system_name) + ")");
	return snap;
}

async function pauseByTouch(page, cdp) {
	const snap = await evalSnap(page);
	const btn = findButton(snap, "pause");
	if (!btn) throw new Error("no touch pause button");
	const c = centerOf(btn);
	await tapCanvas(page, cdp, c.x, c.y, 70);
	return await waitPhone(page, (s) => s.panel === "pause" && s.paused === true, 6000, "pause overlay via touch MENU");
}

async function sampleFor(page, ms, stepMs = 500) {
	const samples = [];
	const t0 = Date.now();
	while (Date.now() - t0 < ms) {
		const s = await evalSnap(page);
		samples.push({ t: Date.now() - t0, frames: Number(s.frames_presented), worker: Number(s.emu_frames !== undefined ? s.emu_frames : s.worker_frames), audio: Number(s.audio_frames_pulled), dropped: Number(s.audio_dropped), ft: Number(s.frames_taken) });
		await sleep(stepMs);
	}
	const s = await evalSnap(page);
	samples.push({ t: Date.now() - t0, frames: Number(s.frames_presented), worker: Number(s.emu_frames !== undefined ? s.emu_frames : s.worker_frames), audio: Number(s.audio_frames_pulled), dropped: Number(s.audio_dropped), ft: Number(s.frames_taken) });
	const elapsed = Math.max(1, samples[samples.length - 1].t - samples[0].t) / 1000;
	const first = samples[0];
	const last = samples[samples.length - 1];
	let maxNoFrameMs = 0;
	let lastFrameT = first.t;
	let lastFrames = first.frames;
	for (const smp of samples) {
		if (smp.frames > lastFrames) { lastFrameT = smp.t; lastFrames = smp.frames; }
		else maxNoFrameMs = Math.max(maxNoFrameMs, smp.t - lastFrameT);
	}
	return {
		elapsed,
		workerFps: (last.worker - first.worker) / elapsed,
		presentedFps: (last.frames - first.frames) / elapsed,
		audioPulled: last.audio - first.audio,
		audioDropped: last.dropped,
		maxNoFrameMs,
		sampleCount: samples.length
	};
}

async function runSystem(page, cdp, entry, checks, report) {
	const id = entry.id;
	// Relaunch: bring up the SYSTEMS tab and pick the system card.
	let snap = await evalSnap(page);
	if (snap.screen !== "home") throw new Error("not on home for " + entry.system + " (screen=" + snap.screen + ")");
	await goHomeSystem(page, cdp, entry.system);
	await tapCanvas(page, cdp, 240, 144, 60);
	snap = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1, 45000, entry.system + " startup ready");
	checks.equal(snap.screen, "player", entry.core + ": game launches from Home by touch");
	checks.ok(String(snap.active_core).length > 0, entry.core + ": core reported (" + snap.active_core + ")");
	checks.ok(entry.width.test(String(snap.video_w) + "x" + String(snap.video_h)), entry.core + ": video geometry " + snap.video_w + "x" + snap.video_h);
	snap = await waitPhone(page, (s) => s.frames_presented >= 20 && s.audio_frames_pulled > 0 && s.ui && s.ui.touchpad_visible === true, 20000, entry.core + " frames+audio+touchpad");
	checks.ok(snap.frames_presented >= 20, entry.core + ": frames presented (" + snap.frames_presented + ")");
	checks.ok(snap.audio_frames_pulled > 0, entry.core + ": audio frames pulled (" + snap.audio_frames_pulled + ")");
	checks.equal(snap.ui.touchpad_system, entry.system, entry.core + ": touch gamepad system layout = " + entry.system);
	const ids = (snap.ui.touchpad_buttons || []).map((b) => b.id).sort();
	checks.equal(ids.join(","), entry.buttons.slice().sort().join(","), entry.core + ": touch button set (" + ids.join(",") + ")");
	checks.equal(snap.wake_lock_on, true, entry.core + ": screen wake lock requested while playing");
	phoneScreenshot(path.join(shotDir, "play_" + id + ".png"));

	// ---- performance measurement (normal speed) ---------------------------
	const perf = await sampleFor(page, PERF_MS, 500);
	report[id] = { core: entry.core, system: entry.system, geometry: snap.video_w + "x" + snap.video_h, perf };
	checks.ok(perf.workerFps >= 55, entry.core + ": worker " + perf.workerFps.toFixed(1) + " fps >= 55");
	checks.ok(perf.presentedFps >= 50, entry.core + ": presented " + perf.presentedFps.toFixed(1) + " fps >= 50");
	checks.ok(perf.audioDropped <= 5, entry.core + ": audio dropped frames low (" + perf.audioDropped + ")");
	checks.ok(perf.maxNoFrameMs <= 250, entry.core + ": no stall > 250 ms (max gap without new frame " + perf.maxNoFrameMs + " ms)");

	// ---- multi-touch gamepad input ----------------------------------------
	snap = await evalSnap(page);
	const right = centerOf(findButton(snap, "right"));
	const aBtn = centerOf(findButton(snap, "a"));
	const pRight = await canvasPoint(page, right.x, right.y);
	const pA = await canvasPoint(page, aBtn.x, aBtn.y);
	await touch(cdp, "touchStart", [{ x: pRight.x, y: pRight.y, id: 1 }]);
	await sleep(80);
	await touch(cdp, "touchStart", [{ x: pRight.x, y: pRight.y, id: 1 }, { x: pA.x, y: pA.y, id: 2 }]);
	await sleep(350);
	let held = await evalSnap(page);
	checks.ok((Number(held.input_mask) & (1 << 7)) !== 0, entry.core + ": D-pad right reaches the core (mask=" + held.input_mask + ")");
	checks.ok((Number(held.input_mask) & (1 << 8)) !== 0, entry.core + ": A reaches the core at the same time (multi-touch)");
	await touch(cdp, "touchEnd", []);
	await sleep(350);
	held = await evalSnap(page);
	checks.equal(Number(held.input_mask), 0, entry.core + ": releasing touches clears every core button");

	// ---- pause via touch MENU, frames stop, resume via touch -------------
	snap = await pauseByTouch(page, cdp);
	phoneScreenshot(path.join(shotDir, "pause_" + id + ".png"));
	const pf = Number(snap.frames_presented);
	await sleep(700);
	snap = await evalSnap(page);
	checks.ok(Number(snap.frames_presented) <= pf + 1, entry.core + ": frames stop while paused (" + pf + " -> " + snap.frames_presented + ")");
	checks.equal(snap.wake_lock_on, false, entry.core + ": wake lock released while paused");
	await sleep(250);
	await tapCanvas(page, cdp, 240, 27, 60); // Reanudar / Resume
	snap = await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, entry.core + " resumed via touch");
	checks.ok(snap.paused === false, entry.core + ": tapping Resume returns to play");
	await waitPhone(page, (s) => s.frames_presented >= pf + 5, 5000, entry.core + " frames after resume");

	// ---- fast forward ------------------------------------------------------
	// Toggling Fast forward in the pause menu keeps the menu open; tapping
	// Resume applies it (Player._update_fast_forward waits for the modal to
	// close). The row center is ~canvas y=154.
	await pauseByTouch(page, cdp);
	await sleep(300);
	await tapCanvas(page, cdp, 240, 154, 60); // Avance rápido / Fast forward
	await sleep(300);
	await tapCanvas(page, cdp, 240, 27, 60); // Reanudar applies it
	snap = await waitPhone(page, (s) => s.fast_forward === true && s.paused === false && s.panel === "", 6000, entry.core + " fast forward on");
	const ffPerf = await sampleFor(page, 2000, 250);
	checks.ok(ffPerf.workerFps >= 110, entry.core + ": fast forward runs faster (" + ffPerf.workerFps.toFixed(1) + " emulated fps)");
	// Opening the pause menu turns fast forward off; Resume continues at normal speed.
	await pauseByTouch(page, cdp);
	await waitPhone(page, (s) => s.fast_forward === false, 6000, entry.core + " fast forward stopped by pause");
	await sleep(300);
	await tapCanvas(page, cdp, 240, 27, 60);
	snap = await waitPhone(page, (s) => s.fast_forward === false && s.paused === false && s.panel === "", 6000, entry.core + " resume normal speed");
	checks.ok(snap.fast_forward === false, entry.core + ": pausing ends fast forward and Resume continues at normal speed");

	// ---- save state + load state ------------------------------------------
	await pauseByTouch(page, cdp);
	await sleep(300);
	await tapCanvas(page, cdp, 240, 52, 60); // Estados guardados / Save states
	await waitPhone(page, (s) => s.panel === "gallery", 6000, entry.core + " gallery");
	await sleep(300);
	if (id === "gb") phoneScreenshot(path.join(shotDir, "gallery_empty.png"));
	await tapCanvas(page, cdp, 136, 60, 60); // slot 1
	await sleep(250);
	await tapCanvas(page, cdp, 70, 207, 60); // Guardar / Save
	snap = await waitPhone(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true && s.pending_ops === 0, 10000, entry.core + " state saved");
	await sleep(600);
	snap = await evalSnap(page);
	checks.ok(snap.state_slots[0] === true && !snap.last_error, entry.core + ": save state slot 1 ok" + (snap.last_error ? " (" + snap.last_error + ")" : ""));
	if (id === "gb") phoneScreenshot(path.join(shotDir, "gallery_saved.png"));
	// Let the game change, then load the saved state back (occupied slot:
	// tap slot -> primary action asks confirmation -> tap Confirmar).
	await sleep(400);
	await tapCanvas(page, cdp, 136, 60, 60);
	let confirmOpened = false;
	for (let i = 0; i < 16; i++) {
		await sleep(150);
		const st = await evalSnap(page);
		if (st.ui && st.ui.gallery_confirm === true) { confirmOpened = true; break; }
	}
	checks.ok(confirmOpened, entry.core + ": loading an occupied slot asks for confirmation");
	await tapCanvas(page, cdp, 311, 176, 60); // Confirmar / Load
	await waitPhone(page, (s) => s.pending_ops === 0 && s.panel === "gallery", 10000, entry.core + " state loaded");
	await sleep(500);
	snap = await evalSnap(page);
	checks.ok(!snap.last_error, entry.core + ": load state ok" + (snap.last_error ? " (" + snap.last_error + ")" : ""));
	await tapCanvas(page, cdp, 410, 207, 60); // Atrás / Back
	await waitPhone(page, (s) => s.panel === "pause", 6000, entry.core + " back to pause from gallery");
	await sleep(300);
	await tapCanvas(page, cdp, 240, 27, 60); // Resume
	await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, entry.core + " resumed after load");

	// ---- rewind timeline + restore ----------------------------------------
	snap = await waitPhone(page, (s) => Number(s.rewind_entries) >= 3, 20000, entry.core + " rewind entries");
	checks.ok(Number(snap.rewind_entries) >= 3, entry.core + ": rewind keyframes captured (" + snap.rewind_entries + ")");
	await pauseByTouch(page, cdp);
	await sleep(300);
	await tapCanvas(page, cdp, 240, 77, 60); // Rebobinar / Rewind
	await waitPhone(page, (s) => s.panel === "rewind", 8000, entry.core + " rewind carousel");
	await sleep(500);
	if (id === "gb") phoneScreenshot(path.join(shotDir, "rewind.png"));
	await press(page, ["ArrowLeft", "ArrowLeft"], 180);
	await page.keyboard.press("Enter");
	snap = await waitPhone(page, (s) => s.paused === false && s.panel === "", 10000, entry.core + " rewind restored");
	checks.ok(snap.paused === false && !snap.last_error, entry.core + ": rewind restore resumes without error" + (snap.last_error ? " (" + snap.last_error + ")" : ""));
	await sleep(500);

	// ---- reset -------------------------------------------------------------
	await pauseByTouch(page, cdp);
	await sleep(300);
	await tapCanvas(page, cdp, 240, 178, 60); // Reiniciar / Reset
	let resetConfirm = false;
	try {
		const rs = await waitPhone(page, (s) => s.panel === "confirm", 4000, entry.core + " reset confirmation modal");
		resetConfirm = rs.panel === "confirm";
	} catch (e) {
		resetConfirm = false;
	}
	checks.ok(resetConfirm, entry.core + ": reset asks for confirmation");
	await tapCanvas(page, cdp, 311, 176, 60); // Confirmar
	await waitPhone(page, (s) => s.panel === "pause" && s.pending_ops === 0, 8000, entry.core + " reset done");
	await sleep(500);
	snap = await evalSnap(page);
	checks.ok(!snap.last_error, entry.core + ": reset completes without error");
	await tapCanvas(page, cdp, 240, 27, 60);
	await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, entry.core + " resumed after reset");

	// ---- exit to Home ------------------------------------------------------
	await pauseByTouch(page, cdp);
	await sleep(300);
	await tapCanvas(page, cdp, 240, 203, 60); // Salir / Exit
	snap = await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 10000, entry.core + " exit to Home");
	checks.ok(snap.screen === "home" && snap.has_session === false && snap.frames_presented === 0 && snap.worker_frames === 0, entry.core + ": exit returns Home cleanly with no stale session");
	checks.equal(snap.wake_lock_on, false, entry.core + ": wake lock released at Home");
	await sleep(400);
}

async function main() {
	const checks = new Checks("phone_matrix");
	const report = { device: {}, systems: {}, checks: {}, notes: [] };
	fs.mkdirSync(shotDir, { recursive: true });
	const { browser, page, cdp } = await connectPhone();
	try {
		report.device = phoneInfo();
		console.log("  device:", JSON.stringify(report.device));
		// Make sure a previous interrupted run did not leave airplane mode on
		// or the phone rotated to portrait.
		try { adb(["shell", "cmd", "connectivity", "airplane-mode", "disable"]); } catch (e) { /* ignore */ }
		ensureLandscape();
		await sleep(1600);
		// Files pushed with adb are not in Android's MediaStore until scanned;
		// DocumentsUI's Downloads view only lists indexed files.
		for (const name of ROM_NAMES) {
			try { adb(["shell", "content", "call", "--uri", "content://media", "--method", "scan_file", "--arg", "/sdcard/Download/MimiNano/" + name]); } catch (e) { /* ignore */ }
		}
		await sleep(1200);
		dismissPermissionDialogs();
		// ---- clean start ---------------------------------------------------
		await page.evaluate(async () => {
			try { for (const r of await navigator.serviceWorker.getRegistrations()) await r.unregister(); } catch (e) { /* ignore */ }
			try { for (const k of await caches.keys()) await caches.delete(k); } catch (e) { /* ignore */ }
			try {
				for (const d of await indexedDB.databases()) {
					if (d.name) await new Promise((res) => { const r = indexedDB.deleteDatabase(d.name); r.onsuccess = r.onerror = r.onblocked = () => res(); });
				}
			} catch (e) { /* ignore */ }
		});
		for (const p of browser.contexts()[0].pages()) {
			if (p !== page && p.url().includes("localhost:8060")) await p.close().catch(() => {});
		}
		await page.goto("http://localhost:8060/?mimi_test=1&mimi_debug=1", { waitUntil: "load", timeout: 120000 });
		let snap = await waitPhone(page, (s) => s.screen === "home", 90000, "clean boot");
		// One more reload so the freshly installed service worker controls the page.
		await sleep(1200);
		await page.reload({ waitUntil: "load" });
		snap = await waitPhone(page, (s) => s.screen === "home" && s.offline_ready === true, 90000, "reload after clean");
		const swCtl = await page.evaluate(() => !!navigator.serviceWorker.controller);
		const ds = await readDebugState(page);
		report.notes.push({ viewportCss: snap.viewport, fitRectLogical: ds.fit_rect, godotViewport: ds.viewport, dpr: snap.dpr, swControlled: swCtl });
		console.log("  viewport css:", JSON.stringify(snap.viewport), "godot logical:", JSON.stringify(ds.viewport), "fit:", JSON.stringify(ds.fit_rect), "dpr:", snap.dpr, "swControlled:", swCtl);
		checks.equal(snap.locale, "es_MX", "phone locale (es_MX system) resolves to es_MX copy");
		checks.equal(snap.touch_controls, "auto", "touch controls default to auto");
		await sleep(400);
		phoneScreenshot(path.join(shotDir, "home_empty.png"));

		// ---- import through the real Android file picker -------------------
		await importMissing(page, cdp, checks, ROM_NAMES, report);
		snap = await waitPhone(page, (s) => Number(s.library_count) >= 4, 30000, "four ROMs imported");
		const status = JSON.parse(await page.evaluate(() => window.MimiBridge.getImportStatus()));
		report.import = status;
		checks.equal(Number(snap.library_count), 4, "all four ROMs imported into the library (" + snap.library_count + ")");
		checks.ok(status.busy === false, "import finished (busy=false)");
		await sleep(800);
		// Verify classification on the phone.
		snap = await evalSnap(page);
		checks.equal(Number(snap.library_count), 4, "library holds four games before the matrix");
		const libInfo = await page.evaluate(async () => JSON.parse(await window.MimiBridge.listRoms()).map((r) => ({ name: r.name, system: r.system, core: r.core })));
		console.log("  library:", JSON.stringify(libInfo));
		const classified = libInfo.every((r) => r.core && r.core.length > 0);
		checks.ok(classified, "every imported ROM classified to a core on the phone");

		// ---- per-system matrix ---------------------------------------------
		for (const entry of SYSTEMS) {
			try {
				await runSystem(page, cdp, entry, checks, report.systems);
			} catch (err) {
				checks.ok(false, entry.core + " failed: " + (err && err.message ? err.message : String(err)));
				try { console.log("    last snapshot: " + JSON.stringify(await evalSnap(page)).slice(0, 600)); } catch (e) { /* ignore */ }
				// Recover to a clean Home state for the next core by reloading
				// the page (IDBFS + IndexedDB keep the library and saves).
				try {
					await page.reload({ waitUntil: "load", timeout: 90000 });
					await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 90000, "home after reload recovery");
					await sleep(800);
					console.log("  recovered to Home by reload");
				} catch (e) {
					console.log("  recovery reload failed: " + (e && e.message ? e.message : String(e)));
				}
			}
		}

		// ---- Android behaviors (GB) ----------------------------------------
		// Launch Game Boy again through the SYSTEMS tab.
		try {
			await waitPhone(page, (s) => s.screen === "home", 6000, "home before android checks");
			await goHomeSystem(page, cdp, "Game Boy");
			await tapCanvas(page, cdp, 240, 144, 60);
			let snap2 = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "GB relaunch for android checks");
			await waitPhone(page, (s) => s.frames_presented >= 20 && s.ui && s.ui.touchpad_visible === true, 12000, "GB frames for android checks");

			// Android system BACK key while playing -> pause; again -> resume.
			adbKey(4);
			try {
				snap2 = await waitPhone(page, (s) => s.panel === "pause" && s.paused === true, 5000, "system back pauses game");
				checks.ok(snap2.paused === true && snap2.panel === "pause", "Android back key pauses an active game");
				await sleep(400);
				adbKey(4);
				snap2 = await waitPhone(page, (s) => s.paused === false && s.panel === "", 5000, "second system back closes pause");
				checks.ok(snap2.paused === false && snap2.panel === "", "Android back key closes the pause menu and resumes");
			} catch (err) {
				checks.ok(false, "Android back key handling: " + (err && err.message ? err.message : String(err)));
				// recover: resume if paused
				const cur = await evalSnap(page);
				if (cur.paused && cur.panel === "pause") { await sleep(350); await tapCanvas(page, cdp, 240, 27, 60); await sleep(400); }
			}

			// HOME key: Chrome Android with a DevTools debugger attached keeps
			// document.hidden=false and fires no visibilitychange while the activity
			// is backgrounded, but rendering stops. The frame-gap detector in
			// App._process (plus the JS visibilitychange handler when no debugger is
			// attached) must pause the game and open the pause menu on return.
			await waitPhone(page, (s) => s.paused === false && s.panel === "", 5000, "playing before HOME");
			ensureLandscape();
			await sleep(1000);
			adbKey(3); // KEYCODE_HOME
			await sleep(1400);
			const bg0 = await evalSnap(page);
			await sleep(400);
			const bg1 = await evalSnap(page);
			checks.ok(Number(bg1.frames_presented) <= Number(bg0.frames_presented) + 2, "rendering stops while the app is backgrounded (frames " + bg0.frames_presented + " -> " + bg1.frames_presented + ")");
			// Bring Chrome back to the foreground (same task, no reload).
			adb(["shell", "am", "start", "-n", "com.android.chrome/com.google.android.apps.chrome.Main", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER"]);
			await sleep(1500);
			ensureLandscape();
			const focusBack = currentFocus();
			let backSnap = null;
			try {
				backSnap = await waitPhone(page, (s) => s.panel === "pause" && s.paused === true, 9000, "return auto-pause + pause overlay");
				checks.ok(backSnap.paused === true && backSnap.panel === "pause", "returning to the app auto-pauses with the pause menu open (" + focusBack + ")");
				checks.equal(backSnap.wake_lock_on, false, "wake lock is released while paused after returning");
			} catch (err) {
				checks.ok(false, "return to foreground: " + (err && err.message ? err.message : String(err)) + " focus=" + focusBack);
				try { console.log("    snapshot: " + JSON.stringify(await evalSnap(page)).slice(0, 400)); } catch (e) { /* ignore */ }
			}
			dismissPermissionDialogs();
			await sleep(200);
			// Resume by touch, then leave Home.
			try {
				await sleep(400);
				await tapCanvas(page, cdp, 240, 27, 60);
				await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, "resume after foreground");
				await sleep(600);
				// Exit via pause menu touch.
				await pauseByTouch(page, cdp);
				await sleep(300);
				await tapCanvas(page, cdp, 240, 203, 60);
				await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 10000, "home after android checks");
				checks.ok(true, "pause -> Exit returns Home after the background/resume cycle");
			} catch (err) {
				checks.ok(false, "resume/exit after foreground: " + (err && err.message ? err.message : String(err)));
			}

			// ---- Settings on the phone -------------------------------------
			try {
				await sleep(500);
				// Settings tab at canvas (437, 11) / keyboard 'v'.
				await tapCanvas(page, cdp, 437, 11, 60);
				await sleep(900);
				let sset = await evalSnap(page);
				if (sset.screen !== "settings") { await page.keyboard.press("v"); sset = await waitPhone(page, (s) => s.screen === "settings", 6000, "settings via key"); }
				checks.equal(sset.screen, "settings", "Settings opens on the phone (AJUSTES tab)");
				checks.ok(sset.ui && sset.ui.focus_id === "language", "Settings focuses LANGUAGE on entry");
				checks.equal(sset.ui.install_visible, true, "INSTALL APP row is visible in the browser");
				checks.equal(sset.ui.update_visible, false, "UPDATE APP row is hidden without a waiting update");
				phoneScreenshot(path.join(shotDir, "settings_top.png"));
				// Toggle language (Enter via CDP keyboard) to the other locale and back.
				const loc0 = sset.locale;
				await page.keyboard.press("Enter");
				await sleep(350);
				const l1 = await waitPhone(page, (s) => s.locale !== loc0, 5000, "language switched");
				await page.keyboard.press("Enter");
				await sleep(350);
				const l2 = await waitPhone(page, (s) => s.locale === loc0, 5000, "language cycled back");
				checks.ok(l1.locale !== loc0 && l2.locale === loc0, "LANGUAGE row switches " + loc0 + " -> " + l1.locale + " -> " + l2.locale + " live");
				await sleep(300);
				// Scroll to the bottom rows with Down presses and capture.
				await press(page, Array(17).fill("ArrowDown"), 60);
				await sleep(400);
				phoneScreenshot(path.join(shotDir, "settings_bottom.png"));
				const bottom = await evalSnap(page);
				report.notes.push({ settings_bottom_focus: bottom.ui && bottom.ui.focus_id });
				await page.keyboard.press("Escape");
				await waitPhone(page, (s) => s.screen === "home", 6000, "back home from settings");
				checks.ok(true, "Settings closes back to Home");
			} catch (err) {
				checks.ok(false, "settings flow: " + (err && err.message ? err.message : String(err)));
			}
		} catch (err) {
			checks.ok(false, "android checks failed: " + (err && err.message ? err.message : String(err)));
		}

		// ---- airplane mode (offline) ---------------------------------------
		try {
			adb(["shell", "cmd", "connectivity", "airplane-mode", "enable"]);
			await sleep(2500);
			await page.reload({ waitUntil: "load", timeout: 90000 }).catch(() => {});
			const off = await waitPhone(page, (s) => s.screen === "home", 90000, "offline boot");
			checks.ok(off.screen === "home" && Number(off.library_count) === 4, "airplane-mode reload boots from the service worker cache with all 4 games (" + off.library_count + ")");
			checks.equal(off.online, false, "browser reports offline during the airplane-mode check");
			// Launch a game fully offline and run frames.
			await goHomeSystem(page, cdp, "Game Boy");
			await tapCanvas(page, cdp, 240, 144, 60);
			const offPlay = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 20, 40000, "offline launch + frames");
			checks.ok(offPlay.frames_presented >= 20 && offPlay.audio_frames_pulled > 0, "a game imports from IndexedDB and plays offline (frames=" + offPlay.frames_presented + ", audio=" + offPlay.audio_frames_pulled + ")");
			await pauseByTouch(page, cdp);
			await sleep(300);
			await tapCanvas(page, cdp, 240, 203, 60);
			await waitPhone(page, (s) => s.screen === "home", 10000, "home after offline play");
		} catch (err) {
			checks.ok(false, "offline check failed: " + (err && err.message ? err.message : String(err)));
		} finally {
			try { adb(["shell", "cmd", "connectivity", "airplane-mode", "disable"]); } catch (e) { /* ignore */ }
			await sleep(1500);
		}
		const dsFinal = await readDebugState(page);
		report.notes.push({ final_screen: dsFinal && dsFinal.screen, online: true });
		report.checks = { run: false };
		try { restoreAutoRotation(); } catch (e) { /* ignore */ }
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await evalSnap(page)).slice(0, 700)); } catch (e) { /* ignore */ }
	} finally {
		try { fs.writeFileSync(path.join(shotDir, "phone_report.json"), JSON.stringify(report, null, 2)); } catch (e) { /* ignore */ }
		await browser.close().catch(() => {});
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
