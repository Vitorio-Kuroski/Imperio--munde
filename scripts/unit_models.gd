class_name UnitModels
extends RefCounted
## Modelos 3D das unidades do EU4 (gravados pelos importadores em gfx/models/: units/*.mesh, *.anim e as
## texturas em PNG, entities/*.asset, assets/*.gfx).
##  - Entidade da unidade: "<TAG>_INFANTRY_<nível>" (gfx/entities/*_units.asset), senão
##    "<graphical_culture>_INFANTRY_<nível>" (common/countries); `clone` copia outra entidade; `attach`
##    põe armas (entidades de weapons.asset) nos nós do esqueleto (Right_hand_node...).
##  - pdxmesh (interface/assets/*.gfx): arquivo, `scale` e as animações por id (idle -> tipo); o tipo
##    aponta para o .anim em units/animation/animation.asset.
##  - .mesh/.anim: formato binário da Paradox ("@@b@"; `!` propriedade = nome, tipo i/f/s, quantidade,
##    valores; `[`×profundidade = objeto). Malha: p, n, u0, tri, skin (ix/w, `bones` influências por
##    vértice), material (diff, spec, shader PdxMeshColor); esqueleto: ix, pa (pai), tx (inversa da pose
##    de ligação 4×3). Animação: info (fps, sa = quadros, j) com t/q/s por osso — os valores do 1º quadro
##    (`sa` diz quais canais têm amostras) — e samples.
##  - A malha sai já posada no 1º quadro da animação (pele feita na CPU: Σ peso × mundo × inversa da
##    ligação), com as armas nos nós. EU4 usa coordenadas de mão esquerda: z invertido e os triângulos
##    na ordem contrária.
##  - Cores (gfx/FX/pdxmesh.shader PixelPdxMeshColor): diffuse × (spec.r → color1, spec.g → color2,
##    spec.b → color3 de common/country_colors), luz CalculateLighting.
## APROXIMAÇÃO: o nível 1–4 do modelo muda com a tecnologia pelo motor (regra fora dos arquivos): aqui 1.

var dir := ""                      # .../gfx/models
var entities := {}                 # nome -> árvore do bloco entity
var meshes := {}                   # nome do pdxmesh -> árvore do bloco
var anim_files := {}               # tipo da animação -> arquivo .anim
var _parsed := {}                  # arquivo -> árvore lida do binário
var _meshes := {}                  # entidade -> ArrayMesh posado (ou null)
var _tex := {}                     # png -> Texture2D
var _gfx_culture := {}             # tag -> graphical_culture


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
	var af := dir + "/units/animation/animation.asset"
	if FileAccess.file_exists(af):
		for kv in Eu4Script.parse(FileAccess.get_file_as_string(af)):
			if kv[0] == "animation" and kv[1] is Array:
				anim_files[_val(kv[1], "name")] = _val(kv[1], "file")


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


## Entidade (com `clone` resolvido) ou [].
func entity(name: String) -> Array:
	var e: Array = entities.get(name, [])
	var guard := 0
	while not e.is_empty() and _val(e, "clone") != "" and guard < 8:
		var base: Array = entities.get(_val(e, "clone"), [])
		if base.is_empty():
			break
		e = base
		guard += 1
	return e


## Entidade de infantaria do país: a da tag, senão a da cultura gráfica.
func infantry_entity(tag: String, level := 1) -> String:
	for n in ["%s_INFANTRY_%d" % [tag, level], "%s_INFANTRY_%d" % [_culture_of(tag), level],
			"%s_INFANTRY_1" % tag, "%s_INFANTRY_1" % _culture_of(tag), "westerngfx_INFANTRY_1"]:
		if not entity(n).is_empty():
			return n
	return ""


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


