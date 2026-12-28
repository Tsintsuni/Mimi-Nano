class_name ControllerBindings
extends RefCounted

## Pure controller-profile logic: canonical button bindings, validation,
## conflicts and display glyphs. No nodes, safe for headless tests.
## Bindings are dictionaries persisted in Config.controller_bindings:
##   { "type": "button", "button": int }
##   { "type": "axis", "axis": int, "value": -1|1 }

const CoreCatalog = preload("res://src/core/core_catalog.gd")

const PROFILE_DEFAULT := "default"

## Canonical profile action -> every InputMap action it drives. Menu and
## gameplay actions share physical A/B; Start pauses menus and starts games.
const ACTIONS: Array[String] = [
	"up", "down", "left", "right", "a", "b", "x", "y",
	"l", "r", "l2", "r2", "l3", "r3", "select", "start",
	"fast_forward", "rewind",
]
const ACTION_TARGETS := {
	"up": ["mimi_up"],
	"down": ["mimi_down"],
	"left": ["mimi_left"],
	"right": ["mimi_right"],
	"a": ["mimi_a", "mimi_accept"],
	"b": ["mimi_b", "mimi_back"],
	"x": ["mimi_x"],
	"y": ["mimi_y"],
	"l": ["mimi_l"],
	"r": ["mimi_r"],
	"l2": ["mimi_l2"],
	"r2": ["mimi_r2"],
	"l3": ["mimi_l3"],
	"r3": ["mimi_r3"],
	"select": ["mimi_select"],
	"start": ["mimi_menu"],
	"fast_forward": ["mimi_fast_forward"],
	"rewind": ["mimi_rewind"],
}
const ACTION_LABEL_KEYS := {
	"up": "controls.action_up",
	"down": "controls.action_down",
	"left": "controls.action_left",
	"right": "controls.action_right",
	"a": "controls.action_a",
	"b": "controls.action_b",
	"x": "controls.action_x",
	"y": "controls.action_y",
	"l": "controls.action_l",
	"r": "controls.action_r",
	"l2": "controls.action_l2",
	"r2": "controls.action_r2",
	"l3": "controls.action_l3",
	"r3": "controls.action_r3",
	"select": "controls.action_select",
	"start": "controls.action_start",
	"fast_forward": "controls.action_fast_forward",
	"rewind": "controls.action_rewind",
}

const MAX_BUTTON := 22
const MAX_AXIS := 9
const MAX_BINDINGS_PER_ACTION := 4


static func button_binding(button: int) -> Dictionary:
	return { "type": "button", "button": button }


static func axis_binding(axis: int, value: int) -> Dictionary:
	return { "type": "axis", "axis": axis, "value": 1 if value >= 0 else -1 }


## Core profile keys are the catalogue bases from the single core manifest.
static func core_profiles() -> Array[String]:
	return CoreCatalog.core_profile_names()


## Profile key for a core path (or base name): the core base when catalogued,
## otherwise DEFAULT so unrecognised cores keep safe menu bindings.
static func profile_for_core(core_path: String) -> String:
	var base := core_path.get_file().get_basename()
	return base if CoreCatalog.has_core(base) else PROFILE_DEFAULT


static func default_bindings() -> Dictionary:
	var bindings := {
		"up": [button_binding(JOY_BUTTON_DPAD_UP), axis_binding(JOY_AXIS_LEFT_Y, -1)],
		"down": [button_binding(JOY_BUTTON_DPAD_DOWN), axis_binding(JOY_AXIS_LEFT_Y, 1)],
		"left": [button_binding(JOY_BUTTON_DPAD_LEFT), axis_binding(JOY_AXIS_LEFT_X, -1)],
		"right": [button_binding(JOY_BUTTON_DPAD_RIGHT), axis_binding(JOY_AXIS_LEFT_X, 1)],
		"a": [button_binding(JOY_BUTTON_A)],
		"b": [button_binding(JOY_BUTTON_B)],
		"x": [button_binding(JOY_BUTTON_X)],
		"y": [button_binding(JOY_BUTTON_Y)],
		"l": [button_binding(JOY_BUTTON_LEFT_SHOULDER)],
		"r": [button_binding(JOY_BUTTON_RIGHT_SHOULDER)],
		"l2": [axis_binding(JOY_AXIS_TRIGGER_LEFT, 1)],
		"r2": [axis_binding(JOY_AXIS_TRIGGER_RIGHT, 1)],
		"l3": [button_binding(JOY_BUTTON_LEFT_STICK)],
		"r3": [button_binding(JOY_BUTTON_RIGHT_STICK)],
		"select": [button_binding(JOY_BUTTON_BACK)],
		"start": [button_binding(JOY_BUTTON_START)],
		# Frontend hotkeys start unbound on controllers; keyboard F/R always work
		# and players may assign buttons here without affecting core gameplay.
		"fast_forward": [],
		"rewind": [],
	}
	return bindings


static func binding_key(binding: Dictionary) -> String:
	if not is_valid_binding(binding):
		return ""
	if str(binding.get("type", "")) == "button":
		return "button:%d" % int(binding["button"])
	return "axis:%d:%d" % [int(binding["axis"]), int(binding["value"])]


static func is_valid_binding(raw: Variant) -> bool:
	if not raw is Dictionary:
		return false
	var binding: Dictionary = raw
	var kind := str(binding.get("type", ""))
	if kind == "button":
		return binding.has("button") and int(binding["button"]) >= 0 and int(binding["button"]) <= MAX_BUTTON
	if kind == "axis":
		if not binding.has("axis") or not binding.has("value"):
			return false
		var axis := int(binding["axis"])
		var value := int(binding["value"])
		return axis >= 0 and axis <= MAX_AXIS and (value == -1 or value == 1)
	return false


