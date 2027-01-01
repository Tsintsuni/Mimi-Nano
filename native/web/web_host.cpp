// Mimi Nano single-threaded web host shim for one statically linked libretro core.
#include "web_host.h"
#include "libretro.h"

#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <vector>

#ifdef __EMSCRIPTEN__
#include <emscripten/emscripten.h>
#include <sys/stat.h>
#include <sys/types.h>
#define MIMI_EXPORT EMSCRIPTEN_KEEPALIVE
#else
#define MIMI_EXPORT
#endif

namespace {

const int MAX_PORTS = 8;
const unsigned MAX_FRAME_WIDTH = 2048;
const unsigned MAX_FRAME_HEIGHT = 2048;
const size_t MAX_LOG_LINES = 2000;

struct OptionValue {
	std::string value;
	std::string label;
};

struct OptionDef {
	std::string key;
	std::string label;
	std::string info;
	std::string category_key;
	std::string category_label;
	std::string default_value;
	std::vector<OptionValue> values;
};

// Host configuration
std::string g_system_dir = "/user/system";
std::string g_save_dir = "/user/save";
std::string g_content_dir = "/user";
std::string g_libretro_path = "/user/core";
std::string g_locale = "en";
float g_target_refresh_rate = 60.0f;

retro_system_info g_sys_info{};
retro_system_av_info g_av_info{};
retro_pixel_format g_pixel_format = RETRO_PIXEL_FORMAT_0RGB1555;
bool g_inited = false;
bool g_loaded = false;
bool g_shutdown_requested = false;
int g_performance_level = 0;
bool g_support_no_game = false;
std::string g_last_error;

std::vector<OptionDef> g_defs;
std::map<std::string, std::string> g_options; // effective values
std::map<std::string, std::string> g_overrides;
bool g_options_updated = false;

std::vector<std::string> g_logs;
std::vector<std::string> g_messages;
std::set<unsigned> g_warned_env;

uint16_t g_buttons[MAX_PORTS];
int16_t g_axes[MAX_PORTS][2][2];

unsigned g_frame_cap_w = 1024;
unsigned g_frame_cap_h = 512;
std::vector<uint8_t> g_frame;
unsigned g_frame_w = 0;
unsigned g_frame_h = 0;
unsigned g_frame_serial = 0;
unsigned g_frames_presented = 0;
bool g_frame_too_large_logged = false;

std::vector<int16_t> g_audio;
size_t g_audio_frames = 0; // stereo frames queued
size_t g_audio_cap_frames = 96000;
unsigned g_audio_pushed = 0;
unsigned g_audio_dropped = 0;

std::string g_scratch_json;

// ---- helpers --------------------------------------------------------------

std::string json_escape(const std::string &s) {
	std::string out;
	out.reserve(s.size() + 8);
	for (size_t i = 0; i < s.size(); i++) {
		unsigned char c = static_cast<unsigned char>(s[i]);
		switch (c) {
			case '"': out += "\\\""; break;
			case '\\': out += "\\\\"; break;
			case '\n': out += "\\n"; break;
			case '\r': out += "\\r"; break;
			case '\t': out += "\\t"; break;
			default:
				if (c < 0x20) {
					char buf[8];
					std::snprintf(buf, sizeof(buf), "\\u%04x", c);
					out += buf;
				} else {
					out.push_back(static_cast<char>(c));
				}
		}
	}
	return out;
}

std::string trim(const std::string &s) {
	size_t a = 0;
	size_t b = s.size();
	while (a < b && (s[a] == ' ' || s[a] == '\t' || s[a] == '\r' || s[a] == '\n')) a++;
	while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n')) b--;
	return s.substr(a, b - a);
}

const char *current_core_name() {
	if (g_sys_info.library_name != nullptr && g_sys_info.library_name[0] != '\0') {
		return g_sys_info.library_name;
	}
	return "unknown";
}

void log_line(const std::string &line) {
	if (g_logs.size() >= MAX_LOG_LINES) {
		g_logs.erase(g_logs.begin(), g_logs.begin() + 200);
	}
	g_logs.push_back(line);
}

void log_unsupported(unsigned cmd) {
	if (g_warned_env.find(cmd) != g_warned_env.end()) {
		return;
	}
	g_warned_env.insert(cmd);
	log_line("UNSUPPORTED env=" + std::to_string(cmd) + " core=" + current_core_name());
}

void ensure_dirs() {
#ifdef __EMSCRIPTEN__
	mkdir("/user", 0777);
	mkdir("/user/system", 0777);
	mkdir("/user/save", 0777);
#endif
}

std::string sanitize_ext(const char *ext) {
	std::string out;
	if (ext == nullptr) return out;
	const char *p = ext;
	if (*p == '.') p++;
	for (; *p != '\0' && out.size() < 8; p++) {
		char c = *p;
		if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
			out.push_back(c);
		} else if (c >= 'A' && c <= 'Z') {
			out.push_back(static_cast<char>(c - 'A' + 'a'));
		}
	}
	return out;
}

// ---- option definitions ---------------------------------------------------

const OptionDef *find_def(const std::string &key) {
	for (size_t i = 0; i < g_defs.size(); i++) {
		if (g_defs[i].key == key) return &g_defs[i];
	}
	return nullptr;
}

