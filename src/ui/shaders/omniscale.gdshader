shader_type canvas_item;

// OmniScale
// Original algorithm by Lior Halphon (SameBoy).
// Original GLSL code from hunterk via RetroArch; Godot port by Nobuyuki
// (godot-omniscale, MIT). Adapted for Mimi: arbitrary target resolution and
// explicit source/target sizes. MIT license notice retained below.
//
// MIT License
// Copyright (c) 2015-2016 Lior Halphon / Copyright (c) 2018 Nobuyuki
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.

uniform vec2 target_size = vec2(1280.0, 720.0);
// Virtual pixel grid: the real source size on low-resolution cores, or a
// reduced grid that keeps at least two output pixels per virtual cell on
// high-resolution hardware frames.
uniform vec2 virtual_size = vec2(256.0, 192.0);

vec4 cell_color(sampler2D image, vec2 cell, vec2 max_cell) {
	vec2 clamped = clamp(cell, vec2(0.0), max_cell);
	return texture(image, (clamped + 0.5) / max(virtual_size, vec2(1.0)));
}

vec3 rgb_to_hq_colospace(vec4 rgb) {
	return vec3(
		0.250 * rgb.r + 0.250 * rgb.g + 0.250 * rgb.b,
		0.250 * rgb.r - 0.000 * rgb.g - 0.250 * rgb.b,
		-0.125 * rgb.r + 0.250 * rgb.g - 0.125 * rgb.b);
}

bool is_different(vec4 a, vec4 b) {
	vec3 diff = abs(rgb_to_hq_colospace(a) - rgb_to_hq_colospace(b));
	return diff.x > 0.125 || diff.y > 0.027 || diff.z > 0.031;
}

