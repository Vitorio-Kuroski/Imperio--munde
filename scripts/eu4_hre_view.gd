class_name Eu4HreView
extends Control
## Tela do Sacro Império do EU4 (hre_window de hre.gui; hre_vote_box de hre_vote.gui), aberta pelo hre_button da tela
## da província. Mostra o que o `HRE` calcula:
##  - Título HRE_HRE, escudo do imperador (emperor_shield; clicar abre o país), autoridade imperial (influence_value e a
##    mudança mensal influence_growth em verde/vermelho, dica com as parcelas), paz/guerra no Império (hre_war_peace_icon:
##    quadro 1 paz, 0 guerra), religião oficial (hre_religion_icon e hre_religion_icon_2).
##  - Eleitores (grade hre_electors: hre_elector com o escudo, o escudo de quem ele apoia e o número de apoio ao jogador
##    = pontuação dele − a do favorito; dica com as parcelas; hre_empty_elector nas vagas) e Cast Vote (vote_button) para
##    o jogador eleitor: a janela hre_vote_box com os candidatos (hre_vote_entry: escudo, nome, pontuação do eleitor).
##  - Reformas: grades reform_container_mainline/_left_branch/_right_branch com hre_reform_entry_emperor (ícone
##    GFX_<reforma>, moldura das aprovadas reform_selected_frame, caixa reform_checkbox = apoio do jogador príncipe);
##    clicar no ícone da próxima reforma aprova (imperador jogador); dica com o nome, a descrição, os efeitos, os votos
##    e o motivo.
##  - Cidades livres (freecity_label + hre_free_cities) e príncipes (members_label HRE_MEMBER_STAT + hre_members), com
##    hre_member (escudo, free_city_outliner/elector_outliner); clicar abre o país.
##  - Botões: Fechar, Entrar/Sair (join_button/leave_button, `HRE.join`/`leave`), Acrescentar todas (add_all_button,
##    as províncias próprias que podem entrar). Desmantelar, ligas e incidentes ainda não existem (passo 6): apagados ou
##    escondidos.
## As grades (gridBoxType) o Eu4Gui não monta: as linhas são postas nas posições dos slots do .gui.

signal country_requested(tag: String)
signal message(text: String)

## Fora da guerra das ligas (o print do EU4 do usuário): só o fundo hre_bg, sem as colunas das ligas (hre_bg_extended,
## join_*_league_button, hre_league/hre_heretic_league, os ícones de religião dos lados) e sem o ícone de paz/guerra;
## a caixa ao lado da autoridade mostra "Dominant Faith" com a cruz (hre_religion_icon_2).
const HIDE := ["hre_official_religion_icon", "feature_window", "permanent_diet_location", "hre_war_peace_icon"]
## Só com as ligas religiosas (o print do EU4 da guerra das ligas): fundo largo e as duas colunas.
const LEAGUE_NODES := ["hre_bg_extended", "join_league_button", "join_heretic_league_button", "hre_religion_icon",
		"hre_heretic_religion_icon", "hre_league", "hre_heretic_league", "hre_status_icon"]

var gui: Eu4Gui
var map: MapView
var hre: HRE
var diplomacy: Diplomacy
var player := ""
var _root: Control
var _vote: Control
var _dyn: Array = []               # nós criados a cada refresh (grades)


