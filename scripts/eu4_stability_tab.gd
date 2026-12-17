class_name Eu4StabilityTab
extends RefCounted
## Aba "Estabilidade e Expansão" da tela do país (countrystabilityview.gui): estabilidade com a
## barra de −3 a +3, o botão de aumentar (custo em pontos adm; só para o jogador) e os efeitos
## atuais; cansaço de guerra (barra até MAX_WAR_EXHAUSTION, botão Reduce, seta da mudança mensal).
## O resto da aba (sobre-extensão, colônias, agitação, desastres...) ainda não existe no jogo e
## fica escondido.

const KEEP := ["countryview_bg", "close_button", "window_title", "stability", "stability_icon",
		"stability_negative_progress", "stability_positive_progress", "stability_progress_frame",
		"stability_value", "stability_boost", "warex", "warex_icon", "warex_progress", "warex_progress_frame",
		"warex_progress_value", "reduce_warex", "warex_development_icon", "overex", "overex_icon",
		"overex_progress_value", "sub_title", "national_unrest_icon", "base_unrest_value", "break_country",
		"break_country_progress", "break_country_progress_frame", "revolters_listbox", "show_subject_revolts_label",
		"show_subject_revolts"]
## O que fica atrás da janela "Handle them!" (no EU4 ela cobre o quadro de baixo).
const LIST_PARTS := ["sub_title", "national_unrest_icon", "base_unrest_value", "break_country",
		"break_country_progress", "break_country_progress_frame", "revolters_listbox", "show_subject_revolts_label",
		"show_subject_revolts"]

var view: Eu4CountryView
var root: Control
var _handle: Control               # cv_governmentrebels_handlerebels
var _faction := {}                 # facção aberta na janela "Handle them!" ({} = lista)
var _subject_revolts := false      # show_subject_revolts: também as revoltas dos súditos


func setup(v: Eu4CountryView) -> bool:
	view = v
	root = v._open("countrystabilityview")
	if root == null:
		return false
	for ch in root.get_children():
		if ch is Control and not (String(ch.name) in KEEP):
			(ch as Control).hide()
	var b := root.find_child("stability_boost", true, false) as BaseButton
	if b:
		b.pressed.connect(_on_boost)
	var rw := root.find_child("reduce_warex", true, false) as BaseButton
	if rw:
		rw.pressed.connect(_on_reduce_warex)
	if not Loc.active():
		view._txt(root, "window_title", "Estabilidade e Expansão")
		view._txt(root, "stability", "Estabilidade")
		if b:
			view._set_button_text(b, "Aumentar")
		view._txt(root, "warex", "Cansaço de guerra")
		if rw:
			view._set_button_text(rw, "Reduzir")
	# revoltas (o quadro de baixo do EU4): lista revolters_listbox e a janela "Handle them!"
	_handle = root.find_child("cv_governmentrebels_handlerebels", true, false) as Control
	if _handle:
		_handle.hide()
		var bb := _handle.find_child("back_button", true, false) as BaseButton
		if bb:
			bb.pressed.connect(func(): _faction = {}; _show_handle(false))
		_hide_in(_handle, ["rebels_progress"])
	var sr := root.find_child("show_subject_revolts", true, false) as Eu4Gui.Button2
	if sr:
		sr.set_frame(0)
		sr.pressed.connect(func():
			_subject_revolts = not _subject_revolts
			sr.set_frame(1 if _subject_revolts else 0)
			view.refresh())
	return true


func _label(pos: Vector2, sz: Vector2) -> Label:
	var l := Label.new()
	view.gui.style_label(l, "vic_18")
	l.position = pos
	l.size = sz
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(l)
	return l


