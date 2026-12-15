class_name ArmyLayer
extends Node2D
## Marcadores dos exércitos no mapa (filho do MapView, coordenadas em pixels do mapa), como os do
## EU4: caixa com a bandeira do país e o tamanho ("8k"), embaixo do centro da província; vários na
## mesma província ficam empilhados. Exército em marcha aparece entre as duas províncias. O
## selecionado tem borda dourada e o caminho com a seta e os dias até chegar.
## Guerra: exércitos inimigos do jogador com borda vermelha, em retirada meio apagados; batalha
## com espadas cruzadas sobre a província; cerco com a barra da fase embaixo do marcador; província
## ocupada com a bandeira de quem a controla no centro.
## Tamanho constante na tela (redesenha quando o zoom muda).
## Com as telas do EU4 importadas (`gui`), o marcador é o `unit_mapicon` do interface/mapicons.gui, nas posições do .gui:
## escudo pequeno com a bandeira (GFX_shield_small: bandeira cortada pela máscara de 24 px + moldura de 32, montado uma
## vez por país, `_shield`), fundo GFX_unit_panel_bg, caixa GFX_unit_panel_relation (quadro 0 seu, 1 aliado/súdito/
## suserano, 2 neutro, 3 inimigo, 4 rebeldes), tamanho em Arial12 ("18k"), barra de moral GFX_unitpanel_moralebar_on_map
## em pé (girada 90° como no .gui), estrelas GFX_stars_small_3 com general (APROXIMAÇÃO: 1 estrela até 6 pontos, 2 até
## 12, 3 acima — a regra é do motor), retirada/exílio/marcha forçada/atrito e, cercando, a extensão do cerco com o
## ícone e o %. Escala = a da interface (`ui_scale`).
## Exércitos parados do mesmo país na mesma província viram um marcador só (como nos prints do EU4): o número é
## a soma dos selecionados do grupo (senão de todos), e embaixo uma fileira GFX_unit_panel_shields
## (unitgroup_icon_1..6, um por exército: quadro 4 amarelo selecionado, senão o da relação; o 6º vira "+"
## com mais de 6). Tocar no grupo seleciona todos (`group_of`).
## Modelos 3D (`models`, UnitModels): cada marcador ganha o boneco de infantaria do país em pé sobre ele
## (os pés no meio da caixa), assado numa imagem uma vez por entidade e país (`_sprite`: SubViewport
## ortográfica olhando do sul com MODEL_PITCH de inclinação, `BAKE_PX` px para `BAKE_UNITS` unidades do EU4;
## 1 unidade = 1 px do mapa, então cresce com o zoom), e o selecionado o anel `selection` (gfx/models/Mapitems)
## no chão. Só abaixo de DRAW_DETAILED_CUTOFF (NGraphics, 400) de altura da câmera (APROXIMAÇÃO: o EU4 tira os
## modelos de longe pelo motor). APROXIMAÇÃO: inclinação de 40° medida nos prints (o anel e os nomes; a câmera
## do EU4 inclina pelo motor), boneco parado de frente para a câmera, um boneco por marcador.

const BOX := Vector2(58, 18)       # na tela
const FLAG := Vector2(24, 16)
const GAP := 3.0

var map: MapView
var army: Army
var war: War
var combat: Combat
var siege: Siege
var discovery: Discovery           # névoa de guerra: exércitos de fora escondidos
var selected := -1
var selected_set := {}              # id -> true: vários exércitos selecionados (seleção por área)
var _zoom := -1.0
var _font: Font
var _rects := {}                   # id -> Rect2 (mapa) do último desenho, para o clique
var _groups := {}                  # id -> ids do mesmo marcador (mesmo país parado na mesma província)
var arrow: MoveArrow               # seta de movimento com a textura do EU4 (se importada)
var gui: Eu4Gui                    # main.gd define (marcador unit_mapicon do EU4)
var leaders: Leaders               # main.gd define (estrelas do general)
var ui_scale := 1.0                # escala da interface (main.gui_scale)
var _shields := {}                 # tag -> ImageTexture do escudo pequeno
var _arial: Array = []
const EU4_BOX := Vector2(84, 30)   # área do unit_mapicon usada para empilhar e clicar (px da tela)
const MODEL_PITCH := 40.0          # graus acima do horizonte (APROXIMAÇÃO medida nos prints)
const BAKE_PX := 512
const BAKE_UNITS := 18.0
const MODEL_SCALE := 2.0           # px do mapa por unidade do modelo (APROXIMAÇÃO: medido no print de Paris, o dobro do 1:1)
var models: UnitModels             # main.gd define (bonecos 3D das unidades)
var _sprites := {}                 # chave -> {tex, foot, ppu} (vazio enquanto assa; {none} sem modelo)
var _bake_q: Array = []
var _baking := false
var _bvp: SubViewport
var _bmi: MeshInstance3D
var _bcam: Camera3D


