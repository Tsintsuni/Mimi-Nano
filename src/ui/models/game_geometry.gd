extends RefCounted

## Pure display geometry for the game surface and libretro pointer mapping.
## The core framebuffer and its libretro geometry are separate: a 256x224
## framebuffer with 4:3 pixel aspect must fill a 4:3 rect, not the raw 8:7 one.
## Aspect modes:
##   core  - use retro_game_geometry.aspect_ratio when the core reports one
##   raw   - use the framebuffer's pixel dimensions (square pixels)
##   4:3 / 16:9 - explicit display aspect override

const MODES: Array[String] = ["core", "raw", "4:3", "16:9"]


static func sanitize_mode(raw: Variant) -> String:
	var mode := str(raw) if raw != null else "core"
	return mode if mode in MODES else "core"


static func resolved_aspect(tex_size: Vector2, geometry: Dictionary, mode: String = "core") -> float:
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return 0.0
	var raw := tex_size.x / tex_size.y
	match sanitize_mode(mode):
		"raw":
			return raw
		"4:3":
			return 4.0 / 3.0
		"16:9":
			return 16.0 / 9.0
		_:
			var core_aspect := float(geometry.get("aspect_ratio", 0.0))
			if core_aspect > 0.01 and is_finite(core_aspect):
				return core_aspect
			return raw


## Largest rect with the effective aspect ratio, centered inside `container`.
static func fit_rect(container: Vector2, tex_size: Vector2, geometry: Dictionary = {}, mode: String = "core") -> Rect2:
	if container.x <= 0.0 or container.y <= 0.0:
		return Rect2(Vector2.ZERO, tex_size if tex_size.x > 0.0 and tex_size.y > 0.0 else Vector2.ZERO)
	if tex_size.x <= 0.0 or tex_size.y <= 0.0:
		return Rect2(Vector2.ZERO, container)
	var aspect := resolved_aspect(tex_size, geometry, mode)
	if aspect <= 0.0001 or not is_finite(aspect):
		return Rect2(Vector2.ZERO, container)
	var width := minf(container.x, container.y * aspect)
	var height := width / aspect
	return Rect2((container - Vector2(width, height)) / 2.0, Vector2(width, height))
