// Shared helpers for the Playwright E2E suites (no browser download: uses the
// locally installed Edge/Chrome through playwright-core).
import { spawn } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const projectRoot = path.resolve(__dirname, "..", "..");

export const EDGE_CANDIDATES = [
	process.env.MIMI_EDGE_PATH,
	"C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
	"C:/Program Files/Microsoft/Edge/Application/msedge.exe",
	"C:/Program Files/Google/Chrome/Application/chrome.exe",
	"C:/Program Files (x86)/Google/Chrome/Application/chrome.exe"
].filter(Boolean);

export function findBrowserExecutable() {
	for (const p of EDGE_CANDIDATES) {
		if (fs.existsSync(p)) return p;
	}
	throw new Error("No Edge/Chrome executable found (set MIMI_EDGE_PATH)");
}

export async function startServer(port = 8060, root = path.join(projectRoot, "build", "web")) {
	if (!fs.existsSync(path.join(root, "index.html"))) {
		throw new Error("build/web/index.html missing; run scripts/export_web.ps1 first (" + root + ")");
	}
	const child = spawn(process.execPath, [path.join(projectRoot, "scripts", "serve.mjs"), String(port), root], {
		stdio: ["ignore", "pipe", "pipe"]
	});
	let output = "";
	child.stdout.on("data", (d) => { output += String(d); });
	child.stderr.on("data", (d) => { output += String(d); });
	const deadline = Date.now() + 10000;
	while (Date.now() < deadline) {
		if (output.includes("[serve]")) break;
		if (child.exitCode !== null) throw new Error("serve.mjs exited early: " + output);
		await sleep(50);
	}
	if (!output.includes("[serve]")) throw new Error("serve.mjs did not start: " + output);
	return {
		child,
		url: `http://127.0.0.1:${port}`,
		stop: async () => {
			try { child.kill(); } catch (err) { /* ignore */ }
			await sleep(150);
		}
	};
}

export function sleep(ms) {
	return new Promise((resolve) => setTimeout(resolve, ms));
}

export async function launchBrowser(opts = {}) {
	const executablePath = findBrowserExecutable();
	const args = [
		"--use-fake-ui-for-media-stream",
		"--autoplay-policy=no-user-gesture-required",
		"--no-first-run",
		"--no-default-browser-check",
		"--disable-background-timer-throttling",
		"--disable-renderer-backgrounding",
		...((opts.args) || [])
	];
	return chromium.launch({
		executablePath,
		headless: opts.headless !== false,
		args
	});
}

export async function newContext(browser, opts = {}) {
	const mobile = !!opts.mobile;
	const context = await browser.newContext({
		viewport: mobile ? { width: opts.width || 720, height: opts.height || 1600 } : { width: opts.width || 1280, height: opts.height || 720 },
		deviceScaleFactor: opts.deviceScaleFactor || (mobile ? 2 : 1),
		hasTouch: mobile,
		isMobile: mobile,
		locale: opts.locale || "en-US",
		acceptDownloads: opts.acceptDownloads === true,
		serviceWorkers: opts.serviceWorkers || "allow"
	});
	return context;
}

export function attachLogs(page, store) {
	store.console = [];
	store.errors = [];
	page.on("console", (msg) => {
		const text = `${msg.type()}: ${msg.text()}`;
		store.console.push(text);
		if (msg.type() === "error") store.errors.push(text);
	});
	page.on("pageerror", (err) => {
		const text = "pageerror: " + String(err && err.message ? err.message : err);
		store.errors.push(text);
		store.console.push(text);
	});
}

export async function waitForApp(page, timeout = 60000) {
	await page.waitForFunction(() => {
		const state = window.__mimiTest && window.__mimiTest.snapshot ? window.__mimiTest.snapshot() : null;
		return state && state.screen === "home";
	}, null, { timeout });
}

export async function snapshot(page) {
	return page.evaluate(() => (window.__mimiTest && window.__mimiTest.snapshot) ? window.__mimiTest.snapshot() : null);
}

