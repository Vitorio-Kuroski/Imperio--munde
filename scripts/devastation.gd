class_name Devastation
extends RefCounted
## Devastação, saque e terra arrasada (wiki do EU4: Province#Devastation, Land warfare#Looting e #Scorched earth;
## modificadores estáticos devastation/occupied/under_siege/blockaded/scorched_earth e constantes NMilitary/NCountry do
## common/defines.lua).
##  - `p["devastation"]` de 0 a 100. Por mês: + local_monthly_devastation da província (cercada `under_siege` 0,1, ocupada
##    `occupied` 0,2, bloqueada `blockaded` 0,25, terra arrasada `scorched_earth` 0,25, modificadores da província) +
##    global_monthly_devastation do dono; − CONTROL_DEVASTATION_IMPACT (1/ano) controlada pelo dono, − PASSIVE_DEVASTATION_IMPACT
##    (10/ano) sem dono, − FORT_DEVASTATION_IMPACT (10/ano) × nível do forte ÷ maior forte da área na zona de controle de um forte
##    ativo do dono (não se ocupada).
##  - Efeitos: o modificador estático `devastation` × devastação ÷ 100, somado em `MapView.building_mod` (bens produzidos −200%,
##    suprimento −50%, efetivo e marinheiros −200%, custo de desenvolvimento +20%, difusão de instituições −200%, velocidade −25%).
##  - Saque: cada província tem desenvolvimento × LOOTED_SCALE ducados (× (1 + available_province_loot de quem saqueia)). Todo mês
##    cada exército parado em província de um dono hostil tira INF/CAV/ART_LOOT (0,1/0,3/0,05) por regimento × força × (1 +
##    loot_amount), no máximo LOOTED_MAX (5) por província; sai do tesouro do dono (gastos diplomáticos) para o de quem saqueia
##    (espólios de guerra) e soma LOOT_DEVASTATION_IMPACT (10) × a fração saqueada à devastação. A barra volta LOOTED_RECOVERY
##    (10%) por mês depois de LOOTED_DAYS (730) dias sem saque.
##  - Terra arrasada (`why_not_scorch`/`scorch`, textos NO_SCORCH_* e UNIT_SCORCH_PROVINCE_IRO): em guerra, numa província que o
##    país controla e é dele ou de um inimigo, exército sem retirada, não já arrasada; PS_SCORCH_EARTH (5) mil, +SCORCHED_
##    DEVASTATION_IMPACT (10) e o modificador `scorched_earth` por SCORCHED_DURATION (60) meses.
##  - Desenvolver tira devastação (`on_develop`) e a falência soma BANKRUPTCY_PROVINCE_DEVASTATION_GAIN (10) nas províncias.
## APROXIMAÇÃO: o motor não diz quanto o saque devasta além do "total = 10", nem a fórmula do desenvolvimento (a wiki dá −10 com
## 12 de desenvolvimento: aqui 120 ÷ desenvolvimento) nem o limite NO_SCORCH_HI_DEVASTATION (aqui 100 − 10).

const MAX := 100.0

var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War
var siege: Siege
var army: Army
var navy: Navy
var economy: Economy

var _statics := {}                   # nome -> {chave: valor} (common/static_modifiers)
var _scorch_until := {}              # pid -> AAAAMMDD em que acaba a terra arrasada
var _area_max_fort := {}             # área -> maior forte (refeito por mês)


func setup(m: MapView, c: GameClock, pw: MonarchPower, w: War, s: Siege, a: Army, n: Navy, e: Economy) -> void:
	map = m
	clock = c
	power = pw
	war = w
	siege = s
	army = a
	navy = n
	economy = e
	map.devastation = self
	clock.month_passed.connect(_on_month)


func _d(block: String, key: String, def: float) -> float:
	return float(Eu4Data.define(block, key, def))


func static_mod(name: String) -> Dictionary:
	if not _statics.has(name):
		_statics[name] = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(name, []))
	return _statics[name]


func of(pid: int) -> float:
	return float(map.provinces[pid].get("devastation", 0.0))


