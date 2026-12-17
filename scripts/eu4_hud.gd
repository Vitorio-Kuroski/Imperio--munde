class_name Eu4Hud
extends Control
## Interface do EU4 montada com os .gui do jogo do usuário (Eu4Gui): barra superior (topbar.gui:
## escudo com a bandeira, nome do país, tesouro, pontos de monarca), data e velocidade
## (speed_controls.gui) e botões dos modos de mapa e de zoom (minimappanel.gui). Substitui a barra
## superior simples do main.gd quando as telas foram importadas.

signal shield_pressed
signal build_pressed                 # botão "construir" (martelo e espada) sob o escudo
signal reforms_pressed               # botão das reformas de governo (coroa) ao lado do escudo
signal zoom_requested(factor: float)
signal save_requested                 # botão do menu (menu_button): salva a partida
signal minimap_pressed(frac: Vector2)   # ponto do minimapa (0–1 em x e y): o main centraliza a câmera ali
signal hre_pressed                    # botão redondo do Sacro Império (águia) ao lado do minimapa
signal papacy_pressed                 # botão redondo do papado (chaves), para os católicos
signal great_powers_pressed           # great_power_button da barra: tela das grandes potências

## Botões custom_mapmode_N do minimappanel.gui -> modo de mapa e sprite do EU4.
const MAPMODES := [[MapView.MapMode.POLITICO, "GFX_mapmode_political"], [MapView.MapMode.TERRENO, "GFX_mapmode_terrain"],
		[MapView.MapMode.CULTURA, "GFX_mapmode_culture"], [MapView.MapMode.RELIGIAO, "GFX_mapmode_religion"],
		[MapView.MapMode.PRODUTOS, "GFX_mapmode_trade_goods"], [MapView.MapMode.COMERCIO, "GFX_mapmode_trade"],
		[MapView.MapMode.REGIOES, "GFX_mapmode_areas"], [MapView.MapMode.INSTITUICOES, "GFX_mapmode_institutions"],
		[MapView.MapMode.DIPLOMACIA, "GFX_mapmode_diplomatic"]]
## Elementos dos .gui sem equivalente no jogo (ainda): ficam escondidos.
const HIDDEN := ["powerprojection_topbar",
		"alerts_parent", "hotkey_assign_parent", "timeline_controls", "mapmode_list_window",
		"mapmode_item", "add_mapmode_item", "icon_dev", "text_dev", "icon_meritocracy", "text_meritocracy", "icon_leg",
		"text_leg", "icon_rep", "text_rep", "icon_unity", "text_unity", "current_age_button", "age_icon", "age_title",
		"button_nextsong", "button_timeline", "button_achievements", "button_outliner", "closebutton",
		"custom_mapmode_overlay", "custom_mapmode_10", "brown_bg", "topbar_1",
		"topbar_2", "topbar_3"]

## Botões da faixa do minimapa que o jogo ainda não tem: aparecem apagados (cinza), como no EU4.
const TODO_BUTTONS := ["history_button", "menubar_modifiers_button", "ledger_button", "button_goto",
		"button_pick_shortcut", "OPENbutton", "category_button_political", "category_button_map",
		"category_button_geographical", "category_button_economical"]

var gui: Eu4Gui
var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var religion: Religion             # opcional (missionários na barra)
var navy: Navy                     # opcional (marinheiros na barra)
var manpower: Manpower             # opcional (efetivo na barra)
var prestige: Prestige             # opcional (prestígio na barra)
var stability: Stability           # opcional (estabilidade na barra)
var war_exhaustion: WarExhaustion  # opcional (a topbar.gui não tem o cansaço: vai na dica da estabilidade)
var legitimacy: Legitimacy         # opcional (legitimidade/tradição republicana/devoção na barra)
var fmt_mods: Callable              # formata efeitos (dica da corrupção)
var player := ""
var view_rect: Callable              # () -> Rect2 da câmera em frações do mapa (retângulo no minimapa)
var _minimap: Control
var _floating: Control             # janela floating_buttons do menubar.gui
var papacy: Papacy                 # opcional (número do botão do papado = influência papal)
var hre: HRE                       # opcional (botão do Sacro Império, número = autoridade imperial)
var great_powers: GreatPowers      # opcional (brilho do escudo de grande potência)
var liberty: Liberty               # opcional (desejo de liberdade na barra, só nos súditos)
var _float_conn := {}
var _flag_tag := ""
var _dev_version := -1
var _dev := {}                     # tag -> desenvolvimento total (refeito quando um dono muda)


