class_name UnitModels
extends RefCounted
## Modelos 3D das unidades do EU4 (gravados pelos importadores em gfx/models/: units/*.mesh, *.anim, as
## texturas em PNG, o anel de seleção e a bandeira de gfx/models/Mapitems, entities/*.asset, assets/*.gfx).
##  - Entidade (gfx/entities/*.asset): pdxmesh, `state` (idle/walk... -> id da animação do pdxmesh) e
##    `attach` (nó do esqueleto = outra entidade: armas, o cavaleiro no Saddle_Node, o canhão e o artilheiro);
##    `clone` copia outra entidade e as chaves próprias valem por cima.
##  - Entidade da unidade (wiki Unit models): "<TAG>_<TIPO>_<nível>", senão "<graphical_culture>_<TIPO>_<nível>"
##    (common/countries); TIPO = o tipo de regimento que domina o exército (INFANTRY/CAVALRY/ARTILLERY); nível
##    = o sprite_level da maior tecnologia militar pesquisada (common/technologies/mil.txt: 1, 2 na 12, 3 na 21,
##    4 na 26).
##  - pdxmesh (interface/assets/*.gfx): arquivo, `scale` (a escala do próprio modelo: a de uma peça presa
##    num nó substitui a do pai) e as animações (id -> tipo -> .anim em animation.asset e
##    mapitemes_animation.asset).
##  - .mesh/.anim: formato binário da Paradox ("@@b@"; `!` propriedade = nome, tipo i/f/s, quantidade,
##    valores; `[`×profundidade = objeto). Malha: p, n, u0, u1, tri, skin (ix/w, 4 por vértice), material
##    (diff, spec, shader); esqueleto: ix, pa (pai), tx (inversa da pose de ligação, 4 linhas de 3).
##    Animação: info (fps, sa = quadros) com t/q/s de cada osso (os valores fixos; `sa` diz quais canais
##    têm amostras) e samples (por quadro, os canais de cada osso na ordem).
##  - `instance` monta o Node3D: Skeleton3D + Skin (as inversas de ligação), MeshInstance3D com pele,
##    AnimationPlayer com uma animação por estado (Animation do Godot montada do .anim, em laço) e as peças
##    presas por BoneAttachment3D. EU4 usa coordenadas de mão esquerda: o modelo fica sob uma escala z −1.
##  - Cores (gfx/FX/pdxmesh.shader): PdxMeshColor = diffuse × (spec.r → color1, spec.g → color2, spec.b →
##    color3 de common/country_colors); PdxMeshTextureAtlas (a bandeira) = diffuse × a bandeira do país pelo
##    u1 onde o alfa da diffuse; *Alpha* = alfa da diffuse; luz CalculateLighting.

var dir := ""                      # .../gfx/models
var entities := {}                 # nome -> árvore do bloco entity
var meshes := {}                   # nome do pdxmesh -> árvore do bloco
var anim_files := {}               # tipo da animação -> arquivo .anim
var light_dir := Vector3(-0.667, -0.667, -0.333)   # vLightDir no espaço do mundo 3D (main/UnitLayer3D ajusta)
var _parsed := {}                  # arquivo -> árvore lida do binário
var _anims := {}                   # tipo -> Animation (ou null)
var _mats := {}                    # chave -> ShaderMaterial
var _tex := {}                     # png -> Texture2D
var _gfx_culture := {}             # tag -> graphical_culture
var _levels: Array = []            # [nível da tecnologia mil, sprite_level]


static func open(gfx_dir: String) -> UnitModels:
	var d := gfx_dir + "/models"
	if not DirAccess.dir_exists_absolute(d + "/units"):
		return null
	var m := UnitModels.new()
	m.dir = d
	m._load_defs()
	return m if not m.entities.is_empty() else null


