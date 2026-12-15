class_name Liberty
extends RefCounted
## Desejo de liberdade dos súditos (NCountry LIBERTY_DESIRE_*, common/subject_types), como a dica do EU4
## (LIBERTY_DESIRE_FROM_*). Soma, entre MIN_LIBERTY_DESIRE e MAX_LIBERTY_DESIRE (0–100):
##  - tipo de súdito: base_liberty_desire;
##  - desenvolvimento: liberty_desire_development_ratio × desenvolvimento do súdito;
##  - mais de 300 de desenvolvimento: LIBERTY_DESIRE_GREAT_POWER_VASSAL (50) (só tipos com a parcela do
##    desenvolvimento — APROXIMAÇÃO);
##  - poder militar relativo: LIBERTY_DESIRE_RELATIVE_POWER (75) × regimentos do súdito (ou de todos os
##    súditos da mesma relative_power_class ≥ 2) ÷ regimentos do suserano; classe 0 não conta
##    (APROXIMAÇÃO: o EU4 pesa a qualidade do exército e os apoiadores da independência);
##  - opinião do súdito sobre o suserano: × LIBERTY_DESIRE_POSITIVE_OPINION (−0,1) / _NEGATIVE_OPINION (0,2);
##  - reputação diplomática do suserano × LIBERTY_DESIRE_DIPLOMATIC_REPUTATION (−3);
##  - tecnologia dip do súdito acima da do suserano × LIBERTY_DESIRE_DIPLO_TECH (5);
##  - mesma dinastia: liberty_desire_same_dynasty; casamento real: LIBERTY_DESIRE_ROYAL_MARRIAGE (−5);
##  - prestígio negativo do suserano × liberty_desire_negative_prestige;
##  - cansaço de guerra do suserano × LIBERTY_DESIRE_WAR_EXHAUSTION (1); mercantilismo × _MERCANTILISM (0,25);
##  - horda: LIBERTY_DESIRE_HORDE (10);
##  - efeitos: liberty_desire do súdito − reduced_liberty_desire do suserano;
##  - temporário (agitar pela liberdade: sobe AGITATE_FOR_LIBERTY_RATE (1) por mês até
##    AGITATE_FOR_LIBERTY_DESIRE (25); senão volta a 0 MONTHLY_LIBERTY_DECREASE (0,1) por mês).
## Cada súdito é refeito uma vez por mês (cache).

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions
var army: Army
var prestige: Prestige
var war_exhaustion: WarExhaustion
var economy: Economy
var legitimacy: Legitimacy
var war: War                        # main.gd define (guerra de independência)
var cbs: CasusBelli                 # main.gd define
var rivals: Rivals                  # main.gd define (IA apoia súditos dos rivais)
var support := {}                   # súdito -> [países que apoiam a independência dele]
var temp := {}                      # súdito -> desejo temporário (agitação)
var agitated := {}                  # súdito -> {by, until (ano × 12 + mês)}
var _cache := {}                    # súdito -> [mês, partes]
var _defs := {}


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float) -> float:
	if not _defs.has(k):
		_defs[k] = float(Eu4Data.define("NCountry", k, def))
	return _defs[k]


func _now() -> int:
	return clock.year * 12 + clock.month


## [suserano, tipo] do súdito, ou [].
func _link(sub: String) -> Array:
	return diplomacy.overlord(sub) if diplomacy else []


func _regs(tag: String) -> int:
	return army.regiments(tag) if army else 0


func _dev(tag: String) -> float:
	return economy.development(tag) if economy else 0.0


## Parcelas [[texto, valor]] do desejo de liberdade de `sub` (vazio se não for súdito).
func parts(sub: String) -> Array:
	var c: Variant = _cache.get(sub)
	if c is Array and int(c[0]) == _now():
		return c[1]
	_cache[sub] = [_now(), []]        # a renda do suserano lê o desejo do súdito: evita o círculo
	var out := _compute(sub)
	_cache[sub] = [_now(), out]
	return out


