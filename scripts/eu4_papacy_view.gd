class_name Eu4PapacyView
extends Control
## Tela "The Holy See" do EU4 (papacy_window de papacy.gui; print do usuário), aberta pelo botão redondo do papado.
## Mostra o que o `Papacy` calcula:
##  - Título PAPACY_THE_HOLY_SEE, desejo de reforma (reform_desire_value), influência papal (influence_value) e a
##    chance de ser o próximo controlador (chance_value), investir (invest_button), tesouro da cúria
##    (curia_treasury_value, tithe_state: quadro pelo dízimo anual nas faixas PAPAL_TITHE_YEARLY_LEVEL_1..4) e comprar
##    indulgência (buy_indulgence_button); para o Estado Papal, nomear cardeal leal (appoint_cardinal_button) e o concílio
##    ecumênico (ecumenical_council_button) no lugar desses dois.
##  - Escudo do controlador (controller_shield) e do alvo da cruzada (crusade_target_shield).
##  - Ações com influência na grade action_gridbox (papacy_action: GFX_papacy_action_strip, quadro = a ordem no arquivo).
##  - Bulas de ouro: PAPACY_GOLDEN_BULLS, a escolhida (picked_bull_label + picked_golden_bull_icon) ou o botão
##    pick_golden_bull_button que abre golden_bulls_window (bull_list de golden_bull_entry, custo do tesouro).
##  - Cardeais ativos (active_cardinal_list de cardinal_window: escudo, cardeais, influência, investido, chance),
##    ordenados pelos botões sort_*.
## Fundo: papacy_top_emperor_bg + papacy_bottom_bg sem concílio (como o print do usuário); com o Concílio de Trento
## aberto papacy_bottom_emperor_bg, council_of_trent_window e a lista active_cardinal_list_with_council; depois dele
## papacy_bottom_emperor_finished_bg, council_of_trent_finished_window e active_cardinal_list_with_finished_council.
##  - Concílio: harsh_button/concilatory_button escolhem a posição (países com cardeal), harsh/concilatory_cardinals
##    = cardeais de cada lado, harsh_list/concilatory_list com os escudos (council_support_window na grade de
##    council_of_trent_side_list), harsh_concessions/concilatory_concessions com council_concession_left/right (ícone
##    GFX_<n>_concession_<lado>, brilho `selected` na escolhida; clicar = o controlador decide a concessão);
##    terminado, picked_concessions com council_concession_picked.

signal country_requested(tag: String)
signal message(text: String)

const HIDE := ["papacy_top_bg", "TableHeaderText", "diplomatic_actions_icon"]
## Partes que mudam com o Concílio de Trento: [sem concílio, aberto, terminado].
const COUNCIL_PARTS := [["papacy_bottom_bg", "active_cardinal_list"],
		["papacy_bottom_emperor_bg", "council_of_trent_window", "active_cardinal_list_with_council"],
		["papacy_bottom_emperor_finished_bg", "council_of_trent_finished_window", "active_cardinal_list_with_finished_council"]]

var gui: Eu4Gui
var map: MapView
var papacy: Papacy
var player := ""
var fmt_mods: Callable
var _root: Control
var _bulls: Control
var _dyn: Array = []
var _sort := "chance"


