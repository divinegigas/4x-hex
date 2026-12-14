// Summer (src/view/season_fx.gd): faint warm light shafts from the top-left
// corner, slowly shifting. Added on top of the screen; `strength` is the brightness.
shader_type canvas_item;
render_mode blend_add;

uniform float strength = 0.12;
uniform vec4 tint : source_color = vec4(1.0, 0.88, 0.6, 1.0);
uniform float aspect = 1.7778;

void fragment() {
	vec2 p = vec2(UV.x * aspect, UV.y);
	vec2 d = p - vec2(-0.15, -0.35);
	float ang = atan(d.y, d.x);
	float r = length(d);
	// A few broad shafts with thinner ones inside, drifting very slowly.
	float broad = 0.5 + 0.5 * sin(ang * 11.0 + TIME * 0.11);
	float thin = 0.5 + 0.5 * sin(ang * 29.0 - TIME * 0.07);
	float rays = smoothstep(0.35, 1.0, broad) * (0.55 + 0.45 * thin);
	float fall = 1.0 - smoothstep(0.2, 2.1, r);  // smoothstep needs edge0 < edge1 in GLSL
	COLOR = vec4(tint.rgb * rays * fall * strength, 1.0);
}