func setup(m: MapView, a: Army) -> void:
	map = m
	army = a
	_font = ThemeDB.fallback_font
	army.moved.connect(queue_redraw)
	army.changed.connect(func(_t): queue_redraw())
	z_index = 5
	arrow = MoveArrow.new()
	add_child(arrow)
	arrow.setup(map)


func _process(_d: float) -> void:
	var cam := get_viewport().get_camera_2d()
	if cam and not is_equal_approx(cam.zoom.x, _zoom):
		_zoom = cam.zoom.x
		queue_redraw()


## Exército sob o ponto (coordenadas do mapa), ou −1.
## Exércitos cujo marcador cruza o retângulo `r` (coordenadas do mapa).
func armies_in(r: Rect2) -> Array:
	var out := []
	for id in _rects:
		if (_rects[id] as Rect2).intersects(r):
			out.append(id)
	return out


## Os exércitos do marcador de `id` (ele mesmo quando está sozinho).
func group_of(id: int) -> Array:
	return _groups.get(id, [id])


func _is_sel(id: int) -> bool:
	return id == selected or selected_set.has(id)


func army_at(p: Vector2) -> int:
	var best := -1
	for id in _rects:
		if (_rects[id] as Rect2).has_point(p):
			best = id
			if id == selected:
				return id
	return best


func _center(pid: int) -> Vector2:
	var c: Array = map.provinces[pid]["center"]
	return Vector2(c[0], c[1])


## Posição do exército (entre a província atual e a próxima, se estiver em marcha).
func _pos(a: Dictionary) -> Vector2:
	var p := _center(int(a["loc"]))
	if not a["path"].is_empty() and int(a["need"]) > 0:
		var q := map.near_copy(_center(int(a["path"][0])), p)      # pela emenda, se atravessa
		p = p.lerp(q, clampf(float(a["days"]) / float(a["need"]), 0.0, 1.0))
	return map.wrap_point(p)


static func _seen(views: Array[Rect2], r: Rect2) -> bool:
	for v in views:
		if v.intersects(r):
			return true
	return false


