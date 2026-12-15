class_name Army
extends RefCounted
## Exércitos terrestres, regras do EU4:
##  - Regimento = 1000 homens de infantaria, cavalaria ou artilharia (a melhor unidade liberada
##    pela tecnologia militar do país, `TechWindow.current_units`), com força 0–1.
##  - Limite de força = (6 + 0,1 por desenvolvimento (modificador estático development) +
##    land_forcelimit) × (1 + land_forcelimit_modifier).
##  - Recrutar custa INFANTRY/CAVALRY/ARTILLERY_COST ducados (10/25/30) × (1 + <tipo>_cost) e
##    1000 de efetivo, e leva INFANTRY/CAVALRY/ARTILLERY_TIME dias (60/90/120) × (1 + recruitment_time)
##    numa província própria; o regimento entra no exército do país que estiver nela (ou num novo).
##  - Manutenção por mês = Σ custo × LAND_MAINTENANCE_FACTOR (0,25) ÷ 12 × (1 + 2% por nível da
##    tecnologia militar, LAND_TECH_MAINTENANCE_IMPACT) × (1 + land_maintenance_modifier) ×
##    (1 + inflação) × barra de manutenção; acima do limite de força, × (1 + 2 × excesso ÷ limite)
##    (LAND_FORCELIMIT_EXTRA_COST_FACTOR). Entra na despesa "army" da `Economy`.
##  - Reforço por mês: +MONTHLY_REINFORCE (10%) × (1 + reinforce_speed) × barra da força de cada
##    regimento, gastando o efetivo correspondente.
##  - Moral máxima = moral das tecnologias militares (land_morale) × (1 + land_morale) × barra.
##  - Em 1444 cada país começa com STARTING_ARMY_SIZE (75%) do limite de força na capital (um quarto
##    de cavalaria), sem gastar efetivo.
##  - Movimento: caminho mais curto (AStar2D pelos centros das províncias de terra vizinhas e
##    estreitos) só por províncias que o país pode entrar (próprias, sem dono, de aliados, súditos e
##    suseranos); cada passo leva distância ÷ (INFANTRY_SPEED × 5 px/dia × (1 + movement_speed))
##    × custo de movimento do terreno de destino (≈ 8 dias numa província plana).
##  - Guerra (`war`): pode entrar nas terras dos inimigos; batalhas em `Combat`, cercos em `Siege`.
##    Quem perde recua (`retreat`) para a província amiga mais perto, sem poder lutar até chegar.
##  - Moral de cada regimento (`morale`): recupera MORALE_RECOVERY_SPEED (15%) da máxima por mês
##    (+5% em território controlado pelo país) fora de batalha.
##  - Atrito por mês: com mais regimentos na província que o limite de suprimento (suprimento do
##    terreno, ou SUPPLYLIMIT_BASE_MULTIPLIER = 6, × (1 + 0,02 por desenvolvimento) + supply_limit das
##    tecnologias), perde-se (regimentos ÷ limite)% dos homens, até 5%; cercar soma SIEGE_ATTRITION (1%).
##  - Ainda sem generais; a IA de guerra fica em `WarAI`.

signal changed(tag: String)
signal moved                      # algum exército mudou de lugar (o mapa redesenha os marcadores)

const TYPES := ["infantry", "cavalry", "artillery"]
const BASE_FORCELIMIT := 6.0
const PX_PER_SPEED := 5.0         # px do mapa por dia para velocidade 1

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var manpower: Manpower
var diplomacy: Diplomacy
var armies := {}                  # id -> {id, tag, name, loc, regs: [{type, unit, str}], path, days, need}
var queue := {}                   # pid -> [{tag, type, left, total, paid}]
var budget := {}                  # tag -> 0..1 (barra de manutenção do exército)
var _next_id := 1
var _count := {}                  # tag -> exércitos já criados (para o nome)
var _reg_num := {}                # província -> regimentos já criados nela (nome do regimento)
var _army_names := {}             # tag -> army_names de common/countries do EU4 (cache)
var _rules := {}
var _terrain := {}                # id do terreno -> custo de movimento
var _astar := AStar2D.new()
var _native: RefCounted = null      # ImPathfinder (C++, native/) se a biblioteca existe; senão o AStar2D
var _native_owners := -1            # owner_version dos donos passados ao ImPathfinder
var _forts: Array = []              # províncias com forte das construções (zona de controle)
var _fort_version := -1
var war: War                      # main.gd define (guerras: entrar em terra inimiga)
var access: Access                # main.gd define (acesso militar)
var war_exhaustion: WarExhaustion # main.gd define (perdas por atrito somam cansaço)
var combat: Combat                # Combat.setup define
var siege: Siege                  # Siege.setup define
var autonomy: Autonomy            # main.gd define (limite de força × (1 − autonomia))
var rebels: Rebels                # main.gd define (agitação no prazo do recrutamento)
var leaders: Leaders              # main.gd define (traços dos generais: movement_speed, land_attrition)
var discovery: Discovery          # main.gd define (Terra Incógnita: só entra em terra de inimigo)
var _day := 0                     # dias desde o início (ordem de chegada nas províncias)
var _fl_version := -1
var _fl := {}                     # tag -> limite de força (cache até um dono mudar)
var _stats := {}                  # tag -> [regimentos, Σ custo base] (refeito quando `_dirty`)
var _dirty := true


func setup(m: MapView, c: GameClock, pw: MonarchPower, eco: Economy, mp: Manpower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	economy = eco
	manpower = mp
	diplomacy = d
	_rules = map.trade_rules
	for t in map.terrains:              # rótulo -> {eu4, movement_cost...}
		_terrain[t] = float(map.terrains[t].get("movement_cost", 1.0))
	_build_graph()
	_starting_armies()
	clock.day_passed.connect(_on_day)
	clock.month_passed.connect(_on_month)


func _rule(k: String, default: float) -> float:
	return float(_rules.get(k, default))


# ------------------------------------------------------------------ limite de força e custos
## Limite de força (wiki do EU4, Force limit): (6 de base + Σ províncias (0,1 por desenvolvimento + construções + cereais) ×
## (1 − autonomia) + parte dos súditos + efeitos (súdito −3, +1 por vassalo ou marca, imperador +0,5 por membro)) × (1 +
## land_forcelimit_modifier).
func force_limit(tag: String) -> float:
	var ver := map.owner_version * 100000 + (autonomy.version if autonomy else 0)
	if _fl_version != ver:
		_fl_version = ver
		_fl.clear()
	if not _fl.has(tag):                  # só o país pedido (todos de uma vez pesavam a cada mudança)
		var per_dev := float(_rules.get("statics", {}).get("development", {}).get("land_forcelimit", 0.1))
		var sum := 0.0
		for p in map.provinces_of(tag):
			if not p["sea"]:
				sum += (float(p["development"]) * per_dev + map.building_mod(p, "land_forcelimit")) \
						* (1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0))      # construções, cereais
		_fl[tag] = sum
	var subs := power.subject_mods.force_limit_from(tag, "forcelimit_to_overlord", "land_forcelimit", force_limit,
			power.modifier(tag, "vassal_forcelimit_bonus")) if power.subject_mods else 0.0
	return maxf(1.0, (BASE_FORCELIMIT + float(_fl.get(tag, 0.0)) + subs + power.modifier(tag, "land_forcelimit")) \
			* maxf(0.0, 1.0 + power.modifier(tag, "land_forcelimit_modifier")))


