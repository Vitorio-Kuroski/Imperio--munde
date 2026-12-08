class_name TradeFlows
extends Node2D
## Setas do modo de mapa "comércio": para onde o comércio corre entre os nós (rota pelas
## províncias do `path` de cada saída) e um círculo na sede de cada nó.
## Fica dentro do MapView (coordenadas em pixels do mapa) e se redesenha quando o zoom muda,
## para a espessura na tela ficar constante.
## Com gfx/mapitems/trade_route_arrow (e _normal) importados, cada rota é uma fita com a textura do
## EU4 andando pela rota (`shaders/trade_route.gdshader` = PixelShaderTrade do traderoute.shader),
## um filho por rota (o comprimento é uniforme do shader); escondida acima de
## DRAW_TRADEROUTES_CUTOFF_TRADE_MAPMODE (3000, NGraphics) de altura da câmera e cortada na Terra
## Incógnita do jogador (vértices com alfa = 1 − TI, refeito em `Discovery.view_changed`).
## Nos outros modos de mapa (`trade_mode` falso) as rotas aparecem paradas com a
## trade_route_arrow_terrain (Effect TradeRoute do mesmo shader) abaixo de DRAW_TRADEROUTES_CUTOFF
## (400), sem os círculos dos nós.
## Largura: o EU4 usa vInfo.y do motor (não está nos arquivos); aqui ROUTE_INFO_Y fixo
## (APROXIMAÇÃO), metade da largura = vInfo.y × 2,5 como no vertex shader.

const LINE_PX := 2.2        # espessura na tela
const ARROW_PX := 9.0
const NODE_PX := 5.0
const ROUTE_INFO_Y := 1.0   # vInfo.y (APROXIMAÇÃO)

var _tex: Texture2D
var _normal: Texture2D
var _terrain_tex: Texture2D
var _cutoff_other := 400.0
var trade_mode := false:
	set(v):
		trade_mode = v
		_apply_mode()
var _ribbons: Array = []    # Node2D por rota
var _pids: Array = []       # províncias de cada ponto suavizado (alfa da Terra Incógnita)
var _cutoff := 3000.0
var _disc_linked := false

var map: MapView
var _routes: Array = []     # [PackedVector2Array] já suavizadas
var _nodes: Array = []      # [[Vector2, Color]]
var _zoom := -1.0


func setup(m: MapView) -> void:
	map = m
	_routes.clear()
	_nodes.clear()
	_pids.clear()
	for r in _ribbons:
		r.queue_free()
	_ribbons.clear()
	_meshes.clear()
	_alpha_keys.clear()
	var items: Array = map.gfx_info.get("mapitems", [])
	_tex = map.gfx_texture("mapitems/trade_route_arrow.png") if "trade_route_arrow" in items else null
	_normal = map.gfx_texture("mapitems/trade_route_arrow_normal.png") if "trade_route_arrow_normal" in items else null
	_terrain_tex = map.gfx_texture("mapitems/trade_route_arrow_terrain.png") if "trade_route_arrow_terrain" in items else null
	_cutoff = float(Eu4Data.define("NGraphics", "DRAW_TRADEROUTES_CUTOFF_TRADE_MAPMODE", 3000.0))
	_cutoff_other = float(Eu4Data.define("NGraphics", "DRAW_TRADEROUTES_CUTOFF", 400.0))
	var loc_of := {}
	for nid in map.trade_nodes:
		var n: Dictionary = map.trade_nodes[nid]
		var loc := int(n.get("location", 0))
		if loc > 0 and loc < map.provinces.size():
			loc_of[nid] = loc
			_nodes.append([_center(loc), map.trade_node_color(nid)])
	for nid in loc_of:
		for o in map.trade_nodes[nid].get("outgoing", []):
			if not loc_of.has(o["to"]):
				continue
			var ids := [loc_of[nid]]
			for pid in o.get("path", []):
				if int(pid) < map.provinces.size():
					ids.append(int(pid))
			ids.append(loc_of[o["to"]])
			# pela emenda do mundo (Pacífico) a rota segue contínua para fora da borda e é desenhada de novo
			# do outro lado (`_offs`); num mapa que não dá a volta ela se quebra ali
			var piece := PackedVector2Array()
			var piece_ids := []
			for pid in ids:
				var p := _center(pid)
				if piece.size() > 0:
					p = map.near_copy(p, piece[piece.size() - 1])
				if piece.size() > 0 and absf(p.x - piece[piece.size() - 1].x) > map.map_w * 0.5:
					if piece.size() > 1:
						_add_route(piece, piece_ids, false)
					piece = PackedVector2Array()
					piece_ids = []
				if piece.is_empty() or p.distance_to(piece[piece.size() - 1]) > 0.5:
					piece.append(p)
					piece_ids.append(pid)
			if piece.size() > 1:
				_add_route(piece, piece_ids, true)
	if _tex:
		for i in _routes.size():
			var rb := Node2D.new()
			var mat := ShaderMaterial.new()
			mat.shader = preload("res://shaders/trade_route.gdshader")
			mat.set_shader_parameter("tex", _tex)
			mat.set_shader_parameter("normal_tex", _normal)
			mat.set_shader_parameter("has_normal", _normal != null)
			mat.set_shader_parameter("scale", ROUTE_INFO_Y * 2.5)
			mat.set_shader_parameter("info_y", ROUTE_INFO_Y)
			rb.material = mat
			rb.draw.connect(_draw_ribbon.bind(rb, i))
			add_child(rb)
			_ribbons.append(rb)
	_apply_mode()
	queue_redraw()


