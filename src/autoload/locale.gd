extends Node

## Translation service for the UI. Strings live in one CSV catalog
## (keys,en,es_MX) and can be switched live without restarting.
## Resolution order for the starting language: MIMI_LOCALE env, saved config,
## OS locale (any Spanish locale maps to Mexican Spanish, others to English).

signal locale_changed

const CATALOG_PATH := "res://src/i18n/strings.csv"
const SUPPORTED_LOCALES: Array[String] = ["en", "es_MX"]
## Mexican Spanish is the default and fallback. English is only used when the
## user explicitly selects it in Settings (or MIMI_LOCALE=en in dev/tests).
const FALLBACK_LOCALE := "es_MX"
const LOCALE_NAMES := {
	"en": "English",
	"es_MX": "Español (México)",
}

var current_locale: String = "en"

var _catalog: Dictionary = {}
var _translations: Dictionary = {}
var _using_translations := false
var _warned_missing: Dictionary = {}
var _duplicates: Array[String] = []
var _load_error := ""


func _ready() -> void:
	_load_catalog()
	current_locale = _resolve_initial()
	Config.changed.connect(_on_config_changed)


## Maps any OS locale tag (es, es_MX, es-MX, es_AR, en_US, ...) to a
## supported Mimi locale.
static func locale_for_os(raw: String) -> String:
	var normalized := raw.strip_edges().replace("-", "_").to_lower()
	if normalized == "es" or normalized.begins_with("es_"):
		return "es_MX"
	if normalized == "en" or normalized.begins_with("en_"):
		return "en"
	return FALLBACK_LOCALE


func is_supported(locale: String) -> bool:
	return locale in SUPPORTED_LOCALES


func get_supported_locales() -> Array[String]:
	var copy: Array[String] = []
	copy.assign(SUPPORTED_LOCALES)
	return copy


func get_locale_display_name(locale: String) -> String:
	return str(LOCALE_NAMES.get(locale, locale))


func set_locale(locale: String) -> bool:
	if not is_supported(locale):
		return false
	Config.set_locale(locale)
	if current_locale != locale:
		current_locale = locale
		_mark_changed()
	return true


## Translates a key. Optional args are applied with GDScript `%` formatting
## (Array) or named `format` placeholders (Dictionary).
func t(key: String, args: Variant = null) -> String:
	var text := _lookup(current_locale, key)
	if text.is_empty():
		# Do not spam every frame if a key is missing; warn once.
		if not _warned_missing.has(key):
			_warned_missing[key] = true
			push_warning("Locale: missing translation key '%s'." % key)
		return key
	if args == null:
		return text
	if args is Array:
		var values: Array = args
		if values.is_empty():
			return text
		if _placeholder_count(text) != values.size():
			if not _warned_missing.has("args:" + key):
				_warned_missing["args:" + key] = true
				push_warning("Locale: argument count mismatch for key '%s' (%d placeholders, %d args)." % [key, _placeholder_count(text), values.size()])
			return text
		return text % values
	if args is Dictionary:
		return text.format(args)
	return text % args


func has_key(key: String) -> bool:
	return not _lookup(FALLBACK_LOCALE, key).is_empty()


static func _placeholder_count(text: String) -> int:
	var count := 0
	var index := 0
	while index < text.length():
		if text[index] == "%":
			if index + 1 < text.length() and text[index + 1] == "%":
				index += 2
				continue
			count += 1
		index += 1
	return count


func get_catalog_size(locale: String) -> int:
	return int((_catalog.get(locale, {}) as Dictionary).size())


func get_catalog_keys(locale: String = FALLBACK_LOCALE) -> Array[String]:
	var keys: Array[String] = []
	var entries: Dictionary = _catalog.get(locale, {})
	for key: Variant in entries:
		keys.append(str(key))
	keys.sort()
	return keys


## Returns human-readable issues: missing translations, empty cells,
## malformed rows, or unreadable catalog. Empty means the catalog is valid.
func validate_catalog() -> Array[String]:
	var issues: Array[String] = []
	if not _load_error.is_empty():
		issues.append(_load_error)
	for duplicate: String in _duplicates:
		issues.append("duplicate key: %s" % duplicate)
	var english: Dictionary = _catalog.get(FALLBACK_LOCALE, {})
	for locale: String in SUPPORTED_LOCALES:
		if _catalog.get(locale, null) == null:
			issues.append("missing locale column: %s" % locale)
	for raw_key: Variant in english:
		var key := str(raw_key)
		for locale: String in SUPPORTED_LOCALES:
			var entries: Dictionary = _catalog.get(locale, {})
			var value: Variant = entries.get(key, null)
			if value == null:
				issues.append("%s: missing key '%s'" % [locale, key])
			elif str(value).is_empty():
				issues.append("%s: empty text for '%s'" % [locale, key])
	for locale: String in SUPPORTED_LOCALES:
		for raw_key: Variant in _catalog.get(locale, {}):
			if not english.has(str(raw_key)):
				issues.append("%s: key '%s' is missing from %s" % [locale, raw_key, FALLBACK_LOCALE])
	return issues


