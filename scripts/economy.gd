class_name Economy
extends RefCounted
## Tesouro de cada país (ducados), com as regras do EU4 (eu4.paradoxwikis.com/Economy):
##  Receitas (por mês = por ano ÷ 12):
##   - impostos: imposto base × (1 + modificador de impostos);
##   - produção: produção base × 0,2 × preço do produto × (1 + eficiência de produção);
##   - ouro: o ouro não é vendido; cada unidade produzida (produção base × 0,2) rende 40 ducados por
##     ano e gera inflação de 0,5 por ano × a parte do ouro na receita;
##   - vassalos: cada vassalo (e apanágio) paga 10% (+ vassal_income) da sua renda de impostos ao
##     suserano — para o vassalo é um gasto diplomático.
##  Despesas: conselheiros (salário × inflação), juros dos empréstimos, gastos diplomáticos e
##  combate à corrupção (barra de 0 a 0,05 ducado por desenvolvimento por mês; no máximo tira 1 de
##  corrupção por ano). Manutenção de exército, frota, fortes, colônias e estados ainda não existem.
##  Empréstimos: tamanho = piso(0,5 × desenvolvimento) × (1 + eficiência comercial da tecnologia
##  diplomática); juros de 4% ao ano (+ interest; +5 na falência; mínimo 1%); máximo de empréstimos
##  = renda mensal ÷ juros mensais de um empréstimo; cada um dura 5 anos e, se não houver dinheiro
##  para pagar no vencimento, é renovado por mais 5 (+0,1 de inflação, como ao pedir). No vermelho, o
##  país pede empréstimos sozinho; sem poder pedir mais, vai à falência.
##  Inflação: soma-se aos gastos (salários dos conselheiros, em Advisors.salary); cai por ano com inflation_reduction
##  (Mestre da casa da moeda, ideias) e com "Reduzir inflação" (−2 por 75 pontos adm).
##  Desvalorizar a moeda: um empréstimo de dinheiro sem dívida, por +2 de corrução (até 90).
##  Falência: zera empréstimos, tesouro e pontos de monarca (−100), tira 25% da inflação, dispensa
##  os conselheiros e por 5 anos dá juros +5, conselheiros, tecnologia e ideias 50% mais caros e
##  difusão de instituições −50%.

signal changed(tag: String)
signal notice(text: String)

const START_TREASURY := 100.0
const GOODS_PER_PRODUCTION := 0.2
const DEFAULT_PRICE := 2.5
const GOLD_PER_UNIT := 40.0            # ducados por ano por unidade de ouro produzida
const GOLD_INFLATION := 0.5            # inflação por ano com 100% da receita vinda do ouro
const VASSAL_FEE := 0.10               # parte da renda de impostos que o vassalo paga
const VASSAL_TYPES := ["vassal", "appanage"]
const BASE_INTEREST := 4.0             # % ao ano
const LOAN_YEARS := 5
const LOAN_INFLATION := 0.1
const REDUCE_INFLATION := 2.0
const REDUCE_INFLATION_COST := 75
const MAX_ROOT_OUT := 0.05             # ducados por desenvolvimento por mês
const DEBASE_CORRUPTION := 2.0
const DEBASE_MAX_CORRUPTION := 90.0
const BANKRUPTCY_YEARS := 5
const BANKRUPTCY_MODS := {"interest": 5.0, "advisor_cost": 0.5, "technology_cost": 0.5, "idea_cost": 0.5,
		"global_institution_spread": -0.5}
const AI_REPAY_MARGIN := 2.0           # a IA paga um empréstimo quando tem o dobro do valor

var liberty: Liberty                 # main.gd define (súditos desleais não pagam)
var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War                     # main.gd define (impostos de guerra)
var war_taxes := {}              # tag -> true enquanto cobra impostos de guerra
var _wt_mods := {}               # modificador estático war_taxes
var advisors: Advisors
var diplomacy: Diplomacy               # main.gd define (vassalos)
var trade: Trade                       # main.gd define (renda de comércio)
var religion: Religion                 # main.gd define (manutenção dos missionários)
var army: Army                         # main.gd define (manutenção do exército)
var navy: Navy                         # main.gd define (manutenção da frota)
var treasury := {}                     # tag -> ducados
var loans := {}                        # tag -> [{amount, rate, expires (AAAAMMDD)}]
var inflation := {}                    # tag -> %
var corruption := {}                   # tag -> 0..100
var root_out := {}                     # tag -> 0..1 (barra de combate à corrupção)
var bankrupt_until := {}               # tag -> AAAAMMDD
var history := {}                      # tag -> PackedFloat32Array (inflação dos últimos 120 meses)
var _counted_version := -1
var _base := {}                        # tag -> {"tax", "prod", "gold" (unidades), "dev"} por ano
var _overlord := {}                    # vassalo -> suserano que recebe a taxa
var _vassals := {}                     # suserano -> [vassalos que pagam]
## Efeitos da corrupção de mecânicas que o país não tem (fora da dica).
const MECHANIC_ONLY := ["monthly_russian_modernization", "monthly_ottoman_decadence",
		"monthly_arabic_trade_influence_power", "monthly_authority_power", "monthly_heir_claim_increase"]