func fill(tag: String) -> void:
	var st := view.stability
	if st == null:
		return
	var s := st.of(tag)
	view._txt(root, "stability_value", Stability.fmt(s), st.tooltip(tag))
	var neg := root.find_child("stability_negative_progress", true, false) as Eu4Gui.Progress
	if neg:        # preto por cima do vermelho: o vermelho cresce do centro para a esquerda
		neg.set_value(1.0 - float(maxi(0, -s)) / float(-Stability.MIN))
	var pos := root.find_child("stability_positive_progress", true, false) as Eu4Gui.Progress
	if pos:
		pos.set_value(float(maxi(0, s)) / float(Stability.MAX))
	var b := root.find_child("stability_boost", true, false) as Eu4Gui.Button2
	if b:
		var why := st.why_not(tag) if tag == view.player else Loc.s("Só no seu país", "Only for your country")
		b.visible = tag == view.player
		b.disabled = why != ""
		b.tooltip_text = (Loc.s("Aumentar a estabilidade: %d pontos administrativos",
				"Increase stability: %d administrative power") % st.cost(tag)) + ("\n" + why if why != "" else "")
	_fill_warex(tag)
	_fill_overext(tag)
	_fill_rebels(tag)


## Sobre-extensão (`Cores.overextension`): "N%" com a dica HINT_OVEREXTENSION + efeitos atuais
## (CVIEW_OVEREXTENSION_AFFECTS) ou NO_EFF_NOT_CURR_OVEREXT.
func _fill_overext(tag: String) -> void:
	var c: Cores = view.cores
	for n in ["overex", "overex_icon", "overex_progress_value"]:
		var x := root.find_child(n, true, false) as Control
		if x:
			x.visible = c != null
	if c == null:
		return
	var oe := c.overextension(tag)
	var tip := Loc.t("HINT_OVEREXTENSION_TITLE", "Sobre-extensão") + "\n" + Loc.t("HINT_OVEREXTENSION_TEXT",
			"Cada província que não é núcleo aumenta a sobre-extensão: 1 de desenvolvimento = 1%.")
	var e := c.effects(tag)
	e.erase("prestige")                    # é dos núcleos em terra alheia, não da sobre-extensão
	if e.is_empty() or not view.fmt_mods.is_valid():
		tip += "\n\n" + Loc.t("NO_EFF_NOT_CURR_OVEREXT", "Não estamos sobre-estendidos: nenhum efeito.")
	else:
		tip += "\n\n" + Loc.clean(Loc.t("CVIEW_OVEREXTENSION_AFFECTS", "Efeitos da sobre-extensão atual:")) \
				+ "\n" + str(view.fmt_mods.call(e)).replace(", ", "\n")
	tip += _ae_text(tag)
	view._txt(root, "overex_progress_value", "%d%%" % roundi(oe), tip)
	var ic := root.find_child("overex_icon", true, false) as Control
	if ic:
		ic.tooltip_text = tip


