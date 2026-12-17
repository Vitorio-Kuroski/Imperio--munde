class_name Eu4ProvinceView
extends Control
## Tela da província do EU4 (provinceview.gui), no lugar do painel de texto da esquerda, como o
## EU4 a mostra em telas de 768 px: abas província/estado (a do estado apagada), faixa com o nome,
## a cidade-capital (history/provinces `capital`), área e região e o terreno num ícone pequeno no
## meio da faixa; imposto/produção/efetivo com os botões de desenvolver (só na província do
## jogador) e o custo, desenvolvimento, renda, núcleos e reivindicações (escudos), agitação e
## autonomia (o jogo ainda não tem: "---" e 0%), religião (com o ícone), cultura, Sacro Império;
## província de outro país: escudo, nome, opinião dele sobre o jogador, governo, tecnologia
## militar e o botão Diplomacia (abre a aba Diplomacia do país); militar: efetivo, suprimento
## (`Army.supply_limit`), marinheiros, forte (nível, guarnição = 1000 × nível), objetivo;
## comércio: produto (ícone e preço), nó, poder e valor; construções e instituições.
## O resto fica escondido (só os elementos de KEEP aparecem).

signal closed
signal owner_requested(tag: String)
signal siege_requested(pid: int)           # open_siege_window: janela de cerco
signal diplomacy_requested(tag: String)   # botão Diplomacia da província de outro país
signal hre_requested                      # hre_button: tela do Sacro Império

## Elementos do .gui que aparecem (os outros e as janelas sem nenhum deles ficam escondidos).
const KEEP := ["provinceview_bg", "provinceview_foreign_bg", "trade_icon", "military_icon", "institution_icon",
		"province_banner", "provincename", "capitalname", "area_name", "region_name", "have_capital", "close_button",
		"province_tab_button", "states_tab_button", "tax_base_increase_button", "prod_base_increase_button",
		"mp_base_increase_button", "improve_icon", "improve_value", "claims_title", "cores_box", "unrest_title",
		"unrest_value", "local_autonomy_title", "local_autonomy_value", "inc_autonomy_button", "dec_autonomy_button",
		"sailor", "sailor_value", "building_fort", "no_building_fort", "province_view_fort_nr_bg", "fort_number",
		"maintenance_icon", "fort_maintenance_checkbox", "defensiveness_icon", "defensiveness_value",
		"garrison_value", "open_siege_window", "select_allied_objective", "shield", "country_name", "opinion_box", "government_type_icon",
		"miltech_icon", "miltech_value", "button_diploaction",
		"tax_base_icon", "tax_base_value", "prod_base_icon", "prod_base_value", "mp_base_icon", "mp_base_value",
		"development_icon", "development_value", "tax", "tax_value", "production", "production_value", "total",
		"total_value", "religion_title", "religion", "religion_icon", "culture_title", "culture", "hre_icon", "hre_button",
		"demographics_header", "military_header", "trade_header", "manpower", "manpower_value", "supply",
		"supply_value", "goodsproduced", "goodsproduced_value", "resource_icon", "resource_price_value",
		"resource_price_gold", "tradenode_button", "modifiers", "tradepower", "tradepower_value", "tradevalue",
		"tradevalue_value", "add_core_button", "abandon_core_button", "move_capital", "change_culture_button"] + EXTRA_KEEP
## O que o print do EU4 (Estocolmo, layout de 768) mostra além do antigo: devastação e saque no alto, fila com os
## botões de recrutar, placar da província, rebelde provável, botão da religião, pizza do comércio e a janela das
## construções (buildings_window) com as vagas e os "Province Values".
const EXTRA_KEEP := ["devastation_icon", "devastation_value", "loot_icon", "loot_progress", "loot_progress_frame",
		"buildings_button", "queue_header", "land_amount", "land_amount_icon", "naval_amount", "naval_amount_icon",
		"build_landunit_button", "build_navy_button", "build_merc_button", "warscore_icon", "warscore_value",
		"likely_rebel_shield", "religion_button", "religion_icon", "trade_pie", "trade_pie_overlay", "trade_shield",
		"provinceview_building_bg", "province_improvements_label", "province_values_label", "expand_infrastructure_button",
		"reduce_infrastructure_button", "naval_forcelimit_icon", "naval_forcelimit_value", "land_forcelimit_icon",
		"land_forcelimit_value", "province_governing_cost_icon", "capacity_value", "build_allowed_icon",
		"build_allowed_value", "build_cost_modifier_icon", "build_cost_modifier", "build_time_modifier_icon",
		"build_time_modifier", "center_of_trade_icon", "building_close_button",
		# janela das instituições (institutions_window, aberta pelo institution_icon), como o print do EU4
		"institutions_window", "header_label", "growth_mod", "institutions", "institution_close_button"]
## Grade das vagas de construção na general_buildings_window (o motor monta; medida no print do EU4: origem do ícone
## (43, 49), passo 64 × 64, 4 por fileira — medida pixel a pixel no print do EU4 de Estocolmo em 1366 × 768). APROXIMAÇÃO.
const SLOT_ORIGIN := Vector2(43, 49)   # moldura verde da 1ª vaga em (525, 361) da tela de 768 no print do EU4
const SLOT_STEP := Vector2(64, 64)     # medido no print do EU4 de Estocolmo (1366 × 768): as vagas do fundo
## Opacidade da moldura verde das vagas livres, medida no print do EU4 de Estocolmo.
const CANBUILD_ALPHA := 0.5
const SLOT_COLS := 4
signal build_requested                    # build_landunit/navy_button: abre a tela "construir"
## Subjanelas que o jogo ainda não usa (têm elementos com os mesmos nomes dos de KEEP).
const HIDE_WINDOWS := ["state_window", "great_projects_window", "natives_buildings_window",
		"natives_buildings_window_large", "select_building", "select_building_large", "history_window", "change_culture_view", "build_army_view", "build_navy_view",
		"client_state_selection", "transfer_occupation_window", "tradegoods_province_window",
		"allied_objectives_list"]
## Aba do estado (state_window): o que aparece. Estados, éditos, prosperidade e capacidade de
## governo ainda não existem (os botões ficam apagados).
const STATE_KEEP := ["states_view_bg", "state_name", "income_label", "income_value", "edict_icon", "current_edict",
		"view_edicts_button", "make_state", "abandon_state", "core_all", "governing_capacity_label", "governing_capacity_value",
		"current_edict_effect", "sort_state_core", "sort_state_province_name",
		"sort_state_shield", "sort_state_development", "sort_state_religion", "sort_state_province_culture",
		"sort_state_unrest", "sort_state_fort", "sort_state_devastation", "provinces_listbox",
		# como o print do EU4 da Suécia (Östra Svealand): faixa do édito, ícone de estado/território, prosperidade,
		# concentrar desenvolvimento e centralizar (apagados: ainda não existem)
		"edict_overlay", "is_state", "is_territory", "prosperity_progress_frame", "prosperity_progress", "prosperity",
		"concentrate_development", "centralize_state"]
## Posição da state_window no layout de 768 px (positionType state_view_lowres_pos; o EU4 a move).
const STATE_LOWRES_Y := 17.0
## Os valores de imposto/produção/efetivo ficam em y = 0 no .gui; o EU4 os desce para a linha dos
## ícones (positionType development_value_vertical_position_not_exploitable).
const DEV_VALUE_Y := 68.0

var manpower: Manpower             # main.gd define (efetivo das províncias)
var gui: Eu4Gui
var map: MapView
var institutions: Institutions
var terrain_tip: Callable          # rótulo do terreno -> texto extra (main.gd)
var army: Army                     # main.gd define (suprimento)
var siege: Siege                   # forte e guarnição
var autonomy: Autonomy             # autonomia local (botões e valor)
var fmt_mods := Callable()         # main.gd define (efeitos em texto)
var states: States                 # main.gd define (estados, éditos)
var espionage: Espionage           # main.gd define (prazo das reivindicações)
var unrest: Unrest                 # agitação (valor e dica)
var core_maker: Cores              # criar núcleo (add_core_button)
var cultures: Cultures             # converter a cultura (change_culture_button)
var construction: Construction     # desenvolver
var power: MonarchPower            # tecnologia militar, jogador
var diplo: DiploActions            # opinião
var pid := -1
var _win: Control
var _terrain_small: TextureRect    # terreno no meio da faixa (o EU4 em 768 px não mostra a imagem grande)
var _capitals := {}                # pid -> cidade-capital (history/provinces)
var _flags := {}                   # tag -> ImageTexture (o recorte do escudo não aceita AtlasTexture)
var _off := ""                     # dica dos controles que ainda não existem
var state_mode := false            # aba do estado (área) em vez da província
var buildings_open := true         # janela das construções (buildings_button), aberta como no print do EU4
## Brilho da barra de presença das instituições: no print do EU4 ~43% da textura em r/g/b (medido).
const PROGRESS_SHADE := 0.43
var institutions_open := false     # janela das instituições (institution_icon); fecha a das construções
var rebels: Rebels                 # main.gd define (rebelde provável)
var peace: Peace                   # main.gd define (placar da província)
var navy: Navy                     # main.gd define (marinheiros, navios em construção)
var _slots: Array = []             # building_progress_entry das vagas
var _state: Control
var _state_sort := "name"          # o EU4 abre ordenado pelo nome (Bergslagen, Stockholm, Åland)
var _state_desc := false