func _draw() -> void:
	_rects.clear()
	_groups.clear()
	if army == null:
		return
	var z := maxf(_zoom, 0.01)
	var s := 1.0 / z                  # px do mapa por px da tela
	var box := BOX * s
	var vis := get_viewport_rect()
	var cam := get_viewport().get_camera_2d()
	var views: Array[Rect2] = []        # trechos do mapa na tela (perto da emenda, os dois lados)
	if cam is MapCamera:
		for v in (cam as MapCamera).views():
			views.append(v.grow(box.x))
	elif cam:
		views.append(Rect2(cam.get_screen_center_position() - vis.size * 0.5 * s, vis.size * s).grow(box.x))
	# empilha por província
	var stacks := {}
	var share := discovery.sharers(army.power.player) if discovery and discovery.enabled and army.power else {}
	for a in army.armies.values():
		if a.has("aboard"):
			continue                  # embarcado: aparece no marcador da frota
		if not share.is_empty() and not share.has(a["tag"]) and not discovery.visible_to_player(int(a["loc"])) 				and (a["path"].is_empty() or not discovery.visible_to_player(int(a["path"][0]))):
			continue                  # sob a névoa de guerra
		var key := int(a["loc"]) if a["path"].is_empty() else -int(a["id"])
		if not stacks.has(key):
			stacks[key] = []
		stacks[key].append(a)
	# caminho do selecionado (por baixo dos marcadores)
	var sel: Dictionary = army.armies.get(selected, {})
	if arrow and (sel.is_empty() or sel["path"].is_empty()):
		arrow.hide_path()
	if not sel.is_empty() and not sel["path"].is_empty():
		var pts := PackedVector2Array([_pos(sel)])
		var full := PackedVector2Array([_center(int(sel["loc"]))])    # para a seta: desde a origem
		for pid in sel["path"]:            # contínuo: pela emenda o caminho sai da borda do mapa
			var c := _center(int(pid))
			pts.append(map.near_copy(c, pts[pts.size() - 1]))
			full.append(map.near_copy(c, full[full.size() - 1]))
		if arrow and arrow.usable:
			var kind := "retreat" if sel.get("retreat", false) else "move"
			if kind == "move" and war:
				for pid in sel["path"]:
					if war.hostile(sel["tag"], war.controller_of(int(pid))):
						kind = "attack"
					for b in army.armies_at(int(pid)):
						if war.hostile(sel["tag"], b["tag"]):
							kind = "attack"
			arrow.show_path(full, float(sel["days"]) / maxf(1.0, float(sel["need"])), kind)
		# o pedaço que passa da borda do mapa é desenhado de novo do outro lado (ver MapView.copy_offsets)
		for off in map.copy_offsets(pts):
			if not (arrow and arrow.usable):
				draw_set_transform(off, 0.0, Vector2.ONE)
				draw_polyline(pts, Color(0.1, 0.1, 0.1, 0.7), 4.0 * s, true)
				draw_polyline(pts, Color(0.35, 0.85, 0.35), 2.2 * s, true)
			if pts.size() >= 2:
				var e := pts[pts.size() - 1]
				if not (arrow and arrow.usable):
					var dir := (e - pts[pts.size() - 2]).normalized()
					var n := Vector2(-dir.y, dir.x)
					draw_colored_polygon(PackedVector2Array([e + dir * 4 * s, e - dir * 7 * s + n * 5 * s, e - dir * 7 * s - n * 5 * s]),
							Color(0.35, 0.85, 0.35))
				draw_set_transform(off + e + Vector2(6, -6) * s, 0.0, Vector2(s, s))
				draw_string_outline(_font, Vector2.ZERO, Loc.s("%d dias", "%d days") % army.eta(sel), HORIZONTAL_ALIGNMENT_LEFT,
						-1, 14, 4, Color(0, 0, 0, 0.8))
				draw_string(_font, Vector2.ZERO, Loc.s("%d dias", "%d days") % army.eta(sel), HORIZONTAL_ALIGNMENT_LEFT,
						-1, 14, Color.WHITE)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# províncias ocupadas: bandeira de quem controla (com as listras de ocupação do EU4, não)
	if war and map.occupation == null:
		for pid in war.controller:
			var c := _center(int(pid))
			var fr := Rect2(c + Vector2(-9, -20) * s, Vector2(18, 12) * s)
			if cam and not _seen(views, fr):
				continue
			var fl := map.flag_texture(war.controller[pid])
			draw_rect(fr.grow(1.0 * s), Color(0.9, 0.2, 0.15))
			if fl:
				draw_texture_rect(fl, fr, false)
	var eu4 := _eu4_ready()
	if eu4:
		box = EU4_BOX * ui_scale * s
	var icons := []                    # [grupo, origem, escala, cercando, província, posição na pilha]
	for key in stacks:
		var list: Array = stacks[key]
		var base := _pos(list[0]) + Vector2(-box.x * 0.5, 4.0 * s)
		if eu4:
			var groups := []               # um marcador por país (parados na província)
			var gi := {}
			for a in list:
				var gk: String = a["tag"] if key >= 0 else str(a["id"])
				if not gi.has(gk):
					gi[gk] = groups.size()
					groups.append([])
				groups[gi[gk]].append(a)
			for i in groups.size():
				var g: Array = groups[i]
				var o := base + Vector2(0, (box.y + GAP * s) * i)
				var r := Rect2(o + Vector2(0, 0), box)
				if cam and not _seen(views, r):
					continue
				var gids := []
				for a in g:
					gids.append(int(a["id"]))
				for x in gids:
					_rects[x] = r
					_groups[x] = gids
				icons.append([g, o - Vector2(0, 18.0) * ui_scale * s, s * ui_scale,
						i == 0 and key >= 0 and siege != null and siege.sieges.has(key), key, i])
			if key >= 0 and combat and combat.battles.has(key):
				var cb := base + Vector2(box.x * 0.5, -10.0 * s)
				for d in [Vector2(-1, -1), Vector2(1, -1)]:
					draw_line(cb - d * 7 * s, cb + d * 7 * s, Color(0.05, 0.05, 0.05), 4.0 * s)
					draw_line(cb - d * 7 * s, cb + d * 7 * s, Color(0.95, 0.85, 0.6), 2.0 * s)
			continue
		for i in list.size():
			var a: Dictionary = list[i]
			var r := Rect2(base + Vector2(0, (box.y + GAP * s) * i), box)
			if cam and not _seen(views, r):
				continue
			_rects[int(a["id"])] = r
			_counter(a, r, s, _is_sel(int(a["id"])))
		if key >= 0:
			var bottom := base + Vector2(0, (box.y + GAP * s) * list.size())
			if siege and siege.sieges.has(key):          # barra da fase do cerco
				var bar := Rect2(bottom, Vector2(box.x, 4.0 * s))
				draw_rect(bar, Color(0.1, 0.1, 0.1, 0.9))
				draw_rect(Rect2(bar.position, Vector2(box.x * siege.phase_progress(key), bar.size.y)), Color(0.95, 0.75, 0.2))
			if combat and combat.battles.has(key):        # espadas cruzadas
				var c := base + Vector2(box.x * 0.5, -10.0 * s)
				for d in [Vector2(-1, -1), Vector2(1, -1)]:
					draw_line(c - d * 7 * s, c + d * 7 * s, Color(0.05, 0.05, 0.05), 4.0 * s)
					draw_line(c - d * 7 * s, c + d * 7 * s, Color(0.95, 0.85, 0.6), 2.0 * s)
	_draw_models(icons, s)
	for it in icons:
		_mapicon(it[0], it[1], it[2], it[3], it[4])


