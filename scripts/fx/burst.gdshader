shader_type particles;
// Shared emitter for all small debris: Fx feeds single particles with emit_particle(), nothing is emitted by itself.
// CUSTOM: x life in seconds, y gravity, z size, w 1 = shrinks and points along its path (sparks), 0 = tumbles.

void start() {
	USERDATA1 = vec4(0.0);
}

void process() {
	USERDATA1.x += DELTA;
	float k = USERDATA1.x / max(CUSTOM.x, 0.01);
	if (k >= 1.0) {
		ACTIVE = false;
	}
	VELOCITY.y -= CUSTOM.y * DELTA;
	float s = CUSTOM.z;
	vec3 x = vec3(1.0, 0.0, 0.0);
	vec3 y = vec3(0.0, 1.0, 0.0);
	if (CUSTOM.w > 0.5) {
		s *= 1.0 - k;
		y = normalize(VELOCITY + vec3(0.0001));
		x = normalize(cross(y, vec3(-0.577, -0.577, -0.577)));      // flat side to the fixed camera
	} else {
		float a = USERDATA1.x * 7.0 + float(INDEX);
		x = vec3(cos(a), 0.0, sin(a));
		y = normalize(vec3(sin(a) * 0.5, 1.0, cos(a * 0.7) * 0.5));
	}
	vec3 z = normalize(cross(x, y));
	x = cross(y, z);
	TRANSFORM[0].xyz = x * s;
	TRANSFORM[1].xyz = y * s;
	TRANSFORM[2].xyz = z * s;
}
