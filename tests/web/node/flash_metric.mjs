#!/usr/bin/env node
// Unit checks for web/flash_metric.js (the worker-side Flash Guard metric).
// Mirrors Mimi's native FlashMetric: 32x18 grid, 2x2 samples/cell, squared
// sRGB channels, linear luma and saturated-red rise thresholds of 0.08.
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(__dirname, "..", "..", "..");
const context = { module: { exports: {} }, exports: {} };
context.self = context;
vm.createContext(context);
vm.runInContext(fs.readFileSync(path.join(projectRoot, "web", "flash_metric.js"), "utf8"), context);
const FlashMetric = context.module.exports;

let checks = 0;
let failed = 0;
function check(cond, label) {
	checks += 1;
	if (cond) console.log("  PASS " + label);
	else { failed += 1; console.log("  FAIL " + label); }
}
function close(a, b, eps = 1e-6) { return Math.abs(a - b) <= eps; }

function solid(w, h, r, g, b) {
	const out = new Uint8Array(w * h * 4);
	for (let i = 0; i < w * h; i++) {
		out[i * 4] = r; out[i * 4 + 1] = g; out[i * 4 + 2] = b; out[i * 4 + 3] = 255;
	}
	return out;
}

const W = 64;
const H = 36;
const m = FlashMetric.create();
check(FlashMetric.COLS === 32 && FlashMetric.ROWS === 18, "metric grid is 32x18");
let v = m.get();
check(v.frame === 0 && v.mean_luma === 0 && v.bright_area === 0 && v.red_area === 0, "fresh metric is empty frame 0");

v = m.update(solid(W, H, 0, 0, 0), W, H);
check(v.frame === 1 && v.mean_luma === 0 && v.bright_area === 0 && v.red_area === 0, "first black frame has no rise (no previous)");

v = m.update(solid(W, H, 255, 255, 255), W, H);
check(v.frame === 2 && close(v.mean_luma, 1) && close(v.bright_area, 1) && close(v.red_area, 0), "white flash: luma 1, bright area 1, red area 0");

v = m.update(solid(W, H, 0, 0, 0), W, H);
check(v.frame === 3 && close(v.mean_luma, 0) && close(v.bright_area, 0) && close(v.red_area, 0), "return to black is not a bright or red rise");

v = m.update(solid(W, H, 255, 0, 0), W, H);
check(close(v.red_area, 1) && close(v.bright_area, 1) && close(v.mean_luma, 0.2126), "saturated red flash: red area 1, luma 0.2126");

v = m.update(solid(W, H, 0, 0, 0), W, H);
check(close(v.red_area, 0), "red to black has no red rise");
// Known non-saturated colour uses squared sRGB channels.
m.reset();
m.update(solid(W, H, 0, 0, 0), W, H);
v = m.update(solid(W, H, 128, 64, 32), W, H);
const lr = Math.pow(128 / 255, 2);
const lg = Math.pow(64 / 255, 2);
const lb = Math.pow(32 / 255, 2);
check(close(v.mean_luma, 0.2126 * lr + 0.7152 * lg + 0.0722 * lb, 1e-7), "luma uses squared sRGB channel weights");
const redExpected = Math.max(0, lr - Math.max(lg, lb));
// Equal colour across every cell yields no per-cell rise after black only for
// bright; red rises by redExpected across all cells.
check(close(v.red_area, redExpected >= 0.08 ? 1 : 0), "red area uses saturated-red dominance threshold");

// Single-cell flash: white only in the 2x2 sampled region of cell (0,0).
m.reset();
m.update(solid(W, H, 0, 0, 0), W, H);
const single = solid(W, H, 0, 0, 0);
for (let y = 0; y < 2; y++) for (let x = 0; x < 2; x++) {
	const i = (y * W + x) * 4;
	single[i] = 255; single[i + 1] = 255; single[i + 2] = 255;
}
v = m.update(single, W, H);
check(close(v.mean_luma, 1 / 576, 1e-7) && close(v.bright_area, 1 / 576, 1e-7), "single-cell brightening is 1/576 of the grid");

// Reset clears previous-frame state and the frame counter.
m.reset();
v = m.update(solid(W, H, 255, 255, 255), W, H);
check(v.frame === 1 && close(v.bright_area, 0), "reset clears history and frame counter");

// A non-zero WASM heap offset reads the frame at that offset, not at 0.
m.reset();
const heap = new Uint8Array(16384);
heap.set(solid(W, H, 255, 255, 255), 1024);
v = m.update(heap, W, H, 1024);
check(close(v.mean_luma, 1) && close(v.bright_area, 0), "frame offset reads pixels from the supplied heap offset");

// Invalid dimensions are ignored.
m.reset();
v = m.update(null, 0, 0);
check(v.frame === 0, "invalid frame input leaves metric untouched");

console.log(`${failed === 0 ? "PASS" : "FAIL"} flash_metric: ${checks - failed}/${checks} checks passed`);
process.exit(failed === 0 ? 0 : 1);
