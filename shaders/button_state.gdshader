shader_type canvas_item;
// Estados dos botões do EU4 (gfx/FX/buttonstate.shader): Up = textura; Over soma 0,1 e Down tira
// 0,1 em r, g e b; Greyed* = os mesmos sobre o cinza (luminância 0,212671/0,715160/0,072169).
uniform float add = 0.0;
uniform bool grey = false;

void fragment() {
	vec4 c = COLOR;
	if (grey) {
		c.rgb = vec3(dot(c.rgb, vec3(0.212671, 0.715160, 0.072169)));
	}
	c.rgb += vec3(add);
	COLOR = c;
}
