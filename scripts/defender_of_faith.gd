class_name DefenderOfFaith
extends RefCounted
## Defensor da Fé (wiki Religion#Defender of the Faith; common/defender_of_faith, common/religions,
## NDiplomacy DEFENDER_OF_FAITH_*):
##  - Só as religiões de grupos com `defender_of_faith = yes` (cristão, muçulmano, judeu, zoroastriano)
##    têm o título; um defensor por religião (`holders[religião]` = {tag, since = ano×12+mês}).
##  - Reivindicar (`why_not_claim`/`claim`, textos CANT_CLAIM_DEFENDER/DEFENDER_MONEY/CONFIRMDOF): custa
##    DEFENDER_OF_FAITH_COST (500) ducados, sem a inflação; não com governante mulher (salvo anglicanos),
##    regência ou sendo súdito (wiki); com outro defensor, só depois de DEFENDER_OF_FAITH_MONTHS (24) e com
##    mais prestígio que ele.
##  - Efeitos (`effect`/`effects`, fora do cache do MonarchPower): o `modifier` do nível pelo número de
##    países da religião (range_from ≤ n < range_to) e o `same_faith_modifier` do nível para todos dessa
##    religião; opinião defender_of_faith (+10) dos países da mesma religião (DiploActions.breakdown).
##  - Chamado: país da mesma religião, no mesmo continente da capital do defensor, atacado como alvo
##    principal por um de outra religião chama o defensor (`called`, War.sides). Recusar
##    (`refused`): perde o título, DEFENDER_OF_FAITH_TRUST_LOSS (−15) de confiança de todos da religião e
##    defender_of_faith_refused_cta por DEFENDER_OF_FAITH_PENALTY_DAYS (1800) dias.
##  - Perde o título ao perder uma guerra para infiéis (Peace.sign → `on_lost_war`), ao mudar de
##    religião ou quando o país some.
##  - IA (uma vez por ano no seu mês; APROXIMAÇÃO do motor): reivindica com o ai_will_do do nível que
##    teria (factor × modifier pelas condições) como chance, se sobra o dobro do custo no tesouro.
## APROXIMAÇÕES: a IA defensora sempre atende o chamado quando não é aliada de quem ataca; o jogador é
## perguntado depois da declaração; sem o casus belli de Deus Vult (vem do cb_types quando as condições valem).

signal changed
signal notice(text: String)
signal ask(title: String, text: String, yes: Callable, no: Callable)

var map: MapView
var clock: GameClock
var power: MonarchPower
var economy: Economy
var war: War
var diplomacy: Diplomacy
var religion: Religion
var cbs: CasusBelli
var trust: Trust
var eff_sys: Eu4Effects

var holders := {}                   # religião -> {"tag", "since"}
var _tiers := []                    # [{id, level, from, to, modifier, same_faith, ai}] em ordem de nível
var _groups := {}                   # grupo religioso -> tem defensor
var _count_cache := {}              # religião -> países (refeito por mês)
var _count_at := -1


func setup(m: MapView, c: GameClock, pw: MonarchPower, eco: Economy, w: War, d: Diplomacy, r: Religion, cb: CasusBelli) -> void:
	map = m
	clock = c
	power = pw
	economy = eco
	war = w
	diplomacy = d
	religion = r
	cbs = cb
	for gid in Eu4Data.merged("common/religions"):
		var gv = Eu4Data.merged("common/religions")[gid]
		if gv is Array:
			for kv in gv:
				if kv is Array and str(kv[0]) == "defender_of_faith" and str(kv[1]) == "yes":
					_groups[str(gid)] = true
	var defs := Eu4Data.merged("common/defender_of_faith")
	for id in defs:
		var t := {"id": str(id), "level": 0, "from": 0, "to": 1000000, "modifier": {}, "same_faith": {}, "ai": []}
		for kv in defs[id]:
			match str(kv[0]):
				"level":
					t["level"] = int(kv[1])
				"range_from":
					t["from"] = int(kv[1])
				"range_to":
					t["to"] = int(kv[1])
				"modifier":
					t["modifier"] = WarExhaustion._nums(kv[1])
				"same_faith_modifier":
					t["same_faith"] = WarExhaustion._nums(kv[1])
				"ai_will_do":
					t["ai"] = kv[1]
		_tiers.append(t)
	_tiers.sort_custom(func(a, b): return int(a["level"]) < int(b["level"]))
	clock.month_passed.connect(_on_month)


