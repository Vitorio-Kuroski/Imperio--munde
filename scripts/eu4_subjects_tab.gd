class_name Eu4SubjectsTab
extends RefCounted
## Aba "Súditos" da tela do país (countrysubjectsview.gui, janela countrysubjectview, aba
## tab_subjects), como no EU4: a lista subjects_listbox (subject_item) com o escudo, o ícone do tipo
## de súdito (`sprite` de common/subject_types), o nome, a opinião do súdito sobre o suserano, o que
## ele paga por mês (`Economy.vassal_fee`), o desejo de liberdade e os regimentos; botões de ordenar
## (nome, opinião, renda, exército); embaixo, a renda de colônias (0: não há colônias) e de vassalos
## com a eficiência (VASSAL_FEE + vassal_income do suserano) e o total.
## Ainda não existem e ficam "—"/apagados/escondidos: desejo de liberdade, interações com súditos,
## foco militar, tarifas e companhias de comércio, frotas do tesouro, libertar colônias, ver o
## suserano (toggle_overlord).

const HIDE := ["interactions", "interactions_listbox", "tribute_desc", "colony_select_window",
		"subject_military_focus_window", "subject_interaction_window", "selected_subject_window",
		"sort_tariff_button", "sort_bonus_button"]
const ROW_HIDE := ["interaction_icons", "icon_mil_focus", "isolationism_icon", "icon_tribute",
		"icon_strong_merchant", "tariff_efficiency", "treasure_fleet_progress", "treasure_fleet_progressframe"]
const TODO_BUTTONS := ["release_colony", "subject_military_focus", "toggle_overlord", "sort_action_button"]
## Botão de ordenar -> chave de ordenação.
const SORTS := {"sort_subjects_button": "type", "sort_name_button": "name", "sort_relation_button": "relation",
		"sort_income_button": "income", "sort_liberty_desire_button": "liberty", "sort_armysize_button": "army"}

var view: Eu4CountryView
var root: Control
var _sort := "name"
var _desc := false


func setup(v: Eu4CountryView) -> bool:
	view = v
	root = v._open("countrysubjectview")
	if root == null:
		return false
	for n in HIDE:
		Eu4CountryView._hide(root, n)
	var todo := Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	for n in TODO_BUTTONS:
		var b := root.find_child(n, true, false) as BaseButton
		if b:
			Eu4Gui.set_enabled(b, false)
			b.tooltip_text = todo
	for n in SORTS:
		var b := root.find_child(n, true, false) as BaseButton
		if b:
			var k: String = SORTS[n]
			b.pressed.connect(func():
				_desc = not _desc if _sort == k else k != "name" and k != "type"
				_sort = k
				view.refresh())
	view._txt(root, "liberty_desire_value", "—", Loc.t("liberty_desire", "Desejo de liberdade") + "\n" + todo)
	if not Loc.active():
		view._txt(root, "window_title", "Súditos")
		view._txt(root, "vassal_income_label", "Renda de vassalos:")
		view._txt(root, "colony_income_label", "Renda de colônias:")
		view._txt(root, "total_subjects_income_label", "Renda total dos súditos:")
		var nb := root.find_child("sort_name_button", true, false)
		if nb:
			view._set_button_text(nb, "Nome")
	return true


static func _dec(x: float) -> String:
	return ("%.2f" % x).replace(".", Loc.dec)


func _flag(row: Control, t: String) -> void:
	var ic := row.find_child("flag", true, false) as Control
	if ic == null:
		return
	var b := row.get_node_or_null("FlagShield") as Eu4Gui.Button2
	if b == null:
		# o .gui usa um iconType com o GFX_shield_small (escudo com máscara): o EU4 põe a bandeira
		# dentro; aqui um Button2 do mesmo sprite no mesmo lugar faz o recorte
		b = Eu4Gui.Button2.new()
		b.name = "FlagShield"
		b.setup(view.gui, "GFX_shield_small")
		b.position = ic.position
		b.scale = ic.scale
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		ic.get_parent().add_child(b)
		ic.hide()
	var ft := view.map.flag_texture(t)
	var img := ft.get_image() if ft else null
	b.set_flag(ImageTexture.create_from_image(img) if img else null)
	b.tooltip_text = str(view.map.countries.get(t, {}).get("name", t))
	for cn in b.pressed.get_connections():
		b.pressed.disconnect(cn["callable"])
	b.pressed.connect(func(): view.show_country(t))


func fill(tag: String) -> void:
	var map := view.map
	var d := view.diplomacy
	var eco := view.economy
	var subs: Array = d.subjects(tag) if d else []      # [[súdito, tipo]]
	var rows := []
	for s in subs:
		var t: String = s[0]
		var kind: String = s[1]
		var n := 0
		if view.army:
			for a in view.army.armies_of(t):
				n += a["regs"].size()
		rows.append({"tag": t, "kind": kind, "name": str(map.countries.get(t, {}).get("name", t)),
				"relation": view.diplo.opinion(t, tag) if view.diplo else 0,
				"income": eco.vassal_fee(t) if eco else 0.0, "liberty": 0.0, "army": n, "type": kind})
	var key := _sort
	rows.sort_custom(func(a, b):
		if a[key] == b[key]:
			return a["name"] < b["name"]
		return (a[key] > b[key]) if _desc else (a[key] < b[key]))
	var list := root.find_child("subjects_listbox", true, false) as Control
	var items := view.gui.fill_list(list, "subject_item", rows.size())
	for i in items.size():
		var r: Dictionary = rows[i]
		var row: Control = items[i]
		for n in ROW_HIDE:
			Eu4CountryView._hide(row, n)
		_flag(row, r["tag"])
		var st := d.subject_type(r["kind"])
		var ti := row.find_child("subject_type_icon", true, false) as Eu4Gui.Icon
		if ti:
			var spr := str(st.get("sprite", ""))
			ti.visible = view.gui.sprites.has(spr)
			if ti.visible:
				ti.set_sprite(view.gui, spr, 0)
			ti.tooltip_text = d.subject_name(r["kind"])
			ti.mouse_filter = Control.MOUSE_FILTER_PASS
		view._txt(row, "name", r["name"], d.subject_name(r["kind"]))
		view._txt(row, "relation", "%+d" % int(r["relation"]),
				Loc.s("Opinião de %s sobre nós", "%s's opinion of us") % r["name"])
		view._txt(row, "income", _dec(r["income"]), Loc.s("Paga por mês", "Pays per month"))
		view._txt(row, "liberty_value", "—", Loc.t("liberty_desire", "Desejo de liberdade") + "\n"
				+ Loc.s("Ainda não existe neste jogo", "Not in this game yet"))
		view._txt(row, "armysize", str(int(r["army"])), Loc.s("Regimentos", "Regiments"))
		var bg := row.find_child("interactions_dropdown_button", true, false) as BaseButton
		if bg:
			bg.disabled = true              # interações com súditos ainda não existem (sem acinzentar)
	# renda dos súditos
	var vas := float(eco.income(tag).get("vassals", 0.0)) if eco else 0.0
	var eff := Economy.VASSAL_FEE + (view.power.modifier(tag, "vassal_income") if view.power else 0.0)
	view._txt(root, "vassal_income_efficiency_value", "%d%%" % roundi(eff * 100.0))
	view._txt(root, "vassal_income_value", _dec(vas))
	view._txt(root, "colony_income_efficiency_value", "0%")
	view._txt(root, "colony_income_value", _dec(0.0), Loc.s("Colônias ainda não existem neste jogo", "Colonies are not in this game yet"))
	view._txt(root, "total_subjects_income", _dec(vas))
