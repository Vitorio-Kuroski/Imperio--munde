class_name EconDiplo
extends RefCounted
## Ações econômicas da diplomacia (wiki Diplomacy#Economy actions e Trade#Embargo; NDiplomacy/NEconomy/NCountry).
##  - Presente (SENDGIFTTITLE): ducados em passos de 25; opinião sent_gift = piso(2,4 × presente ÷ renda mensal do alvo),
##    até 25, por 60 meses; um presente novo só vale se der mais que o anterior.
##  - Subsídios (WAR_SUBSIDIESTITLE): de 0,1 ducado a 50% da renda mensal, por mês, de 10 a 400 anos; opinião
##    getting_subsidies sobe 12 × subsídio ÷ renda do alvo por ano (até 15) enquanto dura e cai 2/ano depois.
##  - Transferir poder comercial (TRANSFER_TRADE_POWERTITLE): o alvo (não súdito) passa N% do poder nos nós em comum; razões
##    da wiki (força militar até +80, imposto base até +20 — APROXIMAÇÃO das escalas —, atitude, sem aliança/garantia −50,
##    opinião +0,1, reputação +1/−2,5, confiança +0,2, a parte pedida: +20 com 10% e −1/−3/−5/−7 por ponto nas faixas, −10
##    por transferência que quem pede já recebe); opinião transfers_trade_power (+20 × parte) dos dois lados; sem guerra
##    entre eles enquanto durar; `Trade._transfer` aplica.
##  - Embargo (EMBARGOTITLE / REVOKEEMBARGOTITLE): o alvo perde, em cada nó onde os dois têm poder, a parte do poder de quem
##    embarga antes do embargo × (EMBARGO_BASE_EFFICIENCY 0,5 + embargo_efficiency + 0,5% por ponto de mercantilismo até 50%)
##    (APROXIMAÇÃO de como a eficiência entra); opinião embargo (−15); −5% de eficiência comercial por embargo contra quem não
##    é rival; o alvo ganha o casus belli de disputa comercial (cb_trade_war_triggered) se o embargo não é mútuo.
##  - Partilha de conhecimento (KNOWLEDGE_SHARING_TITLE): +KNOWLEDGE_SHARING_INSTITUTION_GROWTH_MONTHLY (1) por mês na área
##    da capital do alvo para a instituição mais antiga que damos e ele não adotou, por KNOWLEDGE_SHARING_DURATION_YEARS (10),
##    custando KNOWLEDGE_SHARING_COST_PERCENT_MONTHLY (10%) da renda dele, pagos a quem oferece; não com empréstimos nem
##    se ficar no vermelho; a IA aceita quando as condições valem (APROXIMAÇÃO).
##  - Vender província (SELLPROVTITLE): por 0 a 2.000 ducados, −10 de prestígio para quem vende; os dois em paz, sem
##    rivalidade; razões da wiki (preço acima do tesouro −1000, sem núcleo/reivindicação de outro grupo de cultura/religião
##    ou no Império −1000, sobre-extensão sem núcleo −1000, vizinha/mesma cultura/religião +10, preço acima de 50% do
##    tesouro −1/ponto, preço pelo desenvolvimento ±100 — APROXIMAÇÃO: valor = 10 ducados por desenvolvimento);
##    sempre aceita com núcleo.
##  - Vender navios (SELLSHIPSTITLE): uma frota por 0 a 1.000 ducados; em paz e sem rivalidade; razões da wiki (atitude,
##    preço +50/−200 pelo tesouro e pelo valor dos navios — APROXIMAÇÃO —, acima do limite de força naval −10 por navio,
##    reputação ±1). APROXIMAÇÃO: sem exigir a frota no alcance de suprimento.

