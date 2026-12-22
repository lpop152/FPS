// Frosted glass with engraved topographic contour lines.
//
// The pattern is generated procedurally: a 4-octave value-noise field is sliced
// into evenly spaced bands, and each band edge becomes a 1-pixel-thin white
// contour — the same "equal elevation" language as the reference material.
// A second, thinner set of minor contours sits between the majors so the glass
// reads as densely engraved instead of striped.
//
// The pane itself stays a normal lit translucent surface (not unshaded) so the
// range lighting, SSAO and glow still act on it; the contour lines get a small
// emissive boost plus a bright border seam to fake glass thickness.
//
// Back faces are culled on purpose: with a 1.5 cm box and additive blending,
// drawing both faces doubles the alpha and the pane reads as a solid slab.
shader_type spatial;
render_mode blend_mix, depth_draw_never, diffuse_burley, specular_schlick_ggx;

uniform vec4 glass_tint : source_color = vec4(0.80, 0.88, 0.86, 1.0);
uniform float glass_alpha : hint_range(0.0, 1.0) = 0.30;
uniform vec4 line_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
/// Noise frequency. Higher = smaller, busier landforms.
uniform float noise_scale : hint_range(0.1, 12.0) = 1.7;
/// Major contours per unit of noise height.
uniform float contour_bands : hint_range(1.0, 40.0) = 6.0;
/// Line thickness in band units.
uniform float line_width : hint_range(0.005, 0.4) = 0.075;
/// Opacity of the five minor contours between each major.
uniform float minor_alpha : hint_range(0.0, 1.0) = 0.5;
uniform float line_emission : hint_range(0.0, 3.0) = 0.5;
uniform float frost_roughness : hint_range(0.0, 1.0) = 0.45;
uniform float edge_brightness : hint_range(0.0, 2.0) = 0.8;
uniform float backlight : hint_range(0.0, 1.0) = 0.30;
/// Keeps the contour scale constant across differently sized panes.
uniform vec2 panel_uv_scale = vec2(1.0, 1.0);

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.55;
	// Three octaves only: a fourth turns the landforms into tangled veins
	// instead of the smooth nested loops of a real contour map.
	for (int i = 0; i < 3; i++) {
		v += amp * vnoise(p);
		p *= 2.11;
		amp *= 0.40;
	}
	return v;
}

// 1.0 on a band edge, 0.0 between edges. fwidth keeps it crisp at any distance.
float contour(float t, float w) {
	float f = fract(t);
	float d = min(f, 1.0 - f);
	float aa = max(fwidth(t) * 1.15, 0.0006);
	return 1.0 - smoothstep(w * 0.5, w * 0.5 + aa, d);
}

void fragment() {
	vec2 uv = UV * panel_uv_scale;
	float h = fbm(uv * noise_scale);
	float t = h * contour_bands;

	float major = contour(t, line_width);
	float minor = contour(t * 4.0, line_width * 0.8) * minor_alpha * (1.0 - major);
	float lines = clamp(major + minor, 0.0, 1.0);

	// Bright inner seam: reads as the polished edge of a thick glass slab.
	vec2 e = min(UV, vec2(1.0) - UV);
	float edge = 1.0 - smoothstep(0.0, 0.010, min(e.x, e.y));

	ALBEDO = mix(glass_tint.rgb, line_color.rgb, lines);
	ALPHA = clamp(glass_alpha + lines * 0.58 + edge * 0.40, 0.0, 1.0);
	ROUGHNESS = mix(frost_roughness, 0.65, lines);
	METALLIC = 0.0;
	SPECULAR = 0.55;
	EMISSION = line_color.rgb * (lines * line_emission + edge * edge_brightness * 0.22)
			+ glass_tint.rgb * backlight * 0.10;
}
