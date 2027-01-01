/*
 * Per-frame photosensitivity metric shared by the emulation worker and the
 * Node tests. Mirrors Mimi's native FlashMetric (native/src/state/flash_metric):
 * a 32x18 grid sampled at 2x2 points per cell, squared-channel linear luma,
 * saturated red energy and per-cell rise thresholds. No DOM/worker APIs here.
 */
(function (root, factory) {
	var api = factory();
	if (typeof module === "object" && module && module.exports) {
		module.exports = api;
	}
	if (root) root.MimiFlashMetric = api;
})(typeof self !== "undefined" ? self : (typeof globalThis !== "undefined" ? globalThis : this), function () {
	"use strict";

	var COLS = 32;
	var ROWS = 18;
	var CELLS = COLS * ROWS;
	var RISE_THRESHOLD = 0.08;

	function create() {
		var prevLuma = new Float32Array(CELLS);
		var prevRed = new Float32Array(CELLS);
		var hasPrev = false;
		var frame = 0;
		var meanLuma = 0;
		var brightArea = 0;
		var redArea = 0;

		function reset() {
			prevLuma.fill(0);
			prevRed.fill(0);
			hasPrev = false;
			frame = 0;
			meanLuma = 0;
			brightArea = 0;
			redArea = 0;
		}

		function update(rgba, width, height, offset) {
			if (!rgba || !(width > 0) || !(height > 0)) return get();
			var base = Number(offset) >>> 0;
			var totalLuma = 0;
			var brightCells = 0;
			var redCells = 0;
			var cell = 0;
			for (var row = 0; row < ROWS; row++) {
				var y0 = Math.floor((row * height) / ROWS);
				var y1 = Math.floor(((row + 1) * height) / ROWS);
				for (var col = 0; col < COLS; col++) {
					var x0 = Math.floor((col * width) / COLS);
					var x1 = Math.floor(((col + 1) * width) / COLS);
					var sumLuma = 0;
					var sumRed = 0;
					var samples = 0;
					for (var sy = 0; sy < 2; sy++) {
						var y = y0 + ((y1 > y0) ? Math.floor(((y1 - y0) * (2 * sy + 1)) / 4) : 0);
						if (y >= height) y = height - 1;
						for (var sx = 0; sx < 2; sx++) {
							var x = x0 + ((x1 > x0) ? Math.floor(((x1 - x0) * (2 * sx + 1)) / 4) : 0);
							if (x >= width) x = width - 1;
							var idx = base + (y * width + x) * 4;
							var r = rgba[idx] / 255;
							var g = rgba[idx + 1] / 255;
							var b = rgba[idx + 2] / 255;
							var lr = r * r;
							var lg = g * g;
							var lb = b * b;
							sumLuma += 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
							var red = lr - (lg > lb ? lg : lb);
							if (red > 0) sumRed += red;
							samples++;
						}
					}
					var luma = sumLuma / samples;
					var redValue = sumRed / samples;
					totalLuma += luma;
					if (hasPrev) {
						if (luma - prevLuma[cell] >= RISE_THRESHOLD) brightCells++;
						if (redValue - prevRed[cell] >= RISE_THRESHOLD) redCells++;
					}
					prevLuma[cell] = luma;
					prevRed[cell] = redValue;
					cell++;
				}
			}
			meanLuma = totalLuma / CELLS;
			brightArea = brightCells / CELLS;
			redArea = redCells / CELLS;
			hasPrev = true;
			frame++;
			return get();
		}

		function get() {
			return {
				frame: frame,
				mean_luma: meanLuma,
				bright_area: brightArea,
				red_area: redArea
			};
		}

		return { reset: reset, update: update, get: get };
	}

	return { COLS: COLS, ROWS: ROWS, create: create };
});