func setup(g: Eu4Gui, m: MapView, inst: Institutions) -> bool:
	gui = g
	map = m
	institutions = inst
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var w := g.find_window("provinceview")
	if w.is_empty():
		return false
	_win = g.build("provinceview")
	if _win == null:
		return false
	add_child(_win)
	# posição de quando a tela está aberta (show_position; a "position" é a de fora da tela)
	var sp := Eu4Gui._vec(w, "show_position")
	var sz := Eu4Gui._vec(w, "size")
	_win.offset_left = sp.x
	_win.offset_top = sp.y
	_win.offset_right = sp.x + sz.x
	_win.offset_bottom = sp.y + sz.y
	_keep_only(_win)
	for n in HIDE_WINDOWS:
		var x := _n(n)
		if x:
			x.hide()
	for n in ["tax_base_value", "prod_base_value", "mp_base_value"]:
		var l := _n(n)
		if l:
			var h := l.offset_bottom - l.offset_top
			l.offset_top = DEV_VALUE_Y
			l.offset_bottom = DEV_VALUE_Y + h
	var close := _n("close_button") as BaseButton
	if close:
		close.pressed.connect(func():
			hide()
			closed.emit())
		close.tooltip_text = Loc.t("CLOSE", "Fechar")
	if not Loc.active():        # com a localização do EU4, os rótulos já vêm do .gui (TAX, HEADER_TRADE...)
		_txt("demographics_header", "Demografia")
		_txt("military_header", "Militar")
		_txt("trade_header", "Comércio")
		_txt("tax", "Imposto:")
		_txt("production", "Produção:")
		_txt("total", "Total:")
		_txt("religion_title", "Religião")
		_txt("culture_title", "Cultura")
		_txt("manpower", "Efetivo:")
		_txt("supply", "Suprimento:")
		_txt("goodsproduced", "Bens produzidos:")
		_txt("tradepower", "Poder comercial:")
		_txt("tradevalue", "Valor comercial:")
	_tip("tax_base_icon", Loc.t("BASE_TAX", "Imposto base"))
	_tip("prod_base_icon", Loc.t("BASE_PRODUCTION", "Produção base"))
	_tip("mp_base_icon", Loc.t("BASE_MANPOWER", "Efetivo base"))
	_tip("development_icon", Loc.t("DEVELOPMENT", "Desenvolvimento"))
	_off = Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	_setup_state()
	var bbt := _n("buildings_button") as BaseButton
	if bbt:
		bbt.tooltip_text = Loc.t("LEDGER_BUILDINGS", "Construções")
		bbt.pressed.connect(func():
			buildings_open = not buildings_open
			if buildings_open:
				institutions_open = false
			show_province(pid))
	var iib := _n("institution_icon") as BaseButton         # abre/fecha a janela das instituições
	if iib:
		iib.pressed.connect(func():
			institutions_open = not institutions_open
			if institutions_open:
				buildings_open = false
			show_province(pid))
	var icl := _n("institution_close_button") as BaseButton
	if icl:
		icl.pressed.connect(func():
			institutions_open = false
			show_province(pid))
	var bcl := _n("building_close_button") as BaseButton   # o X da janela das construções (print do EU4)
	if bcl:
		bcl.pressed.connect(func():
			buildings_open = false
			show_province(pid))
	for bn in ["build_landunit_button", "build_navy_button"]:
		var bu := _n(bn) as BaseButton
		if bu:
			bu.tooltip_text = Loc.t("MACRO_BUILD", "Construir") if bn == "build_navy_button" else Loc.t("RECRUIT", "Recrutar")
			bu.pressed.connect(func(): build_requested.emit())
	for bn in ["build_merc_button", "expand_infrastructure_button", "reduce_infrastructure_button"]:
		var bu := _n(bn) as BaseButton
		if bu:
			Eu4Gui.set_enabled(bu, false)
			bu.tooltip_text = _off
	for n in ["select_allied_objective"]:
		var b := _n(n) as BaseButton
		if b:
			Eu4UnitPanel._set_enabled(b, false)
			b.tooltip_text = _off
	var ccb := _n("change_culture_button") as BaseButton
	if ccb:
		ccb.pressed.connect(func():
			if cultures == null or power == null or pid < 0:
				return
			if cultures.converting.has(pid):
				cultures.cancel_conversion(pid)
			else:
				cultures.start_conversion(power.player, pid)
			show_province(pid))
	var mcb := _n("move_capital") as BaseButton
	if mcb:
		mcb.pressed.connect(func():
			if core_maker and power and pid >= 0 and core_maker.move_capital(power.player, pid):
				show_province(pid))
	var abb := _n("abandon_core_button") as BaseButton
	if abb:
		abb.pressed.connect(func():
			if core_maker and power and pid >= 0 and core_maker.abandon(power.player, pid):
				show_province(pid))
	var hb := _n("hre_button") as BaseButton
	if hb:
		hb.pressed.connect(func(): hre_requested.emit())
	var acb := _n("add_core_button") as BaseButton
	if acb:
		acb.pressed.connect(func():
			if core_maker and power and pid >= 0 and core_maker.start(power.player, pid):
				show_province(pid))
	for ab in [["inc_autonomy_button", true], ["dec_autonomy_button", false]]:
		var b := _n(ab[0]) as BaseButton
		if b:
			b.pressed.connect(func():
				if autonomy and power and pid >= 0 and autonomy.change(power.player, pid, ab[1]):
					show_province(pid))
	var cb := _n("fort_maintenance_checkbox") as BaseButton
	if cb:              # marcada = forte mantido; desmarcar desativa (mothball)
		cb.button_pressed = true
		cb.pressed.connect(func():     # o .gui pode trazer como botão comum: alterna pelo estado
			if siege and power and pid >= 0:
				siege.set_mothballed(power.player, pid, not siege.mothballed.has(pid))
				show_province(pid))
	var sb := _n("open_siege_window") as BaseButton
	if sb:
		sb.pressed.connect(func():
			if pid >= 0:
				siege_requested.emit(pid))
	_txt("select_allied_objective", Loc.t("NO_OBJECTIVE", "Sem objetivo"))
	for kind in [["tax_base_increase_button", "tax"], ["prod_base_increase_button", "production"],
			["mp_base_increase_button", "manpower"]]:
		var b := _n(kind[0]) as BaseButton
		if b:
			b.pressed.connect(func():
				if construction and power and pid >= 0 and construction.develop(power.player, pid, kind[1]):
					show_province(pid))
	var dip := _n("button_diploaction") as BaseButton
	if dip:
		dip.pressed.connect(func():
			if pid >= 0 and map.provinces[pid]["owner"] != "":
				diplomacy_requested.emit(map.provinces[pid]["owner"]))
	var big := _n("province_terrain")
	if big:
		big.hide()                 # a imagem grande só aparece no layout alto do EU4
	var banner := _n("province_banner")
	if banner:
		_terrain_small = TextureRect.new()
		_terrain_small.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_terrain_small.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_terrain_small.size = Vector2(26, 26)
		_terrain_small.mouse_filter = Control.MOUSE_FILTER_STOP
		banner.get_parent().add_child(_terrain_small)
		var bw: float = banner.size.x
		_terrain_small.position = banner.position + Vector2(bw * 0.5 - 2, (banner.size.y - 26) * 0.5 + 1)
	if banner:
		banner.mouse_filter = Control.MOUSE_FILTER_STOP
		banner.gui_input.connect(func(e: InputEvent):
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and pid >= 0:
				var o: String = map.provinces[pid]["owner"]
				if o != "":
					owner_requested.emit(o))
	hide()
	return true


