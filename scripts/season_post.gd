class_name SeasonPost
extends CanvasLayer
## Pós-efeito das estações do EU4 (gfx/FX/restorescene.shader, RestoreScene): a tela do mundo (mapa,
## exércitos, nomes — sem a interface) ganha o hsv_* (matiz somado, saturação e valor multiplicados) e o
## colorbalance_* do map/seasons.txt e o ajuste de níveis LevelValue (0,04, 0,8). Norte/centro/sul pela
## distância ao equador (NGraphics EQUATOR_COORDINATE_Y, do pé da imagem): o EU4 passa um valor por canto
## da tela (vSeasonValue, + norte, − sul, |valor| = peso do norte/sul sobre o centro) e o interpola.
## APROXIMAÇÃO: o motor calcula esse valor por canto; aqui = distância ao equador ÷ distância do
## equador à borda do mapa daquele lado, na altura do alto e do pé da tela.

var map: MapView
var camera: MapCamera
var _rect: ColorRect
var _mat: ShaderMaterial
var _eq := 0.0                        # y do equador na imagem (de cima)


func setup(m: MapView, c: MapCamera) -> void:
	map = m
	camera = c
	layer = 1                          # acima do mundo; main.gd põe este nó antes da interface
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = load("res://shaders/season_post.gdshader") as Shader
	_rect.material = _mat
	add_child(_rect)
	_eq = float(map.map_h) - float(Eu4Data.define("NGraphics", "EQUATOR_COORDINATE_Y", 671.0))


func _process(_d: float) -> void:
	if map == null or map.season == null or map.season.post.is_empty():
		_rect.visible = false
		return
	_rect.visible = true
	var post: Dictionary = map.season.post
	for k in post:
		_mat.set_shader_parameter(k, post[k])
	var vp := get_viewport()
	var inv := vp.get_canvas_transform().affine_inverse()
	var h := vp.get_visible_rect().size.y
	var top := (inv * Vector2(0, 0)).y / map.scale.y
	var bot := (inv * Vector2(0, h)).y / map.scale.y
	_mat.set_shader_parameter("v_top", _season_value(top))
	_mat.set_shader_parameter("v_bottom", _season_value(bot))


## + no norte, − no sul; |v| de 0 (equador) a 1 (borda do mapa).
func _season_value(y: float) -> float:
	if y < _eq:
		return clampf((_eq - y) / maxf(_eq, 1.0), 0.0, 1.0)
	return -clampf((y - _eq) / maxf(float(map.map_h) - _eq, 1.0), 0.0, 1.0)
