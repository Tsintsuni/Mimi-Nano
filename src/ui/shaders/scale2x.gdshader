shader_type canvas_item;

// Scale2x-style edge-aware smoothing on an explicit virtual pixel grid. The
// four virtual neighbours decide whether a diagonal corner takes their color.
// `virtual_size` keeps at least two output pixels per virtual cell.
uniform float edge_mix = 1.0;
uniform vec2 virtual_size = vec2(256.0, 192.0);

vec4 cell_color(sampler2D image, vec2 cell, vec2 max_cell) {
	vec2 clamped = clamp(cell, vec2(0.0), max_cell);
	return texture(image, (clamped + 0.5) / max(virtual_size, vec2(1.0)));
}

void fragment() {
	vec2 vsize = max(virtual_size, vec2(1.0));
	vec2 max_cell = vsize - 1.0;
	vec2 grid = UV * vsize;
	vec2 cell = floor(grid);
	vec2 f = fract(grid);
	vec4 c = cell_color(TEXTURE, cell, max_cell);
	vec4 up = cell_color(TEXTURE, cell + vec2(0.0, -1.0), max_cell);
	vec4 down = cell_color(TEXTURE, cell + vec2(0.0, 1.0), max_cell);
	vec4 left = cell_color(TEXTURE, cell + vec2(-1.0, 0.0), max_cell);
	vec4 right = cell_color(TEXTURE, cell + vec2(1.0, 0.0), max_cell);
	vec4 result = c;
	if (f.x < 0.5 && f.y < 0.5) {
		if (distance(up.rgb, left.rgb) < 0.04 && distance(up.rgb, c.rgb) > 0.16) { result = mix(c, up, edge_mix); }
	} else if (f.x >= 0.5 && f.y < 0.5) {
		if (distance(up.rgb, right.rgb) < 0.04 && distance(up.rgb, c.rgb) > 0.16) { result = mix(c, up, edge_mix); }
	} else if (f.x < 0.5 && f.y >= 0.5) {
		if (distance(down.rgb, left.rgb) < 0.04 && distance(down.rgb, c.rgb) > 0.16) { result = mix(c, down, edge_mix); }
	} else {
		if (distance(down.rgb, right.rgb) < 0.04 && distance(down.rgb, c.rgb) > 0.16) { result = mix(c, down, edge_mix); }
	}
	COLOR = vec4(result.rgb, 1.0);
}
