class_name CasusBelli
extends RefCounted
## Casus belli do EU4 (common/cb_types, importados em `map.casus_belli`, com os objetivos de guerra
## de common/wargoal_types em `map.war_goals`):
##  - Um país tem o casus belli contra outro quando as condições `prerequisites_self` (no próprio
##    país) e `prerequisites` (ROOT = quem declara, FROM = o alvo) são verdadeiras, o casus belli não
##    é só de eventos (`is_triggered_only`) e, se `valid_for_subject = no`, quem declara não é súdito.
##  - As condições são avaliadas com três valores (verdadeiro, falso, desconhecido): AND/OR/NOT
##    (NOT = nenhum dos itens), mudança de escopo (FROM, ROOT, capital_scope, any_owned_province,
##    any_neighbor_province) e as condições mais usadas (vizinhança, religião, grupo religioso,
##    governo, reformas, tag, grupo tecnológico, cultura, súditos, Sacro Império, imperador,
##    núcleos e reivindicações de 1444, região, continente...). Flags e modificadores de país vêm do
##    `Eu4Effects`; o que depende de coisas que o jogo ainda não tem (missões, excomunhão...) é
##    falso; condição desconhecida deixa
##    o resultado desconhecido, e desconhecido no fim conta como falso.
##  - Declarar guerra sem casus belli custa NO_CB_STABILITY (2) de estabilidade (regra do EU4).

const NO_CB_STABILITY := -2
## Preferência ao escolher o casus belli da declaração (os outros vêm depois, na ordem do arquivo).
const PREFERRED := ["cb_super_badboy", "cb_core", "cb_conquest", "cb_independence_war", "cb_heretic", "cb_crusade", "cb_imperial",
		"cb_nationalist", "cb_tribal_feud", "cb_horde_vs_civ", "cb_claim_throne"]
const PT_NAMES := {"cb_core": "Reconquista", "cb_conquest": "Conquista", "cb_independence_war": "Guerra de independência",
		"cb_heretic": "Purgar a heresia", "cb_crusade": "Guerra santa", "cb_imperial": "Imperial",
		"cb_nationalist": "Nacionalista", "cb_tribal_feud": "Rixa tribal", "cb_horde_vs_civ": "Horda contra civilizados",
		"cb_claim_throne": "Reivindicar o trono", "cb_defender_of_the_faith": "Defensor da fé",
		"cb_excommunication": "Excomunhão", "cb_liberation": "Libertação", "cb_colonial": "Colonial",
		"cb_humiliate": "Humilhar rival", "cb_trade_war": "Guerra comercial", "cb_super_badboy": "Coalizão"}

var map: MapView
var power: MonarchPower
var diplomacy: Diplomacy
var war: War
var diplo: DiploActions           # main.gd define (has_opinion_modifier)
var coalition: Coalition          # main.gd define (coalition_target, num_of_coalition_members...)
var economy: Economy              # main.gd define (treasury, years_of_income)
var estates: Estates              # main.gd define (has_estate, has_estate_privilege)
var war_exhaustion: WarExhaustion # main.gd define (condição war_exhaustion)
var tradition: Tradition          # main.gd define (army_tradition, navy_tradition)
var unrest: Unrest                # main.gd define (condição de província unrest)
var cores: Cores                  # main.gd define (overextension_percentage)
var institutions: Institutions    # main.gd define (has_institution)
var succession: Succession        # main.gd define (has_consort)
var liberty: Liberty              # main.gd define (liberty_desire)
var trade_share_override := -1.0   # ≥ 0: trade_income_percentage fixo (partilha das terras na partida)
var effects: Eu4Effects           # Eu4Effects.setup define (flags, modificadores de país, change_tag)
var trade: Trade                  # main.gd define (num_of_merchants)
var manpower: Manpower            # main.gd define (manpower_percentage)
var discovery: Discovery          # main.gd define (has_discovered)
var navy: Navy                    # main.gd define (navy_size, num_of_heavy_ship...)
var army: Army                    # main.gd define (army_size, army_size_percentage)
var cbs := {}                     # id -> casus belli (map.casus_belli)
var hre: HRE                      # main.gd define (reformas imperiais)
var granted := {}                 # "A>B" -> {casus belli: dia (Eu4Effects.day) em que acaba} (ações secretas)
var goals := {}                   # id -> objetivo de guerra (map.war_goals)
var _order := []                  # ids na ordem do arquivo
var _neigh := {}                  # tag -> {vizinhos por terra}
var _neigh_version := -1


func setup(m: MapView, pw: MonarchPower, d: Diplomacy, w: War) -> void:
	map = m
	power = pw
	diplomacy = d
	war = w
	for c in map.casus_belli:
		cbs[c["id"]] = c
		_order.append(c["id"])
	for g in map.war_goals:
		goals[g["id"]] = g


func enabled() -> bool:
	return not cbs.is_empty()


static func name_of(id: String) -> String:
	return Loc.t(id, PT_NAMES.get(id, Eu4Importer.pretty_key(id.trim_prefix("cb_"))))


## Casus belli que `a` tem contra `b`, o preferido primeiro.
func available(a: String, b: String) -> Array:
	var out := []
	if a == b or not map.countries.has(a) or not map.countries.has(b):
		return out
	var subject := diplomacy.overlord(a).size() > 0
	for id in _order:
		var c: Dictionary = cbs[id]
		if c["triggered"] or (subject and not c["valid_for_subject"] and not c["independence"]):
			continue
		if c["independence"] and not subject:
			continue
		if _test(c["prerequisites_self"], {"tag": a}, a, b) != true:
			continue
		if _test(c["prerequisites"], {"tag": a}, a, b) != true:
			continue
		out.append(id)
	var now := effects.day if effects else 0
	for id in granted.get(a + ">" + b, {}):          # concedidos (só de script/ações, "is_triggered_only")
		if int(granted[a + ">" + b][id]) > now and cbs.has(id) and not (id in out) \
				and not (subject and not cbs[id]["valid_for_subject"]):
			out.append(id)
	out.sort_custom(func(x, y):
		var px := PREFERRED.find(x)
		var py := PREFERRED.find(y)
		px = px if px >= 0 else 100 + _order.find(x)
		py = py if py >= 0 else 100 + _order.find(y)
		return px < py)
	return out


## Dá a `a` o casus belli `id` contra `b` por `days` dias (ex.: cb_trade_conflict de justificar conflito comercial).
func grant(a: String, b: String, id: String, days: int) -> void:
	var k := a + ">" + b
	if not granted.has(k):
		granted[k] = {}
	granted[k][id] = (effects.day if effects else 0) + days


## Avalia um bloco de condições do EU4 com ROOT = `root` e FROM = `from` (true, false ou null =
## desconhecido). Usado também pelas condições das ações diplomáticas e dos insultos.
## has_government_attribute: atributo (chave = yes, também dentro de custom_attributes) de uma
## reforma do país ou da reforma básica do governo (common/governments basic_reform).
func _gov_attribute(tag: String, attr: String) -> bool:
	var c: Dictionary = map.countries.get(tag, {})
	var reforms: Array = (c.get("reforms", []) as Array).duplicate()
	var gov = Eu4Data.merged("common/governments").get(str(c.get("government", "")), [])
	var basic = Estates.tget(gov, "basic_reform")
	if basic != null:
		reforms.append(str(basic))
	var all := Eu4Data.merged("common/government_reforms")
	for r in reforms:
		var tree = all.get(str(r), [])
		if str(Estates.tget(tree, attr)) == "yes" or str(Estates.tget(Estates.tget(tree, "custom_attributes"), attr)) == "yes":
			return true
	return false


## Modificador "x = yes" do país (cb_on_religious_enemies...): ideias (`MonarchPower`, somadas como 1),
## modificadores das reformas de governo e modificadores de país ativos (`Eu4Effects`).
func _yes_modifier(tag: String, key: String) -> bool:
	if power.modifier(tag, key) > 0.0:
		return true
	var c: Dictionary = map.countries.get(tag, {})
	var reforms: Array = (c.get("reforms", []) as Array).duplicate()
	var basic = Estates.tget(Eu4Data.merged("common/governments").get(str(c.get("government", "")), []), "basic_reform")
	if basic != null:
		reforms.append(str(basic))
	var all := Eu4Data.merged("common/government_reforms")
	for r in reforms:
		if str(Estates.tget(Estates.tget(all.get(str(r), []), "modifiers"), key)) == "yes":
			return true
	if effects:
		for n in effects.country_mods.get(tag, {}):
			if effects.has_modifier(tag, n) and str(Estates.tget(effects._mod_tree(n), key)) == "yes":
				return true
	return false


func check(tree: Array, root: String, from: String) -> Variant:
	return _test(tree, {"tag": root}, root, from)


## O mesmo para um bloco no escopo de província (allowed_provinces dos objetivos de guerra).
func check_province(tree: Array, pid: int, root: String, from: String) -> Variant:
	return _test(tree, {"pid": pid}, root, from)


func best(a: String, b: String) -> String:
	var l := available(a, b)
	return l[0] if not l.is_empty() else ""


func war_goal_of(cb: String) -> String:
	return str(cbs.get(cb, {}).get("war_goal", ""))


