class_name Eu4SiegeView
extends Control
## Janela de cerco do EU4 (siege, siege.gui), aberta pelo open_siege_window da tela da província.
##  - Título SIEGE_OF + província, escudos do atacante (quem cerca) e do defensor (controlador).
##  - Forte: imagem siege_town (siege_town_no_walls sem forte; quadro = nível do forte − 1, até 3),
##    brecha (has_breach), guarnição, nível do forte, situação do cerco (defender_status, quadro pelo
##    último dado: SUPPLIES/FOOD/WATER_SHORTAGE, desertores, brecha) e regimentos necessários.
##  - Parcelas do dado (GFX_siege_modifiers_strip: 0 situação, 1 general, 2 artilharia, 3 brecha,
##    4 bloqueio, 5 forte, 6 dado) com as dicas SIEGE_BONUS_*; chance da próxima fase (`Siege.win_chance`).
##    Bloqueio e forte ficam 0: o cerco daqui não subtrai o nível do forte nem conta portos (APROXIMAÇÃO).
##  - Atacante: infantaria/cavalaria/artilharia, moral e atrito da província.
##  - Barragem de artilharia (artillery_barrage_button, `Siege.barrage`), "Província" e "Exército".
##  - Assalto (assault_button, `Siege.assault`; has_assault durante o assalto).
##  - Surtida (sorties_button, `Siege.sortie`); bombardeio naval e juntar ainda não existem: apagados.

signal province_requested(pid: int)
signal army_requested(id: int)
signal message(text: String)

const TODO := ["naval_barrage_button", "merge_button"]
const STYLES := ["siege_native", "siege_asian", "siege_muslim", "siege_indian", "siege_polynesian"]

var gui: Eu4Gui
var map: MapView
var siege: Siege
var army: Army
var war: War
var player := ""
var pid := -1
var _root: Control


func setup(g: Eu4Gui, m: MapView, s: Siege, a: Army, w: War) -> bool:
	gui = g
	map = m
	siege = s
	army = a
	war = w
	if gui.find_window("siege").is_empty():
		return false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root = gui.build("siege")
	if _root == null:
		return false
	# como a tela de paz: o layout de 768 px põe a janela (show_position −10, −568) em y = 200
	_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_root.position = Vector2(-10, 768 - 568)
	_root.size = Vector2(498, 495)
	add_child(_root)
	for n in STYLES:
		_show(n, false)
	for n in ["siege_tick_pie", "siege_tick_pie_overlay", "fort_def_icon", "fort_def_value",
			"defender_morale", "defender_morale_frame", "defender_morale_text"]:
		_show(n, false)
	for n in TODO:
		var b := _n(n) as BaseButton
		if b:
			Eu4Gui.set_enabled(b, false)
			b.tooltip_text = Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	_btn("closebutton", func(): close())
	_btn("open_province_view", func():
		var p := pid
		close()
		province_requested.emit(p))
	_btn("open_unit_view", func():
		var id := _player_army()
		if id >= 0:
			close()
			army_requested.emit(id))
	_btn("artillery_barrage_button", func():
		if siege.barrage(player, pid):
			message.emit(Loc.s("Barragem de artilharia: as muralhas têm uma brecha", "Artillery barrage: the walls are breached"))
		refresh())
	_btn("sorties_button", func():
		if siege.sortie(player, pid):
			message.emit(Loc.t("CONFIRMSORTIES", "Surtida!"))
		refresh())
	_btn("assault_button", func():
		if siege.assault(player, pid):
			message.emit(Loc.s("Assalto ordenado", "Assault ordered"))
		refresh())
	var frames := {"modifier_progress_icon": 0, "modifier_leader_icon": 1, "modifier_art_icon": 2,
			"modifier_breach_icon": 3, "modifier_noblockade_icon": 4, "modifier_fort_icon": 5, "modifier_roll_icon": 6}
	for n in frames:
		var ic := _n(n)
		if ic and ic.has_method("set_frame"):
			ic.set_frame(frames[n])
	for i in 3:          # quadros da GFX_unit_types_strip: 0 infantaria, 1 cavalaria, 2 artilharia
		var ic := _n("unit_type_%d" % (i + 1))
		if ic and ic.has_method("set_frame"):
			ic.set_frame(i)
	hide()
	return true