## Cansaço de guerra: barra (valor ÷ máximo), "N/20", botão Reduce e seta da mudança mensal
## (quadros da inflation_arrows_strip: 0 cai muito, 1 cai, 2 parado, 3 sobe, 4 sobe muito;
## APROXIMAÇÃO: o limite de "muito" (±0,1/mês) é do motor).
func _fill_warex(tag: String) -> void:
	var we: WarExhaustion = view.war_exhaustion
	for n in ["warex", "warex_icon", "warex_progress", "warex_progress_frame", "warex_progress_value",
			"reduce_warex", "warex_development_icon"]:
		var c := root.find_child(n, true, false) as Control
		if c:
			c.visible = we != null
	if we == null:
		return
	var v := we.of(tag)
	var mx := we.max_value()
	var pr := root.find_child("warex_progress", true, false) as Eu4Gui.Progress
	if pr:
		pr.set_value(v / mx if mx > 0.0 else 0.0)
	var cur := WarExhaustion.fmt(v)
	var tip := Loc.rich("CV_WAREX_PROGRESS", {"WE": cur, "MAX": str(roundi(mx))},
			"Cansaço de guerra atual: §Y$WE$/$MAX$§!.") if v > 0.0 \
			else Loc.t("CV_WAREX_NONE", "Não temos cansaço de guerra.")
	view._txt(root, "warex_progress_value", Loc.f("WAREX_PROGRESS", {"CURRENT": cur, "MAX": str(roundi(mx))},
			"$CURRENT$/$MAX$"), tip)
	var parts: Array = we.monthly_parts(tag)
	var d := float(parts[0])
	var arrow := root.find_child("warex_development_icon", true, false) as Eu4Gui.Icon
	if arrow:
		arrow.set_frame(0 if d <= -0.1 else 1 if d < 0.0 else 2 if d == 0.0 else 3 if d < 0.1 else 4)
		var lines := [Loc.f("WAREX_DEVELOPMENT", {"VALUE": "%+.2f" % d}, "Mudança mensal do cansaço de guerra: $VALUE$")]
		for p in parts[1]:
			lines.append("%s: %+.2f" % [p[0], float(p[1])])
		lines.append(Loc.s("Perdas em batalha e atrito: +%s por 1000 homens", "Battle and attrition losses: +%s per 1000 men")
				% WarExhaustion.fmt(WarExhaustion.LOSS_PER_THOUSAND))
		arrow.tooltip_text = "\n".join(lines)
	var rw := root.find_child("reduce_warex", true, false) as Eu4Gui.Button2
	if rw:
		var why := we.why_not_reduce(tag) if tag == view.player else Loc.s("Só no seu país", "Only for your country")
		rw.visible = tag == view.player
		Eu4Gui.set_enabled(rw, why == "")
		rw.tooltip_text = (Loc.s("Reduzir o cansaço de guerra em %s: %d pontos diplomáticos",
				"Reduce war exhaustion by %s: %d diplomatic power") % [
				WarExhaustion.fmt(float(Eu4Data.define("NCountry", "WAREXHAUSTION_REDUCTION", 2))), we.reduce_cost(tag)]) \
				+ ("\n" + why if why != "" else "")
	var icon := root.find_child("warex_icon", true, false) as Control
	if icon:
		var t := Loc.t("HINT_WAREXHAUSTION_TITLE", "Cansaço de guerra") + "\n" + Loc.t("HINT_WAREXHAUSTION_TEXT",
				"O cansaço de guerra mostra o quanto o país foi devastado pela guerra. Pode ser reduzido com pontos diplomáticos.")
		var e := we.effects(tag)
		var shown := {}
		for k in WarExhaustion.TIP_KEYS:
			if e.has(k) and float(e[k]) != 0.0:
				shown[k] = e[k]
		if not shown.is_empty() and view.fmt_mods.is_valid():
			t += "\n\n" + str(view.fmt_mods.call(shown)).replace(", ", "\n")
		icon.tooltip_text = t


## Expansão agressiva contra o país (os que têm mais AE e quem já está em coalizão, *) para a dica da
## sobre-extensão (APROXIMAÇÃO do lugar: o quadro de baixo do EU4 é das revoltas).
func _ae_text(tag: String) -> String:
	var co: Coalition = view.diplo.coalition if view.diplo else null
	if co == null:
		return ""
	var lines := []
	for x in co.ae_against(tag):
		var t: String = x[0]
		lines.append("%s: %d%s" % [view.map.country_name(t), roundi(x[1]), " *" if t in co.members_against(tag) else ""])
		if lines.size() >= 10:
			break
	if lines.is_empty():
		lines.append(Loc.s("Nenhuma", "None"))
	var n := co.members_against(tag).size()
	if n > 0:
		lines.append(Loc.s("Coalizão contra nós: %d países", "Coalition against us: %d countries") % n)
	return "\n\n" + Loc.t("aggressive_expansion", "Expansão agressiva") + "\n" + "\n".join(lines)


static func _hide_in(r: Control, names: Array) -> void:
	for n in names:
		var c := r.find_child(n, true, false) as Control
		if c:
			c.hide()


func _show_handle(on: bool) -> void:
	if _handle:
		_handle.visible = on
	for n in LIST_PARTS:
		var c := root.find_child(n, true, false) as Control
		if c:
			c.visible = not on
	view.refresh()


