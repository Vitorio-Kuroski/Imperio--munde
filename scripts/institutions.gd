class_name Institutions
extends RefCounted
## Instituições (mapa do EU4): Feudalismo, Renascimento, Colonialismo, Imprensa...
## Regras pela wiki do EU4 (Institutions) e pelo common/institutions (`_defs`, lido do Eu4Data):
##  - Presença por província (0 a 100%). Em 1444 vem do "history" do common/institutions (o importador grava em
##    `institutions` das províncias).
##  - Surgimento: no começo de cada ano, cada província onde o `can_start` vale tem `start_chance`% de fazê-la
##    nascer ali (a primeira que tirar); a província fica com 100%, guarda a origem (`<id>_origin`) e o dono
##    recebe o evento do `on_start`. Sem os dados (importação antiga): a data e a província históricas.
##  - Difusão: por ano, a soma dos `factor` dos `modifier` do `embracement_speed` cujas condições valem
##    (× desenvolvimento com `scale = yes`), × (1 + global_institution_spread do dono + local_institution_spread
##    da província); um doze avos por mês. O ritmo de cada província fica em cache (`_rate`) e é refeito quando
##    muda algo que ele lê: uma vizinha completa a instituição, o dono adota/muda — e, em rodízio, 1/12 das
##    províncias por mês (condições de ano, estamentos, comércio...). Ao nascer, a origem, as vizinhas e as terras
##    do dono na hora; o resto pelo rodízio (APROXIMAÇÃO de desempenho: refazer todas de uma vez custava ~4 s).
##  - Desenvolver uma província dá à instituição mais antiga que ainda não está completa ali
##    INSTITUTION_BONUS_FROM_IMP_DEVELOPMENT ÷ INSTITUTION_BASE_IMP_DEVELOPMENT (1/6) do novo desenvolvimento,
##    até INSTITUTION_CAP_IMP_DEVELOPMENT (10).
##  - Adotar (embrace): presente em ≥ 10% do desenvolvimento do país (com a autonomia), `can_embrace` do arquivo;
##    custa EMBRACE_INSTITUTION_COST (2,5) ducados por desenvolvimento (com a autonomia) que ainda não a tem,
##    × (1 + embracement_cost) × (1 + 0,5% por ano desde 1444). Em 1444 cada país adota as que estão em metade
##    ou mais do seu desenvolvimento (APROXIMAÇÃO). A IA adota quando o custo cabe em `ai_will_do` × renda do mês.
##  - Cada instituição esperada por uma tecnologia e não adotada encarece a pesquisa pelo valor esperado.

signal changed(tag: String)

## Sem os dados do common/institutions: o ritmo antigo (por mês).
const SPREAD_NEIGHBOR := 2.5
const SPREAD_CAPITAL := 1.0
const EMBRACE_MIN := 0.10
const START_EMBRACE := 0.5
## Aumento do custo de adotar por ano desde 1444 (wiki Institutions#Embracing institutions).
const EMBRACE_YEARLY := 0.005
const START_YEAR := 1444

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var cbs: CasusBelli               # main.gd define (condições do common/institutions)
var events: Events                # main.gd define (on_start)
var siege: Siege                  # main.gd define (under_siege na difusão)
var list: Array = []             # instituições na ordem do arquivo
var by_id := {}
var born := {}                   # id -> true
var origin := {}                 # id -> província onde nasceu
var progress := {}               # id -> PackedFloat32Array (por província)
var front := {}                  # id -> {pid: true} (sem os dados: províncias vizinhas de uma completa)
var embraced := {}               # tag -> {id: true}
var _rate := {}                  # id -> PackedFloat32Array: % por ano (antes dos modificadores de difusão)
var _dirty := {}                 # id -> {pid: true} ritmos a refazer
var _defs := {}                  # id -> árvore do common/institutions
var _stats := {}                 # id -> tag -> [desenvolvimento total, desenvolvimento com a instituição]
var _border := {}                # pid -> [vizinhas por terra ou a uma zona de mar]
var _node_members := {}          # nó -> [pids]