# ------------------------------------------------------------------ avaliação
## Bloco = AND dos itens (vazio = verdadeiro).
## if/else_if/else (gatilhos condicionais do EU4): `if = { limit = { A } B }` exige B só se A vale;
## o `else` seguinte vale quando nenhum if/else_if da corrente teve o limit verdadeiro.
func _test(items: Array, scope: Dictionary, root: String, from: String) -> Variant:
	var res: Variant = true
	var taken: Variant = true          # algum if/else_if anterior da corrente teve o limit verdadeiro
	# desempenho: as condições simples (sem bloco) primeiro — num AND, uma falsa encerra antes dos escopos
	# caros (any_country...); a ordem dos blocos (if/else) fica a mesma
	var simple := []
	var blocks := []
	for it in items:
		(blocks if it[1] is Array else simple).append(it)
	if not simple.is_empty() and not blocks.is_empty():
		items = simple + blocks
	for it in items:
		var k := str(it[0])
		var v: Variant
		if k == "if" or k == "else_if" or k == "else":
			if not (it[1] is Array):
				continue
			if k != "if" and taken == true:
				continue
			if k == "else":
				v = true if taken == null else _test(it[1], scope, root, from)
				taken = true
			else:
				var lim: Variant = true
				var body := []
				for kv in it[1]:
					if kv[0] == "limit":
						lim = _test(kv[1], scope, root, from) if kv[1] is Array else null
					else:
						body.append(kv)
				taken = lim
				v = _test(body, scope, root, from) if lim == true else (true if lim == false else null)
		else:
			taken = true
			v = _cond(k, it[1], scope, root, from)
		if v == false:
			return false
		if v == null:
			res = null
	return res


func _any(items: Array, scope: Dictionary, root: String, from: String) -> Variant:
	var res: Variant = false
	for it in items:
		var v: Variant = _cond(str(it[0]), it[1], scope, root, from)
		if v == true:
			return true
		if v == null:
			res = null
	return res


static func _not(v: Variant) -> Variant:
	return null if v == null else not v


## País indicado pelo valor ("ROOT", "FROM", tag) ou "" se não for país.
func _country(v: String, root: String, from: String) -> String:
	match v.to_upper():
		"OWNER":                      # "religion = owner" no escopo da província ROOT (spawn_chance)
			return str(map.provinces[root_pid].get("owner", "")) if root_pid >= 0 else ""
		"ROOT":
			return root
		"FROM":
			return from
	if effects:                   # quem formou outra nação (change_tag) responde pela tag nova
		return effects.key_of(v)
	return v if map.countries.has(v) else ""


func _yes(v: Variant) -> bool:
	return str(v) == "yes"


## Coisas que o jogo ainda não tem (flags, missões, eventos...): sempre falsas.
const ALWAYS_FALSE := ["mission_completed", "has_ruler_flag",
		"trade_embargo_by", "trade_league_embargoed_by", "is_trade_league_leader", "is_colonial_nation_of", "has_privateers",
		"has_spawned_supported_rebels", "is_revolution_target",
		"is_religion_reformed",
		"invasion_nation", "colony_claim", "cb_on_government_enemies"]
var unknown := {}                 # condições que o jogo não conhece (para depurar): chave -> vezes
var root_pid := -1
var _straits := {}                # províncias com estreito (is_island)                # ROOT é uma província (spawn_chance dos rebeldes): "religion = ROOT" etc.