## Bonecos 3D dos marcadores (por trás deles), de cima para baixo, e o anel do selecionado no chão.
func _draw_models(icons: Array, s: float) -> void:
	if models == null or icons.is_empty():
		return
	var cam := get_viewport().get_camera_2d()
	if cam is MapCamera and (cam as MapCamera).height > float(Eu4Data.define("NGraphics", "DRAW_DETAILED_CUTOFF", 400)):
		return
	var list := icons.duplicate()
	list.sort_custom(func(x, y): return (x[1] as Vector2).y < (y[1] as Vector2).y)
	var me: String = army.power.player if army.power else ""
	for it in list:
		if int(it[5]) != 0:
			continue                       # na pilha de vários países, só o de cima tem boneco
		var g: Array = it[0]
		var tag: String = g[0]["tag"]
		var k: float = it[2]
		var foot: Vector2 = (it[1] as Vector2) + Vector2(51, 35) * k      # meio da caixa do unit_mapicon
		var sel := false
		for a in g:
			sel = sel or _is_sel(int(a["id"]))
		if sel:
			_draw_sprite(_sprite("selection", "selection", []), foot, Color.WHITE)
		var ent := models.infantry_entity(tag)
		if ent == "":
			continue
		var c: Variant = map.countries.get(tag, {}).get("color", null)
		var fb := Color(c[0] / 255.0, c[1] / 255.0, c[2] / 255.0) if c is Array else Color.GRAY
		var fade := Color(1, 1, 1, 0.6) if g[0].get("retreat", false) else Color.WHITE
		_draw_sprite(_sprite(ent + "|" + tag, ent, UnitModels.colors_of(tag, fb)), foot, fade)


func _draw_sprite(sp: Dictionary, foot: Vector2, mod: Color) -> void:
	if not sp.has("tex"):
		return
	var t: Texture2D = sp["tex"]
	var ppu: float = sp["ppu"]
	var f: Vector2 = sp["foot"]
	var k := MODEL_SCALE / ppu
	draw_texture_rect(t, Rect2(foot - f * k, Vector2(t.get_width(), t.get_height()) * k), false, mod)


