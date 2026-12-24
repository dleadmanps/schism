// Blood, oil and scorch marks that stay for the whole match (scripts/fx/stains.gd writes the textures, map-wide, seen from above).
// stain_tex: r = blood, a = oil and soot (Godot reads a two-channel RD texture as luminance + alpha: sample it with .ra). stain_time_tex: second at which the blood or oil fell.
uniform sampler2D stain_tex : filter_linear_mipmap, repeat_disable, hint_default_black;
uniform sampler2D stain_time_tex : filter_linear, repeat_disable, hint_default_black;
uniform vec2 stain_size = vec2(256.0);
uniform float stain_now = 0.0;
uniform bool stain_on = false;
uniform vec2 stain_dry = vec2(30.0, 60.0);     // starts to darken after x seconds, done y seconds later

// Covers `col` with the marks at a point; wet = 1 on fresh blood or oil.
vec3 stain_cover(vec3 col, vec2 cover, float t, out float wet) {
	float dry = smoothstep(stain_dry.x, stain_dry.x + stain_dry.y, stain_now - t);
	float blood = smoothstep(0.30, 0.62, cover.r);       // the edge stays crisp however near the camera is
	float thick = 0.72 + 0.28 * smoothstep(0.55, 1.0, cover.r);
	float grain = clamp(0.62 + 0.38 * dot(col, vec3(0.3, 0.59, 0.11)) / 0.09, 0.62, 1.35);      // the ground's texture stays in the mark
	col = mix(col, vec3(0.014, 0.012, 0.011), cover.g * 0.92);
	col = mix(col, mix(vec3(0.118, 0.0065, 0.0012), vec3(0.036, 0.0055, 0.0032), dry) * grain, blood * mix(0.94, 0.90, dry) * thick);
	wet = max(blood, cover.g * 0.7) * (1.0 - dry);
	return col;
}
