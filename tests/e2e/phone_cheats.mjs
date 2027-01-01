#!/usr/bin/env node
// Real-phone (moto g34) cheats check: pause menu Trucos panel touch layout,
// add a cheat with the on-screen keyboard, toggle live, real DocumentsUI .cht
// import from Downloads, Android back closes dialog/keyboard/panel, remove,
// and persistence across exit + Continue (quick resume).
// Usage: adb reverse tcp:8060 tcp:8060; adb forward tcp:9222
//        localabstract:chrome_devtools_remote; node tests/e2e/phone_cheats.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import {
	projectRoot, ADB, PHONE_URL, adb, connectPhone, freshLoadPhone, evalSnap, waitPhone, sleep,
	tapRect, findRect, ensureLandscape, restoreAutoRotation, adbKey, dismissPermissionDialogs,
	uiDump, adbTap, currentFocus, phoneScreenshot
} from "./phone_lib.mjs";

function startServer(port) {
	const child = spawn(process.execPath, [path.join(projectRoot, "scripts", "serve.mjs"), String(port), path.join(projectRoot, "build", "web")], { stdio: "ignore" });
	return child;
}

let passed = 0;
let failed = 0;
function check(cond, label) {
	if (cond) { passed++; console.log("  ok " + label); }
	else { failed++; console.log("  FAIL " + label); }
}

function hasDocuments() { return currentFocus().includes("documentsui"); }

// DocumentsUI's landscape layout hides most of the file list from
// uiautomator; the existing ROM import suite uses portrait for the picker.
function setPortrait() {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", "0"]);
}

async function waitDocumentsExit(timeoutMs = 15000) {
	const deadline = Date.now() + timeoutMs;
	while (Date.now() < deadline) {
		if (!hasDocuments()) return true;
		await sleep(250);
	}
	return false;
}

// Navigate the Android DocumentsUI picker to the pushed .cht file via its
// search box (literal substring match, deterministic regardless of the last
// folder DocumentsUI remembers).
async function pickChtInDocumentsUi(name) {
	const deadline = Date.now() + 10000;
	let opened = false;
	while (Date.now() < deadline) {
		dismissPermissionDialogs();
		if (hasDocuments()) { opened = true; break; }
		await sleep(250);
	}
	if (!opened) return { opened: false, picked: false };
	// Let the picker activity finish its open animation before dumping.
	await sleep(1800);
	let searchTapped = false;
	let typed = false;
	for (let attempt = 0; attempt < 14; attempt++) {
		const ns = uiDump();
		const row = ns.find((n) => n.text === name && n.bounds[1] >= 180 && n.bounds[3] <= 1282);
		if (row) {
			adbTap(row.cx, row.cy, 100);
			await sleep(1200);
			const left = await waitDocumentsExit(15000);
			if (left) return { opened: true, picked: true };
			// Still in DocumentsUI: maybe it opened a multi-select action bar.
			const after = uiDump();
			const confirm = after.find((n) => n.text && n.text.startsWith("Seleccionar")) || after.find((n) => n.text && n.text.startsWith("Select"));
			if (confirm) { adbTap(confirm.cx, confirm.cy, 80); await sleep(1200); }
			const left2 = await waitDocumentsExit(8000);
			if (left2) return { opened: true, picked: true };
			break;
		}
		const searchBtn = ns.find((n) => n.desc === "Buscar") || ns.find((n) => n.desc === "Search");
		if (searchBtn && !searchTapped) {
			adbTap(searchBtn.cx, searchBtn.cy, 90);
			await sleep(1400);
			searchTapped = true;
			continue;
		}
		if (searchTapped && !typed) {
			const terms = name.replace(/\.cht$/i, "").split(/[^A-Za-z0-9]+/).filter(Boolean);
			adb(["shell", "input", "text", terms[0] || "phone"]);
			await sleep(2200);
			typed = true;
			continue;
		}
		if (searchTapped) {
			adb(["shell", "input", "swipe", "360", "1050", "360", "760", "500"]);
			await sleep(800);
		} else {
			await sleep(800);
		}
	}
	console.log("    picker debug: " + uiDump().filter((n) => n.text || n.desc).slice(0, 30).map((n) => (n.text || "[" + n.desc + "]") + "@" + n.bounds.join(",")).join(" | "));
	if (hasDocuments()) {
		adbKey(4);
		await sleep(800);
		if (hasDocuments()) { adbKey(4); await sleep(800); }
	}
	return { opened: true, picked: false };
}

