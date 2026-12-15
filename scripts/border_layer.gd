class_name BorderLayer
extends Node2D
## Fronteiras em curvas lisas, como as malhas do EU4 (filho do MapView, sobre o mapa, a água e os rios):
## `ImBorders` (C++, native/src/borders.cpp) tira as divisas dos pixels do provinces.bmp, encadeia de junção a
## junção, suaviza e devolve a malha (uma vez, ~1 s); `shaders/border_line.gdshader` decide em cada linha, pela
## paleta do mapa, se é entre países (faixas da cor de cada país de perto, border0 de longe), entre províncias
## (border1), entre áreas/regiões/culturas... conforme o modo de mapa (border0/border2) ou entre mares — a
## troca de dono só muda a paleta, a malha fica. Sem a biblioteca em C++ o map.gdshader desenha as bordas
## pelos pixels, como antes.

const BORDER_PROFILE := MapView.BORDER_PROFILE

var _mesh: ArrayMesh
var mat: ShaderMaterial
var map: MapView
var _builder: Object                 # ImBorders (guarda as divisas para refazer as faixas)
var _band_mesh: ArrayMesh            # faixas da cor de cada país (refeitas quando um dono muda)
var _band_node: MeshInstance2D
var _version := -1
const BAND_WIDTH := 1.13             # px do mapa (medido nas capturas do EU4)
const SEL_IN := 1.0                  # contorno da seleção por dentro / por fora (px do mapa, medido nas capturas)
const SEL_OUT := 0.8


## false se não deu (sem a biblioteca ou sem dados).
func setup(m: MapView) -> bool:
	map = m
	if not ClassDB.class_exists("ImBorders") or map.id_image == null:
		return false
	var img := map.id_image
	if img.is_compressed():
		img = img.duplicate()
		img.decompress()
	var data := img.get_data()
	var bpp := data.size() / (img.get_width() * img.get_height())
	var sea := PackedByteArray()
	sea.resize(map.palette_image.get_width())
	for p in map.provinces:
		var pid := int(p["id"])
		if pid < sea.size():
			sea[pid] = 1 if p["sea"] else 0
	var t := Time.get_ticks_msec()
	var b: Object = ClassDB.instantiate("ImBorders")
	_builder = b
	var r: Dictionary = b.call("build", data, img.get_width(), img.get_height(), bpp, sea, 0.12)
	if r.is_empty() or (r["indices"] as PackedInt32Array).is_empty():
		return false
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = r["vertices"]
	arr[Mesh.ARRAY_TEX_UV] = r["uvs"]
	arr[Mesh.ARRAY_COLOR] = r["colors"]
	arr[Mesh.ARRAY_INDEX] = r["indices"]
	_mesh = ArrayMesh.new()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR
			| Mesh.ARRAY_FORMAT_INDEX | Mesh.ARRAY_FLAG_USE_2D_VERTICES)
	mat = ShaderMaterial.new()
	mat.shader = load("res://shaders/border_line.gdshader") as Shader
	mat.set_shader_parameter("palette", map.palette_tex)
	mat.set_shader_parameter("has_border_tex", map.mat.get_shader_parameter("has_border_tex") == true)
	mat.set_shader_parameter("border_width", float(Eu4Data.define("NGraphics", "BORDER_WIDTH", 1.5)))
	# parte visível de cada textura (alfa > 0) de um lado ao outro: a fita só tem essa largura (fita larga
	# demais dobra nas curvas fechadas e o miolo sai do lugar)
	var vis := Vector3.ONE
	for i in 3:
		var far := 0.0
		for k in BORDER_PROFILE:
			if map.palette_image.get_pixel(k, 6 + i).a > 0.02:
				far = maxf(far, absf(float(k) / float(BORDER_PROFILE - 1) - 0.5) * 2.0)
		vis[i] = clampf(far + 2.0 / BORDER_PROFILE, 0.05, 1.0)
	mat.set_shader_parameter("visible_part", vis)
	material = mat
	print("Fronteiras: %d linhas, %d pontos, %d ms" % [int(r["lines"]), int(r["points"]), Time.get_ticks_msec() - t])
	# faixas: um nó filho com o próprio shader, desenhado por cima das linhas
	_band_node = MeshInstance2D.new()
	var bm := ShaderMaterial.new()
	bm.shader = load("res://shaders/border_band.gdshader") as Shader
	bm.set_shader_parameter("palette", map.palette_tex)
	_band_node.material = bm
	add_child(_band_node)
	_rebuild_bands()
	queue_redraw()
	return true


## Refaz as faixas com os donos atuais (C++: encadeia em volta de cada país).
func _rebuild_bands() -> void:
	_version = map.border_version
	var owners := PackedInt32Array()
	owners.resize(map.palette_image.get_width())
	for p in map.provinces:
		var pid := int(p["id"])
		if pid < owners.size() and not p["sea"]:
			owners[pid] = int(map.country_index.get(str(p["owner"]), 0))
	var r: Dictionary = _builder.call("bands", owners, BAND_WIDTH)
	if r.is_empty() or (r["indices"] as PackedInt32Array).is_empty():
		_band_node.mesh = null
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = r["vertices"]
	arr[Mesh.ARRAY_TEX_UV] = r["uvs"]
	arr[Mesh.ARRAY_INDEX] = r["indices"]
	_band_mesh = ArrayMesh.new()
	_band_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX
			| Mesh.ARRAY_FLAG_USE_2D_VERTICES)
	_band_node.mesh = _band_mesh


# ------------------------------------------------------------------ seleção
var _sel_in: MeshInstance2D           # contorno da província selecionada: brilho por dentro
var _sel_out: MeshInstance2D          # e a faixa da cor da seleção por fora
var _selected := -1