func _compute(sub: String) -> Array:
	var out := []
	var link := _link(sub)
	if link.is_empty():
		return out
	var ov := str(link[0])
	var kind := str(link[1])
	var st := diplomacy.subject_type(kind)
	var oname := map.country_name(ov)
	var title := diplomacy.subject_name(kind)
	var base := float(st.get("base_liberty_desire", 0.0))
	if base != 0.0:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_SUBJECT_TYPE", {"SUBJECT_TITLE": title, "VAL": ""}, "É $SUBJECT_TITLE$:")), base])
	var ratio := float(st.get("liberty_desire_development_ratio", 0.0))
	var dev := _dev(sub)
	if ratio != 0.0:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_DEVELOPMENT_VASSAL", {"AMOUNT": str(roundi(dev)), "VAL": ""},
				"Por $AMOUNT$ de desenvolvimento:")), ratio * dev * (1.0 + power.modifier(ov, "liberty_desire_from_subject_development"))])
		if dev > 300.0:
			out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_GREAT_POWER_VASSAL", {"AMT": "300", "VAL": ""},
					"Tem mais de $AMT$ de desenvolvimento:")), _d("LIBERTY_DESIRE_GREAT_POWER_VASSAL", 50.0)])
	var cls := int(st.get("relative_power_class", 1))
	if cls > 0:
		var mine := float(_regs(sub))
		var counted := [sub]
		if cls >= 2:
			for s in diplomacy.subjects(ov):
				var t := str(s[0])
				if t != sub and int(diplomacy.subject_type(str(s[1])).get("relative_power_class", 1)) == cls:
					mine += _regs(t)
					counted.append(t)
		for sp in supporters(sub):           # "e os que apoiam a independência deles"
			mine += _regs(sp)
			counted.append(sp)
		var theirs := float(maxi(1, _regs(ov)))
		var rel := mine / theirs
		var key := "LIBERTY_DESIRE_FROM_RELATIVE_POWER_ALL" if counted.size() > 1 else "LIBERTY_DESIRE_FROM_RELATIVE_POWER"
		out.append([Loc.clean(Loc.f(key, {"OVERLORD": oname, "AMT": str(roundi(rel * 100.0)), "VAL": "",
				"COUNTED": ", ".join(counted.map(func(x): return map.country_name(x)))},
				"Poder militar relativo a $OVERLORD$ ($AMT$%):")), _d("LIBERTY_DESIRE_RELATIVE_POWER", 75.0) * rel])
		if economy:                          # poder econômico: renda mensal (APROXIMAÇÃO da medida do motor)
			var rich := 0.0
			for t in counted:
				rich += float(economy.income(t)["total"])
			var er := rich / maxf(0.1, float(economy.income(ov)["total"]))
			out.append([Loc.clean(Loc.f(key + "_ECONOMY", {"OVERLORD": oname, "AMT": str(roundi(er * 100.0)), "VAL": "",
					"COUNTED": ", ".join(counted.map(func(x): return map.country_name(x)))},
					"Poder econômico relativo a $OVERLORD$ ($AMT$%):")), _d("LIBERTY_DESIRE_RELATIVE_POWER", 75.0) * er])
	if diplo:
		var op := float(diplo.opinion(sub, ov))
		if op != 0.0:
			out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_OPINION", {"OVERLORD": oname, "VAL": ""}, "Opinião sobre $OVERLORD$:")),
					op * (_d("LIBERTY_DESIRE_POSITIVE_OPINION", -0.1) if op > 0.0 else _d("LIBERTY_DESIRE_NEGATIVE_OPINION", 0.2))])
	if diplo and diplo.trust:             # LIBERTY_DESIRE_TRUST (−0,4) por ponto de confiança no suserano acima de 50
		var tr := diplo.trust.of(sub, ov) - 50.0
		if tr != 0.0:
			out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_TRUST", {"OVERLORD": oname, "VAL": ""}, "Confiança em $OVERLORD$:")),
					tr * _d("LIBERTY_DESIRE_TRUST", -0.4)])
	var rep := power.modifier(ov, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_DIP_REP", {"OVERLORD": oname, "VAL": ""}, "Reputação diplomática de $OVERLORD$:")),
				rep * _d("LIBERTY_DESIRE_DIPLOMATIC_REPUTATION", -3.0)])
	var dt := power.tech(sub, "dip") - power.tech(ov, "dip")
	if dt > 0:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_DIPLO_TECH", {"OVERLORD": oname, "VAL": ""},
				"Tecnologia diplomática melhor que $OVERLORD$:")), dt * _d("LIBERTY_DESIRE_DIPLO_TECH", 5.0)])
	var sd := float(st.get("liberty_desire_same_dynasty", 0.0))
	var sc: Dictionary = map.countries.get(sub, {})
	var oc: Dictionary = map.countries.get(ov, {})
	var dyn_s := str(sc.get("monarch", {}).get("dynasty", "")) if sc.get("monarch") is Dictionary else ""
	var dyn_o := str(oc.get("monarch", {}).get("dynasty", "")) if oc.get("monarch") is Dictionary else ""
	if sd != 0.0 and dyn_s != "" and dyn_s == dyn_o:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_SAME_DYNASTY", {"OVERLORD": oname, "VAL": ""}, "Mesma dinastia de $OVERLORD$:")), sd])
	if ov in diplomacy.marriages(sub):
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_ROYAL_MARRIAGE", {"OVERLORD": oname, "VAL": ""}, "Casamento real com $OVERLORD$:")),
				_d("LIBERTY_DESIRE_ROYAL_MARRIAGE", -5.0)])
	var np := float(st.get("liberty_desire_negative_prestige", 0.0))
	var pr := float(prestige.value.get(ov, 0.0)) if prestige else 0.0
	if np != 0.0 and pr < 0.0:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_NEGATIVE_PRESTIGE", {"OVERLORD": oname, "VAL": ""}, "$OVERLORD$ tem prestígio negativo:")),
				-pr * np])
	var we := float(war_exhaustion.value.get(ov, 0.0)) if war_exhaustion else 0.0
	if we > 0.0 and bool(st.get("has_colonial_parent", false)):      # só colônias (wiki, Subject nation)
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_WAR_EXHAUSTION", {"OVERLORD": oname, "VAL": ""}, "Cansaço de guerra de $OVERLORD$:")),
				we * _d("LIBERTY_DESIRE_WAR_EXHAUSTION", 1.0)])
	var merc := float(oc.get("mercantilism", 0.0))
	if merc > 0.0 and bool(st.get("has_colonial_parent", false)):
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_MERCANTILISM", {"OVERLORD": oname, "VAL": ""}, "Mercantilismo de $OVERLORD$:")),
				merc * _d("LIBERTY_DESIRE_MERCANTILISM", 0.25)])
	if legitimacy and str(sc.get("government", "")) == "tribal" and legitimacy.kind_for(sub) == "":
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_HORDE", {"VAL": ""}, "É uma horda:")), _d("LIBERTY_DESIRE_HORDE", 10.0)])
	var mods := power.modifier(sub, "liberty_desire") * 100.0 - power.modifier(ov, "reduced_liberty_desire") * 100.0
	if mods != 0.0:
		out.append([Loc.t("liberty_desire", "Desejo de liberdade") + " (" + Loc.s("efeitos", "modifiers") + "):", mods])
	var tp := float(temp.get(sub, 0.0))
	if tp != 0.0:
		out.append([Loc.clean(Loc.f("LIBERTY_DESIRE_FROM_TEMP", {"VAL": ""}, "Eventos e agitação:")), tp])
	return out


