/*
 * Mimi Nano emulation Web Worker (classic worker, single-threaded WASM).
 * Loads ONE core module (our host shim + one libretro core) per session and
 * paces retro_run() with a performance.now() deadline. See AGENTS.md 6.4.
 */
/* eslint-disable no-restricted-globals */
"use strict";

if (typeof importScripts === "function" && typeof self !== "undefined" && self.location) {
	try {
		importScripts(new URL("flash_metric.js", self.location.href).toString());
	} catch (err) { /* metric stays disabled; guard fails open */ }
}
var flashMetric = (typeof self !== "undefined" && self.MimiFlashMetric) ? self.MimiFlashMetric.create() : null;

var M = null;
var coreId = "";
var started = false;
var paused = false;
var fastForward = false;
var stopped = false;
var stopWhileStarting = false;
var pendingMessages = [];

var fps = 60;
var sampleRate = 48000;
var frameInterval = 1000 / 60;
var deadline = 0;
var emuFrames = 0;
var lastSentSerial = -1;
var logTimer = null;
var logTickCounter = 0;

var rewind = {
	enabled: true,
	budgetBytes: 32 * 1024 * 1024,
	intervalFrames: 30,
	entries: [],
	totalBytes: 0,
	lastCapturedFrame: -1
};

// Continuous rewind while the touch rewind button is held. Keyframes are
// restored backwards one at a time (each restore renders one frame so the
// screen visibly scrubs), audio is muted, and on release the newer timeline
// is dropped so play continues from the restored point. A short initial
// delay guards against accidental taps.
var REWIND_STEP_MS = 70;
var REWIND_START_DELAY_MS = 180;
var rewindHeld = false;
var rewindIndex = -1;
var rewindStartIndex = -1;
var rewindNextAt = 0;

var sramLast = null;
var rtcLast = null;
var activeCheats = [];
var MAX_ACTIVE_CHEATS = 128;
var RTC_SNAPSHOT_EVERY_FRAMES = 30;

// Battery diagnostics: tick/log-poll counters reported once per second while
// the loop is awake (no extra timer). While paused nothing runs, so the bridge
// counters stop growing; while playing ticks track the frame deadline (~30-60/s)
// instead of the old ~1000/s 1 ms poll.
var tickCount = 0;
var logPollCount = 0;
var statsTickBase = 0;
var statsLogBase = 0;
var statsLastAt = 0;

// ---- helpers --------------------------------------------------------------

function post(msg, transfer) {
	if (transfer && transfer.length > 0) {
		self.postMessage(msg, transfer);
	} else {
		self.postMessage(msg);
	}
}

function safeInfo() {
	try {
		return JSON.parse(M.cwrap("mimi_core_get_info_json", "string", [])());
	} catch (err) {
		return {};
	}
}

function bytesEqual(a, b) {
	if (a === b) return true;
	if (!a || !b) return false;
	if (a.length !== b.length) return false;
	for (var i = 0; i < a.length; i++) {
		if (a[i] !== b[i]) return false;
	}
	return true;
}

function b64ToBytes(b64) {
	var bin = atob(b64);
	var out = new Uint8Array(bin.length);
	for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
	return out;
}

function bytesToB64(u8) {
	var chunks = [];
	var step = 0x8000;
	for (var i = 0; i < u8.length; i += step) {
		chunks.push(String.fromCharCode.apply(null, u8.subarray(i, i + step)));
	}
	return btoa(chunks.join(""));
}

// ---- start -----------------------------------------------------------------

