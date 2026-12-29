#!/usr/bin/env node
// Import the real ROM library from D:\ROM into the phone PWA through the real
// Android DocumentsUI picker (multi-select per folder). The zips were pushed
// over USB to /sdcard/Download/MimiNano/roms/<Folder>/ and indexed in
// MediaStore; every selected file is read by the page's file input and stored
// by the app in IndexedDB.
// Usage: [MIMI_PHONE_URL=https://origin] node tests/e2e/phone_import_roms.mjs [--fresh]
// Writes build/screenshots/phone/import_roms_report.json and prints progress.
import fs from "node:fs";
import path from "node:path";
import {
	projectRoot, connectPhone, waitPhone, sleep, evalSnap, tapRect, adb, adbTap, uiDump,
	currentFocus, dismissPermissionDialogs
} from "./phone_lib.mjs";

const shotDir = path.join(projectRoot, "build", "screenshots", "phone");
const fresh = process.argv.includes("--fresh");
const manifest = JSON.parse(fs.readFileSync(path.join(projectRoot, "build", "roms_manifest.json"), "utf8"));
const folders = ["NES", "GameBoy", "GameBoyColor", "SNES", "GameBoyAdvance"];
const report = { startedAt: new Date().toISOString(), origin: process.env.MIMI_PHONE_URL || "http://localhost:8060", fresh, folders: {}, errors: [] };

function setPortrait() {
	adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
	adb(["shell", "settings", "put", "system", "user_rotation", "0"]);
}
function hasDocuments() { return currentFocus().includes("documentsui"); }

async function getLib(page) {
	return await page.evaluate(async () => JSON.parse(await window.MimiBridge.listRoms()).map((r) => ({ id: r.id, name: r.name, system: r.system, title: r.title, size: r.size })));
}
async function getStatus(page) {
	return await page.evaluate(() => window.MimiBridge.getImportStatus()).then((s) => JSON.parse(s)).catch(() => ({}));
}

async function ensureHome(page) {
	for (let i = 0; i < 6; i++) {
		const s = await evalSnap(page);
		if (s && s.screen === "home" && s.ui && s.ui.add_button_rect && s.ui.add_button_rect.w > 0) return s;
		if (hasDocuments()) { adb(["shell", "input", "keyevent", "4"]); await sleep(1000); continue; }
		await page.keyboard.press("Escape").catch(() => {});
		await sleep(700);
		try { await waitPhone(page, (x) => x.screen === "home" && x.ui && x.ui.add_button_rect, 8000, "home"); } catch (e) { /* retry */ }
	}
	const s = await evalSnap(page);
	if (!s || s.screen !== "home") throw new Error("could not return to Home (screen=" + (s && s.screen) + ")");
	return s;
}

async function openPicker(page, cdp) {
	dismissPermissionDialogs();
	const s = await ensureHome(page);
	await page.bringToFront().catch(() => {});
	await sleep(400);
	await tapRect(page, cdp, s.ui.add_button_rect, 80);
	const deadline = Date.now() + 15000;
	while (Date.now() < deadline) {
		dismissPermissionDialogs();
		if (hasDocuments()) { await sleep(1000); return true; }
		await sleep(250);
	}
	return false;
}

function crumbsOf(nodes) {
	return nodes.filter((n) => n.text && n.bounds[1] > 1180 && n.text !== "Seleccionar" && !n.text.startsWith("Seleccionar"));
}