## Revoltas: agitação nacional (global_unrest), quebra do país (províncias ocupadas por rebeldes ÷ metade,
## CV_BREAK_COUNTRY_CITIES) e a lista das facções ativas (countrystabilityview_revolterlistitem) e
## possíveis (_nonactiverevolterlistitem); "Handle them!" abre a janela da facção.
func _fill_rebels(tag: String) -> void:
	var r: Rebels = view.rebels
	if r == null:
		for n in LIST_PARTS:
			var c := root.find_child(n, true, false) as Control
			if c:
				c.hide()
		return
	if not _faction.is_empty():
		_fill_handle(tag)
		return
	view._txt(root, "sub_title", Loc.t("REBELS_AND_POSSIBLE_REBELS", "Rebeldes e possíveis rebeldes"))
	var gu := view.power.modifier(tag, "global_unrest")
	view._txt(root, "base_unrest_value", ("%.1f" % gu).replace(".", Loc.dec),
			Loc.modifier("global_unrest"))
	var ic := root.find_child("national_unrest_icon", true, false) as Control
	if ic:
		ic.tooltip_text = Loc.modifier("global_unrest") + ": " + ("%.1f" % gu).replace(".", Loc.dec)
	var oc := r.occupied_count(tag)
	var half := maxf(1.0, oc.y / 2.0)
	var bp := root.find_child("break_country_progress", true, false)
	if bp is Eu4Gui.Progress:
		(bp as Eu4Gui.Progress).set_value(clampf(oc.x / half, 0.0, 1.0))
	var btip := Loc.f("CV_BREAK_COUNTRY_CITIES", {"NUM": str(oc.x), "OF": str(oc.y)},
			"Os rebeldes ocupam $NUM$ de $OF$ províncias.") + "\n" + Loc.t("CV_BREAK_COUNTRY_DESC",
			"Quando os rebeldes quebram o país, todas as revoltas ativas vencem e impõem as exigências.")
	view._txt(root, "break_country", Loc.t("CV_BREAK_COUNTRY", "Rebeldes quebram o país"), Loc.clean(btip))
	if bp is Control:
		(bp as Control).tooltip_text = Loc.clean(btip)
	var list := root.find_child("revolters_listbox", true, false) as Control
	if list == null:
		return
	view.gui.fill_list(list, "", 0)
	var tip := Loc.t("SHOW_SUBJECT_REVOLTS_DESC", "Mostrar também as revoltas dos súditos.")
	view._txt(root, "show_subject_revolts_label", Loc.t("SHOW_SUBJECT_REVOLTS", "Mostrar revoltas dos súditos"), tip)
	var sr := root.find_child("show_subject_revolts", true, false) as Control
	if sr:
		sr.tooltip_text = tip
	var owners := [tag]
	if _subject_revolts and view.diplomacy:
		for x in view.diplomacy.subjects(tag):
			owners.append(str(x[0]))
	for o in owners:
		for f in r.factions(o):
			var row := view.gui.add_item(list, "countrystabilityview_revolterlistitem" if f["active"]
					else "countrystabilityview_nonactiverevolterlistitem")
			if row:
				_fill_row(row, o, f, o != tag)


