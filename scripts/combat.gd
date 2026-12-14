class_name Combat
extends RefCounted
## Batalhas terrestres (wiki do EU4, Land warfare; constantes NMilitary do common/defines.lua):
##  - Começa quando exércitos de países em guerra (`War.hostile`) estão na mesma província. Atacante = quem chegou por
##    último; numa província com forte hostil a quem já estava lá, é o contrário (quem cerca ataca).
##  - Duas filas por lado, com a largura maior entre os dois (`width`). No começo: infantaria no meio, cavalaria nas pontas,
##    artilharia atrás (as que passam da frente vão para a frente até igualar). Quem fica sem moral ou sem homens sai da
##    linha; a reserva entra: infantaria e cavalaria na hora, artilharia na frente só até a frente inimiga e, atrás,
##    BACK_LINE_REINFORCE_SPEED (2) por dia + 1 a cada 2 pontos de manobra do general.
##  - Fases de DAYS_PER_PHASE (3) dias, fogo e choque; um dado 0–9 por lado em cada fase. O atacante perde a defesa do
##    terreno e a travessia (rio −1, estreito ou desembarque −2; nada se o general dele tem mais manobra).
##  - Cada regimento ataca quem está na frente dele ou, sem ninguém, o mais perto dentro do alcance lateral (1 infantaria, 2
##    cavalaria e artilharia × tecnologia × faixa da força). Baixas = max(15, 15 + 5 × (dado + diferença dos generais + pips
##    ofensivos − defensivos)) × força × tecnologia ÷ táticas do alvo × habilidade de combate × disciplina × (1 + 1% por dia).
##    Na moral contam também os pips de moral, × moral máxima ÷ 540. Artilharia de trás dá metade e soma metade dos pips
##    defensivos a quem está na frente dela; na frente, leva o dobro.
##  - Moral passiva por dia: 1% da média da moral máxima inimiga em quem está na linha, 2% na reserva; a artilharia de trás leva
##    40% do dano de moral de quem está na frente dela.
##  - Cavalaria acima de cav_to_inf_ratio na frente: as táticas dela caem metade do excesso (o excesso inteiro na estepe).
##  - 10 vezes mais homens: aniquila sem luta (menos quem enche a largura). Sem moral antes de CANNOT_RETREAT_DAYS (12) e com
##    menos da metade dos homens: aniquilado. Quem vence recupera até metade da moral e, se cercava ali, ganha um dado do cerco.

signal battle_started(pid: int)
signal battle_ended(info: Dictionary)   # {pid, name, winner, loser, attacker_won, losses: [atac., def.], ...}

var map: MapView
var clock: GameClock
var power: MonarchPower
var army: Army
var war: War
var prestige: Prestige
var war_exhaustion: WarExhaustion   # main.gd define (perdas somam cansaço)
var tradition: Tradition            # main.gd define (tradição militar das batalhas)
var leaders: Leaders                # main.gd define (pontos de fogo/choque dos generais)
var battles := {}                 # pid -> {pid, sides: [[ids], [ids]], day, start_men, losses, rolls, phase}
var _rules := {}
var _rng := RandomNumberGenerator.new()


func setup(m: MapView, c: GameClock, pw: MonarchPower, a: Army, w: War, pr: Prestige) -> void:
	map = m
	clock = c
	power = pw
	army = a
	war = w
	prestige = pr
	_rules = map.trade_rules
	_rng.randomize()
	army.combat = self
	clock.day_passed.connect(_on_day)


func _rule(k: String, d: float) -> float:
	return float(_rules.get(k, d))


func in_battle(id: int) -> bool:
	var a: Dictionary = army.armies.get(id, {})
	return not a.is_empty() and battles.has(int(a["loc"])) and (id in battles[int(a["loc"])]["sides"][0] \
			or id in battles[int(a["loc"])]["sides"][1])