async function handleStart(msg) {
	try {
		coreId = msg.core || "";
		importScripts(msg.jsUrl);
		var factory = self.createMimiCore;
		if (typeof factory !== "function") {
			throw new Error("createMimiCore factory not found in " + msg.jsUrl);
		}
		M = await factory({
			locateFile: function (p) { return msg.wasmDir + p; },
			print: function () {},
			printErr: function (text) {
				if (text) post({ type: "log", text: "[stderr] " + String(text) });
			}
		});
		if (stopped) { shutdown(); return; }
		var cSetOption = M.cwrap("mimi_core_set_option", null, ["string", "string"]);
		if (msg.locale) {
			M.ccall("mimi_core_set_language", null, ["string"], [String(msg.locale)]);
		}
		var dict = msg.options || {};
		for (var key in dict) {
			if (Object.prototype.hasOwnProperty.call(dict, key)) {
				cSetOption(String(key), String(dict[key]));
			}
		}
		if (M._mimi_core_init() !== 1) {
			throw new Error("mimi_core_init failed");
		}
		var romData = new Uint8Array(msg.romData);
		if (romData.length === 0) throw new Error("empty rom data");
		var romPtr = M._malloc(romData.length);
		if (!romPtr) throw new Error("out of memory allocating rom");
		M.HEAPU8.set(romData, romPtr);
		var cLoadRom = M.cwrap("mimi_core_load_rom", "number", ["number", "number", "string"]);
		var loadOk = cLoadRom(romPtr, romData.length, String(msg.romExt || ""));
		M._free(romPtr);
		if (loadOk !== 1) {
			var failInfo = safeInfo();
			throw new Error("load failed" + (failInfo.lastError ? ": " + failInfo.lastError : ""));
		}
		// Restore SRAM snapshot passed by the main thread.
		if (msg.sramData && msg.sramData.byteLength > 0) {
			var sramBytes = new Uint8Array(msg.sramData);
			var sp = M._malloc(sramBytes.length);
			if (sp) {
				M.HEAPU8.set(sramBytes, sp);
				M.ccall("mimi_core_write_sram", "number", ["number", "number"], [sp, sramBytes.length]);
				M._free(sp);
			}
		}
		// Restore RTC (real-time clock) memory passed by the main thread.
		if (msg.rtcData && msg.rtcData.byteLength > 0) {
			var rtcBytes = new Uint8Array(msg.rtcData);
			var rp = M._malloc(rtcBytes.length);
			if (rp) {
				M.HEAPU8.set(rtcBytes, rp);
				M.ccall("mimi_core_write_rtc", "number", ["number", "number"], [rp, rtcBytes.length]);
				M._free(rp);
			}
		}
		if (flashMetric) flashMetric.reset();
		activeCheats = Array.isArray(msg.cheats) ? msg.cheats.map(function (c) { return String(c); }) : [];
		applyCheats(activeCheats);
		var info = safeInfo();
		fps = info.fps > 1 ? info.fps : 60;
		sampleRate = info.sampleRate > 0 ? info.sampleRate : 48000;
		frameInterval = 1000 / fps;
		emuFrames = 0;
		lastSentSerial = -1;
		var options = [];
		try { options = JSON.parse(M.cwrap("mimi_core_get_options_json", "string", [])()); } catch (err) { options = []; }
		if (msg.rewind) {
			rewind.enabled = !!msg.rewind.enabled;
			rewind.budgetBytes = Number(msg.rewind.budgetBytes) || (32 * 1024 * 1024);
			rewind.intervalFrames = Math.max(1, Number(msg.rewind.intervalFrames) || 30);
		}
		rewind.entries = [];
		rewind.totalBytes = 0;
		rewind.lastCapturedFrame = -1;
		rewindHeld = false;
		rewindIndex = -1;
		rewindStartIndex = -1;
		sramLast = readSram();
		rtcLast = readRtc();
		started = true;
		ensureLogTimer();
		post({
			type: "started",
			sampleRate: sampleRate,
			fps: fps,
			width: info.baseWidth,
			height: info.baseHeight,
			maxWidth: info.maxWidth,
			maxHeight: info.maxHeight,
			aspectRatio: info.aspectRatio,
			systemName: info.systemName,
			systemVersion: info.systemVersion,
			options: options,
			capabilities: {
				saveStates: !!info.supportsSerialize,
				rewind: !!info.supportsSerialize && rewind.enabled,
				cheats: typeof M._mimi_core_cheat_set === "function" && typeof M._mimi_core_cheat_reset === "function",
				diskControl: false
			},
			frameSerial: 0,
			rewindEnabled: rewind.enabled,
			rewindBudgetBytes: rewind.budgetBytes,
			rewindIntervalFrames: rewind.intervalFrames,
			rtcSize: info.rtcSize || 0
		});
		if (stopWhileStarting) { shutdown(); return; }
		deadline = performance.now();
		drainPending();
		scheduleTick(0);
	} catch (err) {
		post({ type: "start_error", message: String(err && err.message ? err.message : err) });
		started = false;
	}
}

