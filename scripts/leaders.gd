class_name Leaders
extends RefCounted
## Generais, regras do EU4:
##  - Recrutar custa PS_BUY_GENERAL (50, NCountry) pontos mil × (1 + leader_cost).
##  - Pontos (fogo/choque/manobra/cerco, até LEADER_MAX_PIPS 6 cada, no mínimo LEADER_MIN_PIPS 1 no
##    total) sorteados pela tradição militar: total = tradição ÷ 20 × REGULAR_LEADER_POWER + 0–4
##    sorteado, o cerco com ¼ do peso dos outros. APROXIMAÇÃO: o sorteio é do motor do EU4.
##  - Líderes além do grátis (free_leader_pool dos valores básicos (1) + efeitos) custam
##    LEADER_MAINTENANCE_COST (1) ponto mil por mês cada.
##  - Em 1444: os `leader = { type = general ... }` datados do history/countries até a data de início
##    e sem death_date passada (os generais-governantes de dentro de monarch/heir ainda não existem).
##  - Nome: um dos monarch_names e um dos leader_names do país (common/countries); idade entre
##    LEADER_MINIMUM_AGE (16) e + LEADER_MAX_RANDOM_YEARS (25).
##  - Morte: chance anual (idade ÷ LEADER_AGE_DEATH_FACTOR + anos de serviço ÷
##    LEADER_WORK_YEARS_DEATH_FACTOR) % (APROXIMAÇÃO da fórmula), sorteada todo mês.
##  - Batalha: a diferença de fogo/choque entre os generais dos dois lados (só a favor de quem tem
##    mais) soma ao dado da fase; cerco: os pontos de cerco somam ao dado do cerco.
##  - IA: em guerra, um general para cada REGIMENTS_PER_GENERAL (15) regimentos, até o grátis,
##    colocado nos maiores exércitos.