async function gotoImportFolder(folder) {
	for (let step = 0; step < 14; step++) {
		dismissPermissionDialogs();
		const nodes = uiDump();
		const crumbs = crumbsOf(nodes);
		const lastCrumb = crumbs.length ? crumbs[crumbs.length - 1].text : "";
		if (lastCrumb === folder) {
			// Wait for entries to appear (DocumentsUI briefly shows "Sin elementos").
			for (let w = 0; w < 8; w++) {
				const ns = uiDump();
				if (ns.some((n) => n.text && n.text.endsWith(".zip"))) {
					// Let the folder-open animation settle so the accessibility
					// tree lists every visible row (not a mid-transition subset).
					await sleep(950);
					return uiDump();
				}
				await sleep(500);
			}
			return uiDump();
		}
		const romsCrumb = crumbs.find((c) => c.text === "roms");
		if (romsCrumb) {
			if (lastCrumb === "roms" || lastCrumb === "MimiNano" || lastCrumb === "Descargas") {
				const target = nodes.find((n) => n.text === folder && n.bounds[1] > 360 && n.bounds[1] < 1280);
				if (target) { adbTap(target.cx, target.cy, 90); await sleep(1500); continue; }
			}
			adbTap(romsCrumb.cx, romsCrumb.cy, 80);
			await sleep(1200);
			continue;
		}
		// Not under roms yet: try the roms folder entry, then MimiNano entry.
		const romsFolder = nodes.find((n) => n.text === "roms" && n.bounds[1] > 360 && n.bounds[1] < 1280);
		if (romsFolder) { adbTap(romsFolder.cx, romsFolder.cy, 90); await sleep(1500); continue; }
		const mimiCrumb = crumbs.find((c) => c.text === "MimiNano");
		const mimiFolder = nodes.find((n) => n.text === "MimiNano" && n.bounds[1] > 360 && n.bounds[3] < 1285);
		if (mimiFolder) { adbTap(mimiFolder.cx, mimiFolder.cy, 90); await sleep(1400); continue; }
		if (mimiCrumb) { adbTap(mimiCrumb.cx, mimiCrumb.cy, 80); await sleep(1200); continue; }
		const roots = nodes.find((n) => n.desc === "Mostrar raíces");
		if (roots) {
			adbTap(roots.cx, roots.cy, 80); await sleep(1000);
			const ns = uiDump(); const dl = ns.find((n) => n.text === "Descargas");
			if (dl) { adbTap(dl.cx, dl.cy, 80); await sleep(1300); }
			continue;
		}
		// DocumentsUI can open directly inside the remembered last folder.
		if (nodes.some((n) => n.text && n.text.endsWith(".zip"))) {
			if (lastCrumb === folder) return nodes;
			// Remembered folder is something else: go up via breadcrumb "roms" or parent.
			const crumb = crumbs[0];
			if (crumb) { adbTap(crumb.cx, crumb.cy, 80); await sleep(1200); continue; }
		}
		await sleep(700);
	}
	throw new Error("could not navigate DocumentsUI to folder " + folder);
}

// Rows actually inside the list viewport (above the top app bar, below the
// bottom breadcrumb/action bar). uiautomator reports rows scrolled under the
// translucent top bar; those are not tappable.
function visibleZipRows(nodes) {
	const out = [];
	const seen = new Set();
	for (const n of nodes) {
		if (!n.text || !n.text.endsWith(".zip")) continue;
		if (n.bounds[1] < 200 || n.bounds[3] > 1282) continue;
		// uiautomator sometimes exposes the same row twice (item + child);
		// keep one node per text+position so multi-select never taps a row
		// twice (which would toggle it off).
		const key = n.text + "|" + n.bounds.join(",");
		if (seen.has(key)) continue;
		seen.add(key);
		out.push(n);
	}
	out.sort((a, b) => a.bounds[1] - b.bounds[1]);
	return out;
}
function allZipTexts(nodes) {
	const out = [];
	const seen = new Set();
	for (const n of nodes) {
		if (!n.text || !n.text.endsWith(".zip") || n.bounds[3] <= 100 || n.bounds[1] >= 1290) continue;
		if (seen.has(n.text)) continue;
		seen.add(n.text);
		out.push(n.text);
	}
	return out;
}

async function scrollList(dir) {
	// dir 'down' scrolls to later files; 'up' returns toward the top. A slow,
	// short drag (~4 rows of the 98px list) avoids the fling momentum that
	// would skip rows between pages; every row therefore passes through the
	// middle of the list viewport on some page.
	if (dir === "down") adb(["shell", "input", "swipe", "360", "1000", "360", "750", "1200"]);
	else adb(["shell", "input", "swipe", "360", "650", "360", "1100", "300"]);
	await sleep(950);
}

