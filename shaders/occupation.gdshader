shader_type canvas_item;
// Listras de ocupação (OccupationLayer): calculate_secondary do gfx/FX/pdxmap.shader do EU4 —
// lerp(cor, cor secundária, saturate(alfa secundário × alfa da OccupationMask)), com a máscara em posição ÷ 8 e a cor
// secundária pelos pesos bilineares dos 4 pixels vizinhos (GetProvinceColorSampled). Linha 11 da paleta = cor de quem
// ocupa (a = 1 se ocupada).
uniform sampler2D ids : filter_nearest, repeat_disable;
uniform sampler2D palette : filter_nearest, repeat_disable;
uniform sampler2D mask : filter_linear_mipmap, repeat_enable;
uniform vec2 map_size = vec2(5632.0, 2048.0);

int id_at(ivec2 p) {
	p = clamp(p, ivec2(0), ivec2(map_size) - ivec2(1));
	vec4 c = texelFetch(ids, p, 0);
	return int(c.r * 255.0 + 0.5) + int(c.g * 255.0 + 0.5) * 256;
}

vec4 sec(ivec2 p) {
	vec4 c = texelFetch(palette, ivec2(id_at(p), 11), 0);
	return vec4(c.rgb * c.a, c.a);                  // pré-multiplicada (sem franja escura na divisa)
}

void fragment() {
	vec2 f = UV * map_size - 0.5;
	ivec2 i = ivec2(floor(f));
	vec2 w = fract(f);
	vec4 s = mix(mix(sec(i), sec(i + ivec2(1, 0)), w.x), mix(sec(i + ivec2(0, 1)), sec(i + ivec2(1, 1)), w.x), w.y);
	if (s.a <= 0.001) {
		discard;
	}
	// posição do mundo do EU4 (z para o norte) ÷ 8
	vec2 pos = vec2(UV.x * map_size.x, (1.0 - UV.y) * map_size.y) / 8.0;
	float m = texture(mask, pos).a;
	COLOR = vec4(s.rgb / s.a, clamp(s.a * m, 0.0, 1.0));
}