## Com as texturas, a camada fica sempre ligada: rotas animadas no modo comércio, paradas nos outros.
func has_static() -> bool:
	return _terrain_tex != null and not _ribbons.is_empty()


func _apply_mode() -> void:
	for rb in _ribbons:
		var mat := rb.material as ShaderMaterial
		mat.set_shader_parameter("animated", trade_mode)
		mat.set_shader_parameter("tex", _tex if trade_mode or _terrain_tex == null else _terrain_tex)
	queue_redraw()


func _add_route(piece: PackedVector2Array, ids: Array, arrow: bool) -> void:
	var sm := _smooth(piece)
	_routes.append([sm, arrow, map.copy_offsets(sm)])
	# província de cada ponto suavizado: 8 por trecho (ver _smooth), a mais perto das duas pontas
	var per := []
	if piece.size() < 3:
		per = ids.duplicate()
	else:
		for i in piece.size() - 1:
			for k in 8:
				per.append([ids[i], ids[i + 1]])
		per.append(ids[ids.size() - 1])
	_pids.append(per)


## Alfa de cada ponto suavizado da rota `i`: 1 − Terra Incógnita (média das duas províncias).
func _alphas(i: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for e in _pids[i]:
		if e is Array:
			out.append(((0.0 if map.hidden(e[0]) else 1.0) + (0.0 if map.hidden(e[1]) else 1.0)) * 0.5)
		else:
			out.append(0.0 if map.hidden(e) else 1.0)
	return out


## Fita da rota `i` como malha pronta (ArrayMesh com dois triângulos por trecho, sem triangular polígono a
## polígono — antes cada quadro novo da rota custava até ~1 s com centenas de rotas e dava "triangulation
## failed"); refeita só quando o alfa da Terra Incógnita da rota muda (`_on_view_changed`).
var _meshes := {}          # i -> ArrayMesh
var _alpha_keys := {}      # i -> alfas usados na malha


func _build_mesh(i: int) -> ArrayMesh:
	var pts: PackedVector2Array = _routes[i][0]
	var n := pts.size()
	if n < 2:
		return null
	var al := _alphas(i)
	_alpha_keys[i] = al
	var half := ROUTE_INFO_Y * 2.5
	var dist := PackedFloat32Array([0.0])
	for k in range(1, n):
		dist.append(dist[k - 1] + pts[k].distance_to(pts[k - 1]))
	var verts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for k in n:
		var d := Vector2.ZERO
		if k > 0:
			d += (pts[k] - pts[k - 1]).normalized()
		if k < n - 1:
			d += (pts[k + 1] - pts[k]).normalized()
		var nrm := Vector2(-d.y, d.x).normalized() * half if d != Vector2.ZERO else Vector2(0, half)
		var c := Color(1, 1, 1, al[k] if k < al.size() else 1.0)
		verts.append(pts[k] + nrm)
		uvs.append(Vector2(dist[k], 0))
		cols.append(c)
		verts.append(pts[k] - nrm)
		uvs.append(Vector2(dist[k], 1))
		cols.append(c)
		if k > 0:
			var a := (k - 1) * 2
			idx.append_array([a, a + 2, a + 3, a, a + 3, a + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FLAG_USE_2D_VERTICES)
	var mat := _ribbons[i].material as ShaderMaterial
	mat.set_shader_parameter("total_len", dist[n - 1])
	return mesh


func _draw_ribbon(rb: Node2D, i: int) -> void:
	if not _meshes.has(i):
		_meshes[i] = _build_mesh(i)
	var mat := rb.material as ShaderMaterial
	if map.mat:
		mat.set_shader_parameter("light_dir", map.mat.get_shader_parameter("light_dir"))
	if _meshes[i]:
		for off in _routes[i][2]:          # a parte fora do mapa de novo do outro lado da emenda
			rb.draw_mesh(_meshes[i], null, Transform2D(0.0, off))


func _on_view_changed() -> void:
	for i in _ribbons.size():
		if _meshes.has(i) and _alphas(i) == _alpha_keys.get(i, PackedFloat32Array()):
			continue                  # a Terra Incógnita da rota não mudou
		_meshes.erase(i)
		_ribbons[i].queue_redraw()


func _center(pid: int) -> Vector2:
	var c: Array = map.provinces[pid]["center"]
	return Vector2(c[0], c[1])


## Curva Catmull-Rom passando pelos pontos (rotas sem quinas).
func _smooth(p: PackedVector2Array) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var out := PackedVector2Array()
	for i in p.size() - 1:
		var p0 := p[maxi(i - 1, 0)]
		var p1 := p[i]
		var p2 := p[i + 1]
		var p3 := p[mini(i + 2, p.size() - 1)]
		for k in 8:
			var t := k / 8.0
			var t2 := t * t
			var t3 := t2 * t
			out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
					+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3))
	out.append(p[p.size() - 1])
	return out