// ---- cheats ----------------------------------------------------------------
// Codes are plain libretro cheat strings (Game Genie, GameShark, Pro Action
// Replay depending on the core). Reset first, then set every enabled code in
// order so toggling a cheat off actually removes it on cores (mGBA) that
// ignore the per-index enabled flag.
function applyCheats(codes) {
	activeCheats = Array.isArray(codes) ? codes.slice(0, MAX_ACTIVE_CHEATS).map(function (c) { return String(c); }) : [];
	if (!M || typeof M._mimi_core_cheat_reset !== "function" || typeof M._mimi_core_cheat_set !== "function") {
		post({ type: "cheats_applied", count: 0, supported: false });
		return;
	}
	try {
		M._mimi_core_cheat_reset();
		var cSet = M.cwrap("mimi_core_cheat_set", null, ["number", "number", "string"]);
		var index = 0;
		for (var i = 0; i < activeCheats.length; i++) {
			var code = activeCheats[i];
			if (!code) continue;
			cSet(index, 1, code);
			index++;
		}
		post({ type: "cheats_applied", count: index, supported: true });
	} catch (err) {
		post({ type: "log", text: "cheats: " + String(err && err.message ? err.message : err) });
	}
}

// ---- frames / audio / logs -------------------------------------------------

function flushVideo() {
	var serial = M._mimi_core_frame_serial() >>> 0;
	if (serial === 0 || serial === lastSentSerial) return;
	var w = M._mimi_core_frame_width() | 0;
	var h = M._mimi_core_frame_height() | 0;
	if (w <= 0 || h <= 0) return;
	var ptr = M._mimi_core_frame_ptr() >>> 0;
	if (!ptr) return;
	var metric = flashMetric ? flashMetric.update(M.HEAPU8, w, h, ptr) : null;
	var bytes = M.HEAPU8.slice(ptr, ptr + w * h * 4);
	lastSentSerial = serial;
	post({ type: "frame", width: w, height: h, serial: serial, emu: emuFrames, flash: metric, data: bytes.buffer }, [bytes.buffer]);
}

function flushAudio() {
	var frames = M._mimi_core_audio_frames() | 0;
	if (frames <= 0) return;
	var ptr = M._mimi_core_audio_ptr() >>> 0;
	var copy = M.HEAP16.slice(ptr >> 1, (ptr >> 1) + frames * 2);
	M._mimi_core_audio_clear();
	if (copy.length > 0) {
		post({ type: "audio", frames: frames, data: copy.buffer }, [copy.buffer]);
	}
}

function ensureLogTimer() {
	if (logTimer === null && started && !stopped && !paused) {
		logTimer = setInterval(pollLogs, 500);
	}
}

function stopLogTimer() {
	if (logTimer !== null) {
		clearInterval(logTimer);
		logTimer = null;
	}
}

function pollLogs() {
	if (!M || !started || paused) return;
	logPollCount += 1;
	try {
		var raw = M.cwrap("mimi_core_take_log_json", "string", [])();
		var obj = JSON.parse(raw);
		var logs = obj.logs || [];
		for (var i = 0; i < logs.length; i++) post({ type: "log", text: logs[i] });
		var messages = obj.messages || [];
		for (var j = 0; j < messages.length; j++) post({ type: "message", text: messages[j] });
	} catch (err) { /* ignore log failures */ }
}

function readSram() {
	try {
		var size = M._mimi_core_sram_size() | 0;
		if (size <= 0) return null;
		var ptr = M._malloc(size);
		if (!ptr) return null;
		var n = M.ccall("mimi_core_read_sram", "number", ["number", "number"], [ptr, size]) | 0;
		var out = null;
		if (n > 0) out = M.HEAPU8.slice(ptr, ptr + n);
		M._free(ptr);
		return out;
	} catch (err) {
		return null;
	}
}

