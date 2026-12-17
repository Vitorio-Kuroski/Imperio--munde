class_name DiploAI
extends RefCounted
## IA diplomática (bloco NAI do defines.lua), cada país da IA uma vez por ano no seu mês:
##  - Pontua as ações como o EU4: aliança = vontade de aceitar a mesma proposta vinda do outro
##    (`DiploActions.acceptance_score`) × DIPLOMATIC_ACTION_ALLIANCE_ACCEPTANCE_MULT (3) + desejo de aliado
##    (rival em comum: DIPLOMATIC_ACTION_IMPROVE_RELATIONS_ALLY_FACTOR 50) − RIVAL_ALLIANCE_PENALTY (50) se o
##    outro é aliado de um rival nosso; casamento real = aceitação × DIPLOMATIC_ACTION_ROYAL_MARRIAGE_ACCEPTANCE_MULT
##    (2). A pontuação é metade aleatória (DIPLOMATIC_ACTION_RANDOM_FACTOR 1: valor × (1 − f) + sorteio de 0 ao
##    valor × f, f = r ÷ (1 + r)) e só se propõe com ≥ DIPLOMATIC_ACTION_PROPOSE_SCORE (50); o outro aceita
##    pelas regras de `DiploActions` (aceitação > 0).
##  - Candidatos: países com capital a até DIPLOMATIC_INTEREST_DISTANCE (150 px) da nossa ou vizinhos por terra.
##  - Rompe alianças com quem virou rival ou é aliado de um rival nosso (pontuação < DIPLOMATIC_ACTION_BREAK_SCORE).
##  - Diplomata livre melhora relações com o melhor candidato a aliado que ainda recusaria.
## APROXIMAÇÃO: sem as "atitudes" (befriend, protect, vassalize...) e planos da IA do EU4; no máximo
## MAX_ALLIANCES alianças.

const MAX_ALLIANCES := 3
const MAX_MARRIAGES := 3
const MAX_NEAR := 10               # candidatos pela distância (além dos vizinhos) — desempenho

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions
var rivals: Rivals
var cbs: CasusBelli
var war: War
var mind: AIMind                   # main.gd define (atitudes)
var _rng := RandomNumberGenerator.new()


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy, da: DiploActions, rv: Rivals, cb: CasusBelli, w: War) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	diplo = da
	rivals = rv
	cbs = cb
	war = w
	_rng.seed = 14441113
	clock.day_passed.connect(_on_month)          # cada país no seu dia (GameClock.spread_day)


func _ai(k: String, def: float) -> float:
	return float(Eu4Data.define("NAI", k, def))


## Pontuação com a parte aleatória (DIPLOMATIC_ACTION_RANDOM_FACTOR).
func _rand(score: float) -> float:
	if score <= 0.0:
		return score
	var r := _ai("DIPLOMATIC_ACTION_RANDOM_FACTOR", 1.0)
	var f := r / (1.0 + r)
	return score * (1.0 - f) + _rng.randf() * score * f


func _capital_pos(tag: String) -> Vector2:
	var pid := int(map.countries.get(tag, {}).get("capital", -1))
	if pid < 0 or pid >= map.provinces.size():
		return Vector2.INF
	var c: Array = map.provinces[pid]["center"]
	return Vector2(float(c[0]), float(c[1]))


## Países vivos com a posição da capital (refeito por mês em `_on_month`).
var _alive := []                   # [[tag, Vector2]]


func _refresh_alive() -> void:
	_alive.clear()
	for t in map.countries:
		if map.owns_any(t):
			var p := _capital_pos(t)
			if p != Vector2.INF:
				_alive.append([t, p])


## Vizinhos por terra + os MAX_NEAR mais perto com capital a até DIPLOMATIC_INTEREST_DISTANCE (150 px).
func candidates(tag: String) -> Array:
	if _alive.is_empty():
		_refresh_alive()
	var out := {}
	var me := _capital_pos(tag)
	var dist := _ai("DIPLOMATIC_INTEREST_DISTANCE", 150.0)
	if me != Vector2.INF:
		var near := []
		for e in _alive:
			if e[0] != tag:
				var d: float = map.wrap_distance(e[1] as Vector2, me)
				if d <= dist:
					near.append([d, e[0]])
		near.sort_custom(func(x, y): return x[0] < y[0])
		for i in mini(MAX_NEAR, near.size()):
			out[near[i][1]] = true
	if cbs:
		for t in cbs._neighbors(tag):
			if str(t) != tag:
				out[str(t)] = true
	return out.keys()