# ------------------------------------------------------------------ pose e malha
## Transformações de mundo dos ossos no 1º quadro da animação `anim_type` (nome -> Transform3D);
## sem a animação, a pose de ligação (inversa do tx).
func _pose(skel: Dictionary, anim_type: String) -> Dictionary:
	var bones := {}                  # índice -> {name, pa, inv}
	for b in skel.get("kids", []):
		var p: Dictionary = b["props"]
		var tx: PackedFloat32Array = p.get("tx", PackedFloat32Array())
		var inv := Transform3D.IDENTITY
		if tx.size() >= 12:
			inv = Transform3D(Basis(Vector3(tx[0], tx[1], tx[2]), Vector3(tx[3], tx[4], tx[5]), Vector3(tx[6], tx[7], tx[8])),
					Vector3(tx[9], tx[10], tx[11]))
		var ix: int = (p["ix"] as PackedInt32Array)[0] if p.has("ix") else 0
		bones[ix] = {"name": b["name"], "pa": (p["pa"] as PackedInt32Array)[0] if p.has("pa") else -1, "inv": inv}
	var local := {}                  # nome -> Transform3D local do 1º quadro
	var af: String = anim_files.get(anim_type, "")
	if af != "":
		var info := _kid(_pdx(af), "info")
		for j in info.get("kids", []):
			var p: Dictionary = j["props"]
			var t: PackedFloat32Array = p.get("t", PackedFloat32Array([0, 0, 0]))
			var q: PackedFloat32Array = p.get("q", PackedFloat32Array([0, 0, 0, 1]))
			var s: PackedFloat32Array = p.get("s", PackedFloat32Array([1]))
			var basis := Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()).scaled(Vector3.ONE * s[0])
			local[j["name"]] = Transform3D(basis, Vector3(t[0], t[1], t[2]))
	var world := {}                  # índice -> Transform3D
	var ids := bones.keys()
	ids.sort()
	for ix in ids:
		var b: Dictionary = bones[ix]
		var w: Transform3D
		var pa := int(b["pa"])
		if local.has(b["name"]):
			w = local[b["name"]]
			if pa >= 0 and world.has(pa):
				w = world[pa] * w
		elif pa >= 0 and world.has(pa) and bones.has(pa):
			# osso sem canal na animação (Right_hand_node...): a posição de ligação relativa ao pai, que anda com ele
			var bind_local: Transform3D = (bones[pa]["inv"] as Transform3D) * (b["inv"] as Transform3D).affine_inverse()
			w = world[pa] * bind_local
		else:
			w = (b["inv"] as Transform3D).affine_inverse()
		world[ix] = w
	var out := {}
	for ix in ids:
		out[bones[ix]["name"]] = {"world": world[ix], "skin": world[ix] * (bones[ix]["inv"] as Transform3D), "ix": ix}
	return out


## Malha posada da entidade (com as armas), em cache. Cada superfície guarda o material de cores.
func posed_mesh(ent_name: String, anim_id := "idle") -> ArrayMesh:
	var key := ent_name + "|" + anim_id
	if _meshes.has(key):
		return _meshes[key]
	var out := ArrayMesh.new()
	var e := entity(ent_name)
	var pose := _add_entity(out, e, anim_id, Transform3D.IDENTITY)
	for kv in e:                                  # armas: attach = { Right_hand_node = "western_halbard" }
		if kv[0] == "attach" and kv[1] is Array:
			for at in kv[1]:
				var node: String = at[0]
				if pose.has(node):
					_add_entity(out, entity(str(at[1])), "", (pose[node] as Dictionary)["world"])
	_meshes[key] = out if out.get_surface_count() > 0 else null
	return _meshes[key]


## Acrescenta as malhas da entidade em `out` com a transformação `base`; devolve a pose dos ossos.
func _add_entity(out: ArrayMesh, e: Array, anim_id: String, base: Transform3D) -> Dictionary:
	var mname := _val(e, "pdxmesh")
	var md: Array = meshes.get(mname, [])
	if md.is_empty():
		return {}
	var scale := float(_val(md, "scale")) if _val(md, "scale") != "" else 1.0
	var anim_type := ""
	for kv in md:
		if kv[0] == "animation" and kv[1] is Array and _val(kv[1], "id") == anim_id:
			anim_type = _val(kv[1], "type")
	var tree := _pdx(_val(md, "file"))
	var pose := {}
	for obj in tree.get("kids", []):
		if obj["name"] != "object":
			continue
		for shape in obj["kids"]:
			var skel := _kid(shape, "skeleton")
			pose = _pose(skel, anim_type) if not skel.is_empty() else {}
			var by_ix := {}
			for nm in pose:
				by_ix[int(pose[nm]["ix"])] = pose[nm]["skin"]
			for mesh in shape["kids"]:
				if mesh["name"] == "mesh":
					_add_surface(out, mesh, by_ix, base, scale)
	# a pose devolvida já com a escala e a base (para pôr as armas)
	var scaled := {}
	for nm in pose:
		# a arma tem a própria escala: do nó vem a rotação e a posição (já na escala do corpo)
		var wn: Transform3D = pose[nm]["world"]
		scaled[nm] = {"world": base * Transform3D(wn.basis.orthonormalized(), wn.origin * scale)}
	return scaled


