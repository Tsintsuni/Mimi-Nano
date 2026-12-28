extends RefCounted

## Pure catalog of the built-in stackable shaders. A profile is:
##   { "scaler": { "id": "nearest", "params": {} },
##     "effects": [ { "id": "crt", "enabled": true, "params": { "strength": "0.55" } } ],
##     "flash_guard": "inherit" }  # only on per-game overrides
## The scaler is a single input stage; enabled effects form an ordered stack.
## Flash Guard is a fixed final stage handled outside the editable stack.

const MAX_EFFECTS := 4
const SHADER_DIR := "res://src/ui/shaders/"

const SCALERS := [
	{ "id": "none", "label_key": "shader.scaler_none", "info_key": "shader.info_none", "shader": "", "params": [] },
	{ "id": "nearest", "label_key": "shader.scaler_nearest", "info_key": "shader.info_nearest", "shader": "", "params": [] },
	{ "id": "bilinear", "label_key": "shader.scaler_bilinear", "info_key": "shader.info_bilinear", "shader": "bilinear.gdshader", "params": [] },
	{ "id": "sharp_bilinear", "label_key": "shader.scaler_sharp", "info_key": "shader.info_sharp", "shader": "sharp_bilinear.gdshader", "params": [
		{ "key": "sharpness", "default": "1.8", "choices": ["1.2", "1.8", "2.5"] },
	] },
	{ "id": "scale2x", "label_key": "shader.scaler_scale2x", "info_key": "shader.info_scale", "shader": "scale2x.gdshader", "params": [
		{ "key": "edge_mix", "default": "1.0", "choices": ["0.5", "1.0"] },
	] },
	{ "id": "scale4x", "label_key": "shader.scaler_scale4x", "info_key": "shader.info_scale", "shader": "scale4x.gdshader", "params": [
		{ "key": "edge_mix", "default": "1.0", "choices": ["0.5", "1.0"] },
	] },
	{ "id": "omniscale", "label_key": "shader.scaler_omniscale", "info_key": "shader.info_omniscale", "shader": "omniscale.gdshader", "params": [] },
]

const EFFECTS := [
	{ "id": "sharpen", "label_key": "shader.effect_sharpen", "info_key": "shader.info_sharpen", "shader": "sharpen.gdshader", "params": [
		{ "key": "strength", "default": "0.6", "choices": ["0.3", "0.6", "1.0"] },
	] },
	{ "id": "crt", "label_key": "shader.effect_crt", "info_key": "shader.info_crt", "shader": "crt.gdshader", "params": [
		{ "key": "strength", "default": "0.55", "choices": ["0.25", "0.55", "0.85"] },
	] },
	{ "id": "lcd", "label_key": "shader.effect_lcd", "info_key": "shader.info_lcd", "shader": "lcd.gdshader", "params": [
		{ "key": "strength", "default": "0.5", "choices": ["0.25", "0.5", "0.8"] },
	] },
]

const GUARD_MODES: Array[String] = ["off", "standard", "strong"]
const GUARD_OVERRIDES: Array[String] = ["inherit", "off", "standard", "strong"]


static func scaler_by_id(id: String) -> Dictionary:
	for entry: Dictionary in SCALERS:
		if str(entry["id"]) == id:
			return entry
	return {}


static func effect_by_id(id: String) -> Dictionary:
	for entry: Dictionary in EFFECTS:
		if str(entry["id"]) == id:
			return entry
	return {}


static func default_profile() -> Dictionary:
	return { "scaler": { "id": "none", "params": {} }, "effects": [] }


static func _sanitize_params(params_raw: Variant, definition: Dictionary) -> Dictionary:
	var out := {}
	var source: Dictionary = params_raw if params_raw is Dictionary else {}
	for raw_param: Variant in definition.get("params", []):
		var param: Dictionary = raw_param
		var key := str(param["key"])
		var choices: Array = param["choices"]
		var value := str(source.get(key, param["default"]))
		if not value in choices:
			value = str(param["default"])
		out[key] = value
	return out


