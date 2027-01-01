#!/usr/bin/env node
// Stress/failure hardening on desktop Edge: repeated launch -> play -> exit
// cycles (no stale workers/queues), cancel during startup, a launch right
// after cancellation, rapid pause/resume and save/load loops, and reloading
// the page mid-game. Every cycle asserts clean state and no console errors.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, attachLogs, waitForApp,
	snapshot, waitForSnapshot, sleep, Checks, acceptQuickResumeIfShown
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8081);
const CYCLES = Number(process.env.MIMI_STRESS_CYCLES || 10);

async function pauseCombo(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
}

async function exitViaPause(page) {
	await pauseCombo(page);
	await waitForSnapshot(page, (s) => s.panel === "pause", 6000, "pause menu");
	await sleep(280); // PauseMenu open guard
	for (let i = 0; i < 8; i++) { await page.keyboard.press("ArrowDown"); await sleep(45); }
	await page.keyboard.press("Enter");
	await waitForSnapshot(page, (s) => s.screen === "home" && s.has_session === false, 8000, "home + no session");
}

async function launchFromHome(page, first) {
	if (first) {
		await page.keyboard.press("e");
		await sleep(320);
		await page.keyboard.press("Enter");
		await sleep(180);
	}
	await page.keyboard.press("Enter");
	await acceptQuickResumeIfShown(page);
}