func enabled() -> bool:
	return not _tiers.is_empty()


## A religião tem Defensor da Fé (o grupo dela tem defender_of_faith = yes).
func has_title(rid: String) -> bool:
	var g := _group_id(rid)
	return g != "" and _groups.has(g)


func _group_id(rid: String) -> String:
	for gid in Eu4Data.merged("common/religions"):
		var gv = Eu4Data.merged("common/religions")[gid]
		if gv is Array:
			for kv in gv:
				if kv is Array and str(kv[0]) == rid and kv[1] is Array:
					return str(gid)
	return ""


func holder(rid: String) -> String:
	return str(holders.get(rid, {}).get("tag", ""))


func is_defender(tag: String) -> bool:
	var rid := religion.state_religion(tag) if religion else ""
	return rid != "" and holder(rid) == tag


## Países (com terras) que seguem a religião.
func followers(rid: String) -> int:
	var now := clock.year * 12 + clock.month
	if _count_at != now:
		_count_at = now
		_count_cache.clear()
		for t in map.countries:
			if map.owns_any(t):
				var r := str(map.countries[t].get("religion", ""))
				_count_cache[r] = int(_count_cache.get(r, 0)) + 1
	return int(_count_cache.get(rid, 0))


## Nível do título pelo número de países da religião (vazio sem dados).
func tier_of(rid: String) -> Dictionary:
	var n := followers(rid)
	for t in _tiers:
		if n >= int(t["from"]) and n < int(t["to"]):
			return t
	return _tiers.back() if not _tiers.is_empty() else {}


## Efeitos: do defensor (modifier do nível) e de todos da religião (same_faith_modifier).
func effects(tag: String) -> Dictionary:
	if not enabled() or religion == null:
		return {}
	var rid := religion.state_religion(tag)
	var h := holder(rid)
	if h == "":
		return {}
	var t := tier_of(rid)
	var out := {}
	if h == tag:
		for k in t.get("modifier", {}):
			out[k] = float(out.get(k, 0.0)) + float(t["modifier"][k])
	for k in t.get("same_faith", {}):
		out[k] = float(out.get(k, 0.0)) + float(t["same_faith"][k])
	return out


func effect(tag: String, key: String) -> float:
	return float(effects(tag).get(key, 0.0))


func cost() -> float:
	return float(Eu4Data.define("NDiplomacy", "DEFENDER_OF_FAITH_COST", 500))


func _female(tag: String) -> bool:
	var m: Dictionary = map.countries.get(tag, {}).get("monarch", {})
	var f = m.get("female", false)
	return f == true or str(f) == "yes"


## Motivo para não poder reivindicar ("" = pode).
func why_not_claim(tag: String) -> String:
	if not enabled() or religion == null:
		return "?"
	var rid := religion.state_religion(tag)
	if not has_title(rid):
		return Loc.s("A sua religião não tem Defensor da Fé.", "Your religion has no Defender of the Faith.")
	var h := holder(rid)
	if h == tag:
		return Loc.s("Já somos o Defensor da Fé.", "We already are the Defender of the Faith.")
	if diplomacy and not diplomacy.overlord(tag).is_empty():
		return Loc.s("Súditos não podem.", "Subjects cannot.")
	if Eu4DiplomacyTab.is_regency(tag):
		return Loc.s("Não com regência.", "Not during a regency.")
	if _female(tag) and rid != "anglican":
		return Loc.s("Não com governante mulher.", "Not with a female ruler.")
	if economy and economy.money(tag) < cost():
		return Loc.clean(Loc.f("DEFENDER_MONEY", {"VALUE": str(int(cost()))}, "Precisamos de %d ducados." % int(cost())))
	if h != "":
		var months := clock.year * 12 + clock.month - int(holders[rid].get("since", 0))
		if months < int(Eu4Data.define("NDiplomacy", "DEFENDER_OF_FAITH_MONTHS", 24)):
			return Loc.clean(Loc.f("CURRENT_DEFENDER", {"COUNTRY": map.country_name(h), "RELIGION": map.religions.get(rid, {}).get("name", rid)},
					"%s é o defensor." % map.country_name(h)))
		if power.prestige and power.prestige.value.get(tag, 0.0) <= power.prestige.value.get(h, 0.0):
			return Loc.clean(Loc.t("CURRENT_DEFENDER_TIP", "O defensor atual tem mais prestígio."))
	return ""


