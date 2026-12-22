shader_type canvas_item;
render_mode unshaded;

// Screen-space blur used behind the pause menu. Requires a BackBufferCopy
// node placed before this ColorRect so SCREEN_TEXTURE holds the game frame.
uniform sampler2D SCREEN_TEXTURE : hint_screen_texture, repeat_disable, filter_linear;
uniform float blur_radius : hint_range(0.0, 8.0) = 3.0;
uniform float darkness : hint_range(0.0, 1.0) = 0.55;

void fragment() {
	vec2 texel = SCREEN_PIXEL_SIZE * blur_radius;
	// 9-tap cross + diagonal sampling approximates a soft Gaussian blur.
	vec3 col = texture(SCREEN_TEXTURE, SCREEN_UV).rgb * 0.25;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2( texel.x, 0.0)).rgb * 0.125;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2(-texel.x, 0.0)).rgb * 0.125;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2(0.0,  texel.y)).rgb * 0.125;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2(0.0, -texel.y)).rgb * 0.125;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2( texel.x,  texel.y)).rgb * 0.0625;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2(-texel.x,  texel.y)).rgb * 0.0625;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2( texel.x, -texel.y)).rgb * 0.0625;
	col += texture(SCREEN_TEXTURE, SCREEN_UV + vec2(-texel.x, -texel.y)).rgb * 0.0625;

	col *= (1.0 - darkness);
	COLOR = vec4(col, 1.0);
}