func setup(g: Eu4Gui, m: MapView, h: HRE, d: Diplomacy) -> bool:
	gui = g
	map = m
	hre = h
	diplomacy = d
	if gui.find_window("hre_window").is_empty():
		return false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root = gui.build("hre_window")
	if _root == null:
		return false
	_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	add_child(_root)
	for n in HIDE:
		var c := _n(n)
		if c:
			c.hide()
	_btn("close_button", func(): close())
	_btn("emperor_shield", func(): country_requested.emit(diplomacy.emperor))
	_btn("join_button", func():
		var r := hre.join(player)
		message.emit(r if r != "" else Loc.s("Entramos no Sacro Império", "We joined the Holy Roman Empire"))
		refresh())
	_btn("leave_button", func():
		var r := hre.leave(player)
		message.emit(r if r != "" else Loc.s("Saímos do Sacro Império", "We left the Holy Roman Empire"))
		refresh())
	_btn("add_all_button", func():
		var n := 0
		for p in map.provinces_of(player):
			if hre.add_province(player, int(p["id"])) == "":
				n += 1
		message.emit(Loc.s("%d províncias acrescentadas ao Império", "%d provinces added to the Empire") % n)
		refresh())
	_btn("vote_button", func(): _open_vote())
	_btn("join_league_button", func():
		var r := hre.join_league(player, hre.religion)
		message.emit(r if r != "" else Loc.s("Entramos na liga", "We joined the league"))
		refresh())
	_btn("join_heretic_league_button", func():
		var r := hre.join_league(player, hre.heretic_religion)
		message.emit(r if r != "" else Loc.s("Entramos na liga", "We joined the league"))
		refresh())
	var dis := _n("dismantel_button") as BaseButton
	if dis:
		Eu4Gui.set_enabled(dis, false)
		dis.tooltip_text = Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	hre.changed.connect(func():
		if visible:
			refresh())
	hide()
	return true


func _n(n: String) -> Control:
	return _root.find_child(n, true, false) as Control


func _btn(n: String, f: Callable) -> void:
	var b := _n(n) as BaseButton
	if b:
		b.pressed.connect(f)


func _txt(n: String, t: String, tip := "", col := Color(0, 0, 0, 0)) -> void:
	var c := _n(n)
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


func open() -> void:
	show()
	refresh()


func close() -> void:
	if _vote:
		_vote.hide()
	hide()


## Posição de uma gridBoxType do .gui: [posição, tamanho do slot, slots por linha].
func _grid(name: String, window := "hre_window") -> Array:
	var found := _find_grid(gui.find_window(window), name)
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


func _place(parent: Control, window: String, grid: Array, i: int) -> Control:
	var c := gui.build(window)
	if c == null:
		return null
	c.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var per: int = maxi(1, int(grid[2]))
	c.position = (grid[0] as Vector2) + Vector2((i % per) * (grid[1] as Vector2).x, (i / per) * (grid[1] as Vector2).y)
	parent.add_child(c)
	_dyn.append(c)
	return c


func refresh() -> void:
	if not visible:
		return
	_root.position = size * 0.5 + Vector2(-315, -370)
	for c in _dyn:
		if is_instance_valid(c):
			c.queue_free()
	_dyn.clear()
	var emp := diplomacy.emperor
	_txt("hre_label", Loc.t("HRE_HRE", "O Sacro Império Romano"))
	var es := _n("emperor_shield") as Eu4Gui.Button2
	if es:
		es.set_flag(_flag(emp))
		es.tooltip_text = Loc.s("Imperador: %s", "Emperor: %s") % map.country_name(emp)
	var tip := hre.authority_tooltip()
	var desc := hre.authority_desc()
	_txt("influence_value", ("%.2f" % hre.authority).replace(".", Loc.dec), tip)
	var mo := hre.monthly()
	_txt("influence_growth", ("%+.2f" % mo).replace(".", Loc.dec), tip, Eu4Gui.TEXT_GREEN if mo >= 0.0 else Eu4Gui.TEXT_RED)
	_txt("imperialauthority_label", Loc.t("HRE_IMPERIALAUTHORITY", "Autoridade imperial"), desc)
	var ia := _n("hre_imperial_authority_icon")
	if ia:
		ia.tooltip_text = desc
		ia.mouse_filter = Control.MOUSE_FILTER_PASS
	var rname := Loc.t(hre.religion, str(map.religions.get(hre.religion, {}).get("name", "")))
	_txt("dominantfaith_label", Loc.t("HRE_DOMINANTFAITH", "Fé dominante"), rname)
	var ri := _n("hre_religion_icon_2") as Eu4Gui.Icon
	if ri:
		ri.set_religion(map.religions.get(hre.religion, {}))
		ri.tooltip_text = rname
		ri.mouse_filter = Control.MOUSE_FILTER_PASS
	_electors()
	_reforms()
	_members()
	_leagues()
	_incidents()
	var me_in := hre.is_member(player)
	var jb := _n("join_button") as BaseButton
	var lb := _n("leave_button") as BaseButton
	if jb:
		jb.visible = not me_in
		var w := hre.why_not_join(player)
		Eu4Gui.set_enabled(jb, w == "")
		jb.tooltip_text = Loc.t("HRE_JOIN", "Entrar") + ("\n§R" + w + "§!" if w != "" else "")
	if lb:
		lb.visible = me_in
		var w2 := hre.why_not_leave(player)
		Eu4Gui.set_enabled(lb, w2 == "")
		lb.tooltip_text = Loc.t("HRE_LEAVE", "Sair") + ("\n§R" + w2 + "§!" if w2 != "" else "")
	var ab := _n("add_all_button") as BaseButton
	if ab:
		var can := 0
		for p in map.provinces_of(player):
			if hre.why_not_add_province(player, int(p["id"])) == "":
				can += 1
		Eu4Gui.set_enabled(ab, can > 0)
		ab.tooltip_text = Loc.t("HRE_ADD_ALL", "Acrescentar todas") + "\n" + Loc.s("%d províncias podem entrar", "%d provinces can join") % can
	var vb := _n("vote_button") as BaseButton
	if vb:
		vb.visible = diplomacy.is_elector(player) and hre.is_member(player)
		vb.tooltip_text = Loc.t("HRE_CAST_VOTE_DESC", "Escolha em quem votar para imperador.")


