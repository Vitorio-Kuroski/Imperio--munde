class_name WaterLayer
extends Sprite2D
## O mar do EU4 (gfx/FX/pdxwater.shader) desenhado por cima do mapa e sob todo o resto (primeiro filho do
## MapView): `shaders/water.gdshader` com height.png (onde a altitude está abaixo do nível do mar),
## colormap_water.png, water_noise.png (ondas), underwater.png (fundo raso), reflection_up.png (céu) e
## normal.png (relevo do fundo). Sem as texturas novas (importação antiga), só a cor e a profundidade.


## false se não há height.png (o mapa não é o do EU4).
func setup(map: MapView) -> bool:
	var hm := map.map_texture("height.png")
	if hm == null:
		return false
	# a textura (ids, só pelo tamanho) vem do MapView depois: water.texture = ids
	centered = false
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/water.gdshader") as Shader
	m.set_shader_parameter("height_map", hm)
	m.set_shader_parameter("map_size", Vector2(map.map_w, map.map_h))
	m.set_shader_parameter("eu4_light", map.eu4_light)
	for pr in [["colormap_water.png", "water_colormap", "has_water_colormap", false],
			["water_noise.png", "water_noise", "has_noise", true],
			["underwater.png", "underwater", "has_underwater", true],
			["reflection_up.png", "reflection", "has_reflection", true],
			["normal.png", "normal_map", "has_normal", false]]:
		var t := map.map_texture(pr[0])
		if pr[3]:
			t = MapView.mipmapped(t)
		if t:
			m.set_shader_parameter(pr[1], t)
			m.set_shader_parameter(pr[2], true)
	m.set_shader_parameter("palette", map.palette_tex)
	m.set_shader_parameter("border_width", float(Eu4Data.define("NGraphics", "BORDER_WIDTH", 1.5)))
	material = m
	return true


## Os ids do mapa (o tamanho da camada e as divisas no mar), quando o MapView os tem.
func set_ids(ids: Texture2D, borders: bool) -> void:
	texture = ids
	(material as ShaderMaterial).set_shader_parameter("ids", ids)
	(material as ShaderMaterial).set_shader_parameter("has_sea_borders", borders)
