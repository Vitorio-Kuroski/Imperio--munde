shader_type canvas_item;
// Pinta o mapa político a partir de:
//  - ids:     imagem com o id da província em R (byte baixo) e G (byte alto)
//  - palette: textura N x 6 (N ≥ 256). Linha 0 = cor da província.
//             Linha 1 = R: índice do país dono (byte baixo; 0 = nenhum), G+B: índice da
//             cultura (byte baixo/alto, 0 = nenhuma), A: 1.0 se for mar.
//             Linha 2 = R: byte alto do índice do país dono (até 65535 países),
//             G+B: índice da religião (byte baixo/alto, 0 = nenhuma).
//             Linha 3 = R+G: índice do produto, B+A: índice do nó de comércio (byte baixo/alto, 0 = nenhum).
//             Linha 4 = R+G: índice da área, B+A: índice da região.
//             Linha 5 = cores da paleta do terrain.bmp (x = índice 0..255; a textura tem largura ≥ 256).
//             Linhas 6, 7, 8 = perfil (de um lado ao outro, 64 amostras) das texturas border0/1/2.dds.
//             Linha 10 = cor do país dono (a = 1 se tem dono): as faixas das fronteiras de perto.
//             Linha 11 = cor de quem ocupa a província (a = 1 se ocupada): listras da OccupationLayer.
//             Linha 9 = R: inverno da província (map/climate.txt: MILD/NORMAL/SEVERE_WINTER_VALUE ÷ 255).
//             No renderizador de compatibilidade (celular) só cabem 8 texturas próprias por shader:
//             por isso a paleta do terreno vive aqui e não numa textura separada.
//  - snow_noise: fow_noise.png (Fogofwar.dds, o FoWDiffuse do EU4) para a neve (ApplySnow). Os rios são
//    desenhados pela RiverLayer (linhas).
//  - texturas do mapa do EU4 (opcionais, ver MapView._load_map_textures): normal_map (world_normal.bmp,
//    metade da resolução) ilumina o relevo com a luz do EU4; terrain_idx (terrain.bmp) + atlas/atlas_normal
//    (atlas0.dds/atlas_normal0.dds) desenham o terreno como o PixelShaderTerrain do gfx/FX/pdxmap.shader;
//    colormap = colormap da estação (SeasonColormap: colormap_<estação> misturados pela data).
//    O mar é desenhado por cima pela WaterLayer (shaders/water.gdshader).
//    Cor da paleta com alfa < 0,82 = província desenhada só com o terreno (sem dono, modo terreno),
//    como o fTestThreshold do TERRAIN_AND_COLOR_SHADER do EU4.
// Trocar o dono de uma província = mudar 5 pixels da paleta (sem loops em GDScript).

uniform sampler2D ids : filter_nearest, repeat_disable;
uniform sampler2D palette : filter_nearest, repeat_disable;
uniform sampler2D snow_noise : filter_linear_mipmap, repeat_enable;
uniform bool has_snow = false;
uniform float snow_amount = 0.0;             // peso do inverno na data (SeasonColormap.snow)
uniform vec2 map_size = vec2(2048.0, 2411.0);
uniform int selected_id = -1;
uniform sampler2D normal_map : filter_linear, repeat_disable;
uniform bool has_normal = false;
uniform sampler2D terrain_idx : filter_nearest, repeat_disable;
uniform sampler2D colormap : filter_linear, repeat_disable;
uniform bool has_colormap = false;
uniform sampler2D atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D atlas_normal : filter_linear_mipmap, repeat_enable;
uniform bool has_atlas = false;
uniform bool terrain_view = false;
uniform bool coast_lines = true;
uniform bool draw_edges = true;              // falso com a BorderLayer (fronteiras em curvas, C++)
uniform bool has_border_tex = false;
uniform float border_width = 1.5;            // NGraphics BORDER_WIDTH (px do mapa)             // sem a WaterLayer, uma linha marca a costa
// luz do EU4 em coordenadas do mundo do EU4 (x leste, y cima, z norte): para onde a luz vai
uniform vec3 eu4_light = vec3(-0.667, -0.667, 0.333);
uniform int border_mode = 0;   // bordas fortes entre: 0 = países, 1 = culturas, 2 = religiões, 3 = produtos, 4 = nós de comércio,
                               // 5 = regiões (e bordas médias entre áreas)

