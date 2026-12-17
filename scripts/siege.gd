class_name Siege
extends RefCounted
## Cercos e ocupação, regras do EU4 (constantes do common/defines.lua):
##  - Nível do forte = fort_level das construções (fort_15th 2, fort_16th 4...) + 1 na capital
##    (modificador estático capital_city). Guarnição = GARRISON_SIZE (1000) × nível.
##  - Um exército parado (sem batalha, sem retirada) numa província controlada por um inimigo cerca
##    se tiver ao menos SIEGE_FORCE_NEEDED_MULTIPLIER (3) × a guarnição. Província sem forte é
##    ocupada em meia fase (15 dias).
##  - Com forte (wiki do EU4, Land warfare#Sieges): a cada fase (`phase_days`: 30 dias × (1 + defesa do forte e do terreno −
##    capacidade de cerco − 25% por ponto de táticas a mais)) rola 1–14 + situação + general + artilharia (homens ÷ nível, até 5)
##    + brechas − nível do forte + forte obsoleto + guarnição abaixo da metade − 2 num porto sem bloqueio (−1 se é do dono);
##    com SIEGE_WIN (20) cai. Dado 1 = doença (−5% dos homens, sem avanço). Dado + artilharia ÷ 2 + obsoleto ÷ 2 ≥ 14 = brecha
##    (+1, até 3, e +2 na situação). Senão, pelo total: 5–11 +1, 12–13 +2, 14–15 +3, 16–19 +2, com 1/3/5/10% da guarnição a
##    menos. A situação vai até SIEGE_MEMORY + nível ÷ 2; sem ninguém cercando, cai 1 por dia.
##  - Ocupada, `War.controller[pid]` passa ao país do exército (a província de um aliado volta ao
##    dono). Província própria ocupada pelo inimigo é retomada do mesmo jeito.
##  - Barragem de artilharia (`barrage`): PS_ARTILLERY_BARRAGE (50) mil × (1 + artillery_barrage_cost), abre 3 brechas; precisa de
##    um regimento de artilharia por nível do forte e nenhuma brecha (NOAB_ALREADY_BREACH).
##  - Província ocupada sem forte ao lado de um forte ativo do dono volta a ele no fim do mês se não há exército do ocupante
##    nela nem cerco ao forte (`_revert`).
##  - Surtida da guarnição: ver `sortie` no fim do arquivo.

signal captured(pid: int, by: String, from: String)

var map: MapView
var clock: GameClock
var army: Army
var war: War
var sieges := {}                  # pid -> {tag, days, status, level, last_roll, breach}
var mothballed := {}              # pid -> true: forte desativado (sem manutenção)
var power: MonarchPower           # main.gd define (desativar avisa a economia)
var economy: Economy              # main.gd define (IA desativa fortes no vermelho)
var diplomacy: Diplomacy          # main.gd define (fronteiras amigas da IA)
var leaders: Leaders              # main.gd define (pontos de cerco do general somam ao dado)
var espionage: Espionage          # main.gd define (rede de espiões: SPY_NETWORK_SIEGE_EFFECT)
var _rules := {}
var _left := {}                    # pid -> {tag, status, breach, garrison}: cerco interrompido (a situação cai 1 por dia)
var _rng := RandomNumberGenerator.new()


func setup(m: MapView, c: GameClock, a: Army, w: War) -> void:
	map = m
	clock = c
	army = a
	war = w
	_rules = map.trade_rules
	_rng.randomize()
	army.siege = self
	clock.day_passed.connect(_on_day)
	clock.month_passed.connect(_revert)
	clock.day_passed.connect(_ai_forts)          # cada país no seu dia (GameClock.spread_day)


func _rule(k: String, d: float) -> float:
	return float(_rules.get(k, d))


func fort_level(pid: int) -> int:
	var p: Dictionary = map.provinces[pid]
	var lvl := 0.0 if mothballed.has(pid) else map.building_mod(p, "fort_level")
	var o: String = p["owner"]
	if o != "" and int(map.countries.get(o, {}).get("capital", -1)) == pid:
		lvl += float(_rules.get("statics", {}).get("capital_city", {}).get("fort_level", 1))
	return int(lvl)


