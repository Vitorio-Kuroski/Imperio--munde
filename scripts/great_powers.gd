class_name GreatPowers
extends RefCounted
## Grandes potências e hegemonia (wiki Great power; NCountry/NDiplomacy, common/static_modifiers, common/hegemons,
## common/opinion_modifiers, common/cb_types).
##  - Pontuação (`score`): desenvolvimento + GREAT_POWER_SUBJECT_CONTRIBUTION (0,5) × o dos súditos que não são
##    tributários, × (1 − castigo por instituição não adotada: 33/55/70/80/86/91/94/95% para 1–8, wiki); súditos (também
##    tributários) não entram. As NUM_OF_GREAT_POWERS (8) primeiras são grandes potências; quem cai continua por
##    LEAVING_GREAT_POWER_YEARS (5) anos (`leaving`). Refeita todo mês. 1444 pela wiki: Ming, Mamelucos, Inglaterra,
##    Otomanos, França, Castela, Timúridas, Aragão.
##  - Efeitos: modificador estático is_great_power (prestige_decay −1%, embracement_cost −10%, max_absolutism +5) fora
##    do cache do `MonarchPower`. A projeção de poder (+10–25) ainda não existe.
##  - Ações (só grandes potências, alvo que não é grande potência): assumir dívida externa (TAKEONDEBTTITLE: paga os
##    empréstimos do alvo independente; took_on_debt +10 por empréstimo até 200; +5 de confiança, +2 favores),
##    influenciar nação (INFLUENCENATIONTITLE: 1 ano da renda do alvo, mín. 60; great_power_influence +25 por 10 anos,
##    +5 de confiança e +1 ponto por mês na categoria mais fraca do alvo por 10 anos — acaba com guerra entre eles),
##    forçar a romper aliança (FORCEBREAKALLIANCEDESC: o alvo rompe com o aliado; forced_break_alliance −50 dos dois,
##    −5 de confiança, cb_forced_break_alliance ao ex-aliado, trégua de 10 anos de mão única — APROXIMAÇÃO: trégua comum;
##    aceita quando o nosso bloco tem mais regimentos que o dele, APROXIMAÇÃO do "medo" do motor).
##  - Hegemonia (common/hegemons: economic/naval/military): a grande potência que cumpre o `allow` (avaliado pelo
##    `CasusBelli`) declara-se hegemon (`declare`; a IA quando pode); poder 0–100% ±HEGEMONY_MONTHLY_PROGRESS (0,5) por
##    mês conforme cumpre; efeitos base + scale × poder + max a 100%; is_hegemon (−50) de todos menos súditos; hegemons
##    não se aliam; perde ao perder a grande potência ou uma guerra (`lose`: lost_hegemony por HEGEMONY_LOST_DAYS).

signal changed

const PENALTY := [0.0, 0.33, 0.55, 0.70, 0.80, 0.86, 0.91, 0.94, 0.95]   # wiki, por instituição não adotada

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions             # main.gd define
var economy: Economy                # main.gd define
var institutions: Institutions      # main.gd define
var war: War                        # main.gd define
var army: Army                      # main.gd define
var navy: Navy                      # main.gd define
var cbs: CasusBelli                 # main.gd define
var trust: Trust                    # main.gd define
var favors: Favors                  # main.gd define
var ranking: Array = []             # [tag] do maior para o menor (os 8 + os que estão saindo vêm marcados em `great`)
var scores := {}                    # tag -> pontuação
var great := {}                     # tag -> true
var leaving := {}                   # tag -> AAAAMMDD até quando continua
var influenced := {}                # "A>B" -> AAAAMMDD do fim (A influencia B)
var hegemons := {}                  # tipo -> [tag, poder 0–1]
var lost := {}                      # tag -> AAAAMMDD até quando não pode ser hegemon
var _mods := {}