func _add_surface(out: ArrayMesh, mesh: Dictionary, skin_of: Dictionary, base: Transform3D, scale: float) -> void:
	var p: Dictionary = mesh["props"]
	var pos: PackedFloat32Array = p.get("p", PackedFloat32Array())
	var nor: PackedFloat32Array = p.get("n", PackedFloat32Array())
	var uv: PackedFloat32Array = p.get("u0", PackedFloat32Array())
	var tri: PackedInt32Array = p.get("tri", PackedInt32Array())
	var nv := pos.size() / 3
	if nv == 0 or tri.is_empty():
		return
	var skin := _kid(mesh, "skin")
	var sp: Dictionary = skin.get("props", {})
	var infl: int = (sp["bones"] as PackedInt32Array)[0] if sp.has("bones") else 0
	var bix: PackedInt32Array = sp.get("ix", PackedInt32Array())
	var bw: PackedFloat32Array = sp.get("w", PackedFloat32Array())
	var sc := Transform3D(Basis().scaled(Vector3.ONE * scale), Vector3.ZERO)
	var flip := Transform3D(Basis().scaled(Vector3(1, 1, -1)), Vector3.ZERO)    # mão esquerda -> direita
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	verts.resize(nv)
	norms.resize(nv)
	uvs.resize(nv)
	for v in nv:
		var vp := Vector3(pos[v * 3], pos[v * 3 + 1], pos[v * 3 + 2])
		var vn := Vector3(nor[v * 3], nor[v * 3 + 1], nor[v * 3 + 2]) if nor.size() >= nv * 3 else Vector3.UP
		var rp := vp
		var rn := vn
		if infl > 0 and bix.size() >= (v + 1) * 4 and not skin_of.is_empty():
			rp = Vector3.ZERO
			rn = Vector3.ZERO
			var tot := 0.0
			for k in 4:
				var b := bix[v * 4 + k]
				var w := bw[v * 4 + k]
				if b < 0 or w <= 0.0 or not skin_of.has(b):
					continue
				var m: Transform3D = skin_of[b]
				rp += (m * vp) * w
				rn += (m.basis * vn) * w
				tot += w
			if tot <= 0.0:
				rp = vp
				rn = vn
		var wt := flip * base * sc
		verts[v] = wt * rp
		norms[v] = (flip.basis * base.basis * rn).normalized()
		uvs[v] = Vector2(uv[v * 2], uv[v * 2 + 1]) if uv.size() >= nv * 2 else Vector2.ZERO
	var idx := PackedInt32Array()
	idx.resize(tri.size())
	for t in range(0, tri.size() - 2, 3):              # ordem invertida (o z foi espelhado)
		idx[t] = tri[t]
		idx[t + 1] = tri[t + 2]
		idx[t + 2] = tri[t + 1]
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := _kid(mesh, "material")
	var mp: Dictionary = mat.get("props", {})
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/unit_model.gdshader")
	sm.set_shader_parameter("diffuse", texture((mp.get("diff", [""]) as Array)[0]))
	var spec := texture((mp.get("spec", [""]) as Array)[0]) if mp.has("spec") else null
	sm.set_shader_parameter("specular", spec)
	var shader_name := str((mp.get("shader", [""]) as Array)[0])
	sm.set_shader_parameter("use_color", shader_name == "PdxMeshColor" and spec != null)
	sm.set_shader_parameter("use_alpha", shader_name.to_lower().contains("alpha"))     # o anel de seleção
	out.surface_set_material(out.get_surface_count() - 1, sm)