## Desejo de liberdade (0–100) de `sub`; 0 se não for súdito.
func of(sub: String) -> float:
	var v := 0.0
	for p in parts(sub):
		v += float(p[1])
	return clampf(v, _d("MIN_LIBERTY_DESIRE", 0.0), _d("MAX_LIBERTY_DESIRE", 100.0))


## Acima de HIGH_LIBERTY_DESIRE (50) o súdito fica rebelde.
func is_high(sub: String) -> bool:
	return of(sub) >= _d("HIGH_LIBERTY_DESIRE", 50.0)


func tooltip(sub: String) -> String:
	var lines := [Loc.clean(Loc.f("LIBERTY_DESIRE_CURRENT", {"VAL": str(roundi(of(sub)))}, "Desejo de liberdade: $VAL$%"))]
	for p in parts(sub):
		var v := float(p[1])
		lines.append("%s %s" % [str(p[0]).strip_edges(), ("%+.1f" % v).replace(".", Loc.dec)])
	lines.append(Loc.clean(Loc.f("LIBERTY_DESIRE_CURRENT_LIMITS", {"VAL": str(roundi(_d("HIGH_LIBERTY_DESIRE", 50.0)))},
			"O súdito pode se rebelar acima de $VAL$.")))
	return "\n".join(lines)


func is_agitated(sub: String) -> bool:
	return agitated.has(sub) and int(agitated[sub]["until"]) > _now()


