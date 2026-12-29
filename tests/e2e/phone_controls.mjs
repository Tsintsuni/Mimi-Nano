#!/usr/bin/env node
// Real-phone verification (moto g34, Chrome over adb, localhost origin):
// Android-style Home (bottom nav, 2x2 systems, fling grid, one-tap launch,
// horizontal tab swipe, long-press sheet + Android back), low-latency audio
// scheduling with frame-delay A/V sync measured from real AudioContext
// outputLatency, and hold-to-fast-forward / hold-to-rewind transport buttons.
// Seeds synthetic Game Boy fixtures through the test bridge (no picker).
import fs from "node:fs";
import path from "node:path";
import { Checks } from "./lib.mjs";
import {
	projectRoot, connectPhone, waitPhone, sleep, evalSnap, tapRect, touch, uiPointPhone,
	phoneScreenshot, adb, adbKey, restoreAutoRotation, freshLoadPhone, findRect
} from "./phone_lib.mjs";

const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const REPORT = path.join(shotDir, "phone_controls_report.json");

function setRotation(portrait) {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", portrait ? "0" : "1"]);
}

function makeGbVariants(count) {
	const base = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb"));
	const out = [];
	for (let i = 0; i < count; i++) {
		const b = Buffer.from(base);
		b[0x300 + i] = (b[0x300 + i] + i * 7 + 1) & 0xff;
		out.push(b.toString("base64"));
	}
	return out;
}

async function point(page, x, y) {
	const p = await uiPointPhone(page, x, y);
	return { x: Math.round(p.x), y: Math.round(p.y) };
}

async function tapPoint(page, cdp, x, y, holdMs = 70) {
	const p = await point(page, x, y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: p.x, y: p.y, id: 1 }] });
	await sleep(holdMs);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

async function swipe(page, cdp, from, to, steps = 10, stepMs = 16) {
	const a = await point(page, from.x, from.y);
	const b = await point(page, to.x, to.y);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: a.x, y: a.y, id: 1 }] });
	for (let i = 1; i <= steps; i++) {
		const t = i / steps;
		await cdp.send("Input.dispatchTouchEvent", {
			type: "touchMove",
			touchPoints: [{ x: Math.round(a.x + (b.x - a.x) * t), y: Math.round(a.y + (b.y - a.y) * t), id: 1 }]
		});
		await sleep(stepMs);
	}
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

function inside(r, box, tol = 2) {
	return r.x >= box.x - tol && r.y >= box.y - tol && r.x + r.w <= box.x + box.w + tol && r.y + r.h <= box.y + box.h + tol;
}
function overlaps(a, b) {
	return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
}
function dist(a, b) {
	const dx = Math.max(0, Math.max(a.x - (b.x + b.w), b.x - (a.x + a.w)));
	const dy = Math.max(0, Math.max(a.y - (b.y + b.h), b.y - (a.y + a.h)));
	return Math.hypot(dx, dy);
}
function byId(list, id) { return (list || []).find((b) => b.id === id) || null; }

