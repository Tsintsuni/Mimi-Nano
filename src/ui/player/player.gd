extends Control

## In-game player (web version): owns one SessionBridge/WebHost worker session,
## presents frames through App's window-resolution GameSurface, forwards
## controller/keyboard/touch input, and hosts the pause overlay, save gallery,
## rewind carousel, live core options and shader panel. Dropped from Mimi:
## add-ons, disc control, cheats, screen layouts, Wii controllers, preflight.

signal exit_requested

const SessionBridge = preload("res://src/ui/player/session_bridge.gd")
const StateStore = preload("res://src/ui/player/state_store.gd")
const PauseMenu = preload("res://src/ui/player/pause_menu.gd")
const SaveGallery = preload("res://src/ui/player/save_gallery.gd")
const RewindCarousel = preload("res://src/ui/player/rewind_carousel.gd")
const TouchGamepad = preload("res://src/ui/components/touch_gamepad.gd")
const MimiModal = preload("res://src/ui/components/mimi_modal.gd")
const ConfirmModal = preload("res://src/ui/components/confirm_modal.gd")
const CoreOptionsPanel = preload("res://src/ui/components/core_options_panel.gd")
const ShaderPanel = preload("res://src/ui/components/shader_panel.gd")
const OptionPickerSheet = preload("res://src/ui/components/option_picker_sheet.gd")
const CheatsPanel = preload("res://src/ui/components/cheats_panel.gd")
const CheatModel = preload("res://src/ui/models/cheat_model.gd")
const ControllerBindings = preload("res://src/ui/models/controller_bindings.gd")
const FlashGuard = preload("res://src/ui/models/flash_guard.gd")
const GameKey = preload("res://src/ui/models/game_key.gd")
const CoreCatalog = preload("res://src/core/core_catalog.gd")
const PlayerLaunchScene = preload("res://src/ui/player/player_launch.tscn")
const GameGeometry = preload("res://src/ui/models/game_geometry.gd")
const PlayerLayout = preload("res://src/ui/models/player_layout.gd")
const TextFit = preload("res://src/ui/models/text_fit.gd")

const REWIND_POLL_INTERVAL := 10
const ANALOG_DEADZONE := 0.18
const THUMB_SIZE := Vector2i(80, 45)

@onready var display: TextureRect = %Display
@onready var audio_player: AudioStreamPlayer = %AudioPlayer

var host: WebHost
var core_path := ""
var rom_path := ""
var system_name := ""

var video_sink: Callable
var video_clear: Callable
var video_geometry_sink: Callable
var effects_apply: Callable
var flash_exposure_apply: Callable
var ui_redraw_sink: Callable

var _bridge: Node
var _state_store: RefCounted
var _pause_menu: Control
var _gallery: Control
var _rewind_panel: Control
var _core_options_panel: Control
var _shader_panel: Control
var _cheats_panel: Control
var _cheat_key := ""
var _cheat_title := ""
var _confirm_modal: Control
var _onboarding_label: Label
var _core_message_label: Label
var _onboarding_frames := 0
var _core_message_frames := 0
var _game_profile := ControllerBindings.PROFILE_DEFAULT
var _fast_forward_toggle := false
var _touch_ff_held := false
var _touch_rewind_held := false
var _escape_combo_down := false
var _pending_confirm: Callable
var _game_key := ""
var _touch_gamepad: Control
var _start_error: Control
var _error_message: Label
var _error_button: Button
var _error_key := "player.start_failed"
var _error_args: Array = []
var _error_raw := ""
var _surface_texture: Texture2D
var _video_geometry: Dictionary = {}
var _capabilities: Dictionary = {}

var _stem := ""
var _joy_actions: Dictionary = {}
var _canonical_retro: Dictionary = {}
var _profile_bindings: Dictionary = {}
var _port_order: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7]
var _retropad_overrides: Dictionary = {}
var _keyboard_game_buttons: Array = []
var _pad_button_retro := PackedInt32Array()
var _pad_button_code := PackedInt32Array()
var _pad_button_value := PackedInt32Array()
var _keyboard_key_codes := PackedInt32Array()
var _keyboard_key_physical := PackedByteArray()
var _keyboard_key_retro := PackedInt32Array()
var _cached_pads := PackedInt32Array()
var _pad_refresh_counter := 0
var _button_scratch: Array[Dictionary] = []
var _stick_scratch: Array[Dictionary] = []
var _active_ports: Dictionary = {}
var _next_ports: Dictionary = {}
var _rewind_poll_counter := 0

## Quick resume: App sets this before the node enters the tree. true = load
## the last auto-snapshot after startup; false = always start a new session.
var resume_on_load: bool = true
var _resume_load_pending := false
var _resume_loaded_from_snapshot := false
var _resume_capture_pending := false
var _resume_capture_path := ""
var _resume_capture_then_exit := false
var _resume_capture_deadline_ms := 0
var _exit_in_progress := false
var _recent_recorded := false
var _recent_pending := false
var _recent_delay_frames := 0
var _launch: Control
var _host_started := false
var _hidden_auto_paused := false
var _flash_guard: FlashGuard = FlashGuard.new()
var _flash_guard_mode := "standard"
var _last_flash_frame := -1
var _last_flash_exposure := 1.0


func _request_ui_redraw() -> void:
	if ui_redraw_sink.is_valid():
		ui_redraw_sink.call()


## The UI is fully request-driven (input watcher, focus changes, explicit
## requests on every state change); nothing in Player animates continuously.
func needs_continuous_ui_redraw() -> bool:
	return false


func wants_ui_redraw_for_input(event: InputEvent) -> bool:
	if _launch != null and _launch.is_active():
		return true
	if _is_any_modal_visible():
		return true
	if _touch_gamepad != null and _touch_gamepad.visible:
		return (
			event is InputEventScreenTouch
			or event is InputEventScreenDrag
			or event is InputEventMouseButton
			or event is InputEventMouseMotion
		)
	return false