signal changed

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions             # main.gd define
var war: War                        # main.gd define
var army: Army                      # main.gd define
var navy: Navy                      # main.gd define
var economy: Economy                # main.gd define
var trade: Trade                    # main.gd define
var prestige: Prestige              # main.gd define
var trust: Trust                    # main.gd define
var institutions: Institutions      # main.gd define
var cbs: CasusBelli                 # main.gd define
var cores: Cores                    # main.gd define
var hre: HRE                        # main.gd define
var subsidies := {}                 # "A>B" -> [ducados por mês, AAAAMMDD do fim]
var embargoes := {}                 # "A>B" -> true: A embarga B
var transfers := {}                 # "A>B" -> fração: A transfere a fração do poder comercial a B
var knowledge := {}                 # "A>B" -> [instituição, AAAAMMDD do fim]: A partilha conhecimento com B


func setup(m: MapView, c: GameClock, p: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = p
	diplomacy = d
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float, block := "NDiplomacy") -> float:
	return float(Eu4Data.define(block, k, def))


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _in_years(y: float) -> int:
	return (clock.year + int(y)) * 10000 + clock.month * 100 + clock.day


func _income(t: String) -> float:
	return maxf(0.1, float(economy.income(t).get("total", 0.0))) if economy else 1.0


func _att(a: String, b: String) -> String:
	return str(diplo.mind.attitude(a, b)) if diplo and diplo.mind else "neutral"


func _set_timed(a: String, b: String, id: String, v: float, months: int) -> void:
	if not diplo.timed.has(a + ">" + b):
		diplo.timed[a + ">" + b] = {}
	diplo.timed[a + ">" + b][id] = [v, months]


# ------------------------------------------------------------------ presente
func gift_value(a: String, b: String, amount: float) -> int:
	return mini(25, int(floor(2.4 * amount / _income(b))))


func why_not_gift(a: String, b: String, amount: float) -> String:
	if amount < 25.0:
		return Loc.s("No mínimo 25 ducados", "At least 25 ducats")
	if economy.money(a) < amount:
		return Loc.s("Sem ducados suficientes", "Not enough ducats")
	return ""


func gift(a: String, b: String, amount: float) -> int:
	if why_not_gift(a, b, amount) != "":
		return 0
	economy.treasury[a] = economy.money(a) - amount
	economy.treasury[b] = economy.money(b) + amount
	var v := gift_value(a, b, amount)
	var cur := float(diplo.timed.get(b + ">" + a, {}).get("sent_gift", [0.0])[0])
	if v > cur:
		_set_timed(b, a, "sent_gift", v, 60)
	return v


# ------------------------------------------------------------------ subsídios
func subsidy_of(a: String, b: String) -> float:
	return float(subsidies.get(a + ">" + b, [0.0])[0])


func why_not_subsidize(a: String, b: String, amount: float) -> String:
	if amount < 0.1:
		return Loc.s("No mínimo 0,1 ducado por mês", "At least 0.1 ducat per month")
	if amount > 0.5 * _income(a):
		return Loc.s("No máximo 50% da renda mensal", "At most 50% of the monthly income")
	return ""


func subsidize(a: String, b: String, amount: float, years: int) -> void:
	if why_not_subsidize(a, b, amount) != "":
		return
	subsidies[a + ">" + b] = [amount, _in_years(clampi(years, 10, 400))]
	changed.emit()


func cancel_subsidy(a: String, b: String) -> void:
	subsidies.erase(a + ">" + b)
	changed.emit()