## Valor somado de uma chave nas tecnologias militares já pesquisadas (infantry_fire, combat_width...).
func tech_value(tag: String, key: String) -> float:
	var lvl := TechWindow.level_of(map, tag, "mil", power)
	var s := 0.0
	var techs: Array = map.technologies.get("mil", [])
	for i in mini(lvl + 1, techs.size()):
		s += float(techs[i].get("modifiers", {}).get(key, 0.0))
	return s


func width(tag: String) -> int:
	return int(minf(_rule("max_combat_width", 40), _rule("base_combat_width", 15) + tech_value(tag, "combat_width")))


func _terrain_defence(pid: int) -> int:
	var t: Dictionary = map.terrains.get(map.provinces[pid].get("terrain", ""), {})
	return int(t.get("defence", 0))


# ------------------------------------------------------------------ início
func _start_battles() -> void:
	var by_loc := {}
	var fighting := war.tags_at_war()
	if fighting.is_empty() and battles.is_empty():
		return
	for a in army.armies.values():
		if a.has("aboard") or a.get("exiled", false):
			continue                  # embarcado numa frota ou exilado (não luta)
		if not fighting.has(a["tag"]) and not battles.has(int(a["loc"])):
			continue
		if a.get("retreat", false) or not a["path"].is_empty() and int(a["days"]) > 0:
			continue
		var pid := int(a["loc"])
		if not by_loc.has(pid):
			by_loc[pid] = []
		by_loc[pid].append(a)
	for pid in by_loc:
		var list: Array = by_loc[pid]
		if battles.has(pid):
			_join(battles[pid], list)
			continue
		if list.size() < 2:
			continue
		# dois lados: os amigos do primeiro e os inimigos dele
		var first: String = list[0]["tag"]
		var s0 := []
		var s1 := []
		for a in list:
			if a["tag"] == first or not war.hostile(first, a["tag"]):
				if not _hostile_to_any(a["tag"], list, first):
					s0.append(a)
			elif war.hostile(first, a["tag"]):
				s1.append(a)
		if s0.is_empty() or s1.is_empty():
			continue
		# atacante = quem chegou por último
		var t0 := 0
		var t1 := 0
		for a in s0:
			t0 = maxi(t0, int(a.get("since", 0)))
		for a in s1:
			t1 = maxi(t1, int(a.get("since", 0)))
		var att := s0 if t0 >= t1 else s1
		var dfn := s1 if att == s0 else s0
		var cross := _crossing(att, pid)
		if army.siege and army.siege.fort_level(pid) > 0 and war.hostile(dfn[0]["tag"], war.controller_of(pid)):
			var tmp := att                # quem já estava lá cercava o forte: é o atacante, sem travessia
			att = dfn
			dfn = tmp
			cross = 0
		var b := {"pid": pid, "sides": [att.map(func(a): return int(a["id"])), dfn.map(func(a): return int(a["id"]))],
				"day": 0, "start_men": [_men(att), _men(dfn)], "losses": [0.0, 0.0], "rolls": [0, 0], "phase": "fire",
				"tags": [att[0]["tag"], dfn[0]["tag"]], "cross": cross}
		battles[pid] = b
		for a in att + dfn:
			a["path"] = []                # quem está em batalha para
		battle_started.emit(pid)


func _hostile_to_any(tag: String, list: Array, first: String) -> bool:
	return false if tag == first else war.hostile(tag, first)


func _join(b: Dictionary, list: Array) -> void:
	for a in list:
		var id := int(a["id"])
		if id in b["sides"][0] or id in b["sides"][1] or a.get("retreat", false):
			continue
		for s in 2:
			if not war.hostile(a["tag"], b["tags"][s]) and war.hostile(a["tag"], b["tags"][1 - s]):
				b["sides"][s].append(id)
				a["path"] = []
				break


func _men(list: Array) -> float:
	var s := 0.0
	for a in list:
		s += army.strength(a)
	return s


# ------------------------------------------------------------------ dia de batalha
func _on_day() -> void:
	_start_battles()
	for pid in battles.keys():
		_step(battles[pid])


