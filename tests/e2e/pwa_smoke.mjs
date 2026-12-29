#!/usr/bin/env node
// Phase 1 PWA smoke test: app boots in desktop Edge, manifest/service worker
// are valid, IDB and IDBFS persistence survive reload, audio unlock arms on the
// first tap, debug/test hooks behave, and the console stays clean.
import { startServer, launchBrowser, newContext, attachLogs, waitForApp, snapshot, sleep, Checks } from "./lib.mjs";

const PORT = Number(process.env.MIMI_E2E_PORT || 8071);

async function main() {
	const checks = new Checks("pwa_smoke");
	const server = await startServer(PORT);
	const browser = await launchBrowser();
	try {
		const context = await newContext(browser, { width: 1280, height: 720 });
		const page = await context.newPage();
		const logs = {};
		attachLogs(page, logs);
		await page.goto(`${server.url}/?mimi_test=1&mimi_debug=1`, { waitUntil: "load", timeout: 60000 });
		await waitForApp(page, 90000);
		const title = await page.title();
		checks.equal(title, "Mimi Nano", "document title is Mimi Nano");
		const htmlLang = await page.evaluate(() => document.documentElement.lang);
		checks.equal(htmlLang, "es-MX", "document language is es-MX");
		const ping = await page.evaluate(() => window.MimiBridge.ping());
		checks.equal(ping, "pong", "MimiBridge.ping() === pong");
		let snap = await snapshot(page);
		checks.ok(!!snap && snap.screen === "home", "debug/tests hook reports home screen");
		checks.equal(snap.locale, "es_MX", "default locale is Mexican Spanish (es_MX)");
		checks.ok(Number(snap.boot_count) >= 1, "boot probe wrote user:// counter (" + snap.boot_count + ")");
		checks.ok(Array.isArray(snap.jsErrors) && snap.jsErrors.length === 0, "no JS errors captured by bridge");
		checks.ok(snap.viewport && snap.viewport[0] === 1280, "viewport metrics reported");

		// Manifest
		const manifestHref = await page.evaluate(() => {
			const link = document.querySelector('link[rel="manifest"]');
			return link ? link.getAttribute("href") : null;
		});
		checks.ok(!!manifestHref, "index.html links a manifest");
		const manifestResp = await page.evaluate(async (href) => {
			const res = await fetch(href);
			const json = await res.json();
			const iconStatuses = [];
			for (const icon of json.icons || []) {
				const r = await fetch(icon.src);
				iconStatuses.push(r.status);
			}
			return { status: res.status, json, iconStatuses };
		}, manifestHref);
		checks.equal(manifestResp.status, 200, "manifest responds 200");
		checks.equal(manifestResp.json.name, "Mimi Nano", "manifest name");
		checks.equal(manifestResp.json.short_name, "Mimi Nano", "manifest short_name");
		checks.equal(manifestResp.json.display, "standalone", "manifest display standalone");
		checks.equal(manifestResp.json.orientation, "any", "manifest orientation any (portrait + landscape)");
		checks.equal(manifestResp.json.id, "./", "manifest has a stable id");
		checks.ok((manifestResp.json.icons || []).length >= 3, "manifest lists icons (" + (manifestResp.json.icons || []).length + ")");
		checks.ok((manifestResp.json.icons || []).some((i) => (i.purpose || "") === "maskable"), "manifest has a maskable icon");
		checks.ok(manifestResp.iconStatuses.every((s) => s === 200), "all manifest icons respond 200");
		checks.ok((manifestResp.json.icons || []).some((i) => i.src === "icons/icon_192.png"), "manifest has 192 icon");

		// Head include / shell checks
		const shell = await page.evaluate(() => ({
			theme: (document.querySelector('meta[name="theme-color"]') || {}).content || "",
			bridge: !!document.querySelector('script[src="mimi_bridge.js"]'),
			css: !!document.querySelector('link[href="mimi.css"]'),
			viewport: (document.querySelector('meta[name="viewport"]') || {}).content || "",
			apple: (document.querySelector('meta[name="apple-mobile-web-app-capable"]') || {}).content || ""
		}));
		checks.equal(shell.theme, "#000000", "theme-color is pure black for the system bars");
		checks.ok(shell.bridge && shell.css, "head include loaded bridge and css");
		checks.ok(/viewport-fit=cover/.test(shell.viewport), "viewport meta opts into safe-area insets (viewport-fit=cover)");
		checks.equal(shell.apple, "yes", "apple-mobile-web-app-capable meta present");

		// Service worker + precache (install can take a while for core modules).
		const swReady = await page.evaluate(async () => {
			if (!("serviceWorker" in navigator)) return { ok: false, reason: "unsupported" };
			const reg = await navigator.serviceWorker.ready;
			return { ok: true, scope: reg.scope };
		});
		checks.ok(swReady.ok, "service worker is ready");
		const cacheCheck = await page.evaluate(async () => {
			const deadline = Date.now() + 60000;
			while (Date.now() < deadline) {
				const keys = await caches.keys();
				for (const key of keys) {
					const cache = await caches.open(key);
					const bridge = await cache.match("mimi_bridge.js");
					const worker = await cache.match("mimi_worker.js");
					const gbCore = await cache.match("cores/gambatte.wasm");
					if (bridge && worker && gbCore) return { ok: true, key };
				}
				await new Promise((r) => setTimeout(r, 300));
			}
			return { ok: false, keys: await caches.keys() };
		});
		checks.ok(cacheCheck.ok, "precache contains bridge, worker and core modules");

		// IndexedDB probe
		await page.evaluate(() => window.MimiBridge.putProbe("idb-persist-123"));
		await sleep(300);
		let idbValue = null;
		for (let i = 0; i < 20 && !idbValue; i++) {
			idbValue = await page.evaluate(() => {
				window.MimiBridge.getProbe();
				return null;
			});
			await sleep(150);
			idbValue = await page.evaluate(() => {
				const raw = window.MimiBridge.takeProbe();
				try {
					const parsed = JSON.parse(raw);
					return parsed && parsed.value ? parsed.value : null;
				} catch (err) { return null; }
			});
		}
		checks.equal(idbValue, "idb-persist-123", "IndexedDB probe round-trips");

		// Audio unlock on first pointer gesture
		await page.mouse.click(640, 360);
		await sleep(200);
		const unlocked = await page.evaluate(() => window.MimiBridge.isAudioUnlocked());
		checks.equal(unlocked, 1, "first tap unlocks audio");

		// Reload -> IDBFS user:// probe counter increments and IDB persists.
		const before = Number(snap.boot_count);
		await page.reload({ waitUntil: "load" });
		await waitForApp(page, 90000);
		snap = await snapshot(page);
		checks.equal(Number(snap.boot_count), before + 1, "user:// (IDBFS) persists across reload");
		checks.equal(await page.evaluate(() => window.MimiBridge.ping()), "pong", "bridge available after reload");
		// IDB value still persisted after reload
		const idbAfter = await page.evaluate(async () => {
			window.MimiBridge.getProbe();
			for (let i = 0; i < 20; i++) {
				await new Promise((r) => setTimeout(r, 100));
				const raw = window.MimiBridge.takeProbe();
				try {
					const parsed = JSON.parse(raw);
					if (parsed && parsed.value) return parsed.value;
				} catch (err) { /* ignore */ }
			}
			return null;
		});
		checks.equal(idbAfter, "idb-persist-123", "IndexedDB survives reload");

		// Non-test build: __mimiTest must not exist without ?mimi_test=1
		const plain = await newContext(browser, { width: 1280, height: 720 });
		const plainPage = await plain.newPage();
		await plainPage.goto(`${server.url}/`, { waitUntil: "load", timeout: 60000 });
		await plainPage.waitForSelector("canvas", { timeout: 30000 });
		await sleep(6000);
		const testHook = await plainPage.evaluate(() => typeof window.__mimiTest);
		checks.equal(testHook, "undefined", "__mimiTest is absent without mimi_test=1");
		await plain.close();

		// Console cleanliness (allow known benign browser notices).
		const realErrors = logs.errors.filter((line) => !/favicon\.ico/.test(line));
		checks.ok(realErrors.length === 0, "no console/page errors (" + realErrors.length + ")");
		if (realErrors.length > 0) {
			for (const line of realErrors.slice(0, 12)) console.log("    ERR " + line.slice(0, 300));
		}
		await context.close();
	} catch (err) {
		checks.ok(false, "unexpected error: " + (err && err.stack ? err.stack : String(err)));
	} finally {
		await browser.close();
		await server.stop();
	}
	process.exit(checks.summary() ? 0 : 1);
}

main();