func _electors() -> void:
	var g := _grid("hre_electors")
	var els := hre.electors()
	for i in hre.max_electors():
		if i >= els.size():
			var e0 := _place(_root, "hre_empty_elector", g, i)
			continue
		var el: String = els[i]
		var e := _place(_root, "hre_elector", g, i)
		if e == null:
			continue
		var sh := e.find_child("elector_shield", true, false) as Eu4Gui.Button2
		if sh:
			sh.set_flag(_flag(el))
			sh.tooltip_text = _elector_tip(el)
			sh.pressed.connect(func(): country_requested.emit(el))
		var vote: String = hre.votes_of.get(el, "")
		var vs := e.find_child("elector_vote_shield", true, false) as Eu4Gui.Button2
		if vs:
			vs.visible = vote != ""
			if vote != "":
				vs.set_flag(_flag(vote))
				vs.tooltip_text = Loc.s("Apoia %s", "Backs %s") % map.country_name(vote)
		var rel := e.find_child("relation", true, false) as Label
		if rel and player != "":
			var mine := hre.vote_score(el, player)
			var best := -INF
			for c in hre.candidates():
				if c != player:
					best = maxf(best, hre.vote_score(el, c))
			var d := mine - (best if best > -INF else 0.0)
			rel.text = "%+d" % roundi(d)          # como o EU4: −1187 quando não podemos ser eleitos
			rel.add_theme_color_override("font_color", Eu4Gui.TEXT_GREEN if d > 0.0 else Eu4Gui.TEXT_RED)


func _elector_tip(el: String) -> String:
	var t := map.country_name(el) + "\n"
	var vote: String = hre.votes_of.get(el, "")
	if vote != "":
		t += Loc.s("Apoia: %s", "Backs: %s") % map.country_name(vote) + "\n"
	if player != "":
		t += Loc.s("Por nós (%s):", "Towards us (%s):") % map.country_name(player) + "\n"
		for p in hre.vote_parts(el, player):
			t += "  %s: %+d\n" % [p[0], roundi(float(p[1]))]
	return t.strip_edges()