var _cor_mods := {}                    # modificador estático `corruption` (efeito com 100 de corrupção)
var _infl_fort := 0.01                 # fort_maintenance_modifier do modificador estático inflation
var autonomy: Autonomy                  # main.gd define (impostos e produção × (1 − autonomia))
var _counted_aut := -1
var _counted_occ := 0               # ocupações contadas (a província ocupada perde 50% do imposto)


func _occ_hash() -> int:
	return (war.controller.hash() if war else 0) + (devastation.siege.sieges.keys().hash() if devastation and devastation.siege else 0)
var _fort_cache := {}                  # tag -> [fortes pagos, manutenção] (limpo com _inc_cache)
var _inc_cache := {}                   # tag -> income() (limpo todo mês e quando os efeitos mudam)


func setup(m: MapView, c: GameClock, pw: MonarchPower, adv: Advisors) -> void:
	map = m
	clock = c
	power = pw
	advisors = adv
	for tag in map.countries:
		treasury[tag] = START_TREASURY
	_cor_mods = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("corruption", []))
	_wt_mods = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("war_taxes", []))
	_infl_fort = float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("inflation", [])).get(
			"fort_maintenance_modifier", 0.01))
	if _cor_mods.is_empty():          # sem os dados importados: o principal efeito do EU4
		_cor_mods = {"all_power_cost": 1.0, "min_autonomy": 50.0}
	_recount()
	clock.month_passed.connect(_on_month)
	clock.year_passed.connect(_on_year)


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


## Soma imposto, produção, ouro e desenvolvimento (por ano, sem modificadores) numa passada.
func _recount() -> void:
	_counted_version = map.owner_version
	_counted_aut = autonomy.version if autonomy else -1
	_counted_occ = _occ_hash()
	_inc_cache.clear()
	_fort_cache.clear()
	_base.clear()
	_tol.clear()
	for p in map.provinces:
		var tag: String = p["owner"]
		if tag == "" or p["sea"]:
			continue
		# construções: local_tax_modifier, local_production_efficiency e trade_goods_size (manufaturas)
		# autonomia local (local_autonomy_multiplicative: × (1 − autonomia))
		var aut := 1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
		# wiki Tax: (imposto base + local_tax_income) ÷ 12 × eficiência × (1 − autonomia)
		var bt := (float(p.get("base_tax", float(p["development"]) / 3.0)) + map.building_mod(p, "local_tax_income")) * aut
		var goods := map.goods_produced(p)
		# wiki Production: (100% + eficiência local + eficiência do país) × (1 − autonomia) × valor ÷ 12 — as
		# eficiências SOMAM (antes multiplicavam): guarda o valor × autonomia e a parte da eficiência local
		var loc_eff := map.building_mod(p, "local_production_efficiency")
		var gid: String = p.get("trade_goods", "")
		if not _base.has(tag):
			_base[tag] = {"tax": 0.0, "tax_base": 0.0, "prod": 0.0, "prod_local": 0.0, "prod_g": 0.0, "prod_g_local": 0.0,
					"gold": 0.0, "dev": 0.0}
		_base[tag]["tax"] += bt * local_tax_efficiency(p)
		_base[tag]["tax_base"] += bt
		_base[tag]["dev"] += float(p["development"])
		if gid == "gold":
			_base[tag]["gold"] += goods
		else:
			# sem o global_trade_goods_size_modifier do dono (cansaço de guerra...), aplicado em `income` pelo
			# coeficiente prod_g (APROXIMAÇÃO: sem o piso 0 dos bens por província nessa parte)
			var v := map.trade_value(p, false) if map.trade_goods.has(gid) else goods * DEFAULT_PRICE
			var vg := map.trade_value_per_global(p) if map.trade_goods.has(gid) else 0.0
			_base[tag]["prod"] += v * aut
			_base[tag]["prod_local"] += v * aut * loc_eff
			_base[tag]["prod_g"] += vg * aut
			_base[tag]["prod_g_local"] += vg * aut * loc_eff
	_overlord.clear()
	_vassals.clear()
	if diplomacy:
		for r in diplomacy.relations:
			var kind: String = r.get("subject_type", r["type"])
			if not (r["type"] in Diplomacy.SUBJECT_TYPES):
				continue
			var st := diplomacy.subject_type(kind)
			if (float(st.get("pays_overlord", 0.0)) > 0.0) if not st.is_empty() else (kind in VASSAL_TYPES):
				_overlord[r["second"]] = r["first"]
				if not _vassals.has(r["first"]):
					_vassals[r["first"]] = []
				_vassals[r["first"]].append(r["second"])