signal changed(tag: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var army: Army
var war: War
var tradition: Tradition
var leaders := {}                # id -> {id, tag, name, type, fire, shock, maneuver, siege, birth, since, army}
var _next := 1
var _rng := RandomNumberGenerator.new()
var _names := {}                 # tag -> [primeiros nomes, sobrenomes]


func setup(m: MapView, c: GameClock, pw: MonarchPower, a: Army, w: War, tr: Tradition) -> void:
	map = m
	clock = c
	power = pw
	army = a
	war = w
	tradition = tr
	_rng.seed = 1444
	_history()
	clock.month_passed.connect(_on_month)


func _d(block: String, k: String, def: float) -> float:
	return float(Eu4Data.define(block, k, def))


static func _date_num(s: String) -> int:
	var p := s.split(".")
	if p.size() != 3 or not p[0].is_valid_int():
		return 0
	return int(p[0]) * 10000 + int(p[1]) * 100 + int(p[2])


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _history() -> void:
	var cutoff := _today()
	var hc := Eu4Data.folder("history/countries")
	for fname in hc:
		var tag := str(fname).substr(0, 3)
		if not map.countries.has(tag):
			continue
		for kv in hc[fname]:
			var dn := _date_num(str(kv[0]))
			if dn == 0 or dn > cutoff or not (kv[1] is Array):
				continue
			for e in kv[1]:
				if str(e[0]) != "leader" or not (e[1] is Array):
					continue
				var l := {}
				for x in e[1]:
					l[str(x[0])] = str(x[1])
				if l.get("type", "") != "general":
					continue
				if l.has("death_date") and _date_num(l["death_date"]) <= cutoff:
					continue
				var id := _add(tag, l.get("name", "?").replace("\"", ""), int(l.get("fire", "0")),
						int(l.get("shock", "0")), int(l.get("manuever", l.get("maneuver", "0"))), int(l.get("siege", "0")))
				leaders[id]["since"] = dn / 10000


func _add(tag: String, name: String, f: int, s: int, m: int, sg: int) -> int:
	var id := _next
	_next += 1
	var age := int(_d("NMilitary", "LEADER_MINIMUM_AGE", 16)) + _rng.randi_range(0, int(_d("NMilitary", "LEADER_MAX_RANDOM_YEARS", 25)))
	leaders[id] = {"id": id, "tag": tag, "name": name, "type": "general", "fire": f, "shock": s,
			"maneuver": m, "siege": sg, "birth": clock.year - age, "since": clock.year, "army": -1}
	return id


# ------------------------------------------------------------------ consultas
func of(tag: String) -> Array:
	var out := []
	for l in leaders.values():
		if l["tag"] == tag:
			out.append(l)
	out.sort_custom(func(a, b): return int(a["id"]) < int(b["id"]))
	return out


func free_pool(tag: String) -> int:
	var bv: Dictionary = map.trade_rules.get("base_values", {})
	return maxi(0, roundi(float(bv.get("free_leader_pool", 1)) + power.modifier(tag, "free_leader_pool")))


func upkeep(tag: String) -> float:
	return maxf(0.0, of(tag).size() - free_pool(tag)) * _d("NMilitary", "LEADER_MAINTENANCE_COST", 1.0)


func cost(tag: String) -> int:
	return roundi(_d("NCountry", "PS_BUY_GENERAL", 50) * maxf(0.0, 1.0 + power.modifier(tag, "leader_cost")))


func of_army(army_id: int) -> Dictionary:
	for l in leaders.values():
		if int(l["army"]) == army_id:
			return l
	return {}


func age(l: Dictionary) -> int:
	return clock.year - int(l["birth"])


func pips(l: Dictionary) -> int:
	return int(l["fire"]) + int(l["shock"]) + int(l["maneuver"]) + int(l["siege"])


## General de um lado de uma batalha (exércitos `ids`): o de mais pontos.
func best_of(ids: Array) -> Dictionary:
	var best := {}
	for id in ids:
		var l := of_army(int(id))
		if not l.is_empty() and (best.is_empty() or pips(l) > pips(best)):
			best = l
	return best


static func short(l: Dictionary) -> String:
	return "%d/%d/%d/%d" % [int(l["fire"]), int(l["shock"]), int(l["maneuver"]), int(l["siege"])]


# ------------------------------------------------------------------ ações
func why_not_recruit(tag: String) -> String:
	if power.points(tag, "mil") < cost(tag):
		return Loc.s("Faltam pontos militares (%d de %d)", "Not enough military power (%d of %d)") % [
				power.points(tag, "mil"), cost(tag)]
	return ""


func recruit(tag: String) -> int:
	if why_not_recruit(tag) != "":
		return -1
	power.state[tag]["points"]["mil"] -= cost(tag)
	var at := tradition.of(tag) if tradition else 0.0
	var total := clampi(roundi(at / 20.0 * _d("NMilitary", "REGULAR_LEADER_POWER", 1.0)) + _rng.randi_range(0, 4),
			int(_d("NMilitary", "LEADER_MIN_PIPS", 1)), 4 * int(_d("NMilitary", "LEADER_MAX_PIPS", 6)))
	var p := {"fire": 0, "shock": 0, "maneuver": 0, "siege": 0}
	var mx := int(_d("NMilitary", "LEADER_MAX_PIPS", 6))
	var weights := {"fire": 1.0, "shock": 1.0, "maneuver": 1.0, "siege": 0.25}
	for i in total:
		var opts := []
		var sum := 0.0
		for k in p:
			if int(p[k]) < mx:
				opts.append(k)
				sum += weights[k]
		if opts.is_empty():
			break
		var r := _rng.randf() * sum
		for k in opts:
			r -= weights[k]
			if r <= 0.0:
				p[k] = int(p[k]) + 1
				break
	var id := _add(tag, _gen_name(tag), p["fire"], p["shock"], p["maneuver"], p["siege"])
	power.notify(tag)
	_changed(tag)
	return id


func dismiss(id: int) -> void:
	var l: Dictionary = leaders.get(id, {})
	if l.is_empty():
		return
	leaders.erase(id)
	_changed(l["tag"])


## Põe o general no exército (tira o que estava lá); `army_id` −1 só tira.
func assign(id: int, army_id: int) -> void:
	var l: Dictionary = leaders.get(id, {})
	if l.is_empty():
		return
	if army_id >= 0:
		var old := of_army(army_id)
		if not old.is_empty():
			old["army"] = -1
	l["army"] = army_id
	_changed(l["tag"])


## Próximo general livre do país (o de mais pontos), ou {}.
func best_free(tag: String) -> Dictionary:
	var best := {}
	for l in of(tag):
		if int(l["army"]) < 0 or not army.armies.has(int(l["army"])):
			if best.is_empty() or pips(l) > pips(best):
				best = l
	return best


func _gen_name(tag: String) -> String:
	if not _names.has(tag):
		var file := ""
		for f in Eu4Data.folder("common/country_tags").values():
			for kv in f:
				if kv[0] == tag:
					file = str(kv[1]).get_file().get_basename()
					break
			if file != "":
				break
		var first := []
		var last := []
		for kv in Eu4Data.folder("common/countries").get(file, []):
			if kv[0] == "monarch_names" and kv[1] is Array:
				for it in kv[1]:
					var n := str(it[0]).replace("\"", "")
					var cut := n.find(" #")
					if cut > 0:
						n = n.substr(0, cut)
					if float(str(it[1])) >= 0.0 and not (n in first):    # pesos negativos = nomes de mulher
						first.append(n)
			elif kv[0] == "leader_names" and kv[1] is Array:
				for it in kv[1]:
					last.append(str(it[1]).replace("\"", ""))
		_names[tag] = [first, last]
	var nm: Array = _names[tag]
	var a: String = nm[0][_rng.randi() % nm[0].size()] if not nm[0].is_empty() else ""
	var b: String = nm[1][_rng.randi() % nm[1].size()] if not nm[1].is_empty() else ""
	var full := ("%s %s" % [a, b]).strip_edges()
	return full if full != "" else Loc.t("GENERAL", "General")


func _changed(tag: String) -> void:
	if tag == power.player:
		changed.emit(tag)


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	var by_tag := {}
	for l in leaders.values():
		by_tag[l["tag"]] = int(by_tag.get(l["tag"], 0)) + 1
	# manutenção além do grátis
	for t in by_tag:
		var up := upkeep(t)
		if up > 0.0 and power.state.has(t):
			power.state[t]["points"]["mil"] = maxi(0, int(power.state[t]["points"]["mil"]) - roundi(up))
	# exércitos que deixaram de existir; mortes
	var dead := []
	var af := _d("NMilitary", "LEADER_AGE_DEATH_FACTOR", 3.0)
	var wf := _d("NMilitary", "LEADER_WORK_YEARS_DEATH_FACTOR", 2.0)
	for l in leaders.values():
		if int(l["army"]) >= 0 and not army.armies.has(int(l["army"])):
			l["army"] = -1
		var yearly := (float(age(l)) / af + float(clock.year - int(l["since"])) / wf) / 100.0
		if _rng.randf() < yearly / 12.0:
			dead.append(l)
	for l in dead:
		leaders.erase(int(l["id"]))
		_changed(l["tag"])
	_ai()


func _ai() -> void:
	if war == null:
		return
	var per := int(_d("NAI", "REGIMENTS_PER_GENERAL", 15))
	for t in war.tags_at_war():
		if t == power.player:
			continue
		var regs := army.regiments(t)
		var mine := of(t)
		var want := mini(ceili(float(regs) / float(per)), free_pool(t))
		if mine.size() < want and power.points(t, "mil") >= cost(t) + 100:
			recruit(t)
		# generais livres nos maiores exércitos sem general
		var armies := army.armies_of(t)
		armies.sort_custom(func(a, b): return army.strength(a) > army.strength(b))
		for a in armies:
			if not of_army(int(a["id"])).is_empty():
				continue
			var f := best_free(t)
			if f.is_empty():
				break
			assign(int(f["id"]), int(a["id"]))
