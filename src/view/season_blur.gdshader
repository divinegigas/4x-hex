// Season change (src/view/season_fx.gd): blurs and darkens what is under it.
// A 32-tap spiral (Vogel disc) turned by a per-pixel hash, so it reads as a
// soft blur instead of a grid of ghosts, and it works in the Compatibility
// renderer (web) without screen mipmaps. textureLod(…, 0.0) matters: the
// turned taps make neighbouring UVs jump, and plain texture() would then pick
// an empty mip level and go black. `amount` 0..1 drives both.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float amount = 0.0;
uniform float radius = 5.0;
uniform float darken = 0.35;
uniform vec4 shade : source_color = vec4(0.02, 0.02, 0.04, 1.0);

const int TAPS = 32;

float hash(vec2 p) {
	// Interleaved gradient noise: no sin() of big numbers, which loses
	// precision on some GPUs (web) and turns taps black.
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	// `radius` was the tap spacing of the old 7x7 kernel; the disc spans 2.4x it.
	float reach = radius * 2.4 * amount;
	float spin = hash(floor(SCREEN_UV / SCREEN_PIXEL_SIZE)) * 6.2831853;
	vec3 sum = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	float weight = 1.0;
	for (int i = 0; i < TAPS; i++) {
		float r = sqrt((float(i) + 0.5) / float(TAPS));
		float a = float(i) * 2.3999632 + spin;
		vec2 off = vec2(cos(a), sin(a)) * r * reach;
		float k = exp(-r * r * 2.0);
		sum += textureLod(screen_tex, SCREEN_UV + off * SCREEN_PIXEL_SIZE, 0.0).rgb * k;
		weight += k;
	}
	vec3 c = mix(sum / weight, shade.rgb, darken * amount);
	COLOR = vec4(c, 1.0);
}
