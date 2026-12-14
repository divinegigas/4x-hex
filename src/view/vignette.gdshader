// Darkens the screen edges (MapView.make_vignette_layer, data/view.json "vignette").
shader_type canvas_item;

uniform vec4 tint : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float strength = 0.5;
uniform float inner = 0.45;
uniform float outer = 0.95;

void fragment() {
	vec2 d = (UV - 0.5) * 2.0;
	float r = length(d) / 1.41421356;
	COLOR = vec4(tint.rgb, smoothstep(inner, outer, r) * strength);
}