func _ready() -> void:
	# Use the human title (from the library) for gallery/shader labels; fall
	# back to the ROM file stem when no metadata is available (tests).
	var game_info: Dictionary = Library.get_game_by_path(rom_path)
	_stem = str(game_info.get("title", "")).strip_edges()
	if _stem.is_empty():
		_stem = rom_path.get_file().get_basename()
	_state_store = StateStore.new(rom_path, system_name, _stem)
	_game_key = GameKey.make(system_name, rom_path)
	_cheat_key = CheatModel.game_key_for_path(rom_path, _game_key)
	_cheat_title = _stem
	var W := WebHost
	_joy_actions = {
		"mimi_b": W.RETRO_JOYPAD_B,
		"mimi_y": W.RETRO_JOYPAD_Y,
		"mimi_select": W.RETRO_JOYPAD_SELECT,
		"mimi_up": W.RETRO_JOYPAD_UP,
		"mimi_down": W.RETRO_JOYPAD_DOWN,
		"mimi_left": W.RETRO_JOYPAD_LEFT,
		"mimi_right": W.RETRO_JOYPAD_RIGHT,
		"mimi_a": W.RETRO_JOYPAD_A,
		"mimi_x": W.RETRO_JOYPAD_X,
		"mimi_l": W.RETRO_JOYPAD_L,
		"mimi_r": W.RETRO_JOYPAD_R,
		"mimi_l2": W.RETRO_JOYPAD_L2,
		"mimi_r2": W.RETRO_JOYPAD_R2,
		"mimi_l3": W.RETRO_JOYPAD_L3,
		"mimi_r3": W.RETRO_JOYPAD_R3,
		"mimi_menu": W.RETRO_JOYPAD_START,
	}
	_retropad_overrides = Library.get_core_retropad_overrides(core_path)
	_game_profile = ControllerBindings.profile_for_core(core_path)
	_profile_bindings = Controls.get_effective_bindings(_game_profile)
	_canonical_retro = {
		"up": W.RETRO_JOYPAD_UP,
		"down": W.RETRO_JOYPAD_DOWN,
		"left": W.RETRO_JOYPAD_LEFT,
		"right": W.RETRO_JOYPAD_RIGHT,
		"a": W.RETRO_JOYPAD_A,
		"b": W.RETRO_JOYPAD_B,
		"x": W.RETRO_JOYPAD_X,
		"y": W.RETRO_JOYPAD_Y,
		"l": W.RETRO_JOYPAD_L,
		"r": W.RETRO_JOYPAD_R,
		"l2": W.RETRO_JOYPAD_L2,
		"r2": W.RETRO_JOYPAD_R2,
		"l3": W.RETRO_JOYPAD_L3,
		"r3": W.RETRO_JOYPAD_R3,
		"select": W.RETRO_JOYPAD_SELECT,
		"start": W.RETRO_JOYPAD_START,
	}
	_pad_button_retro.clear()
	_pad_button_code.clear()
	_pad_button_value.clear()
	for action: String in _canonical_retro:
		for raw_binding: Variant in _profile_bindings.get(action, []):
			if raw_binding is Dictionary:
				var binding := raw_binding as Dictionary
				var retro_id := int(_retropad_overrides.get(int(_canonical_retro[action]), int(_canonical_retro[action])))
				var kind := str(binding.get("type", ""))
				if kind == "button":
					_pad_button_retro.append(retro_id)
					_pad_button_code.append(int(binding.get("button", -1)))
					_pad_button_value.append(0)
				elif kind == "axis":
					_pad_button_retro.append(retro_id)
					_pad_button_code.append(int(binding.get("axis", -1)))
					_pad_button_value.append(int(binding.get("value", 1)))
	_keyboard_game_buttons.clear()
	for action: String in _joy_actions:
		var retro := int(_joy_actions[action])
		_keyboard_game_buttons.append({ "action": action, "retro": int(_retropad_overrides.get(retro, retro)) })
	_rebuild_keyboard_key_cache()
	for index in 8:
		_button_scratch.append({})
		_stick_scratch.append({ 0: Vector2.ZERO, 1: Vector2.ZERO })

	_build_onboarding_hint()
	_build_launch()
	_build_start_error()
	_apply_effects_config()
	_apply_player_body_fonts()

	_bridge = SessionBridge.new()
	_bridge.name = "SessionBridge"
	add_child(_bridge)
	_bridge.startup_failed.connect(_on_startup_failed)
	_bridge.geometry_changed.connect(_on_geometry_changed)
	_bridge.capabilities_changed.connect(_on_capabilities_changed)
	_bridge.core_message.connect(_on_core_message)

	InputMode.mode_changed.connect(_on_mode_changed)
	Config.changed.connect(_on_config_changed)
	Locale.locale_changed.connect(_on_locale_changed)
	Ui.changed.connect(_on_ui_changed)

	if core_path.is_empty() or rom_path.is_empty():
		push_warning("Player started without a core or content path.")
		_build_secondary_components()
		return
	_launch.begin(rom_path, core_path)
	var cheat_codes: PackedStringArray = CheatModel.enabled_codes(Config.get_cheat_entries(_cheat_key))
	var err: int = _bridge.start_session(core_path, rom_path, display, audio_player, {}, cheat_codes)
	host = _bridge.host
	_host_started = true
	_resume_load_pending = resume_on_load and Config.get_quick_resume() and _state_store.has_resume_state()
	if err != OK:
		_dismiss_launch()
		_show_error("player.start_failed", [err], "")
	else:
		_launch.show_starting_core()
	_build_secondary_components()


func _build_secondary_components() -> void:
	_build_touch_gamepad()
	_build_pause_menu()
	_build_gallery()
	_build_rewind_panel()
	_build_core_options_panel()
	_build_shader_panel()
	_build_cheats_panel()
	_build_confirm_modal()
	_update_pause_capabilities({})
	_update_touch_gamepad()


func _build_launch() -> void:
	_launch = PlayerLaunchScene.instantiate()
	_launch.name = "PlayerLaunch"
	_launch.set("redraw_sink", Callable(self, "_request_ui_redraw"))
	add_child(_launch)
	_launch.cancelled.connect(_on_launch_cancelled)


func _on_launch_cancelled() -> void:
	exit_to_library()


func _dismiss_launch() -> void:
	if _launch != null and _launch.has_method("dismiss"):
		_launch.dismiss()
	_request_ui_redraw()


func _process(delta: float) -> void:
	if _launch != null and _launch.is_active():
		if _launch.is_preflighting():
			return
		if host != null:
			var startup_state := int(host.get_startup_status().get("state", 0))
			if startup_state == 1 or startup_state == 2:
				_dismiss_launch()
				_request_ui_redraw()
	if _bridge == null or host == null:
		return
	_bridge.poll(delta)
	if host == null or _bridge == null or not _bridge.has_session():
		return
	if host.is_running():
		_maybe_load_quick_resume()
		_update_quick_resume_capture()
	if not _recent_recorded and host.is_running() and not system_name.is_empty():
		if int(host.get_startup_status().get("state", 0)) == 1:
			if not _recent_pending:
				_recent_pending = true
				_recent_delay_frames = 2
			else:
				_recent_delay_frames -= 1
				if _recent_delay_frames <= 0:
					_finish_recent_record()
	_update_fast_forward()
	if not host.is_paused():
		_update_flash_guard()
	_publish_video()
	_update_video_area()
	_update_touch_gamepad()
	if not host.is_paused():
		_push_input()
	if _onboarding_frames > 0:
		_onboarding_frames -= 1
		if _onboarding_frames == 0 and _onboarding_label != null:
			_onboarding_label.visible = false
			_request_ui_redraw()
	if _core_message_frames > 0:
		_core_message_frames -= 1
		if _core_message_frames == 0 and _core_message_label != null:
			_core_message_label.visible = false
			_request_ui_redraw()
	if host.is_running():
		_rewind_poll_counter += 1
		if _rewind_poll_counter >= REWIND_POLL_INTERVAL:
			_rewind_poll_counter = 0
			if _rewind_panel != null and _rewind_panel.visible:
				_rewind_panel.poll_timeline()


## Touch points outside the on-screen gamepad and left mouse events on the game
## image feed libretro pointer slots (kept for API parity; the four supported
## cores ignore pointer devices).
func _input(event: InputEvent) -> void:
	if (
		_touch_gamepad != null and _touch_gamepad.visible
		and (event is InputEventScreenTouch or event is InputEventScreenDrag
			or event is InputEventMouseButton or event is InputEventMouseMotion)
	):
		_request_ui_redraw()
	if event is InputEventJoypadButton:
		if _handle_escape_combo(event as InputEventJoypadButton):
			get_viewport().set_input_as_handled()
			return


func _handle_escape_combo(event: InputEventJoypadButton) -> bool:
	var device := event.device
	if device < 0:
		var pads := Input.get_connected_joypads()
		device = pads[0] if not pads.is_empty() else 0
	var combo := Input.is_joy_button_pressed(device, JOY_BUTTON_GUIDE)
	combo = combo or (Input.is_joy_button_pressed(device, JOY_BUTTON_START) and Input.is_joy_button_pressed(device, JOY_BUTTON_BACK))
	combo = combo or (Input.is_joy_button_pressed(device, JOY_BUTTON_LEFT_STICK) and Input.is_joy_button_pressed(device, JOY_BUTTON_RIGHT_STICK))
	if event.pressed and event.button_index == JOY_BUTTON_GUIDE:
		combo = true
	if not combo:
		_escape_combo_down = false
		return false
	if _escape_combo_down:
		return false
	_escape_combo_down = true
	_trigger_escape_hatch()
	return true


func _trigger_escape_hatch() -> void:
	if _confirm_modal != null and _confirm_modal.visible:
		_confirm_modal.cancel()
		return
	if _start_error != null and _start_error.visible:
		exit_to_library()
		return
	if _bridge == null or host == null or not _bridge.has_session():
		return
	if _has_open_subpanel():
		return
	if _pause_menu != null and _pause_menu.visible:
		_close_overlay()
		return
	if not _is_any_modal_visible():
		_open_overlay()


func _has_open_subpanel() -> bool:
	return (
		(_gallery != null and _gallery.visible)
		or (_rewind_panel != null and _rewind_panel.visible)
		or (_core_options_panel != null and _core_options_panel.visible)
		or (_shader_panel != null and _shader_panel.visible)
		or (_cheats_panel != null and _cheats_panel.visible)
	)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_escape_combo_down = false
		if host != null and not host.is_paused():
			host.clear_input()
			_bridge.clear_input_cache()
		if host != null:
			_set_fast_forward_toggle(false)
			_cancel_touch_transport()
		if _touch_gamepad != null:
			_touch_gamepad.reset_state()


