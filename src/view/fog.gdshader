// Drifting mist over the map (MapView's fog layer). Two layers of the same
// seamless noise slide in opposite directions; settings come from data/view.json "fog".
shader_type canvas_item;

uniform sampler2D noise_tex : repeat_enable, filter_linear;
uniform vec4 fog_color : source_color = vec4(0.55, 0.53, 0.66, 1.0);
uniform float density = 0.3;
uniform float noise_scale = 0.0012;
uniform vec2 speed = vec2(0.006, 0.003);
uniform float low = 0.45;
uniform float high = 0.85;

varying vec2 world;

void vertex() {
	world = VERTEX;
}

void fragment() {
	vec2 uv = world * noise_scale;
	float n1 = texture(noise_tex, uv + TIME * speed).r;
	float n2 = texture(noise_tex, uv * 2.3 - TIME * speed * 1.7).r;
	float n = n1 * 0.65 + n2 * 0.35;
	COLOR = vec4(fog_color.rgb, smoothstep(low, high, n) * density);
}
