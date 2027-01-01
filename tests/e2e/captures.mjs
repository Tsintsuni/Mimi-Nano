#!/usr/bin/env node
// Visual capture harness: drives the real exported app in desktop Edge for
// en-US and es-MX and saves 1280x720 screenshots of every key screen into
// build/screenshots/captures/ (gitignored) for the 480x270 layout audit.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, startServer, launchBrowser, newContext, waitForApp,
	snapshot, waitForSnapshot, sleep
} from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8074);
const OUT = path.join(projectRoot, "build", "screenshots", "captures");

async function press(page, keys, waitMs = 120) {
	for (const key of keys) {
		await page.keyboard.press(key);
		await sleep(waitMs);
	}
}

async function pauseCombo(page) {
	await page.keyboard.down("Shift");
	await page.keyboard.press("Escape");
	await page.keyboard.up("Shift");
	await sleep(350);
}

async function captureLocale(browser, server, tag, locale) {
	const context = await newContext(browser, { width: 1280, height: 720, locale });
	const page = await context.newPage();
	const shot = async (name) => {
		await sleep(350);
		await page.screenshot({ path: path.join(OUT, `${tag}_${name}.png`) });
	};
	await page.goto(`${server.url}/?mimi_test=1`, { waitUntil: "load", timeout: 60000 });
	await waitForApp(page, 90000);
	await sleep(600);
	await shot("home_empty");
	const gbB64 = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb.gb")).toString("base64");
	await page.evaluate(async (b64) => {
		await window.__mimiTest.seedRom(b64, "Super Example Game (USA).gb");
	}, gbB64);
	await waitForSnapshot(page, (s) => s.library_count === 1, 15000, "seeded");
	await sleep(500);
	await shot("home_favorites_empty");
	await press(page, ["e"]); // SYSTEMS
	await sleep(500);
	await shot("home_systems");
	// Search overlay
	await press(page, ["Shift"]);
	await sleep(400);
	await shot("home_search");
	await press(page, ["Escape"]);
	await sleep(300);
	// Settings
	await press(page, ["v"]);
	await waitForSnapshot(page, (s) => s.screen === "settings", 8000, "settings");
	await shot("settings_top");
	await press(page, Array(9).fill("ArrowDown"), 80);
	await shot("settings_mid");
	await press(page, Array(17).fill("ArrowDown"), 70);
	await shot("settings_bottom");
	// Manage games: focus about (last), Up x7 -> manage_games
	await press(page, Array(7).fill("ArrowUp"), 70);
	await press(page, ["Enter"]);
	await sleep(500);
	await shot("manage_games");
	await press(page, ["Escape"]);
	await sleep(250);
	// Settings -> About (last row)
	await press(page, [...Array(7).fill("ArrowDown"), "Enter"], 90);
	await sleep(400);
	await shot("about");
	await press(page, ["Escape"]);
	await sleep(200);
	await press(page, ["Escape"]); // back home
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after settings");
	await sleep(400);
	// Launch game
	await press(page, ["Enter", "Enter"]);
	let snap = await waitForSnapshot(page, (s) => s.screen === "player" && s.startup_state === 1, 40000, "player ready");
	await waitForSnapshot(page, (s) => s.frames_presented >= 35 && s.audio_frames_pulled > 0, 20000, "frames");
	await shot("player");
	// Pause menu
	await pauseCombo(page);
	await shot("pause_menu");
	// Gallery
	await press(page, ["ArrowDown", "Enter"]);
	await waitForSnapshot(page, (s) => s.panel === "gallery", 8000, "gallery");
	await shot("gallery_empty");
	await press(page, ["Enter"]); // save slot 0
	await waitForSnapshot(page, (s) => Array.isArray(s.state_slots) && s.state_slots[0] === true, 8000, "slot saved");
	await sleep(900);
	await shot("gallery_saved");
	await press(page, ["Escape"]);
	await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause again");
	// Shaders from pause: focus returns to gallery row (index 1). Down x2 -> shaders.
	await press(page, ["ArrowDown", "ArrowDown", "Enter"]);
	await sleep(500);
	await shot("shaders");
	await press(page, ["Escape"]);
	await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause after shaders");
	await press(page, ["Escape"]); // resume
	await waitForSnapshot(page, (s) => s.paused === false, 8000, "resumed");
	// Let a few rewind keyframes accumulate then open rewind.
	await waitForSnapshot(page, (s) => Number(s.rewind_entries) >= 2, 15000, "rewind frames");
	await pauseCombo(page);
	await press(page, ["ArrowDown", "ArrowDown", "Enter"]);
	await waitForSnapshot(page, (s) => s.panel === "rewind", 8000, "rewind open");
	await shot("rewind");
	await press(page, ["Escape"]); // close rewind -> pause
	await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause after rewind");
	// Core options live from pause: focus is on rewind row (2). Down x2 -> core options.
	await press(page, ["ArrowDown", "ArrowDown", "Enter"]);
	await waitForSnapshot(page, (s) => s.panel === "core_options", 8000, "core options live");
	await shot("core_options_live");
	await press(page, ["Escape"]);
	await waitForSnapshot(page, (s) => s.panel === "pause", 8000, "pause after options");
	await press(page, ["Escape"]);
	await waitForSnapshot(page, (s) => s.paused === false, 8000, "resumed 2");
	await sleep(300);
	// Exit via pause menu
	await pauseCombo(page);
	await press(page, Array(8).fill("ArrowDown"), 70);
	await press(page, ["Enter"]);
	await waitForSnapshot(page, (s) => s.screen === "home", 8000, "home after exit");
	await sleep(400);
	// Home with recent + favorites
	await canvasHomeTabs(page);
	await shot("home_recent");
	await press(page, ["e"]);
	await sleep(400);
	await shot("home_favorites");
	// Settings -> Core options list (now cached) and panel
	await press(page, ["v"]);
	await waitForSnapshot(page, (s) => s.screen === "settings", 8000, "settings 2");
	await press(page, [...Array(14).fill("ArrowDown"), "Enter"], 80);
	await sleep(500);
	await shot("core_options_list");
	await press(page, ["Enter"]);
	await sleep(500);
	await shot("core_options_panel");
	await press(page, ["Escape", "Escape", "Escape"]);
	await sleep(400);
	await context.close();
}

async function canvasHomeTabs(page) {
	// After exiting a game the Home tab is restored (SYSTEMS); press R (e) until RECENT.
	const snap = await snapshot(page);
	if (snap && snap.screen !== "home") return;
	await page.keyboard.press("e");
	await sleep(350);
}

async function main() {
	fs.mkdirSync(OUT, { recursive: true });
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		await captureLocale(browser, server, "en", "en-US");
		await captureLocale(browser, server, "es", "es-MX");
		console.log("captures written to " + OUT);
	} catch (err) {
		console.error("capture failed: " + (err && err.stack ? err.stack : String(err)));
		process.exitCode = 1;
	} finally {
		await browser.close();
		await server.stop();
	}
}

main();