func setup(g: Eu4Gui, m: MapView, p: Papacy) -> bool:
	gui = g
	map = m
	papacy = p
	if gui.find_window("papacy_window").is_empty():
		return false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root = gui.build("papacy_window")
	if _root == null:
		return false
	_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	add_child(_root)
	for n in HIDE:
		var c := _n(n)
		if c:
			c.hide()
	_bulls = _n("golden_bulls_window")
	if _bulls:
		_bulls.hide()
	_btn("close_button", func(): close())
	_btn("controller_shield", func(): if papacy.controller != "": country_requested.emit(papacy.controller))
	_btn("crusade_target_shield", func(): if papacy.crusade_target != "": country_requested.emit(papacy.crusade_target))
	_btn("invest_button", func(): _do(papacy.why_not_invest(player), func(): papacy.invest(player)))
	_btn("buy_indulgence_button", func(): _do(papacy.why_not_indulgence(player), func(): papacy.buy_indulgence(player)))
	_btn("appoint_cardinal_button", func(): _do(papacy.why_not_appoint(player), func(): papacy.appoint_cardinal(player)))
	_btn("ecumenical_council_button", func(): _do(papacy.why_not_council(player), func(): papacy.call_council(player)))
	_btn("harsh_button", func(): _do(papacy.why_not_position(player, "harsh"), func(): papacy.set_position(player, "harsh")))
	_btn("concilatory_button", func(): _do(papacy.why_not_position(player, "concilatory"), func(): papacy.set_position(player, "concilatory")))
	_btn("pick_golden_bull_button", func():
		if _bulls:
			_bulls.visible = not _bulls.visible
			refresh())
	for s in ["loyalty", "amount", "influence", "invested", "chance"]:
		var key: String = s
		_btn("sort_" + s, func():
			_sort = key
			refresh())
	papacy.changed.connect(func():
		if visible:
			refresh())
	hide()
	return true


func _do(why: String, f: Callable) -> void:
	if why != "":
		message.emit(why)
		return
	f.call()
	refresh()


func _n(n: String) -> Control:
	return _root.find_child(n, true, false) as Control


func _btn(n: String, f: Callable) -> void:
	var b := _n(n) as BaseButton
	if b:
		b.pressed.connect(f)


func _txt(root: Control, n: String, t: String, tip := "", col := Color(0, 0, 0, 0)) -> void:
	var c := root.find_child(n, true, false) as Control
	if c is Label:
		(c as Label).text = t
		Eu4Gui.fit_label(c as Label)
		if col.a > 0.0:
			(c as Label).add_theme_color_override("font_color", col)
	if c and tip != "":
		c.tooltip_text = tip
		c.mouse_filter = Control.MOUSE_FILTER_PASS


func _flag(t: String) -> Texture2D:
	var ft := map.flag_texture(t)
	var img := ft.get_image() if ft else null
	return ImageTexture.create_from_image(img) if img else null


func _shield(b: Control, t: String) -> void:
	if b == null:
		return
	b.visible = t != ""
	if t != "" and b.has_method("set_flag"):
		b.set_flag(_flag(t))
	b.tooltip_text = map.country_name(t) if t != "" else ""


static func _dec(v: float, n := 2) -> String:
	return (("%." + str(n) + "f") % v).replace(".", Loc.dec)


func open() -> void:
	show()
	refresh()


func close() -> void:
	if _bulls:
		_bulls.hide()
	hide()


## Posição de uma gridBoxType do .gui: [posição, tamanho do slot, slots por linha].
func _grid(name: String) -> Array:
	var found := _find_grid(gui.find_window("papacy_window"), name)
	if found.is_empty():
		return [Vector2.ZERO, Vector2(40, 40), 1]
	var ss: Variant = Eu4Gui._val(found, "slotsize", [])
	var sz := Vector2(40, 40)
	if ss is Array:
		sz = Vector2(float(Eu4Gui._val(ss, "width", "40")), float(Eu4Gui._val(ss, "height", "40")))
	return [Eu4Gui._vec(found, "position"), sz, int(str(Eu4Gui._val(found, "max_slots_horizontal", "1")))]


func _find_grid(items: Array, name: String) -> Array:
	for kv in items:
		if kv[1] is Array:
			if str(kv[0]).to_lower() == "gridboxtype" and str(Eu4Gui._val(kv[1], "name", "")) == name:
				return kv[1]
			var r := _find_grid(kv[1], name)
			if not r.is_empty():
				return r
	return []