void register_def(OptionDef def) {
	if (def.default_value.empty() && !def.values.empty()) {
		def.default_value = def.values[0].value;
	}
	bool replaced = false;
	for (size_t i = 0; i < g_defs.size(); i++) {
		if (g_defs[i].key == def.key) {
			g_defs[i] = def;
			replaced = true;
			break;
		}
	}
	if (!replaced) {
		g_defs.push_back(def);
	}
	if (g_options.find(def.key) == g_options.end()) {
		g_options[def.key] = def.default_value;
	}
}

void register_definitions_v2(const struct retro_core_options_v2 *opts) {
	if (opts == nullptr) return;
	std::map<std::string, std::string> categories;
	if (opts->categories != nullptr) {
		for (const struct retro_core_option_v2_category *cat = opts->categories; cat->key != nullptr; cat++) {
			categories[cat->key] = cat->desc != nullptr ? cat->desc : cat->key;
		}
	}
	if (opts->definitions == nullptr) return;
	for (const struct retro_core_option_v2_definition *d = opts->definitions; d->key != nullptr; d++) {
		OptionDef def;
		def.key = d->key;
		def.label = d->desc_categorized != nullptr ? d->desc_categorized : (d->desc != nullptr ? d->desc : d->key);
		def.info = d->info_categorized != nullptr ? d->info_categorized : (d->info != nullptr ? d->info : "");
		def.category_key = d->category_key != nullptr ? d->category_key : "";
		auto cat_it = categories.find(def.category_key);
		def.category_label = cat_it != categories.end() ? cat_it->second : def.category_key;
		def.default_value = d->default_value != nullptr ? d->default_value : "";
		for (int i = 0; i < RETRO_NUM_CORE_OPTION_VALUES_MAX && d->values[i].value != nullptr; i++) {
			OptionValue v;
			v.value = d->values[i].value;
			v.label = d->values[i].label != nullptr ? d->values[i].label : d->values[i].value;
			def.values.push_back(v);
		}
		register_def(def);
	}
}

void register_definitions_v1(const struct retro_core_option_definition *opts) {
	if (opts == nullptr) return;
	for (const struct retro_core_option_definition *d = opts; d->key != nullptr; d++) {
		OptionDef def;
		def.key = d->key;
		def.label = d->desc != nullptr ? d->desc : d->key;
		def.info = d->info != nullptr ? d->info : "";
		def.default_value = d->default_value != nullptr ? d->default_value : "";
		for (int i = 0; i < RETRO_NUM_CORE_OPTION_VALUES_MAX && d->values[i].value != nullptr; i++) {
			OptionValue v;
			v.value = d->values[i].value;
			v.label = d->values[i].label != nullptr ? d->values[i].label : d->values[i].value;
			def.values.push_back(v);
		}
		register_def(def);
	}
}

// libretro v0 variables: "Label; value1|value2|value3"
void register_v0_variable(const struct retro_variable *var) {
	if (var == nullptr || var->key == nullptr || var->value == nullptr) return;
	std::string raw = var->value;
	std::string label = var->key;
	std::string list = raw;
	size_t semi = raw.find(';');
	if (semi != std::string::npos) {
		label = trim(raw.substr(0, semi));
		list = raw.substr(semi + 1);
	}
	OptionDef def;
	def.key = var->key;
	def.label = label.empty() ? var->key : label;
	def.info = "";
	size_t start = 0;
	while (start <= list.size()) {
		size_t end = list.find('|', start);
		if (end == std::string::npos) end = list.size();
		std::string item = trim(list.substr(start, end - start));
		if (!item.empty()) {
			OptionValue v;
			v.value = item;
			v.label = item;
			def.values.push_back(v);
		}
		if (end == list.size()) break;
		start = end + 1;
	}
	def.default_value = def.values.empty() ? "" : def.values[0].value;
	register_def(def);
}

// ---- libretro callbacks ---------------------------------------------------

void core_log_cb(enum retro_log_level level, const char *fmt, ...) {
	(void)level;
	if (fmt == nullptr) return;
	char buf[1024];
	va_list args;
	va_start(args, fmt);
	std::vsnprintf(buf, sizeof(buf), fmt, args);
	va_end(args);
	log_line(std::string(buf));
}

void append_message(const std::string &text) {
	if (g_messages.size() >= MAX_LOG_LINES) {
		g_messages.erase(g_messages.begin(), g_messages.begin() + 200);
	}
	g_messages.push_back(text);
}

