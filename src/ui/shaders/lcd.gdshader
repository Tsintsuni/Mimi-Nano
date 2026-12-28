shader_type canvas_item;

// LCD pixel grid with mild subpixel darkening. Grid cells follow source pixel
// density on low-resolution sources and never shrink below 3x3 output pixels
// on high-resolution cores. Grid lines are measured in output pixels so they
// stay visible even on video-sized framebuffers.
uniform float strength = 0.5;
uniform vec2 source_size = vec2(256.0, 224.0);
uniform vec2 output_size = vec2(1280.0, 720.0);

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec2 out_size = max(output_size, vec2(1.0));
	vec2 src_size = max(source_size, vec2(1.0));
	vec2 src_px = out_size / src_size;
	vec2 cell_px = max(src_px, vec2(3.0));
	vec2 cell = (UV * out_size) / cell_px;
	vec2 dist_px = abs(fract(cell + 0.5) - 0.5) * cell_px;
	float half_width = clamp(min(cell_px.x, cell_px.y) * 0.16, 1.0, 2.0);
	float grid = 1.0 - smoothstep(0.0, half_width, min(dist_px.x, dist_px.y));
	vec3 rgb = c.rgb * mix(1.0, 0.78, grid * strength);
	COLOR = vec4(clamp(rgb, 0.0, 1.0), 1.0);
}
