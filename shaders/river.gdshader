// Rios (RiverLayer): fita montada uma vez em pixels do mapa. Por vértice: UV = normal da linha (unitária),
// COLOR.r = largura em pixels do mapa, COLOR.g = lado (0 ou 1). A largura é ajustada aqui pelo zoom (no
// mínimo min_px na tela), então mexer a câmera não refaz a malha; borda suave de ~1 px da tela.
shader_type canvas_item;

uniform vec4 river_color : source_color = vec4(0.24, 0.45, 0.78, 0.9);
uniform float min_px = 1.0;

varying float across;    // distância ao centro, em px da tela, com sinal
varying float half_px;   // meia largura em px da tela

void vertex() {
	float scale = max(length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy), 0.0001);   // px da tela por px do mapa
	float w = max(COLOR.r, min_px / scale);                                      // largura em px do mapa
	float side = COLOR.g * 2.0 - 1.0;
	half_px = w * 0.5 * scale;
	VERTEX += UV * side * (w * 0.5 + 1.0 / scale);                               // + 1 px da tela de borda
	across = side * (half_px + 1.0);
}

void fragment() {
	float a = clamp(half_px + 0.5 - abs(across), 0.0, 1.0);
	COLOR = vec4(river_color.rgb, river_color.a * a);
}