## Aba do estado: a state_window na posição do layout de 768 px, por cima do resto da tela (só as
## abas e o botão de fechar, no recorte do fundo, ficam de fora); os elementos de STATE_KEEP.
func _setup_state() -> void:
	_state = _n("state_window")
	var tabs := [["province_tab_button", false], ["states_tab_button", true]]
	for t in tabs:
		var b := _n(t[0]) as BaseButton
		if b:
			b.disabled = false
			b.pressed.connect(func():
				state_mode = t[1]
				show_province(pid))
	if _state == null:
		var sb := _n("states_tab_button") as BaseButton
		if sb:
			Eu4Gui.set_enabled(sb, false)
		return
	_state.position.y = STATE_LOWRES_Y
	_state.get_parent().move_child(_state, -1)
	for ch in _state.get_children():     # (o _keep_only escondeu tudo lá dentro, até a VBox das listas)
		if ch is Control:
			(ch as Control).visible = String(ch.name) in STATE_KEEP
			if ch.visible:
				for d in ch.find_children("*", "Control", true, false):
					(d as Control).visible = true
	# a provinces_listbox tem 220 px de largura no .gui, mas o EU4 não recorta as linhas (300 px +
	# as colunas até x = 450): aqui a lista vai até a borda do fundo
	var pl := _state.find_child("provinces_listbox", true, false) as Control
	if pl:
		pl.size.x = 465.0                # sp_devastation vai até x 430 + 32
	for n in ["view_edicts_button", "make_state", "core_all"]:
		var b := _state.find_child(n, true, false) as BaseButton
		if b:
			Eu4Gui.set_enabled(b, false)
			b.tooltip_text = Loc.t({"view_edicts_button": "VIEW_STATE_EDICTS", "make_state": "MAKE_STATE",
					"core_all": "CORE_ALL"}[n], "") + "\n" + _off
	var sorts := {"sort_state_core": "core", "sort_state_province_name": "name", "sort_state_shield": "owner",
			"sort_state_development": "development", "sort_state_religion": "religion",
			"sort_state_province_culture": "culture", "sort_state_unrest": "unrest", "sort_state_fort": "fort",
			"sort_state_devastation": ""}
	for n in sorts:
		var b := _state.find_child(n, true, false) as BaseButton
		if b == null:
			continue
		var key: String = sorts[n]
		if key == "":          # agitação e devastação não existem
			b.tooltip_text = _off
			continue
		b.pressed.connect(func():
			_state_desc = not _state_desc if _state_sort == key else key in ["development", "fort", "core", "unrest"]
			_state_sort = key
			show_province(pid))
	if not Loc.active():
		_stxt("sort_state_province_name", "Nome")
		_stxt("sort_state_province_culture", "Cultura")


func _stxt(name: String, text: String, tip := "") -> void:
	var c := _state.find_child(name, true, false) as Control
	if c is Label:
		(c as Label).text = text
		Eu4Gui.fit_label(c as Label)
	elif c is BaseButton:
		var l := c.get_node_or_null("Text") as Label
		if l:
			l.text = text
	if c and tip != "":
		c.tooltip_text = tip
		c.mouse_filter = Control.MOUSE_FILTER_PASS


## Eficiência do imposto da província: a local + a do país (`Economy.local_tax_efficiency`).
func _tax_eff(p: Dictionary) -> float:
	if power == null or power.economy == null or str(p.get("owner", "")) == "":
		return 1.0 + map.building_mod(p, "local_tax_modifier")
	return maxf(0.0, power.economy.local_tax_efficiency(p) + power.modifier(str(p["owner"]), "global_tax_modifier"))


## Renda mensal da província (impostos + produção), como na aba da província.
func _income(p: Dictionary) -> float:
	var gid: String = p.get("trade_goods", "")
	var price := float(map.trade_goods[gid]["price"]) if map.trade_goods.has(gid) else 0.0
	return int(p.get("base_tax", 0)) * _tax_eff(p) / 12.0 \
			+ (power.economy.province_production(p) if power and power.economy else map.trade_value(p) / 12.0)


## Aba do estado: nome da área, renda das províncias do dono nela, "No Edict" e a lista das
## províncias da área (state_province_entry) com núcleo, dono, desenvolvimento, religião, cultura,
## agitação/devastação (ainda não existem: 0) e forte; clicar no nome mostra a província.
func _fill_state(id: int) -> void:
	var p: Dictionary = map.provinces[id]
	var owner: String = p["owner"]
	var aid: String = p.get("area", "")
	var area_nm: String = map.areas[aid]["name"] if map.areas.has(aid) else str(p["name"])
	_stxt("state_name", Loc.clean(Loc.f("STATE_OF", {"NAME": area_nm}, "Estado de $NAME$")))
	var provs := []
	var inc := 0.0
	for q in map.provinces:
		if q.get("sea", false) or (aid != "" and q.get("area", "") != aid) or (aid == "" and int(q["id"]) != id):
			continue
		provs.append(q)
		if owner != "" and q["owner"] == owner:
			inc += _income(q)
	var oname: String = map.countries.get(owner, {}).get("name", "—")
	_stxt("income_label", Loc.clean(Loc.f("STATE_INCOME_LABEL", {"OWNER": oname}, "Renda do estado ($OWNER$):")).replace("@", ""))
	_stxt("income_value", _num(inc), Loc.s("Impostos + produção das províncias de %s na área, por mês",
			"Tax + production of %s's provinces in the area, per month") % oname)
	_fill_state_buttons(id, owner, inc)
	var key := _state_sort
	var desc := _state_desc
	var val := func(q: Dictionary) -> Variant:
		match key:
			"name": return str(q["name"])
			"owner": return str(q["owner"])
			"religion": return str(q.get("religion", ""))
			"culture": return str(q.get("culture", ""))
			"fort": return siege.fort_level(int(q["id"])) if siege else 0
			"unrest": return unrest.of(int(q["id"])) if unrest else 0.0
			"core": return 1 if owner in q.get("cores", [q["owner"]]) else 0
		return int(q["development"])
	provs.sort_custom(func(a, b):
		var va: Variant = val.call(a)
		var vb: Variant = val.call(b)
		if va == vb:
			return int(a["id"]) < int(b["id"])
		return va > vb if desc else va < vb)
	var list := _state.find_child("provinces_listbox", true, false) as Control
	var rows := gui.fill_list(list, "state_province_entry", provs.size())
	for i in rows.size():
		_state_row(rows[i], provs[i], owner)


## Estado ou território, capacidade de governo, édito, prosperidade e os botões da aba (só nas terras do jogador).
func _fill_state_buttons(id: int, owner: String, inc: float) -> void:
	_stxt("current_edict", Loc.t("NO_CURRRENT_EDICT", "Nenhum édito"), _off)
	for n in ["concentrate_development", "centralize_state"]:
		_state_button(n, power != null and owner == power.player, _off, Callable(), false)
	if states == null or owner == "":
		for n in ["make_state", "abandon_state", "core_all", "view_edicts_button"]:
			_state_button(n, false, "", Callable())
		return
	var p: Dictionary = map.provinces[id]
	var area := states.area_of(p)
	var mine := power != null and owner == power.player
	var on := states.is_state(owner, area)
	var key := owner + "|" + area
	var title := "TERRITORY_OF"
	if on:
		title = "CAPITAL_STATE_OF" if area == states._capital_area(owner) else "STATE_OF"
	_stxt("state_name", Loc.clean(Loc.f(title, {"NAME": states.area_name(area)},
			{"TERRITORY_OF": "Território de $NAME$", "CAPITAL_STATE_OF": "Estado da capital $NAME$", "STATE_OF": "Estado de $NAME$"}[title])))
	var ist := _state.find_child("is_state", true, false) as Control
	if ist:
		ist.visible = on
	var itr := _state.find_child("is_territory", true, false) as Control
	if itr:
		itr.visible = not on
	var pr := _state.find_child("prosperity_progress", true, false) as Eu4Gui.Progress
	if pr:
		pr.set_value(float(states.prosperity.get(key, 0.0)) / 100.0)
	for n in ["prosperity_progress", "prosperity_progress_frame", "prosperity"]:
		var c := _state.find_child(n, true, false) as Control
		if c:
			c.visible = on
			c.tooltip_text = Loc.s("Prosperidade: %d%%", "Prosperity: %d%%") % roundi(float(states.prosperity.get(key, 0.0)))
			c.mouse_filter = Control.MOUSE_FILTER_PASS
	var cost := 0.0
	for q in states.provinces(owner, area):
		cost += states.province_cost(map.provinces[q])
	_stxt("governing_capacity_label", Loc.t("GOVERNING_CAPACITY", "Capacidade de governo"))
	_stxt("governing_capacity_value", _num(cost),                # o custo do estado, como o EU4 (0.24 em Östra Svealand)
			states.capacity_text(owner, fmt_mods))
	var up := states.maintenance(owner, area)
	_stxt("income_value", _num(inc - up), Loc.s("Impostos e produção: %s\nManutenção do estado: −%s\nProsperidade: %d%%",
			"Tax and production: %s\nState maintenance: −%s\nProsperity: %d%%") % [_num(inc), _num(up), roundi(float(states.prosperity.get(key, 0.0)))])
	var ed := states.edict_of(owner, area)
	if ed != "":
		_stxt("current_edict", States.edict_name(ed))
	_stxt("current_edict_effect", str(fmt_mods.call(states.edict_mods(ed))) if ed != "" and fmt_mods.is_valid() else "")
	var why := states.why_not_make(owner, area)
	_state_button("make_state", mine and not on, Loc.s("Tornar estado: a autonomia mínima cai para 50%%, e para 0%% com núcleo pleno.\nCusto de governo sobe para cerca de %d.",
			"Make state: minimum autonomy drops to 50%%, and to 0%% with full cores.\nGoverning cost rises to about %d.") % roundi(cost * 2.0) + ("\n" + why if why != "" else ""),
			func(): states.make(owner, area), why == "")
	why = states.why_not_abandon(owner, area)
	_state_button("abandon_state", mine and on, Loc.s("Voltar a território: os núcleos plenos viram territoriais",
			"Turn back into a territory: full cores become territorial") + ("\n" + why if why != "" else ""),
			func(): states.abandon(owner, area), why == "")
	var todo := []
	var adm := 0
	for q in states.provinces(owner, area):
		if states.is_territorial(owner, map.provinces[q]):
			todo.append(q)
			adm += core_maker.upgrade_cost(owner, q) if core_maker else 0
	_state_button("core_all", mine and on and not todo.is_empty(), Loc.s("Tornar plenos %d núcleo(s): %d pontos administrativos",
			"Make %d core(s) full: %d administrative power") % [todo.size(), adm], func():
		for q in todo:
			core_maker.upgrade(owner, q), core_maker != null and power.points(owner, "adm") >= adm)
	_state_button("view_edicts_button", mine and on, Loc.s("Escolher um édito: +200% da manutenção do estado, por pelo menos 12 meses",
			"Choose an edict: +200% state maintenance, for at least 12 months"), func(): _edict_menu(owner, area))