## [regimentos, Σ custo] do país: os regimentos por tipo são contados numa passada só (`_counts`), o custo
## (que lê modificadores) é feito só para o país pedido.
var _counts := {}                 # tag -> {tipo: [regimentos, força somada]}


func _stat(tag: String) -> Array:
	if _dirty:
		_dirty = false
		_stats.clear()
		_counts.clear()
		for a in armies.values():
			var ct: Dictionary = _counts.get_or_add(a["tag"], {})
			for r in a["regs"]:
				var c: Array = ct.get_or_add(r["type"], [0, 0.0])
				c[0] += 1
				c[1] += float(r["str"])
	if not _stats.has(tag):
		var n := 0
		var cost := 0.0
		var by: Dictionary = _counts.get(tag, {})
		for t in by:
			n += by[t][0]
			cost += by[t][1] * reg_cost(tag, t)
		_stats[tag] = [n, cost]
	return _stats[tag]


func regiments(tag: String) -> int:
	return int(_stat(tag)[0]) + queued(tag)


func queued(tag: String) -> int:
	var n := 0
	for pid in queue:
		for q in queue[pid]:
			if q["tag"] == tag:
				n += 1
	return n


## Preço do regimento (wiki do EU4, Army): base × (1 + <tipo>_cost + global_regiment_cost + 1% por ponto de inflação +
## local_regiment_cost da província), no mínimo 20%.
func reg_cost(tag: String, type: String, pid := -1) -> float:
	var base := _rule(type + "_cost", {"infantry": 10.0, "cavalry": 25.0, "artillery": 30.0}[type])
	var f := 1.0 + power.modifier(tag, type + "_cost") + power.modifier(tag, "global_regiment_cost") + economy.inflation_of(tag) * 0.01
	if pid >= 0:
		f += map.building_mod(map.provinces[pid], "local_regiment_cost")
	return base * maxf(0.2, f)


## Prazo: base × (1 + global_regiment_recruit_speed do país (cansaço +2% por ponto, ideias...) + da província: −2% por imposto
## base, +10% por ponto de agitação positiva, +20% com o porto bloqueado, construções).
func reg_days(tag: String, type: String, pid := -1) -> int:
	var base := _rule(type + "_time", {"infantry": 60.0, "cavalry": 90.0, "artillery": 120.0}[type])
	var f := 1.0 + power.modifier(tag, "global_regiment_recruit_speed")
	if pid >= 0:
		var p: Dictionary = map.provinces[pid]
		f += map.building_mod(p, "regiment_recruit_speed") - 0.02 * float(p.get("base_tax", 0))
		if rebels and rebels.unrest:
			f += 0.1 * maxf(0.0, rebels.unrest.of(pid))
		if economy.navy and economy.navy.is_blockaded(pid):
			f += 0.2
	return maxi(1, roundi(base * maxf(0.05, f)))


func budget_of(tag: String) -> float:
	return float(budget.get(tag, 1.0))


## Barra de manutenção do exército: de MIN_ARMY_MAINTENANCE (10%) a 100%.
func set_budget(tag: String, v: float) -> void:
	budget[tag] = clampf(v, _rule("min_army_maintenance", 0.1), 1.0)
	economy.invalidate(tag)
	_changed(tag)


## Manutenção por mês com a barra em 100% (para a dica) ou com a barra atual.
func maintenance(tag: String, full := false) -> float:
	var s := float(_stat(tag)[1])
	if s == 0.0:
		return 0.0
	var m := s * _rule("land_maintenance_factor", 0.25) / 12.0
	m *= 1.0 + _rule("land_tech_maintenance_impact", 0.02) * TechWindow.level_of(map, tag, "mil", power)
	m *= maxf(0.1, 1.0 + power.modifier(tag, "land_maintenance_modifier"))
	var fl := force_limit(tag)
	var n := float(_stat(tag)[0])
	if fl > 0.0 and n > fl:
		m *= 1.0 + _rule("land_forcelimit_extra_cost_factor", 2.0) * (n - fl) / fl
	return m if full else m * budget_of(tag)          # a inflação já está no preço do regimento


func max_morale(tag: String) -> float:
	var lvl := TechWindow.level_of(map, tag, "mil", power)
	var base := 0.0
	var techs: Array = map.technologies.get("mil", [])
	for i in mini(lvl + 1, techs.size()):
		base += float(techs[i].get("modifiers", {}).get("land_morale", 0.0))
	if base == 0.0:
		base = 2.0
	return maxf(_rule("unit_type_change_max_morale", 0.51), base * (power.modifier(tag, "land_morale") + budget_of(tag)))


## Melhor unidade de cada tipo que o país já liberou: tipo -> {id, name, ...}.
func units(tag: String) -> Dictionary:
	return TechWindow.current_units(map, tag, power)


# ------------------------------------------------------------------ exércitos
func armies_of(tag: String) -> Array:
	var out := []
	for a in armies.values():
		if a["tag"] == tag:
			out.append(a)
	return out


func armies_at(pid: int) -> Array:
	var out := []
	for a in armies.values():
		if int(a["loc"]) == pid:
			out.append(a)
	return out


func strength(a: Dictionary) -> float:     # em milhares de homens
	var s := 0.0
	for r in a["regs"]:
		s += float(r["str"])
	return s


func count(a: Dictionary, type: String) -> int:
	var n := 0
	for r in a["regs"]:
		if r["type"] == type:
			n += 1
	return n


func _new_army(tag: String, pid: int) -> Dictionary:
	_count[tag] = int(_count.get(tag, 0)) + 1
	var a := {"id": _next_id, "tag": tag, "name": _pick_army_name(tag, pid), "loc": pid, "regs": [],
			"path": [], "days": 0, "need": 0, "since": _day, "retreat": false}
	armies[_next_id] = a
	_next_id += 1
	return a


## Sufixo ordinal do EU4 (localização ST/ND/RD/TH: 1st, 2nd, 3rd, 4th, 11th...).
static func ordinal(n: int) -> String:
	var k := "TH"
	if n % 100 < 11 or n % 100 > 13:
		k = {1: "ST", 2: "ND", 3: "RD"}.get(n % 10, "TH")
	return Loc.t(k, {"ST": "st", "ND": "nd", "RD": "rd", "TH": "th"}[k])


## Nome padrão do n-ésimo exército (ARMY_NAME do EU4: "$NUM$$ORDER$ Army").
static func army_name(n: int) -> String:
	if Loc.active():
		return Loc.f("ARMY_NAME", {"NUM": str(n), "ORDER": ordinal(n)}, "%d%s Army" % [n, ordinal(n)])
	return "%dº Exército" % n


## army_names do país (common/countries/<arquivo>.txt, achado por common/country_tags).
func _names_of(tag: String) -> Array:
	if _army_names.has(tag):
		return _army_names[tag]
	var out := []
	var file := ""
	for f in Eu4Data.folder("common/country_tags").values():
		for kv in f:
			if kv[0] == tag:
				file = str(kv[1]).get_file().get_basename()
				break
		if file != "":
			break
	for kv in Eu4Data.folder("common/countries").get(file, []):
		if kv[0] == "army_names" and kv[1] is Array:
			for it in kv[1]:
				out.append(str(it[1]))
			break
	_army_names[tag] = out
	return out


