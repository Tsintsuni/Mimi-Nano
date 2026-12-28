extends RefCounted

## Pure text-entry state for the on-screen keyboard (no nodes, easy to test).
## The cursor marks the key in the grid; typed characters always append.

enum Layer { LETTERS, UPPERCASE, SYMBOLS }

const DEFAULT_MAX_LENGTH := 512

const _LAYERS := {
	Layer.LETTERS: [
		["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
		["a", "s", "d", "f", "g", "h", "j", "k", "l"],
		["z", "x", "c", "v", "b", "n", "m"],
	],
	Layer.UPPERCASE: [
		["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
		["A", "S", "D", "F", "G", "H", "J", "K", "L"],
		["Z", "X", "C", "V", "B", "N", "M"],
	],
	Layer.SYMBOLS: [
		["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
		[":", "/", "\\", ".", "_", "-", "~", "(", ")", "+"],
		["!", "?", "&", "%", "$", "'", "\"", "[", "]", "="],
	],
}

var text: String = ""
var layer: int = Layer.LETTERS
var cursor := Vector2i.ZERO
var max_length: int = DEFAULT_MAX_LENGTH


func load_text(value: String) -> void:
	text = value
	layer = Layer.UPPERCASE if _contains_upper(value) else Layer.LETTERS
	cursor = Vector2i.ZERO


func get_rows() -> Array:
	return _LAYERS[layer]


func get_row_count() -> int:
	return (get_rows() as Array).size()


func get_cursor_key() -> String:
	var rows := get_rows()
	if cursor.y < 0 or cursor.y >= rows.size():
		return ""
	var row: Array = rows[cursor.y]
	if cursor.x < 0 or cursor.x >= row.size():
		return ""
	return str(row[cursor.x])


func move_cursor(dx: int, dy: int) -> void:
	var rows := get_rows()
	if rows.is_empty():
		return
	if dx != 0:
		var row: Array = rows[clampi(cursor.y, 0, rows.size() - 1)]
		cursor.x = wrapi(cursor.x + dx, 0, maxi(row.size(), 1))
	if dy != 0:
		cursor.y = wrapi(cursor.y + dy, 0, rows.size())
		var target: Array = rows[cursor.y]
		cursor.x = clampi(cursor.x, 0, maxi(target.size() - 1, 0))
	_clamp_cursor()


func activate_cursor() -> bool:
	return insert_char(get_cursor_key())


func insert_char(ch: String) -> bool:
	if ch.is_empty():
		return false
	var single := ch.substr(0, 1)
	var code := single.unicode_at(0)
	if code < 32 or code == 127:
		return false
	if text.length() + single.length() > max_length:
		return false
	text += single
	return true


func backspace() -> void:
	if not text.is_empty():
		text = text.substr(0, text.length() - 1)


func clear() -> void:
	text = ""


func set_layer(new_layer: int) -> void:
	if not _LAYERS.has(new_layer):
		return
	layer = new_layer
	_clamp_cursor()


## Shift cycles letters -> uppercase -> letters; from symbols it returns to
## letters.
func toggle_shift() -> void:
	if layer == Layer.LETTERS:
		set_layer(Layer.UPPERCASE)
	elif layer == Layer.UPPERCASE:
		set_layer(Layer.LETTERS)
	else:
		set_layer(Layer.LETTERS)


func toggle_symbols() -> void:
	if layer == Layer.SYMBOLS:
		set_layer(Layer.LETTERS)
	else:
		set_layer(Layer.SYMBOLS)


func is_uppercase() -> bool:
	return layer == Layer.UPPERCASE


func is_symbols() -> bool:
	return layer == Layer.SYMBOLS


func _clamp_cursor() -> void:
	var rows := get_rows()
	if rows.is_empty():
		cursor = Vector2i.ZERO
		return
	cursor.y = clampi(cursor.y, 0, rows.size() - 1)
	cursor.x = clampi(cursor.x, 0, maxi((rows[cursor.y] as Array).size() - 1, 0))


static func _contains_upper(value: String) -> bool:
	for index in value.length():
		var code := value.unicode_at(index)
		if code >= 65 and code <= 90:
			return true
	return false
