class_name Eu4MilitaryTab
extends RefCounted
## Aba "Militar" da tela do país (countrymilitaryview.gui, aba tab_military), como no EU4:
##  - unidades de terra (infantaria/cavalaria/artilharia): unidade atual (a melhor liberada,
##    `Army.units`), custo (INFANTRY/CAVALRY/ARTILLERY_COST × (1 + <tipo>_cost)), habilidade de
##    combate (<tipo>_power), modificadores de fogo e choque das tecnologias (<tipo>_fire/_shock,
##    `Combat.tech_value`) e quantos regimentos o país tem;
##  - navios (pesados/leves/galés/transportes): unidade atual, custo (HEAVY_SHIP/LIGHT_SHIP/
##    GALLEY/TRANSPORT_COST), canhões e casco da unidade; a frota ainda não existe (0 navios);
##  - à esquerda: táticas militares ((0,5 + Σ military_tactics) × disciplina), disciplina,
##    defesa dos fortes (defensiveness), proporção de cavalaria (cav_to_inf_ratio dos base_values
##    + efeitos), largura de combate (`Combat.width`), capacidade de cerco (siege_ability),
##    moral terrestre (`Army.max_morale`), limite de força (regimentos / limite);
##  - fortes ativos (N/N: o jogo ainda não desativa fortes).
## O que o jogo ainda não tem (generais, almirantes, exploradores, tradição militar e naval,
## frota, desativar fortes, manutenção automática, escolher a unidade preferida, doutrina naval,
## profissionalismo) fica apagado ou "—".

## Táticas militares sem tecnologia: 0,5 (regra do motor do EU4, não está nos arquivos — APROXIMAÇÃO
## pelo valor que o EU4 mostra no nível 0; as tecnologias mil 4+ e as ideias somam a isso).
const BASE_TACTICS := 0.5
const LAND :=["infantry", "cavalry", "artillery"]
const SHIPS := ["heavy_ship", "light_ship", "galley", "transport"]
const SHIP_COST_KEYS := {"heavy_ship": ["HEAVY_SHIP_COST", 50.0], "light_ship": ["LIGHT_SHIP_COST", 20.0],
		"galley": ["GALLEY_COST", 10.0], "transport": ["TRANSPORT_COST", 12.0]}
## Dicas do EU4 pelo hint_tag de cada elemento (HINT_<X>_TITLE + HINT_<X>_TEXT).
const HINTS := {"icon_cost": "UNITBASECOST", "icon_power": "COMBATPOWER", "icon_fire_mod": "FIREMOD",
		"icon_shock_mod": "SHOCKMOD", "icon_cost_naval": "UNITBASECOST", "icon_power_naval": "COMBATPOWER",
		"icon_cannons": "CANNONS", "icon_hullsize": "HULLSIZE", "unit_type_infantry": "INFANTRY",
		"unit_type_cavalry": "CAVALRY", "unit_type_artillery": "ARTILLERY", "unit_type_bigship": "HEAVYSHIPS",
		"unit_type_smallship": "LIGHTSHIPS", "unit_type_galley": "GALLEYS", "unit_type_transport": "TRANSPORTS",
		"icon_military_tactics": "MILTAC", "discipline_icon": "DISCIPLINE", "defensiveness_icon": "FORTDEFENSE",
		"siegeability_icon": "LEADERSIEGE", "combat_width_icon": "COMBATWIDTH"}
## Quadro do GFX_unit_types_strip_mil_view de cada ícone de tipo (ordem da tira do EU4).
const TYPE_FRAMES := {"unit_type_infantry": 0, "unit_type_cavalry": 1, "unit_type_artillery": 2,
		"unit_type_bigship": 3, "unit_type_smallship": 4, "unit_type_galley": 5, "unit_type_transport": 6}
## Botões de coisas que o jogo ainda não tem: apagados (cinza), com a dica.
const TODO_BUTTONS := ["button_makeconsortgeneral",
		"slacken_button", "automatic_full_maintenance_checkbox"]
const HIDE := ["CoCbackground", "naval_doctrine_button", "army_professionalism", "button_makeconsortgeneral"]

var view: Eu4CountryView
var root: Control
var combat: Combat                  # main.gd define (tecnologia militar, largura de combate)
var siege: Siege                    # main.gd define (fortes)