## Monta a interface; false se faltar alguma tela (o main.gd fica com a barra simples).
func setup(g: Eu4Gui, m: MapView, c: GameClock, pw: MonarchPower, eco: Economy) -> bool:
	gui = g
	map = m
	clock = c
	power = pw
	economy = eco
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for w in ["topbar", "speed_controls", "minimap_panel"]:
		var c2 := g.build(w)
		if c2 == null:
			return false
		if w == "minimap_panel":
			_build_minimap()             # moldura e mapa por baixo dos botões
		add_child(c2)
	_floating = g.build("floating_buttons")      # botões redondos do menubar.gui (papado, Sacro Império...)
	if _floating:
		_floating.mouse_filter = Control.MOUSE_FILTER_IGNORE      # a janela é de tela cheia: não pode pegar os cliques do mapa
		add_child(_floating)
		for fc in _floating.find_children("*", "Control", true, false):
			var nm := String(fc.name)
			if nm.begins_with("menubar_floating_bg_") or nm.begins_with("f_button_") or nm.begins_with("floating_number_") \
					or nm == "hre_strip_glow":
				fc.hide()
	for n in HIDDEN:
		if g.nodes.has(n):
			g.nodes[n].hide()
	for n in TODO_BUTTONS:
		var tb := _node(n) as BaseButton
		if tb:
			Eu4Gui.set_enabled(tb, false)
			tb.tooltip_text = Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	_text("pause_banner_text", Loc.t("CORE_PAUSED", "Pausado"))
	var shield := _node("player_shield") as Eu4Gui.Button2
	if shield:
		shield.pressed.connect(func(): shield_pressed.emit())
		shield.tooltip_text = Loc.s("Abrir o painel do seu país", "Open your country view")
	var gpb := _node("great_power_button") as BaseButton
	if gpb:
		gpb.pressed.connect(func(): great_powers_pressed.emit())
		gpb.tooltip_text = Loc.t("GREATPOWERWIN_TITLE", "Grandes potências")
	var bb := _node("open_build_interface_button") as BaseButton
	if bb:
		bb.pressed.connect(func(): build_pressed.emit())
		bb.tooltip_text = Loc.t("MACRO_OPEN_INTERFACE_TOOLTIP", "Construir: construções, desenvolvimento e missionários")
	# reformas de governo: base + anel (verde = progresso, vermelho = fundo; o progresso das reformas
	# ainda não existe, fica vazio) + o botão, cuja textura é só um disco branco (máscara do clique)
	var rb := _node("government_reforms_button") as BaseButton
	if rb:
		rb.self_modulate = Color(1, 1, 1, 0)
		rb.pressed.connect(func(): reforms_pressed.emit())
		rb.tooltip_text = Loc.s("Reformas de governo (abre a aba Governo)", "Government reforms (opens the Government tab)")
	var rp := _node("government_reforms_progress") as Eu4Gui.Progress
	if rp:
		rp.set_value(0.0)
		rp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_button("button_pause", clock.toggle_pause, Loc.s("Pausar / continuar (espaço)", "Pause / resume (space)"))
	_button("speed_indicator", clock.toggle_pause, Loc.t("PW_SPEED", "Velocidade"))
	_button("button_speedup", func(): clock.set_speed(clock.speed + 1), Loc.s("Mais rápido (+)", "Faster (+)"))
	_button("button_speeddown", func(): clock.set_speed(clock.speed - 1), Loc.s("Mais devagar (−)", "Slower (−)"))
	_button("menu_button", func(): save_requested.emit(),
			Loc.t("SAVE", "Salvar") + Loc.s(" (o menu do EU4 ainda não existe: salva direto)", " (the EU4 menu is not in yet: saves directly)"))
	_button("zoom_in", func(): zoom_requested.emit(1.25), Loc.t("ZOOM_IN", "Aproximar"))
	_button("zoom_out", func(): zoom_requested.emit(0.8), Loc.t("ZOOM_OUT", "Afastar"))
	for i in MAPMODES.size():
		var b := _node("custom_mapmode_%d" % (i + 1)) as Eu4Gui.Button2
		if b == null:
			continue
		var mode: int = MAPMODES[i][0]
		if not map.has_map_mode(mode as MapView.MapMode) or not g.sprites.has(MAPMODES[i][1]):
			b.hide()
			continue
		b.setup(g, MAPMODES[i][1])
		b.tooltip_text = Loc.s("Modo de mapa: ", "Map mode: ") + MapView.map_mode_name(mode)
		b.pressed.connect(func():
			map.set_map_mode(mode as MapView.MapMode)
			refresh())
	_tip("icon_gold", Loc.t("HINT_DUCATS_TITLE", "Tesouro (ducados)"))
	_tip("icon_ADM", Loc.t("ADM_POWER", "Pontos administrativos"))
	_tip("icon_DIP", Loc.t("DIP_POWER", "Pontos diplomáticos"))
	_tip("icon_MIL", Loc.t("MIL_POWER", "Pontos militares"))
	_tip("icon_score", Loc.s("Desenvolvimento total e posição entre os países", "Total development and rank among countries"))
	_tip("icon_corruption", Loc.t("corruption", "Corrupção"))
	_tip("icon_missionary", Loc.t("HINT_MISSIONARY_TITLE", "Missionários"))
	_tip("icon_manpower", Loc.t("HINT_MANPOWER_TITLE", "Efetivo"))
	_tip("icon_prestige", Loc.t("HINT_PRESTIGE_TITLE", "Prestígio"))
	_tip("icon_stability", Loc.t("HINT_STABILITY_TITLE", "Estabilidade"))
	_tip("icon_merchant", Loc.t("HINT_MERCHANT_TITLE", "Mercadores"))
	_tip("icon_settler", Loc.t("HINT_COLONIST_TITLE", "Colonos"))
	_tip("icon_diplomat", Loc.t("HINT_DIPLOMAT_TITLE", "Diplomatas"))
	refresh()
	return true