## Imagem do boneco (assada uma vez; enquanto assa, vazio).
func _sprite(key: String, ent: String, cols: Array) -> Dictionary:
	if _sprites.has(key):
		return _sprites[key]
	_sprites[key] = {}
	_bake_q.append([key, ent, cols])
	if not _baking:
		_bake_next()
	return {}


func _bake_next() -> void:
	if _bake_q.is_empty():
		_baking = false
		return
	_baking = true
	var job: Array = _bake_q.pop_front()
	if _bvp == null:
		_bvp = SubViewport.new()
		_bvp.size = Vector2i(BAKE_PX, BAKE_PX)
		_bvp.own_world_3d = true
		_bvp.transparent_bg = true
		_bvp.msaa_3d = Viewport.MSAA_4X
		_bvp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(_bvp)
		_bmi = MeshInstance3D.new()
		_bvp.add_child(_bmi)
		_bcam = Camera3D.new()
		_bcam.projection = Camera3D.PROJECTION_ORTHOGONAL
		_bcam.size = BAKE_UNITS
		_bvp.add_child(_bcam)
		var pitch := deg_to_rad(MODEL_PITCH)
		var look := Vector3(0, BAKE_UNITS * 0.3, 0)
		_bcam.look_at_from_position(look + Vector3(0, sin(pitch), cos(pitch)) * 50.0, look)
		_bcam.current = true
	var mesh := models.posed_mesh(job[1])
	if mesh == null:
		_sprites[job[0]] = {"none": true}
		_bake_next.call_deferred()
		return
	var cols: Array = job[2]
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as ShaderMaterial
		if m and cols.size() >= 3:
			m.set_shader_parameter("color1", cols[0])
			m.set_shader_parameter("color2", cols[1])
			m.set_shader_parameter("color3", cols[2])
	_bmi.mesh = mesh
	_bvp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := _bvp.get_texture().get_image()
	img.generate_mipmaps()
	_sprites[job[0]] = {"tex": ImageTexture.create_from_image(img), "foot": _bcam.unproject_position(Vector3.ZERO),
			"ppu": float(BAKE_PX) / BAKE_UNITS}
	queue_redraw()
	_bake_next()


func _eu4_ready() -> bool:
	return gui != null and gui.sprites.has("GFX_unit_panel_bg") and gui.sprites.has("GFX_unit_panel_relation")


## Escudo pequeno do país (bandeira × máscara de 24 px, centrada na moldura de 32), montado uma vez.
func _shield(tag: String) -> Texture2D:
	if _shields.has(tag):
		return _shields[tag]
	var tex: Texture2D = null
	var s: Dictionary = gui.sprites.get("GFX_shield_small", {})
	var over := gui.image(s.get("texture", "")) if not s.is_empty() else null
	var mask := gui.image(s.get("texture2", "")) if not s.is_empty() else null
	var fl := map.flag_texture(tag)
	if over and mask and fl:
		var fi := fl.get_image()
		if fi:
			fi = fi.duplicate()
			fi.convert(Image.FORMAT_RGBA8)
			var m := mask.duplicate()
			m.convert(Image.FORMAT_RGBA8)
			fi.resize(m.get_width(), m.get_height(), Image.INTERPOLATE_BILINEAR)
			var out := Image.create(over.get_width(), over.get_height(), false, Image.FORMAT_RGBA8)
			var off := Vector2i((over.get_width() - m.get_width()) / 2, (over.get_height() - m.get_height()) / 2)
			for y in m.get_height():
				for x in m.get_width():
					var c := fi.get_pixel(x, y)
					c.a = m.get_pixel(x, y).a
					out.set_pixel(x + off.x, y + off.y, c)
			var ov := over.duplicate()
			ov.convert(Image.FORMAT_RGBA8)
			out.blend_rect(ov, Rect2i(0, 0, ov.get_width(), ov.get_height()), Vector2i.ZERO)
			tex = ImageTexture.create_from_image(out)
	_shields[tag] = tex
	return tex


func _spr(name: String, pos: Vector2, k: float, frame := 0, mod := Color.WHITE) -> void:
	var t := gui.sprite_frame(name, frame)
	if t:
		draw_texture_rect(t, Rect2(pos, Vector2(t.get_width(), t.get_height()) * k), false, mod)