## Agitar pela liberdade (`Espionage`): por `months` meses o desejo temporário sobe até AGITATE_FOR_LIBERTY_DESIRE.
func agitate(by: String, sub: String, months: int) -> void:
	agitated[sub] = {"by": by, "until": _now() + months}


func _on_month() -> void:
	var rate := float(Eu4Data.define("NDiplomacy", "AGITATE_FOR_LIBERTY_RATE", 1.0))
	var cap := float(Eu4Data.define("NDiplomacy", "AGITATE_FOR_LIBERTY_DESIRE", 25.0))
	var dec := _d("MONTHLY_LIBERTY_DECREASE", 0.1)
	for sub in agitated.keys():
		if int(agitated[sub]["until"]) <= _now():
			agitated.erase(sub)
	for sub in temp.keys():
		if not agitated.has(sub):
			var v := float(temp[sub])
			v = maxf(0.0, v - rate) if v > 0.0 else minf(0.0, v + dec)
			if v == 0.0:
				temp.erase(sub)
			else:
				temp[sub] = v
	for sub in agitated:
		temp[sub] = minf(cap, float(temp.get(sub, 0.0)) + rate)
	clock.steps([_clean_support, _ai_offer, _ai_independence])


## IA (alert_high_liberty_desire: desleal "pode declarar guerra de independência"): súdito da IA com desejo ≥
## HIGH_LIBERTY_DESIRE, de tipo que pode lutar (can_fight_independence_war), declara com AI_INDEPENDENCE_CHANCE
## por mês quando os regimentos do lado dele (com os aliados chamados) chegam aos do suserano e dos que o
## defendem (APROXIMAÇÃO da decisão da IA do EU4).
const AI_INDEPENDENCE_CHANCE := 0.1


func _ai_independence() -> void:
	if war == null or cbs == null or army == null:
		return
	for ov in map.countries:
		for sv in diplomacy.subjects(ov).duplicate():
			var sub := str(sv[0])
			if sub == power.player or not war.is_independence(sub, ov) or not is_high(sub):
				continue
			if randf() >= AI_INDEPENDENCE_CHANCE or war.why_not_declare(sub, ov) != "":
				continue
			var cb := ""
			for c in cbs.available(sub, ov):
				if bool(cbs.cbs.get(c, {}).get("independence", false)):
					cb = c
					break
			if cb == "":
				continue
			var sd: Array = war.sides(sub, ov)
			var att := 0
			var dfn := 0
			for t in sd[0]:
				att += army.regiments(t)
			for t in sd[1]:
				dfn += army.regiments(t)
			if att >= dfn:
				war.declare(sub, ov, cb, cbs.war_goal_of(cb))


# ------------------------------------------------------------------ apoiar a independência
## Apoiar a independência (OFFERSUPPORTINDEPENDENCETITLE, OFFERSUPPORTINDEPENDENCENEWDESC): um país independente
## e um súdito de outro (SUPPORT_INDEPENDENCE_ONLY_VASSAL_NONVASSAL), com opinião de um sobre o outro ≥
## MIN_RELATIONS_TO_SUPPORT_INDEPENDENCE (−25); quem apoia entra do lado do súdito na guerra de independência
## (`War.sides`) e conta no poder relativo dele. O súdito da IA aceita com opinião > 0 sobre quem oferece ou
## desejo de liberdade ≥ HIGH_LIBERTY_DESIRE (APROXIMAÇÃO da aceitação da IA do EU4).
func supporters(sub: String) -> Array:
	var out := []
	for t in support.get(sub, []):
		if map.countries.has(t) and map.owns_any(t):
			out.append(t)
	return out


func is_supporting(a: String, sub: String) -> bool:
	return a in support.get(sub, [])


func why_not_support(a: String, sub: String) -> String:
	if a == sub or not map.countries.has(sub):
		return "?"
	if is_supporting(a, sub):
		return ""                                   # acabar com o apoio
	var link := _link(sub)
	if link.is_empty() or not diplomacy.overlord(a).is_empty():
		return Loc.t("SUPPORT_INDEPENDENCE_ONLY_VASSAL_NONVASSAL", "Só entre um súdito e um país independente.")
	if str(link[0]) == a:
		return Loc.s("É o nosso súdito", "It is our subject")
	if war and not war.is_independence(sub, str(link[0])):
		return Loc.t("DIPLO_NOT_VALID_FOR_SUPPORT_INDEPENDENCE", "Não é um alvo válido.").strip_edges()
	var minr := float(Eu4Data.define("NDiplomacy", "MIN_RELATIONS_TO_SUPPORT_INDEPENDENCE", -25))
	if diplo and (diplo.opinion(a, sub) < minr or diplo.opinion(sub, a) < minr):
		return Loc.s("Opinião abaixo de %d", "Opinion below %d") % int(minr)
	if sub != power.player and diplo and diplo.opinion(sub, a) <= 0 and not is_high(sub):
		return Loc.s("%s recusaria", "%s would refuse") % map.country_name(sub)
	return ""


