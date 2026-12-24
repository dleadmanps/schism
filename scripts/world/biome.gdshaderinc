// Which land a point belongs to (0 = Unbound, 1 = Concord). One texel per map cell in biome_tex:
// r = land, g = conversion activity (1 while the cell is changing), b = direction (1 = toward Concord), a = 0 where the
// cell has a crater. The border is warped and broken with noise, so cells never show.
// All noise comes from one small texture of random values: procedural noise here cost over 10 ms a frame.
uniform sampler2D biome_tex : filter_linear, repeat_disable;
uniform sampler2D bio_noise_tex : filter_linear, repeat_enable;      // 256 x 256, four independent random channels
uniform vec2 biome_size = vec2(256.0);    // metres
uniform float biome_cell = 4.0;           // metres per texel

vec4 bio_noise4(vec2 p) {
	vec2 i = floor(p), f = p - i;
	return textureLod(bio_noise_tex, (i + f * f * (3.0 - 2.0 * f) + 0.5) / 256.0, 0.0);
}
vec3 bio_raw(vec2 xz) {
	vec2 w = bio_noise4(xz * 0.21).xy - 0.5;
	w += (bio_noise4(xz * 0.7 + 11.0).zw - 0.5) * 0.35;
	vec2 uv = (xz + w * 7.0) / biome_size;
	vec2 o = vec2(0.42 * biome_cell) / biome_size;      // four taps round off the bilinear diamonds
	return 0.25 * (textureLod(biome_tex, uv + o, 0.0).rgb + textureLod(biome_tex, uv - o, 0.0).rgb
		+ textureLod(biome_tex, uv + vec2(o.x, -o.y), 0.0).rgb + textureLod(biome_tex, uv + vec2(-o.x, o.y), 0.0).rgb);
}
// Progress of a point, 0 to 1, broken up by noise at three sizes. The noise fades out at both ends, so finished land is clean.
// The stages follow it: 0.05 grass browns, 0.2 - 0.7 it thins, 0.15 - 0.6 the soil darkens and cracks, 0.45 - 0.95 slag and craters.
float bio_val(float v, vec2 xz) {
	float n = (bio_noise4(xz * 0.45).x - 0.5) * 0.7 + (bio_noise4(xz * 1.7 + 5.0).y - 0.5) * 0.45 + (bio_noise4(xz * 5.3).z - 0.5) * 0.25;
	return clamp(v + n * 4.0 * v * (1.0 - v) * 0.75, 0.0, 1.0);
}
