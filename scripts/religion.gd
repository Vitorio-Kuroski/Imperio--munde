class_name Religion
extends RefCounted
## Conversão religiosa (regras do EU4):
##  - Missionários: cada país tem `missionaries` dos valores básicos do EU4 (1) + efeitos. Um
##    missionário numa província própria de outra religião soma por mês a força missionária
##    líquida ao progresso; com 100% a província passa à religião do Estado e o missionário fica
##    livre.
##  - Força missionária = global_missionary_strength (2% básico + efeitos) + força contra
##    heréticos (mesmo grupo religioso) ou pagãos (outro grupo) − resistência da província
##    (desenvolvimento × 0,1%, do modificador estático `development` do EU4). Sem força líquida
##    positiva não dá para converter.
##  - Manutenção de cada missionário (despesa "Manutenção de missionários"): 0,5 + 5% do
##    desenvolvimento da província por mês, × a barra de missionários da aba Economia (que também
##    reduz a força na mesma proporção).
##  - O país pode mudar a religião do Estado para a religião da sua capital (convert_country).
##  - IA (a cada 3 meses): manda os missionários livres para a província de outra religião onde
##    converte mais depressa, se o saldo cobrir a manutenção.

signal changed(tag: String)

const COST_BASE := 0.5
const COST_PER_DEV := 0.05

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var missions := {}                 # tag -> {pid: progresso 0..100}
var budget := {}                   # tag -> 0..1 (barra de missionários)


func setup(m: MapView, c: GameClock, pw: MonarchPower, eco: Economy) -> void:
	map = m
	clock = c
	power = pw
	economy = eco
	clock.month_passed.connect(_on_month)
	clock.day_passed.connect(func(): _unity.erase(power.player))
	map.owner_changed.connect(func(_pid, a, b):
		_unity.erase(a)
		_unity.erase(b))
	map.religion_changed.connect(func(pid): _unity.erase(map.provinces[pid]["owner"]))
	var st := Eu4Data.merged("common/static_modifiers")
	_unity_mods = WarExhaustion._nums(st.get("religious_unity", []))
	_disunity_mods = WarExhaustion._nums(st.get("inverse_religious_unity", []))
	power.religion = self


func enabled() -> bool:
	return not map.religions.is_empty()


func _base(k: String, default: float) -> float:
	return float(map.trade_rules.get("base_values", {}).get(k, default))


func max_missionaries(tag: String) -> int:
	return maxi(0, int(_base("missionaries", 1.0) + power.modifier(tag, "missionaries")))


func free_missionaries(tag: String) -> int:
	return max_missionaries(tag) - missions.get(tag, {}).size()


func state_religion(tag: String) -> String:
	return str(map.countries.get(tag, {}).get("religion", ""))


func budget_of(tag: String) -> float:
	return float(budget.get(tag, 1.0))


# ------------------------------------------------------------------ unidade religiosa
## Unidade religiosa (wiki do EU4, Religion#Religious unity) = Σ desenvolvimento × contribuição ÷ Σ desenvolvimento
## das províncias do país: a da religião do Estado conta 100%; as outras conforme a tolerância do país a ela
## (`contribution`). local_religious_unity_contribution tira a província da conta (−100%: de todo). Soma o
## modificador `religious_unity` do país. Efeitos de common/static_modifiers: `religious_unity` × a unidade (até
## 100%) e `inverse_religious_unity` × o que falta para 100% (custo da estabilidade, agitação, devoção, corrupção),
## somados em `MonarchPower.modifier` fora do cache, como a estabilidade.
var _unity := {}                      # tag -> unidade; refeita por mês (a do jogador por dia) ou se algo muda
var _unity_mods := {}
var _disunity_mods := {}


## Contribuição (0 a 1) de uma província de outra religião pela tolerância do país a ela.
static func contribution(tol: float) -> float:
	if tol < 0.0:
		return 0.0
	if tol == 0.0:
		return 0.25
	return 0.5 if tol <= 1.0 else (0.75 if tol <= 2.0 else 1.0)


## Tolerância do país pela religião `rid` (própria, herética = mesmo grupo, ou pagã).
func tolerance(tag: String, rid: String) -> float:
	var own := state_religion(tag)
	var kind := "tolerance_own"
	if rid != own:
		var same: bool = map.religions.has(rid) and map.religions.has(own) \
				and map.religions[rid]["group"] == map.religions[own]["group"]
		kind = "tolerance_heretic" if same else "tolerance_heathen"
	return _base(kind, {"tolerance_own": 3.0, "tolerance_heretic": -2.0, "tolerance_heathen": -3.0}[kind]) + power.modifier(tag, kind)


