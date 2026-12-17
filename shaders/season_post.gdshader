shader_type canvas_item;
// gfx/FX/restorescene.shader (RestoreScene) do EU4: estação (hsv/colorbalance do map/seasons.txt) e níveis
// sobre a tela do mundo. Ver scripts/season_post.gd.
uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform vec3 hsv_north = vec3(0.0, 0.85, 1.0);
uniform vec3 hsv_center = vec3(0.0, 0.85, 1.0);
uniform vec3 hsv_south = vec3(0.0, 0.85, 1.0);
uniform vec3 colorbalance_north = vec3(1.0);
uniform vec3 colorbalance_center = vec3(1.0);
uniform vec3 colorbalance_south = vec3(1.0);
uniform float v_top = 0.0;
uniform float v_bottom = 0.0;
const vec2 LEVEL_VALUE = vec2(0.04, 0.8);

vec3 hue(float h) {
	float x = 1.0 - abs(mod(h, 2.0) - 1.0);
	if (h < 1.0) return vec3(1.0, x, 0.0);
	else if (h < 2.0) return vec3(x, 1.0, 0.0);
	else if (h < 3.0) return vec3(0.0, 1.0, x);
	else if (h < 4.0) return vec3(0.0, x, 1.0);
	else if (h < 5.0) return vec3(x, 0.0, 1.0);
	return vec3(1.0, 0.0, x);
}

vec3 hsv_to_rgb(vec3 c) {
	if (c.y != 0.0) {
		float cc = c.y * c.z;
		return clamp(hue(c.x) * cc + (c.z - cc), 0.0, 1.0);
	}
	return clamp(vec3(c.z), 0.0, 1.0);
}

vec3 rgb_to_hsv(vec3 rgb) {
	vec3 o = vec3(0.0);
	o.z = max(rgb.r, max(rgb.g, rgb.b));
	float m = min(rgb.r, min(rgb.g, rgb.b));
	float c = o.z - m;
	if (c != 0.0) {
		o.y = c / o.z;
		vec3 d = (rgb.gbr - rgb.brg) / c;
		d.yz += vec2(2.0, 4.0);
		if (rgb.r == o.z) o.x = d.x;
		else if (rgb.g == o.z) o.x = d.y;
		else o.x = d.z;
	}
	return o;
}

void fragment() {
	vec3 color = clamp(texture(screen_tex, SCREEN_UV).rgb, 0.0, 1.0);
	float sv = mix(v_top, v_bottom, SCREEN_UV.y);
	float use_north = clamp(sv * 1000.0, 0.0, 1.0);
	vec3 shsv = use_north * hsv_north + (1.0 - use_north) * hsv_south;
	vec3 season = mix(hsv_center, shsv, clamp(abs(sv), 0.0, 1.0));
	vec3 h = rgb_to_hsv(color);
	h.yz *= season.yz;
	h.x += season.x;
	h.x = mod(h.x, 6.0);
	color = hsv_to_rgb(h);
	vec3 scb = use_north * colorbalance_north + (1.0 - use_north) * colorbalance_south;
	vec3 cb = mix(colorbalance_center, scb, clamp(abs(sv), 0.0, 1.0));
	color = clamp(color * cb, 0.0, 1.0);
	color = clamp(clamp(color - LEVEL_VALUE.x, 0.0, 1.0) / (LEVEL_VALUE.y - LEVEL_VALUE.x), 0.0, 1.0);
	COLOR = vec4(color, 1.0);
}
