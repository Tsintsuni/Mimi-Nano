extends Node

## Registers front-end input actions and applies controller binding profiles.
## DEFAULT drives menus; a system profile is activated while its game runs.
## Profiles are persisted through Config and keyboard bindings stay fixed so a
## bad controller layout can never lock the user out.

signal profile_changed(profile_name: String)
signal bindings_changed(profile_name: String)

const ControllerBindings = preload("res://src/ui/models/controller_bindings.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")

var active_profile := ControllerBindings.PROFILE_DEFAULT
var _profiles: Dictionary = {}


func _enter_tree() -> void:
	_register_actions()


func _ready() -> void:
	_profiles = ControllerBindings.sanitize_profiles(Config.get_controller_bindings())
	_apply_bindings(get_effective_bindings(active_profile))
	Config.changed.connect(_on_config_changed)


func _register_actions() -> void:
	_add_action("mimi_up", [JOY_BUTTON_DPAD_UP], [KEY_UP, KEY_W], [[JOY_AXIS_LEFT_Y, -1.0]])
	_add_action("mimi_down", [JOY_BUTTON_DPAD_DOWN], [KEY_DOWN, KEY_S], [[JOY_AXIS_LEFT_Y, 1.0]])
	_add_action("mimi_left", [JOY_BUTTON_DPAD_LEFT], [KEY_LEFT, KEY_A], [[JOY_AXIS_LEFT_X, -1.0]])
	_add_action("mimi_right", [JOY_BUTTON_DPAD_RIGHT], [KEY_RIGHT, KEY_D], [[JOY_AXIS_LEFT_X, 1.0]])

	_add_action("mimi_accept", [JOY_BUTTON_A], [KEY_ENTER, KEY_Z, KEY_SPACE])
	_add_action("mimi_back", [JOY_BUTTON_B], [KEY_ESCAPE, KEY_X, KEY_BACKSPACE])
	_add_action("mimi_menu", [JOY_BUTTON_START], [KEY_ESCAPE])
	_add_action("mimi_select", [JOY_BUTTON_BACK], [KEY_SHIFT])

	_add_action("mimi_a", [JOY_BUTTON_A], [KEY_Z])
	_add_action("mimi_b", [JOY_BUTTON_B], [KEY_X])
	_add_action("mimi_x", [JOY_BUTTON_X], [KEY_C])
	_add_action("mimi_y", [JOY_BUTTON_Y], [KEY_V])
	_add_action("mimi_l", [JOY_BUTTON_LEFT_SHOULDER], [KEY_Q])
	_add_action("mimi_r", [JOY_BUTTON_RIGHT_SHOULDER], [KEY_E])
	_add_action("mimi_l2", [], [], [[JOY_AXIS_TRIGGER_LEFT, 1.0]])
	_add_action("mimi_r2", [], [], [[JOY_AXIS_TRIGGER_RIGHT, 1.0]])
	_add_action("mimi_l3", [JOY_BUTTON_LEFT_STICK], [])
	_add_action("mimi_r3", [JOY_BUTTON_RIGHT_STICK], [])
	_add_action("mimi_fast_forward", [], [KEY_F], [[JOY_AXIS_TRIGGER_RIGHT, 1.0]])
	_add_action("mimi_rewind", [], [KEY_R], [])


func _add_action(action: StringName, joy_buttons: Array = [], keys: Array = [], joy_axes: Array = []) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	for button: int in joy_buttons:
		var event := InputEventJoypadButton.new()
		event.device = -1 # any device
		event.button_index = button
		if not InputMap.action_has_event(action, event):
			InputMap.action_add_event(action, event)
	for key: int in keys:
		var event := InputEventKey.new()
		event.physical_keycode = key
		if not InputMap.action_has_event(action, event):
			InputMap.action_add_event(action, event)
	for axis_spec: Array in joy_axes:
		var event := InputEventJoypadMotion.new()
		event.device = -1
		event.axis = axis_spec[0]
		event.axis_value = axis_spec[1]
		if not InputMap.action_has_event(action, event):
			InputMap.action_add_event(action, event)