func _process(_delta: float) -> void:
	if not visible:
		return
	if not _disc_linked and map.discovery != null and not _ribbons.is_empty():
		_disc_linked = true
		map.discovery.view_changed.connect(_on_view_changed)
		_on_view_changed()
	var cam := get_viewport().get_camera_2d()
	if cam is MapCamera:
		var show: bool = (cam as MapCamera).height <= (_cutoff if trade_mode else _cutoff_other)
		for rb in _ribbons:
			rb.visible = show
	var z := cam.zoom.x * global_scale.x if cam else 1.0
	if not is_equal_approx(z, _zoom):
		_zoom = z
		queue_redraw()


func _draw() -> void:
	if _zoom <= 0.0:
		return
	var px := 1.0 / _zoom          # 1 pixel da tela em pixels do mapa
	var dark := Color(0.05, 0.05, 0.08, 0.85)
	var light := Color(1.0, 0.97, 0.85, 0.95)
	if not trade_mode:
		return
	for r in ([] if _tex else _routes):
		var pts: PackedVector2Array = r[0]
		for off in r[2]:
			draw_set_transform(off, 0.0, Vector2.ONE)
			draw_polyline(pts, dark, (LINE_PX + 2.0) * px, true)
			draw_polyline(pts, light, LINE_PX * px, true)
			if r[1]:
				_arrow(pts, px, dark, light)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	for n in _nodes:
		draw_circle(n[0], (NODE_PX + 1.5) * px, dark)
		draw_circle(n[0], NODE_PX * px, n[1])


## Ponta de seta no fim da rota, recuada para não cobrir o círculo do nó de destino.
func _arrow(pts: PackedVector2Array, px: float, dark: Color, light: Color) -> void:
	var tip := pts[pts.size() - 1]
	var back := (NODE_PX + 2.0) * px
	var i := pts.size() - 2
	while i > 0 and pts[i].distance_to(tip) < back + ARROW_PX * px:
		i -= 1
	var dir := (tip - pts[i]).normalized()
	if dir == Vector2.ZERO:
		return
	tip -= dir * back
	var side := dir.orthogonal() * ARROW_PX * 0.55 * px
	var base := tip - dir * ARROW_PX * px
	draw_colored_polygon(PackedVector2Array([tip + dir * px * 1.5, base + side * 1.35 - dir * px,
			base - side * 1.35 - dir * px]), dark)
	draw_colored_polygon(PackedVector2Array([tip, base + side, base - side]), light)
