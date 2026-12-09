class_name NavyLayer
extends Node2D
## Marcadores das frotas (`Navy`) no mapa, como os dos exércitos (`ArmyLayer`): bandeira + número de navios,
## borda azul-clara (a do EU4 não existe como textura), empilhados na província, a frota selecionada com
## borda dourada e o caminho com os dias. Sob a névoa de guerra só aparecem as do jogador e de quem divide a
## visão. Tamanho constante na tela; `fleet_at(ponto)` para o clique.

const BOX := Vector2(58, 18)
const FLAG := Vector2(24, 16)
const GAP := 3.0

var map: MapView
var navy: Navy
var discovery: Discovery
var war: War
var selected := -1
var _zoom := -1.0
var _font: Font
var _rects := {}


func setup(m: MapView, n: Navy) -> void:
	map = m
	navy = n
	_font = ThemeDB.fallback_font
	navy.moved.connect(queue_redraw)
	navy.changed.connect(func(_t): queue_redraw())
	z_index = 5


func _process(_d: float) -> void:
	var cam := get_viewport().get_camera_2d()
	if cam and not is_equal_approx(cam.zoom.x, _zoom):
		_zoom = cam.zoom.x
		queue_redraw()


func fleet_at(p: Vector2) -> int:
	var best := -1
	for id in _rects:
		if (_rects[id] as Rect2).has_point(p):
			best = id
			if id == selected:
				return id
	return best


func _center(pid: int) -> Vector2:
	var c: Array = map.provinces[pid]["center"]
	return Vector2(c[0], c[1])


func _pos(f: Dictionary) -> Vector2:
	var p := _center(int(f["loc"]))
	if not f["path"].is_empty() and int(f["need"]) > 0:
		var q := map.near_copy(_center(int(f["path"][0])), p)      # pela emenda, se atravessa
		p = p.lerp(q, clampf(float(f["days"]) / float(f["need"]), 0.0, 1.0))
	return map.wrap_point(p)


func _draw() -> void:
	_rects.clear()
	if navy == null:
		return
	var z := maxf(_zoom, 0.01)
	var s := 1.0 / z
	var box := BOX * s
	var player := navy.power.player if navy.power else ""
	var share := discovery.sharers(player) if discovery and discovery.enabled and player != "" else {}
	var stacks := {}
	for f in navy.fleets.values():
		if not share.is_empty() and not share.has(f["tag"]) and not discovery.visible_to_player(int(f["loc"])):
			continue
		var key := int(f["loc"]) if f["path"].is_empty() else -int(f["id"])
		if not stacks.has(key):
			stacks[key] = []
		stacks[key].append(f)
	var sel: Dictionary = navy.fleets.get(selected, {})
	if not sel.is_empty() and not sel["path"].is_empty():
		var pts := PackedVector2Array([_pos(sel)])
		for pid in sel["path"]:            # contínuo: pela emenda o caminho sai da borda do mapa
			pts.append(map.near_copy(_center(int(pid)), pts[pts.size() - 1]))
		var e := pts[pts.size() - 1]
		var txt := Loc.s("%d dias", "%d days") % navy.eta(sel)
		for off in map.copy_offsets(pts):    # o pedaço fora do mapa de novo do outro lado
			draw_set_transform(off, 0.0, Vector2.ONE)
			draw_polyline(pts, Color(0.05, 0.1, 0.2, 0.7), 4.0 * s, true)
			draw_polyline(pts, Color(0.45, 0.75, 1.0), 2.2 * s, true)
			draw_set_transform(off + e + Vector2(6, -6) * s, 0.0, Vector2(s, s))
			draw_string_outline(_font, Vector2.ZERO, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color(0, 0, 0, 0.8))
			draw_string(_font, Vector2.ZERO, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	for key in stacks:
		var list: Array = stacks[key]
		# no porto: acima do centro (os exércitos ficam abaixo)
		var base := _pos(list[0]) + Vector2(-box.x * 0.5, -box.y - 6.0 * s)
		for i in list.size():
			var f: Dictionary = list[i]
			var r := Rect2(base - Vector2(0, (box.y + GAP * s) * i), box)
			_rects[int(f["id"])] = r
			_counter(f, r, s, int(f["id"]) == selected, player)


func _counter(f: Dictionary, r: Rect2, s: float, sel: bool, player: String) -> void:
	var mine: bool = f["tag"] == player
	var enemy: bool = war != null and player != "" and war.hostile(player, f["tag"])
	draw_rect(r, Color(0.05, 0.09, 0.16, 0.9))
	var border := Color(1.0, 0.82, 0.3) if sel else (Color(0.45, 0.75, 1.0) if mine else \
			(Color(0.95, 0.25, 0.2) if enemy else Color(0.5, 0.6, 0.75)))
	draw_rect(r, border, false, (2.0 if sel or enemy else 1.0) * s)
	var fl := map.flag_texture(f["tag"])
	var fr := Rect2(r.position + Vector2(1, 1) * s, FLAG * s)
	if fl:
		draw_texture_rect(fl, fr, false)
	var txt := navy.strength_text(f)
	var fs := 13
	var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_set_transform(r.position + Vector2(FLAG.x + 4, 0) * s, 0.0, Vector2(s, s))
	draw_string(_font, Vector2((BOX.x - FLAG.x - 6 - tw) * 0.5, 14), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
