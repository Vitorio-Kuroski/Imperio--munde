class_name RiverLayer
extends Node2D
## Rios desenhados como curvas finas, como no EU4 (filho do MapView, sobre as províncias): as linhas
## que os importadores tiram do rivers.bmp (`map.rivers`: [largura, x0, y0, ...] em pixels) são
## suavizadas (médias móveis e um passo de Chaikin, sem mexer nas pontas) e viram uma malha só (fita com
## a normal por vértice), montada uma vez; `shaders/river.gdshader` dá a largura pelo zoom — o índice do
## rivers.bmp (3 = mais fino ... 11 = mais largo, `WIDTH` em pixels do mapa), no mínimo `MIN_PX` na tela — e
## a borda suave. Mexer ou aproximar a câmera não redesenha nada (antes: ~250 ms por quadro com 1430
## linhas). Com as texturas do EU4 (river_surface/river_bottom.png) a cor é a do gfx/FX/river.shader.

const COLOR := Color(0.24, 0.45, 0.78, 0.9)
# largura em px do mapa por índice do rivers.bmp, medida em capturas do EU4 (11/11/1444, perto de Paris,
# ~21 px de tela por px do mapa: o afluente de índice 3 em Nemours ~0,7 px, o Sena de índice 4 ~0,8):
# a tabela antiga × 3,6 (APROXIMAÇÃO: o EU4 monta a malha no motor; os outros índices na mesma proporção)
const WIDTH := {3: 0.65, 4: 0.86, 5: 1.08, 6: 1.3, 7: 1.51, 8: 1.73, 9: 1.98, 10: 2.23, 11: 2.52}
const MIN_PX := 1.0

var camera: MapCamera
var _mesh: ArrayMesh


func setup(m: MapView, cam: MapCamera) -> void:
	camera = cam
	var verts := PackedVector2Array()
	var normals := PackedVector2Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for l in m.river_lines:
		var raw := PackedVector2Array()
		for i in range(1, l.size() - 1, 2):
			raw.append(Vector2(float(l[i]) + 0.5, float(l[i + 1]) + 0.5))
		if raw.size() < 2:
			continue
		var pts := _chaikin(_smooth(_smooth(raw)))
		var w := float(WIDTH.get(int(l[0]), 0.18))        # cabe em 0–1 (a cor do vértice pode ter 8 bits)
		var base := verts.size()
		for i in pts.size():
			var d := Vector2.ZERO
			if i > 0:
				d += (pts[i] - pts[i - 1]).normalized()
			if i < pts.size() - 1:
				d += (pts[i + 1] - pts[i]).normalized()
			var n := Vector2(-d.y, d.x).normalized() if d != Vector2.ZERO else Vector2.UP
			for side in [0.0, 1.0]:
				verts.append(pts[i])
				normals.append(n)
				cols.append(Color(w, side, 0.0, 1.0))
			if i > 0:
				var a := base + (i - 1) * 2
				idx.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	if verts.is_empty():
		return
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = normals
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	_mesh = ArrayMesh.new()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FLAG_USE_2D_VERTICES)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/river.gdshader")
	mat.set_shader_parameter("river_color", COLOR)
	mat.set_shader_parameter("min_px", MIN_PX)
	# gfx/FX/river.shader: fundo (Riverbottom_Diffuse, sob o colormap da estação) e água (RiverSurface_diffuse)
	# atravessados de um lado ao outro (perfil = média ao longo do rio), luz CalculateLighting do EU4
	var surf := _profile(m.map_texture("river_surface.png"))
	var bot := _profile(m.map_texture("river_bottom.png"))
	if surf and bot:
		mat.set_shader_parameter("surface_profile", surf)
		mat.set_shader_parameter("bottom_profile", bot)
		mat.set_shader_parameter("has_eu4", true)
		mat.set_shader_parameter("map_size", Vector2(m.map_w, m.map_h))
		mat.set_shader_parameter("eu4_light", m.eu4_light)
		if m.season:
			mat.set_shader_parameter("colormap", m.season.texture())
		var nt = m.mat.get_shader_parameter("normal_map")
		if nt:
			mat.set_shader_parameter("normal_map", nt)
			mat.set_shader_parameter("has_normal", true)
	material = mat
	queue_redraw()


## Perfil de uma textura do rio de um lado ao outro (eixo y; média ao longo do x, cor ponderada pelo alfa).
static func _profile(t: Texture2D) -> Texture2D:
	if t == null:
		return null
	var img := t.get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBAF)
	var out := Image.create(1, img.get_height(), false, Image.FORMAT_RGBA8)
	for y in img.get_height():
		var acc := Color(0, 0, 0, 0)
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			acc += Color(c.r * c.a, c.g * c.a, c.b * c.a, c.a)
		var a := maxf(acc.a, 1e-6)
		out.set_pixel(0, y, Color(acc.r / a, acc.g / a, acc.b / a, acc.a / img.get_width()))
	return ImageTexture.create_from_image(out)


## Média móvel de 3 pontos (as pontas ficam onde estão: ligam com outros rios e com o mar).
static func _smooth(p: PackedVector2Array) -> PackedVector2Array:
	if p.size() < 3:
		return p
	var out := PackedVector2Array([p[0]])
	for i in range(1, p.size() - 1):
		out.append((p[i - 1] + p[i] * 2.0 + p[i + 1]) * 0.25)
	out.append(p[p.size() - 1])
	return out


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
	if _mesh:
		draw_mesh(_mesh, null)