## Nome de um exército novo: o primeiro dos army_names do EU4 que o país ainda não usa ($PROVINCE$ =
## onde ele nasce); acabada a lista, ARMY_NAME com o número.
func _pick_army_name(tag: String, pid: int) -> String:
	var used := {}
	for a in armies.values():
		if a["tag"] == tag:
			used[a["name"]] = true
	for nm in _names_of(tag):
		var n: String = nm.replace("$PROVINCE$", str(map.provinces[pid]["name"]))
		if not used.has(n):
			return n
	var k := int(_count.get(tag, 1))
	while used.has(army_name(k)):
		k += 1
	return army_name(k)


func _reg(tag: String, type: String, home := -1, st := 1.0) -> Dictionary:
	var u: Dictionary = units(tag).get(type, {})
	var r := {"type": type, "unit": str(u.get("id", "")), "str": st, "morale": max_morale(tag)}
	if home >= 0:                     # província de origem e número (nome do regimento)
		_reg_num[home] = int(_reg_num.get(home, 0)) + 1
		r["home"] = home
		r["num"] = int(_reg_num[home])
	return r


## Nome do regimento como no EU4 (REGIMENT_NAME: "$HOME$'s $NUM$$ORDER$ Regiment").
func reg_name(r: Dictionary) -> String:
	if not r.has("home"):
		return ""
	var n := int(r["num"])
	var home: String = map.provinces[int(r["home"])]["name"]
	if Loc.active():
		return Loc.f("REGIMENT_NAME", {"HOME": home, "NUM": str(n), "ORDER": ordinal(n)},
				"%s's %d%s Regiment" % [home, n, ordinal(n)])
	return "%dº Regimento de %s" % [n, home]


func mark_dirty() -> void:
	_dirty = true


func _starting_armies() -> void:
	var size := _rule("starting_army_size", 0.75)
	for tag in map.countries:
		var cap := int(map.countries[tag].get("capital", -1))
		if cap < 0 or cap >= map.provinces.size() or map.provinces[cap]["owner"] != tag:
			continue
		var n := maxi(1, roundi(force_limit(tag) * size))
		var cav := n / 4 if units(tag).has("cavalry") else 0
		var a := _new_army(tag, cap)
		# origem dos regimentos: as províncias do país pelo efetivo base, em rodízio (APROXIMAÇÃO:
		# o EU4 não guarda de onde vêm os regimentos de 1444)
		var homes := map.provinces_of(tag)
		homes.sort_custom(func(x, y): return float(x.get("base_manpower", 0)) > float(y.get("base_manpower", 0)))
		for i in n:
			var home := int(homes[i % homes.size()]["id"]) if not homes.is_empty() else cap
			a["regs"].append(_reg(tag, "cavalry" if i < cav else "infantry", home))


## Motivo de não poder recrutar `type` em `pid` ("" = pode).
func why_not(tag: String, pid: int, type: String) -> String:
	if pid < 0 or pid >= map.provinces.size() or map.provinces[pid]["owner"] != tag:
		return Loc.s("Só nas suas províncias", "Only in your own provinces")
	if war and war.controller_of(pid) != tag:
		return Loc.s("A província está ocupada", "The province is occupied")
	if war and _enemy_at(tag, pid):
		return Loc.s("Há um exército inimigo na província", "There is an enemy army in the province")
	if map.provinces[pid].has("cores") and not (tag in map.provinces[pid]["cores"]):
		return Loc.s("A província não é um núcleo nosso", "The province is not one of our cores")
	if not units(tag).has(type):
		return Loc.s("Nenhuma unidade desse tipo liberada", "No unit of this type unlocked")
	if economy.money(tag) < reg_cost(tag, type, pid):
		return Loc.s("Faltam ducados (%d)", "Not enough ducats (%d)") % ceili(reg_cost(tag, type, pid))
	if manpower and manpower.of(tag) < _rule("inf_regiment_manpower_cost", 1.0):
		return Loc.s("Falta efetivo (1000 homens)", "Not enough manpower (1000 men)")
	return ""


func _enemy_at(tag: String, pid: int) -> bool:
	for a in armies_at(pid):
		if war.hostile(tag, a["tag"]):
			return true
	return false


## Província própria, controlada e sem inimigos para a IA recrutar (a capital, se puder).
func _safe_province(tag: String) -> int:
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap >= 0 and why_not(tag, cap, "infantry") == "":
		return cap
	for p in map.provinces_of(tag):
		if why_not(tag, int(p["id"]), "infantry") == "":
			return int(p["id"])
	return -1


func recruit(tag: String, pid: int, type: String) -> bool:
	if why_not(tag, pid, type) != "":
		return false
	var cost := reg_cost(tag, type, pid)
	economy.spend(tag, cost)
	if manpower:
		manpower.current[tag] = manpower.of(tag) - _rule("inf_regiment_manpower_cost", 1.0)
	var d := reg_days(tag, type, pid)
	if not queue.has(pid):
		queue[pid] = []
	queue[pid].append({"tag": tag, "type": type, "left": d, "total": d, "paid": cost})
	_changed(tag)
	return true


func cancel(pid: int, i: int) -> void:
	var q: Array = queue.get(pid, [])
	if i < 0 or i >= q.size():
		return
	var it: Dictionary = q[i]
	q.remove_at(i)
	if q.is_empty():
		queue.erase(pid)
	economy.treasury[it["tag"]] = economy.money(it["tag"]) + float(it["paid"])
	if manpower:
		manpower.current[it["tag"]] = manpower.of(it["tag"]) + _rule("inf_regiment_manpower_cost", 1.0)
	_changed(it["tag"])


func disband(id: int) -> void:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty():
		return
	armies.erase(id)
	_dirty = true
	moved.emit()
	_changed(a["tag"])


## Separa metade dos regimentos (de cada tipo) num exército novo no mesmo lugar.
func split(id: int) -> Dictionary:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty() or a["regs"].size() < 2:
		return {}
	# Como os prints do EU4 (França em 1444): o novo leva metade arredondada para cima (14 → 7, 7 → 4, 3 → 2);
	# de cavalaria e artilharia, piso(n × novos ÷ total), a infantaria completa; de cada tipo, os primeiros
	# da lista (o original fica com os últimos e o nome). APROXIMAÇÃO: regra tirada dos prints, não dos arquivos.
	var b := _new_army(a["tag"], int(a["loc"]))
	var total: int = a["regs"].size()
	var take := ceili(total / 2.0)
	var want := {}
	for ty in ["cavalry", "artillery"]:
		want[ty] = int(floor(float(count(a, ty)) * take / total))
	want["infantry"] = take - int(want["cavalry"]) - int(want["artillery"])
	for ty in TYPES:
		var mine := []
		for r in a["regs"]:
			if r["type"] == ty:
				mine.append(r)
		for i in mini(int(want[ty]), mine.size()):
			a["regs"].erase(mine[i])
			b["regs"].append(mine[i])
	while b["regs"].size() < take and a["regs"].size() > 1:      # pouca infantaria: completa com o que sobrou
		b["regs"].append(a["regs"].pop_front())
	moved.emit()
	_changed(a["tag"])
	return b


## Junta ao exército `id` os outros do mesmo país parados na mesma província.
func merge_here(id: int) -> void:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty():
		return
	for b in armies_at(int(a["loc"])):
		if b["id"] != id and b["tag"] == a["tag"] and b["path"].is_empty():
			a["regs"].append_array(b["regs"])
			armies.erase(b["id"])
	moved.emit()
	_changed(a["tag"])