## Public for tests: parses the CSV format used by the catalog.
static func parse_csv(text: String) -> Array[PackedStringArray]:
	var rows: Array[PackedStringArray] = []
	var row := PackedStringArray()
	var field := ""
	var in_quotes := false
	var index := 0
	var length := text.length()
	while index < length:
		var ch := text[index]
		if in_quotes:
			if ch == '"':
				if index + 1 < length and text[index + 1] == '"':
					field += '"'
					index += 1
				else:
					in_quotes = false
			else:
				field += ch
		elif ch == '"':
			in_quotes = true
		elif ch == ',':
			row.append(field)
			field = ""
		elif ch == '\r':
			pass
		elif ch == '\n':
			row.append(field)
			field = ""
			if not _is_empty_row(row):
				rows.append(row)
			row = PackedStringArray()
		else:
			field += ch
		index += 1
	if not field.is_empty() or not row.is_empty():
		row.append(field)
		if not _is_empty_row(row):
			rows.append(row)
	return rows


static func _is_empty_row(row: PackedStringArray) -> bool:
	for field: String in row:
		if not field.is_empty():
			return false
	return true


func _resolve_initial() -> String:
	var env := OS.get_environment("MIMI_LOCALE").strip_edges()
	if is_supported(env):
		return env
	var configured := Config.get_locale()
	if is_supported(configured):
		return configured
	# Touch-first Spanish priority: fresh installs start in Mexican Spanish
	# regardless of the browser/OS language. English stays one tap away in
	# Settings -> Idioma.
	return "es_MX"


func _on_config_changed(key: String) -> void:
	if key != "locale":
		return
	var configured := Config.get_locale()
	if not is_supported(configured) or configured == current_locale:
		return
	current_locale = configured
	_mark_changed()


func _mark_changed() -> void:
	_warned_missing.clear()
	locale_changed.emit()


## Public test hooks for the translation-resource fallback path.
func set_catalog_for_test(catalog: Dictionary) -> void:
	_catalog = catalog.duplicate(true)


func is_using_translation_fallback() -> bool:
	return _using_translations


## Test hooks for the exported-build translation-resource fallback path.
func load_translations_for_test() -> void:
	_load_translations()


func lookup_for_test(locale: String, key: String) -> String:
	return _lookup(locale, key)


func _lookup(locale: String, key: String) -> String:
	var entries: Dictionary = _catalog.get(locale, {})
	if entries.has(key):
		return str(entries[key])
	if locale != FALLBACK_LOCALE:
		var fallback: Dictionary = _catalog.get(FALLBACK_LOCALE, {})
		if fallback.has(key):
			return str(fallback[key])
	# Exported builds contain the import-generated Translation resources rather
	# than the raw CSV source (which remains the single source for dev/tests).
	if _using_translations:
		var translation: Translation = _translations.get(locale, null)
		if translation != null:
			var message := translation.get_message(key)
			if not message.is_empty():
				return message
		if locale != FALLBACK_LOCALE:
			var fallback_translation: Translation = _translations.get(FALLBACK_LOCALE, null)
			if fallback_translation != null:
				return fallback_translation.get_message(key)
	return ""


func _load_catalog() -> void:
	_catalog = {}
	_translations = {}
	_using_translations = false
	_duplicates = []
	_load_error = ""
	for locale: String in SUPPORTED_LOCALES:
		_catalog[locale] = {}
	if not FileAccess.file_exists(CATALOG_PATH):
		_load_translations()
		return
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	var rows := parse_csv(text)
	if rows.size() < 2:
		_load_error = "catalog has no data rows"
		push_error("Locale: " + _load_error)
		return
	var header := rows[0]
	var columns: Dictionary = {}
	for column in range(1, header.size()):
		columns[header[column].strip_edges()] = column
	for locale: String in SUPPORTED_LOCALES:
		if not columns.has(locale):
			_load_error = "catalog header lacks column '%s'" % locale
			push_error("Locale: " + _load_error)
			return
	var seen_keys: Dictionary = {}
	for row_index in range(1, rows.size()):
		var row := rows[row_index]
		var key := row[0].strip_edges() if row.size() > 0 else ""
		if key.is_empty():
			_load_error = "row %d has an empty key" % (row_index + 1)
			continue
		if seen_keys.has(key):
			_duplicates.append(key)
		seen_keys[key] = true
		for locale: String in SUPPORTED_LOCALES:
			var column: int = int(columns[locale])
			(_catalog[locale] as Dictionary)[key] = row[column] if column < row.size() else ""


func _load_translations() -> void:
	# Godot imports src/i18n/strings.csv into per-locale .translation resources
	# and packs those instead of the raw CSV. Use them as the runtime catalog in
	# exported builds; the CSV stays the single source and is used when present.
	for locale: String in SUPPORTED_LOCALES:
		var path := "res://src/i18n/strings.%s.translation" % locale
		var resource: Variant = load(path) if ResourceLoader.exists(path) else null
		if resource is Translation:
			_translations[locale] = resource
		else:
			_load_error = "catalog not found: %s (and no %s)" % [CATALOG_PATH, path]
			push_error("Locale: " + _load_error)
			return
	_using_translations = true


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"catalog": _catalog,
		"translations": _translations,
		"using_translations": _using_translations,
		"warned_missing": _warned_missing,
		"duplicates": _duplicates,
		"load_error": _load_error,
	}
