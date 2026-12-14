class_name WarAI
extends RefCounted
## IA dos exércitos em guerra (todos os países menos o jogador), a cada 5 dias, para cada exército
## parado (sem batalha, sem retirada, sem cerco em andamento):
##  1. ataca o exército inimigo mais perto em terra do seu lado se for até 1,2× mais fraco que ele;
##  2. senão retoma a província própria (ou de aliado) ocupada mais perto;
##  3. senão, se o seu lado não for muito mais fraco (≥ 0,8× os homens do inimigo), vai cercar a
##     província inimiga mais perto que ainda não ocupou, evitando exércitos muito mais fortes;
##  4. senão fica onde está.
## Como descreve a wiki (Artificial intelligence): exércitos pequenos se juntam aos grandes do mesmo lado em vez de
## andar sozinhos (`_join_bigger`, junta se a província sustenta); o maior exército de quem tem HUNTER_FROM ou mais é o
## caçador (`_hunter`): protege os cercos do lado dele e procura exércitos inimigos onde estiverem; e o cerco começa pela
## província do objetivo de guerra.
## Usa marcha forçada quando pode e sobram pontos mil (`_force_march`).
## Súdito desleal (`Liberty.is_high`, attitude_disloyal do EU4: "not likely to offer much help in
## wars") só defende as próprias terras: não ataca nem socorre o suserano e os aliados (APROXIMAÇÃO).

const EVERY_DAYS := 5
const CANDIDATES := 12            # quantas províncias mais perto testam o caminho
const HUNTER_FROM := 3                # com quantos exércitos o país separa um caçador
const HUNTER_RANGE := 200.0           # px até onde o caçador procura inimigos
const SMALL := 0.4                    # exército menor que esta fração do maior do lado se junta a ele
const AI_FORCE_MARCH_RESERVE := 100   # pontos mil guardados antes de usar marcha forçada

var map: MapView
var clock: GameClock
var power: MonarchPower
var army: Army
var war: War
var liberty: Liberty
var navy: Navy                     # main.gd define (desembarque pelo mar)
var _tick := 0


func setup(m: MapView, c: GameClock, pw: MonarchPower, a: Army, w: War) -> void:
	map = m
	clock = c
	power = pw
	army = a
	war = w
	clock.day_passed.connect(_on_day)


func _on_day() -> void:
	_tick += 1
	if war.wars.is_empty() and war.rebel_wars.is_empty():
		return
	# cada exército pensa a cada EVERY_DAYS dias, no seu dia (id % EVERY_DAYS): o trabalho se espalha
	# pelos dias em vez de juntar todos os exércitos num dia só (travada a cada 5 dias)
	var slot := _tick % EVERY_DAYS
	var todo := []                        # um exército por vez, pela fila do relógio
	for a in army.armies.values():        # missão de caçar rebeldes (também do jogador)
		if a.get("hunt_rebels", false) and war.rebel_wars.has(a["tag"]) and int(a["id"]) % EVERY_DAYS == slot:
			todo.append([a, _hunt])
	var tags := {}
	for t in war.rebel_wars:              # donos com rebeldes caçam os exércitos deles
		if t != power.player:
			tags[t] = true
	for w in war.wars.values():
		for t in w["attackers"] + w["defenders"]:
			if t != power.player:
				tags[t] = true
	for t in tags:
		for a in army.armies_of(t):
			if int(a["id"]) % EVERY_DAYS == slot:
				todo.append([a, _think])
	for a in army.armies_of(War.REBELS):
		if int(a["id"]) % EVERY_DAYS == slot:
			todo.append([a, _think_rebel])
	clock.each(todo, func(x):
		if army.armies.has(int(x[0]["id"])):
			x[1].call(x[0]))


