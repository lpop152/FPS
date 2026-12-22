// Woven chain-link infill for the lane fences.
//
// The lattice is projected from LOCAL space (metres) rather than UV, so a 6 m
// wide panel and a 3 m gate get the same diamond size — UV projection stretches
// cells into horizontal slats on long strips.
//
// Wire thickness widens slightly where the weave goes sub-pixel, then the mask
// fades to a light haze so distant fences never collapse into a solid slab.
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

uniform vec4 wire_color : source_color = vec4(0.46, 0.47, 0.45, 1.0);
/// Diamond pitch in metres.
uniform float cell_size : hint_range(0.02, 0.6) = 0.105;
/// Wire thickness as a fraction of one cell.
uniform float wire : hint_range(0.02, 0.6) = 0.16;
uniform float metallic_amt : hint_range(0.0, 1.0) = 0.45;
uniform float roughness_amt : hint_range(0.0, 1.0) = 0.48;

// Panel-plane coordinates captured in MODEL space. In fragment(), VERTEX is in
// view space, so the lattice would swim with the camera if sampled there.
varying vec2 panel_xy;

void vertex() {
	panel_xy = vec2(VERTEX.z, VERTEX.y);
}

void fragment() {
	vec2 g = panel_xy / cell_size;
	// Rotate 45° so the weave reads as diamonds, not squares.
	vec2 r = vec2(g.x + g.y, g.x - g.y) * 0.5;
	vec2 f = abs(fract(r) - 0.5);
	float d = min(f.x, f.y);

	float aa = max(fwidth(r.x), fwidth(r.y));
	float w = wire * 0.5 + min(aa, wire * 1.2) * 0.45;
	float mask = 1.0 - smoothstep(w * 0.6, w, d);

	float sub = smoothstep(wire * 0.9, wire * 2.6, aa);
	mask = mix(mask, 0.22, sub);

	ALBEDO = wire_color.rgb * (0.72 + 0.30 * mask);
	METALLIC = metallic_amt;
	ROUGHNESS = roughness_amt;
	ALPHA = mask;
	ALPHA_SCISSOR_THRESHOLD = 0.22;
	BACKLIGHT = wire_color.rgb * 0.25;
}
