shader_type canvas_item;

// Unsharp-mask sharpen applied after scaling. The sample radius follows the
// source pixel density but never drops below 1.5 output pixels, so it stays
// visible on high-resolution hardware frames and after another scaler pass.
uniform float strength = 0.6;
uniform vec2 source_size = vec2(256.0, 224.0);
uniform vec2 output_size = vec2(1280.0, 720.0);

void fragment() {
	vec2 out_size = max(output_size, vec2(1.0));
	vec2 src_size = max(source_size, vec2(1.0));
	vec2 step_px = max(out_size / src_size, vec2(1.5));
	vec2 texel = step_px / out_size;
	vec4 c = texture(TEXTURE, UV);
	vec4 blur = (
		texture(TEXTURE, UV + vec2(texel.x, 0.0)) +
		texture(TEXTURE, UV - vec2(texel.x, 0.0)) +
		texture(TEXTURE, UV + vec2(0.0, texel.y)) +
		texture(TEXTURE, UV - vec2(0.0, texel.y))
	) * 0.25;
	vec3 rgb = clamp(c.rgb + (c.rgb - blur.rgb) * strength, 0.0, 1.0);
	COLOR = vec4(rgb, 1.0);
}
