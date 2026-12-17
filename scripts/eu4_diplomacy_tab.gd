class_name Eu4DiplomacyTab
extends RefCounted
## Aba Diplomacia da tela do país do EU4 (countrydiplomacyview.gui):
##  - topo: escudo, religião, nome, governo, Sacro Império, governante e herdeiro (adm/dip/mil),
##    tecnologias, ideias compradas, culturas aceitas, desenvolvimento, corrupção e as opiniões
##    entre o país e o jogador (dica com os modificadores);
##  - relações (diplomatic_listbox): aliados, casamentos reais, súditos, suserano, garantias e
##    relações sendo melhoradas, cada linha com os escudos dos países (clicar abre o país);
##  - à direita, num país que não é o do jogador, as ações diplomáticas como no EU4: "Declarar
##    guerra" (ou "Pedir paz" em guerra) no topo e as categorias (diploactionentry_category com +/−,
##    DIPLOMACYACTION_CATEGORY_*: aliança, influência, relações, dinásticas, secretas, economia) que
##    abrem as ações (diploactionentry) com o X vermelho quando não dá (ai_accept, dica com os
##    motivos); as ações do EU4 que o jogo ainda não tem aparecem apagadas (`TODO_ACTIONS`). No país
##    do jogador, a opinião dos outros países sobre ele.
## O que o jogo ainda não tem (rivais, espiões, confiança, favores,
## exércitos) fica escondido.

const HIDE := ["secondary_religion_icon", "religious_school_icon", "countryshield_glow",
		"personality_icons_strip", "policies_icon", "policies_value", "revanchism_icon", "revanchism_value",
		"spy_icon", "spy_value", "land_forcelimit_value", "land_forcelimit_icon", "naval_forcelimit_value",
		"naval_forcelimit_icon",
		"techgroup_icon", "election_info", "sort_search", "sort_search_edit", "sort_name",
		"sort_opinion", "sort_opinion_1", "sort_opinion_2", "sort_opinion_3", "sort_opinion_4", "sort_opinion_5",
		"button_createvassals", "button_view_player_country",
		"join_offensive_wars_checkbox",
		"vassal_select_window", "monarch_gender", "heir_gender", "member_of_HRE"] + FEEDBACK_NODES
## Painel de feedback diplomático (show_diplofeedback): confiança e favores, atitude manual e, no próprio país,
## as províncias de interesse (wiki Diplomatic feedback).
const FEEDBACK_NODES := ["feedback_bg", "trust_label", "diplomacy_trust_progress_bar",
		"diplomacy_trust_progress_frame", "diplomacy_trust_progress_indicator", "trust_value", "favors_label",
		"diplomacy_favors_progress_bar", "diplomacy_favors_progress_frame", "diplomacy_favors_progress_indicator",
		"favors_value", "provincelist_label", "provincelist_desc", "provincelist",
		"manual_manage_label", "manual_manage_checkbox", "neutral_icon",
		"neutral_label", "neutral_checkbox", "friendly_icon", "friendly_label", "friendly_checkbox", "hostile_icon",
		"hostile_label", "hostile_checkbox", "threatened_icon", "threat_label", "threat_checkbox"]
## Quadro (0 = primeiro) da GFX_attitude_icons_strip de cada atitude: neutro 1, hostil 2, amigável 6 e ameaçado 11
## vêm dos `frame` do .gui (neutral/hostile/friendly/threatened_icon); os outros pelo desenho da tira — APROXIMAÇÃO.
const ATT_FRAME := {"unknown": 0, "neutral": 1, "hostile": 2, "rivalry": 3, "outraged": 4, "defensive": 5,
		"friendly": 6, "protective": 7, "loyal": 8, "overlord": 9, "domineering": 10, "threatened": 11,
		"disloyal": 12, "rebellious": 13, "allied": 14}
const ATT_ROWS := [["neutral", "neutral"], ["friendly", "friendly"], ["hostile", "hostile"], ["threatened", "threat"]]
## Ação -> [chave da localização, nome em português, ícone]
const ACTIONS := {"improve": ["IMPROVERELATIONTITLE", "Melhorar relações", "GFX_diplomacy_action_relation"],
		"alliance": ["ALLIANCETITLE", "Propor aliança", "GFX_diplomacy_action_alliance"],
		"royal_marriage": ["RMTITLE", "Casamento real", "GFX_diplomacy_action_dynasty"],
		"guarantee": ["", "Garantir independência", "GFX_diplomacy_action_influence"],
		"break_alliance": ["BREAKALLIANCETITLE", "Romper aliança", "GFX_diplomacy_action_alliance"],
		"break_marriage": ["", "Romper casamento real", "GFX_diplomacy_action_dynasty"],
		"insult": ["INSULTTITLE", "Enviar um insulto", "GFX_diplomacy_action_relation"],
		"declare_war": ["", "Declarar guerra", "GFX_diplomacy_action_declarewar"],
		"white_peace": ["", "Negociar paz", "GFX_diplomacy_action_requestpeace"],
		"join_coalition": ["", "Entrar na coalizão", "GFX_diplomacy_coalitions"],
		"leave_coalition": ["", "Sair da coalizão", "GFX_diplomacy_coalitions_against"],
		"build_spy_network": ["BUILDSPYNETWORKTITLE", "Construir rede de espiões", "GFX_diplomacy_action_covert"],
		"support_rebels": ["SUPPORTREBELSTITLE", "Apoiar rebeldes", "GFX_diplomacy_action_covert"],
		"fabricate_claim": ["FABRICATECLAIMTITLE", "Fabricar reivindicação", "GFX_diplomacy_action_covert"],
		"slander_merchants": ["SLANDERMERCHANTSTITLE", "Difamar mercadores", "GFX_diplomacy_action_covert"],
		"sabotage_recruitment": ["SABOTAGERECRUITMENTTITLE", "Sabotar recrutamento", "GFX_diplomacy_action_covert"],
		"sow_discontent": ["SOWDISCONTENTTITLE", "Semear descontentamento", "GFX_diplomacy_action_covert"],
		"sabotage_reputation": ["SABOTAGETITLE", "Sabotar reputação", "GFX_diplomacy_action_covert"],
		"corrupt_officials": ["CORRUPTOFFICIALSTITLE", "Corromper funcionários", "GFX_diplomacy_action_covert"],
		"infiltrate_administration": ["INFILTRATETITLE", "Infiltrar a administração", "GFX_diplomacy_action_covert"],
		"steal_maps": ["STEALMAPTITLE", "Roubar mapas", "GFX_diplomacy_action_covert"],
		"justify_trade_conflict": ["JUSTIFY_TRADE_CONFLICTTITLE", "Justificar conflito comercial", "GFX_diplomacy_action_covert"],
		"agitate_for_liberty": ["AGITATEFORLIBERTYTITLE", "Agitar pela liberdade", "GFX_diplomacy_action_covert"],
		"support_independence": ["OFFERSUPPORTINDEPENDENCETITLE", "Apoiar independência", "GFX_diplomacy_action_alliance"],
		"ask_support_independence": ["ASKSUPPORTINDEPENDENCETITLE", "Pedir apoio à independência", "GFX_diplomacy_action_alliance"],
		"share_maps": ["SHAREMAPTITLE", "Pedir mapas", "GFX_diplomacy_action_relation"],
		"claim_throne": ["CLAIMTITLE", "Reivindicar o trono", "GFX_diplomacy_action_dynasty"],
		"annex": ["INTEGRATETITLE", "Integrar", "GFX_diplomacy_action_influence"],
		"grant_free_city": ["GRANTFREECITYTITLE", "Conceder cidade livre", "GFX_diplomacy_action_influence"],
		"revoke_free_city": ["REMOVE_FREECITY_TITLE", "Revogar cidade livre", "GFX_diplomacy_action_influence"],
		"grant_electorate": ["GRANTELECTORATETITLE", "Conceder eleitorado", "GFX_diplomacy_action_influence"],
		"remove_electorate": ["REMOVE_ELECTORATE_TITLE", "Tirar eleitorado", "GFX_diplomacy_action_influence"],
		"imperial_grace": ["IMPERIALRELATIONSTITLE", "Conceder graça imperial", "GFX_diplomacy_action_relation"],
		"demand_unlawful": ["DEMANDUNLAWFULTERRITORYTITLE", "Exigir território ilegal", "GFX_diplomacy_action_influence"],
		"invite_hre": ["INVITETOHRETITLE", "Convidar ao Império", "GFX_diplomacy_action_influence"],
		"abandon_union": ["ABANDONUNIONTITLE", "Abandonar a união pessoal", "GFX_diplomacy_action_dynasty"],
		"curry_favors": ["CURRYFAVORSTITLE", "Pedir favores", "GFX_diplomacy_action_influence"],
		"prepare_for_war": ["TRADE_FAVORS_FOR_WAR_PREP_DIPLO_ACTION", "Pedir que se prepare para a guerra", "GFX_diplomacy_action_favors"],
		"favors_for_trust": ["TRADE_FAVORS_FOR_TRUST_DIPLO_ACTION", "Trocar favores por confiança", "GFX_diplomacy_action_favors"],
		"favors_for_gold": ["TRADE_FAVORS_FOR_GOLD_DIPLO_ACTION", "Trocar favores por ducados", "GFX_diplomacy_action_favors"],
		"favors_for_men": ["TRADE_FAVORS_FOR_MEN_DIPLO_ACTION", "Trocar favores por soldados", "GFX_diplomacy_action_favors"],
		"favors_for_sailors": ["TRADE_FAVORS_FOR_SAILORS_DIPLO_ACTION", "Trocar favores por marinheiros", "GFX_diplomacy_action_favors"],
		"ask_military_access": ["MILACCTITLE", "Pedir acesso militar", "GFX_diplomacy_action_access"],
		"offer_military_access": ["OFFERMILACCTITLE", "Oferecer acesso militar", "GFX_diplomacy_action_access"],
		"revoke_military_access": ["REVOKEMILACCTITLE", "Revogar acesso militar", "GFX_diplomacy_action_access"],
		"ask_fleet_basing": ["NAVALACCTITLE", "Pedir bases da frota", "GFX_diplomacy_action_access"],
		"warn": ["WARNTITLE", "Enviar aviso", "GFX_diplomacy_action_influence"],
		"vassalize": ["VASSALTITLE", "Oferecer vassalagem", "GFX_diplomacy_action_influence"],
		"break_vassal": ["BREAKVASSALTITLE", "Romper vassalagem", "GFX_diplomacy_action_influence"],
		"toggle_march": ["DESIGNATEMARCHTITLE", "Designar marca", "GFX_diplomacy_action_influence"],
		"threaten_war": ["THREATENWARTITLE", "Ameaçar com guerra", "GFX_diplomacy_action_influence"],
		"enforce_peace": ["ENFORCEPEACETITLE", "Impor a paz", "GFX_diplomacy_action_influence"],
		"send_gift": ["SENDGIFTTITLE", "Enviar presente", "GFX_diplomacy_action_economy"],
		"give_subsidies": ["WAR_SUBSIDIESTITLE", "Dar subsídios", "GFX_diplomacy_action_economy"],
		"transfer_trade_power": ["TRANSFER_TRADE_POWERTITLE", "Transferir poder comercial", "GFX_diplomacy_action_economy"],
		"embargo": ["EMBARGOTITLE", "Embargo", "GFX_diplomacy_action_economy"],
		"knowledge_sharing": ["KNOWLEDGE_SHARING_TITLE", "Partilha de conhecimento", "GFX_diplomacy_action_economy"],
		"sell_province": ["SELLPROVTITLE", "Vender província", "GFX_diplomacy_action_economy"],
		"sell_ships": ["SELLSHIPSTITLE", "Vender navios", "GFX_diplomacy_action_economy"],
		"take_on_debt": ["TAKEONDEBTTITLE", "Assumir dívida externa", "GFX_diplomacy_action_great_powers"],
		"influence_nation": ["INFLUENCENATIONTITLE", "Influenciar nação", "GFX_diplomacy_action_great_powers"],
		"force_break_alliance": ["BREAKALLIANCETITLE", "Forçar a romper aliança", "GFX_diplomacy_action_great_powers"],
		"excommunicate": ["EXCOMMUNICATETITLE", "Excomungar", "GFX_diplomacy_action_papacy"],
		"lift_excommunication": ["EXCOMMUNICATETITLE", "Revogar a excomunhão", "GFX_diplomacy_action_papacy"],
		"call_crusade": ["CALL_CRUSADETITLE", "Convocar cruzada", "GFX_diplomacy_action_papacy"]}
