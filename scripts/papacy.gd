class_name Papacy
extends RefCounted
## Papado (wiki Papacy e Christian denominations#Catholic; bloco `papacy` da religião católica em
## common/religions, NReligion do defines.lua). Feito em passos — 1 influência papal, cardeais, controlador
## e ações com influência (FEITO); 2 tesouro da cúria, bulas de ouro, excomunhão e cruzada (FEITO); 3 a tela
## papacy.gui (FEITO); 4 desejo de reforma, Reforma e Concílio de Trento (FEITO).
## Passo 4 (wiki Christian denominations, Religion#Centers of reformation, Papacy#Council of Trent; NReligion):
##  - A Reforma vem dos eventos do EU4 ("major", que a IA também recebe por MTTH — Events): o 2001 com 100% de desejo de
##    reforma; os efeitos enable_religion (religião liberada; `enabled_rel`, ano em `religion_years`) e add_reform_center.
##  - Centros de reforma (`centers[pid]` = religião): no máximo MAX_CHRISTIAN_RELIGIOUS_CENTERS (3) por religião; cada um
##    converte uma província por vez do mesmo grupo religioso, de outra religião, sem religious_zeal_at_conv, a até
##    MAX_RELIGIOUS_CENTER_SPREAD_DISTANCE (150) px, a mais perto (APROXIMAÇÃO: o motor pesa autonomia e desenvolvimento
##    por RELIGIOUS_CONVERSION_*_WEIGHT); força = 2% básico + 5% (a wiki: "5% extra conversion strength") − 0,1% por
##    desenvolvimento (APROXIMAÇÃO), por mês; ao converter religious_zeal_at_conv por CONVERSION_ZEAL_DURATION dias e
##    on_province_religion_converted; param na era do absolutismo; somem se a província muda de religião.
##  - Concílio de Trento: enable_council (evento flavor_pap.7) abre, finish_council (flavor_pap.21) fecha. Posições
##    (`council_pos`): países com cardeal escolhem harsh/concilatory (uma vez — APROXIMAÇÃO: o EU4 deixa trocar com
##    governante novo), os outros ficam neutral; o modificador da posição (bloco harsh/neutral/concilatory do `papacy`)
##    vale enquanto o concílio está aberto. Concessões (`concessions`): o controlador escolhe um lado em cada uma das 4,
##    custo COUNCIL_BASE_COST (1000) + COUNCIL_CARDINAL_SPREAD (500) × (parte dos cardeais do outro lado − do mesmo),
##    do tesouro da cúria (APROXIMAÇÃO da fórmula); o modificador vale para todos da religião para sempre.
##  - Religião com papado: a que tem o bloco `papacy` (católica); `papal_tag` (PAP) é o Estado Papal.
##  - Cardeais (`cardinals[pid]`, o dono da província controla): no máximo MAX_CARDINALS (49) e
##    MAX_CARDINALS_PER_COUNTRY (7) por país; província da religião, de dono da religião, com desenvolvimento
##    ≥ MINIMUM_DEVELOPMENT_ALLOWED (10) e no continente da capital do Estado Papal. Em 1º de janeiro, com vaga,
##    um cardeal vai para uma das NUMBER_OF_POSSIBLE_CARDINALS (10) províncias de maior valor = desenvolvimento ×
##    (1 + desenvolvimento do dono ÷ COUNTRY_DEVELOPMENT_DIVIDER 200) × unidade religiosa ÷ (1 + cardeais do dono ÷ 2),
##    sorteada pelo valor. Perde-se o cardeal se o dono ou a província muda de religião; acima de 7 sobram os mais antigos.
##    1444: MIN_CARDINALS (7) pela mesma escolha (APROXIMAÇÃO: o motor os põe ao começar).
##  - Influência papal (`influence`, 0–MAX_PAPAL_INFLUENCE 200; não para o Estado Papal): por ano
##    (YEARLY_PAPAL_INFLUENCE_CATHOLIC 0,5 + YEARLY_PAPAL_INFLUENCE_PER_CARDINAL 0,5 × cardeais + modificador
##    papal_influence) × (1 + opinião do Estado Papal ÷ 200), somada por mês; converter uma província dá o
##    desenvolvimento dela (Religion).
##  - Investir (`why_not_invest`/`invest`): com ≥ 1 cardeal, custa election_cost (5) + 0,5 × o já investido e dá
##    INVEST_PAPAL_INFLUENCE (10). O Estado Papal ganha YEARLY_POPE_INVESTED_INFLUENCE_PER_CARDINAL (0,1) por
##    cardeal existente por ano, com base de 10.
##  - Eleição (`elect`): quando o papa (governante do Estado Papal) morre; chance = investido ÷ total entre os
##    que têm ≥ 10; o investido volta a 0. O controlador ganha o modificador estático curia_controller.
##    APROXIMAÇÃO: em 1444 o controlador é o Estado Papal (o motor não guarda nos arquivos).
##  - Ações com influência (`actions`, os blocos com `cost` do `papacy`: potential/allow/effect/ai_will_do pelos
##    scripts): `why_not_action`/`act`.
##  - IA (uma vez por ano no seu mês; APROXIMAÇÃO das prioridades do motor): investe com cardeal e influência
##    ≥ o custo + 50, e usa a ação de maior ai_will_do que pode pagar guardando 50.
## Passo 2 (wiki Papacy#Curia treasury/#Golden bulls/#Papal actions, NReligion e NDiplomacy):
##  - Tesouro da cúria (`curia_treasury`): por mês cada país da religião (menos o Estado Papal) dá o dízimo =
##    renda mensal × max(PAPAL_TITHE_MINIMUM_DIVISION_OF_LAND 0,1, terras do clero) × PAPAL_TITHE_PERCENTAGE
##    (0,1) × (1 + curia_treasury_contribution), sem sair do tesouro dele (APROXIMAÇÃO: a wiki não diz que é
##    despesa). Interações (custo × (1 + curia_powers_cost)): comprar indulgência (`buy_indulgence`, CURIA_*:
##    BUY_INDULGENCE_COST 0,5 ano de renda, ×2 excomungado, metade ao tesouro, bought_indulgence por
##    BUY_INDULGENCE_DURATION 5 anos, opinião bought_indulgence do Estado Papal, acaba com a excomunhão); do
##    Estado Papal: concílio ecumênico (CALL_ECUMENICAL_COUNCIL_COST 0,5 ano de renda, 25% ao tesouro, +10
##    investido), cardeal leal (APPOINT_CARDINAL_MINIMUM_COST 25 + _TOTAL_FACTOR 2 × cardeais + _COUNTRY_FACTOR 20
##    × os dele, +APPOINT_CARDINAL_CORRUPTION 0,5) e investigar heresia (500 do tesouro, controlador, −5% de
##    desejo de reforma, que passa a subir 50% mais rápido — wiki).
##  - Bulas de ouro (common/golden_bulls): o controlador escolhe uma cujo trigger vale, PICK_GOLDEN_BULL_COST
##    (400) do tesouro; o `modifier` vale para todos da religião até o papa morrer; on_golden_bull_enacted.
##  - Excomunhão (EXCOMMUNICATETITLE, controlador): alvo da religião, não o defensor da fé, com influência <
##    MIN_PAPAL_INFLUENCE_TO_PREVENT_EXCOMMUNICATION (50) e, se o Estado Papal existe, opinião dele negativa;
##    espera EXCOMMUNICATE_ACTION_MONTHS (36) entre usos; triggered modifier excommunication, opinião excommunicated
##    (−50; teocracias −200) dos países da religião, excommunicated_us do alvo; revogar dá lifted_excommunication.
##  - Cruzada (CALL_CRUSADETITLE, controlador): alvo de outro grupo religioso (CRUSADE_SAME_RELIGION), vizinho de
##    um país da religião (APROXIMAÇÃO de CRUSADE_TOO_DISTANT), fora das eras do absolutismo/revoluções sem a bula
##    crusades_after_age_limit (CRUSADES_ENDED); dura CRUSADE_TIMEOUT_YEARS (30); triggered modifier crusader;
##    condições crusade_target/is_crusade_target dão o cb_crusade.