func _unhandled_input(event: InputEvent) -> void:
	if _launch != null and _launch.is_active():
		if event.is_action_pressed("mimi_back"):
			_launch.cancel()
			get_viewport().set_input_as_handled()
		return
	if _confirm_modal != null and _confirm_modal.visible:
		if _confirm_modal.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _start_error != null and _start_error.visible:
		if event.is_action_pressed("mimi_back") or event.is_action_pressed("mimi_accept"):
			exit_to_library()
			get_viewport().set_input_as_handled()
		return
	if _shader_panel != null and _shader_panel.visible:
		if _shader_panel.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _core_options_panel != null and _core_options_panel.visible:
		if _core_options_panel.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _cheats_panel != null and _cheats_panel.visible:
		if _cheats_panel.call("handle_input", event):
			get_viewport().set_input_as_handled()
		return
	if _gallery != null and _gallery.visible:
		if _gallery.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _rewind_panel != null and _rewind_panel.visible:
		if _rewind_panel.handle_input(event):
			get_viewport().set_input_as_handled()
		return
	if _pause_menu != null and _pause_menu.visible:
		if event.is_action_pressed("mimi_menu") or event.is_action_pressed("mimi_back"):
			_close_overlay()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("mimi_fast_forward"):
		_set_fast_forward_toggle(not _fast_forward_toggle)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("mimi_rewind"):
		if _supports_states():
			_open_overlay()
			_open_rewind_panel()
		else:
			Sfx.play("error")
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("mimi_menu"):
		if Input.is_action_pressed("mimi_select"):
			_open_overlay()
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("mimi_select"):
		if Input.is_action_pressed("mimi_menu"):
			_open_overlay()
			get_viewport().set_input_as_handled()


## Android/browser back gesture hook (called by App). Closes the top overlay,
## pauses gameplay, or returns false when the browser should handle back.
func request_back() -> bool:
	if OptionPickerSheet.has_active():
		OptionPickerSheet.close_active()
		return true
	if _launch != null and _launch.is_active():
		_launch.cancel()
		return true
	if _confirm_modal != null and _confirm_modal.visible:
		_confirm_modal.cancel()
		return true
	if _start_error != null and _start_error.visible:
		exit_to_library()
		return true
	if _shader_panel != null and _shader_panel.visible:
		_shader_panel.handle_input(_back_event())
		return true
	if _core_options_panel != null and _core_options_panel.visible:
		_core_options_panel.handle_input(_back_event())
		return true
	if _cheats_panel != null and _cheats_panel.visible:
		_cheats_panel.call("request_back")
		return true
	if _gallery != null and _gallery.visible:
		_gallery.close()
		return true
	if _rewind_panel != null and _rewind_panel.visible:
		_rewind_panel.handle_input(_back_event())
		return true
	if _pause_menu != null and _pause_menu.visible:
		_close_overlay()
		return true
	if _bridge != null and _bridge.has_session() and host != null and host.is_running():
		_open_overlay()
		return true
	return false


func _back_event() -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = "mimi_back"
	ev.pressed = true
	return ev


## Called by App when the page becomes hidden during gameplay: auto-pause so
## the worker stops burning CPU in a background tab and audio does not drift.
func on_app_hidden() -> void:
	if _bridge == null or host == null or not _bridge.has_session():
		return
	if not host.is_running():
		return
	_set_fast_forward_toggle(false)
	_cancel_touch_transport()
	if not _bridge.is_paused():
		if not _is_any_modal_visible():
			_open_overlay()
		else:
			# A subpanel (gallery/shaders/options) is already open and paused.
			pass
		_hidden_auto_paused = true
	# Android may kill the backgrounded tab without warning: refresh the
	# quick-resume snapshot right away so returning to the app can continue.
	_start_quick_resume_capture(false)


## Loads the quick-resume snapshot once the session is running. Failures are
## ignored (the game simply starts fresh).
func _maybe_load_quick_resume() -> void:
	if not _resume_load_pending:
		return
	_resume_load_pending = false
	if not Config.get_quick_resume() or not _supports_states():
		return
	if not _state_store.has_resume_state():
		return
	var err: int = host.load_state(_state_store.resume_state_path())
	if err != OK:
		return
	_resume_loaded_from_snapshot = true
	if _rewind_panel != null:
		_rewind_panel.clear_timeline()
	_reset_flash_guard()


## Starts writing the current session state to the quick-resume slot.
## Returns true when a capture is in flight.
func _start_quick_resume_capture(then_exit: bool) -> bool:
	if not Config.get_quick_resume() or host == null or not _bridge.has_session():
		return false
	if not host.is_running() or not _supports_states():
		return false
	if _resume_capture_pending:
		return false
	var path: String = _state_store.resume_state_path()
	var err: int = host.save_state(path)
	if err != OK:
		return false
	_resume_capture_path = path
	_resume_capture_pending = true
	_resume_capture_then_exit = then_exit
	_resume_capture_deadline_ms = Time.get_ticks_msec() + 800
	return true


func _update_quick_resume_capture() -> void:
	if not _resume_capture_pending:
		return
	if host != null and host.has_pending_state_ops():
		# get_status() polls pending state results (the worker reply is
		# drained here even while paused during exit).
		host.get_status()
	if host != null and host.has_pending_state_ops() and Time.get_ticks_msec() < _resume_capture_deadline_ms:
		return
	_resume_capture_pending = false
	var path := _resume_capture_path
	_resume_capture_path = ""
	var ok := FileAccess.file_exists(path) and FileAccess.get_size(path) > 0
	if ok:
		_state_store.write_resume_meta({
			"time": int(Time.get_unix_time_from_system()),
			"playtime": _get_playtime(),
			"title": _stem,
			"system": system_name,
		})
	else:
		_state_store.delete_resume_state()
	if _resume_capture_then_exit or _exit_in_progress:
		_resume_capture_then_exit = false
		_exit_to_library_now()


func _exit_tree() -> void:
	_reset_flash_guard()
	_clear_game_video()
	_cancel_touch_transport()
	if _touch_gamepad != null:
		_touch_gamepad.reset_state()
	if audio_player != null:
		audio_player.stop()
		audio_player.stream = null
	if _bridge != null:
		_bridge.stop_session()
	host = null
	if display != null and is_instance_valid(display):
		display.texture = null


func _publish_video() -> void:
	if display == null:
		return
	var texture := display.texture
	if texture == _surface_texture:
		return
	_surface_texture = texture
	if texture == null:
		_clear_game_video()
	elif video_sink.is_valid():
		video_sink.call(texture)


func _clear_game_video() -> void:
	_surface_texture = null
	if video_clear.is_valid():
		video_clear.call()


func _build_touch_gamepad() -> void:
	_touch_gamepad = TouchGamepad.new()
	_touch_gamepad.name = "TouchGamepad"
	add_child(_touch_gamepad)
	if not system_name.is_empty():
		_touch_gamepad.set_system(system_name)
	elif not core_path.is_empty():
		# Fallback when no system name was passed: infer from the core base.
		_touch_gamepad.set_system("NES" if core_path.contains("nestopia") else ("SNES" if core_path.contains("snes9x") else ("Game Boy Advance" if core_path.contains("mgba") else "Game Boy")))
	_touch_gamepad.pause_requested.connect(_on_touch_pause_requested)
	_touch_gamepad.transport_pressed.connect(_on_touch_transport_pressed)
	_touch_gamepad.transport_released.connect(_on_touch_transport_released)


func _build_pause_menu() -> void:
	_pause_menu = PauseMenu.new()
	_pause_menu.name = "PauseMenu"
	add_child(_pause_menu)
	_pause_menu.resume_requested.connect(_close_overlay)
	_pause_menu.gallery_requested.connect(_open_gallery)
	_pause_menu.rewind_requested.connect(_open_rewind_panel)
	_pause_menu.reset_requested.connect(_reset_game)
	_pause_menu.exit_requested.connect(exit_to_library)
	_pause_menu.core_settings_requested.connect(_open_core_settings_panel)
	_pause_menu.shaders_requested.connect(_open_shader_panel)
	_pause_menu.cheats_requested.connect(_open_cheats_panel)
	_pause_menu.fast_forward_toggled.connect(_on_fast_forward_toggled)
	_pause_menu.set_capabilities({}, core_path)


func _build_gallery() -> void:
	_gallery = SaveGallery.new()
	_gallery.name = "SaveGallery"
	add_child(_gallery)
	_gallery.closed.connect(_on_gallery_closed)
	_gallery.state_loaded.connect(_on_state_loaded)


func _build_rewind_panel() -> void:
	_rewind_panel = RewindCarousel.new()
	_rewind_panel.name = "RewindCarousel"
	add_child(_rewind_panel)
	_rewind_panel.closed.connect(_on_rewind_closed)
	_rewind_panel.restored.connect(_on_rewind_restored)


