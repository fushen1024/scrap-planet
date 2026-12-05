shader_type canvas_item;
render_mode unshaded;

uniform sampler2D mist_noise : filter_linear, repeat_enable;
uniform sampler2D shoreline_mask : filter_nearest, repeat_disable;
uniform vec2 surface_size = vec2(320.0, 128.0);
uniform float mist_time = 0.0;

void fragment() {
	vec2 pixel = floor(UV * surface_size) + vec2(0.5);
	vec3 shore = texture(shoreline_mask, pixel / surface_size).rgb;
	float cross_channel = shore.b * 96.0 - 48.0;

	float downstream = pixel.y - mist_time * 4.1;
	float bend = sin(downstream * 0.039) * 5.0 + sin(downstream * 0.091 + 1.2) * 2.5;
	float body_distance = abs(cross_channel - bend);
	float ribbon = 1.0 - smoothstep(5.0, 25.5, body_distance);
	float body_noise = texture(mist_noise, vec2(cross_channel / 66.0, downstream / 94.0)).r;
	float wisps = texture(mist_noise, vec2((cross_channel + bend) / 42.0 + 0.31,
		downstream / 57.0 + 0.16)).r;
	float water_mist = ribbon * shore.r * (0.09 + 0.41 * smoothstep(0.28, 0.74, body_noise));
	water_mist += shore.r * ribbon * 0.12 * smoothstep(0.43, 0.82, wisps);

	float bank_distance = pixel.y - mist_time * 1.9;
	float bank_noise = texture(mist_noise, vec2(pixel.x / 47.0 + 0.22,
		bank_distance / 72.0 - 0.3)).r;
	float bank_mist = shore.g * (0.048 + 0.34 * smoothstep(0.27, 0.73, bank_noise));
	float density = min(water_mist + bank_mist, 0.56);
	vec3 tone = mix(vec3(0.65, 0.77, 0.75), vec3(0.86, 0.88, 0.79),
		smoothstep(0.32, 0.78, body_noise + shore.g * 0.12));
	COLOR = vec4(tone, density);
}
