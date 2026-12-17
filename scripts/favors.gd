class_name Favors
extends RefCounted
## Favores e chamado às armas (wiki Diplomatic feedback#Favors e Alliance#Call to arms; NDiplomacy).
## `of(a, b)` = favores que `b` deve a `a` (FAVORS_INSTANT "$COUNTRY$ owes us $NUM$ Favor(s)").
##  - Ganho por mês (`monthly_parts`, FAVORS_GAIN_TOOLTIP): aliados — força relativa (FAVOR_ALLIANCE_TT: `ALLIED_RATE`
##    × força de `a` ÷ força de `b`, até 2×); pedindo favores (Curry Favors, um diplomata — FAVOR_CURRY_FAVORS_REP_TT e
##    _OPINION_TT: `CURRY_BASE` + `CURRY_PER_REP` × reputação diplomática + `CURRY_PER_OPINION` × opinião de `b`); sem
##    aliança e sem pedir, os favores caem `LACK_DECAY` por mês até 0 (FAVOR_LACK_OF_ALLIANCE_TT). APROXIMAÇÃO: as taxas
##    são do motor (não estão nos arquivos nem na wiki); força = regimentos.
##  - Fim da guerra (`on_war_ended`): cada participante que não é o líder ganha do líder FAVOR_GAIN_FOR_HELP (20) ×
##    (parte dele na contribuição do lado ÷ parte dele na força do lado), até 2× (APROXIMAÇÃO: contribuição = baixas
##    inflingidas em batalha (milhares) + desenvolvimento ocupado, `War.add_part`).
##  - Gastar: chamar aliado para guerra ofensiva CALL_TO_ARMS_COST (10; promessa de terras não existe), preparar para a
##    guerra PREPARE_FOR_WAR_COST (10) por PREPARE_FOR_WAR_MONTHS (12: não declara guerra, manutenção cheia, +20 para aceitar
##    o chamado), trocar por confiança INCREASE_TRUST_COST (10) → +INCREASE_TRUST_AMOUNT (5) (só aliado), e os do Leviathan:
##    ducados (PERCENTAGE_OF_YEARLY_INCOME_FOR_FAVOURS 15% da renda anual, a menor dos dois), soldados e marinheiros
##    (MONTHS_OF_RESOURCES_FOR_FAVOURS 6 meses da recuperação, a menor dos dois), TRADE_FAVORS_*_FAVOR_COST (10), com
##    opinião ≥ TRADE_FAVORS_*_REQUIRED_OPINION (50), um a cada TRADE_FAVORS_ACTION_COOLDOWN (5) anos. A IA aceita quando
##    as condições valem (APROXIMAÇÃO).
##  - Chamado às armas (`call_reasons`, tabela da wiki Alliance#Calling the AI into wars, textos DIPLO_*): aceita com soma
##    > 0; na ofensiva também precisa dever CALL_TO_ARMS_COST favores (gastos ao entrar) e fica OFFENSIVE_WAR_COOLDOWN (10)
##    anos sem aceitar outra ofensiva de quem chamou. Recusar a defesa (`decline`): CALL_ALLY_DECLINE_PRESTIGE_PENALTY
##    (−25), a aliança acaba, refused_join_war (−50) de quem chamou e a confiança (`Trust.dishonored_call`).

signal changed

const ALLIED_RATE := 0.1
const CURRY_BASE := 0.1
const CURRY_PER_REP := 0.05
const CURRY_PER_OPINION := 0.0005
const LACK_DECAY := 0.1

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions             # main.gd define
var war: War                        # main.gd define
var army: Army                      # main.gd define
var economy: Economy                # main.gd define
var manpower: Manpower              # main.gd define
var navy: Navy                      # main.gd define
var prestige: Prestige              # main.gd define
var trust: Trust                    # main.gd define
var hre: HRE                        # main.gd define
var owed := {}                      # "A>B" -> favores que B deve a A
var currying := {}                  # tag -> [alvos com diplomata pedindo favores]
var preparing := {}                 # tag -> [quem pediu, AAAAMMDD do fim]
var cooldown := {}                  # "A>B>tipo" -> AAAAMMDD (trocas do Leviathan)
var offensive_until := {}           # "aliado>quem chamou" -> AAAAMMDD