func _build_core_options_panel() -> void:
	_core_options_panel = CoreOptionsPanel.new()
	_core_options_panel.name = "CoreOptionsPanel"
	add_child(_core_options_panel)
	_core_options_panel.closed.connect(_on_core_options_closed)


func _build_shader_panel() -> void:
	_shader_panel = ShaderPanel.new()
	_shader_panel.name = "ShaderPanel"
	add_child(_shader_panel)
	_shader_panel.closed.connect(_on_shader_panel_closed)
	_shader_panel.profile_changed.connect(_on_shader_profile_changed)


func _build_cheats_panel() -> void:
	_cheats_panel = CheatsPanel.new()
	_cheats_panel.name = "CheatsPanel"
	add_child(_cheats_panel)
	_cheats_panel.closed.connect(_on_cheats_closed)
	_cheats_panel.profile_changed.connect(_on_cheats_profile_changed)


func _build_confirm_modal() -> void:
	_confirm_modal = ConfirmModal.new()
	_confirm_modal.name = "ConfirmModal"
	add_child(_confirm_modal)
	_confirm_modal.confirmed.connect(_on_confirm_accepted)
	_confirm_modal.cancelled.connect(_on_confirm_cancelled)


func _build_onboarding_hint() -> void:
	_onboarding_label = Label.new()
	_onboarding_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_onboarding_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_onboarding_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_onboarding_label.add_theme_color_override("font_color", MimiPalette.PAPER)
	_onboarding_label.add_theme_stylebox_override("normal", MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.ACCENT, 1, 8))
	_onboarding_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_onboarding_label.visible = false
	add_child(_onboarding_label)
	_core_message_label = Label.new()
	_core_message_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_core_message_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_core_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_core_message_label.add_theme_color_override("font_color", MimiPalette.PAPER)
	_core_message_label.add_theme_stylebox_override("normal", MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.MIST, 1, 8))
	_core_message_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_core_message_label.visible = false
	add_child(_core_message_label)


func _overlay_width() -> float:
	return minf(maxf(200.0, Ui.size.x - 24.0), 640.0)


## Top-anchored banner label inside the safe area, sized by its wrapped text.
func _place_overlay_label(label: Label, offset_y: float, max_lines: int = 0) -> void:
	if label == null:
		return
	var outer_width := _overlay_width()
	var font_size := Config.get_body_text_size()
	var font := label.get_theme_font("font")
	var inner_width := maxf(40.0, outer_width - 16.0)
	var lines := maxi(1, TextFit.line_count(label.text, inner_width, font_size, font))
	if max_lines > 0:
		lines = mini(lines, max_lines)
		label.max_lines_visible = max_lines
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	else:
		label.max_lines_visible = -1
		label.clip_text = false
	var line_height := float(font_size)
	if font != null:
		line_height = font.get_height(font_size)
	var height := maxf(float(font_size) + 16.0, ceilf(float(lines) * line_height + 16.0))
	label.position = Vector2((Ui.size.x - outer_width) * 0.5, float(Ui.insets.get("top", 0.0)) + 8.0 + offset_y)
	label.size = Vector2(outer_width, height)


func _fit_overlay_label(label: Label, _outer_width: float = 0.0, max_lines: int = 0) -> void:
	if label == null:
		return
	var offset := 0.0
	if label == _core_message_label and _onboarding_label != null and _onboarding_label.visible:
		offset = _onboarding_label.size.y + 6.0
	_place_overlay_label(label, offset, max_lines)


func _build_start_error() -> void:
	_start_error = MimiModal.new()
	_start_error.name = "StartError"
	add_child(_start_error)
	_start_error.fit_to_ui(0.72, 0.62, 280.0, 620.0)

	_error_message = Label.new()
	_error_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_error_message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_error_message.autowrap_mode = TextServer.AUTOWRAP_OFF
	_error_message.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_error_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_error_message.add_theme_color_override("font_color", MimiPalette.PAPER)
	MimiThemeFactory.style_body(_error_message, Config.get_body_text_size())
	_start_error.content.add_child(_error_message)

	_error_button = Button.new()
	_error_button.custom_minimum_size = Vector2(0, MimiThemeFactory.BUTTON_HEIGHT)
	_error_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_error_button.pressed.connect(exit_to_library)
	_start_error.content.add_child(_error_button)


func _show_error(key: String, args: Array = [], raw: String = "") -> void:
	_dismiss_launch()
	_error_key = key
	_error_args = args.duplicate()
	_error_raw = raw
	_start_error.fit_to_ui(0.72, 0.62, 280.0, 620.0)
	_refresh_error_text()
	_start_error.open()
	_error_button.grab_focus()
	_update_touch_gamepad()
	_request_ui_redraw()


func _on_startup_failed(error: String) -> void:
	_dismiss_launch()
	if _bridge != null:
		_bridge.drain_log_now()
		_bridge.stop_session()
	if display != null and is_instance_valid(display):
		display.texture = null
	var key := "web.error_load_failed"
	if error == "web_bridge_unavailable":
		key = "web.error_bridge"
	elif error == "rom_not_found":
		key = "web.error_rom_missing"
	elif error == "unknown_core" or error == "missing_core_or_rom":
		key = "web.error_core_missing"
	elif error.begins_with("worker_create_failed") or error.begins_with("worker_start_failed"):
		key = "web.error_worker"
	_show_error(key, [], error)


func _refresh_error_text() -> void:
	if _error_message == null:
		return
	var localized := Locale.t(_error_key, _error_args)
	var plain := localized
	if not _error_raw.is_empty():
		plain = "%s\n%s" % [localized, _error_raw]
	var width := clampf(Ui.size.x * 0.72, 280.0, 620.0)
	width = minf(width, Ui.content_rect(12.0).size.x) - 28.0
	var font_size := Config.get_body_text_size()
	_error_message.text = TextFit.wrap_text(plain, maxf(120.0, width), font_size)
	if _error_button != null:
		_error_button.text = Locale.t("player.return")


func _supports_states() -> bool:
	if _capabilities.has("save_states"):
		return bool(_capabilities["save_states"])
	return CoreCatalog.supports_save_states(core_path)


func _on_capabilities_changed(caps: Dictionary) -> void:
	_capabilities = caps.duplicate(true)
	if _pause_menu != null:
		_pause_menu.set_capabilities(_capabilities, core_path)


func _update_pause_capabilities(caps: Dictionary) -> void:
	if _pause_menu != null:
		_pause_menu.set_capabilities(caps, core_path)


func _on_fast_forward_toggled(enabled: bool) -> void:
	_fast_forward_toggle = enabled
	if host != null:
		host.set_fast_forward(enabled)


func _set_fast_forward_toggle(enabled: bool) -> void:
	_fast_forward_toggle = enabled
	if host != null:
		host.set_fast_forward(enabled and not host.is_paused())
	if _pause_menu != null:
		_pause_menu.set_fast_forward(enabled)


func _cancel_touch_transport() -> void:
	_touch_ff_held = false
	if _touch_rewind_held:
		_touch_rewind_held = false
		if host != null:
			host.stop_rewind()


func _on_touch_transport_pressed(action: String) -> void:
	if host == null or not host.is_running() or host.is_paused() or _is_any_modal_visible():
		return
	if action == "fast_forward":
		if _touch_rewind_held or host.is_rewinding():
			return
		_touch_ff_held = true
		host.set_fast_forward(true)
	elif action == "rewind":
		if _touch_rewind_held:
			return
		# Rewind and fast-forward are mutually exclusive; holding rewind
		# always returns to normal speed before scrubbing backwards.
		_touch_ff_held = false
		if _fast_forward_toggle or host.is_fast_forward():
			_fast_forward_toggle = false
			if _pause_menu != null:
				_pause_menu.set_fast_forward(false)
			host.set_fast_forward(false)
		_touch_rewind_held = true
		if not host.start_rewind():
			_touch_rewind_held = false


func _on_touch_transport_released(action: String) -> void:
	if action == "fast_forward":
		if not _touch_ff_held:
			return
		_touch_ff_held = false
		if host != null:
			host.set_fast_forward(_fast_forward_toggle and not host.is_paused() and not _is_any_modal_visible())
	elif action == "rewind":
		if not _touch_rewind_held:
			return
		_touch_rewind_held = false
		if host != null:
			host.stop_rewind()


func _update_fast_forward() -> void:
	if host == null:
		return
	var want := (_fast_forward_toggle or _touch_ff_held) and not _touch_rewind_held and not host.is_paused() and not _is_any_modal_visible()
	if host.is_fast_forward() != want:
		host.set_fast_forward(want)


