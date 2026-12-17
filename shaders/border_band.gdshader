// Faixas da cor de cada país nas fronteiras de perto (BorderLayer, malha do ImBorders.bands): uma fita do lado
// de dentro do contorno de cada país, contínua pelas junções. UV.x = uma província do país (a cor do dono na
// linha 10 da paleta), UV.y = distância à divisa em px do mapa. Perfil medido nas capturas do EU4 (de dentro
// da divisa para dentro do país): linha escura até 0,2 px do mapa, faixa na cor do país até 1,0, fio escuro
// até 1,13. Só de perto (a faixa com 3 px ou mais na tela); de longe fica a textura border0 (border_line).
shader_type canvas_item;

uniform sampler2D palette : filter_nearest, repeat_disable;

varying float scale;
varying flat vec4 own;

void vertex() {
	scale = max(length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy), 0.0001);
	own = texelFetch(palette, ivec2(int(UV.x + 0.5), 10), 0);
}

void fragment() {
	if (0.8 * scale < 3.0 || own.a < 0.5) {
		discard;
	}
	float d = UV.y;
	float aa = 0.5 / scale;
	vec3 dark = vec3(0.05, 0.05, 0.07);
	vec3 band = clamp(own.rgb * 1.04, 0.0, 1.0);          // CalculateMapLighting num terreno plano
	vec3 col = mix(dark, band, smoothstep(0.2 - aa, 0.2 + aa, d));
	col = mix(col, dark, smoothstep(1.0 - aa, 1.0 + aa, d));
	COLOR = vec4(col, 1.0 - smoothstep(1.13 - aa, 1.13, d));
}