// Scroll the picker all the way to the top (first archive visible).
async function scrollPickerToTop(sortedFirstZip) {
	let prev = "";
	for (let i = 0; i < 8; i++) {
		const nodes = uiDump();
		const rows = visibleZipRows(nodes);
		const all = allZipTexts(nodes);
		const first = all.length ? all[0] : (rows.length ? rows[0].text : "");
		if (first === sortedFirstZip) return nodes;
		if (i > 0 && first === prev) return nodes;
		prev = first;
		await scrollList("up");
	}
	return uiDump();
}

async function waitBatchImported(page, innerNames, timeoutMs = 180000) {
	const start = Date.now();
	const want = new Set(innerNames);
	let lastLog = 0;
	let st = null;
	let sawBusy = false;
	let idlePolls = 0;
	let lastFound = -1;
	while (Date.now() - start < timeoutMs) {
		const lib = await getLib(page);
		const have = new Set(lib.map((r) => r.name));
		const missing = [...want].filter((n) => !have.has(n));
		st = await getStatus(page).catch(() => ({}));
		if (st && st.busy === true) sawBusy = true;
		if (missing.length === 0) {
			for (let k = 0; k < 30; k++) {
				const s2 = await getStatus(page);
				if (s2 && s2.busy === false) break;
				await sleep(300);
			}
			st = await getStatus(page);
			return { lib: await getLib(page), st, missing: [] };
		}
		const foundNow = want.size - missing.length;
		if (st && st.busy === false && (sawBusy || foundNow > 0 || foundNow !== lastFound || Date.now() - start > 15000)) idlePolls++;
		else idlePolls = 0;
		if (foundNow > 0) sawBusy = true;
		lastFound = foundNow;
		// Import finished (not busy) and nothing new is arriving: some selected
		// row was not imported (e.g. a missed picker tap). Stop early.
		if (idlePolls >= 5) {
			return { lib, st, missing };
		}
		const waited = Date.now() - start;
		if (waited - lastLog > 15000) {
			lastLog = waited;
			console.log("      ...waiting for " + missing.length + " file(s) busy=" + st.busy + " done=" + st.done + "/" + st.total + " (" + Math.round(waited / 1000) + "s)");
		}
		await sleep(500);
	}
	return { lib: await getLib(page), st: await getStatus(page), missing: innerNames };
}

async function importBatch(page, folder, files, selectNodes) {
	// Long-press the first row, then tap the rest (DocumentsUI multi-select).
	const first = selectNodes[0];
	adbTap(first.cx, first.cy, 900);
	await sleep(900);
	for (let k = 1; k < selectNodes.length; k++) {
		let n = null;
		for (let attempt = 0; attempt < 3 && !n; attempt++) {
			const nodes = uiDump();
			n = nodes.find((x) => x.text === selectNodes[k].text && x.bounds[1] >= 200 && x.bounds[3] <= 1282) || null;
			if (!n) await sleep(350);
		}
		if (!n) { console.log("    WARN row vanished before tap: " + selectNodes[k].text); continue; }
		adbTap(n.cx, n.cy, 70);
		await sleep(500);
	}
	// If selection mode dropped (a row was toggled off), re-enter it by
	// long-pressing one of the selected rows again.
	let check = uiDump();
	if (!check.some((n) => n.text && n.text.startsWith("Seleccionar"))) {
		const retry = check.find((n) => n.text === selectNodes[0].text && n.bounds[1] >= 395 && n.bounds[3] <= 1282);
		if (retry) { adbTap(retry.cx, retry.cy, 900); await sleep(800); }
	}
	let nodes = uiDump();
	let confirm = nodes.find((n) => n.text && n.text.startsWith("Seleccionar"));
	if (!confirm) { await sleep(800); nodes = uiDump(); confirm = nodes.find((n) => n.text && n.text.startsWith("Seleccionar")); }
	if (!confirm) throw new Error("Select button not found after selecting batch in " + folder);
	adbTap(confirm.cx, confirm.cy, 90);
	await sleep(1000);
	const leaveDeadline = Date.now() + 20000;
	while (Date.now() < leaveDeadline && hasDocuments()) await sleep(300);
	if (hasDocuments()) { console.log("    picker still open after confirm; waiting longer"); await sleep(3000); }
	return await waitBatchImported(page, selectNodes.map((n) => files.find((f) => f.zip === n.text).inner));
}