signal changed
signal notice(text: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var religion: Religion
var cbs: CasusBelli
var effects: Eu4Effects
var diplo: DiploActions
var economy: Economy                # main.gd define (renda, tesouro)
var estates: Estates                # main.gd define (terras do clero no dízimo)
var army: Army                      # main.gd define (manutenção cheia do cruzado)
var war: War                        # main.gd define
var defender: DefenderOfFaith       # main.gd define (o defensor não é excomungado)

var curia_treasury := 0.0
var active_bull := ""               # bula de ouro em vigor até o papa morrer
var excommunicated := {}            # tag -> true
var excom_at := {}                  # controlador -> ano×12+mês da última excomunhão
var crusade_target := ""
var crusade_until := 0              # ano
var indulgence_until := {}          # tag -> ano×12+mês
var heresy_mult := 1.0              # investigar heresia: o desejo de reforma sobe 50% mais rápido
var appointed_at := {}              # Estado Papal -> ano do último cardeal leal
var _bulls := {}                    # id -> {modifier, trigger, mechanics, ai}
var enabled_rel := {}               # religião liberada por evento -> ano
var centers := {}                   # pid -> religião do centro de reforma
var center_work := {}               # pid do centro -> [pid alvo, progresso 0..1]
var council_active := false
var council_finished := false
var council_pos := {}               # tag -> "harsh" / "concilatory"
var concessions := {}               # concessão -> "harsh" / "concilatory"
var _positions := {}                # harsh/neutral/concilatory -> modificadores
var _concession_defs := {}          # concessão -> {harsh, concilatory}
var _concession_order := []
var _eff_cache := {}
var _eff_day := -1

var cardinals := {}                 # pid -> ano em que chegou
var influence := {}                 # tag -> influência papal
var invested := {}                  # tag -> influência investida
var controller := ""                # controlador da cúria
var reform_desire := 0.0            # desejo de reforma (passo 4 usa; já sobe por ano)

var rid := ""                       # religião com papado
var papal_tag := ""
var election_cost := 5.0
var _actions := []                  # [[id, bloco]]
var _statics := {}


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NReligion", k, def))


func setup(m: MapView, c: GameClock, pw: MonarchPower, r: Religion, cb: CasusBelli, ef: Eu4Effects) -> void:
	map = m
	clock = c
	power = pw
	religion = r
	cbs = cb
	effects = ef
	for gv in Eu4Data.merged("common/religions").values():
		if not (gv is Array):
			continue
		for rv in gv:
			if not (rv is Array and rv[1] is Array):
				continue
			for x in rv[1]:
				if x is Array and str(x[0]) == "papacy" and x[1] is Array:
					rid = str(rv[0])
					for y in x[1]:
						match str(y[0]):
							"papal_tag":
								papal_tag = str(y[1])
							"election_cost":
								election_cost = float(y[1])
							"harsh", "neutral", "concilatory":
								_positions[str(y[0])] = WarExhaustion._nums(y[1])
							"concessions":
								for z in y[1]:
									if z[1] is Array:
										var cd := {}
										for w in z[1]:
											cd[str(w[0])] = WarExhaustion._nums(w[1])
										_concession_defs[str(z[0])] = cd
										_concession_order.append(str(z[0]))
							_:
								if y[1] is Array:
									for z in y[1]:
										if z is Array and str(z[0]) == "cost":
											_actions.append([str(y[0]), y[1]])
											break
	var gb := Eu4Data.merged("common/golden_bulls")
	for id in gb:
		var b := {"modifier": {}, "trigger": [], "mechanics": [], "ai": []}
		for kv in gb[id]:
			match str(kv[0]):
				"modifier":
					b["modifier"] = WarExhaustion._nums(kv[1])
				"trigger":
					b["trigger"] = kv[1]
				"mechanics":
					for x in kv[1]:
						b["mechanics"].append(str(x[1]) if str(x[0]) == "" else str(x[0]))
				"ai_will_do":
					b["ai"] = kv[1]
		_bulls[str(id)] = b
	clock.month_passed.connect(_on_month)
	clock.year_passed.connect(_on_year)


func enabled() -> bool:
	return rid != ""


func _static(name: String) -> Dictionary:
	if not _statics.has(name):
		_statics[name] = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(name, []))
	return _statics[name]