## Junta o exército `id` ao exército `to`, do mesmo país e na mesma província (IA).
func merge_into(id: int, to: int) -> void:
	var a: Dictionary = armies.get(id, {})
	var b: Dictionary = armies.get(to, {})
	if a.is_empty() or b.is_empty() or a["tag"] != b["tag"] or a["loc"] != b["loc"] or id == to:
		return
	b["regs"].append_array(a["regs"])
	armies.erase(id)
	moved.emit()
	_changed(a["tag"])


# ------------------------------------------------------------------ movimento
func _center(pid: int) -> Vector2:
	var c: Array = map.provinces[pid]["center"]
	return Vector2(c[0], c[1])


func _build_graph() -> void:
	_astar = map.new_astar()          # com o mundo dando a volta, mede pela emenda
	for p in map.provinces:
		if not p["sea"]:
			_astar.add_point(int(p["id"]), _center(int(p["id"])), _terrain.get(p.get("terrain", ""), 1.0))
	for p in map.provinces:
		if p["sea"]:
			continue
		for n in p.get("neighbors", []):
			if _astar.has_point(int(n)) and not _astar.are_points_connected(int(p["id"]), int(n)):
				_astar.connect_points(int(p["id"]), int(n))
	for adj in map.adjacencies:       # estreitos
		var a := int(adj.get("from", -1))
		var b := int(adj.get("to", -1))
		if _astar.has_point(a) and _astar.has_point(b) and not _astar.are_points_connected(a, b):
			_astar.connect_points(a, b)
	_native = native_pathfinder(map, _astar)


## Busca de caminho em C++ (`ImPathfinder`, native/src/pathfinder.cpp) com os mesmos pontos, pesos e
## ligações do AStar2D `astar`; null sem a biblioteca (outro PC, editor sem compilar): fica o GDScript.
static func native_pathfinder(m: MapView, astar: AStar2D) -> RefCounted:
	if not ClassDB.class_exists("ImPathfinder"):
		return null
	var n := m.provinces.size()
	var pos := PackedVector2Array()
	pos.resize(n)
	var w := PackedFloat32Array()
	w.resize(n)
	var is_point := PackedByteArray()
	is_point.resize(n)
	var offsets := PackedInt32Array()
	offsets.resize(n + 1)
	var links := PackedInt32Array()
	for pid in n:
		offsets[pid] = links.size()
		if astar.has_point(pid):
			pos[pid] = astar.get_point_position(pid)
			w[pid] = astar.get_point_weight_scale(pid)
			is_point[pid] = 1
			for c in astar.get_point_connections(pid):
				links.append(c)
	offsets[n] = links.size()
	var pf: RefCounted = ClassDB.instantiate("ImPathfinder")
	pf.call("set_graph", pos, w, is_point, offsets, links, float(m.map_w) if m.wraps else 0.0)
	return pf


## Máscara por índice de país (MapView.country_index; 0 = sem dono) dos `tags`.
static func country_mask(m: MapView, tags) -> PackedByteArray:
	var mask := PackedByteArray()
	mask.resize(m.country_index.size() + 2)
	for t in tags:
		var i := 0 if t == "" else int(m.country_index.get(t, -1))
		if i >= 0 and i < mask.size():
			mask[i] = 1
	return mask


## Donos das províncias por índice de país (refeito quando um dono muda).
static func owner_indices(m: MapView) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(m.provinces.size())
	for p in m.provinces:
		var o: String = p["owner"]
		out[int(p["id"])] = 0 if o == "" else int(m.country_index.get(o, 0))
	return out


## Donos de províncias onde o país pode entrar: ele, aliados, súditos, suserano e os outros
## súditos do mesmo suserano ("" = sem dono também pode).
func allowed_owners(tag: String) -> Dictionary:
	var ok := {tag: true, "": true}
	if diplomacy == null:
		return ok
	for t in diplomacy.allies(tag):
		ok[t] = true
	if war:
		for t in war.enemies_of(tag):
			ok[t] = true
	for s in diplomacy.subjects(tag):         # [súdito, tipo]
		ok[s[0]] = true
	var top := diplomacy.top_overlord(tag)
	if top != "" and top != tag:
		ok[top] = true
		for s in diplomacy.subjects(top):
			ok[s[0]] = true
	if access:                                # acesso militar (o dos companheiros de guerra também vale)
		for t in access.mil_targets(tag):
			ok[t] = true
	return ok


func can_enter(tag: String, pid: int, army_id := -1) -> bool:
	if is_exiled(army_id):                # exilado: qualquer terra (wiki Land warfare#Exile)
		return not map.provinces[pid]["sea"] and _known_or_enemy(tag, pid)
	return allowed_owners(tag).has(map.provinces[pid]["owner"]) and (_known_or_enemy(tag, pid)
			or (leaders != null and leaders.explores(army_id)))


# ------------------------------------------------------------------ exílio
## Exílio (wiki Land warfare#Exile): na paz, o exército que está em terra sem acesso de paz fica exilado (`a["exiled"]`,
## bandeira negra no EU4): não luta, não cerca, não saqueia, não explora, atravessa qualquer terra sem acesso (as zonas
## de controle não o prendem) e sofre atrito. Deixa de ser exilado ao entrar em província que o país ou um súdito dele
## possui ou controla (não a do suserano) ou ao embarcar. A IA leva o exilado para a capital. Antes o exército era
## teleportado para a capital.
func is_exiled(id: int) -> bool:
	return id >= 0 and bool(armies.get(id, {}).get("exiled", false))


# ------------------------------------------------------------------ unir a outro exército
## Unir (wiki Land warfare#Attach to army; UNIT_ATTACH/ALLOW_ATTACH do EU4): o exército segue um exército amigo (aliado,
## súdito ou suserano) parado na mesma província e luta ao lado dele, sem ordens; soltar a qualquer hora fora de batalha
## (`detach`, ou mandar marchar). Exército unido não embarca; exilado não une (ALLOW_ATTACH_CANNOT_EXILED). Quem desliga
## `allow_attach` (`a["no_attach"]`) não recebe exércitos de amigos. APROXIMAÇÃO: a IA não se une a ninguém e não fica
## "mais ousada" com quem se une a ela; o seu próprio exército se junta pelo "Juntar" (merge), não pelo "Unir".
func attach_target(id: int) -> int:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty():
		return -1
	var friends := allowed_owners(a["tag"])
	var best := -1
	var best_s := -1.0
	for b in armies_at(int(a["loc"])):
		if int(b["id"]) == id or b["tag"] == a["tag"] or not friends.has(b["tag"]) or b.get("no_attach", false):
			continue
		if b.has("aboard") or b.get("exiled", false) or b.has("attached"):
			continue
		if strength(b) > best_s:
			best_s = strength(b)
			best = int(b["id"])
	return best


func why_not_attach(id: int) -> String:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty():
		return "?"
	if a.get("exiled", false):
		return Loc.t("ALLOW_ATTACH_CANNOT_EXILED", "Exércitos exilados não se unem.")
	if combat and combat.in_battle(id):
		return Loc.s("Em batalha", "In battle")
	if attach_target(id) < 0:
		return Loc.s("Nenhum exército amigo nesta província", "No friendly army in this province")
	return ""


func attach(id: int) -> bool:
	if why_not_attach(id) != "":
		return false
	armies[id]["attached"] = attach_target(id)
	armies[id]["path"] = []
	moved.emit()
	return true


func detach(id: int) -> void:
	if armies.has(id) and not (combat and combat.in_battle(id)):
		armies[id].erase("attached")
		moved.emit()