int id_at(ivec2 p) {
	ivec2 s = ivec2(map_size);
	p = clamp(p, ivec2(0), s - ivec2(1));
	vec4 c = texelFetch(ids, p, 0);
	return int(c.r * 255.0 + 0.5) + int(c.g * 255.0 + 0.5) * 256;
}

vec4 color_of(int id) {
	return texelFetch(palette, ivec2(id, 0), 0);
}

vec4 info_of(int id) {
	return texelFetch(palette, ivec2(id, 1), 0);
}

int owner_of(int id, vec4 inf) {
	return int(inf.r * 255.0 + 0.5) + int(texelFetch(palette, ivec2(id, 2), 0).r * 255.0 + 0.5) * 256;
}

int religion_of(int id) {
	vec4 r = texelFetch(palette, ivec2(id, 2), 0);
	return int(r.g * 255.0 + 0.5) + int(r.b * 255.0 + 0.5) * 256;
}

ivec2 area_region_of(int id) {
	vec4 g = texelFetch(palette, ivec2(id, 4), 0);
	return ivec2(int(g.r * 255.0 + 0.5) + int(g.g * 255.0 + 0.5) * 256,
			int(g.b * 255.0 + 0.5) + int(g.a * 255.0 + 0.5) * 256);
}

int node_of(int id) {
	vec4 g = texelFetch(palette, ivec2(id, 3), 0);
	return int(g.b * 255.0 + 0.5) + int(g.a * 255.0 + 0.5) * 256;
}

int good_of(int id) {
	vec4 g = texelFetch(palette, ivec2(id, 3), 0);
	return int(g.r * 255.0 + 0.5) + int(g.g * 255.0 + 0.5) * 256;
}

int culture_of(vec4 inf) {
	return int(inf.g * 255.0 + 0.5) + int(inf.b * 255.0 + 0.5) * 256;
}

// intensidade da linha entre as províncias id e nid (0 = nenhuma)
float edge_between(int id, vec4 inf, int nid) {
	if (nid == id) {
		return 0.0;
	}
	vec4 ninf = info_of(nid);
	bool sea = inf.a > 0.5;
	bool nsea = ninf.a > 0.5;
	if (sea && nsea) {
		return 0.0;               // sem borda entre mares
	}
	if (sea != nsea) {
		return coast_lines ? 0.75 : 0.0;   // costa (no EU4 é a borda da água: WaterLayer)
	}
	if (border_mode == 1) {
		if (culture_of(inf) != culture_of(ninf)) {
			return 0.75;          // fronteira entre culturas
		}
	} else if (border_mode == 2) {
		if (religion_of(id) != religion_of(nid)) {
			return 0.75;          // fronteira entre religiões
		}
	} else if (border_mode == 3) {
		if (good_of(id) != good_of(nid)) {
			return 0.75;          // fronteira entre produtos
		}
	} else if (border_mode == 4) {
		if (node_of(id) != node_of(nid)) {
			return 0.75;          // fronteira entre nós de comércio
		}
	} else if (border_mode == 5) {
		ivec2 a = area_region_of(id);
		ivec2 b = area_region_of(nid);
		if (a.y != b.y) {
			return 0.75;          // fronteira entre regiões
		}
		if (a.x != b.x) {
			return 0.45;          // divisa entre áreas
		}
	} else if (owner_of(id, inf) != owner_of(nid, ninf)) {
		return 0.75;              // fronteira entre países
	}
	return 0.22;                  // divisa entre províncias do mesmo país
}