func setup(m: MapView, c: GameClock, p: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = p
	diplomacy = d
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NDiplomacy", k, def))


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _in_years(y: float) -> int:
	var total := clock.year * 12 + clock.month - 1 + roundi(y * 12.0)
	return (total / 12) * 10000 + (total % 12 + 1) * 100 + clock.day


func of(a: String, b: String) -> float:
	return float(owed.get(a + ">" + b, 0.0))


func add(a: String, b: String, v: float) -> void:
	if a == b or a == "" or b == "":
		return
	var n := maxf(0.0, of(a, b) + v)
	if n <= 0.0:
		owed.erase(a + ">" + b)
	else:
		owed[a + ">" + b] = n
	changed.emit()


func _strength(t: String) -> float:
	return maxf(1.0, float(army.regiments(t))) if army else 1.0


## Ganho mensal dos favores que `b` deve a `a`: [[texto, valor]].
func monthly_parts(a: String, b: String) -> Array:
	var out := []
	if b in diplomacy.allies(a):
		out.append([Loc.clean(Loc.f("FAVOR_ALLIANCE_TT", {"VAL": ""}, "Aliados: força relativa:")),
				ALLIED_RATE * minf(2.0, _strength(a) / _strength(b))])
	if is_currying(a, b):
		out.append([Loc.clean(Loc.f("FAVOR_CURRY_FAVORS_REP_TT", {"VAL": ""}, "Reputação diplomática:")),
				maxf(0.0, CURRY_BASE + CURRY_PER_REP * power.modifier(a, "diplomatic_reputation"))])
		if diplo:
			out.append([Loc.clean(Loc.f("FAVOR_CURRY_FAVORS_OPINION_TT", {"VAL": ""}, "Opinião:")),
					CURRY_PER_OPINION * diplo.opinion(b, a)])
	if out.is_empty() and of(a, b) > 0.0:
		out.append([Loc.clean(Loc.f("FAVOR_LACK_OF_ALLIANCE_TT", {"VAL": ""}, "Falta de aliança:")), -LACK_DECAY])
	return out


func monthly(a: String, b: String) -> float:
	var s := 0.0
	for x in monthly_parts(a, b):
		s += float(x[1])
	return s


func tooltip(a: String, b: String) -> String:
	var t := Loc.clean(Loc.f("FAVORS_INSTANT", {"COUNTRY": map.country_name(b), "NUM": "%.2f" % of(a, b)},
			"%s nos deve %.2f favores." % [map.country_name(b), of(a, b)]))
	var parts := monthly_parts(a, b)
	if not parts.is_empty():
		var why := "\n".join(parts.map(func(x): return "  " + str(x[0]) + " " + ("%+.2f" % float(x[1]))))
		t += "\n" + Loc.clean(Loc.f("FAVORS_GAIN_TOOLTIP", {"VAL": "%+.2f" % monthly(a, b), "WHY": why},
				"Ganhamos %+.2f favores por mês:\n%s" % [monthly(a, b), why]))
	return t


func _on_month() -> void:
	var keys := {}
	for k in owed:
		keys[k] = true
	for t in diplomacy.relations:
		if t["type"] == "alliance":
			keys[str(t["first"]) + ">" + str(t["second"])] = true
			keys[str(t["second"]) + ">" + str(t["first"])] = true
	for a in currying:
		for b in currying[a]:
			keys[a + ">" + b] = true
	for k in keys:
		var p: PackedStringArray = (k as String).split(">")
		var v := monthly(p[0], p[1])
		if v != 0.0:
			owed[k] = maxf(0.0, of(p[0], p[1]) + v)
			if float(owed[k]) <= 0.0:
				owed.erase(k)
	var today := _today()
	for t in preparing.keys():
		if int(preparing[t][1]) <= today:
			preparing.erase(t)
	for a in currying.keys():
		currying[a] = currying[a].filter(func(b): return map.owns_any(b))


# ------------------------------------------------------------------ pedir favores (diplomata)
func is_currying(a: String, b: String) -> bool:
	return b in currying.get(a, [])


func used_diplomats(tag: String) -> int:
	return currying.get(tag, []).size()


func toggle_curry(a: String, b: String) -> void:
	if is_currying(a, b):
		currying[a].erase(b)
	else:
		if not currying.has(a):
			currying[a] = []
		currying[a].append(b)
	changed.emit()


# ------------------------------------------------------------------ preparar para a guerra
func is_preparing(tag: String) -> bool:
	return preparing.has(tag)


func why_not_prepare(a: String, b: String) -> String:
	var vars := {"COUNTRY": map.country_name(b), "COST": str(roundi(_d("PREPARE_FOR_WAR_COST", 10))), "WHO": map.country_name(str(preparing.get(b, [""])[0]))}
	if not (b in diplomacy.allies(a)):
		return Loc.clean(Loc.f("PREPARE_WAR_CANNOT_NOT_ALLY", vars, "Precisa ser aliado."))
	if war and war.at_war(b):
		return Loc.clean(Loc.f("PREPARE_WAR_CANNOT_AT_WAR", vars, "Já está em guerra."))
	if is_preparing(b):
		return Loc.clean(Loc.f("PREPARE_WAR_CANNOT_ALREADY_PREPARING_US" if str(preparing[b][0]) == a else "PREPARE_WAR_CANNOT_ALREADY_PREPARING",
				vars, "Já está se preparando para a guerra."))
	if diplo and diplo.opinion(b, a) < _d("TRADE_FAVORS_FOR_WAR_PREP_REQUIRED_OPINION", 50):
		return Loc.s("Opinião abaixo de %d", "Opinion below %d") % roundi(_d("TRADE_FAVORS_FOR_WAR_PREP_REQUIRED_OPINION", 50))
	if of(a, b) < _d("PREPARE_FOR_WAR_COST", 10):
		return Loc.clean(Loc.f("PREPARE_WAR_CANNOT_COST", vars, "Favores insuficientes."))
	return ""


func prepare(a: String, b: String) -> void:
	if why_not_prepare(a, b) != "":
		return
	add(a, b, -_d("PREPARE_FOR_WAR_COST", 10))
	preparing[b] = [a, _in_years(_d("PREPARE_FOR_WAR_MONTHS", 12) / 12.0)]


# ------------------------------------------------------------------ trocas de favores
const TRADES := {"trust": ["INCREASE_TRUST_COST", "TRADE_FAVORS_FOR_TRUST_REQUIRED_OPINION"],
		"gold": ["TRADE_FAVORS_FOR_GOLD_FAVOR_COST", "TRADE_FAVORS_FOR_GOLD_REQUIRED_OPINION"],
		"men": ["TRADE_FAVORS_FOR_MEN_FAVOR_COST", "TRADE_FAVORS_FOR_MEN_REQUIRED_OPINION"],
		"sailors": ["TRADE_FAVORS_FOR_SAILORS_FAVOR_COST", "TRADE_FAVORS_FOR_SAILORS_REQUIRED_OPINION"]}


func trade_cost(kind: String) -> float:
	return _d(TRADES[kind][0], 10)


## Quanto se recebe na troca (ducados, milhares de soldados, marinheiros).
func trade_amount(kind: String, a: String, b: String) -> float:
	match kind:
		"gold":
			return _d("PERCENTAGE_OF_YEARLY_INCOME_FOR_FAVOURS", 0.15) * 12.0 \
					* minf(float(economy.income(a).get("total", 0.0)), float(economy.income(b).get("total", 0.0))) if economy else 0.0
		"men":
			return _d("MONTHS_OF_RESOURCES_FOR_FAVOURS", 6) * minf(manpower.monthly(a), manpower.monthly(b)) if manpower else 0.0
		"sailors":
			return _d("MONTHS_OF_RESOURCES_FOR_FAVOURS", 6) * minf(navy.monthly_sailors(a), navy.monthly_sailors(b)) if navy else 0.0
		"trust":
			return _d("INCREASE_TRUST_AMOUNT", 5)
	return 0.0


func why_not_trade(kind: String, a: String, b: String) -> String:
	var key: String = {"trust": "INCREASE_TRUST", "gold": "TRADE_FAVORS_FOR_GOLD", "men": "TRADE_FAVORS_FOR_MEN", "sailors": "TRADE_FAVORS_FOR_SAILORS"}[kind]
	var cost := trade_cost(kind)
	var amt := trade_amount(kind, a, b)
	var vars := {"COUNTRY": map.country_name(b), "COUNTRY_ADJ": map.country_name(b), "PLAYER": map.country_name(a),
			"COST": str(roundi(cost)), "OPINION": str(roundi(_d(TRADES[kind][1], 50))), "CASH": str(roundi(amt)),
			"MEN": Manpower.fmt(amt), "SAILORS": str(roundi(amt)), "AMOUNT": str(roundi(economy.debt(b) if economy else 0.0))}
	if kind == "trust":
		if not (b in diplomacy.allies(a)):
			return Loc.clean(Loc.f("INCREASE_TRUST_CANNOT_NOT_ALLY", vars, "Precisa ser aliado."))
		if trust and trust.of(b, a) >= 100.0:
			return Loc.clean(Loc.f("INCREASE_TRUST_TOO_TRUSTY", vars, "A confiança já está no máximo."))
		if of(a, b) < cost:
			return Loc.clean(Loc.f("INCREASE_TRUST_CANNOT_COST", vars, "Favores insuficientes."))
	else:
		if int(cooldown.get(a + ">" + b + ">" + kind, 0)) > _today():
			var d := int(cooldown[a + ">" + b + ">" + kind])
			return Loc.s("Só de novo em %s", "Not again until %s") % Loc.date(d / 10000, (d / 100) % 100, d % 100)
		if of(a, b) < cost:
			return Loc.clean(Loc.f(key + "_CANNOT_COST", vars, "Favores insuficientes."))
	if diplo and diplo.opinion(b, a) < _d(TRADES[kind][1], 50):
		return Loc.clean(Loc.f(key + "_CANNOT_OPINION", vars, "Opinião insuficiente.")) if kind != "trust" \
				else Loc.s("Opinião abaixo de %d", "Opinion below %d") % roundi(_d(TRADES[kind][1], 50))
	match kind:
		"gold":
			if economy and economy.debt(b) > 0.0:
				return Loc.clean(Loc.f("TRADE_FAVORS_FOR_GOLD_CANNOT_DEBT", vars, "Está endividado."))
			if economy and economy.balance(b) < 0.0:
				return Loc.clean(Loc.f("TRADE_FAVORS_FOR_GOLD_CANNOT_NEGATIVE", vars, "Está perdendo dinheiro."))
			if economy and economy.money(b) < amt:
				return Loc.clean(Loc.f("TRADE_FAVORS_FOR_GOLD_CANNOT_NO_CASH", vars, "Não tem o dinheiro."))
		"men":
			if manpower and manpower.of(b) < amt:
				return Loc.clean(Loc.f("TRADE_FAVORS_FOR_MEN_CANNOT_NO_MEN", vars, "Não tem os soldados."))
		"sailors":
			if navy and navy.sailors_of(b) <= 0.0:
				return Loc.clean(Loc.f("TRADE_FAVORS_FOR_SAILORS_CANNOT_NO_SAILORS_AT_ALL", vars, "Não tem marinheiros."))
			if navy and navy.sailors_of(b) < amt:
				return Loc.clean(Loc.f("TRADE_FAVORS_FOR_SAILORS_CANNOT_NO_SAILORS", vars, "Não tem os marinheiros."))
	return ""


func trade_desc(kind: String, a: String, b: String) -> String:
	var amt := trade_amount(kind, a, b)
	var vars := {"RECIPIENT": map.country_name(b), "COUNTRY_ADJ": map.country_name(b), "PLAYER": map.country_name(a),
			"COST": str(roundi(trade_cost(kind))), "FAVOR": str(roundi(trade_cost(kind))), "AMT": str(roundi(amt)),
			"CASH": str(roundi(amt)), "PERCENT": str(roundi(_d("PERCENTAGE_OF_YEARLY_INCOME_FOR_FAVOURS", 0.15) * 100.0)) + "%",
			"MONTHS": str(roundi(_d("MONTHS_OF_RESOURCES_FOR_FAVOURS", 6))), "MEN": Manpower.fmt(amt), "SAILORS": str(roundi(amt))}
	var key: String = {"trust": "INCREASE_TRUST_DESC", "gold": "TRADE_FAVORS_FOR_GOLD_DESC", "men": "TRADE_FAVORS_FOR_MEN_DESC",
			"sailors": "TRADE_FAVORS_FOR_SAILORS_DESC"}[kind]
	return Loc.clean(Loc.f(key, vars, ""))


func trade(kind: String, a: String, b: String) -> void:
	if why_not_trade(kind, a, b) != "":
		return
	var amt := trade_amount(kind, a, b)
	add(a, b, -trade_cost(kind))
	match kind:
		"trust":
			trust.add(b, a, amt)
		"gold":
			economy.treasury[b] = economy.money(b) - amt
			economy.treasury[a] = economy.money(a) + amt
		"men":
			manpower.current[b] = manpower.of(b) - amt
			manpower.current[a] = manpower.of(a) + amt
		"sailors":
			navy.sailors[b] = navy.sailors_of(b) - amt
			navy.sailors[a] = navy.sailors_of(a) + amt
	if kind != "trust":
		cooldown[a + ">" + b + ">" + kind] = _in_years(_d("TRADE_FAVORS_ACTION_COOLDOWN", 5))
	if trust:          # gastar favores com o país: +5 de confiança (wiki: Spending 10 favors +5)
		if kind != "trust":
			trust.add(b, a, _d("INCREASE_TRUST_AMOUNT", 5))
	changed.emit()


# ------------------------------------------------------------------ chamado às armas
## Razões de `ally` para atender o chamado de `caller` contra `enemy` ([[texto, valor]]).
func call_reasons(caller: String, ally: String, enemy: String, offensive: bool) -> Array:
	var out := []
	var cn := map.country_name(caller)
	var m: Dictionary = map.countries.get(caller, {}).get("monarch", {})
	if int(m.get("dip", 0)) != 0:
		out.append([Loc.clean(Loc.f("DIPLO_DIPLOMATIC_SKILL", {"WHO": cn}, "Habilidade diplomática de %s:" % cn)), 2 * int(m.get("dip", 0))])
	var rep := power.modifier(caller, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.clean(Loc.f("DIPLO_DIPLOMATIC_REP", {"WHO": cn}, "Reputação diplomática de %s:" % cn)), roundi(rep * 5.0)])
	if offensive and trust:
		var t := trust.of(ally, caller) - 50.0
		if t != 0.0:
			out.append([Loc.clean(Loc.t("DIPLO_TRUST", "Confiança:")), roundi(t)])
	var mind: AIMind = diplo.mind if diplo else null
	if mind:
		var to_caller := str(mind.attitude(ally, caller))
		var v: int = ({"defensive": -30, "threatened": -120, "hostile": -150} if offensive else {"hostile": -20, "threatened": -20}).get(to_caller, 0)
		if v != 0:
			out.append([Loc.clean(Loc.f("DIPLO_ATTITUDE", {"ATTITUDE": to_caller, "COUNTRY": cn}, "Atitude com %s:" % cn)), v])
		var to_enemy := str(mind.attitude(ally, enemy))
		var w: int = ({"rivalry": 40, "hostile": 20, "threatened": -40, "friendly": -60} if offensive else {"friendly": -20}).get(to_enemy, 0)
		if w != 0:
			out.append([Loc.clean(Loc.t("DIPLO_WANT_WAR", "Atitude com os inimigos:")), w])
	if hre and diplomacy.emperor == ally and hre.is_member(caller) and not offensive:
		out.append([Loc.clean(Loc.f("DIPLO_PART_OF_EMPIRE", {"PART": cn, "EMPEROR": map.country_name(ally)}, "Membro do Império:")), 50])
	if hre and diplomacy.emperor == ally and hre.is_member(enemy) and offensive:
		out.append([Loc.clean(Loc.f("DIPLO_PART_OF_EMPIRE", {"PART": map.country_name(enemy), "EMPEROR": map.country_name(ally)},
				"O inimigo é do Império:")), -1000])
	if not offensive:
		out.append([Loc.clean(Loc.t("DIPLO_DEFENSIVE_WAR", "Guerra defensiva:")), 30])
	if war:
		var other := false
		var together := false
		for w2 in war.wars.values():
			var sides := [w2["attackers"], w2["defenders"]]
			for s in sides:
				if ally in s and enemy in s:
					together = true
			if ally in w2["attackers"] or ally in w2["defenders"]:
				other = true
		if together:
			out.append([Loc.clean(Loc.t("DIPLO_FIGHTING_OTHER_WAR_TOGETHER", "Lutando juntos em outra guerra:")), -1000])
		if other:
			out.append([Loc.clean(Loc.t("DIPLO_FIGHTING_OTHER_WAR", "Lutando em outra guerra:")), -20])
		if war.has_truce(ally, enemy):
			out.append([Loc.clean(Loc.f("DIPLO_HAS_TRUCE_WITH", {"WHO1": map.country_name(ally), "WHO2": map.country_name(enemy)},
					"Trégua com o inimigo:")), -1000])
	if offensive and enemy in diplomacy.allies(ally):
		out.append([Loc.s("Aliado do alvo", "Allied with target"), -1000])
	if offensive and int(offensive_until.get(ally + ">" + caller, 0)) > _today():
		var d := int(offensive_until[ally + ">" + caller])
		out.append([Loc.clean(Loc.f("DIPLO_RECENT_OFFENSIVE_CALL", {"WHO": cn, "DATE": Loc.date(d / 10000, (d / 100) % 100, d % 100)},
				"Não entra em outra guerra ofensiva de %s ainda:" % cn)), -1000])
	if offensive and of(ally, caller) >= 0.0 and of(caller, ally) < _d("CALL_TO_ARMS_COST", 10):
		out.append([Loc.clean(Loc.f("DIPLO_NOT_ENOUGH_FAVORS", {"WHO": map.country_name(ally), "US": cn,
				"AMT": str(roundi(_d("CALL_TO_ARMS_COST", 10)))}, "Não nos deve favores suficientes:")), -1000])
	if economy:
		var debt := economy.debt(ally)
		if debt > 0.0:
			var inc := maxf(0.1, float(economy.income(ally).get("total", 0.0)))
			out.append([Loc.clean(Loc.f("DIPLO_LOANS", {"WHO": map.country_name(ally), "GOLD": str(roundi(debt))}, "Dívida:")),
					-roundi(debt / inc * (10.0 if offensive else 2.5))])
	var we: WarExhaustion = power.war_exhaustion
	if we and we.of(ally) > 0.0:
		out.append([Loc.clean(Loc.f("DIPLO_WAR_EXHAUSTION", {"WHO": map.country_name(ally)}, "Cansaço de guerra:")), -roundi(10.0 * we.of(ally))])
	if is_preparing(ally) and str(preparing[ally][0]) == caller:
		out.append([Loc.clean(Loc.t("DIPLO_PREPARED_FOR_WAR", "Preparado para a guerra:")), 20])
	return out


