shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;
// River water for the fixed ortho camera: murky green-brown, clearer at the banks, moving ripples.
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
uniform vec3 shallow : source_color = vec3(0.33, 0.33, 0.24);
uniform vec3 deep : source_color = vec3(0.10, 0.13, 0.10);
uniform vec2 flow = vec2(0.05, 0.35);
varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) { return noise(p) * 0.6 + noise(p * 2.3 + 7.0) * 0.3 + noise(p * 5.1 + 3.0) * 0.1; }

void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 up = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float scene_z = up.z / up.w;
	float thick = clamp((VERTEX.z - scene_z) * 0.84, 0.0, 10.0);   // metres of water along the view ray
	vec2 p = wpos.xz;
	vec2 t = TIME * flow;
	float e = 0.25;
	float h0 = fbm(p * 0.6 + t) + fbm(p * 1.7 - t * 1.7) * 0.4;
	float hx = fbm((p + vec2(e, 0)) * 0.6 + t) + fbm((p + vec2(e, 0)) * 1.7 - t * 1.7) * 0.4;
	float hz = fbm((p + vec2(0, e)) * 0.6 + t) + fbm((p + vec2(0, e)) * 1.7 - t * 1.7) * 0.4;
	vec3 n = normalize(vec3((h0 - hx) * 0.35, 1.0, (h0 - hz) * 0.35));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	float k = smoothstep(0.0, 2.2, thick);
	ALBEDO = mix(shallow, deep, k) * mix(0.6, 1.0, smoothstep(0.0, 0.5, thick));
	float foam = smoothstep(0.22, 0.0, thick) * (0.5 + 0.5 * noise(p * 6.0 + t * 3.0));
	ALBEDO = mix(ALBEDO, vec3(0.75, 0.78, 0.74), foam * 0.45);
	ALPHA = clamp(smoothstep(0.0, 0.12, thick) * mix(0.45, 0.9, k) + foam * 0.3, 0.0, 1.0);
	ROUGHNESS = 0.22;
	SPECULAR = 0.35;
	METALLIC = 0.0;
}
