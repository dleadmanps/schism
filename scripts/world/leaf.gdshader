shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;
// Tree and bush leaves: alpha-scissor spray cards, puffy authored normals, backlight, wind sway.
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float scissor = 0.45;
uniform float wind = 1.0;
instance uniform vec3 tint : source_color = vec3(1.0);
instance uniform float burn = 0.0;
instance uniform float wither = 0.0;    // 0..1: leaves drop away
varying float ao;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = max(VERTEX.y, 0.0);
	float t = TIME * 1.1;
	float sway = sin(t + w.x * 0.21 + w.z * 0.17) * 0.5 + sin(t * 2.3 + w.x * 0.9) * 0.2;
	float flut = sin(TIME * 5.0 + w.x * 3.1 + w.y * 2.7 + w.z * 2.3) * 0.035;
	VERTEX.x += (sway * 0.022 * h + flut) * wind;
	VERTEX.z += (sway * 0.015 * h + flut * 0.7) * wind;
	ao = COLOR.r;
}

void fragment() {
	vec4 c = texture(tex, UV);
	if (c.a < scissor || fract(sin(dot(floor(UV * 90.0), vec2(12.9, 78.2))) * 43758.5) < wither) discard;
	vec3 col = c.rgb * tint;
	col = mix(vec3(dot(col, vec3(0.3, 0.6, 0.1))), col, 0.72) * mix(0.38, 1.15, ao);
	col = mix(col, vec3(0.05, 0.04, 0.035), burn);
	ALBEDO = col;
	ROUGHNESS = 0.62;
	SPECULAR = 0.25;
	BACKLIGHT = col * 0.45 * (1.0 - burn);
	AO = mix(0.35, 1.0, ao);
	AO_LIGHT_AFFECT = 0.6;
}