func _cond(k: String, v: Variant, scope: Dictionary, root: String, from: String) -> Variant:
	if k in ALWAYS_FALSE or k.begins_with("event_target:"):   # alvos de evento não são guardados
		return false
	match k:                          # coisas que ainda não existem no jogo (desastres, revoluções, colônias)
		"has_disaster", "nationalism_debug":
			return false
		"is_colony", "has_revolution_in_province":
			return not _yes(v)
		"current_age":
			return _current_age() == str(v)
		"is_year":
			return power != null and power.clock != null and str(v).is_valid_int() and power.clock.year >= int(str(v))
		"is_institution_enabled":         # vale em qualquer escopo (can_start das instituições é de província)
			return institutions != null and institutions.born.has(str(v))
	var tag: String = scope.get("tag", "")
	var pid: int = int(scope.get("pid", -1))
	# "army_size = root" etc. (hegemonias): compara com o valor do outro país
	if k in ["monthly_income", "army_size", "num_of_heavy_ship"] and str(v).to_lower() in ["root", "from"]:
		var other := root if str(v).to_lower() == "root" else from
		match k:
			"monthly_income":
				v = str(float(economy.income(other).get("total", 0.0))) if economy else "0"
			"army_size":
				v = str(army.regiments(other) - army.queued(other)) if army else "0"
			"num_of_heavy_ship":
				v = str(navy.count_type(other, "heavy_ship")) if navy else "0"
	match k:
		"is_great_power":
			return (great_powers != null and great_powers.is_great(tag)) == _yes(v)
		"is_hegemon":
			return (great_powers != null and great_powers.is_hegemon(tag)) == _yes(v)
		"is_excommunicated":
			return (papacy != null and papacy.is_excommunicated(tag)) == _yes(v)
		"is_crusade_target":
			return (papacy != null and papacy.crusade_target == tag and tag != "") == _yes(v)
		"curia_treasury_size":
			return papacy != null and papacy.curia_treasury >= float(str(v))
		"land_maintenance":                # barra de manutenção do exército (0–1)
			return army != null and army.budget_of(tag) >= float(str(v)) - 0.0001
		"has_cardinal":                    # província com cardeal
			return (papacy != null and pid >= 0 and papacy.cardinals.has(pid)) == _yes(v)
		"is_reformation_center":
			return (papacy != null and pid >= 0 and papacy.centers.has(pid)) == _yes(v)
		"is_council_enabled":
			return (papacy != null and papacy.council_active) == _yes(v)
		"council_position":
			return papacy != null and papacy.council_active and str(papacy.council_pos.get(tag, "neutral")) == str(v)
		"religion_years":                  # { religião = anos }: liberada há pelo menos N anos
			if not (v is Array) or papacy == null:
				return null
			for x in v:
				if papacy.religion_years(str(x[0])) < int(float(str(x[1]))):
					return false
			return true
		"is_papal_controller":
			return (papacy != null and papacy.controller == tag) == _yes(v)
		"papal_influence":
			return papacy != null and papacy.influence_of(tag) >= float(str(v))
		"num_of_cardinals":
			return papacy != null and papacy.cardinals_of(tag) >= int(float(str(v)))
		"reform_desire":
			return papacy != null and papacy.reform_desire >= float(str(v))
		"is_defender_of_faith":
			return (defender != null and defender.is_defender(tag)) == _yes(v)
		"AND":
			return _test(v, scope, root, from) if v is Array else null
		"OR", "or":
			return _any(v, scope, root, from) if v is Array else null
		"NOT", "not":
			return _not(_any(v, scope, root, from)) if v is Array else null
		"FROM", "from":
			return _test(v, {"tag": from}, root, from) if v is Array else null
		"ROOT", "root":
			if root_pid >= 0:
				return _test(v, {"pid": root_pid}, root, from) if v is Array else null
			return _test(v, {"tag": root}, root, from) if v is Array else null
		"owner":                        # escopo do dono da província
			if pid < 0 or not (v is Array):
				return null
			var ow := str(map.provinces[pid].get("owner", ""))
			return _test(v, {"tag": ow}, root, from) if ow != "" else false
		"home_trade_node":                # sede do nó da capital comercial (aqui a capital — APROXIMAÇÃO)
			if not (v is Array) or trade == null:
				return null
			var own := _owner_of(scope)
			var capx := int(map.countries.get(own, {}).get("capital", -1))
			var ni := trade.node_of(capx) if capx >= 0 else -1
			if ni < 0:
				return false
			var loc := int(map.trade_nodes.get(trade.nodes[ni], {}).get("location", capx))
			return _test(v, {"pid": loc}, root, from)
		"crusade_target":                  # escopo: o alvo da cruzada
			if papacy == null or papacy.crusade_target == "" or not (v is Array):
				return false
			return _test(v, {"tag": papacy.crusade_target}, root, from)
		"capital_scope":
			if tag == "" or not (v is Array):
				return null
			var cap := int(map.countries.get(tag, {}).get("capital", -1))
			return _test(v, {"pid": cap}, root, from) if cap >= 0 and cap < map.provinces.size() else false
		"any_owned_province":
			if tag == "" or not (v is Array):
				return null
			var res: Variant = false
			for p in map.provinces_of(tag):
				var r: Variant = _test(v, {"pid": int(p["id"])}, root, from)
				if r == true:
					return true
				if r == null:
					res = null
			return res
		"any_province":                    # todas as províncias do mundo (com "area = PREV", só as da área da província atual)
			if not (v is Array):
				return null
			var blk: Array = v
			var only_area := ""
			if pid >= 0:
				for x in v:
					if x is Array and str(x[0]) == "area" and str(x[1]).to_upper() == "PREV":
						only_area = str(map.provinces[pid].get("area", ""))
						blk = (v as Array).filter(func(y): return not (y is Array and str(y[0]) == "area" and str(y[1]).to_upper() == "PREV"))
						break
			var resp: Variant = false
			for p in map.provinces:
				if p["sea"] or (only_area != "" and str(p.get("area", "")) != only_area):
					continue
				var r: Variant = _test(blk, {"pid": int(p["id"])}, root, from)
				if r == true:
					return true
				if r == null:
					resp = null
			return resp
		"any_friendly_coast_border_province", "any_trade_node_member_province":
			# common/institutions: vizinhas por terra ou a uma zona de mar de distância, do mesmo dono ou de país
			# com opinião positiva (`Institutions.coast_border`); ou as províncias do mesmo nó de comércio
			if not (v is Array) or pid < 0 or institutions == null:
				return null
			var lst: Array = institutions.coast_border(pid) if k.begins_with("any_friendly") else institutions.node_members(pid)
			var po := str(map.provinces[pid].get("owner", ""))
			var res2: Variant = false
			for n in lst:
				if k.begins_with("any_friendly"):
					var qo := str(map.provinces[int(n)].get("owner", ""))
					if qo == "" or (qo != po and (diplo == null or po == "" or diplo.opinion(po, qo) <= 0)):
						continue
				var r: Variant = _test(v, {"pid": int(n)}, root, from)
				if r == true:
					return true
				if r == null:
					res2 = null
			return res2
		"any_neighbor_province":
			if not (v is Array):
				return null
			var list := []
			if pid >= 0:
				list = map.provinces[pid].get("neighbors", [])
			elif tag != "":
				var mine := {}
				for p in map.provinces_of(tag):
					mine[int(p["id"])] = true
				var seen := {}
				for p in map.provinces_of(tag):
					for n in p.get("neighbors", []):
						if not mine.has(int(n)) and not seen.has(int(n)):
							seen[int(n)] = true
							list.append(int(n))
			var res: Variant = false
			for n in list:
				if map.provinces[int(n)]["sea"]:
					continue
				var r: Variant = _test(v, {"pid": int(n)}, root, from)
				if r == true:
					return true
				if r == null:
					res = null
			return res
		"always":
			return _yes(v)
		"is_colonial_nation", "is_former_colonial_nation", "is_playing_custom_nation", "is_lesser_in_union_with_player":
			return not _yes(v)          # não existem nações coloniais nem personalizadas no jogo
		"army_professionalism":         # ainda não existe: 0, como no começo do EU4
			return str(v).is_valid_float() and str(v).to_float() <= 0.0
		"normal_or_historical_nations":
			return _yes(v)              # regra de jogo: nações históricas (não aleatórias)
		"end_game_tags_blocked":
			return not _yes(v)          # regra de jogo padrão do EU4: não bloqueia
		"tooltip", "custom_tooltip":
			return true                 # só texto da dica
		"custom_trigger_tooltip":
			return _test(v, scope, root, from) if v is Array else null
		"was_tag":                      # tags que o país já teve (change_tag do Eu4Effects)
			return tag != "" and (effects.was_tag(tag, str(v)) if effects else tag == str(v))
		"has_country_flag":
			return tag != "" and effects != null and effects.has_flag(tag, str(v))
		"has_global_flag":
			return effects != null and effects.has_global_flag(str(v))
		"has_country_modifier":
			return tag != "" and effects != null and effects.has_modifier(tag, str(v))
		"is_revolutionary":
			return not _yes(v)
		"has_custom_ideas":
			return not _yes(v)          # só nações históricas: ninguém tem ideias personalizadas
		"has_dlc":
			return true
		# estamentos
		"has_estate":
			return tag != "" and estates != null and estates.has(tag, str(v))
		"has_estate_privilege":
			return tag != "" and estates != null and str(v) in estates.privileges.get(tag, [])
		"has_government_attribute":
			return tag != "" and _gov_attribute(tag, str(v))
		"has_enabled_estate", "has_unlocked_estate", "has_disabled_estate", "has_any_estate_disaster_active", \
				"has_not_own_estate_disaster_active", "has_ruler_modifier", "has_absolutism_reduction_for_estate_privileges":
			return false                # desastres, modificadores do governante, estamentos ligados por evento: não existem
		"trade_income_percentage":
			if tag == "" or not str(v).is_valid_float():
				return null
			if trade_share_override >= 0.0:
				return trade_share_override >= float(str(v))
			if economy == null:
				return null
			var inc: Dictionary = economy.income(tag)
			var tot := float(inc.get("total", 0.0))
			return tot > 0.0 and float(inc.get("trade", 0.0)) / tot >= float(str(v))
		"dominant_religion":
			if tag == "":
				return null
			var o := _country(str(v), root, from)
			var want: String = str(map.countries[o].get("religion", "")) if o != "" else str(v)
			var dev := {}
			for p in map.provinces_of(tag):
				var r := str(p.get("religion", ""))
				dev[r] = float(dev.get(r, 0.0)) + float(p["development"])
			var best := ""
			for r in dev:
				if best == "" or dev[r] > dev[best]:
					best = r
			return best == want
		"province_has_center_of_trade_of_level":
			return pid >= 0 and str(v).is_valid_float() and int(map.provinces[pid].get("center_of_trade", 0)) >= int(float(str(v)))
		"cb_on_religious_enemies":
			return _yes_modifier(tag, k) == _yes(v)
		"ai":
			return _yes(v) == (tag != power.player)
		"exists":
			var t := _country(str(v), root, from)
			return t != "" and not map.provinces_of(t).is_empty()
		# condições dos eventos que o jogo consegue avaliar (antes desconhecidas: o evento nunca acontecia)
		"is_month":                     # mês atual ≥ o dado, 0 = janeiro (wiki do EU4: Triggers)
			return power != null and power.clock != null and str(v).is_valid_int() and power.clock.month - 1 >= int(str(v))
		"has_province_flag", "had_province_flag":
			if pid < 0 or effects == null:
				return null
			var pf: Dictionary = effects.province_flags.get(pid, {})
			if k == "has_province_flag":
				return pf.has(str(v))
			if not (v is Array):
				return null
			var fl := ""
			var dd := 0
			for x in v:
				if x[0] == "flag":
					fl = str(x[1])
				elif x[0] == "days":
					dd = int(float(str(x[1])))
				elif x[0] == "years":
					dd = int(float(str(x[1])) * 365.0)
			return pf.has(fl) and effects.day - int(pf[fl]) >= dd
		"check_variable", "is_variable_equal":   # variáveis do Eu4Effects: ≥ (check) ou = (is_variable_equal)
			if effects == null or not (v is Array):
				return null
			var vk := effects.var_key(scope)
			if vk == "":
				return null
			var pv: Array = effects._var_args(v, vk)
			if pv[0] == "":
				return null
			var cur := effects.var_of(vk, pv[0])
			return is_equal_approx(cur, pv[1]) if k == "is_variable_equal" else cur >= float(pv[1]) - 0.0001
		"has_discovered":               # província descoberta pelo país (escopo de província)
			if pid < 0 or discovery == null:
				return null
			var o := _country(str(v), root, from)
			return o != "" and discovery.knows(o, pid)
		"is_female", "ruler_age", "num_of_allies", "num_of_royal_marriages", "num_of_merchants", \
				"manpower_percentage", "crown_land_share", "colony", "num_of_colonists", "secondary_religion", \
				"has_secondary_religion", "is_incident_active", "papacy_active", \
				"num_of_trade_embargos", "has_divert_trade", "has_send_officers", "has_subsidize_armies":
			if tag == "":
				return null
			var s := str(v)
			var c: Dictionary = map.countries.get(tag, {})
			var mon: Dictionary = c.get("monarch", {})
			match k:
				"is_female":
					var f: Variant = mon.get("female", false)
					return (f == true or str(f) == "yes") == _yes(v)
				"ruler_age":
					var bd := str(mon.get("birth_date", ""))
					if bd == "" or power == null or power.clock == null or not s.is_valid_float():
						return null
					return power.clock.year - int(bd.split(".")[0]) >= int(float(s))
				"num_of_allies":
					return diplomacy != null and s.is_valid_float() and diplomacy.allies(tag).size() >= int(float(s))
				"num_of_royal_marriages":
					return diplomacy != null and s.is_valid_float() and diplomacy.marriages(tag).size() >= int(float(s))
				"num_of_merchants":     # mercadores do país: base_merchants + efeito merchants (como o Trade)
					if trade == null or not s.is_valid_float():
						return null
					return trade._rule("base_merchants", 2) + power.modifier(tag, "merchants") >= float(s)
				"manpower_percentage":
					if manpower == null or not s.is_valid_float():
						return null
					var mx := manpower.max_of(tag)
					return mx > 0.0 and manpower.of(tag) / mx >= float(s)
				"crown_land_share":
					if estates == null or not s.is_valid_float():
						return null
					return estates.crown_land(tag) >= float(s)
				"colony", "num_of_colonists":   # colônias e colonos não existem: 0
					return s.is_valid_float() and 0.0 >= float(s)
				"secondary_religion", "has_secondary_religion":   # religião secundária (sincréticos): não existe
					return false if k == "secondary_religion" else not _yes(v)
				"num_of_trade_embargos":    # embargos não existem: 0
					return s.is_valid_float() and 0.0 >= float(s)
				"has_divert_trade", "has_send_officers", "has_subsidize_armies":   # interações com súditos: não existem
					return not _yes(v)
				"is_incident_active":      # incidentes do Japão: não existem
					return false
				"papacy_active":       # o papado existe enquanto o Estado Papal tem terras (APROXIMAÇÃO)
					return (not map.provinces_of("PAP").is_empty()) == _yes(v)
			return null
	# área/região/super-região/continente como escopo (normandy_area = { type = all owned_by = ROOT }):
	# as províncias dela; `type = all` = todas valem, sem `type` (ou any) = alguma vale (wiki do EU4: Scopes)
	if v is Array and (map.areas.has(k) or map.regions.has(k) or map.superregions.has(k) or map.continents.has(k)):
		return _geo_scope(k, v, root, from)
	# tag ou id de província como escopo (PAP = { ... }, 1 = { ... })
	if v is Array:
		if k.length() == 3 and k == k.to_upper() and map.countries.has(k):
			return _test(v, {"tag": k}, root, from)
		if k.is_valid_int() and int(k) > 0 and int(k) < map.provinces.size():
			return _test(v, {"pid": int(k)}, root, from)
	if v is Array and COUNTRY_SCOPES.has(k):
		var who := _owner_of(scope)
		if who == "":
			return null
		return _countries_scope(_scope_list(COUNTRY_SCOPES[k], who), v, k.begins_with("every_") or k.begins_with("all_"), root, from)
	if k == "overlord" and v is Array:
		var ow := _owner_of(scope)
		var ol: Array = diplomacy.overlord(ow) if ow != "" and diplomacy else []
		return _test(v, {"tag": str(ol[0])}, root, from) if not ol.is_empty() else false
	var r: Variant = null
	if pid >= 0:
		r = _prov_cond(k, v, pid, root, from)
	elif tag != "":
		r = _country_cond(k, v, tag, root, from)
	if r == null and tag != "" and str(v).is_valid_float():
		if map.trade_goods.has(k):       # grain = 5: ao menos 5 províncias produzindo grãos
			var ng := 0
			for p in map.provinces_of(tag):
				if str(p.get("trade_goods", "")) == k:
					ng += 1
			r = ng >= int(float(str(v)))
		elif _advisor_type(k):           # statesman = 2: conselheiro desse tipo com nível ≥ 2
			r = false
			if power != null and power.advisors != null:
				for a in (power.advisors.hired.get(tag, {}) as Dictionary).values():
					if a is Dictionary and str(a.get("type", "")) == k and int(a.get("skill", 0)) >= int(float(str(v))):
						r = true
	if r == null and (v is Array or (v is String and (v == "yes" or v == "no"))):
		# gatilho pronto do EU4 (common/scripted_triggers): "x = yes" avalia o bloco, "x = no" o nega,
		# "x = { arg = valor }" avalia com os parâmetros $arg$ trocados (Eu4Script)
		var st: Variant = Eu4Data.merged("common/scripted_triggers").get(k)
		if st is Array:
			var args := Eu4Script.args_of(v) if v is Array else {}
			var body: Array = Eu4Script.expand(k, st, args) if v is Array or Eu4Script.has_params(st) else st
			r = _test(body, scope, root, from)
			if v is String and v == "no":
				r = _not(r)
	if r == null:
		unknown[k] = int(unknown.get(k, 0)) + 1
	return r


