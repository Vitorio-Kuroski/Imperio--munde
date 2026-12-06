shader_type canvas_item;
// Rotas de comércio, como o gfx/FX/traderoute.shader do EU4. `animated` = PixelShaderTrade (modo
// comércio, abaixo); sem ele = PixelShader (Effect TradeRoute, os outros modos): textura parada
// repetida a cada vInfo.y ÷ 0,16, sem luz. Modo comércio: PixelShaderTrade do traderoute.shader
// (sem o ApplyDistanceFog, que depende da câmera 3D): UV.x = distância ao longo da rota (px do
// mapa), UV.y = de um lado ao outro (0..1). A textura trade_route_arrow.dds corre pela rota a 4
// unidades por segundo e se repete a cada escala ÷ 0,16; some nas 2 primeiras e 2 últimas unidades
// (TRADEROUTE_FADE_START/END); luz = CalculateLighting com AMBIENT 0,2 e LIGHT_INTENSITY 1,2 do
// constants.fxh e a normal da trade_route_arrow_normal.dds (.rbg). COLOR.a do vértice = 1 − Terra
// Incógnita (o EU4 corta onde TI > 0,99).
uniform sampler2D tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_tex : filter_linear_mipmap, repeat_enable;
uniform bool has_normal = false;
uniform float total_len = 0.0;      // vInfo.x
uniform float scale = 1.0;          // vScale = vInfo.y × 2,5 (metade da largura)
uniform float info_y = 1.0;         // vInfo.y
uniform bool animated = true;
uniform float opacity = 1.0;        // vInfo.z
uniform vec3 light_dir = vec3(0.67, 0.33, 0.67);   // −vLightDir, no espaço da imagem (z para cima)
const float FADE_END = 2.0;
const float FADE_START = 2.0;
const float AMBIENT = 0.2;
const float LIGHT_INTENSITY = 1.2;

void fragment() {
	float ti = 1.0 - COLOR.a;
	if (ti > 0.99) {
		discard;
	}
	float x = UV.x;
	float a_end = total_len - (x + FADE_END);
	a_end = a_end * clamp(1.0 - (a_end / -FADE_END), 0.0, 1.0);
	float a_start = x - FADE_START;
	a_start = a_start * clamp(1.0 - (a_start / -FADE_START), 0.0, 1.0);
	float alpha = clamp(a_start, 0.0, 1.0) * clamp(a_end, 0.0, 1.0);
	vec2 uv = animated ? vec2((x - TIME * 4.0) * (0.16 / scale), UV.y) : vec2(x * (0.16 / info_y), UV.y);
	vec4 c = texture(tex, uv);
	if (animated && has_normal) {
		vec3 t = texture(normal_tex, uv).rgb - 0.5;
		// .rbg = (x, y para cima, z para o norte) do EU4 -> imagem (x, y para baixo, z para cima)
		vec3 n = normalize(vec3(t.r, -t.g, t.b));
		float l = dot(n, normalize(light_dir)) * 0.5 + 0.5;
		l *= l;
		l = AMBIENT + (1.0 - AMBIENT) * l;
		c.rgb = clamp(l * c.rgb * LIGHT_INTENSITY, 0.0, 1.0);
	}
	COLOR = vec4(c.rgb, c.a * alpha * opacity * (1.0 - ti));
}