func _reforms() -> void:
	var next := hre.next_reforms()
	var counts := {"mainline": 0, "left_branch": 0, "right_branch": 0}
	for rid in hre.order:
		var br := hre.branch_of(rid)
		if not counts.has(br):
			br = "mainline"
		var g := _grid("reform_container_" + br)
		var e := _place(_root, "hre_reform_entry_emperor", g, int(counts[br]))
		counts[br] = int(counts[br]) + 1
		if e == null:
			continue
		var b := e.find_child("reform_button", true, false) as Eu4Gui.Button2
		if b and gui.sprites.has("GFX_" + rid):
			b.setup(gui, "GFX_" + rid)
		var fr := e.find_child("reform_selected_frame", true, false)
		if fr:
			fr.visible = hre.is_passed(rid)
		var cb := e.find_child("reform_checkbox", true, false) as Eu4Gui.Button2
		var is_next: bool = rid in next
		if cb:
			cb.visible = is_next and player != diplomacy.emperor and hre.is_member(player)
			cb.set_frame(1 if hre.player_support.get(rid, false) else 0)
			cb.tooltip_text = Loc.s("Apoiar esta reforma", "Support this reform")
			var r: String = rid
			cb.pressed.connect(func():
				hre.player_support[r] = not hre.player_support.get(r, false)
				refresh())
		if b:
			b.tooltip_text = _reform_tip(rid, is_next)
			if not hre.is_passed(rid) and not is_next:
				b.modulate = Color(0.6, 0.6, 0.6)
			var r2: String = rid
			b.pressed.connect(func():
				if player == diplomacy.emperor and r2 in hre.next_reforms():
					var why := hre.why_not_pass(r2)
					if why == "":
						hre.pass_reform(r2)
						message.emit(Loc.s("Reforma aprovada: %s", "Reform passed: %s") % hre.name_of(r2))
					else:
						message.emit(why)
					refresh())


func _reform_tip(rid: String, is_next: bool) -> String:
	var t := "§Y" + hre.name_of(rid) + "§!\n"
	var d := hre.desc_of(rid)
	if d != "":
		t += d + "\n"
	var tree: Array = hre.reforms.get(rid, [])
	for blk in [["emperor", Loc.s("Imperador", "Emperor")], ["all", Loc.s("Todos", "All")], ["member", Loc.s("Príncipes", "Princes")],
			["elector", Loc.s("Eleitores", "Electors")], ["emperor_per_prince", Loc.s("Imperador, por príncipe", "Emperor, per prince")],
			["elector_per_prince", Loc.s("Eleitores, por príncipe", "Electors, per prince")],
			["province", Loc.s("Províncias do Império", "Imperial provinces")]]:
		var items := HRE._b(tree, blk[0])
		if items.is_empty():
			continue
		t += "%s:\n" % blk[1]
		for kv in items:
			t += "  %s: %s\n" % [Loc.modifier(str(kv[0])), str(kv[1])]
	if hre.is_passed(rid):
		t += "§G" + Loc.s("Aprovada", "Passed") + "§!"
	elif is_next:
		var v := hre.votes(rid)
		t += Loc.s("A favor: %d de %d", "In favour: %d of %d") % [v[0], v[1]]
		var why := hre.why_not_pass(rid)
		if why != "":
			t += "\n§R" + why + "§!"
	return t.strip_edges()


func _members() -> void:
	var fc := hre.free_cities()
	# príncipes = membros que não são cidades livres nem eleitores (o EU4 mostra 59 em 1444: 78 − 12 − 7)
	var mem := hre.members().filter(func(t): return not hre.is_free_city(t) and not diplomacy.is_elector(t))
	_txt("freecity_label", Loc.s("%d cidades livres", "%d Free Cities") % fc.size())
	_txt("members_label", Loc.f("HRE_MEMBER_STAT", {"NUM": str(mem.size())}, "%d príncipes" % mem.size()))
	_fill("hre_free_cities", "hre_free_cities_grid", fc)
	_fill("hre_members", "hre_members_grid", mem)


