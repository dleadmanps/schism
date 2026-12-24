shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
// Second pass on things men stand on that are not the ground (bridge, duckboards): the same marks on their upper faces.
#include "res://scripts/fx/stains.gdshaderinc"
varying vec3 wp;
varying float up;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	up = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
}

void fragment() {
	vec2 cover = texture(stain_tex, wp.xz / stain_size).ra;
	float a = max(smoothstep(0.30, 0.62, cover.r) * 0.9, cover.g * 0.9) * step(0.6, up);
	if (!stain_on || a < 0.01) discard;
	float wet;
	ALBEDO = stain_cover(vec3(0.02), cover, texture(stain_time_tex, wp.xz / stain_size).r, wet);
	ROUGHNESS = mix(0.85, 0.25, wet);
	ALPHA = a;
}
