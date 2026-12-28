// Shared helpers for real-device tests: drive the installed Chrome on the
// Android phone through the DevTools socket forwarded with
//   adb forward tcp:9222 localabstract:chrome_devtools_remote
// and the page served on the phone via `adb reverse tcp:8060 tcp:8060`.
// Playwright's connectOverCDP attaches to that Chrome; touch input goes
// through CDP Input.dispatchTouchEvent (real touch pipeline in the page).
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import crypto from "node:crypto";

const require = createRequire(new URL("../../package.json", import.meta.url));
const { chromium } = require("playwright-core");

export const projectRoot = path.resolve(new URL("../..", import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1"));
export const ADB = process.env.MIMI_ADB || "C:/Users/Laptop/AppData/Local/Android/Sdk/platform-tools/adb.exe";
export const DEVICE = process.env.MIMI_DEVICE || "ZY32JL6FX5";
export const PHONE_URL = process.env.MIMI_PHONE_URL || "http://localhost:8060";

export function adb(args, opts = {}) {
	return execFileSync(ADB, ["-s", DEVICE, ...args], { encoding: "utf8", timeout: opts.timeout || 30000 });
}

// Force the phone page to load the latest export in build/web: drop the
// service worker + caches so the first navigation fetches from the PC server,
// then one reload so the freshly installed service worker controls the page.
// IndexedDB (imported library, IDBFS user://) is preserved.
export async function freshLoadPhone(page, url) {
	try {
		await page.evaluate(async () => {
			try { for (const r of await navigator.serviceWorker.getRegistrations()) await r.unregister(); } catch (e) { /* ignore */ }
			try { for (const k of await caches.keys()) await caches.delete(k); } catch (e) { /* ignore */ }
		});
	} catch (err) { /* ignore */ }
	await page.goto(url, { waitUntil: "load", timeout: 120000 });
	await sleep(1000);
	await page.reload({ waitUntil: "load", timeout: 120000 });
}

// Decode an 8-bit RGBA non-interlaced PNG (Android screencap format) into
// { width, height, rgba } for pixel comparisons. Uses only Node's zlib.
export function decodePng(buf) {
	let pos = 8;
	let width = 0, height = 0, bitDepth = 0, colorType = 0;
	const idat = [];
	while (pos + 8 <= buf.length) {
		const len = buf.readUInt32BE(pos);
		const type = buf.toString("ascii", pos + 4, pos + 8);
		const data = buf.subarray(pos + 8, pos + 8 + len);
		if (type === "IHDR") {
			width = data.readUInt32BE(0);
			height = data.readUInt32BE(4);
			bitDepth = data[8];
			colorType = data[9];
		} else if (type === "IDAT") {
			idat.push(data);
		} else if (type === "IEND") {
			break;
		}
		pos += 12 + len;
	}
	if (bitDepth !== 8 || (colorType !== 6 && colorType !== 2)) throw new Error("unsupported PNG format depth=" + bitDepth + " type=" + colorType);
	const bpp = colorType === 6 ? 4 : 3;
	const raw = zlib.inflateSync(Buffer.concat(idat));
	const stride = width * bpp;
	const out = Buffer.alloc(width * height * 4);
	let prev = Buffer.alloc(stride);
	for (let y = 0; y < height; y++) {
		const filter = raw[y * (stride + 1)];
		const line = Buffer.from(raw.subarray(y * (stride + 1) + 1, y * (stride + 1) + 1 + stride));
		for (let x = 0; x < stride; x++) {
			const a = x >= bpp ? line[x - bpp] : 0;
			const b = prev[x];
			const c = x >= bpp ? prev[x - bpp] : 0;
			let v = line[x];
			if (filter === 1) v = (v + a) & 255;
			else if (filter === 2) v = (v + b) & 255;
			else if (filter === 3) v = (v + ((a + b) >> 1)) & 255;
			else if (filter === 4) {
				const p = a + b - c;
				const pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
				const pr = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
				v = (v + pr) & 255;
			}
			line[x] = v;
		}
		for (let x = 0; x < width; x++) {
			out[(y * width + x) * 4] = line[x * bpp];
			out[(y * width + x) * 4 + 1] = line[x * bpp + 1];
			out[(y * width + x) * 4 + 2] = line[x * bpp + 2];
			out[(y * width + x) * 4 + 3] = bpp === 4 ? line[x * bpp + 3] : 255;
		}
		prev = line;
	}
	return { width, height, rgba: out };
}

export function phoneScreenshot(outPath) {
	fs.mkdirSync(path.dirname(outPath), { recursive: true });
	const buf = execFileSync(ADB, ["-s", DEVICE, "exec-out", "screencap", "-p"], { timeout: 30000, maxBuffer: 64 * 1024 * 1024 });
	fs.writeFileSync(outPath, buf);
	return outPath;
}

export async function connectPhone() {
	// Chrome's DevTools socket only answers while Chrome is in the foreground.
	try {
		if (!currentFocus().includes("chrome")) {
			adb(["shell", "am", "start", "-n", "com.android.chrome/com.google.android.apps.chrome.Main", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER"]);
			await sleep(1600);
		}
	} catch (err) { /* ignore */ }
	const browser = await chromium.connectOverCDP("http://127.0.0.1:9222");
	const contexts = browser.contexts();
	const ctx = contexts[0];
	const pages = ctx.pages();
	let page = pages.find((p) => p.url().startsWith(PHONE_URL));
	if (!page) page = pages.find((p) => /Mimi Nano/.test(p.url())) || pages[0];
	const cdp = await ctx.newCDPSession(page);
	return { browser, context: ctx, page, cdp };
}

export async function evalSnap(page) {
	try {
		return await page.evaluate(() => (window.__mimiTest && window.__mimiTest.snapshot) ? window.__mimiTest.snapshot() : null);
	} catch (err) {
		return null;
	}
}

export async function waitPhone(page, pred, timeoutMs, label) {
	const deadline = Date.now() + timeoutMs;
	let last = null;
	while (Date.now() < deadline) {
		last = await evalSnap(page);
		if (last && pred(last)) return last;
		await sleep(200);
	}
	throw new Error("phone timeout waiting for " + label + "; last=" + JSON.stringify(last).slice(0, 700));
}

export function sleep(ms) {
	return new Promise((r) => setTimeout(r, ms));
}

// Tap a point given in 480x270 canvas coordinates; converts through the
// Godot canvas element's bounding rect (accounts for letterboxing).
export async function canvasTap(page, cdp, cx, cy, holdMs = 70, fingerId = 1) {
	const info = await page.evaluate(() => {
		const ds = window.MimiBridge.getDebugState();
		let st = null;
		try { st = JSON.parse(ds); } catch (e) { st = null; }
		const c = document.querySelector("canvas");
		const r = c ? c.getBoundingClientRect() : { left: 0, top: 0, width: innerWidth, height: innerHeight };
		return {
			left: r.left, top: r.top, width: r.width, height: r.height,
			iw: innerWidth, ih: innerHeight, dpr: devicePixelRatio,
			// Godot logical viewport (GDScript key) or JS viewport fallback.
			lw: st && st.viewport && st.viewport.length === 2 ? st.viewport[0] : 0,
			lh: st && st.viewport && st.viewport.length === 2 ? st.viewport[1] : 0,
			fit: st && st.fit_rect ? st.fit_rect : null,
			hasSnapshot: !!st
		};
	});
	// Note: bridge debug state is written by App; its "viewport" is Godot
	// logical units. If the debug state is absent fall back to the canvas rect.
	let x;
	let y;
	if (info.fit && info.lw > 0 && info.lh > 0) {
		const sx = info.width / info.lw;
		const sy = info.height / info.lh;
		x = info.left + (info.fit.x + (cx / 480) * info.fit.w) * sx;
		y = info.top + (info.fit.y + (cy / 270) * info.fit.h) * sy;
	} else {
		const s = Math.min(info.width / 480, info.height / 270);
		x = info.left + (info.width - 480 * s) / 2 + cx * s;
		y = info.top + (info.height - 270 * s) / 2 + cy * s;
	}
	await touch(cdp, "touchStart", [{ x, y, id: fingerId }]);
	await sleep(holdMs);
	await touch(cdp, "touchEnd", []);
	await sleep(120);
	return { x, y };
}

export async function touch(cdp, type, points) {
	await cdp.send("Input.dispatchTouchEvent", { type, touchPoints: points.map((p) => ({ x: Math.round(p.x), y: Math.round(p.y), id: p.id })) });
}

// ---- Android UI automation (DocumentsUI file picker, system keys) ---------

export function ensureLandscape() {
	// Lock the display to landscape (rotation 1 = 90 degrees).
	try {
		adb(["shell", "settings", "put", "system", "accelerometer_rotation", "0"]);
		adb(["shell", "settings", "put", "system", "user_rotation", "1"]);
	} catch (err) { /* ignore */ }
}

export function restoreAutoRotation() {
	try {
		adb(["shell", "settings", "put", "system", "accelerometer_rotation", "1"]);
		adb(["shell", "settings", "put", "system", "user_rotation", "0"]);
	} catch (err) { /* ignore */ }
}

export function currentFocus() {
	const out = adb(["shell", "dumpsys", "window"]);
	const line = out.split("\n").find((l) => l.includes("mCurrentFocus=")) || "";
	// e.g. "  mCurrentFocus=Window{fb74d2f u0 com.android.chrome/com.google.android.apps.chrome.Main}"
	const m = line.match(/mCurrentFocus=Window\{[^}]*\s(\S+)\}/);
	if (m) return m[1];
	const app = out.split("\n").find((l) => l.includes("mFocusedApp=")) || "";
	const m2 = app.match(/mFocusedApp=ActivityRecord\{[^}]*\s(\S+)\}/);
	return m2 ? m2[1] : "";
}

export function uiDump() {
	adb(["shell", "uiautomator", "dump", "/sdcard/ui.xml"], { timeout: 15000 });
	const xml = adb(["shell", "cat", "/sdcard/ui.xml"], { timeout: 15000 });
	const nodes = [];
	const re = /<node ([^>]*)>/g;
	let m;
	while ((m = re.exec(xml))) {
		const a = m[1];
		const text = (a.match(/text="([^"]*)"/) || [])[1] || "";
		const desc = (a.match(/content-desc="([^"]*)"/) || [])[1] || "";
		const bounds = (a.match(/bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/) || []).slice(1).map(Number);
		if (bounds.length !== 4) continue;
		const cx = (bounds[0] + bounds[2]) / 2;
		const cy = (bounds[1] + bounds[3]) / 2;
		nodes.push({ text, desc, bounds, cx, cy });
	}
	return nodes;
}

export function findUiNode(nodes, needle) {
	return nodes.find((n) => n.text === needle) || nodes.find((n) => n.desc === needle) || nodes.find((n) => n.text.includes(needle)) || nodes.find((n) => n.desc.includes(needle)) || null;
}

export function adbTap(x, y, holdMs = 80) {
	adb(["shell", "input", "swipe", String(Math.round(x)), String(Math.round(y)), String(Math.round(x)), String(Math.round(y)), String(holdMs)]);
}

export function adbKey(code) {
	adb(["shell", "input", "keyevent", String(code)]);
}

export function findUiNodeSync(nodes, needle) {
	return findUiNode(nodes, needle);
}

// Chrome on the phone can stack runtime-permission prompts from other open
// tabs (camera/microphone) above the file picker. Dismiss them ("No permitir").
export function dismissPermissionDialogs() {
	let dismissed = 0;
	for (let i = 0; i < 5; i++) {
		const focus = currentFocus();
		if (!focus.includes("permissioncontroller")) break;
		const nodes = uiDump();
		const deny = findUiNode(nodes, "No permitir") || findUiNode(nodes, "Don't allow") || findUiNode(nodes, "Deny");
		if (!deny) break;
		adbTap(deny.cx, deny.cy);
		dismissed += 1;
		sleepSync(800);
	}
	return dismissed;
}

function sleepSync(ms) {
	const end = Date.now() + ms;
	while (Date.now() < end) {
		try { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50); } catch (e) { /* ignore */ }
	}
}

export function phoneInfo() {
	const out = {};
	out.model = adb(["shell", "getprop", "ro.product.model"]).trim();
	out.device = adb(["shell", "getprop", "ro.product.device"]).trim();
	out.release = adb(["shell", "getprop", "ro.build.version.release"]).trim();
	out.sdk = adb(["shell", "getprop", "ro.build.version.sdk"]).trim();
	const pkg = adb(["shell", "dumpsys", "package", "com.android.chrome"], { timeout: 60000 });
	const ver = pkg.match(/versionName=([^\s]+)/);
	out.chrome = ver ? ver[1] : "?";
	out.display = adb(["shell", "wm", "size"]).trim().split("\n").pop().trim();
	out.density = adb(["shell", "wm", "density"]).trim().split("\n").pop().trim();
	out.abi = adb(["shell", "getprop", "ro.product.cpu.abi"]).trim();
	out.android = out.release + " (SDK " + out.sdk + ")";
	return out;
}
