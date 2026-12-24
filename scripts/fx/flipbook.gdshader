shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;
// Mantaflow flipbook on a camera-facing quad. Frame-blended, soft against scene depth, HDR boost on fire.
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec2 grid = vec2(8.0, 8.0);
uniform float hot = 1.0;
uniform float soft = 1.2;
instance uniform vec4 tint : source_color = vec4(1.0);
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
		fade = 1.0 - smoothstep(0.8, 1.0, k);
	}
	fade *= clock.w;
}

vec4 cell(vec2 uv, float f) {
	float total = grid.x * grid.y;
	f = clamp(f, 0.0, total - 1.0);
	vec2 c = vec2(mod(f, grid.x), floor(f / grid.x));
	vec2 u = (c + clamp(uv, 0.004, 0.996)) / grid;
	return texture(tex, u);
}

void fragment() {
	float f0 = floor(frame);
	vec4 a = cell(UV, f0);
	vec4 b = cell(UV, f0 + 1.0);
	vec4 c = mix(a, b, fract(frame));
	// fire: bright warm pixels glow past 1.0 so the bloom picks them up
	float fire = hot * smoothstep(0.03, 0.22, c.r - c.b);
	// colour by temperature instead of one flat orange: soot, deep red, orange, yellow, white. The hot core starts white and
	// shrinks as the sheet plays; detail in the folds is stretched so that they go dark
	float lum = dot(c.rgb, vec3(0.45, 0.45, 0.10));
	// the small fire sheet (4 rows) is white in its core, which is flame there and not smoke
	if (grid.y < 5.0) fire = max(fire, hot * smoothstep(0.30, 0.55, lum));
	float age = frame / (grid.x * grid.y);
	float core = smoothstep(0.62, 0.0, length((UV - vec2(0.5, 0.72)) * vec2(1.6, 1.9)));
	float t = clamp((lum - 0.05) / 0.60, 0.0, 1.0);
	t = clamp(pow(t, 1.35) * mix(1.5, 0.80, smoothstep(0.02, 0.28, age)) + core * 0.45 * smoothstep(0.34, 0.03, age) * t, 0.0, 1.35);
	vec3 burn = mix(vec3(0.030, 0.022, 0.018), vec3(0.42, 0.055, 0.010), smoothstep(0.06, 0.26, t));
	burn = mix(burn, vec3(1.9, 0.50, 0.07), smoothstep(0.24, 0.52, t));
	burn = mix(burn, vec3(4.2, 2.1, 0.55), smoothstep(0.50, 0.85, t));
	burn = mix(burn, vec3(8.0, 6.4, 3.8), smoothstep(0.85, 1.25, t));
	vec3 col = mix(c.rgb * tint.rgb * mix(1.0, 0.62, hot * smoothstep(0.1, 0.3, age)), burn, fire);
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 up = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float sd = clamp((VERTEX.z - up.z / up.w) / soft, 0.0, 1.0);
	ALBEDO = col;
	// smoke that left the simulation box must not end in a straight line
	vec2 e = smoothstep(vec2(0.0), vec2(0.09), UV) * smoothstep(vec2(0.0), vec2(0.09), 1.0 - UV);
	ALPHA = c.a * tint.a * fade * sd * e.x * e.y;
}