func toggle_allow_attach(id: int) -> void:
	if armies.has(id):
		if armies[id].get("no_attach", false):
			armies[id].erase("no_attach")
		else:
			armies[id]["no_attach"] = true
		changed.emit(armies[id]["tag"])


## Os unidos andam atrás de quem seguem (uma vez por dia, antes de andar).
func _follow() -> void:
	for a in armies.values():
		if not a.has("attached"):
			continue
		var b: Dictionary = armies.get(int(a["attached"]), {})
		if b.is_empty() or b.has("aboard") or not allowed_owners(a["tag"]).has(b["tag"]):
			a.erase("attached")
			continue
		if combat and combat.in_battle(int(a["id"])):
			continue
		var goal := int(b["path"][b["path"].size() - 1]) if not b["path"].is_empty() else int(b["loc"])
		if goal == int(a["loc"]) and a["path"].is_empty():
			continue
		if a["path"].is_empty() or int(a["path"][a["path"].size() - 1]) != goal:
			var path := find_path(a["tag"], int(a["loc"]), goal, int(a.get("prev", -1)), true, int(a["id"]))
			if not path.is_empty():
				a["path"] = path
				a["days"] = 0
				a["need"] = hop_days(a["tag"], int(a["loc"]), int(path[0]), int(a["id"]))


func _end_exile(a: Dictionary) -> void:
	if not a.get("exiled", false):
		return
	var tag: String = a["tag"]
	var pid := int(a["loc"])
	var mine := [tag]
	if diplomacy:
		mine.append_array(diplomacy.subjects(tag))
	if a.has("aboard") or map.provinces[pid]["owner"] in mine or (war and war.controller_of(pid) in mine):
		a.erase("exiled")


## Terra Incógnita: sem explorador/conquistador (o jogo ainda não tem) só se entra na terra de quem
## está em guerra com o país (HINT_TERRAINCOGNITA_TEXT do EU4).
func _known_or_enemy(tag: String, pid: int) -> bool:
	if discovery == null or discovery.knows(tag, pid):
		return true
	var o: String = map.provinces[pid]["owner"]
	return o != "" and war != null and war.hostile(tag, o)


## Província de terra desconhecida mais perto (em passos) que o país alcança de `from` andando por terra
## onde pode entrar; -1 se não houver (busca em largura; IA dos conquistadores).
func nearest_unknown(tag: String, from: int, max_steps := 60) -> int:
	if discovery == null or not _astar.has_point(from):
		return -1
	var known := discovery.known_of(tag)
	var ok := allowed_owners(tag)
	var seen := {from: 0}
	var q := [from]
	var i := 0
	while i < q.size():
		var x: int = q[i]
		i += 1
		if int(seen[x]) >= max_steps:
			continue
		for n in _astar.get_point_connections(x):
			if seen.has(n) or not ok.has(map.provinces[n]["owner"]):
				continue
			if known[n] == 0:
				return n
			seen[n] = int(seen[x]) + 1
			q.append(n)
	return -1


## Zona de controle (PROVINCE_IN_HOSTILE_FORT_ZONE_OF_CONTROL): províncias de terra vizinhas de um forte
## ativo (fort_level das construções, sem o +1 da capital nem os desativados) cujo controlador é hostil ao
## país. Entre duas províncias da zona não se anda (só para fora dela, para o forte ou de volta à província
## de onde veio, PREV_NO_ZOC_FORT_ICON); quem recua ignora. APROXIMAÇÃO: a zona vale para os vizinhos de
## qualquer dono.
## Preparação da busca por país, em cache até mudar o dia, um dono, as guerras ou as ocupações
## (zona de controle e máscaras do ImPathfinder; antes refeitas a cada busca de cada exército, ~105 ms/mês).
## APROXIMAÇÃO: uma aliança nova no meio do dia só entra nas buscas do dia seguinte.
var _prep := {}                       # tag -> {stamp, zoc, zmask, ok, en}
var _prep_stamp := ""


func _prep_of(tag: String) -> Dictionary:
	var stamp := "%d|%d|%d|%d|%d|%d" % [(clock.year * 10000 + clock.month * 100 + clock.day) if clock else 0,
			map.border_version, war.wars.size() if war else 0, war.controller.size() if war else 0,
			siege.mothballed.size() if siege else 0, access.version if access else 0]
	if stamp != _prep_stamp:
		_prep.clear()
		_prep_stamp = stamp
	if not _prep.has(tag):
		_prep[tag] = {}
	return _prep[tag]


func hostile_zoc(tag: String) -> Dictionary:
	var pr := _prep_of(tag)
	if not pr.has("zoc"):
		pr["zoc"] = _hostile_zoc(tag)
	return pr["zoc"]


func _hostile_zoc(tag: String) -> Dictionary:
	var z := {}
	if war == null or war.enemies_of(tag).is_empty():
		return z
	if _fort_version != map.owner_version:
		_fort_version = map.owner_version
		_forts = []
		for p in map.provinces:
			if not p["sea"] and map.building_mod(p, "fort_level") > 0.0:
				_forts.append(int(p["id"]))
	var forts := {}
	for f in _forts:
		if siege and siege.mothballed.has(f):
			continue
		if war.hostile(tag, war.controller_of(f)):
			forts[f] = true
	for f in forts:
		for n in map.provinces[f].get("neighbors", []):
			if not forts.has(int(n)) and _astar.has_point(int(n)):
				z[int(n)] = true
	return z


func in_hostile_zoc(tag: String, pid: int) -> bool:
	return hostile_zoc(tag).has(pid)


## Caminho de `from` até `to` (sem a origem); vazio se não houver. `prev` = província de onde o exército
## veio (pode voltar a ela mesmo na zona de controle); `zoc` falso ignora a zona (retirada).
func find_path(tag: String, from: int, to: int, prev := -1, zoc := true, army_id := -1) -> Array:
	if not _astar.has_point(from) or not _astar.has_point(to) or not can_enter(tag, to, army_id):
		return []
	var conq := leaders != null and leaders.explores(army_id)   # conquistador: entra na Terra Incógnita
	if is_exiled(army_id):                  # exilado: por qualquer terra, sem zona de controle
		zoc = false
	if _native:                        # C++: decide onde pode entrar sem desligar ponto por ponto
		if _native_owners != map.border_version:
			_native_owners = map.border_version
			_native.call("set_owners", owner_indices(map))
		var pr := _prep_of(tag)
		if not pr.has("ok"):              # máscaras do país, uma vez por dia (ver _prep_of)
			var zm := PackedByteArray()
			var z := hostile_zoc(tag)
			if not z.is_empty():
				zm.resize(map.provinces.size())
				for x in z:
					zm[int(x)] = 1
			pr["zmask"] = zm
			pr["ok"] = country_mask(map, allowed_owners(tag).keys())
			pr["en"] = country_mask(map, war.enemies_of(tag) if war else [])
		var kn := discovery.known_of(tag) if discovery and discovery.available() else PackedByteArray()
		if is_exiled(army_id):
			if not _exile_mask.has("ok") or int(_exile_mask.get("v", -1)) != map.country_index.size():
				var all := map.countries.keys()
				all.append("")
				_exile_mask = {"ok": country_mask(map, all), "v": map.country_index.size()}
			return Array(_native.call("find_path", from, to, _exile_mask["ok"], PackedByteArray(), kn, conq,
					PackedByteArray(), prev))
		return Array(_native.call("find_path", from, to, pr["ok"], pr["en"], kn, conq,
				pr["zmask"] if zoc else PackedByteArray(), prev))
	var cut := []
	if zoc:
		var z := hostile_zoc(tag)
		for x in z:
			for n in _astar.get_point_connections(x):
				if n > x and z.has(n) and not ((x == from and n == prev) or (n == from and x == prev)):
					_astar.disconnect_points(x, n)
					cut.append([x, n])
	var ok := allowed_owners(tag)
	var off := []
	var exiled := is_exiled(army_id)
	var known := discovery.known_of(tag) if discovery and discovery.available() else PackedByteArray()
	for id in _astar.get_point_ids():
		if id != from and ((not exiled and not ok.has(map.provinces[id]["owner"]))
				or (not conq and not known.is_empty() and known[id] == 0 and not _known_or_enemy(tag, id))):
			_astar.set_point_disabled(id, true)
			off.append(id)
	var path := _astar.get_id_path(from, to)
	for id in off:
		_astar.set_point_disabled(id, false)
	for c in cut:
		_astar.connect_points(c[0], c[1])
	var out := []
	for i in range(1, path.size()):
		out.append(int(path[i]))
	return out