func _b(tag: String) -> Dictionary:
	return _base.get(tag, {"tax": 0.0, "prod": 0.0, "gold": 0.0, "dev": 0.0})


func development(tag: String) -> float:
	return float(_b(tag)["dev"])


func _tax(tag: String) -> float:
	var b := _b(tag)
	var nat := float(b.get("tax_base", 0.0)) * power.modifier(tag, "global_tax_modifier")
	return (maxf(0.0, float(b["tax"]) + nat) + national_tax(tag)) / 12.0


## Renda nacional por ano, fora das províncias (wiki do EU4, Tax): global_tax_income dos modificadores
## estáticos all_nations (12) e free_city_in_hre (3); −6 nos súditos (subject_nation, pelos efeitos).
const NATIONAL_TAX := 12.0
const NATIONAL_TAX_FREE_CITY := 3.0


func _static_num(block: String, key: String, default: float) -> float:
	return float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(block, [])).get(key, default))


func national_tax(tag: String) -> float:
	if float(_b(tag)["dev"]) <= 0.0:
		return 0.0
	return _static_num("all_nations", "global_tax_income", NATIONAL_TAX) \
			+ (_static_num("free_city_in_hre", "global_tax_income", NATIONAL_TAX_FREE_CITY) if "free_city" in map.countries.get(tag, {}).get("reforms", []) else 0.0) \
			+ power.modifier(tag, "global_tax_income")      # súdito −6 (subject_nation); imperador +2 por cidade livre


## Eficiência local do imposto (wiki do EU4, Tax): as parcelas SOMAM a partir de zero — cidade 25% + núcleo do
## dono 75% + construções e modificadores − cultura não aceita (15% no grupo, 33% fora) − 10% por ponto de
## intolerância religiosa (valores de common/static_modifiers); a nacional soma a esta em `_tax`.
var _tax_mods := {}


func _tax_static(block: String, default: float) -> float:
	if not _tax_mods.has(block):
		_tax_mods[block] = float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(block, [])).get("local_tax_modifier", default))
	return _tax_mods[block]


## Produção mensal de uma província (wiki Production#Formula): (100% + eficiência local + eficiência do
## país, esta com mínimo de 1%) × (1 − autonomia) × valor comercial ÷ 12, nunca abaixo de 0.
func province_production(p: Dictionary) -> float:
	var o := str(p.get("owner", ""))
	var g := power.modifier(o, "production_efficiency") if o != "" else 0.0
	var aut := 1.0 - clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
	return maxf(0.0, (maxf(0.01, 1.0 + g) + map.building_mod(p, "local_production_efficiency")) * aut
			* map.trade_value(p) / 12.0)


func local_tax_efficiency(p: Dictionary) -> float:
	var o := str(p.get("owner", ""))
	var f := _tax_static("city", 0.25) + map.building_mod(p, "local_tax_modifier")
	if not p.has("cores") or o in p["cores"]:
		f += _tax_static("core", 0.75)
	var c: Dictionary = map.countries.get(o, {})
	var cul := str(p.get("culture", ""))
	var prim := str(c.get("primary_culture", ""))
	var pen := Cultures.penalty(map, o, cul) if prim != "" else 0
	if pen == 1:
		f += _tax_static("same_culture_group", -0.15)
	elif pen == 2:
		f += _tax_static("non_accepted_culture", -0.33)
		if Cultures.republic_sufferance(map, o):
			f += _tax_static("non_accepted_culture_republic", 0.1)
	var rid := str(p.get("religion", ""))
	if religion and rid != "" and rid != str(c.get("religion", "")):
		var k := o + "|" + rid
		if not _tol.has(k):
			_tol[k] = minf(0.0, religion.tolerance(o, rid))
		f += _tax_static("intolerance", 0.1) * float(_tol[k])
	# ocupada: modificador estático occupied (−50%). A wiki fala em −75% bloqueada, mas o blockaded
	# do common/static_modifiers não tem local_tax_modifier: vale o arquivo.
	if war and war.controller.has(int(p["id"])) and str(war.controller[int(p["id"])]) != o:
		f += _tax_static("occupied", -0.5)
	return maxf(0.0, f)


