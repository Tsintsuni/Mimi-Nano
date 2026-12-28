extends RefCounted

## Pure photosensitivity envelope. Consumes the native per-frame flash metric
## (mean linear luma, fraction of screen brightening sharply, fraction gaining
## saturated red energy) and emits an exposure factor for flash_guard.gdshader.
## It limits sudden large-area luminance rises and saturated red flashes,
## holds briefly, then releases slowly so the guard itself never flashes.
## This is a mitigation, not a medical guarantee; localized flicker is outside
## its target.

const MODES: Array[String] = ["off", "standard", "strong"]
const SETTINGS := {
	"standard": {
		"max_step": 0.03,
		"min_gain": 0.25,
		"area_threshold": 0.08,
		"hold_frames": 10,
		"release": 0.03,
		"red_dim": 0.60,
	},
	"strong": {
		"max_step": 0.012,
		"min_gain": 0.10,
		"area_threshold": 0.04,
		"hold_frames": 20,
		"release": 0.02,
		"red_dim": 0.85,
	},
}

var _gain := 1.0
var _hold := 0
var _last_frame := -1
var _prev_raw := -1.0
var _prev_out_luma := -1.0
var _mode := "standard"


static func sanitize_mode(raw: Variant) -> String:
	var mode := str(raw) if raw != null else "standard"
	return mode if mode in MODES else "standard"


static func sanitize_per_game_mode(raw: Variant) -> String:
	var mode := str(raw) if raw != null else "inherit"
	return mode if mode in ["inherit", "off", "standard", "strong"] else "inherit"


func reset() -> void:
	_gain = 1.0
	_hold = 0
	_last_frame = -1
	_prev_raw = -1.0
	_prev_out_luma = -1.0


func get_gain() -> float:
	return _gain


func get_hold() -> int:
	return _hold


## Consumes one metric dictionary. Duplicate frames (same `frame`) keep the
## current exposure unchanged so pauses do not slowly brighten the image.
func on_metric(metric: Dictionary, mode: String = "standard") -> float:
	_mode = sanitize_mode(mode)
	if _mode == "off":
		reset()
		return 1.0
	var frame := int(metric.get("frame", -1))
	if frame < 0:
		return _gain
	if frame == _last_frame:
		return _gain
	var raw := clampf(float(metric.get("mean_luma", 0.0)), 0.0, 1.0)
	var bright_area := clampf(float(metric.get("bright_area", 0.0)), 0.0, 1.0)
	var red_area := clampf(float(metric.get("red_area", 0.0)), 0.0, 1.0)
	if frame < _last_frame or _last_frame < 0 or _prev_raw < 0.0:
		_last_frame = frame
		_prev_raw = raw
		_prev_out_luma = raw * _gain
		return _gain
	_last_frame = frame
	var cfg: Dictionary = SETTINGS[_mode]
	var max_step := float(cfg["max_step"])
	var min_gain := float(cfg["min_gain"])
	var area_threshold := float(cfg["area_threshold"])
	var hold_frames := int(cfg["hold_frames"])
	var release := float(cfg["release"])
	var red_dim := float(cfg["red_dim"])
	var triggered := bright_area >= area_threshold or red_area >= area_threshold or raw - _prev_raw > max_step
	if triggered:
		var allowed := clampf(_prev_out_luma + max_step, 0.0, 1.0)
		var desired := 1.0
		if raw > 0.0005:
			desired = clampf(allowed / raw, min_gain, 1.0)
		if red_area >= area_threshold:
			desired = minf(desired, clampf(1.0 - red_area * red_dim, min_gain, 1.0))
		_gain = minf(_gain, desired)
		_hold = hold_frames
	elif _hold > 0:
		_hold -= 1
	else:
		# Limit the release step so output luminance rises by at most max_step.
		var safe_release := minf(release, max_step / maxf(raw, 0.001))
		_gain = minf(1.0, _gain + safe_release)
	_prev_raw = raw
	_prev_out_luma = raw * _gain
	return _gain


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"gain": _gain,
		"hold": _hold,
		"last_frame": _last_frame,
		"prev_raw": _prev_raw,
		"prev_out_luma": _prev_out_luma,
		"mode": _mode,
	}