# ------------------------------------------------------------------ desativar fortes (mothball)
## Fortes desativados não pagam manutenção (FORT_MAINTENANCE_ECO_IRO) e aqui contam como sem forte
## (APROXIMAÇÃO: no EU4 a guarnição cai MOTHBALLING_MONTHLY_DECREASE por mês até
## MOTHBALLING_MINIMUM_STRENGTH e o forte perde a zona de controle; guarnição por força não existe).
func has_fort_building(pid: int) -> bool:
	return map.building_mod(map.provinces[pid], "fort_level") > 0.0


## Motivo de não poder ligar/desligar o forte ("" = pode): só o dono que o controla, fora de cerco.
func why_not_toggle(tag: String, pid: int) -> String:
	if not has_fort_building(pid):
		return Loc.s("Sem forte", "No fort")
	if str(map.provinces[pid].get("owner", "")) != tag or (war and war.controller_of(pid) != tag):
		return Loc.t("FORT_MAINTENANCE_LOCK_NONC", "Só os fortes que você controla.")
	if sieges.has(pid):
		return Loc.t("FORT_MAINTENANCE_LOCK_SIEGE", "Não durante um cerco.")
	return ""


func set_mothballed(tag: String, pid: int, on: bool) -> bool:
	if why_not_toggle(tag, pid) != "" or mothballed.has(pid) == on:
		return false
	if on:
		mothballed[pid] = true
	else:
		mothballed.erase(pid)
	if power:
		power.invalidate(tag)
	return true


## Desativa (`on`) ou ativa todos os fortes do país; devolve quantos mudaram.
func set_all_mothballed(tag: String, on: bool) -> int:
	var n := 0
	for p in map.provinces_of(tag):
		if set_mothballed(tag, int(p["id"]), on):
			n += 1
	return n


## [ativos, total] dos fortes (construções) do país.
func fort_counts(tag: String) -> Array:
	var act := 0
	var tot := 0
	for p in map.provinces_of(tag):
		var pid := int(p["id"])
		if has_fort_building(pid):
			tot += 1
			if not mothballed.has(pid):
				act += 1
	return [act, tot]


## IA (APROXIMAÇÃO das regras do motor): cada país uma vez por ano (pelo mês); em guerra reativa
## todos os fortes; em paz e com saldo negativo desativa os que estão a mais de
## FORT_MOTHBALL_SAFETY_DISTANCE (5, NAI) províncias de terra de outro país que não seja aliado,
## súdito ou suserano.
func _ai_forts() -> void:
	if economy == null:
		return
	var dist := int(Eu4Data.define("NAI", "FORT_MOTHBALL_SAFETY_DISTANCE", 5))
	var at_war: Dictionary = war.tags_at_war() if war else {}
	for tag in map.countries:
		if tag == (power.player if power else "") or (absi(hash(tag)) % 12 + 1) != clock.month \
				or GameClock.spread_day(tag, "fort") != clock.day:
			continue
		clock.steps([_ai_forts_of.bind(tag, at_war.has(tag), dist)])


func _ai_forts_of(tag: String, at_war: bool, dist: int) -> void:
	if at_war:
		set_all_mothballed(tag, false)
		return
	if economy.balance(tag) >= 0.0:
		return
	var friends := {tag: true}
	if diplomacy:
		for t in diplomacy.allies(tag):
			friends[t] = true
		for s in diplomacy.subjects(tag):
			friends[s[0] if s is Array else s] = true
		var ov: Array = diplomacy.overlord(tag)
		if not ov.is_empty():
			friends[ov[0]] = true
	for p in map.provinces_of(tag):
		var pid := int(p["id"])
		if has_fort_building(pid) and not mothballed.has(pid) and not _near_foreign(pid, friends, dist):
			set_mothballed(tag, pid, true)