## Começo da partida: Estado Papal controlador e MIN_CARDINALS cardeais.
func start() -> void:
	if not enabled():
		return
	controller = papal_tag if map.owns_any(papal_tag) else ""
	for i in int(_d("MIN_CARDINALS", 7)):
		_new_cardinal(false)


func is_catholic(tag: String) -> bool:
	return religion != null and religion.state_religion(tag) == rid


func cardinals_of(tag: String) -> int:
	var n := 0
	for pid in cardinals:
		if map.provinces[int(pid)]["owner"] == tag:
			n += 1
	return n


func influence_of(tag: String) -> float:
	return float(influence.get(tag, 0.0))


func invested_of(tag: String) -> float:
	if tag == papal_tag:
		return maxf(10.0, float(invested.get(tag, 0.0)))
	return float(invested.get(tag, 0.0))


## Chance de ser o próximo controlador (investido ÷ total dos que têm ≥ 10).
func chance(tag: String) -> float:
	var tot := 0.0
	for t in _investors():
		tot += invested_of(t)
	return invested_of(tag) / tot if tot > 0.0 and tag in _investors() else 0.0


func _investors() -> Array:
	var out := []
	for t in invested.keys() + ([papal_tag] if map.owns_any(papal_tag) else []):
		if not (t in out) and map.owns_any(t) and is_catholic(t) and invested_of(t) >= _d("INVEST_PAPAL_INFLUENCE", 10.0):
			out.append(t)
	return out


func yearly_influence(tag: String) -> float:
	if not is_catholic(tag) or tag == papal_tag:
		return 0.0
	var s := _d("YEARLY_PAPAL_INFLUENCE_CATHOLIC", 0.5) + _d("YEARLY_PAPAL_INFLUENCE_PER_CARDINAL", 0.5) * cardinals_of(tag) \
			+ power.modifier(tag, "papal_influence")
	var op := 0.0
	if diplo and map.owns_any(papal_tag):
		op = diplo.opinion(papal_tag, tag)
	return s * (1.0 + op / 200.0)


func add_influence(tag: String, v: float) -> void:
	if tag == papal_tag or not is_catholic(tag):
		return
	influence[tag] = clampf(influence_of(tag) + v, 0.0, _d("MAX_PAPAL_INFLUENCE", 200.0))
	if tag == power.player:
		changed.emit()


# ------------------------------------------------------------------ efeitos
## Efeitos (fora do cache do MonarchPower): curia_controller, a bula em vigor (todos da religião), indulgência
## comprada e os triggered modifiers excommunication/crusader; em cache pelo dia.
func effects_of(tag: String) -> Dictionary:
	if tag == "" or not enabled():
		return {}
	var day := clock.year * 400 + clock.month * 32 + clock.day
	if _eff_day != day:
		_eff_day = day
		_eff_cache.clear()
	if _eff_cache.has(tag):
		return _eff_cache[tag]
	_eff_cache[tag] = {}
	var out := {}
	var add := func(d: Dictionary):
		for k in d:
			out[k] = float(out.get(k, 0.0)) + float(d[k])
	if tag == controller:
		add.call(_static("curia_controller"))
	if is_catholic(tag):
		if active_bull != "" and _bulls.has(active_bull):
			add.call(_bulls[active_bull]["modifier"])
		if int(indulgence_until.get(tag, 0)) > clock.year * 12 + clock.month:
			add.call(_static("bought_indulgence"))
		if council_active:
			add.call(_positions.get(council_pos.get(tag, "neutral"), {}))
		for c in concessions:
			add.call(_concession_defs.get(c, {}).get(concessions[c], {}))
		for tm in ["excommunication", "crusader"]:
			var t := _triggered(tm)
			if not t.is_empty() and cbs.check(t["potential"], tag, "") == true and cbs.check(t["trigger"], tag, "") == true:
				add.call(t["mods"])
	_eff_cache[tag] = out
	return out


var _tm := {}


func _triggered(name: String) -> Dictionary:
	if not _tm.has(name):
		var tree = Eu4Data.merged("common/triggered_modifiers").get(name, [])
		var t := {"potential": [], "trigger": [], "mods": {}}
		if tree is Array:
			for kv in tree:
				match str(kv[0]):
					"potential":
						t["potential"] = kv[1]
					"trigger":
						t["trigger"] = kv[1]
			t["mods"] = WarExhaustion._nums(tree)
		_tm[name] = t if tree is Array and not (tree as Array).is_empty() else {}
	return _tm[name]


func _invalidate_all() -> void:
	_eff_day = -1
	for t in map.countries:
		if is_catholic(t):
			power.invalidate(t)


# ------------------------------------------------------------------ tesouro da cúria
func powers_cost(tag: String) -> float:
	return maxf(0.0, 1.0 + power.modifier(tag, "curia_powers_cost"))