## Regimentos de um lado que ainda lutam: [[reg, tag, unidade], ...].
func _regs(ids: Array) -> Array:
	var out := []
	for id in ids:
		var a: Dictionary = army.armies.get(id, {})
		if a.is_empty():
			continue
		for r in a["regs"]:
			if float(r["str"]) > 0.0 and float(r.get("morale", 0.0)) > 0.0:
				if not r.has("uid"):
					_uid += 1
					r["uid"] = _uid
				out.append([r, a["tag"], map.units.get(r["unit"], {})])
	return out


var _uid := 0                          # número de cada regimento, para achá-lo nas filas da batalha
const TACTICS_BASE := 0.5              # táticas no nível 0 (wiki, Military tactics)


## Penalidade de travessia do atacante: 2 vindo do mar ou por um estreito, 1 cruzando um rio (se um vem assim, vale para todos).
func _crossing(att: Array, pid: int) -> int:
	var worst := 0
	for a in att:
		var from := int(a.get("prev", -1))
		if from < 0 or from == pid:
			continue
		if map.provinces[from]["sea"]:
			worst = maxi(worst, int(Eu4Data.define("NMilitary", "SEA_LANDING_PENALTY", 2)))
		elif not map.provinces[from].get("neighbors", []).any(func(n): return int(n) == pid):
			worst = maxi(worst, int(Eu4Data.define("NMilitary", "STRAIT_CROSSING_PENALTY", 2)))
		elif river_between(from, pid):
			worst = maxi(worst, int(Eu4Data.define("NMilitary", "RIVER_CROSSING_PENALTY", 1)))
	return worst


## Há um rio entre as duas províncias? Vê se uma linha de rio do mapa corta o segmento entre os centros (APROXIMAÇÃO: o EU4 usa
## os pixels da fronteira).
var _river_cache := {}
var _river_box := []


func river_between(a: int, b: int) -> bool:
	var key := "%d|%d" % [mini(a, b), maxi(a, b)]
	if _river_cache.has(key):
		return _river_cache[key]
	if _river_box.is_empty():
		for l in map.river_lines:
			var r := Rect2(float(l[1]), float(l[2]), 0.0, 0.0)
			for k in range(3, l.size() - 1, 2):
				r = r.expand(Vector2(float(l[k]), float(l[k + 1])))
			_river_box.append(r.grow(1.0))
	var ca: Array = map.provinces[a]["center"]
	var cb: Array = map.provinces[b]["center"]
	var p := Vector2(float(ca[0]), float(ca[1]))
	var q := Vector2(float(cb[0]), float(cb[1]))
	var box := Rect2(p, Vector2.ZERO).expand(q).grow(1.0)
	var hit := false
	for i in _river_box.size():
		if hit:
			break
		if not box.intersects(_river_box[i]):
			continue
		var l: Array = map.river_lines[i]
		for k in range(1, l.size() - 3, 2):
			if Geometry2D.segment_intersects_segment(p, q, Vector2(float(l[k]), float(l[k + 1])), Vector2(float(l[k + 2]), float(l[k + 3]))) != null:
				hit = true
				break
	_river_cache[key] = hit
	return hit


## Números do país que valem no dia, lidos uma vez (com os traços do general `gm`).
func _side_stats(tag: String, phase: String, gm: Dictionary, terrain: String) -> Dictionary:
	var m := func(k: String) -> float: return power.modifier(tag, k) + _gm(gm, k)
	var disc := maxf(0.0, 1.0 + float(m.call("discipline")))
	var flank := 1.0 + tech_value(tag, "maneuver_value")
	var out := {"disc": disc, "tactics": maxf(0.05, (TACTICS_BASE + tech_value(tag, "military_tactics") + power.modifier(tag, "military_tactics")) * disc),
			"dmg": maxf(0.0, 1.0 + float(m.call(phase + "_damage"))), "recv": maxf(0.0, 1.0 + float(m.call(phase + "_damage_received"))),
			"mdmg": maxf(0.0, 1.0 + float(m.call("morale_damage"))), "mrecv": maxf(0.0, 1.0 + float(m.call("morale_damage_received"))),
			"morale": army.max_morale(tag), "back": 0.5 * (1.0 + float(m.call("backrow_artillery_damage"))),
			"ratio": float(_rules.get("base_values", {}).get("cav_to_inf_ratio", 0.5)) + power.modifier(tag, "cav_to_inf_ratio"), "steppe": terrain == "steppe"}
	for t in Army.TYPES:
		out["tech_" + t] = tech_value(tag, t + "_" + phase) + power.modifier(tag, t + "_" + phase)
		out["power_" + t] = maxf(0.0, 1.0 + float(m.call(t + "_power")))
	out["range_infantry"] = flank
	out["range_cavalry"] = 2.0 * flank * (1.0 + power.modifier(tag, "cavalry_flanking"))
	out["range_artillery"] = 2.0 * flank
	return out