## Há província de terra de um país fora de `friends` a até `dist` passos?
func _near_foreign(pid: int, friends: Dictionary, dist: int) -> bool:
	var seen := {pid: true}
	var front := [pid]
	for step in dist:
		var nxt := []
		for q in front:
			for nb in map.provinces[q].get("neighbors", []):
				var n := int(nb)
				if seen.has(n) or map.provinces[n].get("sea", false):
					continue
				seen[n] = true
				var o: String = map.provinces[n].get("owner", "")
				if o != "" and not friends.has(o):
					return true
				nxt.append(n)
		front = nxt
	return false


func garrison(pid: int) -> float:     # em milhares
	return _rule("garrison_size", 1000) * fort_level(pid) / 1000.0


## Cerco em andamento na província (vazio se nenhum).
func siege_at(pid: int) -> Dictionary:
	return sieges.get(pid, {})


## Progresso da fase atual (0–1).
func phase_progress(pid: int) -> float:
	var s: Dictionary = sieges.get(pid, {})
	if s.is_empty():
		return 0.0
	var len := _rule("days_per_siege_phase", 30) * (0.5 if int(s["level"]) == 0 else 1.0)
	return fmod(float(s.get("prog", s["days"])), len) / len


## Capacidade de cerco de `tag` contra o dono da província: siege_ability + a rede de espiões nele
## (SPY_NETWORK_SIEGE_EFFECT × tamanho ÷ 100; APROXIMAÇÃO da escala, que é do motor).
func siege_ability(tag: String, pid: int) -> float:
	var v := power.modifier(tag, "siege_ability") if power else 0.0
	if espionage:
		v += espionage.siege_bonus(tag, str(map.provinces[pid]["owner"]))
	return v


## Defesa do terreno (local_defensiveness de map/terrain.txt: colinas e planaltos 10%, montanhas 25%).
const TERRAIN_DEF := {"hills": 0.1, "highlands": 0.1, "mountain": 0.25}


