#!/usr/bin/env node
// Post-export step for the Mimi Nano web build:
//  - verifies required Godot export outputs exist
//  - copies hand-written runtime files (web/*.js, web/mimi.css, icons, offline page)
//  - copies built core modules (build/cores/*) if present; Phase 3+ requires all
//  - patches the generated manifest (short_name, 192/maskable icons, scope)
//  - patches the generated service worker precache lists to include runtime files
// Usage: node scripts/post_export.mjs [--allow-missing-cores] [webDir]
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..");
const argv = process.argv.slice(2);
const allowMissingCores = argv.includes("--allow-missing-cores");
const positional = argv.filter((a) => !a.startsWith("--"));
const webDir = positional.length > 0 ? path.resolve(positional[0]) : path.join(projectRoot, "build", "web");
const coresDir = path.join(projectRoot, "build", "cores");
const webSrc = path.join(projectRoot, "web");

const CORE_IDS = ["nestopia", "snes9x", "mgba", "gambatte"];

function fail(msg) {
	console.error("[post_export] ERROR: " + msg);
	process.exit(1);
}

function copyFile(src, dst) {
	fs.mkdirSync(path.dirname(dst), { recursive: true });
	fs.copyFileSync(src, dst);
}

function readJson(p) {
	return JSON.parse(fs.readFileSync(p, "utf8"));
}

// ---- 1. Required Godot export files -------------------------------------
const required = ["index.html", "index.js", "index.pck", "index.service.worker.js", "index.manifest.json", "index.offline.html"];
const missing = required.filter((f) => !fs.existsSync(path.join(webDir, f)));
if (missing.length > 0) fail("missing Godot export files in " + webDir + ": " + missing.join(", "));

// ---- 2. Copy hand-written runtime files ---------------------------------
const runtimeFiles = ["mimi_bridge.js", "mimi.css"];
for (const name of runtimeFiles) {
	const src = path.join(webSrc, name);
	if (!fs.existsSync(src)) fail("missing runtime source web/" + name);
	copyFile(src, path.join(webDir, name));
}
for (const name of ["mimi_worker.js", "flash_metric.js"]) {
	const src = path.join(webSrc, name);
	if (!fs.existsSync(src)) fail("missing runtime source web/" + name);
	copyFile(src, path.join(webDir, name));
}
if (fs.existsSync(path.join(webSrc, "icons"))) {
	for (const name of fs.readdirSync(path.join(webSrc, "icons"))) {
		if (name.endsWith(".png") || name.endsWith(".svg")) {
			copyFile(path.join(webSrc, "icons", name), path.join(webDir, "icons", name));
		}
	}
}
if (fs.existsSync(path.join(webSrc, "offline.html"))) {
	copyFile(path.join(webSrc, "offline.html"), path.join(webDir, "offline.html"));
}
// Public license page and full third-party license texts (GPL/MPL/Snes9x/OFL/
// Godot notices) shipped with every build; linked from Settings -> About.
if (fs.existsSync(path.join(webSrc, "licenses.html"))) {
	copyFile(path.join(webSrc, "licenses.html"), path.join(webDir, "licenses.html"));
}
const licensesSrc = path.join(webSrc, "licenses");
if (fs.existsSync(licensesSrc)) {
	for (const name of fs.readdirSync(licensesSrc)) {
		if (name.endsWith(".txt")) copyFile(path.join(licensesSrc, name), path.join(webDir, "licenses", name));
	}
}

// ---- 3. Copy core modules ------------------------------------------------
const precacheCores = [];
for (const id of CORE_IDS) {
	const jsName = id + ".js";
	const wasmName = id + ".wasm";
	const jsSrc = path.join(coresDir, jsName);
	const wasmSrc = path.join(coresDir, wasmName);
	if (!fs.existsSync(jsSrc) || !fs.existsSync(wasmSrc)) {
		if (allowMissingCores) {
			console.log("[post_export] core module missing (allowed for now): " + id);
			continue;
		}
		fail("core module missing: " + id + " (run: wsl -d Ubuntu -- bash -lc \"cd /mnt/e/Proyecto/mimi-nano && bash scripts/build_cores.sh all\")");
	}
	copyFile(jsSrc, path.join(webDir, "cores", jsName));
	copyFile(wasmSrc, path.join(webDir, "cores", wasmName));
	precacheCores.push("cores/" + jsName);
	if (fs.existsSync(jsSrc.replace(/\.js$/, ".wasm.map"))) {
		copyFile(jsSrc.replace(/\.js$/, ".wasm.map"), path.join(webDir, "cores", id + ".wasm.map"));
	}
}

