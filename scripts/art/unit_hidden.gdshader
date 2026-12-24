shader_type spatial;
// Flat faint figure where a tree, building or hill hides a unit: drawn only when what is in front is at least `gap`
// metres nearer, so grass, trench edges and the unit itself never trigger it. The stencil keeps overlapping parts even.
render_mode unshaded, cull_back, shadows_disabled, fog_disabled, depth_draw_never, depth_test_disabled, blend_mix;
stencil_mode read, write, compare_not_equal, 7;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec4 own : source_color = vec4(0.80, 0.90, 0.78, 0.09);
uniform vec4 enemy : source_color = vec4(1.0, 0.16, 0.10, 0.09);
uniform float gap = 1.9;
instance uniform float mark : instance_index(1) = 0.0;
instance uniform float gone : instance_index(2) = 0.0;       // bits of the regions (UV2.x) that are no longer there

void vertex() {
	POSITION = mark > 0.5 ? PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0) : vec4(2.0, 2.0, 2.0, 1.0);
	if ((int(gone + 0.5) & (1 << int(UV2.x + 0.5))) != 0) {
		POSITION = vec4(uintBitsToFloat(0x7fc00000u));
	}
}

void fragment() {
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_tex, SCREEN_UV).r, 1.0);
	if (v.z / v.w - VERTEX.z < ((int(gone + 0.5) & 128) != 0 ? max(gap, 4.5) : gap)) {
		discard;
	}
	vec4 c = mark > 1.5 ? enemy : own;
	ALBEDO = c.rgb;
	ALPHA = c.a;
}