func _state_button(n: String, show: bool, tip: String, f: Callable, on := true) -> void:
	var b := _state.find_child(n, true, false) as BaseButton if _state else null
	if b == null:
		return
	b.visible = show
	if not show:
		return
	Eu4Gui.set_enabled(b, on)
	b.tooltip_text = tip
	for c in b.pressed.get_connections():
		b.pressed.disconnect(c["callable"])
	if on and f.is_valid():
		b.pressed.connect(func():
			f.call()
			refresh_open())


## Refaz a tela aberta (estado, núcleo ou édito mudou).
func refresh_open() -> void:
	if visible and pid >= 0:
		show_province(pid)


## Menu com os éditos possíveis e os efeitos de cada um.
func _edict_menu(tag: String, area: String) -> void:
	var m := PopupMenu.new()
	var ids := [""] + states.edict_list(tag)
	for i in ids.size():
		var id: String = ids[i]
		var t := Loc.s("Nenhum édito", "No edict") if id == "" else States.edict_name(id)
		if id != "" and fmt_mods.is_valid():
			t += " — " + str(fmt_mods.call(states.edict_mods(id)))
		m.add_item(t, i)
		var why := states.why_not_edict(tag, area, id)
		m.set_item_disabled(i, why != "")
		m.set_item_tooltip(i, why)
	m.id_pressed.connect(func(i: int):
		states.enact(tag, area, ids[i])
		refresh_open())
	m.popup_hide.connect(m.queue_free)
	add_child(m)
	m.position = Vector2i(get_viewport().get_mouse_position())
	m.popup()


func _state_row(row: Control, q: Dictionary, owner: String) -> void:
	var qid := int(q["id"])
	var qo: String = q["owner"]
	var core: bool = owner != "" and owner in q.get("cores", [qo] if qo != "" else [])
	var ci := row.find_child("core_status", true, false) as Control
	if ci:
		ci.visible = core
		ci.tooltip_text = (Loc.s("Núcleo territorial", "Territorial core") if states and states.is_territorial(owner, q) else Loc.t("CORE", "Núcleo")) \
				+ ": " + str(map.countries.get(owner, {}).get("name", owner))
	var nm := row.find_child("name", true, false) as Label
	if nm:
		nm.text = str(q["name"])
		Eu4Gui.fit_label(nm)
	var ov := row.find_child("name_overlay", true, false) as BaseButton
	if ov:
		ov.pressed.connect(func(): show_province(qid))
		ov.tooltip_text = str(q["name"])
	var sh := row.find_child("owner", true, false) as Eu4Gui.Button2
	if sh:
		sh.visible = qo != ""
		if qo != "":
			sh.set_flag(_flag(qo))
		sh.tooltip_text = str(map.countries.get(qo, {}).get("name", ""))
		sh.pressed.connect(func():
			if qo != "":
				owner_requested.emit(qo))
	Eu4CountryView._hide(row, "trade_company_icon")
	var dv := row.find_child("development", true, false) as Label
	if dv:
		dv.text = str(int(q["development"]))
	var rid: String = q.get("religion", "")
	var ri := row.find_child("religion", true, false) as Eu4Gui.Icon
	if ri:
		ri.set_religion(map.religions.get(rid, {}))
		ri.tooltip_text = str(map.religions.get(rid, {}).get("name", ""))
	var cu := row.find_child("culture", true, false) as Label
	if cu:
		var cid: String = q.get("culture", "")
		cu.text = str(map.cultures[cid]["name"]) if map.cultures.has(cid) else "—"
		Eu4Gui.fit_label(cu)
	for n in ["sp_unrest", "sp_devastation"]:
		var l := row.find_child(n, true, false) as Label
		if l:
			# como o print do EU4: "-10%" (truncado, com %), verde quando não é ruim, vermelho quando é
			var v := 0.0
			if n == "sp_unrest" and unrest:
				v = unrest.of(int(q["id"]))
				l.tooltip_text = unrest.tooltip(int(q["id"]))
			elif n == "sp_devastation" and map.devastation:
				v = map.devastation.of(int(q["id"]))
				l.tooltip_text = map.devastation.tooltip(int(q["id"]))
			if (n == "sp_unrest" and unrest) or (n == "sp_devastation" and map.devastation):
				l.text = "%d%%" % int(v)
				l.add_theme_color_override("font_color", Eu4Gui.TEXT_RED if v > 0.0 else Eu4Gui.TEXT_GREEN)
			else:
				l.text = ("%.1f" % 0.0).replace(".", Loc.dec) if n == "sp_unrest" else "0"
				l.tooltip_text = _off
			l.mouse_filter = Control.MOUSE_FILTER_PASS
	var fl := row.find_child("fort_level", true, false) as Label
	if fl:
		var lvl := siege.fort_level(qid) if siege else 0
		fl.text = str(lvl)                           # o EU4 mostra 0 sem forte


## Esconde tudo o que não está em KEEP; uma janela fica visível se algo dentro dela fica.
func _keep_only(c: Control) -> bool:
	var any := false
	for ch in c.get_children():
		if not (ch is Control):
			continue
		var name := String(ch.name)
		var keep := name in KEEP
		if not keep and ch.get_child_count() > 0 and not (ch is BaseButton):
			keep = _keep_only(ch)
		ch.visible = keep
		any = any or keep
	return any


func _n(name: String) -> Control:
	return _win.find_child(name, true, false) as Control


func _txt(name: String, text: String) -> void:
	var c := _n(name)
	if c is Label:
		(c as Label).text = text
	elif c is BaseButton:
		var l := c.get_node_or_null("Text") as Label
		if l == null:
			l = Label.new()
			l.name = "Text"
			l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			gui.style_label(l, "vic_18")
			c.add_child(l)
		l.text = text


func _tip(name: String, text: String) -> void:
	var c := _n(name)
	if c:
		c.tooltip_text = text


func _show(name: String, on: bool) -> void:
	var c := _n(name)
	if c:
		c.visible = on


static func _num(x: float) -> String:
	return ("%.2f" % x).replace(".", Loc.dec)


## Cidade-capital da província (`capital` do history/provinces; sem ela, o nome da província).
func _capital_of(id: int) -> String:
	if _capitals.is_empty():
		var re := RegEx.create_from_string("^\\s*(\\d+)")
		for fname in Eu4Data.folder("history/provinces"):
			var m := re.search(str(fname))
			if m == null:
				continue
			var k := int(m.get_string(1))
			if _capitals.has(k):
				continue
			for kv in Eu4Data.folder("history/provinces")[fname]:
				if kv[0] == "capital":
					_capitals[k] = str(kv[1])
					break
		_capitals[-1] = ""
	return str(_capitals.get(id, map.provinces[id]["name"]))


func _flag(t: String) -> Texture2D:
	if not _flags.has(t):
		var ft := map.flag_texture(t)
		var img := ft.get_image() if ft else null
		_flags[t] = ImageTexture.create_from_image(img) if img else null
	return _flags[t]


## Província de outro país: escudo, nome, opinião dele sobre o jogador, governo, tecnologia militar.
func _fill_foreign(owner: String, player: String) -> void:
	var c: Dictionary = map.countries.get(owner, {})
	var sh := _n("shield") as Eu4Gui.Button2
	if sh:
		sh.set_flag(_flag(owner))
		sh.tooltip_text = str(c.get("name", owner))
		if not sh.pressed.is_connected(_on_shield):
			sh.pressed.connect(_on_shield)
	_txt("country_name", str(c.get("name", owner)))
	var l := _n("country_name") as Label
	if l:
		Eu4Gui.fit_label(l)
	if diplo and player != "":
		var op := diplo.opinion(owner, player)
		_txt("opinion_box", ("%+d" % op))
		var ob := _n("opinion_box") as Label
		if ob:
			ob.add_theme_color_override("font_color", Color(0.3, 0.9, 0.3) if op > 0 else (Color(0.95, 0.3, 0.3) if op < 0 else Color.WHITE))
		_tip("opinion_box", Loc.s("Opinião de %s sobre nós", "%s's opinion of us") % c.get("name", owner))
	var gi := _n("government_type_icon") as Eu4Gui.Icon
	if gi:
		gi.set_frame(int(Eu4CountryView.GOV_FRAMES.get(str(c.get("government", "")), 0)))
		gi.tooltip_text = Loc.t(str(c.get("government", "")), str(c.get("government", "")))
	if power:
		_txt("miltech_value", str(power.tech(owner, "mil")))
		_tip("miltech_value", Loc.t("MILITARY_TECH", "Tecnologia militar"))


