shader_type spatial;
render_mode unshaded, cull_disabled;
// Shadow-only twin of a flipbook quad, turned toward the sun: smoke columns throw dithered shadows on the ground.
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 grid = vec2(8.0, 8.0);
uniform float now = 0.0;
instance uniform vec4 clock = vec4(0.0, 1.0, -1.0, 1.0);      // start, duration, first frame of a loop or -1, strength
varying flat float frame;
varying flat float fade;

void vertex() {
	float t = max(now - clock.x, 0.0);
	float k = clamp(t / clock.y, 0.0, 1.0);
	float total = grid.x * grid.y;
	if (clock.z >= 0.0) {
		frame = mod(t * 24.0 + clock.z, total);
		fade = smoothstep(0.0, 0.08, k) * (1.0 - smoothstep(0.75, 1.0, k));
	} else {
		frame = k * (total - 1.0);
		fade = 1.0 - smoothstep(0.7, 1.0, k);
	}
	fade *= clock.w;
}

void fragment() {
	float f = clamp(floor(frame), 0.0, grid.x * grid.y - 1.0);
	vec2 c = vec2(mod(f, grid.x), floor(f / grid.x));
	float a = texture(tex, (c + clamp(UV, 0.004, 0.996)) / grid).a * fade * 0.85;
	float n = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
	if (a <= n) discard;
	ALBEDO = vec3(0.0);
}