# ------------------------------------------------------------------ transferir poder comercial
func transfer_reasons(a: String, b: String, part: float) -> Array:
	var out := []
	if army:
		var r := float(army.regiments(a)) / maxf(1.0, float(army.regiments(b)))
		out.append([Loc.s("Poder militar comparado", "Military power compared"), roundi(clampf(40.0 * (r - 1.0), -80.0, 80.0))])
	var ta := 0.0
	var tb := 0.0
	for p in map.provinces_of(a):
		ta += float(p.get("base_tax", 0.0))
	for p in map.provinces_of(b):
		tb += float(p.get("base_tax", 0.0))
	out.append([Loc.s("Imposto base comparado", "Base tax compared"), roundi(clampf(10.0 * (ta / maxf(1.0, tb) - 1.0), -20.0, 20.0))])
	var at := _att(b, a)
	var av: int = {"threatened": 20, "friendly": 10, "hostile": -100}.get(at, 0)
	if av != 0:
		out.append([Loc.clean(Loc.f("DIPLO_ATTITUDE", {"ATTITUDE": Loc.t("attitude_" + at, at), "COUNTRY": map.country_name(a)}, "Atitude")), av])
	if not (b in diplomacy.allies(a)) and not (b in diplomacy.guarantees(a)):
		out.append([Loc.s("Não é aliado nem garantido", "Not allied or guaranteed"), -50])
	var op := diplo.opinion(b, a)
	if op > 0.0:
		out.append([Loc.s("Opinião sobre nós", "Opinion of us"), roundi(op * 0.1)])
	var rep := power.modifier(a, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.s("Reputação diplomática", "Diplomatic reputation"), roundi(rep * (1.0 if rep > 0.0 else 2.5))])
	if trust:
		var tv := trust.of(b, a) - 50.0
		if tv > 0.0:
			out.append([Loc.t("DIPLO_TRUST", "Confiança: "), roundi(tv * 0.2)])
	var pct := roundi(part * 100.0)
	var pv := 20.0
	for x in range(11, pct + 1):
		pv -= 1.0 if x <= 40 else (3.0 if x <= 60 else (5.0 if x <= 80 else 7.0))
	out.append([Loc.s("Parte pedida (%d%%)", "Amount asked (%d%%)") % pct, roundi(pv)])
	var n := 0
	for k in transfers:
		if (k as String).ends_with(">" + a):
			n += 1
	if n > 0:
		out.append([Loc.s("Já recebe %d transferências", "Already receives %d transfers") % n, -10 * n])
	return out


func why_not_transfer(a: String, b: String) -> String:
	if transfers.has(b + ">" + a):
		return ""                          # cancelar
	if not diplomacy.overlord(b).is_empty():
		return Loc.s("Súditos não", "Not subjects")
	if war and war.hostile(a, b):
		return Loc.s("Em guerra", "At war")
	return ""


func ask_transfer(a: String, b: String, part: float) -> bool:
	if transfers.has(b + ">" + a):
		transfers.erase(b + ">" + a)
		diplo._add_timed(b, a, "broke_transfer_trade_power")
		if prestige:              # CANCEL_TRADE_TRANSFER_PRESTIGE_HIT (−5) para quem cancela
			prestige.add(a, float(Eu4Data.define("NDiplomacy", "CANCEL_TRADE_TRANSFER_PRESTIGE_HIT", -5)))
		changed.emit()
		return true
	part = clampf(part, 0.1, 1.0)
	if b != power.player and Access.sum(transfer_reasons(a, b, part)) <= 0.0:
		return false
	transfers[b + ">" + a] = part
	changed.emit()
	return true


## Fração do poder que `a` transfere a `b` (0 se não transfere).
func transfer_part(a: String, b: String) -> float:
	return float(transfers.get(a + ">" + b, 0.0))


# ------------------------------------------------------------------ embargo
func embargo_efficiency(t: String) -> float:
	var merc := float(map.countries.get(t, {}).get("mercantilism", 10))
	return _d("EMBARGO_BASE_EFFICIENCY", 0.5, "NEconomy") + power.modifier(t, "embargo_efficiency") \
			+ minf(_d("EMBARGO_MERCANTILISM_EFFICIENCY", 50, "NEconomy"), merc * 0.5) / 100.0


func why_not_embargo(a: String, b: String) -> String:
	if embargoes.has(a + ">" + b):
		return ""
	if b in diplomacy.allies(a):
		return Loc.s("Não com aliados", "Not allies")
	var ob := diplomacy.overlord(b)
	if (not ob.is_empty() and str(ob[0]) == a) or (not diplomacy.overlord(a).is_empty() and str(diplomacy.overlord(a)[0]) == b):
		return Loc.s("Não com súditos/suserano", "Not subjects/overlord")
	return ""