## `subject`: revolta num súdito (ícone e escudo do súdito no lugar do "Handle them!").
func _fill_row(row: Control, tag: String, f: Dictionary, subject := false) -> void:
	var r: Rebels = view.rebels
	var sh := row.find_child("revolter_shield", true, false) as Eu4Gui.Button2
	if sh:
		var ft := view.map.flag_texture(str(f["tag"]) if str(f["tag"]) != "" else War.REBELS)
		var img := ft.get_image() if ft else null
		sh.set_flag(ImageTexture.create_from_image(img) if img else null)
		sh.tooltip_text = Loc.t(str(f["type"]) + "_desc", "")
	var name := r.faction_name(tag, f)
	view._txt(row, "name", name, Loc.t(str(f["type"]) + "_desc", ""))
	view._txt(row, "progress_target_name", r.demand_name(tag, f), Loc.clean(Loc.t(
			str(Rebels._val(r.type_tree(str(f["type"])), "demands_description", "")) + "_desc", "")))
	var prov_names := []
	for pid in f["provinces"]:
		prov_names.append("%s: %d%%" % [view.map.provinces[pid].get("name", ""), int(r.progress[pid])])
	view._txt(row, "uprising_progress", "%d%%" % int(f["progress"]), "\n".join(prov_names))
	var at := row.find_child("army_type", true, false) as Eu4Gui.Icon
	if at:
		at.set_frame(0)
	view._txt(row, "army_num", str(int(f["regs"])), Loc.s("Regimentos", "Regiments"))
	_hide_in(row, ["subject_revolter_icon", "subject_revolter_shield"])
	if subject:
		var si := row.find_child("subject_revolter_icon", true, false) as Control
		if si:
			si.show()
		var ss := row.find_child("subject_revolter_shield", true, false) as Eu4Gui.Button2
		if ss:
			ss.show()
			var ft := view.map.flag_texture(tag)
			var img := ft.get_image() if ft else null
			ss.set_flag(ImageTexture.create_from_image(img) if img else null)
			ss.tooltip_text = view.map.country_name(tag)
			ss.pressed.connect(func(): view.show_country(tag))
	if f["active"]:
		var ld := row.find_child("army_leader", true, false) as Control
		if ld:
			ld.visible = bool(f["leader"])
		var oc := r.occupied_count(tag)
		view._txt(row, "controlled_provs", str(int(f["occupied"])), Loc.s("Províncias ocupadas", "Occupied provinces"))
		var pr := row.find_child("progress_target", true, false)
		if pr is Eu4Gui.Progress:
			(pr as Eu4Gui.Progress).set_value(clampf(float(f["occupied"]) / maxf(1.0, oc.y / 2.0), 0.0, 1.0))
	else:
		view._txt(row, "provinces", str(f["provinces"].size()), Loc.s("Províncias com rebeldes", "Provinces with rebels"))
	var b := row.find_child("handlethem", true, false) as BaseButton
	if b:
		b.visible = tag == view.player and not subject
		b.tooltip_text = Loc.t("CV_REBEL_HANDLE_DESC", "Mostrar os meios de lidar com os rebeldes.")
		if not Loc.active():
			view._set_button_text(b, "Lidar com eles!")
		b.pressed.connect(func(): _faction = f; _show_handle(true))


## Ações da janela "Handle them!": as do tipo (handle_action_<x> = yes) e o tratamento severo (do motor,
## vale para todos); núcleo, missionário e cultura têm uma linha por província da facção.
const HANDLE_ACTIONS := [["negotiate", "cv_governmentrebels_handlerebels_acceptdemands"],
		["stability", "cv_governmentrebels_handlerebels_stability"],
		["harsh", "cv_governmentrebels_handlerebels_harshtreatments"],
		["provoke", "cv_governmentrebels_handlerebels_provokerevolt"],
		["build_core", "cv_governmentrebels_handlerebels_buildcore"],
		["send_missionary", "cv_governmentrebels_handlerebels_sendmissionary"],
		["change_culture", "cv_governmentrebels_handlerebels_changeculture"]]


