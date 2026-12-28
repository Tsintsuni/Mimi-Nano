extends Node

## Window-resolution game post-processing chain owned by App. Each active layer
## (scaler, enabled effects, fixed Flash Guard) is one SubViewport pass; the
## last visible viewport texture is shown on App's GameSurface. With no active
## layers the caller bypasses this component and presents the source texture
## directly. Layers are rebuilt only when the stack, source availability or
## output size structurally changes; new source frames only update the input
## texture of the first pass.

const ShaderLibrary = preload("res://src/ui/models/shader_library.gd")
const MAX_PASSES := ShaderLibrary.MAX_EFFECTS + 2

var _source: Texture2D
var _profile: Dictionary = ShaderLibrary.default_profile()
var _guard_mode := "standard"
var _layers: Array = []
var _layer_signature := ""
var _viewports: Array[SubViewport] = []
var _rects: Array[TextureRect] = []
var _materials: Array[ShaderMaterial] = []
var _material_layer_ids: Array[String] = []
var _pass_textures: Array[Texture2D] = []
var _shader_cache: Dictionary = {}
var _output_size := Vector2i.ZERO
var _source_size := Vector2i.ZERO
var _built_layer_signature := ""
var _built_output_size := Vector2i.ZERO
var _built_guard := false
var _final_texture: Texture2D
var _exposure := 1.0
var _guard_material: ShaderMaterial
var _guard_viewport: SubViewport
var _guard_bypass := true


func set_configuration(profile: Dictionary, guard_mode: String) -> void:
	_profile = ShaderLibrary.sanitize_profile(profile)
	_guard_mode = guard_mode if guard_mode in ShaderLibrary.GUARD_MODES else "standard"
	var next_layers := ShaderLibrary.layers_for(_profile, _guard_mode)
	var next_signature := str(next_layers)
	if next_signature == _layer_signature:
		_sync_structure()
		return
	_layers = next_layers
	_layer_signature = next_signature
	_sync_structure()


func set_source(texture: Texture2D) -> void:
	if texture == null:
		_source = null
		_source_size = Vector2i.ZERO
		_clear_passes()
		return
	_source = texture
	_source_size = Vector2i(texture.get_size())
	_sync_structure()


func set_output_size(size: Vector2i) -> void:
	var safe := Vector2i(maxi(1, size.x), maxi(1, size.y))
	if safe == _output_size:
		_sync_structure()
		return
	_output_size = safe
	_sync_structure()


## Adjusts Flash Guard exposure. Returns true when the final texture switches
## between the direct source/last effect pass and the guard pass, so App can
## repaint GameSurface immediately. While the guard is bypassed its viewport
## does not render; once active it renders every frame at the fixed exposure.
func set_exposure(gain: float) -> bool:
	_exposure = clampf(gain, 0.0, 1.0)
	if _guard_material != null:
		_guard_material.set_shader_parameter("exposure", _exposure)
	if not _has_guard_layer():
		_guard_bypass = true
		return false
	var bypass := _exposure >= 0.9999
	if bypass == _guard_bypass and (bypass or _built_guard):
		return false
	if bypass:
		_guard_bypass = true
		_refresh_final_texture()
		return true
	_guard_bypass = false
	if _built_guard:
		_refresh_final_texture()
	else:
		# Flash Guard was intentionally not built while bypassed. Build it only
		# when exposure actually drops, then show its output on the next repaint.
		_sync_structure()
		_guard_bypass = false
		_refresh_final_texture()
	return true


func get_exposure() -> float:
	return _exposure


## True when a post-processed texture is currently presented (not bypassed).
func has_layers() -> bool:
	return _final_texture != null


func get_final_texture() -> Texture2D:
	return _final_texture


func get_layer_ids() -> Array:
	var ids: Array = []
	for layer: Dictionary in _layers:
		ids.append(str(layer.get("id", "")))
	return ids


func clear() -> void:
	_clear_passes()
	_source = null
	_source_size = Vector2i.ZERO
	_output_size = Vector2i.ZERO
	_layers = []
	_layer_signature = ""
	_profile = ShaderLibrary.default_profile()
	_guard_mode = "standard"
	_exposure = 1.0
	_built_layer_signature = ""
	_built_output_size = Vector2i.ZERO
	_built_guard = false
	_guard_bypass = true


func _shader_for(path: String) -> Shader:
	if not _shader_cache.has(path):
		_shader_cache[path] = load(path)
	return _shader_cache[path]


func _sync_structure() -> void:
	var can_build := (
		not _layers.is_empty()
		and _source != null
		and _output_size.x > 0
		and _output_size.y > 0
	)
	if not can_build:
		if not _viewports.is_empty() or _final_texture != null or _guard_viewport != null:
			_clear_passes()
		return
	var needs_guard := _has_guard_layer() and _exposure < 0.9999
	if (
		_built_layer_signature == _layer_signature
		and _built_output_size == _output_size
		and (not needs_guard or _built_guard)
	):
		if not _rects.is_empty() and _rects[0].texture != _source:
			_rects[0].texture = _source
		_update_source_sizes()
		return
	_rebuild()


