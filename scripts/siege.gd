class_name Siege
extends RefCounted
## Cercos e ocupação, regras do EU4 (constantes do common/defines.lua):
##  - Nível do forte = fort_level das construções (fort_15th 2, fort_16th 4...) + 1 na capital
##    (modificador estático capital_city). Guarnição = GARRISON_SIZE (1000) × nível.
##  - Um exército parado (sem batalha, sem retirada) numa província controlada por um inimigo cerca
##    se tiver ao menos SIEGE_FORCE_NEEDED_MULTIPLIER (3) × a guarnição. Província sem forte é
##    ocupada em meia fase (15 dias).
##  - Com forte: a cada DAYS_PER_SIEGE_PHASE (30) dias rola 1–14 + situação do cerco + artilharia
##    (1 por regimento de artilharia ÷ nível do forte, até 5); com SIEGE_WIN (20) ou mais a província
##    cai. Senão o dado muda a situação como no EU4: 6–7 falta de suprimentos (SIEGE_BONUS_SUPPLIES_
##    SHORTAGE +1), 8–9 falta de comida (+2), 10–11 falta de água (+3), 12–13 deserção (+2), até
##    SIEGE_MEMORY (11). Uma batalha na província não desfaz o cerco.
##  - Ocupada, `War.controller[pid]` passa ao país do exército (a província de um aliado volta ao
##    dono). Província própria ocupada pelo inimigo é retomada do mesmo jeito.
##  - Brecha (HINT_BREACH_TEXT): um dado 14 abre uma brecha (+1, até MAX_BREACH 3), que soma ao dado
##    das fases seguintes (APROXIMAÇÃO: o EU4 também dá brecha por artilharia/forte obsoleto, regra do motor).
##    Barragem de artilharia (`barrage`, ORDER_ARTILLERY_BARRAGE_IRO): PS_ARTILLERY_BARRAGE (50) mil ×
##    (1 + artillery_barrage_cost), cria a brecha; precisa de artilharia no cerco (APROXIMAÇÃO: o EU4
##    pede artilharia ≥ nível do forte) e sem brecha (NOAB_ALREADY_BREACH).
##  - Ainda sem zona de controle, assalto e bloqueio naval.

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
		if at_war.has(tag):
			set_all_mothballed(tag, false)
			continue
		if economy.balance(tag) >= 0.0:
			continue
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
## (SPY_NETWORK_SIEGE_EFFECT × tamanho ÷ 100). Cada dia de cerco vale 1 + isso
## (APROXIMAÇÃO: no EU4 a capacidade encurta as fases; a escala pela rede é do motor).
func siege_ability(tag: String, pid: int) -> float:
	var v := power.modifier(tag, "siege_ability") if power else 0.0
	if espionage:
		v += espionage.siege_bonus(tag, str(map.provinces[pid]["owner"]))
	return v


func _on_day() -> void:
	# exércitos que podem cercar, por província
	var by_loc := {}
	var fighting := war.tags_at_war()
	for a in army.armies.values():
		if not fighting.has(a["tag"]) or a.has("aboard"):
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
			sieges.erase(pid)            # o cerco acabou (saíram, perderam, paz)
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
		var s: Dictionary = sieges[pid]
		s["days"] = int(s["days"]) + 1
		var before := float(s.get("prog", 0.0))
		s["prog"] = before + maxf(0.1, 1.0 + siege_ability(tag, pid))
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
		var roll := _rng.randi_range(1, 14)
		var bonus := mini(5, art / maxi(1, lvl)) + int(s.get("breach", 0)) + blockade_bonus(pid)
		if leaders:
			var ids := []
			for a in list:
				ids.append(int(a["id"]))
			var best := 0
			for id in ids:
				best = maxi(best, int(leaders.of_army(id).get("siege", 0)))
			bonus += best
		s["last_roll"] = roll
		if roll == 14:
			s["breach"] = mini(int(Eu4Data.define("NMilitary", "MAX_BREACH", 3)), int(s.get("breach", 0)) + 1)
		if roll + int(s["status"]) + bonus >= int(_rule("siege_win", 20)):
			_capture(pid, tag)
		else:
			var add := 0
			if roll >= 12:
				add = int(_rule("siege_bonus_defenders_desert", 2))
			elif roll >= 10:
				add = int(_rule("siege_bonus_water_shortage", 3))
			elif roll >= 8:
				add = int(_rule("siege_bonus_food_shortage", 2))
			elif roll >= 6:
				add = int(_rule("siege_bonus_supplies_shortage", 1))
			s["status"] = mini(int(_rule("siege_memory", 11)), int(s["status"]) + add)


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
	if artillery_at(pid, tag) <= 0:
		return Loc.s("Precisa de artilharia no cerco", "Needs artillery in the siege")
	if power and power.points(tag, "mil") < barrage_cost(tag):
		return Loc.s("Pontos militares insuficientes (%d)", "Not enough military power (%d)") % barrage_cost(tag)
	return ""


func barrage(tag: String, pid: int) -> bool:
	if why_not_barrage(tag, pid) != "":
		return false
	power.state[tag]["points"]["mil"] -= barrage_cost(tag)
	sieges[pid]["breach"] = 1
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
	return [["artillery", mini(5, artillery_at(pid, s["tag"]) / lvl)], ["leader", best], ["breach", int(s.get("breach", 0))],
			["blockade", blockade_bonus(pid)]]


## Porto (província costeira) que não está bloqueado: −1 no dado do cerco (SIEGE_BONUS_NOBLOCKADE);
## bloqueado (`Navy.is_blockaded`): 0 (APROXIMAÇÃO do valor do motor).
var navy: Navy                     # main.gd define (bloqueio)


func blockade_bonus(pid: int) -> int:
	if not bool(map.provinces[pid].get("coastal", false)):
		return 0
	return 0 if navy and navy.is_blockaded(pid) else -1


func _capture(pid: int, tag: String) -> void:
	sieges.erase(pid)
	var owner: String = map.provinces[pid]["owner"]
	var from := war.controller_of(pid)
	if owner == tag or not war.hostile(tag, owner):
		war.controller.erase(pid)           # volta ao dono (próprio ou aliado)
	else:
		war.controller[pid] = tag
	army.moved.emit()
	war.changed.emit()
	captured.emit(pid, tag, from)
