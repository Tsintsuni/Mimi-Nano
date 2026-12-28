shader_type canvas_item;

// Photosensitivity guard: exposure factor from flash_guard.gd. Linear-light
// scaling with an approximate sRGB transfer (identity at exposure 1.0).
uniform float exposure = 1.0;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec3 lin = c.rgb * c.rgb;
	lin *= clamp(exposure, 0.0, 1.0);
	COLOR = vec4(sqrt(clamp(lin, 0.0, 1.0)), 1.0);
}