func _allied_to_rival(tag: String, other: String) -> bool:
	if rivals == null:
		return false
	for r in rivals.of(tag):
		if r in diplomacy.allies(other):
			return true
	return false


func alliance_score(tag: String, other: String) -> float:
	var s := float(diplo.acceptance_score("alliance", other, tag)) * _ai("DIPLOMATIC_ACTION_ALLIANCE_ACCEPTANCE_MULT", 3.0)
	if rivals:
		for r in rivals.of(tag):
			if rivals.is_rival(other, r):
				s += _ai("DIPLOMATIC_ACTION_IMPROVE_RELATIONS_ALLY_FACTOR", 50.0)
				break
	if _allied_to_rival(tag, other):
		s -= _ai("RIVAL_ALLIANCE_PENALTY", 50.0)
	if mind:                           # attitude_friendly/threatened: procuram a aliança; hostis, não
		match mind.attitude(tag, other):
			"friendly", "threatened":
				s += _ai("DIPLOMATIC_ACTION_IMPROVE_RELATIONS_BEFRIEND_FACTOR", 50.0)
			"hostile", "rivalry", "outraged", "domineering":
				s -= 100.0
	return s


func _on_month() -> void:
	if diplo == null or not diplo.enabled():
		return
	var m := clock.month - 1
	var todo := []
	for tag in map.countries:
		if tag == power.player or absi(hash(tag + "dip")) % 12 != m or GameClock.spread_day(tag, "dip") != clock.day \
				or not map.owns_any(tag) or not diplomacy.overlord(tag).is_empty():
			continue
		todo.append(tag)
	if todo.is_empty():
		return
	_refresh_alive()
	clock.each(todo, _think)


func _think(tag: String) -> void:
	# romper com quem virou rival ou se aliou a um rival nosso
	for a in diplomacy.allies(tag).duplicate():
		var t := str(a)
		if (rivals and rivals.is_rival(tag, t)) or (_allied_to_rival(tag, t) \
				and alliance_score(tag, t) < _ai("DIPLOMATIC_ACTION_BREAK_SCORE", 30.0)):
			if war == null or war.war_between(tag, t).is_empty():
				diplo.act("break_alliance", tag, t)
	var propose := _ai("DIPLOMATIC_ACTION_PROPOSE_SCORE", 50.0)
	var cands := candidates(tag)
	var best_ally := ""
	var best_ally_s := -INF
	var best_refused := ""
	var best_refused_s := -INF
	var room := diplo.relations_used(tag) < diplo.relation_slots(tag)
	if room and diplomacy.allies(tag).size() < MAX_ALLIANCES:
		for t in cands:
			if t in diplomacy.allies(tag):
				continue
			if t == power.player and diplo.interests and diplo.interests.manual_of(t, tag) in ["neutral", "hostile"]:
				continue                # o jogador marcou neutro/hostil: a IA não oferece aliança
			var s := _rand(alliance_score(tag, t))
			if s < propose or (s <= best_ally_s and s <= best_refused_s):
				continue
			if diplo.why_not("alliance", tag, t) != "":      # condições (as do EU4 são caras): só aqui
				continue
			if diplo.acceptance_score("alliance", tag, t) > 0:
				if s > best_ally_s:
					best_ally = t
					best_ally_s = s
			elif s > best_refused_s:
				best_refused = t
				best_refused_s = s
	if best_ally != "":
		diplo.act("alliance", tag, best_ally)
	if diplo.relations_used(tag) < diplo.relation_slots(tag) and diplomacy.marriages(tag).size() < MAX_MARRIAGES:
		var best_m := ""
		var best_ms := -INF
		for t in cands:
			var s := _rand(float(diplo.acceptance_score("royal_marriage", t, tag))
					* _ai("DIPLOMATIC_ACTION_ROYAL_MARRIAGE_ACCEPTANCE_MULT", 2.0))
			if s < propose or s <= best_ms or diplo.acceptance_score("royal_marriage", tag, t) <= 0 					or diplo.why_not("royal_marriage", tag, t) != "":
				continue
			if true:
				best_m = t
				best_ms = s
		if best_m != "":
			diplo.act("royal_marriage", tag, best_m)
	# attitude_protective: garante a independência (uma garantia por país — APROXIMAÇÃO do limite)
	if mind and diplomacy.guarantees(tag).is_empty():
		for t in cands:
			if mind.attitude(tag, t) == "protective" and diplo.why_not("guarantee", tag, t) == "":
				diplo.act("guarantee", tag, t)
				break
	# diplomata livre: melhorar relações com o aliado desejado que ainda recusaria
	if best_refused != "" and diplo.free_diplomats(tag) > 0 and not diplo.is_improving(tag, best_refused) \
			and diplo.why_not("improve", tag, best_refused) == "":
		diplo.act("improve", tag, best_refused)
	# relações melhoradas até o máximo ou sem motivo: chama o diplomata de volta
	for t in diplo.improving.get(tag, []).duplicate():
		if t in diplomacy.allies(tag) or not map.owns_any(str(t)) or diplo.why_not("improve", tag, str(t)) != "":
			diplo.improving[tag].erase(t)
	_think_more(tag, cands)