func setup(m: MapView, c: GameClock, pw: MonarchPower, eco: Economy) -> void:
	map = m
	clock = c
	power = pw
	economy = eco
	list = map.institutions
	_defs = Eu4Data.merged("common/institutions") if Eu4Data.available() else {}
	for inst in list:
		by_id[inst["id"]] = inst
		var arr := PackedFloat32Array()
		arr.resize(map.provinces.size())
		progress[inst["id"]] = arr
		var rt := PackedFloat32Array()
		rt.resize(map.provinces.size())
		_rate[inst["id"]] = rt
		front[inst["id"]] = {}
		_dirty[inst["id"]] = {}
	for p in map.provinces:
		for iid in p.get("institutions", []):
			if progress.has(iid):
				progress[iid][int(p["id"])] = 100.0
				born[iid] = true
	for iid in born:
		_rebuild_front(iid)
		_mark_all(iid)
	for tag in map.countries:
		embraced[tag] = {}
		for iid in born:
			if present(tag, iid) >= START_EMBRACE:
				embraced[tag][iid] = true
	clock.month_passed.connect(_on_month)
	clock.year_passed.connect(_on_year)
	map.owner_changed.connect(_on_owner_changed)


func enabled() -> bool:
	return not list.is_empty()


## Regras do arquivo (common/institutions) disponíveis para esta instituição.
func _scripted(iid: String) -> bool:
	return cbs != null and _defs.get(iid) is Array


func name_of(iid: String) -> String:
	return by_id.get(iid, {}).get("name", iid)


func has_embraced(tag: String, iid: String) -> bool:
	return embraced.get(tag, {}).has(iid)


## A instituição mais recente que já surgiu (a que o modo de mapa mostra).
func focus() -> String:
	var f := ""
	for inst in list:
		if born.has(inst["id"]):
			f = inst["id"]
	return f


func province_progress(iid: String, pid: int) -> float:
	return float(progress[iid][pid]) if progress.has(iid) else 0.0


static func _kv(items: Array, k: String) -> Variant:
	for it in items:
		if it[0] == k:
			return it[1]
	return null


## Desenvolvimento com a autonomia (wiki: o limite de 10% e o custo usam o desenvolvimento "autonomy-modified").
func _auto_dev(p: Dictionary) -> float:
	return maxf(1.0, float(p["development"])) * (1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0))


## Soma, numa passada, o desenvolvimento total e o com a instituição de cada país.
func _recount(iid: String) -> void:
	var st := {}
	var arr: PackedFloat32Array = progress[iid]
	for p in map.provinces:
		var tag: String = p["owner"]
		if tag == "":
			continue
		var d := _auto_dev(p)
		if not st.has(tag):
			st[tag] = [0.0, 0.0]
		st[tag][0] += d
		st[tag][1] += d * arr[int(p["id"])] / 100.0
	_stats[iid] = st


func _stat(tag: String, iid: String) -> Array:
	if not progress.has(iid):
		return [0.0, 0.0]
	if not _stats.has(iid):
		_recount(iid)
	return _stats[iid].get(tag, [0.0, 0.0])


## Fração (0 a 1) do desenvolvimento do país em que a instituição está presente.
func present(tag: String, iid: String) -> float:
	var s := _stat(tag, iid)
	return s[1] / s[0] if s[0] > 0.0 else 0.0


## Custo para adotar: EMBRACE_INSTITUTION_COST ducados por desenvolvimento (com a autonomia) que ainda não tem a
## instituição × (1 + embracement_cost) × (1 + 0,5% por ano desde 1444).
func embrace_cost(tag: String, iid: String) -> float:
	var s := _stat(tag, iid)
	var per := float(Eu4Data.define("NCountry", "EMBRACE_INSTITUTION_COST", 2.5))
	var years := maxi(0, clock.year - START_YEAR)
	return (s[0] - s[1]) * per * maxf(0.0, 1.0 + power.modifier(tag, "embracement_cost")) * (1.0 + EMBRACE_YEARLY * years)