func hop_days(tag: String, from: int, to: int, id := -1) -> int:
	var d := map.wrap_distance(_center(from), _center(to))     # pela emenda, se for mais perto
	var fm := float(Eu4Data.define("NMilitary", "FORCE_MARCH_FACTOR", 0.5)) \
			if id >= 0 and bool(armies.get(id, {}).get("force_march", false)) else 0.0
	var tp: Dictionary = map.provinces[to]
	var local := 0.0                         # local_hostile/friendly_movement_speed da chegada (devastação, terra arrasada)
	if not tp["sea"] and tp["owner"] != "":
		local = map.building_mod(tp, "local_hostile_movement_speed" if war and war.hostile(tag, tp["owner"])
				else "local_friendly_movement_speed")
	var speed := _rule("infantry_speed", 0.7) * PX_PER_SPEED * maxf(0.1, 1.0 + power.modifier(tag, "movement_speed")
			+ (leaders.army_mod(id, "movement_speed") if leaders and id >= 0 else 0.0) + fm + local)
	return maxi(1, roundi(d / speed * float(_terrain.get(map.provinces[to].get("terrain", ""), 1.0))))


# ------------------------------------------------------------------ marcha forçada
## Marcha forçada (FORCE_MARCH_IRO): liberada pela tecnologia que tem may_force_march nos `unlocks`
## (adm 15) ou pelo efeito enable_forced_march;
## velocidade × (1 + FORCE_MARCH_FACTOR 0,5) e PS_FORCE_MARCH (2) pontos mil por província percorrida
## (grátis com force_march_free); sem pontos, desliga. A recuperação de moral parada já é a regra de
## sempre (FORCED_MARCH_STATIONARY). A IA ainda não usa.
func may_force_march(tag: String) -> bool:
	if power.modifier(tag, "enable_forced_march") > 0.0 or power.modifier(tag, "may_force_march") > 0.0:
		return true
	for cat in map.technologies:
		var lvl := power.tech(tag, cat) if power.state.has(tag) else 0
		for t in map.technologies[cat]:
			if int(t["level"]) <= lvl and "may_force_march" in t.get("unlocks", []):
				return true
	return false


func force_march_cost(tag: String) -> int:
	if power.modifier(tag, "force_march_free") > 0.0:
		return 0
	return int(round(float(Eu4Data.define("NCountry", "PS_FORCE_MARCH", 2))))


## Missão de caçar rebeldes (enable_rebel_button do EU4, REBEL_SUPPRESSION_DESC): o exército persegue os
## rebeldes do país e retoma as províncias ocupadas por eles sozinho (`WarAI._hunt`).
func toggle_hunt_rebels(id: int) -> bool:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty() or a["tag"] == War.REBELS:
		return false
	a["hunt_rebels"] = not a.get("hunt_rebels", false)
	if a["tag"] == power.player:
		changed.emit(a["tag"])
	return true


func toggle_force_march(id: int) -> bool:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty():
		return false
	if not a.get("force_march", false) and not may_force_march(a["tag"]):
		return false
	a["force_march"] = not a.get("force_march", false)
	if not a["path"].is_empty():
		a["need"] = hop_days(a["tag"], int(a["loc"]), int(a["path"][0]), id)
	if a["tag"] == power.player:
		changed.emit(a["tag"])
	return true


func _pay_force_march(a: Dictionary) -> void:
	var cost := force_march_cost(a["tag"])
	if cost <= 0 or not power.state.has(a["tag"]):
		return
	if power.points(a["tag"], "mil") < cost:
		a["force_march"] = false
		return
	power.state[a["tag"]]["points"]["mil"] -= cost


func move(id: int, to: int) -> bool:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty() or a.get("retreat", false) or (combat and combat.in_battle(id)) or a.has("aboard"):
		return false
	if low_morale(a):
		return false
	a.erase("attached")                       # uma ordem de marcha solta o exército (detach)
	if to == int(a["loc"]):
		a["path"] = []
		moved.emit()
		return true
	var path := find_path(a["tag"], int(a["loc"]), to, int(a.get("prev", -1)), true, int(a["id"]))
	if path.is_empty():
		return false
	var keep_progress: bool = not a["path"].is_empty() and int(a["path"][0]) == int(path[0])
	a["path"] = path
	if not keep_progress:
		a["days"] = 0
		a["need"] = hop_days(a["tag"], int(a["loc"]), int(path[0]), int(a["id"]))
	moved.emit()
	return true


## Moral abaixo de LOW_MORALE_THRESHOLD (0,5): não recebe ordem de marcha até se recuperar (LOW_MORALE_DESC).
func low_morale(a: Dictionary) -> bool:
	return morale(a) < Eu4Data.define("NMilitary", "LOW_MORALE_THRESHOLD", 0.5)


## Dias até chegar ao fim do caminho.
func eta(a: Dictionary) -> int:
	if a["path"].is_empty():
		return 0
	var d := int(a["need"]) - int(a["days"])
	var prev := int(a["path"][0])
	for i in range(1, a["path"].size()):
		d += hop_days(a["tag"], prev, int(a["path"][i]), int(a["id"]))
		prev = int(a["path"][i])
	return d


func _on_day() -> void:
	_day += 1
	_ai_budget()
	_follow()
	var any := false
	for a in armies.values():
		if a["path"].is_empty():
			continue
		any = true                    # a posição no mapa anda todo dia
		a["days"] = int(a["days"]) + 1
		if int(a["days"]) >= int(a["need"]):
			a["prev"] = int(a["loc"])
			a["loc"] = int(a["path"].pop_front())
			_end_exile(a)                       # chegou em casa (ou num súdito): deixa de ser exilado
			if a.get("force_march", false):
				_pay_force_march(a)
			if discovery:
				discovery.discover(a["tag"], int(a["loc"]))
			a["days"] = 0
			a["since"] = _day
			if a["path"].is_empty():
				a["retreat"] = false
			if not a["path"].is_empty():
				if not can_enter(a["tag"], int(a["path"][0]), int(a["id"])):      # a fronteira fechou no caminho
					a["path"] = []
				else:
					a["need"] = hop_days(a["tag"], int(a["loc"]), int(a["path"][0]), int(a["id"]))
			any = true
	# recrutamento
	var done := []
	for pid in queue:
		for q in queue[pid]:
			q["left"] = int(q["left"]) - 1
			if int(q["left"]) <= 0:
				done.append([pid, q])
	for d in done:
		var pid: int = d[0]
		var q: Dictionary = d[1]
		queue[pid].erase(q)
		if queue[pid].is_empty():
			queue.erase(pid)
		if map.provinces[pid]["owner"] != q["tag"] or (war and (war.controller_of(pid) != q["tag"] or _enemy_at(q["tag"], pid))):
			continue                      # perdida, ocupada ou com inimigo: o regimento não sai
		var target := {}
		for a in armies_at(pid):
			if a["tag"] == q["tag"] and a["path"].is_empty():
				target = a
				break
		if target.is_empty():
			target = _new_army(q["tag"], pid)
		var nr := _reg(q["tag"], q["type"], pid)
		nr["morale"] = float(nr["morale"]) * 0.5          # o recruta começa com metade da moral
		target["regs"].append(nr)
		any = true
		_changed(q["tag"])
	if any:
		moved.emit()