void video_refresh_cb(const void *data, unsigned width, unsigned height, size_t pitch) {
	if (data == nullptr || width == 0 || height == 0) {
		// Duplicate frame: counts as a presented frame for pacing.
		if (g_frame_w > 0 && g_frame_h > 0) {
			g_frames_presented++;
		}
		return;
	}
	if (width > MAX_FRAME_WIDTH || height > MAX_FRAME_HEIGHT) {
		if (!g_frame_too_large_logged) {
			g_frame_too_large_logged = true;
			log_line("FRAME TOO LARGE " + std::to_string(width) + "x" + std::to_string(height) + "; skipping");
		}
		return;
	}
	if (width > g_frame_cap_w || height > g_frame_cap_h) {
		unsigned new_w = std::max(g_frame_cap_w, width);
		unsigned new_h = std::max(g_frame_cap_h, height);
		g_frame_cap_w = new_w;
		g_frame_cap_h = new_h;
		g_frame.resize(static_cast<size_t>(new_w) * new_h * 4);
	}
	const size_t px = (g_pixel_format == RETRO_PIXEL_FORMAT_XRGB8888 || g_pixel_format == RETRO_PIXEL_FORMAT_XRGB2101010) ? 4 : 2;
	const unsigned usable_w = static_cast<unsigned>(std::min<size_t>(width, pitch / px));
	const uint8_t *src = static_cast<const uint8_t *>(data);
	uint8_t *dst = g_frame.data();
	for (unsigned y = 0; y < height; y++) {
		const uint8_t *srow = src + static_cast<size_t>(y) * pitch;
		uint8_t *drow = dst + static_cast<size_t>(y) * width * 4;
		if (g_pixel_format == RETRO_PIXEL_FORMAT_XRGB8888) {
			for (unsigned x = 0; x < usable_w; x++) {
				uint32_t v = 0;
				std::memcpy(&v, srow + static_cast<size_t>(x) * 4, 4);
				drow[x * 4 + 0] = static_cast<uint8_t>((v >> 16) & 0xFF);
				drow[x * 4 + 1] = static_cast<uint8_t>((v >> 8) & 0xFF);
				drow[x * 4 + 2] = static_cast<uint8_t>(v & 0xFF);
				drow[x * 4 + 3] = 255;
			}
		} else if (g_pixel_format == RETRO_PIXEL_FORMAT_XRGB2101010) {
			for (unsigned x = 0; x < usable_w; x++) {
				uint32_t v = 0;
				std::memcpy(&v, srow + static_cast<size_t>(x) * 4, 4);
				drow[x * 4 + 0] = static_cast<uint8_t>(((v >> 20) & 0x3FF) * 255 / 1023);
				drow[x * 4 + 1] = static_cast<uint8_t>(((v >> 10) & 0x3FF) * 255 / 1023);
				drow[x * 4 + 2] = static_cast<uint8_t>((v & 0x3FF) * 255 / 1023);
				drow[x * 4 + 3] = 255;
			}
		} else if (g_pixel_format == RETRO_PIXEL_FORMAT_RGB565) {
			for (unsigned x = 0; x < usable_w; x++) {
				uint16_t v = 0;
				std::memcpy(&v, srow + static_cast<size_t>(x) * 2, 2);
				drow[x * 4 + 0] = static_cast<uint8_t>(((v >> 11) & 0x1F) * 255 / 31);
				drow[x * 4 + 1] = static_cast<uint8_t>(((v >> 5) & 0x3F) * 255 / 63);
				drow[x * 4 + 2] = static_cast<uint8_t>((v & 0x1F) * 255 / 31);
				drow[x * 4 + 3] = 255;
			}
		} else {
			for (unsigned x = 0; x < usable_w; x++) {
				uint16_t v = 0;
				std::memcpy(&v, srow + static_cast<size_t>(x) * 2, 2);
				drow[x * 4 + 0] = static_cast<uint8_t>(((v >> 10) & 0x1F) * 255 / 31);
				drow[x * 4 + 1] = static_cast<uint8_t>(((v >> 5) & 0x1F) * 255 / 31);
				drow[x * 4 + 2] = static_cast<uint8_t>((v & 0x1F) * 255 / 31);
				drow[x * 4 + 3] = 255;
			}
		}
		for (unsigned x = usable_w; x < width; x++) {
			drow[x * 4 + 0] = 0;
			drow[x * 4 + 1] = 0;
			drow[x * 4 + 2] = 0;
			drow[x * 4 + 3] = 255;
		}
	}
	g_frame_w = width;
	g_frame_h = height;
	g_frame_serial++;
	g_frames_presented++;
}

void append_audio(const int16_t *data, size_t frames) {
	if (data == nullptr || frames == 0) return;
	size_t avail = g_audio_cap_frames - g_audio_frames;
	size_t take = frames < avail ? frames : avail;
	if (take > 0) {
		g_audio.insert(g_audio.end(), data, data + take * 2);
		g_audio_frames += take;
		g_audio_pushed += static_cast<unsigned>(take);
	}
	if (frames > take) {
		g_audio_dropped += static_cast<unsigned>(frames - take);
	}
}

void audio_sample_cb(int16_t left, int16_t right) {
	int16_t pair[2] = { left, right };
	append_audio(pair, 1);
}

size_t audio_sample_batch_cb(const int16_t *data, size_t frames) {
	append_audio(data, frames);
	return frames;
}

void input_poll_cb(void) {}

int16_t input_state_cb(unsigned port, unsigned device, unsigned index, unsigned id) {
	if (port >= static_cast<unsigned>(MAX_PORTS)) return 0;
	if (device == RETRO_DEVICE_JOYPAD) {
		if (id == RETRO_DEVICE_ID_JOYPAD_MASK) {
			return static_cast<int16_t>(g_buttons[port]);
		}
		if (id < 16) {
			return (g_buttons[port] & (1u << id)) != 0 ? 1 : 0;
		}
		return 0;
	}
	if (device == RETRO_DEVICE_ANALOG) {
		if (index < 2 && id < 2) {
			return g_axes[port][index][id];
		}
		return 0;
	}
	return 0;
}