function snapshotSram(force) {
	var now = readSram();
	if (!now) return;
	if (force) { sramLast = now; return; }
	if (!bytesEqual(now, sramLast)) {
		sramLast = now;
		var copy = now.slice();
		post({ type: "sram", data: copy.buffer }, [copy.buffer]);
	}
}

function readRtc() {
	try {
		var size = M._mimi_core_rtc_size() | 0;
		if (size <= 0) return null;
		var ptr = M._malloc(size);
		if (!ptr) return null;
		var n = M.ccall("mimi_core_read_rtc", "number", ["number", "number"], [ptr, size]) | 0;
		var out = null;
		if (n > 0) out = M.HEAPU8.slice(ptr, ptr + n);
		M._free(ptr);
		return out;
	} catch (err) {
		return null;
	}
}

// Posts RTC bytes only when they changed since the last baseline. The RTC
// region is small (tens of bytes) and only changes when an in-game clock
// advances, so comparing it is cheap.
function snapshotRtc(force) {
	var now = readRtc();
	if (!now) return;
	if (force) { rtcLast = now; return; }
	if (!bytesEqual(now, rtcLast)) {
		rtcLast = now;
		var copy = now.slice();
		post({ type: "rtc", data: copy.buffer }, [copy.buffer]);
	}
}

// ---- rewind ----------------------------------------------------------------

function rewindEntriesPublic() {
	var out = [];
	for (var i = 0; i < rewind.entries.length; i++) {
		var e = rewind.entries[i];
		out.push({
			frame: e.frame,
			bytes: e.state.length,
			raw_bytes: e.state.length,
			compressed: false,
			has_thumbnail: !!e.thumb,
			thumbnail_width: e.thumb ? e.thumbW : 0,
			thumbnail_height: e.thumb ? e.thumbH : 0,
			thumbnail_bytes: e.thumb ? e.thumb.length : 0
		});
	}
	return out;
}

function postRewindEntries() {
	post({ type: "rewind_entries", entries: rewindEntriesPublic(), totalBytes: rewind.totalBytes });
}

function makeThumbnail() {
	var w = M._mimi_core_frame_width() | 0;
	var h = M._mimi_core_frame_height() | 0;
	var ptr = M._mimi_core_frame_ptr() >>> 0;
	if (w <= 0 || h <= 0 || !ptr) return null;
	var maxW = 120;
	var maxH = 68;
	var scale = Math.min(1, maxW / w, maxH / h);
	var tw = Math.max(1, Math.round(w * scale));
	var th = Math.max(1, Math.round(h * scale));
	var src = M.HEAPU8;
	var out = new Uint8Array(tw * th * 4);
	for (var y = 0; y < th; y++) {
		var sy = Math.min(h - 1, Math.floor((y * h) / th));
		for (var x = 0; x < tw; x++) {
			var sx = Math.min(w - 1, Math.floor((x * w) / tw));
			var si = ptr + (sy * w + sx) * 4;
			var di = (y * tw + x) * 4;
			out[di] = src[si];
			out[di + 1] = src[si + 1];
			out[di + 2] = src[si + 2];
			out[di + 3] = 255;
		}
	}
	return { data: out, width: tw, height: th };
}

function evictRewind() {
	while (rewind.totalBytes > rewind.budgetBytes && rewind.entries.length > 1) {
		var old = rewind.entries.shift();
		rewind.totalBytes -= old.state.length + (old.thumb ? old.thumb.length : 0);
	}
}

function captureRewind(frameNo) {
	if (!rewind.enabled) return false;
	var size = M._mimi_core_serialize_size() | 0;
	if (size <= 0) return false;
	var ptr = M._malloc(size);
	if (!ptr) return false;
	var n = M.ccall("mimi_core_serialize", "number", ["number", "number"], [ptr, size]) | 0;
	if (n <= 0) { M._free(ptr); return false; }
	var state = M.HEAPU8.slice(ptr, ptr + n);
	M._free(ptr);
	// Deduplicate a capture at the exact same frame.
	if (rewind.entries.length > 0 && rewind.entries[rewind.entries.length - 1].frame === frameNo) {
		return false;
	}
	var thumb = makeThumbnail();
	var entry = {
		frame: frameNo,
		state: state,
		thumb: thumb ? thumb.data : null,
		thumbW: thumb ? thumb.width : 0,
		thumbH: thumb ? thumb.height : 0
	};
	rewind.entries.push(entry);
	rewind.totalBytes += state.length + (entry.thumb ? entry.thumb.length : 0);
	rewind.lastCapturedFrame = frameNo;
	evictRewind();
	return true;
}

