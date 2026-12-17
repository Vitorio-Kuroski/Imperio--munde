class_name SeasonColormap
extends Node
## Colormap da estação, como o EU4: map/seasons.txt dá o início e o fim de cada estação
## (inverno 1/12–28/2, primavera 1/4–1/5, verão 1/6–10/9, outono 10/10–31/10); dentro dela vale o
## colormap_<estação>.dds, entre o fim de uma e o início da seguinte os dois são misturados pela data
## (TerrainColorTint/TerrainColorTintSecond e o SeasonLerp do gfx/FX/pdxmap.shader). A mistura é
## assada numa textura só (SubViewport, refeita quando muda): o shader do mapa não tem vaga para duas.
## Os hsv_*/colorbalance_* do seasons.txt valem para a tela inteira no pós-efeito (SeasonPost,
## gfx/FX/restorescene.shader), misturados pela mesma data: `post` dá os valores atuais.

const ORDER := ["winter", "spring", "summer", "autumn"]
const FALLBACK := {"winter": [[12, 1], [2, 28]], "spring": [[4, 1], [5, 1]],
		"summer": [[6, 1], [9, 10]], "autumn": [[10, 10], [10, 31]]}

var _tex := {}                        # estação -> Texture2D
var _span := {}                       # estação -> [dia do ano do início, dia do ano do fim]
var _vp: SubViewport
var _mat: ShaderMaterial
var _key := ""                        # "a|b|t" assado agora
var _single: Texture2D                # só um colormap (importação antiga): sem mistura
var _post := {}                       # estação -> {"hsv_north": Vector3, ...} do seasons.txt
var post := {}                        # valores atuais (misturados pela data) para o SeasonPost
var snow := 0.0                       # peso do inverno na data (0 fora, 1 no inverno, misturado na transição)
var map_ref: MapView
const POST_KEYS := ["hsv_north", "hsv_center", "hsv_south", "colorbalance_north", "colorbalance_center",
		"colorbalance_south"]
const POST_DEFAULT := {"hsv_north": Vector3(0, 0.85, 1), "hsv_center": Vector3(0, 0.85, 1),
		"hsv_south": Vector3(0, 0.85, 1), "colorbalance_north": Vector3.ONE,
		"colorbalance_center": Vector3.ONE, "colorbalance_south": Vector3.ONE}


## Lê os colormaps ao lado do mapa; false se não há nenhum.
func setup(map: MapView) -> bool:
	map_ref = map
	for s in ORDER:
		var t := map.map_texture("colormap_%s.png" % s)
		if t:
			_tex[s] = t
	var data = Eu4Data.folder("map").get("seasons", [])
	for s in ORDER:
		var vals := POST_DEFAULT.duplicate()
		for kv in (data if data is Array else []):
			if kv is Array and kv.size() == 2 and str(kv[0]) == s and kv[1] is Array:
				for e in kv[1]:
					if e is Array and e.size() == 2 and str(e[0]) in POST_KEYS and e[1] is Array and e[1].size() >= 3:
						vals[str(e[0])] = Vector3(float(e[1][0][1]), float(e[1][1][1]), float(e[1][2][1]))
		_post[s] = vals
	if _tex.is_empty():
		_single = map.map_texture("colormap.png")
		return _single != null
	for s in ORDER:
		var a: Array = FALLBACK[s][0]
		var b: Array = FALLBACK[s][1]
		for kv in (data if data is Array else []):
			if kv is Array and kv.size() == 2 and str(kv[0]) == s and kv[1] is Array:
				for e in kv[1]:
					if e is Array and e.size() == 2 and str(e[0]) == "start_date":
						a = _md(str(e[1]), a)
					elif e is Array and e.size() == 2 and str(e[0]) == "end_date":
						b = _md(str(e[1]), b)
		_span[s] = [_doy(a[0], a[1]), _doy(b[0], b[1])]
	var any: Texture2D = _tex.values()[0]
	_vp = SubViewport.new()
	_vp.size = Vector2i(any.get_width(), any.get_height())
	_vp.disable_3d = true
	_vp.transparent_bg = false
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	var rect := ColorRect.new()
	rect.size = Vector2(_vp.size)
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/season_mix.gdshader") as Shader
	rect.material = _mat
	_vp.add_child(rect)
	set_date(11, 11)
	return true


func texture() -> Texture2D:
	return _single if _single else _vp.get_texture()


## "00.05.1" -> [5, 1].
static func _md(s: String, fallback: Array) -> Array:
	var p := s.split(".")
	if p.size() < 3:
		return fallback
	return [int(p[1]), int(p[2])]


const _CUM := [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]

static func _doy(m: int, d: int) -> int:
	return _CUM[clampi(m, 1, 12) - 1] + d - 1


## Mistura da data (mês, dia): a estação em que está ou as duas entre as quais está.
func set_date(month: int, day: int) -> void:
	if _single or _vp == null:
		return
	var d := _doy(month, day)
	var a := ""
	var b := ""
	var t := 0.0
	for i in ORDER.size():
		var s: String = ORDER[i]
		var nx: String = ORDER[(i + 1) % ORDER.size()]
		if not (_tex.has(s) and _tex.has(nx)):
			continue
		var st: int = _span[s][0]
		var en: int = _span[s][1]
		if _inside(d, st, en):
			a = s
			b = s
			break
		var ns: int = _span[nx][0]
		if _inside(d, en, ns):
			var gap := posmod(ns - en, 365)
			a = s
			b = nx
			t = float(posmod(d - en, 365)) / float(maxi(1, gap))
			break
	if a == "":
		a = _tex.keys()[0]
		b = a
	snow = (1.0 - t if a == "winter" else 0.0) + (t if b == "winter" else 0.0)
	if a == "winter" and b == "winter":
		snow = 1.0
	if map_ref and map_ref.mat:
		map_ref.mat.set_shader_parameter("snow_amount", snow)
	post = {}
	for k in POST_KEYS:
		post[k] = (_post[a][k] as Vector3).lerp(_post[b][k], t)
	var key := "%s|%s|%.3f" % [a, b, t]
	if key == _key:
		return
	_key = key
	_mat.set_shader_parameter("a", _tex[a])
	_mat.set_shader_parameter("b", _tex[b])
	_mat.set_shader_parameter("t", t)
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


## d entre st e en (o intervalo pode passar da virada do ano).
static func _inside(d: int, st: int, en: int) -> bool:
	if st <= en:
		return d >= st and d <= en
	return d >= st or d <= en