## Categorias da lista de ações do EU4, na ordem (chave DIPLOMACYACTION_CATEGORY_<id>, ícone) e as
## ações de cada uma (as nossas de DiploActions e, apagadas, as do EU4 que ainda não existem aqui).
const CATEGORIES := [["alliance", "GFX_diplomacy_action_alliance"], ["influence", "GFX_diplomacy_action_influence"],
		["relation", "GFX_diplomacy_action_relation"], ["dynasty", "GFX_diplomacy_action_dynasty"],
		["covert", "GFX_diplomacy_action_covert"], ["economy", "GFX_diplomacy_action_economy"],
		["access", "GFX_diplomacy_action_access"], ["favors", "GFX_diplomacy_action_favors"],
		["great_powers", "GFX_diplomacy_action_great_powers"], ["papacy", "GFX_diplomacy_action_papacy"]]
const CATEGORY_NAMES := {"alliance": "Ações de aliança", "influence": "Ações de influência", "relation": "Ações de relações",
		"dynasty": "Ações dinásticas", "covert": "Ações secretas", "economy": "Ações econômicas",
		"access": "Ações de acesso", "favors": "Favores", "great_powers": "Ações de grande potência", "papacy": "Ações papais"}
const CATEGORY_OF := {"alliance": "alliance", "break_alliance": "alliance", "join_coalition": "alliance",
		"leave_coalition": "alliance", "guarantee": "influence", "improve": "relation", "insult": "relation",
		"royal_marriage": "dynasty", "break_marriage": "dynasty", "build_spy_network": "covert", "support_rebels": "covert",
		"fabricate_claim": "covert", "slander_merchants": "covert", "sabotage_recruitment": "covert",
		"sow_discontent": "covert", "sabotage_reputation": "covert", "corrupt_officials": "covert",
		"infiltrate_administration": "covert", "steal_maps": "covert",
		"justify_trade_conflict": "covert", "agitate_for_liberty": "covert",
		"support_independence": "alliance", "ask_support_independence": "alliance", "share_maps": "relation",
		"claim_throne": "dynasty", "annex": "influence", "abandon_union": "dynasty",
		"grant_free_city": "influence", "revoke_free_city": "influence", "grant_electorate": "influence",
		"remove_electorate": "influence", "imperial_grace": "relation", "demand_unlawful": "influence", "invite_hre": "influence",
		"curry_favors": "influence", "prepare_for_war": "favors", "favors_for_trust": "favors", "favors_for_gold": "favors",
		"favors_for_men": "favors", "favors_for_sailors": "favors", "ask_military_access": "access",
		"offer_military_access": "access", "revoke_military_access": "access", "ask_fleet_basing": "access",
		"warn": "influence", "vassalize": "influence", "break_vassal": "influence", "toggle_march": "influence",
		"threaten_war": "influence", "enforce_peace": "influence", "send_gift": "economy", "give_subsidies": "economy",
		"transfer_trade_power": "economy", "embargo": "economy", "knowledge_sharing": "economy", "sell_province": "economy",
		"sell_ships": "economy", "take_on_debt": "great_powers", "influence_nation": "great_powers",
		"force_break_alliance": "great_powers", "excommunicate": "papacy", "lift_excommunication": "papacy",
		"call_crusade": "papacy"}
## Ações do EU4 que o jogo ainda não tem: categoria -> [[chave do título, nome em português]].
const TODO_ACTIONS := {"alliance": [["OFFERCONDOTTIERITITLE", "Oferecer condottieri"]],
		"influence": [
			],
		"relation": [],
		"dynasty": [],
		"covert": [],
		"economy": [["STEER_TRADETITLE", "Direcionar comércio"], ["OFFERLOANTITLE", "Oferecer empréstimo"]],
		"favors": [["TRADE_FAVORS_FOR_HEIR_DIPLO_ACTION", "Pedir parente como herdeiro"]],
		"great_powers": [["INTERVENEINWARTITLE", "Intervir na guerra"]]}
const GOOD := Color(0.55, 0.9, 0.45)
const BAD := Color(1.0, 0.42, 0.35)

var view: Eu4CountryView
var root: Control
var mode := ""                      # "actions" ou "opinions" ("" = conforme o país)
var open_cats := {}                 # categorias de ações abertas (como no EU4, começam fechadas)
const RIVAL_WINDOW_SHIFT := 72.0
var _choosing := false
var _dlg: Control                   # DeclareWarDialog do EU4
var _war_target := ""
var _war_cb := ""                   # casus belli escolhido ("" = sem casus belli)
var _armed := ""                     # ação esperando o segundo clique
var _called: Array = []             # aliados chamados              # janela de escolher rivais aberta (select_rivals_window)
var last_message := ""
var feedback := false                 # painel de feedback diplomático aberto
var _prev_mode := -1                 # modo de mapa antes do feedback


func setup(v: Eu4CountryView) -> bool:
	view = v
	root = v._open("countrydiplomacyview")
	if root == null:
		return false
	for n in HIDE:
		Eu4CountryView._hide(root, n)
	var srw := root.find_child("select_rivals_window", true, false) as Control
	if srw:
		srw.hide()
		# o fundo (choose_rivals_bg) só é opaco a partir de 121 px e a faixa verde do cabeçalho vem logo
		# depois: os rótulos/ordenação (y 20) e a lista (y 40) descem 72 px para ficar sobre ela
		for ch in srw.get_children():
			if ch is Control and String(ch.name) not in ["choose_rivals_bg", "back"]:
				(ch as Control).position.y += RIVAL_WINDOW_SHIFT
		var lst := srw.find_child("list", true, false) as Control
		if lst:
			lst.clip_contents = false     # as linhas começam em x −80 (bandeira e nome à esquerda da lista)
		var back := srw.find_child("back", true, false) as BaseButton
		if back:
			back.pressed.connect(func():
				_choosing = false
				view.refresh())
	for n in ["rivals_box", "label_rivals"]:          # no próprio país: clicar escolhe os rivais
		var rb := root.find_child(n, true, false) as Control
		if rb:
			rb.mouse_filter = Control.MOUSE_FILTER_STOP
			rb.gui_input.connect(func(e: InputEvent):
				if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT \
						and view.tag == view.player and view.diplo and view.diplo.rivals:
					_choosing = true
					view.refresh())
	_setup_declare()
	var ba := root.find_child("show_diploactions", true, false) as BaseButton
	if ba:
		ba.tooltip_text = Loc.s("Ações diplomáticas", "Diplomatic actions")
		ba.pressed.connect(func():
			mode = "actions"
			view.refresh())
	var bo := root.find_child("show_opinions", true, false) as BaseButton
	if bo:
		bo.tooltip_text = Loc.t("OPINION", "Opinião")
		bo.pressed.connect(func():
			mode = "opinions"
			view.refresh())
	var sh := root.find_child("countryshield", true, false) as BaseButton
	if sh:
		sh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fb := root.find_child("show_diplofeedback", true, false) as BaseButton
	if fb:
		fb.tooltip_text = Loc.t("SHOW_DIPLOMATIC_FEEDBACK", "Mostrar o feedback diplomático")
		fb.pressed.connect(func():
			if feedback:
				close_feedback()
			else:
				feedback = true
				_prev_mode = int(view.map.map_mode)
				view.map.feedback_tag = view.tag
				view.map.set_map_mode(MapView.MapMode.DIPLOMACIA)
			view.refresh())
	var mm := root.find_child("manual_manage_checkbox", true, false) as BaseButton
	if mm:
		mm.pressed.connect(func():
			var it: Interests = view.diplo.interests if view.diplo else null
			if it:
				it.toggle_manage(view.player, view.tag)
			view.refresh())
	for r in ATT_ROWS:
		var cbx := root.find_child(r[1] + "_checkbox", true, false) as BaseButton
		var att: String = r[0]
		if cbx:
			cbx.pressed.connect(func():
				var it: Interests = view.diplo.interests if view.diplo else null
				if it:
					it.set_attitude(view.player, view.tag, att)
				view.refresh())
	return true


## Fecha o feedback diplomático e devolve o modo de mapa.
func close_feedback() -> void:
	if not feedback:
		return
	feedback = false
	view.map.feedback_tag = ""
	if _prev_mode >= 0:
		view.map.set_map_mode(_prev_mode as MapView.MapMode)
	else:
		view.map.refresh_colors()


## O jogador escolhe províncias de interesse no mapa (feedback aberto no próprio país).
func picking_interests() -> bool:
	return feedback and root.is_visible_in_tree() and view.tag == view.player and view.diplo != null and view.diplo.interests != null


func _flag_tex(t: String) -> Texture2D:
	var ft := view.map.flag_texture(t)
	var img := ft.get_image() if ft else null
	return ImageTexture.create_from_image(img) if img else null


func _num(x: float) -> String:
	return ("%+d" % roundi(x))