func _on_shield() -> void:
	if pid >= 0 and map.provinces[pid]["owner"] != "":
		owner_requested.emit(map.provinces[pid]["owner"])


## Mostra a província `id` (-1 ou mar esconde a tela).
func show_province(id: int) -> void:
	pid = id
	if id < 0 or id >= map.provinces.size() or map.provinces[id]["sea"]:
		hide()
		return
	var p: Dictionary = map.provinces[id]
	_txt("provincename", p["name"])
	var aid: String = p.get("area", "")
	var rid: String = p.get("region", "")
	var area_nm: String = map.areas[aid]["name"] if map.areas.has(aid) else ""
	_txt("capitalname", _capital_of(id))
	_txt("area_name", area_nm)
	_txt("region_name", map.regions[rid]["name"] if map.regions.has(rid) else "")
	_txt("province_tab_button", p["name"])
	_txt("states_tab_button", area_nm)
	var owner: String = p["owner"]
	var player: String = power.player if power else ""
	var mine := owner != "" and owner == player
	var foreign := owner != "" and not mine
	_show("provinceview_bg", not foreign)
	_show("provinceview_foreign_bg", foreign)
	_show("foreign_province_window", foreign)
	if foreign:
		_fill_foreign(owner, player)
	_show("have_capital", owner != "" and int(map.countries.get(owner, {}).get("capital", -1)) == id)
	_tip("have_capital", Loc.s("Capital de ", "Capital of ") + str(map.countries.get(owner, {}).get("name", "")))
	_tip("province_banner", Loc.s("Dono: %s (clique para abrir o país)", "Owner: %s (click to open the country)") % \
			(map.countries[owner]["name"] if map.countries.has(owner) else Loc.s("ninguém", "nobody")))
	# terreno
	var eu4_t := ""
	for t in map.terrains.values():
		if t.get("id", "") == p["terrain"]:
			eu4_t = t.get("eu4", "")
	var ter := _n("province_terrain") as Eu4Gui.Icon
	if ter:
		var spr := "GFX_combat_terrain_" + eu4_t
		var has := gui.sprites.has(spr)
		if has:
			ter.set_sprite(gui, spr, 0)
		ter.hide()
		if _terrain_small:
			_terrain_small.visible = has
			_terrain_small.texture = gui.sprite_frame(spr, 0) if has else null
			_terrain_small.tooltip_text = "%s: %s%s" % [Loc.t("terrain", "Terreno"), map.terrain_name(p["terrain"]), terrain_tip.call(p["terrain"]) if terrain_tip.is_valid() else ""]
	# desenvolvimento
	var bt := int(p.get("base_tax", 0))
	var bp := int(p.get("base_production", 0))
	var bm := int(p.get("base_manpower", 0))
	_txt("tax_base_value", str(bt))
	_txt("prod_base_value", str(bp))
	_txt("mp_base_value", str(bm))
	_txt("development_value", str(int(p["development"])))
	# botões de desenvolver: no lugar dos ícones; só na província do jogador
	for kind in [["tax_base_increase_button", "tax_base_icon", "tax", "adm"], ["prod_base_increase_button", "prod_base_icon",
			"production", "dip"], ["mp_base_increase_button", "mp_base_icon", "manpower", "mil"]]:
		var b := _n(kind[0]) as BaseButton
		_show(kind[1], b == null)
		if b and construction:
			b.disabled = not (mine and construction.can_develop(owner, id, kind[2]))   # o EU4 não os acinzenta
			b.tooltip_text = (Loc.s("Desenvolver (%d pontos %s)", "Develop (%d %s points)") % [construction.dev_cost(owner, id),
					kind[3].to_upper()]) if mine else Loc.s("Só nas suas províncias", "Only in your own provinces")
	_show("improve_icon", construction != null and owner != "")
	_txt("improve_value", str(construction.dev_cost(owner, id)) if construction and owner != "" else "")
	_tip("improve_value", Loc.s("Custo de desenvolver", "Development cost"))
	# núcleos e reivindicações (escudos)
	var cores: Array = p.get("cores", [owner] if owner != "" else [])
	var claims: Array = p.get("claims", [])
	var box2 := _n("cores_box")
	if box2:
		for ch in box2.get_children():
			box2.remove_child(ch)
			ch.queue_free()
		for t in cores + claims:
			var item := gui.build("ClaimShieldItem" if t in claims and not (t in cores) else "CoreShieldItem")
			if item == null:
				continue
			var sh := item.find_child("CoreShieldButton", true, false) as Eu4Gui.Button2
			if sh:
				sh.set_flag(_flag(t))
				sh.tooltip_text = ("%s: %s" % [Loc.t("CLAIMS", "Reivindicação") if t in claims and not (t in cores) else Loc.t("CORE", "Núcleo"),
						map.country_name(t)]) + (espionage.claim_text(t, id) if espionage and t in claims else "")
			item.custom_minimum_size = Vector2(26, 30)
			box2.add_child(item)
	if unrest and not foreign:
		# o EU4 mostra a agitação a partir de 0 (Estocolmo 0.0; a parte negativa só aparece na dica e na aba do estado)
		_txt("unrest_value", ("%.1f" % maxf(0.0, unrest.of(id))).replace(".", Loc.dec))
		_tip("unrest_value", unrest.tooltip(id))
	else:
		_txt("unrest_value", "---" if foreign else "0.00")
		_tip("unrest_value", _off)
	var ccb := _n("change_culture_button") as BaseButton
	if ccb:
		var me3: String = power.player if power else ""
		ccb.visible = cultures != null and me3 != "" and str(p.get("owner", "")) == me3 \
				and (cultures.converting.has(id) or str(p.get("culture", "")) != str(map.countries.get(me3, {}).get("primary_culture", "")))
		if ccb.visible:
			Eu4UnitPanel._set_enabled(ccb, cultures.converting.has(id) or cultures.why_not_convert(me3, id) == "")
			ccb.tooltip_text = cultures.conversion_tooltip(me3, id)
	var mcb := _n("move_capital") as BaseButton
	if mcb:
		var me2: String = power.player if power else ""
		mcb.visible = core_maker != null and me2 != "" and str(p.get("owner", "")) == me2 				and int(map.countries.get(me2, {}).get("capital", -1)) != id
		if mcb.visible:
			Eu4UnitPanel._set_enabled(mcb, core_maker.why_not_move_capital(me2, id) == "")
			mcb.tooltip_text = core_maker.move_capital_tooltip(me2, id)
	var abb := _n("abandon_core_button") as BaseButton
	if abb:              # núcleo nosso em província de outro dono (ABANDON_CORE_*)
		var me4: String = power.player if power else ""
		abb.visible = core_maker != null and me4 != "" and str(p.get("owner", "")) != me4 and me4 in p.get("cores", [])
		if abb.visible:
			Eu4UnitPanel._set_enabled(abb, core_maker.why_not_abandon(me4, id) == "")
			abb.tooltip_text = core_maker.abandon_tooltip(me4, id)
	var acb := _n("add_core_button") as BaseButton
	if acb:
		var me: String = power.player if power else ""
		acb.visible = core_maker != null and str(p.get("owner", "")) == me and me != "" and not core_maker.is_core(me, id)
		if acb.visible:
			Eu4UnitPanel._set_enabled(acb, core_maker.why_not(me, id) == "")
			acb.tooltip_text = core_maker.tooltip(me, id)
			if core_maker.making.has(id):
				acb.tooltip_text += "\n" + Loc.s("Progresso: %d%%", "Progress: %d%%") % roundi(core_maker.progress(id) * 100.0)
	var aut := autonomy.of(id) if autonomy else 0.0
	_txt("local_autonomy_value", ("%.1f%%" % aut).replace(".", Loc.dec))
	_tip("local_autonomy_value", autonomy.tooltip(id) if autonomy else _off)
	for ab in [["inc_autonomy_button", true], ["dec_autonomy_button", false]]:
		var b := _n(ab[0]) as BaseButton
		if b:
			var why := autonomy.why_not_change(power.player if power else "", id, ab[1]) if autonomy else _off
			Eu4UnitPanel._set_enabled(b, why == "")
			b.tooltip_text = Loc.s("Aumentar a autonomia em 25", "Increase autonomy by 25") if ab[1] \
					else Loc.s("Diminuir a autonomia em 25", "Decrease autonomy by 25")
			if why != "":
				b.tooltip_text += "\n" + why
	var gid: String = p.get("trade_goods", "")
	var price := float(map.trade_goods[gid]["price"]) if map.trade_goods.has(gid) else 0.0
	var tax := bt * _tax_eff(p) / 12.0 * (1.0 - aut / 100.0)
	var prod := power.economy.province_production(p) if power and power.economy and str(p.get("owner", "")) != "" \
			else map.trade_value(p) / 12.0 * (1.0 - aut / 100.0)
	_txt("tax_value", _num(tax))
	_txt("production_value", _num(prod))
	_txt("total_value", _num(tax + prod))
	_tip("tax_value", Loc.s("Ducados por mês", "Ducats per month"))
	_tip("production_value", Loc.s("Ducados por mês (produção × 0,2 × preço do produto)",
			"Ducats per month (production × 0.2 × goods price)"))
	# religião e cultura
	var rel: String = p.get("religion", "")
	_txt("religion", map.religions[rel]["name"] if map.religions.has(rel) else "—")
	var ri := _n("religion_icon") as Eu4Gui.Icon
	if ri:
		ri.set_religion(map.religions.get(rel, {}))
	var cul: String = p.get("culture", "")
	_txt("culture", map.cultures[cul]["name"] if map.cultures.has(cul) else "—")
	_tip("culture", ("%s: %s" % [Loc.t("GROUP", "Grupo"), Loc.t(map.cultures[cul]["group"], map.cultures[cul]["group"])]) if map.cultures.has(cul) and map.cultures[cul]["group"] != "" else "")
	_show("hre_icon", false)                  # o hre_button (mesmo sprite, clicável) abre a tela do Sacro Império
	_show("hre_button", p.get("hre", false))
	_tip("hre_button", Loc.t("HINT_HRE_TITLE", "Sacro Império Romano"))
	# militar
	if manpower:          # o que a província dá ao efetivo máximo do país (núcleo +75%, quartéis...)
		_txt("manpower_value", str(roundi(manpower.province_manpower(p) * 1000.0)))
		_tip("manpower_value", Loc.s("Efetivo base %d × 250 × (1 + núcleo + construções)",
				"Base manpower %d × 250 × (1 + core + buildings)") % bm)
	else:
		_txt("manpower_value", str(bm * 250))
	var sup := 0.0
	for t in map.terrains.values():
		if t.get("id", "") == p["terrain"]:
			sup = float(t.get("supply_limit", 0.0))
	if army and owner != "":       # do ponto de vista de quem olha (Olomouc vista pela Suécia: 14 no print do EU4)
		sup = army.supply_limit(id, player if player != "" else owner)
	_txt("supply_value", str(roundi(sup)) if sup > 0 else "—")
	_show("sailor", true)                    # como o print do EU4 de Olomouc: "Sailors 0" no interior
	_show("sailor_value", true)
	_txt("sailor_value", "0")
	# forte
	var lvl := siege.fort_level(id) if siege else 0
	var has_fort := siege != null and siege.has_fort_building(id)
	_show("building_fort", lvl > 0 or has_fort)
	_show("no_building_fort", lvl == 0 and not has_fort)
	var fcb := _n("fort_maintenance_checkbox") as BaseButton
	if fcb and siege:
		var why := siege.why_not_toggle(power.player if power else "", id)
		Eu4UnitPanel._set_enabled(fcb, why == "")
		fcb.set_pressed_no_signal(not siege.mothballed.has(id))
		fcb.tooltip_text = Loc.t("FORT_MAINTENANCE_MODIFIER", "Manutenção do forte") + ": " + (
				Loc.s("desativado", "mothballed") if siege.mothballed.has(id) else Loc.s("mantido", "maintained")) \
				+ ("\n" + why if why != "" else "")
	_show("open_siege_window", siege != null and not siege.siege_at(id).is_empty())
	_tip("open_siege_window", Loc.t("OPEN_SIEGE_VIEW", "Abrir a janela de cerco"))
	_show("province_view_fort_nr_bg", lvl > 0)
	_show("fort_number", lvl > 0)
	_txt("fort_number", str(lvl))
	_txt("garrison_value", Loc.num(lvl * 1000.0) if lvl > 0 else "0")
	_tip("garrison_value", Loc.s("Guarnição", "Garrison"))
	_txt("defensiveness_value", ("%d%%" % 0))
	var bf := _n("building_fort") as Eu4Gui.Icon
	if bf and lvl > 0:
		for bid in p.get("buildings", []):
			if float(map.buildings.get(bid, {}).get("modifiers", {}).get("fort_level", 0)) > 0 and gui.sprites.has("GFX_" + bid):
				bf.set_sprite(gui, "GFX_" + bid, 0)
				bf.tooltip_text = map.buildings[bid]["name"]
	# comércio
	_txt("goodsproduced_value", _num(map.goods_produced(p)))
	var gi := -1
	var k := 0
	for g in map.trade_goods:
		if g == gid:
			gi = k
		k += 1
	var res := _n("resource_icon") as Eu4Gui.Button2
	if res:
		res.visible = gi >= 0
		if gi >= 0:
			res.set_frame(gi)
			res.tooltip_text = map.trade_goods[gid]["name"]
	_txt("resource_price_value", _num(price) if gi >= 0 else "")
	_tip("resource_price_value", "%s: %s" % [Loc.t("PW_PRICE", "Preço"), map.trade_goods[gid]["name"]] if gi >= 0 else "")
	var tv: Trade = map.trade_view
	if tv and tv.enabled() and not tv.prov_power.is_empty():
		_txt("tradepower_value", _num(tv.prov_power[id]))
		_txt("tradevalue_value", _num(tv.prov_value[id]))
		_tip("tradepower_value", Loc.s("Desenvolvimento × 0,2 + centro de comércio, × (1 + costa, construções, mercantilismo)",
				"Development × 0.2 + center of trade, × (1 + coast, buildings, mercantilism)"))
		_tip("tradevalue_value", Loc.s("Bens produzidos × preço (por ano)", "Goods produced × price (per year)"))
	var nid: String = p.get("trade_node", "")
	_txt("tradenode_button", map.trade_nodes[nid]["name"] if map.trade_nodes.has(nid) else "")
	_tip("tradenode_button", Loc.t("TRADENODE", "Nó de comércio") + (Loc.s(" · centro de comércio nível %d", " · center of trade level %d") % int(p["center_of_trade"]) \
			if int(p.get("center_of_trade", 0)) > 0 else ""))
	# construções (ícones na faixa dos modificadores) e instituições
	var box := _n("modifiers")
	if box:
		for ch in box.get_children():
			box.remove_child(ch)
			ch.queue_free()
		# com a janela das construções, a faixa mostra os modificadores da província (as construções vão para as vagas)
		for mid in (p.get("modifiers", []) if p.get("modifiers") is Array else []):
			var tex := map.icon_texture("mod:" + str(mid))
			if tex:
				box.add_child(MapView.icon_rect(tex, 30, Loc.t(str(mid), str(mid))))
	var inst := []
	if institutions and institutions.enabled():
		for i in institutions.list:
			var pr := institutions.province_progress(i["id"], id)
			if pr > 0.0:
				inst.append("%s %d%%" % [i["name"], roundi(pr)])
	_fill_extra(id, p, owner, mine)
	_show("institution_icon", institutions != null and institutions.enabled())
	_tip("institution_icon", Loc.t("OPEN_CLOSE_INSTITUTIONS", "Abrir/fechar as instituições"))
	_fill_institutions(id, p, owner)
	# abas província/estado (GFX_province_tab_button: quadro 0 = a aba aberta, 1 = a outra)
	for t in [["province_tab_button", false], ["states_tab_button", true]]:
		var b := _n(t[0]) as Eu4Gui.Button2
		if b and not b.greyed:
			b.set_frame(0 if state_mode == t[1] else 1)
	var st := state_mode and _state != null
	if _state:
		_state.visible = st
	if st:
		_fill_state(id)
	show()