func _node(n: String) -> Control:
	return gui.nodes.get(n) as Control


func _text(n: String, t: String) -> void:
	var l := _node(n) as Label
	if l:
		l.text = t


func _tip(n: String, t: String) -> void:
	var c := _node(n)
	if c:
		c.tooltip_text = t


## Dica calculada só quando o mouse chega (Eu4Tooltip, meta "tooltip_call"): a barra é refeita todo dia e
## montar as dicas de estabilidade, prestígio, corrupção... a cada dia custava ~10 ms.
func _lazy_tip(n: String, f: Callable) -> void:
	var c := _node(n)
	if c:
		c.tooltip_text = ""
		c.set_meta("tooltip_call", f)


func _button(n: String, f: Callable, tip: String) -> void:
	var b := _node(n) as BaseButton
	if b:
		b.pressed.connect(f)
		b.tooltip_text = tip


## Atualiza números, data, velocidade, bandeira e o modo de mapa escolhido.
## Botões redondos do menubar.gui (floating_buttons): na ordem do EU4 da direita para a esquerda, o papado (chaves,
## GFX_menubar_floating_strip quadro 0) para os católicos e o Sacro Império (águia, quadro 2) enquanto ele existe, com o
## número embaixo (autoridade imperial; o papado mostra a influência papal, que ainda não existe: "0" — APROXIMAÇÃO).
func _refresh_floating() -> void:
	if _floating == null:
		return
	var items := []
	if player != "" and str(map.countries.get(player, {}).get("religion", "")) == "catholic":
		var pi := papacy.influence_of(player) if papacy else 0.0
		items.append(["papacy", 0, str(int(pi)), Loc.t("PAPACY", "Papado") + "\n" + Loc.s("Influência papal", "Papal influence")
				+ ": " + ("%.1f" % pi).replace(".", Loc.dec)])
	if hre and hre.enabled() and player != "":
		items.append(["hre", 2, str(int(hre.authority)), Loc.t("HRE_HRE", "Sacro Império Romano") + "\n" \
				+ Loc.t("HRE_IMPERIALAUTHORITY", "Autoridade imperial") + ": " + ("%.2f" % hre.authority).replace(".", Loc.dec)])
	for i in 8:
		var b := _floating.find_child("f_button_%d" % (i + 1), true, false) as Eu4Gui.Button2
		var bg := _floating.find_child("menubar_floating_bg_%d" % (i + 1), true, false)
		var num := _floating.find_child("floating_number_%d" % (i + 1), true, false) as Label
		var on := i < items.size()
		for c in [b, bg, num]:
			if c:
				c.visible = on
		if not on or b == null:
			continue
		var it: Array = items[i]
		b.set_frame(int(it[1]))
		b.tooltip_text = it[3]
		if num:
			num.text = it[2]
			# a caixa do .gui tem 50 px (maxWidth) com format = centre: o número fica no meio do botão
			num.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			num.size.x = 50.0
			# na altura: no print do EU4 do usuário os algarismos vão de ~15 a ~5 px acima da borda de baixo; a vic_18
			# daqui desenha ~5 px mais baixo que a do EU4 na mesma caixa (medido), então a caixa sobe 5 px
			if not num.has_meta("y0"):
				num.set_meta("y0", num.position.y)
			num.position.y = float(num.get_meta("y0")) - 5.0
		var key := "f%d" % i
		if _float_conn.get(key, "") != it[0]:
			for cn in b.pressed.get_connections():
				b.pressed.disconnect(cn["callable"])
			if it[0] == "hre":
				b.pressed.connect(func(): hre_pressed.emit())
			else:
				b.pressed.connect(func(): papacy_pressed.emit())
			_float_conn[key] = it[0]