func toggle_support(a: String, sub: String) -> void:
	if is_supporting(a, sub):
		support[sub].erase(a)
		if support[sub].is_empty():
			support.erase(sub)
	elif why_not_support(a, sub) == "":
		if not support.has(sub):
			support[sub] = []
		support[sub].append(a)
	_cache.erase(sub)


## Apoios que deixam de valer (o súdito ficou livre, quem apoia virou súdito) somem a cada mês.
func _clean_support() -> void:
	for sub in support.keys():
		if _link(sub).is_empty():
			support.erase(sub)
			continue
		for a in support[sub].duplicate():
			if not diplomacy.overlord(a).is_empty() or str(_link(sub)[0]) == a:
				support[sub].erase(a)
		if support[sub].is_empty():
			support.erase(sub)


## Pedir apoio (ASKSUPPORTINDEPENDENCETITLE, ASKSUPPORTINDEPENDENCENEWDESC): o súdito `sub` pede a `b`. A IA aceita
## se o suserano é rival dela ou se a opinião dela sobre o súdito é ≥ AI_ASK_OPINION (APROXIMAÇÃO).
const AI_ASK_OPINION := 50
const AI_MAX_SUPPORT := 2           # apoios que um país da IA dá ao mesmo tempo (APROXIMAÇÃO)


func why_not_ask(sub: String, b: String) -> String:
	if sub == b or not map.countries.has(b):
		return "?"
	if is_supporting(b, sub):
		return ""                                   # acabar com o apoio
	var link := _link(sub)
	if link.is_empty() or not diplomacy.overlord(b).is_empty():
		return Loc.t("SUPPORT_INDEPENDENCE_ONLY_VASSAL_NONVASSAL", "Só entre um súdito e um país independente.")
	var ov := str(link[0])
	if ov == b:
		return Loc.s("É o nosso suserano", "It is our overlord")
	if war and not war.is_independence(sub, ov):
		return Loc.t("DIPLO_NOT_VALID_FOR_SUPPORT_INDEPENDENCE", "Não é um alvo válido.").strip_edges()
	var minr := float(Eu4Data.define("NDiplomacy", "MIN_RELATIONS_TO_SUPPORT_INDEPENDENCE", -25))
	if diplo and (diplo.opinion(sub, b) < minr or diplo.opinion(b, sub) < minr):
		return Loc.s("Opinião abaixo de %d", "Opinion below %d") % int(minr)
	if b != power.player and not (rivals and rivals.is_rival(b, ov)) and (diplo == null or diplo.opinion(b, sub) < AI_ASK_OPINION):
		return Loc.s("%s recusaria", "%s would refuse") % map.country_name(b)
	return ""


func toggle_ask(sub: String, b: String) -> void:
	if is_supporting(b, sub):
		support[sub].erase(b)
		if support[sub].is_empty():
			support.erase(sub)
	elif why_not_ask(sub, b) == "":
		if not support.has(sub):
			support[sub] = []
		support[sub].append(b)
	_cache.erase(sub)


## IA (cada país uma vez por ano, no seu mês; APROXIMAÇÃO das prioridades da IA do EU4): oferece apoio aos súditos
## desleais dos seus rivais que aceitem.
func _ai_offer() -> void:
	if rivals == null:
		return
	var m := clock.month - 1
	for a in map.countries:
		if a == power.player or absi(hash(a)) % 12 != m or not diplomacy.overlord(a).is_empty() or not map.owns_any(a):
			continue
		var given := 0
		for sub in support:
			if a in support[sub]:
				given += 1
		for r in rivals.of(a):
			for sv in diplomacy.subjects(r):
				var sub := str(sv[0])
				if given >= AI_MAX_SUPPORT:
					break
				if sub != power.player and not is_supporting(a, sub) and is_high(sub) and why_not_support(a, sub) == "":
					toggle_support(a, sub)
					given += 1