var _tol := {}                        # "país|religião" -> tolerância negativa (refeito com `_recount`)


## Taxa mensal que o vassalo `tag` paga ao suserano (0 se não for vassalo).
func vassal_fee(tag: String) -> float:
	if not _overlord.has(tag):
		return 0.0
	if liberty and liberty.is_high(tag):   # SUBJECT_DISLOYAL_INCOME_DESC: súdito desleal não paga
		return 0.0
	var pays := 1.0
	if diplomacy:                        # pays_overlord do tipo de súdito (1 = vassalo)
		var ov := diplomacy.overlord(tag)
		var st := diplomacy.subject_type(ov[1]) if ov.size() > 1 else {}
		pays = float(st.get("pays_overlord", 1.0)) if not st.is_empty() else 1.0
	return _tax(tag) * maxf(0.0, VASSAL_FEE + power.modifier(_overlord[tag], "vassal_income")) * pays


## Renda mensal: {"tax", "production", "trade", "gold", "vassals", "total"} (as outras linhas do EU4 são 0).
func income(tag: String) -> Dictionary:
	if _inc_cache.has(tag):
		# o que os vassalos pagam depende dos impostos deles, que mudam fora deste cache
		# (efeitos dos estamentos, estabilidade...): refeito a cada leitura, como as linhas do súdito
		var c: Dictionary = _inc_cache[tag]
		if _vassals.has(tag):
			var v := 0.0
			for x in _vassals[tag]:
				v += vassal_fee(x)
			c["total"] = float(c["total"]) - float(c["vassals"]) + v
			c["vassals"] = v
		return _with_spoils(tag, c)
	var b := _b(tag)
	var tax := _tax(tag)
	# a soma das eficiências do país tem mínimo de 1% (wiki); APROXIMAÇÃO: o piso 0 vale no total do país,
	# não província a província
	var gg := power.modifier(tag, "global_trade_goods_size_modifier")
	var prod: float = maxf(0.0, (float(b["prod"]) + gg * float(b.get("prod_g", 0.0))) * maxf(0.01, 1.0 + power.modifier(tag, "production_efficiency"))
			+ float(b.get("prod_local", 0.0)) + gg * float(b.get("prod_g_local", 0.0))) / 12.0
	var gold: float = b["gold"] * GOLD_PER_UNIT / 12.0
	var vas := 0.0
	for v in _vassals.get(tag, []):
		vas += vassal_fee(v)
	var tr := trade.income(tag) if trade else 0.0
	var rep := 0.0
	var out := {"tax": tax, "production": prod, "trade": tr, "gold": gold, "vassals": vas, "reparations": 0.0,
			"total": tax + prod + tr + gold + vas}
	_inc_cache[tag] = out                  # antes das reparações: quem paga pode receber de outro
	for l in reparations:
		if reparations[l][0] == tag:
			rep += reparation_due(l)
	out["reparations"] = rep
	out["total"] += rep
	out["spoils"] = 0.0
	return _with_spoils(tag, out)


## Os espólios mudam durante o mês (o saque é mensal, fora do cache): somados a cada leitura.
func _with_spoils(tag: String, c: Dictionary) -> Dictionary:
	var sp := float(spoils.get(tag, 0.0))
	c["total"] = float(c["total"]) - float(c.get("spoils", 0.0)) + sp
	c["spoils"] = sp
	return c


## Reparações de guerra (po_war_reparations): quem perde -> [quem recebe, data AAAAMMDD em que acabam].
## WAR_REPARATIONS_FACTOR (10%) da renda própria por mês, por WAR_REPARATIONS_YEARS (10) anos ou até uma guerra entre
## os dois; saem nos gastos diplomáticos de quem paga.
var reparations := {}
var spoils := {}                     # tag -> ducados saqueados neste mês (receita "espólios de guerra", `Devastation`)
var plundered := {}                  # tag -> ducados saqueados dele neste mês (gastos diplomáticos)
var devastation: Devastation         # main.gd define (a falência devasta as províncias)


func reparation_due(tag: String) -> float:
	if not reparations.has(tag):
		return 0.0
	var inc := income(tag)
	return (float(inc["total"]) - float(inc.get("reparations", 0.0))) \
			* float(map.diplomacy_data.get("defines", {}).get("WAR_REPARATIONS_FACTOR", 0.1))


func _check_reparations() -> void:
	for l in reparations.keys():
		var to: String = reparations[l][0]
		if int(reparations[l][1]) <= _today() or not map.owns_any(l) or not map.owns_any(to) \
				or (war and not war.war_between(l, to).is_empty()):
			reparations.erase(l)