func _n(n: String) -> Control:
	return _root.find_child(n, true, false) as Control


func _show(n: String, on: bool) -> void:
	var c := _n(n)
	if c:
		c.visible = on


func _btn(n: String, f: Callable) -> void:
	var b := _n(n) as BaseButton
	if b:
		b.pressed.connect(f)


func _txt(n: String, t: String, tip := "") -> void:
	var c := _n(n)
	if c is Label:
		(c as Label).text = t
		Eu4Gui.fit_label(c as Label)
	if c and tip != "":
		c.tooltip_text = tip
		c.mouse_filter = Control.MOUSE_FILTER_PASS


func _tip(n: String, tip: String) -> void:
	var c := _n(n)
	if c:
		c.tooltip_text = tip
		if c.mouse_filter == Control.MOUSE_FILTER_IGNORE:
			c.mouse_filter = Control.MOUSE_FILTER_PASS


func _shield(n: String, tag: String) -> void:
	var b := _n(n)
	if b == null:
		return
	if b.has_method("set_flag"):
		var ft := map.flag_texture(tag)
		var img := ft.get_image() if ft else null
		b.set_flag(ImageTexture.create_from_image(img) if img else null)
	b.tooltip_text = map.country_name(tag)


## Há cerco nesta província (para o botão da tela da província).
func can_open(p: int) -> bool:
	return siege != null and not siege.siege_at(p).is_empty()


func open(p: int) -> void:
	pid = p
	show()
	refresh()


func close() -> void:
	pid = -1
	hide()


func _player_army() -> int:
	var s := siege.siege_at(pid)
	for a in army.armies_at(pid):
		if a["tag"] == player or (not s.is_empty() and a["tag"] == s["tag"]):
			return int(a["id"])
	return -1