static func sanitize_profile(raw: Variant, per_game: bool = false) -> Dictionary:
	if not raw is Dictionary:
		return default_profile() if not per_game else {}
	var source: Dictionary = raw
	var out := default_profile()
	var scaler_raw: Variant = source.get("scaler", {})
	var scaler_id := "none"
	var scaler_params: Variant = {}
	if scaler_raw is Dictionary:
		scaler_id = str((scaler_raw as Dictionary).get("id", "none"))
		scaler_params = (scaler_raw as Dictionary).get("params", {})
	elif scaler_raw is String:
		scaler_id = str(scaler_raw)
	if scaler_by_id(scaler_id).is_empty():
		scaler_id = "none"
	out["scaler"] = {
		"id": scaler_id,
		"params": _sanitize_params(scaler_params, scaler_by_id(scaler_id)),
	}
	var effects: Array = []
	var seen := {}
	var raw_effects: Variant = source.get("effects", [])
	# "No shaders" is an explicit full bypass of the editable stack; keep the
	# profile clean so switching back to another scaler starts from scratch.
	if raw_effects is Array and scaler_id != "none":
		for raw_effect: Variant in raw_effects:
			if effects.size() >= MAX_EFFECTS:
				break
			if not raw_effect is Dictionary:
				continue
			var entry: Dictionary = raw_effect
			var effect_id := str(entry.get("id", ""))
			var definition := effect_by_id(effect_id)
			if definition.is_empty() or seen.has(effect_id):
				continue
			seen[effect_id] = true
			effects.append({
				"id": effect_id,
				"enabled": bool(entry.get("enabled", true)),
				"params": _sanitize_params(entry.get("params", {}), definition),
			})
	out["effects"] = effects
	if per_game:
		if source.has("flash_guard"):
			var guard := str(source.get("flash_guard", "inherit"))
			out["flash_guard"] = guard if guard in GUARD_OVERRIDES else "inherit"
	return out


static func sanitize_profiles_map(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}
	var out := {}
	for raw_key: Variant in raw:
		var key := str(raw_key).strip_edges()
		var entry: Variant = raw[raw_key]
		if key.is_empty() or not entry is Dictionary:
			continue
		var clean := sanitize_profile(entry, true)
		if not clean.is_empty():
			out[key] = clean
	return out


static func _same_as_default(raw: Variant) -> bool:
	if not raw is Dictionary:
		return false
	var source: Dictionary = raw
	var effects: Variant = source.get("effects", [])
	var scaler: Variant = source.get("scaler", {})
	var scaler_id := "none"
	if scaler is Dictionary:
		scaler_id = str((scaler as Dictionary).get("id", "nearest"))
	elif scaler is String:
		scaler_id = str(scaler)
	return scaler_id in ["none", "nearest"] and effects is Array and (effects as Array).is_empty() and (not source.has("flash_guard") or str(source.get("flash_guard", "inherit")) == "inherit")


## Minimum output pixels per virtual scanline cell for pixel-art scalers on
## high-resolution hardware frames. Low-resolution sources already scale by at
## least this much and keep their native source grid.
static func min_scaler_scale(scaler_id: String) -> float:
	match scaler_id:
		"scale4x":
			return 4.0
		"bilinear", "sharp_bilinear", "scale2x", "omniscale":
			return 2.0
		_:
			return 1.0


## Virtual source grid used by the scaler pass. It equals the real source size
## whenever the display already scales it by the scaler's minimum factor, and
## shrinks just enough on high-resolution cores so the effect stays visible.
static func virtual_source_size(scaler_id: String, source_size: Vector2, output_size: Vector2) -> Vector2:
	if source_size.x <= 0.0 or source_size.y <= 0.0 or output_size.x <= 0.0 or output_size.y <= 0.0:
		return source_size
	var min_scale := min_scaler_scale(scaler_id)
	if min_scale <= 1.0:
		return source_size
	var virtual := source_size
	if output_size.x / source_size.x < min_scale:
		virtual.x = maxf(1.0, floorf(output_size.x / min_scale))
	if output_size.y / source_size.y < min_scale:
		virtual.y = maxf(1.0, floorf(output_size.y / min_scale))
	return virtual


## Returns the ordered GPU passes for a profile and effective guard mode.
static func layers_for(profile: Dictionary, guard_mode: String) -> Array:
	var layers: Array = []
	var clean := sanitize_profile(profile)
	var scaler: Dictionary = clean["scaler"]
	var scaler_id := str(scaler["id"])
	if scaler_id != "none":
		var scaler_def := scaler_by_id(scaler_id)
		if not str(scaler_def.get("shader", "")).is_empty():
			layers.append({
				"id": scaler_id,
				"shader": SHADER_DIR + str(scaler_def["shader"]),
				"params": (scaler["params"] as Dictionary).duplicate(true),
			})
		for entry: Dictionary in clean["effects"]:
			if not bool(entry.get("enabled", true)):
				continue
			var definition := effect_by_id(str(entry["id"]))
			if definition.is_empty():
				continue
			layers.append({
				"id": str(entry["id"]),
				"shader": SHADER_DIR + str(definition["shader"]),
				"params": (entry["params"] as Dictionary).duplicate(true),
			})
	if guard_mode in ["standard", "strong"]:
		layers.append({
			"id": "flash_guard",
			"shader": SHADER_DIR + "flash_guard.gdshader",
			"params": {},
		})
	return layers


static func effect_info_keys() -> Array[String]:
	var keys: Array[String] = []
	for entry: Dictionary in EFFECTS:
		keys.append(str(entry["label_key"]))
	return keys