## Motivo para não poder adotar ("" = pode).
func why_not_embrace(tag: String, iid: String) -> String:
	if not born.has(iid):
		return Loc.s("Ainda não surgiu", "Has not appeared yet")
	if has_embraced(tag, iid):
		return Loc.s("Já adotada", "Already embraced")
	if present(tag, iid) < EMBRACE_MIN:
		return Loc.s("Precisa estar em 10% do desenvolvimento", "Must be present in 10% of the development")
	if _scripted(iid):
		var ce: Variant = _kv(_defs[iid], "can_embrace")
		if ce is Array and cbs.check(ce, tag, "") != true:
			return Loc.s("Condições do EU4 não cumpridas", "EU4 conditions not met")
	if economy.money(tag) < embrace_cost(tag, iid):
		return Loc.s("Ducados insuficientes", "Not enough ducats")
	return ""


func can_embrace(tag: String, iid: String) -> bool:
	return why_not_embrace(tag, iid) == ""


func embrace(tag: String, iid: String) -> bool:
	if not can_embrace(tag, iid) or not economy.spend(tag, embrace_cost(tag, iid)):
		return false
	embraced[tag][iid] = true
	power.invalidate(tag)
	_mark_country(tag)               # "owner has embraced" (fator 2 por desenvolvimento) muda o ritmo
	if tag == power.player:
		changed.emit(tag)
	return true


## Acréscimo no custo de uma tecnologia: soma do valor esperado das instituições não adotadas.
func tech_penalty(tag: String, tech: Dictionary) -> float:
	var pen := 0.0
	var exp: Dictionary = tech.get("institutions", {})
	for iid in exp:
		if by_id.has(iid) and not has_embraced(tag, iid):
			pen += float(exp[iid])
	return pen


## Bônus das instituições adotadas (somados em MonarchPower.modifier).
func modifiers(tag: String) -> Dictionary:
	var out := {}
	for iid in embraced.get(tag, {}):
		var b: Dictionary = by_id[iid].get("bonus", {})
		for k in b:
			if b[k] is float or b[k] is int:
				out[k] = float(out.get(k, 0.0)) + float(b[k])
	return out


func _land_neighbors(pid: int) -> Array:
	var out := []
	for q in map.provinces[pid]["neighbors"]:
		var qi := int(q)
		if qi > 0 and not map.provinces[qi]["sea"]:
			out.append(qi)
	return out


## Vizinhas por terra e as províncias a uma zona de mar de distância (escopo any_friendly_coast_border_province).
func coast_border(pid: int) -> Array:
	if _border.has(pid):
		return _border[pid]
	var seen := {pid: true}
	var out := []
	for q in map.provinces[pid]["neighbors"]:
		var qi := int(q)
		if qi <= 0 or seen.has(qi):
			continue
		if map.provinces[qi]["sea"]:
			for r in map.provinces[qi]["neighbors"]:
				var ri := int(r)
				if ri > 0 and not seen.has(ri) and not map.provinces[ri]["sea"]:
					seen[ri] = true
					out.append(ri)
		else:
			seen[qi] = true
			out.append(qi)
	_border[pid] = out
	return out


## Províncias do mesmo nó de comércio (escopo any_trade_node_member_province).
func node_members(pid: int) -> Array:
	var n := str(map.provinces[pid].get("trade_node", ""))
	if _node_members.is_empty():
		for p in map.provinces:
			var k := str(p.get("trade_node", ""))
			if k != "" and not p.get("sea", false):
				if not _node_members.has(k):
					_node_members[k] = []
				_node_members[k].append(int(p["id"]))
	return _node_members.get(n, [])


## Soma `v` ao progresso de `iid` nas províncias de `tag` na área da capital (partilha de conhecimento do EU4).
func add_progress_in_capital_area(tag: String, iid: String, v: float) -> void:
	if not progress.has(iid):
		return
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap < 0:
		return
	var area := str(map.provinces[cap].get("area", ""))
	for p in map.provinces_of(tag):
		if str(p.get("area", "")) == area:
			_add(iid, int(p["id"]), v)
	_stats.erase(iid)