func setup(m: MapView, c: GameClock, p: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = p
	diplomacy = d
	clock.month_passed.connect(_on_month)


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _in_years(y: float) -> int:
	return (clock.year + int(y)) * 10000 + clock.month * 100 + clock.day


func _static(block: String) -> Dictionary:
	if not _mods.has(block):
		var t: Variant = Eu4Data.merged("common/static_modifiers").get(block, [])
		var d := {}
		for kv in (t if t is Array else []):
			if kv is Array and kv.size() == 2 and (kv[1] is String) and str(kv[1]).is_valid_float():
				d[str(kv[0])] = float(kv[1])
		_mods[block] = d
	return _mods[block]


func _unembraced(t: String) -> int:
	if institutions == null:
		return 0
	var n := 0
	for iid in institutions.born:
		if not institutions.has_embraced(t, iid):
			n += 1
	return n


func score(t: String) -> float:
	if economy == null:
		return 0.0
	var s := economy.development(t)
	for x in diplomacy.subjects(t):
		if str(x[1]) != "tributary_state":
			s += float(Eu4Data.define("NCountry", "GREAT_POWER_SUBJECT_CONTRIBUTION", 0.5)) * economy.development(x[0])
	return s * (1.0 - PENALTY[mini(_unembraced(t), PENALTY.size() - 1)])


func refresh() -> void:
	var cand := []
	scores.clear()
	for t in map.countries:
		if not map.owns_any(t) or not diplomacy.overlord(t).is_empty():
			continue
		scores[t] = score(t)
		cand.append(t)
	cand.sort_custom(func(a, b): return float(scores[a]) > float(scores[b]))
	ranking = cand
	var n := int(Eu4Data.define("NCountry", "NUM_OF_GREAT_POWERS", 8))
	var top := {}
	for i in mini(n, cand.size()):
		top[cand[i]] = true
	var today := _today()
	for t in great.keys():
		if not top.has(t):
			if not leaving.has(t):
				leaving[t] = _in_years(float(Eu4Data.define("NCountry", "LEAVING_GREAT_POWER_YEARS", 5)))
			if int(leaving[t]) <= today or not scores.has(t):
				great.erase(t)
				leaving.erase(t)
	for t in top:
		great[t] = true
		leaving.erase(t)
	if power:
		power.invalidate_all()
	changed.emit()


func is_great(t: String) -> bool:
	return great.has(t)


func rank(t: String) -> int:
	return ranking.find(t) + 1


## Linhas da dica (GREAT_POWER_RANK, GREAT_POWER_MUST_BEAT_*).
func tooltip(t: String) -> String:
	var r := rank(t)
	var lines := []
	if r > 0:
		lines.append(Loc.clean(Loc.f("GREAT_POWER_RANK", {"COUNTRY": map.country_name(t), "NUM": str(r)}, "")))
	var n := int(Eu4Data.define("NCountry", "NUM_OF_GREAT_POWERS", 8))
	if r > 1 and r - 2 < ranking.size():
		var o: String = ranking[r - 2]
		var key := "GREAT_POWER_MUST_BEAT_BECOME" if r > n else "GREAT_POWER_MUST_BEAT_INCREASE"
		lines.append(Loc.clean(Loc.f(key, {"OTHER": map.country_name(o), "SCORE": str(roundi(float(scores.get(o, 0.0))))}, "")))
	if leaving.has(t):
		var d := int(leaving[t])
		lines.append(Loc.clean(Loc.f("GREAT_POWER_UNTIL", {"COUNTRY": map.country_name(t), "DATE": Loc.date(d / 10000, (d / 100) % 100, d % 100)}, "")))
	return "\n".join(lines)


# ------------------------------------------------------------------ efeitos (fora do cache)
func effect(t: String, key: String) -> float:
	var v := 0.0
	if great.has(t):
		v += float(_static("is_great_power").get(key, 0.0))
	for kind in hegemons:
		if str(hegemons[kind][0]) == t:
			v += float(_heg_mods(kind, float(hegemons[kind][1])).get(key, 0.0))
	if lost.has(t) and int(lost[t]) > _today():
		v += float(_static("lost_hegemony").get(key, 0.0))
	return v


func effects(t: String) -> Dictionary:
	var out := {}
	var add := func(d: Dictionary, f: float):
		for k in d:
			out[k] = float(out.get(k, 0.0)) + float(d[k]) * f
	if great.has(t):
		add.call(_static("is_great_power"), 1.0)
	for kind in hegemons:
		if str(hegemons[kind][0]) == t:
			add.call(_heg_mods(kind, float(hegemons[kind][1])), 1.0)
	if lost.has(t) and int(lost[t]) > _today():
		add.call(_static("lost_hegemony"), 1.0)
	return out


# ------------------------------------------------------------------ hegemonia
func _heg_def(kind: String) -> Array:
	return Eu4Data.merged("common/hegemons").get(kind, [])


func _block(tree: Array, key: String) -> Variant:
	for kv in tree:
		if kv is Array and kv.size() == 2 and str(kv[0]) == key:
			return kv[1]
	return []


func _num_block(b: Variant) -> Dictionary:
	var d := {}
	for kv in (b if b is Array else []):
		if kv is Array and kv.size() == 2 and str(kv[1]).is_valid_float():
			d[str(kv[0])] = float(kv[1])
	return d


func _heg_mods(kind: String, p: float) -> Dictionary:
	var t := _heg_def(kind)
	var out := _num_block(_block(t, "base"))
	var sc := _num_block(_block(t, "scale"))
	for k in sc:
		out[k] = float(out.get(k, 0.0)) + float(sc[k]) * p
	if p >= 1.0:
		var mx := _num_block(_block(t, "max"))
		for k in mx:
			out[k] = float(out.get(k, 0.0)) + float(mx[k])
	return out


func kinds() -> Array:
	return Eu4Data.merged("common/hegemons").keys()


func hegemon_of(kind: String) -> String:
	return str(hegemons.get(kind, [""])[0])


func is_hegemon(t: String) -> bool:
	for kind in hegemons:
		if str(hegemons[kind][0]) == t:
			return true
	return false


func allowed(t: String, kind: String) -> bool:
	if not great.has(t) or (lost.has(t) and int(lost[t]) > _today()):
		return false
	var a: Variant = _block(_heg_def(kind), "allow")
	return cbs == null or a is not Array or cbs.check(a, t, "") == true


func why_not_declare(t: String, kind: String) -> String:
	if is_hegemon(t):
		return Loc.clean(Loc.t("HEGEMON_ALREADY", "Já é hegemon."))
	if hegemon_of(kind) != "":
		return Loc.s("%s já é o hegemon", "%s is already the hegemon") % map.country_name(hegemon_of(kind))
	if not allowed(t, kind):
		return Loc.s("Não cumpre as condições", "Does not meet the requirements")
	return ""


func declare(t: String, kind: String) -> void:
	if why_not_declare(t, kind) != "":
		return
	hegemons[kind] = [t, 0.0]
	for al in diplomacy.allies(t).duplicate():      # hegemons não se aliam
		if is_hegemon(al):
			diplomacy.remove_relation("alliance", t, al)
	if power:
		power.invalidate_all()
	changed.emit()


func lose(t: String) -> void:
	for kind in hegemons.keys():
		if str(hegemons[kind][0]) == t:
			hegemons.erase(kind)
			lost[t] = _today() + int(float(Eu4Data.define("NDiplomacy", "HEGEMONY_LOST_DAYS", 7300)) / 365.0) * 10000
	if power:
		power.invalidate_all()


## Perdeu uma guerra (`Peace.sign` com quem entrega): hegemon perde a hegemonia.
func on_lost_war(t: String) -> void:
	if is_hegemon(t):
		lose(t)


# ------------------------------------------------------------------ ações
func why_not_action(a: String, actor: String, target: String) -> String:
	if not great.has(actor):
		return Loc.s("Só grandes potências", "Great Powers only")
	if great.has(target):
		return Loc.s("Não com outra grande potência", "Not with another Great Power")
	match a:
		"take_on_debt":
			if not diplomacy.overlord(target).is_empty():
				return Loc.s("Só países independentes", "Independent countries only")
			if economy.loan_count(target) == 0:
				return Loc.s("Não tem empréstimos", "Has no loans")
			if economy.money(actor) < economy.debt(target):
				return Loc.s("Sem ducados para pagar %d", "Not enough ducats to pay %d") % roundi(economy.debt(target))
		"influence_nation":
			if influenced.has(actor + ">" + target) and int(influenced[actor + ">" + target]) > _today():
				return Loc.s("Já influenciamos", "Already influencing")
			if economy.money(actor) < influence_cost(target):
				return Loc.s("Sem ducados (%d)", "Not enough ducats (%d)") % roundi(influence_cost(target))
			if war and war.hostile(actor, target):
				return Loc.s("Em guerra", "At war")
		"force_break_alliance":
			if diplomacy.allies(target).is_empty():
				return Loc.s("Sem aliados", "Has no allies")
			if actor in diplomacy.allies(target):
				return Loc.s("Somos aliados deles", "We are their ally")
	return ""


func influence_cost(target: String) -> float:
	return maxf(60.0, 12.0 * float(economy.income(target).get("total", 0.0)))


func take_on_debt(actor: String, target: String) -> void:
	if why_not_action("take_on_debt", actor, target) != "":
		return
	var n := economy.loan_count(target)
	var d := economy.debt(target)
	economy.treasury[actor] = economy.money(actor) - d
	economy.loans[target] = []
	var v := minf(200.0, 10.0 * float(n) + float(diplo.timed.get(target + ">" + actor, {}).get("took_on_debt", [0.0])[0]))
	if not diplo.timed.has(target + ">" + actor):
		diplo.timed[target + ">" + actor] = {}
	diplo.timed[target + ">" + actor]["took_on_debt"] = [v, -1]
	if trust:
		trust.add(target, actor, 5.0)
	if favors:
		favors.add(actor, target, 2.0)


func influence(actor: String, target: String) -> void:
	if why_not_action("influence_nation", actor, target) != "":
		return
	economy.treasury[actor] = economy.money(actor) - influence_cost(target)
	influenced[actor + ">" + target] = _in_years(10)
	diplo._add_timed(target, actor, "great_power_influence")
	if trust:
		trust.add(target, actor, 5.0)


## O aliado de `target` que a ação vai separar: o de mais regimentos (APROXIMAÇÃO: o EU4 deixa escolher).
func break_target(target: String) -> String:
	var best := ""
	var bv := -1
	for al in diplomacy.allies(target):
		var r := army.regiments(al) if army else 0
		if r > bv:
			bv = r
			best = al
	return best


func force_break(actor: String, target: String) -> bool:
	if why_not_action("force_break_alliance", actor, target) != "":
		return false
	var other := break_target(target)
	var ours := float(army.regiments(actor)) if army else 1.0
	for al in diplomacy.allies(actor):
		ours += float(army.regiments(al)) if army else 0.0
	var theirs := float(army.regiments(target) + army.regiments(other)) if army else 1.0
	if target != power.player and ours <= theirs:
		if power.prestige:        # recusou: BREAK_ALLIANCE_PRESTIGE_LOSS (10) para quem exigiu
			power.prestige.add(actor, -float(Eu4Data.define("NCountry", "BREAK_ALLIANCE_PRESTIGE_LOSS", 10.0)))
		return false
	diplomacy.remove_relation("alliance", target, other)
	diplo._add_timed(target, actor, "forced_break_alliance")
	diplo._add_timed(other, actor, "forced_break_alliance")
	if trust:
		trust.add(target, actor, -5.0)
	if cbs and cbs.cbs.has("cb_forced_break_alliance"):
		cbs.grant(other, actor, "cb_forced_break_alliance", roundi(float(cbs.cbs["cb_forced_break_alliance"].get("months", 120)) * 365.0 / 12.0))
	if war:
		war.add_truce(actor, target, 10.0)
	return true


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	refresh()
	var today := _today()
	# influenciar nação: +1 por mês na categoria mais fraca do alvo; acaba com guerra
	for k in influenced.keys():
		var p: PackedStringArray = (k as String).split(">")
		if int(influenced[k]) <= today or (war and war.hostile(p[0], p[1])) or not map.owns_any(p[1]):
			influenced.erase(k)
			continue
		var st: Dictionary = power.state.get(p[1], {})
		var weakest := "adm"
		for cat in ["dip", "mil"]:
			if float(st.get(cat, 0)) < float(st.get(weakest, 0)):
				weakest = cat
		if st.has(weakest):
			st[weakest] = float(st[weakest]) + 1.0
	# hegemonia: poder ±0,5%/mês; perde se deixa de ser grande potência
	var step := float(Eu4Data.define("NDiplomacy", "HEGEMONY_MONTHLY_PROGRESS", 0.5)) / 100.0
	for kind in hegemons.keys():
		var t := str(hegemons[kind][0])
		if not great.has(t) or not map.owns_any(t):
			lose(t)
			continue
		hegemons[kind][1] = clampf(float(hegemons[kind][1]) + (step if allowed(t, kind) else -step), 0.0, 1.0)
	# IA declara-se hegemon quando pode
	for kind in kinds():
		if hegemon_of(kind) != "":
			continue
		for t in great:
			if t != power.player and why_not_declare(t, kind) == "":
				declare(t, kind)
				break
	if power:
		power.invalidate_all()