## Janela "Handle them!" (cv_governmentrebels_handlerebels): escudo, nome, tipo, progresso, tamanho,
## efeito de cerco vencido (CV_GOVREBELS_*ONSIEGEWON), exigências (demands_listbox + demand_entry) e as
## ações: aceitar exigências e aumentar a estabilidade funcionam; as outras ficam apagadas.
func _fill_handle(tag: String) -> void:
	var r: Rebels = view.rebels
	var f: Dictionary = {}
	for x in r.factions(tag):       # a facção de novo (pode ter mudado ou acabado)
		if x["type"] == _faction["type"] and x["tag"] == _faction["tag"]:
			f = x
	if f.is_empty():
		_faction = {}
		_show_handle(false)
		return
	_faction = f
	var t := str(f["type"])
	var tree: Variant = r.type_tree(t)
	var sh := _handle.find_child("revolter_shield", true, false) as Eu4Gui.Button2
	if sh:
		var ft := view.map.flag_texture(str(f["tag"]) if str(f["tag"]) != "" else War.REBELS)
		var img := ft.get_image() if ft else null
		sh.set_flag(ImageTexture.create_from_image(img) if img else null)
	view._txt(_handle, "rebels_header", r.faction_name(tag, f), Loc.t(t + "_desc", ""))
	view._txt(_handle, "rebels_info", Loc.t(t + "_title", t), Loc.t(t + "_desc", ""))
	view._txt(_handle, "uprising_progress", "%d%%" % int(f["progress"]))
	var rs := _handle.find_child("rebelsize", true, false) as Eu4Gui.Icon
	if rs:
		rs.set_frame(0)
	view._txt(_handle, "rebelsize_desc", Loc.s("%d regimentos", "%d regiments") % int(f["regs"]))
	var sw: Variant = Rebels._val(tree, "siege_won_effect", null)
	var sw_tip := ""
	if sw is Array and view.effects:
		sw_tip = Loc.t("CV_GOVREBELS_ONSIEGEWON", "Efeitos de cerco vencido") + "\n" + "\n".join(view.effects.describe(sw, tag))
	view._txt(_handle, "onsiegewon_desc", Loc.t("CV_GOVREBELS_HASONSIEGEWON", "Afetam as províncias que tomam")
			if sw is Array else Loc.t("CV_GOVREBELS_HASNOTONSIEGEWON", "Não afetam as províncias que tomam"), Loc.clean(sw_tip))
	var de: Variant = Rebels._val(tree, "demands_enforced_effect", null)
	var de_tip := Loc.t("CV_GOVREBELS_ENFORCEDEMANDS", "Efeitos das exigências impostas")
	if de is Array and view.effects:
		de_tip += "\n" + "\n".join(view.effects.describe(de, tag))
	var ei := _handle.find_child("enforcedemands_icon", true, false) as Control
	if ei:
		ei.tooltip_text = Loc.clean(de_tip)
	var dl := _handle.find_child("demands_listbox", true, false) as Control
	if dl:
		var rows := view.gui.fill_list(dl, "demand_entry", 1)
		if not rows.is_empty():
			var k := str(Rebels._val(tree, "demands_description", ""))
			view._txt(rows[0], "demand_text", r.demand_name(tag, f), Loc.clean(Loc.t(k + "_desc", "") + "\n\n" + de_tip))
			var dt := (rows[0] as Control).find_child("demand_text", true, false) as Control
			if dt:
				dt.mouse_filter = Control.MOUSE_FILTER_PASS
	var hl := _handle.find_child("handle_listbox", true, false) as Control
	if hl == null:
		return
	view.gui.fill_list(hl, "", 0)
	for h in HANDLE_ACTIONS:
		if not (h[0] in ["harsh", "provoke"]) and str(Rebels._val(tree, "handle_action_" + h[0], "no")) != "yes":
			continue
		if h[0] in ["build_core", "send_missionary", "change_culture"]:
			for pid in f["provinces"]:
				_province_action(hl, h, tag, int(pid))
			continue
		var it := view.gui.add_item(hl, h[1])
		if it == null:
			continue
		var b := it.find_child("accept", true, false) as BaseButton
		if b == null:
			continue
		match h[0]:
			"negotiate":
				var why := r.why_not_accept(tag, f)
				Eu4Gui.set_enabled(b, why == "")
				b.tooltip_text = Loc.clean(Loc.t("CV_GOVREBELS_ACCEPTDEMANDS", "Efeitos de aceitar as exigências") + "\n"
						+ "\n".join(view.effects.describe(de, tag) if de is Array and view.effects else [])) \
						+ ("\n\n" + why if why != "" else "")
				b.pressed.connect(func():
					if r.accept_demands(tag, f):
						_faction = {}
						_show_handle(false))
			"stability":
				var st := view.stability
				var why := st.why_not(tag) if st else "—"
				Eu4Gui.set_enabled(b, why == "")
				b.tooltip_text = (Loc.s("Aumentar a estabilidade: %d pontos administrativos",
						"Increase stability: %d administrative power") % st.cost(tag) if st else "") + ("\n" + why if why != "" else "")
				b.pressed.connect(_on_boost)
			"provoke":
				var why := r.why_not_provoke(tag, f)
				Eu4Gui.set_enabled(b, why == "")
				b.tooltip_text = Loc.clean(Loc.f("PROVOKE_REVOLT_INSTANT", {"EXTRA": "%d%%" % roundi(r._d("PROVOKE_REVOLT_SIZE_FACTOR", 0.5) * 100.0),
						"SIZE": str(r.provoke_size(f))}, "Provocar a revolta já: $SIZE$ regimentos.")) \
						+ ("\n\n" + why if why != "" else "")
				b.pressed.connect(func():
					if r.provoke(tag, f):
						_faction = {}
						_show_handle(false))
			"harsh":
				var why := r.why_not_harsh(tag, f)
				Eu4Gui.set_enabled(b, why == "")
				b.tooltip_text = Loc.clean(Loc.f("HARSHTREATMENT_SPEND_DESC", {"MIL": str(r.harsh_cost(tag, f)),
						"REDUCE": str(roundi(r._d("PS_HARSH_TREATMENT_REDUCE", 30.0)))},
						"Gastar $MIL$ pontos militares para reduzir o progresso da revolta em $REDUCE$%.")) \
						+ ("\n\n" + why if why != "" else "")
				b.pressed.connect(func():
					if r.harsh(tag, f):
						view.refresh())


