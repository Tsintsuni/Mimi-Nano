shader_type canvas_item;

// Scale4x-style corner edge smoothing on an explicit virtual pixel grid.
// `virtual_size` keeps at least four output pixels per virtual cell.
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
	vec2 dir = vec2(f.x < 0.5 ? -1.0 : 1.0, f.y < 0.5 ? -1.0 : 1.0);
	vec4 c = cell_color(TEXTURE, cell, max_cell);
	vec4 up = cell_color(TEXTURE, cell + vec2(0.0, -1.0), max_cell);
	vec4 down = cell_color(TEXTURE, cell + vec2(0.0, 1.0), max_cell);
	vec4 left = cell_color(TEXTURE, cell + vec2(-1.0, 0.0), max_cell);
	vec4 right = cell_color(TEXTURE, cell + vec2(1.0, 0.0), max_cell);
	vec4 diag = cell_color(TEXTURE, cell + dir, max_cell);
	vec4 corner = c;
	vec4 a = dir.x < 0.0 ? left : right;
	vec4 b = dir.y < 0.0 ? up : down;
	if (distance(a.rgb, b.rgb) < 0.05 && distance(a.rgb, c.rgb) > 0.14) {
		corner = a;
	} else if (distance(a.rgb, diag.rgb) < 0.05 && distance(a.rgb, c.rgb) > 0.14) {
		corner = a;
	} else if (distance(b.rgb, diag.rgb) < 0.05 && distance(b.rgb, c.rgb) > 0.14) {
		corner = b;
	}
	COLOR = vec4(mix(c.rgb, corner.rgb, edge_mix), 1.0);
}