## Filas de um lado: "front" e "back" = [uid ou 0] × largura, alinhadas com as do inimigo. Na primeira vez arruma todos; depois
## tira quem saiu e põe a reserva nos lugares vagos.
func _line_up(line: Dictionary, regs: Array, w: int, enemy_front: int, maneuver: int) -> void:
	var by := {"infantry": [], "cavalry": [], "artillery": []}
	var alive := {}
	for x in regs:
		alive[int(x[0]["uid"])] = true
	var first := not line.has("front")
	if first:
		line["front"] = []
		line["back"] = []
	var placed := {}
	for k in ["front", "back"]:
		var l: Array = line[k]
		l.resize(w)
		for i in w:
			l[i] = int(l[i]) if l[i] != null and alive.has(int(l[i])) else 0
			if l[i] != 0:
				placed[l[i]] = true
	for x in regs:
		if not placed.has(int(x[0]["uid"])):
			by[x[0]["type"]].append(int(x[0]["uid"]))
	var front: Array = line["front"]
	var back: Array = line["back"]
	var inf: Array = by["infantry"]
	var cav: Array = by["cavalry"]
	var art: Array = by["artillery"]
	var order := _center_out(w)
	if first:
		# com infantaria de sobra, a cavalaria fica com as 2 posições de cada ponta (APROXIMAÇÃO: o número é do motor)
		var ncav := mini(cav.size(), maxi(w - inf.size(), 4))
		var ninf := mini(inf.size(), w - ncav)
		var n := 0
		for i in ninf:
			front[order[n]] = inf.pop_front()
			n += 1
		for i in ncav:
			front[order[n]] = cav.pop_front()
			n += 1
		while not art.is_empty() and n < w and art.size() > n:      # mais canhões que frente: vão para ela até igualar
			front[order[n]] = art.pop_front()
			n += 1
		for i in order:
			if not art.is_empty() and front[i] != 0:
				back[i] = art.pop_front()
		return
	for i in order:
		if front[i] == 0:
			if not inf.is_empty():
				front[i] = inf.pop_front()
			elif not cav.is_empty():
				front[i] = cav.pop_front()
	var nf := front.filter(func(u): return u != 0).size()
	for i in order:
		if nf >= enemy_front:
			break
		if front[i] != 0:
			continue
		if not art.is_empty():
			front[i] = art.pop_front()
			nf += 1
		elif back[i] != 0:                  # sem reserva: o canhão de trás passa à frente
			front[i] = back[i]
			back[i] = 0
			nf += 1
	var quota := int(Eu4Data.define("NMilitary", "BACK_LINE_REINFORCE_SPEED", 2)) + maneuver / 2
	for i in order:
		if quota <= 0 or art.is_empty():
			break
		if back[i] == 0:
			back[i] = art.pop_front()
			quota -= 1


## Posições do meio para as pontas.
var _orders := {}


func _center_out(w: int) -> Array:
	if not _orders.has(w):
		var l := range(w)
		l.sort_custom(func(a, b): return absf(a - w / 2.0 + 0.25) < absf(b - w / 2.0 + 0.25))
		_orders[w] = l
	return _orders[w]