func refresh() -> void:
	if not visible:
		return
	_root.position = size * 0.5 + Vector2(-274, -346)
	for c in _dyn:
		if is_instance_valid(c):
			c.queue_free()
	_dyn.clear()
	var pap := player == papacy.papal_tag
	_txt(_root, "papacy_label", Loc.t("PAPACY_THE_HOLY_SEE", "A Santa Sé"))
	var rd := papacy.reform_desire * 100.0
	_txt(_root, "reform_desire_value", _dec(rd, 1) + "%", Loc.s("Desejo de reforma", "Reform desire"),
			Eu4Gui.TEXT_RED if rd >= 100.0 else Color(0, 0, 0, 0))
	# influência e chance (não no Estado Papal)
	var inf := papacy.influence_of(player)
	_txt(_root, "influence_value", _dec(inf), Loc.s("Influência papal: %s (+%s por ano)", "Papal influence: %s (+%s per year)")
			% [_dec(inf), _dec(papacy.yearly_influence(player))])
	var ch := papacy.chance(player) * 100.0
	_txt(_root, "chance_value", _dec(ch, 0) + "%", Loc.clean(Loc.f("CARDINAL_TOOLTIP_CHANCE",
			{"COUNTRY": map.country_name(player), "AMOUNT": _dec(ch, 1) + "%"}, "")), Eu4Gui.TEXT_GREEN)
	for n in ["invest_button", "buy_indulgence_button"]:
		var b := _n(n) as BaseButton
		if b:
			b.visible = not pap
	for n in ["appoint_cardinal_button", "ecumenical_council_button"]:
		var b := _n(n) as BaseButton
		if b:
			b.visible = pap
	_tip_btn("invest_button", papacy.why_not_invest(player), Loc.s("Investir %d de influência papal (+10 investido)",
			"Invest %d papal influence (+10 invested)") % ceili(papacy.invest_cost(player)))
	_tip_btn("buy_indulgence_button", papacy.why_not_indulgence(player), Loc.clean(Loc.f("CURIA_BUY_INDULGENCE",
			{"COST": str(roundi(papacy.indulgence_cost(player))), "TREASURY": str(roundi(papacy.indulgence_cost(player) * 0.5)),
			"INFLUENCE": "1"}, "Comprar indulgência: %d ducados" % roundi(papacy.indulgence_cost(player)))))
	_tip_btn("appoint_cardinal_button", papacy.why_not_appoint(player), Loc.s("Nomear cardeal leal: %d ducados",
			"Appoint loyalist cardinal: %d ducats") % roundi(papacy.appoint_cost(player)))
	_tip_btn("ecumenical_council_button", papacy.why_not_council(player), Loc.s("Concílio ecumênico: %d ducados",
			"Ecumenical council: %d ducats") % roundi(papacy.council_cost(player)))
	# tesouro da cúria e o nível do dízimo anual
	var yearly := 0.0
	for t in map.countries:
		if papacy.is_catholic(t) and map.owns_any(t):
			yearly += papacy.tithe(t) * 12.0
	_txt(_root, "curia_treasury_value", _dec(papacy.curia_treasury), Loc.clean(Loc.f("CURIA_TREASURY",
			{"VALUE": _dec(papacy.curia_treasury)}, "Tesouro da cúria: %s" % _dec(papacy.curia_treasury))))
	var ts := _n("tithe_state")
	if ts and ts.has_method("set_frame"):
		var lv := 0
		for i in range(1, 5):
			if yearly >= float(Eu4Data.define("NReligion", "PAPAL_TITHE_YEARLY_LEVEL_%d" % i, 0)):
				lv = i
		ts.set_frame(lv)
		ts.tooltip_text = Loc.s("Dízimo anual: %s", "Yearly tithe: %s") % _dec(yearly)
		ts.mouse_filter = Control.MOUSE_FILTER_PASS
	_shield(_n("controller_shield"), papacy.controller)
	var cs := _n("controller_shield")
	if cs:
		cs.tooltip_text = Loc.clean(Loc.f("CURIACONTROLLEROTHER_LOG", {"CONTROLLER": map.country_name(papacy.controller)}, ""))
	_shield(_n("crusade_target_shield"), papacy.crusade_target)
	_fill_actions()
	_fill_bull()
	var stage := 1 if papacy.council_active else (2 if papacy.council_finished else 0)
	for i in COUNCIL_PARTS.size():
		for n in COUNCIL_PARTS[i]:
			var c := _n(n)
			if c:
				c.visible = i == stage
	_fill_council(stage)
	_fill_cardinals(COUNCIL_PARTS[stage][COUNCIL_PARTS[stage].size() - 1])


