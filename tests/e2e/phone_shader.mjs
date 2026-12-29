#!/usr/bin/env node
// Real-phone shader check (moto g34 5G over CDP): launch Game Boy, pause,
// open the in-game ShaderPanel (bottom sheet; the top of the game surface
// stays visible above it), drive the panel with keyboard keys while reading
// the live profile from Player's debug summary (ui.shader_scaler /
// ui.shader_effects / ui.shader_focus), and compare raw screencap pixels of
// a static game strip:
//   A  = No shaders
//   B0 = Scale4x scaler
//   B  = Scale4x + Sharpen + CRT + LCD
//   C  = back to No shaders on the same frame (must equal A)
//   D  = stack re-applied (must equal B)
// Then resume and measure 30 s of gameplay with the full stack (worker fps,
// presented fps, audio drops, scheduled audio lead), and restore No shaders.
// Strip coordinates are physical pixels on the phone's 1600x720 display:
//   fitted canvas origin (483, 200), 1.3333 px per canvas unit; Game Boy
//   image drawn 400 px wide centered; ShaderPanel sheet starts at y=346.
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { Checks } from "./lib.mjs";
import {
	projectRoot, connectPhone, waitPhone, sleep, evalSnap, tapRect, phoneScreenshot,
	dismissPermissionDialogs, ensureLandscape, restoreAutoRotation, decodePng, freshLoadPhone, findRect, adb
} from "./phone_lib.mjs";

const PERF_MS = Number(process.env.MIMI_PHONE_PERF_MS || 30000);
const ORIENTATION = process.env.MIMI_PHONE_ORIENTATION || "landscape";
const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const reportPath = path.join(shotDir, "phone_report.json");
let STRIP = null;
const SCALER_ORDER = ["none", "nearest", "bilinear", "sharp_bilinear", "scale2x", "scale4x", "omniscale"];

function findButton(snap, id) { return (snap.ui.touchpad_buttons || []).find((b) => b.id === id); }

// Compute a physical-pixel strip inside the visible game video above the
// in-game shader sheet (landscape: top 40% stays visible; portrait: video band
// above the bottom sheet). Uses the responsive video_rect and screenshot size.
function computeStrip(snap, png) {
	const ui = snap.ui_size || [innerWidth, innerHeight];
	const v = snap.video_rect;
	const sx = png.width / ui[0];
	const sy = png.height / ui[1];
	const sheetTop = ui[1] * (snap.ui_orientation === "portrait" ? 0.42 : 0.40);
	const top = v.y + v.h * 0.06;
	const bottom = Math.min(v.y + v.h * 0.90, sheetTop - 12);
	STRIP = {
		x0: Math.round((v.x + v.w * 0.28) * sx),
		x1: Math.round((v.x + v.w * 0.72) * sx),
		y0: Math.round(top * sy),
		y1: Math.round(bottom * sy)
	};
	return STRIP;
}

async function key(page, k, waitMs = 160) {
	await page.keyboard.press(k);
	await sleep(waitMs);
	try {
		await page.evaluate(() => new Promise((res) => requestAnimationFrame(() => requestAnimationFrame(() => res(true)))));
	} catch (e) { /* ignore */ }
	await sleep(90);
}

async function shaderState(page) {
	const s = await evalSnap(page);
	const ui = s.ui || {};
	return { panel: s.panel, scaler: String(ui.shader_scaler || ""), effects: Number(ui.shader_effects || 0), focus: String(ui.shader_focus || "") };
}

async function focusRow(page, targetRow) {
	let st = await shaderState(page);
	for (let i = 0; i < 16; i++) {
		if (st.focus === "row:" + targetRow) return st;
		const m = /^row:(\d+)$/.exec(st.focus);
		if (m) {
			const cur = Number(m[1]);
			await key(page, cur < targetRow ? "ArrowDown" : "ArrowUp");
		} else {
			// Focus left the list (e.g. a panel button): move back up into the list.
			await key(page, "ArrowUp");
		}
		st = await shaderState(page);
	}
	throw new Error("could not focus shader row " + targetRow + " (at " + st.focus + ")");
}