func fill(tag: String) -> void:
	var map := view.map
	var c: Dictionary = map.countries[tag]
	var dip := view.diplo
	var d := view.diplomacy
	var player := view.player
	view._txt(root, "window_title", Loc.t("HEADER_DIPLOMACY", "Diplomacia"))
	var sh := root.find_child("countryshield", true, false) as Eu4Gui.Button2
	if sh:
		sh.set_flag(_flag_tex(tag))
	var ri := root.find_child("religion_icon", true, false) as Eu4Gui.Icon
	if ri:
		ri.set_religion(map.religions.get(c.get("religion", ""), {}))
	view._txt(root, "label_nation", c["name"])
	view._txt(root, "label_fog", rank_title(tag))
	var rank := root.find_child("government_rank", true, false) as Eu4Gui.Icon
	if rank:
		rank.set_frame((view.power.states.rank(tag) if view.power.states else clampi(int(c.get("rank", 1)), 1, 3)) - 1)
		rank.tooltip_text = Loc.t("RANK_%d" % (view.power.states.rank(tag) if view.power.states else int(c.get("rank", 1))), "")
	var hre := root.find_child("member_of_HRE", true, false) as Control
	if hre and d:
		hre.visible = d.in_hre(tag)
		hre.tooltip_text = Loc.t("HINT_HRE_TITLE", "Sacro Império")
	# governante e herdeiro
	var m: Dictionary = c.get("monarch", {})
	var ruler := (str(m.get("name", "")) + " " + str(m.get("dynasty", ""))).strip_edges()
	if is_regency(tag) or ruler == "":       # regência (regent = yes no histórico) ou sem governante
		ruler = (ruler + " " + Loc.t("INTERREGNUM", "(Interregno)")).strip_edges()
	view._txt(root, "label_ruler", ruler, view.diplo.unions.death_text(tag) if view.diplo and view.diplo.unions and str(c.get("government", "")) == "monarchy" else "")
	for cat in ["adm", "dip", "mil"]:
		view._txt(root, "ruler_%s_value" % cat, str(int(m.get(cat, 0))))
	var heir: Dictionary = c.get("heir", {})
	view._txt(root, "monarch_heir_label", Loc.t("HEIR", "Herdeiro") + ":" if not heir.is_empty() else "")
	view._txt(root, "monarch_heir_name", (str(heir.get("name", "")) + " " + str(heir.get("dynasty", ""))).strip_edges()
			if not heir.is_empty() else Loc.t("NO_HEIR", "Sem herdeiro legítimo"))
	view._txt(root, "monarch_heir_info", ("%d/%d/%d" % [int(heir.get("adm", 0)), int(heir.get("dip", 0)), int(heir.get("mil", 0))]) \
			if not heir.is_empty() else "")
	# números do país
	var pw := view.power
	if pw and pw.state.has(tag):
		for cat in ["adm", "dip", "mil"]:
			view._txt(root, cat + "_value", str(pw.tech(tag, cat)), Loc.s("Nível de tecnologia", "Technology level"))
		var n := 0
		for g in pw.adopted(tag):
			n += int(g["n"])
		view._txt(root, "ideas_value", str(n), Loc.s("Ideias compradas", "Ideas bought"))
	view._txt(root, "cultures_value", str(1 + c.get("accepted_cultures", []).size()),
			Loc.t("HINT_ACCEPTCULTURE_TITLE", "Culturas aceitas"))
	if view.manpower:
		view._txt(root, "manpower_value", Manpower.fmt(view.manpower.of(tag)), Loc.s("Efetivo: %s de %s",
				"Manpower: %s of %s") % [Manpower.fmt(view.manpower.of(tag)), Manpower.fmt(view.manpower.max_of(tag))])
		var ml := root.find_child("manpower_value", true, false) as Control
		if ml:
			ml.z_index = 1        # "116k" passa por cima da borda do ícone (que vem depois no .gui)
	if view.stability:
		view._txt(root, "stability_value", Stability.fmt(view.stability.of(tag)), view.stability.tooltip(tag))
	if view.prestige:
		view._txt(root, "prestige_value", str(roundi(view.prestige.of(tag))), view.prestige.tooltip(tag))
	# reputação diplomática e relações diplomáticas usadas/limite (wiki Diplomacy)
	if view.power:
		var rep: float = view.power.modifier(tag, "diplomatic_reputation")
		view._txt(root, "reputation_value", ("%+.1f" % rep).replace(".", Loc.dec) if rep != 0.0 else "0",
				Loc.clean(Loc.t("DIPLOMATIC_REPUTATION", "Reputação diplomática")))
	if dip:
		view._txt(root, "num_relations_value", "%d/%d" % [dip.relations_used(tag), dip.relation_slots(tag)],
				Loc.s("Relações diplomáticas: %d de %d (cada uma acima custa 1 ponto diplomático por mês)",
				"Diplomatic relations: %d of %d (each one above costs 1 diplomatic power per month)") % [dip.relations_used(tag), dip.relation_slots(tag)])
	if view.economy:
		view._txt(root, "score_value", str(int(view.economy.development(tag))), Loc.t("DEVELOPMENT_TEXT", "Desenvolvimento"))
		view._txt(root, "corruption_value", (("%.1f" % view.economy.corruption_of(tag)).replace(".", Loc.dec)),
				Loc.t("corruption", "Corrupção"))
	# opiniões entre o país e o jogador
	var rel_vis := dip != null and dip.enabled() and player != "" and player != tag
	# reputação e relações usadas ficam no lugar das opiniões (no .gui, as mesmas caixas): só no próprio país
	for n in ["num_relations_bg", "num_relations_value", "num_relations_icon", "reputation_bg", "reputation_icon", "reputation_value"]:
		_show(root, n, not rel_vis)
	for n in ["relation_bg", "relation_value", "relation_bg_2", "relation_value_2", "improve_relation_icon",
			"improve_relation_bg", "improve_relation_value"]:
		var x := root.find_child(n, true, false) as Control
		if x:
			x.visible = rel_vis
	if rel_vis:
		var o1 := dip.opinion(tag, player)
		var o2 := dip.opinion(player, tag)
		_value(root, "relation_value", _num(o1), o1, Loc.f("OPINIONOF", {"WHO_ADJ": c["name"], "NAME": map.countries[player]["name"]},
				"Opinião de %s sobre %s:" % [c["name"], map.countries[player]["name"]]) + "\n" \
				+ DiploActions.breakdown_text(dip.breakdown(tag, player)) \
				+ ("\n\n" + view.power.mind.text(tag, player) if view.power.mind else "") \
				+ ("\n\n" + Loc.clean(Loc.f("DIPLO_WHO_TRUST", {"WHO1": c["name"], "WHO2": map.countries[player]["name"]},
						"%s confia em %s: " % [c["name"], map.countries[player]["name"]])) + str(roundi(dip.trust.of(tag, player))) \
						+ " (" + Trust.level_text(dip.trust.of(tag, player)) + ")" if dip.trust else "") \
				+ ("\n" + dip.favors.tooltip(player, tag) if dip.favors else ""))
		_value(root, "relation_value_2", _num(o2), o2, Loc.f("OPINIONOF", {"WHO_ADJ": map.countries[player]["name"],
				"NAME": c["name"]}, "Opinião de %s sobre %s:" % [map.countries[player]["name"], c["name"]]) + "\n" \
				+ DiploActions.breakdown_text(dip.breakdown(player, tag)))
		var imp: float = dip.timed.get(tag + ">" + player, {}).get("improved_relation", [0.0])[0]
		view._txt(root, "improve_relation_value", _num(imp), Loc.t("IMPROVE_RELATION_MODIFIER", "Relações melhoradas"))
	_fill_relations(tag)
	_fill_rivals(tag)
	_fill_feedback(tag, player, rel_vis)
	var m2 := mode if mode != "" else ("opinions" if tag == player else "actions")
	if tag == player or not rel_vis:
		m2 = "opinions"
	var al := root.find_child("diploaction_list", true, false) as Control
	var ol := root.find_child("diploopinion_list", true, false) as Control
	if al:
		al.visible = m2 == "actions" and not feedback
	if ol:
		ol.visible = m2 == "opinions" and not feedback
		if not ol.has_meta("tall") and al:       # a lista de opiniões ocupa o lugar das duas
			ol.set_meta("tall", true)
			ol.offset_top = al.offset_top
	for n in ["show_diploactions", "show_opinions"]:
		var b := root.find_child(n, true, false) as Eu4Gui.Button2
		if b:
			b.visible = rel_vis
			b.set_frame(1 if (n == "show_diploactions") == (m2 == "actions") else 0)
	if m2 == "actions":
		_fill_actions(tag)
	else:
		_fill_opinions(tag)


## Ícones de atitude ao lado das opiniões e o painel de feedback diplomático.
func _fill_feedback(tag: String, player: String, rel_vis: bool) -> void:
	var dip := view.diplo
	var mind: AIMind = view.power.mind if view.power else null
	var it: Interests = dip.interests if dip else null
	var a1 := root.find_child("attitude_icons_strip", true, false) as Eu4Gui.Icon
	var a2 := root.find_child("attitude_icons_strip02", true, false) as Eu4Gui.Icon
	for pair in [[a1, tag, player], [a2, player, tag]]:
		var ic: Eu4Gui.Icon = pair[0]
		if ic == null:
			continue
		ic.visible = rel_vis and mind != null
		if ic.visible:
			var att := str(mind.attitude(pair[1], pair[2]))
			ic.set_frame(int(ATT_FRAME.get(att, 0)))
			ic.tooltip_text = Loc.t("attitude_" + att, AIMind.NAMES.get(att, att)) + "\n" + Loc.clean(Loc.f("attitude_%s_desc" % att,
					{"COUNTRY": view.map.country_name(pair[1]), "TARGET": view.map.country_name(pair[2])}, AIMind.DESC.get(att, "")))
	var fb := root.find_child("show_diplofeedback", true, false) as Eu4Gui.Button2
	if fb:
		fb.visible = player != "" and dip != null and it != null
		fb.set_frame(1 if feedback else 0)
	if feedback and view.map.feedback_tag != tag:
		view.map.feedback_tag = tag
		view.map.refresh_colors()
	var own := tag == player
	for n in FEEDBACK_NODES:
		_show(root, n, false)
	if not feedback or it == null:
		return
	_show(root, "feedback_bg", true)
	if own:
		for n in ["provincelist_label", "provincelist_desc", "provincelist"]:
			_show(root, n, true)
		var pl := root.find_child("provincelist", true, false) as Control
		if pl:
			view.gui.fill_list(pl, "", 0)
			var items := pl.find_child("Items", true, false) as Control
			if items:
				for pid in it.list_of(tag):
					var l := Label.new()
					view.gui.style_label(l, "vic_18")
					var lv := it.level(tag, pid)
					l.text = str(view.map.provinces[pid]["name"])
					l.add_theme_color_override("font_color", Eu4Gui.TEXT_RED if lv == "vital" else Eu4Gui.TEXT_YELLOW)
					l.tooltip_text = it.desire_text(tag, pid) + "\n" + Loc.clean(Loc.t("DESIRE_PROV_VITAL_DESC" if lv == "vital"
							else "DESIRE_PROV_INTERESTING_DESC", ""))
					l.mouse_filter = Control.MOUSE_FILTER_STOP
					items.add_child(l)
		var desc := root.find_child("provincelist_desc", true, false) as Control
		if desc and pl:
			desc.visible = it.list_of(tag).is_empty()
		return
	if not rel_vis:
		return
	for n in ["trust_label", "diplomacy_trust_progress_bar", "diplomacy_trust_progress_frame", "diplomacy_trust_progress_indicator",
			"trust_value", "favors_label", "diplomacy_favors_progress_bar", "diplomacy_favors_progress_frame",
			"diplomacy_favors_progress_indicator", "favors_value", "manual_manage_label", "manual_manage_checkbox"]:
		_show(root, n, true)
	var tv: float = dip.trust.of(tag, player) if dip.trust else 50.0
	var fv: float = dip.favors.of(player, tag) if dip.favors else 0.0
	var ttip := Loc.clean(Loc.f("TRUST_DESC", {"COUNTRY": view.map.country_name(tag)}, "")) + "\n" \
			+ Loc.clean(Loc.f("DIPLO_WHO_TRUST", {"WHO1": view.map.country_name(tag), "WHO2": view.map.country_name(player)}, "")) \
			+ str(roundi(tv)) + " (" + Trust.level_text(tv) + ")"
	var ftip := Loc.clean(Loc.f("FAVORS_DESC", {"COUNTRY": view.map.country_name(tag)}, "")) + "\n" \
			+ (dip.favors.tooltip(player, tag) if dip.favors else "")
	_bar("trust", tv / 100.0, str(roundi(tv)), ttip)
	_bar("favors", fv / 100.0, str(roundi(fv)), ftip)
	var managed := it.manual.has(player + ">" + tag)
	var why := it.why_not_manage(player, tag)
	var mm := root.find_child("manual_manage_checkbox", true, false) as Eu4Gui.Button2
	if mm:
		mm.set_frame(1 if managed else 0)
		mm.tooltip_text = why if why != "" else Loc.clean(Loc.f("MANAGE_ATTITUDE_DESC", {"COUNTRY": view.map.country_name(tag)}, ""))
		Eu4Gui.set_enabled(mm, why == "" or managed)
	if not managed:
		return
	var cur := it.manual_of(player, tag)
	for r in ATT_ROWS:
		for suf in ["_icon", "_label", "_checkbox"]:
			_show(root, (r[0] if suf == "_icon" else r[1]) + suf, true)
		var cbx := root.find_child(r[1] + "_checkbox", true, false) as Eu4Gui.Button2
		if cbx:
			cbx.set_frame(1 if cur == r[0] else 0)
			var w := it.why_not_set(player, tag, r[0])
			cbx.tooltip_text = w if w != "" else Loc.t("attitude_" + r[0], AIMind.NAMES.get(r[0], r[0]))
			Eu4Gui.set_enabled(cbx, w == "")


