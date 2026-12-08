// Fronteiras em curvas lisas (BorderLayer): malha de fitas montada uma vez em C++ (ImBorders). Por vértice:
// UV = ids das províncias da esquerda (x) e da direita (y); COLOR.rg = normal da esquerda ÷ 2 em 0..1,
// COLOR.b = lado (1 = esquerda). O tipo da linha e a largura saem da paleta do mapa (as mesmas linhas do
// map.gdshader), então trocar o dono de uma província só muda a paleta.
//   entre países: de perto linha escura no meio, faixa na cor do país de cada lado e fio escuro por fora
//     (medido nas capturas do EU4: 0,2 / 1,0 / 1,13 px do mapa de cada lado); de longe a textura border0;
//   fronteira do modo de mapa (culturas, religiões, produtos, nós, regiões) com o mesmo dono: border0;
//   entre áreas (modo regiões): border2; entre províncias e entre mares: border1.
// Largura das texturas: 2 × NGraphics BORDER_WIDTH px do mapa, no mínimo uns px na tela de longe.
// APROXIMAÇÃO: o EU4 monta as malhas e escolhe as texturas/COLOR_TINT no motor.
shader_type canvas_item;

uniform sampler2D palette : filter_nearest, repeat_disable;
uniform int border_mode = 0;
uniform float border_width = 1.5;
uniform bool has_border_tex = true;
uniform vec3 visible_part = vec3(1.0);   // fração da largura com alfa > 0 em border0, border1, border2

varying float across;        // distância à linha em px do mapa, + = lado da esquerda
varying float hw;            // meia largura em px do mapa
varying float scale;         // px da tela por px do mapa
varying flat int kind;       // 0 nada, 1 países, 2 modo de mapa, 3 áreas, 4 províncias, 5 mares
varying flat vec4 own_l;
varying flat vec4 own_r;

int u16(vec4 c, int a, int b) {
	return int(c[a] * 255.0 + 0.5) + int(c[b] * 255.0 + 0.5) * 256;
}

int kind_of(int a, int b) {
	if (a == b) {
		return 0;
	}
	vec4 ia = texelFetch(palette, ivec2(a, 1), 0);
	vec4 ib = texelFetch(palette, ivec2(b, 1), 0);
	bool sa = ia.a > 0.5;
	bool sb = ib.a > 0.5;
	if (sa && sb) {
		return 5;
	}
	if (sa != sb) {
		return 0;
	}
	vec4 ja = texelFetch(palette, ivec2(a, 2), 0);
	vec4 jb = texelFetch(palette, ivec2(b, 2), 0);
	int oa = int(ia.r * 255.0 + 0.5) + int(ja.r * 255.0 + 0.5) * 256;
	int ob = int(ib.r * 255.0 + 0.5) + int(jb.r * 255.0 + 0.5) * 256;
	if (oa != ob) {
		return 1;
	}
	if (border_mode == 1 && u16(ia, 1, 2) != u16(ib, 1, 2)) {
		return 2;
	}
	if (border_mode == 2 && u16(ja, 1, 2) != u16(jb, 1, 2)) {
		return 2;
	}
	if (border_mode == 3 || border_mode == 4) {
		vec4 ka = texelFetch(palette, ivec2(a, 3), 0);
		vec4 kb = texelFetch(palette, ivec2(b, 3), 0);
		if (border_mode == 3 ? u16(ka, 0, 1) != u16(kb, 0, 1) : u16(ka, 2, 3) != u16(kb, 2, 3)) {
			return 2;
		}
	}
	if (border_mode == 5) {
		vec4 ga = texelFetch(palette, ivec2(a, 4), 0);
		vec4 gb = texelFetch(palette, ivec2(b, 4), 0);
		if (u16(ga, 2, 3) != u16(gb, 2, 3)) {
			return 2;
		}
		if (u16(ga, 0, 1) != u16(gb, 0, 1)) {
			return 3;
		}
	}
	return 4;
}

bool bands() {
	return kind == 1 && 0.8 * scale >= 3.0;
}

void vertex() {
	scale = max(length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy), 0.0001);
	int a = int(UV.x + 0.5);
	int b = int(UV.y + 0.5);
	kind = kind_of(a, b);
	own_l = texelFetch(palette, ivec2(a, 10), 0);
	own_r = texelFetch(palette, ivec2(b, 10), 0);
	float minpx = kind == 1 || kind == 2 ? 2.5 : (kind == 3 ? 2.0 : 3.0);
	hw = kind == 0 ? 0.0 : (bands() ? 1.13 : max(border_width, minpx / scale));
	vec2 n = (COLOR.rg - 0.5) * 4.0;
	float side = COLOR.b * 2.0 - 1.0;
	float vis = 1.0;
	if (!bands() && has_border_tex) {
		vis = kind == 1 || kind == 2 ? visible_part.x : (kind == 3 ? visible_part.z : visible_part.y);
	}
	float ext = hw > 0.0 ? hw * vis + 1.0 / scale : 0.0;
	VERTEX += n * side * ext;
	across = side * ext;
}

void fragment() {
	if (kind == 0) {
		discard;
	}
	float d = abs(across);
	if (bands()) {
		vec4 own = across > 0.0 ? own_l : own_r;
		float aa = 0.5 / scale;
		vec3 dark = vec3(0.05, 0.05, 0.07);
		vec3 band = clamp(own.rgb * 1.04, 0.0, 1.0);      // CalculateMapLighting num terreno plano
		vec3 col = mix(dark, band, smoothstep(0.2 - aa, 0.2 + aa, d));
		col = mix(col, dark, smoothstep(1.0 - aa, 1.0 + aa, d));
		float outer = own.a > 0.5 ? 1.13 : 0.2;
		COLOR = vec4(col, 1.0 - smoothstep(outer - aa, outer + aa, d));
	} else if (has_border_tex) {
		int row = kind == 1 || kind == 2 ? 6 : (kind == 3 ? 8 : 7);
		float t = clamp(0.5 + across / (2.0 * hw), 0.0, 1.0);
		float x = t * 63.0;
		vec4 p0 = texelFetch(palette, ivec2(int(floor(x)), row), 0);
		vec4 p1 = texelFetch(palette, ivec2(min(int(floor(x)) + 1, 63), row), 0);
		COLOR = mix(p0, p1, fract(x));
	} else {
		float w = kind == 1 || kind == 2 ? 1.0 : 0.5;
		COLOR = vec4(vec3(0.04), 1.0 - smoothstep(w - 0.5 / scale, w + 0.5 / scale, d));
	}
}