## O unit_mapicon do EU4 com origem `o` (px do mapa) e `k` = px do mapa por px do .gui.
func _mapicon(group: Array, o: Vector2, k: float, sieging: bool, pid: int) -> void:
	var a: Dictionary = group[0]
	var shown := []                    # selecionados do grupo, senão todos
	for x in group:
		if _is_sel(int(x["id"])):
			shown.append(x)
	var sel := not shown.is_empty()
	if shown.is_empty():
		shown = group
	var tag: String = a["tag"]
	var me: String = army.power.player if army.power else ""
	var rel := 2
	if tag == me:
		rel = 0
	elif tag == War.REBELS:
		rel = 4
	elif war and me != "" and war.hostile(me, tag):
		rel = 3
	elif me != "" and army.allowed_owners(me).has(tag):
		rel = 1
	var fade := Color(1, 1, 1, 0.6) if a.get("retreat", false) else Color.WHITE
	if sieging:                       # extensão do cerco por baixo do painel
		_spr("GFX_seige_panel_extension", o + Vector2(76, 20) * k, k, 0, fade)
		var st: Dictionary = siege.sieges.get(pid, {})
		_spr("GFX_icon_breach_small" if int(st.get("breach", 0)) > 0 else "GFX_combat_siege_end_garrison",
				o + Vector2(75, 24) * k, k, 0, fade)
		_text(str(roundi(100.0 * siege.phase_progress(pid))) + "%", o + Vector2(108, 29) * k, Vector2(32, 18), k)
	_spr("GFX_unit_panel_bg", o + Vector2(23, 21) * k, k, 0, fade)
	_spr("GFX_unit_panel_relation", o + Vector2(19, 27) * k, k, rel, fade)
	if sel and group.size() == 1:     # selecionado sozinho: borda dourada (APROXIMAÇÃO; no grupo, os escudos amarelos)
		draw_rect(Rect2(o + Vector2(19, 27) * k, Vector2(64, 16) * k), Color(1.0, 0.82, 0.3), false, 1.5 * k)
	var men := 0.0
	var mor := 0.0
	var nregs := 0
	for x in shown:
		men += army.strength(x)
		mor += army.morale(x) * x["regs"].size()
		nregs += x["regs"].size()
	_text(Manpower.fmt(men), o + Vector2(24, 29) * k, Vector2(50, 18), k, 27.0 + 8.0 - 29.0)
	# moral: a barra de 14 × 8 do .gui girada 90° (em pé), cheia de baixo para cima
	var bar := gui.sprites.get("GFX_unitpanel_moralebar_on_map", {}) as Dictionary
	var full := gui.texture(bar.get("texture", "")) if not bar.is_empty() else null
	var empty := gui.texture(bar.get("texture2", "")) if not bar.is_empty() else null
	var mx := army.max_morale(tag) if army.power and army.power.state.has(tag) else 1.0
	var v := clampf(mor / maxi(nregs, 1) / maxf(mx, 0.01), 0.0, 1.0)
	var bp := o + Vector2(75 - 8, 33) * k
	if empty:
		draw_set_transform(bp + Vector2(8, 0) * k, PI / 2.0, Vector2(k, k))
		draw_texture_rect(empty, Rect2(Vector2.ZERO, Vector2(14, 8)), false, fade)
		if full:
			draw_texture_rect_region(full, Rect2(Vector2(14.0 * (1.0 - v), 0), Vector2(14.0 * v, 8)),
					Rect2(Vector2(14.0 * (1.0 - v), 0), Vector2(14.0 * v, 8)), fade)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var sh := _shield(tag)
	if sh:
		draw_texture_rect(sh, Rect2(o + Vector2(0, 22) * k, Vector2(sh.get_width(), sh.get_height()) * k), false, fade)
	if group.size() > 1:               # unitgroup_icon_1..6 (x 26, 34, 42, 50, 58, 65; y 43)
		var xs := [26, 34, 42, 50, 58, 65]
		for i in mini(group.size(), 6):
			var fr := 4 if _is_sel(int(group[i]["id"])) else rel
			if i == 5 and group.size() > 6:
				fr = 5
			_spr("GFX_unit_panel_shields", o + Vector2(xs[i], 43) * k, k, fr, fade)
	if leaders:
		var l := {}
		for x in shown:                 # o general de mais pontos entre os mostrados
			var lx := leaders.of_army(int(x["id"]))
			if not lx.is_empty() and (l.is_empty() or leaders.pips(lx) > leaders.pips(l)):
				l = lx
		if not l.is_empty():
			var p := leaders.pips(l)
			_spr("GFX_stars_small_3", o + Vector2(28, 18) * k, k, 0 if p <= 6 else (1 if p <= 12 else 2))
	if a.get("exiled", false):
		_spr("GFX_unitpanel_exile", o + Vector2(76, 25) * k, k)
	elif a.get("retreat", false):
		_spr("GFX_unitpanel_retreat", o + Vector2(76, 25) * k, k)
	if a.get("force_march", false) and not a["path"].is_empty():
		_spr("GFX_unitpanel_forced_march", o + Vector2(76, 34) * k, k)
	if army.power and army.power.state.has(tag) and army.attrition_at(int(a["loc"]), tag) > 0.0:
		_spr("GFX_unitpanel_attrition", o + Vector2(69, 37) * k, k)


