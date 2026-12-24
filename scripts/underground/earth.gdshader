shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Floor, walls and the cut face of the underground (view.gd). COLOR.r: darkening in corners, COLOR.g: 1 on walls,
// COLOR.b: 1 on the cut face at full height, 0 at the floor. World-space textures, so chunks join without seams.

#include "res://scripts/fx/stains.gdshaderinc"
uniform sampler2D mud_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plan : source_color, filter_linear, repeat_disable;     // the surface above, one texel per map cell
uniform sampler2D marks : source_color, filter_linear_mipmap_anisotropic, repeat_disable, hint_default_transparent;     // buildings above, drawn as a plan
uniform float floor_y = -150.0;

varying vec3 wp;
varying vec3 wn;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = NORMAL;
}

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float lum(vec3 c) { return dot(c, vec3(0.3, 0.5, 0.2)); }

void fragment() {
	vec3 n = normalize(wn);
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	float s = 0.27;
	vec2 ux = wp.zy * s; vec2 uy = wp.xz * s; vec2 uz = wp.xy * s;
	vec3 mud = texture(mud_col, ux).rgb * w.x + texture(mud_col, uy).rgb * w.y + texture(mud_col, uz).rgb * w.z;
	vec3 rock = texture(rock_col, ux * 0.8).rgb * w.x + texture(rock_col, uy * 0.8).rgb * w.y + texture(rock_col, uz * 0.8).rgb * w.z;
	vec3 nx = texture(mud_nrm, ux).xyz * 2.0 - 1.0; vec3 ny = texture(mud_nrm, uy).xyz * 2.0 - 1.0; vec3 nz = texture(mud_nrm, uz).xyz * 2.0 - 1.0;
	vec3 rx = texture(rock_nrm, ux * 0.8).xyz * 2.0 - 1.0; vec3 rz = texture(rock_nrm, uz * 0.8).xyz * 2.0 - 1.0;

	float big = noise(wp.xz * 0.22) * 0.6 + noise(wp.xz * 0.9) * 0.4;
	float h = wp.y - floor_y;
	// layers of soil in the walls: bands of clay, stones in the lower part
	float band = noise(vec2(h * 2.6 + noise(wp.xz * 0.35) * 2.0, 3.0));
	float stony = COLOR.g * smoothstep(0.42, 0.62, noise(vec2((wp.x + wp.z) * 0.55, h * 1.3 + 7.0)) * 0.7 + (1.0 - h / 3.0) * 0.25);
	// leaves in the mud picture are turned into plain soil: only its brightness is used
	vec3 earth = lum(mud) * mix(vec3(1.50, 1.0, 0.62), vec3(1.25, 1.0, 0.76), big);
	vec3 clay = lum(mud) * vec3(1.62, 1.02, 0.62);
	vec3 col = mix(earth, clay, COLOR.g * smoothstep(0.45, 0.7, band) * 0.75);
	col = mix(col, lum(rock) * vec3(1.1, 1.0, 0.88) * 0.9, stony * 0.75);
	float damp = smoothstep(0.55, 0.75, big) * (1.0 - COLOR.g) * (1.0 - COLOR.b);
	col *= mix(1.35, 0.75, damp);

	vec3 bump = vec3(0.0);
	bump += w.x * mix(vec3(0.0, nx.y, nx.x), vec3(0.0, rx.y, rx.x), stony);
	bump += w.y * vec3(ny.x, 0.0, ny.y);
	bump += w.z * mix(vec3(nz.x, nz.y, 0.0), vec3(rz.x, rz.y, 0.0), stony);
	n = normalize(n + bump * mix(1.1, 1.6, COLOR.g));

	// the cut face: nearly black soil with a faint plan of the surface at the place where the camera shows it
	vec2 g = (wp.xz - vec2(h)) / 4.0;
	vec2 in_map = smoothstep(vec2(-0.5), vec2(1.0), g) * smoothstep(vec2(64.5), vec2(63.0), g);
	vec4 above = texture(plan, g / 64.0);
	float cut = COLOR.b;
	col = mix(col, col * vec3(0.34, 0.28, 0.24), cut);
	vec3 tint = mix(vec3(lum(above.rgb)), above.rgb, 1.25);
	EMISSION = max(tint - 0.07, 0.0) * (0.35 + lum(mud) * 2.6) * 0.17 * cut * in_map.x * in_map.y;
	vec4 mark = texture(marks, g / 64.0);
	EMISSION += mark.rgb * mark.a * (0.55 + lum(mud) * 1.5) * 0.16 * cut * in_map.x * in_map.y;

	// blood and oil of this level, on the floor only (World.stains keeps a layer of its own for y < -75)
	float wet = 0.0;
	if (stain_on && COLOR.g < 0.5 && COLOR.b < 0.02) {
		vec2 at = wp.xz / stain_size;
		col = stain_cover(col, texture(stain_tex, at).ra, texture(stain_time_tex, at).r, wet);
	}

	ALBEDO = col * COLOR.r;
	ROUGHNESS = mix(mix(0.95, 0.5, damp), 0.25, wet);
	SPECULAR = 0.3;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