vec4 scale(sampler2D image, vec2 coord) {
	vec2 vsize = max(virtual_size, vec2(1.0));
	vec2 max_cell = vsize - 1.0;
	vec2 ratio = target_size / vsize;
	vec2 grid = coord * vsize;
	vec2 cell = floor(grid);
	vec2 p = fract(grid);
	vec2 dir = vec2(1.0, 1.0);
	if (p.x > 0.5) {
		dir.x = -1.0;
		p.x = 1.0 - p.x;
	}
	if (p.y > 0.5) {
		dir.y = -1.0;
		p.y = 1.0 - p.y;
	}

	vec4 w0 = cell_color(image, cell + vec2(-dir.x, -dir.y), max_cell);
	vec4 w1 = cell_color(image, cell + vec2(0.0, -dir.y), max_cell);
	vec4 w2 = cell_color(image, cell + vec2(dir.x, -dir.y), max_cell);
	vec4 w3 = cell_color(image, cell + vec2(-dir.x, 0.0), max_cell);
	vec4 w4 = cell_color(image, cell, max_cell);
	vec4 w5 = cell_color(image, cell + vec2(dir.x, 0.0), max_cell);
	vec4 w6 = cell_color(image, cell + vec2(-dir.x, dir.y), max_cell);
	vec4 w7 = cell_color(image, cell + vec2(0.0, dir.y), max_cell);
	vec4 w8 = cell_color(image, cell + vec2(dir.x, dir.y), max_cell);

	int pattern = 0;
	if (is_different(w0, w4)) { pattern |= 1 << 0; }
	if (is_different(w1, w4)) { pattern |= 1 << 1; }
	if (is_different(w2, w4)) { pattern |= 1 << 2; }
	if (is_different(w3, w4)) { pattern |= 1 << 3; }
	if (is_different(w5, w4)) { pattern |= 1 << 4; }
	if (is_different(w6, w4)) { pattern |= 1 << 5; }
	if (is_different(w7, w4)) { pattern |= 1 << 6; }
	if (is_different(w8, w4)) { pattern |= 1 << 7; }

	if ((((pattern & 191) == 55) || ((pattern & 219) == 19)) && is_different(w1, w5)) {
		return mix(w4, w3, 0.5 - p.x);
	}
	if ((((pattern & 219) == 73) || ((pattern & 239) == 109)) && is_different(w7, w3)) {
		return mix(w4, w1, 0.5 - p.y);
	}
	if (((pattern & 11) == 11) || ((pattern & 254) == 74) || ((pattern & 254) == 26)) {
		if (is_different(w3, w1)) { return w4; }
	}
	if ((((pattern & 111) == 42) || ((pattern & 91) == 10) || ((pattern & 191) == 58) || ((pattern & 223) == 90) ||
		((pattern & 159) == 138) || ((pattern & 207) == 138) || ((pattern & 239) == 78) || ((pattern & 63) == 14) ||
		((pattern & 251) == 90) || ((pattern & 187) == 138) || ((pattern & 127) == 90) || ((pattern & 175) == 138) ||
		((pattern & 235) == 138)) && is_different(w3, w1)) {
		return mix(w4, mix(w4, w0, 0.5 - p.x), 0.5 - p.y);
	}
	if ((pattern & 11) == 8) {
		return mix(mix(w0 * 0.375 + w1 * 0.25 + w4 * 0.375, w4 * 0.5 + w1 * 0.5, p.x * 2.0), w4, p.y * 2.0);
	}
	if ((pattern & 11) == 2) {
		return mix(mix(w0 * 0.375 + w3 * 0.25 + w4 * 0.375, w4 * 0.5 + w3 * 0.5, p.y * 2.0), w4, p.x * 2.0);
	}
	if ((pattern & 47) == 47) {
		float dist = length(p - vec2(0.5));
		float pixel_size = length(1.0 / ratio);
		if (dist < 0.5 - pixel_size / 2.0) { return w4; }
		vec4 r;
		if (is_different(w0, w1) || is_different(w0, w3)) {
			r = mix(w1, w3, p.y - p.x + 0.5);
		} else {
			r = mix(mix(w1 * 0.375 + w0 * 0.25 + w3 * 0.375, w3, p.y * 2.0), w1, p.x * 2.0);
		}
		if (dist > 0.5 + pixel_size / 2.0) { return r; }
		return mix(w4, r, (dist - 0.5 + pixel_size / 2.0) / pixel_size);
	}
	if (((pattern & 191) == 55) || ((pattern & 219) == 19)) {
		float dist = p.x - 2.0 * p.y;
		float pixel_size = length(1.0 / ratio) * sqrt(5.0);
		if (dist > pixel_size / 2.0) { return w1; }
		vec4 r = mix(w3, w4, p.x + 0.5);
		if (dist < -pixel_size / 2.0) { return r; }
		return mix(r, w1, (dist + pixel_size / 2.0) / pixel_size);
	}
	if (((pattern & 219) == 73) || ((pattern & 239) == 109)) {
		float dist = p.y - 2.0 * p.x;
		float pixel_size = length(1.0 / ratio) * sqrt(5.0);
		if (p.y - 2.0 * p.x > pixel_size / 2.0) { return w3; }
		vec4 r = mix(w1, w4, p.x + 0.5);
		if (dist < -pixel_size / 2.0) { return r; }
		return mix(r, w3, (dist + pixel_size / 2.0) / pixel_size);
	}
	if (((pattern & 191) == 143) || ((pattern & 126) == 14)) {
		float dist = p.x + 2.0 * p.y;
		float pixel_size = length(1.0 / ratio) * sqrt(5.0);
		if (dist > 1.0 + pixel_size / 2.0) { return w4; }
		vec4 r;
		if (is_different(w0, w1) || is_different(w0, w3)) {
			r = mix(w1, w3, p.y - p.x + 0.5);
		} else {
			r = mix(mix(w1 * 0.375 + w0 * 0.25 + w3 * 0.375, w3, p.y * 2.0), w1, p.x * 2.0);
		}
		if (dist < 1.0 - pixel_size / 2.0) { return r; }
		return mix(r, w4, (dist + pixel_size / 2.0 - 1.0) / pixel_size);
	}
	if (((pattern & 126) == 42) || ((pattern & 239) == 171)) {
		float dist = p.y + 2.0 * p.x;
		float pixel_size = length(1.0 / ratio) * sqrt(5.0);
		if (p.y + 2.0 * p.x > 1.0 + pixel_size / 2.0) { return w4; }
		vec4 r;
		if (is_different(w0, w1) || is_different(w0, w3)) {
			r = mix(w1, w3, p.y - p.x + 0.5);
		} else {
			r = mix(mix(w1 * 0.375 + w0 * 0.25 + w3 * 0.375, w3, p.y * 2.0), w1, p.x * 2.0);
		}
		if (dist < 1.0 - pixel_size / 2.0) { return r; }
		return mix(r, w4, (dist + pixel_size / 2.0 - 1.0) / pixel_size);
	}
	if (((pattern & 27) == 3) || ((pattern & 79) == 67) || ((pattern & 139) == 131) || ((pattern & 107) == 67)) {
		return mix(w4, w3, 0.5 - p.x);
	}
	if (((pattern & 75) == 9) || ((pattern & 139) == 137) || ((pattern & 31) == 25) || ((pattern & 59) == 25)) {
		return mix(w4, w1, 0.5 - p.y);
	}
	if (((pattern & 251) == 106) || ((pattern & 111) == 110) || ((pattern & 63) == 62) || ((pattern & 251) == 250) ||
		((pattern & 223) == 222) || ((pattern & 223) == 30)) {
		return mix(w4, w0, (1.0 - p.x - p.y) / 2.0);
	}
	if (((pattern & 79) == 75) || ((pattern & 159) == 27) || ((pattern & 47) == 11) ||
		((pattern & 190) == 10) || ((pattern & 238) == 10) || ((pattern & 126) == 10) || ((pattern & 235) == 75) ||
		((pattern & 59) == 27)) {
		float dist = p.x + p.y;
		float pixel_size = length(1.0 / ratio);
		if (dist > 0.5 + pixel_size / 2.0) { return w4; }
		vec4 r;
		if (is_different(w0, w1) || is_different(w0, w3)) {
			r = mix(w1, w3, p.y - p.x + 0.5);
		} else {
			r = mix(mix(w1 * 0.375 + w0 * 0.25 + w3 * 0.375, w3, p.y * 2.0), w1, p.x * 2.0);
		}
		if (dist < 0.5 - pixel_size / 2.0) { return r; }
		return mix(r, w4, (dist + pixel_size / 2.0 - 0.5) / pixel_size);
	}
	if ((pattern & 11) == 1) {
		return mix(mix(w4, w3, 0.5 - p.x), mix(w1, (w1 + w3) / 2.0, 0.5 - p.x), 0.5 - p.y);
	}
	if ((pattern & 11) == 0) {
		return mix(mix(w4, w3, 0.5 - p.x), mix(w1, w0, 0.5 - p.x), 0.5 - p.y);
	}

	float dist = p.x + p.y;
	float pixel_size = length(1.0 / ratio);
	if (dist > 0.5 + pixel_size / 2.0) { return w4; }

	vec4 x0 = cell_color(image, cell + vec2(-dir.x * 2.0, -dir.y * 2.0), max_cell);
	vec4 x1 = cell_color(image, cell + vec2(-dir.x, -dir.y * 2.0), max_cell);
	vec4 x2 = cell_color(image, cell + vec2(0.0, -dir.y * 2.0), max_cell);
	vec4 x3 = cell_color(image, cell + vec2(dir.x, -dir.y * 2.0), max_cell);
	vec4 x4 = cell_color(image, cell + vec2(-dir.x * 2.0, -dir.y), max_cell);
	vec4 x5 = cell_color(image, cell + vec2(-dir.x * 2.0, 0.0), max_cell);
	vec4 x6 = cell_color(image, cell + vec2(-dir.x * 2.0, dir.y), max_cell);
	if (is_different(x0, w4)) { pattern |= 1 << 8; }
	if (is_different(x1, w4)) { pattern |= 1 << 9; }
	if (is_different(x2, w4)) { pattern |= 1 << 10; }
	if (is_different(x3, w4)) { pattern |= 1 << 11; }
	if (is_different(x4, w4)) { pattern |= 1 << 12; }
	if (is_different(x5, w4)) { pattern |= 1 << 13; }
	if (is_different(x6, w4)) { pattern |= 1 << 14; }

	int diagonal_bias = -7;
	while (pattern != 0) {
		diagonal_bias += pattern & 1;
		pattern >>= 1;
	}
	if (diagonal_bias <= 0) {
		vec4 r = mix(w1, w3, p.y - p.x + 0.5);
		if (dist < 0.5 - pixel_size / 2.0) { return r; }
		return mix(r, w4, (dist + pixel_size / 2.0 - 0.5) / pixel_size);
	}
	return w4;
}

void fragment() {
	COLOR = scale(TEXTURE, UV);
	COLOR.a = 1.0;
}
