class_name UnitLayer3D
extends Node2D
## Bonecos 3D dos exércitos (UnitModels) numa SubViewport 3D por baixo dos marcadores (filho do MapView,
## z_index 4; o ArmyLayer manda a lista com `sync`). A câmera 3D é ortográfica e olha reto para baixo, com o
## mesmo centro e zoom da câmera do mapa (1 px do mapa = 1 unidade; ponto (x, y) do mapa = (x, 0, y) em 3D);
## o "olhar inclinado" do EU4 vem de cada boneco inclinado para trás PITCH graus em volta do próprio pé (é o
## mesmo que inclinar a câmera, sem tirar os pés do lugar no mapa plano). A luz (NGraphics LIGHT_DIRECTION) é
## inclinada junto, para iluminar como no mundo do EU4.
##  - Cada marcador = um boneco do tipo de regimento que domina o grupo (`UnitModels.unit_entity`, nível pelo
##    sprite_level da tecnologia militar), a bandeira do país presa no osso attach_back (entidade `flag` de
##    gfx/models/Mapitems, com a animação flag_idle) e, no selecionado, o anel `selection` no chão.
##  - Anda (estado walk) em marcha, para (idle) parado; vira para o próximo passo do caminho a UNIT_TURN_SPEED
##    (NGraphics, rad/s) e mantém a direção quando para.
##  - Só abaixo de DRAW_DETAILED_CUTOFF (400) de altura da câmera.
## APROXIMAÇÕES: PITCH 40° medido nos prints (o EU4 inclina a câmera pelo motor); a bandeira
## no attach_back (o motor a põe; o arquivo não diz onde); perto da emenda do mundo os bonecos não se repetem.

const PITCH := 40.0
const MODEL_SCALE := 1.0            # 1 unidade do modelo = 1 px do mapa (conferido no print de Paris: ~28 px de tela por px do mapa)
const FLAG_NODE := "attach_back"

var map: MapView
var models: UnitModels
var _vp: SubViewport
var _cam: Camera3D
var _units := {}                   # chave -> {root, yawn, inst, ring, ent, tag, yaw, want}
var _view := Rect2()


func setup(m: MapView, um: UnitModels) -> void:
	map = m
	models = um
	z_index = 4
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.near = 1.0
	_cam.far = 4000.0
	_cam.basis = Basis.looking_at(Vector3.DOWN, Vector3(0, 0, -1))
	_vp.add_child(_cam)
	_cam.current = true
	# luz do EU4 (x, y para cima, z para o norte) -> 3D daqui (norte = −z), inclinada como os bonecos
	var l := Vector3(float(Eu4Data.define("NGraphics", "LIGHT_DIRECTION_X", -1.0)),
			float(Eu4Data.define("NGraphics", "LIGHT_DIRECTION_Y", -1.0)),
			-float(Eu4Data.define("NGraphics", "LIGHT_DIRECTION_Z", 0.5))).normalized()
	models.light_dir = _tilt().basis * l


func _tilt() -> Transform3D:
	return Transform3D(Basis(Vector3.RIGHT, -deg_to_rad(90.0 - PITCH)), Vector3.ZERO)


## Os bonecos aparecem (câmera perto o bastante).
func active() -> bool:
	return _visible_now()


func _visible_now() -> bool:
	var cam := get_viewport().get_camera_2d()
	return cam is MapCamera and (cam as MapCamera).height <= float(Eu4Data.define("NGraphics", "DRAW_DETAILED_CUTOFF", 400))


## Lista do ArmyLayer: [{key, tag, ent, foot (mapa), dir (Vector2, 0 = parado), moving, sel}].
func sync(list: Array) -> void:
	if not _visible_now():
		list = []
	var seen := {}
	for it in list:
		var key: String = it["key"]
		seen[key] = true
		var u: Dictionary = _units.get(key, {})
		if u.is_empty() or u["ent"] != it["ent"] or u["tag"] != it["tag"]:
			if not u.is_empty():
				(u["root"] as Node3D).queue_free()
			u = _make(it)
			if u.is_empty():
				continue
			_units[key] = u
		var root: Node3D = u["root"]
		var f: Vector2 = it["foot"]
		root.position = Vector3(f.x, 0.0, f.y)
		var d: Vector2 = it["dir"]
		if d.length_squared() > 0.0001:
			u["want"] = atan2(d.x, d.y)         # a frente do boneco (+z) aponta para o passo seguinte
		(u["ring"] as Node3D).visible = bool(it["sel"]) if u["ring"] else false
		UnitModels.play(u["inst"], "walk" if it["moving"] else "idle")
	for key in _units.keys():
		if not seen.has(key):
			(_units[key]["root"] as Node3D).queue_free()
			_units.erase(key)