// ---- 4. Verify head include landed + patch viewport/meta ----------------
let html = fs.readFileSync(path.join(webDir, "index.html"), "utf8");
if (!html.includes("mimi_bridge.js")) fail("index.html is missing <script src=\"mimi_bridge.js\"> (check html/head_include)");
if (!html.includes("mimi.css")) fail("index.html is missing mimi.css link (check html/head_include)");
if (!/rel="manifest"/.test(html)) fail("index.html is missing manifest link");
// Safe-area insets (camera cutout, gesture bar) are only reported when the
// viewport meta opts into the full display; the responsive UI pads itself by
// Ui.insets. Also add the installable web-app meta tags.
const viewportMeta = /<meta\s+name="viewport"\s+content="[^"]*"\s*\/?>/;
if (!viewportMeta.test(html)) fail("index.html has no viewport meta to patch");
html = html.replace(
	viewportMeta,
	'<meta name="viewport" content="width=device-width, initial-scale=1.0, minimum-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">'
);
if (!/name="apple-mobile-web-app-capable"/.test(html)) {
	html = html.replace(
		"</head>",
		'<meta name="apple-mobile-web-app-capable" content="yes">' +
		'<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">' +
		'<meta name="color-scheme" content="dark">' +
		"</head>"
	);
}
if (!/name="google"/.test(html)) {
	// Suppress Chrome's "Translate this page?" prompt (and its dismiss tap)
	// in browser tabs and in the installed standalone PWA. The UI is already
	// localized by Mimi itself.
	html = html.replace("</head>", '<meta name="google" content="notranslate">' + "</head>");
}
if (!/viewport-fit=cover/.test(html)) fail("index.html viewport meta lacks viewport-fit=cover");
// Spanish (Mexico) is the default UI language; keep the document language in
// sync so accessibility tools, hyphenation and Chrome behave accordingly.
html = html.replace(/<html\s+lang="[^"]*"/, '<html lang="es-MX"');
fs.writeFileSync(path.join(webDir, "index.html"), html);

// ---- 5. Patch manifest ---------------------------------------------------
const manifestPath = path.join(webDir, "index.manifest.json");
const manifest = readJson(manifestPath);
manifest.id = "./";
manifest.short_name = "Mimi Nano";
manifest.name = "Mimi Nano";
manifest.scope = "./";
manifest.start_url = "./index.html";
manifest.display = "standalone";
// The responsive UI works in both orientations; never lock the installed app
// to landscape.
manifest.orientation = "any";
// Pure black system bars (status + navigation) around the dark-ink app; the
// splash screen keeps the ink background below.
manifest.theme_color = "#000000";
manifest.background_color = "#12141c";
manifest.description = "Mimi Nano - a lightweight web libretro frontend (NES, SNES, GB/GBC, GBA).";
manifest.lang = "es-MX";
manifest.categories = ["games", "entertainment"];
const icons = Array.isArray(manifest.icons) ? manifest.icons : [];
const ensureIcon = (src, sizes, purpose) => {
	if (!icons.some((i) => i.src === src && (i.purpose || "any") === purpose)) {
		icons.push({ src, sizes, type: "image/png", purpose });
	}
};
ensureIcon("icons/icon_144.png", "144x144", "any");
ensureIcon("icons/icon_192.png", "192x192", "any");
ensureIcon("icons/icon_512.png", "512x512", "any");
ensureIcon("icons/icon_maskable_512.png", "512x512", "maskable");
// Use only the icons rasterized from icon.svg (scripts/make_icons.py). Godot's
// generated index.<size>.png copies come from its import cache and could be
// stale after icon changes; the manifest must always point at our files.
manifest.icons = [
	{ src: "icons/icon_144.png", sizes: "144x144", type: "image/png", purpose: "any" },
	{ src: "icons/icon_192.png", sizes: "192x192", type: "image/png", purpose: "any" },
	{ src: "icons/icon_512.png", sizes: "512x512", type: "image/png", purpose: "any" },
	{ src: "icons/icon_maskable_512.png", sizes: "512x512", type: "image/png", purpose: "maskable" }
].filter((icon) => fs.existsSync(path.join(webDir, String(icon.src))));
if (manifest.icons.length < 3) fail("manifest icons missing after export");
fs.writeFileSync(manifestPath, JSON.stringify(manifest));
// Validate required icons exist on disk.
for (const icon of manifest.icons) {
	const iconPath = path.join(webDir, String(icon.src));
	if (!fs.existsSync(iconPath)) fail("manifest icon missing on disk: " + icon.src);
}