async function main() {
	const port = 8060;
	const server = startServer(port);
	await sleep(1200);
	try {
		adb(["reverse", "tcp:8060", "tcp:8060"]);
		adb(["forward", "tcp:9222", "localabstract:chrome_devtools_remote"]);
		ensureLandscape();
		// Leftover pickers from earlier probes must not intercept touches.
		for (let i = 0; i < 4 && currentFocus().includes("documentsui"); i++) {
			adbKey(4);
			await sleep(700);
		}
		const { page, cdp } = await connectPhone();
		try {
			const origin = new URL(PHONE_URL).origin;
			await cdp.send("Storage.clearDataForOrigin", { origin, storageTypes: "all" });
		} catch (err) { console.log("  note: clearDataFromOrigin failed: " + err); }
		await freshLoadPhone(page, PHONE_URL + "/?mimi_test=1");
		dismissPermissionDialogs();
		let snap = await waitPhone(page, (s) => s.screen === "home" && s.library_ready === true, 60000, "home ready");

		const gbB64 = fs.readFileSync(path.join(projectRoot, "build", "test_roms", "synthetic_gb_rtc.gb")).toString("base64");
		await page.evaluate(async (b64) => { await window.__mimiTest.seedRom(b64, "Phone Cheat GB.gb"); }, gbB64);
		await waitPhone(page, (s) => s.library_count === 1, 15000, "seeded GB");

		// Home -> Systems -> Game Boy -> game tile.
		snap = await evalSnap(page);
		if (snap.ui.tab !== 0) {
			await tapRect(page, cdp, snap.ui.tab_rects[0]);
			snap = await waitPhone(page, (s) => s.ui && s.ui.tab === 0 && s.ui.system_rects && s.ui.system_rects.length > 0, 6000, "systems tab");
		}
		const gbIndex = (snap.ui.systems || []).indexOf("Game Boy");
		const gbChip = (snap.ui.system_rects || []).find((r) => r.index === gbIndex) || (snap.ui.system_rects || [])[0];
		if (gbChip) { await tapRect(page, cdp, gbChip); await sleep(350); }
		snap = await waitPhone(page, (s) => s.ui && s.ui.game_rects && s.ui.game_rects.length === 1, 6000, "game grid");
		await tapRect(page, cdp, snap.ui.game_rects[0]);
		await sleep(400);
		snap = await evalSnap(page);
		if (snap && snap.ui && snap.ui.resume_sheet_open) await tapRect(page, cdp, snap.ui.resume_sheet_buttons.continue);
		await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.frames_presented >= 10, 60000, "game running");

		// Pause with Android back and open Trucos from the pause menu.
		adbKey(4);
		await waitPhone(page, (s) => s.paused === true && s.panel === "pause", 8000, "paused");
		await sleep(350);
		snap = await evalSnap(page);
		const cheatsBtn = findRect(snap.ui.pause_buttons, (b) => b.id === "cheats");
		check(!!cheatsBtn && cheatsBtn.h >= 44, "pause menu has a Trucos touch button (" + JSON.stringify(cheatsBtn) + ")");
		await tapRect(page, cdp, cheatsBtn);
		snap = await waitPhone(page, (s) => s.panel === "cheats" && s.ui && s.ui.cheats_panel_open === true, 8000, "cheats panel");
		check(snap.locale === "es_MX" && snap.ui.cheat_title_text === "Trucos" && snap.ui.cheat_add_text === "Añadir truco", "phone cheats panel shows es_MX copy");
		const actions = snap.ui.cheat_action_buttons || [];
		const importBtn = actions.find((b) => b.id === "import"), addBtn = actions.find((b) => b.id === "add"), closeBtn = actions.find((b) => b.id === "close");
		check([importBtn, addBtn, closeBtn].every((b) => b && b.h >= 44 && b.w >= 100), "Trucos panel action buttons are >= 44 px touch targets");
		check(actions.every((b) => b.x >= 0 && b.y >= 0 && b.x + b.w <= snap.ui_size[0] + 1 && b.y + b.h <= snap.ui_size[1] + 1), "Trucos panel actions fit the landscape window");

		// Add dialog touch + Android back closes keyboard, then dialog, then panel layer.
		await tapRect(page, cdp, addBtn);
		snap = await waitPhone(page, (s) => s.ui && s.ui.cheat_add_open === true, 6000, "add dialog");
		check((snap.ui.cheat_add_buttons || []).every((b) => b.h >= 44), "add dialog fields/buttons are >= 44 px touch targets");
		const nameBtn = findRect(snap.ui.cheat_add_buttons, (b) => b.id === "name");
		await tapRect(page, cdp, nameBtn);
		await waitPhone(page, (s) => s.ui && s.ui.cheat_keyboard_open === true, 6000, "keyboard open");
		adbKey(4); // back cancels the keyboard only
		await waitPhone(page, (s) => s.ui && s.ui.cheat_keyboard_open === false && s.ui.cheat_add_open === true, 6000, "keyboard closed by back");
		check(true, "Android back closes the cheat keyboard and keeps the add dialog");
		adbKey(4); // back closes the add dialog
		await waitPhone(page, (s) => s.ui && s.ui.cheat_add_open === false && s.ui.cheats_panel_open === true, 6000, "dialog closed by back");
		check(true, "Android back closes the add dialog and keeps the Trucos panel");

		// Add a cheat using the virtual keyboard.
		await tapRect(page, cdp, (await evalSnap(page)).ui.cheat_action_buttons.find((b) => b.id === "add"));
		await waitPhone(page, (s) => s.ui && s.ui.cheat_add_open === true, 6000, "add dialog again");
		await tapRect(page, cdp, findRect((await evalSnap(page)).ui.cheat_add_buttons, (b) => b.id === "name"));
		await waitPhone(page, (s) => s.ui && s.ui.cheat_keyboard_open === true, 6000, "name keyboard");
		await sleep(150);
		await page.keyboard.type("Vidas");
		await sleep(150);
		await page.keyboard.press("Enter");
		await waitPhone(page, (s) => s.ui && s.ui.cheat_keyboard_open === false && s.ui.cheat_name === "Vidas", 6000, "phone name typed");
		await tapRect(page, cdp, findRect((await evalSnap(page)).ui.cheat_add_buttons, (b) => b.id === "code"));
		await waitPhone(page, (s) => s.ui && s.ui.cheat_keyboard_open === true, 6000, "code keyboard");
		await sleep(150);
		await page.keyboard.type("00A-001-0FF");
		await sleep(150);
		await page.keyboard.press("Enter");
		await waitPhone(page, (s) => s.ui && s.ui.cheat_keyboard_open === false && s.ui.cheat_code === "00A-001-0FF", 6000, "phone code typed");
		await tapRect(page, cdp, findRect((await evalSnap(page)).ui.cheat_add_buttons, (b) => b.id === "save"));
		snap = await waitPhone(page, (s) => s.ui && s.ui.cheat_add_open === false && s.ui.cheat_entries && s.ui.cheat_entries.length === 1 && s.ui.cheat_entries[0].enabled === true, 8000, "cheat saved on phone");
		check(snap.ui.cheat_toggle_labels[0] === "Vidas: Sí", "phone row label is localized and On");
		snap = await waitPhone(page, (s) => Number(s.cheats_applied) === 1, 8000, "phone worker applied cheat");
		check(Number(snap.cheats_applied) === 1 && snap.cheats_supported === true, "worker applied the phone cheat live");
		phoneScreenshot(path.join(projectRoot, "build", "screenshots", "phone_cheats.png"));

		// Toggle with touch.
		await tapRect(page, cdp, (await evalSnap(page)).ui.cheat_toggle_buttons[0]);
		await waitPhone(page, (s) => Number(s.cheats_applied) === 0 && s.ui.cheat_entries[0].enabled === false, 8000, "phone cheat off");
		await tapRect(page, cdp, (await evalSnap(page)).ui.cheat_toggle_buttons[0]);
		await waitPhone(page, (s) => Number(s.cheats_applied) === 1 && s.ui.cheat_entries[0].enabled === true, 8000, "phone cheat on");
		check(true, "touch toggling a cheat updates the worker live on the phone");

		// Real DocumentsUI .cht import from /sdcard/Download/MimiNano.
		// Switch to portrait so DocumentsUI exposes the full file list.
		setPortrait();
		snap = await waitPhone(page, (s) => s.ui_orientation === "portrait" && s.ui && s.ui.cheat_action_buttons && s.ui.cheat_action_buttons.length === 3, 8000, "portrait cheats panel");
		await sleep(400);
		const chtName = "phone_cheat.cht";
		const chtText = "[Cheats]\ncheats = 2\ncheat0_desc = \"Infinite energy\"\ncheat0_code = \"01A-002-0FF\"\ncheat0_enable = true\ncheat1_desc = \"Debug off\"\ncheat1_code = \"02A-003-0FF\"\ncheat1_enable = false\n";
		const localCht = path.join(os.tmpdir(), chtName);
		fs.writeFileSync(localCht, chtText, "utf8");
		adb(["shell", "mkdir", "-p", "/sdcard/Download/MimiNano"]);
		adb(["push", localCht, "/sdcard/Download/MimiNano/" + chtName]);
		try {
			adb(["shell", "am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE", "-d", "file:///sdcard/Download/MimiNano/" + chtName]);
		} catch (err) { /* legacy broadcast ignored on newer Android; push usually indexes automatically */ }
		await sleep(1500);
		await tapRect(page, cdp, (await evalSnap(page)).ui.cheat_action_buttons.find((b) => b.id === "import"), 90);
		const picked = await pickChtInDocumentsUi(chtName);
		check(picked.opened, "Trucos Import opens the Android DocumentsUI picker");
		check(picked.picked, "DocumentsUI picked the .cht file from Downloads");
		ensureLandscape();
		snap = await waitPhone(page, (s) => s.ui_orientation === "landscape", 8000, "landscape after picker");
		if (!picked.picked) throw new Error("DocumentsUI .cht pick failed");
		if (picked.picked) {
			snap = await waitPhone(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries.length === 3 && Number(s.cheats_applied) === 2, 20000, "phone cht imported");
			check(snap.ui.cheat_entries.length === 3 && snap.ui.cheat_entries[1].code === "01A-002-0FF" && snap.ui.cheat_entries[1].enabled === true, "DocumentsUI .cht import added the enabled entry with its code");
			check(snap.ui.cheat_entries[2].enabled === false && snap.ui.cheat_status === "cheat.imported", "disabled .cht entry kept disabled and status localized");
			check(Number(snap.cheats_applied) === 2, "worker applied both enabled phone cheats after .cht import");
			// Remove the imported disabled entry via touch.
			await tapRect(page, cdp, (await evalSnap(page)).ui.cheat_remove_buttons[2]);
			snap = await waitPhone(page, (s) => s.ui && s.ui.cheat_entries && s.ui.cheat_entries.length === 2, 8000, "phone entry removed");
			check(snap.ui.cheat_entries.length === 2 && Number(snap.cheats_applied) === 2, "touch remove drops the entry on the phone");
		}

		// Back closes the panel; back resumes; exit to Home and relaunch keeps cheats.
		adbKey(4);
		await waitPhone(page, (s) => s.panel === "pause" && s.paused === true, 6000, "phone back to pause");
		adbKey(4);
		await waitPhone(page, (s) => s.paused === false && s.panel === "", 6000, "phone resumed");
		await sleep(350);
		adbKey(4);
		await waitPhone(page, (s) => s.paused === true && s.panel === "pause", 6000, "phone paused for exit");
		await sleep(350);
		await tapRect(page, cdp, findRect((await evalSnap(page)).ui.pause_buttons, (b) => b.id === "exit"));
		snap = await waitPhone(page, (s) => s.screen === "home" && s.has_session === false, 12000, "phone home after exit");
		const tile = (snap.ui.game_rects || []).find((r) => r.selected) || (snap.ui.game_rects || [])[0];
		await tapRect(page, cdp, tile);
		snap = await waitPhone(page, (s) => s.ui && s.ui.resume_sheet_open === true, 6000, "phone resume sheet");
		await sleep(350);
		await tapRect(page, cdp, snap.ui.resume_sheet_buttons.continue);
		snap = await waitPhone(page, (s) => s.screen === "player" && s.startup_state === 1 && s.ui && s.ui.resume_loaded === true, 60000, "phone continue");
		snap = await waitPhone(page, (s) => s.cheats_supported === true && Number(s.cheats_applied) === 2, 10000, "phone cheats re-applied on relaunch");
		check(Number(snap.cheats_applied) === 2, "saved cheats re-applied after phone relaunch (" + snap.cheats_applied + ")");
		await sleep(400);
		adbKey(4);
		await waitPhone(page, (s) => s.paused === true && s.panel === "pause", 8000, "paused after relaunch");
		await sleep(350);
		await tapRect(page, cdp, findRect((await evalSnap(page)).ui.pause_buttons, (b) => b.id === "cheats"));
		snap = await waitPhone(page, (s) => s.ui && s.ui.cheats_panel_open === true, 8000, "phone cheats persisted");
		check(snap.ui.cheat_entries.length === 2 && snap.ui.cheat_entries[0].name === "Vidas" && snap.ui.cheat_entries[0].enabled === true, "cheat profile persisted on the phone");
		adbKey(4);
		await sleep(300);
		adbKey(4);
	} finally {
		try { restoreAutoRotation(); } catch (err) { /* ignore */ }
		try { server.kill(); } catch (err) { /* ignore */ }
	}
	console.log("[phone_cheats] " + passed + " passed, " + failed + " failed");
	process.exit(failed === 0 ? 0 : 1);
}

main().catch((err) => {
	console.error("FAIL phone_cheats: " + (err && err.stack ? err.stack : String(err)));
	try { restoreAutoRotation(); } catch (e) { /* ignore */ }
	process.exit(1);
});
