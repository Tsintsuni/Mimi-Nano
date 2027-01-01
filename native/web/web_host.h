// Mimi Nano single-threaded web host shim for one statically linked libretro core.
// Linked with a core's *_libretro_emscripten.bc into a standalone Emscripten
// module (createMimiCore). All exported functions use C linkage and
// EMSCRIPTEN_KEEPALIVE. No threads, no pthreads, no GDExtension.
//
// Ownership / lifetime rules for returned pointers:
//  - Every `const char*` / `const uint8_t*` / `const int16_t*` pointer returned
//    by these functions points into shim-owned memory and stays valid until the
//    next call to a function that documented it as replacing the buffer
//    (JSON getters: rebuilt on every call, copy immediately with UTF8ToString;
//    frame/audio pointers: valid until the next retro_run or clear).
#ifndef MIMI_NANO_WEB_HOST_H
#define MIMI_NANO_WEB_HOST_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- lifecycle ------------------------------------------------------------

// retro_set_environment + retro_init + callback setters + retro_get_system_info.
// Returns 1 on success, 0 on failure (see mimi_core_get_info_json lastError).
int mimi_core_init(void);

// Unloads the game (if loaded) and calls retro_deinit. Safe to call twice.
void mimi_core_deinit(void);

// Loads ROM bytes as /user/game.<ext> in MEMFS and calls retro_load_game.
// Passes data+size+path unless retro_system_info.need_fullpath is true (then
// path only). Returns 1 on success, 0 on failure. Initializes buffers from
// retro_get_system_av_info and plugs RETRO_DEVICE_JOYPAD into ports 0..7.
int mimi_core_load_rom(const uint8_t *data, size_t size, const char *ext);

// Runs exactly one retro_run() frame. No-op when no game is loaded.
void mimi_core_run(void);
void mimi_core_reset(void);

// Optional configuration before mimi_core_init / load:
// locale: "es_MX" maps to RETRO_LANGUAGE_SPANISH, everything else English.
void mimi_core_set_language(const char *locale);
// Target refresh rate reported to GET_TARGET_REFRESH_RATE (default 60).
void mimi_core_set_target_refresh_rate(float hz);

// ---- input ----------------------------------------------------------------

// libretro joypad ids 0..15 (RETRO_DEVICE_ID_JOYPAD_*), ports 0..7.
void mimi_core_set_button(int port, int button, int pressed);
// stick: 0 left, 1 right; axis: 0 x, 1 y; value -32768..32767.
void mimi_core_set_axis(int port, int stick, int axis, int value);
void mimi_core_clear_input(void);

// ---- core options ---------------------------------------------------------

// Sets an override (before or after load). Marks GET_VARIABLE_UPDATE true.
void mimi_core_set_option(const char *key, const char *value);
// Returns the effective value for key (override or default) or NULL.
const char *mimi_core_get_option(const char *key);
// Sets the variables-updated flag consumed once by GET_VARIABLE_UPDATE.
void mimi_core_notify_options_changed(void);

// JSON array of definitions:
// [{"key","label","info","category_key","category_label","default",
//   "values":[{"value","label"}, ...]}, ...]
// Rebuilt on every call; pointer valid until the next call.
const char *mimi_core_get_options_json(void);

// JSON object of effective option values: {"key":"value", ...}.
// Rebuilt on every call; pointer valid until the next call.
const char *mimi_core_get_option_values_json(void);

// ---- info / logs ----------------------------------------------------------

// JSON object rebuilt on every call:
// {"systemName","systemVersion","validExtensions","needFullpath",
//  "blockExtract","fps","sampleRate","baseWidth","baseHeight","maxWidth",
//  "maxHeight","aspectRatio","pixelFormat","supportsSerialize",
//  "supportsSaveRam","supportsRtc","rtcSize","lastError","frameWidth",
//  "frameHeight","frameSerial","framesPresented","loaded"}
const char *mimi_core_get_info_json(void);

// JSON object rebuilt on every call and clearing the queues:
// {"logs":["..."],"messages":["..."]}
const char *mimi_core_take_log_json(void);

// ---- video (opaque RGBA8888, alpha always 255) ----------------------------

const uint8_t *mimi_core_frame_ptr(void);
int mimi_core_frame_width(void);
int mimi_core_frame_height(void);
// Increments each time a new (non-dupe) frame is written.
unsigned mimi_core_frame_serial(void);

// ---- audio (interleaved Int16 stereo, linear buffer cleared by JS) --------

const int16_t *mimi_core_audio_ptr(void);
// Number of stereo frames currently queued.
int mimi_core_audio_frames(void);
// Total stereo frames appended since init (diagnostic).
unsigned mimi_core_audio_pushed_frames(void);
// Stereo frames dropped because the buffer was full.
unsigned mimi_core_audio_dropped_frames(void);
void mimi_core_audio_clear(void);

// ---- cheats (libretro retro_cheat_reset / retro_cheat_set) -----------------

// Removes every cheat currently active in the core.
void mimi_core_cheat_reset(void);
// Enables one cheat code (plain UTF-8 text, e.g. Game Genie / GameShark /
// Pro Action Replay depending on the core). Call reset first, then set each
// enabled code with increasing index (0..N-1, 0 <= enabled <= 1).
void mimi_core_cheat_set(int index, int enabled, const char *code);

// ---- save states ----------------------------------------------------------

size_t mimi_core_serialize_size(void);
// Writes up to cap bytes; returns bytes written (0 on failure/no state).
size_t mimi_core_serialize(uint8_t *buf, size_t cap);
// Returns 1 on success, 0 on failure.
int mimi_core_unserialize(const uint8_t *buf, size_t size);

// ---- SRAM (RETRO_MEMORY_SAVE_RAM) -----------------------------------------

int mimi_core_sram_size(void);
// Copies min(size, cap) bytes; returns bytes copied (0 if no SRAM).
size_t mimi_core_read_sram(uint8_t *buf, size_t cap);
// Copies size bytes into core SRAM; returns bytes written, 0 on failure.
size_t mimi_core_write_sram(const uint8_t *buf, size_t size);

// ---- RTC (RETRO_MEMORY_RTC) ------------------------------------------------

// Size in bytes of the core's RTC memory region (0 when the core/cartridge
// has none: Nestopia always, others unless the loaded game uses a clock).
int mimi_core_rtc_size(void);
// Copies min(size, cap) RTC bytes; returns bytes copied (0 if no RTC).
size_t mimi_core_read_rtc(uint8_t *buf, size_t cap);
// Copies size bytes into core RTC memory; returns bytes written, 0 on failure.
size_t mimi_core_write_rtc(const uint8_t *buf, size_t size);

#ifdef __cplusplus
}
#endif

#endif // MIMI_NANO_WEB_HOST_H