var _geo := {}                    # "campo|id" -> [pids] (províncias de cada área/região/super-região/continente)
var _holders := {}                # tag -> {país e súditos não soberanos: true} (refeito todo dia)
var _holders_day := -1


## O país e os súditos não soberanos dele, descendo pelos súditos dos súditos (condições
## country_or_non_sovereign_subject_holds, num_of_provinces_owned_or_owned_by_non_sovereign_subjects_with,
## owns_or_non_sovereign_subject_of). "Não soberano" = tipo de súdito com is_voluntary = no (wiki do EU4,
## Subject type modding: is_voluntary "defines whether the subject will count as sovereign subject or not";
## a localização chama de "non-Tributary Subjects"): ficam de fora tributary_state e
## cultural_sphere_of_influence_subject.
func holders(tag: String) -> Dictionary:
	var day: int = effects.day if effects else 0
	if day != _holders_day:
		_holders.clear()
		_holders_day = day
	if _holders.has(tag):
		return _holders[tag]
	var out := {tag: true}
	var todo := [tag]
	while not todo.is_empty() and diplomacy != null:
		var t: String = todo.pop_back()
		for sb in diplomacy.subjects(t):
			var st: Dictionary = diplomacy.subject_type(str(sb[1]))
			var vol: Variant = st.get("is_voluntary", false)
			if vol == true or str(vol) == "yes" or out.has(str(sb[0])):
				continue
			out[str(sb[0])] = true
			todo.append(str(sb[0]))
	_holders[tag] = out
	return out


func _geo_pids(k: String) -> Array:
	var field := "area" if map.areas.has(k) else ("region" if map.regions.has(k) else \
			("superregion" if map.superregions.has(k) else "continent"))
	var key := field + "|" + k
	if not _geo.has(key):
		var out := []
		for p in map.provinces:
			if str(p.get(field, "")) == k:
				out.append(int(p["id"]))
		_geo[key] = out
	return _geo[key]


func _geo_scope(k: String, v: Array, root: String, from: String) -> Variant:
	var all := false
	var conds := []
	for x in v:
		if str(x[0]) == "type":
			all = str(x[1]) == "all"
		else:
			conds.append(x)
	var res: Variant = true if all else false
	for pid in _geo_pids(k):
		var r: Variant = _test(conds, {"pid": pid}, root, from)
		if all:
			if r == false:
				return false
			if r == null:
				res = null
		else:
			if r == true:
				return true
			if r == null:
				res = null
	return res


