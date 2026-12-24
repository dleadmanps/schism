shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
// Additive HDR glow / streak / ring quads (muzzle flashes, tracers, lasers, shock rings).
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform float emis = 4.0;
void fragment() {
	float a = texture(tex, UV).a;
	ALBEDO = tint.rgb * emis * a * tint.a;
	ALPHA = a * tint.a;
}
