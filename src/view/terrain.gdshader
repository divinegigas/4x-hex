shader_type canvas_item;
// The terrain bands (map_view.gd), with moving water on the river waterfalls
// (Dec 15). Ordinary tiles draw the atlas as usual. A waterfall quad carries
// UVs from 2 up: x 2-3 across the fall, y from 2 down the fall in stripe units
// (from 50 when frozen, which stops it). A foam pool carries UVs around (6, 6),
// 1 at its rim. A mist cloud carries UVs with x 9-11 and y 9-11 plus twice a
// whole-number seed. A swamp pool's gas bubbles (Dec 18) carry UVs with x
// 13-15 and y 13-15 plus twice a whole-number seed. None of these samples the
// atlas: their colour is the vertex colour.

uniform float fall_speed = 1.4;
uniform float mist_speed = 0.25;
uniform float bubble_speed = 0.35;

varying vec4 vcol;

void vertex() {
	vcol = COLOR;
}

float hash(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i.x + i.y * 57.0);
	float b = hash(i.x + 1.0 + i.y * 57.0);
	float c = hash(i.x + (i.y + 1.0) * 57.0);
	float d = hash(i.x + 1.0 + (i.y + 1.0) * 57.0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void fragment() {
	if (UV.x > 12.5) {
		// Swamp gas: a few bubbles swell on the pool, each at its own spot and
		// pace, then burst into a fading ring.
		float k = (UV.y - 13.0) * 0.5;
		float seed = floor(k);
		vec2 p = vec2(UV.x - 14.0, fract(k) * 2.0 - 1.0);
		float a = 0.0;
		float lit = 0.0;
		for (int i = 0; i < 3; i++) {
			float fi = float(i);
			float life = TIME * bubble_speed * (0.7 + 0.6 * hash(seed * 7.1 + fi)) + hash(seed * 3.3 + fi * 5.7);
			float cycle = floor(life);
			float ph = fract(life);
			vec2 at = vec2(hash(seed + fi * 13.0 + cycle * 1.7), hash(seed * 2.0 + fi * 17.0 + cycle * 2.3)) * 1.1 - 0.55;
			float d = length(p - at);
			float grow = smoothstep(0.0, 0.7, ph);
			float r = 0.07 + 0.22 * grow;
			if (ph < 0.82) {
				// The bubble: a rim with a bright speck up and left.
				float rim = smoothstep(r, r - 0.05, d) * (0.45 + 0.55 * smoothstep(r - 0.1, r, d));
				a = max(a, rim * smoothstep(0.0, 0.1, ph));
				lit = max(lit, smoothstep(0.05, 0.0, length(p - at + vec2(r * 0.4, r * 0.45))) * grow);
			} else {
				// The burst: a thin ring running outward and fading.
				float q = (ph - 0.82) / 0.18;
				float rr = r + q * 0.18;
				a = max(a, smoothstep(0.045, 0.0, abs(d - rr)) * (1.0 - q));
			}
		}
		float edge = 1.0 - smoothstep(0.75, 1.0, length(p));
		COLOR = vec4(mix(vcol.rgb, vec3(1.0), lit * 0.6), vcol.a * a * edge);
	} else if (UV.x > 8.5) {
		// Mist: soft round haze with slow puffs drifting up through it.
		float k = (UV.y - 9.0) * 0.5;
		float seed = floor(k);
		vec2 p = vec2(UV.x - 10.0, fract(k) * 2.0 - 1.0);
		float r = length(p * vec2(1.0, 1.15));
		float shape = 1.0 - smoothstep(0.3, 1.0, r);
		float t = TIME * mist_speed;
		vec2 q = p * 2.2 + vec2(seed * 3.7, seed * 1.3);
		float n = noise(q + vec2(t * 0.6, t * 2.0)) * 0.65 + noise(q * 2.1 + vec2(-t, t * 3.0)) * 0.35;
		float a = shape * (0.55 + 0.45 * n);
		COLOR = vec4(vcol.rgb, vcol.a * a);
	} else if (UV.x > 4.5) {
		// Foam: a soft pool with ripples running outward.
		vec2 p = UV - vec2(6.0);
		float r = length(p);
		float ripple = 0.75 + 0.25 * sin(r * 11.0 - TIME * 3.2);
		float a = (1.0 - smoothstep(0.3, 1.0, r)) * ripple * 0.85;
		COLOR = vec4(vcol.rgb, vcol.a * a);
	} else if (UV.x > 1.5) {
		// Falling water: thin vertical lanes, each with bright streaks sliding
		// down at its own pace, paler toward the edges of the fall.
		bool frozen = UV.y > 40.0;
		vec2 p = vec2(UV.x - 2.0, UV.y - (frozen ? 50.0 : 2.0));
		float t = frozen ? 0.0 : TIME * fall_speed;
		float lanes = 11.0;
		float lane = floor(p.x * lanes);
		float within = fract(p.x * lanes);
		float pace = 0.8 + 0.5 * hash(lane + 3.1);
		float flow = fract(p.y * 0.35 - t * pace + hash(lane));
		float streak = smoothstep(0.0, 0.25, flow) * (1.0 - smoothstep(0.45, 1.0, flow));
		float thread = 0.6 + 0.4 * smoothstep(0.0, 0.5, within) * smoothstep(1.0, 0.5, within);
		float edge = smoothstep(0.0, 0.18, p.x) * smoothstep(0.0, 0.18, 1.0 - p.x);
		float shade = 0.78 + 0.35 * streak * thread;
		COLOR = vec4(vcol.rgb * shade, vcol.a * mix(0.0, 0.95, edge));
	}
}