func refresh() -> void:
	if not visible or pid < 0:
		return
	var s := siege.siege_at(pid)
	if s.is_empty():
		close()
		return
	var p: Dictionary = map.provinces[pid]
	var att: String = s["tag"]
	var def := war.controller_of(pid)
	_txt("label_siegename", "%s %s" % [Loc.t("SIEGE_OF", "Cerco de"), p.get("name", "")])
	_shield("attacker_shield", att)
	_shield("defender_shield", def)
	var lvl := int(s["level"])
	_show("siege_town", lvl > 0)
	_show("siege_town_no_walls", lvl <= 0)
	var town := _n("siege_town")
	if town and town.has_method("set_frame"):
		town.set_frame(clampi(lvl - 1, 0, 3))
	_show("has_assault", s.get("assault", false))
	var breach := int(s.get("breach", 0))
	_show("has_breach", breach > 0)
	_tip("has_breach", Loc.t("BREACH", "Muralhas com brecha"))
	_txt("garrison_value", Loc.num(siege.garrison_men(pid)), Loc.s("Guarnição", "Garrison"))
	_txt("wall_size", str(lvl), Loc.t("HINT_FORTLEVEL_TITLE", Loc.s("Nível do forte", "Fort Level")))
	var g := _n("garrison_icon")
	if g and g.has_method("set_frame"):
		g.set_frame(0)
	# regimentos necessários: SIEGE_FORCE_NEEDED_MULTIPLIER × guarnição em regimentos de 1000
	var need := int(ceil(siege._rule("siege_force_needed_multiplier", 3) * siege.garrison(pid)))
	_txt("regiments_needed", str(need), Loc.f("REGIMENTS_NEEDED", {"VAL": str(need), "BASE": str(need)}, "").replace("\\n", "\n")
			+ Loc.t("REGIMENTS_NEEDED_DESC", ""))
	# situação: quadro pelo último dado (o EU4 mostra a última mudança)
	var roll := int(s.get("last_roll", 0))
	var tot := int(s.get("last_total", 0)) if roll > 1 else 0
	var frame := 0
	var st_key := "STATUS_QUO"
	if s.get("last_breach", false):
		frame = 5
		st_key = "BREACH"
	elif tot >= 16:
		frame = 4
		st_key = "DEFENDERS_DESERT"
	elif tot >= 14:
		frame = 3
		st_key = "WATER_SHORTAGE"
	elif tot >= 12:
		frame = 2
		st_key = "FOOD_SHORTAGE"
	elif tot >= 5:
		frame = 1
		st_key = "SUPPLIES_SHORTAGE"
	var ds := _n("defender_status")
	if ds and ds.has_method("set_frame"):
		ds.set_frame(frame)
	_tip("defender_status", Loc.t(st_key, Loc.s("Situação", "Status")) + "\n"
			+ Loc.f("SIEGE_STATUS_LINE", {"NAME": Loc.t("STATUS_QUO", "Status"), "BONUS": str(int(s["status"]))}, ""))
	# parcelas do dado
	var parts := {}
	for x in siege.bonus_parts(pid):
		parts[x[0]] = int(x[1])
	var mem := siege._max_status(lvl)
	_txt("modifier_progress_value", _sgn(int(s["status"])), Loc.f("SIEGE_PROGRESS_DESC", {"MIN": "0", "MEMORY": str(mem)}, ""))
	_txt("modifier_leader_value", _sgn(parts.get("leader", 0)), Loc.t("SIEGE_BONUS_LEADER", ""))
	_txt("modifier_art_value", _sgn(parts.get("artillery", 0)), Loc.t("SIEGE_BONUS_ARTILLERY", ""))
	_txt("modifier_breach_value", _sgn(breach), Loc.t("SIEGE_BONUS_BREACH", "") + "\n" + Loc.t("HINT_BREACH_TEXT", ""))
	var bl: int = parts.get("blockade", 0)
	_txt("modifier_noblockade_value", _sgn(bl), Loc.t("SIEGE_BONUS_NOBLOCKADE" if bl < 0 else "SIEGE_BONUS_BLOCKADED", ""))
	_txt("modifier_fort_value", _sgn(int(parts.get("fort", 0)) + int(parts.get("obsolete", 0)) + int(parts.get("garrison", 0))),
			Loc.t("SIEGE_BONUS_FORT", "") + "\n" + Loc.s("Nível do forte: %+d\nForte obsoleto: %+d\nGuarnição abaixo da metade: %+d",
			"Fort level: %+d\nObsolete fort: %+d\nGarrison below half: %+d")
			% [int(parts.get("fort", 0)), int(parts.get("obsolete", 0)), int(parts.get("garrison", 0))])
	_txt("modifier_roll_value", str(roll), Loc.t("SIEGE_BONUS_DICE", ""))
	for n: String in ["modifier_progress_icon", "modifier_leader_icon", "modifier_art_icon", "modifier_breach_icon",
			"modifier_noblockade_icon", "modifier_fort_icon", "modifier_roll_icon"]:
		var vn: String = n.replace("_icon", "_value")
		var v := _n(vn)
		if v:
			_tip(n, v.tooltip_text)
	# dias até a próxima fase (cada dia vale 1 + capacidade de cerco, `Siege.siege_ability`)
	var phase := siege._rule("days_per_siege_phase", 30) * (1.0 if lvl > 0 else 0.5)
	var prog := float(s.get("prog", s["days"]))
	var per_day := siege.speed(str(s["tag"]), pid)
	var left := ceili((phase - fmod(prog, phase)) / per_day) if lvl > 0 else maxi(0, ceili((phase - prog) / per_day))
	var chance := siege.win_chance(pid)
	_txt("siege_chance_value", "%d%%" % int(round(chance * 100.0)),
			Loc.f("SIEGE_DATES", {"TOTAL": str(int(s["days"])), "LEFT": str(left)}, ""))
	# atacante
	var inf := 0
	var cav := 0
	var art := 0
	var mor := 0.0
	var mx := 0.0
	for a in army.armies_at(pid):
		if a["tag"] != att:
			continue
		inf += army.count(a, "infantry")
		cav += army.count(a, "cavalry")
		art += army.count(a, "artillery")
		for r in a["regs"]:
			mor += float(r.get("morale", 0.0))
		mx += army.max_morale(att) * a["regs"].size()
	_txt("attacker_unit1_value", str(inf), Loc.f("SIEGE_ATTACKER_INFANTRY_DESC", {"NUM": str(inf)}, ""))
	_txt("attacker_unit2_value", str(cav), Loc.f("SIEGE_ATTACKER_CAVALRY_DESC", {"NUM": str(cav)}, ""))
	_txt("attacker_unit3_value", str(art), Loc.f("SIEGE_ATTACKER_ARTILLERY_DESC", {"NUM": str(art)}, ""))
	var am := _n("attacker_morale")
	if am and am.has_method("set_value"):
		am.set_value(mor / mx if mx > 0 else 0.0)
	_txt("attacker_morale_text", ("%.2f / %.2f" % [mor / maxf(1, inf + cav + art), army.max_morale(att)]).replace(".", Loc.dec),
			Loc.t("SIEGE_MORALE_DESC", ""))
	_txt("attacker_attrition_value", ("%.1f%%" % army.attrition_at(pid, att)).replace(".", Loc.dec))
	var b := _n("artillery_barrage_button") as BaseButton
	if b:
		var why := siege.why_not_barrage(player, pid) if att == player else Loc.s("Você não está cercando aqui", "You are not besieging here")
		Eu4Gui.set_enabled(b, why == "")
		b.tooltip_text = Loc.f("ORDER_ARTILLERY_BARRAGE_IRO", {"COST": str(siege.barrage_cost(player)), "VAL": str(siege.barrage_cost(player))},
				Loc.s("Barragem de artilharia (%d mil)", "Artillery barrage (%d mil)") % siege.barrage_cost(player)) \
				+ ("" if why == "" else "\n§R" + why + "§!")
	var ab := _n("assault_button") as BaseButton
	if ab:
		var why2 := siege.why_not_assault(player, pid)
		Eu4Gui.set_enabled(ab, why2 == "")
		ab.tooltip_text = Loc.f("ORDER_ASSAULT_IRO", {"COST": str(siege.assault_cost(player))},
				Loc.s("Assalto (%d mil)", "Assault (%d mil)") % siege.assault_cost(player)) \
				+ "\n" + Loc.f("ASSAULT_WIDTH", {"VAL": Loc.num(float(Eu4Data.define("NMilitary", "ASSAULT_WIDTH_LIMIT", 5)) * siege.garrison_men(pid))}, "") \
				+ ("" if why2 == "" else "\n§R" + why2 + "§!")
	Eu4Gui.set_enabled(_n("open_unit_view") as BaseButton, _player_army() >= 0)
	var sb := _n("sorties_button") as BaseButton
	if sb:
		var why3 := siege.why_not_sortie(player, pid)
		Eu4Gui.set_enabled(sb, why3 == "")
		sb.tooltip_text = Loc.t("SORTIES_TITLE", "Surtida") + "\n" + Loc.f("SORTIES_DESC", {"COST": str(siege.sortie_cost(player))},
				"Gasta %d mil para a guarnição sair e defender a província." % siege.sortie_cost(player)) \
				+ ("" if why3 == "" else "\n§R" + why3 + "§!")


static func _sgn(v: int) -> String:
	return ("+%d" % v) if v > 0 else str(v)
