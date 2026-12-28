extends RefCounted

## Pure text measurement/wrapping helpers for the fixed-width Press Start 2P
## UI. Uses the actual Font resource when available so layout code and tests
## share the same metrics at every window scale and body-text size.

const MimiThemeFactoryScript = preload("res://src/theme/theme_factory.gd")


static func _font(font: Font = null) -> Font:
	if font != null:
		return font
	return MimiThemeFactoryScript.ui_font()


static func measure(text: String, font_size: int = MimiThemeFactoryScript.FONT_SIZE, font: Font = null) -> float:
	var resolved := _font(font)
	if resolved == null:
		return text.length() * float(font_size)
	return ceilf(resolved.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)


static func text_fits(text: String, max_width: float, font_size: int = MimiThemeFactoryScript.FONT_SIZE, font: Font = null) -> bool:
	return max_width > 0.0 and measure(text, font_size, font) <= max_width


## Greedy word wrapping matching Label's AUTOWRAP_WORD_SMART enough for
## layout sizing. Overlong words are split by characters.
static func line_count(text: String, max_width: float, font_size: int = MimiThemeFactoryScript.FONT_SIZE, font: Font = null) -> int:
	if text.is_empty() or max_width <= 0.0:
		return 0
	var total := 0
	for paragraph: String in text.split("\n"):
		if paragraph.is_empty():
			total += 1
			continue
		var current := ""
		for word: String in paragraph.split(" ", false):
			if measure(word, font_size, font) > max_width:
				if not current.is_empty():
					total += 1
					current = ""
				for character: String in word:
					if not current.is_empty() and not text_fits(current + character, max_width, font_size, font):
						total += 1
						current = ""
					current += character
				continue
			var candidate := word if current.is_empty() else current + " " + word
			if text_fits(candidate, max_width, font_size, font):
				current = candidate
			else:
				if not current.is_empty():
					total += 1
				current = word
		if not current.is_empty():
			total += 1
	return total


## Greedy word wrap returning text with explicit newlines. Used for labels
## inside containers where relying on Label autowrap would report a huge
## minimum height while the label width is still zero (which inflates dialogs
## and pushes buttons off-screen). Keeps existing paragraph breaks.
static func wrap_text(text: String, max_width: float, font_size: int = MimiThemeFactoryScript.FONT_SIZE, font: Font = null) -> String:
	if text.is_empty() or max_width <= 0.0:
		return text
	var out_lines: Array[String] = []
	for paragraph: String in text.split("\n"):
		if paragraph.is_empty():
			out_lines.append("")
			continue
		var current := ""
		for word: String in paragraph.split(" ", false):
			if measure(word, font_size, font) > max_width:
				if not current.is_empty():
					out_lines.append(current)
					current = ""
				var chunk := ""
				for character: String in word:
					if not chunk.is_empty() and not text_fits(chunk + character, max_width, font_size, font):
						out_lines.append(chunk)
						chunk = ""
					chunk += character
				current = chunk
				continue
			var candidate := word if current.is_empty() else current + " " + word
			if text_fits(candidate, max_width, font_size, font):
				current = candidate
			else:
				if not current.is_empty():
					out_lines.append(current)
				current = word
		if not current.is_empty():
			out_lines.append(current)
	return "\n".join(out_lines)


## Height needed to show every wrapped line, including optional vertical
## padding. Uses the font's own line height so it tracks Press Start 2P.
static func required_height(text: String, max_width: float, font_size: int = MimiThemeFactoryScript.FONT_SIZE, font: Font = null, vertical_padding: float = 0.0) -> float:
	var lines := line_count(text, max_width, font_size, font)
	var resolved := _font(font)
	var line_height := float(font_size)
	if resolved != null:
		line_height = resolved.get_height(font_size)
	elif lines > 0:
		line_height = float(font_size)
	return ceilf(float(lines) * line_height + vertical_padding)


## Minimum width for a button label plus horizontal breathing room, never
## below `minimum_width`.
static func button_min_width(text: String, font_size: int = MimiThemeFactoryScript.FONT_SIZE, horizontal_padding: float = 10.0, minimum_width: float = 0.0, font: Font = null) -> float:
	return maxf(minimum_width, measure(text, font_size, font) + horizontal_padding)


## Largest font size in [minimum_size, preferred_size] that fits on one line.
static func fit_font_size(text: String, max_width: float, preferred_size: int = MimiThemeFactoryScript.FONT_SIZE, minimum_size: int = 7, font: Font = null) -> int:
	for size in range(preferred_size, minimum_size - 1, -1):
		if text_fits(text, max_width, size, font):
			return size
	return minimum_size