## Barra de confiança/favores (0–1) com o indicador deslizando e o valor dentro dele. APROXIMAÇÃO: o .gui não dá a
## posição do indicador (o motor a calcula); fica centrado na barra, na altura dela.
func _bar(kind: String, r: float, txt: String, tip: String) -> void:
	var bar := root.find_child("diplomacy_%s_progress_bar" % kind, true, false) as Control
	var ind := root.find_child("diplomacy_%s_progress_indicator" % kind, true, false) as Control
	var val := root.find_child(kind + "_value", true, false) as Label
	if bar is Eu4Gui.Progress:
		(bar as Eu4Gui.Progress).set_value(r)
		bar.tooltip_text = tip
	if bar and ind:
		if not ind.has_meta("base_y"):
			ind.set_meta("base_y", true)
		ind.position = Vector2(bar.position.x + clampf(r, 0.0, 1.0) * bar.size.x - ind.size.x / 2.0,
				bar.position.y + bar.size.y / 2.0 - ind.size.y / 2.0)
		ind.tooltip_text = tip
		if val:
			val.text = txt
			val.size.x = 30
			val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			val.position = Vector2(ind.position.x + ind.size.x / 2.0 - 15.0, ind.position.y + ind.size.y / 2.0 - val.size.y / 2.0)
			val.z_index = 1
			ind.z_index = 1
	var lbl := root.find_child(kind + "_label", true, false) as Control
	if lbl:
		lbl.tooltip_text = tip
		lbl.mouse_filter = Control.MOUSE_FILTER_STOP


## Linhas "Enemies:" (quem tem o país como rival) e "Rivals:" (os rivais dele) com os escudos; no
## país do jogador, clicar em Rivals abre a select_rivals_window do EU4 (candidatos com bandeira,
## nome, opinião, exército e marinha; o botão põe ou tira o rival).
func _fill_rivals(tag: String) -> void:
	var rv: Rivals = view.diplo.rivals if view.diplo else null
	for n in ["label_enemies", "enemies_box", "label_rivals", "rivals_box", "label_rivals_not_possible"]:
		var x := root.find_child(n, true, false) as Control
		if x:
			x.visible = rv != null
	if rv == null:
		return
	_shields(root.find_child("enemies_box", true, false) as Control, rv.enemies_of(tag), "countrydiplomacyview_shielditem")
	var mine: Array = rv.of(tag)
	var can := rv.can_pick(tag)
	_shields(root.find_child("rivals_box", true, false) as Control, mine, "countrydiplomacyview_shielditem_rival")
	_show(root, "rivals_box", can)
	_show(root, "label_rivals", can)
	_show(root, "label_rivals_not_possible", not can)
	if not can:
		view._txt(root, "label_rivals_not_possible", Loc.t("no_possible_rivals", "Sem rivais possíveis"),
				Loc.t("RIVALS_NOT_POSSIBLE_SUBJECT", "Vassalos e sócios menores não escolhem rivais"))
	var tip := Loc.t("HINT_RIVAL_TEXT", "")
	if tag == view.player:
		tip = Loc.s("Clique para escolher os rivais.", "Click to choose rivals.") + ("\n\n" + tip if tip != "" else "")
	view._txt(root, "label_rivals", Loc.t("RIVALS", "Rivais:"), tip)
	var srw := root.find_child("select_rivals_window", true, false) as Control
	if srw:
		srw.visible = _choosing and tag == view.player
		var mpv := root.find_child("manpower_value", true, false) as Control
		if mpv:
			mpv.visible = not srw.visible      # desenhado por cima (z_index) do resto da aba
		if srw.visible:
			_fill_rival_choice(tag, srw)


func _show(r: Control, n: String, on: bool) -> void:
	var x := r.find_child(n, true, false) as Control
	if x:
		x.visible = on


func _shields(box: Control, tags: Array, item: String) -> void:
	if box == null:
		return
	for ch in box.get_children():
		box.remove_child(ch)
		ch.queue_free()
	for t in tags:
		var it := view.gui.build(item)
		if it == null:
			continue
		var sh := it.find_child("shield", true, false) as Eu4Gui.Button2
		if sh:
			sh.set_flag(_flag_tex(t))
			sh.tooltip_text = str(view.map.countries.get(t, {}).get("name", t))
			sh.pressed.connect(func(): view.show_country(t))
		it.custom_minimum_size = Vector2(30, 32)
		box.add_child(it)


func _fill_rival_choice(tag: String, srw: Control) -> void:
	var rv: Rivals = view.diplo.rivals
	var tags: Array = rv.of(tag).duplicate()
	for t in rv.candidates(tag):
		if not (t in tags):
			tags.append(t)
	var list := srw.find_child("list", true, false) as Control
	var rows := view.gui.fill_list(list, "possible_rival_entry", tags.size())
	var army: Army = view.army if "army" in view else null
	for i in rows.size():
		var t: String = tags[i]
		var row: Control = rows[i]
		var c: Dictionary = view.map.countries.get(t, {})
		var fl := row.find_child("flag", true, false) as TextureButton
		if fl:
			fl.texture_normal = view.map.flag_texture(t)
			fl.ignore_texture_size = true
			fl.stretch_mode = TextureButton.STRETCH_SCALE
		view._txt(row, "name", str(c.get("name", t)))
		var op := view.diplo.opinion(tag, t)
		view._txt(row, "opinion", "%+d" % op)
		if army:
			view._txt(row, "army", Manpower.fmt(float(army.regiments(t))))
		view._txt(row, "navy", "0")
		var is_r := rv.is_rival(tag, t)
		_show(row, "is_our_rival", is_r)
		var b := row.find_child("button_action", true, false) as BaseButton
		if b:
			var why := rv.why_not_remove(tag, t) if is_r else rv.why_not_add(tag, t)
			b.disabled = why != ""
			b.tooltip_text = (Loc.s("Tirar dos rivais (%d pontos diplomáticos)", "Remove rival (%d diplomatic power)") % rv.remove_cost()
					if is_r else Loc.s("Escolher como rival", "Set as rival")) + (("\n" + why) if why != "" else "")
			b.pressed.connect(func():
				if is_r:
					rv.remove(tag, t)
				else:
					rv.add(tag, t)
				view.refresh())


## Posição da DeclareWarDialog na aba: o fundo dela (Background em −12, −15) cobre a parte de baixo da
## tela do país, logo abaixo da faixa "Diplomacy", como nas capturas do EU4.
const RED_BUTTON := preload("res://shaders/red_button.gdshader")
const DLG_POS := Vector2(12, 0)


func _setup_declare() -> void:
	_dlg = view.gui.build("DeclareWarDialog")
	if _dlg == null:
		return
	root.add_child(_dlg)
	_dlg.position = DLG_POS
	_dlg.z_index = 2                  # acima do manpower_value (z_index 1) da aba
	_dlg.hide()
	for n in ["aggressive_expansion", "colonial_war_button", "colonial_war_text", "incomplete_enemy_forces_info_icon",
			"chance_string"]:
		var c := _dlg.find_child(n, true, false) as Control
		if c:
			c.hide()
	var desc := _dlg.find_child("Description", true, false) as Label
	if desc:                         # o texto fica na coluna da esquerda, com quebra de linha
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.size = Vector2(255, 160)
		desc.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	var dec := _dlg.find_child("DeclineButton", true, false) as BaseButton
	if dec:
		dec.pressed.connect(func(): _dlg.hide())
	var agr := _dlg.find_child("AgreeButton", true, false) as BaseButton
	if agr:
		agr.pressed.connect(func():
			var msg := view.diplo.declare_war_with(view.player, _war_target, _war_cb, _called)
			_dlg.hide()
			view.message.emit(msg)
			view.refresh())
	var nb := _dlg.find_child("no_wargoal_banner", true, false) as BaseButton
	if nb:
		nb.pressed.connect(func():
			_war_cb = ""
			_fill_declare())


## Abre a janela de declarar guerra a `tag` com o melhor casus belli e todos os aliados chamados.
func open_declare(tag: String) -> void:
	_war_target = tag
	var cbs: CasusBelli = view.diplo.cbs
	_war_cb = cbs.best(view.player, tag) if cbs else ""
	_called = []
	for al in view.diplomacy.allies(view.player):
		_called.append(al)
	_dlg.show()
	_dlg.move_to_front()            # por cima do que a aba montou depois
	_fill_declare()


func _goal_name(goal: String, a: String, b: String) -> String:
	var wg: Dictionary = {}
	for g in view.map.war_goals:
		if g["id"] == goal:
			wg = g
	var typ := str(wg.get("type", ""))
	var cap_of := a if typ.begins_with("defend") else b
	var cap := int(view.map.countries.get(cap_of, {}).get("capital", -1))
	var cap_name: String = view.map.provinces[cap]["name"] if cap >= 0 and cap < view.map.provinces.size() else ""
	return Loc.f(goal, {"CAPITAL": cap_name}, Eu4Importer.pretty_key(goal))


func _fill_declare() -> void:
	var a := view.player
	var b := _war_target
	var map := view.map
	var cbs: CasusBelli = view.diplo.cbs
	for n in [["LeftShield", a], ["RightShield", b]]:
		var sh := _dlg.find_child(n[0], true, false) as Eu4Gui.Button2
		if sh:
			sh.set_flag(_flag_tex(n[1]))
			sh.tooltip_text = str(map.countries.get(n[1], {}).get("name", n[1]))
	view._txt(_dlg, "Title", Loc.t("WARTITLE", "Declarar guerra"))
	# texto: casus belli e objetivo de guerra (ou sem casus belli)
	var txt := ""
	var goal := cbs.war_goal_of(_war_cb) if cbs and _war_cb != "" else ""
	if _war_cb != "":
		txt = Loc.s("Casus belli: %s", "Casus Belli: %s") % CasusBelli.name_of(_war_cb) + "