func _on_month() -> void:
	_dirty = true                     # custos dependem de efeitos que mudam (ideias, tecnologia)
	clock.steps([_attrition, _recover_morale, _ai_recruit, _reinforce])


## Reforço por mês (wiki do EU4, Army#Reinforcement speed): MONTHLY_REINFORCE (10%) × barra de manutenção × (1 +
## reinforce_speed) × o fator da província: 1 em terra própria, 0,5 fora (0,1 sem dono), + 0,1 por ponto de manobra do general,
## até 1. Em batalha não reforça.
func _reinforce() -> void:
	if manpower == null:
		return
	var rates := {}                   # por país, uma vez (manpower.of refaz o máximo a cada chamada)
	var pool := {}
	for a in armies.values():
		var tag: String = a["tag"]
		if a.has("aboard") or (combat and combat.in_battle(int(a["id"]))):
			continue
		if not rates.has(tag):
			rates[tag] = _rule("monthly_reinforce", 0.1) * maxf(0.0, 1.0 + power.modifier(tag, "reinforce_speed")) * budget_of(tag)
			pool[tag] = manpower.of(tag)
		var o: String = map.provinces[int(a["loc"])]["owner"]
		var local := 1.0 if o == tag else minf(1.0, (0.5 if o != "" else 0.1) + 0.1 * _maneuver(a))
		var rate: float = rates[tag] * local
		for r in a["regs"]:
			var miss := 1.0 - float(r["str"])
			if miss <= 0.0:
				continue
			var add := minf(minf(miss, rate), float(pool[tag]))
			if add <= 0.0:
				break
			r["str"] = float(r["str"]) + add
			pool[tag] = float(pool[tag]) - add
	for tag in pool:
		manpower.current[tag] = float(pool[tag])
	_dirty = true
	if power.player != "":
		_changed(power.player)


func _maneuver(a: Dictionary) -> float:
	return float(leaders.of_army(int(a["id"])).get("maneuver", 0)) if leaders else 0.0


# ------------------------------------------------------------------ retirada, paz, moral, atrito
## Recuo depois de perder: vai para a província mais perto (busca em largura pelos vizinhos) que
## o país pode entrar, controlada por ele ou por amigos e sem exército inimigo; sem saída, o
## exército é destruído.
func retreat(id: int) -> void:
	var a: Dictionary = armies.get(id, {})
	if a.is_empty():
		return
	var tag: String = a["tag"]
	var start := int(a["loc"])
	var ok := allowed_owners(tag)
	var seen := {start: true}
	var q := [start]
	var target := -1
	while not q.is_empty() and target < 0 and seen.size() < 400:
		var cur: int = q.pop_front()
		for n in _astar.get_point_connections(cur):
			if seen.has(n):
				continue
			seen[n] = true
			if not ok.has(map.provinces[n]["owner"]):
				continue
			q.append(n)
			var ctrl: String = war.controller_of(n) if war else map.provinces[n]["owner"]
			if war and war.hostile(tag, ctrl):
				continue
			var enemy := false
			for b in armies_at(n):
				if war and war.hostile(tag, b["tag"]):
					enemy = true
			if not enemy:
				target = n
				break
	var path := find_path(tag, start, target, -1, false) if target >= 0 else []
	if path.is_empty():
		disband(id)
		return
	a["path"] = path
	a["days"] = 0
	a["need"] = hop_days(tag, start, int(path[0]), id)
	a["retreat"] = true
	moved.emit()


## Paz: exércitos que ficaram em terra onde não podem entrar voltam para a capital.
func send_home_after_peace() -> void:
	for a in armies.values():
		if a.has("aboard"):
			continue
		var tag: String = a["tag"]
		if can_enter(tag, int(a["loc"])):
			if not a["path"].is_empty() and not can_enter(tag, int(a["path"][a["path"].size() - 1])):
				a["path"] = []
			continue
		a["exiled"] = true                       # exílio (ver is_exiled); a IA volta para casa andando
		a["path"] = []
		a["retreat"] = false
		if tag != power.player:
			var cap := int(map.countries.get(tag, {}).get("capital", -1))
			if cap >= 0 and not move(int(a["id"]), cap) and map.provinces[cap]["owner"] == tag:
				# sem caminho por terra (ilha): APROXIMAÇÃO — o EU4 levaria de navio; volta à capital como antes
				a["loc"] = cap
				a.erase("exiled")
	moved.emit()


## Clima das províncias (map/climate.txt): pid -> [nomes], montado uma vez.
var _climate := {}
var _exile_mask := {}                 # máscara de "todos os donos" para a busca do exilado
const CLIMATES := ["tropical", "arid", "arctic", "mild_winter", "normal_winter", "severe_winter"]
var _blocks := {}
var _equator := -1.0


func _static_of(name: String) -> Dictionary:
	if not _blocks.has(name):
		_blocks[name] = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(name, []))
	return _blocks[name]


## É inverno na província? No norte, de 1º de dezembro a 28 de fevereiro (map/seasons.txt); no sul, seis meses depois
## (APROXIMAÇÃO). O equador vem de equator_y_on_province_image.
func winter_at(pid: int) -> bool:
	if clock == null:
		return false
	var south: bool = _equator > 0.0 and _center(pid).y > map.map_h - _equator
	return (clock.month in [6, 7, 8]) if south else (clock.month in [12, 1, 2])


## Climas e invernos que valem agora na província.
func climate_of(pid: int) -> Array:
	if _climate.is_empty():
		_climate[-1] = []
		for top in Eu4Data.folder("map").get("climate", []):
			var k := str(top[0])
			if k in CLIMATES and top[1] is Array:
				for kv in top[1]:
					_climate.get_or_add(int(str(kv[1])), []).append(k)
			elif k == "equator_y_on_province_image":
				_equator = float(str(top[1]))
	var out: Array = _climate.get(pid, [])
	return out if winter_at(pid) else out.filter(func(k): return not k.ends_with("winter"))


