class_name Navy
extends RefCounted
## Frota (NMilitary/NCountry do defines.lua e common/units do EU4).
##  - `fleets[id]` = {id, tag, name, loc (mar ou porto), ships [{type heavy_ship/light_ship/galley/transport,
##    unit, str}], path, days, need}.
##  - Limite de força naval = Σ desenvolvimento × naval_forcelimit do modificador estático `development` (0,1)
##    das províncias com porto (costeiras) × (1 − autonomia) + naval_forcelimit (FL_FROM_PORTS do motor
##    não está nos arquivos: fica de fora — APROXIMAÇÃO), × (1 + naval_forcelimit_modifier). Cada navio conta 1 (APROXIMAÇÃO).
##  - Marinheiros: máximo = Σ desenvolvimento × local_sailors (60, `development`) dos portos × (1 − autonomia)
##    + global_sailors, × (1 + global_sailors_modifier); recuperação = máximo ÷ (MAX_SAILORS anos × 12), mín.
##    MIN_MONTHLY_SAILORS (5); começa cheio.
##  - Construir (`build`): <TIPO>_COST ducados × (1 + <tipo>_cost) e <TIPO>_SAILORS_COST marinheiros, em
##    <TIPO>_TIME dias × (1 + ship_recruit_speed), num porto próprio.
##  - Manutenção/mês = Σ custo × <TIPO>_MAINT_FACTOR ÷ 12 (como a do exército) × (1 + NAVAL_TECH_MAINTENANCE_IMPACT × tecnologia dip) × (1 + naval_maintenance_modifier) × excesso do limite
##    (1 + NAVAL_FORCELIMIT_EXTRA_COST_FACTOR × excesso ÷ limite) × (1 + inflação) (despesa "fleet").
##  - 1444: STARTING_FLEET_SIZE (90%) do limite no porto da capital (ou o primeiro porto); composição
##    (APROXIMAÇÃO do motor): ¼ pesados, ½ leves, ¼ transportes; galés no lugar dos pesados no Mediterrâneo/
##    mares interiores não são separadas.
##  - Movimento pelo mar (`find_path`: AStar das províncias de mar + portos; entra só em portos próprios, de
##    aliados e súditos), velocidade = sail_speed da unidade mais lenta × PX_PER_SAIL px/dia (APROXIMAÇÃO).
##    Sem explorador não entra em mar desconhecido (Terra Incógnita); ao chegar descobre a província e as
##    vizinhas (o litoral).

signal moved
signal changed(tag: String)
signal battle_ended(pid: int, winner: String, loser: String)   # aviso para o jogador

const TYPES := ["heavy_ship", "light_ship", "galley", "transport"]
const DEF := {"heavy_ship": ["HEAVY_SHIP", 50.0, 730.0, 0.10, 200.0], "light_ship": ["LIGHT_SHIP", 20.0, 365.0, 0.03, 50.0],
		"galley": ["GALLEY", 10.0, 365.0, 0.04, 50.0], "transport": ["TRANSPORT", 12.0, 365.0, 0.04, 50.0]}
const PX_PER_SAIL := 1.0
const BASE_FORCELIMIT := 12.0       # all_nations (common/static_modifiers)

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var diplomacy: Diplomacy
var discovery: Discovery
var leaders: Leaders
var war: War
var fleets := {}
var queue := {}                       # pid -> [{tag, type, left}]
var sailors := {}                     # tag -> marinheiros atuais
var _next := 1
var _astar := AStar2D.new()
var _native: RefCounted = null        # ImPathfinder (C++) se a biblioteca existe (ver Army.native_pathfinder)
var _native_owners := -1              # owner_version dos donos passados ao ImPathfinder
var _fl := {}
var _sl := {}
var _fl_version := -1
var _names := {}                      # tag -> contador de frotas
var prestige: Prestige                # main.gd define (prestígio da batalha naval)
var army: Army                        # main.gd define (exércitos transportados)
var access: Access                    # main.gd define (bases da frota)
var battles := {}                     # pid -> {day, dice: {tag: dado}} (combate naval em andamento)


