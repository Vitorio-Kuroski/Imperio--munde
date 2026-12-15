class_name States
extends RefCounted
## Estados e territórios (wiki do EU4, States and territories, Autonomy e Government#Government rank), com as
## constantes dos arquivos (NCountry, NEconomy, NGovernment, common/static_modifiers, state_edicts e government_ranks):
##  - Cada área onde o país tem província é um estado ou um território dele. A terra nova é território, salvo se a área
##    já é estado. Vira estado (`make`) quando todas as províncias do país na área têm núcleo; a da capital não pode deixar
##    de ser (`abandon`, que transforma os núcleos plenos em territoriais).
##  - Núcleo territorial (`p["territorial"]` = [países]): o criado num território, pela metade do custo; num estado, a outra
##    metade o torna pleno na hora (`Cores.upgrade`). Some se a província muda de dono.
##  - Autonomia mínima (`min_autonomy`): 90% em território, 50% em estado com núcleo territorial, 0% com núcleo pleno. Por baixo
##    dela a autonomia real continua mudando (`Autonomy`).
##  - Capacidade de governo: Σ do custo de cada província (`province_cost`) contra `capacity`; acima, as penalidades do
##    modificador estático `over_governing_capacity_modifier` × o excesso (`effect`).
##  - Manutenção dos estados (`maintenance`): STATE_MAINTENANCE_DEV_FACTOR (0,007) por desenvolvimento, + STATE_MAINTENANCE_DISTANCE_FACTOR
##    (0,001) por unidade de distância da capital (APROXIMAÇÃO: px do mapa).
##  - Éditos (`enact`): um por estado, +200% da manutenção, sem mudar por 12 meses; valem nas províncias com núcleo.
##  - Prosperidade: por mês, com estabilidade positiva e sem devastação no estado, chance de 5% por ponto de habilidade do
##    governante de +1%; estabilidade negativa ou devastação, −2%.
##    Com 100% o estado ganha o modificador `prosperity`.
## Em 1444 toda área com núcleo do dono começa como estado pleno (APROXIMAÇÃO: o motor decide pelas regras dele).
## Ainda não: centralizar o estado (pede o progresso das reformas), companhias de comércio, devastação.

signal changed(pid: int)

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var stability: Stability
var diplomacy: Diplomacy
var cbs: CasusBelli
var states := {}                      # tag -> {área: true}
var edicts := {}                      # "TAG|área" -> {id, since (mês)}
var prosperity := {}                  # "TAG|área" -> 0–100
var _by_area := {}                    # área -> [pids de terra]
var _cost := {}                       # tag -> custo de governo (cache)
var _cap := {}                        # tag -> capacidade (cache do mês)
var _cost_key := -1
var _mods := {}
var _rng := RandomNumberGenerator.new()


func setup(main: Node) -> void:
	for k in ["map", "clock", "power", "economy", "stability", "diplomacy", "cbs"]:
		set(k, main.get(k))
	_rng.seed = 14441115
	for p in map.provinces:
		if not p.get("sea", false):
			_by_area.get_or_add(area_of(p), []).append(int(p["id"]))
	for p in map.provinces:
		var o := str(p.get("owner", ""))
		if o != "" and not p.get("sea", false) and (not p.has("cores") or o in p["cores"]):
			states.get_or_add(o, {})[area_of(p)] = true
	map.owner_changed.connect(_on_owner_changed)
	clock.month_passed.connect(_on_month)


## Área da província; sem área no mapa, ela é a própria área.
func area_of(p: Dictionary) -> String:
	var a := str(p.get("area", ""))
	return a if a != "" else "p%d" % int(p["id"])


func area_name(area: String) -> String:
	if map.areas.has(area):
		return str(map.areas[area]["name"])
	return str(map.provinces[int(area.substr(1))]["name"])


func _block(name: String) -> Dictionary:
	if not _mods.has(name):
		_mods[name] = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(name, []))
	return _mods[name]