// Single-file import: tap one archive in normal (non-selection) mode. The
// picker closes immediately and the importer stores that one file; far more
// deterministic than multi-select for the last few titles.
async function importSingleFile(page, cdp, folder, file, sortedFirst, folderZipSet) {
	const opened = await openPicker(page, cdp);
	if (!opened) throw new Error("picker did not open for single " + folder);
	await gotoImportFolder(folder);
	await scrollPickerToTop(sortedFirst);
	let found = null;
	let prevTexts = null;
	let sameCount = 0;
	report.singleDebug = [];
	for (let pageIdx = 0; pageIdx < 24 && !found; pageIdx++) {
		const nodes = uiDump();
		const texts = allZipTexts(nodes);
		const rows = visibleZipRows(nodes).filter((n) => folderZipSet.has(n.text));
		report.singleDebug.push({ folder, page: pageIdx, want: file.zip, rows: rows.map((r) => r.text), all: texts.length });
		found = rows.find((n) => n.text === file.zip) || null;
		if (found) break;
		if (prevTexts != null && prevTexts.join("|") === texts.join("|")) {
			sameCount += 1;
			if (sameCount >= 5) break;
		} else {
			sameCount = 0;
		}
		prevTexts = texts;
		await scrollList("down");
	}
	if (!found) {
		// Scroll missed the row (DocumentsUI sometimes flakes on synthetic
		// swipes): use the picker's own search box, which is deterministic and
		// works regardless of list height/position.
		const nodes0 = uiDump();
		const searchBtn = nodes0.find((n) => n.desc === "Buscar") || nodes0.find((n) => n.desc === "Search");
		if (searchBtn) {
			adbTap(searchBtn.cx, searchBtn.cy, 80);
			await sleep(900);
			// DocumentsUI search is a literal substring match: use the longest
			// run of space-separated alphanumeric words from the file name
			// (keeps punctuation out, e.g. "Super Castlevania IV", "Silver Version").
			const baseName = file.zip.replace(/\.zip$/i, "");
			const runs = (baseName.match(/[A-Za-z0-9]+(?: [A-Za-z0-9]+)+/g) || []).slice().sort((a, b) => b.length - a.length);
			const oneWord = (baseName.split(/[^A-Za-z0-9]+/).filter(Boolean).sort((a, b) => b.length - a.length)[0] || "");
			const tokens = (runs[0] || oneWord).replace(/ /g, "%s");
			adb(["shell", "input", "text", tokens]);
			await sleep(1900);
			for (let sIdx = 0; sIdx < 10 && !found; sIdx++) {
				const ns = uiDump();
				found = ns.find((n) => n.text === file.zip && n.bounds[1] >= 200 && n.bounds[3] <= 1282) || null;
				if (!found) {
					adb(["shell", "input", "swipe", "360", "1000", "360", "750", "600"]);
					await sleep(900);
				}
			}
		}
	}
	if (!found) {
		if (hasDocuments()) { adb(["shell", "input", "keyevent", "4"]); await sleep(800); if (hasDocuments()) { adb(["shell", "input", "keyevent", "4"]); await sleep(1200); } }
		throw new Error("single-file row not visible for " + file.zip + " (pages=" + JSON.stringify(report.singleDebug.slice(-3)) + ")");
	}
	adbTap(found.cx, found.cy, 80);
	await sleep(900);
	const leaveDeadline = Date.now() + 20000;
	while (Date.now() < leaveDeadline && hasDocuments()) await sleep(250);
	if (hasDocuments()) { console.log("    picker still open after single tap; waiting"); await sleep(2500); }
	const start = Date.now();
	while (Date.now() - start < 120000) {
		const lib = await getLib(page);
		if (lib.some((r) => r.name === file.inner)) {
			for (let k = 0; k < 30; k++) { const st = await getStatus(page); if (st && st.busy === false) break; await sleep(300); }
			return await getStatus(page);
		}
		await sleep(600);
	}
	throw new Error("single-file import did not persist " + file.inner);
}