static func sanitize_binding(raw: Variant) -> Dictionary:
	if not is_valid_binding(raw):
		return {}
	var binding: Dictionary = raw
	if str(binding.get("type", "")) == "button":
		return button_binding(int(binding["button"]))
	return axis_binding(int(binding["axis"]), int(binding["value"]))


static func sanitize_action_list(raw: Variant) -> Array:
	var result: Array = []
	if not raw is Array:
		return result
	var seen := {}
	for item: Variant in raw:
		var binding := sanitize_binding(item)
		if binding.is_empty():
			continue
		var key := binding_key(binding)
		if seen.has(key):
			continue
		seen[key] = true
		result.append(binding)
		if result.size() >= MAX_BINDINGS_PER_ACTION:
			break
	return result


## Sanitizes stored profiles; unknown keys, profiles and invalid bindings are
## dropped. Missing actions fall back to the stock bindings.
static func sanitize_profiles(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var defaults := default_bindings()
	var out := {}
	for raw_name: Variant in raw:
		var profile_name := str(raw_name)
		if profile_name != PROFILE_DEFAULT and not CoreCatalog.has_core(profile_name):
			continue
		var raw_profile: Variant = raw[raw_name]
		if not raw_profile is Dictionary:
			continue
		var profile: Dictionary = raw_profile
		var built := {}
		var valid_keys := 0
		for action: String in ACTIONS:
			var has_explicit := profile.has(action) and profile[action] is Array
			var list := sanitize_action_list(profile.get(action, []))
			if has_explicit and (list.is_empty() == (profile[action] as Array).is_empty()):
				# An explicit empty array means "unbound"; it must survive
				# config round-trips instead of falling back to defaults.
				valid_keys += 1
			else:
				list = (defaults[action] as Array).duplicate(true)
			built[action] = list
		if valid_keys == 0:
			continue
		out[profile_name] = built
	return out


## Returns the action already using `candidate` in `bindings`, or "".
static func find_conflict(bindings: Dictionary, action: String, candidate: Dictionary) -> String:
	var key := binding_key(candidate)
	if key.is_empty():
		return ""
	for other: String in bindings:
		if other == action:
			continue
		for item: Variant in bindings[other]:
			if item is Dictionary and binding_key(item) == key:
				return other
	return ""


static func describe_binding(raw: Variant) -> String:
	var binding := sanitize_binding(raw)
	if binding.is_empty():
		return "?"
	if str(binding["type"]) == "button":
		return _button_glyph(int(binding["button"]))
	return _axis_glyph(int(binding["axis"]), int(binding["value"]))


static func describe_action_list(list: Variant) -> String:
	if not list is Array:
		return "?"
	var parts: PackedStringArray = []
	for item: Variant in list:
		var glyph := describe_binding(item)
		if not parts.has(glyph):
			parts.append(glyph)
	if parts.is_empty():
		return ""
	return " / ".join(parts)


static func first_glyph(list: Variant) -> String:
	if not list is Array:
		return "?"
	for item: Variant in list:
		var glyph := describe_binding(item)
		if glyph != "?":
			return glyph
	return ""


## DEFAULT drives menus, so it must keep a controller way to confirm, cancel
## and move. Core profiles only apply in-game and may clear every action.
static func can_unbind(profile_name: String, bindings: Dictionary, action: String) -> bool:
	if profile_name != PROFILE_DEFAULT:
		return true
	if action == "a" or action == "b":
		return false
	if action in ["up", "down", "left", "right"]:
		for direction: String in ["up", "down", "left", "right"]:
			if direction != action and not (bindings.get(direction, []) as Array).is_empty():
				return true
		return false
	return true


static func _button_glyph(button: int) -> String:
	match button:
		JOY_BUTTON_A: return "A"
		JOY_BUTTON_B: return "B"
		JOY_BUTTON_X: return "X"
		JOY_BUTTON_Y: return "Y"
		JOY_BUTTON_BACK: return "Select"
		JOY_BUTTON_GUIDE: return "Guide"
		JOY_BUTTON_START: return "Start"
		JOY_BUTTON_LEFT_STICK: return "L3"
		JOY_BUTTON_RIGHT_STICK: return "R3"
		JOY_BUTTON_LEFT_SHOULDER: return "L"
		JOY_BUTTON_RIGHT_SHOULDER: return "R"
		JOY_BUTTON_DPAD_UP: return "D-up"
		JOY_BUTTON_DPAD_DOWN: return "D-down"
		JOY_BUTTON_DPAD_LEFT: return "D-left"
		JOY_BUTTON_DPAD_RIGHT: return "D-right"
	return "Button %d" % button


static func _axis_glyph(axis: int, value: int) -> String:
	match axis:
		JOY_AXIS_LEFT_X: return "LS<" if value < 0 else "LS>"
		JOY_AXIS_LEFT_Y: return "LS^" if value < 0 else "LSv"
		JOY_AXIS_RIGHT_X: return "RS<" if value < 0 else "RS>"
		JOY_AXIS_RIGHT_Y: return "RS^" if value < 0 else "RSv"
		JOY_AXIS_TRIGGER_LEFT: return "L2" if value < 0 else "L2"
		JOY_AXIS_TRIGGER_RIGHT: return "R2" if value < 0 else "R2"
	return "AX %d%s" % [axis, "-" if value < 0 else "+"]