func refresh() -> void:
	var glow := _node("player_shield_glow")
	if glow:
		glow.visible = great_powers != null and great_powers.is_great(player)
	if gui == null:
		return
	_refresh_floating()
	_text("DateText", clock.date_text())
	var si := _node("speed_indicator") as Eu4Gui.Button2
	if si:
		si.set_frame(clampi(clock.speed, 1, 5) - 1 + (5 if clock.paused else 0))
	var pw := _node("pause_window")
	if pw:
		pw.visible = clock.paused and player != ""
	for i in MAPMODES.size():
		var b := _node("custom_mapmode_%d" % (i + 1)) as Eu4Gui.Button2
		if b and b.visible and b.sprite == MAPMODES[i][1]:
			var sel: int = 1 if map.map_mode == MAPMODES[i][0] else 0
			if b.base_frame != sel:
				b.set_frame(sel)
	var has := player != "" and map.countries.has(player)
	_text("PlayerNationText", map.countries[player]["name"] if has else "Imperium Mundi")
	var shield := _node("player_shield") as Eu4Gui.Button2
	if shield and _flag_tag != player:
		_flag_tag = player
		var ft := map.flag_texture(player) if has else null
		var img := ft.get_image() if ft else null
		shield.set_flag(ImageTexture.create_from_image(img) if img else null)
	if not has:
		for n in ["text_gold", "text_manpower", "text_sailors", "text_stability", "text_prestige", "text_ADM",
				"text_DIP", "text_MIL", "text_score", "text_score_rank", "text_merchants", "text_settlers",
				"text_diplomats", "text_missionaries", "text_corruption"]:
			_text(n, "")
		return
	_text("text_gold", str(int(economy.money(player))))
	var pl := player
	_lazy_tip("text_gold", func(): return Loc.s("Saldo: %s ducados/mês · %d empréstimo(s) · inflação %s%%%s",
			"Balance: %s ducats/month · %d loan(s) · inflation %s%%%s") % [
			AdvisorsWindow._n(economy.balance(pl), true), economy.loan_count(pl),
			AdvisorsWindow._n(economy.inflation_of(pl)),
			Loc.s(" · EM FALÊNCIA", " · BANKRUPT") if economy.is_bankrupt(pl) else ""])
	_text("text_corruption", AdvisorsWindow._n(economy.corruption_of(player)))
	_lazy_tip("text_corruption", func(): return economy.corruption_tooltip(pl, fmt_mods))
	for cat in ["adm", "dip", "mil"]:
		_text("text_" + cat.to_upper(), str(power.points(player, cat)))
	# ainda não simulados no jogo
	for n in ["text_manpower", "text_sailors", "text_stability", "text_prestige", "text_merchants", "text_settlers",
			"text_diplomats", "text_missionaries"]:
		_text(n, "—")
	if navy:              # marinheiros atuais
		_text("text_sailors", Loc.num(navy.sailors_of(player)))
		_lazy_tip("text_sailors", func(): return Loc.s("Marinheiros: %s de %s (+%s por mês)", "Sailors: %s of %s (+%s per month)") % [
				Loc.num(navy.sailors_of(pl)), Loc.num(navy.max_sailors(pl)), Loc.num(navy.monthly_sailors(pl))])
	if manpower:          # efetivo atual (dica: máximo e recuperação por mês)
		_text("text_manpower", Loc.num(roundi(manpower.of(player) * 1000.0)))   # por extenso, como o EU4 ("9,505")
		_lazy_tip("text_manpower", func(): return Loc.s("Efetivo: %s de %s (+%s por mês)", "Manpower: %s of %s (+%s per month)") % [
				Manpower.fmt(manpower.of(pl)), Manpower.fmt(manpower.max_of(pl)), Manpower.fmt(manpower.monthly(pl))])
	# legitimidade (monarquias e tribais), tradição republicana ou devoção: só o do governo do país
	var gk := legitimacy.kind(player) if legitimacy else ""
	for k in Legitimacy.HUD:
		for n in Legitimacy.HUD[k]:
			var c := _node(n)
			if c:
				c.visible = k == gk
	if gk != "":
		var names: Array = Legitimacy.HUD[gk]
		_text(names[1], str(roundi(legitimacy.of(player))))
		_lazy_tip(names[1], func(): return legitimacy.tooltip(pl))
		_lazy_tip(names[0], func(): return legitimacy.tooltip(pl))
	if stability:         # estabilidade (dica: custo de aumentar e efeitos)
		_text("text_stability", Stability.fmt(stability.of(player)))
		_lazy_tip("text_stability", func():
			var tip := stability.tooltip(pl)
			if war_exhaustion and war_exhaustion.of(pl) > 0.0:
				tip += "\n" + Loc.t("WEXTITLE", "Cansaço de guerra") + ": %s/%d" % [
						WarExhaustion.fmt(war_exhaustion.of(pl)), roundi(war_exhaustion.max_value())]
			return tip)
	# desejo de liberdade (liberty_desire_topbar): só quando o país é súdito, como o print do EU4 da Suécia
	var lw := _node("liberty_desire_topbar")
	if lw:
		var sub := liberty != null and liberty.diplomacy != null and not liberty.diplomacy.overlord(player).is_empty()
		lw.visible = sub
		if sub:
			_text("topbar_liberty_value", str(roundi(liberty.of(player))))
			_lazy_tip("topbar_liberty_value", func(): return liberty.tooltip(pl))
			_lazy_tip("topbar_liberty_icon", func(): return liberty.tooltip(pl))
	if prestige:          # prestígio (dica: mudança por ano e efeitos)
		_text("text_prestige", str(roundi(prestige.of(player))))
		_lazy_tip("text_prestige", func(): return prestige.tooltip(pl))
	# enviados como no EU4: livres/total (mercadores, colonos, diplomatas, missionários)
	var base: Dictionary = map.trade_rules.get("base_values", {})
	var tv: Trade = map.trade_view
	if tv and tv.enabled():
		var mt := int(tv._rule("base_merchants", 2)) + int(power.modifier(player, "merchants"))
		_text("text_merchants", "%d/%d" % [maxi(0, mt - tv.merchants.get(player, []).size()), mt])
		_tip("text_merchants", Loc.s("Mercadores livres/total (vão sozinhos aos nós de maior poder)",
				"Free/total merchants (placed automatically in the strongest nodes)"))
	if not base.is_empty():
		var col := int(base.get("colonists", 0)) + int(power.modifier(player, "colonists"))
		_text("text_settlers", "%d/%d" % [col, col])
		var dip := int(base.get("diplomats", 0)) + int(power.modifier(player, "diplomats"))
		_text("text_diplomats", "%d/%d" % [dip, dip])
	if religion and religion.enabled():      # missionários livres/total, como no EU4
		_text("text_missionaries", "%d/%d" % [religion.free_missionaries(player), religion.max_missionaries(player)])
	if _dev_version != map.owner_version:
		_dev_version = map.owner_version
		_dev = {}
		for p in map.provinces:
			var o: String = p["owner"]
			if o != "":
				_dev[o] = int(_dev.get(o, 0)) + int(p["development"])
	var dev := _dev
	var mine: int = dev.get(player, 0)
	var rank := 1
	for t in dev:
		if dev[t] > mine:
			rank += 1
	_text("text_score", str(mine))
	_text("text_score_rank", str(rank) + Army.ordinal(rank))          # "9th" como o EU4