## Esquece a renda guardada (efeitos do país mudaram; o suserano depende do imposto do vassalo).
func invalidate(tag: String) -> void:
	_inc_cache.erase(tag)
	_exp_cache.erase(tag)
	_fort_cache.erase(tag)
	if _overlord.has(tag):
		_inc_cache.erase(_overlord[tag])


## Gastos mensais: {"advisors", "interest", "diplomatic", "corruption", "missionaries", "army", "total"}.
func expenses(tag: String) -> Dictionary:
	# a IA lê as despesas muitas vezes por dia (balance: construir, frota, subsídios...): em cache pelo dia
	# (~0,4 ms por país; eram ~285 ms por volta nos 665 países); o jogador é calculado na hora (a tela muda na hora)
	if tag != power.player and clock:
		var stamp := clock.year * 10000 + clock.month * 100 + clock.day
		var c: Array = _exp_cache.get(tag, [])
		if not c.is_empty() and int(c[0]) == stamp:
			return c[1]
		var e := _expenses(tag)
		_exp_cache[tag] = [stamp, e]
		return e
	return _expenses(tag)


var _exp_cache := {}                   # tag -> [AAAAMMDD, despesas] (só a IA)


func _expenses(tag: String) -> Dictionary:
	var adv := advisors.total_salary(tag) if advisors else 0.0     # já com a inflação
	var interest := 0.0
	for l in loans.get(tag, []):
		interest += float(l["amount"]) * float(l["rate"]) / 100.0 / 12.0
	var dip := vassal_fee(tag) + reparation_due(tag) + float(plundered.get(tag, 0.0))
	var cor := root_out_cost(tag)
	var mis := religion.cost(tag) if religion else 0.0
	var arm := army.maintenance(tag) if army else 0.0
	var forts := fort_maintenance(tag)
	var flt := navy.maintenance(tag) if navy else 0.0
	var sta := power.states.total_maintenance(tag) if power.states else 0.0
	return {"advisors": adv, "interest": interest, "diplomatic": dip, "corruption": cor, "missionaries": mis,
			"army": arm, "forts": forts, "fleet": flt, "states": sta, "total": adv + interest + dip + cor + mis + arm + forts + flt + sta}


## Manutenção dos fortes por mês: Σ fort_level das construções × FORTRESS_COST (0,5, NMilitary:
## castelo 1, bastião 2, forte estrela 3, fortaleza 4) × (1 + fort_maintenance_modifier + inflação ×
## o fort_maintenance_modifier do modificador estático `inflation` (0,01 por ponto)),
## só os fortes que o país controla (FORT_MAINTENANCE_LOCK_NONC); o +1 da capital não custa.
## Fortes desativados (mothball) ainda não existem.
func fort_maintenance(tag: String) -> float:
	return float(_forts(tag)[1])


## Quantos fortes do país estão desativados.
func forts_mothballed(tag: String) -> int:
	if army == null or army.siege == null:
		return 0
	var c: Array = army.siege.fort_counts(tag)
	return int(c[1]) - int(c[0])


## Quantos fortes o país paga.
func forts_paid(tag: String) -> int:
	return int(_forts(tag)[0])


func _forts(tag: String) -> Array:
	if _fort_cache.has(tag):
		return _fort_cache[tag]
	var n := 0
	var lvl := 0.0
	for p in map.provinces_of(tag):
		var pid := int(p["id"])
		var l := map.building_mod(p, "fort_level")
		if l <= 0.0:
			continue
		if army and army.war and army.war.controller_of(pid) != tag:
			continue
		if army and army.siege and army.siege.mothballed.has(pid):
			continue
		n += 1
		lvl += l
	var m := lvl * float(Eu4Data.define("NMilitary", "FORTRESS_COST", 0.5)) \
			* maxf(0.0, 1.0 + power.modifier(tag, "fort_maintenance_modifier") + inflation_of(tag) * _infl_fort)
	_fort_cache[tag] = [n, m]
	return _fort_cache[tag]


func balance(tag: String) -> float:
	return float(income(tag)["total"]) - float(expenses(tag)["total"])


func money(tag: String) -> float:
	return float(treasury.get(tag, 0.0))


func spend(tag: String, amount: float) -> bool:
	if money(tag) < amount:
		return false
	treasury[tag] = money(tag) - amount
	_changed(tag)
	return true


func _changed(tag: String) -> void:
	if tag == power.player:
		changed.emit(tag)


# ------------------------------------------------------------------ empréstimos
func is_bankrupt(tag: String) -> bool:
	return int(bankrupt_until.get(tag, 0)) > _today()


## Juros ao ano (%) de um empréstimo novo.
func interest_rate(tag: String) -> float:
	return maxf(1.0, BASE_INTEREST + power.modifier(tag, "interest"))