void update_audio_capacity() {
	double sr = g_av_info.timing.sample_rate;
	if (!(sr > 0.0)) sr = 48000.0;
	size_t cap = static_cast<size_t>(sr * 2.0);
	if (cap < 32000) cap = 32000;
	if (cap > 384000) cap = 384000;
	if (cap != g_audio_cap_frames || g_audio.capacity() < cap * 2) {
		g_audio_cap_frames = cap;
		g_audio.assign(cap * 2, 0);
		g_audio.clear();
		g_audio_frames = 0;
	}
}

void update_frame_capacity(unsigned max_w, unsigned max_h) {
	unsigned w = max_w > 0 ? max_w : 1024;
	unsigned h = max_h > 0 ? max_h : 512;
	if (w < 1024) w = 1024;
	if (h < 512) h = 512;
	if (w > MAX_FRAME_WIDTH) w = MAX_FRAME_WIDTH;
	if (h > MAX_FRAME_HEIGHT) h = MAX_FRAME_HEIGHT;
	if (w > g_frame_cap_w || h > g_frame_cap_h || g_frame.empty()) {
		g_frame_cap_w = std::max(g_frame_cap_w, w);
		g_frame_cap_h = std::max(g_frame_cap_h, h);
		g_frame.assign(static_cast<size_t>(g_frame_cap_w) * g_frame_cap_h * 4, 0);
	}
}

