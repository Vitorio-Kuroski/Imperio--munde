class_name Papacy
extends RefCounted
## Papado (wiki Papacy e Christian denominations#Catholic; bloco `papacy` da religião católica em
## common/religions, NReligion do defines.lua). Feito em passos — 1 influência papal, cardeais, controlador
## e ações com influência (ESTE); 2 tesouro da cúria, bulas de ouro, excomunhão e cruzada; 3 a tela
## papacy.gui; 4 desejo de reforma e Concílio de Trento.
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

signal changed
signal notice(text: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var religion: Religion
var cbs: CasusBelli
var effects: Eu4Effects
var diplo: DiploActions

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
							_:
								if y[1] is Array:
									for z in y[1]:
										if z is Array and str(z[0]) == "cost":
											_actions.append([str(y[0]), y[1]])
											break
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
func effects_of(tag: String) -> Dictionary:
	return _static("curia_controller") if tag != "" and tag == controller else {}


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
	reform_desire += _d("REFORM_DESIRE_PER_YEAR", 0.002)
	_new_cardinal()
	changed.emit()


func _ai(tag: String) -> void:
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