## Eficiência comercial vinda da tecnologia diplomática (aumenta o tamanho dos empréstimos).
func _tech_trade_efficiency(tag: String) -> float:
	var lvl := TechWindow.level_of(map, tag, "dip", power)
	var s := 0.0
	var techs: Array = map.technologies.get("dip", [])
	for i in mini(lvl + 1, techs.size()):
		s += float(techs[i].get("modifiers", {}).get("trade_efficiency", 0.0))
	return s


func loan_size(tag: String) -> float:
	return maxf(1.0, floorf(0.5 * development(tag)) * (1.0 + _tech_trade_efficiency(tag)))


func loan_count(tag: String) -> int:
	return loans.get(tag, []).size()


func debt(tag: String) -> float:
	var d := 0.0
	for l in loans.get(tag, []):
		d += float(l["amount"])
	return d


## Quantos empréstimos o país pode ter: renda mensal ÷ juros mensais de um empréstimo.
func max_loans(tag: String) -> int:
	var per := loan_size(tag) * interest_rate(tag) / 100.0 / 12.0
	return int(floorf(float(income(tag)["total"]) / per)) if per > 0.0 else 0


func can_take_loan(tag: String) -> bool:
	return loan_count(tag) < max_loans(tag)


func take_loan(tag: String) -> bool:
	if not can_take_loan(tag):
		return false
	var size := loan_size(tag)
	if not loans.has(tag):
		loans[tag] = []
	loans[tag].append({"amount": size, "rate": interest_rate(tag),
			"expires": _today() + LOAN_YEARS * 10000})
	treasury[tag] = money(tag) + size
	_add_inflation(tag, LOAN_INFLATION)
	_changed(tag)
	return true


## Paga o empréstimo `i` (o mais antigo se -1).
func repay_loan(tag: String, i := 0) -> bool:
	var ls: Array = loans.get(tag, [])
	if i < 0 or i >= ls.size() or money(tag) < float(ls[i]["amount"]):
		return false
	treasury[tag] = money(tag) - float(ls[i]["amount"])
	ls.remove_at(i)
	_changed(tag)
	return true


func repay_all(tag: String) -> bool:
	if loan_count(tag) == 0 or money(tag) < debt(tag):
		return false
	treasury[tag] = money(tag) - debt(tag)
	loans[tag] = []
	_changed(tag)
	return true


# ------------------------------------------------------------------ inflação e corrupção
func inflation_of(tag: String) -> float:
	return float(inflation.get(tag, 0.0))


func _add_inflation(tag: String, v: float) -> void:
	inflation[tag] = maxf(0.0, inflation_of(tag) + v)


func reduce_inflation_cost(tag: String) -> int:
	return roundi(REDUCE_INFLATION_COST * maxf(0.0, 1.0 + power.power_cost(tag, "reduce_inflation_cost")))


func can_reduce_inflation(tag: String) -> bool:
	return inflation_of(tag) > 0.0 and power.points(tag, "adm") >= reduce_inflation_cost(tag)


func reduce_inflation(tag: String) -> bool:
	if not can_reduce_inflation(tag):
		return false
	power.state[tag]["points"]["adm"] = power.points(tag, "adm") - reduce_inflation_cost(tag)
	_add_inflation(tag, -REDUCE_INFLATION)
	power.notify(tag)
	_changed(tag)
	return true


func corruption_of(tag: String) -> float:
	return float(corruption.get(tag, 0.0))


## Efeitos da corrupção = modificador estático `corruption` × corrupção ÷ 100 (fora do cache do
## MonarchPower, como o prestígio): +1% em todos os custos de pontos por ponto de corrupção...
func effect(tag: String, key: String) -> float:
	var c := corruption_of(tag)
	var v := float(_cor_mods.get(key, 0.0)) * c / 100.0 if c > 0.0 else 0.0
	if war_taxes.has(tag):
		v += float(_wt_mods.get(key, 0.0))
	return v


func effects(tag: String) -> Dictionary:
	var out := {}
	var c := corruption_of(tag)
	if c > 0.0:
		for k in _cor_mods:
			out[k] = float(_cor_mods[k]) * c / 100.0
	if war_taxes.has(tag):
		for k in _wt_mods:
			out[k] = float(out.get(k, 0.0)) + float(_wt_mods[k])
	return out


