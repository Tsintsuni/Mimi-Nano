#!/usr/bin/env node
// Real-phone (moto g34) battery/wakeup check for the Follow-up 38 worker
// scheduling: while a game plays the worker ticks track frame deadlines and
// log polling runs at ~2 Hz; while paused (Android back key) the worker timer
// counters stop completely. Also samples Chrome CPU% and battery level.
// Usage: adb reverse tcp:8060 tcp:8060; adb forward tcp:9222
//        localabstract:chrome_devtools_remote; node tests/e2e/phone_battery.mjs
import fs from "node:fs";
import path from "node:path";
import { spawn } from "node:child_process";
import {
	projectRoot, ADB, PHONE_URL, adb, connectPhone, freshLoadPhone, evalSnap, waitPhone, sleep,
	tapRect, findRect, ensureLandscape, restoreAutoRotation, adbKey, dismissPermissionDialogs
} from "./phone_lib.mjs";

function startServer(port) {
	const child = spawn(process.execPath, [path.join(projectRoot, "scripts", "serve.mjs"), String(port), path.join(projectRoot, "build", "web")], { stdio: "ignore" });
	return child;
}

function chromeCpu() {
	try {
		// Two samples: the first is the average since process start, the second
		// (-d 1) is the instantaneous CPU% over the last second.
		const out = adb(["shell", "top", "-b", "-n", "2", "-d", "1", "-o", "PID,%CPU,NAME"]);
		const samples = out.split(/Tasks:/);
		const last = samples[samples.length - 1] || "";
		let total = 0;
		const procs = [];
		for (const line of last.split(/\r?\n/)) {
			const m = line.trim().match(/^(\d+)\s+([0-9.]+)\s+(\S+)$/);
			if (!m) continue;
			if (/com\.android\.chrome|chrome_zygote|NativeOnlySandboxed/.test(m[3])) {
				const cpu = parseFloat(m[2]);
				if (cpu > 0) { total += cpu; procs.push(m[3].replace("com.android.chrome:", "") + "=" + m[2]); }
			}
		}
		return { total: Math.round(total * 10) / 10, procs };
	} catch (err) {
		return { total: null, procs: [String(err)] };
	}
}

function batteryLevel() {
	try {
		const out = adb(["shell", "dumpsys", "battery"]);
		const m = out.match(/level:\s*(\d+)/);
		return m ? Number(m[1]) : null;
	} catch (err) {
		return null;
	}
}

let passed = 0;
let failed = 0;
function check(cond, label) {
	if (cond) { passed++; console.log("  ok " + label); }
	else { failed++; console.log("  FAIL " + label); }
}

