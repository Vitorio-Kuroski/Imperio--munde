class_name BuildAI
extends RefCounted
## IA que constrói e desenvolve (bloco NAI do defines.lua), cada país da IA uma vez por ano no seu mês:
##  - Construções (`Construction`): escolhe a de menor retorno (custo ÷ ganho mensal estimado como a tela
##    "construir": imposto = imposto base × local_tax_modifier ÷ 12, produção = bens × preço ×
##    local_production_efficiency ÷ 12) entre as províncias dela, se o custo cabe no tesouro e não passa de
##    MAX_BUILDING_COST_INCOME_MONTHS (100) × a renda mensal; com menos de um forte por AI_FORT_PER_DEV_RATIO (75)
##    de desenvolvimento, primeiro um forte na província de maior desenvolvimento sem forte. Só em paz, com
##    saldo mensal positivo, sem falência.
##  - Desenvolvimento: gasta os pontos de monarca que passam de DEV_POINTS (900, perto do máximo de 999 —
##    APROXIMAÇÃO) na província mais barata, sem passar de max(DEVELOPMENT_CAP_BASE 10,
##    DEVELOPMENT_CAP_MULT 2 × o desenvolvimento original).
## APROXIMAÇÃO: sem os planos de orçamento da IA do EU4; uma obra por ano.

const DEV_POINTS := 900
const MAX_DEVELOPS := 3            # desenvolvimentos por categoria por vez

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var construction: Construction
var war: War
var siege: Siege
var _orig := PackedInt32Array()    # desenvolvimento de cada província no início


func setup(m: MapView, c: GameClock, pw: MonarchPower, eco: Economy, cons: Construction, w: War, sg: Siege) -> void:
	map = m
	clock = c
	power = pw
	economy = eco
	construction = cons
	war = w
	siege = sg
	_orig.resize(map.provinces.size())
	for p in map.provinces:
		_orig[int(p["id"])] = int(p.get("development", 0))
	clock.day_passed.connect(_on_month)          # cada país no seu dia (GameClock.spread_day)


func _ai(k: String, def: float) -> float:
	return float(Eu4Data.define("NAI", k, def))


func _on_month() -> void:
	if construction == null or not construction.enabled():
		return
	var m := clock.month - 1
	var mine := []
	for tag in map.countries:
		if tag != power.player and absi(hash(tag + "bld")) % 12 == m and GameClock.spread_day(tag, "bld") == clock.day \
				and map.owns_any(tag):
			mine.append(tag)
	# obras de todos antes dos desenvolvimentos: desenvolver muda `owner_version` e a renda seria refeita
	if mine.is_empty():
		return
	_any = ""
	clock.each(mine, func(tag):
		if (war == null or not war.at_war(tag)) and not economy.is_bankrupt(tag) and economy.balance(tag) > 0.0:
			_build(tag))
	clock.each(mine, func(tag):
		if _develop(tag):
			_any = tag)
	clock.steps([func():
		if _any != "":
			construction.province_changed(_any)])   # as contas refeitas uma vez para todos


var _any := ""                         # algum país desenvolveu hoje


## Ganho mensal estimado da construção na província (0 se não rende dinheiro direto).
func gain(p: Dictionary, bid: String) -> float:
	var m: Dictionary = map.buildings.get(bid, {}).get("modifiers", {})
	var gid: String = p.get("trade_goods", "")
	var price := float(map.trade_goods[gid]["price"]) if map.trade_goods.has(gid) else 0.0
	var g := 0.0
	if m.has("local_tax_modifier"):
		g += float(p.get("base_tax", 0)) * float(m["local_tax_modifier"]) / 12.0
	if m.has("local_production_efficiency"):
		g += map.goods_produced(p) * price * float(m["local_production_efficiency"]) / 12.0
	return g


func _build(tag: String) -> void:
	var inc := float(economy.income(tag)["total"])
	var cash := economy.money(tag)
	var cap := inc * _ai("MAX_BUILDING_COST_INCOME_MONTHS", 100.0)
	var ids := construction.buildable_ids(tag)
	var provs := map.provinces_of(tag)
	# fortes: um por AI_FORT_PER_DEV_RATIO de desenvolvimento
	if siege:
		var dev := 0.0
		var forts := 0
		for p in provs:
			dev += float(p["development"])
			if siege.fort_level(int(p["id"])) > (1 if int(p["id"]) == int(map.countries[tag].get("capital", -1)) else 0):
				forts += 1
		if forts < floori(dev / _ai("AI_FORT_PER_DEV_RATIO", 75.0)):
			var best_p := -1
			var best_b := ""
			for p in provs:
				var pid := int(p["id"])
				if siege.fort_level(pid) > 0 and pid != int(map.countries[tag].get("capital", -1)):
					continue
				for bid in ids:
					if int(map.buildings[bid].get("modifiers", {}).get("fort_level", 0)) <= 0:
						continue
					var c := construction.cost(tag, bid, pid)
					if c <= cash and c <= cap and construction.can_build(tag, pid, bid) \
							and (best_p < 0 or float(p["development"]) > float(map.provinces[best_p]["development"])):
						best_p = pid
						best_b = bid
			if best_p >= 0:
				construction.build(tag, best_p, best_b)
				return
	var best := []                    # [retorno em meses, pid, bid]
	for p in provs:
		var pid := int(p["id"])
		if construction.queue.has(pid):
			continue
		for bid in ids:
			var g := gain(p, bid)
			if g <= 0.0:
				continue
			var c := construction.cost(tag, bid, pid)
			if c > cash or c > cap:
				continue
			var payback := c / g
			if (best.is_empty() or payback < float(best[0])) and construction.can_build(tag, pid, bid):
				best = [payback, pid, bid]
	if not best.is_empty():
		construction.build(tag, int(best[1]), str(best[2]))


func _develop(tag: String) -> bool:
	var did := false
	var provs := map.provinces_of(tag)
	var cap_base := _ai("DEVELOPMENT_CAP_BASE", 10.0)
	var cap_mult := _ai("DEVELOPMENT_CAP_MULT", 2.0)
	for kind in Construction.DEV_KINDS:
		var cat: String = Construction.DEV_KINDS[kind][1]
		for i in MAX_DEVELOPS:
			if power.points(tag, cat) < DEV_POINTS:
				break
			var best := -1
			var best_c := 0
			for p in provs:
				var limit := maxf(cap_base, cap_mult * float(_orig[int(p["id"])]))
				if float(map.provinces[int(p["id"])]["development"]) >= limit:
					continue
				var c := construction.dev_cost(tag, int(p["id"]))
				if best < 0 or c < best_c:
					best = int(p["id"])
					best_c = c
			if best < 0 or not construction.develop(tag, best, kind, false):
				break
			did = true
	return did