function maybeCaptureRewind() {
	if (!rewind.enabled) return;
	if (rewind.lastCapturedFrame >= 0 && emuFrames - rewind.lastCapturedFrame < rewind.intervalFrames) return;
	if (captureRewind(emuFrames)) postRewindEntries();
}

function clearRewind() {
	rewind.entries = [];
	rewind.totalBytes = 0;
	rewind.lastCapturedFrame = -1;
	rewindHeld = false;
	rewindIndex = -1;
	rewindStartIndex = -1;
	postRewindEntries();
}

function startRewindHold() {
	if (!rewind.enabled || rewind.entries.length === 0 || paused || !M) return;
	if (fastForward) {
		fastForward = false;
	}
	rewindHeld = true;
	rewindIndex = rewind.entries.length - 1;
	rewindStartIndex = rewindIndex;
	rewindNextAt = performance.now() + REWIND_START_DELAY_MS;
	if (M) M._mimi_core_audio_clear();
	scheduleTick(0);
}

function stepRewind() {
	if (!rewindHeld || !M || rewindIndex <= 0) return false;
	var next = rewindIndex - 1;
	var entry = rewind.entries[next];
	if (!entry) { rewindHeld = false; return false; }
	try {
		var ptr = M._malloc(entry.state.length);
		if (!ptr) { rewindHeld = false; return false; }
		M.HEAPU8.set(entry.state, ptr);
		var ok = M.ccall("mimi_core_unserialize", "number", ["number", "number"], [ptr, entry.state.length]) | 0;
		M._free(ptr);
		if (ok !== 1) { rewindHeld = false; return false; }
		rewindIndex = next;
		M._mimi_core_audio_clear();
		// Advance a single frame so the restored state produces a visible
		// frame (cores only emit video inside retro_run).
		M._mimi_core_run();
		emuFrames = entry.frame + 1;
		flushVideo();
		M._mimi_core_audio_clear();
		return true;
	} catch (err) {
		rewindHeld = false;
		return false;
	}
}

function stopRewindHold() {
	if (!rewindHeld) return;
	rewindHeld = false;
	var trimmed = false;
	if (rewindIndex >= 0 && rewindIndex < rewindStartIndex) {
		var kept = rewind.entries.slice(0, rewindIndex + 1);
		var total = 0;
		for (var i = 0; i < kept.length; i++) {
			total += kept[i].state.length + (kept[i].thumb ? kept[i].thumb.length : 0);
		}
		rewind.entries = kept;
		rewind.totalBytes = total;
		rewind.lastCapturedFrame = emuFrames;
		trimmed = true;
	}
	if (M) M._mimi_core_audio_clear();
	deadline = performance.now();
	if (trimmed) postRewindEntries();
	scheduleTick(0);
}

// ---- save states / SRAM commands -------------------------------------------

function handleSerialize(msg) {
	var id = msg.id;
	try {
		var size = M._mimi_core_serialize_size() | 0;
		if (size <= 0) { post({ type: "state_error", id: id, error: "no_state" }); return; }
		var ptr = M._malloc(size);
		if (!ptr) { post({ type: "state_error", id: id, error: "out_of_memory" }); return; }
		var n = M.ccall("mimi_core_serialize", "number", ["number", "number"], [ptr, size]) | 0;
		if (n <= 0) {
			M._free(ptr);
			post({ type: "state_error", id: id, error: "serialize_failed" });
			return;
		}
		var copy = M.HEAPU8.slice(ptr, ptr + n);
		M._free(ptr);
		post({ type: "state_data", id: id, data: copy.buffer }, [copy.buffer]);
	} catch (err) {
		post({ type: "state_error", id: id, error: String(err && err.message ? err.message : err) });
	}
}

