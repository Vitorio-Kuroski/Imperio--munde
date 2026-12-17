// Contorno da província selecionada (BorderLayer): fitas do ImBorders.bands — UV.y = distância à divisa em px do
// mapa (0 na divisa, `width` na outra borda), COLOR.rg = normal para dentro da fita ÷ 8. Medido nas capturas do EU4
// (Maine selecionada, ~7,5 px de tela por px do mapa): por dentro da província um brilho amarelo-claro (255, 224, 133 no
// pico, a ~0,35 px da divisa, some em ~1 px); por fora a faixa da cor NGraphics BORDER_COLOR_SELECTION (1,0/0,8/0,0).
// De longe a fita cresce até `min_px` na tela para não sumir. APROXIMAÇÃO: o EU4 desenha a borda da seleção no motor
// (border.shader com COLOR_TINT/GLOW_COLOR que ele passa).
shader_type canvas_item;

uniform bool inner = true;
uniform vec4 sel_color : source_color = vec4(1.0, 0.8, 0.0, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.878, 0.522, 1.0);
uniform float width = 1.0;
uniform float min_px = 3.0;

varying float t;          // 0 na divisa, 1 na outra borda da fita

void vertex() {
	float scale = max(length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy), 0.0001);
	vec2 n = (COLOR.rg - 0.5) * 8.0;
	float k = max(1.0, min_px / max(width * scale, 0.0001));
	VERTEX += n * UV.y * (k - 1.0);
	t = UV.y / max(width, 0.0001);
}

void fragment() {
	if (inner) {
		float a = smoothstep(0.0, 0.25, t) * (1.0 - smoothstep(0.35, 1.0, t));
		vec3 c = mix(sel_color.rgb, glow_color.rgb, smoothstep(0.1, 0.35, t) * (1.0 - smoothstep(0.35, 0.8, t)));
		COLOR = vec4(c, clamp(a * 1.3, 0.0, 1.0));
	} else {
		COLOR = vec4(sel_color.rgb, (1.0 - smoothstep(0.55, 1.0, t)) * smoothstep(0.0, 0.08, t));
	}
}