# ------------------------------------------------------------------ partes do print do EU4 (Estocolmo)
func _fill_extra(id: int, p: Dictionary, owner: String, mine: bool) -> void:
	# devastação e saque (devastation_value, loot_progress = o que ainda dá para saquear)
	var dv := float(p.get("devastation", 0.0))
	_txt("devastation_value", ("%.2f%%" % dv).replace(".", Loc.dec))
	_tip("devastation_value", Loc.t("DEVASTATION", "Devastação"))
	var lp := _n("loot_progress") as Eu4Gui.Progress
	if lp and map.devastation:
		var maxl := float(p["development"]) * float(Eu4Data.define("NMilitary", "LOOTED_SCALE", 1.0))
		lp.set_value(map.devastation.loot_left(id) / maxf(0.0001, maxl))
		lp.tooltip_text = Loc.s("Saque disponível: %.1f ducados", "Available loot: %.1f ducats") % map.devastation.loot_left(id)
	# fila: regimentos/navios em construção aqui e os botões de recrutar
	var na := 0
	if army:
		na = army.queue.get(id, []).size()
	var nn := 0
	if navy:
		nn = navy.queue.get(id, []).size()
	_txt("land_amount", str(na))
	_txt("naval_amount", str(nn))
	var own := not (owner != "" and power and owner != power.player)     # a fila só na própria província
	for n in ["queue_header", "land_amount", "land_amount_icon", "build_landunit_button", "build_merc_button"]:
		_show(n, own)
	_show("build_navy_button", own and bool(p.get("coastal", false)))
	_show("naval_amount", own and bool(p.get("coastal", false)))
	_show("naval_amount_icon", own and bool(p.get("coastal", false)))
	for b in ["build_landunit_button", "build_navy_button"]:
		var bb := _n(b) as BaseButton
		if bb:
			Eu4Gui.set_enabled(bb, mine)
	# placar da província (warscore_value: o que ela vale numa paz)
	if peace and owner != "":
		_txt("warscore_value", "%d%%" % roundi(peace.province_value(id)))
		_tip("warscore_value", Loc.t("PROVINCE_WARSCORE_COST", "Custo em placar da província"))
	# rebelde provável (escudo dos rebeldes, se a agitação deixa)
	var rs := _n("likely_rebel_shield") as Eu4Gui.Button2
	if rs:
		var rt := rebels.type_of(id) if rebels and owner != "" else ""
		rs.visible = rt != "" and unrest != null and unrest.of(id) > 0.0
		if rs.visible:
			rs.set_flag(map.flag_texture("REB"))
			rs.tooltip_text = Loc.t(rt + "_title", rt)
	# marinheiros (dev × local_sailors × modificadores, como Navy._recount) e trade power com 1 casa (como o EU4)
	if navy and bool(p.get("coastal", false)) and owner != "":
		var per := float(map.trade_rules.get("statics", {}).get("development", {}).get("local_sailors", 60))
		var keep := 1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
		var sl := (float(p["development"]) * per + map.building_mod(p, "local_sailors")) * maxf(0.0, (1.0 if not p.has("cores") \
				or owner in p["cores"] else 0.25) + map.building_mod(p, "local_sailors_modifier") + navy._culture_sailors(owner, p)) * keep
		_txt("sailor_value", str(roundi(sl)))
	var tv: Trade = map.trade_view
	if tv and tv.enabled() and not tv.prov_power.is_empty():
		_txt("tradepower_value", ("%.1f" % tv.prov_power[id]).replace(".", Loc.dec))
	# defensividade do forte (local_defensiveness + defensiveness do dono)
	if owner != "" and power:
		var df := map.building_mod(p, "local_defensiveness") + power.modifier(owner, "defensiveness")
		_txt("defensiveness_value", "%d%%" % roundi(df * 100.0))
	# pizza do comércio: parte do dono no nó; escudo: quem tem mais poder no nó (APROXIMAÇÃO do que o EU4 mostra)
	_trade_pie(p, owner)
	# janela das construções
	_fill_buildings(id, p, owner, mine)