func _rebuild() -> void:
	_clear_passes()
	if _layers.is_empty() or _output_size.x <= 0 or _output_size.y <= 0 or _source == null:
		return
	var count := mini(_layers.size(), MAX_PASSES)
	var previous_texture: Texture2D = _source
	for index in count:
		var layer: Dictionary = _layers[index]
		var layer_id := str(layer.get("id", ""))
		# Flash Guard stays unbuilt while exposure is 1.0 so the default
		# profile costs no render targets or shader compilation during load.
		if layer_id == "flash_guard" and _exposure >= 0.9999:
			continue
		var shader_path := str(layer.get("shader", ""))
		var shader := _shader_for(shader_path)
		if shader == null:
			push_warning("GamePostProcess: failed to load shader %s" % shader_path)
			continue
		var viewport := SubViewport.new()
		viewport.name = "Pass_%d_%s" % [index, layer_id]
		viewport.size = _output_size
		viewport.disable_3d = true
		viewport.transparent_bg = false
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
		viewport.gui_disable_input = true
		viewport.handle_input_locally = false
		add_child(viewport)
		var rect := TextureRect.new()
		rect.name = "Blit"
		rect.texture = previous_texture
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_SCALE
		# Scaler passes sample the source at virtual cell centers. Linear
		# filtering averages high-resolution frames when they are sampled onto
		# a lower virtual grid; low-resolution frames sample texel centers.
		rect.texture_filter = (
			CanvasItem.TEXTURE_FILTER_LINEAR
			if ShaderLibrary.min_scaler_scale(layer_id) > 1.0
			else CanvasItem.TEXTURE_FILTER_NEAREST
		)
		rect.position = Vector2.ZERO
		rect.size = Vector2(_output_size)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var material := ShaderMaterial.new()
		material.shader = shader
		var params: Dictionary = layer.get("params", {})
		for key: Variant in params:
			material.set_shader_parameter(str(key), float(params[key]))
		if layer_id == "flash_guard":
			material.set_shader_parameter("exposure", _exposure)
			_guard_material = material
			_guard_viewport = viewport
		_set_layer_geometry(material, layer_id)
		rect.material = material
		viewport.add_child(rect)
		_viewports.append(viewport)
		_rects.append(rect)
		_materials.append(material)
		_material_layer_ids.append(layer_id)
		previous_texture = viewport.get_texture()
		_pass_textures.append(previous_texture)
	_built_layer_signature = _layer_signature
	_built_output_size = _output_size
	_built_guard = _guard_viewport != null
	_guard_bypass = _guard_viewport == null or _exposure >= 0.9999
	_refresh_final_texture()


## Flash Guard is the fixed last pass; while exposure is 1.0 the pass is
## disabled, so the default profile (Nearest + guard) costs no render target.
func _refresh_final_texture() -> void:
	if _guard_viewport != null:
		_guard_viewport.render_target_update_mode = (
			SubViewport.UPDATE_DISABLED if _guard_bypass else SubViewport.UPDATE_ALWAYS
		)
	var count := _pass_textures.size()
	if _guard_viewport != null and _guard_bypass:
		count -= 1
	_final_texture = _pass_textures[count - 1] if count > 0 else null


func _clear_passes() -> void:
	for viewport: SubViewport in _viewports:
		if is_instance_valid(viewport):
			if viewport.get_parent() == self:
				remove_child(viewport)
			viewport.queue_free()
	_viewports.clear()
	_rects.clear()
	_materials.clear()
	_material_layer_ids.clear()
	_pass_textures.clear()
	_guard_material = null
	_guard_viewport = null
	_guard_bypass = true
	_final_texture = null
	_built_layer_signature = ""
	_built_output_size = Vector2i.ZERO
	_built_guard = false


func _has_guard_layer() -> bool:
	for layer: Dictionary in _layers:
		if str(layer.get("id", "")) == "flash_guard":
			return true
	return false


func _set_layer_geometry(material: ShaderMaterial, layer_id: String) -> void:
	var output := Vector2(_output_size)
	var source := Vector2(_source_size)
	material.set_shader_parameter("source_size", source)
	material.set_shader_parameter("output_size", output)
	if ShaderLibrary.min_scaler_scale(layer_id) > 1.0:
		material.set_shader_parameter(
			"virtual_size",
			ShaderLibrary.virtual_source_size(layer_id, source, output)
		)
	if layer_id == "omniscale":
		material.set_shader_parameter("target_size", output)


func _update_source_sizes() -> void:
	# Resolution-independent shaders receive the real source/output dimensions
	# and, for scalers, the virtual pixel grid chosen for the current output.
	for index in _materials.size():
		var layer_id := _material_layer_ids[index] if index < _material_layer_ids.size() else ""
		_set_layer_geometry(_materials[index], layer_id)


## Public read-only UI snapshot for tests (avoids private-field access).
func get_ui_state() -> Dictionary:
	return {
		"source": _source,
		"profile": _profile,
		"guard_mode": _guard_mode,
		"layers": _layers,
		"layer_signature": _layer_signature,
		"viewports": _viewports,
		"rects": _rects,
		"materials": _materials,
		"material_layer_ids": _material_layer_ids,
		"pass_textures": _pass_textures,
		"shader_cache": _shader_cache,
		"output_size": _output_size,
		"source_size": _source_size,
		"final_texture": _final_texture,
		"exposure": _exposure,
		"guard_material": _guard_material,
		"guard_viewport": _guard_viewport,
		"guard_bypass": _guard_bypass,
		"built_guard": _built_guard,
	}