## Linha de uma ação numa província da facção (CV_BUILD_CORE_IN / CV_SEND_MISSIONARY / CV_CHANGE_CULTURE_IN),
## só onde ela faz sentido: sem núcleo do dono, outra religião, outra cultura.
func _province_action(hl: Control, h: Array, tag: String, pid: int) -> void:
	var p: Dictionary = view.map.provinces[pid]
	var c: Dictionary = view.map.countries.get(tag, {})
	var pname := str(p.get("name", ""))
	var text := ""
	var why := ""
	var act := Callable()
	match h[0]:
		"build_core":
			if view.cores == null or not p.has("cores") or tag in p.get("cores", []):
				return
			text = Loc.f("CV_BUILD_CORE_IN", {"PROVINCE": pname}, "Criar núcleo em $PROVINCE$")
			why = view.cores.why_not(tag, pid)
			act = func(): return view.cores.start(tag, pid)
		"send_missionary":
			if view.religion == null or str(p.get("religion", "")) == str(c.get("religion", "")):
				return
			text = Loc.f("CV_SEND_MISSIONARY", {"PROVINCE": pname}, "Enviar missionário a $PROVINCE$")
			why = "" if view.religion.can_send(tag, pid) else Loc.s("Sem missionário livre", "No free missionary")
			act = func(): return view.religion.send(tag, pid)
		"change_culture":
			if view.cultures == null or str(p.get("culture", "")) == str(c.get("primary_culture", "")):
				return
			text = Loc.f("CV_CHANGE_CULTURE_IN", {"PROVINCE": pname}, "Mudar a cultura em $PROVINCE$")
			why = view.cultures.why_not_convert(tag, pid)
			act = func(): return view.cultures.start_conversion(tag, pid)
	var it := view.gui.add_item(hl, h[1])
	if it == null:
		return
	var b := it.find_child("accept", true, false) as BaseButton
	if b == null:
		return
	var l := it.find_child("accept_text", true, false) as Label
	if l:
		l.text = text
		Eu4Gui.fit_label(l)
	else:
		view._set_button_text(b, text)
	Eu4Gui.set_enabled(b, why == "")
	b.tooltip_text = why
	b.pressed.connect(func():
		if act.call():
			view.refresh())


func _on_reduce_warex() -> void:
	if view.war_exhaustion and view.war_exhaustion.reduce(view.player):
		view.refresh()


func _on_boost() -> void:
	if view.stability and view.stability.boost(view.player):
		view.refresh()