## Caçar rebeldes: o exército rebelde do país mais perto em terra dele, senão a província ocupada por
## rebeldes mais perto.
func _hunt(a: Dictionary) -> void:
	if not _idle(a):
		return
	var tag: String = a["tag"]
	var here := _center(int(a["loc"]))
	var targets := []
	for b in army.armies.values():
		if b["tag"] == War.REBELS and b.get("rebel_of", "") == tag and not b.get("retreat", false):
			targets.append(int(b["loc"]))
	if _go(a, targets, here):
		return
	targets = []
	for pid in war.controller:
		if war.controller[pid] == War.REBELS and map.provinces[pid].get("owner", "") == tag:
			targets.append(int(pid))
	_go(a, targets, here)


## Rebeldes: vão cercar a província do país deles mais perto que ainda não controlam (onde a força
## basta para o cerco).
func _think_rebel(a: Dictionary) -> void:
	if not _idle(a):
		return
	var o: String = a.get("rebel_of", "")
	if o == "":
		return
	var here := _center(int(a["loc"]))
	var mine := army.strength(a)
	var targets := []
	for p in map.provinces_of(o):
		var pid := int(p["id"])
		if war.controller_of(pid) == War.REBELS:
			continue
		if army.siege and mine < 3.0 * army.siege.garrison(pid):
			continue
		targets.append(pid)
	_go(a, targets, here)


func _idle(a: Dictionary) -> bool:
	if not a["path"].is_empty() or a.get("retreat", false) or a["regs"].is_empty():
		return false
	if army.combat and army.combat.in_battle(int(a["id"])):
		return false
	var s: Dictionary = army.siege.siege_at(int(a["loc"])) if army.siege else {}
	return s.is_empty() or s["tag"] != a["tag"]


## Exércitos por país no dia: tag -> [[id, província, força, recuando, embarcado], ...], contados uma vez (desempenho).
var _rows := {}
var _rows_tick := -1


func _table(tag: String) -> Array:
	if _rows_tick != _tick:
		_rows_tick = _tick
		_rows.clear()
		for b in army.armies.values():
			_rows.get_or_add(b["tag"], []).append([int(b["id"]), int(b["loc"]), army.strength(b), b.get("retreat", false), b.has("aboard")])
	return _rows.get(tag, [])


func _center(pid: int) -> Vector2:
	var c: Array = map.provinces[pid]["center"]
	return Vector2(c[0], c[1])


func _think(a: Dictionary) -> void:
	if not _idle(a) or a.has("aboard") or a.has("sortie") or army.low_morale(a):
		return
	var tag: String = a["tag"]
	var mine := army.strength(a)
	var here := _center(int(a["loc"]))
	var enemies := war.enemies_of(tag)
	var friends := {tag: true}
	var disloyal := liberty != null and liberty.is_high(tag)
	if not disloyal:
		for t in army.diplomacy.allies(tag):
			friends[t] = true
	# 1. exército inimigo em terra do nosso lado
	var targets := []
	for e in enemies:
		for b in _table(e):
			if not b[3] and b[2] <= mine * 1.2 and friends.has(map.provinces[b[1]]["owner"]):
				targets.append(b[1])
	if _go(a, targets, here):
		return
	var hunter := not disloyal and _is_hunter(a)
	if hunter and _hunter(a, friends, enemies, mine, here):
		return
	if not hunter and _join_bigger(a, friends, enemies, mine, here):
		return
	# 2. províncias nossas ocupadas
	targets = []
	for pid in war.controller:
		if friends.has(map.provinces[pid]["owner"]) and war.hostile(tag, war.controller[pid]):
			targets.append(int(pid))
	if _go(a, targets, here) or disloyal:
		return
	# 3. ofensiva
	var my_side := 0.0
	var their_side := 0.0
	var strong := {}
	for t in friends:
		for b in _table(t):
			my_side += b[2]
	for e in enemies:
		for b in _table(e):
			their_side += b[2]
			if b[2] > mine * 1.5:
				strong[b[1]] = true
	if my_side < their_side * 0.8:
		return
	targets = []
	for e in enemies:
		for p in map.provinces_of(e):
			var pid := int(p["id"])
			if strong.has(pid) or not war.hostile(tag, war.controller_of(pid)):
				continue
			if army.siege and mine < 3.0 * army.siege.garrison(pid):
				continue
			targets.append(pid)
	for w in war.wars_of(tag):             # o objetivo da guerra primeiro
		var g := int(w.get("goal_pid", -1))
		if g in targets and tag in w["attackers"] and _go(a, [g], here):
			return
	if not _go(a, targets, here) and navy:
		navy.ai_invade(a)                   # sem caminho por terra: pelo mar, se há frota no porto


