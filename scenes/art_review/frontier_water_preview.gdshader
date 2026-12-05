shader_type canvas_item;
render_mode unshaded;

uniform sampler2D terrain_mask : filter_nearest, repeat_disable;
uniform vec2 map_size = vec2(1024.0, 512.0);
uniform bool weather_overlay = false;
uniform bool rain_splashes = false;

float hash_cell(vec2 cell) {
	return fract(sin(dot(cell, vec2(73.73, 125.41))) * 43758.5453);
}

vec2 water_kind(vec2 pixel) {
	return texture(terrain_mask, (pixel + 0.5) / map_size).rg;
}

vec4 draw_river(vec2 pixel, float elapsed) {
	vec2 pitch = vec2(15.0, 21.0);
	vec2 moving = pixel - vec2(0.0, elapsed * 17.0);
	vec2 cell = floor(moving / pitch);
	vec2 phase = floor(mod(moving, pitch));
	float seed = hash_cell(cell);
	float left = 2.0 + floor(seed * 5.0);
	float row = 3.0 + floor(seed * 13.0);
	float crest = step(left, phase.x) * step(phase.x, left + 4.0 + floor(seed * 3.0));
	crest *= float(phase.y == row) * step(0.32, seed);
	float glint = float(phase.y == row + 1.0) * float(phase.x == left + 1.0);
	float drift = 0.12 + 0.12 * sin(pixel.y * 0.09 + pixel.x * 0.05 - elapsed * 4.0);
	return vec4(mix(vec3(0.22, 0.49, 0.53), vec3(0.72, 0.91, 0.83), max(crest, glint)),
		max(drift, max(crest * 0.56, glint * 0.28)));
}

vec4 draw_sea(vec2 pixel, float elapsed) {
	vec2 pitch = vec2(29.0, 23.0);
	vec2 moving = pixel + vec2(elapsed * 12.0, -elapsed * 3.0);
	vec2 cell = floor(moving / pitch);
	vec2 phase = floor(mod(moving, pitch));
	float seed = hash_cell(cell);
	float width = 4.0 + floor(seed * 6.0);
	float offset = abs(phase.x - 9.0 - floor(hash_cell(cell + vec2(4.0, 65.0)) * 10.0));
	float row = 3.0 + floor(seed * 14.0) + floor(offset / 4.0);
	float crest = float(phase.y == row) * step(offset, width) * step(0.20, seed);
	float trough = float(phase.y == row + 2.0) * step(offset, width - 2.0);
	float shore = 1.0 - water_kind(pixel - vec2(7.0, 0.0)).g;
	float wash = shore * smoothstep(0.38, 0.9, sin(pixel.y * 0.18 + elapsed * 6.0));
	vec3 color = mix(vec3(0.10, 0.29, 0.41), vec3(0.73, 0.92, 0.92), max(crest, wash));
	return vec4(color, max(max(crest * 0.63, trough * 0.33), wash * 0.48));
}

vec4 draw_rain(vec2 pixel, float elapsed) {
	vec2 pitch = vec2(18.0, 22.0);
	vec2 cell = floor(pixel / pitch);
	vec2 local = mod(pixel, pitch);
	float seed = hash_cell(cell);
	float drop_time = elapsed * (3.4 + seed) + seed * 23.0;
	float wind = hash_cell(cell + floor(drop_time) * 2.0);
	vec2 head = vec2(3.0 + floor(wind * 8.0), 4.0 + floor(fract(drop_time) * 17.0));
	head.x -= floor(head.y / 5.0);
	float tail = head.y - local.y;
	float drop = float(tail >= 0.0 && tail <= 4.0 && local.x == head.x + floor(tail * 0.45));
	drop *= step(0.31, wind);
	return vec4(mix(vec3(0.15, 0.23, 0.33), vec3(0.76, 0.94, 0.99), drop),
		max(0.20, drop * 0.54));
}

float splash_highlight(vec2 pixel, float elapsed) {
	vec2 impact_pitch = vec2(21.0, 17.0);
	vec2 impact_cell = floor(pixel / impact_pitch);
	float impact_seed = hash_cell(impact_cell + vec2(17.0, 29.0));
	float impact_time = elapsed * 1.25 + impact_seed * 19.0;
	float phase = fract(impact_time);
	float jitter = hash_cell(impact_cell + floor(impact_time));
	vec2 origin = vec2(6.0 + floor(jitter * 8.0), 6.0 + floor(impact_seed * 5.0));
	vec2 relative = mod(pixel, impact_pitch) - origin;
	vec2 water = water_kind(impact_cell * impact_pitch + origin);
	float radius = 1.0 + floor(phase * 12.0);
	float ring = step(abs(relative.x), radius - 1.0) * float(abs(relative.y) == 1.0);
	ring = max(ring, float(abs(relative.x) == radius && relative.y == 0.0));
	float spray = float(abs(relative.x) == 2.0 && relative.y == -2.0);
	spray = max(spray, float(relative.x == 0.0 && relative.y == -3.0));
	return max(ring, spray * step(phase, 0.15)) *
		(1.0 - smoothstep(0.12, 0.40, phase)) * clamp(water.x + water.y, 0.0, 1.0);
}

void fragment() {
	vec2 pixel = floor(UV * map_size);
	vec2 kind = water_kind(pixel);
	vec4 result = vec4(0.0);
	if (weather_overlay) {
		result = draw_rain(pixel, TIME);
	} else if (kind.r > 0.5) {
		result = draw_river(pixel, TIME);
	} else if (kind.g > 0.5) {
		result = draw_sea(pixel, TIME);
	}
	if (rain_splashes && kind.r + kind.g > 0.5) {
		float splash = splash_highlight(pixel, TIME);
		result.rgb = mix(result.rgb, vec3(0.79, 0.96, 0.95), splash);
		result.a = max(result.a, splash * 0.92);
	}
	COLOR = result;
}
