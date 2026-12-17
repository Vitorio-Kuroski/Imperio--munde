shader_type canvas_item;
// Bandeira recortada pela máscara do escudo do EU4 (gfx/FX/maskedflag.shader): alfa = o da máscara;
// mouse em cima (PixelShaderOver) +0,1, apertado (Down) −0,1, apagado (Disable) cinza.
uniform sampler2D mask : filter_linear;
uniform float add = 0.0;
uniform bool grey = false;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	if (grey) {
		c.rgb = vec3(dot(c.rgb, vec3(0.212671, 0.715160, 0.072169)));
	}
	COLOR = vec4(c.rgb + vec3(add), texture(mask, UV).a);
}