## Limite de suprimento da província para o país (wiki do EU4, Army#Supply limit): o do terreno × (1 + 2% por
## desenvolvimento + 50% na costa + 25% do dono ou 10% de aliado, súdito, ocupante ou quem tem núcleo + clima e inverno +
## 50% nas tecnologias mil 5, 12, 17, 19, 27 e 31 + modificadores da província e do país).
func supply_limit(pid: int, tag: String) -> float:
	var p: Dictionary = map.provinces[pid]
	var t: Dictionary = map.terrains.get(p.get("terrain", ""), {})
	# wiki Army#Supply limit: base +6 (SUPPLYLIMIT_BASE_MULTIPLIER) + o do terreno (pastagem 8: Estocolmo (6 + 8) × 2,03 = 28,
	# como o print do EU4; antes só o terreno dava 16)
	var base := float(Eu4Data.define("NMilitary", "SUPPLYLIMIT_BASE_MULTIPLIER", 6.0)) + float(t.get("supply_limit", 0.0))
	var f := 1.0 + float(_static_of("development").get("supply_limit_modifier", 0.02)) * float(p["development"])
	f += map.building_mod(p, "supply_limit_modifier") + power.modifier(tag, "supply_limit") + power.modifier(tag, "global_supply_limit_modifier")
	if bool(p.get("coastal", false)):
		f += float(_static_of("coastal").get("supply_limit_modifier", 0.5))
	var o: String = p.get("owner", "")
	if o == tag:
		f += 0.25
	elif o != "" and (tag in p.get("cores", []) or (war and war.controller_of(pid) == tag) or allowed_friend(tag, o)):
		f += 0.1
	for k in climate_of(pid):
		f += float(_static_of(k).get("supply_limit_modifier", 0.0))
	f += combat.tech_value(tag, "supply_limit") if combat else 0.0
	return maxf(1.0, base * maxf(0.1, f))


## Aliado, súdito ou suserano (passagem livre).
func allowed_friend(tag: String, o: String) -> bool:
	return diplomacy != null and (o in diplomacy.allies(tag) or diplomacy.top_overlord(tag) == diplomacy.top_overlord(o))


## Peso do exército no suprimento: mil homens = 1, menos 1 por ponto de manobra do general.
func supply_weight(a: Dictionary) -> float:
	return maxf(0.0, strength(a) - _maneuver(a))


## Peso de todos os exércitos não hostis a `tag` na província.
func weight_at(pid: int, tag: String) -> float:
	var s := 0.0
	for a in armies_at(pid):
		if not a.has("aboard") and not (war and war.hostile(tag, a["tag"])):
			s += supply_weight(a)
	return s


## Atrito (% por mês) dos exércitos de `tag` na província.
func attrition_at(pid: int, tag: String) -> float:
	return _attrition_for(pid, tag, weight_at(pid, tag))


## Atrito com `w` de peso (wiki do EU4, Army#Attrition): (peso + 1 se cerca terra inimiga − limite) × 10 ÷ limite; em terra
## inimiga + o atrito do clima, do inverno, da província e do dono; no mínimo 1% cercando, no máximo 5% + max_hostile_attrition
## do dono. O land_attrition do país e do general entra depois, em `_attrition`.
func _attrition_for(pid: int, tag: String, w: float) -> float:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	var lim := floorf(supply_limit(pid, tag))
	var hostile := war != null and o != "" and war.hostile(tag, o)
	var sieging: bool = hostile and siege != null and siege.sieges.has(pid) and siege.sieges[pid]["tag"] == tag
	var att := maxf(0.0, (w + (_rule("siege_attrition", 1.0) if sieging else 0.0) - lim) * 10.0 / maxf(1.0, lim))
	var top := 5.0
	if hostile:
		att += map.building_mod(p, "local_hostile_attrition") + power.modifier(o, "hostile_attrition")
		for k in climate_of(pid):
			att += float(_static_of(k).get("local_hostile_attrition", 0.0))
		top += power.modifier(o, "max_hostile_attrition")
	if sieging:
		att = maxf(1.0, att)
	return clampf(att, 0.0, top)


func _attrition() -> void:
	var done := {}
	for a in armies.values():
		if a.has("aboard") or (combat and combat.in_battle(int(a["id"]))):
			continue                  # embarcado (APROXIMAÇÃO: sem atrito no mar) ou em batalha: sem atrito
		var att := 0.0
		if a["tag"] != power.player:      # a IA conta só o próprio exército (wiki, Artificial intelligence)
			att = _attrition_for(int(a["loc"]), a["tag"], supply_weight(a))
		else:
			var pid := int(a["loc"])
			if not done.has(pid):
				done[pid] = attrition_at(pid, a["tag"])
			att = done[pid]
		if att <= 0.0:
			continue
		# land_attrition do país e do traço do general (no máximo −90%)
		att *= maxf(0.1, 1.0 + power.modifier(a["tag"], "land_attrition")
				+ (leaders.army_mod(int(a["id"]), "land_attrition") if leaders else 0.0))
		var lost := 0.0
		for r in a["regs"]:
			lost += float(r["str"]) * att / 100.0
			r["str"] = float(r["str"]) * (1.0 - att / 100.0)
		if war_exhaustion:
			war_exhaustion.add_losses(a["tag"], lost)


func _recover_morale() -> void:
	var mxs := {}
	for a in armies.values():
		if combat and combat.in_battle(int(a["id"])):
			continue
		var tag: String = a["tag"]
		if not mxs.has(tag):
			mxs[tag] = max_morale(tag)
		var mx: float = mxs[tag]
		var ctrl: String = war.controller_of(int(a["loc"])) if war else map.provinces[int(a["loc"])]["owner"]
		var rate := _rule("morale_recovery_speed", 0.15) + (_rule("morale_recovery_speed_own_territory", 0.05) if ctrl == tag else 0.0)
		for r in a["regs"]:
			r["morale"] = minf(mx, float(r.get("morale", 0.0)) + mx * rate)


## Moral média dos regimentos do exército.
func morale(a: Dictionary) -> float:
	if a["regs"].is_empty():
		return 0.0
	var s := 0.0
	for r in a["regs"]:
		s += float(r.get("morale", 0.0))
	return s / a["regs"].size()


## IA em guerra: recruta infantaria na capital enquanto estiver abaixo do limite de força e o
## tesouro aguentar (um regimento por mês).
func _ai_recruit() -> void:
	if war == null:
		return
	var done := {}
	for w in war.wars.values():
		for tag in w["attackers"] + w["defenders"]:
			if tag == power.player or done.has(tag):
				continue
			done[tag] = true
	clock.each(done.keys(), func(tag):
		if regiments(tag) >= force_limit(tag) or economy.money(tag) < reg_cost(tag, "infantry") * 3.0:
			return
		var pid := _safe_province(tag)
		if pid >= 0:
			recruit(tag, pid, "infantry"))


## IA: em paz a barra de manutenção fica no que a renda paga (como a IA do EU4, que baixa a
## manutenção fora da guerra), entre o mínimo e 100%.
## Uma vez por mês por país, no dia dele (`GameClock.spread_day`), em vez de todos no 1º dia do mês.
func _ai_budget() -> void:
	var done := {}
	for a in armies.values():
		var tag: String = a["tag"]
		if tag == power.player or done.has(tag) or GameClock.spread_day(tag, "bud") != clock.day:
			continue
		done[tag] = true
		var full := maintenance(tag, true)
		if full <= 0.0:
			continue
		if (war and war.at_war(tag)) or (war and war.favors and war.favors.is_preparing(tag)):
			budget[tag] = 1.0             # em guerra (ou preparando para ela), manutenção cheia
			continue
		var exp: Dictionary = economy.expenses(tag)
		var other := float(exp["total"]) - float(exp.get("army", 0.0))
		var spare := float(economy.income(tag)["total"]) - other - 0.1
		budget[tag] = clampf(spare / full, _rule("min_army_maintenance", 0.1), 1.0)


func _changed(tag: String) -> void:
	_dirty = true
	if tag == power.player:
		changed.emit(tag)