## Contorno da província selecionada (ImBorders.bands só com ela por dentro e só com as outras por fora; ver
## shaders/selection_band.gdshader). -1 apaga.
func set_selected(pid: int) -> void:
	if _builder == null or pid == _selected:
		return
	_selected = pid
	if _sel_in == null:
		var sc: Variant = Eu4Data.define("NGraphics", "BORDER_COLOR_SELECTION_R", 1.0)
		var col := Color(float(sc), float(Eu4Data.define("NGraphics", "BORDER_COLOR_SELECTION_G", 0.8)),
				float(Eu4Data.define("NGraphics", "BORDER_COLOR_SELECTION_B", 0.0)),
				float(Eu4Data.define("NGraphics", "BORDER_COLOR_SELECTION_A", 1.0)))
		for inner in [true, false]:
			var mi := MeshInstance2D.new()
			var m := ShaderMaterial.new()
			m.shader = load("res://shaders/selection_band.gdshader") as Shader
			m.set_shader_parameter("inner", inner)
			m.set_shader_parameter("sel_color", col)
			m.set_shader_parameter("width", SEL_IN if inner else SEL_OUT)
			mi.material = m
			add_child(mi)
			if inner:
				_sel_in = mi
			else:
				_sel_out = mi
	if pid < 0 or pid >= map.provinces.size() or map.provinces[pid]["sea"]:
		_sel_in.mesh = null
		_sel_out.mesh = null
		return
	var n := map.palette_image.get_width()
	var only := PackedInt32Array()
	only.resize(n)
	only[pid] = 1
	var others := PackedInt32Array()
	others.resize(n)
	others.fill(1)
	others[pid] = 0
	_sel_in.mesh = _band_mesh_of(_builder.call("bands", only, SEL_IN))
	_sel_out.mesh = _band_mesh_of(_builder.call("bands", others, SEL_OUT))


static func _band_mesh_of(r: Dictionary) -> ArrayMesh:
	if r.is_empty() or (r["indices"] as PackedInt32Array).is_empty():
		return null
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = r["vertices"]
	arr[Mesh.ARRAY_TEX_UV] = r["uvs"]
	arr[Mesh.ARRAY_COLOR] = r["colors"]
	arr[Mesh.ARRAY_INDEX] = r["indices"]
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_INDEX
			| Mesh.ARRAY_FLAG_USE_2D_VERTICES)
	return m


func _process(_d: float) -> void:
	if map and _builder and map.border_version != _version:
		_rebuild_bands()
		if not _war_tags.is_empty() or not _war_pids.is_empty():
			set_war(_war_tags, _war_pids, true)


# ------------------------------------------------------------------ bordas de guerra
## Como no EU4 em guerra: faixa por dentro das terras dos inimigos do jogador na cor NGraphics BORDER_COLOR_WAR
## (0,8/0/0/0,8) e, nas províncias dos objetivos das guerras dele, BORDER_COLOR_WAR_TARGET (1,0/0,4/0). Mesma fita
## do contorno da seleção (ImBorders.bands, shaders/selection_band.gdshader sem o brilho). APROXIMAÇÃO: a largura
## (`WAR_WIDTH`, a da seleção por fora) e quais províncias o motor marca como alvo.
const WAR_WIDTH := 0.8
var _war_node: MeshInstance2D
var _target_node: MeshInstance2D
var _war_tags := {}
var _war_pids: Array = []


func _ngfx_color(prefix: String, def: Color) -> Color:
	return Color(float(Eu4Data.define("NGraphics", prefix + "_R", def.r)), float(Eu4Data.define("NGraphics", prefix + "_G", def.g)),
			float(Eu4Data.define("NGraphics", prefix + "_B", def.b)), float(Eu4Data.define("NGraphics", prefix + "_A", def.a)))


func _war_band_node(col: Color) -> MeshInstance2D:
	var mi := MeshInstance2D.new()
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/selection_band.gdshader") as Shader
	m.set_shader_parameter("inner", false)
	m.set_shader_parameter("sel_color", col)
	m.set_shader_parameter("width", WAR_WIDTH)
	mi.material = m
	add_child(mi)
	return mi


## `tags` = países inimigos do jogador ({tag: true}), `pids` = províncias alvo. Vazios apagam.
func set_war(tags: Dictionary, pids: Array, force := false) -> void:
	if _builder == null:
		return
	if not force and tags == _war_tags and pids == _war_pids:
		return
	_war_tags = tags.duplicate()
	_war_pids = pids.duplicate()
	if _war_node == null:
		_war_node = _war_band_node(_ngfx_color("BORDER_COLOR_WAR", Color(0.8, 0.0, 0.0, 0.8)))
		_target_node = _war_band_node(_ngfx_color("BORDER_COLOR_WAR_TARGET", Color(1.0, 0.4, 0.0, 1.0)))
	var n := map.palette_image.get_width()
	var enemy := PackedInt32Array()
	enemy.resize(n)
	var any := false
	if not tags.is_empty():
		for p in map.provinces:
			if not p["sea"] and tags.has(str(p.get("owner", ""))):
				enemy[int(p["id"])] = 1
				any = true
	_war_node.mesh = _band_mesh_of(_builder.call("bands", enemy, WAR_WIDTH)) if any else null
	var tgt := PackedInt32Array()
	tgt.resize(n)
	var anyt := false
	for pid in pids:
		if int(pid) >= 0 and int(pid) < n:
			tgt[int(pid)] = 1
			anyt = true
	_target_node.mesh = _band_mesh_of(_builder.call("bands", tgt, WAR_WIDTH)) if anyt else null


func set_border_mode(bm: int) -> void:
	if mat:
		mat.set_shader_parameter("border_mode", bm)


func _draw() -> void:
	if _mesh:
		draw_mesh(_mesh, null)