# ------------------------------------------------------------------ minimapa
## Minimapa do EU4 (menubar.gui): minimap_bg (GFX_minimap_bg, em (−319, −221)) e minimap_pic (GFX_minimap,
## em (−276, −145), tamanho minimap_size 268 × 98), presos ao canto inferior direito da tela como o EU4 os
## põe. Clicar ou arrastar na imagem leva a câmera ao ponto; o retângulo mostra o que a câmera vê.
## APROXIMAÇÃO: o EU4 pinta por cima (motor) as terras do jogador, amigos e inimigos (MINIMAP_*_COLOR);
## aqui fica só a imagem do minimap.dds.
func _build_minimap() -> void:
	if not gui.sprites.has("GFX_minimap_bg") or not gui.sprites.has("GFX_minimap"):
		return
	var root := Control.new()
	root.name = "minimap_root"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	var bg := Eu4Gui.Icon.new()
	bg.set_sprite(gui, "GFX_minimap_bg")
	_corner(bg, Vector2(-319, -221))
	root.add_child(bg)
	var pic := _MinimapPic.new()
	pic.hud = self
	pic.set_sprite(gui, "GFX_minimap")
	pic.mouse_filter = Control.MOUSE_FILTER_STOP
	pic.tooltip_text = Loc.s("Minimapa: clique para ir ao lugar", "Minimap: click to go there")
	_corner(pic, Vector2(-276, -145))
	root.add_child(pic)
	_minimap = pic