func toggle_embargo(a: String, b: String) -> void:
	if embargoes.has(a + ">" + b):
		embargoes.erase(a + ">" + b)
	else:
		embargoes[a + ">" + b] = true
		if not embargoes.has(b + ">" + a) and cbs and cbs.cbs.has("cb_trade_war_triggered"):
			cbs.grant(b, a, "cb_trade_war_triggered", roundi(float(cbs.cbs["cb_trade_war_triggered"].get("months", 24)) * 365.0 / 12.0))
	changed.emit()


## Eficiência comercial perdida: −5% por embargo contra quem não é rival.
func efficiency_penalty(t: String) -> float:
	var n := 0
	for k in embargoes:
		var p: PackedStringArray = (k as String).split(">")
		if p[0] == t and not (diplo.rivals and diplo.rivals.is_rival(t, p[1])):
			n += 1
	return -0.05 * n


## Aplica embargos e transferências diplomáticas ao poder bruto de cada nó ([{tag: poder}]).
func apply_trade(raw: Array) -> void:
	for k in embargoes:
		var p: PackedStringArray = (k as String).split(">")
		var eff := embargo_efficiency(p[0])
		for i in raw.size():
			if raw[i].has(p[0]) and raw[i].has(p[1]):
				var tot := 0.0
				for t in raw[i]:
					tot += float(raw[i][t])
				var share := float(raw[i][p[0]]) / maxf(0.0001, tot)
				raw[i][p[1]] = float(raw[i][p[1]]) * maxf(0.0, 1.0 - share * eff)
	for k in transfers:
		var q: PackedStringArray = (k as String).split(">")
		var part := float(transfers[k])
		for i in raw.size():
			if raw[i].has(q[0]) and raw[i].has(q[1]):
				var x := float(raw[i][q[0]]) * part
				raw[i][q[0]] = float(raw[i][q[0]]) - x
				raw[i][q[1]] = float(raw[i][q[1]]) + x


# ------------------------------------------------------------------ partilha de conhecimento
## A instituição mais antiga que `a` adotou e `b` não.
func knowledge_inst(a: String, b: String) -> String:
	if institutions == null:
		return ""
	for inst in map.institutions:
		var id := str(inst["id"])
		if institutions.has_embraced(a, id) and not institutions.has_embraced(b, id):
			return id
	return ""


func why_not_knowledge(a: String, b: String) -> String:
	if knowledge.has(a + ">" + b):
		return Loc.s("Já partilhamos", "Already sharing")
	if knowledge_inst(a, b) == "":
		return Loc.s("Não temos instituição que eles não tenham", "We have no institution they lack")
	if economy and economy.loan_count(b) > 0:
		return Loc.s("Eles têm empréstimos", "They have loans")
	if economy and economy.balance(b) - _income(b) * _d("KNOWLEDGE_SHARING_COST_PERCENT_MONTHLY", 10, "NCountry") / 100.0 < 0.0:
		return Loc.s("Ficariam no vermelho", "They would run a deficit")
	return ""


func share_knowledge(a: String, b: String) -> void:
	if why_not_knowledge(a, b) != "":
		return
	knowledge[a + ">" + b] = [knowledge_inst(a, b), _in_years(_d("KNOWLEDGE_SHARING_DURATION_YEARS", 10, "NCountry"))]
	changed.emit()


# ------------------------------------------------------------------ vender província
func province_value(pid: int) -> float:
	return 10.0 * float(map.provinces[pid]["development"])


