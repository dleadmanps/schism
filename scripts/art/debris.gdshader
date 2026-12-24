shader_type spatial;
// Small debris that stays (owner: units): colour and time of death per instance.
#include "res://scripts/art/dry.gdshaderinc"
varying flat float died;

void vertex() {
	died = INSTANCE_CUSTOM.x;
}

void fragment() {
	vec3 a = COLOR.rgb;
	float d = dry_of(died);
	ALBEDO = mix(a, vec3(dot(a, vec3(0.3, 0.59, 0.11))), 0.4 * d) * (1.0 - 0.6 * d);
	ROUGHNESS = mix(0.5, 0.95, d);
}
