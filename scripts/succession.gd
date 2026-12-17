class_name Succession
extends RefCounted
## Morte do governante e do herdeiro, sucessão e nascimento de herdeiros (constantes do NCountry):
##  - Cada país é visto uma vez por ano, num mês fixo (APROXIMAÇÃO de desempenho; o EU4 sorteia por dia).
##  - Chance anual de morte = MONARCH_DEATH (4%) × fator da idade (HEIR_DEATH (1%) para o herdeiro),
##    fator = max(MONARCH_DEATH_MIN_CHANCE_MODIFIER (0,1), ((idade − 20) ÷ 20)²) (APROXIMAÇÃO: a curva
##    da idade é do motor).
##  - Sucessão: o herdeiro assume; abaixo de AGE_OF_ADULTHOOD (15) há regência até lá
##    (`Eu4DiplomacyTab._regency`). Sem herdeiro, um governante novo (nome de monarch_names,
##    habilidades MONARCH_MIN_SKILL–MONARCH_MAX_SKILL, mesma dinastia nas monarquias) e
##    −MONARCH_DEATH_STABILITY_PENALTY (1) de estabilidade (−MONARCH_DEATH_LEADER_STABILITY_PENALTY
##    se ele era general, que morre com ele). O governante-general passa a ser o herdeiro-general.
##  - Herdeiro: monarquias (e tribos) sem herdeiro ganham um com chance 1 ÷ BASE_HEIR_BIRTH (120) por
##    mês (sorteado por ano: 1 − (1 − 1/120)¹²), idade NEW_HEIR_AGE_MIN_FACTOR + 0…NEW_HEIR_AGE_RANDOM_FACTOR anos (APROXIMAÇÃO).
##  - União pessoal: os sócios menores recebem o novo governante e herdeiro do maior.
##  - Eleições: repúblicas com mandato (`term_years`: `duration` da última reforma do país — ou da básica
##    — que o define, senão NORMAL_ELECTION_CYCLE (4); 0 = vitalício) elegem um governante novo quando o
##    mandato acaba (`next_election`) e quando o governante morre (on_death_election; sem perda de
##    estabilidade). O primeiro mandato conta da posse no history/countries (`_accession`), avançando de
##    mandato em mandato até depois do início (APROXIMAÇÃO). O evento de eleição do EU4 (700, com a escolha
##    do candidato e a reeleição) fica em events/, que a instalação de teste não tem: o eleito tem
##    habilidades sorteadas (APROXIMAÇÃO).
##  - Abdicar (`why_not_abdicate`/`abdicate`, ABDICATE_* do NCountry): monarquia, com herdeiro adulto
##    (AGE_OF_ADULTHOOD), legitimidade ≥ ABDICATE_LEGITIMACY_THRESHOLD (50), governante com
##    ABDICATE_AGE_THRESHOLD (60) anos ou ABDICATE_RULING_LENGTH_THRESHOLD (20) de reinado (`reign_start`),
##    fora de guerra e não sendo sócio menor; ABDICATE_LEGITIMACY_HIT (−20; o desconto pela força da
##    pretensão do herdeiro não existe) e ABDICATE_PRESTIGE_HIT (−50).
##  - Deserdar (`why_not_disinherit`/`disinherit`): monarquia, com herdeiro, sem regência, prestígio ≥
##    DISINHERIT_PRESTIGE_THRESHOLD (0), não sendo sócio menor; DISINHERIT_PRESTIGE_HIT (−50).
## Consortes, pretensão do herdeiro e pretendentes ainda não existem.