func claim(tag: String) -> bool:
	if why_not_claim(tag) != "":
		return false
	var rid := religion.state_religion(tag)
	var old := holder(rid)
	economy.treasury[tag] = economy.money(tag) - cost()
	holders[rid] = {"tag": tag, "since": clock.year * 12 + clock.month}
	_invalidate_religion(rid, old)
	if tag == power.player:
		notice.emit(Loc.clean(Loc.t("CLAIM_DEFENDER_LOG", "Reivindicamos o título de Defensor da Fé.")))
	elif power.player != "" and religion.state_religion(power.player) == rid:
		notice.emit(Loc.clean(Loc.f("CLAIM_DEFENDER_OTHER_LOG", {"COUNTRY": map.country_name(tag)},
				"%s reivindicou o título de Defensor da Fé." % map.country_name(tag))))
	changed.emit()
	return true


func lose(rid: String) -> void:
	var h := holder(rid)
	if h == "":
		return
	holders.erase(rid)
	_invalidate_religion(rid, h)
	changed.emit()


func _invalidate_religion(rid: String, extra: String) -> void:
	for t in map.countries:
		if str(map.countries[t].get("religion", "")) == rid or t == extra:
			power.invalidate(t)


## Texto da dica (DEFENDER_DESC + nível e efeitos).
func tooltip(tag: String, fmt_mods: Callable) -> String:
	var rid := religion.state_religion(tag)
	var t := tier_of(rid)
	var txt := Loc.clean(Loc.f("DEFENDER_DESC", {"VALUE": str(int(cost())), "MONTHS": str(int(Eu4Data.define("NDiplomacy", "DEFENDER_OF_FAITH_MONTHS", 24)))},
			"O Defensor da Fé custa %d ducados." % int(cost())))
	var h := holder(rid)
	if h != "":
		txt += "\n\n" + Loc.clean(Loc.f("CURRENT_DEFENDER", {"COUNTRY": map.country_name(h), "RELIGION": map.religions.get(rid, {}).get("name", rid)},
				"%s é o defensor." % map.country_name(h)))
	if not t.is_empty():
		var eff := str(fmt_mods.call(t["modifier"])) if fmt_mods.is_valid() else ""
		var nxt := 0
		for x in _tiers:
			if int(x["level"]) == int(t["level"]) + 1:
				nxt = int(x["from"])
		var vars := {"TIER": str(int(t["level"])), "COUNTRIES": str(followers(rid)), "RELIGION": map.religions.get(rid, {}).get("name", rid),
				"NEXT": str(nxt), "EFFECT": eff}
		txt += "\n\n" + Loc.clean(Loc.f("DEFENDER_OF_FAITH_EFFECT" if nxt > 0 else "DEFENDER_OF_FAITH_HIGHEST_EFFECT", vars,
				"Nível %d (%d países)\n%s" % [int(t["level"]), followers(rid), eff])).replace("\\n", "\n")
		if not t["same_faith"].is_empty() and fmt_mods.is_valid():
			txt += "\n" + Loc.clean(Loc.f("DEFENDER_OF_FAITH_SHARED_EFFECT", {"EFFECT": str(fmt_mods.call(t["same_faith"]))},
					"Todos da fé: %s" % str(fmt_mods.call(t["same_faith"])))).replace("\\n", "\n")
	var why := why_not_claim(tag)
	if why != "" and holder(rid) != tag:
		txt += "\n\n" + Loc.clean(Loc.t("CANT_CLAIM_DEFENDER", "Não dá para reivindicar:")) + "\n" + why
	return txt


# ------------------------------------------------------------------ guerra
func _continent(tag: String) -> String:
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	return str(map.provinces[cap].get("continent", "")) if cap >= 0 and cap < map.provinces.size() else ""