func _ask_confirmation(title_key: String, body_key: String, confirm_key: String, on_confirm: Callable) -> void:
	_pending_confirm = on_confirm
	var return_focus := get_viewport().gui_get_focus_owner()
	_confirm_modal.ask(Locale.t(title_key), Locale.t(body_key), Locale.t(confirm_key), return_focus)
	_confirm_modal.get_cancel_button().grab_focus()


func _on_confirm_accepted() -> void:
	var action := _pending_confirm
	_pending_confirm = Callable()
	if action.is_valid():
		action.call()


func _on_confirm_cancelled() -> void:
	_pending_confirm = Callable()


func _finish_recent_record() -> void:
	_recent_recorded = true
	_recent_pending = false
	var title := str(Library.get_game_by_path(rom_path).get("title", ""))
	var mark_hint := _onboarding_label != null and not Config.get_pause_hint_seen()
	var extra := { "pause_hint_seen": true } if mark_hint else {}
	Library.record_recent(system_name, rom_path, title, extra)
	if mark_hint:
		_show_onboarding_hint_once(false)


func _show_onboarding_hint_once(mark_seen: bool = true) -> void:
	if _onboarding_label == null or Config.get_pause_hint_seen():
		return
	if mark_seen:
		Config.set_value("pause_hint_seen", true)
	_onboarding_label.text = Locale.t("player.pause_onboarding", [
		Controls.get_action_glyph("mimi_menu"),
		Controls.get_action_glyph("mimi_select"),
		Controls.get_action_glyph("mimi_fast_forward") if not Controls.get_action_glyph("mimi_fast_forward").is_empty() else "F",
		Controls.get_action_glyph("mimi_rewind") if not Controls.get_action_glyph("mimi_rewind").is_empty() else "R",
	])
	_fit_overlay_label(_onboarding_label)
	_onboarding_label.visible = true
	_onboarding_frames = 360
	_request_ui_redraw()


func _open_overlay() -> void:
	if _is_any_modal_visible():
		return
	_touch_ff_held = false
	_touch_rewind_held = false
	_fast_forward_toggle = false
	if host != null:
		host.set_fast_forward(false)
		host.stop_rewind()
	if _pause_menu != null:
		_pause_menu.set_fast_forward(false)
	Controls.activate_profile(ControllerBindings.PROFILE_DEFAULT)
	_pause_menu.open()
	Sfx.play("pause")
	if _bridge != null:
		_bridge.set_paused(true)
	if _touch_gamepad != null:
		_touch_gamepad.reset_state()
	_update_touch_gamepad()
	_request_ui_redraw()


func _close_overlay() -> void:
	if _gallery != null:
		_gallery.close(false)
	if _rewind_panel != null:
		_rewind_panel.close(false)
	if _shader_panel != null and _shader_panel.visible:
		_shader_panel.close()
	if _core_options_panel != null and _core_options_panel.visible:
		_core_options_panel.close()
	if _cheats_panel != null and _cheats_panel.visible:
		_cheats_panel.close()
	if _pause_menu != null:
		_pause_menu.hide_menu()
	_hidden_auto_paused = false
	if _bridge != null:
		_bridge.set_paused(false)
	Controls.activate_profile(_game_profile)
	_update_touch_gamepad()
	_request_ui_redraw()


func _open_gallery() -> void:
	if _pause_menu == null or host == null or not _supports_states():
		return
	_pause_menu.hide_menu()
	_gallery.open(host, _state_store, Callable(self, "_grab_thumb_image"), Callable(self, "_get_playtime"), _pause_menu)
	_update_touch_gamepad()


func _on_gallery_closed() -> void:
	if _pause_menu == null:
		return
	_pause_menu.open()
	_pause_menu.focus_action("gallery")
	_update_touch_gamepad()


func _on_state_loaded() -> void:
	if _rewind_panel != null:
		_rewind_panel.clear_timeline()
	_reset_flash_guard()


func _open_rewind_panel() -> void:
	if _pause_menu == null or host == null or not _supports_states():
		return
	_pause_menu.hide_menu()
	_rewind_panel.open(host, Callable(self, "_grab_thumb_image"), _pause_menu)
	_rewind_panel.poll_timeline()
	_update_touch_gamepad()


func _open_core_settings_panel() -> void:
	if _pause_menu == null or host == null:
		return
	_pause_menu.hide_menu()
	var info: Dictionary = Library.get_core_info_by_system(system_name)
	var core_display := str(info.get("name", core_path.get_file().get_basename()))
	_core_options_panel.open_live(host, CoreOptions.core_identifier(core_path), core_display, core_path, _pause_menu, CoreOptions.game_id_from_rom_path(rom_path))
	_update_touch_gamepad()


func _on_core_options_closed() -> void:
	if _pause_menu == null:
		return
	_pause_menu.open()
	_pause_menu.focus_action("core_settings")
	_update_touch_gamepad()


func _open_shader_panel() -> void:
	if _pause_menu == null or host == null:
		return
	_pause_menu.hide_menu()
	_shader_panel.open_override(_game_key, _stem, _pause_menu)
	_update_touch_gamepad()


func _on_shader_panel_closed() -> void:
	if _pause_menu == null:
		return
	_pause_menu.open()
	_pause_menu.focus_action("shaders")
	_update_touch_gamepad()


func _open_cheats_panel() -> void:
	if _pause_menu == null or host == null:
		return
	_pause_menu.hide_menu()
	_cheats_panel.open(_cheat_key, _cheat_title, _pause_menu)
	_update_touch_gamepad()


func _on_cheats_closed() -> void:
	if _pause_menu == null:
		return
	_pause_menu.open()
	_pause_menu.focus_action("cheats")
	_update_touch_gamepad()


func _on_cheats_profile_changed(entries: Array) -> void:
	if host != null:
		host.apply_cheats(CheatModel.enabled_codes(entries))
	_request_ui_redraw()


func _on_shader_profile_changed(profile: Dictionary, guard_mode: String) -> void:
	var guard_changed := guard_mode != _flash_guard_mode
	_flash_guard_mode = guard_mode
	if effects_apply.is_valid():
		effects_apply.call(profile, guard_mode)
	# Changing scaler/effect passes keeps the current exposure envelope so a
	# static paused frame (or live play) does not brighten for one frame; only
	# an actual guard-mode change restarts the envelope.
	if guard_changed:
		_reset_flash_guard()


func _apply_effects_config() -> void:
	var profile := Config.get_effective_shader_profile(_game_key)
	var next_mode := Config.get_effective_flash_guard_mode(_game_key)
	var guard_changed := next_mode != _flash_guard_mode
	_flash_guard_mode = next_mode
	if effects_apply.is_valid():
		effects_apply.call(profile, _flash_guard_mode)
	if guard_changed:
		_reset_flash_guard()


func _reset_flash_guard() -> void:
	_flash_guard.reset()
	_last_flash_frame = -1
	_last_flash_exposure = 1.0
	if host != null:
		host.reset_flash_metric()
	if flash_exposure_apply.is_valid():
		flash_exposure_apply.call(1.0)


func _update_flash_guard() -> void:
	if host == null or not host.is_running():
		return
	var metric: Dictionary = host.get_flash_metric()
	var frame := int(metric.get("frame", -1))
	if frame < 0 or frame == _last_flash_frame:
		return
	_last_flash_frame = frame
	var gain := _flash_guard.on_metric(metric, _flash_guard_mode)
	if not is_equal_approx(gain, _last_flash_exposure):
		_last_flash_exposure = gain
		if flash_exposure_apply.is_valid():
			flash_exposure_apply.call(gain)


func _on_rewind_closed() -> void:
	if _pause_menu == null:
		return
	_pause_menu.open()
	_pause_menu.focus_action("rewind")
	_update_touch_gamepad()


func _on_rewind_restored() -> void:
	_reset_flash_guard()
	_close_overlay()


func _on_touch_pause_requested() -> void:
	if _is_any_modal_visible():
		return
	_open_overlay()


func _reset_game() -> void:
	_ask_confirmation("confirm.reset_title", "confirm.reset_body", "confirm.reset_confirm", _do_reset_game)


func _do_reset_game() -> void:
	if _bridge != null:
		_bridge.reset()
	_reset_flash_guard()
	Sfx.play("reset")
	if _pause_menu != null:
		_pause_menu.set_message_key("player.reset_done")
		_pause_menu.open()