func _country_cond(k: String, v: Variant, tag: String, root: String, from: String) -> Variant:
	var c: Dictionary = map.countries.get(tag, {})
	var s := str(v)
	if root_pid >= 0 and s.to_upper() == "ROOT":
		var rp: Dictionary = map.provinces[root_pid]
		match k:
			"religion":
				return str(c.get("religion", "")) == str(rp.get("religion", ""))
			"religion_group":
				return _rel_group(str(c.get("religion", ""))) == _rel_group(str(rp.get("religion", "")))
			"primary_culture":
				return str(c.get("primary_culture", "")) == str(rp.get("culture", ""))
			"accepted_culture":
				var rc := str(rp.get("culture", ""))
				return str(c.get("primary_culture", "")) == rc or rc in c.get("accepted_cultures", [])
			"culture_group":
				return _cul_group(str(c.get("primary_culture", ""))) == _cul_group(str(rp.get("culture", "")))
	match k:
		# mecânicas que ainda não existem: personalidades, facções, cultos, deuses, piedade, Estados Gerais
		"ruler_has_personality", "ruler_has_personality_ancestor", "heir_has_personality", "consort_has_personality", "heir_has_personality_ancestor", "consort_has_personality_ancestor", "faction_in_power", "has_faction", "has_adopted_cult", "has_personal_deity", "has_states_general_mechanic", "has_government_mechanic", "has_consort_flag", "has_heir_flag", "has_ruler_flag", "government_power_frozen", "has_government_power", "primitives", "uses_piety", "uses_doom", "uses_authority", "uses_isolationism", "uses_karma", "uses_church_aspects", "uses_fervor", "uses_patriarch_authority", "uses_harmony", "uses_syncretic_faiths", "has_unlocked_cult", "has_active_debate", "has_seat_in_parliament":
			return false
		"has_monsoon", "holy_order", "is_federation_leader", "is_federation_nation", "has_church_aspect", "current_icon", "has_estate_led_regency", "estate_led_regency_influence", "has_great_project", "has_trade_company_investment_in_area", "is_owned_by_trade_company", "any_hired_mercenary_company":
			return v is String and str(v) == "no"      # mecânica que não existe: só "= no" vale
		"innovativeness", "num_federation_advancements", "num_of_colonies", "num_of_streltsy", "num_of_colonists":
			return s.is_valid_float() and 0.0 >= float(s)
		"development_of_overlord_fraction":        # desenvolvimento do súdito ÷ o do suserano
			var dol: Array = diplomacy.overlord(tag) if diplomacy else []
			if dol.is_empty() or not s.is_valid_float():
				return false
			var dfr := [0.0, 0.0]
			for dk in 2:
				for p in map.provinces_of([tag, str(dol[0])][dk]):
					dfr[dk] += float(p["development"])
			return dfr[0] >= float(s) * dfr[1]
		"trading_bonus", "production_leader":      # { trade_goods = X value = yes }
			var tgood := str(Estates.tget(v, "trade_goods"))
			if trade == null:
				return null
			var has: bool = tgood in trade.trading_in.get(tag, []) if k == "trading_bonus" else map.production_leader.get(tgood, "") == tag
			return has == (str(Estates.tget(v, "value")) != "no")
		"total_development":
			var dsum := 0.0
			for p in map.provinces_of(tag):
				dsum += float(p["development"])
			return s.is_valid_float() and dsum >= float(s)
		"num_of_subjects":
			return diplomacy != null and s.is_valid_float() and diplomacy.subjects(tag).size() >= int(float(s))
		"monthly_income":
			return economy != null and s.is_valid_float() and float(economy.income(tag).get("total", 0.0)) >= float(s)
		"ruler_culture":                # APROXIMAÇÃO: a cultura do governante = a principal do país
			var o := _country(s, root, from)
			return str(c.get("primary_culture", "")) == (str(map.countries[o].get("primary_culture", "")) if o != "" else s)
		"num_of_rebel_controlled_provinces":
			var nr := 0
			if war:
				for p in map.provinces_of(tag):
					if war.controller_of(int(p["id"])) == War.REBELS:
						nr += 1
			return s.is_valid_float() and nr >= int(float(s))
		"had_country_flag", "had_global_flag":   # { flag = x days = n }: a marca existe há ≥ n dias
			if not (v is Array) or effects == null:
				return null
			var fl := ""
			var dd := 0
			for x in v:
				if x[0] == "flag":
					fl = str(x[1])
				elif x[0] == "days":
					dd = int(float(str(x[1])))
				elif x[0] == "years":
					dd = int(float(str(x[1])) * 365.0)
			var since: Variant = (effects.flags.get(tag, {}) as Dictionary).get(fl) if k == "had_country_flag" else effects.global_flags.get(fl)
			return since != null and effects.day - int(since) >= dd
		"calc_true_if":                 # { amount = n condições }: ao menos n condições valem
			if not (v is Array):
				return null
			var amount := 1
			var hits := 0
			for x in v:
				if x[0] == "amount":
					amount = int(float(str(x[1])))
				else:
					if _test([x], {"tag": tag}, root, from) == true:
						hits += 1
			return hits >= amount
		"uses_devotion", "uses_legitimacy", "uses_republican_tradition":
			var lk := effects.legitimacy.kind(tag) if effects and effects.legitimacy else ""
			var want: String = {"uses_devotion": "devotion", "uses_legitimacy": "legitimacy",
					"uses_republican_tradition": "republican_tradition"}[k]
			return (lk == want) == _yes(v)
		"devotion":
			var lk := effects.legitimacy.kind(tag) if effects and effects.legitimacy else ""
			return lk == "devotion" and s.is_valid_float() and effects.legitimacy.of(tag) >= float(s)
		"piety":
			return false
		"mercantilism":
			return s.is_valid_float() and float(c.get("mercantilism", 10)) >= float(s)
		"num_of_ports":
			var ports := 0
			for p in map.provinces_of(tag):
				if bool(p.get("coastal", false)):
					ports += 1
			return s.is_valid_float() and ports >= int(float(s))
		"num_of_loans":
			return economy != null and s.is_valid_float() and (economy.loans.get(tag, []) as Array).size() >= int(float(s))
		"inflation":
			return economy != null and s.is_valid_float() and economy.inflation_of(tag) >= float(s)
		"navy_size", "num_of_heavy_ship", "num_of_light_ship", "num_of_galley", "num_of_transport", "num_of_ships", \
				"navy_size_percentage":     # navios da frota (Navy; sem os em construção)
			if navy == null or not s.is_valid_float():
				return null
			var nships := 0
			if k in ["navy_size", "num_of_ships", "navy_size_percentage"]:
				for ty in ["heavy_ship", "light_ship", "galley", "transport"]:
					nships += navy.count_type(tag, ty)
			else:
				nships = navy.count_type(tag, k.trim_prefix("num_of_"))
			if k == "navy_size_percentage":
				var fl := navy.force_limit(tag)
				return fl > 0.0 and nships / fl >= float(s)
			return nships >= int(float(s))
		"army_size", "army_size_percentage":   # regimentos (1 = mil homens); _percentage = ÷ limite de força
			if army == null or not s.is_valid_float():
				return null
			var regs := float(army.regiments(tag) - army.queued(tag))
			if k == "army_size_percentage":
				var lf := army.force_limit(tag)
				return lf > 0.0 and regs / lf >= float(s)
			return regs >= float(s)
		"has_idea":
			for g in power.adopted(tag):
				var gi: Variant = null
				for ig in map.idea_groups:
					if ig["id"] == g["id"]:
						gi = ig
				if gi is Dictionary:
					var ideas: Array = gi.get("ideas", [])
					for i in mini(int(g["n"]), ideas.size()):
						if str(ideas[i].get("id", "")) == s:
							return true
			return false
		"heir_age":
			var h: Dictionary = c.get("heir", {})
			var bd := str(h.get("birth_date", ""))
			if h.is_empty() or bd == "" or power.clock == null or not s.is_valid_float():
				return false
			return power.clock.year - int(bd.split(".")[0]) >= int(float(s))
		"employed_advisor":             # { category/type/culture/religion }: algum conselheiro contratado
			if not (v is Array) or power == null or power.advisors == null:
				return null
			for cat in power.advisors.hired.get(tag, {}):
				var a: Dictionary = power.advisors.hired[tag][cat]
				var ok: Variant = true
				for x in v:
					var xv := str(x[1])
					var loc := int(a.get("location", -1))
					var lp: Dictionary = map.provinces[loc] if loc >= 0 and loc < map.provinces.size() else {}
					match str(x[0]):
						"category":
							ok = ok == true and str(cat).to_upper() == xv.to_upper()
						"type":
							ok = ok == true and str(a.get("type", "")) == xv
						"culture":
							var o := _country(xv, root, from) if xv.to_upper() != "PREV" else tag
							var want := str(map.countries[o].get("primary_culture", "")) if o != "" else xv
							ok = ok == true and str(lp.get("culture", "")) == want
						"religion":
							var o2 := _country(xv, root, from) if xv.to_upper() != "PREV" else tag
							var want2 := str(map.countries[o2].get("religion", "")) if o2 != "" else xv
							ok = ok == true and str(lp.get("religion", "")) == want2
						_:
							ok = null if ok == true else ok
				if ok == true:
					return true
			return false
		"has_consort_regency":
			return succession != null and succession.has_consort_regency(tag) == _yes(v)
		"estate_loyalty":               # estate_loyalty = { estate = x loyalty = n }
			if not (v is Array) or estates == null:
				return null
			var est := ""
			var lv := 0.0
			for x in v:
				if x[0] == "estate":
					est = str(x[1])
				elif x[0] == "loyalty":
					lv = float(str(x[1]))
			return est != "" and estates.has(tag, est) and estates.loyalty_of(tag, est) >= lv
		"has_estate_loyalty_modifier", "has_estate_influence_modifier":     # { estate modifier }
			if estates == null or not (v is Array):
				return null
			return estates.has_timed(tag, Eu4Effects._arg(v, "estate"), "loyalty" if k.contains("loyalty") else "influence",
					Eu4Effects._arg(v, "modifier"))
		"has_casus_belli":              # { type target }
			if not (v is Array):
				return null
			var t2 := _country(Eu4Effects._arg(v, "target"), root, from)
			return t2 != "" and t2 != tag and Eu4Effects._arg(v, "type") in available(tag, t2)
		"is_institution_enabled":
			return institutions != null and institutions.born.has(s)
		"is_religion_enabled":          # religiões com `date` em common/religions só depois da data
			return _religion_enabled(s)
		"tag":
			if s.to_upper() == "ROOT" or s.to_upper() == "FROM":
				return tag == _country(s, root, from)
			return (effects.current_tag(tag) if effects else tag) == s
		"government":
			return str(c.get("government", "")) == s
		"has_reform":
			return s in c.get("reforms", [])
		"technology_group":
			var o := _country(s, root, from)
			return str(c.get("tech_group", "")) == (str(map.countries[o].get("tech_group", "")) if o != "" else s)
		"religion":
			var o := _country(s, root, from)
			return str(c.get("religion", "")) == (str(map.countries[o].get("religion", "")) if o != "" else s)
		"religion_group":
			var o := _country(s, root, from)
			var g := _rel_group(str(c.get("religion", "")))
			return g != "" and g == (_rel_group(str(map.countries[o].get("religion", ""))) if o != "" else s)
		"has_matching_religion":
			var o := _country(s, root, from)
			return o != "" and str(c.get("religion", "")) == str(map.countries[o].get("religion", ""))
		"accepted_culture":             # cultura principal ou aceita do país
			var cul := str(map.countries[_country(s, root, from)].get("primary_culture", "")) if _country(s, root, from) != "" else s
			return str(c.get("primary_culture", "")) == cul or cul in c.get("accepted_cultures", [])
		"unit_type":                    # o tipo de unidade do EU4 é o do grupo tecnológico (unit_type das unidades)
			var o := _country(s, root, from)
			return str(c.get("tech_group", "")) == (str(map.countries[o].get("tech_group", "")) if o != "" else s)
		"primary_culture":
			var o := _country(s, root, from)
			return str(c.get("primary_culture", "")) == (str(map.countries[o].get("primary_culture", "")) if o != "" else s)
		"culture_group":
			var o := _country(s, root, from)
			if o == "":                 # id do grupo (common/cultures): o mapa guarda só o nome
				return _cul_group_id(str(c.get("primary_culture", ""))) == s
			var g := _cul_group(str(c.get("primary_culture", "")))
			return g != "" and g == _cul_group(str(map.countries[o].get("primary_culture", "")))
		"is_neighbor_of":
			var o := _country(s, root, from)
			return o != "" and _neighbors(tag).has(o)
		"is_subject":
			return (diplomacy.overlord(tag).size() > 0) == _yes(v)
		"is_free_or_tributary_trigger":
			var ov := diplomacy.overlord(tag)
			return (ov.is_empty() or ov[1] == "tributary_state") == _yes(v)
		"is_subject_other_than_tributary_trigger":
			var ov := diplomacy.overlord(tag)
			return (not ov.is_empty() and ov[1] != "tributary_state") == _yes(v)
		"is_subject_of", "vassal_of":
			var o := _country(s, root, from)
			var ov := diplomacy.overlord(tag)
			return o != "" and not ov.is_empty() and ov[0] == o
		"overlord_of":
			var o := _country(s, root, from)
			var ov := diplomacy.overlord(o) if o != "" else []
			return not ov.is_empty() and ov[0] == tag
		"junior_union_with":
			var o := _country(s, root, from)
			var ov := diplomacy.overlord(tag)
			return o != "" and not ov.is_empty() and ov[0] == o and ov[1] == "union"
		"alliance_with":
			return _country(s, root, from) in diplomacy.allies(tag)
		"succession_claim":                 # reivindicou o trono dele (`Unions.claim`)
			var cth := _country(s, root, from)
			return diplo != null and diplo.unions != null and cth != "" and diplo.unions.has_claim(tag, cth)
		"coalition_target":
			var o := _country(s, root, from)
			return coalition != null and o != "" and coalition.target_of(tag) == o
		"num_of_coalition_members":
			var t := coalition.target_of(tag) if coalition else ""
			return t != "" and s.is_valid_float() and coalition.members_against(t).size() >= int(float(s))
		"is_in_coalition_war":
			return coalition != null and coalition.in_coalition_war(tag) == _yes(v)
		"has_opinion_modifier":
			if diplo == null or not (v is Array):
				return null
			var mid := ""
			var who := ""
			var val: Variant = null
			for it in v:
				match str(it[0]):
					"modifier":
						mid = str(it[1])
					"who":
						who = _country(str(it[1]), root, from)
					"value":
						val = float(str(it[1])) if str(it[1]).is_valid_float() else null
			if mid == "" or who == "":
				return null
			var e: Variant = diplo.timed.get(tag + ">" + who, {}).get(mid)
			if e == null:
				# os permanentes que o jogo calcula (religião, aliança, casamento, rival...: DiploActions.breakdown);
				# um modificador que o jogo nunca põe (nem por add_opinion dos eventos) o país não tem
				for it in diplo.breakdown(tag, who):
					if str(it[0]) == mid:
						return val == null or float(it[1]) >= float(val)
				return false
			return val == null or float(e[0]) >= float(val)
		"is_rival":                     # o país do escopo tem X entre os rivais que escolheu (Rivals)
			var o := _country(s, root, from)
			return rivals != null and o != "" and rivals.is_rival(tag, o)
		"marriage_with":
			var o := _country(s, root, from)
			return diplomacy != null and o != "" and o in diplomacy.marriages(tag)
		"offensive_war_with", "defensive_war_with":
			var o := _country(s, root, from)
			if war == null or o == "":
				return null
			var side := "attackers" if k == "offensive_war_with" else "defenders"
			var other := "defenders" if k == "offensive_war_with" else "attackers"
			for w in war.wars.values():
				if tag in w[side] and o in w[other]:
					return true
			return false
		"senior_union_with":
			var o := _country(s, root, from)
			if diplomacy == null or o == "":
				return null
			for sb in diplomacy.subjects(tag):
				if str(sb[0]) == o and diplomacy.subject_type_id(str(sb[1])) == "personal_union":
					return true
			return false
		"has_foreign_consort":           # consorte vindo de outro país (Succession.consort)
			var q: Dictionary = succession.consort.get(tag, {}) if succession else {}
			var org := str(q.get("country_of_origin", ""))
			return (org != "" and org != tag) == _yes(v)
		"has_given_consort_to", "is_origin_of_consort":   # o país do escopo deu o consorte de X
			var o := _country(s, root, from)
			if succession == null or o == "":
				return null
			return str((succession.consort.get(o, {}) as Dictionary).get("country_of_origin", "")) == tag
		"consort_religion":              # APROXIMAÇÃO: o consorte tem a religião do país de origem
			var q: Dictionary = succession.consort.get(tag, {}) if succession else {}
			if q.is_empty():
				return false
			var org := str(q.get("country_of_origin", ""))
			var crel := str(map.countries.get(org if org != "" else tag, {}).get("religion", ""))
			var o := _country(s, root, from)
			return crel == (str(map.countries[o].get("religion", "")) if o != "" else s)
		"truce_with":
			var o := _country(s, root, from)
			return war != null and o != "" and war.has_truce(tag, o)
		"is_at_war":
			return war != null and war.at_war(tag) == _yes(v)
		"war_with":
			var o := _country(s, root, from)
			return war != null and o != "" and war.hostile(tag, o)
		"has_heir":
			return (not c.get("heir", {}).is_empty()) == _yes(v)
		"has_regency":
			return Eu4DiplomacyTab.is_regency(tag) == _yes(v)
		"has_consort":
			return (succession != null and not succession.consort.get(tag, {}).is_empty()) == _yes(v)
		"heir_claim":                   # pretensão do herdeiro (Succession.heir_claim)
			var h: Variant = c.get("heir", {})
			return h is Dictionary and not h.is_empty() and s.is_valid_float() and float(h.get("claim", 50)) >= float(s)
		"legitimacy", "legitimacy_or_horde_unity":
			if power == null or power.legitimacy == null or not s.is_valid_float():
				return null
			return power.legitimacy.kind(tag) == "legitimacy" and power.legitimacy.of(tag) >= float(s)
		"luck":                         # nação com sorte (AIMind)
			return (power != null and power.mind != null and power.mind.lucky.has(tag)) == _yes(v)
		"religious_unity":              # fração: 1 = 100% (Religion.unity)
			if power == null or power.religion == null or not s.is_valid_float():
				return null
			return power.religion.unity(tag) >= float(s) - 0.0001
		"republican_tradition":
			if power == null or power.legitimacy == null or not s.is_valid_float():
				return null
			return power.legitimacy.kind(tag) == "republican_tradition" and power.legitimacy.of(tag) >= float(s)
		"is_lesser_in_union":
			var ov: Array = diplomacy.overlord(tag) if diplomacy else []
			return (ov.size() > 1 and str(ov[1]) == "union") == _yes(v)
		"is_subject_of_type":
			var ov: Array = diplomacy.overlord(tag) if diplomacy else []
			return ov.size() > 1 and diplomacy.subject_type_id(str(ov[1])) == s
		"has_wartaxes":
			return (economy != null and economy.war_taxes.has(tag)) == _yes(v)
		"is_bankrupt":
			return (economy != null and economy.is_bankrupt(tag)) == _yes(v)
		"has_institution":
			return institutions != null and institutions.has_embraced(tag, s)
		"estate_influence", "estate_territory":   # { estate = x influence/territory = n }
			if estates == null or not (v is Array):
				return null
			var est := str(Estates.tget(v, "estate"))
			if not estates.has(tag, est):
				return false
			var want := float(str(Estates.tget(v, "influence" if k == "estate_influence" else "territory")))
			return (estates.influence(tag, est) if k == "estate_influence" else estates.land_of(tag, est)) >= want
		"absolutism":                   # absolutismo ainda não existe: 0
			return s.is_valid_float() and float(s) <= 0.0
		"liberty_desire":
			return s.is_valid_float() and (liberty.of(tag) if liberty else 0.0) >= float(s)
		"has_parliament":
			return not _yes(v)
		"has_ruler":
			return str(c.get("monarch", {}).get("name", "")) == s
		"dynasty":
			var o := _country(s, root, from)
			var dyn := str(c.get("monarch", {}).get("dynasty", ""))
			return dyn != "" and dyn == (str(map.countries[o].get("monarch", {}).get("dynasty", "")) if o != "" else s)
		"government_rank":
			# sem government_rank no histórico: 2, como a aba Diplomacia (APROXIMAÇÃO já usada no jogo)
			return s.is_valid_float() and (power.states.rank(tag) if power and power.states else 2) >= int(float(s))
		"adm", "dip", "mil":            # nota do governante
			return s.is_valid_float() and int(c.get("monarch", {}).get(k, 0)) >= int(float(s))
		"advisor":                      # conselheiro contratado do tipo
			if power == null or power.advisors == null:
				return null
			for a in (power.advisors.hired.get(tag, {}) as Dictionary).values():
				if a is Dictionary and str(a.get("type", "")) == s:
					return true
			return false
		"has_opinion":                  # has_opinion = { who = X value = N }: opinião deste país sobre X ≥ N
			if not (v is Array) or diplo == null:
				return null
			var who := ""
			var val := 0.0
			for x in v:
				if x[0] == "who":
					who = _country(str(x[1]), root, from)
				elif x[0] == "value" and str(x[1]).is_valid_float():
					val = float(str(x[1]))
			return null if who == "" else diplo.opinion(tag, who) >= val
		"reverse_has_opinion":          # opinião de X sobre este país ≥ N
			if not (v is Array) or diplo == null:
				return null
			var rwho := ""
			var rval := 0.0
			for x in v:
				if x[0] == "who":
					rwho = _country(str(x[1]), root, from)
				elif x[0] == "value" and str(x[1]).is_valid_float():
					rval = float(str(x[1]))
			return null if rwho == "" else diplo.opinion(rwho, tag) >= rval
		"adm_power", "dip_power", "mil_power":
			return s.is_valid_float() and power.points(tag, k.substr(0, 3)) >= float(s)
		"treasury":
			return economy != null and s.is_valid_float() and economy.money(tag) >= float(s)
		"years_of_income":
			return economy != null and s.is_valid_float() \
					and economy.money(tag) >= float(s) * 12.0 * float(economy.income(tag).get("total", 0.0))
		"stability":
			return effects != null and effects.stability != null and s.is_valid_float() and effects.stability.of(tag) >= int(float(s))
		"army_tradition":
			return tradition != null and s.is_valid_float() and tradition.of(tag) >= float(s)
		"navy_tradition":
			return tradition != null and s.is_valid_float() and tradition.navy_of(tag) >= float(s)
		"war_exhaustion":
			return war_exhaustion != null and s.is_valid_float() and war_exhaustion.of(tag) >= float(s)
		"corruption":
			return economy != null and s.is_valid_float() and economy.corruption_of(tag) >= float(s)
		"overextension_percentage":         # valor em fração (0,5 = 50%)
			return cores != null and s.is_valid_float() and cores.overextension(tag) / 100.0 >= float(s)
		"prestige":
			return effects != null and effects.prestige != null and s.is_valid_float() and effects.prestige.of(tag) >= float(s)
		"owns_core_province":
			return s.is_valid_int() and int(s) < map.provinces.size() and map.provinces[int(s)]["owner"] == tag 					and _prov_cond("is_core", tag, int(s), root, from) == true
		"num_of_owned_provinces_with", "num_of_provinces_owned_or_owned_by_non_sovereign_subjects_with":
			# { value = n <condições> }: ao menos n províncias do país (e dos súditos não soberanos) valem
			if not (v is Array):
				return null
			var need := 1
			var conds := []
			for it in v:
				if str(it[0]) == "value":
					need = int(float(str(it[1]))) if str(it[1]).is_valid_float() else 1
				else:
					conds.append(it)
			var who: Array = [tag] if k == "num_of_owned_provinces_with" else holders(tag).keys()
			var cnt := 0
			var unk := false
			for t in who:
				for p in map.provinces_of(t):
					var r: Variant = _test(conds, {"pid": int(p["id"])}, root, from)
					if r == null:
						unk = true
					elif r == true:
						cnt += 1
						if cnt >= need:
							return true
			return null if unk else false
		"owns_or_non_sovereign_subject_of":   # = id: a província é do país ou de um súdito não soberano
			if not s.is_valid_int() or int(s) < 0 or int(s) >= map.provinces.size():
				return null
			return holders(tag).has(str(map.provinces[int(s)]["owner"]))
		"owns":
			return s.is_valid_int() and int(s) < map.provinces.size() and map.provinces[int(s)]["owner"] == tag
		"capital":
			return s.is_valid_int() and int(c.get("capital", -1)) == int(s)
		# ligas e fé do Sacro Império (HRE, passo 6)
		"hre_religion":
			return hre != null and hre.religion == _rel_of(str(v), root, from)
		"hre_heretic_religion":
			return hre != null and hre.heretic_religion == _rel_of(str(v), root, from)
		"hre_leagues_enabled":
			return (hre != null and hre.leagues_enabled) == _yes(v)
		"hre_religion_locked":
			return (hre != null and hre.locked) == _yes(v)
		"hre_religion_treaty":
			return (hre != null and hre.treaty) == _yes(v)
		"is_league_leader":
			var ll := hre.league_of(tag) if hre else ""
			return (ll != "" and hre.league_leader(ll) == tag) == _yes(v)
		"is_in_league_war":
			var lw: bool = hre != null and hre.league_war >= 0 and war != null and war.wars.has(hre.league_war) \
					and (tag in war.wars[hre.league_war]["attackers"] or tag in war.wars[hre.league_war]["defenders"])
			return lw == _yes(v)
		"is_league_enemy":
			return hre != null and hre.is_league_enemy(tag, _country(str(v), root, from))
		"is_league_friend":
			var o2 := _country(str(v), root, from)
			return hre != null and hre.league_of(tag) != "" and hre.league_of(tag) == hre.league_of(o2)
		"active_imperial_incident":
			if hre == null:
				return false
			return (not hre.incident.is_empty()) if str(v) == "any" else str(hre.incident.get("key", "")) == str(v)
		"hre_reform_passed":
			return hre != null and hre.is_passed(str(v))
		"is_imperial_ban_allowed":
			return (hre != null and hre.ban_allowed) == _yes(v)
		"imperial_authority":
			return hre != null and hre.authority >= float(str(v))
		"is_emperor":
			return (tag == diplomacy.emperor) == _yes(v)
		"is_emperor_of_china":
			return (tag == diplomacy.celestial_emperor) == _yes(v)
		"is_elector":
			return diplomacy.is_elector(tag) == _yes(v)
		"is_part_of_hre":
			var cap := int(c.get("capital", -1))
			var hre: bool = cap >= 0 and cap < map.provinces.size() and map.provinces[cap].get("hre", false)
			return hre == _yes(v)
		"is_native_tribe":
			return (str(c.get("government", "")) == "native") == _yes(v)
		"is_nomad", "is_migratory_tribe":
			var nomad := false
			for r in c.get("reforms", []):
				if "horde" in str(r) or "steppe" in str(r):
					nomad = true
			return nomad == _yes(v)
		"num_of_cities":
			return s.is_valid_float() and map.provinces_of(tag).size() >= int(float(s))
		"dip_tech":
			return s.is_valid_float() and TechWindow.level_of(map, tag, "dip", power) >= int(float(s))
		"adm_tech", "mil_tech":
			return s.is_valid_float() and TechWindow.level_of(map, tag, k.substr(0, 3), power) >= int(float(s))
		"has_idea_group":
			for g in power.adopted(tag):
				if g["id"] == s:
					return true
			return false
		"full_idea_group":
			for g in power.adopted(tag):
				if g["id"] == s:
					var grp: Dictionary = power.idea_groups.get(s, {})
					return int(g["n"]) >= grp.get("ideas", []).size()
			return false
		"any_subject_country":
			if not (v is Array):
				return null
			var res: Variant = false
			for sub in diplomacy.subjects(tag):
				var r: Variant = _test(v, {"tag": sub[0]}, root, from)
				if r == true:
					return true
				if r == null:
					res = null
			return res
		"claim":
			var o := _country(s, root, from)
			if o == "":
				return null
			return _held_by(tag, o, "claims")
		"core_claim":
			var o := _country(s, root, from)
			if o == "":
				return null
			return _held_by(tag, o, "cores")
	return null


