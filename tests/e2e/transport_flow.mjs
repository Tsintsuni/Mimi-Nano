#!/usr/bin/env node
// Player transport controls + low-latency audio sync (desktop mobile emulation):
// REWIND and FAST FORWARD sit in a separated top dock (hard to hit by mistake),
// activate only while held, fast-forward runs ~4x and mutes audio, rewind scrubs
// backwards through keyframes and resumes from the restored point; audio
// scheduling keeps pipeline latency near the target with no underruns/drops.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, uiPoint
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8089);
const SHOTS = path.join(projectRoot, "build", "screenshots", "responsive");

function roughDist(a, b) {
	const dx = Math.max(0, Math.max(a.x - (b.x + b.w), b.x - (a.x + a.w)));
	const dy = Math.max(0, Math.max(a.y - (b.y + b.h), b.y - (a.y + a.h)));
	return Math.hypot(dx, dy);
}

async function main() {
	const checks = new Checks("transport_flow");
	fs.mkdirSync(SHOTS, { recursive: true });
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	let page = null;
	try {
		const context = await newContext(browser, { width: 411, height: 914, mobile: true, deviceScaleFactor: 1.75 });
		page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		const cdp = await context.newCDPSession(page);
		const gb = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb")).toString("base64");
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 60000);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Transport GB.gb"); }, gb);
		let snap = await waitForSnapshot(page, (s) => s.library_count === 1 && s.ui && s.ui.tab_rects, 15000, "seeded");
		// SYSTEMS tab -> only Game Boy system chip -> first game.
		await tapRect(page, cdp, snap.ui.tab_rects[0]);
		snap = await waitForSnapshot(page, (s) => s.ui && s.ui.tab === 0 && s.ui.game_rects && s.ui.game_rects.length > 0, 6000, "systems grid");
		await tapRect(page, cdp, snap.ui.game_rects[0]);
		snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 20 && s.ui && s.ui.touchpad_visible === true, 45000, "player ready");
		await sleep(500);

		// ---- Transport dock geometry ----------------------------------------
		const buttons = snap.ui.touchpad_buttons || [];
		const byId = (id) => buttons.find((b) => b.id === id) || null;
		const rw = byId("rewind"), ff = byId("fast_forward"), pause = byId("pause");
		checks.ok(!!rw && !!ff && !!pause, "player touch deck exposes Rebobinar, Menú and Avance rápido");
		checks.ok([rw, ff, pause].every((b) => b.w >= 48 && b.h >= 48), "transport buttons are >= 48x48 touch targets");
		checks.ok(rw.x < pause.x && pause.x < ff.x, "transport order is Rebobinar | Menú | Avance rápido");
		checks.ok(Math.abs(pause.x + pause.w / 2 - 411 / 2) <= 4, "Menú stays centered in the transport dock");
		const dpad = ["up", "down", "left", "right"].map(byId).filter(Boolean);
		const face = ["a", "b"].map(byId).filter(Boolean);
		const gameplay = [...dpad, ...face];
		const minGap = Math.min(...[rw, ff, pause].map((t) => Math.min(...gameplay.map((g) => roughDist(t, g)))));
		checks.ok(minGap >= 36, "transport dock is separated from D-pad/face clusters by >= 36px (" + minGap.toFixed(0) + "px)");
		checks.ok([rw, ff, pause].every((t) => gameplay.every((g) => roughDist(t, g) > 0)), "transport buttons never overlap gameplay controls");
		// Portrait: every transport button must be below the rendered video band,
		// and its layout rebuild must have requested a UI repaint (idle gameplay
		// SubViewport is UPDATE_DISABLED; without this the drawn pad can stay at
		// the stale 4:3 fallback positions and overlap the picture).
		const vband = snap.video_rect || {};
		checks.ok([rw, ff, pause].every((t) => t.y >= (vband.y || 0) + (vband.h || 0)), "portrait transport dock is strictly below the game video band (" + JSON.stringify(vband) + ")");
		checks.ok([...dpad, ...face, ...(snap.ui.touchpad_buttons || []).filter((b) => ["select", "start"].includes(b.id))].every((b) => b.y >= (vband.y || 0) + (vband.h || 0)), "no portrait touch control overlaps the game video band");
		checks.ok(Number(snap.ui.touchpad_dirty_requests || 0) > 0, "touch layout rebuild requested a UI repaint (" + snap.ui.touchpad_dirty_requests + " requests)");
		await page.screenshot({ path: path.join(SHOTS, "portrait_player_transport.png") });

		// ---- Audio pipeline latency / underruns ------------------------------
		snap = await waitForSnapshot(page, (s) => s.audio_mode === "web_audio" && s.audio_ahead_ms > 0 && s.audio_pipeline_ms > 0 && s.audio_dropped === 0, 10000, "web audio metrics");
		await sleep(600);
		const audioSamples = [];
		for (let i = 0; i < 12; i++) {
			const a = await snapshot(page);
			audioSamples.push({ ahead: Number(a.audio_ahead_ms || 0), out: Number(a.audio_output_latency_ms || 0), pipe: Number(a.audio_pipeline_ms || 0), delay: Number(a.video_delay_ms || 0), under: Number(a.audio_underruns || 0), drop: Number(a.audio_dropped || 0) });
			await sleep(80);
		}
		const avgAhead = audioSamples.reduce((s, x) => s + x.ahead, 0) / audioSamples.length;
		const avgOut = audioSamples.reduce((s, x) => s + x.out, 0) / audioSamples.length;
		const avgPipe = audioSamples.reduce((s, x) => s + x.pipe, 0) / audioSamples.length;
		const maxAhead = Math.max(...audioSamples.map((x) => x.ahead));
		checks.ok(avgAhead <= 75 && maxAhead <= 100, "scheduled audio lead is low (avg " + avgAhead.toFixed(1) + " ms, max " + maxAhead + " ms; old policy 70-160 ms)");
		checks.ok(avgPipe <= 120, "audio pipeline lead + device output latency: avg " + avgPipe.toFixed(1) + " ms (out=" + avgOut.toFixed(1) + " ms)");
		const avgDelay = audioSamples.reduce((s, x) => s + x.delay, 0) / audioSamples.length;
		checks.ok(Math.abs(avgDelay - Math.max(0, avgPipe - 20)) <= 28, "video presentation is delayed to match the audio pipeline (" + avgDelay.toFixed(1) + " ms vs pipeline-" + 20 + ")");
		checks.ok(audioSamples.every((x) => x.drop === 0), "audio drops remain zero after scheduling change");
		checks.ok(audioSamples[audioSamples.length - 1].under <= 1, "few/no audio underruns with adaptive cushion (" + audioSamples[audioSamples.length - 1].under + ")");

		// ---- Hold fast forward ------------------------------------------------
		const pFF = await uiPoint(page, ff.x + ff.w / 2, ff.y + ff.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pFF.x), y: Math.round(pFF.y), id: 1 }] });
		await sleep(120);
		const ffStart = await snapshot(page);
		await sleep(850);
		const ffMid = await snapshot(page);
		checks.ok(ffMid.fast_forward === true, "holding Avance rápido enables fast-forward");
		const ffRate = (Number(ffMid.emu_frames) - Number(ffStart.emu_frames)) / 0.85;
		checks.ok(ffRate >= 130, "held fast-forward runs well above real time (" + ffRate.toFixed(0) + " emulated fps)");
		await page.screenshot({ path: path.join(SHOTS, "portrait_player_fast_forward.png") });
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await waitForSnapshot(page, (s) => s.fast_forward === false, 2000, "fast-forward stops on release");
		checks.ok(true, "releasing Avance rápido returns to 1x speed");

		// ---- Short tap on rewind is ignored (accidental tap guard) -----------
		snap = await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 4, 8000, "rewind keyframes");
		const emuBeforeTap = Number(snap.emu_frames);
		await tapRect(page, cdp, rw, 30);
		await sleep(180);
		const afterTap = await snapshot(page);
		checks.ok(afterTap.rewind_held !== true && Number(afterTap.emu_frames) >= emuBeforeTap, "a quick <180 ms tap on Rebobinar does not rewind or stick");

		// ---- Hold rewind: continuous backwards scrub, release resumes --------
		snap = await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 4 && s.rewind_held !== true, 8000, "rewind ready");
		const entriesBefore = Number(snap.rewind_entries);
		const emuBefore = Number(snap.emu_frames);
		const pRW = await uiPoint(page, rw.x + rw.w / 2, rw.y + rw.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(pRW.x), y: Math.round(pRW.y), id: 1 }] });
		await sleep(180);
		const heldEarly = await snapshot(page);
		checks.ok(heldEarly.rewind_held === true, "holding Rebobinar enters continuous rewind");
		await sleep(850);
		// During rewind the frame counter moves backwards as keyframes restore.
		const heldMid = await waitForSnapshot(page, (s) => Number(s.emu_frames) < emuBefore - 20, 5000, "rewind moves emulation backwards");
		const emuRewound = Number(heldMid.emu_frames);
		checks.ok(emuRewound < emuBefore - 20, "rewind jumps backwards through keyframes (" + emuBefore + " -> " + emuRewound + ")");
		checks.ok(Number(heldMid.audio_pipeline_ms || 0) === 0 || Number(heldMid.audio_ahead_ms) === 0, "audio is silenced during rewind scrub");
		await page.screenshot({ path: path.join(SHOTS, "portrait_player_rewinding.png") });
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await waitForSnapshot(page, (s) => s.rewind_held === false, 3000, "rewind stops on release");
		const afterRelease = await snapshot(page);
		const trimmed = await waitForSnapshot(page, (s) => Number(s.rewind_entries) <= entriesBefore && Number(s.emu_frames) > 0, 4000, "timeline trimmed").catch(() => afterRelease);
		checks.ok(Number(trimmed.rewind_entries) <= entriesBefore, "timeline is truncated to the restored point after release (" + entriesBefore + " -> " + trimmed.rewind_entries + ")");
		await sleep(700);
		const resumed = await snapshot(page);
		checks.ok(Number(resumed.emu_frames) > Number(afterRelease.emu_frames), "emulation resumes forward from the restored point (" + afterRelease.emu_frames + " -> " + resumed.emu_frames + ")");
		checks.ok(Number(resumed.frames_presented) > Number(afterRelease.frames_presented), "video keeps presenting after rewind release");
		checks.ok(Number(resumed.audio_dropped || 0) === 0, "no audio drops after stopping rewind");
		checks.ok(Number(resumed.audio_underruns || 0) <= 2, "audio underruns stay low after resuming (" + resumed.audio_underruns + ")");

		// ---- Pause menu still opens with Menú and EXIT works -----------------
		await tapRect(page, cdp, byId("pause") || pause);
		snap = await waitForSnapshot(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause");
		await sleep(340); // pause menu open guard (prevents the release tap activating a row)
		await tapRect(page, cdp, (snap.ui.pause_buttons || []).find((b) => b.id === "exit"));
		await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home");

		const realErrors = (logs.errors || []).filter((l) => !/favicon\.ico/.test(l));
		checks.ok(realErrors.length === 0, "no console/page errors during transport flow (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 8)) console.log("    ERR " + line.slice(0, 240));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 800)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	const ok = checks.summary();
	process.exit(ok ? 0 : 1);
}

async function tapRect(page, cdp, rect, holdMs = 60) {
	if (!rect || !(rect.w > 0) || !(rect.h > 0)) throw new Error("tapRect: invalid rect " + JSON.stringify(rect));
	const p = await uiPoint(page, rect.x + rect.w / 2, rect.y + rect.h / 2);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(p.x), y: Math.round(p.y), id: 1 }] });
	await sleep(holdMs);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

main().catch((err) => { console.error(err); process.exit(1); });