bool env_cb(unsigned p_cmd, void *p_data) {
	// Note: libretro enum values such as GET_INPUT_BITMASKS and
	// GET_TARGET_REFRESH_RATE already include RETRO_ENVIRONMENT_EXPERIMENTAL
	// in their constant, so switch on the raw command value.
	const unsigned cmd = p_cmd;
	switch (cmd) {
		case RETRO_ENVIRONMENT_GET_OVERSCAN: {
			if (p_data == nullptr) return false;
			*static_cast<bool *>(p_data) = false;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_CAN_DUPE: {
			if (p_data == nullptr) return false;
			*static_cast<bool *>(p_data) = true;
			return true;
		}
		case RETRO_ENVIRONMENT_SET_ROTATION: {
			if (p_data == nullptr) return false;
			const unsigned rot = *static_cast<const unsigned *>(p_data);
			return rot == 0;
		}
		case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT: {
			if (p_data == nullptr) return false;
			const enum retro_pixel_format fmt = *static_cast<const enum retro_pixel_format *>(p_data);
			switch (fmt) {
				case RETRO_PIXEL_FORMAT_0RGB1555:
				case RETRO_PIXEL_FORMAT_XRGB8888:
				case RETRO_PIXEL_FORMAT_RGB565:
				case RETRO_PIXEL_FORMAT_XRGB2101010:
					g_pixel_format = fmt;
					return true;
				default:
					return false;
			}
		}
		case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS: {
			return p_data != nullptr;
		}
		case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO: {
			return true;
		}
		case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY: {
			if (p_data == nullptr) return false;
			*static_cast<const char **>(p_data) = g_system_dir.c_str();
			return true;
		}
		case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY: {
			if (p_data == nullptr) return false;
			*static_cast<const char **>(p_data) = g_save_dir.c_str();
			return true;
		}
		case RETRO_ENVIRONMENT_GET_CONTENT_DIRECTORY: {
			if (p_data == nullptr) return false;
			*static_cast<const char **>(p_data) = g_content_dir.c_str();
			return true;
		}
		case RETRO_ENVIRONMENT_GET_LIBRETRO_PATH: {
			if (p_data == nullptr) return false;
			*static_cast<const char **>(p_data) = g_libretro_path.c_str();
			return true;
		}
		case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: {
			if (p_data == nullptr) return false;
			static_cast<struct retro_log_callback *>(p_data)->log = core_log_cb;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_LANGUAGE: {
			if (p_data == nullptr) return false;
			*static_cast<unsigned *>(p_data) = g_locale == "es_MX" ? RETRO_LANGUAGE_SPANISH : RETRO_LANGUAGE_ENGLISH;
			return true;
		}
		case RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL: {
			if (p_data == nullptr) return false;
			g_performance_level = *static_cast<const int *>(p_data);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME: {
			if (p_data == nullptr) return false;
			g_support_no_game = *static_cast<const bool *>(p_data);
			return true;
		}
		case RETRO_ENVIRONMENT_GET_VARIABLE: {
			auto *var = static_cast<struct retro_variable *>(p_data);
			if (var == nullptr || var->key == nullptr) return false;
			auto it = g_options.find(var->key);
			if (it == g_options.end()) {
				var->value = nullptr;
				return false;
			}
			var->value = it->second.c_str();
			return true;
		}
		case RETRO_ENVIRONMENT_SET_VARIABLES: {
			const auto *vars = static_cast<const struct retro_variable *>(p_data);
			if (vars == nullptr) return false;
			for (const struct retro_variable *var = vars; var->key != nullptr; var++) {
				if (find_def(var->key) == nullptr) {
					register_v0_variable(var);
				}
			}
			return true;
		}
		case RETRO_ENVIRONMENT_SET_VARIABLE: {
			const auto *var = static_cast<const struct retro_variable *>(p_data);
			if (var == nullptr || var->key == nullptr) return false;
			if (find_def(var->key) == nullptr) {
				register_v0_variable(var);
			}
			return true;
		}
		case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE: {
			if (p_data == nullptr) return false;
			*static_cast<bool *>(p_data) = g_options_updated;
			g_options_updated = false;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION: {
			if (p_data == nullptr) return false;
			*static_cast<unsigned *>(p_data) = 2;
			return true;
		}
		case RETRO_ENVIRONMENT_SET_CORE_OPTIONS: {
			register_definitions_v1(static_cast<const struct retro_core_option_definition *>(p_data));
			return true;
		}
		case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL: {
			const auto *intl = static_cast<const struct retro_core_options_intl *>(p_data);
			if (intl == nullptr) return false;
			register_definitions_v1(intl->us);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2: {
			register_definitions_v2(static_cast<const struct retro_core_options_v2 *>(p_data));
			return true;
		}
		case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL: {
			const auto *intl = static_cast<const struct retro_core_options_v2_intl *>(p_data);
			if (intl == nullptr) return false;
			register_definitions_v2(intl->us);
			return true;
		}
		case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS: {
			if (p_data == nullptr) return false;
			*static_cast<bool *>(p_data) = true;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_INPUT_MAX_USERS: {
			if (p_data == nullptr) return false;
			*static_cast<unsigned *>(p_data) = MAX_PORTS;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_TARGET_REFRESH_RATE: {
			if (p_data == nullptr) return false;
			float hz = g_target_refresh_rate;
			if (!(hz > 1.0f)) {
				hz = g_av_info.timing.fps > 1.0 ? static_cast<float>(g_av_info.timing.fps) : 60.0f;
			}
			*static_cast<float *>(p_data) = hz;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_FASTFORWARDING: {
			if (p_data == nullptr) return false;
			*static_cast<bool *>(p_data) = false;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE: {
			if (p_data == nullptr) return false;
			*static_cast<int *>(p_data) = 3; // video + audio
			return true;
		}
		case RETRO_ENVIRONMENT_SET_GEOMETRY: {
			if (p_data == nullptr) return false;
			g_av_info.geometry = *static_cast<const struct retro_game_geometry *>(p_data);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
			if (p_data == nullptr) return false;
			g_av_info = *static_cast<const struct retro_system_av_info *>(p_data);
			update_audio_capacity();
			update_frame_capacity(g_av_info.geometry.max_width, g_av_info.geometry.max_height);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_HW_RENDER: {
			g_last_error = "hardware render is not supported on web";
			log_line("ERROR: core requested hardware rendering (SET_HW_RENDER) - unsupported on web");
			return false;
		}
		case RETRO_ENVIRONMENT_GET_MESSAGE_INTERFACE_VERSION: {
			if (p_data == nullptr) return false;
			*static_cast<unsigned *>(p_data) = 0;
			return true;
		}
		case RETRO_ENVIRONMENT_SET_MESSAGE: {
			const auto *message = static_cast<const struct retro_message *>(p_data);
			if (message == nullptr || message->msg == nullptr) return false;
			append_message(message->msg);
			return true;
		}
		case RETRO_ENVIRONMENT_SET_MESSAGE_EXT: {
			const auto *message = static_cast<const struct retro_message_ext *>(p_data);
			if (message == nullptr || message->msg == nullptr) return false;
			append_message(message->msg);
			return true;
		}
		case RETRO_ENVIRONMENT_GET_SAVESTATE_CONTEXT: {
			if (p_data == nullptr) return false;
			*static_cast<int *>(p_data) = RETRO_SAVESTATE_CONTEXT_NORMAL;
			return true;
		}
		case RETRO_ENVIRONMENT_GET_JIT_CAPABLE: {
			if (p_data == nullptr) return false;
			*static_cast<bool *>(p_data) = false; // WebAssembly has no JIT
			return true;
		}
		case RETRO_ENVIRONMENT_SHUTDOWN: {
			g_shutdown_requested = true;
			return true;
		}
		default: {
			log_unsupported(p_cmd);
			return false;
		}
	}
}

// ---- exports --------------------------------------------------------------

} // namespace

extern "C" {

MIMI_EXPORT int mimi_core_init(void) {
	if (g_inited) return 1;
	ensure_dirs();
	std::memset(g_buttons, 0, sizeof(g_buttons));
	std::memset(g_axes, 0, sizeof(g_axes));
	g_shutdown_requested = false;
	g_last_error.clear();
	retro_set_environment(env_cb);
	retro_init();
	g_inited = true;
	retro_set_video_refresh(video_refresh_cb);
	retro_set_audio_sample(audio_sample_cb);
	retro_set_audio_sample_batch(audio_sample_batch_cb);
	retro_set_input_poll(input_poll_cb);
	retro_set_input_state(input_state_cb);
	std::memset(&g_sys_info, 0, sizeof(g_sys_info));
	retro_get_system_info(&g_sys_info);
	log_line(std::string("core: ") + current_core_name() + " " + (g_sys_info.library_version != nullptr ? g_sys_info.library_version : ""));
	// Rename env warnings logged before the system info was known.
	const std::string suffix = " core=unknown";
	const std::string replacement = std::string(" core=") + current_core_name();
	for (size_t i = 0; i < g_logs.size(); i++) {
		if (g_logs[i].size() > suffix.size() && g_logs[i].compare(g_logs[i].size() - suffix.size(), suffix.size(), suffix) == 0) {
			g_logs[i] = g_logs[i].substr(0, g_logs[i].size() - suffix.size()) + replacement;
		}
	}
	return 1;
}

MIMI_EXPORT void mimi_core_deinit(void) {
	if (g_loaded) {
		retro_unload_game();
		g_loaded = false;
	}
	if (g_inited) {
		retro_deinit();
		g_inited = false;
	}
}

MIMI_EXPORT int mimi_core_load_rom(const uint8_t *data, size_t size, const char *ext) {
	if (!g_inited) {
		g_last_error = "mimi_core_init was not called";
		return 0;
	}
	if (g_loaded) {
		g_last_error = "a game is already loaded";
		return 0;
	}
	if (data == nullptr || size == 0) {
		g_last_error = "empty rom data";
		return 0;
	}
	g_last_error.clear();
	ensure_dirs();
	const std::string ext_s = sanitize_ext(ext);
	const std::string path = "/user/game" + (ext_s.empty() ? std::string() : "." + ext_s);
	FILE *f = std::fopen(path.c_str(), "wb");
	if (f == nullptr) {
		g_last_error = "cannot write rom to MEMFS";
		return 0;
	}
	const size_t written = std::fwrite(data, 1, size, f);
	std::fclose(f);
	if (written != size) {
		g_last_error = "short rom write to MEMFS";
		return 0;
	}
	retro_game_info info{};
	info.path = path.c_str();
	if (g_sys_info.need_fullpath) {
		info.data = nullptr;
		info.size = 0;
	} else {
		info.data = data;
		info.size = size;
	}
	info.meta = nullptr;
	if (!retro_load_game(&info)) {
		g_last_error = "retro_load_game failed";
		log_line("ERROR: retro_load_game failed for " + std::string(current_core_name()));
		return 0;
	}
	g_loaded = true;
	for (unsigned port = 0; port < static_cast<unsigned>(MAX_PORTS); port++) {
		retro_set_controller_port_device(port, RETRO_DEVICE_JOYPAD);
	}
	std::memset(&g_av_info, 0, sizeof(g_av_info));
	retro_get_system_av_info(&g_av_info);
	update_frame_capacity(g_av_info.geometry.max_width, g_av_info.geometry.max_height);
	g_frame_w = 0;
	g_frame_h = 0;
	g_frame_serial = 0;
	g_frames_presented = 0;
	g_frame_too_large_logged = false;
	g_audio.assign(g_audio_cap_frames * 2, 0);
	g_audio.clear();
	g_audio_frames = 0;
	g_audio_pushed = 0;
	g_audio_dropped = 0;
	update_audio_capacity();
	return 1;
}

MIMI_EXPORT void mimi_core_run(void) {
	if (!g_loaded) return;
	retro_run();
}

MIMI_EXPORT void mimi_core_reset(void) {
	if (!g_loaded) return;
	retro_reset();
}

// Removes every active cheat from the core (libretro retro_cheat_reset).
MIMI_EXPORT void mimi_core_cheat_reset(void) {
	if (!g_loaded) return;
	retro_cheat_reset();
}

// Enables one cheat (libretro retro_cheat_set). Callers reset first and then
// set each enabled code in order (index 0..N-1); codes are UTF-8 text.
MIMI_EXPORT void mimi_core_cheat_set(int index, int enabled, const char *code) {
	if (!g_loaded || code == nullptr || code[0] == '\0') return;
	const unsigned slot = index < 0 ? 0u : static_cast<unsigned>(index);
	retro_cheat_set(slot, enabled != 0, code);
}

MIMI_EXPORT void mimi_core_set_language(const char *locale) {
	g_locale = locale != nullptr ? locale : "en";
}

MIMI_EXPORT void mimi_core_set_target_refresh_rate(float hz) {
	g_target_refresh_rate = hz;
}

MIMI_EXPORT void mimi_core_set_button(int port, int button, int pressed) {
	if (port < 0 || port >= MAX_PORTS) return;
	if (button < 0 || button > 15) return;
	const uint16_t bit = static_cast<uint16_t>(1u << button);
	if (pressed) {
		g_buttons[port] |= bit;
	} else {
		g_buttons[port] &= static_cast<uint16_t>(~bit);
	}
}

MIMI_EXPORT void mimi_core_set_axis(int port, int stick, int axis, int value) {
	if (port < 0 || port >= MAX_PORTS) return;
	if (stick < 0 || stick > 1 || axis < 0 || axis > 1) return;
	if (value < -32768) value = -32768;
	if (value > 32767) value = 32767;
	g_axes[port][stick][axis] = static_cast<int16_t>(value);
}

MIMI_EXPORT void mimi_core_clear_input(void) {
	std::memset(g_buttons, 0, sizeof(g_buttons));
	std::memset(g_axes, 0, sizeof(g_axes));
}

MIMI_EXPORT void mimi_core_set_option(const char *key, const char *value) {
	if (key == nullptr) return;
	const std::string k = key;
	const std::string v = value != nullptr ? value : "";
	g_overrides[k] = v;
	g_options[k] = v;
	g_options_updated = true;
}

MIMI_EXPORT const char *mimi_core_get_option(const char *key) {
	if (key == nullptr) return nullptr;
	auto it = g_options.find(key);
	if (it == g_options.end()) return nullptr;
	return it->second.c_str();
}

MIMI_EXPORT void mimi_core_notify_options_changed(void) {
	g_options_updated = true;
}

MIMI_EXPORT const char *mimi_core_get_options_json(void) {
	g_scratch_json = "[";
	for (size_t i = 0; i < g_defs.size(); i++) {
		const OptionDef &def = g_defs[i];
		if (i > 0) g_scratch_json += ",";
		g_scratch_json += "{\"key\":\"" + json_escape(def.key) + "\"";
		g_scratch_json += ",\"label\":\"" + json_escape(def.label) + "\"";
		g_scratch_json += ",\"info\":\"" + json_escape(def.info) + "\"";
		g_scratch_json += ",\"category_key\":\"" + json_escape(def.category_key) + "\"";
		g_scratch_json += ",\"category_label\":\"" + json_escape(def.category_label) + "\"";
		g_scratch_json += ",\"default\":\"" + json_escape(def.default_value) + "\"";
		g_scratch_json += ",\"values\":[";
		for (size_t j = 0; j < def.values.size(); j++) {
			if (j > 0) g_scratch_json += ",";
			g_scratch_json += "{\"value\":\"" + json_escape(def.values[j].value) + "\",\"label\":\"" + json_escape(def.values[j].label) + "\"}";
		}
		g_scratch_json += "]}";
	}
	g_scratch_json += "]";
	return g_scratch_json.c_str();
}

MIMI_EXPORT const char *mimi_core_get_option_values_json(void) {
	g_scratch_json = "{";
	bool first = true;
	for (auto it = g_options.begin(); it != g_options.end(); ++it) {
		if (!first) g_scratch_json += ",";
		first = false;
		g_scratch_json += "\"" + json_escape(it->first) + "\":\"" + json_escape(it->second) + "\"";
	}
	g_scratch_json += "}";
	return g_scratch_json.c_str();
}

MIMI_EXPORT const char *mimi_core_get_info_json(void) {
	char buf[128];
	const double fps = g_av_info.timing.fps > 0.0 ? g_av_info.timing.fps : 60.0;
	const double sr = g_av_info.timing.sample_rate > 0.0 ? g_av_info.timing.sample_rate : 0.0;
	const double aspect = g_av_info.geometry.aspect_ratio > 0.0f
			? static_cast<double>(g_av_info.geometry.aspect_ratio)
			: (g_av_info.geometry.base_width > 0 && g_av_info.geometry.base_height > 0
					? static_cast<double>(g_av_info.geometry.base_width) / static_cast<double>(g_av_info.geometry.base_height)
					: 0.0);
	size_t state_size = 0;
	int sram_size = 0;
	int rtc_size = 0;
	if (g_loaded) {
		state_size = retro_serialize_size();
		sram_size = static_cast<int>(retro_get_memory_size(RETRO_MEMORY_SAVE_RAM));
		rtc_size = static_cast<int>(retro_get_memory_size(RETRO_MEMORY_RTC));
	}
	std::string j = "{";
	j += "\"systemName\":\"" + json_escape(g_sys_info.library_name != nullptr ? g_sys_info.library_name : "") + "\"";
	j += ",\"systemVersion\":\"" + json_escape(g_sys_info.library_version != nullptr ? g_sys_info.library_version : "") + "\"";
	j += ",\"validExtensions\":\"" + json_escape(g_sys_info.valid_extensions != nullptr ? g_sys_info.valid_extensions : "") + "\"";
	j += std::string(",\"needFullpath\":") + (g_sys_info.need_fullpath ? "true" : "false");
	j += std::string(",\"blockExtract\":") + (g_sys_info.block_extract ? "true" : "false");
	std::snprintf(buf, sizeof(buf), "%.4f", fps);
	j += std::string(",\"fps\":") + buf;
	std::snprintf(buf, sizeof(buf), "%.2f", sr);
	j += std::string(",\"sampleRate\":") + buf;
	j += ",\"baseWidth\":" + std::to_string(g_av_info.geometry.base_width);
	j += ",\"baseHeight\":" + std::to_string(g_av_info.geometry.base_height);
	j += ",\"maxWidth\":" + std::to_string(g_av_info.geometry.max_width);
	j += ",\"maxHeight\":" + std::to_string(g_av_info.geometry.max_height);
	std::snprintf(buf, sizeof(buf), "%.4f", aspect);
	j += std::string(",\"aspectRatio\":") + buf;
	j += ",\"pixelFormat\":" + std::to_string(static_cast<int>(g_pixel_format));
	j += std::string(",\"supportsSerialize\":") + ((g_loaded && state_size > 0) ? "true" : "false");
	j += std::string(",\"supportsSaveRam\":") + ((g_loaded && sram_size > 0) ? "true" : "false");
	j += std::string(",\"supportsRtc\":") + ((g_loaded && rtc_size > 0) ? "true" : "false");
	j += ",\"rtcSize\":" + std::to_string(g_loaded ? rtc_size : 0);
	j += ",\"lastError\":\"" + json_escape(g_last_error) + "\"";
	j += ",\"frameWidth\":" + std::to_string(g_frame_w);
	j += ",\"frameHeight\":" + std::to_string(g_frame_h);
	j += ",\"frameSerial\":" + std::to_string(g_frame_serial);
	j += ",\"framesPresented\":" + std::to_string(g_frames_presented);
	j += std::string(",\"loaded\":") + (g_loaded ? "true" : "false");
	j += "}";
	g_scratch_json = j;
	return g_scratch_json.c_str();
}

MIMI_EXPORT const char *mimi_core_take_log_json(void) {
	g_scratch_json = "{\"logs\":[";
	for (size_t i = 0; i < g_logs.size(); i++) {
		if (i > 0) g_scratch_json += ",";
		g_scratch_json += "\"" + json_escape(g_logs[i]) + "\"";
	}
	g_scratch_json += "],\"messages\":[";
	for (size_t i = 0; i < g_messages.size(); i++) {
		if (i > 0) g_scratch_json += ",";
		g_scratch_json += "\"" + json_escape(g_messages[i]) + "\"";
	}
	g_scratch_json += "]}";
	g_logs.clear();
	g_messages.clear();
	return g_scratch_json.c_str();
}

MIMI_EXPORT const uint8_t *mimi_core_frame_ptr(void) {
	return g_frame.empty() ? nullptr : g_frame.data();
}

MIMI_EXPORT int mimi_core_frame_width(void) {
	return static_cast<int>(g_frame_w);
}

MIMI_EXPORT int mimi_core_frame_height(void) {
	return static_cast<int>(g_frame_h);
}

MIMI_EXPORT unsigned mimi_core_frame_serial(void) {
	return g_frame_serial;
}

MIMI_EXPORT const int16_t *mimi_core_audio_ptr(void) {
	return g_audio.empty() ? nullptr : g_audio.data();
}

MIMI_EXPORT int mimi_core_audio_frames(void) {
	return static_cast<int>(g_audio_frames);
}

MIMI_EXPORT unsigned mimi_core_audio_pushed_frames(void) {
	return g_audio_pushed;
}

MIMI_EXPORT unsigned mimi_core_audio_dropped_frames(void) {
	return g_audio_dropped;
}

MIMI_EXPORT void mimi_core_audio_clear(void) {
	g_audio.clear();
	g_audio_frames = 0;
}

MIMI_EXPORT size_t mimi_core_serialize_size(void) {
	if (!g_loaded || !g_inited) return 0;
	return retro_serialize_size();
}

MIMI_EXPORT size_t mimi_core_serialize(uint8_t *buf, size_t cap) {
	if (!g_loaded || !g_inited || buf == nullptr) return 0;
	const size_t needed = retro_serialize_size();
	if (needed == 0 || cap < needed) return 0;
	if (!retro_serialize(buf, cap)) return 0;
	return needed;
}

MIMI_EXPORT int mimi_core_unserialize(const uint8_t *buf, size_t size) {
	if (!g_loaded || !g_inited || buf == nullptr || size == 0) return 0;
	return retro_unserialize(buf, size) ? 1 : 0;
}

MIMI_EXPORT int mimi_core_sram_size(void) {
	if (!g_loaded || !g_inited) return 0;
	return static_cast<int>(retro_get_memory_size(RETRO_MEMORY_SAVE_RAM));
}

MIMI_EXPORT size_t mimi_core_read_sram(uint8_t *buf, size_t cap) {
	if (!g_loaded || !g_inited || buf == nullptr) return 0;
	const size_t sz = retro_get_memory_size(RETRO_MEMORY_SAVE_RAM);
	void *data = retro_get_memory_data(RETRO_MEMORY_SAVE_RAM);
	if (data == nullptr || sz == 0) return 0;
	const size_t n = sz < cap ? sz : cap;
	std::memcpy(buf, data, n);
	return n;
}

MIMI_EXPORT size_t mimi_core_write_sram(const uint8_t *buf, size_t size) {
	if (!g_loaded || !g_inited || buf == nullptr) return 0;
	const size_t sz = retro_get_memory_size(RETRO_MEMORY_SAVE_RAM);
	void *data = retro_get_memory_data(RETRO_MEMORY_SAVE_RAM);
	if (data == nullptr || sz == 0 || size > sz) return 0;
	std::memcpy(data, buf, size);
	return size;
}

MIMI_EXPORT int mimi_core_rtc_size(void) {
	if (!g_loaded || !g_inited) return 0;
	return static_cast<int>(retro_get_memory_size(RETRO_MEMORY_RTC));
}

MIMI_EXPORT size_t mimi_core_read_rtc(uint8_t *buf, size_t cap) {
	if (!g_loaded || !g_inited || buf == nullptr) return 0;
	const size_t sz = retro_get_memory_size(RETRO_MEMORY_RTC);
	void *data = retro_get_memory_data(RETRO_MEMORY_RTC);
	if (data == nullptr || sz == 0) return 0;
	const size_t n = sz < cap ? sz : cap;
	std::memcpy(buf, data, n);
	return n;
}

MIMI_EXPORT size_t mimi_core_write_rtc(const uint8_t *buf, size_t size) {
	if (!g_loaded || !g_inited || buf == nullptr) return 0;
	const size_t sz = retro_get_memory_size(RETRO_MEMORY_RTC);
	void *data = retro_get_memory_data(RETRO_MEMORY_RTC);
	if (data == nullptr || sz == 0 || size > sz) return 0;
	std::memcpy(data, buf, size);
	return size;
}

} // extern "C"
