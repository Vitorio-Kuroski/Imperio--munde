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
	COLOR = vec4(clamp(o + spec, 0.0, 1.0), 1.0 - wh);
}
