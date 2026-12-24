shader_type spatial;
// Body of every unit (owner: units). PBR from the baked atlas plus what makes a 60 pixel figure readable:
// sharper mips, a key light fixed to the camera's upper left that no shadow removes, a sky rim, and a faction gain.
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
stencil_mode write, compare_always, 7;       // hidden figures of others never tint a unit in view

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 gain = vec3(1.0);
uniform float saturation = 1.0;
uniform float mip_bias = -0.9;
uniform float key = 0.42;
uniform float floor_light = 0.10;
uniform vec3 rim_color : source_color = vec3(0.75, 0.85, 1.0);
uniform float rim = 0.3;
instance uniform float readable : instance_index(0) = 0.0;
#include "res://scripts/art/dry.gdshaderinc"
instance uniform float died : instance_index(3) = -100000.0;      // time of death on the clock `now`
varying flat float glow;
instance uniform float gone : instance_index(2) = 0.0;       // bits of the regions (UV2.x) that are no longer there

void vertex() {
	glow = COLOR.a * 8.0;
	if ((int(gone + 0.5) & (1 << int(UV2.x + 0.5))) != 0) {
		VERTEX = vec3(uintBitsToFloat(0x7fc00000u));
	}
}

void fragment() {
	vec3 a = texture(albedo_tex, UV, mip_bias).rgb * mix(vec3(0.74), gain, readable);   // portraits have their own strong sun
	float l = dot(a, vec3(0.3, 0.59, 0.11));
	a = max(mix(vec3(l), a, saturation), vec3(0.0));
	a *= 1.0 / (1.0 + max(l - 0.35, 0.0) * 1.6);        // pale cloth and white panels keep their shading
	float dry = dry_of(died);                           // bodies step back behind the living
	a = mix(a, vec3(dot(a, vec3(0.3, 0.59, 0.11))), 0.5 * dry) * (1.0 - min(0.6 + 0.25 * l, 0.82) * dry);
	a /= 1.0 + 22.0 * dry * max(dot(a, vec3(0.3, 0.59, 0.11)) - 0.04, 0.0);      // white plates end as dark as cloth: no wreck looks alive
	SPECULAR = 0.5 * (1.0 - 0.8 * dry);
	vec3 orm = texture(orm_tex, UV, mip_bias).rgb;
	ALBEDO = a;
	NORMAL_MAP = texture(normal_tex, UV, mip_bias).rgb;
	AO = orm.r;
	AO_LIGHT_AFFECT = 0.2;
	ROUGHNESS = mix(orm.g, 1.0, 0.6 * dry);
	METALLIC = orm.b * 0.8 * (1.0 - dry);
	if (glow > 0.1) {            // crystals, lamps, screens
		ALBEDO = pow(COLOR.rgb, vec3(2.2));
		NORMAL_MAP = vec3(0.5, 0.5, 1.0);
		AO = 1.0;
		ROUGHNESS = 0.25;
		METALLIC = 0.0;
		ALBEDO *= 1.0 - 0.92 * dry;
		EMISSION = ALBEDO * glow * (1.0 - dry);
	} else if (readable > 0.0) {
		float d = max(dot(NORMAL, normalize(vec3(-0.62, 0.62, 0.48))), 0.0);
		float edge = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5) * smoothstep(-0.35, 0.6, NORMAL.y - 0.35 * NORMAL.x);
		EMISSION = readable * (1.0 - dry) * (a * (key * d + floor_light) * mix(0.6, 1.0, orm.r) + rim_color * edge * rim * (0.35 + a));
	}
}