function handleUnserialize(msg) {
	var id = msg.id;
	try {
		var bytes = b64ToBytes(String(msg.dataB64 || ""));
		if (bytes.length === 0) { post({ type: "state_loaded", id: id, ok: false, error: "empty_state" }); return; }
		var ptr = M._malloc(bytes.length);
		if (!ptr) { post({ type: "state_loaded", id: id, ok: false, error: "out_of_memory" }); return; }
		M.HEAPU8.set(bytes, ptr);
		var ok = M.ccall("mimi_core_unserialize", "number", ["number", "number"], [ptr, bytes.length]) | 0;
		M._free(ptr);
		M._mimi_core_audio_clear();
		if (ok === 1) {
			applyCheats(activeCheats);
			snapshotSram(false);
			snapshotRtc(false);
			if (!paused) { deadline = performance.now(); scheduleTick(0); }
		}
		post({ type: "state_loaded", id: id, ok: ok === 1, error: ok === 1 ? "" : "unserialize_failed" });
	} catch (err) {
		post({ type: "state_loaded", id: id, ok: false, error: String(err && err.message ? err.message : err) });
	}
}

function handleRewindLoad(msg) {
	var id = msg.id || 0;
	var index = Number(msg.index) | 0;
	var entry = (index >= 0 && index < rewind.entries.length) ? rewind.entries[index] : null;
	if (!entry) {
		post({ type: "state_loaded", id: id, ok: false, error: "bad_index" });
		return;
	}
	try {
		var ptr = M._malloc(entry.state.length);
		if (!ptr) { post({ type: "state_loaded", id: id, ok: false, error: "out_of_memory" }); return; }
		M.HEAPU8.set(entry.state, ptr);
		var ok = M.ccall("mimi_core_unserialize", "number", ["number", "number"], [ptr, entry.state.length]) | 0;
		M._free(ptr);
		M._mimi_core_audio_clear();
		if (ok !== 1) {
			post({ type: "state_loaded", id: id, ok: false, error: "unserialize_failed" });
			return;
		}
		// Drop newer entries (we rewound the timeline).
		var kept = [];
		var total = 0;
		for (var i = 0; i < rewind.entries.length; i++) {
			var e = rewind.entries[i];
			if (e.frame <= entry.frame) {
				kept.push(e);
				total += e.state.length + (e.thumb ? e.thumb.length : 0);
			}
		}
		rewind.entries = kept;
		rewind.totalBytes = total;
		rewind.lastCapturedFrame = entry.frame;
		emuFrames = entry.frame;
		deadline = performance.now();
		applyCheats(activeCheats);
		snapshotSram(false);
		snapshotRtc(false);
		postRewindEntries();
		post({ type: "state_loaded", id: id, ok: true, error: "" });
		if (!paused) scheduleTick(0);
	} catch (err) {
		post({ type: "state_loaded", id: id, ok: false, error: String(err && err.message ? err.message : err) });
	}
}

// ---- command dispatch ------------------------------------------------------

