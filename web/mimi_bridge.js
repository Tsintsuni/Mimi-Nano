/*
 * Mimi Nano main-thread JS bridge (window.MimiBridge).
 * Owns IndexedDB ROM storage, browser services, debug/test hooks and
 * later the game-session Web Worker. Classic script; loaded before Godot.
 * GDScript calls only these methods; see docs/architecture.md.
 */
(function () {
	"use strict";

	var DB_NAME = "mimi-nano";
	var DB_VERSION = 1;
	var MAX_ROM_BYTES = 64 * 1024 * 1024;
	var MAX_ARCHIVE_BYTES = 128 * 1024 * 1024;

	var SYSTEM_TABLE = {
		nes: { system: "NES", core: "nestopia_libretro", coreId: "nestopia" },
		unf: { system: "NES", core: "nestopia_libretro", coreId: "nestopia" },
		sfc: { system: "SNES", core: "snes9x_libretro", coreId: "snes9x" },
		smc: { system: "SNES", core: "snes9x_libretro", coreId: "snes9x" },
		gba: { system: "Game Boy Advance", core: "mgba_libretro", coreId: "mgba" },
		gb: { system: "Game Boy", core: "gambatte_libretro", coreId: "gambatte" },
		gbc: { system: "Game Boy", core: "gambatte_libretro", coreId: "gambatte" }
	};

	// ---- small helpers -----------------------------------------------------

	function nowSeconds() {
		return Math.floor(Date.now() / 1000);
	}

	function extOf(name) {
		var base = String(name || "").split(/[\\/]/).pop();
		var idx = base.lastIndexOf(".");
		if (idx <= 0 || idx === base.length - 1) return "";
		return base.slice(idx + 1).toLowerCase();
	}

	function cleanTitle(name) {
		var base = String(name || "").split(/[\\/]/).pop();
		var idx = base.lastIndexOf(".");
		if (idx > 0) base = base.slice(0, idx);
		base = base.replace(/_/g, " ").replace(/\s+/g, " ").trim();
		return base.length > 0 ? base : "Game";
	}

	function hexOf(buffer) {
		var bytes = new Uint8Array(buffer);
		var out = "";
		for (var i = 0; i < bytes.length; i++) {
			var h = bytes[i].toString(16);
			out += h.length === 1 ? "0" + h : h;
		}
		return out;
	}

	function base64ToBytes(b64) {
		var bin = atob(b64);
		var out = new Uint8Array(bin.length);
		for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
		return out;
	}

	function bytesToBase64(bytes) {
		var u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
		var chunks = [];
		var step = 0x8000;
		for (var i = 0; i < u8.length; i += step) {
			chunks.push(String.fromCharCode.apply(null, u8.subarray(i, i + step)));
		}
		return btoa(chunks.join(""));
	}

	function params() {
		try {
			return new URLSearchParams(window.location.search || "");
		} catch (err) {
			return new URLSearchParams("");
		}
	}

	function hasFlag(name) {
		return params().get(name) === "1";
	}

	// ---- IndexedDB ---------------------------------------------------------

	var dbPromise = null;

	function openDb() {
		if (dbPromise) return dbPromise;
		dbPromise = new Promise(function (resolve, reject) {
			var req;
			try {
				req = indexedDB.open(DB_NAME, DB_VERSION);
			} catch (err) {
				reject(err);
				return;
			}
			req.onupgradeneeded = function () {
				var db = req.result;
				if (!db.objectStoreNames.contains("roms")) {
					db.createObjectStore("roms", { keyPath: "id" });
				}
				if (!db.objectStoreNames.contains("meta")) {
					db.createObjectStore("meta", { keyPath: "key" });
				}
			};
			req.onsuccess = function () { resolve(req.result); };
			req.onerror = function () { reject(req.error || new Error("idb_open_failed")); };
		});
		return dbPromise;
	}

	function idbReq(store, mode, fn) {
		return openDb().then(function (db) {
			return new Promise(function (resolve, reject) {
				var tx = db.transaction(store, mode);
				var req = fn(tx.objectStore(store));
				tx.oncomplete = function () { resolve(req ? req.result : undefined); };
				tx.onerror = function () { reject(tx.error || new Error("idb_tx_failed")); };
				tx.onabort = function () { reject(tx.error || new Error("idb_tx_aborted")); };
			});
		});
	}

	function idbGet(store, key) {
		return idbReq(store, "readonly", function (s) { return s.get(key); });
	}
	function idbPut(store, value) {
		return idbReq(store, "readwrite", function (s) { return s.put(value); });
	}
	function idbDelete(store, key) {
		return idbReq(store, "readwrite", function (s) { return s.delete(key); });
	}

	// Loads every ROM record (without the binary payload) via a cursor so
	// large buffers are never retained by the cache.
	function readRomMetadata() {
		return openDb().then(function (db) {
			return new Promise(function (resolve, reject) {
				var out = [];
				var tx = db.transaction("roms", "readonly");
				var req = tx.objectStore("roms").openCursor();
				req.onsuccess = function () {
					var cursor = req.result;
					if (!cursor) {
						out.sort(function (a, b) { return a.title.localeCompare(b.title); });
						resolve(out);
						return;
					}
					var v = cursor.value || {};
					out.push({
						id: v.id,
						name: v.name,
						title: v.title,
						original_name: v.name,
						ext: v.ext,
						system: v.system,
						size: v.size,
						addedAt: v.addedAt,
						added_at: v.addedAt,
						core: SYSTEM_TABLE[v.ext] ? SYSTEM_TABLE[v.ext].core : "",
						core_id: SYSTEM_TABLE[v.ext] ? SYSTEM_TABLE[v.ext].coreId : "",
						path: "rom://" + v.id
					});
					cursor.continue();
				};
				req.onerror = function () { reject(req.error || new Error("idb_cursor_failed")); };
			});
		});
	}

	// ---- library cache -----------------------------------------------------

	var romsCache = [];
	var libraryRev = 0;
	var libraryReady = false;

	function refreshRomsCache() {
		return readRomMetadata().then(function (list) {
			romsCache = list;
			libraryReady = true;
			libraryRev += 1;
			return list;
		}).catch(function (err) {
			console.warn("[MimiBridge] refreshRomsCache failed", err);
			libraryReady = true;
			libraryRev += 1;
			return romsCache;
		});
	}

	function listRoms() {
		return JSON.stringify(romsCache);
	}

	function getLibraryRev() {
		return libraryRev;
	}

	function isLibraryReady() {
		return libraryReady;
	}

	// ---- import pipeline ---------------------------------------------------

	var importStatus = {
		busy: false,
		total: 0,
		done: 0,
		added: 0,
		skippedDuplicates: 0,
		skippedUnsupported: 0,
		errors: [],
		lastAddedId: ""
	};

	var fileInput = null;

	function ensureFileInput() {
		if (fileInput) return fileInput;
		fileInput = document.createElement("input");
		fileInput.type = "file";
		fileInput.multiple = true;
		// Android's DocumentsUI filters by MIME type; ROM extensions have no
		// registered MIME so an accept list hides them ("Sin elementos").
		// Accept every file and let the importer validate extensions.
		fileInput.accept = "*/*";
		fileInput.style.display = "none";
		fileInput.setAttribute("aria-hidden", "true");
		document.body.appendChild(fileInput);
		fileInput.addEventListener("change", function () {
			var files = [];
			if (fileInput.files) {
				for (var i = 0; i < fileInput.files.length; i++) files.push(fileInput.files[i]);
			}
			fileInput.value = "";
			if (files.length > 0) importFileList(files);
		});
		return fileInput;
	}

	function pickRomFiles() {
		try {
			var input = ensureFileInput();
			input.click();
			return JSON.stringify({ ok: true });
		} catch (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		}
	}

	function getImportStatus() {
		return JSON.stringify(importStatus);
	}

	function inflateRaw(u8, cap) {
		if (typeof DecompressionStream === "undefined") {
			return Promise.reject({ code: "unsupported_zip_method", detail: "no DecompressionStream" });
		}
		var stream = new ReadableStream({
			start: function (controller) {
				controller.enqueue(u8);
				controller.close();
			}
		});
		var inflated;
		try {
			inflated = stream.pipeThrough(new DecompressionStream("deflate-raw"));
		} catch (err) {
			return Promise.reject({ code: "corrupt_zip", detail: String(err) });
		}
		var reader = inflated.getReader();
		var chunks = [];
		var total = 0;
		function pump() {
			return reader.read().then(function (res) {
				if (res.done) {
					var out = new Uint8Array(total);
					var offset = 0;
					for (var i = 0; i < chunks.length; i++) {
						out.set(chunks[i], offset);
						offset += chunks[i].length;
					}
					return out;
				}
				total += res.value.length;
				if (total > cap) {
					try { reader.cancel(); } catch (err) { /* ignore */ }
					return Promise.reject({ code: "too_large", detail: "inflated archive entry exceeds limit" });
				}
				chunks.push(res.value);
				return pump();
			});
		}
		return pump().catch(function (err) {
			if (err && err.code) return Promise.reject(err);
			return Promise.reject({ code: "corrupt_zip", detail: String(err) });
		});
	}

	function readZipEntries(buffer) {
		var view = new DataView(buffer);
		var u8 = new Uint8Array(buffer);
		if (u8.length < 22) throw { code: "corrupt_zip", detail: "file too small" };
		var eocd = -1;
		var minPos = Math.max(0, u8.length - 22 - 65535);
		for (var pos = u8.length - 22; pos >= minPos; pos--) {
			if (view.getUint32(pos, true) === 0x06054b50) { eocd = pos; break; }
		}
		if (eocd < 0) throw { code: "corrupt_zip", detail: "EOCD not found" };
		var totalEntries = view.getUint16(eocd + 10, true);
		var cdSize = view.getUint32(eocd + 12, true);
		var cdOffset = view.getUint32(eocd + 16, true);
		if (totalEntries === 0xffff || cdSize === 0xffffffff || cdOffset === 0xffffffff) {
			throw { code: "zip64_unsupported", detail: "ZIP64 archive" };
		}
		if (cdOffset + cdSize > u8.length) throw { code: "corrupt_zip", detail: "central directory out of range" };
		var entries = [];
		var p = cdOffset;
		var decoder = new TextDecoder("utf-8");
		for (var i = 0; i < totalEntries; i++) {
			if (p + 46 > cdOffset + cdSize || view.getUint32(p, true) !== 0x02014b50) {
				throw { code: "corrupt_zip", detail: "bad central directory entry" };
			}
			var flags = view.getUint16(p + 8, true);
			var method = view.getUint16(p + 10, true);
			var crc = view.getUint32(p + 16, true);
			var compSize = view.getUint32(p + 20, true);
			var uncompSize = view.getUint32(p + 24, true);
			var nameLen = view.getUint16(p + 28, true);
			var extraLen = view.getUint16(p + 30, true);
			var commentLen = view.getUint16(p + 32, true);
			var localOffset = view.getUint32(p + 42, true);
			if (compSize === 0xffffffff || uncompSize === 0xffffffff || localOffset === 0xffffffff) {
				throw { code: "zip64_unsupported", detail: "ZIP64 entry" };
			}
			var name = decoder.decode(u8.subarray(p + 46, p + 46 + nameLen));
			entries.push({
				name: name, flags: flags, method: method, crc: crc, compSize: compSize,
				uncompSize: uncompSize, localOffset: localOffset
			});
			p += 46 + nameLen + extraLen + commentLen;
		}
		return entries;
	}

	function extractZipEntry(buffer, entry, cap) {
		var limit = cap > 0 ? cap : MAX_ROM_BYTES;
		var view = new DataView(buffer);
		var u8 = new Uint8Array(buffer);
		var off = entry.localOffset;
		if (off + 30 > u8.length || view.getUint32(off, true) !== 0x04034b50) {
			return Promise.reject({ code: "corrupt_zip", detail: "bad local header" });
		}
		var nameLen = view.getUint16(off + 26, true);
		var extraLen = view.getUint16(off + 28, true);
		var dataStart = off + 30 + nameLen + extraLen;
		var dataEnd = dataStart + entry.compSize;
		if (dataEnd > u8.length) {
			return Promise.reject({ code: "corrupt_zip", detail: "entry data out of range" });
		}
		var data = u8.subarray(dataStart, dataEnd);
		if (entry.method === 0) {
			if (data.length > limit) {
				return Promise.reject({ code: "too_large", detail: "archive entry exceeds limit" });
			}
			return Promise.resolve(data.slice());
		}
		if (entry.method === 8) {
			return inflateRaw(data.slice(), limit);
		}
		return Promise.reject({ code: "unsupported_zip_method", detail: "method " + entry.method });
	}

	function dataViewOf(bytes) {
		return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
	}

	function importOneFile(file) {
		var outerName = String(file.name || "game");
		var outerExt = extOf(outerName);
		return file.arrayBuffer().then(function (buffer) {
			if (outerExt === "zip") {
				return importZipBuffer(buffer, outerName);
			}
			if (!SYSTEM_TABLE[outerExt]) {
				return { added: false, duplicate: false, unsupported: true, code: "unsupported_format", name: outerName };
			}
			if (buffer.byteLength > MAX_ROM_BYTES) {
				return { added: false, unsupported: true, code: "too_large", name: outerName };
			}
			return storeRom(buffer, outerName, outerExt);
		}).catch(function (err) {
			var code = (err && err.code) || "read_failed";
			var detail = (err && err.detail) || String(err);
			return { added: false, unsupported: true, code: code, detail: detail, name: outerName };
		});
	}

	function importZipBuffer(buffer, archiveName) {
		if (buffer.byteLength > MAX_ARCHIVE_BYTES) {
			return Promise.resolve({ added: false, unsupported: true, code: "too_large", name: archiveName });
		}
		var entries;
		try {
			entries = readZipEntries(buffer);
		} catch (err) {
			return Promise.resolve({
				added: false, unsupported: true, code: (err && err.code) || "corrupt_zip",
				detail: (err && err.detail) || String(err), name: archiveName
			});
		}
		var candidates = entries.filter(function (e) {
			if (!e.name || e.name.endsWith("/")) return false;
			if (e.name.startsWith("__MACOSX/") || e.name.indexOf("/__MACOSX/") >= 0) return false;
			var parts = e.name.split("/");
			var base = parts[parts.length - 1];
			if (!base || base.startsWith(".")) return false;
			return !!SYSTEM_TABLE[extOf(base)];
		});
		var encrypted = candidates.filter(function (e) { return (e.flags & 1) !== 0; });
		if (candidates.length === 0 && encrypted.length === 0) {
			return Promise.resolve({ added: false, unsupported: true, code: "no_rom_in_zip", name: archiveName });
		}
		if (encrypted.length === candidates.length) {
			return Promise.resolve({ added: false, unsupported: true, code: "encrypted_zip", name: archiveName });
		}
		candidates.sort(function (a, b) { return a.name < b.name ? -1 : a.name > b.name ? 1 : 0; });
		var chosen = candidates[0];
		var innerBase = chosen.name.split("/").pop();
		var innerExt = extOf(innerBase);
		return extractZipEntry(buffer, chosen).then(function (bytes) {
			return storeRom(bytes, innerBase || archiveName, innerExt);
		}, function (err) {
			return {
				added: false, unsupported: true, code: (err && err.code) || "corrupt_zip",
				detail: (err && err.detail) || String(err), name: archiveName
			};
		});
	}

	function storeRom(buffer, name, ext) {
		var info = SYSTEM_TABLE[ext];
		if (!info) {
			return Promise.resolve({ added: false, unsupported: true, code: "unsupported_format", name: name });
		}
		return crypto.subtle.digest("SHA-256", buffer).then(function (digestBuf) {
			var id = hexOf(digestBuf);
			return idbGet("roms", id).then(function (existing) {
				if (existing) {
					return { added: false, duplicate: true, name: name, id: id };
				}
				var record = {
					id: id,
					name: name,
					title: cleanTitle(name),
					ext: ext,
					system: info.system,
					size: buffer.byteLength,
					addedAt: nowSeconds(),
					data: buffer
				};
				return idbPut("roms", record).then(function () {
					return { added: true, name: name, id: id };
				});
			});
		});
	}

	function importFileList(files) {
		importStatus = {
			busy: true, total: files.length, done: 0, added: 0,
			skippedDuplicates: 0, skippedUnsupported: 0, errors: [], lastAddedId: ""
		};
		var chain = Promise.resolve();
		files.forEach(function (file) {
			chain = chain.then(function () {
				return importOneFile(file).then(function (result) {
					importStatus.done += 1;
					if (result.added) {
						importStatus.added += 1;
						importStatus.lastAddedId = result.id;
					} else if (result.duplicate) {
						importStatus.skippedDuplicates += 1;
					} else {
						importStatus.skippedUnsupported += 1;
						importStatus.errors.push({
							name: result.name || "",
							code: result.code || "read_failed",
							detail: result.detail || ""
						});
					}
				});
			});
		});
		chain.then(function () {
			if (importStatus.added > 0 && navigator.storage && navigator.storage.persist) {
				try { navigator.storage.persist().catch(function () {}); } catch (err) { /* ignore */ }
			}
			return refreshRomsCache();
		}).catch(function (err) {
			importStatus.errors.push({ name: "", code: "read_failed", detail: String(err) });
		}).then(function () {
			importStatus.busy = false;
		});
	}

	function deleteRom(id) {
		if (!id) return JSON.stringify({ ok: false });
		idbDelete("roms", String(id)).then(function () {
			return refreshRomsCache();
		}).catch(function (err) {
			console.warn("[MimiBridge] deleteRom failed", err);
		});
		return JSON.stringify({ ok: true });
	}

	function getRomMeta(id) {
		var meta = null;
		for (var i = 0; i < romsCache.length; i++) {
			if (romsCache[i].id === id) { meta = romsCache[i]; break; }
		}
		return JSON.stringify(meta || {});
	}

	function getTotalRomBytes() {
		var total = 0;
		for (var i = 0; i < romsCache.length; i++) total += Number(romsCache[i].size) || 0;
		return total;
	}

	// ---- storage ----------------------------------------------------------

	var storageInfo = { usage: 0, quota: 0, persisted: false, supported: false };

	function refreshStorageEstimate() {
		if (!navigator.storage || !navigator.storage.estimate) {
			return Promise.resolve(storageInfo);
		}
		storageInfo.supported = true;
		var tasks = [navigator.storage.estimate().then(function (est) {
			storageInfo.usage = est.usage || 0;
			storageInfo.quota = est.quota || 0;
		}).catch(function () {})];
		if (navigator.storage.persisted) {
			tasks.push(navigator.storage.persisted().then(function (p) {
				storageInfo.persisted = !!p;
			}).catch(function () {}));
		}
		return Promise.all(tasks).then(function () { return storageInfo; });
	}

	function getStorageEstimate() {
		refreshStorageEstimate();
		return JSON.stringify(storageInfo);
	}

	function requestPersist() {
		if (!navigator.storage || !navigator.storage.persist) {
			return JSON.stringify({ ok: false, persisted: false });
		}
		return JSON.stringify({ ok: true, requested: true });
	}

	// Actually persist asynchronously and report via storageInfo.
	function requestPersistAsync() {
		if (!navigator.storage || !navigator.storage.persist) return;
		navigator.storage.persist().then(function (p) {
			storageInfo.persisted = !!p;
		}).catch(function () {});
	}

	// ---- save backup export / import --------------------------------------

	var BACKUP_MANIFEST_NAME = "mimi-backup.json";
	var BACKUP_FORMAT = "mimi-nano-saves";
	var BACKUP_VERSION = 1;
	var MAX_BACKUP_FILE_BYTES = 32 * 1024 * 1024;
	var MAX_BACKUP_THUMB_BYTES = 4 * 1024 * 1024;
	var MAX_BACKUP_MANIFEST_BYTES = 1024 * 1024;
	var MAX_BACKUP_ARCHIVE_BYTES = 256 * 1024 * 1024;
	var MAX_BACKUP_UNCOMPRESSED_BYTES = 256 * 1024 * 1024;
	var MAX_BACKUP_ENTRIES = 4096;

	var crcTable = null;

	function crc32Bytes(u8) {
		if (!crcTable) {
			crcTable = new Uint32Array(256);
			for (var n = 0; n < 256; n++) {
				var c = n;
				for (var k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
				crcTable[n] = c >>> 0;
			}
		}
		var crc = 0xFFFFFFFF;
		for (var i = 0; i < u8.length; i++) crc = crcTable[(crc ^ u8[i]) & 0xFF] ^ (crc >>> 8);
		return (crc ^ 0xFFFFFFFF) >>> 0;
	}

	function validBackupEntryName(name) {
		if (typeof name !== "string" || name.length === 0 || name.length > 240) return false;
		if (name.indexOf("\\") >= 0 || name.indexOf("\0") >= 0 || name.charAt(0) === "/") return false;
		var parts = name.split("/");
		for (var i = 0; i < parts.length; i++) {
			if (!parts[i] || parts[i] === "." || parts[i] === "..") return false;
		}
		return true;
	}

	function backupNumber(value, fallback) {
		return (typeof value === "number" && isFinite(value) && Math.floor(value) === value) ? value : fallback;
	}

	function backupText(value, maxLength, fallback) {
		var text = typeof value === "string" ? value.trim() : "";
		if (!text) return fallback;
		return text.length > maxLength ? text.slice(0, maxLength) : text;
	}

	function validateBackupManifest(raw) {
		if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw { code: "invalid_manifest", detail: "not an object" };
		if (raw.format !== BACKUP_FORMAT || backupNumber(raw.version, -1) !== BACKUP_VERSION) {
			throw { code: "invalid_manifest", detail: "format/version" };
		}
		if (!Array.isArray(raw.games) || raw.games.length === 0 || raw.games.length > MAX_BACKUP_ENTRIES) {
			throw { code: "invalid_manifest", detail: "games" };
		}
		var seenIds = {};
		var games = [];
		for (var i = 0; i < raw.games.length; i++) {
			var g = raw.games[i];
			if (!g || typeof g !== "object" || Array.isArray(g)) throw { code: "invalid_manifest", detail: "game" };
			var romId = typeof g.rom_id === "string" ? g.rom_id.trim() : "";
			if (!/^[0-9a-f]{64}$/.test(romId) || seenIds[romId]) throw { code: "invalid_manifest", detail: "rom_id" };
			seenIds[romId] = true;
			var saveSize = backupNumber(g.save_size, -1);
			if (saveSize < 0 || saveSize > MAX_BACKUP_FILE_BYTES) throw { code: "invalid_manifest", detail: "save_size" };
			var rtcSize = 0;
			if (Object.prototype.hasOwnProperty.call(g, "rtc_size")) {
				rtcSize = backupNumber(g.rtc_size, -1);
				if (rtcSize < 0 || rtcSize > MAX_BACKUP_FILE_BYTES) throw { code: "invalid_manifest", detail: "rtc_size" };
			}
			if (!Array.isArray(g.slots) || g.slots.length > 4) throw { code: "invalid_manifest", detail: "slots" };
			var seenSlots = {};
			var slots = [];
			for (var j = 0; j < g.slots.length; j++) {
				var s = g.slots[j];
				if (!s || typeof s !== "object" || Array.isArray(s)) throw { code: "invalid_manifest", detail: "slot" };
				var slot = backupNumber(s.slot, -1);
				if (slot < 0 || slot > 3 || seenSlots[slot]) throw { code: "invalid_manifest", detail: "slot index" };
				seenSlots[slot] = true;
				var stateSize = backupNumber(s.state_size, -1);
				if (stateSize <= 0 || stateSize > MAX_BACKUP_FILE_BYTES) throw { code: "invalid_manifest", detail: "state_size" };
				if (typeof s.has_thumb !== "boolean") throw { code: "invalid_manifest", detail: "has_thumb" };
				var thumbSize = backupNumber(s.thumb_size, -1);
				if (s.has_thumb) {
					if (thumbSize <= 0 || thumbSize > MAX_BACKUP_THUMB_BYTES) throw { code: "invalid_manifest", detail: "thumb_size" };
				} else if (thumbSize !== 0) {
					throw { code: "invalid_manifest", detail: "thumb_size" };
				}
				var time = backupNumber(s.time, 0);
				var playtime = backupNumber(s.playtime, 0);
				if (time < 0 || playtime < 0) throw { code: "invalid_manifest", detail: "time" };
				slots.push({
					slot: slot, time: time, playtime: playtime, state_size: stateSize,
					has_thumb: s.has_thumb, thumb_size: thumbSize
				});
			}
			if (saveSize === 0 && rtcSize === 0 && slots.length === 0) throw { code: "invalid_manifest", detail: "empty game" };
			slots.sort(function (a, b) { return a.slot - b.slot; });
			games.push({
				rom_id: romId,
				title: backupText(g.title, 200, "Game"),
				system: backupText(g.system, 64, ""),
				core: backupText(g.core, 128, ""),
				save_size: saveSize,
				rtc_size: rtcSize,
				slots: slots
			});
		}
		return {
			format: BACKUP_FORMAT,
			version: BACKUP_VERSION,
			app: backupText(raw.app, 64, "Mimi Nano"),
			app_version: backupText(raw.app_version, 64, ""),
			created: Math.max(0, backupNumber(raw.created, 0)),
			games: games
		};
	}

	function expectedBackupFiles(manifest) {
		var expected = new Map();
		for (var i = 0; i < manifest.games.length; i++) {
			var g = manifest.games[i];
			if (g.save_size > 0) expected.set("saves/" + g.rom_id + ".srm", { size: g.save_size });
			if (g.rtc_size > 0) expected.set("saves/" + g.rom_id + ".rtc", { size: g.rtc_size });
			for (var j = 0; j < g.slots.length; j++) {
				var s = g.slots[j];
				expected.set("states/" + g.rom_id + "/slot" + s.slot + ".state", { size: s.state_size });
				if (s.has_thumb) expected.set("states/" + g.rom_id + "/slot" + s.slot + ".png", { size: s.thumb_size });
			}
		}
		return expected;
	}

	function extractBackupEntry(buffer, entry, limit) {
		return extractZipEntry(buffer, entry, limit).then(function (bytes) {
			if (bytes.length > limit) throw { code: "too_large", detail: "archive entry exceeds limit" };
			if (crc32Bytes(bytes) !== (entry.crc >>> 0)) throw { code: "corrupt_zip", detail: "CRC mismatch for " + entry.name };
			return bytes;
		});
	}

	function parseBackupZip(buffer, archiveName) {
		return Promise.resolve().then(function () {
			if (buffer.byteLength > MAX_BACKUP_ARCHIVE_BYTES) throw { code: "too_large", detail: "archive too large" };
			var entries;
			try {
				entries = readZipEntries(buffer);
			} catch (err) {
				throw { code: (err && err.code) || "corrupt_zip", detail: (err && err.detail) || String(err) };
			}
			if (!entries.length || entries.length > MAX_BACKUP_ENTRIES) throw { code: "invalid_backup", detail: "entry count" };
			var byName = new Map();
			for (var i = 0; i < entries.length; i++) {
				var entry = entries[i];
				if (entry.name.endsWith("/")) continue;
				if (!validBackupEntryName(entry.name)) throw { code: "invalid_backup", detail: "unsafe path" };
				if ((entry.flags & 1) !== 0) throw { code: "encrypted_zip", detail: entry.name };
				if (entry.method !== 0 && entry.method !== 8) throw { code: "unsupported_zip_method", detail: "method " + entry.method };
				if (byName.has(entry.name)) throw { code: "invalid_backup", detail: "duplicate entry" };
				byName.set(entry.name, entry);
			}
			var manifestEntry = byName.get(BACKUP_MANIFEST_NAME);
			if (!manifestEntry) throw { code: "missing_manifest" };
			if (manifestEntry.uncompSize > MAX_BACKUP_MANIFEST_BYTES) throw { code: "invalid_manifest", detail: "too large" };
			return extractBackupEntry(buffer, manifestEntry, MAX_BACKUP_MANIFEST_BYTES).then(function (manifestBytes) {
				var raw;
				try {
					raw = JSON.parse(new TextDecoder("utf-8").decode(manifestBytes));
				} catch (err) {
					throw { code: "invalid_manifest", detail: "json" };
				}
				var manifest = validateBackupManifest(raw);
				var expected = expectedBackupFiles(manifest);
				var names = Array.from(expected.keys());
				var total = 0;
				for (var n = 0; n < names.length; n++) {
					var name = names[n];
					if (!byName.has(name)) throw { code: "missing_file", detail: name };
					total += expected.get(name).size;
				}
				if (total > MAX_BACKUP_UNCOMPRESSED_BYTES) throw { code: "too_large", detail: "uncompressed too large" };
				var allowed = {};
				allowed[BACKUP_MANIFEST_NAME] = true;
				for (var a = 0; a < names.length; a++) allowed[names[a]] = true;
				byName.forEach(function (_v, key) {
					if (!allowed[key]) throw { code: "invalid_backup", detail: "unexpected entry " + key };
				});
				var files = new Map();
				var chain = Promise.resolve();
				names.forEach(function (path) {
					chain = chain.then(function () {
						var info = expected.get(path);
						var en = byName.get(path);
						if (en.uncompSize !== info.size) throw { code: "invalid_backup", detail: "size mismatch " + path };
						return extractBackupEntry(buffer, en, info.size).then(function (bytes) {
							if (bytes.length !== info.size) throw { code: "invalid_backup", detail: "size mismatch " + path };
							files.set(path, bytes);
						});
					});
				});
				return chain.then(function () {
					return { manifest: manifest, files: files, archiveName: archiveName };
				});
			});
		});
	}

	function buildStoredZip(entries) {
		if (!entries.length || entries.length > 65535) throw { code: "too_large", detail: "entry count" };
		var encoder = new TextEncoder();
		var now = new Date();
		var dosTime = ((now.getHours() & 31) << 11) | ((now.getMinutes() & 63) << 5) | ((Math.floor(now.getSeconds() / 2)) & 31);
		var dosDate = (((Math.max(1980, now.getFullYear()) - 1980) & 127) << 9) | (((now.getMonth() + 1) & 15) << 5) | (now.getDate() & 31);
		var locals = [];
		var centrals = [];
		var offset = 0;
		for (var i = 0; i < entries.length; i++) {
			var nameBytes = encoder.encode(entries[i].name);
			var data = entries[i].data;
			var crc = crc32Bytes(data);
			var local = new Uint8Array(30 + nameBytes.length);
			var lv = new DataView(local.buffer);
			lv.setUint32(0, 0x04034b50, true);
			lv.setUint16(4, 20, true);
			lv.setUint16(6, 0x0800, true);
			lv.setUint16(8, 0, true);
			lv.setUint16(10, dosTime, true);
			lv.setUint16(12, dosDate, true);
			lv.setUint32(14, crc, true);
			lv.setUint32(18, data.length, true);
			lv.setUint32(22, data.length, true);
			lv.setUint16(26, nameBytes.length, true);
			local.set(nameBytes, 30);
			locals.push(local, data);
			var central = new Uint8Array(46 + nameBytes.length);
			var cv = new DataView(central.buffer);
			cv.setUint32(0, 0x02014b50, true);
			cv.setUint16(4, 20, true);
			cv.setUint16(6, 20, true);
			cv.setUint16(8, 0x0800, true);
			cv.setUint16(10, 0, true);
			cv.setUint16(12, dosTime, true);
			cv.setUint16(14, dosDate, true);
			cv.setUint32(16, crc, true);
			cv.setUint32(20, data.length, true);
			cv.setUint32(24, data.length, true);
			cv.setUint16(28, nameBytes.length, true);
			cv.setUint16(30, 0, true);
			cv.setUint16(32, 0, true);
			cv.setUint16(34, 0, true);
			cv.setUint16(36, 0, true);
			cv.setUint32(38, 0, true);
			cv.setUint32(42, offset, true);
			central.set(nameBytes, 46);
			centrals.push(central);
			offset += local.length + data.length;
			if (offset > 0xFFFFFFFF) throw { code: "too_large", detail: "ZIP64 not supported" };
		}
		var centralSize = 0;
		for (var c = 0; c < centrals.length; c++) centralSize += centrals[c].length;
		if (offset + centralSize > 0xFFFFFFFF) throw { code: "too_large", detail: "ZIP64 not supported" };
		var eocd = new Uint8Array(22);
		var ev = new DataView(eocd.buffer);
		ev.setUint32(0, 0x06054b50, true);
		ev.setUint16(8, entries.length, true);
		ev.setUint16(10, entries.length, true);
		ev.setUint32(12, centralSize, true);
		ev.setUint32(16, offset, true);
		var out = new Uint8Array(offset + centralSize + 22);
		var pos = 0;
		for (var l = 0; l < locals.length; l++) { out.set(locals[l], pos); pos += locals[l].length; }
		for (var cc = 0; cc < centrals.length; cc++) { out.set(centrals[cc], pos); pos += centrals[cc].length; }
		out.set(eocd, pos);
		return out;
	}

	var backupExport = { active: false, entries: [], seen: new Map(), totalBytes: 0, lastResult: null };

	function backupExportBegin() {
		backupExport = { active: true, entries: [], seen: new Map(), totalBytes: 0, lastResult: backupExport.lastResult };
		return 1;
	}

	function backupExportAddB64(name, b64) {
		if (!backupExport.active) return 0;
		var entryName = String(name || "");
		if (!validBackupEntryName(entryName) || backupExport.seen.has(entryName)) return 0;
		var bytes;
		try { bytes = base64ToBytes(String(b64 || "")); } catch (err) { return 0; }
		if (bytes.length > MAX_BACKUP_FILE_BYTES) return 0;
		if (backupExport.totalBytes + bytes.length > MAX_BACKUP_UNCOMPRESSED_BYTES) return 0;
		backupExport.entries.push({ name: entryName, data: bytes });
		backupExport.seen.set(entryName, true);
		backupExport.totalBytes += bytes.length;
		return 1;
	}

	function triggerBackupDownload(blob, safeName) {
		var url = URL.createObjectURL(blob);
		var link = document.createElement("a");
		link.href = url;
		link.download = safeName;
		link.rel = "noopener";
		link.style.display = "none";
		document.body.appendChild(link);
		link.click();
		// Android Chrome can take several seconds to copy a blob download
		// into Downloads after the download bubble appears; revoking too
		// early cancels it mid-copy. Keep the URL alive for two minutes.
		setTimeout(function () {
			try { link.remove(); } catch (err) { /* ignore */ }
			try { URL.revokeObjectURL(url); } catch (err2) { /* ignore */ }
		}, 120000);
	}

	function backupExportFinish(filename) {
		if (!backupExport.active) return JSON.stringify({ ok: false, error: "not_active" });
		var safeName = String(filename || "MimiNano-Saves.zip").replace(/[\\/:*?"<>|]/g, "_");
		if (!/\.zip$/i.test(safeName)) safeName += ".zip";
		var entries = backupExport.entries;
		try {
			var zip = buildStoredZip(entries);
			var blob = new Blob([zip], { type: "application/zip" });
			backupExport.active = false;
			backupExport.entries = [];
			backupExport.seen = new Map();
			backupExport.totalBytes = 0;
			triggerBackupDownload(blob, safeName);
			var result = { ok: true, mode: "download", filename: safeName, bytes: zip.length, entries: entries.length };
			backupExport.lastResult = result;
			return JSON.stringify(result);
		} catch (err) {
			backupExport.active = false;
			backupExport.entries = [];
			backupExport.seen = new Map();
			backupExport.totalBytes = 0;
			var failure = { ok: false, error: (err && err.code) || "download_failed" };
			backupExport.lastResult = failure;
			return JSON.stringify(failure);
		}
	}

	function backupExportStatus() {
		var out = { active: !!backupExport.active, entries: backupExport.entries.length, bytes: backupExport.totalBytes };
		if (backupExport.lastResult) {
			for (var key in backupExport.lastResult) {
				if (Object.prototype.hasOwnProperty.call(backupExport.lastResult, key)) out[key] = backupExport.lastResult[key];
			}
		}
		return JSON.stringify(out);
	}

	function newBackupImport() {
		return { busy: false, ready: false, ok: false, error: "", archiveName: "", manifest: null, files: new Map(), token: 0 };
	}

	var backupImport = newBackupImport();
	var backupFileInput = null;

	function backupImportDiscard() {
		var token = backupImport.token + 1;
		backupImport = newBackupImport();
		backupImport.token = token;
		return JSON.stringify({ ok: true });
	}

	function backupImportFail(token, err) {
		if (backupImport.token !== token) return;
		var code = (err && err.code) || "read_failed";
		backupImport.busy = false;
		backupImport.ready = true;
		backupImport.ok = false;
		backupImport.error = String(code);
		backupImport.manifest = null;
		backupImport.files = new Map();
	}

	function ensureBackupFileInput() {
		if (backupFileInput) return backupFileInput;
		backupFileInput = document.createElement("input");
		backupFileInput.type = "file";
		backupFileInput.multiple = false;
		backupFileInput.accept = "*/*";
		backupFileInput.style.display = "none";
		backupFileInput.setAttribute("aria-hidden", "true");
		document.body.appendChild(backupFileInput);
		backupFileInput.addEventListener("cancel", function () {
			if (backupImport.busy && !backupImport.ready) backupImportFail(backupImport.token, { code: "cancelled" });
		});
		backupFileInput.addEventListener("change", function () {
			var file = backupFileInput.files && backupFileInput.files.length > 0 ? backupFileInput.files[0] : null;
			backupFileInput.value = "";
			if (!file) {
				backupImportFail(backupImport.token, { code: "cancelled" });
				return;
			}
			var token = backupImport.token;
			backupImport.busy = true;
			backupImport.ready = false;
			backupImport.ok = false;
			backupImport.error = "";
			backupImport.archiveName = String(file.name || "");
			backupImport.manifest = null;
			backupImport.files = new Map();
			file.arrayBuffer().then(function (buffer) {
				return parseBackupZip(buffer, String(file.name || ""));
			}).then(function (parsed) {
				if (backupImport.token !== token) return;
				backupImport.files = parsed.files;
				backupImport.manifest = parsed.manifest;
				backupImport.archiveName = parsed.archiveName || String(file.name || "");
				backupImport.busy = false;
				backupImport.ready = true;
				backupImport.ok = true;
				backupImport.error = "";
			}).catch(function (err) {
				backupImportFail(token, err);
			});
		});
		return backupFileInput;
	}

	function pickBackupFile() {
		try {
			var oldToken = backupImport.token;
			backupImport = newBackupImport();
			backupImport.token = oldToken + 1;
			backupImport.busy = true;
			var input = ensureBackupFileInput();
			input.click();
			return JSON.stringify({ ok: true });
		} catch (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		}
	}

	function backupImportStatus() {
		var out = {
			busy: !!backupImport.busy,
			ready: !!backupImport.ready,
			ok: !!backupImport.ok,
			error: String(backupImport.error || ""),
			archiveName: String(backupImport.archiveName || ""),
			manifest: backupImport.ok ? backupImport.manifest : null
		};
		return JSON.stringify(out);
	}

	function backupImportTakeFile(path) {
		var key = String(path || "");
		if (!backupImport.files.has(key)) return null;
		var bytes = backupImport.files.get(key);
		backupImport.files.delete(key);
		return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
	}

	// ---- cheat file picker (.cht) ------------------------------------------
	// Picks one RetroArch .cht text file (plain UTF-8) and holds its text until
	// GDScript takes it; parsing/validation lives in CheatModel.parse_cht.
	// accept="*/*" because Android DocumentsUI hides unknown extensions when
	// a MIME accept list is present (same reason as the ROM picker).
	var MAX_CHEAT_FILE_BYTES = 256 * 1024;
	var cheatFileInput = null;
	var cheatImport = { token: 0, busy: false, ready: true, ok: false, error: "", name: "", text: "" };

	function cheatImportFail(token, code) {
		if (cheatImport.token !== token) return;
		cheatImport.busy = false;
		cheatImport.ready = true;
		cheatImport.ok = false;
		cheatImport.error = String(code || "read_failed");
		cheatImport.text = "";
	}

	function ensureCheatFileInput() {
		if (cheatFileInput) return cheatFileInput;
		cheatFileInput = document.createElement("input");
		cheatFileInput.type = "file";
		cheatFileInput.multiple = false;
		cheatFileInput.accept = "*/*";
		cheatFileInput.setAttribute("data-mimi-cheat-input", "1");
		cheatFileInput.style.display = "none";
		cheatFileInput.setAttribute("aria-hidden", "true");
		document.body.appendChild(cheatFileInput);
		cheatFileInput.addEventListener("cancel", function () {
			if (cheatImport.busy && !cheatImport.ready) cheatImportFail(cheatImport.token, "cancelled");
		});
		cheatFileInput.addEventListener("change", function () {
			var file = cheatFileInput.files && cheatFileInput.files.length > 0 ? cheatFileInput.files[0] : null;
			cheatFileInput.value = "";
			if (!file) {
				cheatImportFail(cheatImport.token, "cancelled");
				return;
			}
			var token = cheatImport.token;
			if (Number(file.size) > MAX_CHEAT_FILE_BYTES) {
				cheatImportFail(token, "too_large");
				return;
			}
			cheatImport.name = String(file.name || "");
			file.arrayBuffer().then(function (buffer) {
				if (cheatImport.token !== token) return;
				var bytes = new Uint8Array(buffer);
				if (bytes.length > MAX_CHEAT_FILE_BYTES) {
					cheatImportFail(token, "too_large");
					return;
				}
				var text = "";
				try {
					text = new TextDecoder("utf-8", { fatal: false }).decode(bytes);
				} catch (err) {
					cheatImportFail(token, "read_failed");
					return;
				}
				if (!text || !text.trim()) {
					cheatImportFail(token, "empty");
					return;
				}
				cheatImport.text = text;
				cheatImport.busy = false;
				cheatImport.ready = true;
				cheatImport.ok = true;
				cheatImport.error = "";
			}).catch(function () {
				cheatImportFail(token, "read_failed");
			});
		});
		return cheatFileInput;
	}

	function pickCheatFile() {
		try {
			var oldToken = cheatImport.token;
			cheatImport = { token: oldToken + 1, busy: true, ready: false, ok: false, error: "", name: "", text: "" };
			var input = ensureCheatFileInput();
			input.click();
			return JSON.stringify({ ok: true });
		} catch (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		}
	}

	function cheatImportStatus() {
		return JSON.stringify({
			busy: !!cheatImport.busy,
			ready: !!cheatImport.ready,
			ok: !!cheatImport.ok,
			error: String(cheatImport.error || ""),
			name: String(cheatImport.name || "")
		});
	}

	function takeCheatText() {
		return String(cheatImport.text || "");
	}

	function cheatImportDiscard() {
		var token = cheatImport.token + 1;
		cheatImport = { token: token, busy: false, ready: true, ok: false, error: "", name: "", text: "" };
		return 1;
	}

	// ---- library export / import (ROMs + manifest as a ZIP) ----------------
	// ROM bytes never cross into GDScript: the bridge reads IndexedDB, builds
	// the ZIP and downloads it; import parses and SHA-256-verifies every ROM
	// in JS, then commits verified records straight back into IndexedDB.

	var LIBRARY_FORMAT = "mimi-nano-library";
	var LIBRARY_VERSION = 1;
	var LIBRARY_MANIFEST_NAME = "mimi-library.json";
	var MAX_LIBRARY_GAMES = 1024;
	var MAX_LIBRARY_ROM_BYTES = 64 * 1024 * 1024;
	var MAX_LIBRARY_TOTAL_BYTES = 512 * 1024 * 1024;
	var MAX_LIBRARY_ARCHIVE_BYTES = 520 * 1024 * 1024;
	var HEX64_RE = /^[0-9a-f]{64}$/;

	var libraryExportLast = { ready: true, ok: false, error: "not_exported" };

	function libraryExportStatus() {
		return JSON.stringify(libraryExportLast);
	}

	function readAllRomRecords() {
		return openDb().then(function (db) {
			return new Promise(function (resolve, reject) {
				var out = [];
				var tx = db.transaction("roms", "readonly");
				var req = tx.objectStore("roms").openCursor();
				req.onsuccess = function () {
					var cursor = req.result;
					if (!cursor) { resolve(out); return; }
					out.push(cursor.value);
					cursor.continue();
				};
				req.onerror = function () { reject(req.error || new Error("idb_cursor_failed")); };
			});
		});
	}

	function libraryExportFinish(filename) {
		var safeName = String(filename || "MimiNano-Library.zip").replace(/[\\/:*?"<>|]/g, "_");
		if (!/\.zip$/i.test(safeName)) safeName += ".zip";
		libraryExportLast = { ready: false, ok: false, error: "" };
		readAllRomRecords().then(function (records) {
			var valid = [];
			var total = 0;
			for (var i = 0; i < records.length; i++) {
				var rec = records[i];
				if (!rec || !rec.data || !SYSTEM_TABLE[rec.ext]) continue;
				if (!HEX64_RE.test(String(rec.id || ""))) continue;
				var buf = rec.data instanceof ArrayBuffer
					? rec.data
					: rec.data.buffer.slice(rec.data.byteOffset, rec.data.byteOffset + rec.data.byteLength);
				if (buf.byteLength <= 0 || buf.byteLength > MAX_LIBRARY_ROM_BYTES) throw { code: "too_large" };
				total += buf.byteLength;
				if (total > MAX_LIBRARY_TOTAL_BYTES) throw { code: "too_large" };
				if (valid.length + 1 > MAX_LIBRARY_GAMES) throw { code: "too_large" };
				valid.push({ rec: rec, data: new Uint8Array(buf) });
			}
			if (!valid.length) throw { code: "empty_library" };
			var created = nowSeconds();
			var games = [];
			var entries = [];
			for (var j = 0; j < valid.length; j++) {
				var r = valid[j].rec;
				var info = SYSTEM_TABLE[r.ext];
				var meta = {
					id: r.id,
					name: String(r.name || (r.title ? r.title + "." + r.ext : "game." + r.ext)),
					title: String(r.title || cleanTitle(r.name || "Game")),
					ext: r.ext,
					system: info.system,
					size: valid[j].data.length,
					addedAt: Number(r.addedAt) || created
				};
				games.push(meta);
				entries.push({ name: "roms/" + meta.id + "." + meta.ext, data: valid[j].data });
			}
			var manifest = {
				format: LIBRARY_FORMAT,
				version: LIBRARY_VERSION,
				app: "Mimi Nano",
				created: created,
				games: games
			};
			var manifestBytes = new TextEncoder().encode(JSON.stringify(manifest));
			var zip = buildStoredZip([{ name: LIBRARY_MANIFEST_NAME, data: manifestBytes }].concat(entries));
			var blob = new Blob([zip], { type: "application/zip" });
			triggerBackupDownload(blob, safeName);
			libraryExportLast = {
				ready: true, ok: true, mode: "download", filename: safeName,
				games: games.length, romBytes: total, bytes: zip.length
			};
		}).catch(function (err) {
			libraryExportLast = { ready: true, ok: false, error: String((err && err.code) || "export_failed") };
		});
		return JSON.stringify({ ok: true });
	}

	function validateLibraryManifest(raw) {
		if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw { code: "invalid_manifest", detail: "not an object" };
		if (raw.format !== LIBRARY_FORMAT || backupNumber(raw.version, -1) !== LIBRARY_VERSION) {
			throw { code: "invalid_manifest", detail: "format/version" };
		}
		if (!Array.isArray(raw.games) || raw.games.length === 0 || raw.games.length > MAX_LIBRARY_GAMES) {
			throw { code: "invalid_manifest", detail: "games" };
		}
		var seen = {};
		var games = [];
		var total = 0;
		for (var i = 0; i < raw.games.length; i++) {
			var g = raw.games[i];
			if (!g || typeof g !== "object" || Array.isArray(g)) throw { code: "invalid_manifest", detail: "game" };
			var id = typeof g.id === "string" ? g.id.toLowerCase() : "";
			if (!HEX64_RE.test(id) || seen[id]) throw { code: "invalid_manifest", detail: "id" };
			seen[id] = true;
			var ext = typeof g.ext === "string" ? g.ext.toLowerCase() : "";
			var info = SYSTEM_TABLE[ext];
			if (!info) throw { code: "unsupported_format", detail: "ext" };
			var size = backupNumber(g.size, -1);
			if (size <= 0 || size > MAX_LIBRARY_ROM_BYTES) throw { code: "invalid_manifest", detail: "size" };
			total += size;
			if (total > MAX_LIBRARY_TOTAL_BYTES) throw { code: "too_large", detail: "total" };
			var name = backupText(g.name, 255, "");
			if (!name) throw { code: "invalid_manifest", detail: "name" };
			games.push({
				id: id,
				name: name,
				title: backupText(g.title, 200, cleanTitle(name)),
				ext: ext,
				system: info.system,
				size: size,
				addedAt: Math.max(0, backupNumber(g.addedAt, 0))
			});
		}
		return {
			format: LIBRARY_FORMAT,
			version: LIBRARY_VERSION,
			app: backupText(raw.app, 64, "Mimi Nano"),
			created: Math.max(0, backupNumber(raw.created, 0)),
			games: games,
			totalBytes: total
		};
	}

	function parseLibraryZip(buffer, archiveName) {
		return Promise.resolve().then(function () {
			if (buffer.byteLength > MAX_LIBRARY_ARCHIVE_BYTES) throw { code: "too_large", detail: "archive too large" };
			var entries;
			try {
				entries = readZipEntries(buffer);
			} catch (err) {
				throw { code: (err && err.code) || "corrupt_zip", detail: (err && err.detail) || String(err) };
			}
			if (!entries.length || entries.length > MAX_LIBRARY_GAMES + 1) throw { code: "invalid_backup", detail: "entry count" };
			var byName = new Map();
			for (var i = 0; i < entries.length; i++) {
				var entry = entries[i];
				if (entry.name.endsWith("/")) continue;
				if (!validBackupEntryName(entry.name)) throw { code: "invalid_backup", detail: "unsafe path" };
				if ((entry.flags & 1) !== 0) throw { code: "encrypted_zip", detail: entry.name };
				if (entry.method !== 0 && entry.method !== 8) throw { code: "unsupported_zip_method", detail: "method " + entry.method };
				if (entry.uncompSize > MAX_LIBRARY_ROM_BYTES && entry.name !== LIBRARY_MANIFEST_NAME) throw { code: "too_large", detail: entry.name };
				if (byName.has(entry.name)) throw { code: "invalid_backup", detail: "duplicate entry" };
				byName.set(entry.name, entry);
			}
			var manifestEntry = byName.get(LIBRARY_MANIFEST_NAME);
			if (!manifestEntry) throw { code: "missing_manifest" };
			if (byName.size !== 1 && manifestEntry.uncompSize > MAX_BACKUP_MANIFEST_BYTES) throw { code: "invalid_manifest", detail: "too large" };
			return extractBackupEntry(buffer, manifestEntry, MAX_BACKUP_MANIFEST_BYTES).then(function (manifestBytes) {
				var raw;
				try {
					raw = JSON.parse(new TextDecoder("utf-8").decode(manifestBytes));
				} catch (err) {
					throw { code: "invalid_manifest", detail: "json" };
				}
				var manifest = validateLibraryManifest(raw);
				if (byName.size !== manifest.games.length + 1) throw { code: "invalid_backup", detail: "entry count mismatch" };
				var records = [];
				var chain = Promise.resolve();
				manifest.games.forEach(function (game) {
					chain = chain.then(function () {
						var path = "roms/" + game.id + "." + game.ext;
						var en = byName.get(path);
						if (!en) throw { code: "missing_file", detail: path };
						if (en.uncompSize !== game.size) throw { code: "invalid_backup", detail: "size mismatch " + path };
						return extractBackupEntry(buffer, en, game.size).then(function (bytes) {
							return crypto.subtle.digest("SHA-256", bytes).then(function (digestBuf) {
								var actual = hexOf(digestBuf);
								if (actual !== game.id) throw { code: "hash_mismatch", detail: path };
								records.push({ meta: game, data: bytes });
							});
						});
					});
				});
				return chain.then(function () {
					return {
						manifest: { format: LIBRARY_FORMAT, version: LIBRARY_VERSION, app: manifest.app, created: manifest.created, games: manifest.games },
						totalBytes: manifest.totalBytes,
						records: records,
						archiveName: archiveName || ""
					};
				});
			});
		});
	}

	function newLibraryImport() {
		return {
			token: 0, busy: false, ready: false, ok: false, error: "", archiveName: "",
			manifest: null, records: null, committing: false, commitDone: false,
			commitOk: false, commitError: "", added: 0, skippedDuplicates: 0
		};
	}

	var libraryImport = newLibraryImport();
	var libraryFileInput = null;

	function libraryImportDiscard() {
		var token = libraryImport.token + 1;
		libraryImport = newLibraryImport();
		libraryImport.token = token;
		return JSON.stringify({ ok: true });
	}

	function libraryImportFail(token, err) {
		if (libraryImport.token !== token) return;
		libraryImport.busy = false;
		libraryImport.ready = true;
		libraryImport.ok = false;
		libraryImport.error = String((err && err.code) || (err && err.message) || "read_failed");
		libraryImport.manifest = null;
		libraryImport.records = null;
	}

	function ensureLibraryFileInput() {
		if (libraryFileInput) return libraryFileInput;
		libraryFileInput = document.createElement("input");
		libraryFileInput.type = "file";
		libraryFileInput.multiple = false;
		libraryFileInput.accept = "*/*";
		libraryFileInput.style.display = "none";
		libraryFileInput.setAttribute("aria-hidden", "true");
		document.body.appendChild(libraryFileInput);
		libraryFileInput.addEventListener("cancel", function () {
			if (libraryImport.busy && !libraryImport.ready) libraryImportFail(libraryImport.token, { code: "cancelled" });
		});
		libraryFileInput.addEventListener("change", function () {
			var file = libraryFileInput.files && libraryFileInput.files.length > 0 ? libraryFileInput.files[0] : null;
			libraryFileInput.value = "";
			if (!file) {
				libraryImportFail(libraryImport.token, { code: "cancelled" });
				return;
			}
			var token = libraryImport.token;
			libraryImport.busy = true;
			libraryImport.ready = false;
			libraryImport.ok = false;
			libraryImport.error = "";
			libraryImport.archiveName = String(file.name || "");
			libraryImport.manifest = null;
			libraryImport.records = null;
			file.arrayBuffer().then(function (buffer) {
				return parseLibraryZip(buffer, String(file.name || ""));
			}).then(function (parsed) {
				if (libraryImport.token !== token) return;
				libraryImport.records = parsed.records;
				libraryImport.manifest = parsed.manifest;
				libraryImport.archiveName = parsed.archiveName || String(file.name || "");
				libraryImport.busy = false;
				libraryImport.ready = true;
				libraryImport.ok = true;
				libraryImport.error = "";
			}).catch(function (err) {
				libraryImportFail(token, err);
			});
		});
		return libraryFileInput;
	}

	function pickLibraryFile() {
		try {
			var oldToken = libraryImport.token;
			libraryImport = newLibraryImport();
			libraryImport.token = oldToken + 1;
			libraryImport.busy = true;
			var input = ensureLibraryFileInput();
			input.click();
			return JSON.stringify({ ok: true });
		} catch (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		}
	}

	function libraryImportStatus() {
		return JSON.stringify({
			busy: !!libraryImport.busy,
			ready: !!libraryImport.ready,
			ok: !!libraryImport.ok,
			error: String(libraryImport.error || ""),
			archiveName: String(libraryImport.archiveName || ""),
			manifest: libraryImport.ok ? libraryImport.manifest : null,
			commit: {
				started: !!libraryImport.committing,
				done: !!libraryImport.commitDone,
				ok: !!libraryImport.commitOk,
				error: String(libraryImport.commitError || ""),
				added: Number(libraryImport.added) || 0,
				skippedDuplicates: Number(libraryImport.skippedDuplicates) || 0
			}
		});
	}

	function libraryImportCommit() {
		if (!libraryImport.ready || !libraryImport.ok || !libraryImport.records || libraryImport.committing) {
			return JSON.stringify({ ok: false, error: "not_ready" });
		}
		var token = libraryImport.token;
		libraryImport.committing = true;
		libraryImport.commitDone = false;
		libraryImport.commitOk = false;
		libraryImport.commitError = "";
		var records = libraryImport.records;
		var added = 0;
		var duplicates = 0;
		var chain = Promise.resolve();
		records.forEach(function (rec) {
			chain = chain.then(function () {
				return idbGet("roms", rec.meta.id).then(function (existing) {
					if (existing) { duplicates += 1; return; }
					var meta = rec.meta;
					var info = SYSTEM_TABLE[meta.ext];
					if (!info) throw { code: "unsupported_format" };
					var bytes = rec.data;
					var buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
					var record = {
						id: meta.id,
						name: meta.name,
						title: meta.title || cleanTitle(meta.name),
						ext: meta.ext,
						system: info.system,
						size: buffer.byteLength,
						addedAt: meta.addedAt || nowSeconds(),
						data: buffer
					};
					return idbPut("roms", record).then(function () { added += 1; });
				});
			});
		});
		chain.then(function () {
			if (navigator.storage && navigator.storage.persist) {
				try { navigator.storage.persist().catch(function () {}); } catch (err) { /* ignore */ }
			}
			return refreshRomsCache();
		}).then(function () {
			if (libraryImport.token !== token) return;
			libraryImport.added = added;
			libraryImport.skippedDuplicates = duplicates;
			libraryImport.records = null;
			libraryImport.commitDone = true;
			libraryImport.commitOk = true;
		}).catch(function (err) {
			if (libraryImport.token !== token) return;
			libraryImport.added = added;
			libraryImport.skippedDuplicates = duplicates;
			libraryImport.commitDone = true;
			libraryImport.commitOk = false;
			libraryImport.commitError = String((err && err.code) || "write_failed");
		});
		return JSON.stringify({ ok: true, started: true });
	}

	// ---- IndexedDB probe (Phase 1) ----------------------------------------

	var probeResult = null;

	function putProbe(value) {
		return idbPut("meta", { key: "__probe__", value: String(value) }).then(function () {
			return JSON.stringify({ ok: true });
		}).catch(function (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		});
	}

	function getProbe() {
		// Starts async read; result available through takeProbe().
		idbGet("meta", "__probe__").then(function (rec) {
			probeResult = rec ? String(rec.value) : null;
		}).catch(function (err) {
			probeResult = "ERR:" + String(err);
		});
		return JSON.stringify({ started: true });
	}

	function takeProbe() {
		var out = JSON.stringify({ value: probeResult });
		return out;
	}

	// ---- debug + test hooks -----------------------------------------------

	var debugState = {};
	var jsErrorLog = [];

	window.addEventListener("error", function (ev) {
		jsErrorLog.push(String(ev.message || ev.error || "error"));
		if (jsErrorLog.length > 20) jsErrorLog.shift();
	});

	function setDebugState(json) {
		try {
			var parsed = typeof json === "string" ? JSON.parse(json) : json;
			if (parsed && typeof parsed === "object") debugState = parsed;
		} catch (err) { /* ignore */ }
	}

	function getDebugState() {
		return JSON.stringify(debugState);
	}

	function getJsMetrics() {
		var mq = function (q) {
			try { return window.matchMedia(q).matches; } catch (err) { return false; }
		};
		var vv = window.visualViewport;
		return JSON.stringify({
			href: String(window.location.href),
			hidden: !!document.hidden,
			visibility: document.visibilityState || "visible",
			dpr: window.devicePixelRatio || 1,
			viewport: [window.innerWidth || 0, window.innerHeight || 0],
			visualViewport: vv ? [Math.round(vv.width), Math.round(vv.height)] : [window.innerWidth || 0, window.innerHeight || 0],
			screen_size: [window.screen ? window.screen.width : 0, window.screen ? window.screen.height : 0],
			orientation: (window.innerHeight > window.innerWidth) ? "portrait" : "landscape",
			standalone: mq("(display-mode: standalone)") || mq("(display-mode: fullscreen)") ||
				mq("(display-mode: minimal-ui)") || window.navigator.standalone === true,
			online: navigator.onLine !== false,
			jsErrors: jsErrorLog,
			safeArea: safeAreaCache
		});
	}

	// ---- browser services -------------------------------------------------

	var visibilitySeq = 0;
	document.addEventListener("visibilitychange", function () {
		visibilitySeq += 1;
		if (document.hidden) {
			releaseWakeLock();
			autoPauseHiddenSession();
		} else if (wakeLockWanted) {
			requestWakeLock();
		}
	});

	var wakeLockWanted = false;
	var wakeLockSentinel = null;

	function requestWakeLock() {
		if (!navigator.wakeLock || !navigator.wakeLock.request) return;
		if (wakeLockSentinel) return;
		try {
			navigator.wakeLock.request("screen").then(function (sentinel) {
				wakeLockSentinel = sentinel;
				if (sentinel && sentinel.addEventListener) {
					sentinel.addEventListener("release", function () {
						if (wakeLockSentinel === sentinel) wakeLockSentinel = null;
					});
				}
				if (!wakeLockWanted) releaseWakeLock();
			}).catch(function () {});
		} catch (err) { /* ignore */ }
	}

	function releaseWakeLock() {
		if (wakeLockSentinel) {
			var s = wakeLockSentinel;
			wakeLockSentinel = null;
			try { s.release().catch(function () {}); } catch (err) { /* ignore */ }
		}
	}

	function setWakeLock(on) {
		wakeLockWanted = !!on;
		if (wakeLockWanted && !document.hidden) {
			requestWakeLock();
		} else if (!wakeLockWanted) {
			releaseWakeLock();
		}
		return true;
	}

	// Back guard: a history sentinel so Android back gestures close overlays
	// or pause a game before leaving the app.
	var backGuard = false;
	var backToken = 1;
	var backRequested = false;
	var sentinelActive = false;
	// Disabling the guard steps back over our sentinel entry with history.back().
	// That is deferred one tick so a guard re-enabled in the same frame (e.g.
	// closing the Home action sheet launches the game immediately) simply keeps
	// the sentinel instead of racing a pending back traversal with pushState.
	// The popstate produced by our own step-back is counted and ignored.
	var pendingSilentBacks = 0;
	var silentBackTimer = null;
	var silentBackArmed = false;
	var silentBackResetTimer = null;

	function cancelSilentBack() {
		if (silentBackTimer !== null) {
			clearTimeout(silentBackTimer);
			silentBackTimer = null;
		}
		silentBackArmed = false;
	}

	window.addEventListener("popstate", function () {
		if (pendingSilentBacks > 0) {
			pendingSilentBacks -= 1;
			return;
		}
		if (!backGuard) {
			// A sentinel was consumed while the guard was off; do not step back again.
			sentinelActive = false;
			cancelSilentBack();
			return;
		}
		backRequested = true;
		// Re-push a sentinel so the next back is also caught.
		try {
			history.pushState({ mimiGuard: ++backToken }, "");
			sentinelActive = true;
		} catch (err) { /* ignore */ }
	});

	function setBackGuard(on) {
		on = !!on;
		if (on === backGuard) return true;
		if (on) {
			backGuard = true;
			backRequested = false;
			if (silentBackArmed) {
				// Guard re-armed before the deferred step-back ran: keep the
				// sentinel entry that is still on top of the history stack.
				cancelSilentBack();
				sentinelActive = true;
			}
			if (!sentinelActive) {
				try {
					history.pushState({ mimiGuard: ++backToken }, "");
					sentinelActive = true;
				} catch (err) { /* ignore */ }
			}
		} else {
			backGuard = false;
			backRequested = false;
			if (sentinelActive) {
				sentinelActive = false;
				cancelSilentBack();
				silentBackArmed = true;
				silentBackTimer = setTimeout(function () {
					silentBackTimer = null;
					if (!silentBackArmed) return;
					silentBackArmed = false;
					if (backGuard) {
						sentinelActive = true;
						return;
					}
					pendingSilentBacks += 1;
					try {
						history.back();
					} catch (err) {
						pendingSilentBacks = Math.max(0, pendingSilentBacks - 1);
					}
					if (silentBackResetTimer !== null) clearTimeout(silentBackResetTimer);
					silentBackResetTimer = setTimeout(function () {
						silentBackResetTimer = null;
						if (!backGuard) pendingSilentBacks = 0;
					}, 600);
				}, 30);
			}
		}
		return true;
	}

	function takeBackRequest() {
		var out = backRequested ? 1 : 0;
		backRequested = false;
		return out;
	}

	function vibrate(ms) {
		if (!navigator.vibrate) return 0;
		try {
			return navigator.vibrate(Number(ms) || 0) ? 1 : 0;
		} catch (err) {
			return 0;
		}
	}

	var safeAreaCache = { left: 0, top: 0, right: 0, bottom: 0 };

	function probeSafeArea() {
		var el = document.getElementById("mimi-safe-area-probe");
		if (!el && document.body) {
			el = document.createElement("div");
			el.id = "mimi-safe-area-probe";
			el.style.cssText = "position:fixed;top:0;left:0;width:0;height:0;visibility:hidden;pointer-events:none;" +
				"padding-left:env(safe-area-inset-left,0px);padding-right:env(safe-area-inset-right,0px);" +
				"padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px);";
			document.body.appendChild(el);
		}
		if (el) {
			var cs = window.getComputedStyle(el);
			safeAreaCache = {
				left: parseFloat(cs.paddingLeft) || 0,
				top: parseFloat(cs.paddingTop) || 0,
				right: parseFloat(cs.paddingRight) || 0,
				bottom: parseFloat(cs.paddingBottom) || 0
			};
		}
		return safeAreaCache;
	}

	function getSafeArea() {
		probeSafeArea();
		return JSON.stringify(safeAreaCache);
	}

	// ---- install prompt / standalone --------------------------------------

	var deferredInstallPrompt = null;
	var installedFlag = false;

	window.addEventListener("beforeinstallprompt", function (ev) {
		ev.preventDefault();
		deferredInstallPrompt = ev;
	});

	window.addEventListener("appinstalled", function () {
		installedFlag = true;
		deferredInstallPrompt = null;
	});

	function canInstall() {
		return deferredInstallPrompt ? 1 : 0;
	}

	function promptInstall() {
		if (!deferredInstallPrompt) return JSON.stringify({ ok: false });
		var prompt = deferredInstallPrompt;
		deferredInstallPrompt = null;
		try {
			prompt.prompt();
			return JSON.stringify({ ok: true });
		} catch (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		}
	}

	function isStandalone() {
		try {
			return (window.matchMedia("(display-mode: standalone)").matches ||
				window.matchMedia("(display-mode: fullscreen)").matches ||
				window.matchMedia("(display-mode: minimal-ui)").matches ||
				window.navigator.standalone === true) ? 1 : 0;
		} catch (err) {
			return 0;
		}
	}

	function wasInstalled() {
		return installedFlag ? 1 : 0;
	}

	// ---- audio unlock -----------------------------------------------------

	var audioUnlockCallbacks = [];
	var audioUnlocked = false;

	function notifyAudioUnlock() {
		if (audioUnlocked) return;
		audioUnlocked = true;
		if (audioOut.ctx && audioOut.ctx.state === "suspended") {
			try {
				var pr = audioOut.ctx.resume();
				if (pr && typeof pr.catch === "function") pr.catch(function () {});
			} catch (err) { /* ignore */ }
		}
		for (var i = 0; i < audioUnlockCallbacks.length; i++) {
			try { audioUnlockCallbacks[i](); } catch (err) { /* ignore */ }
		}
	}

	function armAudioUnlock() {
		var events = ["pointerdown", "touchend", "mousedown", "keydown"];
		events.forEach(function (name) {
			window.addEventListener(name, notifyAudioUnlock, { capture: true, passive: true });
		});
	}

	function isAudioUnlocked() {
		return audioUnlocked ? 1 : 0;
	}

	// ---- direct Web Audio output --------------------------------------------
	// Godot's non-threaded web audio bridge only keeps about one 128-frame
	// worklet chunk in flight via postMessage; a ~17 ms main-thread frame
	// starves the worklet on phones and ~45% of chunks are skipped. Instead
	// the bridge converts the worker's Int16 stereo chunks into AudioBuffers
	// and schedules them just ahead of AudioContext.currentTime. The browser
	// mixes them on its audio thread, absorbing main-thread jank. GDScript
	// falls back to its AudioStreamGenerator when Web Audio is missing, and
	// reads consumed frame counts from audioPlayedFrames.
	//
	// Latency model: a scheduled buffer becomes audible at
	// nextTime + outputLatency, while the matching video frame is presented
	// on the next animation frame. The old code kept a fixed 140 ms lookahead
	// and ignored outputLatency, which made audio trail the picture by
	// 150-250 ms on Android. We now target a total audio pipeline delay
	// (scheduled lead + device output latency) close to one display frame,
	// adaptively raising the lead when a real underrun is observed.

	var AUDIO_TARGET_TOTAL_SEC = 0.036; // scheduled lead + device output latency
	var AUDIO_MIN_LEAD_SEC = 0.012;
	var AUDIO_MAX_LEAD_SEC = 0.080;
	var AUDIO_MAX_AHEAD_SEC = 0.14;
	var AUDIO_UNDERRUN_BOOST_SEC = 0.015;
	var AUDIO_MAX_BOOST_SEC = 0.095;
	var AUDIO_BOOST_DECAY_SEC = 0; // keep learned cushion for the session

	var audioOut = {
		ctx: null,
		available: false,
		checked: false,
		paused: false,
		nextTime: 0,
		scheduledNodes: [],
		boostSec: 0,
		outputLatencySec: 0,
		underruns: 0,
		chunks: 0,
		trimmedFrames: 0
	};

	// The phone's Web Audio output path can be ~190 ms deep (Android Chrome
	// reports it via AudioContext.outputLatency). No JS scheduling can make
	// sound leave the speaker sooner, so to keep picture and sound together
	// the matching game frames are held for (pipeline - display allowance)
	// before they are handed to Godot. On desktops with low output latency the
	// same formula delays video by only a few milliseconds.
	//
	// audioLatencyMode (Config.audio_latency_mode / Settings "Audio latency"):
	//   "sync"        - full video delay, sound and picture stay aligned.
	//   "balanced"    - half the video delay: some A/V offset, snappier input.
	//   "low_latency" - no video delay and minimum scheduling lead: input feels
	//                   immediate, audio may trail the picture by the device's
	//                   unavoidable output latency.
	var VIDEO_DISPLAY_ALLOWANCE_MS = 20;
	var VIDEO_MAX_SYNC_DELAY_MS = 320;
	var AUDIO_LATENCY_MODES = { sync: 1, balanced: 0.5, low_latency: 0 };
	var audioLatencyMode = "sync";

	function setAudioLatencyMode(mode) {
		var next = String(mode || "sync");
		if (!Object.prototype.hasOwnProperty.call(AUDIO_LATENCY_MODES, next)) next = "sync";
		var changed = next !== audioLatencyMode;
		audioLatencyMode = next;
		if (changed && session) {
			session.audioSyncDelayMs = 0;
			flushFrameQueue(session);
		}
		return audioLatencyMode;
	}

	function latencyDelayFactor() {
		var factor = AUDIO_LATENCY_MODES[audioLatencyMode];
		return typeof factor === "number" ? factor : 1;
	}

	function framesDueForSync(s) {
		if (!s || s.fastForward || s.rewindHeld || s.paused) return 0;
		if (audioLatencyMode === "low_latency") return 0;
		return Math.max(0, Math.min(VIDEO_MAX_SYNC_DELAY_MS, s.audioSyncDelayMs || 0));
	}

	function flushFrameQueue(s) {
		if (!s) return;
		for (var i = 0; i < s.frameQueue.length; i++) s.frameQueue[i].dueAt = 0;
		s.nextFrameDueAt = 0;
		promotePendingFrame(s, performance.now());
	}

	function promotePendingFrame(s, now) {
		if (!s || !s.frameQueue) return;
		var promoted = false;
		while (s.frameQueue.length > 0 && now >= s.frameQueue[0].dueAt) {
			s.frameSlot = s.frameQueue.shift();
			s.frameSlot.dueAt = 0;
			promoted = true;
		}
		if (promoted) {
			// Only the newest due frame matters; drop any older unconsumed one.
			while (s.frameQueue.length > 0 && s.frameQueue[0].dueAt <= 0) s.frameQueue.shift();
		}
	}

	function audioContextCtor() {
		return window.AudioContext || window.webkitAudioContext || null;
	}

	function audioOutputSupported() {
		if (!audioOut.checked) {
			audioOut.checked = true;
			audioOut.available = !!audioContextCtor();
		}
		return audioOut.available;
	}

	function ensureAudioOutput() {
		if (audioOut.ctx) return audioOut.ctx;
		var Ctor = audioContextCtor();
		if (!Ctor) return null;
		try {
			audioOut.ctx = new Ctor({ latencyHint: "interactive" });
		} catch (err) {
			try { audioOut.ctx = new Ctor(); } catch (err2) { audioOut.ctx = null; }
		}
		return audioOut.ctx;
	}

	function initialAudioBoost() {
		try {
			// Phones need a little extra scheduling headroom because their main
			// thread can stall for a full frame or more; desktops start at zero
			// and only grow if an underrun is actually observed.
			if (window.matchMedia && window.matchMedia("(pointer: coarse)").matches) return 0.015;
		} catch (err) { /* ignore */ }
		return 0;
	}

	function resetAudioCushion() {
		audioOut.boostSec = initialAudioBoost();
		audioOut.outputLatencySec = 0;
		audioOut.underruns = 0;
		audioOut.chunks = 0;
		audioOut.trimmedFrames = 0;
	}

	// Device output latency (seconds): time from AudioContext.currentTime to
	// the sample leaving the speaker. Prefer outputLatency; fall back to
	// baseLatency (processing only) on browsers without outputLatency.
	function readOutputLatency(ctx) {
		var out = 0;
		try {
			if (typeof ctx.outputLatency === "number" && isFinite(ctx.outputLatency) && ctx.outputLatency > 0) {
				out = ctx.outputLatency;
			} else if (typeof ctx.baseLatency === "number" && isFinite(ctx.baseLatency) && ctx.baseLatency > 0) {
				out = ctx.baseLatency;
			}
		} catch (err) { out = 0; }
		if (!(out > 0)) out = 0;
		if (out > 0.25) out = 0.25;
		return out;
	}

	// How far ahead of currentTime to schedule the next buffer so that
	// (scheduled lead + output latency) lands near the target. The base lead is
	// recomputed every chunk from the device's reported output latency; an
	// adaptive boost is only added after a real underrun and slowly decays, so
	// latency never stays stuck high after a slow first reading.
	function chooseAudioLead(ctx) {
		var outLat = readOutputLatency(ctx);
		audioOut.outputLatencySec = outLat;
		var baseLead = Math.max(AUDIO_MIN_LEAD_SEC, Math.min(AUDIO_MAX_LEAD_SEC, AUDIO_TARGET_TOTAL_SEC - outLat));
		if (!(audioOut.boostSec > 0)) audioOut.boostSec = 0;
		if (audioOut.boostSec > 0) {
			audioOut.boostSec = Math.max(0, audioOut.boostSec - AUDIO_BOOST_DECAY_SEC);
		}
		// In low_latency mode keep only the minimum lead (plus the learned
		// underrun cushion) so sound is scheduled as early as possible.
		if (audioLatencyMode === "low_latency") baseLead = AUDIO_MIN_LEAD_SEC;
		audioOut.leadSec = Math.min(AUDIO_MAX_LEAD_SEC, baseLead + audioOut.boostSec);
		return audioOut.leadSec;
	}

	function stopScheduledAudio() {
		var list = audioOut.scheduledNodes;
		audioOut.scheduledNodes = [];
		for (var i = 0; i < list.length; i++) {
			try { list[i].onended = null; } catch (e0) { /* ignore */ }
			try { list[i].stop(); } catch (e1) { /* ignore */ }
			try { list[i].disconnect(); } catch (e2) { /* ignore */ }
		}
		audioOut.nextTime = 0;
	}

	function setWebAudioPaused(paused) {
		audioOut.paused = !!paused;
		stopScheduledAudio();
		// Keep the learned cushion across pause/resume; only the scheduling
		// window restarts.
		audioOut.chunks = 0;
	}

	function scheduleWebAudio(s, data, frames) {
		if (!data || frames <= 0) return;
		var ctx = ensureAudioOutput();
		if (!ctx) {
			pushAudioChunk(s, data, frames);
			return;
		}
		var pcm = new Int16Array(data);
		if (pcm.length < frames * 2) frames = pcm.length >> 1;
		if (frames <= 0) return;
		if (ctx.state !== "running") {
			try {
				var pr = ctx.resume();
				if (pr && typeof pr.catch === "function") pr.catch(function () {});
			} catch (err) { /* ignore */ }
		}
		var rate = s.sampleRate || ctx.sampleRate || 48000;
		var now = ctx.currentTime;
		var lead = chooseAudioLead(ctx);
		if (audioOut.nextTime <= 0) {
			audioOut.nextTime = now + lead;
		} else {
			var ahead = audioOut.nextTime - now;
			if (ahead < 0.0) {
				// The previous buffer already ran dry before this chunk arrived
				// (main-thread hitch). Restart cleanly and add a small adaptive
				// boost that decays again once scheduling is healthy.
				audioOut.underruns += 1;
				s.audioUnderruns = audioOut.underruns;
				audioOut.boostSec = Math.min(AUDIO_MAX_BOOST_SEC, audioOut.boostSec + AUDIO_UNDERRUN_BOOST_SEC);
				audioOut.nextTime = now + Math.min(AUDIO_MAX_LEAD_SEC, AUDIO_MIN_LEAD_SEC + audioOut.boostSec);
			} else if (ahead > AUDIO_MAX_AHEAD_SEC) {
				// Pathological backlog: drop so latency never grows.
				s.audioDroppedFrames += frames;
				s.audioAheadMs = Math.round(ahead * 1000);
				return;
			} else if (ahead > lead + 0.045) {
				// Sustained backlog (bursty worker delivery). Trim the oldest
				// part of the new chunk so the queue returns to the target
				// immediately instead of staying permanently delayed. This is
				// at most ~1-3 frames of audio and only runs on real backlog.
				var trim = Math.min(frames - 1, Math.floor((ahead - lead - 0.020) * rate));
				if (trim > 0) {
					pcm = pcm.subarray(trim * 2);
					frames -= trim;
					audioOut.trimmedFrames += trim;
					s.audioTrimmedFrames = audioOut.trimmedFrames;
				}
			}
			// No artificial reset when merely low: keep the schedule contiguous
			// and let a real underrun (ahead < 0) grow the adaptive boost. That
			// avoids creating silent gaps on janky main threads.
		}
		if (frames <= 0) return;
		var buffer;
		try {
			buffer = ctx.createBuffer(2, frames, rate);
		} catch (err) {
			return;
		}
		var left = buffer.getChannelData(0);
		var right = buffer.getChannelData(1);
		for (var i = 0, j = 0; i < frames; i++, j += 2) {
			left[i] = pcm[j] / 32768;
			right[i] = pcm[j + 1] / 32768;
		}
		// Gentle pitch-preserving-ish drift correction: if the queued lead
		// drifts away from the current target, nudge playback rate a fraction
		// of a percent so the queue re-centres instead of accumulating delay
		// or underrunning. Normal steady state is 1.0 (bit-exact speed).
		var aheadNow = audioOut.nextTime - now;
		var rateRatio = 1.0;
		var drift = aheadNow - lead;
		if (drift > 0.012) rateRatio = 1.0 + Math.min(0.02, (drift - 0.012) * 0.8);
		else if (drift < -0.004) rateRatio = 1.0 - Math.min(0.015, (-drift - 0.004) * 0.8);
		var node;
		try {
			node = ctx.createBufferSource();
			node.buffer = buffer;
			if (Math.abs(rateRatio - 1.0) > 0.0005) {
				try { node.playbackRate.value = rateRatio; } catch (eRate) { rateRatio = 1.0; }
			}
			node.connect(ctx.destination);
		} catch (err) {
			return;
		}
		var when = audioOut.nextTime;
		try {
			node.start(when);
		} catch (err) {
			return;
		}
		audioOut.chunks += 1;
		audioOut.scheduledNodes.push(node);
		node.onended = function () {
			var idx = audioOut.scheduledNodes.indexOf(node);
			if (idx >= 0) audioOut.scheduledNodes.splice(idx, 1);
			try { node.disconnect(); } catch (err) { /* ignore */ }
		};
		audioOut.nextTime = when + (frames / rate) / rateRatio;
		s.audioPushedFrames += frames;
		s.audioPlayedFrames += frames;
		s.audioQueuedFrames = Math.max(0, Math.round((audioOut.nextTime - now) * rate));
		// Sync-relevant lead: when the newest chunk STARTS (not when its last
		// sample ends). Including the chunk duration would overstate latency by
		// one frame (~17 ms).
		var aheadMs = Math.max(0, Math.round((when - now) * 1000));
		s.audioAheadMs = aheadMs;
		var outMs = Math.round(readOutputLatency(ctx) * 1000);
		s.audioOutputLatencyMs = outMs;
		s.audioPipelineMs = aheadMs + outMs;
		s.audioUnderruns = audioOut.underruns;
		s.audioChunks = audioOut.chunks;
		s.audioTrimmedFrames = audioOut.trimmedFrames;
		// Delay video presentation to match the deepest unavoidable stage of
		// the audio path (device output latency + low scheduling lead),
		// scaled by the user's latency preference (0 in low_latency mode).
		var baseDelay = Math.max(0, Math.min(VIDEO_MAX_SYNC_DELAY_MS, s.audioPipelineMs - VIDEO_DISPLAY_ALLOWANCE_MS));
		s.audioSyncDelayMs = Math.round(baseDelay * latencyDelayFactor());
	}

	// Backgrounded tabs suspend requestAnimationFrame, so GDScript's poll loop
	// cannot notice `visibilitychange` while hidden on Android Chrome. Pause
	// the worker right here on the JS side; when the page becomes visible
	// again App collects takeHiddenPause() and opens the pause overlay in sync.
	function autoPauseHiddenSession() {
		var s = session;
		if (!s || !s.worker || s.startupState !== 1 || !s.running || s.paused) return;
		try {
			s.worker.postMessage({ type: "set_paused", paused: true });
		} catch (err) {
			return;
		}
		s.paused = true;
		s.hiddenPause = true;
		if (s.audioMode === "web_audio") {
			setWebAudioPaused(true);
			s.audioQueuedFrames = 0;
		}
	}

	function takeHiddenPause() {
		var s = session;
		if (!s || !s.hiddenPause) return 0;
		s.hiddenPause = false;
		return 1;
	}

	// ---- game session (one worker per session) ----------------------------

	var session = null;
	var sessionSeq = 0;

	function newSession() {
		return {
			token: ++sessionSeq,
			worker: null,
			startupState: 0,
			startupError: "",
			running: false,
			paused: false,
			fastForward: false,
			inputMask: 0,
			inputEvents: 0,
			workerFrames: 0,
			emuFrames: 0,
			framesTaken: 0,
			workerTickCount: 0,
			workerLogPollCount: 0,
			audioPushedFrames: 0,
			audioDroppedFrames: 0,
			audioQueuedFrames: 0,
			audioPlayedFrames: 0,
			audioAheadMs: 0,
			audioOutputLatencyMs: 0,
			audioPipelineMs: 0,
			audioUnderruns: 0,
			audioChunks: 0,
			audioTrimmedFrames: 0,
			audioSyncDelayMs: 0,
			audioLatencyMode: audioLatencyMode,
			frameQueue: [],
			nextFrameDueAt: 0,
			rewindHeld: false,
			audioMode: audioOutputSupported() ? "web_audio" : "godot",
			hiddenPause: false,
			audioChunks: [],
			audioCapFrames: 48000 * 1.5,
			sampleRate: 0,
			fps: 60,
			geometry: { base_width: 0, base_height: 0, max_width: 0, max_height: 0, aspect_ratio: 0 },
			capabilities: { saveStates: false, rewind: false, cheats: false, diskControl: false },
			coreInfo: { name: "", version: "" },
			lastError: "",
			rewindEntries: [],
			rewindTotalBytes: 0,
			rewindEnabled: false,
			rewindBudgetBytes: 0,
			rewindIntervalFrames: 0,
			optionDefinitions: [],
			optionsChangedCount: 0,
			cheatsApplied: 0,
			cheatsSupported: false,
			frameSlot: null,
			lastFlashMetric: { frame: -1, mean_luma: 0, bright_area: 0, red_area: 0 },
			stateResults: new Map(),
			thumbResults: new Map(),
			sramReadResults: new Map(),
			sramWrittenResults: new Map(),
			sramPending: null,
			rtcPending: null,
			rtcReadResults: new Map(),
			rtcWrittenResults: new Map(),
			messages: [],
			logs: [],
			errors: []
		};
	}

	function currentSession() {
		return session && session.startupState === 1 && session.running ? session : null;
	}

	function decodeB64Buffer(b64) {
		if (!b64) return null;
		try {
			var bytes = base64ToBytes(String(b64));
			return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
		} catch (err) {
			return null;
		}
	}

	function startSession(jsonString) {
		var args;
		try {
			args = JSON.parse(String(jsonString || "{}"));
		} catch (err) {
			return JSON.stringify({ ok: false, error: "bad_start_json" });
		}
		// Tear down any previous session first.
		if (session) stopSession();
		stopScheduledAudio();
		resetAudioCushion();
		audioOut.paused = false;
		var s = newSession();
		session = s;
		if (!args.core || !args.romId) {
			s.startupState = 2;
			s.startupError = "missing_core_or_rom";
			return JSON.stringify({ ok: false, error: "missing_core_or_rom" });
		}
		// Async: read ROM bytes from IndexedDB, then spawn the Worker.
		idbGet("roms", String(args.romId)).then(function (record) {
			if (session !== s || s.token !== sessionSeq) return;
			if (!record || !record.data) {
				s.startupState = 2;
				s.startupError = "rom_not_found";
				return;
			}
			var romBuffer = record.data;
			if (!(romBuffer instanceof ArrayBuffer)) {
				// Some browsers return a view; clone into a plain ArrayBuffer.
				romBuffer = romBuffer.buffer.slice(romBuffer.byteOffset, romBuffer.byteOffset + romBuffer.byteLength);
			}
			var sramBuffer = decodeB64Buffer(args.sramB64);
			var rtcBuffer = decodeB64Buffer(args.rtcB64);
			var workerUrl;
			try {
				workerUrl = new URL("mimi_worker.js", window.location.href).toString();
			} catch (err) {
				workerUrl = "mimi_worker.js";
			}
			var baseUrl = new URL("./", window.location.href).toString();
			var worker;
			try {
				worker = new Worker(workerUrl);
			} catch (err) {
				s.startupState = 2;
				s.startupError = "worker_create_failed: " + String(err);
				return;
			}
			s.worker = worker;
			worker.onmessage = function (ev) { onWorkerMessage(s, ev.data); };
			worker.onerror = function (ev) {
				var msg = ev && ev.message ? String(ev.message) : "worker_error";
				if (s.startupState === 0) {
					s.startupState = 2;
					s.startupError = msg;
				}
				s.lastError = msg;
				pushCapped(s.errors, msg, 10);
			};
			var startMsg = {
				type: "start",
				core: String(args.core),
				jsUrl: baseUrl + "cores/" + String(args.core) + ".js",
				wasmDir: baseUrl + "cores/",
				romName: String(args.romName || ""),
				romExt: String(args.romExt || ""),
				locale: String(args.locale || ""),
				romData: romBuffer,
				options: args.options || {},
				sramData: sramBuffer,
				rtcData: rtcBuffer,
				cheats: Array.isArray(args.cheats) ? args.cheats.slice(0, 128).map(function (c) { return String(c); }) : [],
				rewind: args.rewind || { enabled: true, budgetBytes: 32 * 1024 * 1024, intervalFrames: 30 }
			};
			var transfer = [romBuffer];
			if (sramBuffer) transfer.push(sramBuffer);
			if (rtcBuffer) transfer.push(rtcBuffer);
			try {
				worker.postMessage(startMsg, transfer);
			} catch (err) {
				s.startupState = 2;
				s.startupError = "worker_start_failed: " + String(err);
			}
		}).catch(function (err) {
			if (session !== s) return;
			s.startupState = 2;
			s.startupError = "rom_read_failed: " + String(err);
		});
		return JSON.stringify({ ok: true });
	}

	function pushCapped(arr, value, cap) {
		arr.push(value);
		if (arr.length > cap) arr.splice(0, arr.length - cap);
	}

	function pushAudioChunk(s, data, frames) {
		if (!data || frames <= 0) return;
		var chunk = new Int16Array(data);
		if (chunk.length < frames * 2) frames = chunk.length >> 1;
		if (frames <= 0) return;
		// Drop oldest audio when over the cap (about 1.5 s of stereo frames).
		var cap = s.audioCapFrames;
		while (s.audioQueuedFrames + frames > cap && s.audioChunks.length > 0) {
			var oldest = s.audioChunks[0];
			var oldestFrames = oldest.frames;
			if (oldestFrames + s.audioQueuedFrames > cap) {
				// Drop the entire oldest chunk.
				s.audioChunks.shift();
				s.audioQueuedFrames -= oldestFrames;
				s.audioDroppedFrames += oldestFrames;
			} else {
				break;
			}
		}
		// If a single chunk itself exceeds the cap, keep only its tail.
		if (frames > cap) {
			var drop = frames - cap;
			chunk = chunk.subarray(drop * 2);
			frames = cap;
			s.audioDroppedFrames += drop;
		}
		s.audioChunks.push({ data: chunk, offset: 0, frames: frames });
		s.audioQueuedFrames += frames;
		s.audioPushedFrames += frames;
	}

	function onWorkerMessage(s, msg) {
		if (session !== s || !msg || typeof msg !== "object") return;
		switch (msg.type) {
			case "started":
				s.startupState = 1;
				s.running = true;
				s.sampleRate = Number(msg.sampleRate) || 0;
				s.fps = Number(msg.fps) || 60;
				s.geometry = {
					base_width: Number(msg.width) || 0,
					base_height: Number(msg.height) || 0,
					max_width: Number(msg.maxWidth) || 0,
					max_height: Number(msg.maxHeight) || 0,
					aspect_ratio: Number(msg.aspectRatio) || 0
				};
				s.coreInfo = { name: String(msg.systemName || ""), version: String(msg.systemVersion || "") };
				s.capabilities = msg.capabilities || { saveStates: false, rewind: false, cheats: false, diskControl: false };
				s.optionDefinitions = Array.isArray(msg.options) ? msg.options : [];
				s.rewindEnabled = !!msg.rewindEnabled;
				s.rewindBudgetBytes = Number(msg.rewindBudgetBytes) || 0;
				s.rewindIntervalFrames = Number(msg.rewindIntervalFrames) || 0;
				s.rewindEntries = [];
				s.rewindTotalBytes = 0;
				s.audioCapFrames = Math.max(8000, Math.round((s.sampleRate || 48000) * 1.5));
				break;
			case "start_error":
				s.startupState = 2;
				s.startupError = String(msg.message || "start_failed");
				s.lastError = s.startupError;
				s.running = false;
				if (s.worker) {
					try { s.worker.terminate(); } catch (err) { /* ignore */ }
					s.worker = null;
				}
				pushCapped(s.errors, s.startupError, 10);
				break;
			case "frame":
				// Hold the frame for the audio-sync delay (measured audio output
				// latency minus display allowance) so video and sound reach the
				// user together. Latest frame wins.
				{
					var fnow = performance.now();
					var delayMs = s.audioMode === "web_audio" ? framesDueForSync(s) : 0;
					var flash = msg.flash && typeof msg.flash === "object" ? msg.flash : null;
					if (flash) {
						s.lastFlashMetric = {
							frame: Number(flash.frame) | 0,
							mean_luma: Number(flash.mean_luma) || 0,
							bright_area: Number(flash.bright_area) || 0,
							red_area: Number(flash.red_area) || 0
						};
					}
					var pending = {
						width: Number(msg.width) | 0,
						height: Number(msg.height) | 0,
						serial: Number(msg.serial) >>> 0,
						buffer: msg.data,
						flash: flash,
						dueAt: fnow + delayMs
					};
					if (delayMs <= 0.5) {
						s.frameSlot = pending;
						pending.dueAt = 0;
						s.frameQueue.length = 0;
						s.nextFrameDueAt = 0;
					} else {
						// Space due times on the core's frame grid instead of
						// inheriting worker timer jitter/bursts; otherwise grouped
						// frames would be dropped as "latest wins" and the
						// presented rate would fall to ~30 fps on the phone.
						var interval = 1000 / (s.fps > 1 ? s.fps : 60);
						var anchor = fnow + delayMs;
						if (s.frameQueue.length === 0 || !(s.nextFrameDueAt > 0)) {
							s.nextFrameDueAt = anchor;
						} else {
							s.nextFrameDueAt += interval;
							if (s.nextFrameDueAt < fnow + 1) s.nextFrameDueAt = anchor;
							else if (s.nextFrameDueAt > anchor + interval * 4) s.nextFrameDueAt = anchor;
						}
						pending.dueAt = s.nextFrameDueAt;
						s.frameQueue.push(pending);
						// Bound the queue: ~32 frames is well above the deepest
						// supported sync delay at 60 fps.
						while (s.frameQueue.length > 32) s.frameQueue.shift();
					}
				}
				s.workerFrames += 1;
				if (typeof msg.emu === "number") s.emuFrames = msg.emu | 0;
				break;
			case "audio":
				// Ignore in-flight audio chunks produced just before pause,
				// fast-forward or rewind took effect: they must not leak
				// scheduled sound into the new state or pollute latency metrics.
				if (s.paused || s.fastForward || s.rewindHeld) {
					s.audioQueuedFrames = 0;
					s.audioAheadMs = 0;
					s.audioPipelineMs = 0;
					break;
				}
				if (s.audioMode === "web_audio") {
					scheduleWebAudio(s, msg.data, Number(msg.frames) | 0);
				} else {
					pushAudioChunk(s, msg.data, Number(msg.frames) | 0);
				}
				break;
			case "state_data":
				s.stateResults.set(Number(msg.id), { ready: true, ok: true, buffer: msg.data, error: "" });
				break;
			case "state_error":
				s.stateResults.set(Number(msg.id), { ready: true, ok: false, error: String(msg.error || "state_error") });
				break;
			case "state_loaded":
				s.stateResults.set(Number(msg.id), { ready: true, ok: !!msg.ok, buffer: null, error: String(msg.error || "") });
				break;
			case "rewind_entries":
				s.rewindEntries = Array.isArray(msg.entries) ? msg.entries : [];
				var total = 0;
				for (var i = 0; i < s.rewindEntries.length; i++) {
					total += Number(s.rewindEntries[i].bytes) || 0;
					total += Number(s.rewindEntries[i].thumbnail_bytes) || 0;
				}
				s.rewindTotalBytes = total;
				// Drop cached thumbnails for frames no longer in the timeline.
				if (s.thumbResults.size > 0) {
					var live = {};
					for (var j = 0; j < s.rewindEntries.length; j++) live[s.rewindEntries[j].frame] = true;
					s.thumbResults.forEach(function (val, key) {
						if (!live[key]) s.thumbResults.delete(key);
					});
				}
				break;
			case "rewind_thumbnail":
				{
					var frame = Number(msg.frame) | 0;
					if (msg.found) {
						s.thumbResults.set(frame, { found: true, width: Number(msg.width) | 0, height: Number(msg.height) | 0, buffer: msg.data });
					} else {
						s.thumbResults.set(frame, { found: false, width: 0, height: 0, buffer: null });
					}
					if (s.thumbResults.size > 96) {
						var firstKey = s.thumbResults.keys().next().value;
						s.thumbResults.delete(firstKey);
					}
				}
				break;
			case "sram":
				s.sramPending = { buffer: msg.data, bytes: msg.data ? msg.data.byteLength : 0 };
				break;
			case "rtc":
				s.rtcPending = { buffer: msg.data, bytes: msg.data ? msg.data.byteLength : 0 };
				break;
			case "stats":
				s.workerTickCount += Number(msg.ticks) || 0;
				s.workerLogPollCount += Number(msg.logPolls) || 0;
				break;
			case "cheats_applied":
				s.cheatsApplied = Number(msg.count) || 0;
				s.cheatsSupported = !!msg.supported;
				break;
			case "sram_value":
				s.sramReadResults.set(Number(msg.id) | 0, String(msg.dataB64 || ""));
				break;
			case "sram_written":
				s.sramWrittenResults.set(Number(msg.id) | 0, Number(msg.bytes) | 0);
				break;
			case "rtc_value":
				s.rtcReadResults.set(Number(msg.id) | 0, String(msg.dataB64 || ""));
				break;
			case "rtc_written":
				s.rtcWrittenResults.set(Number(msg.id) | 0, Number(msg.bytes) | 0);
				break;
			case "message":
				pushCapped(s.messages, String(msg.text || ""), 32);
				break;
			case "log":
				pushCapped(s.logs, String(msg.text || ""), 200);
				break;
			case "error":
				s.lastError = String(msg.message || "worker_runtime_error");
				pushCapped(s.errors, s.lastError, 10);
				break;
			default:
				break;
		}
	}

	function stopSession() {
		sessionSeq += 1;
		stopScheduledAudio();
		audioOut.paused = false;
		var s = session;
		session = null;
		if (s) {
			if (s.worker) {
				try { s.worker.postMessage({ type: "stop" }); } catch (err) { /* ignore */ }
				try { s.worker.terminate(); } catch (err) { /* ignore */ }
				s.worker = null;
			}
			s.running = false;
			s.audioChunks = [];
			s.frameQueue = [];
			s.nextFrameDueAt = 0;
			s.audioSyncDelayMs = 0;
			s.stateResults.clear();
			s.thumbResults.clear();
		}
		stopScheduledAudio();
		return JSON.stringify({ ok: true });
	}

	function sessionCommand(jsonString) {
		var s = currentSession();
		if (!s || !s.worker) return JSON.stringify({ ok: false, error: "no_session" });
		var msg;
		try {
			msg = JSON.parse(String(jsonString || "{}"));
		} catch (err) {
			return JSON.stringify({ ok: false, error: "bad_command_json" });
		}
		if (!msg || typeof msg !== "object") return JSON.stringify({ ok: false, error: "bad_command" });
		try {
			s.worker.postMessage(msg);
		} catch (err) {
			return JSON.stringify({ ok: false, error: String(err) });
		}
		if (msg.type === "set_paused") {
			s.paused = !!msg.paused;
			setWebAudioPaused(s.paused);
			s.audioQueuedFrames = 0;
			s.audioAheadMs = 0;
			s.audioPipelineMs = 0;
			if (s.paused) s.rewindHeld = false;
		}
		if (msg.type === "set_fast_forward") {
			s.fastForward = !!msg.enabled;
			stopScheduledAudio();
			audioOut.boostSec = 0;
			s.audioQueuedFrames = 0;
			s.audioAheadMs = 0;
			s.audioPipelineMs = 0;
			s.audioSyncDelayMs = 0;
			flushFrameQueue(s);
		}
		if (msg.type === "rewind_start" || msg.type === "rewind_stop") {
			stopScheduledAudio();
			audioOut.boostSec = 0;
			s.rewindHeld = msg.type === "rewind_start";
			s.audioQueuedFrames = 0;
			s.audioAheadMs = 0;
			s.audioPipelineMs = 0;
			s.audioSyncDelayMs = 0;
			flushFrameQueue(s);
		}
		if (msg.type === "set_option") s.optionsChangedCount += 1;
		if (msg.type === "clear_input") s.inputMask = 0;
		if (msg.type === "flash_reset") {
			s.lastFlashMetric = { frame: -1, mean_luma: 0, bright_area: 0, red_area: 0 };
		}
		return JSON.stringify({ ok: true });
	}

	function getSessionState() {
		var s = session;
		if (!s) {
			return JSON.stringify({
				hasSession: false, startupState: 2, startupError: "no_session", running: false,
				paused: false, fastForward: false, workerFrames: 0, emuFrames: 0, framesTaken: 0,
				audioPushedFrames: 0, audioDroppedFrames: 0, audioQueuedFrames: 0,
				audioPlayedFrames: 0, audioAheadMs: 0, audioOutputLatencyMs: 0,
				audioPipelineMs: 0, audioLatencyMode: audioLatencyMode, audioUnderruns: 0, audioChunks: 0, rewindHeld: false,
				audioMode: "", sampleRate: 0,
				fps: 0, geometry: { base_width: 0, base_height: 0, max_width: 0, max_height: 0, aspect_ratio: 0 },
				capabilities: { saveStates: false, rewind: false, cheats: false, diskControl: false },
				coreInfo: { name: "", version: "" }, pendingOps: 0, lastError: "",
				rewindEntries: [], rewindTotalBytes: 0, optionDefinitions: [], optionsChangedCount: 0,
				cheatsApplied: 0, cheatsSupported: false,
				frameAvailable: false, sramPending: 0
			});
		}
		return JSON.stringify({
			hasSession: true,
			startupState: s.startupState,
			startupError: s.startupError,
			running: s.running && s.startupState === 1,
			paused: s.paused,
			fastForward: s.fastForward,
			workerFrames: s.workerFrames,
			emuFrames: s.emuFrames,
			framesTaken: s.framesTaken,
			audioPushedFrames: s.audioPushedFrames,
			audioDroppedFrames: s.audioDroppedFrames,
			audioQueuedFrames: s.audioQueuedFrames,
			audioPlayedFrames: s.audioPlayedFrames,
			audioAheadMs: s.audioAheadMs,
			audioOutputLatencyMs: s.audioOutputLatencyMs,
			audioPipelineMs: s.audioPipelineMs,
			audioLatencyMode: audioLatencyMode,
			audioUnderruns: s.audioUnderruns,
			audioChunks: s.audioChunks,
			rewindHeld: !!s.rewindHeld,
			audioMode: s.audioMode,
			sampleRate: s.sampleRate,
			fps: s.fps,
			geometry: s.geometry,
			capabilities: s.capabilities,
			coreInfo: s.coreInfo,
			pendingOps: s.stateResults.size,
			lastError: s.lastError,
			rewindEntries: s.rewindEntries,
			rewindTotalBytes: s.rewindTotalBytes,
			rewindEnabled: !!s.rewindEnabled,
			rewindBudgetBytes: s.rewindBudgetBytes || 0,
			rewindIntervalFrames: s.rewindIntervalFrames || 0,
			optionDefinitions: s.optionDefinitions,
			optionsChangedCount: s.optionsChangedCount,
			cheatsApplied: s.cheatsApplied || 0,
			cheatsSupported: !!s.cheatsSupported,
			frameAvailable: !!s.frameSlot,
			sramPending: s.sramPending ? s.sramPending.bytes : 0
		});
	}

	function getFrameMeta() {
		var s = currentSession();
		if (!s) return JSON.stringify({ available: false, width: 0, height: 0, serial: 0, flash: null });
		promotePendingFrame(s, performance.now());
		if (!s.frameSlot) return JSON.stringify({ available: false, width: 0, height: 0, serial: 0, flash: null });
		return JSON.stringify({
			available: true, width: s.frameSlot.width, height: s.frameSlot.height, serial: s.frameSlot.serial,
			flash: s.frameSlot.flash || null
		});
	}

	function takeFrameBuffer() {
		var s = currentSession();
		if (!s) return null;
		promotePendingFrame(s, performance.now());
		if (!s.frameSlot) return null;
		var buf = s.frameSlot.buffer;
		s.frameSlot = null;
		s.framesTaken += 1;
		return buf;
	}

	function takeAudio(maxFrames) {
		var s = currentSession();
		if (!s) return null;
		if (s.audioMode === "web_audio") return null;
		var want = Math.max(0, Number(maxFrames) | 0);
		if (want === 0 || s.audioChunks.length === 0) return null;
		var take = Math.min(want, s.audioQueuedFrames);
		if (take <= 0) return null;
		var out = new Int16Array(take * 2);
		var written = 0;
		while (written < take && s.audioChunks.length > 0) {
			var chunk = s.audioChunks[0];
			var avail = chunk.frames - chunk.offset;
			var n = Math.min(avail, take - written);
			out.set(chunk.data.subarray(chunk.offset * 2, (chunk.offset + n) * 2), written * 2);
			chunk.offset += n;
			written += n;
			s.audioQueuedFrames -= n;
			if (chunk.offset >= chunk.frames) {
				s.audioChunks.shift();
			}
		}
		return out.buffer;
	}

	function stateResultInfo(id) {
		var s = currentSession();
		if (!s) return JSON.stringify({ ready: false, ok: false, bytes: 0, error: "no_session" });
		var r = s.stateResults.get(Number(id));
		if (!r) return JSON.stringify({ ready: false, ok: false, bytes: 0, error: "" });
		return JSON.stringify({
			ready: true, ok: !!r.ok, bytes: r.buffer ? r.buffer.byteLength : 0, error: r.error || ""
		});
	}

	function takeStateBuffer(id) {
		var s = currentSession();
		if (!s) return null;
		var key = Number(id);
		var r = s.stateResults.get(key);
		if (!r) return null;
		if (!r.ok || !r.buffer) {
			if (r.ready) s.stateResults.delete(key);
			return null;
		}
		s.stateResults.delete(key);
		return r.buffer;
	}

	function dropStateResult(id) {
		var s = currentSession();
		if (s) s.stateResults.delete(Number(id));
		return 1;
	}

	function thumbInfo(frame) {
		var s = currentSession();
		if (!s) return JSON.stringify({ cached: false, found: false, width: 0, height: 0 });
		var r = s.thumbResults.get(Number(frame) | 0);
		if (!r) return JSON.stringify({ cached: false, found: false, width: 0, height: 0 });
		return JSON.stringify({ cached: true, found: !!r.found, width: r.width || 0, height: r.height || 0 });
	}

	function takeThumbBuffer(frame) {
		var s = currentSession();
		if (!s) return null;
		var key = Number(frame) | 0;
		var r = s.thumbResults.get(key);
		if (!r) return null;
		s.thumbResults.delete(key);
		return r.found && r.buffer ? r.buffer : null;
	}

	function thumbRequest(frame) {
		var s = currentSession();
		if (!s || !s.worker) return 0;
		try { s.worker.postMessage({ type: "rewind_thumbnail", frame: Number(frame) | 0 }); } catch (err) { return 0; }
		return 1;
	}

	function pollSessionEvents() {
		var s = session;
		if (!s) return JSON.stringify({ messages: [], logs: [], errors: [] });
		var out = { messages: s.messages, logs: s.logs, errors: s.errors };
		s.messages = [];
		s.logs = [];
		s.errors = [];
		return JSON.stringify(out);
	}

	function sramPendingInfo() {
		var s = currentSession();
		if (!s || !s.sramPending) return JSON.stringify({ available: false, bytes: 0 });
		return JSON.stringify({ available: true, bytes: s.sramPending.bytes });
	}

	function takeSramBuffer() {
		var s = currentSession();
		if (!s || !s.sramPending) return null;
		var buf = s.sramPending.buffer;
		s.sramPending = null;
		return buf;
	}

	function rtcPendingInfo() {
		var s = currentSession();
		if (!s || !s.rtcPending) return JSON.stringify({ available: false, bytes: 0 });
		return JSON.stringify({ available: true, bytes: s.rtcPending.bytes });
	}

	function takeRtcBuffer() {
		var s = currentSession();
		if (!s || !s.rtcPending) return null;
		var buf = s.rtcPending.buffer;
		s.rtcPending = null;
		return buf;
	}

	function sessionInputButton(port, button, pressed) {
		var s = currentSession();
		if (!s || !s.worker) return 0;
		var p = port | 0;
		var b = button | 0;
		if (p === 0 && b >= 0 && b < 16) {
			var bit = 1 << b;
			if (pressed) s.inputMask |= bit; else s.inputMask &= ~bit;
			s.inputEvents += 1;
		}
		try { s.worker.postMessage({ type: "input_button", port: p, button: b, pressed: !!pressed }); } catch (err) { return 0; }
		return 1;
	}

	function sessionInputAxis(port, stick, axis, value) {
		var s = currentSession();
		if (!s || !s.worker) return 0;
		try { s.worker.postMessage({ type: "input_axis", port: port | 0, stick: stick | 0, axis: axis | 0, value: value | 0 }); } catch (err) { return 0; }
		return 1;
	}

	// Snapshot helper used by window.__mimiTest (only with ?mimi_test=1).
	window.__mimiSessionSnapshot = function () {
		var s = session;
		var out = {
			has_session: !!s,
			startup_state: s ? s.startupState : -1,
			startup_error: s ? s.startupError : "",
			running: !!(s && s.running && s.startupState === 1),
			paused: !!(s && s.paused),
			fast_forward: !!(s && s.fastForward),
			worker_frames: s ? s.workerFrames : 0,
			worker_tick_count: s ? s.workerTickCount : 0,
			worker_log_poll_count: s ? s.workerLogPollCount : 0,
			emu_frames: s ? s.emuFrames : 0,
			frames_taken: s ? s.framesTaken : 0,
			audio_pushed_frames: s ? s.audioPushedFrames : 0,
			audio_dropped_frames: s ? s.audioDroppedFrames : 0,
			audio_queued_frames: s ? s.audioQueuedFrames : 0,
			audio_played_frames: s ? s.audioPlayedFrames : 0,
			audio_ahead_ms: s ? s.audioAheadMs : 0,
			audio_output_latency_ms: s ? s.audioOutputLatencyMs : 0,
			audio_pipeline_ms: s ? s.audioPipelineMs : 0,
			audio_underruns: s ? s.audioUnderruns : 0,
			audio_chunks: s ? s.audioChunks : 0,
			audio_trimmed_frames: s ? (s.audioTrimmedFrames || 0) : 0,
			audio_latency_mode: audioLatencyMode,
			video_delay_ms: s ? s.audioSyncDelayMs : 0,
			rewind_held: !!(s && s.rewindHeld),
			audio_mode: s ? s.audioMode : "",
			sample_rate: s ? s.sampleRate : 0,
			core_fps: s ? s.fps : 0,
			video_w: s ? s.geometry.base_width : 0,
			video_h: s ? s.geometry.base_height : 0,
			active_core: s ? (s.coreInfo.name || "") : "",
			frame_available: !!(s && s.frameSlot),
			pending_ops: s ? s.stateResults.size : 0,
			last_error: s ? s.lastError : "",
			rewind_entries: s ? s.rewindEntries.length : 0,
			rewind_total_bytes: s ? s.rewindTotalBytes : 0,
			rewind_enabled: s ? !!s.rewindEnabled : false,
			rewind_budget_bytes: s ? (s.rewindBudgetBytes || 0) : 0,
			rewind_interval_frames: s ? (s.rewindIntervalFrames || 0) : 0,
			options_changed: s ? s.optionsChangedCount : 0,
			option_definitions: s ? s.optionDefinitions.length : 0,
			cheats_applied: s ? (s.cheatsApplied || 0) : 0,
			cheats_supported: !!(s && s.cheatsSupported),
			worker_errors: s ? s.errors.length : 0,
			input_mask: s ? (s.inputMask || 0) : 0,
			input_events: s ? (s.inputEvents || 0) : 0,
			fast_forward: !!(s && s.fastForward),
			flash_metric_frame: s && s.lastFlashMetric ? s.lastFlashMetric.frame : -1,
			flash_mean_luma: s && s.lastFlashMetric ? s.lastFlashMetric.mean_luma : 0,
			flash_bright_area: s && s.lastFlashMetric ? s.lastFlashMetric.bright_area : 0,
			flash_red_area: s && s.lastFlashMetric ? s.lastFlashMetric.red_area : 0
		};
		return out;
	};

	// ---- boot -------------------------------------------------------------

	function claimServiceWorker() {
		if (!("serviceWorker" in navigator) || !navigator.serviceWorker) return;
		try {
			navigator.serviceWorker.ready.then(function (reg) {
				try {
					// Godot's generated SW activates into "waiting/active" but does
					// not claim the current page until asked; claiming lets the
					// running app fetch through the SW cache immediately.
					if (!navigator.serviceWorker.controller && reg.active) {
						reg.active.postMessage("claim");
					}
				} catch (err) { /* ignore */ }
			}).catch(function () {});
		} catch (err) { /* ignore */ }
	}

	function boot() {
		armAudioUnlock();
		probeSafeArea();
		window.addEventListener("resize", probeSafeArea);
		window.addEventListener("orientationchange", function () {
			probeSafeArea();
			setTimeout(probeSafeArea, 250);
		});
		if (window.visualViewport && window.visualViewport.addEventListener) {
			window.visualViewport.addEventListener("resize", probeSafeArea);
		}
		claimServiceWorker();
		refreshRomsCache();
		refreshStorageEstimate();

		if (hasFlag("mimi_test")) {
			window.__mimiTest = {
				snapshot: function () {
					var state = {};
					try { state = JSON.parse(getDebugState()); } catch (err) { state = {}; }
					var metrics = JSON.parse(getJsMetrics());
					var snap = {};
					var k;
					for (k in state) snap[k] = state[k];
					for (k in metrics) snap[k] = metrics[k];
					snap.bridgePing = "pong";
					snap.library_count = romsCache.length;
					snap.library_ready = libraryReady;
					snap.library_rev = libraryRev;
					if (window.__mimiSessionSnapshot) {
						try {
							var s = window.__mimiSessionSnapshot();
							for (k in s) snap[k] = s[k];
						} catch (err) { /* ignore */ }
					}
					return snap;
				},
				seedRom: function (b64, name, ext) {
					var bytes = base64ToBytes(b64);
					var e = ext || extOf(name || "game.gb");
					return storeRom(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength), name || ("seed." + e), e)
						.then(function (res) { return refreshRomsCache().then(function () { return JSON.stringify(res); }); });
				},
				listRoms: function () { return listRoms(); },
				importStatus: function () { return getImportStatus(); },
				writeSramBase64: function (b64) {
					var s = currentSession();
					if (!s || !s.worker) return 0;
					s.worker.postMessage({ type: "write_sram", dataB64: String(b64 || "") });
					return 1;
				},
				readSramBase64: function (id) {
					var s = currentSession();
					if (!s || !s.worker) return 0;
					s.worker.postMessage({ type: "read_sram", id: Number(id) | 0 });
					return 1;
				},
				takeSramRead: function (id) {
					var s = currentSession();
					if (!s) return JSON.stringify({ ready: false, dataB64: "" });
					var key = Number(id) | 0;
					if (!s.sramReadResults.has(key)) return JSON.stringify({ ready: false, dataB64: "" });
					var value = s.sramReadResults.get(key);
					s.sramReadResults.delete(key);
					return JSON.stringify({ ready: true, dataB64: value });
				},
				writeRtcBase64: function (b64) {
					var s = currentSession();
					if (!s || !s.worker) return 0;
					s.worker.postMessage({ type: "write_rtc", dataB64: String(b64 || "") });
					return 1;
				},
				readRtcBase64: function (id) {
					var s = currentSession();
					if (!s || !s.worker) return 0;
					s.worker.postMessage({ type: "read_rtc", id: Number(id) | 0 });
					return 1;
				},
				takeRtcRead: function (id) {
					var s = currentSession();
					if (!s) return JSON.stringify({ ready: false, dataB64: "" });
					var rkey = Number(id) | 0;
					if (!s.rtcReadResults.has(rkey)) return JSON.stringify({ ready: false, dataB64: "" });
					var rvalue = s.rtcReadResults.get(rkey);
					s.rtcReadResults.delete(rkey);
					return JSON.stringify({ ready: true, dataB64: rvalue });
				}
			};
		}
	}

	if (typeof document !== "undefined") {
		if (document.readyState === "loading") {
			document.addEventListener("DOMContentLoaded", boot);
		} else {
			boot();
		}
	}

	// ---- public API -------------------------------------------------------

	window.MimiBridge = {
		ping: function () { return "pong"; },
		getQueryFlag: function (name) { return hasFlag(String(name)); },

		// library
		listRoms: listRoms,
		getLibraryRev: getLibraryRev,
		isLibraryReady: isLibraryReady,
		pickRomFiles: pickRomFiles,
		getImportStatus: getImportStatus,
		deleteRom: deleteRom,
		getRomMeta: getRomMeta,
		getTotalRomBytes: getTotalRomBytes,
		refreshLibrary: function () { refreshRomsCache(); return 1; },

		// session
		startSession: startSession,
		stopSession: stopSession,
		sessionCommand: sessionCommand,
		inputButton: sessionInputButton,
		inputAxis: sessionInputAxis,
		getSessionState: getSessionState,
		getFrameMeta: getFrameMeta,
		takeFrameBuffer: takeFrameBuffer,
		takeAudio: takeAudio,
		stateResultInfo: stateResultInfo,
		takeStateBuffer: takeStateBuffer,
		dropStateResult: dropStateResult,
		thumbInfo: thumbInfo,
		takeThumbBuffer: takeThumbBuffer,
		thumbRequest: thumbRequest,
		pollSessionEvents: pollSessionEvents,
		sramPendingInfo: sramPendingInfo,
		takeSramBuffer: takeSramBuffer,
		rtcPendingInfo: rtcPendingInfo,
		takeRtcBuffer: takeRtcBuffer,

		// storage
		getStorageEstimate: getStorageEstimate,
		requestPersist: function () { requestPersistAsync(); return JSON.stringify({ ok: true }); },

		// save backup export / import
		backupExportBegin: backupExportBegin,
		backupExportAddB64: backupExportAddB64,
		backupExportFinish: backupExportFinish,
		backupExportStatus: backupExportStatus,
		pickBackupFile: pickBackupFile,
		backupImportStatus: backupImportStatus,
		backupImportTakeFile: backupImportTakeFile,
		backupImportDiscard: backupImportDiscard,

		// cheat file picker (.cht)
		pickCheatFile: pickCheatFile,
		cheatImportStatus: cheatImportStatus,
		takeCheatText: takeCheatText,
		cheatImportDiscard: cheatImportDiscard,

		// library export / import
		libraryExportFinish: libraryExportFinish,
		libraryExportStatus: libraryExportStatus,
		pickLibraryFile: pickLibraryFile,
		libraryImportStatus: libraryImportStatus,
		libraryImportCommit: libraryImportCommit,
		libraryImportDiscard: libraryImportDiscard,

		// probe (Phase 1)
		putProbe: putProbe,
		getProbe: getProbe,
		takeProbe: takeProbe,

		// debug/test
		setDebugState: setDebugState,
		getDebugState: getDebugState,
		getJsMetrics: getJsMetrics,

		// browser services
		getVisibilitySeq: function () { return visibilitySeq; },
		isHidden: function () { return document.hidden ? 1 : 0; },
		takeHiddenPause: takeHiddenPause,
		setWakeLock: setWakeLock,
		setBackGuard: setBackGuard,
		takeBackRequest: takeBackRequest,
		vibrate: vibrate,
		getSafeArea: getSafeArea,
		canInstall: canInstall,
		promptInstall: promptInstall,
		isStandalone: isStandalone,
		wasInstalled: wasInstalled,
		isAudioUnlocked: isAudioUnlocked,
		audioOutputSupported: audioOutputSupported,
		setAudioLatencyMode: setAudioLatencyMode
	};
})();