func _is_hunter(a: Dictionary) -> bool:
	var rows := _table(a["tag"])
	if rows.size() < HUNTER_FROM:
		return false
	var mine := army.strength(a)
	for b in rows:
		if b[0] != int(a["id"]) and (b[2] > mine or (b[2] == mine and b[0] < int(a["id"]))):
			return false
	return true


## O caçador: exércitos inimigos que ameaçam um cerco do nosso lado (na província ou ao lado dela) primeiro, depois os
## outros até HUNTER_RANGE, desde que não sejam mais fortes.
func _hunter(a: Dictionary, friends: Dictionary, enemies: Array, mine: float, here: Vector2) -> bool:
	var guard := {}
	if army.siege:
		for pid in army.siege.sieges:
			if friends.has(army.siege.sieges[pid]["tag"]):
				guard[int(pid)] = true
				for n in map.provinces[pid].get("neighbors", []):
					guard[int(n)] = true
	var urgent := []
	var near := []
	for e in enemies:
		for b in _table(e):
			if b[3] or b[4] or b[2] > mine:
				continue
			if guard.has(b[1]):
				urgent.append(b[1])
			elif map.wrap_distance(_center(b[1]), here) <= HUNTER_RANGE:
				near.append(b[1])
	return _go(a, urgent, here) or _go(a, near, here)


## Exército pequeno: vai até o maior do lado dele que está na mesma guerra e, sendo do mesmo país, se junta a ele se a
## província sustenta os dois.
func _join_bigger(a: Dictionary, friends: Dictionary, enemies: Array, mine: float, here: Vector2) -> bool:
	var best := {}
	var best_d := INF
	for t in friends:
		if t != a["tag"] and not enemies.any(func(e): return war.hostile(t, e)):
			continue                             # aliado que não está nesta guerra
		for b in _table(t):
			if b[0] == int(a["id"]) or b[3] or b[4] or b[2] * SMALL < mine or not army.armies.has(b[0]):
				continue
			var d := map.wrap_distance(_center(b[1]), here)
			if d < best_d:
				best_d = d
				best = army.armies[b[0]]
	if best.is_empty():
		return false
	if int(best["loc"]) == int(a["loc"]):
		if best["tag"] == a["tag"] and best["path"].is_empty() \
				and a["regs"].size() + best["regs"].size() <= int(army.supply_limit(int(a["loc"]), a["tag"])):
			army.merge_into(int(a["id"]), int(best["id"]))
			return true
		return false                         # já está junto: segue as outras ordens
	return _go(a, [int(best["loc"])], here)


## Manda o exército para o alvo mais perto que tem caminho; devolve se mandou.
func _go(a: Dictionary, targets: Array, here: Vector2) -> bool:
	if targets.is_empty():
		return false
	var order := []                      # [distância, província]: ordena sem refazer a distância a cada comparação
	for t in targets:
		order.append([map.wrap_distance(_center(t), here), t])
	order.sort()
	for i in mini(CANDIDATES, order.size()):
		var pid: int = order[i][1]
		if pid == int(a["loc"]):
			return true                       # já está lá (vai cercar/lutar)
		if army.move(int(a["id"]), pid):
			_force_march(a)
			return true
	return false


## Marcha forçada da IA (APROXIMAÇÃO da decisão do motor): liga quando pode e os pontos mil cobrem
## o caminho todo guardando AI_FORCE_MARCH_RESERVE; desliga quando não cobrem.
func _force_march(a: Dictionary) -> void:
	var tag: String = a["tag"]
	var want: bool = army.may_force_march(tag) and power.points(tag, "mil") 			>= AI_FORCE_MARCH_RESERVE + army.force_march_cost(tag) * a["path"].size()
	if want != bool(a.get("force_march", false)):
		army.toggle_force_march(int(a["id"]))
