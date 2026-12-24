shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley;
// Grass tufts (MultiMesh). Lit like the ground (normal up), wind bend, instance colour from the ground tint.
#include "res://scripts/world/biome.gdshaderinc"
#include "res://scripts/fx/stains.gdshaderinc"
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float scissor = 0.4;
varying vec3 icol;
varying float glow;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Concord land has no grass: the tufts char, then shrink into the ground
	vec2 root = MODEL_MATRIX[3].xz;
	vec3 bm = bio_raw(root);
	// stages: it browns first, then thins out tuft by tuft
	float v = bio_val(bm.r, root);
	float last = mix(0.22, 0.68, bio_noise4(root * 7.3).w);
	float gone = smoothstep(last - 0.10, last + 0.06, v);
	VERTEX *= gone > 0.98 ? 0.0 : 1.0 - gone;
	glow = bm.g * bm.b * smoothstep(0.05, 0.5, gone) * (1.0 - gone);
	float k = 1.0 - UV2.y;      // 0 root .. 1 tip
	float t = TIME * 1.6;
	float g = sin(t + w.x * 0.35 + w.z * 0.27) + sin(t * 0.37 + w.x * 0.07 - w.z * 0.11) * 1.5;
	VERTEX.x += g * 0.05 * k * k;
	VERTEX.z += g * 0.035 * k * k;
	NORMAL = vec3(0.0, 1.0, 0.0);
	icol = mix(INSTANCE_CUSTOM.rgb, mix(vec3(0.17, 0.115, 0.055), vec3(0.045, 0.034, 0.026), smoothstep(0.25, 0.6, v)), smoothstep(0.03, 0.3, v));
	if (stain_on) {
		vec2 st_uv = root / stain_size;
		float st_wet;
		icol = stain_cover(icol, textureLod(stain_tex, st_uv, 1.0).ra, textureLod(stain_time_tex, st_uv, 0.0).r, st_wet);
	}
	COLOR = vec4(mix(0.92, 1.08, k));
}

void fragment() {
	vec4 c = texture(tex, UV);
	if (c.a < scissor) discard;
	// back faces would get a normal that points down, and turn black
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ALBEDO = mix(vec3(0.78), c.rgb, 0.25) * icol * 1.3 * COLOR.r;
	ALBEDO = mix(vec3(dot(ALBEDO, vec3(0.3, 0.59, 0.11))), ALBEDO, 0.86);
	EMISSION = vec3(0.9, 0.2, 0.03) * glow * step(0.75, fract(icol.r * 91.0 + UV.y * 3.0));
	ROUGHNESS = 0.7;
	SPECULAR = 0.15;
	BACKLIGHT = ALBEDO * 0.35;
}