function handleMessage(msg) {
	if (!msg || typeof msg !== "object") return;
	switch (msg.type) {
		case "start":
			handleStart(msg);
			return;
		case "stop":
			if (!started) stopWhileStarting = true;
			shutdown();
			return;
		case "input_button":
			if (M) M.ccall("mimi_core_set_button", null, ["number", "number", "number"], [msg.port | 0, msg.button | 0, msg.pressed ? 1 : 0]);
			return;
		case "input_axis":
			if (M) M.ccall("mimi_core_set_axis", null, ["number", "number", "number", "number"], [msg.port | 0, msg.stick | 0, msg.axis | 0, msg.value | 0]);
			return;
		case "clear_input":
			if (M) M._mimi_core_clear_input();
			return;
		case "set_option":
			if (M) M.ccall("mimi_core_set_option", null, ["string", "string"], [String(msg.key), String(msg.value)]);
			return;
		case "options_changed":
			if (M) M._mimi_core_notify_options_changed();
			return;
		case "set_paused":
			{
				var want = !!msg.paused;
				var was = paused;
				paused = want;
				if (want && rewindHeld) stopRewindHold();
				if (want && !was) {
					if (M) {
						// Drop audio produced while paused so it cannot leak into
						// the resume path.
						M._mimi_core_audio_clear();
					}
					if (started) {
						snapshotSram(false);
						snapshotRtc(false);
						if (rewind.enabled && captureRewind(emuFrames)) postRewindEntries();
					}
					// While paused no frame ticks or log polls are scheduled:
					// the worker sleeps until a message wakes it (battery).
					stopLogTimer();
				} else if (!want) {
					deadline = performance.now();
					ensureLogTimer();
					scheduleTick(0);
				}
			}
			return;
		case "set_fast_forward":
			fastForward = !!msg.enabled;
			// Fast forward produces 4x audio; skip it instead of building a
			// backlog (clears whatever is buffered now).
			if (fastForward) {
				if (rewindHeld) stopRewindHold();
				if (M) M._mimi_core_audio_clear();
			}
			deadline = performance.now();
			if (!paused) scheduleTick(0);
			return;
		case "rewind_start":
			startRewindHold();
			return;
		case "rewind_stop":
			stopRewindHold();
			return;
		case "reset":
			if (M) {
				M._mimi_core_reset();
				applyCheats(activeCheats);
			}
			return;
		case "cheats_apply":
			applyCheats(msg.codes || []);
			return;
		case "serialize":
			handleSerialize(msg);
			return;
		case "unserialize":
			handleUnserialize(msg);
			return;
		case "rewind_config":
			{
				if (typeof msg.enabled === "boolean") rewind.enabled = msg.enabled;
				if (typeof msg.budgetBytes === "number" && msg.budgetBytes > 0) rewind.budgetBytes = msg.budgetBytes;
				if (typeof msg.intervalFrames === "number" && msg.intervalFrames > 0) rewind.intervalFrames = Math.max(1, msg.intervalFrames | 0);
				if (!rewind.enabled) {
					clearRewind();
				} else {
					evictRewind();
					postRewindEntries();
				}
			}
			return;
		case "rewind_load":
			handleRewindLoad(msg);
			return;
		case "rewind_clear":
			clearRewind();
			return;
		case "rewind_thumbnail":
			{
				var frame = msg.frame | 0;
				var found = null;
				for (var i = 0; i < rewind.entries.length; i++) {
					if (rewind.entries[i].frame === frame) { found = rewind.entries[i]; break; }
				}
				if (found && found.thumb) {
					var copy = found.thumb.slice();
					post({ type: "rewind_thumbnail", frame: frame, found: true, width: found.thumbW, height: found.thumbH, data: copy.buffer }, [copy.buffer]);
				} else {
					post({ type: "rewind_thumbnail", frame: frame, found: false });
				}
			}
			return;
		case "flush_sram":
			if (started) { snapshotSram(false); snapshotRtc(false); }
			return;
		case "write_sram":
			{
				// Test/diagnostic hook (?mimi_test=1): overwrite core SRAM bytes.
				var wbytes = b64ToBytes(String(msg.dataB64 || ""));
				var wp = M._malloc(wbytes.length);
				M.HEAPU8.set(wbytes, wp);
				var wn = M.ccall("mimi_core_write_sram", "number", ["number", "number"], [wp, wbytes.length]) | 0;
				M._free(wp);
				snapshotSram(false);
				post({ type: "sram_written", id: msg.id || 0, bytes: wn });
			}
			return;
		case "read_sram":
			{
				var rs = readSram();
				var rb = rs ? rs : new Uint8Array(0);
				post({ type: "sram_value", id: msg.id || 0, dataB64: bytesToB64(rb) });
			}
			return;
		case "write_rtc":
			{
				// Test/diagnostic hook (?mimi_test=1): overwrite core RTC bytes.
				var rtbytes = b64ToBytes(String(msg.dataB64 || ""));
				var rtp = M._malloc(rtbytes.length);
				M.HEAPU8.set(rtbytes, rtp);
				var rtn = M.ccall("mimi_core_write_rtc", "number", ["number", "number"], [rtp, rtbytes.length]) | 0;
				M._free(rtp);
				snapshotRtc(false);
				post({ type: "rtc_written", id: msg.id || 0, bytes: rtn });
			}
			return;
		case "read_rtc":
			{
				var rr = readRtc();
				var rrb = rr ? rr : new Uint8Array(0);
				post({ type: "rtc_value", id: msg.id || 0, dataB64: bytesToB64(rrb) });
			}
			return;
		case "flash_reset":
			if (flashMetric) flashMetric.reset();
			return;
		default:
			post({ type: "log", text: "worker: unknown message type " + String(msg.type) });
			return;
	}
}