func _make(it: Dictionary) -> Dictionary:
	var tag: String = it["tag"]
	var c: Variant = map.countries.get(tag, {}).get("color", null)
	var fb := Color(c[0] / 255.0, c[1] / 255.0, c[2] / 255.0) if c is Array else Color.GRAY
	var cols := UnitModels.colors_of(tag, fb)
	var fl := map.flag_texture(tag)
	var atlas: Texture2D = null
	var rect := Rect2(0, 0, 1, 1)
	if fl is AtlasTexture:
		var at := fl as AtlasTexture
		atlas = at.atlas
		var sz := Vector2(atlas.get_width(), atlas.get_height())
		rect = Rect2(at.region.position / sz, at.region.size / sz)
	var inst := models.instance(it["ent"], cols)
	if inst.get_child(0).get_child_count() == 0:
		inst.free()
		return {}
	_attach_flag(inst, cols, atlas, rect)
	var root := Node3D.new()
	root.scale = Vector3.ONE * MODEL_SCALE
	var tilt := Node3D.new()
	tilt.transform = _tilt()
	root.add_child(tilt)
	var yawn := Node3D.new()
	tilt.add_child(yawn)
	yawn.add_child(inst)
	var ring: Node3D = null
	if not models.entity("selection").is_empty():
		ring = models.instance("selection", [])
		tilt.add_child(ring)
		ring.visible = false
	_vp.add_child(root)
	return {"root": root, "yawn": yawn, "inst": inst, "ring": ring, "ent": it["ent"], "tag": tag,
			"yaw": 0.0, "want": 0.0}


## A bandeira (entidade `flag`) no osso attach_back do primeiro esqueleto que o tem.
func _attach_flag(inst: Node3D, cols: Array, atlas: Texture2D, rect: Rect2) -> void:
	if models.entity("flag").is_empty() or atlas == null:
		return
	for sk in inst.find_children("*", "Skeleton3D", true, false):
		var skel := sk as Skeleton3D
		if skel.find_bone(FLAG_NODE) < 0:
			continue
		var ba := BoneAttachment3D.new()
		ba.bone_name = FLAG_NODE
		skel.add_child(ba)
		var fl := models.instance("flag", cols, atlas, rect)
		# a escala da bandeira substitui a do boneco (o instance já aplica a dela; tira a do pai)
		var ps := 1.0                    # escala acumulada do boneco até o esqueleto (cavaleiro sobre o cavalo...)
		var nd: Node = skel
		while nd and nd != inst:
			if nd is Node3D:
				ps *= absf((nd as Node3D).scale.x)
			nd = nd.get_parent()
		fl.scale = Vector3.ONE / maxf(ps, 0.001)
		(fl.get_child(0) as Node3D).scale = Vector3.ONE     # já está dentro do espelho do boneco
		ba.add_child(fl)
		var players: Array = inst.get_meta("players", [])
		players.append_array(fl.get_meta("players", []))
		inst.set_meta("players", players)
		return


func _process(delta: float) -> void:
	var on := not _units.is_empty() and _visible_now()
	visible = on
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	if not on:
		return
	var turn := float(Eu4Data.define("NGraphics", "UNIT_TURN_SPEED", 3)) * delta
	for u in _units.values():
		var y: float = u["yaw"]
		var diff := wrapf(float(u["want"]) - y, -PI, PI)
		y += clampf(diff, -turn, turn)
		u["yaw"] = y
		(u["yawn"] as Node3D).rotation.y = y
	var cam := get_viewport().get_camera_2d()
	var vs := get_viewport().get_visible_rect().size
	var px := Vector2i(maxi(1, int(vs.x)), maxi(1, int(vs.y)))
	if _vp.size != px:
		_vp.size = px
	var center := cam.get_screen_center_position() - map.global_position
	var half := vs * 0.5 / cam.zoom
	_view = Rect2(center - half, half * 2.0)
	_cam.size = _view.size.y
	_cam.position = Vector3(center.x, 2000.0, center.y)
	queue_redraw()


func _draw() -> void:
	if _view.size != Vector2.ZERO:
		draw_texture_rect(_vp.get_texture(), _view, false)