async function cycleScalerTo(page, target) {
	await focusRow(page, 0);
	for (let i = 0; i < 12; i++) {
		let st = await shaderState(page);
		if (st.scaler === target) {
			// Selecting a scaler rebuilds rows with focus on row 0 (the scaler).
			await focusRow(page, 0);
			return await shaderState(page);
		}
		const cur = SCALER_ORDER.indexOf(st.scaler);
		const tgt = SCALER_ORDER.indexOf(target);
		const diff = (tgt - cur + SCALER_ORDER.length) % SCALER_ORDER.length;
		await key(page, diff <= SCALER_ORDER.length / 2 ? "ArrowRight" : "ArrowLeft");
		await sleep(220);
	}
	throw new Error("could not set scaler to " + target + " (at " + (await shaderState(page)).scaler + ")");
}

// Adds effects one at a time until effectCount effects are enabled. Rows for
// scale4x: 0 scaler, 1 edge_mix param, 2 add-effect, 3 guard; each added
// effect inserts a toggle + param row before the add row, so the add row is at
// 2 + 2 * (k + 1) when k effects exist (2, 4, 6).
async function addEffectsTo(page, effectCount) {
	for (let k = 0; k < effectCount; k++) {
		const addRow = 2 + 2 * k;
		await focusRow(page, addRow);
		await key(page, "ArrowRight");
		await sleep(420);
		let st = await shaderState(page);
		if (st.effects !== k + 1) {
			// The rows may have been rebuilt with the toggle focused; wait a bit and re-check.
			await sleep(300);
			st = await shaderState(page);
		}
		if (st.effects !== k + 1) throw new Error("adding effect " + (k + 1) + " failed (effects=" + st.effects + ", focus=" + st.focus + ")");
	}
	return await shaderState(page);
}

function stripHash(png, strip) {
	const { width, height, rgba } = png;
	const h = crypto.createHash("sha256");
	for (let y = strip.y0; y < strip.y1; y++) {
		const rowStart = (y * width + strip.x0) * 4;
		const rowEnd = (y * width + strip.x1) * 4;
		h.update(rgba.subarray(rowStart, rowEnd));
	}
	return { hash: h.digest("hex").slice(0, 16), width, height, strip };
}

async function captureStrip(file, snap) {
	phoneScreenshot(file);
	const png = decodePng(fs.readFileSync(file));
	if (!STRIP) computeStrip(snap, png);
	return stripHash(png, STRIP);
}

function setOrientation(name) {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", name === "portrait" ? "0" : "1"]);
}

async function launchGameBoy(page, cdp) {
	let s = await evalSnap(page);
	if (!s || s.screen !== "home") throw new Error("not on home before launch (screen=" + (s && s.screen) + ")");
	if (!s.ui || s.ui.tab !== 0) {
		await tapRect(page, cdp, s.ui.tab_rects[0], 70);
		await sleep(450);
	}
	for (let i = 0; i < 6; i++) {
		s = await evalSnap(page);
		if (s.ui && s.ui.system_name === "Game Boy") break;
		const idx = (s.ui.systems || []).indexOf("Game Boy");
		const card = findRect(s.ui.system_rects, (r) => r.index === idx) || (s.ui.system_rects || [])[0];
		await tapRect(page, cdp, card, 70);
		await sleep(500);
	}
	await sleep(350);
	s = await evalSnap(page);
	const game = findRect(s.ui.game_rects, (r) => r.selected) || (s.ui.game_rects || [])[0];
	await tapRect(page, cdp, game, 70);
	await waitPhone(page, (x) => x.screen === "player" && x.startup_state === 1 && x.frames_presented >= 20 && x.ui && x.ui.touchpad_visible === true, 45000, "GB running");
	await sleep(700);
}

async function pauseByTouch(page, cdp) {
	const s = await evalSnap(page);
	const c = findButton(s, "pause");
	await tapRect(page, cdp, c, 70);
	const paused = await waitPhone(page, (x) => x.panel === "pause" && x.paused === true && x.ui && x.ui.pause_buttons && x.ui.pause_buttons.length === 8, 6000, "pause");
	await sleep(350);
	return paused;
}

async function tapPause(page, cdp, id) {
	const s = await evalSnap(page);
	const btn = findRect(s.ui.pause_buttons, (b) => b.id === id);
	if (!btn) throw new Error("pause button missing: " + id);
	await tapRect(page, cdp, btn, 70);
}

async function openShaderPanel(page, cdp) {
	await pauseByTouch(page, cdp);
	await tapPause(page, cdp, "shaders");
	await waitPhone(page, (x) => x.panel === "shaders" && x.ui && x.ui.shader_buttons && x.ui.shader_buttons.length === 2, 8000, "in-game ShaderPanel");
	await sleep(900);
	await focusRow(page, 0);
}