func sell_reasons(seller: String, buyer: String, pid: int, price: float) -> Array:
	var out := []
	var p: Dictionary = map.provinces[pid]
	var core: bool = buyer in p.get("cores", [])
	var claim: bool = core or buyer in p.get("claims", [])
	var money := economy.money(buyer) if economy else 0.0
	if price > money:
		out.append([Loc.s("Preço acima do tesouro", "Price above treasury"), -1000])
	var bc: Dictionary = map.countries[buyer]
	var cg := str(map.cultures.get(str(p.get("culture", "")), {}).get("group", ""))
	var bg := str(map.cultures.get(str(bc.get("primary_culture", "")), {}).get("group", ""))
	if not claim and cg != bg:
		out.append([Loc.s("Outro grupo de cultura, sem núcleo", "Different culture group, no core"), -1000])
	var rp := str(p.get("religion", ""))
	var rb := str(bc.get("religion", ""))
	if not claim and map.religions.has(rp) and map.religions.has(rb) and map.religions[rp]["group"] != map.religions[rb]["group"]:
		out.append([Loc.s("Outro grupo religioso, sem núcleo", "Different religious group, no core"), -1000])
	if not claim and p.get("hre", false):
		out.append([Loc.s("No Sacro Império, sem núcleo", "In the Empire, no core"), -1000])
	if not core and cores and cores.overextension(buyer) > 0.0:
		out.append([Loc.s("Sobre-estendido", "Overextended"), -1000])
	if money > 0.0 and price > 0.5 * money:
		out.append([Loc.s("Preço acima de 50% do tesouro", "Price above 50% of treasury"), -roundi((price / money - 0.5) * 100.0)])
	var adj := false
	for nb in p.get("neighbors", []):
		if str(map.provinces[int(nb)].get("owner", "")) == buyer:
			adj = true
			break
	if adj:
		out.append([Loc.s("Vizinha", "Adjacent"), 10])
	if str(p.get("culture", "")) == str(bc.get("primary_culture", "")):
		out.append([Loc.s("Mesma cultura", "Same culture"), 10])
	if rp == rb:
		out.append([Loc.s("Mesma religião", "Same religion"), 10])
	var val := province_value(pid)
	out.append([Loc.s("Preço", "Price"), roundi(clampf(100.0 * (val - price) / maxf(1.0, val), -100.0, 100.0))])
	return out


func why_not_sell(seller: String, buyer: String, pid: int, price: float) -> String:
	if war and (war.at_war(seller) or war.at_war(buyer)):
		return Loc.s("Os dois precisam estar em paz", "Both must be at peace")
	if diplo.rivals and (diplo.rivals.is_rival(seller, buyer) or diplo.rivals.is_rival(buyer, seller)):
		return Loc.s("Não entre rivais", "Not between rivals")
	if pid < 0 or str(map.provinces[pid].get("owner", "")) != seller:
		return "?"
	if pid == int(map.countries[seller].get("capital", -1)):
		return Loc.s("Não a capital", "Not the capital")
	if price < 0.0 or price > 2000.0:
		return Loc.s("Preço de 0 a 2.000", "Price from 0 to 2,000")
	return ""


func sell_province(seller: String, buyer: String, pid: int, price: float) -> bool:
	if why_not_sell(seller, buyer, pid, price) != "":
		return false
	var core: bool = buyer in map.provinces[pid].get("cores", [])
	if buyer != power.player and not (core and economy.money(buyer) >= price) and Access.sum(sell_reasons(seller, buyer, pid, price)) <= 0.0:
		return false
	economy.treasury[buyer] = economy.money(buyer) - price
	economy.treasury[seller] = economy.money(seller) + price
	map.set_owner_of(pid, buyer)
	if prestige:
		prestige.add(seller, -10.0)
	return true


# ------------------------------------------------------------------ vender navios
func ships_value(fid: int) -> float:
	var s := 0.0
	for sh in navy.fleets[fid]["ships"]:
		s += float(Eu4Data.define("NMilitary", str(sh["type"]).to_upper() + "_COST", 20)) * float(sh.get("str", 1.0))
	return s


