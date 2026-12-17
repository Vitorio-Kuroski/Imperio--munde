class_name Eu4Cursors
extends RefCounted
## Cursores do mouse do EU4 (gfx/cursors, importados em gfx/ ao lado do mapa: PNG 32×32 e o ponto de
## clique tirado do .cur/.ani de cada um, `MapView.gfx_info.cursors`). `use(nome)` troca o cursor
## (só quando muda); sem os arquivos fica o do sistema. Nomes usados pelo main (`_update_cursor`),
## pelo que cada cursor do EU4 mostra:
##  - normal: o padrão;
##  - selected: exército do jogador selecionado e o mouse fora de uma província válida;
##  - friendly_move: marchar para uma província com caminho;
##  - move_to_enemy_province: marchar para terra de um inimigo em guerra;
##  - attack_move: marchar contra um exército inimigo visível na província;
##  - cant_move: sem caminho até a província;
##  - busy: carregando (importação do EU4).

var map: MapView
var current := ""
var _tex := {}


func setup(m: MapView) -> void:
	map = m
	use("normal")


func has(name: String) -> bool:
	return map != null and map.gfx_info.get("cursors", {}).has(name)


func use(name: String) -> void:
	if name == current or not has(name):
		return
	current = name
	if not _tex.has(name):
		_tex[name] = map.gfx_texture("cursors/%s.png" % name)
	var tex: Texture2D = _tex[name]
	if tex == null:
		return
	var hot: Array = map.gfx_info["cursors"][name]
	Input.set_custom_mouse_cursor(tex, Input.CURSOR_ARROW, Vector2(float(hot[0]), float(hot[1])))
	# sobre botões e campos de texto o Godot troca a forma do cursor; o EU4 mostra o mesmo cursor
	Input.set_custom_mouse_cursor(tex, Input.CURSOR_POINTING_HAND, Vector2(float(hot[0]), float(hot[1])))
	Input.set_custom_mouse_cursor(tex, Input.CURSOR_IBEAM, Vector2(float(hot[0]), float(hot[1])))