func tithe(tag: String) -> float:
	if not is_catholic(tag) or tag == papal_tag or economy == null:
		return 0.0
	var clergy := estates.land_of(tag, "estate_church") / 100.0 if estates else 0.0
	return maxf(0.0, float(economy.income(tag)["total"])) * maxf(_d("PAPAL_TITHE_MINIMUM_DIVISION_OF_LAND", 0.1), clergy) \
			* _d("PAPAL_TITHE_PERCENTAGE", 0.1) * maxf(0.0, 1.0 + power.modifier(tag, "curia_treasury_contribution"))


func _yearly_income(tag: String) -> float:
	return float(economy.income(tag)["total"]) * 12.0 if economy else 0.0


func indulgence_cost(tag: String) -> float:
	return _d("BUY_INDULGENCE_COST", 0.5) * _yearly_income(tag) * (_d("BUY_INDULGENCE_COST_EXCOMMUNICATE_MULTIPLIER", 2.0)
			if excommunicated.has(tag) else 1.0) * powers_cost(tag)


func why_not_indulgence(tag: String) -> String:
	if not is_catholic(tag) or tag == papal_tag:
		return "?"
	if int(indulgence_until.get(tag, 0)) > clock.year * 12 + clock.month:
		return Loc.clean(Loc.t("CURIA_BUY_INDULGENCE_ALREADY_BOUGHT", "Já compramos a indulgência."))
	if economy.money(tag) < indulgence_cost(tag):
		return Loc.clean(Loc.f("CURIA_BUY_INDULGENCE_NOT_ENOUGH_MONEY", {"COST": str(roundi(indulgence_cost(tag))),
				"AVAILABLE": str(roundi(economy.money(tag)))}, "Precisamos de %d ducados." % roundi(indulgence_cost(tag))))
	return ""


func buy_indulgence(tag: String) -> bool:
	if why_not_indulgence(tag) != "":
		return false
	var c := indulgence_cost(tag)
	economy.treasury[tag] = economy.money(tag) - c
	curia_treasury += c * _d("BUY_INDULGENCE_TREASURY_CONTRIBUTION", 0.5)
	indulgence_until[tag] = clock.year * 12 + clock.month + int(_d("BUY_INDULGENCE_DURATION", 5)) * 12
	if diplo and map.owns_any(papal_tag):
		diplo._add_timed(papal_tag, tag, "bought_indulgence")
	if excommunicated.erase(tag):
		pass
	_invalidate_all()
	changed.emit()
	return true


func council_cost(tag: String) -> float:
	return _d("CALL_ECUMENICAL_COUNCIL_COST", 0.5) * _yearly_income(tag) * powers_cost(tag)


func why_not_council(tag: String) -> String:
	if tag != papal_tag:
		return "?"
	if economy.money(tag) < council_cost(tag):
		return Loc.clean(Loc.f("CURIA_CALL_ECUMENICAL_COUNCIL_NOT_ENOUGH_MONEY", {"COST": str(roundi(council_cost(tag))),
				"AVAILABLE": str(roundi(economy.money(tag)))}, "Precisamos de %d ducados." % roundi(council_cost(tag))))
	return ""


func call_council(tag: String) -> bool:
	if why_not_council(tag) != "":
		return false
	var c := council_cost(tag)
	economy.treasury[tag] = economy.money(tag) - c
	curia_treasury += c * _d("CALL_ECUMENICAL_COUNCIL_TREASURY_CONTRIBUTION", 0.25)
	invested[tag] = float(invested.get(tag, 0.0)) + _d("INVEST_PAPAL_INFLUENCE", 10.0)
	changed.emit()
	return true


func appoint_cost(tag: String) -> float:
	return maxf(_d("APPOINT_CARDINAL_MINIMUM_COST", 25.0), _d("APPOINT_CARDINAL_MINIMUM_COST", 25.0)
			+ _d("APPOINT_CARDINAL_TOTAL_FACTOR", 2) * cardinals.size() + _d("APPOINT_CARDINAL_COUNTRY_FACTOR", 20) * cardinals_of(tag)) \
			* powers_cost(tag)


func _appoint_pid(tag: String) -> int:
	for p in map.provinces_of(tag):
		if not cardinals.has(int(p["id"])) and _eligible(p):
			return int(p["id"])
	return -1


func why_not_appoint(tag: String) -> String:
	if tag != papal_tag:
		return "?"
	if cardinals.size() >= int(_d("MAX_CARDINALS", 49)) or cardinals_of(tag) >= int(_d("MAX_CARDINALS_PER_COUNTRY", 7)) \
			or _appoint_pid(tag) < 0:
		return Loc.s("Sem vaga para outro cardeal.", "No room for another cardinal.")
	# APROXIMAÇÃO: APPOINT_CARDINAL_COOLDOWN (4) em anos
	if clock.year - int(appointed_at.get(tag, -100)) < int(_d("APPOINT_CARDINAL_COOLDOWN", 4)):
		return Loc.s("Espere alguns anos.", "Wait a few years.")
	if economy.money(tag) < appoint_cost(tag):
		return Loc.s("Precisa de %d ducados.", "Needs %d ducats.") % roundi(appoint_cost(tag))
	return ""


func appoint_cardinal(tag: String) -> bool:
	if why_not_appoint(tag) != "":
		return false
	economy.treasury[tag] = economy.money(tag) - appoint_cost(tag)
	cardinals[_appoint_pid(tag)] = clock.year
	appointed_at[tag] = clock.year
	if effects:
		effects.run([["add_corruption", str(_d("APPOINT_CARDINAL_CORRUPTION", 0.5))]], tag)
	changed.emit()
	return true


const HERESY_COST := 500.0          # wiki Papacy (Investigate Heresy; o valor não está no defines)