## `tag` ou um súdito dele (o suserano usa os motivos dos súditos) tem reivindicação/núcleo em terra de `o`?
func _held_by(tag: String, o: String, field: String) -> bool:
	var hs: Dictionary = holders(tag)
	if hs.has(o):
		hs = {tag: true}
	for p in map.provinces_of(o):
		for t in p.get(field, []):
			if hs.has(t):
				return true
	return false


func _prov_cond(k: String, v: Variant, pid: int, root: String, from: String) -> Variant:
	var p: Dictionary = map.provinces[pid]
	var s := str(v)
	if institutions != null and institutions.by_id.has(k):     # feudalism = 100: presença na província
		return institutions.province_progress(k, pid) >= float(s)
	if institutions != null and k.ends_with("_origin") and institutions.by_id.has(k.trim_suffix("_origin")):
		return (int(institutions.origin.get(k.trim_suffix("_origin"), -1)) == pid) == _yes(v)
	match k:
		"is_island", "island":
			# wiki Island: is_island = sem fronteira por terra nem estreito; island = sem fronteira por terra
			# (estreito pode). APROXIMAÇÃO: sem a regra das grandes massas continentais (só importa a ilhas grandes)
			var land := false
			for q in p.get("neighbors", []):
				if int(q) >= 0 and not map.provinces[int(q)].get("sea", false):
					land = true
					break
			if not land and k == "is_island":
				if _straits.is_empty():
					for adj in map.adjacencies:
						_straits[int(adj.get("from", -1))] = true
						_straits[int(adj.get("to", -1))] = true
				land = _straits.has(pid)
			return (not land) == _yes(v)
		"has_latent_trade_goods":         # bens escondidos (DLC): não existem no jogo
			return not _yes(v)
		"province_trade_power":           # poder comercial da província (Trade.prov_power)
			if trade == null or pid >= trade.prov_power.size():
				return null
			return float(trade.prov_power[pid]) >= float(s)
		"has_monsoon", "is_owned_by_trade_company", "has_trade_company_investment_in_area", "holy_order", "has_great_project", "has_seat_in_parliament", "expelling_minorities", "is_in_trade_league":
			return v is String and str(v) == "no"      # mecânica que não existe: só "= no" vale
		"trade_share":                    # { country = X share = N }: parte de X (%) no poder do nó da província
			if not (v is Array) or trade == null:
				return null
			var who := ""
			var need := 0.0
			for x in v:
				if x[0] == "country":
					who = _country(str(x[1]), root, from)
				elif x[0] == "share":
					need = float(str(x[1]))
			return who != "" and trade.share(who, trade.node_of(pid)) * 100.0 >= need
		"is_strongest_trade_power":       # X tem o maior poder comercial no nó da província
			if trade == null:
				return null
			var ni := trade.node_of(pid)
			var who := _country(s, root, from)
			if ni < 0 or who == "":
				return false
			var best := ""
			var bp := -1.0
			for t in trade.node_power[ni]:
				if float(trade.node_power[ni][t]) > bp:
					bp = float(trade.node_power[ni][t])
					best = t
			return best == who
		"num_of_times_improved":          # vezes que a província foi desenvolvida (`Construction.develop`)
			return s.is_valid_float() and int(p.get("times_improved", 0)) >= int(float(s))
		"has_owner_culture":
			var ow := str(p.get("owner", ""))
			return (ow != "" and str(p.get("culture", "")) == str(map.countries.get(ow, {}).get("primary_culture", ""))) == _yes(v)
		"is_state_core":
			var o := _country(s, root, from)
			if power == null or power.states == null:
				return null
			return o != "" and str(p.get("owner", "")) == o and power.states.in_state(p) and power.states.full_core(p)
		"is_state", "is_territory":
			if power == null or power.states == null:
				return null
			return (str(p.get("owner", "")) != "" and power.states.in_state(p) == (k == "is_state")) == _yes(v)
		"has_state_edict":
			if power == null or power.states == null:
				return null
			return power.states.edict_of(str(p.get("owner", "")), power.states.area_of(p)) == s
		"is_prosperous":
			if power == null or power.states == null:
				return null
			return (float(power.states.prosperity.get(str(p.get("owner", "")) + "|" + power.states.area_of(p), 0.0)) >= 100.0) == _yes(v)
		"is_city":                      # colônias não existem: toda província com dono é cidade
			return (str(p.get("owner", "")) != "") == _yes(v)
		"trade_goods":
			return str(p.get("trade_goods", "")) == s
		"has_port":
			return bool(p.get("coastal", false)) == _yes(v)
		"has_building":
			return s in p.get("buildings", [])
		"is_in_capital_area":
			var ow := str(p.get("owner", ""))
			var cap := int(map.countries.get(ow, {}).get("capital", -1))
			return (cap >= 0 and str(map.provinces[cap].get("area", "")) == str(p.get("area", ""))) == _yes(v)
		"culture_group":
			var o := _country(s, root, from)
			var pg := _cul_group_id(str(p.get("culture", "")))
			if o == "":
				return pg == s
			return pg != "" and pg == _cul_group_id(str(map.countries[o].get("primary_culture", "")))
		"tolerance_to_this":            # tolerância do dono à religião da província
			var ow := str(map.provinces[pid].get("owner", ""))
			if ow == "" or unrest == null or not str(v).is_valid_float():
				return null
			return unrest.tolerance(ow, str(map.provinces[pid].get("religion", ""))) >= float(str(v))
		"has_owner_religion":
			var ow := str(map.provinces[pid].get("owner", ""))
			return (ow != "" and str(map.provinces[pid].get("religion", "")) == str(map.countries.get(ow, {}).get("religion", ""))) == _yes(v)
		"has_province_modifier":
			return str(v) in map.provinces[pid].get("modifiers", [])
	match k:
		"is_part_of_hre":
			return bool(p.get("hre", false)) == _yes(v)
		"region", "superregion", "continent", "area":
			return str(p.get(k, "")) == s
		"owned_by":
			var o := _country(s, root, from)
			return o != "" and p["owner"] == o
		"country_or_non_sovereign_subject_holds":   # do país ou de um súdito não soberano (holders)
			var o := _country(s, root, from)
			return o != "" and holders(o).has(str(p["owner"]))
		"is_core":
			var o := _country(s, root, from)
			return o != "" and (o in p.get("cores", []) or (p["owner"] == o and not p.has("cores")))
		"is_claim", "is_permanent_claim":
			var o := _country(s, root, from)
			return o != "" and o in p.get("claims" if k == "is_claim" else "permanent_claims", [])
		"religion":
			var o := _country(s, root, from)
			return str(p.get("religion", "")) == (str(map.countries[o].get("religion", "")) if o != "" else s)
		"religion_group":
			var o := _country(s, root, from)
			var g := _rel_group(str(p.get("religion", "")))
			return g != "" and g == (_rel_group(str(map.countries[o].get("religion", ""))) if o != "" else s)
		"culture":
			var o := _country(s, root, from)
			return str(p.get("culture", "")) == (str(map.countries[o].get("primary_culture", "")) if o != "" else s)
		"has_owner_accepted_culture":
			var c: Dictionary = map.countries.get(p["owner"], {})
			var cul := str(p.get("culture", ""))
			return (cul == str(c.get("primary_culture", "")) or cul in c.get("accepted_cultures", [])) == _yes(v)
		"is_capital":
			var c: Dictionary = map.countries.get(p["owner"], {})
			return (int(c.get("capital", -1)) == pid) == _yes(v)
		"development":
			return s.is_valid_float() and float(p["development"]) >= float(s)
		"local_autonomy":
			return s.is_valid_float() and float(p.get("local_autonomy", 0.0)) >= float(s)
		"has_rebel_faction":            # APROXIMAÇÃO: qualquer revolta (progresso ou ocupação rebelde)
			return (unrest != null and unrest.rebels != null and unrest.rebels.progress.has(pid)) 					or (war != null and war.controller_of(pid) == War.REBELS)
		"controlled_by":
			if war == null:
				return null
			var cb_t := s if s == War.REBELS else _country(s, root, from)
			return war.controller_of(pid) == cb_t
		"unrest":
			return unrest != null and s.is_valid_float() and unrest.of(pid) >= float(s)
		"is_overseas":
			return false if p.get("owner", "") == "" else (str(p.get("continent", "")) != str(map.provinces[int(map.countries.get(p["owner"], {}).get("capital", pid))].get("continent", ""))) == _yes(v)
		"base_tax", "base_production", "base_manpower":
			return s.is_valid_float() and float(p.get(k, 0)) >= float(s)
		"province_id":
			return s.is_valid_int() and int(s) == pid
		"has_climate":                     # map/climate.txt (Army.climate_of)
			return army != null and pid >= 0 and str(v) in army.climate_of(pid)
		"has_terrain":
			return str(map.terrains.get(p.get("terrain", ""), {}).get("eu4", "")) == s
		"fort_level":
			var lvl := map.building_mod(p, "fort_level")
			if int(map.countries.get(p["owner"], {}).get("capital", -1)) == pid:
				lvl += 1.0
			return s.is_valid_float() and lvl >= float(s)
	return null