func _corner(c: Control, pos: Vector2) -> void:
	var sz := c.size
	c.anchor_left = 1.0
	c.anchor_top = 1.0
	c.anchor_right = 1.0
	c.anchor_bottom = 1.0
	c.offset_left = pos.x
	c.offset_top = pos.y
	c.offset_right = pos.x + sz.x
	c.offset_bottom = pos.y + sz.y


func _process(_d: float) -> void:
	if _minimap and _minimap.is_visible_in_tree():
		_minimap.queue_redraw()


class _MinimapPic extends Eu4Gui.Icon:
	var hud: Eu4Hud
	var _drag := false

	func _gui_input(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
			_drag = e.pressed
			if e.pressed:
				_go(e.position)
			accept_event()
		elif e is InputEventMouseMotion and _drag:
			_go(e.position)
			accept_event()
		elif e is InputEventScreenTouch or e is InputEventScreenDrag:
			_go(e.position)
			accept_event()

	func _go(p: Vector2) -> void:
		hud.minimap_pressed.emit((p / size).clamp(Vector2.ZERO, Vector2.ONE))

	func _has_point(p: Vector2) -> bool:
		return Rect2(Vector2.ZERO, size).has_point(p)

	func _draw() -> void:
		if not hud.view_rect.is_valid():
			return
		var r: Rect2 = hud.view_rect.call()
		var a := (r.position * size).clamp(Vector2.ZERO, size)
		var b := ((r.position + r.size) * size).clamp(Vector2.ZERO, size)
		if b.x > a.x and b.y > a.y:
			draw_rect(Rect2(a, b - a), Color(1, 1, 1, 0.9), false, 1.0)