func _load_defs() -> void:
	for f in _files(dir + "/entities", "asset"):
		for kv in Eu4Script.parse(FileAccess.get_file_as_string(f)):
			if kv[0] == "entity" and kv[1] is Array:
				var name := _val(kv[1], "name")
				if name != "":
					entities[name] = kv[1]
	for f in _files(dir + "/assets", "gfx"):
		for kv in Eu4Script.parse(FileAccess.get_file_as_string(f)):
			if kv[1] is Array:                     # objectTypes = { pdxmesh = {...} ... }
				for it in kv[1]:
					if it[0] == "pdxmesh" and it[1] is Array:
						var name := _val(it[1], "name")
						if name != "" and not meshes.has(name):    # a 1ª definição vale
							meshes[name] = it[1]
	for af in [dir + "/units/animation/animation.asset", dir + "/units/mapitemes_animation.asset"]:
		if FileAccess.file_exists(af):
			for kv in Eu4Script.parse(FileAccess.get_file_as_string(af)):
				if kv[0] == "animation" and kv[1] is Array and not anim_files.has(_val(kv[1], "name")):
					anim_files[_val(kv[1], "name")] = _val(kv[1], "file")
	# sprite_level das tecnologias militares (wiki Unit models)
	var mil: Array = Eu4Data.folder("common/technologies").get("mil", [])
	var lvl := -1
	for kv in mil:
		if kv[0] == "technology" and kv[1] is Array:
			lvl += 1
			var sl := _val(kv[1], "sprite_level")
			if sl != "":
				_levels.append([lvl, int(sl)])


static func _files(d: String, ext: String) -> Array:
	var out := []
	for f in DirAccess.get_files_at(d):
		if f.get_extension() == ext:
			out.append(d + "/" + f)
	out.sort()
	return out


static func _val(items: Array, key: String) -> String:
	for kv in items:
		if kv[0] == key:
			return str(kv[1])
	return ""


static func _block(items: Array, key: String) -> Array:
	for kv in items:
		if kv[0] == key and kv[1] is Array:
			return kv[1]
	return []


## Entidade com o `clone` resolvido (as chaves da própria valem sobre as da copiada) ou [].
func entity(name: String, depth := 0) -> Array:
	var e: Array = entities.get(name, [])
	var c := _val(e, "clone")
	if e.is_empty() or c == "" or depth > 8:
		return e
	var base := entity(c, depth + 1)
	var own := {}
	for kv in e:
		own[kv[0]] = true
	var out := []
	for kv in base:
		if not own.has(kv[0]):
			out.append(kv)
	for kv in e:
		if kv[0] != "clone":
			out.append(kv)
	return out


## sprite_level da tecnologia militar `mil` (mil.txt).
func sprite_level(mil: int) -> int:
	var out := 1
	for l in _levels:
		if mil >= int(l[0]):
			out = int(l[1])
	return clampi(out, 1, 4)


## Entidade do país para o tipo (INFANTRY/CAVALRY/ARTILLERY) e o nível: a da tag, senão a da cultura gráfica.
func unit_entity(tag: String, type := "INFANTRY", level := 1) -> String:
	var cul := _culture_of(tag)
	for n in ["%s_%s_%d" % [tag, type, level], "%s_%s_%d" % [cul, type, level], "westerngfx_%s_%d" % [type, level],
			"%s_%s_1" % [tag, type], "%s_%s_1" % [cul, type], "westerngfx_%s_1" % type]:
		if not entity(n).is_empty():
			return n
	return ""


func infantry_entity(tag: String, level := 1) -> String:
	return unit_entity(tag, "INFANTRY", level)


func _culture_of(tag: String) -> String:
	if _gfx_culture.has(tag):
		return _gfx_culture[tag]
	var file := ""
	for f in Eu4Data.folder("common/country_tags").values():
		for kv in f:
			if kv[0] == tag:
				file = str(kv[1]).get_file().get_basename()
				break
		if file != "":
			break
	var g := _val(Eu4Data.folder("common/countries").get(file, []), "graphical_culture")
	_gfx_culture[tag] = g if g != "" else "westerngfx"
	return _gfx_culture[tag]


## color1/color2/color3 do país (common/country_colors), cada um Color; sem a entrada, a cor do mapa.
static func colors_of(tag: String, fallback: Color) -> Array:
	var e: Variant = Eu4Data.merged("common/country_colors").get(tag, null)
	var out := [fallback, fallback, fallback]
	if e is Array:
		for i in 3:
			var c := _block(e, "color%d" % (i + 1))
			var v := []
			for x in c:
				v.append(float(str(x[1])))
			if v.size() >= 3:
				out[i] = Color(v[0] / 255.0, v[1] / 255.0, v[2] / 255.0)
	return out