func _fill(list_name: String, grid_window: String, tags: Array) -> void:
	var list := _n(list_name)
	if list == null:
		return
	var rows := gui.fill_list(list, grid_window, 1)
	if rows.is_empty():
		return
	var holder: Control = rows[0]
	var g := _grid("gridbox", grid_window)
	var per := maxi(1, int(g[2]))
	var h := ceili(tags.size() / float(per)) * (g[1] as Vector2).y
	holder.custom_minimum_size.y = h
	if holder.get_parent() is Control:
		(holder.get_parent() as Control).custom_minimum_size.y = h
	for i in tags.size():
		var t: String = tags[i]
		var e := _place(holder, "hre_member", g, i)
		if e == null:
			continue
		var sh := e.find_child("member_shield", true, false) as Eu4Gui.Button2
		if sh:
			sh.set_flag(_flag(t))
			sh.tooltip_text = map.country_name(t)
			sh.pressed.connect(func(): country_requested.emit(t))
		var fo := e.find_child("free_city_outliner", true, false)
		if fo:
			fo.visible = hre.is_free_city(t)
		var eo := e.find_child("elector_outliner", true, false)
		if eo:
			eo.visible = diplomacy.is_elector(t)


# ------------------------------------------------------------------ ligas e incidentes (passo 6)
func _leagues() -> void:
	var on := hre.leagues_enabled
	for n in LEAGUE_NODES:
		var c := _n(n)
		if c:
			c.visible = on
	var bg := _n("hre_bg")
	if bg:
		bg.visible = not on
	if not on:
		return
	var ri := _n("hre_religion_icon") as Eu4Gui.Icon
	if ri:
		ri.set_religion(map.religions.get(hre.religion, {}))
	var hi := _n("hre_heretic_religion_icon") as Eu4Gui.Icon
	if hi:
		hi.set_religion(map.religions.get(hre.heretic_religion, {}))
	for pair in [["join_league_button", hre.religion], ["join_heretic_league_button", hre.heretic_religion]]:
		var b := _n(pair[0]) as BaseButton
		if b:
			var why := hre.why_not_join_league(player, pair[1])
			Eu4Gui.set_enabled(b, why == "")
			b.tooltip_text = Loc.s("Entrar na liga (%s)", "Join the league (%s)") % Loc.t(pair[1], pair[1]) + ("\n§R" + why + "§!" if why != "" else "")
	var st := _n("hre_status_icon")
	if st:
		st.tooltip_text = Loc.s("Estado de guerra religiosa", "State of religious war") if hre.league_war >= 0 \
				else Loc.s("Ligas religiosas formadas", "Religious leagues formed")
	_fill_league("hre_league", hre.leagues.get(hre.religion, []), hre.league_leader(hre.religion))
	_fill_league("hre_heretic_league", hre.leagues.get(hre.heretic_religion, []), hre.heretic_leader)


func _fill_league(list_name: String, tags: Array, leader: String) -> void:
	var list := _n(list_name)
	if list == null:
		return
	var rows := gui.fill_list(list, "hre_league_grid", 1)
	if rows.is_empty():
		return
	var holder: Control = rows[0]
	var g := _grid("gridbox", "hre_league_grid")
	var ordered := tags.duplicate()
	if leader in ordered:
		ordered.erase(leader)
		ordered.push_front(leader)
	holder.custom_minimum_size.y = ceili(ordered.size() / float(maxi(1, int(g[2])))) * (g[1] as Vector2).y
	for i in ordered.size():
		var t: String = ordered[i]
		var e := _place(holder, "hre_member", g, i)
		if e == null:
			continue
		var sh := e.find_child("member_shield", true, false) as Eu4Gui.Button2
		if sh:
			sh.set_flag(_flag(t))
			sh.tooltip_text = map.country_name(t) + ("\n" + Loc.s("Líder da liga", "League leader") if t == leader else "")
			sh.pressed.connect(func(): country_requested.emit(t))
		for o in ["free_city_outliner", "elector_outliner"]:
			var x := e.find_child(o, true, false)
			if x:
				x.visible = false