signal changed(tag: String)
signal notice(text: String)
## Acontecimento do common/on_actions do EU4 (on_monarch_death, on_new_monarch, on_new_heir, on_new_consort,
## on_regent, on_extended_regency): main.gd liga a `Events.on_action`, que dispara os eventos ligados a ele.
signal action(name: String, tag: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var stability: Stability
var leaders: Leaders
var diplomacy: Diplomacy
var legitimacy: Legitimacy        # main.gd define (abdicar)
var prestige: Prestige
var war: War
var unions: Unions                 # main.gd define (uniões pessoais, dinastias e heranças)
var regency_until := {}           # tag -> AAAAMMDD (regência estendida)
var reign_start := {}              # tag -> AAAAMMDD da posse do governante atual
var _rng := RandomNumberGenerator.new()
var next_election := {}            # tag -> AAAAMMDD do fim do mandato (só repúblicas com mandato)
var consort := {}                  # tag -> {name, dynasty, birth_date, adm, dip, mil, country_of_origin}
var regent := {}                   # tag -> consorte regente (herdeiro menor subiu com consorte vivo)


func setup(m: MapView, c: GameClock, pw: MonarchPower, st: Stability, ld: Leaders, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	stability = st
	leaders = ld
	diplomacy = d
	_rng.seed = 14441111
	clock.month_passed.connect(_on_month)
	for tag in map.countries:
		_schedule(tag, true)
		var a := _accession(tag)
		if a > 0:
			reign_start[tag] = a
		_load_heir_claim(tag)
		var q := _history_consort(tag, a)
		if not q.is_empty():
			consort[tag] = q
	for tag in consort.keys():              # sócios menores de união pessoal: o consorte do maior
		_copy_consort(tag)


var _defs := {}


func _d(k: String, def: float) -> float:
	if not _defs.has(k):
		_defs[k] = float(Eu4Data.define("NCountry", k, def))
	return _defs[k]


static func age_of(person: Dictionary, year: int) -> int:
	var b := str(person.get("birth_date", "")).split(".")
	return year - int(b[0]) if b.size() == 3 and b[0].is_valid_int() else 30


func _death_chance(age: int, base: float) -> float:
	var f := maxf(_d("MONARCH_DEATH_MIN_CHANCE_MODIFIER", 0.1), pow((float(age) - 20.0) / 20.0, 2.0) if age > 20 else 0.0)
	return base * f / 100.0


func _is_monarchy(c: Dictionary) -> bool:
	return str(c.get("government", "")) in ["monarchy", "tribal"]


## Países que só copiam o governante de outro (sócio menor de união pessoal).
func _is_junior(tag: String) -> bool:
	if diplomacy == null:
		return false
	var ov: Array = diplomacy.overlord(tag)
	return ov.size() >= 2 and str(ov[1]) in ["union", "personal_union"]


## Cada país é visto uma vez por ano, no seu mês (`_slot`), com as chances anuais (desempenho).
func _on_month() -> void:
	var today := _today()
	for tag in next_election.keys():          # eleições: todo mês
		if today >= int(next_election[tag]) and map.owns_any(tag):
			elect(tag)
	for tag in Eu4DiplomacyTab._regency.keys():   # fim da regência: todo mês
		if Eu4DiplomacyTab._regency[tag] and map.countries.has(tag) and not _is_junior(tag) and today >= regency_end(tag):
			Eu4DiplomacyTab._regency[tag] = false
			regency_until.erase(tag)
			regent.erase(tag)
			_sync(tag)
	for tag in map.countries:
		if _slot(tag) != clock.month - 1:
			continue
		var c: Dictionary = map.countries[tag]
		if _is_junior(tag) or not map.owns_any(tag):
			continue
		var m: Variant = c.get("monarch")
		if m is Dictionary and str(m.get("name", "")) != "":
			if _rng.randf() < _death_chance(age_of(m, clock.year), _d("MONARCH_DEATH", 4.0)):
				ruler_dies(tag)
				continue
		# consorte: mesma curva do governante (APROXIMAÇÃO: o EU4 não define a morte do consorte)
		if consort.has(tag) and _rng.randf() < _death_chance(age_of(consort[tag], clock.year), _d("MONARCH_DEATH", 4.0)):
			var qn := str(consort[tag].get("name", ""))
			consort.erase(tag)
			_sync(tag)
			if tag == power.player:
				notice.emit(Loc.s("O consorte %s morreu", "Consort %s has died") % qn)
		var h: Variant = c.get("heir")
		if h is Dictionary and str(h.get("name", "")) != "":
			if _rng.randf() < _death_chance(age_of(h, clock.year), _d("HEIR_DEATH", 1.0)):
				_heir_dies(tag)
		elif _is_monarchy(c) and _rng.randf() < 1.0 - pow(1.0 - 1.0 / maxf(1.0, _d("BASE_HEIR_BIRTH", 120.0)), 12.0):
			c["heir"] = _new_person(tag, int(_d("NEW_HEIR_AGE_MIN_FACTOR", 1.0)) + _rng.randi_range(0, int(_d("NEW_HEIR_AGE_RANDOM_FACTOR", 10.0))))
			c["heir"]["claim"] = _new_claim()
			maybe_new_consort(tag, _d("NEW_HEIR_QUEEN_CHANCE", 100.0), "")
			_sync(tag)
			if tag == power.player:
				notice.emit(Loc.s("Nasceu um herdeiro: %s", "An heir was born: %s") % c["heir"]["name"])
			action.emit("on_new_heir", tag)


var _slots := {}


func _slot(tag: String) -> int:
	if not _slots.has(tag):
		_slots[tag] = absi(hash(tag)) % 12
	return _slots[tag]


func _new_person(tag: String, age: int) -> Dictionary:
	var c: Dictionary = map.countries[tag]
	var dyn := str(c.get("monarch", {}).get("dynasty", "")) if c.get("monarch") is Dictionary else ""
	var full := leaders._gen_name(tag) if leaders else "?"
	var first := full.split(" ")[0] if full != "" else "?"
	var lo := int(_d("MONARCH_MIN_SKILL", 0.0))
	var hi := int(_d("MONARCH_MAX_SKILL", 6.0))
	return {"name": first, "dynasty": dyn if _is_monarchy(c) else "",
			"birth_date": "%d.%d.%d" % [clock.year - age, clock.month, clock.day],
			"adm": _rng.randi_range(lo, hi), "dip": _rng.randi_range(lo, hi), "mil": _rng.randi_range(lo, hi)}


## O governante morre: herdeiro assume (com regência se menor) ou vem um novo.
func ruler_dies(tag: String) -> void:
	var c: Dictionary = map.countries[tag]
	var old: Dictionary = c.get("monarch", {}) if c.get("monarch") is Dictionary else {}
	var was_general := leaders != null and not leaders.ruler_general(tag, "ruler").is_empty()
	if was_general:
		leaders.dismiss(int(leaders.ruler_general(tag, "ruler")["id"]))
	if term_years(tag) > 0 or str(c.get("government", "")) == "republic":
		action.emit("on_monarch_death", tag)
		elect(tag, str(old.get("name", "?")))           # on_death_election
		return
	var q: Dictionary = consort.get(tag, {})
	var from_regent := q.is_empty() and regent.has(tag)
	if from_regent:
		q = regent[tag]                # o governante menor morreu: o consorte regente é quem sobrou
	regent.erase(tag)
	consort.erase(tag)                 # o consorte era do governante que morreu
	var h: Variant = c.get("heir")
	if not (h is Dictionary and str(h.get("name", "")) != "") and from_regent and _is_monarchy(c):
		# o menor morreu na regência do consorte, sem herdeiro: o consorte assume (CONSORT_TAKEOVER_LEGITIMACY_HIT;
		# sem a perda de estabilidade do governante novo — APROXIMAÇÃO)
		var nq := q.duplicate()
		nq.erase("country_of_origin")
		c["monarch"] = nq
		c["heir"] = {}
		reign_start[tag] = _today()
		Eu4DiplomacyTab._regency[tag] = false
		regency_until.erase(tag)
		if legitimacy:
			legitimacy.add(tag, _d("CONSORT_TAKEOVER_LEGITIMACY_HIT", -25.0))
		_sync(tag)
		if tag == power.player:
			notice.emit(Loc.s("%s morreu sem herdeiro. O consorte %s assume o trono", "%s has died without an heir. Consort %s takes the throne") % [
					str(old.get("name", "?")), str(nq.get("name", "?"))])
		action.emit("on_monarch_death", tag)
		action.emit("on_new_monarch", tag)
		return
	if h is Dictionary and str(h.get("name", "")) != "":
		c["monarch"] = h
		c["heir"] = {}
		reign_start[tag] = _today()
		_claim_to_legitimacy(tag, h)
		Eu4DiplomacyTab._regency[tag] = age_of(h, clock.year) < int(_d("AGE_OF_ADULTHOOD", 15.0))
		regency_until.erase(tag)
		if Eu4DiplomacyTab._regency[tag] and not q.is_empty() and _is_monarchy(c):
			regent[tag] = q            # regência do consorte (HAS_CONSORT_REGENCY): governa pelo menor
		if leaders:
			var hg := leaders.ruler_general(tag, "heir")
			if not hg.is_empty():
				hg["ruler"] = "ruler"
	else:
		var fate := unions.heirless(tag) if unions and str(c.get("government", "")) == "monarchy" else ["dynasty", ""]
		if fate[0] != "dynasty":          # união pessoal ou herança por outro país
			if fate[0] == "union":
				action.emit("on_monarch_death", tag)
				action.emit("on_new_monarch", tag)
			return
		c["monarch"] = _new_person(tag, 20 + _rng.randi_range(0, 30))
		if fate[1] != "":
			c["monarch"]["dynasty"] = fate[1]
		c["heir"] = {}
		reign_start[tag] = _today()
		Eu4DiplomacyTab._regency[tag] = false
		if stability:
			stability.add(tag, -int(_d("MONARCH_DEATH_LEADER_STABILITY_PENALTY" if was_general else "MONARCH_DEATH_STABILITY_PENALTY", 1.0)))
	_sync(tag)
	if tag == power.player:
		notice.emit(Loc.s("%s morreu. Novo governante: %s", "%s has died. New ruler: %s") % [
				str(old.get("name", "?")), str(c["monarch"]["name"])])
	if unions:
		unions.ruler_changed(tag)
	action.emit("on_monarch_death", tag)
	action.emit("on_new_monarch", tag)
	if Eu4DiplomacyTab._regency.get(tag, false):
		action.emit("on_regent", tag)


## Eleição: governante novo e mandato novo. `dead` = nome do que morreu (eleição por morte).
func elect(tag: String, dead := "") -> void:
	var c: Dictionary = map.countries[tag]
	if leaders:
		var rg := leaders.ruler_general(tag, "ruler")
		if not rg.is_empty():
			leaders.dismiss(int(rg["id"]))
	c["monarch"] = _new_person(tag, 30 + _rng.randi_range(0, 30))
	c["heir"] = {}
	reign_start[tag] = _today()
	Eu4DiplomacyTab._regency[tag] = false
	_schedule(tag, false)
	_sync(tag)
	if unions:
		unions.ruler_changed(tag)
	if tag == power.player:
		if dead != "":
			notice.emit(Loc.s("%s morreu. Eleito: %s", "%s has died. Elected: %s") % [dead, str(c["monarch"]["name"])])
		else:
			notice.emit(Loc.s("Eleições: %s foi eleito", "Elections: %s was elected") % str(c["monarch"]["name"]))
	action.emit("on_new_monarch", tag)


## Anos do mandato (0 = sem eleições).
func term_years(tag: String) -> int:
	var c: Dictionary = map.countries.get(tag, {})
	var reforms: Array = (c.get("reforms", []) as Array).duplicate()
	var basic = Estates.tget(Eu4Data.merged("common/governments").get(str(c.get("government", "")), []), "basic_reform")
	if basic != null:
		reforms.push_front(str(basic))
	var all := Eu4Data.merged("common/government_reforms")
	var years := -1
	for r in reforms:
		var d = Estates.tget(all.get(str(r), []), "duration")
		if d != null:
			years = int(float(str(d)))
	if years < 0:
		years = int(_d("NORMAL_ELECTION_CYCLE", 4.0)) if str(c.get("government", "")) == "republic" else 0
	return years


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


## Marca o fim do mandato; `start` = no começo do jogo (a partir da posse histórica).
func _schedule(tag: String, start: bool) -> void:
	var years := term_years(tag)
	if years <= 0:
		next_election.erase(tag)
		return
	var t := _today()
	var base := _accession(tag) if start else t
	if base <= 0:
		base = t
	var d := base + years * 10000
	while d <= t:
		d += years * 10000
	next_election[tag] = d


## Data de posse do governante de 1444 (o `monarch` datado mais recente até o início no history/countries).
func _accession(tag: String) -> int:
	var hist := Eu4Data.folder("history/countries")
	var tree: Array = []
	for k in hist:
		if str(k).begins_with(tag + " ") or str(k).begins_with(tag + "-") or str(k) == tag:
			tree = hist[k]
			break
	var best := -1
	for kv in tree:
		if kv[1] is Array and not (kv[0] == "monarch"):
			var d := Discovery._date_num(str(kv[0]))
			if d < 0 or d > 14441111:
				continue
			for x in kv[1]:
				if x[0] == "monarch" and d > best:
					best = d
	return best


## Pretensão do herdeiro de 1444: `claim` do `heir` datado do history/countries com o mesmo nome.
func _load_heir_claim(tag: String) -> void:
	var h: Variant = map.countries[tag].get("heir")
	if not (h is Dictionary and str(h.get("name", "")) != "") or h.has("claim"):
		return
	var hist := Eu4Data.folder("history/countries")
	var tree: Array = []
	for k in hist:
		if str(k).begins_with(tag + " ") or str(k).begins_with(tag + "-") or str(k) == tag:
			tree = hist[k]
			break
	var best := -1
	for kv in tree:
		if not kv[1] is Array:
			continue
		var d := Discovery._date_num(str(kv[0]))
		if d < 0 or d > 14441111 or d < best:
			continue
		for x in kv[1]:
			if x[0] == "heir" and x[1] is Array:
				var q := {}
				for y in x[1]:
					q[str(y[0])] = y[1]
				if str(q.get("name", "")).replace("\"", "") == str(h["name"]) and q.has("claim"):
					best = d
					h["claim"] = float(str(q["claim"]))


## Pretensão de um herdeiro novo: entre NEW_HEIR_CLAIM_MAX − NEW_HEIR_CLAIM_RANDOM_FACTOR e
## NEW_HEIR_CLAIM_MAX (APROXIMAÇÃO do sorteio do motor).
func _new_claim() -> float:
	var mx := _d("NEW_HEIR_CLAIM_MAX", 75.0)
	return clampf(mx - _rng.randf() * _d("NEW_HEIR_CLAIM_RANDOM_FACTOR", 30.0), 0.0, _d("MAX_HEIR_CLAIM", 100.0))


## Pretensão do herdeiro (0–100; 0 sem herdeiro).
func heir_claim(tag: String) -> float:
	var h := _heir(tag)
	return float(h.get("claim", _d("MAX_HEIR_CLAIM", 100.0))) if not h.is_empty() else 0.0


## Consorte de 1444: o `queen` datado mais recente entre a posse do governante e o início, vivo na
## data (death_date depois do início).
func _history_consort(tag: String, accession: int) -> Dictionary:
	if not _is_monarchy(map.countries[tag]):
		return {}
	var hist := Eu4Data.folder("history/countries")
	var tree: Array = []
	for k in hist:
		if str(k).begins_with(tag + " ") or str(k).begins_with(tag + "-") or str(k) == tag:
			tree = hist[k]
			break
	var best := -1
	var out := {}
	for kv in tree:
		if not kv[1] is Array:
			continue
		var d := Discovery._date_num(str(kv[0]))
		if d < 0 or d > 14441111 or d < accession or d < best:
			continue
		for x in kv[1]:
			if x[0] != "queen" or not x[1] is Array:
				continue
			var q := {}
			for y in x[1]:
				q[str(y[0])] = y[1]
			var dd := Discovery._date_num(str(q.get("death_date", "")))
			if dd >= 0 and dd <= 14441111:
				continue
			best = d
			out = {"name": str(q.get("name", "")).trim_prefix("\"").trim_suffix("\""),
					"dynasty": str(q.get("dynasty", "")).trim_prefix("\"").trim_suffix("\""),
					"birth_date": str(q.get("birth_date", "")), "adm": int(q.get("adm", 0)),
					"dip": int(q.get("dip", 0)), "mil": int(q.get("mil", 0)),
					"country_of_origin": str(q.get("country_of_origin", "")), "female": str(q.get("female", "yes")) == "yes"}
	return out


## Consorte novo (NEW_HEIR_QUEEN_CHANCE ao nascer um herdeiro, ROYAL_MARRIAGE_QUEEN_CHANCE no casamento
## real, em %): só monarquias sem consorte; idade AGE_OF_ADULTHOOD–MAX_QUEEN_AGE, habilidades
## MONARCH_MIN/MAX_SKILL, nome feminino de monarch_names do país de origem (peso negativo; APROXIMAÇÃO: o EU4 sorteia pela cultura do país de
## origem); `origin` = país do casamento ("" = sem país).
func maybe_new_consort(tag: String, chance: float, origin: String) -> bool:
	var c: Dictionary = map.countries.get(tag, {})
	if c.is_empty() or consort.has(tag) or not _is_monarchy(c) or _is_junior(tag):
		return false
	if _rng.randf() * 100.0 >= chance:
		return false
	var src := origin if origin != "" and map.countries.has(origin) else tag
	var age := _rng.randi_range(int(_d("AGE_OF_ADULTHOOD", 15.0)), int(_d("MAX_QUEEN_AGE", 35.0)))
	var p := _new_person(src, age)
	var fem := leaders.female_name(src) if leaders else ""
	if fem != "":
		p["name"] = fem
	p["female"] = true
	p["country_of_origin"] = origin
	consort[tag] = p
	_copy_consort(tag)
	if tag == power.player:
		changed.emit(tag)
		notice.emit(Loc.s("Novo consorte: %s", "New consort: %s") % (str(p["name"]) + " " + str(p["dynasty"])).strip_edges())
	action.emit("on_new_consort", tag)
	return true


## Data AAAAMMDD como texto do EU4 ("11 November 1448").
func election_text(tag: String) -> String:
	if not next_election.has(tag):
		return ""
	var d := int(next_election[tag])
	return Loc.date(d / 10000, (d / 100) % 100, d % 100)


func _heir(tag: String) -> Dictionary:
	var h: Variant = map.countries.get(tag, {}).get("heir")
	return h if h is Dictionary and str(h.get("name", "")) != "" else {}


## Motivo de não poder abdicar ("" = pode), com os textos do EU4.
func why_not_abdicate(tag: String) -> String:
	var c: Dictionary = map.countries.get(tag, {})
	if str(c.get("government", "")) != "monarchy":
		return Loc.t("ABDICATE_NOT_MONARCHY", "Só se abdica numa monarquia!")
	if _is_junior(tag):
		return Loc.t("ABDICATE_SUBJECT", "Não é possível abdicar o governante do suserano!")
	var h := _heir(tag)
	if h.is_empty():
		return Loc.t("ABDICATE_NO_HEIR", "Não é possível abdicar sem herdeiro.")
	var adult := int(_d("AGE_OF_ADULTHOOD", 15.0))
	if age_of(h, clock.year) < adult:
		return Loc.f("ABDICATE_HEIR_NOT_OF_AGE", {"NEED": str(adult), "NAME": str(h["name"]), "AGE": str(age_of(h, clock.year))},
				"O herdeiro precisa ter %d anos." % adult)
	var need := _d("ABDICATE_LEGITIMACY_THRESHOLD", 50.0)
	if legitimacy and legitimacy.kind(tag) == "legitimacy" and legitimacy.of(tag) < need:
		return Loc.f("ABDICATE_LOW_LEGITIMACY", {"NEED": str(int(need))}, "Legitimidade mínima %d." % int(need))
	var age := age_of(c.get("monarch", {}) as Dictionary, clock.year)
	var ruled := (_today() - int(reign_start.get(tag, _today()))) / 10000
	var age_need := int(_d("ABDICATE_AGE_THRESHOLD", 60.0))
	var rule_need := int(_d("ABDICATE_RULING_LENGTH_THRESHOLD", 20.0))
	if age < age_need and ruled < rule_need:
		return Loc.f("ABDICATE_TOO_EARLY", {"AGE": str(age_need), "RULE": str(rule_need)},
				"O governante precisa ter %d anos ou %d de reinado." % [age_need, rule_need])
	if war and war.at_war(tag):
		return Loc.t("ABDICATE_NOT_WHEN_AT_WAR", "Não se abdica em guerra!")
	return ""


func abdicate(tag: String) -> bool:
	if why_not_abdicate(tag) != "":
		return false
	var c: Dictionary = map.countries[tag]
	var h := _heir(tag)
	if prestige:
		prestige.add(tag, _d("ABDICATE_PRESTIGE_HIT", -50.0))
	if leaders:
		var rg := leaders.ruler_general(tag, "ruler")
		if not rg.is_empty():
			leaders.dismiss(int(rg["id"]))
		var hg := leaders.ruler_general(tag, "heir")
		if not hg.is_empty():
			hg["ruler"] = "ruler"
	c["monarch"] = h
	c["heir"] = {}
	consort.erase(tag)
	_claim_to_legitimacy(tag, h)          # a pretensão vira a legitimidade e depois vem a perda
	if legitimacy:
		legitimacy.add(tag, _d("ABDICATE_LEGITIMACY_HIT", -20.0))
	reign_start[tag] = _today()
	Eu4DiplomacyTab._regency[tag] = false
	_sync(tag)
	if unions:
		unions.ruler_changed(tag)
	action.emit("on_new_monarch", tag)
	return true


## Dica do botão de abdicar (ABDICATE_PERFORM_IRO1/2 ou o motivo em vermelho).
func abdicate_tooltip(tag: String) -> String:
	var why := why_not_abdicate(tag)
	var t := Loc.t("ABDICATETITLE", "Abdicar!") + "\n"
	if why != "":
		return t + why
	var c: Dictionary = map.countries[tag]
	return t + Loc.f("ABDICATE_PERFORM_IRO1", {"RULER": str(c["monarch"].get("name", "")), "HEIR": str(_heir(tag).get("name", ""))},
			"%s abdica e %s assume o trono." % [c["monarch"].get("name", ""), _heir(tag).get("name", "")]) + "\n" \
			+ Loc.f("ABDICATE_PERFORM_IRO2", {"HIT": str(int(_d("ABDICATE_LEGITIMACY_HIT", -20.0))),
			"PRESTIGE_HIT": str(int(_d("ABDICATE_PRESTIGE_HIT", -50.0)))}, "Legitimidade %d e prestígio %d." % [
			int(_d("ABDICATE_LEGITIMACY_HIT", -20.0)), int(_d("ABDICATE_PRESTIGE_HIT", -50.0))])


## Fim da regência: quando o governante menor chega a AGE_OF_ADULTHOOD, ou a data estendida.
func regency_end(tag: String) -> int:
	if regency_until.has(tag):
		return int(regency_until[tag])
	var m: Variant = map.countries.get(tag, {}).get("monarch")
	if not m is Dictionary:
		return 0
	var b := str(m.get("birth_date", "")).split(".")
	if b.size() != 3 or not b[0].is_valid_int():
		return 0
	return (int(b[0]) + int(_d("AGE_OF_ADULTHOOD", 15.0))) * 10000 + int(b[1]) * 100 + int(b[2])


## Estender a regência (CANNOT_EXTEND_REGENCY_*, NDiplomacy EXTEND_REGENCY_*): monarquia em regência,
## não sócio menor, a menos de EXTEND_REGENCY_ALERT_LEEWAY_DAYS (365) do fim e legitimidade para o custo.
func why_not_extend_regency(tag: String) -> String:
	var c: Dictionary = map.countries.get(tag, {})
	if str(c.get("government", "")) != "monarchy":
		return Loc.t("CANNOT_EXTEND_REGENCY_NOT_MONARCHY", "Só se estende a regência numa monarquia!")
	if _is_junior(tag):
		return Loc.t("CANNOT_EXTEND_REGENCY_SUBJECT", "Não é possível estender a regência do suserano!")
	if not Eu4DiplomacyTab.is_regency(tag):
		return Loc.t("CANNOT_EXTEND_REGENCY_NOT_REGENT", "Não há regência!")
	var end := regency_end(tag)
	var days := int(float(Eu4Data.define("NDiplomacy", "EXTEND_REGENCY_ALERT_LEEWAY_DAYS", 365)))
	var lim := _add_days(_today(), days)
	if end > lim:
		return Loc.f("CANNOT_EXTEND_REGENCY_TOO_FAR_IN_FUTURE", {"DATE": Loc.date(end / 10000, (end / 100) % 100, end % 100)},
				"A regência só acaba depois; espere faltar menos de um ano.")
	var hit := float(Eu4Data.define("NDiplomacy", "EXTEND_REGENCY_LEGITIMACY_PENALTY", 10))
	if legitimacy and legitimacy.of(tag) < hit:
		return Loc.t("CANNOT_EXTEND_REGENCY_NOT_ENOUGH_LEGITIMACY", "Legitimidade insuficiente!")
	return ""


func extend_regency(tag: String) -> bool:
	if why_not_extend_regency(tag) != "":
		return false
	var years := int(float(Eu4Data.define("NDiplomacy", "DEFAULT_EXTEND_REGENCY_YEARS", 5)))
	regency_until[tag] = regency_end(tag) + years * 10000
	if legitimacy:
		legitimacy.add(tag, -float(Eu4Data.define("NDiplomacy", "EXTEND_REGENCY_LEGITIMACY_PENALTY", 10)))
	_sync(tag)
	action.emit("on_extended_regency", tag)
	return true


func extend_regency_tooltip(tag: String) -> String:
	var why := why_not_extend_regency(tag)
	var t := Loc.t("EXTEND_REGENCY_TITLE", "Estender a regência!") + "\n"
	if why != "":
		return t + why
	var m: Dictionary = map.countries[tag].get("monarch", {})
	var years := int(float(Eu4Data.define("NDiplomacy", "DEFAULT_EXTEND_REGENCY_YEARS", 5)))
	var hit := int(float(Eu4Data.define("NDiplomacy", "EXTEND_REGENCY_LEGITIMACY_PENALTY", 10)))
	return t + Loc.f("EXTEND_REGENCY_PERFORM", {"HEIR": str(m.get("name", "")), "YEARS": str(years),
			"LEGITIMACY_HIT": "-%d" % hit, "CURRENCY": Loc.t("legitimacy", "Legitimidade")},
			"Estender a regência de %s por %d anos: −%d de legitimidade." % [m.get("name", ""), years, hit])


func _add_days(d: int, days: int) -> int:
	var u := Time.get_unix_time_from_datetime_dict({"year": d / 10000, "month": (d / 100) % 100, "day": d % 100})
	var r := Time.get_datetime_dict_from_unix_time(u + days * 86400)
	return int(r["year"]) * 10000 + int(r["month"]) * 100 + int(r["day"])


func why_not_disinherit(tag: String) -> String:
	var c: Dictionary = map.countries.get(tag, {})
	if str(c.get("government", "")) != "monarchy":
		return Loc.t("DISINHERIT_NOT_MONARCHY", "Só se deserda numa monarquia!")
	if _is_junior(tag):
		return Loc.t("DISINHERIT_SUBJECT", "Não é possível deserdar o herdeiro do suserano!")
	if _heir(tag).is_empty():
		return Loc.t("DISINHERIT_NOT_HEIR", "Não há herdeiro para deserdar!")
	if Eu4DiplomacyTab.is_regency(tag):
		return Loc.t("DISINHERIT_NOT_DURING_REGENCY", "Não se deserda durante uma regência!")
	var need := _d("DISINHERIT_PRESTIGE_THRESHOLD", 0.0)
	if prestige and prestige.of(tag) < need:
		return Loc.f("DISINHERIT_LOW_PRESTIGE", {"NEED": str(int(need))}, "Prestígio mínimo %d." % int(need))
	return ""


func disinherit(tag: String) -> bool:
	if why_not_disinherit(tag) != "":
		return false
	if prestige:
		prestige.add(tag, _d("DISINHERIT_PRESTIGE_HIT", -50.0))
	_heir_dies(tag, true)
	return true


func disinherit_tooltip(tag: String) -> String:
	var why := why_not_disinherit(tag)
	var t := Loc.t("DISINHERITTITLE", "Deserdar!") + "\n"
	if why != "":
		return t + why
	return t + Loc.f("DISINHERIT_PERFORM_IRO1", {"HEIR": str(_heir(tag).get("name", "")),
			"PRESTIGE_HIT": str(int(_d("DISINHERIT_PRESTIGE_HIT", -50.0)))}, "Deserdar %s: prestígio %d." % [
			_heir(tag).get("name", ""), int(_d("DISINHERIT_PRESTIGE_HIT", -50.0))])


func _heir_dies(tag: String, quiet := false) -> void:
	var c: Dictionary = map.countries[tag]
	var name := str(c["heir"].get("name", ""))
	c["heir"] = {}
	if leaders:
		var hg := leaders.ruler_general(tag, "heir")
		if not hg.is_empty():
			leaders.dismiss(int(hg["id"]))
	_sync(tag)
	if tag == power.player and not quiet:
		notice.emit(Loc.s("O herdeiro %s morreu", "The heir %s has died") % name)


## Copia governante e herdeiro para os sócios menores e avisa as telas.
## A pretensão do herdeiro vira a legitimidade dele ao subir ao trono (CLAIM_STRENGTH_TOOLTIP).
func _claim_to_legitimacy(tag: String, h: Dictionary) -> void:
	if legitimacy and h.has("claim") and legitimacy.kind(tag) == "legitimacy":
		legitimacy.add(tag, float(h["claim"]) - float(legitimacy.value.get(tag, 100.0)))
	h.erase("claim")


func _copy_consort(tag: String) -> void:
	if diplomacy == null:
		return
	for s in diplomacy.subjects(tag):
		var st: String = s[0] if s is Array else str(s)
		var kind: String = str(s[1]) if s is Array and s.size() > 1 else ""
		if kind in ["union", "personal_union"]:
			consort[st] = (consort[tag] as Dictionary).duplicate()


func _sync(tag: String) -> void:
	if diplomacy:
		for s in diplomacy.subjects(tag):
			var st: String = s[0] if s is Array else str(s)
			var kind: String = str(s[1]) if s is Array and s.size() > 1 else ""
			if kind in ["union", "personal_union"] and map.countries.has(st):
				map.countries[st]["monarch"] = (map.countries[tag].get("monarch", {}) as Dictionary).duplicate(true)
				map.countries[st]["heir"] = (map.countries[tag].get("heir", {}) as Dictionary).duplicate(true)
				if consort.has(tag):
					consort[st] = (consort[tag] as Dictionary).duplicate()
				else:
					consort.erase(st)
				Eu4DiplomacyTab._regency[st] = Eu4DiplomacyTab.is_regency(tag)
				power.invalidate(st)
				if st == power.player:
					changed.emit(st)
	power.invalidate(tag)
	if tag == power.player:
		changed.emit(tag)


## Quem governa de fato para os pontos de monarca: o consorte regente durante a regência dele, senão o
## governante. (Conselho de regência sem consorte: continua o governante — APROXIMAÇÃO.)
func ruler_for_power(tag: String) -> Dictionary:
	if regent.has(tag) and Eu4DiplomacyTab._regency.get(tag, false):
		return regent[tag]
	var m: Variant = map.countries.get(tag, {}).get("monarch", {})
	return m if m is Dictionary else {}


func has_consort_regency(tag: String) -> bool:
	return regent.has(tag) and Eu4DiplomacyTab._regency.get(tag, false)


## Efeito define_ruler do EU4: governante novo agora (name, dynasty, adm/dip/mil, age, female; os que
## faltam sorteados como um governante novo). `rebel_leader` = nome do líder rebelde (rebel = yes: o
## pretendente vira rei). O herdeiro continua (o EU4 mata com kill_heir antes, se quiser).
func define_ruler(tag: String, params: Array, rebel_leader := "") -> void:
	var c: Dictionary = map.countries.get(tag, {})
	if c.is_empty():
		return
	var age := 20 + _rng.randi_range(0, 30)
	var p := {}
	for kv in params:
		p[str(kv[0])] = kv[1]
	if p.has("age"):
		age = int(float(str(p["age"])))
	var m := _new_person(tag, age)
	if str(p.get("rebel", "no")) == "yes" and rebel_leader != "":
		var parts := rebel_leader.split(" ", false, 1)
		m["name"] = parts[0]
		if parts.size() > 1:
			m["dynasty"] = parts[1]
	for k in ["name", "dynasty"]:
		if p.has(k):
			m[k] = str(p[k])
	for k in ["adm", "dip", "mil"]:
		if p.has(k):
			m[k] = int(float(str(p[k])))
	if str(p.get("female", "no")) == "yes":
		m["female"] = true
	if leaders:
		var rg := leaders.ruler_general(tag, "ruler")
		if not rg.is_empty():
			leaders.dismiss(int(rg["id"]))
	c["monarch"] = m
	reign_start[tag] = _today()
	Eu4DiplomacyTab._regency[tag] = false
	regency_until.erase(tag)
	regent.erase(tag)
	consort.erase(tag)
	_sync(tag)
	if unions:
		var was := diplomacy.overlord(tag)
		if not was.is_empty() and unions.is_union(str(was[1])):      # o menor trocou de governante sozinho: a união acaba
			unions.break_union(str(was[0]), tag)
			map.countries[tag]["monarch"] = m
		else:
			unions.ruler_changed(tag)
	if tag == power.player:
		notice.emit(Loc.s("Novo governante: %s", "New ruler: %s") % str(m["name"]))
	action.emit("on_new_monarch", tag)