## Posição do alvo: o da frente; sem ninguém ali, o mais perto dentro do alcance (−1 = nenhum).
static func _target(front: Array, i: int, reach: int) -> int:
	if front[i] != 0:
		return i
	for d in range(1, reach + 1):
		if i - d >= 0 and front[i - d] != 0:
			return i - d
		if i + d < front.size() and front[i + d] != 0:
			return i + d
	return -1


func _step(b: Dictionary) -> void:
	var day := int(b["day"])
	var len := int(_rule("days_per_phase", 3))
	var phase := "fire" if (day / len) % 2 == 0 else "shock"
	b["phase"] = phase
	var regs := [_regs(b["sides"][0]), _regs(b["sides"][1])]
	if regs[0].is_empty() or regs[1].is_empty():
		_rout(b, 0 if regs[0].is_empty() else 1)
		return
	var w := maxi(width(b["tags"][0]), width(b["tags"][1]))
	if day == 0:
		var men0 := [_men_ids(b["sides"][0]), _men_ids(b["sides"][1])]
		for s in 2:
			if men0[s] >= men0[1 - s] * _rule("overrun_factor", 10) and regs[1 - s].size() < w:
				_end(b, s, true)
				return
	if day % len == 0 or not b.has("dice"):      # um dado por lado em cada fase
		var faces := int(_rule("combat_dice_side", 10))
		b["dice"] = [_rng.randi_range(0, faces - 1), _rng.randi_range(0, faces - 1)]
	b["rolls"] = b["dice"].duplicate()
	var terr_name := str(map.terrains.get(map.provinces[int(b["pid"])].get("terrain", ""), {}).get("eu4", ""))
	var gen := [{}, {}]
	if leaders:
		gen = [leaders.best_of(b["sides"][0]), leaders.best_of(b["sides"][1])]
	var gp := [int(gen[0].get(phase, 0)), int(gen[1].get(phase, 0))]
	var man := [int(gen[0].get("maneuver", 0)), int(gen[1].get("maneuver", 0))]
	b["leaders"] = [str(gen[0].get("name", "")), str(gen[1].get("name", ""))]
	var gm := [leaders.trait_mods(gen[0]) if leaders else {}, leaders.trait_mods(gen[1]) if leaders else {}]
	var penalty := _terrain_defence(int(b["pid"])) + (int(b.get("cross", 0)) if man[0] <= man[1] else 0)
	if not b.has("lines"):
		b["lines"] = [{}, {}]
	var stats := {}                       # "lado|país" -> números do dia
	var by := [{}, {}]                    # uid -> [reg, país, unidade]
	var avg := [0.0, 0.0]                 # média da moral máxima de cada lado
	for s in 2:
		for x in regs[s]:
			by[s][int(x[0]["uid"])] = x
			var k := "%d|%s" % [s, x[1]]
			if not stats.has(k):
				stats[k] = _side_stats(x[1], phase, gm[s], terr_name)
			avg[s] += float(stats[k]["morale"])
		avg[s] /= regs[s].size()
	for s in 2:
		var ef: int = b["lines"][1 - s].get("front", []).filter(func(u): return u != null and u != 0).size()
		_line_up(b["lines"][s], regs[s], w, ef, man[s])
	# falta de apoio: cavalaria demais na frente baixa as táticas dela
	var support := [1.0, 1.0]
	for s in 2:
		var cav := 0.0
		var all := 0.0
		for u in b["lines"][s]["front"]:
			if u != 0:
				var x: Array = by[s][u]
				all += float(x[0]["str"])
				if x[0]["type"] == "cavalry":
					cav += float(x[0]["str"])
		var st: Dictionary = stats.get("%d|%s" % [s, b["tags"][s]], {})
		if all > 0.0 and not st.is_empty() and cav / all > float(st["ratio"]):
			support[s] = maxf(0.1, 1.0 - (cav / all - float(st["ratio"])) * (1.0 if st["steppe"] else 0.5))
	# dano dos dois lados ao mesmo tempo
	var hits := [{}, {}]                  # uid -> [homens, moral]
	var length := 1.0 + _rule("war_length_damage_modifier", 0.01) * (day + 1)
	for s in 2:
		var o := 1 - s
		var ef: Array = b["lines"][o]["front"]
		var eb: Array = b["lines"][o]["back"]
		var roll := int(b["dice"][s]) - (penalty if s == 0 else 0) + maxi(0, int(gp[s]) - int(gp[o]))
		for row in ["front", "back"]:
			var mine: Array = b["lines"][s][row]
			for i in w:
				if mine[i] == 0:
					continue
				var x: Array = by[s][mine[i]]
				var r: Dictionary = x[0]
				var ty: String = r["type"]
				var st: Dictionary = stats["%d|%s" % [s, x[1]]]
				var full := float(r["str"])
				var reach := floori(float(st["range_" + ty]) * (1.0 if full >= 0.75 else (0.75 if full >= 0.5 else (0.5 if full >= 0.25 else 0.25))))
				var t := _target(ef, i, reach)
				if t < 0:
					continue
				var y: Array = by[o][ef[t]]
				var so: Dictionary = stats["%d|%s" % [o, y[1]]]
				var u: Dictionary = x[2]
				var e: Dictionary = y[2]
				var cover := {}                   # a artilharia atrás do alvo dá metade dos pips defensivos
				if eb[t] != 0:
					cover = by[o][eb[t]][2]
				var pip := int(u.get("offensive_" + phase, 0)) - int(e.get("defensive_" + phase, 0)) - int(cover.get("defensive_" + phase, 0)) / 2
				var mpip := pip + int(u.get("offensive_morale", 0)) - int(e.get("defensive_morale", 0)) - int(cover.get("defensive_morale", 0)) / 2
				var tac: float = float(so["tactics"]) * (support[o] if y[0]["type"] == "cavalry" else 1.0)
				var mult: float = full * float(st["tech_" + ty]) / tac * float(st["power_" + ty]) * float(st["disc"]) * length
				if row == "back":
					mult *= float(st["back"])
				if y[0]["type"] == "artillery":
					mult *= 2.0                   # artilharia na frente leva o dobro
				var men := maxf(15.0, 15.0 + 5.0 * (roll + pip)) * mult * float(st["dmg"]) * float(so["recv"])
				var mor := maxf(15.0, 15.0 + 5.0 * (roll + mpip)) * mult * float(st["mdmg"]) * float(so["mrecv"]) * float(st["morale"]) / 540.0
				var h: Array = hits[o].get_or_add(ef[t], [0.0, 0.0])
				h[0] += men
				h[1] += mor
	var daily := _rule("battle_daily_morale_damage", 0.01)
	var rest := float(Eu4Data.define("NMilitary", "RESERVE_DAILY_MORALE_DAMAGE", 0.02))
	var backm := float(Eu4Data.define("NMilitary", "BACK_LINE_MORALE_DAMAGE_TAKEN_MODIFIER", 0.4))
	for s in 2:
		var line: Dictionary = b["lines"][s]
		var out := {}                     # moral perdida por quem está na linha
		for i in w:
			var f: int = line["front"][i]
			var hit := 0.0
			if f != 0:
				var h: Array = hits[s].get(f, [0.0, 0.0])
				var r: Dictionary = by[s][f][0]
				var lost := minf(float(r["str"]) * 1000.0, float(h[0]))
				r["str"] = float(r["str"]) - lost / 1000.0
				b["losses"][s] = float(b["losses"][s]) + lost
				hit = float(h[1])
				out[f] = hit + daily * avg[1 - s]
			if line["back"][i] != 0:
				out[line["back"][i]] = hit * backm + daily * avg[1 - s]
		for uid in by[s]:
			var r: Dictionary = by[s][uid][0]
			r["morale"] = maxf(0.0, float(r.get("morale", 0.0)) - float(out.get(uid, rest * avg[1 - s])))
	b["day"] = day + 1
	for s in 2:                           # regimentos sem homens somem
		for id in b["sides"][s]:
			var a: Dictionary = army.armies.get(id, {})
			if not a.is_empty():
				a["regs"] = a["regs"].filter(func(r): return float(r["str"]) > 0.001)
	army.mark_dirty()
	var alive := [_regs(b["sides"][0]).size(), _regs(b["sides"][1]).size()]
	if alive[0] == 0 or alive[1] == 0:
		_rout(b, 0 if alive[0] == 0 else 1)