vec3 terrain_pal_at(ivec2 p) {
	p = clamp(p, ivec2(0), textureSize(terrain_idx, 0) - ivec2(1));
	int ti = int(texelFetch(terrain_idx, p, 0).r * 255.0 + 0.5);
	return texelFetch(palette, ivec2(ti, 5), 0).rgb;
}

// cor do terrain.bmp suavizada: as cores (não os índices) dos 4 pixels vizinhos misturadas
vec3 terrain_color(vec2 uv) {
	vec2 ts = vec2(textureSize(terrain_idx, 0));
	vec2 f = uv * ts - 0.5;
	ivec2 i = ivec2(floor(f));
	vec2 w = fract(f);
	vec3 c00 = terrain_pal_at(i);
	vec3 c10 = terrain_pal_at(i + ivec2(1, 0));
	vec3 c01 = terrain_pal_at(i + ivec2(0, 1));
	vec3 c11 = terrain_pal_at(i + ivec2(1, 1));
	return mix(mix(c00, c10, w.x), mix(c01, c11, w.x), w.y);
}

// ---- gfx/FX/pdxmap.shader e standardfuncsgfx.fxh do EU4 ----
const vec3 GREYIFY = vec3(0.212671, 0.715160, 0.072169);
const float NUM_TILES = 4.0;
const float TEXELS_PER_TILE = 512.0;
const float ATLAS_TEXEL_POW2_EXPONENT = 11.0;
const float TERRAIN_TILE_FREQ = 128.0;            // constants.fxh
const float MAP_LIGHT_INTENSITY = 1.5;            // constants.fxh (MAP_AMBIENT 0, MAP_LIGHT_DIFFUSE 1)

vec3 get_overlay(vec3 c, vec3 o, float pct) {
	vec3 r = vec3(o.r < 0.5 ? 2.0 * o.r * c.r : 1.0 - 2.0 * (1.0 - o.r) * (1.0 - c.r),
			o.g < 0.5 ? 2.0 * o.g * c.g : 1.0 - 2.0 * (1.0 - o.g) * (1.0 - c.g),
			o.b < 0.5 ? 2.0 * o.b * c.b : 1.0 - 2.0 * (1.0 - o.b) * (1.0 - c.b));
	return mix(c, r, pct);
}

vec3 map_lighting(vec3 c, vec3 n) {               // CalculateMapLighting (meia-Lambert ao quadrado)
	float hl = dot(n, -eu4_light) * 0.5 + 0.5;
	hl *= hl;
	return clamp(hl * c * MAP_LIGHT_INTENSITY, 0.0, 1.0);
}

vec3 calc_normal_for_lighting(vec3 inp, vec3 tn) { // CalcNormalForLighting
	tn = normalize(tn);
	vec3 z = inp;
	vec3 x = normalize(cross(z, vec3(0.0, 0.0, 1.0)));
	vec3 y = normalize(cross(x, z));
	return x * tn.x + z * tn.y + y * tn.z;
}

vec2 sample_terrain(float iu, float iv, vec2 rep, float mip_texels) {
	rep = fract(rep);
	float tpt = mip_texels / NUM_TILES;
	rep *= (tpt - 1.0) / tpt;
	return (vec2(iu, iv) + rep) / NUM_TILES + 0.5 / mip_texels;
}

int tid_at(ivec2 p) {
	p = clamp(p, ivec2(0), textureSize(terrain_idx, 0) - ivec2(1));
	return int(texelFetch(terrain_idx, p, 0).r * 255.0 + 0.5);
}

vec2 tile_of(int id) {                            // calculate_index (linha além da 4ª dá a volta: Wrap)
	float fid = float(id);
	float v = trunc((fid + 0.5) / NUM_TILES);
	return vec2(trunc(fid - v * NUM_TILES + 0.5), v);
}

