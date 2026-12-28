extends Control

## Full-canvas modal shell: opaque dim, bordered panel and a vertical content
## column. Screens add their own labels/buttons and handle the back action.
## Closing restores focus to the control that was focused when it opened.

signal closed

var panel: PanelContainer
var content: VBoxContainer

var _dim: ColorRect
var _previous_focus: Control


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

	_dim = ColorRect.new()
	_dim.color = MimiPalette.INK
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dim)

	panel = PanelContainer.new()
	add_child(panel)

	content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 4)
	panel.add_child(content)


func configure(panel_rect: Rect2) -> void:
	panel.position = panel_rect.position
	panel.size = panel_rect.size


## Responsive centered panel: width = clamp(Ui.size.x * fraction_w, min_w, max_w)
## and height = Ui.size.y * fraction_h, always inside the safe content rect.
func fit_to_ui(fraction_w: float = 0.72, fraction_h: float = 0.5, min_w: float = 280.0, max_w: float = 620.0) -> void:
	var content_rect := Ui.content_rect(12.0)
	var width := clampf(Ui.size.x * fraction_w, min_w, max_w)
	width = minf(width, content_rect.size.x)
	var height := minf(Ui.size.y * fraction_h, content_rect.size.y)
	height = maxf(height, minf(170.0, content_rect.size.y))
	var pos := content_rect.position + (content_rect.size - Vector2(width, height)) * 0.5
	configure(Rect2(pos, Vector2(width, height)))


func open(return_focus: Control = null) -> void:
	_previous_focus = return_focus
	if _previous_focus == null and is_inside_tree():
		_previous_focus = get_viewport().gui_get_focus_owner()
	visible = true


func close() -> void:
	if not visible:
		return
	visible = false
	var target := _previous_focus
	_previous_focus = null
	if _can_focus(target):
		target.grab_focus()
	closed.emit()


func _can_focus(control: Control) -> bool:
	return control != null and is_instance_valid(control) and control.is_inside_tree() and control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"dim": _dim,
		"previous_focus": _previous_focus,
	}