// ---- 6. Patch service worker precache -----------------------------------
const swPath = path.join(webDir, "index.service.worker.js");
let sw = fs.readFileSync(swPath, "utf8");
// Godot 4.8 writes:
//   const CACHED_FILES = [...];     // cached during install (cache.addAll)
//   const CACHEABLE_FILES = [...];  // cached on first successful fetch
//   const FULL_CACHE = CACHED_FILES.concat(CACHEABLE_FILES);
// Navigation only serves the cached app when every FULL_CACHE entry is
// present, so runtime files and the four core modules go into CACHED_FILES.
const cachedMatch = sw.match(/const\s+CACHED_FILES\s*=\s*(\[[^\]]*\]);/);
const cacheableMatch = sw.match(/const\s+CACHEABLE_FILES\s*=\s*(\[[^\]]*\]);/);
if (!cachedMatch && !cacheableMatch) {
	fail("service worker does not contain CACHED_FILES/CACHEABLE_FILES lists; inspect " + swPath + ":\n" + sw.slice(0, 800));
}
const precacheSet = new Set();
const optSet = new Set();
function parseList(m) {
	if (!m) return [];
	try {
		const arr = JSON.parse(m[1].replace(/'/g, '"'));
		return Array.isArray(arr) ? arr.map(String) : [];
	} catch (err) {
		fail("could not parse service worker cache list: " + m[1].slice(0, 120));
	}
}
for (const f of parseList(cachedMatch)) precacheSet.add(f);
for (const f of parseList(cacheableMatch)) optSet.add(f);
// Precache the engine wasm/pck too: the offline navigation handler requires
// every FULL_CACHE entry to be present, and a single online visit should be
// enough to make the app fully playable offline (all four cores included).
for (const f of [...optSet]) {
	precacheSet.add(f);
	optSet.delete(f);
}
// Runtime files loaded at startup are small and needed offline: precache them.
for (const f of runtimeFiles) precacheSet.add(f);
if (fs.existsSync(path.join(webDir, "mimi_worker.js"))) precacheSet.add("mimi_worker.js");
if (fs.existsSync(path.join(webDir, "flash_metric.js"))) precacheSet.add("flash_metric.js");
if (fs.existsSync(path.join(webDir, "offline.html"))) precacheSet.add("offline.html");
if (fs.existsSync(path.join(webDir, "licenses.html"))) precacheSet.add("licenses.html");
for (const f of [...precacheSet, ...optSet]) {
	if (!f.startsWith("licenses/") && fs.existsSync(path.join(webDir, f))) precacheSet.add(f);
}
for (const name of fs.existsSync(path.join(webDir, "licenses")) ? fs.readdirSync(path.join(webDir, "licenses")) : []) {
	if (name.endsWith(".txt")) precacheSet.add("licenses/" + name);
}
for (const name of fs.existsSync(path.join(webDir, "icons")) ? fs.readdirSync(path.join(webDir, "icons")) : []) {
	if (name.endsWith(".png") || name.endsWith(".svg")) precacheSet.add("icons/" + name);
}
// Core modules (JS + WASM, ~8 MB total) are precached too so every system
// stays playable offline after the first online load.
for (const id of CORE_IDS) {
	for (const extName of [".js", ".wasm"]) {
		const rel = "cores/" + id + extName;
		if (fs.existsSync(path.join(webDir, rel))) {
			precacheSet.add(rel);
			optSet.delete(rel);
		}
	}
}
// Verify every referenced precache file exists.
for (const f of [...precacheSet, ...optSet]) {
	if (!fs.existsSync(path.join(webDir, f))) {
		fail("service worker precache references missing file: " + f);
	}
}
if (cachedMatch) {
	sw = sw.replace(cachedMatch[0], "const CACHED_FILES = " + JSON.stringify([...precacheSet]) + ";");
}
if (cacheableMatch) {
	sw = sw.replace(cacheableMatch[0], "const CACHEABLE_FILES = " + JSON.stringify([...optSet]) + ";");
}
// Godot 4.8's template only serves cache.match(event.request) for navigations,
// so offline reloads of "/" or "/?query" miss the cached "index.html" and fall
// through to the network. Add an index.html fallback for navigation requests.
const navLookup = "let cached = await cache.match(event.request);\n\t\t\t\tif (cached != null) {";
if (!sw.includes(navLookup)) {
	const loose = /let cached = await cache\.match\(event\.request\);\s*if \(cached != null\) \{/;
	if (!loose.test(sw)) {
		fail("service worker navigation lookup snippet not found; review " + swPath);
	}
	sw = sw.replace(loose, "let cached = await cache.match(event.request);\n\t\t\t\tif (cached == null && isNavigate) { cached = await cache.match(\"index.html\"); }\n\t\t\t\tif (cached != null) {");
} else {
	sw = sw.replace(navLookup, "let cached = await cache.match(event.request);\n\t\t\t\tif (cached == null && isNavigate) { cached = await cache.match(\"index.html\"); }\n\t\t\t\tif (cached != null) {");
}
fs.writeFileSync(swPath, sw);

// ---- 7. Summary -----------------------------------------------------------
const totalBytes = fs.readdirSync(webDir, { withFileTypes: true })
	.filter((d) => d.isFile())
	.reduce((sum, d) => sum + fs.statSync(path.join(webDir, d.name)).size, 0);
console.log("[post_export] OK " + webDir);
console.log("[post_export] precache(" + precacheSet.size + "): " + [...precacheSet].join(", "));
if (optSet.size > 0) console.log("[post_export] optional cache(" + optSet.size + "): " + [...optSet].join(", "));
console.log("[post_export] cores: " + (precacheCores.length > 0 ? precacheCores.join(", ") : "none"));
console.log("[post_export] index.html + top-level files bytes: " + totalBytes);