// Terreno do EU4: os ladrilhos do atlas dos 4 pixels vizinhos do terrain.bmp misturados com os pesos
// do pdxmap.shader (o alfa do atlas puxa a mistura). rgb = cor, a = alfa; n = normal do ladrilho.
vec4 terrain_sample(vec2 uv, out vec3 tnormal) {
	vec2 rep = uv * TERRAIN_TILE_FREQ;
	rep.x *= map_size.x / map_size.y;
	vec2 dx = dFdx(rep * TEXELS_PER_TILE);
	vec2 dy = dFdy(rep * TEXELS_PER_TILE);
	float lod = clamp(trunc(0.5 * log2(max(max(dot(dx, dx), dot(dy, dy)), 1e-8)) - 0.5), 0.0, 6.0);
	float mt = pow(2.0, ATLAS_TEXEL_POW2_EXPONENT - lod);
	vec2 ts = vec2(textureSize(terrain_idx, 0));
	vec2 f = uv * ts - 0.5;
	ivec2 i = ivec2(floor(f));
	vec2 fr = fract(f);
	float fx = fr.x;
	float fy = 1.0 - fr.y;                        // o EU4 conta y para o norte
	vec2 tc = tile_of(tid_at(i + ivec2(1, 0)));   // "this" (peso fx·fy)
	vec2 trd = tile_of(tid_at(i));
	vec2 tlu = tile_of(tid_at(i + ivec2(1, 1)));
	vec2 tru = tile_of(tid_at(i + ivec2(0, 1)));
	vec2 pc = sample_terrain(tc.x, tc.y, rep, mt);
	vec2 prd = sample_terrain(trd.x, trd.y, rep, mt);
	vec2 plu = sample_terrain(tlu.x, tlu.y, rep, mt);
	vec2 pru = sample_terrain(tru.x, tru.y, rep, mt);
	vec4 cc = textureLod(atlas, pc, lod);
	vec4 crd = textureLod(atlas, prd, lod);
	vec4 clu = textureLod(atlas, plu, lod);
	vec4 cru = textureLod(atlas, pru, lod);
	const float AF = 10.0;
	vec4 vt = vec4(fx, 1.0 - fx, fx, 1.0 - fx) * vec4(1.0 + clu.a * AF, 1.0 + cru.a * AF, 1.0 + cc.a * AF, 1.0 + crd.a * AF);
	vec2 yw = vec2((vt.x + vt.y) * fy, (vt.z + vt.w) * (1.0 - fy));
	vec3 bf = vec3(vt.x / (vt.x + vt.y), vt.z / (vt.z + vt.w), yw.x / (yw.x + yw.y));
	vec3 nc = textureLod(atlas_normal, pc, lod).rbg - 0.5;
	vec3 nrd = textureLod(atlas_normal, prd, lod).rbg - 0.5;
	vec3 nlu = textureLod(atlas_normal, plu, lod).rbg - 0.5;
	vec3 nru = textureLod(atlas_normal, pru, lod).rbg - 0.5;
	tnormal = ((1.0 - bf.x) * nru + bf.x * nlu) * (1.0 - bf.z) + ((1.0 - bf.y) * nrd + bf.y * nc) * bf.z;
	return mix(mix(cru, clu, bf.x), mix(crd, cc, bf.y), bf.z);
}

// standardfuncsgfx.fxh ApplySnow (o terreno sob o mapa em 2D fica acima de SNOW_START_HEIGHT: vSnowFade = 1;
// APROXIMAÇÃO: sem o reforço nas cristas acima de SNOW_RIDGE_START_HEIGHT, que pede a altitude)
vec3 apply_snow(vec3 c, vec2 pos, inout vec3 n, float is_snow) {
	float nfade = clamp(clamp(n.y - 0.7, 0.0, 1.0) * 10.0, 0.0, 1.0);
	float noise = texture(snow_noise, (pos + 0.5) / 100.0).r;
	float tex = texture(snow_noise, (pos + 0.5) / 10.0).r;
	noise = clamp(noise, 0.0, 1.0);
	float sn = clamp(clamp(noise - (1.0 - is_snow), 0.0, 1.0) * 5.0, 0.0, 1.0);
	float frost = clamp(clamp(noise + 0.5, 0.0, 1.0) - (1.0 - is_snow), 0.0, 1.0);
	float k = clamp(sn + frost, 0.0, 1.0) * nfade * clamp(is_snow * 2.25, 0.0, 1.0);
	c = mix(c, vec3(0.7) * (0.9 + 0.1 * tex), k);
	n.y += clamp(sn + frost, 0.0, 1.0) * nfade;
	n = normalize(n);
	return c;
}

