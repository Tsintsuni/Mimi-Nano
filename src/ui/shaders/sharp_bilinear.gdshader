shader_type canvas_item;

// Sharp bilinear: bilinear sampling with a sharper texel transition on an
// explicit virtual pixel grid (keeps a 2x minimum cell on high-resolution cores).
uniform float sharpness = 1.8;
uniform vec2 virtual_size = vec2(256.0, 192.0);
uniform vec2 source_size = vec2(256.0, 192.0);

void fragment() {
	vec2 size = max(virtual_size, vec2(1.0));
	vec2 source = max(source_size, vec2(1.0));
	vec2 half_texel = 0.5 / source;
	vec2 pos = UV * size - 0.5;
	vec2 base = floor(pos);
	vec2 f = clamp((fract(pos) - 0.5) * sharpness + 0.5, 0.0, 1.0);
	vec2 uv00 = clamp((base + 0.5) / size, half_texel, 1.0 - half_texel);
	vec2 uv11 = clamp((base + 1.5) / size, half_texel, 1.0 - half_texel);
	vec4 c00 = texture(TEXTURE, vec2(uv00.x, uv00.y));
	vec4 c10 = texture(TEXTURE, vec2(uv11.x, uv00.y));
	vec4 c01 = texture(TEXTURE, vec2(uv00.x, uv11.y));
	vec4 c11 = texture(TEXTURE, vec2(uv11.x, uv11.y));
	vec4 c = mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
	COLOR = vec4(c.rgb, 1.0);
}
