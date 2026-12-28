extends Control

## Scene-backed Home carousel geometry and card pools: system rail, pooled
## game rail, title/empty labels and favorite badges. Home keeps selection,
## filtering, launch and art-request logic; this component owns card nodes.

signal system_card_pressed(index: int)
signal game_card_pressed(index: int)
signal favorite_badge_pressed(system: String, path: String, title: String)

const CardButton = preload("res://src/ui/components/card_button.gd")
const SfxFeedback = preload("res://src/ui/components/sfx_feedback.gd")

@onready var system_row: Control = $SystemRow
@onready var game_row: Control = $GameRow
@onready var game_title: Label = $GameTitle
@onready var empty_label: Label = $EmptyLabel

var game_card_pool: Array = []


func clear_systems() -> void:
	for child: Node in system_row.get_children():
		system_row.remove_child(child)
		child.queue_free()


func add_system_card(text: String, position: Vector2, card_size: Vector2, selected: bool, tag_color: Color, index: int) -> void:
	var card := CardButton.new()
	card.position = position
	card.size = card_size
	card.selected = selected
	card.set_caption(text)
	card.set_tag_color(tag_color)
	card.set_meta("kind", "system")
	card.set_meta("index", index)
	card.pressed.connect(func() -> void: system_card_pressed.emit(index))
	system_row.add_child(card)


func begin_game_refresh() -> void:
	# Three pooled cards are updated in place (no node churn while browsing).
	for pooled: Variant in game_card_pool:
		var pooled_control := pooled as Control
		pooled_control.visible = false
		pooled_control.set_meta("index", -1)
		pooled_control.set_meta("kind", "")


func ensure_game_card(slot: int) -> CardButton:
	while game_card_pool.size() <= slot:
		var card := CardButton.new()
		card.focus_mode = Control.FOCUS_NONE
		card.visible = false
		card.pressed.connect(_on_pooled_game_pressed.bind(card))
		game_row.add_child(card)
		game_card_pool.append(card)
	return game_card_pool[slot] as CardButton


func _on_pooled_game_pressed(card: CardButton) -> void:
	if not card.visible:
		return
	game_card_pressed.emit(int(card.get_meta("index", 0)))


func clear_card_badge(card: CardButton) -> void:
	for child: Node in card.get_children():
		if child.has_meta("kind") and str(child.get_meta("kind")) == "favorite_badge":
			card.remove_child(child)
			child.queue_free()


func configure_favorite_badge(card: Button, card_size: Vector2, system: String, path: String, title: String) -> void:
	if system.is_empty() or path.is_empty():
		return
	var favorite := Library.is_favorite(system, path)
	var badge := Button.new()
	badge.name = "FavoriteBadge"
	badge.focus_mode = Control.FOCUS_NONE
	badge.mouse_filter = Control.MOUSE_FILTER_STOP
	badge.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	badge.set_meta("kind", "favorite_badge")
	badge.set_meta("system", system)
	badge.set_meta("path", path)
	badge.position = Vector2(card_size.x - 34.0, card_size.y - 18.0)
	badge.size = Vector2(28.0, 12.0)
	badge.text = Locale.t("home.favorite_badge")
	var normal_style := MimiThemeFactory.flat_box(
		MimiPalette.DEEP if favorite else MimiPalette.INK,
		MimiPalette.ACCENT if favorite else MimiPalette.STEEL,
		1, 0
	)
	var hover_style := MimiThemeFactory.flat_box(MimiPalette.DEEP, MimiPalette.WHITE, 1, 0)
	var pressed_style := MimiThemeFactory.flat_box(MimiPalette.ACCENT, MimiPalette.WHITE, 1, 0)
	badge.add_theme_stylebox_override("normal", normal_style)
	badge.add_theme_stylebox_override("hover", hover_style)
	badge.add_theme_stylebox_override("pressed", pressed_style)
	badge.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	badge.add_theme_color_override("font_color", MimiPalette.WHITE if favorite else MimiPalette.MIST)
	badge.add_theme_color_override("font_hover_color", MimiPalette.WHITE)
	badge.add_theme_color_override("font_pressed_color", MimiPalette.INK)
	badge.pressed.connect(func() -> void: favorite_badge_pressed.emit(system, path, title))
	SfxFeedback.attach(badge, "toggle")
	card.add_child(badge)