func call_score(caller: String, ally: String, enemy: String, offensive: bool) -> int:
	var s := 0
	for x in call_reasons(caller, ally, enemy, offensive):
		s += int(x[1])
	return s


## A IA atende o chamado? (o jogador sempre atende — APROXIMAÇÃO: o EU4 pergunta).
func accepts_call(caller: String, ally: String, enemy: String, offensive: bool) -> bool:
	if ally == power.player:
		return true
	return call_score(caller, ally, enemy, offensive) > 0


## O aliado entrou numa guerra ofensiva: gasta os favores e começa a espera.
func joined_offensive(caller: String, ally: String) -> void:
	if ally == power.player:
		return
	add(caller, ally, -_d("CALL_TO_ARMS_COST", 10))
	offensive_until[ally + ">" + caller] = _in_years(_d("OFFENSIVE_WAR_COOLDOWN", 10))


## Recusou um chamado defensivo (aliança).
func decline(caller: String, ally: String) -> void:
	if prestige:
		prestige.add(ally, float(Eu4Data.define("NCountry", "CALL_ALLY_DECLINE_PRESTIGE_PENALTY", -25.0)))
	diplomacy.remove_relation("alliance", caller, ally)
	if diplo:
		diplo._add_timed(caller, ally, "refused_join_war")
	if trust:
		trust.dishonored_call(caller, ally)


## Fim da guerra: os participantes ganham favores do líder do lado pela contribuição.
func on_war_ended(w: Dictionary) -> void:
	var part: Dictionary = w.get("part", {})
	for side in [w["attackers"], w["defenders"]]:
		if side.size() < 2:
			continue
		var leader: String = side[0]
		var total_part := 0.0
		var total_str := 0.0
		for t in side:
			total_part += float(part.get(t, 0.0))
			total_str += _strength(t)
		if total_part <= 0.0:
			continue
		for t in side:
			if t == leader:
				continue
			var ov := diplomacy.overlord(t)
			if not ov.is_empty() and str(ov[0]) == leader:
				continue
			var share := float(part.get(t, 0.0)) / total_part
			var power_share := _strength(t) / maxf(1.0, total_str)
			var gain := _d("FAVOR_GAIN_FOR_HELP", 20) * minf(2.0, share / maxf(0.01, power_share))
			if gain >= 0.5:
				add(t, leader, gain)
