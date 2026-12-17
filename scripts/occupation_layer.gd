class_name OccupationLayer
extends Sprite2D
## Listras de ocupação como no EU4 (calculate_secondary do gfx/FX/pdxmap.shader): sobre a província ocupada, a cor
## do país que a controla misturada pelo alfa da máscara occupation.dds (OccupationMask, amostrada em posição ÷ 8:
## listras diagonais a cada 8 px do mapa). A cor de quem ocupa vai na linha 11 da paleta do mapa (a = 1 se ocupada) e
## o `shaders/occupation.gdshader` a lê com os pesos bilineares dos 4 pixels vizinhos (GetProvinceColorSampled). Filho do
## MapView, sobre o mapa e a água, sob rios, bordas e nomes. Só nos modos político e terreno (a dica do modo terreno do
## EU4: "As listras indicam províncias com um controlador que não é o proprietário"). APROXIMAÇÃO: o alfa da cor
## secundária é do motor (aqui 1); no modo terreno o EU4 usa a versão "compressed" (até 3 cores por província).

const ROW := 11

var map: MapView
var war: War
var _shown := {}                      # pid -> tag de quem ocupa, como está pintado na paleta


func setup(m: MapView, w: War) -> bool:
	map = m
	war = w
	var mask := MapView.mipmapped(m.map_texture("occupation.png"))
	if mask == null:
		return false
	texture = m.texture
	centered = false
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/occupation.gdshader") as Shader
	mat.set_shader_parameter("ids", m.texture)
	mat.set_shader_parameter("palette", m.palette_tex)
	mat.set_shader_parameter("mask", mask)
	mat.set_shader_parameter("map_size", Vector2(m.map_w, m.map_h))
	material = mat
	war.changed.connect(refresh)
	refresh()
	return true


## Repinta a linha 11 só onde a ocupação mudou.
func refresh() -> void:
	var now := {}
	for pid in war.controller:
		var p: Dictionary = map.provinces[int(pid)]
		var c := str(war.controller[pid])
		if not p["sea"] and c != "" and c != str(p["owner"]):
			now[int(pid)] = c
	var dirty := false
	for pid in _shown.keys():
		if not now.has(pid):
			map.palette_image.set_pixel(pid, ROW, Color(0, 0, 0, 0))
			_shown.erase(pid)
			dirty = true
	for pid in now:
		if _shown.get(pid, "") != now[pid]:
			map.palette_image.set_pixel(pid, ROW, _color_of(now[pid]))
			_shown[pid] = now[pid]
			dirty = true
	if dirty:
		map.palette_tex.update(map.palette_image)


func _color_of(tag: String) -> Color:
	var c: Array = map.countries.get(tag, {}).get("color", [])
	if c.size() >= 3:
		return Color8(int(c[0]), int(c[1]), int(c[2]), 255)
	return Color(0.1, 0.1, 0.1, 1.0)            # rebeldes e quem não tem cor


## Visível só nos modos político e terreno.
func set_map_mode(mode: int) -> void:
	visible = mode == MapView.MapMode.POLITICO or mode == MapView.MapMode.TERRENO