// Quick resume (default on) opens a bottom sheet when a game with a stored
// snapshot is launched from Home. Suites that only care about the game
// starting accept "Continue" (focused first) here. Suites that exercise the
// sheet itself call snapshot()/keyboard directly instead.
export async function acceptQuickResumeIfShown(page, waitMs = 2500) {
	const deadline = Date.now() + waitMs;
	while (Date.now() < deadline) {
		const snap = await snapshot(page);
		if (!snap) { await sleep(100); continue; }
		if (snap.screen === "player") return false;
		if (snap.ui && snap.ui.resume_sheet_open === true) {
			await sleep(260);
			await page.keyboard.press("Enter");
			for (let i = 0; i < 20; i++) {
				await sleep(120);
				const after = await snapshot(page);
				if (after && (after.screen === "player" || (after.ui && after.ui.resume_sheet_open === false))) break;
			}
			return true;
		}
		await sleep(100);
	}
	return false;
}

export async function launchFromHome(page) {
	await page.keyboard.press("Enter");
	await acceptQuickResumeIfShown(page);
}

export async function waitForSnapshot(page, predicate, timeout = 30000, label = "snapshot condition") {
	const deadline = Date.now() + timeout;
	let last = null;
	while (Date.now() < deadline) {
		last = await snapshot(page);
		let ok = false;
		try { ok = predicate(last); } catch (err) { ok = false; }
		if (ok) return last;
		await sleep(100);
	}
	throw new Error("Timed out waiting for " + label + "; last snapshot: " + JSON.stringify(last));
}

// --- responsive UI geometry helpers -----------------------------------------
// Debug rects are in UI logical units (CSS px on the web). Map them to page
// CSS coordinates through the Godot canvas bounding rect so tests work at any
// window size, DPR or orientation.

export async function uiPoint(page, x, y) {
	return page.evaluate(([lx, ly]) => {
		const cv = document.querySelector("canvas");
		const r = cv ? cv.getBoundingClientRect() : { left: 0, top: 0, width: innerWidth, height: innerHeight };
		let st = null;
		try { st = window.__mimiTest && window.__mimiTest.snapshot ? window.__mimiTest.snapshot() : null; } catch (err) { st = null; }
		const size = (st && Array.isArray(st.ui_size)) ? st.ui_size : [innerWidth, innerHeight];
		return {
			x: r.left + lx * (r.width / Math.max(1, size[0])),
			y: r.top + ly * (r.height / Math.max(1, size[1])),
			left: r.left, top: r.top, width: r.width, height: r.height, ui: size
		};
	}, [x, y]);
}

export function rectCenter(rect) {
	return { x: rect.x + rect.w / 2, y: rect.y + rect.h / 2 };
}

export async function clickUiRect(page, rect, holdMs = 120) {
	const c = rectCenter(rect);
	const p = await uiPoint(page, c.x, c.y);
	await page.mouse.move(p.x, p.y);
	await sleep(70);
	await page.mouse.down();
	await sleep(holdMs);
	await page.mouse.up();
}

export async function tapUiRect(page, rect) {
	const c = rectCenter(rect);
	const p = await uiPoint(page, c.x, c.y);
	await page.touchscreen.tap(p.x, p.y);
}

export async function uiTapPoint(page, x, y, holdMs = 70) {
	const p = await uiPoint(page, x, y);
	const cdp = page.__uiCdp || (page.__uiCdp = await page.context().newCDPSession(page));
	await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: Math.round(p.x), y: Math.round(p.y), id: 1 }] });
	await sleep(holdMs);
	await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
}

export async function waitForRect(page, pick, timeout = 15000, label = "rect") {
	const deadline = Date.now() + timeout;
	let last = null;
	while (Date.now() < deadline) {
		last = await snapshot(page);
		const rect = last ? pick(last) : null;
		if (rect && rect.w > 0 && rect.h > 0) return { snap: last, rect };
		await sleep(150);
	}
	throw new Error("Timed out waiting for " + label + "; last snapshot: " + JSON.stringify(last).slice(0, 500));
}

// --- tiny test harness ------------------------------------------------------

export class Checks {
	constructor(name) {
		this.name = name;
		this.count = 0;
		this.failed = 0;
		this.failures = [];
	}
	ok(cond, label) {
		this.count += 1;
		if (cond) {
			console.log("  PASS " + label);
		} else {
			this.failed += 1;
			this.failures.push(label);
			console.log("  FAIL " + label);
		}
	}
	equal(actual, expected, label) {
		this.ok(actual === expected, `${label} (got ${JSON.stringify(actual)}, expected ${JSON.stringify(expected)})`);
	}
	summary() {
		const text = `${this.failed === 0 ? "PASS" : "FAIL"} ${this.name}: ${this.count - this.failed}/${this.count} checks passed`;
		console.log(text);
		return this.failed === 0;
	}
}