func setup(v: Eu4CountryView) -> bool:
	view = v
	root = v._open("countrymilitaryview")
	if root == null:
		return false
	for n in HIDE:
		Eu4CountryView._hide(root, n)
	for n in HINTS:
		var c := root.find_child(n, true, false) as Control
		if c:
			c.tooltip_text = _hint(HINTS[n])
			c.mouse_filter = Control.MOUSE_FILTER_PASS
	for n in TYPE_FRAMES:
		var ic := root.find_child(n, true, false) as Eu4Gui.Icon
		if ic:
			ic.set_frame(TYPE_FRAMES[n])
	var todo := Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	for n in TODO_BUTTONS:
		var b := root.find_child(n, true, false) as BaseButton
		if b:
			Eu4Gui.set_enabled(b, false)
			var h := _hint("EXPCONQ" if n in ["button_recruit_conquistador", "button_recruit_explorer"] else "LEADERS")
			b.tooltip_text = (h + "\n" if n.begins_with("button_") and h != "" else "") + todo
	var rc := root.find_child("button_recruit_conquistador", true, false) as BaseButton
	if rc:
		rc.pressed.connect(func():
			if view.leaders and view.leaders.recruit_conquistador(view.player) >= 0:
				view.refresh())
	var ra := root.find_child("button_recruit_admiral", true, false) as BaseButton
	if ra:
		ra.pressed.connect(func():
			if view.leaders and view.leaders.recruit_admiral(view.player) >= 0:
				view.refresh())
	var re := root.find_child("button_recruit_explorer", true, false) as BaseButton
	if re:
		re.pressed.connect(func():
			if view.leaders and view.leaders.recruit_explorer(view.player) >= 0:
				view.refresh())
	var rg := root.find_child("button_recruit_general", true, false) as BaseButton
	if rg:
		rg.pressed.connect(func():
			if view.leaders and view.leaders.recruit(view.player) >= 0:
				view.refresh())
	for mo in [["mothball_all", true], ["activate_all", false]]:
		var fb := root.find_child(mo[0], true, false) as BaseButton
		if fb:
			fb.pressed.connect(func():
				if siege and siege.set_all_mothballed(view.player, mo[1]) > 0:
					view.refresh())
	for who in ["ruler", "heir"]:
		var mb := root.find_child("button_make%sgeneral" % who, true, false) as BaseButton
		if mb:
			mb.pressed.connect(func():
				if view.leaders and view.leaders.make_ruler_general(view.player, who) >= 0:
					view.refresh())
	view._txt(root, "automatic_full_maintenance_label", Loc.t("AUTOMATIC_MAINTENANCE",
			"Aumentar a manutenção sozinho durante a guerra"))
	if not Loc.active():
		view._txt(root, "window_title", "Militar")
		view._txt(root, "naval_unit_types_label", "Unidades navais")
	return true


## HINT_<X>_TITLE + texto, sem os códigos de cor (vazio sem a localização do EU4).
static func _hint(x: String) -> String:
	var t := Loc.t("HINT_%s_TITLE" % x)
	var d := Loc.t("HINT_%s_TEXT" % x)
	return (t + ("\n" + d if d != "" else "")).strip_edges()


static func _dec(x: float, n := 2) -> String:
	return (("%." + str(n) + "f") % x).replace(".", Loc.dec)


static func _pct(x: float, signed := false) -> String:
	return ("%s%.1f%%" % ["+" if signed and x > 0.0 else "", x * 100.0]).replace(".", Loc.dec)


func _mod(tag: String, k: String) -> float:
	return view.power.modifier(tag, k) if view.power else 0.0


func _tech(tag: String, k: String) -> float:
	return combat.tech_value(tag, k) if combat else 0.0