## [[religião, desenvolvimento que conta, contribuição 0–1], ...] do maior para o menor.
func unity_parts(tag: String) -> Array:
	var devs := {}
	for p in map.provinces_of(tag):
		var r := str(p.get("religion", ""))
		if p["sea"] or r == "":
			continue
		var w := clampf(1.0 + map.building_mod(p, "local_religious_unity_contribution"), 0.0, 1.0)
		devs[r] = float(devs.get(r, 0.0)) + float(p["development"]) * w
	var own := state_religion(tag)
	var free: bool = power.modifier(tag, "no_religion_penalty") > 0.0      # NO_RELIGIOUS_UNITY_PENALTY
	var out := []
	for r in devs:
		out.append([r, devs[r], 1.0 if r == own or free else contribution(tolerance(tag, r))])
	out.sort_custom(func(a, b): return a[1] > b[1])
	return out


func unity(tag: String) -> float:
	if not enabled() or state_religion(tag) == "":
		return 1.0
	if not _unity.has(tag):
		var total := 0.0
		var ok := 0.0
		for x in unity_parts(tag):
			total += x[1]
			ok += x[1] * x[2]
		_unity[tag] = maxf(0.0, (ok / total if total > 0.0 else 1.0) + power.modifier(tag, "religious_unity"))
	return _unity[tag]


func effect(tag: String, key: String) -> float:
	if not (_unity_mods.has(key) or _disunity_mods.has(key)):
		return 0.0
	var u := minf(1.0, unity(tag))
	return float(_unity_mods.get(key, 0.0)) * u + float(_disunity_mods.get(key, 0.0)) * (1.0 - u)


func effects(tag: String) -> Dictionary:
	var out := {}
	for k in _unity_mods.keys() + _disunity_mods.keys():
		var v := effect(tag, k)
		if v != 0.0:
			out[k] = v
	return out


## Dica: de onde vem (por religião) e os efeitos que já valem no jogo.
func unity_tooltip(tag: String, fmt_mods: Callable) -> String:
	var t := Loc.t("religious_unity", "Unidade religiosa") + ": %d%%" % roundi(unity(tag) * 100.0)
	var total := 0.0
	var parts := unity_parts(tag)
	for x in parts:
		total += x[1]
	for x in parts:
		if total > 0.0:
			t += "\n" + Loc.s("%s: %d%% do desenvolvimento, conta %d%%", "%s: %d%% of development, counts %d%%") % [
					str(map.religions.get(x[0], {}).get("name", x[0])), roundi(x[1] / total * 100.0), roundi(x[2] * 100.0)]
	var m := power.modifier(tag, "religious_unity")
	if m != 0.0:
		t += "\n" + Loc.s("Modificadores: %+d%%", "Modifiers: %+d%%") % roundi(m * 100.0)
	var e := {}
	for k in ["stability_cost_modifier", "global_unrest", "yearly_corruption"] + (["devotion"] if power.legitimacy \
			and power.legitimacy.kind(tag) == "devotion" else []):
		var v := effect(tag, k)
		if v != 0.0:
			e[k] = v
	if not e.is_empty() and fmt_mods.is_valid():
		t += "\n" + Loc.t("RELIG_UNITY_EFFECT", "Efeitos:") + "\n" + str(fmt_mods.call(e))
	return t


## Força missionária líquida por mês (fração: 0,02 = 2%) na província `pid` (pode ser negativa).
func strength(tag: String, pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var rid := state_religion(tag)
	var pr: String = p.get("religion", "")
	var s := _base("global_missionary_strength", 0.02) + power.modifier(tag, "global_missionary_strength")
	var same_group: bool = map.religions.has(rid) and map.religions.has(pr) \
			and map.religions[rid]["group"] == map.religions[pr]["group"]
	s += power.modifier(tag, "global_heretic_missionary_strength" if same_group else "global_heathen_missionary_strength")
	s += float(p["development"]) * float(map.trade_rules.get("dev_missionary_strength", -0.001))
	s += map.building_mod(p, "local_missionary_strength")      # catedral
	if Cultures.penalty(map, tag, str(p.get("culture", ""))) == 2:      # non_accepted_culture: −2%
		s += float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("non_accepted_culture", [])).get("local_missionary_strength", -0.02))
	return s * budget_of(tag)


func can_convert(tag: String, pid: int) -> bool:
	if pid < 0 or pid >= map.provinces.size():
		return false
	var p: Dictionary = map.provinces[pid]
	return p["owner"] == tag and not p["sea"] and p.get("religion", "") != "" \
			and p.get("religion", "") != state_religion(tag) and map.religions.has(state_religion(tag))


func has_mission(tag: String, pid: int) -> bool:
	return missions.get(tag, {}).has(pid)


func progress(tag: String, pid: int) -> float:
	return float(missions.get(tag, {}).get(pid, 0.0))


