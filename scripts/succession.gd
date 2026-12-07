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
## Consortes e pretendentes ainda não existem.

signal changed(tag: String)
signal notice(text: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var stability: Stability
var leaders: Leaders
var diplomacy: Diplomacy
var _rng := RandomNumberGenerator.new()
var next_election := {}            # tag -> AAAAMMDD do fim do mandato (só repúblicas com mandato)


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
		var h: Variant = c.get("heir")
		if h is Dictionary and str(h.get("name", "")) != "":
			if _rng.randf() < _death_chance(age_of(h, clock.year), _d("HEIR_DEATH", 1.0)):
				_heir_dies(tag)
		elif _is_monarchy(c) and _rng.randf() < 1.0 - pow(1.0 - 1.0 / maxf(1.0, _d("BASE_HEIR_BIRTH", 120.0)), 12.0):
			c["heir"] = _new_person(tag, int(_d("NEW_HEIR_AGE_MIN_FACTOR", 1.0)) + _rng.randi_range(0, int(_d("NEW_HEIR_AGE_RANDOM_FACTOR", 10.0))))
			_sync(tag)
			if tag == power.player:
				notice.emit(Loc.s("Nasceu um herdeiro: %s", "An heir was born: %s") % c["heir"]["name"])
		# fim da regência
		if Eu4DiplomacyTab.is_regency(tag) and m is Dictionary and age_of(m, clock.year) >= int(_d("AGE_OF_ADULTHOOD", 15.0)):
			Eu4DiplomacyTab._regency[tag] = false
			_sync(tag)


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
		elect(tag, str(old.get("name", "?")))           # on_death_election
		return
	var h: Variant = c.get("heir")
	if h is Dictionary and str(h.get("name", "")) != "":
		c["monarch"] = h
		c["heir"] = {}
		Eu4DiplomacyTab._regency[tag] = age_of(h, clock.year) < int(_d("AGE_OF_ADULTHOOD", 15.0))
		if leaders:
			var hg := leaders.ruler_general(tag, "heir")
			if not hg.is_empty():
				hg["ruler"] = "ruler"
	else:
		c["monarch"] = _new_person(tag, 20 + _rng.randi_range(0, 30))
		c["heir"] = {}
		Eu4DiplomacyTab._regency[tag] = false
		if stability:
			stability.add(tag, -int(_d("MONARCH_DEATH_LEADER_STABILITY_PENALTY" if was_general else "MONARCH_DEATH_STABILITY_PENALTY", 1.0)))
	_sync(tag)
	if tag == power.player:
		notice.emit(Loc.s("%s morreu. Novo governante: %s", "%s has died. New ruler: %s") % [
				str(old.get("name", "?")), str(c["monarch"]["name"])])


## Eleição: governante novo e mandato novo. `dead` = nome do que morreu (eleição por morte).
func elect(tag: String, dead := "") -> void:
	var c: Dictionary = map.countries[tag]
	if leaders:
		var rg := leaders.ruler_general(tag, "ruler")
		if not rg.is_empty():
			leaders.dismiss(int(rg["id"]))
	c["monarch"] = _new_person(tag, 30 + _rng.randi_range(0, 30))
	c["heir"] = {}
	Eu4DiplomacyTab._regency[tag] = false
	_schedule(tag, false)
	_sync(tag)
	if tag == power.player:
		if dead != "":
			notice.emit(Loc.s("%s morreu. Eleito: %s", "%s has died. Elected: %s") % [dead, str(c["monarch"]["name"])])
		else:
			notice.emit(Loc.s("Eleições: %s foi eleito", "Elections: %s was elected") % str(c["monarch"]["name"]))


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


## Data AAAAMMDD como texto do EU4 ("11 November 1448").
func election_text(tag: String) -> String:
	if not next_election.has(tag):
		return ""
	var d := int(next_election[tag])
	return Loc.date(d / 10000, (d / 100) % 100, d % 100)


func _heir_dies(tag: String) -> void:
	var c: Dictionary = map.countries[tag]
	var name := str(c["heir"].get("name", ""))
	c["heir"] = {}
	if leaders:
		var hg := leaders.ruler_general(tag, "heir")
		if not hg.is_empty():
			leaders.dismiss(int(hg["id"]))
	_sync(tag)
	if tag == power.player:
		notice.emit(Loc.s("O herdeiro %s morreu", "The heir %s has died") % name)


## Copia governante e herdeiro para os sócios menores e avisa as telas.
func _sync(tag: String) -> void:
	if diplomacy:
		for s in diplomacy.subjects(tag):
			var st: String = s[0] if s is Array else str(s)
			var kind: String = str(s[1]) if s is Array and s.size() > 1 else ""
			if kind in ["union", "personal_union"] and map.countries.has(st):
				map.countries[st]["monarch"] = (map.countries[tag].get("monarch", {}) as Dictionary).duplicate(true)
				map.countries[st]["heir"] = (map.countries[tag].get("heir", {}) as Dictionary).duplicate(true)
				Eu4DiplomacyTab._regency[st] = Eu4DiplomacyTab.is_regency(tag)
				power.invalidate(st)
				if st == power.player:
					changed.emit(st)
	power.invalidate(tag)
	if tag == power.player:
		changed.emit(tag)