var _rel_groups := {}


## Id do grupo religioso em common/religions ("christian" para catholic). O mapa guarda só o nome
## traduzido do grupo ("Cristã"), que não serve para comparar com religion_group = christian.
## Escopos de países: chave -> lista (vizinhos, conhecidos, todos, rivais, aliados, súditos).
const COUNTRY_SCOPES := {"any_neighbor_country": "neighbors", "every_neighbor_country": "neighbors",
		"any_known_country": "all", "every_known_country": "all", "any_country": "all", "every_country": "all",
		"any_rival_country": "rivals", "every_rival_country": "rivals", "any_ally": "allies", "every_ally": "allies",
		"any_subject_country": "subjects", "every_subject_country": "subjects", "all_subject_country": "subjects",
		"any_other_great_power": "great_powers", "every_other_great_power": "great_powers"}
var defender: DefenderOfFaith      # main.gd define (is_defender_of_faith)
var papacy: Papacy                 # main.gd define (is_papal_controller, papal_influence, num_of_cardinals, reform_desire)
var great_powers: GreatPowers     # main.gd define (is_great_power, is_hegemon, any_other_great_power)
var rivals: Rivals                # main.gd define (any_rival_country)


func _owner_of(scope: Dictionary) -> String:
	if scope.has("tag"):
		return str(scope["tag"])
	var pid := int(scope.get("pid", -1))
	return str(map.provinces[pid].get("owner", "")) if pid >= 0 and pid < map.provinces.size() else ""


