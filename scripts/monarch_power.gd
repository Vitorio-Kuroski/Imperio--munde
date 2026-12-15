class_name MonarchPower
extends RefCounted
## Pontos de monarca (administrativo, diplomático, militar) e o nível de tecnologia de cada país.
## Todo mês cada país ganha BASE_GAIN + a nota do governante em cada categoria (como no EU4).
## Os pontos pagam o próximo nível de cada árvore de tecnologia: custo base 600 × (1 + modificador
## do grupo tecnológico), +10% por ano pesquisado antes do ano da tecnologia.
## O jogador pesquisa pela janela de tecnologias; os outros países pesquisam sozinhos quando podem.
## Ideias: cada grupo adotado (vagas = allowed_idea_groups das tecnologias adm) tem 7 ideias de
## IDEA_COST pontos da categoria do grupo; a cada 3 ideias de grupo o país libera 1 ideia nacional.
## Os efeitos das ideias somam em modifier(); por enquanto só os custos de tecnologia e de ideias
## são aplicados (o resto entra quando houver economia e exércitos).

signal changed(tag: String)

const CATS := ["adm", "dip", "mil"]
const BASE_GAIN := 3
const START_POINTS := 50
const MAX_POINTS := 999
const BASE_TECH_COST := 600
const AHEAD_PENALTY := 0.10      # por ano antes do ano da tecnologia
const IDEA_COST := 400
const AI_IDEA_RESERVE := 900     # a IA só compra ideias com os pontos quase no máximo

var map: MapView
var clock: GameClock
var player := ""
var state := {}                  # tag -> {"points", "tech", "groups": [{"id", "n"}]}
var idea_groups := {}            # id -> grupo (map.idea_groups)
var national_ideas := {}         # id -> conjunto (map.national_ideas)
var _mods_cache := {}            # tag -> modificadores somados
var _slots_at := PackedInt32Array() # vagas de grupos de ideias por nível adm (acumulado)
var succession: Succession         # main.gd define (consorte regente)
var advisors: Advisors           # conselheiros somam nível aos pontos e efeitos aos modificadores
var institutions: Institutions   # instituições não adotadas encarecem tecnologias; adotadas dão bônus
var policies: Policies           # efeitos das políticas adotadas
var economy: Economy             # falência encarece tecnologias, ideias e conselheiros
var prestige: Prestige           # efeitos do prestígio (fora do cache: mudam todo mês) e do imperador
var stability: Stability         # efeitos da estabilidade (fora do cache)
var states: States                # posto do governo e capacidade de governo
var great_powers: GreatPowers     # main.gd define (efeitos de grande potência e hegemonia)
var mind: AIMind                  # vantagens da IA e nações com sorte
var religion: Religion           # efeitos da unidade religiosa (fora do cache)
var legitimacy: Legitimacy       # efeitos da legitimidade (fora do cache)
var estates: Estates             # efeitos dos estamentos (fora do cache, mudam todo mês)
var war_exhaustion: WarExhaustion  # efeitos do cansaço de guerra (fora do cache)
var tradition: Tradition           # efeitos da tradição militar/naval (fora do cache)
var cores: Cores                   # efeitos da sobre-extensão (fora do cache)
var navy: Navy                     # efeitos do bloqueio (total_blockaded, fora do cache)
var espionage: Espionage           # redes de espiões (custo da tecnologia, SPY_NETWORK_TECH_EFFECT)
var diplo: DiploActions               # main.gd define (limite de relações)
var hre: HRE                          # main.gd define (efeitos das reformas imperiais)
var subject_mods: SubjectMods       # main.gd define
var effects: Eu4Effects          # modificadores de país dos efeitos do EU4 (decisões)


func setup(m: MapView, c: GameClock) -> void:
	map = m
	clock = c
	for g in map.idea_groups:
		idea_groups[g["id"]] = g
	for g in map.national_ideas:
		national_ideas[g["id"]] = g
	var acc := 0
	for t in map.technologies.get("adm", []):
		# no EU4 allowed_idea_groups é o total de vagas naquele nível (1, 2, 3...), não um acréscimo
		acc = maxi(acc, int(t.get("modifiers", {}).get("allowed_idea_groups", 0)))
		_slots_at.append(acc)
	for tag in map.countries:
		var g: String = map.countries[tag].get("tech_group", "")
		var lvl := int(map.tech_groups[g]["start_level"]) if map.tech_groups.has(g) else 0
		state[tag] = {"points": {"adm": START_POINTS, "dip": START_POINTS, "mil": START_POINTS},
				"tech": {"adm": lvl, "dip": lvl, "mil": lvl}, "groups": []}
	clock.month_passed.connect(_on_month)