## Desenvolver dá à instituição mais antiga ainda incompleta na província 1/6 do novo desenvolvimento (até 10).
func on_develop(pid: int) -> void:
	var dev := float(map.provinces[pid]["development"])
	var gain := minf(float(Eu4Data.define("NCountry", "INSTITUTION_CAP_IMP_DEVELOPMENT", 10)),
			dev * float(Eu4Data.define("NCountry", "INSTITUTION_BONUS_FROM_IMP_DEVELOPMENT", 5)) \
			/ float(Eu4Data.define("NCountry", "INSTITUTION_BASE_IMP_DEVELOPMENT", 30)))
	for inst in list:
		var iid: String = inst["id"]
		if born.has(iid) and progress[iid][pid] < 100.0:
			_add(iid, pid, gain)
			_stats.erase(iid)
			return


## Soma ao progresso; ao completar, as vizinhas têm o ritmo refeito (a condição "presente na vizinha" mudou).
func _add(iid: String, pid: int, v: float) -> void:
	var arr: PackedFloat32Array = progress[iid]
	var was := arr[pid] >= 100.0
	arr[pid] = clampf(arr[pid] + v, 0.0, 100.0)
	progress[iid] = arr
	if (arr[pid] >= 100.0) != was:
		_dirty[iid][pid] = true
		for q in coast_border(pid):
			_dirty[iid][q] = true
		if not _scripted(iid):
			_rebuild_front(iid)


func _rebuild_front(iid: String) -> void:
	var f := {}
	var arr: PackedFloat32Array = progress[iid]
	for p in map.provinces:
		var pid := int(p["id"])
		if arr[pid] >= 100.0:
			for q in _land_neighbors(pid):
				if arr[q] < 100.0:
					f[q] = true
	front[iid] = f


func _date_num(s: String) -> int:
	var p := s.split(".")
	if p.size() < 3 or not p[0].is_valid_int():
		return 99999999
	return int(p[0]) * 10000 + int(p[1]) * 100 + int(p[2])


# ------------------------------------------------------------------ ritmo de difusão (embracement_speed)
func _mark_all(iid: String) -> void:
	for p in map.provinces:
		if not p.get("sea", false) and str(p.get("owner", "")) != "":
			_dirty[iid][int(p["id"])] = true


func _mark_country(tag: String) -> void:
	for iid in born:
		for p in map.provinces_of(tag):
			_dirty[iid][int(p["id"])] = true


func _on_owner_changed(pid: int, _old: String, _new: String) -> void:
	for iid in born:
		_dirty[iid][pid] = true
		_stats.erase(iid)


## % por ano de `iid` na província (antes dos modificadores de difusão): a soma dos `factor` do embracement_speed
## cujas condições valem, × desenvolvimento nos com `scale = yes`.
func _compute_rate(iid: String, pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var o := str(p.get("owner", ""))
	if o == "" or p.get("sea", false) or progress[iid][pid] >= 100.0:
		return 0.0
	var es: Variant = _kv(_defs[iid], "embracement_speed")
	if not (es is Array):
		return 0.0
	var dev := float(p["development"])
	var total := 0.0
	for mod in es:
		if mod[0] != "modifier" or not (mod[1] is Array):
			continue
		var factor := 0.0
		var scale := false
		var body := []
		var pot: Variant = null
		for x in mod[1]:
			match str(x[0]):
				"factor":
					factor = float(str(x[1]))
				"scale":
					scale = str(x[1]) == "yes"
				"potential":
					pot = x[1]
				"force_potential":
					pass
				_:
					body.append(x)
		if pot is Array and cbs.check_province(pot, pid, o, "") != true:
			continue
		if cbs.check_province(body, pid, o, "") == true:
			total += factor * (dev if scale else 1.0)
	return total


## Refaz os ritmos marcados e os do rodízio do mês (aos poucos, no orçamento do relógio).
func _refresh_rates() -> void:
	var slot := clock.month - 1
	for iid in born:
		if not _scripted(iid):
			continue
		for p in map.provinces:
			var pid := int(p["id"])
			if pid % 12 == slot and not p.get("sea", false) and str(p.get("owner", "")) != "":
				_dirty[iid][pid] = true
		var pids: Array = _dirty[iid].keys()
		_dirty[iid] = {}
		clock.each(pids, func(pid):
			var rt: PackedFloat32Array = _rate[iid]
			rt[int(pid)] = _compute_rate(iid, int(pid))
			_rate[iid] = rt)


var _static_cache := {}


func _st(name: String, key: String) -> float:
	var k := name + "|" + key
	if not _static_cache.has(k):
		_static_cache[k] = float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(name, [])).get(key, 0.0))
	return _static_cache[k]