func fill(tag: String) -> void:
	var map := view.map
	var ar := view.army
	var units: Dictionary = ar.units(tag) if ar else TechWindow.current_units(map, tag, view.power)
	var counts := {}
	if ar:
		for a in ar.armies_of(tag):
			for r in a["regs"]:
				counts[r["type"]] = int(counts.get(r["type"], 0)) + 1
	var tg := str(map.countries[tag].get("tech_group", ""))
	view._txt(root, "unit_types_label", Loc.t(tg, Eu4Importer.pretty_key(tg)) if tg != "" else "")
	# terra
	for t in LAND:
		var u: Dictionary = units.get(t, {})
		var b := root.find_child(t + "_type_button", true, false) as BaseButton
		if b:
			view._set_button_text(b, str(u.get("name", "—")))
			b.disabled = true               # escolher a unidade preferida ainda não existe (sem acinzentar)
			b.tooltip_text = _hint("PREFERREDUNIT") + "\n" + Loc.s("Usa sempre a melhor unidade liberada (escolher ainda não existe neste jogo)",
					"Always uses the best unlocked unit (choosing is not in this game yet)")
		var cost := ar.reg_cost(tag, t) if ar else 0.0
		view._txt(root, t + "_cost", _dec(cost, 1))
		view._txt(root, t + "_power", _pct(_mod(tag, t + "_power"), true))
		view._txt(root, t + "_fire", _dec(_tech(tag, t + "_fire")))
		view._txt(root, t + "_shock", _dec(_tech(tag, t + "_shock")))
		view._txt(root, t + "_count", str(int(counts.get(t, 0))))
	# navios (a frota ainda não existe)
	for i in SHIPS.size():
		var t: String = SHIPS[i]
		var n := "ship%d" % (i + 1)
		var u: Dictionary = units.get(t, {})
		view._txt(root, n + "_type_label", str(u.get("name", "—")))
		var ck: Array = SHIP_COST_KEYS[t]
		var cost := float(Eu4Data.define("NMilitary", ck[0], ck[1])) * maxf(0.0, 1.0 + _mod(tag, t + "_cost"))
		view._txt(root, n + "_cost", _dec(cost, 1))
		view._txt(root, n + "_power", _pct(_mod(tag, t + "_power"), true))
		view._txt(root, n + "_fire", str(int(u.get("base_cannons", 0))) if not u.is_empty() else "—")
		view._txt(root, n + "_shock", str(int(u.get("hull_size", 0))) if not u.is_empty() else "—")
		var nv: Navy = view.navy
		view._txt(root, n + "_count", str(nv.count_type(tag, t)) if nv else "0")
	# atributos à esquerda
	var disc := 1.0 + _mod(tag, "discipline")
	var tac := (BASE_TACTICS + _tech(tag, "military_tactics") + _mod(tag, "military_tactics")) * disc
	view._txt(root, "military_tactics_value", _dec(tac), Loc.t("MILITARY_TACTICS", "Táticas militares"))
	view._txt(root, "discipline_value", _pct(disc), Loc.t("DISCIPLINE", "Disciplina"))
	view._txt(root, "defensiveness_value", _pct(_mod(tag, "defensiveness")), Loc.t("MIL_DEFENSIVENESS", "Defesa"))
	var bv: Dictionary = map.trade_rules.get("base_values", {})
	var cav := float(bv.get("cav_to_inf_ratio", 0.5)) + _mod(tag, "cav_to_inf_ratio")
	view._txt(root, "cavalry_ratio_label", _pct(cav), Loc.t("MODIFIER_CAV_TO_INF_RATIO", "Proporção de cavalaria"))
	view._txt(root, "combat_width_value", str(combat.width(tag)) if combat else "—", Loc.t("HINT_COMBATWIDTH_TITLE", "Largura de combate"))
	view._txt(root, "siegeability_value", _pct(_mod(tag, "siege_ability")), Loc.t("MIL_SIEGEABILITY", "Capacidade de cerco"))
	var nyet := Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	var tr: Tradition = view.tradition
	if tr:
		view._txt(root, "army_tradition_value", Tradition.fmt(tr.of(tag)), tr.tooltip(tag, false, view.fmt_mods))
		view._txt(root, "navy_tradition_value", Tradition.fmt(tr.navy_of(tag)), tr.tooltip(tag, true, view.fmt_mods))
	else:
		view._txt(root, "army_tradition_value", "—", Loc.t("ARMY_TRADITION", "Tradição militar") + "\n" + nyet)
	if ar:
		view._txt(root, "land_morale_value", _dec(ar.max_morale(tag)), Loc.t("LEDGER_LAND_MORALE", "Moral terrestre"))
		view._txt(root, "land_support_limit_value", "%d/%d" % [ar.regiments(tag), roundi(ar.force_limit(tag))],
				Loc.t("MVIEW_MAXIMUM", "Limite de força"))
	for n in (["navy_tradition_value"] if tr == null else []) + ["naval_morale_value", "naval_support_limit_value", "ship_durability_value",
			"naval_engagement_value"]:
		view._txt(root, n, "—", nyet)
	# fortes ativos/total; desativar/ativar todos (só o jogador)
	var fc: Array = siege.fort_counts(tag) if siege else [0, 0]
	view._txt(root, "mothball_label", "%d/%d" % [int(fc[0]), int(fc[1])])
	for mo in [["mothball_all", int(fc[0]) > 0], ["activate_all", int(fc[0]) < int(fc[1])]]:
		var fb := root.find_child(mo[0], true, false) as BaseButton
		if fb:
			Eu4Gui.set_enabled(fb, siege != null and tag == view.player and mo[1])
			fb.tooltip_text = Loc.t(str(mo[0]).to_upper(), "")
	_fill_leaders(tag)


