class_name MoveArrow
extends Node2D
## Seta de movimento do exército selecionado com a textura do EU4 (gfx/mapitems/movearrow_move,
## _attack ou _retreat, ver Eu4Importer._extra_gfx) e o shader `shaders/move_arrow.gdshader` (o
## gfx/FX/arrow.shader do EU4): fita ao longo do caminho (centros das províncias, cantos
## arredondados por Chaikin), UV.x de um lado ao outro, UV.y = distância. Largura = a da ponta da
## textura para as ARROW_PART (12) unidades de comprimento do shader: 12 × (altura ÷ 2) ÷ (largura ×
## 0,875) = 6,9 px do mapa (APROXIMAÇÃO: o EU4 monta a malha no motor). Filho do ArmyLayer, atrás
## dos marcadores. Sem as texturas, `usable` é falso e o ArmyLayer desenha a linha antiga.
## Luz do arrow.shader com a movearrow_normals.dds (quando importada) e a direção da luz do mapa.

const ARROW_PART := 12.0
const BODY := 0.125

var textures := {}                  # "move"/"attack"/"retreat" -> Texture2D
var width := 6.9
var usable := false
var _pts := PackedVector2Array()
var _dist := PackedFloat32Array()
var _mat: ShaderMaterial
var _map: MapView


func setup(m: MapView) -> void:
	for k in ["move", "attack", "retreat"]:
		if "movearrow_" + k in m.gfx_info.get("mapitems", []):
			var t := m.gfx_texture("mapitems/movearrow_%s.png" % k)
			if t:
				textures[k] = t
	usable = textures.has("move")
	if not usable:
		return
	_map = m
	var t: Texture2D = textures["move"]
	width = ARROW_PART * (t.get_height() * 0.5) / (t.get_width() * (1.0 - BODY))
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://shaders/move_arrow.gdshader")
	var nt: Texture2D = null
	if "movearrow_normals" in m.gfx_info.get("mapitems", []):
		nt = m.gfx_texture("mapitems/movearrow_normals.png")
	_mat.set_shader_parameter("normal_tex", nt)
	_mat.set_shader_parameter("has_normal", nt != null)
	material = _mat
	show_behind_parent = true


## Mostra a seta pelos pontos `pts` (o primeiro = de onde o exército saiu), já tendo percorrido a
## fração `progress` do primeiro trecho; `kind` = "move", "attack" ou "retreat".
func show_path(pts: PackedVector2Array, progress: float, kind: String) -> void:
	if not usable or pts.size() < 2:
		hide_path()
		return
	var smooth := _chaikin(_chaikin(pts))
	_pts = smooth
	_dist.resize(smooth.size())
	_dist[0] = 0.0
	for i in range(1, smooth.size()):
		_dist[i] = _dist[i - 1] + smooth[i].distance_to(smooth[i - 1])
	# distância até a próxima província: o ponto suavizado mais perto dela
	var next := 0.0
	var best := INF
	for i in smooth.size():
		var d := smooth[i].distance_squared_to(pts[1])
		if d < best:
			best = d
			next = _dist[i]
	_mat.set_shader_parameter("tex", textures.get(kind, textures["move"]))
	_mat.set_shader_parameter("total_len", _dist[_dist.size() - 1])
	_mat.set_shader_parameter("passed_len", next * clampf(progress, 0.0, 1.0))
	_mat.set_shader_parameter("next_mark", next)
	if _map and _map.mat:
		_mat.set_shader_parameter("light_dir", _map.mat.get_shader_parameter("light_dir"))
	visible = true
	queue_redraw()


func hide_path() -> void:
	_pts = PackedVector2Array()
	visible = false


static func _chaikin(p: PackedVector2Array) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var out := PackedVector2Array([p[0]])
	for i in p.size() - 1:
		out.append(p[i].lerp(p[i + 1], 0.25))
		out.append(p[i].lerp(p[i + 1], 0.75))
	out.append(p[p.size() - 1])
	return out


func _draw() -> void:
	var n := _pts.size()
	if n < 2:
		return
	# lados da fita em cada ponto (normal média dos dois trechos)
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for i in n:
		var d := Vector2.ZERO
		if i > 0:
			d += (_pts[i] - _pts[i - 1]).normalized()
		if i < n - 1:
			d += (_pts[i + 1] - _pts[i]).normalized()
		var nrm := Vector2(-d.y, d.x).normalized() * width * 0.5
		left.append(_pts[i] + nrm)
		right.append(_pts[i] - nrm)
	var white := PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE])
	# pela emenda do mundo o pedaço que sai do mapa é desenhado de novo do outro lado (MapView.copy_offsets)
	var offs: Array[Vector2] = _map.copy_offsets(_pts) if _map else [Vector2.ZERO]
	for off in offs:
		draw_set_transform(off, 0.0, Vector2.ONE)
		for i in n - 1:
			draw_polygon(PackedVector2Array([left[i], left[i + 1], right[i + 1], right[i]]), white,
					PackedVector2Array([Vector2(0, _dist[i]), Vector2(0, _dist[i + 1]), Vector2(1, _dist[i + 1]),
					Vector2(1, _dist[i])]))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