async function main() {
	const port = 8060;
	const server = startServer(port);
	await sleep(1200);
	try {
		adb(["reverse", "tcp:8060", "tcp:8060"]);
		adb(["forward", "tcp:9222", "localabstract:chrome_devtools_remote"]);
		ensureLandscape();
		const { page, cdp } = await connectPhone();
		// Wipe only the local test origin so the run is deterministic.
		try {
			const origin = new URL(PHONE_URL).origin;
			await cdp.send("Storage.clearDataForOrigin", { origin, storageTypes: "all" });
		} catch (err) { console.log("  note: clearDataForOrigin failed: " + err); }
		await freshLoadPhone(page, PHONE_URL + "/?mimi_test=1");
		await disableAnimationsOffIfNeeded();
		dismissPermissionDialogs();
		let snap = await waitPhone(page, (s) => s.screen === "home" && s.library_ready === true, 60000, "home ready");
		console.log("  device viewport " + JSON.stringify(snap.viewport) + " orientation=" + snap.ui_orientation + " dpr=" + snap.dpr);

		const rtcRom = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb_rtc.gb")).toString("base64");
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Phone Battery Clock.gb"); }, rtcRom);
		await waitPhone(page, (s) => s.library_count === 1, 15000, "seeded RTC GB");

		// ---- Home idle: on-demand UI redraws stop (Follow-up 39) -----------
		await sleep(2400); // selection sweep + layout settle
		const h1 = await evalSnap(page);
		const homeCpu = chromeCpu();
		await sleep(2200);
		const h2 = await evalSnap(page);
		const homeUi = Number(h2.ui_once_count) - Number(h1.ui_once_count);
		console.log("  home idle/2.2s: ui_once=" + homeUi + " continuous=" + h2.ui_continuous + " continuous_frames=" + (Number(h2.ui_continuous_frames) - Number(h1.ui_continuous_frames)) + " chromeCpu%=" + homeCpu.total + " (" + homeCpu.procs.slice(0, 3).join(",") + ")");
		check(h2.ui_continuous === false && homeUi <= 2, "Home idle stops repainting the UI on the phone (delta=" + homeUi + ", clock tolerance)");
		check(Number(h2.ui_continuous_frames) - Number(h1.ui_continuous_frames) === 0, "Home runs no continuous UI frames while idle on the phone");

		// Home -> SYSTEMS -> Game Boy -> the single game tile.
		snap = await evalSnap(page);
		if (snap.ui.tab !== 0) {
			await tapRect(page, cdp, snap.ui.tab_rects[0]);
			snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0 && s.ui.system_rects && s.ui.system_rects.length > 0, 6000, "systems tab");
		}
		const gbIndex = (snap.ui.systems || []).indexOf("Game Boy");
		const gbChip = (snap.ui.system_rects || []).find((r) => r.index === gbIndex) || (snap.ui.system_rects || [])[0];
		if (gbChip) {
			await tapRect(page, cdp, gbChip);
			await sleep(350);
		}
		snap = await waitPhone(page, (s) => s.ui && s.ui.game_rects && s.ui.game_rects.length === 1, 6000, "GB grid");
		if (!snap.ui.focus_games) {
			// Tapping the system chip already focused the grid on the phone; if not, tap the tile.
		}
		await tapRect(page, cdp, snap.ui.game_rects[0]);
		// A resume sheet should not appear for a fresh profile; handle it if it does.
		await sleep(400);
		snap = await evalSnap(page);
		if (snap && snap.ui && snap.ui.resume_sheet_open) {
			await tapRect(page, cdp, snap.ui.resume_sheet_buttons.continue);
		}
		snap = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 20, 60000, "game running");
		console.log("  playing: audio_mode=" + snap.audio_mode + " pipeline_ms=" + snap.audio_pipeline_ms + " video_delay_ms=" + snap.video_delay_ms);

		// ---- Playing: sample worker wakeups for 3 s ------------------------
		const r1 = await evalSnap(page);
		const cpu1 = chromeCpu();
		await sleep(3000);
		const r2 = await evalSnap(page);
		const ticks = Number(r2.worker_tick_count) - Number(r1.worker_tick_count);
		const frames = Number(r2.frames_presented) - Number(r1.frames_presented);
		const logPolls = Number(r2.worker_log_poll_count) - Number(r1.worker_log_poll_count);
		const emu = Number(r2.emu_frames) - Number(r1.emu_frames);
		console.log("  playing/3s: ticks=" + ticks + " frames=" + frames + " emu=" + emu + " logPolls=" + logPolls + " chromeCpu%=" + cpu1.total + " (" + cpu1.procs.slice(0, 4).join(",") + ")");
		check(frames >= 100, "frames presented while playing (" + frames + " in 3 s)");
		check(ticks > 0 && ticks <= frames * 3 + 20, "worker ticks track the frame deadline, not a ~1000/s poll (" + ticks + " ticks for " + frames + " frames)");
		check(logPolls >= 2 && logPolls <= 10, "log polling at ~2-3 Hz while playing (" + logPolls + " in 3 s)");
		const playUi = Number(r2.ui_once_count) - Number(r1.ui_once_count);
		console.log("  playing UI/3s: ui_once=" + playUi + " continuous=" + r2.ui_continuous + " ui_update_mode=" + r2.ui_update_mode);
		check(r2.ui_continuous === false && playUi <= 3, "play UI is request-driven on the phone (ui_once delta=" + playUi + ")");

		// After the onboarding hint expires (360 frames) gameplay UI is static.
		await sleep(4000);
		const g1 = await evalSnap(page);
		const gCpu = chromeCpu();
		await sleep(2500);
		const g2 = await evalSnap(page);
		const idleUi = Number(g2.ui_once_count) - Number(g1.ui_once_count);
		console.log("  playing idle/2.5s: ui_once=" + idleUi + " continuous=" + g2.ui_continuous + " ui_update_mode=" + g2.ui_update_mode + " chromeCpu%=" + gCpu.total + " (" + gCpu.procs.slice(0, 4).join(",") + ")");
		check(g2.ui_continuous === false && Number(g2.ui_update_mode) === 0, "gameplay UI SubViewport is UPDATE_DISABLED while playing on the phone");
		check(idleUi <= 1, "gameplay does not repaint the UI while idle on the phone (delta=" + idleUi + ")");

		// ---- Paused via Android back: worker must sleep --------------------
		adbKey(4); // system back pauses the game
		snap = await waitPhone(page, (s) => s.paused === true && s.panel === "pause", 8000, "paused via back key");
		await sleep(700); // let in-flight stats settle
		const p1 = await evalSnap(page);
		const cpuP1 = chromeCpu();
		await sleep(3000);
		const p2 = await evalSnap(page);
		const pTicks = Number(p2.worker_tick_count) - Number(p1.worker_tick_count);
		const pLogs = Number(p2.worker_log_poll_count) - Number(p1.worker_log_poll_count);
		const pFrames = Number(p2.frames_presented) - Number(p1.frames_presented);
		const cpuP2 = chromeCpu();
		const level = batteryLevel();
		console.log("  paused/3s: ticks=" + pTicks + " logPolls=" + pLogs + " frames=" + pFrames + " chromeCpu%=" + cpuP2.total + " (" + cpuP2.procs.slice(0, 4).join(",") + ") battery=" + level + "%");
		check(pTicks === 0, "worker frame-timer ticks stop completely while paused (" + pTicks + " in 3 s)");
		check(pLogs === 0, "worker log polling stops while paused (" + pLogs + " in 3 s)");
		check(pFrames <= 1, "no frames presented while paused (" + pFrames + ")");
		const pauseUi = Number(p2.ui_once_count) - Number(p1.ui_once_count);
		const pauseContinuous = Number(p2.ui_continuous_frames) - Number(p1.ui_continuous_frames);
		console.log("  paused UI/3s: ui_once=" + pauseUi + " continuous=" + p2.ui_continuous + " continuous_frames=" + pauseContinuous + " ui_update_mode=" + p2.ui_update_mode + " chromeCpu%=" + cpuP2.total + " (" + cpuP2.procs.slice(0, 4).join(",") + ")");
		check(pauseUi === 0 && pauseContinuous === 0 && p2.ui_continuous === false, "paused UI does not repaint or run continuous frames on the phone (" + pauseUi + "/" + pauseContinuous + ")");
		check(Number(p2.ui_update_mode) === 0, "paused UI SubViewport is UPDATE_DISABLED on the phone");
		if (cpuP2.total !== null && gCpu.total !== null) {
			console.log("  CPU comparison: playing=" + gCpu.total + "% paused=" + cpuP2.total + "%");
		}

		// ---- Resume: worker wakes up again --------------------------------
		adbKey(4);
		await waitPhone(page, (s) => s.paused === false && s.panel === "", 8000, "resumed via back key");
		await sleep(600);
		const u1 = await evalSnap(page);
		await sleep(2500);
		const u2 = await evalSnap(page);
		const uTicks = Number(u2.worker_tick_count) - Number(u1.worker_tick_count);
		const uFrames = Number(u2.frames_presented) - Number(u1.frames_presented);
		console.log("  resumed/2.5s: ticks=" + uTicks + " frames=" + uFrames);
		check(uTicks > 0 && uFrames >= 40, "worker wakes up and runs again after resume (" + uTicks + " ticks, " + uFrames + " frames)");

		// ---- Quick resume + RTC check on device ----------------------------
		// Pause again, exit via the Android back/EXIT path: use the pause menu Exit row (touch).
		adbKey(4);
		await waitPhone(page, (s) => s.paused === true && s.panel === "pause", 8000, "paused for exit");
		await sleep(350);
		snap = await evalSnap(page);
		const exitBtn = findRect(snap.ui.pause_buttons, (r) => r.id === "exit");
		if (exitBtn) await tapRect(page, cdp, exitBtn);
		snap = await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 12000, "home after exit");
		check(Number(snap.resume_files) >= 1, "phone quick-resume snapshot written on exit (" + snap.resume_files + ")");
		// Tap the tile again -> resume sheet -> Continue.
		snap = await evalSnap(page);
		const tile = (snap.ui.game_rects || []).find((r) => r.selected) || (snap.ui.game_rects || [])[0];
		if (tile) await tapRect(page, cdp, tile);
		snap = await waitPhone(page, (s) => s.ui && s.ui.resume_sheet_open === true, 6000, "resume sheet on phone");
		check(snap.ui.resume_sheet_buttons && snap.ui.resume_sheet_buttons.continue && snap.ui.resume_sheet_buttons.continue.h >= 44, "resume sheet Continue button is a real touch target (" + JSON.stringify(snap.ui.resume_sheet_buttons && snap.ui.resume_sheet_buttons.continue) + ")");
		await sleep(350);
		await tapRect(page, cdp, snap.ui.resume_sheet_buttons.continue);
		snap = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.ui && s.ui.resume_loaded === true, 60000, "quick resume loaded on phone");
		check(snap.ui.resume_loaded === true, "Continue loads the quick-resume snapshot on the phone");

		// ---- es_MX core options labels in the live panel ------------------
		await sleep(400);
		adbKey(4); // pause
		await waitPhone(page, (s) => s.paused === true && s.panel === "pause", 8000, "paused for options");
		await sleep(350);
		snap = await evalSnap(page);
		const coreBtn = findRect(snap.ui.pause_buttons, (r) => r.id === "core_settings");
		if (coreBtn) await tapRect(page, cdp, coreBtn);
		snap = await waitPhone(page, (s) => s.panel === "core_options" && s.ui && s.ui.core_options_scope, 8000, "core options on phone");
		check(snap.locale === "es_MX" && snap.ui.core_options_first_label === "Colorización GB", "phone live core options show es_MX labels (" + snap.ui.core_options_first_label + ")");
		check(snap.ui.core_options_scope === "global" && snap.ui.core_options_scope_rect && snap.ui.core_options_scope_rect.w > 0, "phone scope row (Global / Este juego) is rendered");
		adbKey(4); // close panel
		await sleep(300);
		adbKey(4); // resume
	} finally {
		try { restoreAutoRotation(); } catch (err) { /* ignore */ }
		try { server.kill(); } catch (err) { /* ignore */ }
	}
	console.log("[phone_battery] " + passed + " passed, " + failed + " failed");
	process.exit(failed === 0 ? 0 : 1);
}

async function disableAnimationsOffIfNeeded() {
	try {
		adb(["shell", "settings", "put", "global", "window_animation_scale", "0"]);
		adb(["shell", "settings", "put", "global", "transition_animation_scale", "0"]);
	} catch (err) { /* ignore */ }
}

main().catch((err) => {
	console.error("FAIL phone_battery: " + (err && err.stack ? err.stack : String(err)));
	try { restoreAutoRotation(); } catch (e) { /* ignore */ }
	process.exit(1);
});