## Texto centrado na horizontal em `area` e com a tinta dos algarismos centrada na altura `mid` (px do .gui a partir de
## `pos`): o EU4 centra o número na caixa GFX_unit_panel_relation.
func _text(t: String, pos: Vector2, area: Vector2, k: float, mid := -1.0) -> void:
	if _arial.is_empty():
		_arial = gui.font("Arial12")
		if _arial.is_empty():
			_arial = [_font, 12, Color.WHITE]
	var f: Font = _arial[0]
	var fs := int(_arial[1])
	var col: Color = _arial[2] if _arial.size() > 2 else Color.WHITE
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if mid < 0.0:
		mid = area.y * 0.5
	var top := -f.get_ascent(fs) * 0.7
	var bottom := 0.0
	if f is FontFile:                 # tinta do "0" pelo .fnt (yoffset − base, altura)
		var ff := f as FontFile
		var sz := Vector2i(fs, 0)
		var cp := "0".unicode_at(0)
		if ff.get_glyph_list(0, sz).has(cp):
			top = ff.get_glyph_offset(0, sz, cp).y
			bottom = top + ff.get_glyph_size(0, sz, cp).y
	draw_set_transform(pos, 0.0, Vector2(k, k))
	draw_string(f, Vector2((area.x - w) * 0.5, mid - (top + bottom) * 0.5), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _counter(a: Dictionary, r: Rect2, s: float, sel: bool) -> void:
	var mine: bool = army.power != null and a["tag"] == army.power.player
	var enemy: bool = war != null and army.power != null and war.hostile(army.power.player, a["tag"])
	var fade := 0.55 if a.get("retreat", false) else 1.0
	draw_rect(r, Color(0.08, 0.08, 0.1, 0.88 * fade))
	var border := Color(1.0, 0.82, 0.3) if sel else (Color(0.55, 0.85, 0.5) if mine else \
			(Color(0.95, 0.25, 0.2) if enemy else Color(0.55, 0.55, 0.6)))
	draw_rect(r, border, false, (2.0 if sel or enemy else 1.0) * s)
	var fl := map.flag_texture(a["tag"])
	var fr := Rect2(r.position + Vector2(1, 1) * s, FLAG * s)
	if fl:
		draw_texture_rect(fl, fr, false)
	else:
		var c: Variant = map.countries.get(a["tag"], {}).get("color", null)
		draw_rect(fr, Color(c[0] / 255.0, c[1] / 255.0, c[2] / 255.0) if c is Array else Color.GRAY)
	var txt := Manpower.fmt(army.strength(a))
	var fs := 13
	var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	# texto desenhado em pixels da tela: escala o transform para s
	draw_set_transform(r.position + Vector2(FLAG.x + 4, 0) * s, 0.0, Vector2(s, s))
	draw_string(_font, Vector2((BOX.x - FLAG.x - 6 - tw) * 0.5, 14), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