# ------------------------------------------------------------------ impostos de guerra
## Impostos de guerra (HINT_WARTAXES_TEXT): só em guerra; enquanto ativos valem os efeitos do modificador
## estático `war_taxes` (manutenção −15%) e custam PS_RAISE_WAR_TAXES (2) pontos militares por mês
## × (1 + war_taxes_cost_modifier) (APROXIMAÇÃO: o EU4 cobra por períodos — "50 a cada dois anos" na dica).
## Acabam com a paz ou sem pontos (RAISEWARTAXESSTOPPED). A IA os usa em guerra se tiver ≥ 100 mil de sobra.
func war_tax_cost(tag: String) -> int:
	return maxi(0, int(round(float(Eu4Data.define("NCountry", "PS_RAISE_WAR_TAXES", 2))
			* maxf(0.0, 1.0 + power.modifier(tag, "war_taxes_cost_modifier")))))


func why_not_war_taxes(tag: String) -> String:
	if war_taxes.has(tag):
		return ""
	if war == null or not war.at_war(tag):
		return Loc.t("HINT_WARTAXES_TEXT", "Só em guerra.")
	if power.points(tag, "mil") < war_tax_cost(tag):
		return Loc.f("CV_RAISE_WARTAX_NOPOWER", {"POWER_COST": str(war_tax_cost(tag)), "POWER_AVAILABLE": str(power.points(tag, "mil"))},
				"Pontos militares insuficientes.")
	return ""


## Liga ou desliga (CV_RAISE_WARTAX_DIALOG / CV_STOP_WARTAX_DIALOG).
func toggle_war_taxes(tag: String) -> bool:
	if war_taxes.has(tag):
		war_taxes.erase(tag)
	elif why_not_war_taxes(tag) == "":
		war_taxes[tag] = true
	else:
		return false
	_inc_cache.erase(tag)
	if tag == power.player:
		changed.emit(tag)
	return true


func _war_taxes_month() -> void:
	for tag in war_taxes.keys():
		if war == null or not war.at_war(tag) or power.points(tag, "mil") < war_tax_cost(tag):
			war_taxes.erase(tag)
			if tag == power.player:
				notice.emit(Loc.t("RAISEWARTAXESSTOPPED_TITLE", "Impostos de guerra suspensos"))
			continue
		power.state[tag]["points"]["mil"] -= war_tax_cost(tag)
	if war:
		for tag in war.tags_at_war():
			if tag != power.player and not war_taxes.has(tag) and power.state.has(tag) \
					and power.points(tag, "mil") >= 100 + war_tax_cost(tag):
				war_taxes[tag] = true


## Dica da corrupção como a do EU4 (CORRUPTION_IRO: atual, mudança anual e as parcelas;
## CORRUPTION_DRO e os efeitos). `fmt_mods` formata os efeitos (o da janela de ideias).
func corruption_tooltip(tag: String, fmt_mods: Callable) -> String:
	var yc := power.modifier(tag, "yearly_corruption")
	var ro := -float(root_out.get(tag, 0.0))
	var why := ""
	if yc != 0.0:
		why += "%s: %s\n" % [Loc.modifier("yearly_corruption"), AdvisorsWindow._n(yc, true)]
	if ro != 0.0:
		why += "%s: %s\n" % [Loc.s("Combate à corrupção", "Root out corruption"), AdvisorsWindow._n(ro, true)]
	var t := Loc.rich("CORRUPTION_IRO", {"CURR": AdvisorsWindow._n(corruption_of(tag)),
			"CHANGE": AdvisorsWindow._n(yc + ro, true), "WHY": why},
			"Corrupção: $CURR$\nMuda $CHANGE$ por ano por:\n$WHY$")
	var e := effects(tag)
	for k in e.keys():                # como o EU4: só o que vale para o país
		if k.ends_with("_loyalty_modifier"):
			if power.estates == null or not power.estates.has(tag, "estate_" + k.trim_suffix("_loyalty_modifier")):
				e.erase(k)
		elif k in MECHANIC_ONLY or (k == "imperial_mandate" and map.celestial_emperor != tag):
			e.erase(k)
	if not e.is_empty() and fmt_mods.is_valid():
		t += "\n" + Loc.t("CORRUPTION_DRO", "Este nível de corrupção dá os efeitos:") + "\n" + str(fmt_mods.call(e))
	return t


func can_debase(tag: String) -> bool:
	return corruption_of(tag) + DEBASE_CORRUPTION <= DEBASE_MAX_CORRUPTION


func debase_currency(tag: String) -> bool:
	if not can_debase(tag):
		return false
	treasury[tag] = money(tag) + loan_size(tag)
	corruption[tag] = corruption_of(tag) + DEBASE_CORRUPTION
	_changed(tag)
	return true


func root_out_cost(tag: String) -> float:
	return float(root_out.get(tag, 0.0)) * MAX_ROOT_OUT * development(tag)


