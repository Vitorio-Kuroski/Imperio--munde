shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
// Modelo de unidade do EU4 (gfx/FX/pdxmesh.shader PixelPdxMeshColor/PdxMeshStandard): diffuse, as cores do
// país pela specular (r → color1, g → color2, b → color3) e a luz CalculateLighting do standardfuncsgfx.fxh
// (meia-Lambert², AMBIENT 0,2, LIGHT_INTENSITY 1,2) com a NGraphics LIGHT_DIRECTION. APROXIMAÇÃO: normal do
// vértice (o mapa de normais não é importado), sem o especular, a névoa e a neblina da distância.
uniform sampler2D diffuse : filter_linear_mipmap;      // sem source_color: a SubViewport do modo de compatibilidade não volta ao sRGB
uniform sampler2D specular : filter_linear_mipmap;
uniform bool use_color = false;
uniform bool use_alpha = false;      // shaders *Alpha* do EU4 (o anel de seleção): alfa da diffuse
uniform vec3 color1 = vec3(1.0);
uniform vec3 color2 = vec3(1.0);
uniform vec3 color3 = vec3(1.0);
uniform vec3 light_dir = vec3(-0.667, -0.667, -0.333);   // vLightDir no espaço do modelo (z do EU4 invertido)
const float AMBIENT = 0.2;
const float LIGHT_INTENSITY = 1.2;
varying vec3 wnormal;

void vertex() {
	wnormal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec4 c = texture(diffuse, UV);
	if (use_color) {
		vec4 s = texture(specular, UV);
		c.rgb = mix(c.rgb, c.rgb * (s.r * color1), s.r);
		c.rgb = mix(c.rgb, c.rgb * (s.g * color2), s.g);
		c.rgb = mix(c.rgb, c.rgb * (s.b * color3), s.b);
	}
	float l = dot(normalize(wnormal), -normalize(light_dir)) * 0.5 + 0.5;
	l *= l;
	l = AMBIENT + (1.0 - AMBIENT) * l;
	ALBEDO = clamp(c.rgb * l * LIGHT_INTENSITY, 0.0, 1.0);
	if (use_alpha) {
		ALPHA = c.a;
	}
}