func _tip_btn(n: String, why: String, tip: String) -> void:
	var b := _n(n) as BaseButton
	if b == null:
		return
	Eu4Gui.set_enabled(b, why == "")
	b.tooltip_text = tip + ("" if why == "" else "\n" + why)


func _fill_actions() -> void:
	var g := _grid("action_gridbox")
	var acts := papacy.actions()
	for i in acts.size():
		var c := gui.build("papacy_action")
		if c == null:
			return
		c.set_anchors_preset(Control.PRESET_TOP_LEFT)
		var per: int = maxi(1, int(g[2]))
		c.position = (g[0] as Vector2) + Vector2((i % per) * (g[1] as Vector2).x, (i / per) * (g[1] as Vector2).y)
		_root.add_child(c)
		_dyn.append(c)
		var id: String = acts[i][0]
		var b := c.find_child("action_button", true, false) as BaseButton
		if b == null:
			continue
		if b.has_method("set_frame"):
			b.set_frame(i)
		var why := papacy.why_not_action(player, id)
		c.visible = papacy.visible(player, id)
		Eu4Gui.set_enabled(b, why == "")
		var ef = papacy._field(acts[i][1], "effect")
		var desc := ""
		if ef is Array and papacy.effects:
			desc = "\n".join(papacy.effects.describe(ef, player))
		b.tooltip_text = Loc.t(id, id) + "\n" + Loc.s("Custo: %d de influência papal", "Cost: %d papal influence") \
				% int(papacy.action_cost(id)) + ("\n" + desc if desc != "" else "") + ("" if why == "" else "\n" + why)
		b.pressed.connect(func(): _do(papacy.why_not_action(player, id), func(): papacy.act(player, id)))


func _fill_bull() -> void:
	var ab := papacy.active_bull
	var pick := _n("pick_golden_bull_button") as BaseButton
	var icon := _n("picked_golden_bull_icon")
	_txt(_root, "golden_bulls_label", Loc.t("PAPACY_GOLDEN_BULLS", "Bulas de ouro"))
	_txt(_root, "picked_bull_label", Loc.t(ab, ab) if ab != "" else "")
	if icon:
		icon.visible = ab != ""
		if ab != "" and icon is Eu4Gui.Icon:
			(icon as Eu4Gui.Icon).set_sprite(gui, "GFX_" + ab)
			icon.tooltip_text = _bull_tip(ab)
			icon.mouse_filter = Control.MOUSE_FILTER_PASS
	if pick:
		pick.visible = ab == ""
		Eu4Gui.set_enabled(pick, player == papacy.controller)
		pick.tooltip_text = Loc.t("PAPACY_PICK_GOLDEN_BULL", "Escolher bula de ouro") \
				+ ("" if player == papacy.controller else "\n" + Loc.clean(Loc.t("CURIA_TREASURY_NOT_CURIA_CONTROLLER", "")))
	if _bulls == null or not _bulls.visible or ab != "":
		if _bulls:
			_bulls.hide()
		return
	_txt(_bulls, "pcikbull_label", Loc.t("PAPACY_PICK_GOLDEN_BULL", "Escolher bula de ouro"))
	_txt(_bulls, "bullcost_label", Loc.t("PAPACY_COST", "Custo"))
	_txt(_bulls, "bull_cost", str(roundi(papacy.bull_cost(player))))
	var lst := _bulls.find_child("bull_list", true, false) as Control
	var ids := papacy.bulls().keys()
	var rows := gui.fill_list(lst, "golden_bull_entry", ids.size()) if lst else []
	for i in rows.size():
		var id: String = ids[i]
		_txt(rows[i], "bull_name", Loc.t(id, id))
		var b := rows[i].find_child("bull_button", true, false) as BaseButton
		if b == null:
			continue
		if b is Eu4Gui.Button2:
			(b as Eu4Gui.Button2).sprite = "GFX_" + id
			(b as Eu4Gui.Button2).set_frame(0)
		var why := papacy.why_not_bull(player, id)
		Eu4Gui.set_enabled(b, why == "")
		b.tooltip_text = _bull_tip(id) + ("" if why == "" else "\n" + why)
		b.pressed.connect(func():
			_do(papacy.why_not_bull(player, id), func():
				papacy.pick_bull(player, id)
				_bulls.hide()))