# ------------------------------------------------------------------ leitor do binário da Paradox
## Árvore {name, props: {nome: Array}, kids: [nós]} do arquivo .mesh/.anim ("@@b@").
static func read_pdx(data: PackedByteArray) -> Dictionary:
	var root := {"name": "root", "props": {}, "kids": []}
	if data.size() < 4 or data.slice(0, 4).get_string_from_ascii() != "@@b@":
		return root
	var stack: Array = [root]
	var i := 4
	var n := data.size()
	while i < n:
		var c := data[i]
		if c == 0x21:                                       # '!'
			var ln := data[i + 1]
			var name := data.slice(i + 2, i + 2 + ln).get_string_from_ascii()
			i += 2 + ln
			var t := data[i]
			var cnt := data.decode_s32(i + 1)
			i += 5
			var v: Variant = null
			if t == 0x69:                                   # 'i'
				v = data.slice(i, i + 4 * cnt).to_int32_array()
				i += 4 * cnt
			elif t == 0x66:                                 # 'f'
				v = data.slice(i, i + 4 * cnt).to_float32_array()
				i += 4 * cnt
			elif t == 0x73:                                 # 's'
				var arr := []
				for _k in cnt:
					var l := data.decode_s32(i)
					arr.append(data.slice(i + 4, i + 4 + l).get_string_from_ascii())
					i += 4 + l
				v = arr
			else:
				break
			(stack[stack.size() - 1]["props"] as Dictionary)[name] = v
		elif c == 0x5b:                                     # '['
			var depth := 0
			while i < n and data[i] == 0x5b:
				depth += 1
				i += 1
			var e := i
			while e < n and data[e] != 0:
				e += 1
			var node := {"name": data.slice(i, e).get_string_from_ascii(), "props": {}, "kids": []}
			i = e + 1
			stack.resize(mini(depth, stack.size()))
			(stack[stack.size() - 1]["kids"] as Array).append(node)
			stack.append(node)
		else:
			break
	return root


func _pdx(file: String) -> Dictionary:
	if not _parsed.has(file):
		var p := dir + "/units/" + file.get_file().to_lower()
		if file.to_lower().ends_with(".anim") and FileAccess.file_exists(dir + "/units/animation/" + file.get_file().to_lower()):
			p = dir + "/units/animation/" + file.get_file().to_lower()
		_parsed[file] = read_pdx(FileAccess.get_file_as_bytes(p)) if FileAccess.file_exists(p) else {}
	return _parsed[file]


static func _kid(n: Dictionary, name: String) -> Dictionary:
	for k in n.get("kids", []):
		if k["name"] == name:
			return k
	return {}


func texture(file: String) -> Texture2D:
	var key := file.get_file().get_basename().to_lower()
	if not _tex.has(key):
		var p := dir + "/units/" + key + ".png"
		var t: Texture2D = null
		if FileAccess.file_exists(p):
			var img := Image.load_from_file(p)
			if img:
				img.generate_mipmaps()
				t = ImageTexture.create_from_image(img)
		_tex[key] = t
	return _tex[key]




# ------------------------------------------------------------------ boneco 3D
## Boneco da entidade: Node3D com o esqueleto, a pele, as animações (estados da entidade) e as peças
## presas. `cols` = [color1, color2, color3]; `flag`/`flag_rect` = textura das bandeiras e a região do país
## (0..1). Toca o estado com `play(nó, "idle")`.
func instance(ent_name: String, cols: Array, flag: Texture2D = null, flag_rect := Rect2(0, 0, 1, 1)) -> Node3D:
	var root := Node3D.new()
	var mirror := Node3D.new()
	mirror.scale = Vector3(1, 1, -1)                # mão esquerda do EU4 -> direita
	root.add_child(mirror)
	var players: Array = []
	_build(mirror, entity(ent_name), cols, flag, flag_rect, players, 1.0, 0)
	root.set_meta("players", players)
	return root


## Toca o estado (idle, walk...) em todas as partes do boneco que o têm.
static func play(node: Node3D, state: String) -> void:
	for ap in node.get_meta("players", []):
		var p := ap as AnimationPlayer
		if p and is_instance_valid(p) and p.has_animation(state) and p.current_animation != state:
			p.play(state)