## APROXIMAÇÃO: "known" = todos os países com províncias (a diplomacia não tem o conhecimento por país).
func _scope_list(kind: String, tag: String) -> Array:
	match kind:
		"neighbors":
			return _neighbors(tag).keys()
		"rivals":
			return rivals.of(tag) if rivals else []
		"allies":
			return diplomacy.allies(tag) if diplomacy else []
		"subjects":
			return diplomacy.subjects(tag).map(func(x): return x[0]) if diplomacy else []
		"great_powers":
			return great_powers.great.keys().filter(func(x): return x != tag) if great_powers else []
	var out := []
	for t in map.countries:
		if t != tag and map.owns_any(t):
			out.append(t)
	return out


func _countries_scope(list: Array, v: Array, every: bool, root: String, from: String) -> Variant:
	var res: Variant = true if every else false
	for t in list:
		var r: Variant = _test(v, {"tag": str(t)}, root, from)
		if every:
			if r == false:
				return false
			if r == null:
				res = null
		else:
			if r == true:
				return true
			if r == null:
				res = null
	return res


func _rel_group(rid: String) -> String:
	if _rel_groups.is_empty():
		var rel := Eu4Data.merged("common/religions")
		for gid in rel:
			if not (rel[gid] is Array):
				continue
			for kv in rel[gid]:
				if kv[1] is Array and JSON.stringify(kv[1]).contains("\"icon\""):
					_rel_groups[kv[0]] = gid
		_rel_groups[""] = ""
	if _rel_groups.size() > 1:
		return str(_rel_groups.get(rid, ""))
	return str(map.religions.get(rid, {}).get("group", ""))


var _group_ids := {}


## Id do grupo da cultura em common/cultures ("scandinavian" para swedish).
func _cul_group_id(cid: String) -> String:
	if _group_ids.is_empty():
		for gid in Eu4Data.merged("common/cultures"):
			var tree: Variant = Eu4Data.merged("common/cultures")[gid]
			if not (tree is Array):
				continue
			for kv in tree:
				if kv[1] is Array and not (kv[0] in ["graphical_culture", "male_names", "female_names", "dynasty_names", "country", "province"]):
					_group_ids[kv[0]] = gid
		_group_ids[""] = ""
	return str(_group_ids.get(cid, ""))


func _cul_group(cid: String) -> String:
	return str(map.cultures.get(cid, {}).get("group", ""))


## Países que fazem fronteira por terra com `tag` (refeito quando um dono muda).
func _neighbors(tag: String) -> Dictionary:
	if _neigh_version != map.border_version:
		_neigh_version = map.border_version
		_neigh.clear()
		for p in map.provinces:
			var o: String = p["owner"]
			if o == "" or p["sea"]:
				continue
			for n in p.get("neighbors", []):
				var q: Dictionary = map.provinces[int(n)]
				var o2: String = q["owner"]
				if o2 != "" and o2 != o and not q["sea"]:
					if not _neigh.has(o):
						_neigh[o] = {}
					_neigh[o][o2] = true
	return _neigh.get(tag, {})


## Era atual (common/ages): a última cujo `start` já passou (APROXIMAÇÃO: o EU4 também exige o can_start).
func _advisor_type(k: String) -> bool:
	for a in map.advisor_types:
		if str(a.get("id", "")) == k:
			return true
	return false


## Religião liberada: por evento (enable_religion) ou pela `date` de common/religions já passada no INÍCIO da
## partida (wiki: o protestantismo só existe em partidas depois de 1517 ou depois do evento da Reforma).
func _religion_enabled(rid: String) -> bool:
	if papacy and papacy.enabled_rel.has(rid):
		return true
	for gv in Eu4Data.merged("common/religions").values():
		if not (gv is Array):
			continue
		for rv in gv:
			if str(rv[0]) == rid and rv[1] is Array:
				for x in rv[1]:
					if x[0] == "date" and power != null and power.clock != null:
						var d := str(x[1]).split(".")
						var today := 14441111                # início da partida (11/11/1444)
						return today >= int(d[0]) * 10000 + (int(d[1]) if d.size() > 1 else 1) * 100 + (int(d[2]) if d.size() > 2 else 1)
				return true
	return true


func _current_age() -> String:
	var y := power.clock.year if power and power.clock else 1444
	var best := ""
	var bs := -1
	var ages := Eu4Data.merged("common/ages")
	for id in ages:
		var st := int(float(str(Estates.tget(ages[id], "start"))))
		if st <= y and st > bs:
			bs = st
			best = id
	return best


## Religião de um valor de condição: ROOT/FROM/tag = a religião do país, senão o próprio id.
func _rel_of(v: String, root: String, from: String) -> String:
	var t := _country(v, root, from)
	if t != "" and map.countries.has(t):
		return str(map.countries[t].get("religion", ""))
	return v