func why_not_heresy(tag: String) -> String:
	if tag != papal_tag or tag != controller:
		return Loc.clean(Loc.t("CURIA_TREASURY_NOT_CURIA_CONTROLLER", "Só o controlador da cúria usa o tesouro."))
	if curia_treasury < HERESY_COST * powers_cost(tag):
		return Loc.s("O tesouro da cúria precisa de %d ducados.", "The Curia treasury needs %d ducats.") % roundi(HERESY_COST * powers_cost(tag))
	return ""


func investigate_heresy(tag: String) -> bool:
	if why_not_heresy(tag) != "":
		return false
	curia_treasury -= HERESY_COST * powers_cost(tag)
	reform_desire = maxf(0.0, reform_desire - 0.05)
	heresy_mult *= 1.5
	changed.emit()
	return true


# ------------------------------------------------------------------ bulas de ouro
func bulls() -> Dictionary:
	return _bulls


func bull_cost(tag: String) -> float:
	return _d("PICK_GOLDEN_BULL_COST", 400) * powers_cost(tag)


func why_not_bull(tag: String, id: String) -> String:
	if tag != controller:
		return Loc.clean(Loc.t("CURIA_TREASURY_NOT_CURIA_CONTROLLER", "Só o controlador da cúria usa o tesouro."))
	if active_bull != "":
		return Loc.s("Já há uma bula em vigor até o papa morrer.", "A bull is already in force until the Pope dies.")
	if not _bulls.has(id) or cbs.check(_bulls[id]["trigger"], tag, "") != true:
		return Loc.s("As condições não valem.", "The conditions are not met.")
	if curia_treasury < bull_cost(tag):
		return Loc.s("O tesouro da cúria precisa de %d ducados.", "The Curia treasury needs %d ducats.") % roundi(bull_cost(tag))
	return ""


func pick_bull(tag: String, id: String) -> bool:
	if why_not_bull(tag, id) != "":
		return false
	curia_treasury -= bull_cost(tag)
	active_bull = id
	_invalidate_all()
	if effects and effects.events:
		effects.events.on_action("on_golden_bull_enacted", tag)
	if power.player != "" and is_catholic(power.player):
		notice.emit(Loc.clean(Loc.f("GOLDEN_BULL_PICKED_LOG", {"BULL": Loc.t(id, id)}, "Bula escolhida: %s" % id)))
	changed.emit()
	return true


func crusades_allowed() -> bool:
	var age := cbs._current_age()
	if age != "age_of_absolutism" and age != "age_of_revolutions":
		return true
	return active_bull != "" and "crusades_after_age_limit" in _bulls[active_bull]["mechanics"]


# ------------------------------------------------------------------ excomunhão e cruzada
func is_excommunicated(tag: String) -> bool:
	return excommunicated.has(tag)


func why_not_excommunicate(actor: String, target: String) -> String:
	if actor != controller:
		return Loc.s("Só o controlador da cúria.", "Only the Curia controller.")
	if actor == target or not is_catholic(target):
		return "?"
	if excommunicated.has(target):
		return Loc.s("Já está excomungado.", "Already excommunicated.")
	if defender and defender.is_defender(target):
		return Loc.s("Não se excomunga o Defensor da Fé.", "The Defender of the Faith cannot be excommunicated.")
	if influence_of(target) >= _d("MIN_PAPAL_INFLUENCE_TO_PREVENT_EXCOMMUNICATION", 50.0):
		return Loc.s("Tem influência papal demais.", "Has too much papal influence.")
	if diplo and map.owns_any(papal_tag) and target != papal_tag and diplo.opinion(papal_tag, target) >= 0.0:
		return Loc.s("O Estado Papal não tem opinião negativa dele.", "The Papal State does not dislike them.")
	var left := int(excom_at.get(actor, -1000)) + int(Eu4Data.define("NDiplomacy", "EXCOMMUNICATE_ACTION_MONTHS", 36)) \
			- (clock.year * 12 + clock.month)
	if left > 0:
		return Loc.s("Espere %d meses.", "Wait %d months.") % left
	return ""


func excommunicate(actor: String, target: String) -> bool:
	if why_not_excommunicate(actor, target) != "":
		return false
	excommunicated[target] = true
	excom_at[actor] = clock.year * 12 + clock.month
	if diplo:
		diplo._add_timed(target, actor, "excommunicated_us")
	_invalidate_all()
	changed.emit()
	return true


func lift_excommunication(actor: String, target: String) -> bool:
	if actor != controller or not excommunicated.has(target):
		return false
	excommunicated.erase(target)
	if diplo:
		diplo._add_timed(target, actor, "lifted_excommunication")
	_invalidate_all()
	changed.emit()
	return true


func why_not_crusade(actor: String, target: String) -> String:
	if actor != controller:
		return Loc.s("Só o controlador da cúria.", "Only the Curia controller.")
	if crusade_target != "":
		return Loc.s("Já há uma cruzada.", "A crusade is already called.")
	if not crusades_allowed():
		return Loc.clean(Loc.t("CRUSADES_ENDED", "As cruzadas acabaram."))
	var tr := religion.state_religion(target)
	if map.religions.get(tr, {}).get("group", "") == map.religions.get(rid, {}).get("group", "?"):
		return Loc.clean(Loc.t("CRUSADE_SAME_RELIGION", "Não contra cristãos."))
	var near := false
	if cbs:
		for n in cbs._neighbors(target):
			if is_catholic(n):
				near = true
				break
	if not near:
		return Loc.clean(Loc.t("CRUSADE_TOO_DISTANT", "Longe demais."))
	return ""