func points(tag: String, cat: String) -> int:
	return int(state[tag]["points"][cat]) if state.has(tag) else 0


func tech(tag: String, cat: String) -> int:
	return int(state[tag]["tech"][cat]) if state.has(tag) else 0


## Ganho mensal: base + nota do governante + nível do conselheiro (adm/dip/mil).
func gain(tag: String, cat: String) -> int:
	var m: Dictionary = succession.ruler_for_power(tag) if succession else map.countries.get(tag, {}).get("monarch", {})
	# + country_admin/diplomatic/military_power (privilégios, reformas, eventos), como no EU4
	var key: String = {"adm": "country_admin_power", "dip": "country_diplomatic_power", "mil": "country_military_power"}.get(cat, "")
	var g := BASE_GAIN + int(m.get(cat, 0)) + (advisors.skill(tag, cat) if advisors else 0)
	if mind and mind.lucky.has(tag):      # governante de nação com sorte: +1 em cada habilidade
		g += 1
	if cat == "dip" and diplo:            # cada relação acima do limite custa 1 ponto por mês
		g -= maxi(0, diplo.relations_used(tag) - diplo.relation_slots(tag))
	return g + int(roundf(modifier(tag, key))) if key != "" else g


## Esquece a soma de efeitos guardada (ideias ou conselheiros mudaram).
## Esquece todos os modificadores somados (fim da inicialização: o cache pode ter sido montado
## antes de todos os sistemas estarem ligados).
func invalidate_all() -> void:
	for t in _mods_cache.keys():
		invalidate(t)


func invalidate(tag: String) -> void:
	_mods_cache.erase(tag)
	if economy:
		economy.invalidate(tag)


## Avisa a interface que os pontos do país mudaram (só para o jogador).
func notify(tag: String) -> void:
	if tag == player:
		changed.emit(tag)


## Custo do próximo nível da árvore `cat` (-1 se não houver próximo).
func tech_cost(tag: String, cat: String) -> int:
	var techs: Array = map.technologies.get(cat, [])
	var nxt := tech(tag, cat) + 1
	if nxt >= techs.size():
		return -1
	var g: String = map.countries.get(tag, {}).get("tech_group", "")
	var mod := float(map.tech_groups[g]["cost_modifier"]) if map.tech_groups.has(g) else 0.0
	var ahead := maxi(0, int(techs[nxt]["year"]) - clock.year)
	var ideas_mod := power_cost(tag, "technology_cost") + modifier(tag, cat + "_tech_cost_modifier") 			+ (espionage.tech_bonus(tag, cat) if espionage else 0.0)
	var inst_pen := institutions.tech_penalty(tag, techs[nxt]) if institutions else 0.0
	return roundi(BASE_TECH_COST * (1.0 + mod) * (1.0 + AHEAD_PENALTY * ahead) * maxf(0.1, 1.0 + ideas_mod)
			* (1.0 + inst_pen))


func can_research(tag: String, cat: String) -> bool:
	var c := tech_cost(tag, cat)
	return c >= 0 and points(tag, cat) >= c


func research(tag: String, cat: String) -> bool:
	var c := tech_cost(tag, cat)
	if c < 0 or points(tag, cat) < c:
		return false
	state[tag]["points"][cat] -= c
	state[tag]["tech"][cat] += 1
	_mods_cache.erase(tag)
	if tag == player:
		changed.emit(tag)
	return true


# ------------------------------------------------------------------ ideias
## Vagas de grupos de ideias: allowed_idea_groups da tecnologia adm mais alta já pesquisada (é um total).
func idea_slots(tag: String) -> int:
	if _slots_at.is_empty():
		return 0
	return _slots_at[clampi(tech(tag, "adm"), 0, _slots_at.size() - 1)]


func adopted(tag: String) -> Array:
	return state[tag]["groups"] if state.has(tag) else []