" + Loc.t(_war_cb + "_desc", "")
		if goal != "":
			txt += "

" + Loc.t("WAR_GOAL", "Objetivo de guerra") + ": " + _goal_name(goal, a, b) + "
" \
					+ Loc.f(goal + "_desc", {"COUNTRY": map.countries[a]["name"] if goal.begins_with("defend") else map.countries[b]["name"]}, "")
	else:
		txt = Loc.t("STABHIT_FROM_NO_CB", "Sem casus belli")
	var war_cost: String = view.diplo.war_cost_text(a, b, _war_cb)
	if war_cost != "":
		txt += "\n" + war_cost
	var desc := _dlg.find_child("Description", true, false) as Label
	if desc:
		desc.text = txt
	# lista dos casus belli (o escolhido com a faixa verde e o objetivo embaixo)
	var list := _dlg.find_child("war_goals", true, false) as Control
	view.gui.fill_list(list, "", 0)
	for cb in (cbs.available(a, b) if cbs else []):
		var row := view.gui.add_item(list, "DeclareWarDialog_wargoalcbentry")
		if row == null:
			continue
		view._txt(row, "name", CasusBelli.name_of(cb))
		var ban := row.find_child("banner", true, false) as Control
		if ban:
			ban.modulate = Color.WHITE if cb == _war_cb else Color(0.6, 0.6, 0.6)
			ban.mouse_filter = Control.MOUSE_FILTER_STOP
			ban.tooltip_text = Loc.t(cb + "_desc", "")
			var cbid: String = cb
			ban.gui_input.connect(func(e: InputEvent):
				if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
					_war_cb = cbid
					_fill_declare())
		if cb == _war_cb and goal != "":
			var gr := view.gui.add_item(list, "DeclareWarDialog_wargoalentry")
			if gr:
				view._txt(gr, "name", _goal_name(goal, a, b))
	var nb := _dlg.find_child("no_wargoal_banner", true, false) as Eu4Gui.Button2
	if nb:
		nb.set_frame(1 if _war_cb == "" else 0)
	# aliados dos dois lados (os nossos com a marca de chamar) e os exércitos de cada lado
	var s := view.diplo.war.sides(a, b, [], _called)
	var att: Array = s[0]
	var dfn: Array = s[1]
	_belligerents(_dlg.find_child("enemies", true, false) as Control, dfn.filter(func(t): return t != b), "DeclareWarDialog_enemyentry", false)
	var callable := view.diplomacy.allies(a).filter(func(t): return not (t in dfn))
	_belligerents(_dlg.find_child("allies", true, false) as Control, callable, "DeclareWarDialog_allyentry", true)
	_totals("enemies", dfn)
	_totals("allies", att)
	var agr := _dlg.find_child("AgreeButton", true, false) as BaseButton
	if agr:
		var why := view.diplo.why_not("declare_war", a, b)
		view._set_button_text(agr, Loc.t("CONFIRM", "Confirmar"))
		# como a dica do EU4: o motivo em vermelho (§R), uma linha em branco e a descrição
		agr.tooltip_text = ("§R- " + why + "§!\n\n" if why != "" else "") + Loc.rich("WARDESC", {}, "Em guerra, suas tropas podem entrar "
				+ "nas terras do inimigo. Ocupando províncias e exigindo-as na paz você as conquista. Sem casus belli a "
				+ "estabilidade cai muito ao declarar.")
		Eu4Gui.set_enabled(agr, why == "")


func _belligerents(list: Control, tags: Array, item: String, ours: bool) -> void:
	if list == null:
		return
	var rows := view.gui.fill_list(list, item, tags.size())
	for i in rows.size():
		var t: String = tags[i]
		var row: Control = rows[i]
		var fl := row.find_child("country_flag", true, false) as Eu4Gui.Button2
		if fl:
			fl.set_flag(_flag_tex(t))
		view._txt(row, "name", str(view.map.countries.get(t, {}).get("name", t)))
		for n in ["favors_cost", "promise_land_checkbox", "ai_accept", "ai_coalition"]:
			var c := row.find_child(n, true, false) as Control
			if c:
				c.hide()
		# chamado ofensivo (wiki Alliance): o aliado da IA só vem com razões positivas e os favores (CALL_TO_ARMS_COST)
		var fv: Favors = view.diplo.favors
		var willing := true
		if ours and fv and t != view.player:
			var reasons := fv.call_reasons(view.player, t, _war_target, true)
			willing = fv.accepts_call(view.player, t, _war_target, true)
			var acc := row.find_child("ai_accept", true, false) as Eu4Gui.Icon
			if acc:
				acc.show()
				acc.set_frame(1 if willing else 0)
				acc.tooltip_text = "\n".join(reasons.map(func(x): return str(x[0]) + " " + ("%+d" % int(x[1]))))
			var fc := row.find_child("favors_cost", true, false) as Control
			if fc:
				fc.show()
				view._txt(row, "favors_cost", str(roundi(fv._d("CALL_TO_ARMS_COST", 10))))
				fc.tooltip_text = Loc.clean(Loc.f("CALL_FAVORS_COST", {"COUNTRY": view.map.country_name(t),
						"AMOUNT": str(roundi(fv._d("CALL_TO_ARMS_COST", 10)))}, "")) + "\n" + fv.tooltip(view.player, t)
			if not willing:
				_called.erase(t)
		var cb := row.find_child("call_checkbox", true, false) as Eu4Gui.Button2
		if cb:
			var on: bool = (t in _called) if ours else true
			cb.set_frame(1 if on else 0)
			cb.tooltip_text = (Loc.s("Chamar para a guerra", "Call to arms") if ours else Loc.s("Entra na guerra", "Joins the war"))
			if ours and not willing:
				Eu4Gui.set_enabled(cb, false)
			elif ours:
				cb.pressed.connect(func():
					if t in _called:
						_called.erase(t)
					else:
						_called.append(t)
					_fill_declare())


## Infantaria/cavalaria/artilharia (milhares de homens) e regimentos de um lado da guerra.
func _totals(prefix: String, tags: Array) -> void:
	var army: Army = view.army
	var men := {"infantry": 0.0, "cavalry": 0.0, "artillery": 0.0}
	if army:
		for ar in army.armies.values():
			if ar["tag"] in tags:
				for r in ar["regs"]:
					men[r["type"]] = float(men.get(r["type"], 0.0)) + float(r["str"])
	view._txt(_dlg, prefix + "_infantry_value", Manpower.fmt(men["infantry"]))
	view._txt(_dlg, prefix + "_cavalry_value", Manpower.fmt(men["cavalry"]))
	view._txt(_dlg, prefix + "_artillery_value", Manpower.fmt(men["artillery"]))
	view._txt(_dlg, prefix + "_total_amount_value", Manpower.fmt(men["infantry"] + men["cavalry"] + men["artillery"]))


static var _titles := {}
static var _gov_cache := {}
static var _regency := {}


## Título do posto do país como no EU4 (common/government_names: a primeira entrada cujo trigger vale;
## "Kingdom", "Království"...). Sem government_rank no histórico o EU4 usa o posto 2 (os ducados o
## têm = 1 explícito).
func rank_title(tag: String) -> String:
	if not _titles.has(tag):
		var t := gov_title(tag, "rank")
		_titles[tag] = t if t != "" else view._gov_name(view.map.countries.get(tag, {}))
	return _titles[tag]


## Posto do país (1–3; 2 quando o histórico não diz).
func rank_of(tag: String) -> int:
	var c: Dictionary = view.map.countries.get(tag, {})
	return clampi(int(c.get("rank", 2)) if c.get("rank") != null else 2, 1, 3)


## Campo do government_names do país para o posto dele: "rank" (Kingdom), "ruler_male" (King),
## "ruler_female", "heir_male"...; "" se nenhuma entrada vale.
func gov_title(tag: String, field: String) -> String:
	var key := tag + "|" + field
	if _gov_cache.has(key):
		return _gov_cache[key]
	var rank := rank_of(tag)
	var out := ""
	var files := Eu4Data.folder("common/government_names")
	var names := files.keys()
	names.sort()
	var cbs: CasusBelli = view.diplo.cbs if view.diplo else null
	for f in names:
		for kv in files[f]:
			if not (kv[1] is Array):
				continue
			var trig: Array = []
			var vals: Array = []
			for x in kv[1]:
				if x[0] == "trigger" and x[1] is Array:
					trig = _mechanics(x[1])
				elif x[0] == field and x[1] is Array:
					vals = x[1]
			if vals.is_empty() or cbs == null or cbs.check(trig, tag, tag) != true:
				continue
			for r in vals:
				if str(r[0]) == str(rank):
					out = Loc.t(str(r[1]), str(r[1]).capitalize())
			break
		if out != "":
			break
	_gov_cache[key] = out
	return out


## has_reform = <governo>_mechanic (reforma que o EU4 dá a todo governo daquele tipo, fora da lista de
## reformas do país) vira government = <governo>.
static func _mechanics(tree: Array) -> Array:
	var out := []
	for kv in tree:
		if kv[0] == "has_reform" and str(kv[1]).ends_with("_mechanic"):
			out.append(["government", str(kv[1]).trim_suffix("_mechanic")])
		elif kv[1] is Array:
			out.append([kv[0], _mechanics(kv[1])])
		else:
			out.append(kv)
	return out


## O governante de 1444 é um conselho de regência (`regent = yes` no history/countries)?
static func is_regency(tag: String) -> bool:
	if _regency.has(tag):
		return _regency[tag]
	var hist := Eu4Data.folder("history/countries")
	var tree: Array = []
	for k in hist:
		if str(k).begins_with(tag + " ") or str(k).begins_with(tag + "-") or str(k) == tag:
			tree = hist[k]
			break
	var best := -1
	var regent := false
	for kv in tree:                     # o monarch mais recente até 11/11/1444
		var mons := []
		if kv[0] == "monarch" and kv[1] is Array:
			mons.append([kv[1], 0])
		elif kv[1] is Array:
			var d := Discovery._date_num(str(kv[0]))
			if d < 0 or d > 14441111:
				continue
			for x in kv[1]:
				if x[0] == "monarch" and x[1] is Array:
					mons.append([x[1], d])
		for mon in mons:
			if int(mon[1]) >= best:
				best = int(mon[1])
				regent = false
				for x in mon[0]:
					if x[0] == "regent" and str(x[1]) == "yes":
						regent = true
	_regency[tag] = regent
	return regent


func _value(r: Control, n: String, text: String, v: float, tip: String) -> void:
	view._txt(r, n, text, tip)
	var l := r.find_child(n, true, false) as Label
	if l:
		l.add_theme_color_override("font_color", GOOD if v > 0 else (BAD if v < 0 else Color.WHITE))