func call_crusade(actor: String, target: String) -> bool:
	if why_not_crusade(actor, target) != "":
		return false
	crusade_target = target
	crusade_until = clock.year + int(Eu4Data.define("NDiplomacy", "CRUSADE_TIMEOUT_YEARS", 30))
	if power.player != "":
		notice.emit(Loc.clean(Loc.f("CRUSADEONUS_LOG" if target == power.player else "CRUSADEONOTHER_LOG",
				{"ACTOR": map.country_name(actor), "RECIPIENT": map.country_name(target)}, "Cruzada contra %s." % map.country_name(target))))
	_invalidate_all()
	changed.emit()
	return true



func effect(tag: String, key: String) -> float:
	return float(effects_of(tag).get(key, 0.0))


# ------------------------------------------------------------------ investir
func invest_cost(tag: String) -> float:
	return election_cost + 0.5 * float(invested.get(tag, 0.0))


func why_not_invest(tag: String) -> String:
	if not is_catholic(tag) or tag == papal_tag:
		return "?"
	if cardinals_of(tag) < 1:
		return Loc.s("Precisa de ao menos 1 cardeal.", "Needs at least 1 cardinal.")
	if influence_of(tag) < invest_cost(tag):
		return Loc.s("Precisa de %d de influência papal.", "Needs %d papal influence.") % ceili(invest_cost(tag))
	return ""


func invest(tag: String) -> bool:
	if why_not_invest(tag) != "":
		return false
	influence[tag] = influence_of(tag) - invest_cost(tag)
	invested[tag] = float(invested.get(tag, 0.0)) + _d("INVEST_PAPAL_INFLUENCE", 10.0)
	changed.emit()
	return true


# ------------------------------------------------------------------ eleição
## O papa morreu (Succession.action on_monarch_death do Estado Papal).
func on_ruler_died(tag: String) -> void:
	if tag == papal_tag and enabled():
		elect()


func elect() -> void:
	var cands := _investors()
	var tot := 0.0
	for t in cands:
		tot += invested_of(t)
	if tot <= 0.0:
		return
	var r := randf() * tot
	var win := str(cands.back())
	for t in cands:
		r -= invested_of(t)
		if r <= 0.0:
			win = t
			break
	var old := controller
	controller = win
	invested.clear()
	active_bull = ""                   # a bula vale até o papa morrer
	_invalidate_all()
	for t in [old, win]:
		if t != "":
			power.invalidate(t)
	if power.player != "" and is_catholic(power.player):
		notice.emit(Loc.clean(Loc.t("CURIACONTROLLER_LOG", "Somos o novo controlador papal.")) if win == power.player
				else Loc.clean(Loc.f("CURIACONTROLLEROTHER_LOG", {"CONTROLLER": map.country_name(win)}, "%s é o novo controlador papal." % map.country_name(win))))
	changed.emit()


# ------------------------------------------------------------------ cardeais
func _papal_continent() -> String:
	var cap := int(map.countries.get(papal_tag, {}).get("capital", -1))
	return str(map.provinces[cap].get("continent", "")) if cap >= 0 and cap < map.provinces.size() else ""


func _eligible(p: Dictionary) -> bool:
	var o := str(p.get("owner", ""))
	return o != "" and not p["sea"] and str(p.get("religion", "")) == rid and is_catholic(o) \
			and float(p["development"]) >= _d("MINIMUM_DEVELOPMENT_ALLOWED", 10.0)


## Um cardeal novo (sorteio entre as NUMBER_OF_POSSIBLE_CARDINALS de maior valor).
func _new_cardinal(news := true) -> void:
	if cardinals.size() >= int(_d("MAX_CARDINALS", 49)):
		return
	var cont := _papal_continent()
	var per := int(_d("MAX_CARDINALS_PER_COUNTRY", 7))
	var counts := {}
	for pid in cardinals:
		var o: String = map.provinces[int(pid)]["owner"]
		counts[o] = int(counts.get(o, 0)) + 1
	var devs := {}
	var cand := []
	for p in map.provinces:
		var pid := int(p["id"])
		if cardinals.has(pid) or not _eligible(p) or (cont != "" and str(p.get("continent", "")) != cont):
			continue
		var o: String = p["owner"]
		if int(counts.get(o, 0)) >= per:
			continue
		if not devs.has(o):
			var dv := 0.0
			for q in map.provinces_of(o):
				dv += float(q["development"])
			devs[o] = dv
		var v := float(p["development"]) * (1.0 + float(devs[o]) / _d("COUNTRY_DEVELOPMENT_DIVIDER", 200.0)) \
				* religion.unity(o) / (1.0 + float(counts.get(o, 0)) / 2.0)
		cand.append([v, pid])
	if cand.is_empty():
		return
	cand.sort_custom(func(a, b): return a[0] > b[0])
	cand = cand.slice(0, int(_d("NUMBER_OF_POSSIBLE_CARDINALS", 10)))
	var tot := 0.0
	for c in cand:
		tot += float(c[0])
	var r := randf() * tot
	var pick := int(cand[0][1])
	for c in cand:
		r -= float(c[0])
		if r <= 0.0:
			pick = int(c[1])
			break
	cardinals[pick] = clock.year
	if news and map.provinces[pick]["owner"] == power.player:
		notice.emit(Loc.clean(Loc.f("CARDINAL_NAME", {"LOC": map.provinces[pick]["name"]}, "Cardeal de %s" % map.provinces[pick]["name"])))


## Perde os cardeais que deixaram de valer (religião) e os que passam de 7 por país (os mais novos saem).
func _check_cardinals() -> void:
	var per := int(_d("MAX_CARDINALS_PER_COUNTRY", 7))
	var by := {}
	for pid in cardinals.keys():
		var p: Dictionary = map.provinces[int(pid)]
		if str(p.get("religion", "")) != rid or not is_catholic(str(p.get("owner", ""))):
			cardinals.erase(pid)
			continue
		var o: String = p["owner"]
		if not by.has(o):
			by[o] = []
		by[o].append(pid)
	for o in by:
		var l: Array = by[o]
		if l.size() > per:
			l.sort_custom(func(a, b): return int(cardinals[a]) < int(cardinals[b]))
			for pid in l.slice(per):
				cardinals.erase(pid)


