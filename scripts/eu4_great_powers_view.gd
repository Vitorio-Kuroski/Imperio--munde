class_name Eu4GreatPowersView
extends Control
## Tela das grandes potências do EU4 (janela great_powers de great_powers.gui, linhas gp_entry e hegemony_entry),
## aberta pelo great_power_button da barra superior (`Eu4Hud.great_powers_pressed`). Lista as 8 grandes potências e as
## que estão saindo (posto, escudo, nome, pontuação, desenvolvimento, castigo das instituições não adotadas), e embaixo
## as hegemonias (escudo do hegemon e a barra do poder; o botão declara se o jogador pode).

signal country_requested(tag: String)
signal message(text: String)

var gui: Eu4Gui
var map: MapView
var gp: GreatPowers
var player := ""
var _root: Control
var _dyn: Array = []


func setup(g: Eu4Gui, m: MapView, p: GreatPowers) -> bool:
	gui = g
	map = m
	gp = p
	if gui.find_window("great_powers").is_empty():
		return false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root = gui.build("great_powers")
	if _root == null:
		return false
	add_child(_root)
	var cb := _root.find_child("close_button", true, false) as BaseButton
	if cb:
		cb.pressed.connect(close)
		if cb is Button:
			(cb as Button).text = Loc.t("CLOSE", "Fechar")
	hide()
	return true


func _flag(t: String) -> Texture2D:
	var at := map.flag_texture(t)
	if at is AtlasTexture:
		return ImageTexture.create_from_image((at as AtlasTexture).get_image())
	return at


func _txt(r: Control, n: String, t: String, tip := "") -> void:
	var l := r.find_child(n, true, false) as Label
	if l:
		l.text = t
		if tip != "":
			l.tooltip_text = tip
			l.mouse_filter = Control.MOUSE_FILTER_STOP


func open() -> void:
	show()
	refresh()


func close() -> void:
	hide()


func refresh() -> void:
	if _root == null or not visible:
		return
	_txt(_root, "gp_label", Loc.t("GREATPOWERWIN_TITLE", "Grandes potências"))
	var list := _root.find_child("gp_list", true, false) as Control
	var tags: Array = gp.ranking.filter(func(t): return gp.is_great(t))
	if list:
		var rows := gui.fill_list(list, "gp_entry", tags.size())
		for i in rows.size():
			var t: String = tags[i]
			var row: Control = rows[i]
			_txt(row, "rank", str(gp.rank(t)))
			_txt(row, "name", map.country_name(t), gp.tooltip(t))
			_txt(row, "rating", str(roundi(float(gp.scores.get(t, 0.0)))))
			_txt(row, "development", str(roundi(gp.economy.development(t))) if gp.economy else "")
			var pen: float = GreatPowers.PENALTY[mini(gp._unembraced(t), GreatPowers.PENALTY.size() - 1)]
			_txt(row, "tech", ("-%d%%" % roundi(pen * 100.0)) if pen > 0.0 else "0%",
					Loc.s("%d instituições não adotadas", "%d unembraced institutions") % gp._unembraced(t))
			var sh := row.find_child("shield", true, false) as Eu4Gui.Button2
			if sh:
				sh.set_flag(_flag(t))
				sh.pressed.connect(func(): country_requested.emit(t))
	_hegemons()


## Hegemonias na OverlappingElementsBox "hegemons": uma hegemony_entry por tipo.
func _hegemons() -> void:
	for d in _dyn:
		if is_instance_valid(d):
			d.queue_free()
	_dyn.clear()
	var box := _root.find_child("hegemons", true, false) as Control
	if box == null:
		return
	# só as hegemonias que existem e as que o jogador pode declarar (o EU4 lista os hegemons)
	var kinds := gp.kinds().filter(func(k): return gp.hegemon_of(k) != "" or gp.why_not_declare(player, k) == "")
	var x := 0.0
	for i in kinds.size():
		var kind: String = kinds[i]
		var e := gui.build("hegemony_entry")
		if e == null:
			continue
		e.position = Vector2(x + 60.0 + 150.0 * i, 0)
		box.add_child(e)
		_dyn.append(e)
		var who := gp.hegemon_of(kind)
		var pw := float(gp.hegemons.get(kind, ["", 0.0])[1])
		var sh := e.find_child("shield", true, false) as Eu4Gui.Button2
		if sh:
			sh.visible = who != ""
			if who != "":
				sh.set_flag(_flag(who))
				sh.pressed.connect(func(): country_requested.emit(who))
		var bt := e.find_child("button", true, false) as Eu4Gui.Button2
		if bt:
			var why := gp.why_not_declare(player, kind)
			var mods := gp._heg_mods(kind, 1.0)
			bt.tooltip_text = Loc.t(kind, kind) + (": " + map.country_name(who) if who != "" else "") + "\n" \
					+ Loc.clean(Loc.f("HEGEMON_CURRENTLY_AT", {"VAL": "%d%%" % roundi(pw * 100.0), "WHO": map.country_name(who)}, "")) + "\n" \
					+ "\n".join(mods.keys().map(func(k): return Loc.modifier(k) + " " + ("%+.2f" % float(mods[k])))) \
					+ ("\n\n§R" + why + "§!" if why != "" and who == "" else "")
			bt.pressed.connect(func():
				if gp.why_not_declare(player, kind) == "":
					gp.declare(player, kind)
					message.emit(Loc.t(kind, kind) + ": " + map.country_name(player))
					refresh())
		var pr := e.find_child("progress", true, false) as Control
		if pr:
			pr.scale.x = clampf(pw, 0.0, 1.0)
			pr.visible = who != ""
	var hl := _root.find_child("hegemony_label", true, false) as Label
	if hl:
		hl.text = Loc.t("HEGEMONS_TITLE_WIN", "Hegemons")
