shader_type canvas_item;
render_mode unshaded;

uniform sampler2D abandoned : source_color, filter_nearest, repeat_disable;
uniform sampler2D planting : source_color, filter_nearest, repeat_disable;
uniform float restoration : hint_range(0.0, 2.0) = 2.0;

float pixel_pattern(vec2 cell) {
	return fract(sin(dot(cell, vec2(73.73, 125.41))) * 43758.5453);
}

void fragment() {
	vec4 dry_bank = texture(abandoned, UV);
	vec4 young_bank = texture(planting, UV);
	vec4 restored_bank = texture(TEXTURE, UV);
	if (restoration <= 0.0) {
		COLOR = dry_bank;
	} else if (restoration >= 2.0) {
		COLOR = restored_bank;
	} else {
		vec2 pixel = floor(UV * vec2(320.0, 168.0));
		float channel_x = 273.0 - pixel.y * 0.21 + sin(pixel.y * 0.045) * 6.0;
		float distance_from_water = clamp(abs(pixel.x - channel_x) / 232.0, 0.0, 1.0);
		float patch = pixel_pattern(floor(pixel / vec2(8.0, 6.0)));
		float grain = pixel_pattern(pixel);
		float reach = 0.30 + 0.38 * distance_from_water + 0.18 * (patch - 0.5) + 0.07 * (grain - 0.5);
		float stage = restoration < 1.0 ? restoration : restoration - 1.0;
		float gradual = smoothstep(0.0, 1.0, stage);
		float outward = smoothstep(reach - 0.20, reach + 0.20, stage);
		float change = mix(gradual, outward, 0.53);
		COLOR = restoration < 1.0 ? mix(dry_bank, young_bank, change) : mix(young_bank, restored_bank, change);
	}
}