func set_root_out(tag: String, v: float) -> void:
	root_out[tag] = clampf(v, 0.0, 1.0)
	_changed(tag)


# ------------------------------------------------------------------ falência
func can_declare_bankruptcy(tag: String) -> bool:
	return loan_count(tag) > 0 and not is_bankrupt(tag)


func declare_bankruptcy(tag: String) -> void:
	loans[tag] = []
	if not is_bankrupt(tag):
		inflation[tag] = inflation_of(tag) * 0.75
	treasury[tag] = 0.0
	bankrupt_until[tag] = _today() + BANKRUPTCY_YEARS * 10000
	if devastation:
		devastation.on_bankruptcy(tag)
	if advisors:
		while advisors.dismiss_most_expensive(tag):
			pass
	if power.state.has(tag):
		for cat in MonarchPower.CATS:
			power.state[tag]["points"][cat] = -100
	power.invalidate(tag)
	power.notify(tag)
	_changed(tag)


## Efeitos da falência (somados em MonarchPower.modifier).
func modifiers(tag: String) -> Dictionary:
	return BANKRUPTCY_MODS if is_bankrupt(tag) else {}


# ------------------------------------------------------------------ mês e ano
func _on_month() -> void:
	clock.steps([_war_taxes_month, _month_base, _month_trade, _month_countries])


func _month_base() -> void:
	if map.owner_version != _counted_version or (autonomy and autonomy.version != _counted_aut) \
			or _occ_hash() != _counted_occ:
		_recount()                                # só recalcula quando algum dono ou autonomia muda


func _month_trade() -> void:
	_check_reparations()
	_inc_cache.clear()
	_fort_cache.clear()
	if trade:
		trade.recompute()


func _month_countries() -> void:
	# um país por vez pela fila do relógio (o do jogador primeiro): sem travar a virada do mês
	var tags := treasury.keys()
	if treasury.has(power.player):
		tags.erase(power.player)
		tags.push_front(power.player)
	clock.each(tags, _month_of)


func _month_of(tag: String) -> void:
	if not treasury.has(tag):
		return
	var today := _today()
	var inc := income(tag)
	treasury[tag] = money(tag) + float(inc["total"]) - float(expenses(tag)["total"])
	spoils.erase(tag)                         # o saque do mês já entrou
	plundered.erase(tag)
	# ouro gera inflação conforme a parte dele na receita
	if float(inc["total"]) > 0.0 and float(inc["gold"]) > 0.0:
		var mod := 1.0 + power.modifier(tag, "monthly_gold_inflation_modifier")
		_add_inflation(tag, GOLD_INFLATION / 12.0 * float(inc["gold"]) / float(inc["total"]) * maxf(0.0, mod))
	# combate à corrupção: no máximo −1 por ano
	if float(root_out.get(tag, 0.0)) > 0.0:
		corruption[tag] = maxf(0.0, corruption_of(tag) - float(root_out[tag]) / 12.0)
	# vencimento dos empréstimos: paga se puder, senão renova
	var ls: Array = loans.get(tag, [])
	for l in ls.duplicate():
		if int(l["expires"]) <= today:
			if money(tag) >= float(l["amount"]):
				treasury[tag] = money(tag) - float(l["amount"])
				ls.erase(l)
			else:
				l["expires"] = int(l["expires"]) + LOAN_YEARS * 10000
				_add_inflation(tag, LOAN_INFLATION)
	# no vermelho: empréstimos; sem poder pedir mais, falência
	while treasury[tag] < 0.0:
		if not take_loan(tag):
			declare_bankruptcy(tag)
			break
	# IA paga empréstimos quando sobra dinheiro
	if tag != power.player:
		while loan_count(tag) > 0 and money(tag) >= float(loans[tag][0]["amount"]) * AI_REPAY_MARGIN:
			repay_loan(tag, 0)
	if bankrupt_until.has(tag) and int(bankrupt_until[tag]) <= today:
		bankrupt_until.erase(tag)
		power.invalidate(tag)
	if tag == power.player:
		if not history.has(tag):
			history[tag] = PackedFloat32Array()
		history[tag].append(inflation_of(tag))
		if history[tag].size() > 120:
			history[tag] = history[tag].slice(history[tag].size() - 120)
		changed.emit(tag)


func _on_year() -> void:
	for tag in treasury:
		var red := power.modifier(tag, "inflation_reduction")
		if red > 0.0 and inflation_of(tag) > 0.0:
			_add_inflation(tag, -red)
		var yc := power.modifier(tag, "yearly_corruption")
		if yc != 0.0:
			corruption[tag] = clampf(corruption_of(tag) + yc, 0.0, 100.0)
