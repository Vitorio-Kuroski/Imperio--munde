shader_type canvas_item;
// O mar do EU4: gfx/FX/pdxwater.shader (PixelShader) + o fundo do PixelShaderUnderwater do pdxmap.shader,
// num mapa 2D visto de cima. Coordenadas do mundo do EU4: x leste, y cima, z norte; altura = heightmap × 51
// (WATER_HEIGHT 19 = 95/255 × 51). APROXIMAÇÃO: câmera olhando reto para baixo (no EU4 ela é inclinada:
// o reflexo e o fresnel mudam com o ângulo), reflexo só da face de cima do cubemap reflection.dds, sem
// gelo/neve (ApplyIce/ApplySnow dependem do inverno que o motor calcula), sem sombras e sem a neblina da
// distância; a refração é o fundo desenhado aqui (o EU4 lê a imagem do fundo já desenhada na tela).

uniform sampler2D height_map : filter_linear, repeat_disable;
uniform sampler2D water_colormap : filter_linear, repeat_disable;
uniform bool has_water_colormap = false;
uniform sampler2D water_noise : filter_linear_mipmap, repeat_enable;
uniform bool has_noise = false;
uniform sampler2D underwater : filter_linear_mipmap, repeat_enable;
uniform bool has_underwater = false;
uniform sampler2D reflection : filter_linear_mipmap, repeat_disable;   // com mipmaps (o EU4 borra as ondas no reflexo)
uniform bool has_reflection = false;
uniform sampler2D normal_map : filter_linear, repeat_disable;
uniform bool has_normal = false;
uniform vec2 map_size = vec2(5632.0, 2048.0);
// divisas entre as províncias de mar (as bordas do EU4 passam por cima da água): ids e paleta do mapa
uniform sampler2D ids : filter_nearest, repeat_disable;
uniform sampler2D palette : filter_nearest, repeat_disable;
uniform bool has_sea_borders = false;
uniform float border_width = 1.5;
uniform vec3 eu4_light = vec3(-0.667, -0.667, 0.333);

const float WATER_HEIGHT = 19.0;
const float HEIGHT_SCALE = 51.0;
const float WATER_TILE = 1.0;                     // constants.fxh
const float WATER_TIME_SCALE = 12.0;
const float V_TIME_SCALE = 0.5 / 300.0;           // pdxmap.fxh
const float MAP_LIGHT_INTENSITY = 1.5;

vec3 map_lighting(vec3 c, vec3 n) {
	float hl = dot(n, -eu4_light) * 0.5 + 0.5;
	hl *= hl;
	return clamp(hl * c * MAP_LIGHT_INTENSITY, 0.0, 1.0);
}

vec3 calc_water_normal(vec2 uv, float speed, float time) {
	float st = time * speed;
	vec2 t1 = st * vec2(0.3, 0.7);
	vec2 t2 = -st * 0.75 * vec2(0.8, 0.2);
	vec2 uv1 = 25.0 * uv;
	vec2 uv2 = 25.0 * uv * 1.3;
	vec3 n1 = texture(water_noise, uv1 * 12.0 + t1 * 3.0).rgb - 0.5;
	vec3 n2 = texture(water_noise, uv2 * 12.0 + t2 * 3.0).rgb - 0.5;
	return normalize(n1 + n2 + vec3(0.0, 0.0, 1.5)).xzy;
}

int id_at(ivec2 p) {
	p = clamp(p, ivec2(0), ivec2(map_size) - ivec2(1));
	vec4 c = texelFetch(ids, p, 0);
	return int(c.r * 255.0 + 0.5) + int(c.g * 255.0 + 0.5) * 256;
}

bool is_sea(int id) {
	return texelFetch(palette, ivec2(id, 1), 0).a > 0.5;
}

// a divisa entre duas províncias de mar com o perfil do border1.dds (linha 7 da paleta), como as de terra
// do map.gdshader; devolve [cor, alfa]
vec4 sea_border(vec2 uv) {
	vec2 f = uv * map_size - 0.5;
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
	if (other < 0 || !is_sea(id) || !is_sea(other)) {
		return vec4(0.0);
	}
	float ppt = 1.0 / max(fwidth(f.x), 1e-5);
	float bw = max(2.0 * border_width * ppt, 6.0);
	float side = id < other ? -1.0 : 1.0;
	float t = 0.5 + side * (sum[best] - wb) * 0.5 * ppt / bw;
	if (t < 0.0 || t > 1.0) {
		return vec4(0.0);
	}
	float x = t * 63.0;
	vec4 p0 = texelFetch(palette, ivec2(int(floor(x)), 7), 0);
	vec4 p1 = texelFetch(palette, ivec2(min(int(floor(x)) + 1, 63), 7), 0);
	return mix(p0, p1, fract(x));
}

void fragment() {
	float h = texture(height_map, UV).r;
	float wh = clamp((h / (93.7 / 255.0) - 0.995) * 50.0, 0.0, 1.0);
	if (wh >= 1.0) {
		discard;
	}
	float y = h * HEIGHT_SCALE;
	vec3 water_color = has_water_colormap ? texture(water_colormap, UV).rgb : vec3(0.18, 0.32, 0.45);
	vec3 n = has_noise ? calc_water_normal(UV * WATER_TILE, V_TIME_SCALE * WATER_TIME_SCALE, TIME) : vec3(0.0, 1.0, 0.0);
	// fundo (PixelShaderUnderwater): textura do fundo raso puxada para a cor da água conforme a profundidade
	vec3 refr = water_color;
	if (has_underwater) {
		vec3 d = texture(underwater, UV * map_size / 32.0).rgb;
		float wfog = clamp(1.0 - (y - 17.0) / (18.5 - 17.0), 0.0, 1.0);
		d = mix(d, water_color, wfog);
		float fog = clamp(y * y * y / (WATER_HEIGHT * WATER_HEIGHT * WATER_HEIGHT), 0.0, 1.0);
		vec3 hn = has_normal ? normalize(texture(normal_map, UV).rbg - 0.5) : vec3(0.0, 1.0, 0.0);
		refr = map_lighting(d, hn * fog);
	}
	vec3 eye = vec3(0.0, -1.0, 0.0);
	vec3 r = reflect(eye, n);
	vec3 refl = water_color;
	if (has_reflection) {                         // face +Y do cubemap: (x, z) ÷ y
		vec2 ruv = vec2(r.x, r.z) / max(abs(r.y), 1e-3) * 0.5 + 0.5;
		refl = texture(reflection, clamp(ruv, 0.0, 1.0)).rgb;
	}
	refr = mix(refr, water_color, 0.3);
	float fres = clamp(dot(-eye, n), 0.0, 1.0) * 0.5;
	fres = clamp(0.25 + 0.75 * pow(1.0 - fres, 10.0), 0.0, 1.0);
	vec3 hv = normalize(-eu4_light - eye);
	float spec = clamp(pow(clamp(dot(hv, n), 0.0, 1.0), map_size.x * 0.9) * 3.0, 0.0, 1.0);
	vec3 o = refr * (1.0 - fres) + refl * fres;
	o = clamp(o + spec, 0.0, 1.0);
	if (has_sea_borders) {
		vec4 b = sea_border(UV);
		o = mix(o, b.rgb, b.a);
	}
	COLOR = vec4(o, 1.0 - wh);
}