func _build(parent: Node3D, e: Array, cols: Array, flag: Texture2D, frect: Rect2, players: Array,
		parent_scale: float, depth: int) -> void:
	var md: Array = meshes.get(_val(e, "pdxmesh"), [])
	if md.is_empty() or depth > 4:
		return
	var scale := float(_val(md, "scale")) if _val(md, "scale") != "" else 1.0
	var holder := Node3D.new()
	holder.scale = Vector3.ONE * (scale / parent_scale)     # a escala da peça substitui a do pai
	parent.add_child(holder)
	var tree := _pdx(_val(md, "file"))
	var skel: Skeleton3D = null
	for obj in tree.get("kids", []):
		if obj["name"] != "object":
			continue
		for shape in obj["kids"]:
			var sk := _kid(shape, "skeleton")
			var skin: Skin = null
			if not sk.is_empty() and skel == null:
				skel = Skeleton3D.new()
				skel.name = "Skeleton3D"
				holder.add_child(skel)
				skin = _make_skeleton(skel, sk)
			elif not sk.is_empty():
				skin = _skin_of(skel, sk)
			for mesh in shape["kids"]:
				if mesh["name"] != "mesh":
					continue
				var mi := MeshInstance3D.new()
				mi.mesh = _mesh(mesh, skel != null)
				if mi.mesh == null:
					continue
				var mat := _material(mesh, cols, flag, frect)
				mi.material_override = mat
				if skel:
					holder.add_child(mi)
					mi.skeleton = mi.get_path_to(skel)
					mi.skin = skin
				else:
					holder.add_child(mi)
	if skel == null:
		return
	# animações: um estado da entidade -> id do pdxmesh -> tipo -> .anim
	var ap := AnimationPlayer.new()
	var lib := AnimationLibrary.new()
	var ids := {}
	for kv in md:
		if kv[0] == "animation" and kv[1] is Array:
			ids[_val(kv[1], "id")] = _val(kv[1], "type")
	var states := []
	for kv in e:
		if kv[0] == "state" and kv[1] is Array:
			states.append([_val(kv[1], "name"), _val(kv[1], "animation")])
	if states.is_empty() and ids.has("idle"):
		states.append(["idle", "idle"])
	for st in states:
		var a := _animation(str(ids.get(st[1], "")), skel)
		if a:
			lib.add_animation(st[0], a)
	if not lib.get_animation_list().is_empty():
		ap.add_animation_library("", lib)
		holder.add_child(ap)
		ap.root_node = ap.get_path_to(holder)
		players.append(ap)
		if lib.has_animation("idle"):
			ap.play("idle")
			ap.seek(randf() * lib.get_animation("idle").length, true)
	# peças presas: attach = { Right_hand_node = "western_halbard" } (name = só o nome do encaixe)
	for kv in e:
		if kv[0] != "attach" or not (kv[1] is Array):
			continue
		for at in kv[1]:
			var node: String = at[0]
			if node == "name" or node == "" or skel.find_bone(node) < 0:
				continue
			var ba := BoneAttachment3D.new()
			ba.bone_name = node
			skel.add_child(ba)
			_build(ba, entity(str(at[1])), cols, flag, frect, players, scale, depth + 1)


## Monta os ossos (índice = ix, pai = pa) com a pose de ligação e devolve a Skin com as inversas.
func _make_skeleton(skel: Skeleton3D, sk: Dictionary) -> Skin:
	var bones := []
	for b in sk.get("kids", []):
		var p: Dictionary = b["props"]
		bones.append([int((p["ix"] as PackedInt32Array)[0]) if p.has("ix") else bones.size(), b["name"],
				int((p["pa"] as PackedInt32Array)[0]) if p.has("pa") else -1, _inv(p)])
	bones.sort_custom(func(x, y): return int(x[0]) < int(y[0]))
	var world := {}
	for b in bones:
		skel.add_bone(str(b[1]))
	for b in bones:
		var i := skel.find_bone(str(b[1]))
		var w: Transform3D = (b[3] as Transform3D).affine_inverse()
		world[int(b[0])] = w
		var rest := w
		if int(b[2]) >= 0 and world.has(int(b[2])):
			var pi := skel.find_bone(str(bones[int(b[2])][1])) if int(b[2]) < bones.size() else -1
			skel.set_bone_parent(i, pi)
			rest = (world[int(b[2])] as Transform3D).affine_inverse() * w
		skel.set_bone_rest(i, rest)
		skel.set_bone_pose(i, rest)
	return _skin_of(skel, sk)


func _skin_of(skel: Skeleton3D, sk: Dictionary) -> Skin:
	var skin := Skin.new()
	for b in sk.get("kids", []):
		var i := skel.find_bone(str(b["name"]))
		if i >= 0:
			skin.add_named_bind(str(b["name"]), _inv(b["props"]))
	return skin