var _pie: Control                   # pizza do comércio (GFX_trade_power_chart_small é um pieChartType: desenhada aqui)


func _trade_pie(p: Dictionary, owner: String) -> void:
	var tv: Trade = map.trade_view
	var ov := _n("trade_pie_overlay")
	if ov == null or tv == null or not tv.enabled():
		return
	if _pie == null:
		# disco do provinceView_chart_overlay em (29,5; 25,5), raio 20 (size do .gfx) — APROXIMAÇÃO como a pizza dos estamentos
		_pie = Control.new()
		_pie.name = "trade_pie_drawn"
		_pie.mouse_filter = Control.MOUSE_FILTER_STOP
		_pie.position = ov.position + Vector2(29.5, 25.5) - Vector2(20, 20)
		_pie.size = Vector2(40, 40)
		ov.get_parent().add_child(_pie)
		ov.get_parent().move_child(_pie, ov.get_index())
	var pie := _pie
	var ni: int = tv.node_of(int(p["id"]))
	var share := tv.share(owner, ni) if ni >= 0 and owner != "" else 0.0
	pie.set_meta("share", share)
	if not pie.has_meta("hooked"):
		pie.set_meta("hooked", true)
		pie.draw.connect(func():
			var s := float(pie.get_meta("share", 0.0))
			var c := pie.size / 2.0
			var r := minf(c.x, c.y)
			pie.draw_circle(c, r, Color(0.75, 0.15, 0.12))
			if s > 0.0:
				var pts := PackedVector2Array([c])
				var n := maxi(3, roundi(48 * s))
				for i in n + 1:
					var a := -PI / 2.0 + TAU * s * float(i) / float(n)
					pts.append(c + Vector2(cos(a), sin(a)) * r)
				pie.draw_colored_polygon(pts, Color(0.2, 0.6, 0.15)))
	pie.queue_redraw()
	pie.tooltip_text = Loc.s("Parte de %s no nó: %d%%", "%s's share in the node: %d%%") % [map.country_name(owner), roundi(share * 100.0)]
	var sh := _n("trade_shield") as Eu4Gui.Button2
	if sh and ni >= 0 and ni < tv.node_power.size():
		var best := ""
		var bv := -1.0
		for t in tv.node_power[ni]:
			if float(tv.node_power[ni][t]) > bv:
				bv = float(tv.node_power[ni][t])
				best = t
		sh.visible = best != ""
		if best != "":
			sh.set_flag(_flag_of(best))
			sh.tooltip_text = map.country_name(best)


func _flag_of(t: String) -> Texture2D:
	if not _flags.has(t):
		var at := map.flag_texture(t)
		_flags[t] = ImageTexture.create_from_image((at as AtlasTexture).get_image()) if at is AtlasTexture else at
	return _flags[t]


## Janela das instituições (institutions_window + province_institution_entry), como o print do EU4: "Spread" =
## difusão do dono + da província, cada instituição com o ícone (GFX_icon_institution_<id>), a barra de presença,
## "Embraced" (dono adotou), "Not created" (não surgiu) ou o %, e a dica do ritmo (MBRACE_INSTITUTI/EMBRACE_STALLED_AT).
func _fill_institutions(id: int, p: Dictionary, owner: String) -> void:
	var iw := _n("institutions_window")
	if iw == null:
		return
	iw.visible = institutions_open and institutions != null and institutions.enabled()
	if not iw.visible:
		return
	_txt("header_label", Loc.t("INSTITUTIONS", "Instituições"))
	var sp := institutions.spread_mod(id)
	var gm := _n("growth_mod") as Label
	if gm:
		# "Spread:" em branco e o número em verde/vermelho, como o print do EU4: o número num Label filho
		# alinhado à direita da caixa e o rótulo terminando antes dele
		if not gm.has_meta("right0"):
			gm.set_meta("right0", gm.offset_right)
		var num := gm.get_node_or_null("Value") as Label
		if num == null:
			num = Label.new()
			num.name = "Value"
			num.add_theme_font_override("font", gm.get_theme_font("font"))
			num.add_theme_font_size_override("font_size", gm.get_theme_font_size("font_size"))
			num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			num.mouse_filter = Control.MOUSE_FILTER_IGNORE
			gm.add_child(num)
		num.text = ("%+.1f%%" % (sp * 100.0)).replace(".", Loc.dec)
		num.add_theme_color_override("font_color", Eu4Gui.TEXT_GREEN if sp >= 0.0 else Eu4Gui.TEXT_RED)
		var w := gm.get_theme_font("font").get_string_size(num.text, HORIZONTAL_ALIGNMENT_LEFT, -1, gm.get_theme_font_size("font_size")).x
		gm.text = Loc.t("PW_GROWTH", "Difusão:") + " "
		gm.offset_right = float(gm.get_meta("right0")) - w
		num.position = Vector2(gm.size.x, 0)
		num.size = Vector2(w + 2.0, gm.size.y)
	var lst := _n("institutions") as Control
	if lst == null:
		return
	lst.size.x = 330.0                # a listbox tem 256 px no .gui, mas o EU4 não recorta as linhas (moldura até ~x 300)
	var rows := gui.fill_list(lst, "province_institution_entry", institutions.list.size())
	for i in rows.size():
		var row: Control = rows[i]
		var iid: String = institutions.list[i]["id"]
		var bornd: bool = institutions.born.has(iid)
		var pr := institutions.province_progress(iid, id)
		var ic := row.find_child("icon", true, false) as Eu4Gui.Icon
		if ic and gui.sprites.has("GFX_icon_institution_" + iid):
			ic.set_sprite(gui, "GFX_icon_institution_" + iid)
		var hl := row.find_child("highlight", true, false) as Control
		if hl:
			hl.hide()
		var nm := row.find_child("name", true, false) as Label
		if nm:
			nm.text = institutions.name_of(iid)
			nm.add_theme_color_override("font_color", Color.WHITE if bornd else Color(0.6, 0.6, 0.6))
		var bar := row.find_child("progress", true, false) as Eu4Gui.Progress
		var emb := owner != "" and institutions.has_embraced(owner, iid)
		if bar:
			bar.set_value(1.0 if emb else pr / 100.0)
			bar.modulate = Color(PROGRESS_SHADE, PROGRESS_SHADE, PROGRESS_SHADE)
		var lbl := row.find_child("progress_label", true, false) as Label
		var txt := ""
		if not bornd:
			txt = Loc.t("NOT_CREATED", "Não surgiu")
		elif emb:
			txt = Loc.t("EMBRACED", "Adotada")
		else:
			txt = ("%.1f%%" % pr).replace(".", Loc.dec)
		if lbl:
			lbl.text = txt
			lbl.add_theme_color_override("font_color", Color.WHITE if bornd else Color(0.6, 0.6, 0.6))
		var ic2 := row.find_child("icon", true, false) as Control
		if ic2:
			ic2.material = null if bornd else _grey_mat()      # não surgiu: cinza, como o EU4
		var gpm := row.find_child("growth_per_month", true, false) as Label
		if gpm:
			gpm.text = ""
		# dica: ritmo por mês (com os modificadores de difusão) ou parado
		var tip := ""
		if not bornd:
			tip = Loc.t("INSTI_NOT_YET", "Esta instituição ainda não surgiu no mundo.")
		else:
			var rate: float = float(institutions._rate[iid][id]) if institutions._rate.has(iid) else 0.0
			var month := rate / 12.0 * maxf(0.0, 1.0 + sp)
			var ptxt := ("%+.2f%%" % month).replace(".", Loc.dec)
			if pr >= 100.0:
				tip = Loc.clean(Loc.f("EMBRACE_DONE", {"PROVINCE_NAME": str(p["name"])}, "Presente em $PROVINCE_NAME$."))
			elif month <= 0.0:
				tip = Loc.clean(Loc.f("EMBRACE_STALLED_AT", {"PROGRESS": ptxt}, "Parada em $PROGRESS$"))
			else:
				tip = Loc.clean(Loc.f("MBRACE_INSTITUTI", {"SPEED": ptxt}, "Espalha-se $SPEED$ por mês."))
		for c in [bar, lbl, nm]:
			if c:
				c.tooltip_text = tip
				c.mouse_filter = Control.MOUSE_FILTER_PASS