func can_send(tag: String, pid: int) -> bool:
	return can_convert(tag, pid) and not has_mission(tag, pid) and free_missionaries(tag) > 0 and strength(tag, pid) > 0.0


func send(tag: String, pid: int) -> bool:
	if not can_send(tag, pid):
		return false
	if not missions.has(tag):
		missions[tag] = {}
	missions[tag][pid] = 0.0
	_changed(tag)
	return true


func recall(tag: String, pid: int) -> void:
	if missions.get(tag, {}).erase(pid):
		_changed(tag)


## Meses que faltam para converter (-1 se não avança).
func months_left(tag: String, pid: int) -> int:
	var s := strength(tag, pid)
	if s <= 0.0:
		return -1
	return ceili((100.0 - progress(tag, pid)) / (s * 100.0))


## Manutenção mensal de um missionário na província (já com a barra).
func mission_cost(pid: int, tag: String) -> float:
	return (COST_BASE + COST_PER_DEV * float(map.provinces[pid]["development"])) * budget_of(tag)


## Despesa mensal com missionários do país.
func cost(tag: String) -> float:
	var c := 0.0
	for pid in missions.get(tag, {}):
		c += mission_cost(pid, tag)
	return c


func set_budget(tag: String, v: float) -> void:
	budget[tag] = clampf(v, 0.0, 1.0)
	_changed(tag)


## Religiões para as quais o país pode se converter: a da capital (se for outra).
func can_convert_country(tag: String, rid: String) -> bool:
	var cap := int(map.countries.get(tag, {}).get("capital", 0))
	return map.religions.has(rid) and rid != state_religion(tag) and cap > 0 and cap < map.provinces.size() \
			and map.provinces[cap].get("religion", "") == rid


func convert_country(tag: String, rid: String) -> bool:
	if not can_convert_country(tag, rid):
		return false
	map.countries[tag]["religion"] = rid
	if power.prestige:            # wiki Prestige: −100 por mudar de religião
		power.prestige.add(tag, -100.0)
	# missões em províncias que já são da nova religião acabam
	for pid in missions.get(tag, {}).keys():
		if map.provinces[pid].get("religion", "") == rid:
			missions[tag].erase(pid)
	_unity.erase(tag)
	power.invalidate(tag)      # efeitos da religião mudam
	_changed(tag)
	return true


func _changed(tag: String) -> void:
	if economy:
		economy.invalidate(tag)
	if tag == power.player:
		changed.emit(tag)


func _on_month() -> void:
	_unity.clear()
	if not enabled():
		return
	for tag in missions.keys():
		var ms: Dictionary = missions[tag]
		for pid in ms.keys():
			if not can_convert(tag, pid):
				ms.erase(pid)            # mudou de dono ou já é da religião do Estado
				continue
			ms[pid] = float(ms[pid]) + maxf(0.0, strength(tag, pid)) * 100.0
			if ms[pid] >= 100.0:
				ms.erase(pid)
				map.set_religion_of(pid, state_religion(tag))
	if clock.month % 3 == 1:          # a IA escolhe missões a cada 3 meses (percorre todas as províncias)
		_ai()
	changed.emit(power.player)


## IA: missionários livres vão para a província de outra religião que converte mais depressa.
func _ai() -> void:
	var best := {}                     # tag -> [pid, força]
	var base := {}                     # tag -> [força contra heréticos, contra pagãos] (sem a resistência)
	var dev_res := float(map.trade_rules.get("dev_missionary_strength", -0.001))
	for p in map.provinces:
		var tag: String = p["owner"]
		if tag == "" or tag == power.player or p["sea"]:
			continue
		var pr: String = p.get("religion", "")
		var rid := str(map.countries.get(tag, {}).get("religion", ""))
		if pr == "" or pr == rid or not map.religions.has(rid) or not map.religions.has(pr):
			continue
		var pid := int(p["id"])
		if has_mission(tag, pid):
			continue
		if not base.has(tag):
			if free_missionaries(tag) <= 0:
				base[tag] = null
			else:
				var b := _base("global_missionary_strength", 0.02) + power.modifier(tag, "global_missionary_strength")
				base[tag] = [b + power.modifier(tag, "global_heretic_missionary_strength"),
						b + power.modifier(tag, "global_heathen_missionary_strength")]
		if base[tag] == null:
			continue
		var same: bool = map.religions[rid]["group"] == map.religions[pr]["group"]
		var s: float = (base[tag][0] if same else base[tag][1]) + float(p["development"]) * dev_res
		if s > 0.0 and (not best.has(tag) or s > best[tag][1]):
			best[tag] = [pid, s]
	for tag in best:
		var pid: int = best[tag][0]
		if free_missionaries(tag) > 0 and economy.balance(tag) > mission_cost(pid, tag):
			send(tag, pid)