func _on_config_changed(key: String) -> void:
	if key != "controller_bindings":
		return
	_profiles = ControllerBindings.sanitize_profiles(Config.get_controller_bindings())
	_apply_bindings(get_effective_bindings(active_profile))
	bindings_changed.emit(active_profile)


# --- Profiles ---------------------------------------------------------------

func get_profile_names() -> Array[String]:
	var names: Array[String] = [ControllerBindings.PROFILE_DEFAULT]
	names.append_array(ControllerBindings.core_profiles())
	return names


func has_custom_profile(profile_name: String) -> bool:
	return _profiles.has(profile_name)


## True when a system has no custom layout and follows the DEFAULT profile.
func uses_default_profile(profile_name: String) -> bool:
	return profile_name != ControllerBindings.PROFILE_DEFAULT and not _profiles.has(profile_name)


## Effective bindings for a profile: custom copy if present, otherwise the
## DEFAULT profile (which itself falls back to stock defaults).
func get_effective_bindings(profile_name: String) -> Dictionary:
	var key := profile_name
	if key != ControllerBindings.PROFILE_DEFAULT and not CoreCatalog.has_core(key):
		key = ControllerBindings.PROFILE_DEFAULT
	if _profiles.has(key):
		return (_profiles[key] as Dictionary).duplicate(true)
	if _profiles.has(ControllerBindings.PROFILE_DEFAULT):
		return (_profiles[ControllerBindings.PROFILE_DEFAULT] as Dictionary).duplicate(true)
	return ControllerBindings.default_bindings()


func get_action_bindings(profile_name: String, action: String) -> Array:
	var bindings := get_effective_bindings(profile_name)
	return (bindings.get(action, []) as Array).duplicate(true)