## Generais (`Leaders`): botão de recrutar (só o jogador), contagem e a leaderlist com
## leader_list_entry: tipo (GFX_leader_types quadro 0 = general), nome, exército ou "Sem exército",
## pontos fogo/choque/manobra/cerco (GFX_stars_small, quadro = pontos) e dispensar. Almirantes: 0.
func _fill_leaders(tag: String) -> void:
	var ld: Leaders = view.leaders
	var list: Array = ld.of(tag) if ld else []
	view._txt(root, "army_label", str(list.size()), Loc.s("Generais (%d grátis)", "Generals (%d free)") % (ld.free_pool(tag) if ld else 0))
	view._txt(root, "navy_label", "0")
	if view.navy:
		view._txt(root, "naval_forcelimit_value", "%d/%d" % [view.navy.ships(tag), roundi(view.navy.force_limit(tag))],
				Loc.t("NAVAL_FORCELIMIT", "Limite de força naval"))
	var rg := root.find_child("button_recruit_general", true, false) as BaseButton
	if rg:
		var why := ld.why_not_recruit(tag) if ld and tag == view.player else Loc.s("Só no seu país", "Only for your country")
		Eu4Gui.set_enabled(rg, ld != null and why == "")
		var tip := Loc.rich("RECRUIT_GENERAL_IRO", {"COST": str(ld.cost(tag) if ld else 50)},
				"Recrutar general: $COST$ pontos militares") + Loc.t("RECRUIT_GENERAL_DRO", "")
		if ld and ld.upkeep(tag) >= 0.0 and list.size() >= ld.free_pool(tag):
			tip += "