func _fill_relations(tag: String) -> void:
	var d := view.diplomacy
	var list := root.find_child("diplomatic_listbox", true, false) as Control
	if d == null or list == null:
		return
	var rows := []          # [ícone, texto, países]
	if view.diplo and view.diplo.war:
		rows.append(["GFX_diplomacy_war", Loc.s("Em guerra com", "At war with"), view.diplo.war.enemies_of(tag)])
	var co: Coalition = view.diplo.coalition if view.diplo else null
	if co:
		var t := co.target_of(tag)
		rows.append(["GFX_diplomacy_coalitions", Loc.s("Em coalizão contra", "In a coalition against"),
				[t] if t != "" else []])
		rows.append(["GFX_diplomacy_coalitions_against", Loc.s("Coalizão contra ele", "Coalition against them"),
				co.members_against(tag)])
	rows.append(["GFX_diplomacy_alliances", Loc.t("LEDGER_ALLIES", "Aliados"), d.allies(tag)])
	rows.append(["GFX_diplomacy_royalmarriage", Loc.t("royal_marriage", "Casamentos reais"), d.marriages(tag)])
	var subs := []
	for s in d.subjects(tag):
		subs.append(s[0])
	rows.append(["GFX_diplomacy_leadvassal", Loc.t("HEADER_SUBJECTS", "Súditos"), subs])
	var ov := d.overlord(tag)
	rows.append(["GFX_diplomacy_amvassal", Loc.t("HEADER_OVERLORD", "Suserano"), [ov[0]] if ov.size() > 0 else []])
	rows.append(["GFX_diplomacy_guaranting", Loc.t("GUARANTEEING", "Garantindo"), d.guarantees(tag)])
	rows.append(["GFX_diplomacy_guaranteed", Loc.s("Garantido por", "Guaranteed by"), d.guarantors(tag)])
	if view.diplo:
		rows.append(["GFX_diplomacy_we_increase_relation", Loc.t("MACRO_IMPROVE_RELATIONS", "Melhorando relações"),
				view.diplo.improving.get(tag, [])])
	rows = rows.filter(func(r): return not (r[2] as Array).is_empty())
	var items := view.gui.fill_list(list, "countrydiplomacyview_diplistitem", rows.size())
	for i in items.size():
		var row: Control = items[i]
		var ic := row.find_child("icon", true, false) as Eu4Gui.Icon
		if ic:
			if view.gui.sprites.has(rows[i][0]):
				ic.set_sprite(view.gui, rows[i][0], 0)
			ic.tooltip_text = rows[i][1]
		view._txt(row, "infotext", "")
		var box := row.find_child("box", true, false) as Control
		if box == null:
			continue
		for t in rows[i][2]:
			if not view.map.countries.has(t):
				continue
			var holder := view.gui.build("countrydiplomacyview_shielditem")
			if holder == null:
				continue
			holder.custom_minimum_size = Vector2(28, 32)
			box.add_child(holder)
			var s := holder.find_child("shield", true, false) as Eu4Gui.Button2
			if s:
				s.set_flag(_flag_tex(t))
				s.tooltip_text = "%s: %s" % [rows[i][1], view.map.countries[t]["name"]]
				var tt: String = t
				s.pressed.connect(func(): view.show_country(tt))


func _fill_actions(tag: String) -> void:
	var dip := view.diplo
	var list := root.find_child("diploaction_list", true, false) as Control
	var player := view.player
	var ids := []
	for a in DiploActions.ACTIONS:
		# romper só aparece quando há o que romper; insultar/garantir/aliança sempre
		if a == "break_alliance" and not (tag in view.diplomacy.allies(player)):
			continue
		if a == "break_marriage" and not (tag in view.diplomacy.marriages(player)):
			continue
		if a in ["annex", "abandon_union"]:       # só com súdito nosso
			var sov := view.diplomacy.overlord(tag)
			if sov.is_empty() or str(sov[0]) != player or (a == "abandon_union" and not dip.unions.is_union(str(sov[1]))):
				continue
		if a == "alliance" and tag in view.diplomacy.allies(player):
			continue
		var ppc: Papacy = dip.papacy
		if a in ["excommunicate", "lift_excommunication", "call_crusade"] and (ppc == null or ppc.controller != player
				or (a == "excommunicate" and (not ppc.is_catholic(tag) or ppc.is_excommunicated(tag)))
				or (a == "lift_excommunication" and not ppc.is_excommunicated(tag))
				or (a == "call_crusade" and ppc.is_catholic(tag))):
			continue
		var gpw: GreatPowers = dip.great_powers
		if a in ["take_on_debt", "influence_nation", "force_break_alliance"] and (gpw == null or not gpw.is_great(player) or gpw.is_great(tag)):
			continue
		if a == "force_break_alliance" and view.diplomacy.allies(tag).is_empty():
			continue
		if a == "take_on_debt" and view.economy and view.economy.loan_count(tag) == 0:
			continue
		var ac: Access = dip.access
		if a == "revoke_military_access" and (ac == null or not ac.has_mil(tag, player)):
			continue
		if a == "offer_military_access" and (ac == null or ac.has_mil(tag, player)):
			continue
		if a in ["break_vassal", "toggle_march"]:
			var ovx := view.diplomacy.overlord(tag)
			if ovx.is_empty() or str(ovx[0]) != player or not (str(ovx[1]) in ["vassal", "march"]):
				continue
		if a == "vassalize" and not (tag in view.diplomacy.allies(player)):
			continue
		if a == "enforce_peace" and (ac == null or ac.enforce_war(tag).is_empty()):
			continue
		if a in ["grant_free_city", "revoke_free_city", "grant_electorate", "remove_electorate", "imperial_grace",
				"demand_unlawful", "invite_hre"]:     # ações do imperador: só aparecem para o imperador
			var h: HRE = dip.hre
			if h == null or player != view.diplomacy.emperor:
				continue
			if a == "revoke_free_city" and not h.is_free_city(tag):
				continue
			if a == "grant_free_city" and h.is_free_city(tag):
				continue
			if a == "remove_electorate" and not view.diplomacy.is_elector(tag):
				continue
			if a == "grant_electorate" and view.diplomacy.is_elector(tag):
				continue
			if a in ["grant_free_city", "grant_electorate", "imperial_grace", "revoke_free_city", "remove_electorate"] and not h.is_member(tag):
				continue
			if a == "invite_hre" and h.is_member(tag):
				continue
			if a == "demand_unlawful" and h.unlawful(tag).is_empty():
				continue
		if a == "royal_marriage" and tag in view.diplomacy.marriages(player):
			continue
		var at_war: bool = dip.war != null and dip.war.hostile(player, tag)
		if (a == "declare_war" and at_war) or (a == "white_peace" and not at_war):
			continue
		if at_war and a in ["improve", "alliance", "royal_marriage", "guarantee", "insult"]:
			continue
		var co: Coalition = dip.coalition
		var member: bool = co != null and co.target_of(player) == tag
		if a == "leave_coalition" and not member:
			continue
		# entrar só aparece com expansão agressiva contra o país
		if a == "join_coalition" and (co == null or member or at_war or co.ae(player, tag) < 1.0):
			continue
		ids.append(a)
	view.gui.fill_list(list, "", 0)
	# topo: declarar guerra / pedir paz (sem categoria, como no EU4)
	for a in ids:
		if a in ["declare_war", "white_peace"]:
			var top := view.gui.add_item(list, "diploactionentry_category")
			if top:
				_category_row(top, "", Loc.t("WARTITLE" if a == "declare_war" else "PEACETITLE",
						"Declarar guerra" if a == "declare_war" else "Pedir paz"), ACTIONS[a][2])
				_action_row(top, a, tag, player)
				var tb := top.find_child("button_diploaction", true, false) as CanvasItem
				if tb and a == "declare_war":          # vermelho, como no EU4
					var mat := ShaderMaterial.new()
					mat.shader = RED_BUTTON
					tb.material = mat
	for cat in CATEGORIES:
		var cid: String = cat[0]
		var head := view.gui.add_item(list, "diploactionentry_category")
		if head == null:
			continue
		_category_row(head, cid, Loc.t("DIPLOMACYACTION_CATEGORY_" + cid, CATEGORY_NAMES[cid]), cat[1])
		if not open_cats.get(cid, false):
			continue
		for a in ids:
			if CATEGORY_OF.get(a, "") == cid:
				var row := view.gui.add_item(list, "diploactionentry")
				if row:
					_action_row(row, a, tag, player)
		for t in TODO_ACTIONS[cid]:
			var row := view.gui.add_item(list, "diploactionentry")
			if row:
				_todo_row(row, Loc.t(t[0], t[1]))
	if last_message != "":
		view.message.emit(last_message)
		last_message = ""


## Cabeçalho de categoria (cid "" = linha de declarar guerra/pedir paz: sem o +/−).
func _category_row(row: Control, cid: String, title: String, icon: String) -> void:
	var btn := row.find_child("button_diploaction", true, false) as BaseButton
	if btn:
		view._set_button_text(btn, title)
	var ic := row.find_child("category_icon", true, false) as Eu4Gui.Icon
	if ic:
		ic.visible = view.gui.sprites.has(icon)
		if ic.visible:
			ic.set_sprite(view.gui, icon, 0)
	var ex := row.find_child("expand", true, false) as Eu4Gui.Icon
	if ex:
		ex.visible = cid != ""
		ex.set_frame(1 if open_cats.get(cid, false) else 0)
	if btn and cid != "":
		btn.pressed.connect(func():
			open_cats[cid] = not open_cats.get(cid, false)
			view.refresh())


## Ação do EU4 que o jogo ainda não tem: apagada, com o X vermelho.
func _todo_row(row: Control, name: String) -> void:
	var btn := row.find_child("button_diploaction", true, false) as BaseButton
	if btn:
		view._set_button_text(btn, name)
		btn.disabled = true
		btn.tooltip_text = name + "\n" + Loc.s("Ainda não existe neste jogo", "Not in this game yet")
	for n in ["action_icon", "cb_list_icon", "diplomat"]:
		var c := row.find_child(n, true, false) as Control
		if c:
			c.hide()
	var acc := row.find_child("ai_accept", true, false) as Eu4Gui.Icon
	if acc:
		acc.show()
		acc.set_frame(0)