## Checks only keyboard events registered on an InputMap action, ignoring
## controller events so gameplay input can be routed per physical joypad.
func is_keyboard_action_pressed(action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	for event: InputEvent in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
			if code != 0 and Input.is_key_pressed(code):
				return true
	return false


func get_active_bindings() -> Dictionary:
	return get_effective_bindings(active_profile)


func get_action_glyph(input_action: String) -> String:
	var bindings := get_effective_bindings(active_profile)
	var canonical := _canonical_for(input_action)
	return ControllerBindings.first_glyph(bindings.get(canonical, []))


func _canonical_for(input_action: String) -> String:
	if input_action in ControllerBindings.ACTIONS:
		return input_action
	if input_action == "mimi_accept" or input_action == "ui_accept":
		return "a"
	if input_action == "mimi_back" or input_action == "ui_cancel":
		return "b"
	if input_action == "ui_up":
		return "up"
	if input_action == "ui_down":
		return "down"
	if input_action == "ui_left":
		return "left"
	if input_action == "ui_right":
		return "right"
	for action: String in ControllerBindings.ACTIONS:
		if input_action in ControllerBindings.ACTION_TARGETS[action]:
			return action
	return input_action


func get_action_description(profile_name: String, action: String) -> String:
	var bindings := get_effective_bindings(profile_name)
	return ControllerBindings.describe_action_list(bindings.get(action, []))


## Replaces an action's binding with a single captured event, rejecting
## duplicates used by another action in the same profile.
func bind_action(profile_name: String, action: String, binding: Variant) -> Dictionary:
	if not action in ControllerBindings.ACTIONS or (profile_name != ControllerBindings.PROFILE_DEFAULT and not CoreCatalog.has_core(profile_name)):
		return { "ok": false, "error": "invalid" }
	var candidate := ControllerBindings.sanitize_binding(binding)
	if candidate.is_empty():
		return { "ok": false, "error": "invalid" }
	var current := get_effective_bindings(profile_name)
	var conflict := ControllerBindings.find_conflict(current, action, candidate)
	if not conflict.is_empty():
		return {
			"ok": false,
			"error": "duplicate",
			"conflict": conflict,
			"glyph": ControllerBindings.describe_binding(candidate),
		}
	current[action] = [candidate]
	var saved := set_profile(profile_name, current)
	if not saved and not _profiles.has(profile_name):
		# Identical stock bindings: still apply so InputMap matches.
		_apply_bindings(get_effective_bindings(active_profile))
	return { "ok": true, "saved": saved }


## Clears every controller binding for an action. The empty list is an
## explicit "unbound" state; keyboard events remain available as fallback.
func unbind_action(profile_name: String, action: String) -> Dictionary:
	if not action in ControllerBindings.ACTIONS or (profile_name != ControllerBindings.PROFILE_DEFAULT and not CoreCatalog.has_core(profile_name)):
		return { "ok": false, "error": "invalid" }
	var current := get_effective_bindings(profile_name)
	if not ControllerBindings.can_unbind(profile_name, current, action):
		return { "ok": false, "error": "protected" }
	current[action] = []
	var saved := set_profile(profile_name, current)
	return { "ok": true, "saved": saved }


func set_profile(profile_name: String, bindings: Dictionary) -> bool:
	if profile_name != ControllerBindings.PROFILE_DEFAULT and not CoreCatalog.has_core(profile_name):
		return false
	var sanitized := ControllerBindings.sanitize_profiles({ profile_name: bindings })
	if not sanitized.has(profile_name):
		return false
	var updated := _profiles.duplicate(true)
	updated[profile_name] = sanitized[profile_name]
	return Config.set_controller_bindings(updated)


func reset_profile(profile_name: String) -> bool:
	if not _profiles.has(profile_name):
		return false
	var updated := _profiles.duplicate(true)
	updated.erase(profile_name)
	return Config.set_controller_bindings(updated)


func reset_all_profiles() -> bool:
	if _profiles.is_empty():
		return false
	return Config.set_controller_bindings({})


func activate_profile(profile_name: String) -> void:
	var normalized := profile_name
	if normalized != ControllerBindings.PROFILE_DEFAULT and not CoreCatalog.has_core(normalized):
		normalized = ControllerBindings.PROFILE_DEFAULT
	if normalized == active_profile:
		return
	active_profile = normalized
	_apply_bindings(get_effective_bindings(active_profile))
	profile_changed.emit(active_profile)


func _apply_bindings(bindings: Dictionary) -> void:
	for action: String in ControllerBindings.ACTIONS:
		var events: Array = bindings.get(action, ControllerBindings.default_bindings()[action])
		for target: String in ControllerBindings.ACTION_TARGETS[action]:
			_apply_to_action(target, events)
	_apply_to_action("ui_accept", bindings.get("a", []))
	_apply_to_action("ui_cancel", bindings.get("b", []))
	_apply_to_action("ui_up", bindings.get("up", []))
	_apply_to_action("ui_down", bindings.get("down", []))
	_apply_to_action("ui_left", bindings.get("left", []))
	_apply_to_action("ui_right", bindings.get("right", []))


## Replaces only joypad events (button/motion) on an InputMap action; keyboard
## and mouse events stay untouched.
func _apply_to_action(target: String, bindings: Variant) -> void:
	if not InputMap.has_action(target):
		InputMap.add_action(target)
	for existing: InputEvent in InputMap.action_get_events(target):
		if existing is InputEventJoypadButton or existing is InputEventJoypadMotion:
			InputMap.action_erase_event(target, existing)
	if not bindings is Array:
		return
	for item: Variant in bindings:
		var binding := ControllerBindings.sanitize_binding(item)
		if binding.is_empty():
			continue
		if str(binding["type"]) == "button":
			var button_event := InputEventJoypadButton.new()
			button_event.device = -1
			button_event.button_index = int(binding["button"])
			InputMap.action_add_event(target, button_event)
		else:
			var axis_event := InputEventJoypadMotion.new()
			axis_event.device = -1
			axis_event.axis = int(binding["axis"])
			axis_event.axis_value = float(int(binding["value"]))
			InputMap.action_add_event(target, axis_event)