## Modificador de difusão na província (o "Spread" da janela de instituições do EU4): global do dono (efeitos,
## paz) + local (construções, modificadores, centro de comércio, devastação pelo `building_mod`) + os modificadores
## estáticos de common/static_modifiers: port (costeira), in_state, in_capital_state, provincial_tax_income × imposto
## base, occupied, under_siege, active_missionary. Estocolmo 1444: 10 + 10 + 5 + 6 × 2 + 10 (paz) + 10 (entreposto)
## = 57%, como o print do EU4.
func spread_mod(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var o := str(p.get("owner", ""))
	var s := map.building_mod(p, "local_institution_spread")
	if bool(p.get("coastal", false)):
		s += _st("port", "local_institution_spread")
	s += _st("provincial_tax_income", "local_institution_spread") * float(p.get("base_tax", 0))
	if o == "":
		return s
	s += power.modifier(o, "global_institution_spread")
	var st: States = power.states
	if st and st.in_state(p):
		s += _st("in_state", "local_institution_spread")
		if st.area_of(p) == st._capital_area(o):
			s += _st("in_capital_state", "local_institution_spread")
	var war: War = cbs.war if cbs else null
	if war:
		if not war.at_war(o):
			s += _st("peace", "global_institution_spread")
		if war.controller_of(pid) != o:
			s += _st("occupied", "local_institution_spread")
	if siege and siege.sieges.has(pid):
		s += _st("under_siege", "local_institution_spread")
	if power.religion and power.religion.missions.get(o, {}).has(pid):
		s += _st("active_missionary", "local_institution_spread")
	return s


## Um mês de difusão: progresso += ritmo ÷ 12 × (1 + spread_mod).
func _spread_month() -> void:
	for iid in born:
		if not _scripted(iid):
			_spread_old(iid)
			continue
		var rt: PackedFloat32Array = _rate[iid]
		var arr: PackedFloat32Array = progress[iid]
		for pid in rt.size():
			var r := rt[pid]
			if r <= 0.0 or arr[pid] >= 100.0:
				continue
			_add(iid, pid, r / 12.0 * maxf(0.0, 1.0 + spread_mod(pid)))
		_stats.erase(iid)


## Sem os dados do common/institutions: o ritmo antigo pelas fronteiras.
func _spread_old(iid: String) -> void:
	var arr: PackedFloat32Array = progress[iid]
	var done := []
	for pid in front[iid]:
		var owner: String = map.provinces[pid]["owner"]
		var gain := SPREAD_NEIGHBOR
		if owner != "":
			gain *= maxf(0.0, 1.0 + power.modifier(owner, "global_institution_spread"))
			var cap := int(map.countries.get(owner, {}).get("capital", 0))
			if cap > 0 and arr[cap] >= 100.0:
				gain += SPREAD_CAPITAL
		gain *= maxf(0.0, 1.0 + map.building_mod(map.provinces[pid], "local_institution_spread"))
		arr[pid] = minf(100.0, arr[pid] + gain)
		if arr[pid] >= 100.0:
			done.append(pid)
	progress[iid] = arr
	_stats.erase(iid)
	for pid in done:
		front[iid].erase(pid)
		for q in _land_neighbors(pid):
			if arr[q] < 100.0:
				front[iid][q] = true


# ------------------------------------------------------------------ surgimento
func _born_at(iid: String, pid: int) -> void:
	born[iid] = true
	origin[iid] = pid
	progress[iid][pid] = 100.0
	_stats.erase(iid)
	_rebuild_front(iid)
	_dirty[iid][pid] = true
	for q in coast_border(pid):
		_dirty[iid][q] = true
	var o := str(map.provinces[pid].get("owner", ""))
	if o != "":
		for q in map.provinces_of(o):
			_dirty[iid][int(q["id"])] = true
	var os: Variant = _kv(_defs.get(iid, []), "on_start") if _defs.get(iid) is Array else null
	if events and o != "" and os != null:
		events.fire(str(os), o, pid)


## Começo do ano: cada província onde o can_start vale tem start_chance% de fazer a instituição nascer ali.
func _on_year() -> void:
	for inst in list:
		var iid: String = inst["id"]
		if born.has(iid) or not _scripted(iid):
			continue
		var cs: Variant = _kv(_defs[iid], "can_start")
		if not (cs is Array):
			continue
		# as condições que não dependem da província (ano, instituição anterior) uma vez só: antes da data, nada
		var glob := []
		for it in cs:
			if str(it[0]) in ["is_year", "is_institution_enabled"]:
				glob.append(it)
		if not glob.is_empty() and cbs.check(glob, "", "") != true:
			continue
		var chance := float(str(_kv(_defs[iid], "start_chance") if _kv(_defs[iid], "start_chance") != null else 0)) / 100.0
		var pids := []
		for p in map.provinces:
			if not p.get("sea", false) and str(p.get("owner", "")) != "":
				pids.append(int(p["id"]))
		clock.each(pids, func(pid):
			if born.has(iid):
				return
			var o := str(map.provinces[int(pid)]["owner"])
			if o != "" and cbs.check_province(cs, int(pid), o, "") == true and randf() < chance:
				_born_at(iid, int(pid)))


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	if list.is_empty():
		return
	var today := clock.year * 10000 + clock.month * 100 + clock.day
	# sem os dados do common/institutions: surgimento na data e província históricas
	for inst in list:
		var iid: String = inst["id"]
		if born.has(iid) or _scripted(iid) or _date_num(inst.get("start_date", "")) > today:
			continue
		var sp := int(inst.get("start_province", 0))
		if sp > 0 and sp < map.provinces.size():
			_born_at(iid, sp)
	clock.steps([_refresh_rates, _spread_month, _ai_embrace])


## IA adota quando o custo cabe em ai_will_do (factor, 24) × a renda do mês (o comentário do arquivo) e no tesouro.
func _ai_embrace() -> void:
	var tags := []
	for tag in map.countries:
		if tag != power.player and map.owns_any(tag):
			tags.append(tag)
	clock.each(tags, func(tag):
		if not map.owns_any(tag):
			return
		var inc := float(economy.income(tag).get("total", 0.0))
		for iid in born:
			if has_embraced(tag, iid) or present(tag, iid) < EMBRACE_MIN:
				continue
			var cost := embrace_cost(tag, iid)
			if cost > economy.money(tag):
				continue
			var lim := 24.0
			if _scripted(iid):
				var aw: Variant = _kv(_defs[iid], "ai_will_do")
				if aw is Array:
					lim = _ai_factor(aw, tag)
			else:
				lim = economy.money(tag) / 2.0 / maxf(0.01, inc)
			if cost <= lim * maxf(0.0, inc):
				embrace(tag, iid))
	changed.emit(power.player)


func _ai_factor(aw: Array, tag: String) -> float:
	var f := float(str(_kv(aw, "factor") if _kv(aw, "factor") != null else 24))
	for x in aw:
		if x[0] != "modifier" or not (x[1] is Array):
			continue
		var mf := 1.0
		var cond := []
		for y in x[1]:
			if y[0] == "factor":
				mf = float(str(y[1]))
			else:
				cond.append(y)
		if cbs.check(cond, tag, "") == true:
			f *= mf
	return f