# ------------------------------------------------------------------ ações com influência
func actions() -> Array:
	return _actions


func _field(block: Array, k: String) -> Variant:
	for x in block:
		if x is Array and str(x[0]) == k:
			return x[1]
	return null


func action_cost(id: String) -> float:
	for a in _actions:
		if a[0] == id:
			return float(_field(a[1], "cost"))
	return 0.0


func visible(tag: String, id: String) -> bool:
	for a in _actions:
		if a[0] == id:
			var pot = _field(a[1], "potential")
			return is_catholic(tag) and (pot == null or cbs.check(pot, tag, "") == true)
	return false


func why_not_action(tag: String, id: String) -> String:
	if not visible(tag, id):
		return "?"
	for a in _actions:
		if a[0] == id:
			var al = _field(a[1], "allow")
			if al != null and cbs.check(al, tag, "") != true:
				return Loc.s("As condições não valem.", "The conditions are not met.")
			if influence_of(tag) < action_cost(id):
				return Loc.s("Precisa de %d de influência papal.", "Needs %d papal influence.") % int(action_cost(id))
	return ""


func act(tag: String, id: String) -> bool:
	if why_not_action(tag, id) != "":
		return false
	for a in _actions:
		if a[0] == id:
			influence[tag] = influence_of(tag) - action_cost(id)
			var ef = _field(a[1], "effect")
			if ef != null and effects:
				effects.run(ef, tag)
	power.invalidate(tag)
	changed.emit()
	return true


# ------------------------------------------------------------------ mês e ano
func _on_month() -> void:
	if not enabled():
		return
	_check_cardinals()
	_spread_centers()
	if crusade_target != "" and (clock.year >= crusade_until or not map.owns_any(crusade_target)):
		crusade_target = ""
		_invalidate_all()
	for t in excommunicated.keys():
		if not map.owns_any(t) or not is_catholic(t):
			excommunicated.erase(t)
	if economy:
		for t in map.countries:
			if is_catholic(t) and map.owns_any(t):
				curia_treasury += tithe(t)
	if controller != "" and (not map.owns_any(controller) or not is_catholic(controller)):
		power.invalidate(controller)
		controller = ""
	clock.each(map.countries.keys(), func(t):
		if is_catholic(t) and map.owns_any(t):
			if t != papal_tag:
				add_influence(t, yearly_influence(t) / 12.0)
			elif t == papal_tag:
				invested[t] = float(invested.get(t, 0.0)) + _d("YEARLY_POPE_INVESTED_INFLUENCE_PER_CARDINAL", 0.1) * cardinals.size() / 12.0
			if t != power.player and absi(hash(t + "pap")) % 12 + 1 == clock.month:
				_ai(t))
	if controller == "" and map.owns_any(papal_tag):
		controller = papal_tag


func _on_year() -> void:
	if not enabled():
		return
	reform_desire = minf(1.0, reform_desire + _d("REFORM_DESIRE_PER_YEAR", 0.002) * heresy_mult)
	_new_cardinal()
	changed.emit()


func _ai(tag: String) -> void:
	_ai_council(tag)
	if tag == papal_tag:
		return
	if why_not_invest(tag) == "" and influence_of(tag) >= invest_cost(tag) + 50.0:
		invest(tag)
	var best := ""
	var bw := 0.0
	for a in _actions:
		var id: String = a[0]
		if why_not_action(tag, id) != "" or influence_of(tag) < action_cost(id) + 50.0:
			continue
		var w := _ai_weight(tag, a[1])
		if w > bw:
			bw = w
			best = id
	if best != "":
		act(tag, best)
	# controlador da IA: escolhe a bula de maior ai_will_do que pode pagar
	if tag == controller and active_bull == "":
		var bb := ""
		var bwb := -1.0
		for id in _bulls:
			if why_not_bull(tag, id) == "":
				var w2 := _ai_weight(tag, [["ai_will_do", _bulls[id]["ai"]]])
				if w2 > bwb:
					bwb = w2
					bb = id
		if bb != "":
			pick_bull(tag, bb)


func _ai_weight(tag: String, block: Array) -> float:
	var ai = _field(block, "ai_will_do")
	if not (ai is Array):
		return 0.0
	var f := 0.0
	for kv in ai:
		if kv[0] == "factor":
			f = float(kv[1])
	for kv in ai:
		if kv[0] == "modifier" and kv[1] is Array:
			var mf := 1.0
			var cond := []
			for x in kv[1]:
				if x[0] == "factor":
					mf = float(x[1])
				else:
					cond.append(x)
			if cbs.check(cond, tag, "") == true:
				f *= mf
	return f


# ------------------------------------------------------------------ Reforma e centros de reforma
func enable_religion(r: String) -> void:
	if not enabled_rel.has(r):
		enabled_rel[r] = clock.year
		changed.emit()


func religion_years(r: String) -> int:
	return clock.year - int(enabled_rel[r]) if enabled_rel.has(r) else -1


func add_center(pid: int, r: String) -> void:
	var n := 0
	for c in centers:
		if centers[c] == r:
			n += 1
	if n >= int(_d("MAX_CHRISTIAN_RELIGIOUS_CENTERS", 3)) or centers.has(pid):
		return
	centers[pid] = r
	changed.emit()