// O mapa é uma imagem de pixels (provinces.bmp); para não virar quadrados no zoom, cada ponto pega a
// província com mais peso entre os 4 pixels vizinhos (pesos bilineares): as fronteiras saem
// arredondadas. A linha da fronteira fica onde os pesos das duas províncias empatam, com espessura
// constante na tela (fwidth) e bordas suaves.
void fragment() {
	vec2 f = UV * map_size - 0.5;
	ivec2 i0 = ivec2(floor(f));
	vec2 w = fract(f);
	int ids4[4];
	ids4[0] = id_at(i0);
	ids4[1] = id_at(i0 + ivec2(1, 0));
	ids4[2] = id_at(i0 + ivec2(0, 1));
	ids4[3] = id_at(i0 + ivec2(1, 1));
	float wt[4];
	wt[0] = (1.0 - w.x) * (1.0 - w.y);
	wt[1] = w.x * (1.0 - w.y);
	wt[2] = (1.0 - w.x) * w.y;
	wt[3] = w.x * w.y;
	float sum[4];
	int best = 0;
	for (int k = 0; k < 4; k++) {
		sum[k] = 0.0;
		for (int j = 0; j < 4; j++) {
			if (ids4[j] == ids4[k]) {
				sum[k] += wt[j];
			}
		}
		if (sum[k] > sum[best]) {
			best = k;
		}
	}
	int id = ids4[best];
	int other = -1;
	float wb = 0.0;
	for (int k = 0; k < 4; k++) {
		if (ids4[k] != id && sum[k] > wb) {
			wb = sum[k];
			other = ids4[k];
		}
	}
	vec4 inf = info_of(id);

	vec4 pc = color_of(id);
	vec3 c = pc.rgb;
	bool sea = inf.a > 0.5;
	if (has_atlas && has_normal && (!sea || !coast_lines)) {
		// gfx/FX/pdxmap.shader, PixelShaderTerrain (sem neve, monção, sombras nem ocupação)
		vec3 hn = normalize(texture(normal_map, UV).rbg - 0.5);
		vec3 tn;
		vec4 td = terrain_sample(UV, tn);
		vec3 tint = has_colormap ? texture(colormap, UV).rgb : vec3(0.5);
		if (terrain_view || sea || pc.a < 0.82) {   // só o terreno (o mar fica sob a WaterLayer)
			vec3 d = get_overlay(td.rgb, tint, 0.75);
			vec3 ln = calc_normal_for_lighting(hn, tn);
			if (has_snow && !sea) {
				float is_snow = texelFetch(palette, ivec2(id, 9), 0).r * snow_amount;
				vec2 wpos = vec2(UV.x * map_size.x, (1.0 - UV.y) * map_size.y);
				d = apply_snow(d, wpos, ln, is_snow);
			}
			c = map_lighting(d, ln);
		} else {                                   // cor do país sobre o terreno em cinza
			vec3 d = get_overlay(td.rgb, tint, 0.5);
			c = map_lighting(vec3(dot(d, GREYIFY) * 0.4) + c * 0.45, hn);
		}
	} else {
		if (!sea && (terrain_view || pc.a < 0.82)) {
			c = has_colormap ? texture(colormap, UV).rgb : terrain_color(UV);
		}
		if (has_normal) {                // relevo iluminado pela luz do EU4
			c = map_lighting(c, normalize(texture(normal_map, UV).rbg - 0.5));
		}
	}
	if (id == selected_id) {
		c = mix(c, vec3(1.0), 0.4);
	}
	float m = sum[best] - wb;          // 0 em cima da fronteira
	float dm = max(fwidth(m), 1e-5);
	float e = (other >= 0 && draw_edges) ? edge_between(id, inf, other) : 0.0;
	if (e > 0.0) {
		// px na tela: países, áreas, províncias; de perto crescem com o zoom (fração do pixel do mapa)
		float ppt = 1.0 / max(fwidth(f.x), 1e-5);
		float width = e >= 0.7 ? max(2.0, 0.45 * ppt) : (e >= 0.4 ? max(1.4, 0.3 * ppt) : max(1.0, 0.18 * ppt));
		float dist = m / dm;           // distância até a linha, em px da tela
		if (has_border_tex) {
			// borda do EU4 (gfx/FX/border.shader): a textura atravessada de um lado ao outro, larga
			// 2 × BORDER_WIDTH px do mapa — APROXIMAÇÃO: a malha e a largura de cada tipo são do motor;
			// border0 = entre países, border2 = entre áreas/regiões/culturas..., border1 = entre províncias.
			// De longe, no mínimo uns px na tela para a linha não sumir.
			// fronteira entre países de perto (medida nas capturas do EU4, ~15 px de tela por px do mapa):
			// de dentro para fora, linha escura no meio (0,2 px do mapa de cada lado), faixa na cor do país
			// dono (até 1,0 px), fio escuro (até 1,13 px). APROXIMAÇÃO: no EU4 é a malha border*.dds com
			// COLOR_TINT = cores dos países, que o motor monta; aqui a linha só alcança meio px do mapa de cada
			// lado (os 4 pixels vizinhos), então o perfil medido é encolhido por 0,5 ÷ 1,13 (BAND_SCALE);
			// de longe fica a textura border0.
			float dmap0 = (sum[best] - wb) * 0.5;               // distância à linha em px do mapa
			vec4 own = texelFetch(palette, ivec2(id, 10), 0);
			if (e >= 0.7 && border_mode == 0 && 0.35 * ppt >= 3.0) {
				const float BAND_SCALE = 0.5 / 1.13;
				float aa = 0.5 / ppt / BAND_SCALE;               // meio px da tela, na escala do perfil
				dmap0 /= BAND_SCALE;
				vec3 dark = vec3(0.05, 0.05, 0.07);
				if (dmap0 < 0.2 + aa) {
					c = mix(dark, c, smoothstep(0.2 - aa, 0.2 + aa, dmap0));
				} else if (own.a > 0.5 && dmap0 < 1.13 + aa) {
					vec3 band = map_lighting(own.rgb, vec3(0.0, 1.0, 0.0));
					vec3 b2 = mix(band, dark, smoothstep(1.0 - aa, 1.0 + aa, dmap0));
					c = mix(b2, c, smoothstep(1.13 - aa, 1.13 + aa, dmap0));
				}
			} else {
			int row = e >= 0.7 ? 6 : (e >= 0.4 ? 8 : 7);
			float minpx = e >= 0.7 ? 5.0 : (e >= 0.4 ? 4.0 : 6.0);
			float bw = max(2.0 * border_width * ppt, minpx);
			float side = id < other ? -1.0 : 1.0;
			// a diferença dos pesos bilineares muda 2 por px do mapa através da linha: distância sem o
			// fwidth (que salta onde o peso muda de repente e deixava fiapos retos)
			float dmap = m * 0.5 * ppt;
			float t = 0.5 + side * dmap / bw;
			if (t >= 0.0 && t <= 1.0) {
				float x = t * 63.0;
				vec4 p0 = texelFetch(palette, ivec2(int(floor(x)), row), 0);
				vec4 p1 = texelFetch(palette, ivec2(min(int(floor(x)) + 1, 63), row), 0);
				vec4 bc = mix(p0, p1, fract(x));
				c = mix(c, bc.rgb, bc.a);
			}
			}
		} else {
			c = mix(c, vec3(0.04), e * (1.0 - smoothstep(width * 0.5 - 0.5, width * 0.5 + 0.5, dist)));
		}
	}
	COLOR = vec4(c, 1.0);
}