func ideas_in(tag: String, gid: String) -> int:
	for g in adopted(tag):
		if g["id"] == gid:
			return int(g["n"])
	return -1                    # não adotado


## Ideias nacionais liberadas: 1 a cada 3 ideias de grupo compradas (máximo 7).
func national_unlocked(tag: String) -> int:
	var total := 0
	for g in adopted(tag):
		total += int(g["n"])
	return mini(7, total / 3)


func idea_cost(tag: String) -> int:
	return roundi(IDEA_COST * maxf(0.1, 1.0 + power_cost(tag, "idea_cost")))


func can_adopt(tag: String, gid: String) -> bool:
	return idea_groups.has(gid) and not idea_groups[gid].get("restricted", false) and ideas_in(tag, gid) < 0 \
			and adopted(tag).size() < idea_slots(tag)


func adopt(tag: String, gid: String) -> bool:
	if not can_adopt(tag, gid):
		return false
	state[tag]["groups"].append({"id": gid, "n": 0})
	if tag == player:
		changed.emit(tag)
	return true


func can_buy_idea(tag: String, gid: String) -> bool:
	var n := ideas_in(tag, gid)
	if n < 0 or n >= idea_groups[gid]["ideas"].size():
		return false
	return points(tag, idea_groups[gid]["category"]) >= idea_cost(tag)


func buy_idea(tag: String, gid: String) -> bool:
	if not can_buy_idea(tag, gid):
		return false
	state[tag]["points"][idea_groups[gid]["category"]] -= idea_cost(tag)
	for g in adopted(tag):
		if g["id"] == gid:
			g["n"] += 1
	_mods_cache.erase(tag)
	if tag == player:
		changed.emit(tag)
	return true


## Soma de um efeito das ideias do país (tradições, ideias liberadas e bônus completos).
func modifier(tag: String, key: String) -> float:
	if not _mods_cache.has(tag):
		_mods_cache[tag] = {}            # condições que leiam modificadores deste país não entram em círculo
		_mods_cache[tag] = _sum_mods(tag)
	var v := float(_mods_cache[tag].get(key, 0.0))
	if prestige:
		v += prestige.effect(tag, key)
	if estates:
		v += estates.effect(tag, key)
	if stability:
		v += stability.effect(tag, key)
	if legitimacy:
		v += legitimacy.effect(tag, key)
	if war_exhaustion:
		v += war_exhaustion.effect(tag, key)
	if tradition:
		v += tradition.effect(tag, key)
	if economy:
		v += economy.effect(tag, key)
	if cores:
		v += cores.effect(tag, key)
	if navy:
		v += navy.effect(tag, key)
	if religion:
		v += religion.effect(tag, key)
	if states:
		v += states.effect(tag, key)
	if great_powers:
		v += great_powers.effect(tag, key)
	return v


## all_power_cost (corrupção...) soma aos modificadores de custo de cada gasto de pontos.
func power_cost(tag: String, key: String) -> float:
	return modifier(tag, key) + modifier(tag, "all_power_cost")


func all_modifiers(tag: String) -> Dictionary:
	if not _mods_cache.has(tag):
		_mods_cache[tag] = {}
		_mods_cache[tag] = _sum_mods(tag)
	if prestige == null and stability == null and legitimacy == null and estates == null and war_exhaustion == null and tradition == null and economy == null and cores == null and navy == null and religion == null and states == null and great_powers == null:
		return _mods_cache[tag]
	var out: Dictionary = _mods_cache[tag].duplicate()
	for sys in [prestige, stability, legitimacy, estates, war_exhaustion, tradition, economy, cores, navy, religion, states, great_powers]:
		if sys:
			var pe: Dictionary = sys.effects(tag)
			for k in pe:
				out[k] = float(out.get(k, 0.0)) + float(pe[k])
	return out