func _action_row(row: Control, a: String, tag: String, player: String) -> void:
	var dip := view.diplo
	if true:
		var info: Array = ACTIONS[a]
		var name := Loc.t(info[0], info[1]) if info[0] != "" else Loc.s(info[1], {"guarantee": "Guarantee Independence",
				"break_marriage": "Break Royal Marriage", "white_peace": "Sue for Peace",
				"declare_war": "Declare War", "join_coalition": "Join Coalition", "leave_coalition": "Leave Coalition"}.get(a, info[1]))
		if a == "improve" and dip.is_improving(player, tag):
			name = Loc.t("RECALL", "Chamar de volta") + " — " + Loc.t("MACRO_IMPROVE_RELATIONS", "Melhorar relações")
		if a == "ask_support_independence" and dip.liberty and dip.liberty.is_supporting(tag, player):
			name = Loc.t("CANCELASKSUPPORTINDEPENDENCETITLE", "Fim do apoio à independência")
		if a == "support_independence" and dip.liberty and dip.liberty.is_supporting(player, tag):
			name = Loc.t("CANCELOFFERSUPPORTINDEPENDENCETITLE", "Fim do apoio à independência")
		if a == "build_spy_network" and dip.espionage and dip.espionage.is_building(player, tag):
			name = Loc.t("RECALL", "Chamar de volta") + " — " + name
		if a == "curry_favors" and dip.favors and dip.favors.is_currying(player, tag):
			name = Loc.t("CANCEL_CURRYFAVORSTITLE", "Parar de pedir favores")
		if a == "ask_military_access" and dip.access and dip.access.has_mil(player, tag):
			name = Loc.t("CANCELMILACCTITLE", "Cancelar acesso militar")
		if a == "ask_fleet_basing" and dip.access and dip.access.has_fleet(player, tag):
			name = Loc.t("CANCELNAVALACCTITLE", "Cancelar bases da frota")
		var ed: EconDiplo = dip.econ_diplo
		if ed and a == "embargo" and ed.embargoes.has(player + ">" + tag):
			name = Loc.t("REVOKEEMBARGOTITLE", "Revogar embargo")
		if ed and a == "transfer_trade_power" and ed.transfers.has(tag + ">" + player):
			name = Loc.t("CANCEL_TRANSFER_TRADE_POWERTITLE", "Cancelar transferência de poder comercial")
		if ed and a == "give_subsidies" and ed.subsidies.has(player + ">" + tag):
			name = Loc.s("Cancelar subsídios", "Cancel Subsidies")
		if a == "toggle_march" and str(view.diplomacy.overlord(tag)[1] if not view.diplomacy.overlord(tag).is_empty() else "") == "march":
			name = Loc.t("CANCELMARCHTITLE", "Revogar marca")
		var btn := row.find_child("button_diploaction", true, false) as BaseButton
		var top := a in ["declare_war", "white_peace"]      # linha de categoria: o texto já está
		if btn and not top:
			view._set_button_text(btn, name)
		var ic := row.find_child("action_icon", true, false) as Eu4Gui.Icon
		if ic and view.gui.sprites.has(info[2]):
			ic.set_sprite(view.gui, info[2], 0)
		var cbi := row.find_child("cb_list_icon", true, false) as Control
		var cb_list: Array = dip.cbs.available(player, tag) if a == "declare_war" and dip.cbs else []
		if cbi == null and a == "declare_war":   # a linha do topo (de categoria) não tem: monta a da diploactionentry
			cbi = view.gui.build_element("cb_list_icon", "countrydiplomacyview")
			if cbi:
				row.add_child(cbi)
		if cbi:
			cbi.visible = not cb_list.is_empty()   # pergaminho: temos casus belli contra o país
			cbi.tooltip_text = Loc.t("CASUS_BELLIS", "Casus belli") + ":
" + "
".join(cb_list.map(func(c): return CasusBelli.name_of(c)))
		var dico := row.find_child("diplomat", true, false) as Control
		if dico:
			dico.visible = a == "improve" or a == "build_spy_network" or a == "curry_favors"
		var why := dip.why_not(a, player, tag)
		var tip := name
		if dip.espionage and a == "build_spy_network":
			tip += String.chr(10) + dip.espionage.tooltip(player, tag)
		elif dip.espionage and a == "fabricate_claim":
			tip += String.chr(10) + Loc.t("FABRICATECLAIMDESC", "") + String.chr(10) + dip.espionage.fabricate_cost_tooltip(player, tag) 					+ String.chr(10) + dip.espionage.tooltip(player, tag)
		elif dip.liberty and a == "ask_support_independence":
			tip += String.chr(10) + Loc.clean(Loc.f("ASKSUPPORTINDEPENDENCENEWDESC", {"COUNTRY": view.map.country_name(tag)}, ""))
		elif dip.liberty and a == "support_independence":
			tip += String.chr(10) + Loc.clean(Loc.f("OFFERSUPPORTINDEPENDENCENEWDESC", {"COUNTRY": view.map.country_name(tag)}, "")) \
					+ String.chr(10) + dip.liberty.tooltip(tag)
		elif dip.espionage and a == "agitate_for_liberty":
			tip += String.chr(10) + dip.espionage.agitate_tooltip(player, tag)
		elif dip.espionage and a == "justify_trade_conflict":
			tip += String.chr(10) + dip.espionage.justify_tooltip(player, tag) + String.chr(10) + dip.espionage.tooltip(player, tag)
		elif a == "annex" and dip.unions and not view.diplomacy.overlord(tag).is_empty():
			tip += String.chr(10) + dip.unions.annex_text(player, tag)
		elif a == "claim_throne":
			tip += String.chr(10) + Loc.s("−20 de prestígio, −100 de opinião deles e −50 dos outros casados com eles; dá um casus belli de união pessoal",
					"−20 prestige, −100 opinion with them and −50 with their other marriage partners; gives a personal union casus belli")
		elif a == "abandon_union":
			tip += String.chr(10) + Loc.s("−25 de prestígio e 5 anos de trégua", "−25 prestige and a 5-year truce")
		elif dip.access and a in ["ask_military_access", "ask_fleet_basing", "vassalize", "threaten_war"]:
			var ac2: Access = dip.access
			var rs: Array = []
			match a:
				"ask_military_access":
					tip += String.chr(10) + Loc.t("MILACCDESC", "")
					rs = ac2.mil_reasons(player, tag)
				"ask_fleet_basing":
					tip += String.chr(10) + Loc.t("NAVALACCDESC", "") + String.chr(10) + Loc.s("Taxa: %.2f ducados por mês", "Fee: %.2f ducats per month") % ac2.fleet_fee(player, tag)
					rs = ac2.fleet_reasons(player, tag)
				"vassalize":
					rs = ac2.vassal_reasons(player, tag)
				"threaten_war":
					var tp := ac2.threaten_pick(player, tag)
					if tp >= 0:
						tip += String.chr(10) + Loc.clean(Loc.f("THREATENWAR_DESC", {"PROV": str(view.map.provinces[tp]["name"]), "THEM": view.map.country_name(tag)}, ""))
						rs = ac2.threaten_reasons(player, tag, tp)
			if not rs.is_empty() and not (a in ["ask_military_access", "ask_fleet_basing"] and (ac2.has_mil(player, tag) if a == "ask_military_access" else ac2.has_fleet(player, tag))):
				tip += String.chr(10) + String.chr(10).join(rs.map(func(x): return str(x[0]) + " " + ("%+d" % int(x[1]))))
		elif dip.econ_diplo and a in ["send_gift", "give_subsidies", "transfer_trade_power", "embargo", "knowledge_sharing", "sell_province", "sell_ships"]:
			tip += String.chr(10) + Loc.t({"send_gift": "SENDGIFTDESC", "transfer_trade_power": "TRANSFER_TRADE_POWERDESC", "embargo": "",
					"give_subsidies": "", "knowledge_sharing": "", "sell_province": "", "sell_ships": ""}[a], "")
			if a == "knowledge_sharing":
				var ki := dip.econ_diplo.knowledge_inst(player, tag)
				if ki != "":
					tip += String.chr(10) + Loc.t(ki, ki)
		elif dip.great_powers and a in ["take_on_debt", "influence_nation", "force_break_alliance"]:
			match a:
				"take_on_debt":
					tip += String.chr(10) + Loc.clean(Loc.f("TAKEONDEBTDESC", {"COUNTRY": view.map.country_name(tag),
							"COST": str(roundi(view.economy.debt(tag)))}, ""))
				"influence_nation":
					tip += String.chr(10) + Loc.clean(Loc.f("INFLUENCENATIONDESC", {"COUNTRY": view.map.country_name(tag), "OPINION": "+25"}, "")) \
							+ String.chr(10) + Loc.clean(Loc.f("INFLUENCENATIONDESCCOST", {"MONTHS": "12",
							"COST": str(roundi(dip.great_powers.influence_cost(tag)))}, ""))
				"force_break_alliance":
					tip += String.chr(10) + Loc.clean(Loc.f("FORCEBREAKALLIANCEDESC", {"WITH": view.map.country_name(dip.great_powers.break_target(tag))}, ""))
		elif dip.papacy and a == "excommunicate":
			tip += String.chr(10) + Loc.clean(Loc.t("EXCOMMUNICATEDESC", ""))
		elif dip.papacy and a == "call_crusade":
			tip += String.chr(10) + Loc.clean(Loc.t("CALL_CRUSADEDESC", ""))
		elif dip.access and a == "warn":
			tip += String.chr(10) + Loc.t("WARNDESC", "")
		elif dip.access and a == "enforce_peace":
			tip += String.chr(10) + Loc.t("ENFORCEPEACEDESC", "")
		elif dip.favors and a == "curry_favors":
			tip += String.chr(10) + Loc.clean(Loc.f("CANCEL_CURRY_FAVORS_DESC" if dip.favors.is_currying(player, tag) else "CURRY_FAVORS_DESC",
					{"COUNTRY": view.map.country_name(tag)}, "")) + String.chr(10) + dip.favors.tooltip(player, tag)
		elif dip.favors and a == "prepare_for_war":
			tip += String.chr(10) + Loc.clean(Loc.f("PREPARE_WAR_DESC", {"COST": str(roundi(dip.favors._d("PREPARE_FOR_WAR_COST", 10))),
					"COUNTRY": view.map.country_name(tag), "MONTHS": str(roundi(dip.favors._d("PREPARE_FOR_WAR_MONTHS", 12)))}, "")) \
					+ String.chr(10) + dip.favors.tooltip(player, tag)
		elif dip.favors and a.begins_with("favors_for_"):
			tip += String.chr(10) + dip.favors.trade_desc(a.trim_prefix("favors_for_"), player, tag) + String.chr(10) + dip.favors.tooltip(player, tag)
		elif a == "share_maps":
			var stt := dip.share_tooltip(player, tag)
			if stt != "":
				tip += String.chr(10) + stt
		elif dip.espionage and a == "steal_maps":
			tip += String.chr(10) + dip.espionage.steal_tooltip(player, tag) + String.chr(10) + dip.espionage.tooltip(player, tag)
		elif dip.espionage and Espionage.COVERT.has(a):
			tip += String.chr(10) + dip.espionage.covert_tooltip(a, player, tag) + String.chr(10) + dip.espionage.tooltip(player, tag)
		elif dip.espionage and a == "support_rebels":
			tip += String.chr(10) + dip.espionage.support_tooltip(player, tag) + String.chr(10) + dip.espionage.tooltip(player, tag)
		var acc := row.find_child("ai_accept", true, false) as Eu4Gui.Icon
		if a in ["alliance", "royal_marriage", "white_peace"]:
			var score := dip.acceptance_score(a, player, tag)
			var lines := []
			for x in dip.acceptance(a, player, tag):
				lines.append("%s: %+d" % [x[0], int(x[1])])
			tip += "\n" + "\n".join(lines) + "\n" + (Loc.s("Aceitaria (%+d)", "Would accept (%+d)") % score if score > 0 \
					else Loc.s("Recusaria (%+d)", "Would decline (%+d)") % score)
			if acc:
				acc.visible = true
				acc.set_frame(1 if score > 0 else 0)   # quadros: 0 = X, 1 = visto, 2 = mão, 3 = ?
		elif acc:
			acc.visible = why != ""          # X vermelho: não dá para fazer
			acc.set_frame(0)
		if a == "improve":
			tip += "\n" + Loc.s("Diplomatas livres: %d/%d · +%s por mês", "Free diplomats: %d/%d · +%s per month") % [
					dip.free_diplomats(player), dip.diplomats(player), ("%.1f" % dip.improve_rate(player)).replace(".", Loc.dec)]
		if a in ["join_coalition", "leave_coalition"] and dip.coalition:
			tip += "\n" + Loc.s("Expansão agressiva nossa contra eles: %d (precisa de %d) · membros: %d",
					"Our aggressive expansion against them: %d (needs %d) · members: %d") % [roundi(dip.coalition.ae(player, tag)),
					roundi(dip.coalition.threshold()), dip.coalition.members_against(tag).size()]
		if a == "declare_war" and dip.cbs:
			if cb_list.is_empty():
				tip += "\n" + dip.war_cost_text(player, tag, "")
			else:
				tip += "\n" + Loc.s("Casus belli: ", "Casus belli: ") + ", ".join(cb_list.map(func(c): return CasusBelli.name_of(c))) \
						+ "\n" + Loc.s("Será usado: %s", "Will use: %s") % CasusBelli.name_of(cb_list[0])
		if why != "":
			tip += "\n" + why
		if acc and why != "":
			acc.show()
			acc.set_frame(0)
		if btn:
			# a janela Declare War abre sempre (como no EU4): o motivo fica no Confirm dela
			btn.disabled = why != "" and not (a == "declare_war" and _dlg)
			btn.tooltip_text = tip
			for cn in btn.pressed.get_connections():
				btn.pressed.disconnect(cn["callable"])
			btn.pressed.connect(func():
				if a == "declare_war" and _dlg:
					open_declare(tag)               # janela Declare War do EU4
					return
				if a == "fabricate_claim":
					view.fabricate_requested.emit(tag)  # escolher a província no mapa (main)
					return
				if a == "white_peace" and not view.peace_requested.get_connections().is_empty():
					view.peace_requested.emit(tag)      # abre a tela de paz do EU4
					return
				if a in ["send_gift", "give_subsidies", "transfer_trade_power", "sell_province", "sell_ships"]:
					_econ_dialog(a, tag)
					return
				if a in ["annex", "abandon_union", "claim_throne"] and _armed != a + tag:
					_armed = a + tag                    # dois cliques: não dá para desfazer
					view.message.emit(Loc.s("Clique de novo para confirmar: %s", "Click again to confirm: %s") % name)
					return
				_armed = ""
				last_message = dip.act(a, player, tag)
				view.refresh())


