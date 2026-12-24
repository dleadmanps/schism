// How far a dead body has darkened: 0 for 30 s after death, 1 from 90 s on (the same times as the blood, Fx.DRY_START / DRY_TIME).
uniform float now = 0.0;

float dry_of(float died) {
	return died < -90000.0 ? 0.0 : smoothstep(30.0, 90.0, now - died);
}