static func _inv(p: Dictionary) -> Transform3D:
	var tx: PackedFloat32Array = p.get("tx", PackedFloat32Array())
	if tx.size() < 12:
		return Transform3D.IDENTITY
	var bs := Basis(Vector3(tx[0], tx[1], tx[2]), Vector3(tx[3], tx[4], tx[5]), Vector3(tx[6], tx[7], tx[8]))
	if absf(bs.determinant()) < 1e-6:          # attach_free vem toda zerada no arquivo
		bs = Basis.IDENTITY
	return Transform3D(bs, Vector3(tx[9], tx[10], tx[11]))


func _mesh(mesh: Dictionary, skinned: bool) -> ArrayMesh:
	var p: Dictionary = mesh["props"]
	var pos: PackedFloat32Array = p.get("p", PackedFloat32Array())
	var nor: PackedFloat32Array = p.get("n", PackedFloat32Array())
	var uv: PackedFloat32Array = p.get("u0", PackedFloat32Array())
	var uv1: PackedFloat32Array = p.get("u1", PackedFloat32Array())
	var tri: PackedInt32Array = p.get("tri", PackedInt32Array())
	var nv := pos.size() / 3
	if nv == 0 or tri.is_empty():
		return null
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uvs2 := PackedVector2Array()
	verts.resize(nv)
	norms.resize(nv)
	uvs.resize(nv)
	for v in nv:
		verts[v] = Vector3(pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2])
		norms[v] = Vector3(nor[v * 3], nor[v * 3 + 1], nor[v * 3 + 2]) if nor.size() >= nv * 3 else Vector3.UP
		uvs[v] = Vector2(uv[v * 2], uv[v * 2 + 1]) if uv.size() >= nv * 2 else Vector2.ZERO
	if uv1.size() >= nv * 2:
		uvs2.resize(nv)
		for v in nv:
			uvs2[v] = Vector2(uv1[v * 2], uv1[v * 2 + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	if not uvs2.is_empty():
		arr[Mesh.ARRAY_TEX_UV2] = uvs2
	arr[Mesh.ARRAY_INDEX] = tri
	var sp: Dictionary = _kid(mesh, "skin").get("props", {})
	if skinned and sp.has("ix") and (sp["ix"] as PackedInt32Array).size() >= nv * 4:
		var bix: PackedInt32Array = sp["ix"]
		var bw: PackedFloat32Array = sp["w"]
		var bones := PackedInt32Array()
		var weights := PackedFloat32Array()
		bones.resize(nv * 4)
		weights.resize(nv * 4)
		for v in nv:
			var tot := 0.0
			for k in 4:
				var b := bix[v * 4 + k]
				var w := bw[v * 4 + k] if b >= 0 else 0.0
				bones[v * 4 + k] = maxi(b, 0)
				weights[v * 4 + k] = w
				tot += w
			if tot > 0.0:
				for k in 4:
					weights[v * 4 + k] /= tot
			else:
				weights[v * 4] = 1.0
		arr[Mesh.ARRAY_BONES] = bones
		arr[Mesh.ARRAY_WEIGHTS] = weights
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


func _material(mesh: Dictionary, cols: Array, flag: Texture2D, frect: Rect2) -> ShaderMaterial:
	var mp: Dictionary = _kid(mesh, "material").get("props", {})
	var shader_name := str((mp.get("shader", [""]) as Array)[0])
	var diff := str((mp.get("diff", [""]) as Array)[0])
	var spec_f := str((mp.get("spec", [""]) as Array)[0]) if mp.has("spec") else ""
	var key := "%s|%s|%s|%s|%s" % [diff, spec_f, shader_name, str(cols), str(frect) if flag else ""]
	if _mats.has(key):
		return _mats[key]
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/unit_model.gdshader")
	sm.set_shader_parameter("diffuse", texture(diff))
	var spec := texture(spec_f) if spec_f != "" else null
	sm.set_shader_parameter("specular", spec)
	var mode := 0
	if shader_name == "PdxMeshColor" and spec != null:
		mode = 1
	elif shader_name.begins_with("PdxMeshTextureAtlas") and flag != null:
		mode = 2
		sm.set_shader_parameter("flag", flag)
		sm.set_shader_parameter("flag_rect", Vector4(frect.position.x, frect.position.y, frect.size.x, frect.size.y))
	sm.set_shader_parameter("mode", mode)
	sm.set_shader_parameter("use_alpha", shader_name.to_lower().contains("alpha"))
	if cols.size() >= 3:
		sm.set_shader_parameter("color1", cols[0])
		sm.set_shader_parameter("color2", cols[1])
		sm.set_shader_parameter("color3", cols[2])
	sm.set_shader_parameter("light_dir", light_dir)
	_mats[key] = sm
	return sm


## Animation do Godot a partir do .anim do tipo (em laço), com as trilhas dos ossos que o esqueleto tem.
func _animation(type: String, skel: Skeleton3D) -> Animation:
	var key := type + "|" + str(skel.get_bone_count()) + "|" + skel.get_bone_name(0) if skel.get_bone_count() > 0 else type
	if _anims.has(key):
		return _anims[key]
	var af: String = anim_files.get(type, "")
	if af == "":
		af = type + ".anim"
	var tree := _pdx(af)
	var info := _kid(tree, "info")
	if info.is_empty():
		_anims[key] = null
		return null
	var ip: Dictionary = info["props"]
	var fps: float = (ip["fps"] as PackedFloat32Array)[0] if ip.has("fps") else 15.0
	var frames: int = (ip["sa"] as PackedInt32Array)[0] if ip.has("sa") else 1
	var smp: Dictionary = _kid(tree, "samples").get("props", {})
	var st: PackedFloat32Array = smp.get("t", PackedFloat32Array())
	var sq: PackedFloat32Array = smp.get("q", PackedFloat32Array())
	var ss: PackedFloat32Array = smp.get("s", PackedFloat32Array())
	var a := Animation.new()
	a.length = maxf(frames / maxf(fps, 1.0), 0.01)
	a.loop_mode = Animation.LOOP_LINEAR
	var joints: Array = info["kids"]
	var tracks := []                 # por junta: [trilha t, trilha q, trilha s, canais]
	for j in joints:
		var p: Dictionary = j["props"]
		var sa := str((p.get("sa", [""]) as Array)[0])
		var bone := str(j["name"])
		if skel.find_bone(bone) < 0:
			tracks.append([-1, -1, -1, sa])
			continue
		var path := NodePath("Skeleton3D:" + bone)
		var tt := a.add_track(Animation.TYPE_POSITION_3D)
		a.track_set_path(tt, path)
		var tq := a.add_track(Animation.TYPE_ROTATION_3D)
		a.track_set_path(tq, path)
		var ts := a.add_track(Animation.TYPE_SCALE_3D)
		a.track_set_path(ts, path)
		var t: PackedFloat32Array = p.get("t", PackedFloat32Array([0, 0, 0]))
		var q: PackedFloat32Array = p.get("q", PackedFloat32Array([0, 0, 0, 1]))
		var s: PackedFloat32Array = p.get("s", PackedFloat32Array([1]))
		if not sa.contains("t"):
			a.position_track_insert_key(tt, 0.0, Vector3(t[0], t[1], t[2]))
		if not sa.contains("q"):
			a.rotation_track_insert_key(tq, 0.0, Quaternion(q[0], q[1], q[2], q[3]).normalized())
		if not sa.contains("s"):
			a.scale_track_insert_key(ts, 0.0, Vector3.ONE * (s[0] if absf(s[0]) > 1e-6 else 1.0))
		tracks.append([tt, tq, ts, sa])
	var it := 0
	var iq := 0
	var i_s := 0
	for f in frames:
		var time := f / maxf(fps, 1.0)
		for k in joints.size():
			var tr: Array = tracks[k]
			var sa: String = tr[3]
			if sa.contains("t") and it + 3 <= st.size():
				if int(tr[0]) >= 0:
					a.position_track_insert_key(int(tr[0]), time, Vector3(st[it], st[it + 1], st[it + 2]))
				it += 3
			if sa.contains("q") and iq + 4 <= sq.size():
				if int(tr[1]) >= 0:
					a.rotation_track_insert_key(int(tr[1]), time, Quaternion(sq[iq], sq[iq + 1], sq[iq + 2], sq[iq + 3]).normalized())
				iq += 4
			if sa.contains("s") and i_s + 1 <= ss.size():
				if int(tr[2]) >= 0:
					a.scale_track_insert_key(int(tr[2]), time, Vector3.ONE * ss[i_s])
				i_s += 1
	_anims[key] = a
	return a