" + Loc.s("Além dos %d grátis, cada líder custa %d ponto mil por mês",
					"Beyond the %d free ones, each leader costs %d mil power per month") % [ld.free_pool(tag),
					int(Eu4Data.define("NMilitary", "LEADER_MAINTENANCE_COST", 1))]
		_fill_ruler_buttons(tag)
		var rc := root.find_child("button_recruit_conquistador", true, false) as BaseButton
		if rc:
			var whyc := ld.why_not_recruit_conquistador(tag) if ld and tag == view.player \
					else Loc.s("Só no seu país", "Only for your country")
			Eu4Gui.set_enabled(rc, ld != null and whyc == "")
			rc.tooltip_text = Loc.rich("RECRUIT_CONQUISTADOR_IRO", {"COST": str(ld.conquistador_cost(tag) if ld else 50)},
					"Recrutar conquistador: $COST$ pontos militares") + Loc.t("RECRUIT_CONQUISTADOR_DRO", "") \
					+ ("\n" + whyc if whyc != "" else "")
		var ra := root.find_child("button_recruit_admiral", true, false) as BaseButton
		if ra:
			var whya := ld.why_not_recruit_admiral(tag) if ld and tag == view.player else Loc.s("Só no seu país", "Only for your country")
			Eu4Gui.set_enabled(ra, ld != null and whya == "")
			ra.tooltip_text = Loc.rich("RECRUIT_ADMIRAL_IRO", {"COST": str(ld.admiral_cost(tag) if ld else 50)},
					"Recrutar almirante: $COST$ pontos diplomáticos") + Loc.t("RECRUIT_ADMIRAL_DRO", "") + ("\n" + whya if whya != "" else "")
		var re := root.find_child("button_recruit_explorer", true, false) as BaseButton
		if re:
			var whye := ld.why_not_recruit_explorer(tag) if ld and tag == view.player \
					else Loc.s("Só no seu país", "Only for your country")
			Eu4Gui.set_enabled(re, ld != null and whye == "")
			re.tooltip_text = Loc.rich("RECRUIT_EXPLORER_IRO", {"COST": str(ld.explorer_cost(tag) if ld else 50)},
					"Recrutar explorador: $COST$ pontos diplomáticos") + Loc.t("RECRUIT_EXPLORER_DRO", "") \
					+ ("\n" + whye if whye != "" else "")
		rg.tooltip_text = tip + ("
" + why if why != "" else "")
	var ll := root.find_child("leaderlist", true, false) as Control
	if ll == null:
		return
	var rows := view.gui.fill_list(ll, "leader_list_entry", list.size())
	for i in rows.size():
		var l: Dictionary = list[i]
		var row: Control = rows[i]
		var ty := row.find_child("leader_types", true, false) as Eu4Gui.Button2
		if ty:
			ty.set_frame(Leaders.type_frame(l))
			ty.tooltip_text = Loc.t("CONQUISTADOR", "Conquistador") if l.get("type", "") == "conquistador" \
					else Loc.t("GENERAL", "General")
		Eu4CountryView._hide(row, "leader_gender")
		var pi := row.find_child("leader_personality", true, false) as Control   # GFX_idea_unknown do .gui; dica com o traço
		if pi:
			pi.visible = not l.get("traits", []).is_empty()
			pi.tooltip_text = ld.traits_text(l, view.fmt_mods)
		Eu4CountryView._hide(row, "leader_detach")
		view._txt(row, "leader_name", str(l["name"]), Loc.s("%s, %d anos", "%s, age %d") % [l["name"], ld.age(l)])
		var aid := int(l["army"])
		view._txt(row, "leader_assignment", str(view.army.armies[aid]["name"]) if aid >= 0 and view.army.armies.has(aid) 				else Loc.s("Sem exército", "Unassigned"))
		for k in [["leader_fire", "fire"], ["leader_shock", "shock"], ["leader_maneuever", "maneuver"], ["leader_siege", "siege"]]:
			var st := row.find_child(k[0], true, false) as Eu4Gui.Icon
			if st:
				st.set_frame(clampi(int(l[k[1]]), 0, 12))
				st.tooltip_text = "%s: %d" % [Loc.t(k[1].to_upper(), k[1]), int(l[k[1]])]
				st.mouse_filter = Control.MOUSE_FILTER_PASS
		var dm := row.find_child("leader_dismiss", true, false) as BaseButton
		if dm:
			dm.visible = tag == view.player
			dm.tooltip_text = Loc.s("Dispensar o general", "Dismiss the general")
			var lid := int(l["id"])
			dm.pressed.connect(func():
				ld.dismiss(lid)
				view.refresh())


## Botões de fazer do governante/herdeiro um general (DEFINE_/CONVERT_<RULER|HEIR>_TO_GENERAL_EFFECT).
func _fill_ruler_buttons(tag: String) -> void:
	var ld: Leaders = view.leaders
	for who in ["ruler", "heir"]:
		var mb := root.find_child("button_make%sgeneral" % who, true, false) as BaseButton
		if mb == null:
			continue
		var why := ld.why_not_ruler_general(tag, who) if ld and tag == view.player else Loc.s("Só no seu país", "Only for your country")
		Eu4Gui.set_enabled(mb, ld != null and why == "")
		var up: String = who.to_upper()
		var tip := Loc.t("DEFINE_%s_TO_GENERAL_EFFECT" % up, "Fazer general") + "\n" + Loc.rich(
				"CONVERT_%s_TO_GENERAL_EFFECT" % up, {"POWER": str(roundi(view.tradition.of(tag))) if view.tradition else "0"},
				"Com $POWER$ de tradição.")
		tip += Loc.s("Custa %d pontos militares", "Costs %d military power") % (ld.cost(tag) if ld else 50)
		tip += "\n" + Loc.t("RULER_AS_GENERAL_DESC", "Sem custo de manutenção.")
		mb.tooltip_text = tip + ("\n" + why if why != "" else "")