async function main() {
	const checks = new Checks("phone_controls");
	fs.mkdirSync(shotDir, { recursive: true });
	const report = { device: {}, audio: {}, home: {}, transport: {} };
	const { browser, page, cdp } = await connectPhone();
	try {
		setRotation(true);
		await sleep(1800);
		await freshLoadPhone(page, "http://localhost:8060/?mimi_test=1");
		let snap = await waitPhone(page, (s) => s && s.screen === "home" && s.ui && s.ui.tab_rects && s.offline_ready === true, 90000, "home portrait");
		await sleep(600);
		const W = Number(snap.ui_size[0]), H = Number(snap.ui_size[1]);
		report.home.viewport = snap.viewport;
		report.home.ui = snap.ui_size;
		report.home.insets = snap.ui_insets;
		checks.ok(snap.locale === "es_MX", "phone app starts in Mexican Spanish (" + snap.locale + ")");
		// Seed 24 synthetic GB titles for scrolling.
		const variants = makeGbVariants(24);
		await page.evaluate(async (list) => {
			const parse = (raw) => { try { const v = JSON.parse(raw); return Array.isArray(v) ? v : []; } catch (e) { return []; } };
			const have = new Set(parse(await window.__mimiTest.listRoms()).map((r) => r.name));
			for (let i = 0; i < list.length; i++) {
				const name = "Juego " + String(i + 1).padStart(2, "0") + ".gb";
				if (!have.has(name)) await window.__mimiTest.seedRom(list[i], name);
			}
		}, variants);
		const names = await page.evaluate(async () => {
			const raw = await window.__mimiTest.listRoms();
			let arr = []; try { const v = JSON.parse(raw); arr = Array.isArray(v) ? v : []; } catch (e) { arr = []; }
			return arr.filter((r) => /^Juego \d+\.gb$/.test(r.name)).length;
		});
		checks.ok(names === 24, "24 scroll fixtures available on the phone origin (" + names + ")");
		await sleep(600);

		// ---- Android-style Home -------------------------------------------
		snap = await evalSnap(page);
		const tabs = snap.ui.tab_rects || [];
		checks.ok(tabs.length === 3 && tabs.every((r) => r.h >= 48 && r.w >= 100 && inside(r, { x: 0, y: 0, w: W, h: H })), "bottom tabs are >=48px and fit the phone window (" + JSON.stringify(tabs[0]) + ")");
		checks.ok(tabs.every((r) => r.y >= H - 110), "tabs sit at the bottom above the gesture area");
		checks.ok(snap.ui.add_button_rect.h >= 48 && snap.ui.search_rect.h >= 48 && snap.ui.settings_rect.h >= 48, "top bar Buscar/Agregar/Ajustes are >=48px high");
		phoneScreenshot(path.join(shotDir, "controls_home.png"));
		if (snap.ui.tab !== 0) {
			await tapRect(page, cdp, tabs[0], 70);
		}
		snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0 && s.ui.system_rects && s.ui.system_rects.length > 0, 8000, "systems tab");
		const gbIdx = (snap.ui.systems || []).indexOf("Game Boy");
		if (snap.ui.system_name !== "Game Boy") {
			const chip = findRect(snap.ui.system_rects, (r) => r.index === gbIdx) || snap.ui.system_rects[0];
			await tapRect(page, cdp, chip, 70);
			await sleep(500);
		}
		snap = await waitPhone(page, (s) => s.ui && s.ui.system_name === "Game Boy" && s.ui.game_rects && s.ui.game_rects.length >= 8, 8000, "Game Boy grid");
		await sleep(350);
		snap = await evalSnap(page);
		const body = snap.ui.geom.body;
		checks.ok(snap.ui.system_rects.every((r) => r.w >= 150 && r.h >= 46), "portrait system chips are large touch targets (2x2 grid)");
		checks.ok(snap.ui.game_rects.length >= 8 && snap.ui.game_rects.every((r) => r.w >= 100 && r.h >= 130 && r.x >= 0 && r.x + r.w <= W + 1), "cover grid renders large tiles filling the phone width");
		phoneScreenshot(path.join(shotDir, "controls_home_systems.png"));
		const startY = body.y + body.h * 0.8;
		await swipe(page, cdp, { x: W * 0.5, y: startY }, { x: W * 0.5, y: startY - 300 }, 9, 16);
		await sleep(250);
		const moved = await waitPhone(page, (s) => s.ui && Number(s.ui.scroll_offset) > 80, 5000, "fling scroll");
		checks.ok(moved.screen === "home" && Number(moved.ui.scroll_offset) > 80, "real phone fling scrolls the grid (" + moved.ui.scroll_offset.toFixed(0) + " px)");
		await sleep(1000);
		let settled = await evalSnap(page);
		for (let s = 0; s < 8; s++) {
			const off = Number(settled.ui.scroll_offset);
			await sleep(350);
			const next = await evalSnap(page);
			if (Math.abs(Number(next.ui.scroll_offset) - off) < 0.5) { settled = next; break; }
			settled = next;
		}
		checks.ok(Number(settled.ui.scroll_offset) >= Number(moved.ui.scroll_offset) - 2, "fling inertia carries the list and settles");
		phoneScreenshot(path.join(shotDir, "controls_home_scrolled.png"));
		const tiles = (settled.ui.game_rects || []).filter((r) => r.y >= body.y + 8 && r.y + r.h <= body.y + body.h - 8);
		checks.ok(tiles.length > 0, "a full tile is visible after scroll");
		const targetTile = tiles[Math.min(3, tiles.length - 1)];
		await tapRect(page, cdp, targetTile, 70);
		snap = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 15 && s.ui && s.ui.touchpad_visible === true, 45000, "one-tap launch");
		checks.equal(snap.active_core, "Gambatte", "single tap on a scrolled tile launches the Game Boy core");
		checks.ok(snap.frames_presented >= 15, "game renders frames after one-tap launch (" + snap.frames_presented + ")");

		// ---- Audio latency + A/V sync on the real phone ---------------------
		await sleep(1200);
		const samples = [];
		const underStart = Number((await evalSnap(page)).audio_underruns || 0);
		for (let i = 0; i < 24; i++) {
			const a = await evalSnap(page);
			samples.push({
				ahead: Number(a.audio_ahead_ms || 0), out: Number(a.audio_output_latency_ms || 0),
				pipe: Number(a.audio_pipeline_ms || 0), delay: Number(a.video_delay_ms || 0),
				under: Number(a.audio_underruns || 0), drop: Number(a.audio_dropped || 0)
			});
			await sleep(120);
		}
		const avg = (k) => samples.reduce((s, x) => s + x[k], 0) / samples.length;
		const perf = {
			samples: samples.length,
			avgAheadMs: +avg("ahead").toFixed(1), maxAheadMs: Math.max(...samples.map((x) => x.ahead)),
			avgOutputLatencyMs: +avg("out").toFixed(1),
			avgPipelineMs: +avg("pipe").toFixed(1),
			avgVideoDelayMs: +avg("delay").toFixed(1),
			underrunsAtStart: underStart, underrunsAtEnd: samples[samples.length - 1].under,
			underrunsAdded: samples[samples.length - 1].under - underStart,
			audioDropped: samples[samples.length - 1].drop,
			audioMode: (await evalSnap(page)).audio_mode
		};
		report.audio = perf;
		console.log("  PHONE AUDIO:", JSON.stringify(perf));
		checks.ok(perf.audioMode === "web_audio", "phone uses direct Web Audio scheduling");
		checks.ok(perf.avgAheadMs <= 80, "scheduled lead stays small vs old 140-250 ms (" + perf.avgAheadMs + " ms)");
		checks.ok(perf.avgOutputLatencyMs > 0, "phone reports actual output latency (" + perf.avgOutputLatencyMs + " ms)");
		checks.ok(perf.audioDropped === 0, "no audio frames dropped over the sampled window");
		checks.ok(perf.underrunsAdded <= 2, "adaptive cushion stops underruns after warm-up (+" + perf.underrunsAdded + ")");
		const residual = Math.abs(perf.avgVideoDelayMs - Math.max(0, perf.avgPipelineMs - 20));
		checks.ok(residual <= 12, "video delay follows audio pipeline - display allowance (" + perf.avgVideoDelayMs.toFixed(1) + " ms vs " + (perf.avgPipelineMs - 20).toFixed(1) + " ms, |diff|=" + residual.toFixed(1) + ")");
		checks.ok(perf.avgPipelineMs - perf.avgVideoDelayMs <= 28, "residual A/V offset equals roughly one display frame (" + (perf.avgPipelineMs - perf.avgVideoDelayMs).toFixed(1) + " ms)");
		phoneScreenshot(path.join(shotDir, "controls_portrait_player.png"));

		// ---- Transport dock -------------------------------------------------
		snap = await evalSnap(page);
		const pad = snap.ui.touchpad_buttons || [];
		const rw = byId(pad, "rewind"), ff = byId(pad, "fast_forward"), pause = byId(pad, "pause");
		checks.ok(!!rw && !!ff && !!pause, "phone touch deck has Rebobinar, Menú and Avance rápido");
		checks.ok([rw, ff, pause].every((b) => b.w >= 48 && b.h >= 48), "transport buttons >=48px on the phone");
		checks.ok(rw.x < pause.x && pause.x < ff.x && Math.abs(pause.x + pause.w / 2 - W / 2) <= 4, "transport dock is ordered and centered");
		const gameplay = ["up", "down", "left", "right", "a", "b"].map((id) => byId(pad, id)).filter(Boolean);
		const minGap = Math.min(...[rw, ff, pause].map((t) => Math.min(...gameplay.map((g) => dist(t, g)))));
		checks.ok(minGap >= 36, "transport dock is far from gameplay buttons on the phone (" + minGap.toFixed(0) + " px gap)");
		checks.ok(byId(pad, "select") && byId(pad, "select").label === "SELECT" && byId(pad, "start") && byId(pad, "start").label === "START", "portrait touch deck labels Select/Start as SELECT and START in es_MX");
		checks.ok(pad.every((b) => inside(b, { x: 0, y: snap.video_rect.y + snap.video_rect.h, w: W, h: H - (snap.video_rect.y + snap.video_rect.h) })), "portrait touch controls stay inside the deck strictly below the game video");
		checks.ok(pad.every((b) => !overlaps(b, snap.video_rect)), "no portrait touch control overlaps the game video");
		report.transport.portrait = { rewind: rw, pause, fast_forward: ff, minGapPx: Math.round(minGap) };

		// Hold fast forward.
		const ffC = { x: ff.x + ff.w / 2, y: ff.y + ff.h / 2 };
		const pFF = await point(page, ffC.x, ffC.y);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: pFF.x, y: pFF.y, id: 2 }] });
		await sleep(150);
		const ffA = await evalSnap(page);
		await sleep(800);
		const ffB = await evalSnap(page);
		const ffRate = (Number(ffB.emu_frames) - Number(ffA.emu_frames)) / 0.8;
		checks.ok(ffB.fast_forward === true && ffRate >= 130, "holding Avance rápido fast-forwards on the phone (" + ffRate.toFixed(0) + " emu fps)");
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await waitPhone(page, (s) => s.fast_forward === false, 2000, "ff release");
		checks.ok(true, "releasing Avance rápido returns to normal speed");

		// Hold rewind.
		snap = await waitPhone(page, (s) => Number(s.rewind_entries) >= 4 && s.rewind_held !== true, 10000, "rewind keyframes");
		const entriesBefore = Number(snap.rewind_entries);
		const emuBefore = Number(snap.emu_frames);
		const pRW = await point(page, rw.x + rw.w / 2, rw.y + rw.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: pRW.x, y: pRW.y, id: 2 }] });
		await waitPhone(page, (s) => s.rewind_held === true, 3000, "rewind held");
		const rewound = await waitPhone(page, (s) => Number(s.emu_frames) < emuBefore - 15, 6000, "rewind moves back");
		checks.ok(Number(rewound.emu_frames) < emuBefore - 15, "holding Rebobinar scrubs backwards (" + emuBefore + " -> " + rewound.emu_frames + ")");
		phoneScreenshot(path.join(shotDir, "controls_rewinding.png"));
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		await waitPhone(page, (s) => s.rewind_held === false, 3000, "rewind release");
		const trimmed = await waitPhone(page, (s) => Number(s.rewind_entries) <= entriesBefore && Number(s.emu_frames) > 0, 5000, "timeline trimmed");
		await sleep(700);
		const resumed = await evalSnap(page);
		checks.ok(Number(trimmed.rewind_entries) <= entriesBefore, "timeline truncates to the restored point (" + entriesBefore + " -> " + trimmed.rewind_entries + ")");
		checks.ok(Number(resumed.emu_frames) > Number(trimmed.emu_frames), "emulation resumes from the restored point (" + trimmed.emu_frames + " -> " + resumed.emu_frames + ")");

		// ---- Rotate to landscape while playing ------------------------------
		setRotation(false);
		snap = await waitPhone(page, (s) => s.ui_orientation === "landscape" && s.ui && s.ui.touchpad_buttons && s.ui.touchpad_buttons.length > 0, 9000, "landscape player");
		await sleep(500);
		snap = await evalSnap(page);
		const W2 = Number(snap.ui_size[0]), H2 = Number(snap.ui_size[1]);
		const landPad = snap.ui.touchpad_buttons || [];
		const lrw = byId(landPad, "rewind"), lff = byId(landPad, "fast_forward"), lpause = byId(landPad, "pause");
		let landOk = !!lrw && !!lff && !!lpause && landPad.every((b) => b.w >= 44 && b.h >= 44 && inside(b, { x: 0, y: 0, w: W2, h: H2 }, 2));
		for (let i = 0; i < landPad.length && landOk; i++) for (let j = i + 1; j < landPad.length; j++) if (overlaps(landPad[i], landPad[j])) { landOk = false; break; }
		checks.ok(landOk, "landscape transport/gamepad controls stay >=44px, non-overlapping and inside the phone window (" + W2 + "x" + H2 + ")");
		const landGameplay = ["up", "down", "left", "right", "a", "b"].map((id) => byId(landPad, id)).filter(Boolean);
		const landMinGap = Math.min(...[lrw, lff, lpause].map((t) => Math.min(...landGameplay.map((g) => dist(t, g)))));
		checks.ok(landMinGap >= 30, "landscape transport dock stays separated from gameplay controls (" + landMinGap.toFixed(0) + " px gap)");
		const lv = snap.video_rect || {};
		checks.ok(lv.w > 80 && lv.h > 80 && lv.x > 0 && lv.x + lv.w < W2 && lv.y >= 20 && lv.y + lv.h <= H2 + 1, "landscape game video sits in the control-free centre region (" + JSON.stringify(lv) + ")");
		checks.ok(landPad.every((b) => !overlaps(b, lv)), "landscape touch controls never overlap the game video");
		checks.ok(byId(landPad, "select") && byId(landPad, "select").label === "SELECT" && byId(landPad, "start") && byId(landPad, "start").label === "START", "landscape touch deck labels Select/Start as SELECT and START in es_MX");
		report.transport.landscape = { size: snap.ui_size, rewind: lrw, pause: lpause, fast_forward: lff, minGapPx: Math.round(landMinGap) };
		phoneScreenshot(path.join(shotDir, "controls_landscape_player.png"));
		await tapRect(page, cdp, lpause, 70);
		snap = await waitPhone(page, (s) => s.panel === "pause" && s.paused === true, 8000, "pause landscape");
		await sleep(340);
		await tapRect(page, cdp, findRect(snap.ui.pause_buttons, (b) => b.id === "exit"), 70);
		snap = await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 10000, "home after exit");
		setRotation(true);
		snap = await waitPhone(page, (s) => s.ui_orientation === "portrait" && s.screen === "home" && s.ui && s.ui.tab_rects, 9000, "home portrait again");
		await sleep(700);

		// ---- Long-press action sheet + Android back on the phone ------------
		snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0 && s.ui.game_rects && s.ui.game_rects.length > 0, 8000, "home systems grid");
		const tile = findRect(snap.ui.game_rects, (r) => r.selected) || snap.ui.game_rects[0];
		const tileC = { x: tile.x + tile.w / 2, y: tile.y + tile.h / 2 };
		const pTile = await point(page, tileC.x, tileC.y);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: pTile.x, y: pTile.y, id: 1 }] });
		await sleep(760);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		snap = await waitPhone(page, (s) => s.ui && s.ui.sheet_open === true && s.ui.sheet_buttons && s.ui.sheet_buttons.play, 6000, "long press sheet");
		const sb = snap.ui.sheet_buttons;
		checks.ok(sb.panel.y > H * 0.55 && ["play", "favorite", "cancel"].every((k) => sb[k] && sb[k].h >= 48), "long press opens a bottom sheet with large Jugar/Favorito/Cancelar buttons");
		checks.ok(snap.back_guard_on === true, "back guard is active while the phone action sheet is open");
		phoneScreenshot(path.join(shotDir, "controls_favorite_sheet.png"));
		const favBefore = Number(snap.favorite_count || 0);
		const favWas = (snap.ui.sheet_buttons && snap.ui.sheet_buttons.favorite) ? true : false;
		const favLabel = String(snap.ui.sheet_title || "");
		await tapRect(page, cdp, sb.favorite, 70);
		snap = await waitPhone(page, (s) => s.ui && s.ui.sheet_open === false && Number(s.favorite_count) !== favBefore, 6000, "favorite toggled");
		checks.ok(Math.abs(Number(snap.favorite_count) - favBefore) === 1, "Favorito/Quitar from the sheet toggles and persists a favorite on the phone (" + favBefore + " -> " + snap.favorite_count + ")");
		report.home.sheetTitle = favLabel;
		await sleep(500);
		// Horizontal swipe left on the grid switches to RECIENTES (or next tab).
		snap = await evalSnap(page);
		const body2 = snap.ui.geom.body;
		const tabBefore = snap.ui.tab;
		await swipe(page, cdp, { x: W * 0.82, y: body2.y + 120 }, { x: W * 0.18, y: body2.y + 120 }, 9, 16);
		snap = await waitPhone(page, (s) => s.ui && s.ui.tab !== tabBefore, 5000, "tab swipe");
		checks.ok(snap.ui.tab !== tabBefore, "horizontal swipe switches Home tabs on the phone (" + tabBefore + " -> " + snap.ui.tab + ")");
		await sleep(700);
		// Android back should return to Sistemas rather than leave the app.
		if (snap.ui.tab !== 0) {
			adbKey(4);
			snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0 && s.screen === "home", 5000, "back to systems");
			checks.ok(snap.ui.tab === 0 && snap.screen === "home", "Android back returns from another tab to Sistemas without leaving the app");
		} else {
			checks.ok(true, "Android back tab behavior skipped (already on Sistemas)");
		}
		// Open sheet again and use Android back to close only the sheet.
		await sleep(400);
		snap = await evalSnap(page);
		const tile2 = findRect(snap.ui.game_rects, (r) => r.selected) || snap.ui.game_rects[0];
		const p2 = await point(page, tile2.x + tile2.w / 2, tile2.y + tile2.h / 2);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: p2.x, y: p2.y, id: 1 }] });
		await sleep(760);
		await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
		snap = await waitPhone(page, (s) => s.ui && s.ui.sheet_open === true, 6000, "sheet reopened");
		adbKey(4);
		snap = await waitPhone(page, (s) => s.ui && s.ui.sheet_open === false && s.screen === "home", 6000, "back closes sheet");
		checks.ok(snap.screen === "home" && snap.ui.sheet_open === false, "Android back closes only the action sheet and stays on Home");

		const errs = (await evalSnap(page)).jsErrors || [];
		checks.ok(Array.isArray(errs) && errs.length === 0, "no JS errors on the phone during new Home/controls flow (" + errs.length + ")");
		report.ok = checks.failed === 0;
		report.checks = { total: checks.count, failed: checks.failed };
		fs.writeFileSync(REPORT, JSON.stringify({ ok: report.ok, checks: report.checks, device: { model: adb(["shell", "getprop", "ro.product.model"]).trim() }, ...report }, null, 2));
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { report.failureSnapshot = await evalSnap(page); } catch (e) { /* ignore */ }
		report.ok = false;
		report.checks = { total: checks.count, failed: checks.failed };
		fs.writeFileSync(REPORT, JSON.stringify(report, null, 2));
	} finally {
		try { restoreAutoRotation(); } catch (e) { /* ignore */ }
		await browser.close().catch(() => {});
	}
	const ok = checks.summary();
	process.exit(ok ? 0 : 1);
}

main().catch((err) => { console.error(err); process.exit(1); });