func _sum_mods(tag: String) -> Dictionary:
	var out := {}
	var add := func(d: Dictionary):
		for k in d:
			if d[k] is float or d[k] is int:
				out[k] = float(out.get(k, 0.0)) + float(d[k])
			elif d[k] is bool and d[k]:          # "x = yes" (cb_on_religious_enemies...): 1
				out[k] = 1.0
	var nat: Dictionary = national_ideas.get(map.countries.get(tag, {}).get("ideas", ""), {})
	if not nat.is_empty():
		add.call(nat["start"])
		var un := national_unlocked(tag)
		for i in mini(un, nat["ideas"].size()):
			add.call(nat["ideas"][i]["modifiers"])
		if un >= nat["ideas"].size():
			add.call(nat["bonus"])
	for g in adopted(tag):
		var grp: Dictionary = idea_groups[g["id"]]
		for i in mini(int(g["n"]), grp["ideas"].size()):
			add.call(grp["ideas"][i]["modifiers"])
		if int(g["n"]) >= grp["ideas"].size():
			add.call(grp["bonus"])
	if advisors:
		add.call(advisors.modifiers(tag))
	if institutions:
		add.call(institutions.modifiers(tag))
	if policies:
		add.call(policies.modifiers(tag))
	if economy:
		add.call(economy.modifiers(tag))
	var rid: String = map.countries.get(tag, {}).get("religion", "")      # efeitos da religião do país
	if map.religions.has(rid):
		add.call(map.religions[rid].get("modifiers", {}))
	if prestige:
		add.call(prestige.static_modifiers(tag))
	if hre:                             # reformas imperiais aprovadas (imperador, membros, eleitores)
		add.call(hre.modifiers_of(tag))
	if subject_mods:                    # o que o tipo de súdito dá a ele e ao suserano
		add.call(subject_mods.modifiers(tag))
	if economy and economy.trade:       # "Trading in": 20% do comércio mundial de um produto
		add.call(economy.trade.goods_modifiers(tag))
	if effects:
		add.call(effects.modifiers(tag))
	if mind:
		add.call(mind.modifiers(tag))
	if states:
		add.call(states.rank_modifiers(tag))
	add.call(reform_modifiers(tag))
	return out


## Modificadores das reformas de governo do país e da reforma básica do governo (monarchy_mechanic...).
func reform_modifiers(tag: String) -> Dictionary:
	var c: Dictionary = map.countries.get(tag, {})
	var reforms: Array = (c.get("reforms", []) as Array).duplicate()
	var basic = Estates.tget(Eu4Data.merged("common/governments").get(str(c.get("government", "")), []), "basic_reform")
	if basic != null:
		reforms.append(str(basic))
	var out := {}
	var all := Eu4Data.merged("common/government_reforms")
	for r in reforms:
		var tree: Variant = Estates.tget(all.get(str(r), []), "modifiers")
		var m := Estates._mods(tree)
		for k in m:
			out[k] = float(out.get(k, 0.0)) + m[k]
		for kv in (tree if tree is Array else []):      # "x = yes" (no_religion_penalty...): 1, como nas ideias
			if kv is Array and kv.size() == 2 and str(kv[1]) == "yes":
				out[str(kv[0])] = 1.0
	return out


## IA: adota um grupo da categoria do maior talento do governante e compra ideias com sobra de pontos.
func _ai_ideas(tag: String) -> void:
	if idea_groups.is_empty():
		return
	var slots := idea_slots(tag)
	if slots == 0:
		return
	if adopted(tag).size() < slots:
		var m: Dictionary = map.countries.get(tag, {}).get("monarch", {})
		var best := "adm"
		for cat in CATS:
			if int(m.get(cat, 0)) > int(m.get(best, 0)):
				best = cat
		for gid in idea_groups:
			if idea_groups[gid].get("category", "") == best and can_adopt(tag, gid):
				adopt(tag, gid)
				break
	for g in adopted(tag):
		var cat: String = idea_groups[g["id"]]["category"]
		if points(tag, cat) >= AI_IDEA_RESERVE:
			buy_idea(tag, g["id"])


func _on_month() -> void:
	clock.each(state.keys(), _month_of)


func _month_of(tag: String) -> void:
	for cat in CATS:
		state[tag]["points"][cat] = mini(MAX_POINTS, points(tag, cat) + gain(tag, cat))
	if tag != player and not map.technologies.is_empty():
		for cat in CATS:        # IA simples: pesquisa assim que tiver pontos
			if points(tag, cat) >= 200:   # nenhuma tecnologia custa menos que isso
				research(tag, cat)
		_ai_ideas(tag)
	if tag == player:
		changed.emit(player)
