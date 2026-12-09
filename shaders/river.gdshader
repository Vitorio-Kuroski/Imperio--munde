// Rios (RiverLayer): fita montada uma vez em pixels do mapa. Por vértice: UV = normal da linha (unitária),
// COLOR.r = largura em pixels do mapa, COLOR.g = lado (0 ou 1). A largura é ajustada aqui pelo zoom (no
// mínimo min_px na tela), então mexer a câmera não refaz a malha; borda suave de ~1 px da tela.
shader_type canvas_item;

uniform vec4 river_color : source_color = vec4(0.24, 0.45, 0.78, 0.9);
uniform float min_px = 1.0;
// gfx/FX/river.shader do EU4 (perfis de um lado ao outro das texturas, ver RiverLayer._profile)
uniform sampler2D surface_profile : filter_linear, repeat_disable;
uniform sampler2D bottom_profile : filter_linear, repeat_disable;
uniform sampler2D colormap : filter_linear, repeat_disable;
uniform sampler2D normal_map : filter_linear, repeat_disable;
uniform bool has_eu4 = false;
uniform bool has_normal = false;
uniform vec2 map_size = vec2(5632.0, 2048.0);
uniform vec3 eu4_light = vec3(-0.667, -0.667, 0.333);
varying vec2 map_uv;

vec3 get_overlay(vec3 c, vec3 o, float pct) {
	vec3 r = vec3(o.r < 0.5 ? 2.0 * o.r * c.r : 1.0 - 2.0 * (1.0 - o.r) * (1.0 - c.r),
			o.g < 0.5 ? 2.0 * o.g * c.g : 1.0 - 2.0 * (1.0 - o.g) * (1.0 - c.g),
			o.b < 0.5 ? 2.0 * o.b * c.b : 1.0 - 2.0 * (1.0 - o.b) * (1.0 - c.b));
	return mix(c, r, pct);
}

varying float across;    // distância ao centro, em px da tela, com sinal
varying float half_px;   // meia largura em px da tela

void vertex() {
	float scale = max(length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy), 0.0001);   // px da tela por px do mapa
	float w = max(COLOR.r, min_px / scale);                                      // largura em px do mapa
	float side = COLOR.g * 2.0 - 1.0;
	half_px = w * 0.5 * scale;
	VERTEX += UV * side * (w * 0.5 + 1.0 / scale);                               // + 1 px da tela de borda
	across = side * (half_px + 1.0);
	map_uv = VERTEX / map_size;
}

void fragment() {
	float a = clamp(half_px + 0.5 - abs(across), 0.0, 1.0);
	if (has_eu4) {
		// v de um lado ao outro do rio (0 a 1)
		float v = clamp(across / max(half_px, 0.5) * 0.5 + 0.5, 0.0, 1.0);
		vec4 surf = texture(surface_profile, vec2(0.5, v));
		vec4 bot = texture(bottom_profile, vec2(0.5, v));
		vec3 bottom = get_overlay(bot.rgb, texture(colormap, map_uv).rgb, 0.5);
		vec3 col = mix(bottom, surf.rgb, surf.a * 0.8);
		vec3 n = has_normal ? normalize(texture(normal_map, map_uv).rbg - 0.5) : vec3(0.0, 1.0, 0.0);
		float hl = dot(n, -eu4_light) * 0.5 + 0.5;          // CalculateLighting (AMBIENT 0,2, ×1,2)
		hl *= hl;
		hl = 0.2 + 0.8 * hl;
		col = clamp(hl * col * 1.2, 0.0, 1.0);
		COLOR = vec4(col, bot.a * clamp(half_px + 0.5, 0.0, 1.0));
	} else {
		COLOR = vec4(river_color.rgb, river_color.a * a);
	}
}