## Leave the player screen. When quick resume is enabled and a session is
## running, first snapshot the state (bounded ~0.8 s) so the next launch can
## continue, then tear the session down in _exit_to_library_now().
func exit_to_library() -> void:
	if _exit_in_progress:
		return
	_exit_in_progress = true
	if _start_quick_resume_capture(true):
		# Wait for the capture (video/input keep polling); _update_quick_resume_capture
		# calls _exit_to_library_now() when the snapshot is written or times out.
		_touch_gamepad_reset_soft()
		return
	_exit_to_library_now()


func _touch_gamepad_reset_soft() -> void:
	if _touch_gamepad != null:
		_touch_gamepad.reset_state()


func _exit_to_library_now() -> void:
	_resume_capture_pending = false
	_resume_capture_path = ""
	_resume_capture_then_exit = false
	_dismiss_launch()
	_clear_game_video()
	_cancel_touch_transport()
	Sfx.play("back")
	if _gallery != null:
		_gallery.close(false)
	if _rewind_panel != null:
		_rewind_panel.close(false)
	if _shader_panel != null and _shader_panel.visible:
		_shader_panel.close()
	if _core_options_panel != null and _core_options_panel.visible:
		_core_options_panel.close()
	if _cheats_panel != null and _cheats_panel.visible:
		_cheats_panel.close()
	if _pause_menu != null:
		_pause_menu.hide_menu()
	if _start_error != null:
		_start_error.close()
	if _touch_gamepad != null:
		_touch_gamepad.reset_state()
	if _bridge != null:
		_bridge.stop_session()
	host = null
	if display != null and is_instance_valid(display):
		display.texture = null
	_surface_texture = null
	_exit_in_progress = false
	exit_requested.emit()


func _is_any_modal_visible() -> bool:
	return (
		(_pause_menu != null and _pause_menu.visible)
		or (_gallery != null and _gallery.visible)
		or (_rewind_panel != null and _rewind_panel.visible)
		or (_core_options_panel != null and _core_options_panel.visible)
		or (_shader_panel != null and _shader_panel.visible)
		or (_cheats_panel != null and _cheats_panel.visible)
		or (_confirm_modal != null and _confirm_modal.visible)
		or (_start_error != null and _start_error.visible)
	)


func _update_touch_gamepad() -> void:
	if _touch_gamepad == null:
		return
	var was_visible := _touch_gamepad.visible
	var should_show: bool = (
		host != null and host.is_running() and _bridge != null
		and not _bridge.is_paused() and not _is_any_modal_visible()
		and InputMode.should_show_touch_gamepad()
	)
	if should_show:
		_touch_gamepad.visible = true
	else:
		if _touch_gamepad.visible:
			_touch_gamepad.visible = false
		_touch_gamepad.reset_state()
	if was_visible != _touch_gamepad.visible:
		_request_ui_redraw()


func _on_mode_changed(_mode: int) -> void:
	_update_touch_gamepad()


func _on_config_changed(key: String) -> void:
	if key == "touch_controls" or key == "touch_opacity" or key == "touch_scale" or key == "touch_haptics":
		_update_touch_gamepad()
		if _touch_gamepad != null:
			_touch_gamepad.queue_redraw()
	elif key == "body_text_size":
		_apply_player_body_fonts()
	elif key == "flash_guard" or key == "shader_default" or key == "shader_profiles":
		_apply_effects_config()
	elif key == "rewind_enabled" or key == "rewind_interval_frames" or key == "rewind_budget_mb":
		if host != null:
			host.set_rewind_enabled(Config.get_rewind_enabled())
			host.set_rewind_interval_frames(Config.get_rewind_interval_frames())
			host.set_rewind_budget_bytes(Config.get_rewind_budget_bytes())


func _apply_player_body_fonts() -> void:
	var size := Config.get_body_text_size()
	if _error_message != null:
		MimiThemeFactory.style_body(_error_message, size)
	if _onboarding_label != null:
		MimiThemeFactory.style_body(_onboarding_label, size)
		_fit_overlay_label(_onboarding_label)
	if _core_message_label != null:
		MimiThemeFactory.style_body(_core_message_label, size)
		if _core_message_label.visible:
			_fit_overlay_label(_core_message_label, 0.0, 3)
	if _pause_menu != null and _pause_menu.has_method("set_body_text_size"):
		_pause_menu.set_body_text_size(size)
	_request_ui_redraw()


func _on_locale_changed() -> void:
	if _start_error != null and _start_error.visible:
		_refresh_error_text()
	_request_ui_redraw()


func _push_input() -> void:
	if host == null or _bridge == null:
		return
	_pad_refresh_counter += 1
	if _pad_refresh_counter >= 30 or _cached_pads.is_empty():
		_pad_refresh_counter = 0
		_cached_pads = PackedInt32Array(Input.get_connected_joypads())
	var previous_ports := _active_ports
	_next_ports.clear()
	var pad_count := mini(_cached_pads.size(), 8)
	var binding_count := _pad_button_retro.size()
	for pad_index in pad_count:
		var port: int = _port_order[pad_index] if pad_index < _port_order.size() else pad_index
		_next_ports[port] = true
		var buttons: Dictionary = _button_scratch[pad_index]
		var sticks: Dictionary = _stick_scratch[pad_index]
		buttons.clear()
		sticks[0] = Vector2.ZERO
		sticks[1] = Vector2.ZERO
		var device := int(_cached_pads[pad_index])
		for binding_index in binding_count:
			var code := _pad_button_code[binding_index]
			if code < 0:
				continue
			var pressed := false
			var kind := _pad_button_value[binding_index]
			if kind == 0:
				pressed = Input.is_joy_button_pressed(device, code)
			else:
				pressed = Input.get_joy_axis(device, code) * float(kind) >= 0.5
			if pressed:
				buttons[_pad_button_retro[binding_index]] = true
		var left := Vector2(Input.get_joy_axis(device, JOY_AXIS_LEFT_X), Input.get_joy_axis(device, JOY_AXIS_LEFT_Y))
		if left.length() >= ANALOG_DEADZONE:
			sticks[0] = Vector2(clampf(left.x, -1.0, 1.0), clampf(left.y, -1.0, 1.0))
		var right := Vector2(Input.get_joy_axis(device, JOY_AXIS_RIGHT_X), Input.get_joy_axis(device, JOY_AXIS_RIGHT_Y))
		if right.length() >= ANALOG_DEADZONE:
			sticks[1] = Vector2(clampf(right.x, -1.0, 1.0), clampf(right.y, -1.0, 1.0))
		if port == 0:
			_append_keyboard_touch(buttons, sticks)
		_bridge.push_input(buttons, sticks, port)
	if not _next_ports.has(0):
		_next_ports[0] = true
		var port0_buttons: Dictionary = _button_scratch[7]
		var port0_sticks: Dictionary = _stick_scratch[7]
		port0_buttons.clear()
		port0_sticks[0] = Vector2.ZERO
		port0_sticks[1] = Vector2.ZERO
		_append_keyboard_touch(port0_buttons, port0_sticks)
		_bridge.push_input(port0_buttons, port0_sticks, 0)
	for stale_port: Variant in previous_ports:
		var port_value := int(stale_port)
		if not _next_ports.has(port_value):
			var empty_buttons: Dictionary = _button_scratch[7]
			empty_buttons.clear()
			_bridge.push_input(empty_buttons, { 0: Vector2.ZERO, 1: Vector2.ZERO }, port_value)
	_active_ports = _next_ports
	_next_ports = previous_ports


func _rebuild_keyboard_key_cache() -> void:
	_keyboard_key_codes.clear()
	_keyboard_key_physical.clear()
	_keyboard_key_retro.clear()
	for entry: Dictionary in _keyboard_game_buttons:
		var action := str(entry["action"])
		var retro := int(entry["retro"])
		if not InputMap.has_action(action):
			continue
		for raw_event: InputEvent in InputMap.action_get_events(action):
			if not raw_event is InputEventKey:
				continue
			var key := raw_event as InputEventKey
			if key.physical_keycode != 0:
				_keyboard_key_codes.append(key.physical_keycode)
				_keyboard_key_physical.append(1)
				_keyboard_key_retro.append(retro)
			elif key.keycode != 0:
				_keyboard_key_codes.append(key.keycode)
				_keyboard_key_physical.append(0)
				_keyboard_key_retro.append(retro)