var _grey: ShaderMaterial


## O cinza do EU4 (PixelShaderGreyed, `shaders/button_state.gdshader` apagado).
func _grey_mat() -> ShaderMaterial:
	if _grey == null:
		_grey = ShaderMaterial.new()
		_grey.shader = load("res://shaders/button_state.gdshader")
		_grey.set_shader_parameter("grey", true)
	return _grey


## Vagas de construção (building_progress_entry na general_buildings_window) e os Province Values.
func _fill_buildings(id: int, p: Dictionary, owner: String, mine: bool) -> void:
	var bw := _n("buildings_window")
	if bw == null:
		return
	bw.visible = buildings_open
	var bb := _n("buildings_button") as Eu4Gui.Button2
	if bb:
		bb.set_frame(1 if buildings_open else 0)
	if not buildings_open or construction == null:
		return
	var gw := _n("general_buildings_window")
	if gw == null:
		return
	if _slots.is_empty():
		for i in 12:
			var e := gui.build("building_progress_entry")
			if e == null:
				break
			var c := i % SLOT_COLS
			var r := i / SLOT_COLS
			e.position = SLOT_ORIGIN + Vector2(SLOT_STEP.x * c, SLOT_STEP.y * r) - Vector2(2, 2)   # a moldura verde (2, 2) na origem
			gw.add_child(e)
			_slots.append(e)
	var cot := int(p.get("center_of_trade", 0))
	var maxs := construction.max_slots(id)
	var free := construction.slots(id)
	var built: Array = p.get("buildings", [])
	var q: Dictionary = construction.queue.get(id, {})
	var cells := 10 if cot > 0 else 12                 # o centro de comércio ocupa as 2 últimas
	for i in _slots.size():
		var e: Control = _slots[i]
		e.visible = i < cells
		if i >= cells:
			continue
		var bt := e.find_child("building", true, false) as Eu4Gui.Button2
		var cb := e.find_child("building_canbuild", true, false) as Control
		var rd := e.find_child("required_development", true, false) as Label
		for n in ["building_status", "building_progress", "building_currentlybuilding", "building_destroy"]:
			var x := e.find_child(n, true, false) as Control
			if x:
				x.hide()
		var bid := ""
		if i < built.size():
			bid = str(built[i])
		elif i == built.size() and not q.is_empty():
			bid = str(q.get("id", ""))
			var cbd := e.find_child("building_currentlybuilding", true, false) as Control
			if cbd:
				cbd.show()
		if bt:
			bt.show()
			bt.position = Vector2(10, 10)                    # o do .gui (o tamanho vem de cada textura, abaixo)
			Eu4Gui.set_enabled(bt, true)
			if bid != "" and gui.sprites.has("GFX_" + bid):
				bt.setup(gui, "GFX_" + bid)
				bt.size = bt.custom_minimum_size
				bt.tooltip_text = str(map.buildings.get(bid, {}).get("name", bid))
			elif i == free and i < maxs and gui.sprites.has("GFX_locked_building_slot"):     # só a próxima vaga, como o EU4
				bt.setup(gui, "GFX_locked_building_slot")
				bt.position = Vector2(10, 10)                # na posição do .gui, como no print do EU4
				bt.size = bt.custom_minimum_size             # no tamanho da textura (48), não no da casa
				Eu4Gui.set_enabled(bt, false)                # apagado: o EU4 o desenha cinza (PixelShaderGreyed)
				bt.tooltip_text = Loc.s("Vaga liberada com %d de desenvolvimento", "Slot unlocked at %d development") % _dev_for_slot(id, i + 1)
			elif i < free:
				bt.setup(gui, "GFX_building_default")        # vaga livre: a casa dentro da moldura verde
				bt.size = bt.custom_minimum_size
				bt.tooltip_text = ""
			else:
				bt.hide()                                    # vaga que ainda não existe: só o quadrado escuro
				bt.tooltip_text = ""
		# as vagas vazias já vêm desenhadas no fundo da janela (provinceview_building_bg), como no EU4
		var dark := e.get_node_or_null("empty_cell")
		if dark:
			dark.queue_free()
		if cb:
			cb.visible = mine and bid == "" and i < free
			# APROXIMAÇÃO: no print do EU4 a moldura sai mais fraca que a textura (verde médio da vaga 63,4: igual com
			# metade da opacidade, 62,8); o motor não diz por quê
			cb.modulate.a = CANBUILD_ALPHA
		if rd:
			rd.visible = bid == "" and i == free and i < maxs
			rd.text = str(_dev_for_slot(id, i + 1)) if rd.visible else ""
	var ci := _n("center_of_trade_icon") as Eu4Gui.Icon
	if ci:
		var spr := "GFX_center_of_trade_%s_%d" % ["coastal" if p.get("coastal", false) else "inland", cot]
		ci.visible = cot > 0 and gui.sprites.has(spr)
		if ci.visible:
			ci.set_sprite(gui, spr, 0)
			ci.tooltip_text = Loc.s("Centro de comércio nível %d", "Center of Trade level %d") % cot
	# Province Values
	_txt("build_allowed_value", str(free))
	_tip("build_allowed_value", Loc.s("Vagas de construção", "Building slots"))
	if owner != "":
		var cf := power.modifier(owner, "build_cost") + map.building_mod(p, "local_build_cost")
		_txt("build_cost_modifier", ("%+.1f%%" % (cf * 100.0)).replace(".", Loc.dec))
		var tf := power.modifier(owner, "build_time") + map.building_mod(p, "local_build_time") \
				- 0.01 * float(p.get("base_tax", 0.0))
		_txt("build_time_modifier", ("%+.1f%%" % (tf * 100.0)).replace(".", Loc.dec))
		for pair in [["build_cost_modifier", cf], ["build_time_modifier", tf]]:
			var l := _n(pair[0]) as Label
			if l:
				l.add_theme_color_override("font_color", Eu4Gui.TEXT_GREEN if float(pair[1]) < 0.0 else (Eu4Gui.TEXT_RED if float(pair[1]) > 0.0 else Color.WHITE))
		var keep := 1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
		var stat: Dictionary = map.trade_rules.get("statics", {}).get("development", {})
		var nfl := (float(p["development"]) * float(stat.get("naval_forcelimit", 0.1)) + map.building_mod(p, "naval_forcelimit")) * keep \
				if p.get("coastal", false) else 0.0
		var lfl := (float(p["development"]) * float(stat.get("land_forcelimit", 0.1)) + map.building_mod(p, "land_forcelimit")) * keep
		_txt("naval_forcelimit_value", _num(nfl))
		_txt("land_forcelimit_value", _num(lfl))
		_txt("capacity_value", ("%.1f" % states.province_cost(p)).replace(".", Loc.dec) if states else "")
		_tip("capacity_value", Loc.s("Custo de governo da província", "Province governing cost"))


## Desenvolvimento em que a província ganha a vaga `n` (2 + 0,1 × desenvolvimento + vagas do terreno/construções).
func _dev_for_slot(id: int, n: int) -> int:
	var extra := construction.slots(id) - int(floor(2.0 + 0.1 * float(map.provinces[id]["development"])))
	return maxi(0, int(ceil((float(n - extra) - 2.0) / 0.1)))
