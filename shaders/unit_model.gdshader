shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
// Modelos das unidades do EU4 (gfx/FX/pdxmesh.shader): mode 0 = PdxMeshStandard (só a diffuse), 1 =
// PdxMeshColor (cores do país pela specular: r → color1, g → color2, b → color3), 2 = PdxMeshTextureAtlas (a
// bandeira: diffuse × bandeira pelo u1 onde o alfa da diffuse); use_alpha = shaders *Alpha* (o anel de seleção).
// Luz CalculateLighting do standardfuncsgfx.fxh (meia-Lambert², AMBIENT 0,2, LIGHT_INTENSITY 1,2) com a
// NGraphics LIGHT_DIRECTION. APROXIMAÇÃO: normal do vértice (o mapa de normais não é importado), sem o
// especular, a névoa e a neblina da distância. Sem source_color: a SubViewport do modo de compatibilidade não
// volta ao sRGB, então as cores passam como estão.
uniform sampler2D diffuse : filter_linear_mipmap;
uniform sampler2D specular : filter_linear_mipmap;
uniform sampler2D flag : filter_linear;
uniform vec4 flag_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform int mode = 0;
uniform bool use_alpha = false;
uniform vec3 color1 = vec3(1.0);
uniform vec3 color2 = vec3(1.0);
uniform vec3 color3 = vec3(1.0);
uniform vec3 light_dir = vec3(-0.667, -0.667, -0.333);   // vLightDir no espaço do mundo
const float AMBIENT = 0.2;
const float LIGHT_INTENSITY = 1.2;
varying vec3 wnormal;

void vertex() {
	wnormal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec4 c = texture(diffuse, UV);
	if (mode == 1) {
		vec4 s = texture(specular, UV);
		c.rgb = mix(c.rgb, c.rgb * (s.r * color1), s.r);
		c.rgb = mix(c.rgb, c.rgb * (s.g * color2), s.g);
		c.rgb = mix(c.rgb, c.rgb * (s.b * color3), s.b);
	} else if (mode == 2) {
		vec4 f = texture(flag, flag_rect.xy + UV2 * flag_rect.zw);
		c = mix(c, f * c, c.a);
		c.a = 1.0;
	}
	float l = dot(normalize(wnormal), -normalize(light_dir)) * 0.5 + 0.5;
	l *= l;
	l = AMBIENT + (1.0 - AMBIENT) * l;
	ALBEDO = clamp(c.rgb * l * LIGHT_INTENSITY, 0.0, 1.0);
	if (use_alpha) {
		ALPHA = c.a;
	}
}