## Defensor chamado quando `a` ataca `b` (alvo principal): mesma religião de b, outra de a, mesmo continente.
func called(a: String, b: String) -> String:
	if not enabled() or religion == null:
		return ""
	var rid := religion.state_religion(b)
	var h := holder(rid)
	if h == "" or h == a or h == b or religion.state_religion(a) == rid:
		return ""
	if _continent(h) == "" or _continent(h) != _continent(b):
		return ""
	return h


## A IA defensora atende (não é aliada de quem ataca nem do bloco dele). APROXIMAÇÃO.
func accepts(h: String, a: String) -> bool:
	if h == power.player:
		return false                       # o jogador é perguntado depois da declaração
	return not (a in diplomacy.allies(h)) and diplomacy.top_overlord(a) != diplomacy.top_overlord(h)


## Chamado pelo War.declare depois de criar a guerra.
func on_war_declared(w: Dictionary, a: String, b: String) -> void:
	var h := called(a, b)
	if h == "" or h in w["defenders"] or h in w["attackers"]:
		return
	if h == power.player:
		ask.emit(Loc.t("DEFENDER_OF_FAITH", "Defensor da Fé"),
				Loc.clean(Loc.f("CW_WARNDOF", {"COUNTRY": map.country_name(h), "RELIGION": map.religions.get(religion.state_religion(b), {}).get("name", "")},
				"")) + "\n" + Loc.s("%s atacou %s. Defender?", "%s attacked %s. Defend them?") % [map.country_name(a), map.country_name(b)]
				+ "\n" + Loc.clean(Loc.t("CALL_DEFENDER_OF_FAITH_DECLINE_PENALTY", "Se recusarmos, perdemos o título.")),
				func():
					if war.wars.has(int(w["id"])):
						war.join_war(int(w["id"]), h, false),
				func(): refused(h, b))
	else:
		refused(h, b)


## O defensor recusou: perde o título, confiança e o modificador de recusa.
func refused(h: String, b: String) -> void:
	var rid := religion.state_religion(b)
	if holder(rid) != h:
		return
	lose(rid)
	if trust:
		var loss := float(Eu4Data.define("NDiplomacy", "DEFENDER_OF_FAITH_TRUST_LOSS", -15))
		for t in map.countries:
			if t != h and map.owns_any(t) and str(map.countries[t].get("religion", "")) == rid:
				trust.add(t, h, loss)
	if eff_sys:
		eff_sys.add_timed_modifier(h, "defender_of_faith_refused_cta",
				int(Eu4Data.define("NDiplomacy", "DEFENDER_OF_FAITH_PENALTY_DAYS", 1800)))


## Peace.sign: quem entrega perde o título se o vencedor é de outra religião ("lose a war to infidels").
func on_lost_war(giver: String, receiver: String) -> void:
	if religion == null:
		return
	var rid := religion.state_religion(giver)
	if holder(rid) == giver and religion.state_religion(receiver) != rid:
		lose(rid)


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	if not enabled():
		return
	for rid in holders.keys():                 # mudou de religião ou deixou de existir
		var h := holder(rid)
		if not map.owns_any(h) or religion.state_religion(h) != rid:
			lose(rid)
	clock.each(map.countries.keys(), func(t):
		if t != power.player and map.owns_any(t) and absi(hash(t + "dof")) % 12 + 1 == clock.month:
			_ai(t))


## IA: chance anual = ai_will_do do nível que teria (factor × modifiers que valem).
func _ai(tag: String) -> void:
	if why_not_claim(tag) != "" or economy.money(tag) < 2.0 * cost():
		return
	var t := tier_of(religion.state_religion(tag))
	if t.is_empty():
		return
	var f := 0.0
	for kv in t["ai"]:
		if kv[0] == "factor":
			f = float(kv[1])
	for kv in t["ai"]:
		if kv[0] == "modifier" and kv[1] is Array:
			var mf := 1.0
			var cond := []
			for x in kv[1]:
				if x[0] == "factor":
					mf = float(x[1])
				else:
					cond.append(x)
			if cbs and cbs.check(cond, tag, "") == true:
				f *= mf
	if randf() < f:
		claim(tag)
