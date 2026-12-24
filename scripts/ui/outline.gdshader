shader_type spatial;
// Enemy outline: the model's back faces pushed out by a fixed number of pixels (Entity.set_outline).
render_mode unshaded, cull_front, shadows_disabled, fog_disabled, depth_draw_never, blend_mix;

uniform vec4 tint : source_color = vec4(1.0, 0.1, 0.06, 0.55);
uniform float px = 1.4;          // width in pixels at 1080p

void vertex() {
	vec4 p = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec2 n = (PROJECTION_MATRIX * vec4(MODELVIEW_NORMAL_MATRIX * NORMAL, 0.0)).xy;
	n.x *= VIEWPORT_SIZE.x / VIEWPORT_SIZE.y;
	float l = length(n);
	if (l > 0.0001) {
		n /= l;
		p.xy += n * vec2(VIEWPORT_SIZE.y / VIEWPORT_SIZE.x, 1.0) * px * 2.0 / 1080.0 * p.w;
	}
	POSITION = p;
}

void fragment() {
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
