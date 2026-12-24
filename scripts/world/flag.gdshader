shader_type spatial;
render_mode cull_disabled;
// The Unbound's flag over a stronghold: rust-orange cloth, dark band, hand-painted crystal. UV is in metres (texture tile 1 m), the pole is at the mesh's low x.
uniform sampler2D weave : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 cloth : source_color = vec3(0.80, 0.27, 0.07);
uniform vec3 paint : source_color = vec3(0.88, 0.80, 0.62);
uniform vec2 pole = vec2(-4.58, 9.15);   // x of the hoist, y of the upper edge
uniform vec2 size = vec2(3.3, 2.1);
varying vec2 p;
void vertex() {
	p = vec2(VERTEX.x - pole.x, pole.y - VERTEX.y) / size;
	float k = p.x;
	float w = TIME * 4.2 - p.x * 7.0;
	VERTEX.z += (sin(w + p.y * 1.3) * 0.26 + sin(w * 1.7 + 1.0) * 0.08) * k;
	VERTEX.y -= k * k * (0.28 + 0.08 * sin(TIME * 1.3));
	VERTEX.x -= k * 0.15 * (1.0 + sin(w));
	NORMAL = normalize(vec3(cos(w + p.y * 1.3) * 0.75 * k, 0.12, 1.0));
}
void fragment() {
	// a crystal: tall lozenge with a dark cut down one side
	vec2 q = (p - vec2(0.46, 0.44)) * size;
	float gem = smoothstep(0.03, -0.01, abs(q.x) / 0.42 + abs(q.y) / 0.74 - 1.0);
	float cut = smoothstep(0.03, 0.0, abs(q.x - 0.12 + abs(q.y) * 0.16) - 0.03);
	vec3 c = mix(cloth, cloth * 0.25, step(0.84, p.y));
	c = mix(c, paint, gem * (1.0 - cut) * 0.9);
	float worn = 0.82 + 0.18 * sin(p.x * 23.0 + sin(p.y * 17.0) * 2.0) * sin(p.y * 31.0);
	ALBEDO = c * worn;
	if (p.x > 0.965 + 0.03 * sin(p.y * 60.0)) discard;
	NORMAL_MAP = texture(weave, UV * 2.0).rgb;
	NORMAL_MAP_DEPTH = 0.15;
	ROUGHNESS = 0.9;
	BACKLIGHT = ALBEDO * 0.5;
}
