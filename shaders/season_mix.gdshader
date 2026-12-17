shader_type canvas_item;
// Mistura dois colormaps de estação (SeasonColormap): lerp(TerrainColorTint, TerrainColorTintSecond,
// SeasonLerp) do gfx/FX/pdxmap.shader, assado numa textura só.
uniform sampler2D a : filter_nearest, repeat_disable;
uniform sampler2D b : filter_nearest, repeat_disable;
uniform float t = 0.0;

void fragment() {
	COLOR = vec4(mix(texture(a, UV).rgb, texture(b, UV).rgb, t), 1.0);
}