func add(pid: int, amount: float) -> void:
	var p: Dictionary = map.provinces[pid]
	if p["sea"]:
		return
	var v := clampf(float(p.get("devastation", 0.0)) + amount, 0.0, MAX)
	if v <= 0.0001:
		p.erase("devastation")
	else:
		p["devastation"] = v


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	clock.steps([_month_loot, _month_change])


## Províncias em que algo muda: já devastadas, cercadas, ocupadas, bloqueadas, arrasadas ou com exército hostil.
func _month_change() -> void:
	_area_max_fort.clear()
	var todo := {}
	for i in map.provinces.size():
		if map.provinces[i].has("devastation"):
			todo[i] = true
	for pid in siege.sieges:
		todo[int(pid)] = true
	for pid in war.controller:
		todo[int(pid)] = true
	for pid in _scorch_until:
		todo[int(pid)] = true
	if navy:
		for pid in navy._blk:
			todo[int(pid)] = true
	var today := _today()
	for pid in _scorch_until.keys():
		if int(_scorch_until[pid]) <= today:
			_scorch_until.erase(pid)
	for pid in todo:
		_change_one(int(pid))


func _change_one(pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	if p["sea"]:
		return
	var owner: String = p["owner"]
	var ctrl: String = war.controller_of(pid) if war else owner
	var d := 0.0
	if siege.sieges.has(pid):
		d += float(static_mod("under_siege").get("local_monthly_devastation", 0.1))
	if owner != "" and ctrl != owner:
		d += float(static_mod("occupied").get("local_monthly_devastation", 0.2))
	if navy and navy.is_blockaded(pid):
		d += float(static_mod("blockaded").get("local_monthly_devastation", 0.25))
	if _scorch_until.has(pid):
		d += float(static_mod("scorched_earth").get("local_monthly_devastation", 0.25))
	d += map.building_mod(p, "local_monthly_devastation")
	if owner == "":
		d += _d("NMilitary", "PASSIVE_DEVASTATION_IMPACT", -10.0) / 12.0
	else:
		d += power.modifier(owner, "global_monthly_devastation") if power.state.has(owner) else 0.0
		if ctrl == owner:
			d += _d("NMilitary", "CONTROL_DEVASTATION_IMPACT", -1.0) / 12.0
			var f := _friendly_fort(pid, owner)
			if f > 0:
				d += _d("NMilitary", "FORT_DEVASTATION_IMPACT", -10.0) / 12.0 * float(f) / float(maxi(f, _max_fort_in_area(p)))
	add(pid, d)


## Nível do forte ativo do dono que controla esta província ou uma vizinha de terra (zona de controle); 0 = nenhum.
func _friendly_fort(pid: int, owner: String) -> int:
	var best := 0
	var cand: Array = [pid]
	cand.append_array(map.provinces[pid].get("neighbors", []))
	for q in cand:
		var qp: Dictionary = map.provinces[int(q)]
		if qp["sea"] or qp["owner"] != owner or war.controller_of(int(q)) != owner:
			continue
		if siege.mothballed.has(int(q)):
			continue
		var lvl := int(map.building_mod(qp, "fort_level"))   # o +1 da capital não tem zona de controle
		best = maxi(best, lvl)
	return best


func _max_fort_in_area(p: Dictionary) -> int:
	var area := str(p.get("area", ""))
	if not _area_max_fort.has(area):
		var best := 1
		for q in map.provinces:
			if str(q.get("area", "")) == area and not q["sea"]:
				best = maxi(best, siege.fort_level(int(q["id"])))
		_area_max_fort[area] = best
	return int(_area_max_fort[area])


# ------------------------------------------------------------------ saque
## Exércitos parados em província de dono hostil saqueiam (ver o topo).
func _month_loot() -> void:
	var by_pid := {}
	for id in army.armies:
		var a: Dictionary = army.armies[id]
		if a.has("aboard") or a.get("exiled", false) or not (a.get("path", []) as Array).is_empty() or a.get("retreat", false):
			continue
		var pid := int(a["loc"])
		var p: Dictionary = map.provinces[pid]
		if p["sea"] or p["owner"] == "" or p["owner"] == a["tag"] or not war.hostile(a["tag"], p["owner"]):
			continue
		if not by_pid.has(pid):
			by_pid[pid] = []
		by_pid[pid].append(a)
	var today := _today_days()
	var cap := _d("NMilitary", "LOOTED_MAX", 5.0)
	var scale := _d("NMilitary", "LOOTED_SCALE", 1.0)
	for pid in by_pid:
		var p: Dictionary = map.provinces[pid]
		var left := cap
		for a in by_pid[pid]:
			var tag: String = a["tag"]
			var maxl: float = float(p["development"]) * scale * maxf(0.0, 1.0 + _mod(tag, "available_province_loot"))
			var avail := maxl - float(p.get("loot_taken", 0.0))
			if avail <= 0.0 or left <= 0.0:
				continue
			var rate := 0.0
			for r in a["regs"]:
				var k: String = {"infantry": "INF", "cavalry": "CAV", "artillery": "ART"}.get(r["type"], "INF")
				rate += _d("NMilitary", k + "_LOOT", 0.1) * float(r["str"])
			rate *= maxf(0.0, 1.0 + _mod(tag, "loot_amount"))
			var got := minf(rate, minf(avail, left))
			if got <= 0.0:
				continue
			left -= got
			p["loot_taken"] = float(p.get("loot_taken", 0.0)) + got
			p["looted_on"] = today
			add(int(pid), _d("NMilitary", "LOOT_DEVASTATION_IMPACT", 10.0) * got / maxf(maxl, 0.001))
			if economy:
				if economy.treasury.has(tag):          # rebeldes saqueiam, mas não têm tesouro
					economy.spoils[tag] = float(economy.spoils.get(tag, 0.0)) + got
				economy.plundered[p["owner"]] = float(economy.plundered.get(p["owner"], 0.0)) + got
	# a barra volta 10% por mês depois de 2 anos sem saque
	var wait := int(_d("NMilitary", "LOOTED_DAYS", 730.0))
	var rec := _d("NMilitary", "LOOTED_RECOVERY", 0.1)
	for p in map.provinces:
		if p.has("loot_taken") and not by_pid.has(int(p["id"])) and today - int(p.get("looted_on", 0)) >= wait:
			var v := float(p["loot_taken"]) - rec * float(p["development"]) * scale
			if v <= 0.0:
				p.erase("loot_taken")
				p.erase("looted_on")
			else:
				p["loot_taken"] = v


## Ducados que ainda dá para saquear (para a dica).
func loot_left(pid: int, tag := "") -> float:
	var p: Dictionary = map.provinces[pid]
	var maxl := float(p["development"]) * _d("NMilitary", "LOOTED_SCALE", 1.0) \
			* maxf(0.0, 1.0 + (_mod(tag, "available_province_loot") if tag != "" else 0.0))
	return maxf(0.0, maxl - float(p.get("loot_taken", 0.0)))


func _mod(tag: String, key: String) -> float:
	return power.modifier(tag, key) if power.state.has(tag) else 0.0


# ------------------------------------------------------------------ terra arrasada
## Motivo de não poder arrasar a província onde o exército `id` está ("" = pode).
func why_not_scorch(id: int) -> String:
	var a: Dictionary = army.armies.get(id, {})
	if a.is_empty():
		return Loc.s("Sem exército", "No army")
	var tag: String = a["tag"]
	var pid := int(a["loc"])
	var p: Dictionary = map.provinces[pid]
	if not war.at_war(tag):
		return Loc.t("NO_SCORCH_AT_WAR", "Só dá para arrasar a terra em guerra.")
	if a.get("retreat", false):
		return Loc.t("NO_SCORCH_RETREATING", "Não dá para arrasar a terra em retirada.")
	if war.controller_of(pid) != tag or not (p["owner"] == tag or war.hostile(tag, p["owner"])):
		return Loc.t("NO_SCORCH_OTHER", "Só nas províncias que controla e que são suas ou de inimigos.")
	if _scorch_until.has(pid):
		return Loc.t("NO_SCORCH_ALREADY", "Esta província já foi arrasada.")
	var lim := MAX - _d("NMilitary", "SCORCHED_DEVASTATION_IMPACT", 10.0)
	if of(pid) >= lim:
		return Loc.f("NO_SCORCH_HI_DEVASTATION", {"VAL": str(int(lim))}, "Devastada demais para arrasar.")
	var cost := scorch_cost(tag)
	if power.points(tag, "mil") < cost:
		return Loc.f("NOSE_NO_POINTS", {"COST": str(cost), "VAL": str(int(power.points(tag, "mil")))},
				"Faltam pontos militares.")
	return ""


func scorch_cost(tag: String) -> int:
	return int(round(_d("NCountry", "PS_SCORCH_EARTH", 5.0) * maxf(0.0, 1.0 + _mod(tag, "all_power_cost"))))


func scorch(id: int) -> bool:
	if why_not_scorch(id) != "":
		return false
	var a: Dictionary = army.armies[id]
	var tag: String = a["tag"]
	var pid := int(a["loc"])
	power.state[tag]["points"]["mil"] -= scorch_cost(tag)
	power.notify(tag)
	add(pid, _d("NMilitary", "SCORCHED_DEVASTATION_IMPACT", 10.0))
	var months := int(_d("NMilitary", "SCORCHED_DURATION", 60.0))
	var t := _today()
	var y := t / 10000 + (t / 100 % 100 - 1 + months) / 12
	var mo := (t / 100 % 100 - 1 + months) % 12 + 1
	_scorch_until[pid] = y * 10000 + mo * 100 + t % 100
	return true


func is_scorched(pid: int) -> bool:
	return _scorch_until.has(pid)


func scorch_tooltip(id: int) -> String:
	var a: Dictionary = army.armies.get(id, {})
	if a.is_empty():
		return ""
	var why := why_not_scorch(id)
	var pid := int(a["loc"])
	var txt := Loc.f("UNIT_SCORCH_PROVINCE_IRO", {"COST": str(scorch_cost(a["tag"])),
			"NAME": str(map.provinces[pid].get("name", "")), "MOD": Loc.t("scorched_earth", "Terra arrasada"),
			"TIME": str(int(_d("NMilitary", "SCORCHED_DURATION", 60.0))),
			"AMOUNT": str(int(_d("NMilitary", "SCORCHED_DEVASTATION_IMPACT", 10.0)))},
			"Terra arrasada: +10 de devastação e o modificador por 60 meses.")
	for k in static_mod("scorched_earth"):
		txt += "\n  " + Loc.modifier(k) + ": " + str(static_mod("scorched_earth")[k])
	return txt + ("\n\n" + why if why != "" else "")


# ------------------------------------------------------------------ outros
## Desenvolver tira devastação (wiki: −10 com 12 de desenvolvimento; APROXIMAÇÃO: 120 ÷ desenvolvimento novo).
func on_develop(pid: int) -> void:
	if of(pid) > 0.0:
		add(pid, -120.0 / maxf(1.0, float(map.provinces[pid]["development"])))


## Falência: BANKRUPTCY_PROVINCE_DEVASTATION_GAIN nas províncias do país.
func on_bankruptcy(tag: String) -> void:
	var g := _d("NCountry", "BANKRUPTCY_PROVINCE_DEVASTATION_GAIN", 10.0)
	for pid in map.provinces_of(tag):
		add(int(pid), g)


func tooltip(pid: int) -> String:
	var v := of(pid)
	var txt := Loc.s("Devastação: %.1f%%", "Devastation: %.1f%%") % v
	if v > 0.0:
		for k in static_mod("devastation"):
			txt += "\n  " + Loc.modifier(k) + ": " + ("%+.1f%%" % (float(static_mod("devastation")[k]) * v))
	if map.provinces[pid].has("loot_taken"):
		txt += "\n" + Loc.s("Saqueado: %.1f ducados", "Looted: %.1f ducats") % float(map.provinces[pid]["loot_taken"])
	return txt


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _today_days() -> int:
	return clock.year * 365 + (clock.month - 1) * 30 + clock.day