# ------------------------------------------------------------------ ações novas (passos 1–6 da diplomacia)
## A IA usa as ações de acesso, influência, favores, economia e grande potência, uma de cada tipo por ano, pelas
## constantes NAI quando existem (DIPLOMATIC_ACTION_*). APROXIMAÇÃO das prioridades do motor (a IA do EU4 decide por
## "desejos" das atitudes: tabela da wiki Relations — warn para hostil/indignado/dominador, vassalize para amigável).
func _think_more(tag: String, cands: Array) -> void:
	var propose := _ai("DIPLOMATIC_ACTION_PROPOSE_SCORE", 50.0)
	var ac: Access = diplo.access
	var fv: Favors = diplo.favors
	var ed: EconDiplo = diplo.econ_diplo
	var gp: GreatPowers = diplo.great_powers
	var at_war: bool = war != null and war.at_war(tag)
	# acesso militar: em guerra, pede a quem faz fronteira com um inimigo (DIPLOMATIC_ACTION_MILITARY_ACCESS_*)
	if ac and at_war:
		var foes: Array = war.enemies_of(tag)
		for t in cands:
			if t in foes or ac.has_mil(tag, t) or ac.why_not_ask_mil(tag, t) != "":
				continue
			var borders := false
			for e in foes:
				if cbs._neighbors(t).has(e):
					borders = true
					break
			if borders and Access.sum(ac.mil_reasons(tag, t)) > 0.0:
				ac.ask_mil(tag, t)
				break
	# aviso: atitude com desejo "warn" (hostil, indignado, dominador), vizinhos em comum × WARNING_WARN_FACTOR
	if ac and mind:
		var nb: Dictionary = cbs._neighbors(tag)
		for t in cands:
			if not (str(mind.attitude(tag, t)) in ["hostile", "outraged", "domineering"]) or ac.why_not_warn(tag, t) != "":
				continue
			var common := 0
			for n in cbs._neighbors(t):
				if nb.has(n):
					common += 1
			if nb.has(t) and _rand(_ai("DIPLOMATIC_ACTION_WARNING_WARN_FACTOR", 50.0) * common) >= propose:
				ac.warn(tag, t)
				break
	# oferecer vassalagem: aliado com atitude amigável que aceitaria (VASSALIZE_DEVELOPMENT_FACTOR × desenvolvimento)
	if ac and mind and not at_war:
		for t in diplomacy.allies(tag):
			if str(mind.attitude(tag, t)) == "friendly" and ac.why_not_vassalize(tag, t) == "" \
					and Access.sum(ac.vassal_reasons(tag, t)) > 0.0 and t != power.player:
				ac.vassalize(tag, t)
				break
	# pedir favores: diplomata livre no aliado de maior desenvolvimento (CURRY_FAVORS_DEVELOPMENT_FACTOR ×
	# CURRY_FAVORS_ALLIANCE_FACTOR); chama de volta quem deixou de ser aliado
	if fv:
		for t in fv.currying.get(tag, []).duplicate():
			if not (t in diplomacy.allies(tag)):
				fv.toggle_curry(tag, t)
		if diplo.free_diplomats(tag) > 0 and fv.currying.get(tag, []).is_empty():
			var best := ""
			var bs := 0.0
			for t in diplomacy.allies(tag):
				var s: float = diplo.economy.development(t) * _ai("DIPLOMATIC_ACTION_CURRY_FAVORS_DEVELOPMENT_FACTOR", 0.2) \
						* _ai("DIPLOMATIC_ACTION_CURRY_FAVORS_ALLIANCE_FACTOR", 4.0)
				if s > bs:
					bs = s
					best = t
			if best != "" and _rand(bs) >= propose:
				fv.toggle_curry(tag, best)
		# favores sobrando viram confiança (MIN_FAVOURS_FOR_ADDING_TRUST)
		for t in diplomacy.allies(tag):
			if fv.of(tag, t) >= float(Eu4Data.define("NDiplomacy", "MIN_FAVOURS_FOR_ADDING_TRUST", 100)) and fv.why_not_trade("trust", tag, t) == "":
				fv.trade("trust", tag, t)
	# embargo: rival com valor em nós em comum (EMBARGO_TRADE_POWER_FACTOR × valor + WAR_FACTOR em guerra)
	if ed and rivals and ed.trade:
		for r in rivals.of(tag):
			if ed.embargoes.has(tag + ">" + r) or ed.why_not_embargo(tag, r) != "":
				continue
			var shared := 0.0
			var tr: Trade = ed.trade
			# valor (por mês) que o rival leva dos nós em comum: total do nó ÷ 12 × a parte dele (APROXIMAÇÃO de
			# "value of shared nodes" do NAI)
			for i in tr.node_power.size():
				if tr.node_power[i].has(tag) and tr.node_power[i].has(r) and i < tr.total_value.size():
					shared += float(tr.total_value[i]) / 12.0 * tr.share(r, i)
			if shared < _ai("DIPLOMATIC_ACTION_EMBARGO_TRADE_POWER_THRESHOLD", 1.0):
				continue
			var s := _ai("DIPLOMATIC_ACTION_EMBARGO_TRADE_POWER_FACTOR", 25.0) * shared \
					+ (_ai("DIPLOMATIC_ACTION_EMBARGO_WAR_FACTOR", 50.0) if at_war else 0.0)
			if _rand(s) >= propose:
				ed.toggle_embargo(tag, r)
				break
	# subsídios: aliado pobre (renda < SUBSIDIES_MAX_RELATIVE_INCOME da nossa) ou em guerra com rival, com renda ≥
	# MIN_INCOME_FOR_SUBSIDIES; 10% da renda por SUBSIDY_YEARS (APROXIMAÇÃO do valor)
	if ed and diplo.economy:
		var inc: float = float(diplo.economy.income(tag).get("total", 0.0))
		if inc >= _ai("MIN_INCOME_FOR_SUBSIDIES", 20.0):
			for t in diplomacy.allies(tag):
				if ed.subsidies.has(tag + ">" + t) or t == power.player:
					continue
				var ti: float = float(diplo.economy.income(t).get("total", 0.0))
				var s := 0.0
				if ti < inc * _ai("DIPLOMATIC_ACTION_SUBSIDIES_MAX_RELATIVE_INCOME", 0.33):
					s += _ai("DIPLOMATIC_ACTION_SUBSIDIES_RELATIVE_INCOME_FACTOR", 30.0)
				if rivals and war:
					for e in war.enemies_of(t):
						if rivals.is_rival(tag, e):
							s += _ai("DIPLOMATIC_ACTION_SUBSIDIES_WAR_WITH_RIVAL_FACTOR", 30.0)
							break
				s += minf(diplo.opinion(tag, t), _ai("DIPLOMATIC_ACTION_SUBSIDIES_RELATIONS_MAX", 100.0)) \
						* _ai("DIPLOMATIC_ACTION_SUBSIDIES_RELATIONS_FACTOR", 0.3)
				var amt := maxf(_ai("DIPLOMATIC_ACTION_SUBSIDIES_MIN_VALUE", 0.5), inc * 0.1)
				if _rand(s) >= propose and ed.why_not_subsidize(tag, t, amt) == "":
					ed.subsidize(tag, t, amt, int(_ai("SUBSIDY_YEARS", 20.0)))
					break
	# influenciar nação (grande potência): aliado ou quem faz fronteira com um rival nosso (INFLUENCE_NATION_*)
	if gp and gp.is_great(tag) and diplo.economy:
		var inc2: float = float(diplo.economy.income(tag).get("total", 0.0))
		for t in cands:
			if gp.why_not_action("influence_nation", tag, t) != "":
				continue
			if gp.influence_cost(t) > inc2 * _ai("DIPLOMATIC_ACTION_INFLUENCE_NATION_MONTHLY_INCOME", 6.0):
				continue
			var s := 0.0
			var ally: bool = t in diplomacy.allies(tag)
			var anti := false
			if rivals:
				for r in rivals.of(tag):
					if cbs._neighbors(t).has(r):
						anti = true
						break
			if not ally and not anti:
				continue
			s = _ai("DIPLOMATIC_ACTION_INFLUENCE_NATION_BASE_FACTOR", 20.0) \
					+ (_ai("DIPLOMATIC_ACTION_INFLUENCE_NATION_ALLY_FACTOR", 30.0) if ally else 0.0) \
					+ (_ai("DIPLOMATIC_ACTION_INFLUENCE_NATION_ANTI_RIVAL_FACTOR", 30.0) if anti else 0.0)
			if _rand(s) >= propose:
				gp.influence(tag, t)
				break
