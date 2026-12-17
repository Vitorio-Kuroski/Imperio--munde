class_name MapWrap
extends CanvasLayer
## O mundo dá a volta na horizontal, como no EU4: passando da borda leste do mapa aparece a borda
## oeste, e vice-versa. A câmera dá a volta (`MapCamera.wrap_x`) e, quando a tela passa da emenda,
## uma SubViewport com o mesmo World2D do jogo desenha o mundo inteiro de novo (mapa, rios, nomes,
## névoa, rotas, exércitos, frotas) deslocado de uma largura do mapa; a imagem dela fica por cima do
## mundo e por baixo da interface (só há pixels onde a cópia tem algo: fora do mapa é transparente).
## Longe da emenda ela não desenha nada (UPDATE_DISABLED).
## Os cliques do lado de lá caem na província certa por `MapView.wrap_point`; o que se desenha só
## na tela (nomes, exércitos) corta pelos trechos de `MapCamera.views()`.

var camera: MapCamera
var map: MapView
var _vp: SubViewport
var _rect: TextureRect


func setup(m: MapView, cam: MapCamera) -> void:
	map = m
	camera = cam
	layer = 1                      # acima do mundo; main.gd põe este nó antes da interface (mesma camada)
	process_priority = 1000        # depois da câmera atualizar o canvas_transform da tela
	var root := get_viewport()
	_vp = SubViewport.new()
	_vp.world_2d = root.world_2d
	_vp.transparent_bg = true
	_vp.size_2d_override_stretch = true
	_vp.canvas_item_default_texture_filter = root.canvas_item_default_texture_filter
	_vp.canvas_item_default_texture_repeat = root.canvas_item_default_texture_repeat
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)
	_rect = TextureRect.new()
	_rect.texture = _vp.get_texture()
	_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.visible = false
	add_child(_rect)


func _process(_delta: float) -> void:
	if camera == null or map == null or not map.wraps or not map.visible:
		_set_active(false)
		return
	var w := float(map.map_w) * map.scale.x
	var v := camera.view_rect()
	var dx := 0.0
	if v.position.x < 0.0:
		dx = -w                    # a borda leste do mapa aparece à esquerda
	elif v.end.x > w:
		dx = w                     # a borda oeste aparece à direita
	if dx == 0.0:
		_set_active(false)
		return
	var root := get_viewport()
	var logical := root.get_visible_rect().size
	var pixels := Vector2i(root.get_window().size) if root.get_window() else Vector2i(logical)
	if pixels.x <= 0 or pixels.y <= 0:
		pixels = Vector2i(logical)
	if _vp.size != pixels:
		_vp.size = pixels
	_vp.size_2d_override = Vector2i(logical.round())
	_rect.position = Vector2.ZERO
	_rect.size = logical
	# a mesma transformação da tela, com o mundo deslocado de uma largura do mapa
	_vp.canvas_transform = root.canvas_transform * Transform2D(0.0, Vector2(dx, 0.0))
	_set_active(true)


func _set_active(on: bool) -> void:
	if _rect == null or _rect.visible == on:
		return
	_rect.visible = on
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