async function exitToHome(page, cdp) {
	let s = await evalSnap(page);
	if (s.screen === "home") return;
	if (!(s.panel === "pause" && s.paused === true) && s.ui && s.ui.touchpad_visible) {
		const btn = findButton(s, "pause");
		if (btn) await tapRect(page, cdp, btn, 70);
		await waitPhone(page, (x) => x.panel === "pause" && x.paused === true, 6000, "pause to exit");
		await sleep(380);
	}
	await tapPause(page, cdp, "exit");
	await waitPhone(page, (x) => x.screen === "home" && x.has_session === false, 10000, "home");
	await sleep(600);
}

async function main() {
	const checks = new Checks("phone_shader");
	const report = { shader_stack: {}, notes: [] };
	fs.mkdirSync(shotDir, { recursive: true });
	const { browser, page, cdp } = await connectPhone();
	try {
		dismissPermissionDialogs();
		if (ORIENTATION === "portrait") {
			setOrientation("portrait");
			await sleep(1800);
		} else {
			ensureLandscape();
			await sleep(1500);
		}
		// Load the current build/web export (fresh service worker + caches).
		await freshLoadPhone(page, "http://localhost:8060/?mimi_test=1&mimi_debug=1");
		let homeSnap = await waitPhone(page, (s) => s.screen === "home" && s.ui && s.ui.tab_rects, 90000, "home after fresh build load");
		checks.ok(homeSnap.ui_orientation === ORIENTATION, "phone orientation is " + ORIENTATION + " (" + JSON.stringify(homeSnap.ui_size) + ")");
		await sleep(700);

		// ---- launch GB, open the in-game shader sheet ----------------------
		await launchGameBoy(page, cdp);
		await openShaderPanel(page, cdp);
		await cycleScalerTo(page, "none");
		await sleep(600);
		let sNow = await evalSnap(page);
		const A = await captureStrip(path.join(shotDir, "shader_none_strip.png"), sNow);
		phoneScreenshot(path.join(shotDir, "shader_none_sheet.png"));
		await cycleScalerTo(page, "scale4x");
		await sleep(700);
		const B0 = await captureStrip(path.join(shotDir, "shader_scale4x_strip.png"), sNow);
		const stacked = await addEffectsTo(page, 3);
		checks.ok(stacked.scaler === "scale4x" && stacked.effects === 3, "panel applies Scale4x + 3 effects (scaler=" + stacked.scaler + ", effects=" + stacked.effects + ")");
		await sleep(900);
		const B = await captureStrip(path.join(shotDir, "shader_stack_strip.png"), sNow);
		phoneScreenshot(path.join(shotDir, "shader_stack_sheet.png"));
		report.shader_stack = {
			orientation: ORIENTATION, scaler: "scale4x", effects: ["sharpen", "crt", "lcd"],
			strip: STRIP, hashes: { none: A.hash, scale4x: B0.hash, full_stack: B.hash }
		};
		console.log("  strip hashes:", JSON.stringify(report.shader_stack.hashes), "strip", JSON.stringify(STRIP));
		checks.ok(A.hash !== B.hash, "full shader stack changes the visible paused game pixels on the phone GPU");
		checks.ok(A.hash !== B0.hash, "Scale4x scaler alone changes the visible paused game pixels");
		checks.ok(B0.hash !== B.hash, "Sharpen + CRT + LCD effects visibly change the frame on top of Scale4x");
		// Back to No shaders on the SAME paused frame: pixels must match the
		// original unshaded capture exactly.
		await cycleScalerTo(page, "none");
		await sleep(700);
		const C = await captureStrip(path.join(shotDir, "shader_reset_strip.png"), sNow);
		phoneScreenshot(path.join(shotDir, "shader_reset_sheet.png"));
		report.shader_stack.hashes.reset_same_frame = C.hash;
		checks.ok(C.hash === A.hash, "switching back to No shaders restores the exact unshaded paused frame");
		// Re-apply the full stack for the 30 s performance run.
		await focusRow(page, 0);
		await cycleScalerTo(page, "scale4x");
		await addEffectsTo(page, 3);
		await sleep(900);
		const D = await captureStrip(path.join(shotDir, "shader_reapplied_strip.png"), sNow);
		report.shader_stack.hashes.reapplied = D.hash;
		checks.ok(D.hash === B.hash, "re-applying the stack reproduces the same shaded frame");

		await key(page, "Escape");
		await waitPhone(page, (s) => s.panel === "pause", 6000, "back to pause from shaders");
		await sleep(380);
		await tapPause(page, cdp, "resume");
		await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, "resume with stack");
		await sleep(800);
		phoneScreenshot(path.join(shotDir, "shader_stack_play.png"));

		// ---- 30 s performance with the full stack --------------------------
		const samples = [];
		const t0 = Date.now();
		while (Date.now() - t0 < PERF_MS) {
			const s = await evalSnap(page);
			samples.push({ t: Date.now() - t0, f: Number(s.frames_presented), w: Number(s.emu_frames !== undefined ? s.emu_frames : s.worker_frames), a: Number(s.audio_frames_pulled), d: Number(s.audio_dropped), ahead: Number(s.audio_ahead_ms), mode: s.audio_mode });
			await sleep(500);
		}
		const sEnd = await evalSnap(page);
		samples.push({ t: Date.now() - t0, f: Number(sEnd.frames_presented), w: Number(sEnd.emu_frames !== undefined ? sEnd.emu_frames : sEnd.worker_frames), a: Number(sEnd.audio_frames_pulled), d: Number(sEnd.audio_dropped), ahead: Number(sEnd.audio_ahead_ms), mode: sEnd.audio_mode });
		const elapsed = (samples[samples.length - 1].t - samples[0].t) / 1000;
		const first = samples[0], last = samples[samples.length - 1];
		let maxNoFrame = 0, lastT = first.t, lastF = first.f;
		for (const smp of samples) {
			if (smp.f > lastF) { lastF = smp.f; lastT = smp.t; } else maxNoFrame = Math.max(maxNoFrame, smp.t - lastT);
		}
		const aheadVals = samples.map((x) => x.ahead).filter((v) => v > 0);
		const perf = {
			elapsed,
			workerFps: (last.w - first.w) / elapsed,
			presentedFps: (last.f - first.f) / elapsed,
			audioPulled: last.a - first.a,
			audioDropped: last.d,
			audioMode: last.mode,
			aheadMinMs: aheadVals.length ? Math.min(...aheadVals) : 0,
			aheadMaxMs: aheadVals.length ? Math.max(...aheadVals) : 0,
			maxNoFrameMs: maxNoFrame
		};
		report.shader_stack.perf = perf;
		console.log("  shader stack perf:", JSON.stringify(perf));
		checks.ok(perf.workerFps >= 55, "full shader stack: worker >= 55 fps (" + perf.workerFps.toFixed(1) + ")");
		checks.ok(perf.presentedFps >= 45, "full shader stack: presented >= 45 fps (" + perf.presentedFps.toFixed(1) + ")");
		checks.ok(perf.audioDropped <= 5, "full shader stack: audio drops low (" + perf.audioDropped + ")");
		checks.ok(perf.audioMode === "web_audio" && perf.aheadMinMs > 0 && perf.aheadMaxMs <= 140, "full shader stack: Web Audio keeps a low adaptive lead (" + perf.aheadMinMs + ".." + perf.aheadMaxMs + " ms; old policy 140+ ms)");

		// ---- restore No shaders --------------------------------------------
		await sleep(400);
		await openShaderPanel(page, cdp);
		await cycleScalerTo(page, "none");
		await sleep(600);
		phoneScreenshot(path.join(shotDir, "shader_final_reset_sheet.png"));
		await key(page, "Escape");
		await waitPhone(page, (s) => s.panel === "pause", 6000, "back to pause after reset");
		await sleep(380);
		await tapPause(page, cdp, "resume");
		await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, "resume after reset");
		await sleep(600);
		await pauseByTouch(page, cdp);
		await tapPause(page, cdp, "exit");
		await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 10000, "home after shader test");
		checks.ok((await evalSnap(page)).screen === "home", "returned Home with the shader profile reset to No shaders");

		try {
			let existing = {};
			if (fs.existsSync(reportPath)) existing = JSON.parse(fs.readFileSync(reportPath, "utf8"));
			existing.shader = report;
			fs.writeFileSync(reportPath, JSON.stringify(existing, null, 2));
		} catch (e) { /* ignore */ }
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await evalSnap(page)).slice(0, 600)); } catch (e) { /* ignore */ }
	} finally {
		try { restoreAutoRotation(); } catch (e) { /* ignore */ }
		await browser.close().catch(() => {});
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