func _append_keyboard_touch(buttons: Dictionary, sticks: Dictionary) -> void:
	var key_count := _keyboard_key_codes.size()
	for key_index in key_count:
		var code := _keyboard_key_codes[key_index]
		var pressed := false
		if _keyboard_key_physical[key_index] != 0:
			pressed = Input.is_physical_key_pressed(code)
		else:
			pressed = Input.is_key_pressed(code)
		if pressed:
			buttons[_keyboard_key_retro[key_index]] = true
	if _touch_gamepad != null and _touch_gamepad.visible:
		for button in 16:
			if _touch_gamepad.is_button_down(button):
				buttons[int(_retropad_overrides.get(button, button))] = true
		var touch_left: Vector2 = _touch_gamepad.get_stick(0)
		if touch_left != Vector2.ZERO:
			sticks[0] = touch_left
		var touch_right: Vector2 = _touch_gamepad.get_stick(1)
		if touch_right != Vector2.ZERO:
			sticks[1] = touch_right


func _video_rect() -> Rect2:
	if display == null:
		return GameGeometry.fit_rect(Vector2(480, 270), Vector2.ZERO, _video_geometry, Config.get_aspect_mode())
	var area := display.size
	if area.x <= 0.0 or area.y <= 0.0:
		area = Vector2(480, 270)
	if display.texture == null:
		return Rect2(display.position, area)
	var fitted := GameGeometry.fit_rect(area, display.texture.get_size(), _video_geometry, Config.get_aspect_mode())
	return Rect2(display.position + fitted.position, fitted.size)


func _on_geometry_changed(geometry: Dictionary) -> void:
	_video_geometry = geometry.duplicate(true)
	if video_geometry_sink.is_valid():
		video_geometry_sink.call(_video_geometry)


func _on_core_message(text: String) -> void:
	_show_core_message(text)


func _show_core_message(text: String) -> void:
	if _core_message_label == null:
		return
	_core_message_label.text = Locale.t("player.core_message", [text])
	_core_message_label.visible = true
	_fit_overlay_label(_core_message_label, 0.0, 3)
	_core_message_frames = 240
	_request_ui_redraw()


## Pushes the current logical game-video rect to the touch gamepad and the
## start-error modal; the App uses the same pure PlayerLayout for GameSurface.
func _update_video_area() -> void:
	if _touch_gamepad == null:
		return
	var tex_size := Vector2.ZERO
	if display != null and display.texture != null:
		tex_size = display.texture.get_size()
	var rect := PlayerLayout.video_rect(Ui.size, Ui.insets, tex_size, _video_geometry, Config.get_aspect_mode())
	_touch_gamepad.set_video_rect(rect)


func _on_ui_changed() -> void:
	if _onboarding_label != null and _onboarding_label.visible:
		_fit_overlay_label(_onboarding_label)
	if _core_message_label != null and _core_message_label.visible:
		_fit_overlay_label(_core_message_label, 0.0, 3)
	if _start_error != null and _start_error.has_method("fit_to_ui"):
		_start_error.fit_to_ui(0.72, 0.62, 280.0, 620.0)
		if _start_error.visible:
			_refresh_error_text()
	_update_video_area()
	_request_ui_redraw()


func _grab_thumb_image() -> Image:
	if display == null or display.texture == null:
		return null
	var image := display.texture.get_image()
	if image == null or image.is_empty():
		return null
	image.resize(THUMB_SIZE.x, THUMB_SIZE.y, Image.INTERPOLATE_NEAREST)
	return image


func _get_playtime() -> int:
	if _bridge == null:
		return 0
	return int(_bridge.playtime)


