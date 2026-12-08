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


## false se não deu (sem a biblioteca ou sem dados).
func setup(map: MapView) -> bool:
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
	queue_redraw()
	return true


func set_border_mode(bm: int) -> void:
	if mat:
		mat.set_shader_parameter("border_mode", bm)


func _draw() -> void:
	if _mesh:
		draw_mesh(_mesh, null)
