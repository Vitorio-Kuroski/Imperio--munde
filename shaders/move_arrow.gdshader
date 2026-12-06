shader_type canvas_item;
// Seta de movimento dos exércitos, como o gfx/FX/arrow.shader do EU4 (o especular está comentado no
// original): luz = CalculateLighting (AMBIENT 0,2, LIGHT_INTENSITY 1,2 do constants.fxh) com a normal
// da movearrow_normals.dds (.rbg), amostrada como a cor.
// UV.x = de um lado ao outro da fita (0..1), UV.y = distância ao longo do caminho (px do mapa).
// Textura movearrow_*.dds: metade de cima = trecho ainda a percorrer, metade de baixo = já
// percorrido; corpo = a fatia u < BODY (0,125) esticada, ponta = o resto nas últimas ARROW_PART
// unidades do caminho.
uniform sampler2D tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D normal_tex : filter_linear_mipmap, repeat_disable;
uniform bool has_normal = false;
uniform vec3 light_dir = vec3(0.67, 0.33, 0.67);   // −vLightDir, no espaço da imagem (z para cima)
uniform float total_len = 0.0;      // vProgress_MoveArmy.x: fim do caminho
uniform float passed_len = 0.0;     // vProgress_MoveArmy.y: já percorrido
uniform float next_mark = -100.0;   // vProgress_MoveArmy.w: divisa da próxima província
const float ARROW_PART = 12.0;
const float BODY = 0.125;
const float AMBIENT = 0.2;
const float LIGHT_INTENSITY = 1.2;

vec4 sample_arrow(sampler2D t, float y, float x, float top) {
	float diff = y - (total_len - ARROW_PART);
	float is_arrow = clamp(diff * 10000.0, 0.0, 1.0);
	float body_u = fract(y * 0.00001) * BODY;
	float arrow_u = BODY + (diff / ARROW_PART) * (1.0 - BODY);
	vec4 body = texture(t, vec2(body_u, top + x * 0.5));
	vec4 head = texture(t, vec2(arrow_u, top + x * 0.5));
	return mix(body, head, is_arrow);
}

void fragment() {
	float y = UV.y;
	if (y > total_len) {
		discard;
	}
	float passed = y < passed_len ? 1.0 : 0.0;
	bool desat = false;
	float d = y - next_mark;
	if (d > -0.2 && d < 0.2) {          // divisa da próxima província
		passed = 1.0;
		desat = true;
	}
	vec4 c = mix(sample_arrow(tex, y, UV.x, 0.0), sample_arrow(tex, y, UV.x, 0.5), passed);
	if (desat) {
		float g = dot(c.rgb, vec3(0.212671, 0.715160, 0.072169));
		c.rgb = vec3(g);
	}
	if (has_normal) {
		// as 4 normais (.rbg − 0,5) normalizadas e misturadas como no original
		vec3 nb = normalize(sample_arrow(normal_tex, y, UV.x, 0.0).rbg - 0.5);
		vec3 np = normalize(sample_arrow(normal_tex, y, UV.x, 0.5).rbg - 0.5);
		vec3 t = normalize(mix(nb, np, passed));
		// (x, y para cima, z para o norte) do EU4 -> imagem (x, y para baixo, z para cima)
		vec3 n = normalize(vec3(t.x, -t.z, t.y));
		float l = dot(n, normalize(light_dir)) * 0.5 + 0.5;
		l *= l;
		l = AMBIENT + (1.0 - AMBIENT) * l;
		c.rgb = clamp(l * c.rgb * LIGHT_INTENSITY, 0.0, 1.0);
	}
	// some no começo (vFadeLength = 2 do início)
	float a = y - 2.0;
	a = a * clamp(1.0 - (a / -2.0), 0.0, 1.0);
	COLOR = vec4(c.rgb, c.a * clamp(a, 0.0, 1.0));
}