## Janela das ações econômicas com valor (presente, subsídios, transferir poder comercial, vender província/navios):
## como os controles deslizantes do EU4, com as razões da IA embaixo. APROXIMAÇÃO: janela própria (o EU4 usa diálogos
## de countrydiplomacyview.gui que o jogo ainda não monta).
func _econ_dialog(a: String, tag: String) -> void:
	var ed: EconDiplo = view.diplo.econ_diplo
	var player := view.player
	var name := view.map.country_name(tag)
	# cancelar não precisa de janela
	if a == "give_subsidies" and ed.subsidies.has(player + ">" + tag):
		ed.cancel_subsidy(player, tag)
		view.message.emit(Loc.s("Subsídios a %s cancelados", "Subsidies to %s cancelled") % name)
		view.refresh()
		return
	if a == "transfer_trade_power" and ed.transfers.has(tag + ">" + player):
		ed.ask_transfer(player, tag, 0.0)
		view.message.emit(Loc.t("CANCEL_TRANSFER_TRADE_POWERTITLE", "Transferência cancelada") + ": " + name)
		view.refresh()
		return
	var dlg := ConfirmationDialog.new()
	dlg.title = Loc.t(ACTIONS[a][0], ACTIONS[a][1]) + " — " + name
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	dlg.add_child(box)
	var info := Label.new()
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var opt := OptionButton.new()
	var sp := SpinBox.new()
	var sp2 := SpinBox.new()
	var ids := []
	match a:
		"send_gift":
			sp.min_value = 25
			sp.step = 25
			sp.max_value = maxf(25.0, floorf(view.economy.money(player) / 25.0) * 25.0)
			sp.value = 25
			sp.prefix = Loc.s("Ducados:", "Ducats:")
			box.add_child(sp)
		"give_subsidies":
			var inc := maxf(0.1, float(view.economy.income(player).get("total", 0.0)))
			sp.min_value = 0.1
			sp.max_value = maxf(0.1, inc * 0.5)
			sp.step = maxf(0.01, inc * 0.01)
			sp.value = maxf(0.1, inc * 0.1)
			sp.prefix = Loc.s("Por mês:", "Per month:")
			sp2.min_value = 10
			sp2.max_value = 400
			sp2.step = 10
			sp2.value = 10
			sp2.prefix = Loc.s("Anos:", "Years:")
			box.add_child(sp)
			box.add_child(sp2)
		"transfer_trade_power":
			sp.min_value = 10
			sp.max_value = 100
			sp.step = 10
			sp.value = 10
			sp.suffix = "%"
			box.add_child(sp)
		"sell_province":
			for p in view.map.provinces_of(player):
				if int(p["id"]) != int(view.map.countries[player].get("capital", -1)):
					ids.append(int(p["id"]))
					opt.add_item("%s (%d)" % [p["name"], int(p["development"])])
			sp.min_value = 0
			sp.max_value = 2000
			sp.step = 10
			sp.prefix = Loc.s("Preço:", "Price:")
			box.add_child(opt)
			box.add_child(sp)
		"sell_ships":
			for f in view.diplo.econ_diplo.navy.fleets_of(player):
				ids.append(int(f["id"]))
				opt.add_item("%s (%d)" % [f["name"], f["ships"].size()])
			sp.min_value = 0
			sp.max_value = 1000
			sp.step = 10
			sp.prefix = Loc.s("Preço:", "Price:")
			box.add_child(opt)
			box.add_child(sp)
	box.add_child(info)
	var upd := func():
		var rs: Array = []
		var t := ""
		match a:
			"send_gift":
				t = Loc.s("Opinião: +%d por 5 anos", "Opinion: +%d for 5 years") % ed.gift_value(player, tag, sp.value)
			"give_subsidies":
				t = Loc.s("Opinião: até +15 (cresce %.1f por ano)", "Opinion: up to +15 (grows %.1f per year)") % (12.0 * sp.value
						/ maxf(0.1, float(view.economy.income(tag).get("total", 0.0))))
			"transfer_trade_power":
				rs = ed.transfer_reasons(player, tag, sp.value / 100.0)
			"sell_province":
				if opt.selected >= 0 and opt.selected < ids.size():
					rs = ed.sell_reasons(player, tag, ids[opt.selected], sp.value)
			"sell_ships":
				if opt.selected >= 0 and opt.selected < ids.size():
					rs = ed.ships_reasons(player, tag, ids[opt.selected], sp.value)
		if not rs.is_empty():
			t = "\n".join(rs.map(func(x): return str(x[0]) + " " + ("%+d" % int(x[1])))) + "\n= %+d" % roundi(Access.sum(rs))
		info.text = t
	sp.value_changed.connect(func(_v): upd.call())
	sp2.value_changed.connect(func(_v): upd.call())
	opt.item_selected.connect(func(_i): upd.call())
	if a == "sell_province" and not ids.is_empty():
		opt.selected = 0
		sp.value = minf(2000.0, ed.province_value(ids[0]))
	upd.call()
	dlg.confirmed.connect(func():
		var msg := ""
		match a:
			"send_gift":
				var w := ed.why_not_gift(player, tag, sp.value)
				msg = w if w != "" else Loc.s("Presente a %s: %+d de opinião", "Gift to %s: %+d opinion") % [name, ed.gift(player, tag, sp.value)]
			"give_subsidies":
				var w2 := ed.why_not_subsidize(player, tag, sp.value)
				if w2 == "":
					ed.subsidize(player, tag, sp.value, int(sp2.value))
				msg = w2 if w2 != "" else Loc.s("Subsídios a %s: %.2f por mês", "Subsidies to %s: %.2f per month") % [name, sp.value]
			"transfer_trade_power":
				msg = (Loc.s("%s aceitou transferir %d%%", "%s agreed to transfer %d%%") if ed.ask_transfer(player, tag, sp.value / 100.0)
						else Loc.s("%s recusou transferir %d%%", "%s refused to transfer %d%%")) % [name, roundi(sp.value)]
			"sell_province", "sell_ships":
				if opt.selected >= 0 and opt.selected < ids.size():
					var id: int = ids[opt.selected]
					var w3 := ed.why_not_sell(player, tag, id, sp.value) if a == "sell_province" else ed.why_not_sell_ships(player, tag, id, sp.value)
					var ok := w3 == "" and (ed.sell_province(player, tag, id, sp.value) if a == "sell_province" else ed.sell_ships(player, tag, id, sp.value))
					msg = w3 if w3 != "" else ((Loc.s("%s comprou por %d ducados", "%s bought it for %d ducats") % [name, roundi(sp.value)]) if ok
							else Loc.s("%s recusou comprar", "%s refused to buy") % name)
		view.message.emit(msg)
		view.refresh()
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	view.add_child(dlg)
	var th := Eu4Theme.build(view.map.ui_dir) if view.map.ui_dir != "" else null
	if th:
		dlg.theme = th
	dlg.popup_centered()


## Opinião dos outros países sobre `tag` (os de relação mais forte primeiro).
func _fill_opinions(tag: String) -> void:
	var dip := view.diplo
	var list := root.find_child("diploopinion_list", true, false) as Control
	if dip == null or list == null:
		return
	var others := []
	for t in view.map.countries:
		if t == tag or view.economy.development(t) <= 0.0:
			continue
		var o := dip.opinion(t, tag)
		if o != 0:
			others.append([t, o])
	others.sort_custom(func(x, y): return absi(x[1]) > absi(y[1]))
	others = others.slice(0, 40)
	var rows := view.gui.fill_list(list, "countryactionentry", others.size())
	for i in rows.size():
		var t: String = others[i][0]
		var row: Control = rows[i]
		view._txt(row, "country_name", str(view.map.countries[t]["name"]))
		_value(row, "country_opinion", _num(others[i][1]), others[i][1], "")
		var ol := row.find_child("country_opinion", true, false) as Control
		if ol:                             # dica com os modificadores só quando o mouse chega (Eu4Tooltip)
			ol.mouse_filter = Control.MOUSE_FILTER_PASS
			ol.set_meta("tooltip_call", func(): return DiploActions.breakdown_text(dip.breakdown(t, tag)) \
					+ ("\n\n" + view.power.mind.text(t, tag) if view.power.mind else ""))
		view._txt(row, "country_opinion_2", "")
		var f := row.find_child("country_flag", true, false) as TextureButton
		if f:
			var ft := view.map.flag_texture(t)
			if ft:
				f.texture_normal = ft
				f.texture_hover = null
				f.texture_pressed = null
				f.texture_click_mask = null
				f.ignore_texture_size = true
				f.stretch_mode = TextureButton.STRETCH_SCALE
		var b := row.find_child("button_diploaction", true, false) as BaseButton
		if b:
			var tt := t
			for cn in b.pressed.get_connections():
				b.pressed.disconnect(cn["callable"])
			b.pressed.connect(func(): view.show_country(tt))
			b.tooltip_text = str(view.map.countries[t]["name"])
