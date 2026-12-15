shader_type canvas_item;
// The terrain bands (map_view.gd), with moving water on the river waterfalls
// (Dec 15). Ordinary tiles draw the atlas as usual. A waterfall quad carries
// UVs from 2 up: x 2-3 across the fall, y from 2 down the fall in stripe units
// (from 50 when frozen, which stops it). A foam pool carries UVs around (6, 6),
// 1 at its rim. Neither samples the atlas: their colour is the vertex colour.

uniform float fall_speed = 1.4;

varying vec4 vcol;

void vertex() {
	vcol = COLOR;
}

float hash(float n) {
	return fract(sin(n * 12.9898) * 43758.5453);
}

void fragment() {
	if (UV.x > 4.5) {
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
		COLOR = vec4(vcol.rgb * shade, vcol.a * mix(0.4, 0.95, edge));
	}
}