func ships_reasons(seller: String, buyer: String, fid: int, price: float) -> Array:
	var out := []
	var at := _att(buyer, seller)
	var av: int = {"friendly": 10, "threatened": -20, "loyal": 10, "neutral": -10}.get(at, 0)
	if av != 0:
		out.append([Loc.clean(Loc.f("DIPLO_ATTITUDE", {"ATTITUDE": Loc.t("attitude_" + at, at), "COUNTRY": map.country_name(seller)}, "Atitude")), av])
	var money := economy.money(buyer)
	var val := ships_value(fid)
	var pv := -200.0 if price > money else clampf(50.0 * (val - price) / maxf(1.0, val), -200.0, 50.0)
	out.append([Loc.s("Preço", "Price"), roundi(pv)])
	var over: int = navy.fleets_of(buyer).reduce(func(acc, f): return acc + f["ships"].size(), 0) + navy.fleets[fid]["ships"].size() \
			- roundi(navy.force_limit(buyer))
	if over > 0:
		out.append([Loc.s("Passa do limite naval", "Above naval force limit"), -10 * over])
	var rep := power.modifier(seller, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.s("Reputação diplomática", "Diplomatic reputation"), roundi(rep)])
	return out


func why_not_sell_ships(seller: String, buyer: String, fid: int, price: float) -> String:
	if war and (war.at_war(seller) or war.at_war(buyer)):
		return Loc.s("Os dois precisam estar em paz", "Both must be at peace")
	if diplo.rivals and (diplo.rivals.is_rival(seller, buyer) or diplo.rivals.is_rival(buyer, seller)):
		return Loc.s("Não entre rivais", "Not between rivals")
	if not navy.fleets.has(fid) or str(navy.fleets[fid]["tag"]) != seller:
		return Loc.s("Sem frota", "No fleet")
	if price < 0.0 or price > 1000.0:
		return Loc.s("Preço de 0 a 1.000", "Price from 0 to 1,000")
	return ""


func sell_ships(seller: String, buyer: String, fid: int, price: float) -> bool:
	if why_not_sell_ships(seller, buyer, fid, price) != "":
		return false
	if buyer != power.player and Access.sum(ships_reasons(seller, buyer, fid, price)) <= 0.0:
		return false
	economy.treasury[buyer] = economy.money(buyer) - price
	economy.treasury[seller] = economy.money(seller) + price
	navy.fleets[fid]["tag"] = buyer
	navy.fleets[fid]["path"] = []
	return true


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	var today := _today()
	for k in subsidies.keys():
		var p: PackedStringArray = (k as String).split(">")
		if int(subsidies[k][1]) <= today or not map.owns_any(p[0]) or not map.owns_any(p[1]):
			subsidies.erase(k)
			continue
		var amt := minf(float(subsidies[k][0]), maxf(0.0, economy.money(p[0])))
		economy.treasury[p[0]] = economy.money(p[0]) - amt
		economy.treasury[p[1]] = economy.money(p[1]) + amt
		# getting_subsidies: +12 × subsídio ÷ renda por ano (até 15); a queda de 2/ano só depois de acabar
		var cur := float(diplo.timed.get(p[1] + ">" + p[0], {}).get("getting_subsidies", [0.0])[0])
		_set_timed(p[1], p[0], "getting_subsidies", minf(15.0, cur + amt / _income(p[1]) + 2.0 / 12.0), -1)
	for k in knowledge.keys():
		var q: PackedStringArray = (k as String).split(">")
		var inst := str(knowledge[k][0])
		if int(knowledge[k][1]) <= today or not map.owns_any(q[1]) or institutions.has_embraced(q[1], inst):
			knowledge.erase(k)
			continue
		var cost := _income(q[1]) * _d("KNOWLEDGE_SHARING_COST_PERCENT_MONTHLY", 10, "NCountry") / 100.0
		economy.treasury[q[1]] = economy.money(q[1]) - cost
		economy.treasury[q[0]] = economy.money(q[0]) + cost
		institutions.add_progress_in_capital_area(q[1], inst, _d("KNOWLEDGE_SHARING_INSTITUTION_GROWTH_MONTHLY", 1, "NCountry"))
	for k in transfers.keys():
		var r: PackedStringArray = (k as String).split(">")
		if not map.owns_any(r[0]) or not map.owns_any(r[1]):
			transfers.erase(k)
	for k in embargoes.keys():
		var e: PackedStringArray = (k as String).split(">")
		if not map.owns_any(e[0]) or not map.owns_any(e[1]):
			embargoes.erase(k)