func _incidents() -> void:
	var inc: Dictionary = hre.incident
	var no := _n("no_incidents_label")
	if no:
		no.visible = inc.is_empty()
	_txt("incident_label", hre.incident_name(str(inc.get("key", ""))) if not inc.is_empty() else "")
	var lbl := _n("incident_label")
	if lbl:
		lbl.visible = not inc.is_empty()
	var box := _n("incident_options")
	if box:
		for ch in box.get_children():
			ch.queue_free()
	if not inc.is_empty() and box:
		var key: String = inc["key"]
		var opts := hre.incident_options(key)
		var tally := hre.incident_tally()
		var mine := int(inc["votes"].get(player, -1))
		for i in opts.size():
			var o: int = opts[i]
			var e := gui.build("incident_option_entry")
			if e == null:
				continue
			# a OverlappingElementsBox (format center, spacing 72) vem como HBoxContainer: cada saída ocupa 72 px, centradas
			e.custom_minimum_size = Vector2(72, 48)
			if box is BoxContainer:
				(box as BoxContainer).alignment = BoxContainer.ALIGNMENT_CENTER
				box.add_theme_constant_override("separation", 0)
			box.add_child(e)
			var b := e.find_child("select_button", true, false) as BaseButton
			if b is Eu4Gui.Button2 and gui.sprites.has("GFX_imperial_diet_incident_%d" % o):     # I, II, III
				(b as Eu4Gui.Button2).setup(gui, "GFX_imperial_diet_incident_%d" % o)
			var tip := hre.option_name(key, o) + "\n" + Loc.s("Apoio: %d", "Support: %d") % int(tally.get(o, 0))
			if b:
				b.tooltip_text = tip
				b.pressed.connect(func():
					hre.support(player, o)
					refresh())
			var cb := e.find_child("checkbox", true, false) as Eu4Gui.Button2
			if cb:
				cb.set_frame(1 if mine == o else 0)
				cb.pressed.connect(func():
					hre.support(player, o)
					refresh())
			var sp := e.find_child("support", true, false) as Label
			if sp:
				sp.text = str(int(tally.get(o, 0)))
	var plist := _n("previous_incidents_container")
	if plist:
		var rows := gui.fill_list(plist, "hre_previous_incident", hre.past.size())
		for i in rows.size():
			var p: Dictionary = hre.past[i]
			var nm := (rows[i] as Control).find_child("name", true, false) as Label
			if nm:
				nm.text = hre.incident_name(str(p["key"]))
				Eu4Gui.fit_label(nm)
				nm.tooltip_text = hre.option_name(str(p["key"]), int(p["option"])) if int(p["option"]) >= 0 else Loc.s("Encerrado", "Ended")
				nm.mouse_filter = Control.MOUSE_FILTER_PASS
	var pl := _n("past_incidents_label")
	if pl:
		pl.visible = true


# ------------------------------------------------------------------ voto (hre_vote_box)
func _open_vote() -> void:
	if _vote == null:
		_vote = gui.build("hre_vote_box")
		if _vote == null:
			return
		_vote.set_anchors_preset(Control.PRESET_TOP_LEFT)
		add_child(_vote)
		var c := _vote.find_child("cancel", true, false) as BaseButton
		if c:
			c.pressed.connect(func(): _vote.hide())
	_vote.position = _root.position + Vector2(10, 180)
	_vote.show()
	var list := _vote.find_child("domestictext_relationlist", true, false)
	var cands := hre.candidates()
	cands.sort_custom(func(a, b): return hre.vote_score(player, a) > hre.vote_score(player, b))
	var rows := gui.fill_list(list, "hre_vote_entry", cands.size())
	for i in rows.size():
		var t: String = cands[i]
		var r: Control = rows[i]
		var sh := r.find_child("hre_vote_shield", true, false) as Eu4Gui.Button2
		if sh:
			sh.set_flag(_flag(t))
			sh.tooltip_text = map.country_name(t)
			sh.pressed.connect(func():
				hre.cast_vote(t)
				message.emit(Loc.s("Votamos em %s", "We voted for %s") % map.country_name(t))
				_vote.hide()
				refresh())
		var nm := r.find_child("name", true, false) as Label
		if nm:
			nm.text = map.country_name(t)
			Eu4Gui.fit_label(nm)
		var va := r.find_child("value", true, false) as Label
		if va:
			va.text = "%+d" % roundi(hre.vote_score(player, t))