## O lado `l` ficou sem ninguém para lutar: antes de poder recuar e com menos da metade dos homens do outro, é aniquilado.
func _rout(b: Dictionary, l: int) -> void:
	_end(b, 1 - l, int(b["day"]) <= int(Eu4Data.define("NMilitary", "CANNOT_RETREAT_DAYS", 12)) \
			and _men_ids(b["sides"][l]) * 2.0 <= _men_ids(b["sides"][1 - l]))


static func _gm(m: Dictionary, k: String) -> float:
	return float(m.get(k, 0.0))


func _men_ids(ids: Array) -> float:
	var s := 0.0
	for id in ids:
		var a: Dictionary = army.armies.get(id, {})
		if not a.is_empty():
			s += army.strength(a)
	return s


## Fim da batalha: `w` = lado vencedor (0 atacante, 1 defensor).
func _end(b: Dictionary, w: int, overrun := false) -> void:
	var pid := int(b["pid"])
	battles.erase(pid)
	var l := 1 - w
	var wt: String = b["tags"][w]
	var lt: String = b["tags"][l]
	var losses: Array = b["losses"]
	for id in b["sides"][l]:
		var a: Dictionary = army.armies.get(id, {})
		if a.is_empty():
			continue
		if overrun or a["regs"].is_empty():
			if army.manpower:               # STACKWIPE_MANPOWER_RETURN_FRACTION (50%) dos que restavam voltam ao efetivo
				army.manpower.give_back(a["tag"], army.strength(a)
						* float(Eu4Data.define("NMilitary", "STACKWIPE_MANPOWER_RETURN_FRACTION", 0.5)))
			army.disband(id)
		else:
			army.retreat(id)
	for id in b["sides"][w]:
		var a: Dictionary = army.armies.get(id, {})
		if a.is_empty():
			continue
		if a["regs"].is_empty():
			army.disband(id)
			continue
		# quem vence recupera até metade da moral, conforme o tamanho do exército vencido
		var back := 0.5 * army.max_morale(a["tag"]) * clampf(float(b["start_men"][l]) / maxf(0.1, float(b["start_men"][w])), 0.0, 1.0)
		for r in a["regs"]:
			r["morale"] = minf(army.max_morale(a["tag"]), float(r.get("morale", 0.0)) + back)
	if army.siege:
		army.siege.battle_won(pid, b["sides"][w])
	var enemy_k := float(losses[l]) / 1000.0
	if war_exhaustion:
		for s in 2:
			war_exhaustion.add_losses(b["tags"][s], float(losses[s]) / 1000.0)
	if tradition:          # cada lado pelas baixas que causou ÷ homens com que começou
		for s in 2:
			var tg: String = b["tags"][s]
			var g := leaders.best_of(b["sides"][s]) if leaders else {}
			var extra := _gm(leaders.trait_mods(g), "army_tradition_from_battle") if leaders else 0.0
			tradition.add(tg, tradition.battle_gain(tg, float(losses[1 - s]), float(b["start_men"][s]), extra))
	if leaders:
		leaders.battle_won(b["sides"][w])
	if prestige:
		var wg := leaders.best_of(b["sides"][w]) if leaders else {}
		var gain := minf(_rule("prestige_from_land", 10), enemy_k / 2.0) \
				* maxf(0.0, 1.0 + power.modifier(wt, "prestige_from_land") + (_gm(leaders.trait_mods(wg), "prestige_from_land") if leaders else 0.0))
		prestige.add(wt, gain)
		prestige.add(lt, -gain / 2.0)
	war.add_battle(wt, lt, enemy_k)
	army.moved.emit()
	battle_ended.emit({"pid": pid, "name": map.provinces[pid]["name"], "winner": wt, "loser": lt,
			"attacker_won": w == 0, "losses": losses, "overrun": overrun, "tags": b["tags"], "days": b["day"]})