function drainPending() {
	var queued = pendingMessages;
	pendingMessages = [];
	for (var i = 0; i < queued.length; i++) handleMessage(queued[i]);
}

// ---- pacing loop -----------------------------------------------------------
// One timer at a time, wake-up timed to the next frame deadline (not a 1 ms
// poll: that woke the worker ~1000 times/s and burned phone battery). While
// paused nothing is scheduled at all; messages (unpause, rewind, state I/O)
// are still handled by the worker event loop as they arrive.

var tickScheduled = false;

function scheduleTick(delayMs) {
	if (stopped || !started || paused) return;
	if (tickScheduled) return;
	tickScheduled = true;
	var delay = typeof delayMs === "number" ? delayMs : 0;
	if (delay < 0) delay = 0;
	setTimeout(function () {
		tickScheduled = false;
		tick();
	}, delay);
}

function nextTickDelay(now) {
	if (paused) return -1;
	if (rewindHeld) return Math.max(0, rewindNextAt - now);
	var wait = deadline - now;
	if (wait < 0) wait = 0;
	// Defensive upper bound so clock jumps never park the loop for long.
	if (wait > 100) wait = 100;
	return wait;
}

function tick() {
	if (stopped || !started || !M || paused) return;
	try {
		var now = performance.now();
		if (rewindHeld) {
			// Continuous rewind: while the button is held, restore older
			// keyframes at a fixed cadence. Video is refreshed from each
			// restored state; audio stays cleared.
			if (now >= rewindNextAt) {
				stepRewind();
				rewindNextAt = now + REWIND_STEP_MS;
			}
		} else {
			if (deadline < now - 250) deadline = now; // fell behind: drop missed frames
			var maxFrames = fastForward ? 4 : 2;
			var step = fastForward ? frameInterval / 4 : frameInterval;
			var ran = 0;
			while (deadline <= now && ran < maxFrames) {
				M._mimi_core_run();
				emuFrames++;
				deadline += step;
				ran++;
			}
			if (ran > 0) {
				flushVideo();
				if (fastForward) {
					// Emulation runs at 4x; audio is skipped while fast-forwarding.
					M._mimi_core_audio_clear();
				} else {
					flushAudio();
				}
				maybeCaptureRewind();
				logTickCounter += ran;
				if (logTickCounter >= 30) {
					logTickCounter = 0;
					snapshotSram(false);
					snapshotRtc(false);
				}
			}
		}
	} catch (err) {
		post({ type: "error", message: String(err && err.stack ? err.stack : err) });
		shutdown();
		return;
	}
	var afterTick = performance.now();
	tickCount += 1;
	if (afterTick - statsLastAt >= 1000) {
		var deltaTicks = tickCount - statsTickBase;
		var deltaPolls = logPollCount - statsLogBase;
		statsTickBase = tickCount;
		statsLogBase = logPollCount;
		statsLastAt = afterTick;
		if (deltaTicks > 0 || deltaPolls > 0) {
			post({ type: "stats", ticks: deltaTicks, logPolls: deltaPolls });
		}
	}
	scheduleTick(nextTickDelay(afterTick));
}

function shutdown() {
	if (stopped) return;
	stopped = true;
	rewindHeld = false;
	stopLogTimer();
	try {
		if (M && started) {
			snapshotSram(false);
			snapshotRtc(false);
			M._mimi_core_deinit();
		} else if (M) {
			try { M._mimi_core_deinit(); } catch (err) { /* ignore */ }
		}
	} catch (err) { /* ignore */ }
	M = null;
	started = false;
	try { self.close(); } catch (err) { /* ignore */ }
}

self.onmessage = function (ev) {
	var msg = ev.data;
	if (!started && msg && msg.type !== "start" && msg.type !== "stop") {
		pendingMessages.push(msg);
		return;
	}
	handleMessage(msg);
};
