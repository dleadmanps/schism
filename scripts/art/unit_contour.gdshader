shader_type spatial;
// Thin soft dark edge round a unit: its back faces pushed out by a fixed number of pixels. Drawn before the red or green
// outline of Entity.set_outline, so a marked unit shows the colour with a dark line outside it.
render_mode unshaded, cull_front, shadows_disabled, fog_disabled, depth_draw_never, blend_mix;

uniform vec4 tint : source_color = vec4(0.02, 0.017, 0.013, 0.62);
uniform float px = 1.5;                 // width in pixels at 1080p
instance uniform float mark : instance_index(1) = 0.0;       // 0 none, 1 own, 2 enemy
instance uniform float gone : instance_index(2) = 0.0;       // bits of the regions (UV2.x) that are no longer there

void vertex() {
	vec4 p = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec2 n = (PROJECTION_MATRIX * vec4(MODELVIEW_NORMAL_MATRIX * NORMAL, 0.0)).xy;
	n.x *= VIEWPORT_SIZE.x / VIEWPORT_SIZE.y;
	float l = length(n);
	float w = mark > 1.5 ? px + 1.0 : px;
	if (l > 0.0001) {
		p.xy += n / l * vec2(VIEWPORT_SIZE.y / VIEWPORT_SIZE.x, 1.0) * w * 2.0 / 1080.0 * p.w;
	}
	POSITION = mark > 0.5 ? p : vec4(2.0, 2.0, 2.0, 1.0);
	if ((int(gone + 0.5) & (1 << int(UV2.x + 0.5))) != 0) {
		POSITION = vec4(uintBitsToFloat(0x7fc00000u));
	}
}

void fragment() {
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