async function main() {
	fs.mkdirSync(shotDir, { recursive: true });
	const { browser, page, cdp } = await connectPhone();
	try {
		if (fresh) {
			const before = await getLib(page).catch(() => []);
			await page.evaluate(async () => {
				const roms = JSON.parse(await window.MimiBridge.listRoms());
				for (const r of roms) { try { await Promise.resolve(window.MimiBridge.deleteRom(r.id)); } catch (e) { /* ignore */ } }
				await window.MimiBridge.refreshLibrary();
			});
			await sleep(1200);
			const after = await getLib(page);
			console.log("fresh: removed", before.length, "existing ROMs; remaining", after.length);
		}
		setPortrait();
		await sleep(2500);
		await ensureHome(page);
		await waitPhone(page, (s) => s.ui && s.ui.tab_rects && s.ui_size && s.ui_size[0] < s.ui_size[1], 12000, "portrait UI");
		let lib = await getLib(page);
		console.log("origin:", page.url(), "| start library size", lib.length);

		for (const folder of folders) {
			const files = manifest.files.filter((f) => f.folder === folder).slice().sort((a, b) => a.zip.localeCompare(b.zip));
			const allInner = new Set(files.map((f) => f.inner));
			const byZip = new Map(files.map((f) => [f.zip, f]));
			const sortedFirst = files[0].zip;
			const folderReport = { expected: files.length, batches: [], imported: 0, failed: [] };
			report.folders[folder] = folderReport;
			console.log("== folder", folder, files.length, "files");
			let guard = 0;
			while (guard++ < 40) {
				lib = await getLib(page);
				const have = new Set(lib.map((r) => r.name));
				const remaining = files.filter((f) => !have.has(f.inner));
				if (remaining.length === 0) break;
				const folderZipSet = new Set(files.map((f) => f.zip));
				// The last handful of titles (or an explicit env request) use
				// deterministic single-file picks instead of multi-select.
				if ((remaining.length <= 12 && process.env.MIMI_IMPORT_SINGLE !== "0") || process.env.MIMI_IMPORT_SINGLE === "1") {
					const file = remaining[0];
					console.log("    single", folder, file.zip);
					const st = await importSingleFile(page, cdp, folder, file, sortedFirst, folderZipSet);
					lib = await getLib(page);
					const okOne = lib.some((r) => r.name === file.inner);
					console.log("    single result: " + (okOne ? "imported" : "MISSING") + " status=" + JSON.stringify({ total: st.total, added: st.added, dup: st.skippedDuplicates, errors: (st.errors || []).slice(0, 2) }));
					folderReport.batches.push({ folder, selected: [file.zip], total: st.total, added: st.added, duplicates: st.skippedDuplicates, errors: (st.errors || []).slice(0, 5) });
					if (!okOne) {
						report.errors.push({ folder, selected: [file.zip], status: { added: st.added, errors: st.errors } });
						folderReport.failed.push(file.zip);
					}
					folderReport.imported = lib.filter((r) => allInner.has(r.name)).length;
					console.log("    folder progress:", folderReport.imported + "/" + files.length, "library total", lib.length);
					if (!okOne && guard > 20) throw new Error("stuck importing single " + file.zip);
					continue;
				}
				const remainingZips = new Set(remaining.map((f) => f.zip));
				const opened = await openPicker(page, cdp);
				if (!opened) throw new Error("picker did not open for " + folder);
				await gotoImportFolder(folder);
				let nodes = await scrollPickerToTop(sortedFirst);
				let importedThisOpen = false;
				let prevTexts = null;
				for (let pageIdx = 0; pageIdx < 8; pageIdx++) {
					nodes = uiDump();
					const texts = allZipTexts(nodes);
					const rows = visibleZipRows(nodes).filter((n) => byZip.has(n.text));
					const selectRows = rows.filter((n) => remainingZips.has(n.text)).slice(0, 10);
					if (selectRows.length > 0) {
						console.log("    batch", folder, selectRows.map((r) => r.text).join(" | ").slice(0, 150));
						const res = await importBatch(page, folder, files, selectRows);
						const addedNow = selectRows.map((n) => byZip.get(n.text).inner).filter((inner) => res.lib.some((r) => r.name === inner));
						console.log("    batch result: imported=" + addedNow.length + "/" + selectRows.length + " library=" + res.lib.length + " status=" + JSON.stringify({ total: res.st.total, added: res.st.added, dup: res.st.skippedDuplicates, unsup: res.st.skippedUnsupported, errors: (res.st.errors || []).slice(0, 3) }));
						folderReport.batches.push({ folder, selected: selectRows.map((n) => n.text), total: res.st.total, added: res.st.added, duplicates: res.st.skippedDuplicates, unsupported: res.st.skippedUnsupported, errors: (res.st.errors || []).slice(0, 5), missing: res.missing });
						if (res.missing.length || (res.st.errors || []).length) {
							report.errors.push({ folder, selected: selectRows.map((n) => n.text), missing: res.missing, status: { added: res.st.added, dup: res.st.skippedDuplicates, unsup: res.st.skippedUnsupported, errors: res.st.errors } });
							if (res.missing.length) {
								// Avoid an endless loop on file(s) that failed to persist.
								console.log("    !! files did not persist, skipping for now: " + res.missing.join(", "));
								for (const inner of res.missing) { const f = files.find((x) => x.inner === inner); if (f) folderReport.failed.push(f.zip); }
							}
						}
						folderReport.imported = res.lib.filter((r) => allInner.has(r.name)).length;
						console.log("    folder progress:", folderReport.imported + "/" + files.length, "library total", res.lib.length);
						importedThisOpen = true;
						break;
					}
					if (prevTexts != null && prevTexts.join("|") === texts.join("|")) {
						// Bottom of the list reached with nothing to select.
						break;
					}
					prevTexts = texts;
					await scrollList("down");
				}
				if (!importedThisOpen) {
					const libNow = await getLib(page);
					const haveNow = new Set(libNow.map((r) => r.name));
					const missingNow = files.filter((f) => !haveNow.has(f.inner));
					if (missingNow.length === 0) {
						if (hasDocuments()) { adb(["shell", "input", "keyevent", "4"]); await sleep(1200); }
						break;
					}
					console.log("    no selectable rows this pass; missing=" + missingNow.map((m) => m.zip).join(" | ").slice(0, 220));
					console.log("    last visible texts: " + JSON.stringify(allZipTexts(uiDump()).slice(0, 24)));
					if (hasDocuments()) { adb(["shell", "input", "keyevent", "4"]); await sleep(1200); }
					if (guard > 25) throw new Error("stuck importing " + folder + " remaining=" + missingNow.length);
				}
			}
			// Final verification for the folder.
			lib = await getLib(page);
			const missing = files.filter((f) => !lib.some((r) => r.name === f.inner));
			if (missing.length) {
				console.log("  !! folder", folder, "missing", missing.length, missing.slice(0, 5).map((m) => m.zip));
				folderReport.failed = missing.map((m) => m.zip);
				report.errors.push({ folder, missing: missing.map((m) => m.zip) });
			}
			folderReport.imported = lib.filter((r) => allInner.has(r.name)).length;
			console.log("  folder done", folder, folderReport.imported + "/" + files.length);
		}
		lib = await getLib(page);
		const counts = {};
		for (const r of lib) counts[r.system] = (counts[r.system] || 0) + 1;
		report.finalCounts = counts;
		report.finalTotal = lib.length;
		report.expectedSystems = manifest.systems;
		report.expectedTotal = manifest.total;
		console.log("FINAL library:", lib.length, JSON.stringify(counts));
		report.ok = lib.length === manifest.total && Object.entries(manifest.systems).every(([k, v]) => counts[k] === v);
		await sleep(600);
		try { await page.screenshot({ path: path.join(shotDir, "import_final_home.png") }); } catch (e) { /* ignore */ }
	} catch (err) {
		report.errors.push({ fatal: String(err && err.stack ? err.stack : err) });
		console.log("FATAL", err && err.stack ? err.stack : String(err));
		try { console.log("  focus:", currentFocus()); } catch (e) { /* ignore */ }
	} finally {
		report.finishedAt = new Date().toISOString();
		fs.writeFileSync(path.join(shotDir, "import_roms_report.json"), JSON.stringify(report, null, 2));
		await browser.close().catch(() => {});
	}
	process.exit(report.ok ? 0 : 1);
}

main();