func _bull_tip(id: String) -> String:
	var m: Dictionary = papacy.bulls().get(id, {}).get("modifier", {})
	return Loc.t(id, id) + ("\n" + str(fmt_mods.call(m)) if fmt_mods.is_valid() and not m.is_empty() else "")


func _fill_council(stage: int) -> void:
	if stage == 0:
		return
	var win := _n("council_of_trent_window" if stage == 1 else "council_of_trent_finished_window")
	if win == null:
		return
	_txt(win, "council_title", Loc.t("COUNCIL_OF_TRENT", "Concílio de Trento"))
	if stage == 2:
		# picked_concessions é horizontal no .gui (horizontal = 1): os itens lado a lado, espaço 2
		var lst := win.find_child("picked_concessions", true, false) as Control
		if lst == null:
			return
		gui.fill_list(lst, "", 0)
		var x := 0.0
		for c in papacy.concessions:
			var row := gui.build("council_concession_picked")
			if row == null:
				break
			row.set_anchors_preset(Control.PRESET_TOP_LEFT)
			row.position = lst.position + Vector2(x, 0)
			win.add_child(row)
			_dyn.append(row)
			_concession_icon(row, str(c), str(papacy.concessions[c]))
			x += maxf(row.size.x, row.custom_minimum_size.x) + 2.0
		return
	for side in ["harsh", "concilatory"]:
		_txt(win, side + "_title", Loc.t("PAPACY_HARSH" if side == "harsh" else "PAPACY_CONCILATORY", side))
		_txt(win, side + "_cardinals", str(papacy.side_cardinals(side)))
		var b := win.find_child(side + "_button", true, false) as BaseButton
		if b:
			var why := papacy.why_not_position(player, side)
			Eu4Gui.set_enabled(b, why == "")
			var mods: Dictionary = papacy._positions.get(side, {})
			b.tooltip_text = Loc.t("PAPACY_HARSH" if side == "harsh" else "PAPACY_CONCILATORY", side) \
					+ ("\n" + str(fmt_mods.call(mods)) if fmt_mods.is_valid() else "") + ("" if why == "" else "\n" + why)
		# escudos dos países do lado
		var holder := win.find_child(side + "_list", true, false) as Control
		if holder:
			var tags := []
			for t in papacy.council_pos:
				if papacy.council_pos[t] == side and map.owns_any(t):
					tags.append(t)
			for i in tags.size():
				var c := gui.build("council_support_window")
				if c == null:
					break
				c.set_anchors_preset(Control.PRESET_TOP_LEFT)
				c.position = holder.position + Vector2((i % 4) * 34, (i / 4) * 34)
				win.add_child(c)
				_dyn.append(c)
				_shield(c.find_child("shield", true, false) as Control, tags[i])
		# concessões
		var cl := win.find_child(side + "_concessions", true, false) as Control
		var order := papacy.concession_order()
		var rows := gui.fill_list(cl, "council_concession_left" if side == "harsh" else "council_concession_right", order.size()) if cl else []
		for i in rows.size():
			var c: String = order[i]
			_concession_icon(rows[i], c, side)
			var sel := rows[i].find_child("selected", true, false) as Control
			if sel:
				sel.visible = str(papacy.concessions.get(c, "")) == side
			var ab := rows[i].find_child("action_button", true, false) as BaseButton
			if ab:
				var why := papacy.why_not_concession(player, c, side)
				var mods := papacy.concession_mods(c, side)
				ab.tooltip_text = Loc.t(c, c) + "\n" + Loc.s("Custo: %d do tesouro da cúria", "Cost: %d from the Curia treasury") \
						% roundi(papacy.concession_cost(side)) + ("\n" + str(fmt_mods.call(mods)) if fmt_mods.is_valid() else "") \
						+ ("" if why == "" else "\n" + why)
				var cc := c
				var sd: String = side
				ab.pressed.connect(func(): _do(papacy.why_not_concession(player, cc, sd), func(): papacy.pick_concession(player, cc, sd)))