func setup(m: MapView, c: GameClock, pw: MonarchPower, eco: Economy, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	economy = eco
	diplomacy = d
	_build_graph()
	clock.day_passed.connect(_on_day)
	clock.month_passed.connect(_on_month)


func _d(block: String, k: String, def: float) -> float:
	return float(Eu4Data.define(block, k, def))


func _center(pid: int) -> Vector2:
	var c: Array = map.provinces[pid]["center"]
	return Vector2(c[0], c[1])


func is_port(pid: int) -> bool:
	var p: Dictionary = map.provinces[pid]
	return not p["sea"] and bool(p.get("coastal", false))


func _build_graph() -> void:
	_astar = map.new_astar()          # com o mundo dando a volta, mede pela emenda
	_native_owners = -1
	for p in map.provinces:
		if p["sea"] or bool(p.get("coastal", false)):
			_astar.add_point(int(p["id"]), _center(int(p["id"])))
	for p in map.provinces:
		var a := int(p["id"])
		if not _astar.has_point(a):
			continue
		for n in p.get("neighbors", []):
			var b := int(n)
			if not _astar.has_point(b) or _astar.are_points_connected(a, b):
				continue
			if p["sea"] or map.provinces[b]["sea"]:          # porto ↔ mar e mar ↔ mar (não porto ↔ porto)
				_astar.connect_points(a, b)
	_native = Army.native_pathfinder(map, _astar)


# ------------------------------------------------------------------ limites e marinheiros
## Parcelas das províncias do país (só o país pedido; refeitas quando um dono ou a autonomia muda).
func _recount(tag: String) -> void:
	var ver := map.owner_version * 100000 + (economy.autonomy.version if economy and economy.autonomy else 0)
	if _fl_version != ver:
		_fl_version = ver
		_fl.clear()
		_sl.clear()
	if _fl.has(tag):
		return
	var dev: Dictionary = map.trade_rules.get("statics", {}).get("development", {})
	var per_fl := float(dev.get("naval_forcelimit", 0.1))
	var per_sl := float(dev.get("local_sailors", 60))
	var fl := 0.0
	var sl := 0.0
	for p in map.provinces_of(tag):
		if p["sea"] or not bool(p.get("coastal", false)):
			continue
		var keep := 1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
		fl += (float(p["development"]) * per_fl + map.building_mod(p, "naval_forcelimit")) * keep      # estaleiros, suprimentos navais
		# docas (local_sailors_modifier) e recrutamento naval (local_sailors)
		sl += (float(p["development"]) * per_sl + map.building_mod(p, "local_sailors")) \
				* maxf(0.0, (1.0 if not p.has("cores") or tag in p["cores"] else 0.25) \
				+ map.building_mod(p, "local_sailors_modifier") + _culture_sailors(tag, p)) * keep      # cidade 25% + núcleo 75%
	_fl[tag] = fl
	_sl[tag] = sl


## Limite naval (wiki do EU4, Force limit): (12 de base + Σ províncias costeiras + parte dos súditos + efeitos (súdito −6)) ×
## (1 + naval_forcelimit_modifier). País sem porto: 0 (não pode ter navios).
func force_limit(tag: String) -> float:
	_recount(tag)
	if float(_fl[tag]) <= 0.0:
		return 0.0
	var subs := power.subject_mods.force_limit_from(tag, "naval_forcelimit_to_overlord", "naval_forcelimit", force_limit,
			0.0) if power.subject_mods else 0.0
	return maxf(1.0, (BASE_FORCELIMIT + float(_fl[tag]) + subs + power.modifier(tag, "naval_forcelimit")) \
			* maxf(0.0, 1.0 + power.modifier(tag, "naval_forcelimit_modifier")))


func max_sailors(tag: String) -> float:
	_recount(tag)
	return (float(_sl.get(tag, 0.0)) + power.modifier(tag, "global_sailors")) \
			* maxf(0.0, 1.0 + power.modifier(tag, "global_sailors_modifier"))


func sailors_of(tag: String) -> float:
	return minf(float(sailors.get(tag, max_sailors(tag))), max_sailors(tag))


func monthly_sailors(tag: String) -> float:
	var m := max_sailors(tag)
	return maxf(_d("NMilitary", "MIN_MONTHLY_SAILORS", 5.0), m / (_d("NMilitary", "MAX_SAILORS", 10.0) * 12.0)) \
			* maxf(0.0, 1.0 + power.modifier(tag, "sailors_recovery_speed"))


func ships(tag: String) -> int:
	var n := 0
	for f in fleets.values():
		if f["tag"] == tag:
			n += f["ships"].size()
	for pid in queue:
		for q in queue[pid]:
			if q["tag"] == tag:
				n += 1
	return n


func count_type(tag: String, type: String) -> int:
	var n := 0
	for f in fleets.values():
		if f["tag"] == tag:
			for s in f["ships"]:
				if s["type"] == type:
					n += 1
	return n


func units(tag: String) -> Dictionary:
	return TechWindow.current_units(map, tag, power)


func ship_cost(tag: String, type: String) -> float:
	var d: Array = DEF[type]
	return _d("NMilitary", d[0] + "_COST", d[1]) \
			* maxf(0.0, 1.0 + power.modifier(tag, type + "_cost") + power.modifier(tag, "global_ship_cost"))


func ship_days(tag: String, type: String, pid := -1) -> int:
	var d: Array = DEF[type]
	return maxi(1, roundi(_d("NMilitary", d[0] + "_TIME", d[2]) * maxf(0.1, 1.0 + power.modifier(tag, "ship_recruit_speed") \
			+ (map.building_mod(map.provinces[pid], "ship_recruit_speed") if pid >= 0 else 0.0))))      # estaleiro


func ship_sailors(type: String) -> float:
	var key: String = {"heavy_ship": "HEAVY_SHIP", "light_ship": "LIGHT_SHIP", "galley": "GALLEY_SHIP", "transport": "TRANSPORT_SHIP"}[type]
	return _d("NMilitary", key + "_SAILORS_COST", DEF[type][4])


## Manutenção da frota por mês.
func maintenance(tag: String) -> float:
	var m := 0.0
	var n := 0
	for f in fleets.values():
		if f["tag"] != tag:
			continue
		for s in f["ships"]:
			var d: Array = DEF[s["type"]]
			m += ship_cost(tag, s["type"]) * _d("NCountry", d[0] + "_MAINT_FACTOR", d[3]) / 12.0
			n += 1
	if n == 0:
		return 0.0
	m *= 1.0 + _d("NCountry", "NAVAL_TECH_MAINTENANCE_IMPACT", 0.02) * TechWindow.level_of(map, tag, "dip", power)
	m *= maxf(0.0, 1.0 + power.modifier(tag, "naval_maintenance_modifier"))
	var fl := force_limit(tag)
	if fl > 0.0 and n > fl:
		m *= 1.0 + _d("NCountry", "NAVAL_FORCELIMIT_EXTRA_COST_FACTOR", 2.0) * (n - fl) / fl
	return m * (1.0 + economy.inflation_of(tag) / 100.0)


# ------------------------------------------------------------------ frotas
func _new_fleet(tag: String, pid: int) -> Dictionary:
	var id := _next
	_next += 1
	_names[tag] = int(_names.get(tag, 0)) + 1
	var n := int(_names[tag])
	var f := {"id": id, "tag": tag, "name": Loc.f("NAVY_NAME", {"NUM": str(n), "ORDER": Army.ordinal(n)}, "%dª Frota" % n),
			"loc": pid, "ships": [], "path": [], "days": 0, "need": 0}
	fleets[id] = f
	return f


func _ship(tag: String, type: String) -> Dictionary:
	var u: Dictionary = units(tag).get(type, {})
	return {"type": type, "unit": str(u.get("id", "")), "str": 1.0}


func home_port(tag: String) -> int:
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap >= 0 and is_port(cap):
		return cap
	var best := -1
	var bd := INF
	for p in map.provinces_of(tag):
		var pid := int(p["id"])
		if is_port(pid):
			var d := map.wrap_distance(_center(pid), _center(cap)) if cap >= 0 else 0.0
			if d < bd:
				bd = d
				best = pid
	return best


## Frotas de 1444: STARTING_FLEET_SIZE do limite de força no porto da capital.
func start() -> void:
	var size := _d("NMilitary", "STARTING_FLEET_SIZE", 0.9)
	for tag in map.countries:
		if not map.owns_any(tag):
			continue
		var n := floori(force_limit(tag) * size)
		var port := home_port(tag)
		if n <= 0 or port < 0:
			continue
		var u := units(tag)
		var f := _new_fleet(tag, port)
		for i in n:
			var t := "light_ship"
			if i % 4 == 0 and u.has("heavy_ship"):
				t = "heavy_ship"
			elif i % 4 == 3 and u.has("transport"):
				t = "transport"
			if u.has(t):
				f["ships"].append(_ship(tag, t))
		if f["ships"].is_empty():
			fleets.erase(f["id"])
		sailors[tag] = max_sailors(tag)


func fleets_of(tag: String) -> Array:
	return fleets.values().filter(func(f): return f["tag"] == tag)


func fleets_at(pid: int) -> Array:
	return fleets.values().filter(func(f): return int(f["loc"]) == pid)


func strength_text(f: Dictionary) -> String:
	var c := cargo_regs(f)
	return str(f["ships"].size()) + (" +%d" % c if c > 0 else "")


# ------------------------------------------------------------------ transporte
## Transporte de exércitos (APROXIMAÇÃO das regras do motor): cada transporte leva 1 regimento
## (`capacity`); o exército embarca na frota parada no mesmo porto (`embark`: o exército fica com
## "aboard" = id da frota e anda com ela, fora de combate, cerco, atrito e IA) e desembarca numa
## província de terra vizinha da frota onde possa entrar (`disembark`, também em terra inimiga — o
## desembarque anfíbio; SEA_LANDING_PENALTY não é aplicado). Frota afundada leva o exército junto.
func capacity(f: Dictionary) -> int:
	var n := 0
	for s in f["ships"]:
		if s["type"] == "transport":
			n += 1
	return n


func cargo(f: Dictionary) -> Array:
	var out := []
	if army:
		for a in army.armies.values():
			if int(a.get("aboard", -1)) == int(f["id"]):
				out.append(a)
	return out


func cargo_regs(f: Dictionary) -> int:
	var n := 0
	for a in cargo(f):
		n += a["regs"].size()
	return n


func why_not_embark(fid: int, aid: int) -> String:
	var f: Dictionary = fleets.get(fid, {})
	var a: Dictionary = army.armies.get(aid, {}) if army else {}
	if f.is_empty() or a.is_empty() or f["tag"] != a["tag"]:
		return "?"
	if a.has("aboard"):
		return Loc.s("O exército já está embarcado", "The army is already embarked")
	if a.has("attached"):
		return Loc.s("Um exército unido a outro não embarca", "An attached army cannot board transports")
	if int(f["loc"]) != int(a["loc"]) or not f["path"].is_empty() or not a["path"].is_empty():
		return Loc.s("A frota e o exército precisam estar parados no mesmo porto", "Fleet and army must be idle in the same port")
	if cargo_regs(f) + a["regs"].size() > capacity(f):
		return Loc.s("Transportes insuficientes (%d livres, %d regimentos)", "Not enough transports (%d free, %d regiments)") % [
				capacity(f) - cargo_regs(f), a["regs"].size()]
	return ""


func embark(fid: int, aid: int) -> bool:
	if why_not_embark(fid, aid) != "":
		return false
	army.armies[aid]["aboard"] = fid
	army.armies[aid].erase("exiled")             # embarcar acaba com o exílio
	army.moved.emit()
	moved.emit()
	return true


## Desembarca todos os exércitos da frota na província de terra `pid`, vizinha da frota.
func why_not_disembark(fid: int, pid: int) -> String:
	var f: Dictionary = fleets.get(fid, {})
	if f.is_empty() or cargo(f).is_empty():
		return Loc.s("A frota não leva exércitos", "The fleet carries no army")
	var p: Dictionary = map.provinces[pid]
	if p["sea"]:
		return "?"
	var here := int(f["loc"])
	if here != pid and not (pid in p.get("neighbors", []).map(func(x): return int(x))) \
			and not (here in p.get("neighbors", []).map(func(x): return int(x))):
		return Loc.s("A frota precisa estar no mar vizinho dessa província", "The fleet must be in a sea next to that province")
	if not army.can_enter(f["tag"], pid):
		return Loc.s("O exército não pode entrar em %s", "The army cannot enter %s") % p["name"]
	return ""


func disembark(fid: int, pid: int) -> bool:
	if why_not_disembark(fid, pid) != "":
		return false
	for a in cargo(fleets[fid]):
		a.erase("aboard")
		a["loc"] = pid
		a["path"] = []
		a["days"] = 0
		a["since"] = army._day
		if discovery:
			discovery.discover(a["tag"], pid)
	army.moved.emit()
	moved.emit()
	return true


# ------------------------------------------------------------------ bloqueio
## Bloqueio de um porto: frotas paradas de países hostis ao controlador nos mares vizinhos. Poder =
## Σ sail_speed dos navios ÷ BLOCKADE_FACTOR (3) × (1 + blockade_efficiency) ÷ desenvolvimento da província
## (a fórmula do comentário do defines.lua; APROXIMAÇÃO do resto do motor); ≥ 1 = bloqueado.
func blockade_power(pid: int, by_loc = null) -> float:
	var p: Dictionary = map.provinces[pid]
	if p["sea"] or not bool(p.get("coastal", false)) or war == null:
		return 0.0
	var ctrl := war.controller_of(pid)
	var by_tag := {}
	for n in p.get("neighbors", []):
		if not map.provinces[int(n)]["sea"]:
			continue
		for f in (fleets_at(int(n)) if by_loc == null else by_loc.get(int(n), [])):
			if not f["path"].is_empty() or not war.hostile(f["tag"], ctrl):
				continue
			var sp := 0.0
			for sh in f["ships"]:
				sp += float(map.units.get(sh["unit"], {}).get("sail_speed", 6.0)) * float(sh["str"])
			by_tag[f["tag"]] = float(by_tag.get(f["tag"], 0.0)) + sp
	var tot := 0.0
	for t in by_tag:
		tot += float(by_tag[t]) / _d("NMilitary", "BLOCKADE_FACTOR", 3.0) * maxf(0.0, 1.0 + power.modifier(t, "blockade_efficiency"))
	return tot / maxf(1.0, float(p["development"]))


func is_blockaded(pid: int) -> bool:
	return _blk.has(pid)


## Efeitos do bloqueio (common/static_modifiers): porto bloqueado = `blockaded` (province_trade_power_modifier
## −1 no `Trade`; os outros — recrutamento, devastação — ainda não valem); o país = `total_blockaded` ×
## fração dos portos bloqueados (cansaço de guerra +0,10/mês, poder comercial global −75%, direcionamento −75%;
## APROXIMAÇÃO: o EU4 escala pelas faixas BLOCKADE_PENALTY_*), somado em `MonarchPower.modifier` fora do cache.
var _blk := {}                        # pid -> true (refeito todo dia, `_recompute_blockades`)
var _share := {}                      # tag -> fração dos portos bloqueados
var _total_mods := {}


func _recompute_blockades() -> void:
	_blk.clear()
	_share.clear()
	if war == null or war.wars.is_empty():
		return
	var seen := {}
	var by_loc := {}                     # frotas paradas por província, uma vez (desempenho)
	for f in fleets.values():
		if f["path"].is_empty():
			by_loc.get_or_add(int(f["loc"]), []).append(f)
	for f in fleets.values():
		if not f["path"].is_empty() or not map.provinces[int(f["loc"])]["sea"] or not war.at_war(f["tag"]):
			continue
		for n in map.provinces[int(f["loc"])].get("neighbors", []):
			var pid := int(n)
			if seen.has(pid):
				continue
			seen[pid] = true
			if not map.provinces[pid]["sea"] and blockade_power(pid, by_loc) >= 1.0:
				_blk[pid] = true
	var ports := {}
	var hit := {}
	for pid in _blk:
		var o: String = map.provinces[pid]["owner"]
		hit[o] = int(hit.get(o, 0)) + 1
	for o in hit:
		for p in map.provinces_of(o):
			if bool(p.get("coastal", false)):
				ports[o] = int(ports.get(o, 0)) + 1
		_share[o] = float(hit[o]) / maxf(1.0, float(ports.get(o, 1)))


func blockade_share(tag: String) -> float:
	return float(_share.get(tag, 0.0))


func _total_blockaded() -> Dictionary:
	if _total_mods.is_empty():
		var d: Variant = Eu4Data.merged("common/static_modifiers").get("total_blockaded")
		if d is Array:
			for x in d:
				if str(x[1]).is_valid_float():
					_total_mods[str(x[0])] = float(str(x[1]))
		if _total_mods.is_empty():
			_total_mods = {"war_exhaustion": 0.10, "global_trade_power": -0.75, "trade_steering": -0.75}
	return _total_mods


func effect(tag: String, key: String) -> float:
	var sh := blockade_share(tag)
	return float(_total_blockaded().get(key, 0.0)) * sh if sh > 0.0 else 0.0


func effects(tag: String) -> Dictionary:
	var sh := blockade_share(tag)
	var out := {}
	if sh > 0.0:
		for k in _total_blockaded():
			out[k] = float(_total_mods[k]) * sh
	return out


## province_trade_power_modifier do modificador estático `blockaded` (−1) para o porto bloqueado.
func province_trade_mod(pid: int) -> float:
	if not _blk.has(pid):
		return 0.0
	var d: Variant = Eu4Data.merged("common/static_modifiers").get("blockaded")
	if d is Array:
		for x in d:
			if x[0] == "province_trade_power_modifier":
				return float(str(x[1]))
	return -1.0


func _sync_cargo() -> void:
	if army == null:
		return
	for a in army.armies.values():
		if a.has("aboard"):
			var f: Dictionary = fleets.get(int(a["aboard"]), {})
			if f.is_empty():
				army.disband(int(a["id"]))      # a frota afundou com o exército
			else:
				a["loc"] = int(f["loc"])


# ------------------------------------------------------------------ construir
func why_not_build(tag: String, pid: int, type: String) -> String:
	if pid < 0 or map.provinces[pid]["owner"] != tag or not is_port(pid):
		return Loc.s("Só num porto seu", "Only in your own port")
	if not units(tag).has(type):
		return Loc.s("Unidade ainda não liberada", "Unit not unlocked yet")
	if economy.money(tag) < ship_cost(tag, type):
		return Loc.s("Faltam ducados (%.1f)", "Not enough ducats (%.1f)") % ship_cost(tag, type)
	if sailors_of(tag) < ship_sailors(type):
		return Loc.s("Faltam marinheiros (%d)", "Not enough sailors (%d)") % int(ship_sailors(type))
	return ""


func build(tag: String, pid: int, type: String) -> bool:
	if why_not_build(tag, pid, type) != "":
		return false
	economy.spend(tag, ship_cost(tag, type))
	sailors[tag] = sailors_of(tag) - ship_sailors(type)
	if not queue.has(pid):
		queue[pid] = []
	queue[pid].append({"tag": tag, "type": type, "left": ship_days(tag, type, pid)})
	_changed(tag)
	return true


# ------------------------------------------------------------------ movimento
func allowed_port_owners(tag: String) -> Dictionary:
	var ok := {tag: true}
	if diplomacy:
		for t in diplomacy.allies(tag):
			ok[t] = true
		for s in diplomacy.subjects(tag):
			ok[s[0]] = true
		for o in diplomacy.overlord(tag):
			ok[o] = true
	if access:                       # bases da frota
		for k in access.fleet:
			var p: PackedStringArray = (k as String).split(">")
			if p[0] == tag:
				ok[p[1]] = true
	return ok


## Explorador na frota (`Leaders`: líder com "fleet" = id).
func _explores(fid: int) -> bool:
	return leaders != null and fid >= 0 and leaders.explorer_of_fleet(fid)


func can_enter(tag: String, pid: int, fid := -1) -> bool:
	var p: Dictionary = map.provinces[pid]
	if not p["sea"] and not allowed_port_owners(tag).has(p["owner"]):
		return false
	if discovery and discovery.available() and not discovery.knows(tag, pid) and not _explores(fid):
		return false
	return true


func find_path(tag: String, from: int, to: int, fid := -1) -> Array:
	if not _astar.has_point(from) or not _astar.has_point(to) or not can_enter(tag, to, fid):
		return []
	var path: PackedInt64Array
	if _native:                        # C++: decide onde pode entrar sem desligar ponto por ponto
		if _native_owners != map.border_version:
			_native_owners = map.border_version
			var own := Army.owner_indices(map)
			var sea := map.country_index.size() + 1          # índice próprio do mar: sempre pode
			for p in map.provinces:
				if p["sea"]:
					own[int(p["id"])] = sea
			_native.call("set_owners", own)
		var ok := Army.country_mask(map, allowed_port_owners(tag).keys())
		ok[map.country_index.size() + 1] = 1
		var kn := discovery.known_of(tag) if discovery and discovery.available() else PackedByteArray()
		var nat: PackedInt32Array = _native.call("find_path", from, to, ok, PackedByteArray(), kn, _explores(fid),
				PackedByteArray(), -1)
		path = PackedInt64Array([from])
		for x in nat:
			path.append(x)
	else:
		var off := []
		for id in _astar.get_point_ids():
			if id != from and id != to and not can_enter(tag, id, fid):
				_astar.set_point_disabled(id, true)
				off.append(id)
		path = _astar.get_id_path(from, to)
		for id in off:
			_astar.set_point_disabled(id, false)
	var out := []
	for i in range(1, path.size()):
		var pid := int(path[i])
		if i < path.size() - 1 and not map.provinces[pid]["sea"]:
			return []                 # não atravessa portos no meio do caminho
		out.append(pid)
	return out


func speed(f: Dictionary) -> float:
	var s := INF
	for sh in f["ships"]:
		s = minf(s, float(map.units.get(sh["unit"], {}).get("sail_speed", 6.0)))
	if s == INF:
		s = 6.0
	return s * PX_PER_SAIL * maxf(0.1, 1.0 + power.modifier(f["tag"], "naval_unit_speed") if power else 1.0)


func hop_days(f: Dictionary, from: int, to: int) -> int:
	var d := map.wrap_distance(_center(from), _center(to))     # pela emenda, se for mais perto
	return maxi(1, roundi(d / maxf(0.1, speed(f))))


func move(id: int, to: int) -> bool:
	var f: Dictionary = fleets.get(id, {})
	if f.is_empty():
		return false
	if to == int(f["loc"]):
		f["path"] = []
		moved.emit()
		return true
	var path := find_path(f["tag"], int(f["loc"]), to, id)
	if path.is_empty():
		return false
	f["path"] = path
	f["days"] = 0
	f["need"] = hop_days(f, int(f["loc"]), int(path[0]))
	moved.emit()
	return true


func eta(f: Dictionary) -> int:
	if f["path"].is_empty():
		return 0
	var d := int(f["need"]) - int(f["days"])
	var prev := int(f["path"][0])
	for i in range(1, f["path"].size()):
		d += hop_days(f, prev, int(f["path"][i]))
		prev = int(f["path"][i])
	return d


func _discover_around(tag: String, pid: int) -> void:
	if discovery == null:
		return
	discovery.discover(tag, pid)
	for n in map.provinces[pid].get("neighbors", []):
		discovery.discover(tag, int(n))


# ------------------------------------------------------------------ relógio
func _on_day() -> void:
	var any := false
	for f in fleets.values():
		if f["path"].is_empty():
			continue
		any = true
		f["days"] = int(f["days"]) + 1
		if int(f["days"]) >= int(f["need"]):
			f["loc"] = int(f["path"].pop_front())
			f["days"] = 0
			if f["path"].is_empty():
				f["retreat"] = false
			_discover_around(f["tag"], int(f["loc"]))
			if not f["path"].is_empty():
				if not can_enter(f["tag"], int(f["path"][0]), int(f["id"])):
					f["path"] = []
				else:
					f["need"] = hop_days(f, int(f["loc"]), int(f["path"][0]))
	clock.steps([_naval_combat, _sync_cargo, _recompute_blockades, _ai_day, _build_day])
	if any:
		moved.emit()


func _build_day() -> void:
	var any := false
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
		var tag: String = q["tag"]
		if map.provinces[pid]["owner"] != tag:
			continue
		var f: Dictionary = {}
		for g in fleets_at(pid):
			if g["tag"] == tag and g["path"].is_empty():
				f = g
				break
		if f.is_empty():
			f = _new_fleet(tag, pid)
		f["ships"].append(_ship(tag, q["type"]))
		_changed(tag)
		any = true
	if any:
		moved.emit()


func _on_month() -> void:
	for tag in sailors.keys():
		sailors[tag] = minf(max_sailors(tag), sailors_of(tag) + monthly_sailors(tag))
	for f in fleets.values():
		f["morale"] = minf(max_morale(f["tag"]), morale_of(f) + max_morale(f["tag"]) * 0.15)
	# reparo no porto (APROXIMAÇÃO: 10% por mês num porto próprio)
	for f in fleets.values():
		if f["path"].is_empty() and not map.provinces[int(f["loc"])]["sea"]:
			for s in f["ships"]:
				s["str"] = minf(1.0, float(s["str"]) + 0.1)
	if power.player != "":
		_changed(power.player)


func disband(id: int) -> void:
	var f: Dictionary = fleets.get(id, {})
	if f.is_empty():
		return
	fleets.erase(id)
	moved.emit()
	_changed(f["tag"])


func _changed(tag: String) -> void:
	if tag == power.player:
		changed.emit(tag)


# ------------------------------------------------------------------ combate naval
## Combate naval (APROXIMAÇÃO das regras do motor, com as constantes do NMilitary): frotas paradas de países
## hostis na mesma província lutam todo dia. Largura = NAVAL_BASE_ENGAGEMENT_WIDTH (5) + naval_engagement
## (efeitos); pesados ocupam HEAVY_SHIP_COMBAT_WIDTH (3), os outros 1; os de fora não atiram. Dado 0–9 por
## lado a cada 3 dias (fase). Dano de cada navio na linha = canhões (base_cannons) × (dado + 5) ÷ 10 ×
## DAMAGE_SCALE × força, aplicado ao casco (hull_size) de um navio inimigo da linha (−força) e à moral da frota
## inimiga (fração do casco perdida × MORALE_SCALE × moral máxima); a linha perde
## BATTLE_DAILY_MORALE_DAMAGE (1%) da moral máxima por dia. Navio com força 0 afunda. Perde o lado sem moral
## ou sem navios: recua ao porto mais perto (`retreat`); quem vence ganha até PRESTIGE_FROM_NAVAL (10)
## de prestígio pela parte da frota inimiga destruída e placar (`War.add_battle`, 1 navio = 1 mil homens).
## Moral máxima = Σ naval_morale das tecnologias dip × (1 + naval_morale); recupera 15%/mês (APROXIMAÇÃO).
const DAMAGE_SCALE := 0.1
const MORALE_SCALE := 0.25


func max_morale(tag: String) -> float:
	var lvl := TechWindow.level_of(map, tag, "dip", power)
	var base := 0.0
	var techs: Array = map.technologies.get("dip", [])
	for i in mini(lvl + 1, techs.size()):
		base += float(techs[i].get("modifiers", {}).get("naval_morale", 0.0))
	if base <= 0.0:
		base = 2.0
	return base * maxf(0.0, 1.0 + power.modifier(tag, "naval_morale"))


func morale_of(f: Dictionary) -> float:
	return float(f.get("morale", max_morale(f["tag"])))


func _width(tag: String) -> int:
	return int(_d("NMilitary", "NAVAL_BASE_ENGAGEMENT_WIDTH", 5)) + int(power.modifier(tag, "naval_engagement"))


func _line(fl: Array) -> Array:
	var all := []
	for f in fl:
		for sh in f["ships"]:
			all.append([f, sh])
	all.sort_custom(func(a, b): return TYPES.find(a[1]["type"]) < TYPES.find(b[1]["type"]))
	var w := _width(fl[0]["tag"])
	var out := []
	var used := 0
	for x in all:
		var cw := int(_d("NMilitary", "HEAVY_SHIP_COMBAT_WIDTH", 3)) if x[1]["type"] == "heavy_ship" else 1
		if used + cw > w:
			continue
		used += cw
		out.append(x)
	return out


func _naval_combat() -> void:
	if war == null:
		return
	var by_pid := {}
	for f in fleets.values():
		if not f["path"].is_empty() or f.get("retreat", false) or f["ships"].is_empty():
			continue
		var pid := int(f["loc"])
		if not by_pid.has(pid):
			by_pid[pid] = []
		by_pid[pid].append(f)
	for pid in battles.keys():
		if not by_pid.has(pid):
			battles.erase(pid)
	for pid in by_pid:
		var list: Array = by_pid[pid]
		if list.size() < 2:
			continue
		var a_tag: String = list[0]["tag"]
		var side_a := []
		var side_b := []
		for f in list:
			if f["tag"] == a_tag or not war.hostile(a_tag, f["tag"]):
				side_a.append(f)
			else:
				side_b.append(f)
		if side_b.is_empty():
			continue
		_round(pid, side_a, side_b)


func _round(pid: int, side_a: Array, side_b: Array) -> void:
	var b: Dictionary = battles.get(pid, {})
	if b.is_empty():
		b = {"day": 0, "dice": {}, "start_a": _count(side_a), "start_b": _count(side_b)}
		battles[pid] = b
	if int(b["day"]) % 3 == 0:
		b["dice"] = {"a": randi() % 10, "b": randi() % 10}
	b["day"] = int(b["day"]) + 1
	var la := _line(side_a)
	var lb := _line(side_b)
	# almirantes: o melhor de cada lado; a diferença de fogo (fases pares) ou choque (ímpares) soma ao dado
	var pa := _admiral_pips(side_a, int(b["day"]))
	var pb := _admiral_pips(side_b, int(b["day"]))
	_fire(la, lb, int(b["dice"]["a"]) + maxi(0, pa - pb))
	_fire(lb, la, int(b["dice"]["b"]) + maxi(0, pb - pa))
	for side in [side_a, side_b]:
		for f in side:
			f["morale"] = maxf(0.0, morale_of(f) - max_morale(f["tag"]) * _d("NMilitary", "BATTLE_DAILY_MORALE_DAMAGE", 0.01))
			f["ships"] = f["ships"].filter(func(sh): return float(sh["str"]) > 0.0)
	var a_out := _beaten(side_a)
	var b_out := _beaten(side_b)
	if a_out or b_out:
		var win := side_b if a_out else side_a
		var lose := side_a if a_out else side_b
		var lost := float(b["start_a"] - _count(side_a)) if a_out else float(b["start_b"] - _count(side_b))
		var start_l := float(b["start_a"] if a_out else b["start_b"])
		battles.erase(pid)
		for f in lose:
			if f["ships"].is_empty():
				fleets.erase(f["id"])
			else:
				retreat(int(f["id"]))
		var wt: String = win[0]["tag"]
		var lt: String = lose[0]["tag"]
		if prestige and start_l > 0.0:
			var pg := _d("NMilitary", "PRESTIGE_FROM_NAVAL", 10.0) * clampf(lost / start_l, 0.0, 1.0)
			prestige.add(wt, pg)
			prestige.add(lt, -pg / 2.0)    # quem perde também perde prestígio (wiki Prestige), como em terra — APROXIMAÇÃO da parte
		if war and not war.war_between(wt, lt).is_empty():
			war.add_battle(wt, lt, lost)
		battle_ended.emit(pid, wt, lt)
		moved.emit()


func _admiral_pips(side: Array, day: int) -> int:
	if leaders == null:
		return 0
	var k := "fire" if (day / 3) % 2 == 0 else "shock"
	var best := 0
	for f in side:
		var l := leaders.of_fleet(int(f["id"]))
		if str(l.get("type", "")) == "admiral":
			best = maxi(best, int(l.get(k, 0)))
	return best


func _count(side: Array) -> int:
	var n := 0
	for f in side:
		n += f["ships"].size()
	return n


func _beaten(side: Array) -> bool:
	var ships_left := 0
	var morale := 0.0
	for f in side:
		ships_left += f["ships"].size()
		morale += morale_of(f)
	return ships_left == 0 or morale <= 0.0


func _fire(line: Array, tl: Array, dice: int) -> void:
	if tl.is_empty():
		return
	var min_md := _d("NMilitary", "NAVAL_CASUALTY_MIN_MORALE_DAMAGE", 0.2)
	for i in line.size():
		var sh: Dictionary = line[i][1]
		var u: Dictionary = map.units.get(sh["unit"], {})
		var dmg := float(u.get("base_cannons", 10)) * (dice + 5) / 10.0 * DAMAGE_SCALE * float(sh["str"]) \
				* maxf(0.0, 1.0 + power.modifier(line[i][0]["tag"], sh["type"] + "_power"))
		var t: Array = tl[i % tl.size()]
		var tu: Dictionary = map.units.get(t[1]["unit"], {})
		t[1]["str"] = float(t[1]["str"]) - dmg / maxf(1.0, float(tu.get("hull_size", 10)))
		var tf: Dictionary = t[0]
		var frac := dmg / maxf(1.0, float(tu.get("hull_size", 10)))
		tf["morale"] = maxf(0.0, morale_of(tf) - maxf(min_md * frac, frac) * MORALE_SCALE * max_morale(tf["tag"]))


## Recuo depois de perder: vai ao porto próprio (ou de aliado) mais perto, sem lutar no caminho.
func retreat(id: int) -> void:
	var f: Dictionary = fleets.get(id, {})
	if f.is_empty():
		return
	var best := -1
	var bd := INF
	var c0 := _center(int(f["loc"]))
	for o in allowed_port_owners(f["tag"]):
		for p in map.provinces_of(o):
			var pid := int(p["id"])
			if is_port(pid):
				var d := map.wrap_distance(_center(pid), c0)
				if d < bd and not find_path(f["tag"], int(f["loc"]), pid, id).is_empty():
					bd = d
					best = pid
	if best < 0:
		fleets.erase(id)
		return
	move(id, best)
	f["retreat"] = true


# ------------------------------------------------------------------ IA
## IA da frota (APROXIMAÇÃO das prioridades do EU4; NAI só dá limites como MIN_SHIPS_FOR_ADMIRAL):
##  - Construir: uma vez por mês, no dia do país (`GameClock.spread_day`), em paz e com saldo positivo,
##    se tem menos de AI_FLEET_SHARE (90%) do limite naval: um navio no porto da capital (pesado a cada 4,
##    senão leve) se o tesouro paga AI_BUILD_RESERVE (3) vezes o custo.
##  - Em guerra, cada frota a cada AI_EVERY (5) dias, no seu dia (id % 5): avariada (força média < 50%) volta
##    ao porto; senão ataca a frota inimiga mais perto (até AI_RANGE px) com até AI_ODDS (1,2) vezes os navios
##    dela; senão bloqueia o porto inimigo mais perto (vai ao mar vizinho dele).
##  - Em paz, a frota fora do porto volta para casa.
const AI_FLEET_SHARE := 0.9
const AI_BUILD_RESERVE := 3.0
const AI_EVERY := 5
const AI_RANGE := 600.0
const AI_ODDS := 1.2
var _ai_tick := 0


## IA de terra sem caminho até o inimigo (`WarAI`): o exército num porto embarca na frota da IA parada ali
## com transportes livres e ela leva ao mar vizinho do porto inimigo mais perto que alcança; ao chegar
## desembarca (`_ai_land`, "landing" = província). APROXIMAÇÃO dos planos do motor.
func ai_invade(a: Dictionary) -> bool:
	var tag: String = a["tag"]
	if a.has("aboard") or not is_port(int(a["loc"])) or war == null:
		return false
	var f: Dictionary = {}
	for g in fleets_at(int(a["loc"])):
		if g["tag"] == tag and g["path"].is_empty() and not g.has("landing") and capacity(g) - cargo_regs(g) > 0:
			f = g
			break
	if f.is_empty():
		return false
	var free := capacity(f) - cargo_regs(f)
	while a["regs"].size() > free:      # separa a parte que cabe nos transportes
		var b := army.split(int(a["id"]))
		if b.is_empty():
			return false
		if b["regs"].size() <= free or b["regs"].size() < a["regs"].size():
			a = b
	var here := _center(int(a["loc"]))
	var best := INF
	var land := -1
	var sea := -1
	for e in war.enemies_of(tag):
		for p in map.provinces_of(e):
			if not bool(p.get("coastal", false)) or not war.hostile(tag, war.controller_of(int(p["id"]))):
				continue
			var d := map.wrap_distance(here, _center(int(p["id"])))
			if d >= best:
				continue
			for n in p.get("neighbors", []):
				if map.provinces[int(n)]["sea"] and not find_path(tag, int(f["loc"]), int(n), int(f["id"])).is_empty():
					best = d
					land = int(p["id"])
					sea = int(n)
					break
	if land < 0 or not embark(int(f["id"]), int(a["id"])):
		return false
	f["landing"] = land
	move(int(f["id"]), sea)
	return true


func _ai_land() -> void:
	for f in fleets.values():
		if not f.has("landing") or not f["path"].is_empty():
			continue
		var land := int(f["landing"])
		f.erase("landing")
		if why_not_disembark(int(f["id"]), land) == "":
			disembark(int(f["id"]), land)


func _ai_day() -> void:
	_ai_tick += 1
	_ai_land()
	var player := power.player
	# construir
	for tag in map.countries:
		if tag != player and GameClock.spread_day(tag, "navy") == clock.day and map.owns_any(tag):
			clock.steps([_ai_build.bind(tag)])
	# mover
	if war == null:
		return
	var slot := _ai_tick % AI_EVERY
	for f in fleets.values():
		if f["tag"] != player and int(f["id"]) % AI_EVERY == slot:
			clock.steps([_ai_move.bind(f)])


func _ai_build(tag: String) -> void:
	# as verificações baratas primeiro: o limite naval (`_recount`) percorre as províncias e é refeito a cada mudança de
	# dono/obra/núcleo (~1 ms por país; eram ~420 ms por mês na ordem antiga)
	if not _has_coast(tag) or (war and war.at_war(tag)):
		return
	if economy.money(tag) < ship_cost(tag, "light_ship") * AI_BUILD_RESERVE:
		return
	var n := ships(tag)
	var fl := force_limit(tag)
	if fl < 1.0 or n >= floori(fl * AI_FLEET_SHARE):
		return
	if economy.balance(tag) <= 0.0:          # o saldo (despesas, ~0,4 ms) por último
		return
	var port := home_port(tag)
	if port < 0:
		return
	var t := "heavy_ship" if n % 4 == 0 and units(tag).has("heavy_ship") else "light_ship"
	if economy.money(tag) >= ship_cost(tag, t) * AI_BUILD_RESERVE:
		build(tag, port, t)


var _coast := {}                      # tag -> tem província costeira (refeito quando muda a fronteira)
var _coast_ver := -1


func _has_coast(tag: String) -> bool:
	if _coast_ver != map.border_version:
		_coast_ver = map.border_version
		_coast.clear()
	if not _coast.has(tag):
		var c := false
		for p in map.provinces_of(tag):
			if p.get("coastal", false):
				c = true
				break
		_coast[tag] = c
	return _coast[tag]


func _ai_move(f: Dictionary) -> void:
	if not fleets.has(int(f["id"])) or not f["path"].is_empty() or f.get("retreat", false) \
			or f.has("landing"):
		return
	if battles.has(int(f["loc"])):
		return
	var tag: String = f["tag"]
	if not war.at_war(tag):
		if map.provinces[int(f["loc"])]["sea"]:
			var hp := home_port(tag)
			if hp >= 0:
				move(int(f["id"]), hp)
		return
	var avg := 0.0
	for sh in f["ships"]:
		avg += float(sh["str"])
	avg /= maxf(1.0, float(f["ships"].size()))
	if avg < 0.5:
		if map.provinces[int(f["loc"])]["sea"]:
			retreat(int(f["id"]))
		return
	if not cargo(f).is_empty():
		return                  # transportando: o jogador/IA de terra decide
	if capacity(f) > 0 and not map.provinces[int(f["loc"])]["sea"] and army != null:
		var waiting := false      # exército da IA parado no porto: a frota espera para levá-lo
		for a in army.armies_at(int(f["loc"])):
			if a["tag"] == tag and a["path"].is_empty() and not a.has("aboard"):
				waiting = true
		if waiting:
			return
	var here := _center(int(f["loc"]))
	var target := -1
	var best := INF
	for g in fleets.values():
		if not war.hostile(tag, g["tag"]) or g["ships"].size() * AI_ODDS < 1 \
				or f["ships"].size() * AI_ODDS < g["ships"].size():
			continue
		var d := map.wrap_distance(here, _center(int(g["loc"])))
		if d < best and d <= AI_RANGE and map.provinces[int(g["loc"])]["sea"]:
			best = d
			target = int(g["loc"])
	if target < 0:
		# bloqueio: mar vizinho do porto inimigo mais perto
		for e in war.enemies_of(tag):
			for p in map.provinces_of(e):
				if not bool(p.get("coastal", false)):
					continue
				var d := map.wrap_distance(here, _center(int(p["id"])))
				if d >= best or d > AI_RANGE:
					continue
				for n in p.get("neighbors", []):
					if map.provinces[int(n)]["sea"]:
						best = d
						target = int(n)
						break
	if target >= 0 and target != int(f["loc"]):
		move(int(f["id"]), target)


## Cultura não aceita nos marinheiros (wiki Culture): mesmo grupo same_culture_group (−10%), outro grupo
## non_accepted_culture (−20%), repúblicas + non_accepted_culture_republic (+5%).
func _culture_sailors(tag: String, p: Dictionary) -> float:
	var pen := Cultures.penalty(map, tag, str(p.get("culture", "")))
	if pen == 0:
		return 0.0
	var st: Dictionary = Eu4Data.merged("common/static_modifiers")
	if pen == 1:
		return float(WarExhaustion._nums(st.get("same_culture_group", [])).get("local_sailors_modifier", -0.1))
	var v := float(WarExhaustion._nums(st.get("non_accepted_culture", [])).get("local_sailors_modifier", -0.2))
	if Cultures.republic_sufferance(map, tag):
		v += float(WarExhaustion._nums(st.get("non_accepted_culture_republic", [])).get("local_sailors_modifier", 0.05))
	return v
