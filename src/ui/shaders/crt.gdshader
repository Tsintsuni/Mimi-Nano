shader_type canvas_item;

// CRT scanlines with a subtle aperture mask and gentle vignette. Low-resolution
// sources keep their source-pixel density; high-resolution cores get at least a
// 3-output-pixel scanline/mask period so the effect does not collapse into a
// uniform dim or invisible one-pixel moire.
uniform float strength = 0.55;
uniform vec2 source_size = vec2(256.0, 224.0);
uniform vec2 output_size = vec2(1280.0, 720.0);

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec2 out_size = max(output_size, vec2(1.0));
	vec2 src_size = max(source_size, vec2(1.0));
	vec2 src_px = out_size / src_size;
	float scan_period = max(src_px.y * 2.0, 3.0);
	float mask_period = max(src_px.x, 3.0);
	// Reduce the phase before trig: large raw pixel coordinates lose
	// precision in mediump GL Compatibility shaders at 1080p+.
	float scan_phase = fract(UV.y * out_size.y / scan_period);
	float mask_phase = fract(UV.x * out_size.x / mask_period);
	float scan = 0.5 + 0.5 * cos(scan_phase * 6.2831853);
	float mask_x = 0.5 + 0.5 * cos(mask_phase * 6.2831853);
	float gain = mix(1.0, mix(0.72, 1.06, scan) * mix(0.92, 1.04, mask_x), clamp(strength, 0.0, 1.0));
	vec3 rgb = c.rgb * gain;
	// Gentle vignette.
	vec2 d = UV - 0.5;
	rgb *= 1.0 - dot(d, d) * 0.22 * strength;
	COLOR = vec4(clamp(rgb, 0.0, 1.0), 1.0);
}