func _concession_icon(row: Control, c: String, side: String) -> void:
	var spr := "GFX_%s_%s" % [c, side]
	var ab := row.find_child("action_button", true, false)
	if ab is Eu4Gui.Button2:
		(ab as Eu4Gui.Button2).sprite = spr
		(ab as Eu4Gui.Button2).set_frame(0)
	var si := row.find_child("selected_icon", true, false)
	if si is Eu4Gui.Icon:
		(si as Eu4Gui.Icon).set_sprite(gui, spr)
	elif si:
		(si as Control).hide()


func _fill_cardinals(list_name := "active_cardinal_list") -> void:
	_txt(_root, "active_label", Loc.t("PAPACY_ACTIVE_CARDINALS", "Cardeais ativos"))
	var tags := []
	for pid in papacy.cardinals:
		var o: String = map.provinces[int(pid)]["owner"]
		if not (o in tags):
			tags.append(o)
	for t in papacy.invested:
		if not (t in tags) and map.owns_any(t):
			tags.append(t)
	var keyf := func(t: String) -> float:
		match _sort:
			"amount":
				return float(papacy.cardinals_of(t))
			"influence":
				return papacy.influence_of(t)
			"invested":
				return papacy.invested_of(t)
			"loyalty":
				return -float(tags.find(t))
		return papacy.chance(t) * 1000.0 + papacy.invested_of(t)
	tags.sort_custom(func(a, b): return keyf.call(a) > keyf.call(b))
	var lst := _n(list_name)
	if lst == null:
		return
	var rows := gui.fill_list(lst, "cardinal_window", tags.size())
	for i in rows.size():
		var t: String = tags[i]
		var r: Control = rows[i]
		var sh := r.find_child("cardinal_vote_shield", true, false) as BaseButton
		_shield(sh, t)
		if sh:
			sh.pressed.connect(func(): country_requested.emit(t))
		_txt(r, "number_of_cardinals", str(papacy.cardinals_of(t)), Loc.clean(Loc.f("CARDINAL_TOOLTIP_AMOUNT",
				{"COUNTRY": map.country_name(t), "AMOUNT": str(papacy.cardinals_of(t))}, "")))
		_txt(r, "influence", _dec(papacy.influence_of(t), 3), Loc.clean(Loc.f("CARDINAL_TOOLTIP_PAPAL",
				{"COUNTRY": map.country_name(t), "AMOUNT": _dec(papacy.influence_of(t))}, "")))
		_txt(r, "invested", str(roundi(papacy.invested_of(t))), Loc.clean(Loc.f("CARDINAL_TOOLTIP_INVESTED",
				{"COUNTRY": map.country_name(t), "AMOUNT": str(roundi(papacy.invested_of(t)))}, "")))
		var ch := papacy.chance(t) * 100.0
		_txt(r, "chance_of_pope", _dec(ch, 1) + "%", Loc.clean(Loc.f("CARDINAL_TOOLTIP_CHANCE",
				{"COUNTRY": map.country_name(t), "AMOUNT": _dec(ch, 1) + "%"}, "")), Eu4Gui.TEXT_GREEN)