func get_debug_summary() -> Dictionary:
	var pad_state: Dictionary = _touch_gamepad.get_ui_state() if _touch_gamepad != null else {}
	var layout: Dictionary = pad_state.get("layout", {})
	var rects: Array = []
	for raw: Variant in layout.get("buttons", []):
		var b: Dictionary = raw
		var r: Rect2 = b.get("rect", Rect2())
		var label_key := str(b.get("label_key", ""))
		var button_label := Locale.t(label_key) if not label_key.is_empty() else str(b.get("label", ""))
		rects.append({ "id": str(b.get("id", "")), "label": button_label, "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y })
	var pressed_keys: Array = []
	for retro: Variant in (pad_state.get("pressed", {}) as Dictionary).keys():
		pressed_keys.append(int(retro))
	var effective_shader: Dictionary = Config.get_effective_shader_profile(_game_key)
	var effective_scaler: Dictionary = effective_shader.get("scaler", {})
	var flash_ui: Dictionary = _flash_guard.get_ui_state()
	var flash_metric: Dictionary = host.get_flash_metric() if host != null else { "frame": -1 }
	var gallery_confirm := false
	if _gallery != null and _gallery.visible:
		var gst: Variant = _gallery.call("get_ui_state")
		if gst is Dictionary:
			var cnode: Variant = (gst as Dictionary).get("confirm", null)
			gallery_confirm = cnode != null and cnode is CanvasItem and (cnode as CanvasItem).visible
	var pause_buttons: Array = []
	if _pause_menu != null:
		var pst: Dictionary = _pause_menu.call("get_ui_state")
		var pbtns: Array = pst.get("buttons", [])
		var ids := ["resume", "gallery", "rewind", "shaders", "core_settings", "cheats", "fast_forward", "reset", "exit"]
		pause_buttons = _rect_list(pbtns, ids)
	var confirm_info := {}
	for modal: Variant in [_confirm_modal, _start_error]:
		if modal != null and modal is CanvasItem and (modal as CanvasItem).visible:
			var mst: Variant = modal.call("get_ui_state") if modal.has_method("get_ui_state") else {}
			if modal == _confirm_modal:
				var cst: Dictionary = _confirm_modal.call("get_ui_state")
				confirm_info = {
					"source": "player",
					"title": str((cst.get("title", null) as Label).text) if cst.get("title", null) is Label else "",
					"confirm": _control_rect(cst.get("confirm_button", null)),
					"cancel": _control_rect(cst.get("cancel_button", null)),
				}
			elif mst is Dictionary and mst.has("panel"):
				confirm_info = { "error_panel": _control_rect(mst.get("panel", null)) }
	var gallery_buttons: Array = []
	var gallery_slots: Array = []
	var rewind_buttons: Array = []
	var shader_buttons: Array = []
	var core_options_buttons: Array = []
	if _gallery != null:
		var gst2: Dictionary = _gallery.call("get_ui_state")
		gallery_buttons = _rect_list(
			[gst2.get("primary_button", null), gst2.get("overwrite_button", null), gst2.get("delete_button", null), gst2.get("back_button", null)],
			["primary", "overwrite", "delete", "back"]
		)
		if _gallery.visible:
			gallery_slots = _rect_list(gst2.get("slot_cards", []), ["0", "1", "2", "3"])
			var gc: Variant = gst2.get("confirm", null)
			if gc != null and gc is CanvasItem and (gc as CanvasItem).visible and gc.has_method("get_ui_state"):
				var gcu: Dictionary = gc.call("get_ui_state")
				confirm_info = {
					"source": "gallery",
					"title": str((gcu.get("title", null) as Label).text) if gcu.get("title", null) is Label else "",
					"confirm": _control_rect(gcu.get("confirm_button", null)),
					"cancel": _control_rect(gcu.get("cancel_button", null)),
				}
	var core_options_scope := ""
	var core_options_scope_rect := {}
	var core_options_values := {}
	var core_options_first_label := ""
	if _core_options_panel != null and _core_options_panel.visible:
		var cst: Dictionary = _core_options_panel.call("get_ui_state")
		core_options_buttons = _rect_list(
			[cst.get("reset_button", null), cst.get("close_button", null)],
			["reset", "close"]
		)
		core_options_scope = str(cst.get("scope", ""))
		core_options_values = (cst.get("values", {}) as Dictionary).duplicate(true)
		core_options_scope_rect = _control_rect(cst.get("scope_row", null))
		var localized_defs: Array = cst.get("localized_definitions", [])
		if not localized_defs.is_empty() and localized_defs[0] is Dictionary:
			core_options_first_label = str((localized_defs[0] as Dictionary).get("label", ""))
	if _rewind_panel != null:
		var rst: Dictionary = _rewind_panel.call("get_ui_state")
		rewind_buttons = _rect_list(
			[rst.get("prev_button", null), rst.get("restore_button", null), rst.get("next_button", null), rst.get("back_button", null)],
			["prev", "restore", "next", "back"]
		)
	if _shader_panel != null and _shader_panel.visible:
		var sst: Dictionary = _shader_panel.call("get_ui_state")
		shader_buttons = _rect_list(
			[sst.get("reset_button", null), sst.get("close_button", null)],
			["reset", "close"]
		)
	var cheat_entries_debug: Array = []
	for raw_entry: Variant in Config.get_cheat_entries(_cheat_key):
		if raw_entry is Dictionary:
			var entry: Dictionary = raw_entry
			cheat_entries_debug.append({
				"name": str(entry.get("name", "")),
				"code": str(entry.get("code", "")),
				"enabled": bool(entry.get("enabled", false)),
			})
	var cheat_toggle_buttons: Array = []
	var cheat_remove_buttons: Array = []
	var cheat_action_buttons: Array = []
	var cheat_add_buttons: Array = []
	var cheat_add_open := false
	var cheat_keyboard_open := false
	var cheat_status := ""
	var cheat_dialog_status := ""
	var cheat_name := ""
	var cheat_code := ""
	var cheat_title_text := ""
	var cheat_toggle_labels: Array = []
	var cheat_import_text := ""
	var cheat_add_text := ""
	var cheat_name_text := ""
	var cheat_code_text := ""
	var cheat_keyboard: Dictionary = {}
	if _cheats_panel != null and _cheats_panel.visible:
		var chst: Dictionary = _cheats_panel.call("get_ui_state")
		var toggles: Array = chst.get("toggle_buttons", [])
		var removes: Array = chst.get("remove_buttons", [])
		var toggle_ids: Array = []
		var remove_ids: Array = []
		for i in toggles.size():
			toggle_ids.append(str(i))
			remove_ids.append(str(i))
		cheat_toggle_buttons = _rect_list(toggles, toggle_ids)
		cheat_remove_buttons = _rect_list(removes, remove_ids)
		cheat_action_buttons = _rect_list(
			[chst.get("import_button", null), chst.get("add_button", null), chst.get("close_button", null)],
			["import", "add", "close"]
		)
		cheat_add_open = bool(chst.get("add_open", false))
		cheat_keyboard_open = bool(chst.get("keyboard_open", false))
		cheat_status = str(chst.get("status_key", ""))
		cheat_dialog_status = str((chst.get("dialog_status", null) as Label).text) if chst.get("dialog_status", null) is Label else ""
		cheat_name = str(chst.get("add_name", ""))
		cheat_code = str(chst.get("add_code", ""))
		cheat_title_text = str(chst.get("title_text", ""))
		cheat_toggle_labels = chst.get("toggle_labels", [])
		cheat_import_text = str(chst.get("import_text", ""))
		cheat_add_text = str(chst.get("add_text", ""))
		cheat_name_text = str(chst.get("name_text", ""))
		cheat_code_text = str(chst.get("code_text", ""))
		if cheat_keyboard_open:
			var kb: Variant = _cheats_panel.call("keyboard_debug")
			if kb is Dictionary:
				cheat_keyboard = kb
		if cheat_add_open:
			cheat_add_buttons = _rect_list(
				[chst.get("name_button", null), chst.get("code_button", null), chst.get("save_button", null), chst.get("cancel_button", null)],
				["name", "code", "save", "cancel"]
			)
	return {
		"cheat_entries": cheat_entries_debug,
		"cheats_panel_open": _cheats_panel != null and _cheats_panel.visible,
		"cheat_toggle_buttons": cheat_toggle_buttons,
		"cheat_remove_buttons": cheat_remove_buttons,
		"cheat_action_buttons": cheat_action_buttons,
		"cheat_add_open": cheat_add_open,
		"cheat_keyboard_open": cheat_keyboard_open,
		"cheat_add_buttons": cheat_add_buttons,
		"cheat_status": cheat_status,
		"cheat_dialog_status": cheat_dialog_status,
		"cheat_name": cheat_name,
		"cheat_code": cheat_code,
		"cheat_title_text": cheat_title_text,
		"cheat_toggle_labels": cheat_toggle_labels,
		"cheat_import_text": cheat_import_text,
		"cheat_add_text": cheat_add_text,
		"cheat_name_text": cheat_name_text,
		"cheat_code_text": cheat_code_text,
		"cheat_keyboard": cheat_keyboard,
		"gallery_confirm": gallery_confirm,
		"pause_buttons": pause_buttons,
		"gallery_buttons": gallery_buttons,
		"gallery_slots": gallery_slots,
		"rewind_buttons": rewind_buttons,
		"shader_buttons": shader_buttons,
		"core_options_buttons": core_options_buttons,
		"core_options_scope": core_options_scope,
		"core_options_scope_rect": core_options_scope_rect,
		"core_options_values": core_options_values,
		"core_options_first_label": core_options_first_label,
		"resume_loaded": _resume_loaded_from_snapshot,
		"resume_capture_pending": _resume_capture_pending,
		"resume_load_pending": _resume_load_pending,
		"resume_available": _state_store != null and _state_store.has_resume_state(),
		"confirm_modal": confirm_info,
		"error_visible": _start_error != null and _start_error.visible,
		"error_key": _error_key,
		"error_raw": _error_raw,
		"shader_scaler": str(effective_scaler.get("id", "")),
		"shader_effects": (effective_shader.get("effects", []) as Array).size(),
		"shader_override": not Config.get_shader_profile(_game_key).is_empty(),
		"shader_panel_open": _shader_panel != null and _shader_panel.visible,
		"shader_focus": str(_shader_panel.call("get_focus_id_for_debug")) if _shader_panel != null and _shader_panel.has_method("get_focus_id_for_debug") else "",
		"flash_guard_mode": _flash_guard_mode,
		"flash_exposure": float(flash_ui.get("gain", 1.0)),
		"flash_hold": int(flash_ui.get("hold", 0)),
		"flash_last_frame": _last_flash_frame,
		"flash_metric_frame": int(flash_metric.get("frame", -1)),
		"flash_mean_luma": float(flash_metric.get("mean_luma", 0.0)),
		"flash_bright_area": float(flash_metric.get("bright_area", 0.0)),
		"flash_red_area": float(flash_metric.get("red_area", 0.0)),
		"touchpad_visible": _touch_gamepad != null and _touch_gamepad.visible,
		"touchpad_system": str(pad_state.get("system", "")),
		"touchpad_buttons": rects,
		"touchpad_dirty_requests": int(pad_state.get("dirty_requests", 0)),
		"touchpad_pressed": pressed_keys,
		"touchpad_pause_down": bool(pad_state.get("pause_down", false)),
		"touchpad_fingers": pad_state.get("finger_button", {}),
		"touchpad_finger_pause": int(pad_state.get("finger_pause", -99)),
		"input_mode": InputMode.mode,
		"input_touch_active": InputMode.touch_active,
	}


func _control_rect(control: Variant) -> Dictionary:
	if control == null or not control is Control:
		return {}
	var c := control as Control
	if not is_instance_valid(c) or not c.is_visible_in_tree():
		return {}
	var r := c.get_global_rect()
	return { "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y }


func _rect_list(controls: Array, ids: Array) -> Array:
	var out: Array = []
	for i in controls.size():
		var rect := _control_rect(controls[i])
		if rect.is_empty():
			continue
		var entry := rect.duplicate()
		entry["id"] = str(ids[i]) if i < ids.size() else str(i)
		out.append(entry)
	return out


func get_audio_stats() -> Dictionary:
	if _bridge == null:
		return { "pulled": 0, "dropped": 0 }
	return {
		"pulled": int(_bridge.audio_pulled_frames),
		"dropped": int(host.get_audio_dropped_frames()) if host != null else 0,
	}


func get_ui_state() -> Dictionary:
	return {
		"bridge": _bridge,
		"host": host,
		"state_store": _state_store,
		"pause_menu": _pause_menu,
		"gallery": _gallery,
		"rewind_panel": _rewind_panel,
		"core_options_panel": _core_options_panel,
		"shader_panel": _shader_panel,
		"cheats_panel": _cheats_panel,
		"confirm_modal": _confirm_modal,
		"touch_gamepad": _touch_gamepad,
		"start_error": _start_error,
		"error_message": _error_message,
		"error_button": _error_button,
		"error_key": _error_key,
		"error_raw": _error_raw,
		"launch": _launch,
		"onboarding_label": _onboarding_label,
		"core_message_label": _core_message_label,
		"game_key": _game_key,
		"game_profile": _game_profile,
		"capabilities": _capabilities,
		"video_geometry": _video_geometry,
		"surface_texture": _surface_texture,
		"fast_forward_toggle": _fast_forward_toggle,
		"recent_recorded": _recent_recorded,
		"recent_pending": _recent_pending,
	}