async function main() {
	const checks = new Checks("stress");
	const gbB64 = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb")).toString("base64");
	const badB64 = Buffer.from("not a rom").toString("base64");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		const context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		await page.mouse.click(40, 40);
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "synthetic_gb.gb"); }, gbB64);
		await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "seed gb");

		// ---- repeated launch/exit cycles ---------------------------------
		let cleanCycles = 0;
		let first = true;
		for (let i = 0; i < CYCLES; i++) {
			await launchFromHome(page, first);
			first = false;
			let snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 30000, "cycle " + i + " startup");
			await waitForSnapshot(page, (s) => s.frames_presented >= 5, 8000, "cycle " + i + " frames");
			await sleep(350);
			snap = await snapshot(page);
			const okStart = snap.has_session === true && snap.worker_errors === 0 && !snap.last_error && snap.paused === false;
			await exitViaPause(page);
			const after = await snapshot(page);
			const okEnd = after.screen === "home" && after.has_session === false && after.frames_presented === 0 && Number(after.audio_queued_frames) === 0 && after.worker_frames === 0;
			if (okStart && okEnd) cleanCycles += 1;
			else console.log("  cycle " + i + " anomaly: start=" + okStart + " end=" + okEnd + " " + JSON.stringify({ has: after.has_session, fp: after.frames_presented, wf: after.worker_frames, aq: after.audio_queued_frames, err: after.last_error }));
			await sleep(150);
		}
		checks.equal(cleanCycles, CYCLES, CYCLES + " launch/play/exit cycles leave clean bridge state (no stale session/queues)");
		// After all cycles Home launches once more and runs normally.
		await launchFromHome(page, false);
		await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 30000, "post-cycle launch");
		await waitForSnapshot(page, (s) => s.frames_presented >= 10, 8000, "post-cycle frames");
		checks.ok(true, "a further launch after " + CYCLES + " cycles works");

		// ---- rapid pause/resume loop -------------------------------------
		let maxPaused = 0;
		let pausedTotal = 0;
		for (let i = 0; i < 8; i++) {
			await pauseCombo(page);
			const s = await waitForSnapshot(page, (st) => st.panel === "pause" && st.paused === true, 5000, "rapid pause " + i);
			pausedTotal += 1;
			await sleep(Math.max(0, 300));
			await page.keyboard.press("Escape");
			await waitForSnapshot(page, (st) => st.paused === false && st.panel === "", 5000, "rapid resume " + i);
			await sleep(150);
		}
		checks.equal(pausedTotal, 8, "8 rapid pause/resume cycles complete");
		let s = await snapshot(page);
		checks.ok(s.frames_presented > 10 && !s.last_error, "game still running cleanly after pause/resume loop");

		// ---- save/load/overwrite loop ------------------------------------
		let savedOk = 0;
		for (let i = 0; i < 4; i++) {
			await pauseCombo(page);
			await waitForSnapshot(page, (st) => st.panel === "pause", 5000, "pause for save " + i);
			await sleep(280);
			await page.keyboard.press("ArrowDown");
			await sleep(140);
			await page.keyboard.press("Enter");
			await waitForSnapshot(page, (st) => st.panel === "gallery", 6000, "gallery " + i);
			await sleep(150);
			if (i === 0) {
				await page.keyboard.press("Enter"); // save empty slot 0
			} else {
				// Enter on an occupied slot opens the Load confirm; cancel it, then
				// use the C (mimi_x) overwrite shortcut -> confirm overwrite.
				await page.keyboard.press("Enter");
				await sleep(320);
				await page.keyboard.press("Escape");
				await sleep(220);
				await page.keyboard.press("c"); // mimi_x overwrite shortcut
				await sleep(350);
				await page.keyboard.press("ArrowRight");
				await page.keyboard.press("Enter");
			}
			await waitForSnapshot(page, (st) => st.panel === "gallery" && st.pending_ops === 0 && Array.isArray(st.state_slots) && st.state_slots[0] === true, 8000, "save cycle " + i);
			await sleep(600);
			const st = await snapshot(page);
			if (!st.last_error) savedOk += 1;
			// Load the slot (confirm: Right + Enter).
			await page.keyboard.press("Enter");
			await sleep(320);
			await page.keyboard.press("ArrowRight");
			await page.keyboard.press("Enter");
			await waitForSnapshot(page, (st2) => st2.panel === "gallery" && st2.pending_ops === 0, 8000, "load cycle " + i);
			await sleep(250);
			const st3 = await snapshot(page);
			if (!st3.last_error) savedOk += 1;
			await page.keyboard.press("Escape");
			await waitForSnapshot(page, (st4) => st4.panel === "pause", 6000, "back to pause after gallery " + i);
			await page.keyboard.press("Escape");
			await waitForSnapshot(page, (st5) => st5.paused === false && st5.panel === "", 6000, "resume after gallery " + i);
		}
		checks.equal(savedOk, 8, "4 overwrite+load state loops succeed without errors");

		// ---- reload the page mid-game -------------------------------------
		await page.reload({ waitUntil: "load" });
		await waitForApp(page, 90000);
		s = await waitForSnapshot(page, (st) => st.library_count === 1, 20000, "library survives mid-game reload");
		checks.equal(s.screen, "home", "reload mid-game boots cleanly to Home");
		// Relaunch works, and the saved state slot survived the reload.
		await launchFromHome(page, true);
		s = await waitForSnapshot(page, (st) => st.screen === "player" && st.startup_state === 1, 30000, "launch after reload");
		checks.ok(s.state_slots[0] === true, "save state slot survived the mid-game reload");
		await waitForSnapshot(page, (st) => st.frames_presented >= 10, 8000, "frames after reload launch");
		await exitViaPause(page);

		// ---- cancel during an early startup (bad ROM fails, then good game) --
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "bad.nes"); }, badB64);
		await waitForSnapshot(page, (st) => st.library_count === 2, 15000, "bad rom seeded");
		// Cancel the launch overlay with Escape immediately after pressing launch.
		await sleep(300);
		await page.keyboard.press("ArrowUp"); // focus zone: game rail -> system cards
		await sleep(250);
		await page.keyboard.press("ArrowRight"); // NES system
		await sleep(250);
		await page.keyboard.press("Enter"); // focus game rail of NES
		await sleep(180);
		await page.keyboard.press("Enter"); // launch bad.nes
		await sleep(60);
		await page.keyboard.press("Escape"); // cancel during startup / error modal
		let cur = await snapshot(page);
		const cancelDeadline = Date.now() + 10000;
		while (Date.now() < cancelDeadline) {
			cur = await snapshot(page);
			if (cur.screen === "home") break;
			if (cur.screen === "player" && cur.panel === "start_error") {
				await page.keyboard.press("Enter");
				await sleep(450);
				break;
			}
			await sleep(150);
		}
		cur = await waitForSnapshot(page, (st) => st.screen === "home", 8000, "home after cancelling early startup");
		checks.equal(cur.screen, "home", "cancelling/closing an early failed startup returns Home");
		// Switch back to Game Boy and launch: must still work.
		await page.keyboard.press("ArrowUp"); // game rail -> system cards
		await sleep(250);
		await page.keyboard.press("ArrowLeft"); // NES -> Game Boy
		await sleep(250);
		await page.keyboard.press("Enter"); // focus the Game Boy game rail
		await sleep(180);
		await page.keyboard.press("Enter"); // launch
		await acceptQuickResumeIfShown(page);
		await waitForSnapshot(page, (st) => st.screen === "player" && st.startup_state === 1, 30000, "launch after early cancel");
		checks.ok(true, "a normal launch still works after cancelling an early startup");

		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line) && !/cores\/nestopia|ERR_FAILED|Failed to load resource/.test(line));
		checks.ok(realErrors.length === 0, "no unexpected console/page errors in stress run (" + realErrors.length + ")");
		for (const line of realErrors.slice(0, 8)) console.log("    ERR " + line.slice(0, 220));
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
		try { console.log("  last snapshot: " + JSON.stringify(await snapshot(page)).slice(0, 700)); } catch (e) { /* ignore */ }
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