func _nc(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


# ------------------------------------------------------------------ estado ou território
func is_state(tag: String, area: String) -> bool:
	return states.get(tag, {}).has(area)


func in_state(p: Dictionary) -> bool:
	return is_state(str(p.get("owner", "")), area_of(p))


func is_territorial(tag: String, p: Dictionary) -> bool:
	return tag in p.get("territorial", [])


## Núcleo pleno do dono?
func full_core(p: Dictionary) -> bool:
	var o := str(p.get("owner", ""))
	return o != "" and (not p.has("cores") or o in p["cores"]) and not is_territorial(o, p)


## Províncias do país na área.
func provinces(tag: String, area: String) -> Array:
	return (_by_area.get(area, []) as Array).filter(func(pid): return map.provinces[pid]["owner"] == tag)


func _capital_area(tag: String) -> String:
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	return area_of(map.provinces[cap]) if cap >= 0 and cap < map.provinces.size() and map.provinces[cap]["owner"] == tag else ""


func why_not_make(tag: String, area: String) -> String:
	if is_state(tag, area):
		return Loc.s("Já é um estado", "Already a state")
	var ps := provinces(tag, area)
	if ps.is_empty():
		return "?"
	for pid in ps:
		var p: Dictionary = map.provinces[pid]
		if p.has("cores") and not (tag in p["cores"]):
			return Loc.s("%s ainda não é um núcleo nosso", "%s is not one of our cores yet") % p["name"]
	return ""


func make(tag: String, area: String) -> bool:
	if why_not_make(tag, area) != "":
		return false
	states.get_or_add(tag, {})[area] = true
	_refresh(tag, area)
	return true


func why_not_abandon(tag: String, area: String) -> String:
	if not is_state(tag, area):
		return "?"
	if area == _capital_area(tag):
		return Loc.s("O estado da capital não pode virar território", "The capital state cannot become a territory")
	return ""


## Estado → território: os núcleos plenos viram territoriais (os pontos gastos não voltam), o édito e a prosperidade acabam.
func abandon(tag: String, area: String) -> bool:
	if why_not_abandon(tag, area) != "":
		return false
	states[tag].erase(area)
	for pid in provinces(tag, area):
		var p: Dictionary = map.provinces[pid]
		if not p.has("cores") or tag in p["cores"]:
			_set_territorial(tag, p, true)
	edicts.erase(tag + "|" + area)
	prosperity.erase(tag + "|" + area)
	_refresh(tag, area)
	return true


func _set_territorial(tag: String, p: Dictionary, on: bool) -> void:
	var t: Array = p.get("territorial", [])
	if on and not (tag in t):
		t.append(tag)
	elif not on:
		t.erase(tag)
	p["territorial"] = t


## O núcleo acabou de ser criado (`Cores`): num território, ou feito pela metade, é territorial.
func core_made(tag: String, pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	_set_territorial(tag, p, not is_state(tag, area_of(p)))
	_refresh(tag, area_of(p))


func core_full(tag: String, pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	_set_territorial(tag, p, false)
	_refresh(tag, area_of(p))


func _refresh(tag: String, area: String) -> void:
	_cost.erase(tag)
	_maint.erase(tag)
	for pid in provinces(tag, area):
		_apply_mods(pid)
		if economy and economy.autonomy:
			economy.autonomy.reapply(pid)
	map.owner_version += 1
	power.invalidate(tag)
	if tag == power.player:
		var ps := provinces(tag, area)
		changed.emit(ps[0] if not ps.is_empty() else -1)


func _on_owner_changed(pid: int, old: String, tag: String) -> void:
	var p: Dictionary = map.provinces[pid]
	var area := area_of(p)
	if old != "":
		if is_territorial(old, p):               # o núcleo territorial se perde com a província
			_set_territorial(old, p, false)
			if p.has("cores"):
				(p["cores"] as Array).erase(old)
		if provinces(old, area).is_empty():
			states.get(old, {}).erase(area)
			edicts.erase(old + "|" + area)
			prosperity.erase(old + "|" + area)
	# país que nasce ou herda: a área da capital é sempre estado; com núcleo pleno, a área dele também
	if tag != "" and (int(map.countries.get(tag, {}).get("capital", -1)) == pid or not states.has(tag)):
		states.get_or_add(tag, {})[area] = true
	for t in [old, tag]:
		_cost.erase(t)
		_maint.erase(t)
	_apply_mods(pid)


# ------------------------------------------------------------------ autonomia mínima
func min_autonomy(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var o := str(p.get("owner", ""))
	if o == "" or p.get("sea", false):
		return 0.0
	if not in_state(p):
		return float(_block("territory_core").get("min_local_autonomy", 90.0))
	if is_territorial(o, p):
		return float(_block("colonial_core").get("min_local_autonomy", 50.0))
	return 0.0


# ------------------------------------------------------------------ posto do governo
## 1 ducado, 2 reino, 3 império: o imperador é sempre império; vassalos e marcas são sempre ducado; sem posto no
## histórico, reino (como o EU4 mostra a Suécia e a França em 1444).
func rank(tag: String) -> int:
	if map.emperor == tag:
		return 3
	var ov: Array = diplomacy.overlord(tag) if diplomacy else []
	if ov.size() > 1 and str(ov[1]) in ["vassal", "march"]:
		return 1
	var r: Variant = map.countries.get(tag, {}).get("rank")
	return clampi(int(r), 1, 3) if r != null and int(r) > 0 else 2


## Efeitos do posto (common/government_ranks), somados em `MonarchPower._sum_mods`.
func rank_modifiers(tag: String) -> Dictionary:
	return WarExhaustion._nums(Eu4Data.merged("common/government_ranks").get(str(rank(tag)), []))


# ------------------------------------------------------------------ capacidade de governo
## Custo de governar a província: desenvolvimento × (1 − 75% em território, − 50% com núcleo territorial num estado, − 100%
## no estado da capital, construções, casas de governo da área, state_governing_cost do país), no mínimo 1% do
## desenvolvimento, + os valores fixos (casa de governo −10).
func province_cost(p: Dictionary) -> float:
	var o := str(p.get("owner", ""))
	var dev := float(p["development"])
	var area := area_of(p)
	var f := map.building_mod(p, "local_governing_cost")
	for pid in _by_area.get(area, []):
		var q: Dictionary = map.provinces[pid]
		if q["owner"] == o and not q.get("buildings", []).is_empty():
			f += map.building_mod(q, "statewide_governing_cost")
	if not is_state(o, area):
		f += float(_block("territory_core").get("local_governing_cost", -0.75))
	else:
		if is_territorial(o, p):
			f += float(_block("colonial_core").get("local_governing_cost", -0.5))
		if area == _capital_area(o):
			f += float(_block("in_capital_state").get("local_governing_cost", -1.0))
		f += power.modifier(o, "state_governing_cost")
	return maxf(0.0, dev * maxf(0.01, 1.0 + f) + map.building_mod(p, "local_governing_cost_increase"))


func used(tag: String) -> float:
	var key := _now()                 # uma vez por mês, ou quando um estado, núcleo ou dono muda
	if key != _cost_key:
		_cost_key = key
		_cost.clear()
		_cap.clear()
	if not _cost.has(tag):
		var s := 0.0
		for p in map.provinces_of(tag):
			if not p.get("sea", false):
				s += province_cost(p)
		_cost[tag] = s
	return _cost[tag]


## (200 de base + tecnologia adm + posto, reformas e outros) × (1 + governing_capacity_modifier).
func capacity(tag: String) -> float:
	used(tag)                         # mantém o cache do mês
	if not _cap.has(tag):
		var c := float(map.trade_rules.get("base_values", {}).get("governing_capacity", 200))
		var techs: Array = map.technologies.get("adm", [])
		for i in mini(power.tech(tag, "adm") + 1, techs.size()):
			c += float(techs[i].get("modifiers", {}).get("governing_capacity", 0.0))
		_cap[tag] = maxf(1.0, (c + power.modifier(tag, "governing_capacity")) * maxf(0.0, 1.0 + power.modifier(tag, "governing_capacity_modifier")))
	return _cap[tag]


## Quanto passa da capacidade (0 = nada, 1 = o dobro).
func excess(tag: String) -> float:
	return maxf(0.0, used(tag) / capacity(tag) - 1.0)


## Penalidade de passar da capacidade, somada em `MonarchPower.modifier` fora do cache.
func effect(tag: String, key: String) -> float:
	var b := _block("over_governing_capacity_modifier")
	return float(b[key]) * excess(tag) if b.has(key) else 0.0


func effects(tag: String) -> Dictionary:
	var out := {}
	var x := excess(tag)
	if x > 0.0:
		for k in _block("over_governing_capacity_modifier"):
			out[k] = float(_mods["over_governing_capacity_modifier"][k]) * x
	return out


func capacity_text(tag: String, fmt_mods: Callable) -> String:
	var t := Loc.s("Capacidade de governo: %d de %d", "Governing capacity: %d of %d") % [roundi(used(tag)), roundi(capacity(tag))]
	var e := {}
	for k in effects(tag):
		if k in ["stability_cost_modifier", "ae_impact", "improve_relation_modifier", "advisor_cost"]:
			e[k] = effect(tag, k)
	if not e.is_empty() and fmt_mods.is_valid():
		t += "\n" + Loc.s("Acima da capacidade:", "Over capacity:") + " " + str(fmt_mods.call(e))
	return t


# ------------------------------------------------------------------ manutenção
## Ducados por mês do estado (0 num território).
func maintenance(tag: String, area: String) -> float:
	if not is_state(tag, area):
		return 0.0
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	var cont := str(map.provinces[cap].get("continent", "")) if cap >= 0 else ""
	var country := power.modifier(tag, "state_maintenance_modifier") + economy.inflation_of(tag) * 0.01
	if edicts.has(tag + "|" + area):
		country += float(Eu4Data.define("NEconomy", "EDICTS_COST_INCREASE", 2))
	if area == _capital_area(tag):
		country += float(_block("in_capital_state").get("local_state_maintenance_modifier", -0.5))
	var s := 0.0
	var cc := Vector2.ZERO
	if cap >= 0:
		var ca: Array = map.provinces[cap]["center"]
		cc = Vector2(float(ca[0]), float(ca[1]))
	for pid in provinces(tag, area):
		var p: Dictionary = map.provinces[pid]
		var f := country + map.building_mod(p, "local_state_maintenance_modifier")
		if cap >= 0:          # STATE_MAINTENANCE_DISTANCE_FACTOR por unidade de distância da capital (APROXIMAÇÃO: px do mapa)
			var pc: Array = p["center"]
			f += _nc("STATE_MAINTENANCE_DISTANCE_FACTOR", 0.001) * map.wrap_distance(cc, Vector2(float(pc[0]), float(pc[1])))
		if cont != "" and str(p.get("continent", "")) != cont:
			f += _nc("STATE_MAINTENANCE_CONTINENT_FACTOR", 0.25)
		if not _accepted(tag, str(p.get("culture", ""))):
			f += _nc("STATE_MAINTENANCE_CULTURE_FACTOR", 0.25)
		s += float(p["development"]) * _nc("STATE_MAINTENANCE_DEV_FACTOR", 0.007) * maxf(0.0, 1.0 + f)
	return s


func _accepted(tag: String, cul: String) -> bool:
	var c: Dictionary = map.countries.get(tag, {})
	return cul == "" or cul == str(c.get("primary_culture", "")) or cul in c.get("accepted_cultures", [])


func total_maintenance(tag: String) -> float:
	var key := _now()
	var c: Array = _maint.get(tag, [])
	if c.is_empty() or c[0] != key:
		var s := 0.0
		for area in states.get(tag, {}):
			s += maintenance(tag, area)
		c = [key, s]
		_maint[tag] = c
	return c[1]


var _maint := {}                      # tag -> [mês, total] (cache do mês; refeito quando um estado muda)


# ------------------------------------------------------------------ éditos
func edict_list(tag: String) -> Array:
	var all := Eu4Data.merged("common/state_edicts")
	return all.keys().filter(func(id): return cbs.check(_tree(all[id], "potential"), tag, tag) == true)


func _tree(t: Variant, key: String) -> Array:
	var v: Variant = Estates.tget(t, key)
	return v if v is Array else []


func edict_of(tag: String, area: String) -> String:
	return str(edicts.get(tag + "|" + area, {}).get("id", ""))


func edict_mods(id: String) -> Dictionary:
	return WarExhaustion._nums(Estates.tget(Eu4Data.merged("common/state_edicts").get(id, []), "modifier"))


static func edict_name(id: String) -> String:
	return Loc.t(id, Eu4Importer.pretty_key(id.trim_prefix("edict_")))


## Motivo de não poder pôr o édito `id` ("" = tirar o atual).
func why_not_edict(tag: String, area: String, id: String) -> String:
	if not is_state(tag, area):
		return Loc.s("Territórios não têm éditos", "Territories cannot have edicts")
	var e: Dictionary = edicts.get(tag + "|" + area, {})
	if not e.is_empty():
		if e["id"] == id:
			return Loc.s("Este édito já vale", "This edict is already active")
		var until := int(e["since"]) + int(Eu4Data.define("NEconomy", "EDICTS_DURATION_MONTHS", 12))
		if _now() < until:
			return Loc.s("Só pode mudar em %s", "Can only change in %s") % Loc.date((until - 1) / 12, (until - 1) % 12 + 1, 1)
	elif id == "":
		return Loc.s("Não há édito", "There is no edict")
	if id != "" and cbs.check(_tree(Eu4Data.merged("common/state_edicts").get(id, []), "allow"), tag, tag) != true:
		return Loc.s("As condições do édito não são cumpridas", "The edict's requirements are not met")
	return ""


func enact(tag: String, area: String, id: String) -> bool:
	if why_not_edict(tag, area, id) != "":
		return false
	if id == "":
		edicts.erase(tag + "|" + area)
	else:
		edicts[tag + "|" + area] = {"id": id, "since": _now()}
	_refresh(tag, area)
	return true


func _now() -> int:
	return clock.year * 12 + clock.month


## `p["state_mods"]`: efeitos do édito (só com núcleo) e da prosperidade, somados por `MapView.building_mod`; −2% de força
## missionária em território ou com núcleo territorial.
func _apply_mods(pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	var o := str(p.get("owner", ""))
	var out := {}
	if o != "":
		var key := o + "|" + area_of(p)
		if edicts.has(key) and (not p.has("cores") or o in p["cores"]):
			out = edict_mods(edicts[key]["id"])
		if float(prosperity.get(key, 0.0)) >= 100.0:
			for k in _block("prosperity"):
				out[k] = float(out.get(k, 0.0)) + float(_mods["prosperity"][k])
		if not full_core(p) or not in_state(p):
			out["local_missionary_strength"] = float(out.get("local_missionary_strength", 0.0)) + float(_block("non_core").get("local_missionary_strength", -0.02))
	if out.is_empty():
		p.erase("state_mods")
	else:
		p["state_mods"] = out


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	clock.each(states.keys(), _month_of)


func _month_of(tag: String) -> void:
	if not map.owns_any(tag):
		states.erase(tag)
		return
	var st := stability.of(tag) if stability else 0
	var m: Dictionary = map.countries[tag].get("monarch", {})
	var chance := 0.05 * (int(m.get("adm", 0)) + int(m.get("dip", 0)) + int(m.get("mil", 0)))
	for area in states[tag].keys():
		var key: String = tag + "|" + area
		var v := float(prosperity.get(key, 0.0))
		var nv := v
		# wiki: só cresce sem devastação no estado; com devastação ou estabilidade negativa, cai
		var devastated := false
		for pid in provinces(tag, area):
			if float(map.provinces[pid].get("devastation", 0.0)) > 0.0:
				devastated = true
				break
		if st > 0 and not devastated:
			if v < 100.0 and _rng.randf() < chance:
				nv = minf(100.0, v + _nc("PROSPERITY_INCREASE_SIZE", 1.0))
		elif (st < 0 or devastated) and v > 0.0:
			nv = maxf(0.0, v + _nc("PROSPERITY_MONTHLY_DECLINE", -2.0))
		if nv != v:
			prosperity[key] = nv
			if (nv >= 100.0) != (v >= 100.0):
				_refresh(tag, area)
	if tag != power.player:
		_ai(tag)


## IA, uma coisa por mês: com capacidade livre faz o território de maior desenvolvimento virar estado; senão completa o
## núcleo pleno mais barato num estado. Acima da capacidade + GOVERNING_CAPACITY_OVER_PERCENTAGE_TOLERATED (50%), solta o
## estado de menor desenvolvimento. O édito de unidade religiosa enquanto converte uma província (ai_will_do 100).
## APROXIMAÇÃO: os outros éditos dependem de condições que o jogo não avalia.
func _ai(tag: String) -> void:
	var areas := {}
	for p in map.provinces_of(tag):
		if not p.get("sea", false):
			var a := area_of(p)
			areas[a] = float(areas.get(a, 0.0)) + float(p["development"])
	var best := ""
	for a in areas:
		if not is_state(tag, a) and (best == "" or areas[a] > areas[best]) and why_not_make(tag, a) == "":
			best = a
	if best != "" and used(tag) + areas[best] * 0.25 <= capacity(tag):
		make(tag, best)
		return
	if excess(tag) > float(Eu4Data.define("NAI", "GOVERNING_CAPACITY_OVER_PERCENTAGE_TOLERATED", 0.5)):
		var worst := ""
		for a in states[tag]:
			if a != _capital_area(tag) and areas.has(a) and (worst == "" or areas[a] < areas[worst]):
				worst = a
		if worst != "":
			abandon(tag, worst)
			return
	if power.cores:
		var pick := -1
		for p in map.provinces_of(tag):
			var pid := int(p["id"])
			if is_territorial(tag, p) and in_state(p) and (pick < 0 or power.cores.upgrade_cost(tag, pid) < power.cores.upgrade_cost(tag, pick)):
				pick = pid
		if pick >= 0 and power.points(tag, "adm") >= power.cores.upgrade_cost(tag, pick) + 50:
			power.cores.upgrade(tag, pick)
	var conv := {}
	if power.religion:
		for pid in power.religion.missions.get(tag, {}):
			conv[area_of(map.provinces[int(pid)])] = true
	for a in states[tag].keys():
		var cur := edict_of(tag, a)
		if conv.has(a) and cur == "":
			enact(tag, a, "edict_religious_unity")
		elif not conv.has(a) and cur == "edict_religious_unity":
			enact(tag, a, "")
