shader_type spatial;
// Fog of war, drawn over the finished 3D picture (see Game._make_fog). Eases and smooths the mask itself.
render_mode unshaded, fog_disabled, shadows_disabled, depth_test_disabled, depth_draw_never, cull_disabled, blend_mix;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
// The last two fog masks, 64 x 128: upper half `explored`, lower half `vis`, one texel per cell, 1/255 = yes.
uniform sampler2D mask0 : filter_linear, repeat_disable;
uniform sampler2D mask1 : filter_linear, repeat_disable;
uniform float blend = 1.0;      // 0 = mask0, 1 = mask1
uniform float explored = 0.5;   // darkness of explored ground that nobody sees now
uniform float span = 256.0;     // map size in metres
uniform float outside = 0.93;   // darkness beyond the map edge

// Cubic (B-spline) lookup with four bilinear taps; p in cells, `half_y` picks the half.
float cubic(sampler2D t, vec2 p, float half_y) {
	p -= 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 g = 1.0 - f;
	vec2 w0 = g * g * g / 6.0;
	vec2 w1 = 2.0 / 3.0 - 0.5 * f * f * (2.0 - f);
	vec2 w3 = f * f * f / 6.0;
	vec2 w2 = 1.0 - w0 - w1 - w3;
	vec2 s0 = w0 + w1;
	vec2 s1 = w2 + w3;
	vec2 a = clamp(i - 0.5 + w1 / s0, 0.5, 63.5);
	vec2 b = clamp(i + 1.5 + w3 / s1, 0.5, 63.5);
	vec2 k = vec2(1.0 / 64.0, 1.0 / 128.0);
	vec2 o = vec2(0.0, half_y * 0.5);
	return 255.0 * (s0.y * (s0.x * textureLod(t, a * k + o, 0.0).r + s1.x * textureLod(t, vec2(b.x, a.y) * k + o, 0.0).r)
		+ s1.y * (s0.x * textureLod(t, vec2(a.x, b.y) * k + o, 0.0).r + s1.x * textureLod(t, b * k + o, 0.0).r));
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vec2 uv = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xz / span;
	vec2 p = uv * 64.0;
	float known = mix(cubic(mask0, p, 0.0), cubic(mask1, p, 0.0), blend);
	float seen = mix(cubic(mask0, p, 1.0), cubic(mask1, p, 1.0), blend);
	float a = clamp(outside + (explored - outside) * known - explored * seen, 0.0, 1.0);
	vec2 off = max(-uv, uv - 1.0);
	a = mix(a, outside, smoothstep(-0.004, 0.012, max(off.x, off.y)));
	a = d <= 0.000001 ? outside : a;      // nothing drawn here: sky past the map edge
	ALBEDO = vec3(0.0);
	ALPHA = a;
}