func defensiveness(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	return map.building_mod(p, "local_defensiveness") + (power.modifier(war.controller_of(pid), "defensiveness") if power else 0.0) \
			+ float(TERRAIN_DEF.get(str(map.terrains.get(p.get("terrain", ""), {}).get("eu4", "")), 0.0))


## Dias de uma fase (as táticas contam sem a disciplina).
func phase_days(tag: String, pid: int) -> float:
	var f := 1.0 + defensiveness(pid) - siege_ability(tag, pid)
	if army.combat:
		f -= 0.25 * (army.combat.tech_value(tag, "military_tactics") - army.combat.tech_value(war.controller_of(pid), "military_tactics"))
	return _rule("days_per_siege_phase", 30) * maxf(0.1, f)


## Quanto cada dia de cerco avança numa fase padrão de 30 dias.
func speed(tag: String, pid: int) -> float:
	return _rule("days_per_siege_phase", 30) / phase_days(tag, pid)


## Grau (1–4) do melhor forte que o país sabe construir; o da província = nível da construção ÷ 2 (0 = só a capital).
func _fort_tier(tag: String) -> int:
	var lvl := TechWindow.level_of(map, tag, "mil", power)
	var best := 0
	for t in map.technologies.get("mil", []):
		if int(t["level"]) > lvl:
			break
		for bid in t.get("buildings", []):
			best = maxi(best, int(map.buildings.get(bid, {}).get("modifiers", {}).get("fort_level", 0)) / 2)
	return best


func _obsolete(tag: String, pid: int) -> int:
	return maxi(0, _fort_tier(tag) - int(map.building_mod(map.provinces[pid], "fort_level")) / 2)


func _max_status(lvl: int) -> int:
	return int(_rule("siege_memory", 11) + float(Eu4Data.define("NMilitary", "SIEGE_MEMORY_SCALED", 0.5)) * maxi(2, lvl))


## Vencer uma batalha na província cercada dá um dado do cerco na hora.
func battle_won(pid: int, ids: Array) -> void:
	if not sieges.has(pid) or int(sieges[pid]["level"]) <= 0:
		return
	var tag: String = sieges[pid]["tag"]
	var list := []
	for id in ids:
		var a: Dictionary = army.armies.get(int(id), {})
		if not a.is_empty() and a["tag"] == tag:
			list.append(a)
	if not list.is_empty():
		_roll(pid, sieges[pid], list)


## Um dado do cerco; true se o forte caiu.
func _roll(pid: int, s: Dictionary, list: Array) -> bool:
	var tag: String = s["tag"]
	if garrison_men(pid) < float(Eu4Data.define("NMilitary", "SIEGE_GARRISON_SURRENDER", 100)):
		_capture(pid, tag)
		return true
	var roll := _rng.randi_range(1, 14)
	s["last_roll"] = roll
	var parts := {}
	var bonus := 0
	for x in bonus_parts(pid):
		parts[x[0]] = int(x[1])
		bonus += int(x[1])
	var total := roll + int(s["status"]) + bonus
	s["last_total"] = total
	s["last_breach"] = false
	if total >= int(_rule("siege_win", 20)):
		_capture(pid, tag)
		return true
	var mx := _max_status(int(s["level"]))
	if roll == 1:                         # doença no cerco
		for a in list:
			for r in a["regs"]:
				r["str"] = float(r["str"]) * (1.0 - float(Eu4Data.define("NMilitary", "SIEGE_DISEASE_IMPACT", 0.05)))
		army.mark_dirty()
		return false
	if roll + int(parts["artillery"]) / 2 + _obsolete(tag, pid) / 2 >= 14 and int(s.get("breach", 0)) < int(Eu4Data.define("NMilitary", "MAX_BREACH", 3)):
		s["breach"] = int(s.get("breach", 0)) + 1
		s["status"] = mini(mx, int(s["status"]) + 2)
		s["last_breach"] = true
		return false
	var add := 0
	var gone := 0.0
	if total >= 16:
		add = int(_rule("siege_bonus_defenders_desert", 2))
		gone = 0.1
	elif total >= 14:
		add = int(_rule("siege_bonus_water_shortage", 3))
		gone = 0.05
	elif total >= 12:
		add = int(_rule("siege_bonus_food_shortage", 2))
		gone = 0.03
	elif total >= 5:
		add = int(_rule("siege_bonus_supplies_shortage", 1))
		gone = 0.01
	s["status"] = mini(mx, int(s["status"]) + add)
	if gone > 0.0:
		s["garrison"] = maxf(0.0, garrison_men(pid) - gone * garrison(pid) * 1000.0)
	return false


## No mês: a província ocupada, sem forte e vizinha de um forte ativo do lado do dono, volta a ele se o ocupante saiu.
func _revert() -> void:
	for pid in war.controller.keys():
		var by: String = war.controller[pid]
		var p: Dictionary = map.provinces[pid]
		if map.building_mod(p, "fort_level") > 0.0 or army.armies_at(pid).any(func(a): return not war.hostile(a["tag"], by)):
			continue
		for n in p.get("neighbors", []):
			var q := int(n)
			if not map.provinces[q]["sea"] and has_fort_building(q) and not mothballed.has(q) and not sieges.has(q) \
					and war.controller_of(q) == p["owner"]:
				_capture(pid, p["owner"])
				break


func _on_day() -> void:
	# exércitos que podem cercar, por província
	var by_loc := {}
	var fighting := war.tags_at_war()
	for a in army.armies.values():
		if not fighting.has(a["tag"]) or a.has("aboard") or a.get("exiled", false):
			continue
		if not a["path"].is_empty() or a.get("retreat", false) or army.combat and army.combat.in_battle(int(a["id"])):
			continue
		var pid := int(a["loc"])
		var ctrl := war.controller_of(pid)
		if not war.hostile(a["tag"], ctrl):
			continue
		if not by_loc.has(pid):
			by_loc[pid] = []
		by_loc[pid].append(a)
	for pid in sieges.keys():
		if not by_loc.has(pid) and not (army.combat and army.combat.battles.has(pid)):
			if int(sieges[pid]["level"]) > 0:
				_left[pid] = {"tag": sieges[pid]["tag"], "status": sieges[pid]["status"], "breach": sieges[pid].get("breach", 0),
						"garrison": garrison_men(pid)}
			sieges.erase(pid)            # o cerco parou (saíram, perderam, paz)
	for pid in _left.keys():
		_left[pid]["status"] = int(_left[pid]["status"]) - 1
		if int(_left[pid]["status"]) < 0:
			_left.erase(pid)
	for pid in by_loc:
		if army.combat and army.combat.battles.has(pid):
			continue
		var list: Array = by_loc[pid]
		var tag: String = list[0]["tag"]
		var men := 0.0
		var art := 0
		for a in list:
			men += army.strength(a)
			art += army.count(a, "artillery")
		var lvl := fort_level(pid)
		if men < _rule("siege_force_needed_multiplier", 3) * garrison(pid):
			sieges.erase(pid)
			continue
		if not sieges.has(pid):
			sieges[pid] = {"tag": tag, "days": 0, "status": 0, "level": lvl, "last_roll": 0, "breach": 0}
			var old: Dictionary = _left.get(pid, {})
			if lvl > 0 and not old.is_empty() and not war.hostile(tag, old["tag"]):      # retoma o cerco de pouco antes
				for k in ["status", "breach", "garrison"]:
					sieges[pid][k] = old[k]
			_left.erase(pid)
		var s: Dictionary = sieges[pid]
		s["days"] = int(s["days"]) + 1
		var before := float(s.get("prog", 0.0))
		s["prog"] = before + speed(tag, pid)
		# IA: assalta assim que há brecha e pode (APROXIMAÇÃO da decisão da IA do EU4)
		if power and tag != power.player and int(s.get("breach", 0)) > 0 and not s.get("assault", false) 				and why_not_assault(tag, pid) == "":
			assault(tag, pid)
		if s.get("assault", false) and lvl > 0:
			if _assault_day(pid, s, list):
				continue
		var phase := _rule("days_per_siege_phase", 30)
		if lvl == 0:
			if float(s["prog"]) >= phase * 0.5:
				_capture(pid, tag)
			continue
		if floori(float(s["prog"]) / phase) == floori(before / phase):
			continue
		_roll(pid, s, list)


# ------------------------------------------------------------------ brecha e barragem
func artillery_at(pid: int, tag: String) -> int:
	var n := 0
	for a in army.armies_at(pid):
		if a["tag"] == tag:
			n += army.count(a, "artillery")
	return n


func barrage_cost(tag: String) -> int:
	return int(round(float(Eu4Data.define("NCountry", "PS_ARTILLERY_BARRAGE", 50))
			* maxf(0.0, 1.0 + (power.power_cost(tag, "artillery_barrage_cost") if power else 0.0))))


func why_not_barrage(tag: String, pid: int) -> String:
	var s: Dictionary = sieges.get(pid, {})
	if s.is_empty() or s["tag"] != tag:
		return Loc.s("Não estamos cercando aqui", "We are not besieging here")
	if int(s["level"]) <= 0:
		return Loc.s("A província não tem forte", "The province has no fort")
	if int(s.get("breach", 0)) > 0:
		return Loc.t("NOAB_ALREADY_BREACH", "O forte já tem uma brecha.")
	if artillery_at(pid, tag) < int(s["level"]):
		return Loc.s("Precisa de um regimento de artilharia por nível do forte (%d)", "Needs one artillery regiment per fort level (%d)") % int(s["level"])
	if power and power.points(tag, "mil") < barrage_cost(tag):
		return Loc.s("Pontos militares insuficientes (%d)", "Not enough military power (%d)") % barrage_cost(tag)
	return ""


func barrage(tag: String, pid: int) -> bool:
	if why_not_barrage(tag, pid) != "":
		return false
	power.state[tag]["points"]["mil"] -= barrage_cost(tag)
	sieges[pid]["breach"] = int(Eu4Data.define("NMilitary", "MAX_BREACH", 3))
	return true


# ------------------------------------------------------------------ assalto
## Assalto (EU4: só com brecha, PS_ASSAULT pontos mil, "costoso em vidas"). Todo dia de assalto a
## infantaria que cabe (ASSAULT_WIDTH_LIMIT × a guarnição) luta com a guarnição: dado 0–9 de cada lado
## (o defensor + ASSAULT_DICE_MODIFIER); a guarnição perde homens × ASSAULT_DEFENDER_LOSS × dado ÷ 10
## e o atacante guarnição × ASSAULT_ATTACKER_LOSS × dado ÷ 10, tirados da infantaria (APROXIMAÇÃO:
## a fórmula diária é do motor). Abaixo de SIEGE_GARRISON_SURRENDER (100) homens o forte cai; o
## assalto para quando a moral média do atacante cai abaixo da metade (NOAS_LOW_MORALE).
func garrison_men(pid: int) -> float:
	var s: Dictionary = sieges.get(pid, {})
	if s.has("garrison"):
		return float(s["garrison"])
	return garrison(pid) * 1000.0


func assault_cost(tag: String) -> int:
	return int(round(float(Eu4Data.define("NCountry", "PS_ASSAULT", 5))
			* maxf(0.0, 1.0 + (power.power_cost(tag, "assault_fort_cost_modifier") if power else 0.0))))


func _infantry(pid: int, tag: String) -> Array:
	var out := []
	for a in army.armies_at(pid):
		if a["tag"] == tag:
			for r in a["regs"]:
				if r["type"] == "infantry" and float(r["str"]) > 0.0:
					out.append(r)
	return out


func _morale_ok(pid: int, tag: String) -> bool:
	var regs := _infantry(pid, tag)
	if regs.is_empty():
		return false
	var m := 0.0
	for r in regs:
		m += float(r.get("morale", 0.0))
	return m / regs.size() >= army.max_morale(tag) * 0.5


func why_not_assault(tag: String, pid: int) -> String:
	var s: Dictionary = sieges.get(pid, {})
	if s.is_empty():
		return Loc.t("NOAS_NO_FORT", "Sem forte, não há o que assaltar.")
	if s["tag"] != tag:
		if war.hostile(tag, s["tag"]):
			return Loc.t("NOAS_YOU_ARE_DEFENDING", "Você não pode mandar o inimigo assaltar.")
		return Loc.t("NOAS_NOT_LEADING", "Você não lidera o cerco.")
	if int(s["level"]) <= 0:
		return Loc.t("NOAS_NO_FORT", "Sem forte, não há o que assaltar.")
	if s.get("assault", false):
		return Loc.t("NOAS_ALREADY_ASSAULTING", "Já há um assalto em andamento.")
	if int(s.get("breach", 0)) <= 0:
		return Loc.t("NOAS_NO_BREACH", "Não dá para assaltar sem brecha.")
	if _infantry(pid, tag).is_empty():
		return Loc.t("NOAS_NO_INFANTRY", "Não há infantaria para o assalto.")
	if not _morale_ok(pid, tag):
		return Loc.t("NOAS_LOW_MORALE", "Precisa de mais moral para o assalto.")
	if power and power.points(tag, "mil") < assault_cost(tag):
		return Loc.f("NOAS_NO_POINTS", {"COST": str(assault_cost(tag)), "VAL": str(power.points(tag, "mil"))},
				"Precisa de %d mil" % assault_cost(tag))
	return ""


func assault(tag: String, pid: int) -> bool:
	if why_not_assault(tag, pid) != "":
		return false
	power.state[tag]["points"]["mil"] -= assault_cost(tag)
	var s: Dictionary = sieges[pid]
	s["garrison"] = garrison_men(pid)
	s["assault"] = true
	return true


## Um dia de assalto; true se o forte caiu.
func _assault_day(pid: int, s: Dictionary, list: Array) -> bool:
	var tag: String = s["tag"]
	var regs := _infantry(pid, tag)
	if regs.is_empty() or not _morale_ok(pid, tag):
		s["assault"] = false
		return false
	var gar := garrison_men(pid)
	var men := 0.0
	for r in regs:
		men += float(r["str"]) * 1000.0
	var eff := minf(men, float(Eu4Data.define("NMilitary", "ASSAULT_WIDTH_LIMIT", 5)) * gar)
	var ra := _rng.randi_range(0, 9)
	var rd := _rng.randi_range(0, 9) + int(Eu4Data.define("NMilitary", "ASSAULT_DICE_MODIFIER", 5))
	var def_loss := eff * float(Eu4Data.define("NMilitary", "ASSAULT_DEFENDER_LOSS", 0.05)) * ra / 10.0
	var att_loss := minf(men, gar * float(Eu4Data.define("NMilitary", "ASSAULT_ATTACKER_LOSS", 1.0)) * rd / 10.0)
	s["garrison"] = maxf(0.0, gar - def_loss)
	# perdas da infantaria, proporcionais à força; a moral cai na mesma proporção (APROXIMAÇÃO)
	var frac := att_loss / maxf(1.0, men)
	var mx := army.max_morale(tag)
	for r in regs:
		r["str"] = float(r["str"]) * (1.0 - frac)
		r["morale"] = maxf(0.0, float(r.get("morale", 0.0)) - mx * frac)
	if army.war_exhaustion:
		army.war_exhaustion.add_losses(tag, att_loss / 1000.0)
	if float(s["garrison"]) < float(Eu4Data.define("NMilitary", "SIEGE_GARRISON_SURRENDER", 100)):
		_capture(pid, tag)
		return true
	return false


## Chance de a próxima fase tomar o forte: dados 1–14 com dado + situação + artilharia + general +
## brecha ≥ SIEGE_WIN.
func win_chance(pid: int) -> float:
	var s: Dictionary = sieges.get(pid, {})
	if s.is_empty():
		return 0.0
	if int(s["level"]) <= 0:
		return 1.0
	var need: int = int(_rule("siege_win", 20)) - int(s["status"]) - bonus_parts(pid).reduce(func(acc, x): return acc + int(x[1]), 0)
	return clampf(float(15 - maxi(1, need)) / 14.0, 0.0, 1.0)


## Parcelas do dado: [[chave, valor]] — artilharia, general, brecha.
func bonus_parts(pid: int) -> Array:
	var s: Dictionary = sieges.get(pid, {})
	if s.is_empty():
		return []
	var lvl := maxi(1, int(s["level"]))
	var best := 0
	if leaders:
		for a in army.armies_at(pid):
			if a["tag"] == s["tag"]:
				best = maxi(best, int(leaders.of_army(int(a["id"])).get("siege", 0)))
	var guns := 0.0                       # milhares de artilheiros
	for a in army.armies_at(pid):
		if not war.hostile(a["tag"], s["tag"]):
			for r in a["regs"]:
				if r["type"] == "artillery":
					guns += float(r["str"])
	var cap := int(_rules.get("base_values", {}).get("artillery_levels_available_vs_fort", 5)) \
			+ (int(power.modifier(s["tag"], "artillery_levels_available_vs_fort")) if power else 0)
	return [["artillery", 0 if guns <= 0.0 else clampi(floori(guns / lvl), 1, cap)], ["leader", best], ["breach", int(s.get("breach", 0))],
			["blockade", blockade_bonus(pid)], ["fort", -lvl], ["obsolete", _obsolete(s["tag"], pid)],
			["garrison", 1 if garrison_men(pid) < garrison(pid) * 500.0 else 0]]


## Porto que não está bloqueado: −2 no dado do cerco, −1 se quem cerca é o dono (SIEGE_BONUS_NOBLOCKADE).
var navy: Navy                     # main.gd define (bloqueio)


func blockade_bonus(pid: int) -> int:
	if not bool(map.provinces[pid].get("coastal", false)):
		return 0
	if navy and navy.is_blockaded(pid):
		return 0
	return -1 if str(sieges.get(pid, {}).get("tag", "")) == str(map.provinces[pid]["owner"]) else -2


func _capture(pid: int, tag: String) -> void:
	sieges.erase(pid)
	_left.erase(pid)
	var owner: String = map.provinces[pid]["owner"]
	var from := war.controller_of(pid)
	if owner == tag or not war.hostile(tag, owner):
		war.controller.erase(pid)           # volta ao dono (próprio ou aliado)
	else:
		war.controller[pid] = tag
		war.add_part(war.war_between(tag, owner), tag, float(map.provinces[pid].get("development", 0)))
	army.moved.emit()
	war.changed.emit()
	captured.emit(pid, tag, from)


# ------------------------------------------------------------------ surtida
## Surtida (wiki Land warfare#Sortie; textos SORTIES_* do EU4): o dono que controla a província cercada gasta
## PS_GARRISON_SORTIES (10) mil e a guarnição sai como um exército só de infantaria (1 regimento por 1000 homens),
## que luta com os exércitos amigos ali. Perdeu: o forte cai (`_capture`). Venceu: volta para dentro com o que sobrou.
## A guarnição recusa com o inimigo esmagador (OVERRUN_FACTOR × os homens dela, que aniquilaria a guarnição) e precisa
## de ao menos um regimento (GARRISON_SIZE homens). APROXIMAÇÃO: a IA não faz surtidas.
var _sorties := {}                   # id do exército da guarnição -> pid


func sortie_cost(tag: String) -> int:
	var all_cost := power.modifier(tag, "all_power_cost") if power and power.state.has(tag) else 0.0
	return int(round(float(Eu4Data.define("NCountry", "PS_GARRISON_SORTIES", 10)) * maxf(0.0, 1.0 + all_cost)))


func why_not_sortie(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if p["owner"] != tag:
		return Loc.t("SORTIES_NOT_OWNING_PROVINCE", "Só nas províncias que são suas.")
	if war.controller_of(pid) != tag:
		return Loc.t("SORTIES_NOT_CONTROLLING_PROVINCE", "Só nas províncias que você controla.")
	if not sieges.has(pid):
		return Loc.t("SORTIES_NOT_SIEGE", "Só com a província cercada.")
	var need := _rule("garrison_size", 1000)
	var men := garrison_men(pid)
	if men < need:
		return Loc.f("SORTIES_NOT_ENOUGH_GARRISON", {"GARRISON": str(int(need))}, "A guarnição é pequena demais.")
	if army.combat and army.combat.battles.has(pid):
		return Loc.s("Já há uma batalha na província", "There is already a battle in the province")
	var enemy := 0.0
	for a in army.armies_at(pid):
		if war.hostile(a["tag"], tag) and not a.has("aboard"):
			enemy += army.strength(a) * 1000.0
	if enemy >= men * float(Eu4Data.define("NMilitary", "OVERRUN_FACTOR", 10)):
		return Loc.t("SORTIES_REFUSE", "A guarnição não sai contra um inimigo esmagador.")
	if power and power.points(tag, "mil") < sortie_cost(tag):
		return Loc.f("NO_SORTIES_NO_POINTS", {"COST": str(sortie_cost(tag)), "VAL": str(power.points(tag, "mil"))},
				"Faltam pontos militares.")
	return ""


func sortie(tag: String, pid: int) -> bool:
	if why_not_sortie(tag, pid) != "":
		return false
	power.state[tag]["points"]["mil"] -= sortie_cost(tag)
	var men := garrison_men(pid)
	var a := army._new_army(tag, pid)
	a["name"] = Loc.t("SIEGE_SORTIES", "Surtida")
	a["sortie"] = pid
	var full := int(men / 1000.0)
	for i in full:
		a["regs"].append(army._reg(tag, "infantry"))
	var rest := men / 1000.0 - full
	if rest > 0.05:
		a["regs"].append(army._reg(tag, "infantry", -1, rest))
	_sorties[int(a["id"])] = pid
	if not army.combat.battle_ended.is_connected(_on_sortie_battle):
		army.combat.battle_ended.connect(_on_sortie_battle)
	army.moved.emit()
	power.notify(tag)
	return true


func _on_sortie_battle(info: Dictionary) -> void:
	var pid := int(info.get("pid", -1))
	for id in _sorties.keys():
		if int(_sorties[id]) != pid:
			continue
		_sorties.erase(id)
		var a: Dictionary = army.armies.get(id, {})
		var tag: String = a.get("tag", str(map.provinces[pid]["owner"]))
		var men := army.strength(a) * 1000.0 if not a.is_empty() else 0.0
		if not a.is_empty():
			army.disband(id)                # volta para dentro do forte (ou foi desfeita)
		if str(info.get("winner", "")) != tag:
			_capture(pid, str(info.get("winner", "")))      # perdeu a surtida: o forte cai
		elif sieges.has(pid):
			sieges[pid]["garrison"] = minf(garrison(pid) * 1000.0, men)