func _spread_centers() -> void:
	if centers.is_empty():
		return
	var age := cbs._current_age()
	if age == "age_of_absolutism" or age == "age_of_revolutions":
		return
	for c in centers.keys():
		var r: String = centers[c]
		if str(map.provinces[int(c)].get("religion", "")) != r:      # o centro foi convertido: some
			centers.erase(c)
			center_work.erase(c)
			continue
		var w: Array = center_work.get(c, [-1, 0.0])
		if w[0] < 0 or not _center_can(int(w[0]), r):
			w = [_center_pick(int(c), r), 0.0]
		if int(w[0]) < 0:
			center_work.erase(c)
			continue
		var p: Dictionary = map.provinces[int(w[0])]
		var st := 0.02 + 0.05 - float(p["development"]) * 0.001 + map.building_mod(p, "local_missionary_strength")
		w[1] = float(w[1]) + maxf(0.0, st)
		if float(w[1]) >= 1.0:
			map.set_religion_of(int(w[0]), r)
			if effects:
				effects.run_province([["add_province_modifier", [["name", "religious_zeal_at_conv"],
						["duration", int(_d("CONVERSION_ZEAL_DURATION", 10950))]]]], int(w[0]), str(p["owner"]))
				if effects.events and str(p["owner"]) != "":
					effects.events.on_action("on_province_religion_converted", str(p["owner"]), int(w[0]))
			w = [-1, 0.0]
		center_work[c] = w


func _center_can(pid: int, r: String) -> bool:
	var p: Dictionary = map.provinces[pid]
	var pr := str(p.get("religion", ""))
	return not p["sea"] and pr != r and pr != "" and map.religions.get(pr, {}).get("group", "") == map.religions.get(r, {}).get("group", "?") \
			and not ("religious_zeal_at_conv" in p.get("modifiers", []))


func _center_pick(c: int, r: String) -> int:
	var best := -1
	var bd := float(_d("MAX_RELIGIOUS_CENTER_SPREAD_DISTANCE", 150.0))
	var cc := map.province_center(c)
	for p in map.provinces:
		var pid := int(p["id"])
		if not _center_can(pid, r):
			continue
		var d := map.wrap_distance(cc, map.province_center(pid))
		if d <= bd:
			bd = d
			best = pid
	return best


# ------------------------------------------------------------------ Concílio de Trento
func has_cardinal_country(tag: String) -> bool:
	return cardinals_of(tag) > 0


func why_not_position(tag: String, side: String) -> String:
	if not council_active:
		return Loc.s("O Concílio de Trento não está aberto.", "The Council of Trent is not in session.")
	if not is_catholic(tag) or not has_cardinal_country(tag):
		return Loc.s("Só países com cardeal escolhem uma posição.", "Only countries with a cardinal pick a position.")
	if council_pos.has(tag):
		return Loc.s("Já escolhemos a posição.", "We already picked a position.")
	if not (side in ["harsh", "concilatory"]):
		return "?"
	return ""


func set_position(tag: String, side: String) -> bool:
	if why_not_position(tag, side) != "":
		return false
	council_pos[tag] = side
	_invalidate_all()
	changed.emit()
	return true


## Cardeais de cada lado (os do país vão com a posição dele).
func side_cardinals(side: String) -> int:
	var n := 0
	for pid in cardinals:
		if council_pos.get(map.provinces[int(pid)]["owner"], "neutral") == side:
			n += 1
	return n


func concession_cost(side: String) -> float:
	var other := "concilatory" if side == "harsh" else "harsh"
	var tot := maxf(1.0, float(cardinals.size()))
	var c := _d("COUNCIL_BASE_COST", 1000.0) + _d("COUNCIL_CARDINAL_SPREAD", 500.0) * (side_cardinals(other) - side_cardinals(side)) / tot
	return clampf(c, 500.0, 2000.0) * powers_cost(controller)


func concession_order() -> Array:
	return _concession_order


func concession_mods(c: String, side: String) -> Dictionary:
	return _concession_defs.get(c, {}).get(side, {})


func why_not_concession(tag: String, c: String, side: String) -> String:
	if not council_active:
		return Loc.s("O Concílio de Trento não está aberto.", "The Council of Trent is not in session.")
	if tag != controller:
		return Loc.s("Só o controlador da cúria.", "Only the Curia controller.")
	if concessions.has(c):
		return Loc.s("Esta concessão já foi decidida.", "This concession was already decided.")
	if curia_treasury < concession_cost(side):
		return Loc.s("O tesouro da cúria precisa de %d ducados.", "The Curia treasury needs %d ducats.") % roundi(concession_cost(side))
	return ""


func pick_concession(tag: String, c: String, side: String) -> bool:
	if why_not_concession(tag, c, side) != "":
		return false
	curia_treasury -= concession_cost(side)
	concessions[c] = side
	_invalidate_all()
	changed.emit()
	return true


func enable_council() -> void:
	if council_active or council_finished:
		return
	council_active = true
	_invalidate_all()
	changed.emit()


func finish_council() -> void:
	if not council_active:
		return
	council_active = false
	council_finished = true
	_invalidate_all()
	changed.emit()


## IA no concílio: escolhe a posição pelo grupo religioso dos vizinhos (com hereges perto, harsh — APROXIMAÇÃO) e o
## controlador decide as concessões do lado com mais cardeais quando o tesouro paga.
func _ai_council(tag: String) -> void:
	if not council_active:
		return
	if why_not_position(tag, "harsh") == "":
		var heretic := false
		for n in cbs._neighbors(tag):
			if religion.state_religion(n) != rid and map.religions.get(religion.state_religion(n), {}).get("group", "") \
					== map.religions.get(rid, {}).get("group", "?"):
				heretic = true
				break
		set_position(tag, "harsh" if heretic else "concilatory")
	if tag == controller:
		var side := "harsh" if side_cardinals("harsh") >= side_cardinals("concilatory") else "concilatory"
		for c in _concession_order:
			if why_not_concession(tag, c, side) == "":
				pick_concession(tag, c, side)
				break
