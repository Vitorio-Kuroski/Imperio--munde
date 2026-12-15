class_name Unions
extends RefCounted
## Uniões pessoais e integração de súditos (wiki do EU4, Personal union, Diplomacy#Claim throne e Subject nation#Diplomatic
## Annexation; textos MDEATH_*, INTEGRATE_* e ABANDONUNION_* e constantes dos arquivos).
##  - Morte sem herdeiro (`heirless`, chamada pela `Succession`): pretendentes = monarquias cristãs independentes com a mesma
##    dinastia, casamento real ou que reivindicaram o trono; o morto tem de ser monarquia cristã independente, em paz e sem
##    ser o maior de uma união. O melhor pretendente é quem reivindicou o trono, depois o de maior desenvolvimento. O
##    resultado é a dinastia dele no trono, a herança direta (pretendente com o dobro de províncias, até 15 do morto, morto da
##    IA) ou a união pessoal — sorteado (APROXIMAÇÃO: o EU4 usa uma fase do país que não está nos arquivos).
##  - Guerra de sucessão: outro pretendente ou rival do novo suserano pode disputar a união (o jogador é perguntado pelo sinal
##    `ask`); vencendo, toma a união para si na paz (`Peace`).
##  - Troca de governante do maior (`ruler_changed`): a união acaba se a opinião do menor é negativa (wiki), e o ex-suserano ganha o casus belli de restauração; senão, depois de
##    INTEGRATE_UNION_MIN_YEARS anos e em paz, o menor pode ser herdado: estabilidade + 5 × reputação diplomática + 5 no mesmo
##    grupo de cultura − províncias do menor (%).
##  - Reivindicar o trono (`claim`): casamento real, mesma dinastia, alvo sem herdeiro ou com pretensão fraca e menos
##    prestígio; −20 de prestígio, −100 de opinião do alvo e −50 dos outros casados com ele; vale até o alvo ter herdeiro
##    com pretensão melhor, o governante mudar ou o casamento acabar.
##  - Integrar/anexar (`start`): opinião ≥ 190, desejo de liberdade < 50, em paz, há 50 (união) ou 10 (vassalo) anos, ocupa um
##    diplomata; custo = 8 dip por desenvolvimento sem núcleo nosso × (1 − eficiência administrativa) × (1 +
##    diplomatic_annexation_cost); por mês 2 + 1 (religião) + 1 (grupo de cultura) + reputação diplomática.
##  - Abandonar a união (`abandon`): −25 de prestígio, trégua de 5 anos, opinião −200 a 0 conforme o desejo de liberdade.

signal notice(text: String)
signal changed(tag: String)
signal ask(title: String, text: String, yes: Callable)   # pergunta ao jogador (guerra de sucessão)

const CLAIM_OPINION := "claimed_throne_on_us"

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions
var succession: Succession
var war: War
var army: Army
var navy: Navy
var economy: Economy
var prestige: Prestige
var stability: Stability
var liberty: Liberty
var cbs: CasusBelli
var rivals: Rivals
var peace: Peace
var events: Events
var started := {}                   # súdito -> [suserano, AAAAMMDD]
var claims := {}                    # "A>B" -> true: A reivindicou o trono de B
var annexing := {}                  # súdito -> {"over", "paid"}
var _rng := RandomNumberGenerator.new()


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	_rng.seed = 14520624
	var hist := Eu4Data.folder("history/diplomacy")
	var now := _today()
	for f in hist:
		for kv in hist[f]:
			if not (kv[1] is Array and str(kv[0]) in ["union", "vassal", "dependency"]):
				continue
			var s := Discovery._date_num(str(Estates.tget(kv[1], "start_date")))
			var e := Discovery._date_num(str(Estates.tget(kv[1], "end_date")))
			if s >= 0 and s <= now and (e < 0 or e > now):
				var sub := str(Estates.tget(kv[1], "second"))
				var ov := diplomacy.overlord(sub)
				if not ov.is_empty() and str(ov[0]) == str(Estates.tget(kv[1], "first")):
					started[sub] = [ov[0], s]
	clock.month_passed.connect(_on_month)
	diplomacy.released.connect(func(sub: String, kind: String):      # saiu de uma união: governante próprio
		if is_union(kind):
			own_ruler(sub))


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _d(k: String, def: float, block := "NDiplomacy") -> float:
	return float(Eu4Data.define(block, k, def))


func _name(tag: String) -> String:
	return map.country_name(tag)


func _monarch(tag: String) -> Dictionary:
	var m: Variant = map.countries.get(tag, {}).get("monarch")
	return m if m is Dictionary else {}


func _dynasty(tag: String) -> String:
	return str(_monarch(tag).get("dynasty", ""))


func is_union(kind: String) -> bool:
	return Diplomacy.subject_type_id(kind) == "personal_union"


## Monarquia cristã independente: só essas entram em uniões pessoais.
func eligible(tag: String) -> bool:
	return map.owns_any(tag) and str(map.countries[tag].get("government", "")) == "monarchy" \
			and diplomacy.overlord(tag).is_empty() and cbs.check([["religion_group", "christian"]], tag, tag) == true


func leads_union(tag: String) -> bool:
	return diplomacy.subjects(tag).any(func(x): return is_union(str(x[1])))


## Pretendentes ao trono de `tag`, do melhor ao pior.
func candidates(tag: String) -> Array:
	if not eligible(tag) or leads_union(tag) or war.at_war(tag):
		return []
	var dyn := _dynasty(tag)
	var out := []
	for t in map.countries:
		if t == tag:
			continue
		var cl := claims.has(t + ">" + tag)
		if (cl or t in diplomacy.marriages(tag) or (dyn != "" and _dynasty(t) == dyn)) and eligible(t):
			out.append([1 if cl else 0, economy.development(t), t])
	out.sort_custom(func(a, b): return a[0] > b[0] if a[0] != b[0] else (a[1] > b[1] if a[1] != b[1] else a[2] < b[2]))
	return out.map(func(x): return x[2])


# ------------------------------------------------------------------ morte sem herdeiro
## O governante de `tag` morreu sem herdeiro. Devolve "union" ou "inherited" (o trono já está resolvido) ou a dinastia que
## assume ("" = a da casa).
func heirless(tag: String) -> Array:
	var list := candidates(tag)
	if list.is_empty():
		return ["dynasty", _foreign_dynasty(tag)]
	var best: String = list[0]
	var fate := _rng.randi_range(0, 2)
	if fate == 0 and _dynasty(best) != "" and _dynasty(best) != _dynasty(tag):
		return ["dynasty", _dynasty(best)]
	if fate == 1 and tag != power.player:
		var n := map.provinces_of(tag).size()
		if n <= 15 and map.provinces_of(best).size() >= 2 * n:
			_tell([tag, best], Loc.clean(Loc.f("MDEATH_INHERITED", {"COUNTRY1": _name(tag), "COUNTRY2": _name(best)},
					"%s foi herdado por %s" % [_name(tag), _name(best)])))
			absorb(best, tag, 0.0)
			return ["inherited", best]
	unite(best, tag)
	_tell([tag, best], Loc.s("União pessoal: %s agora é governado por %s", "Personal union: %s is now ruled by %s") % [_name(tag), _name(best)])
	_dispute(best, tag, list.slice(1))
	return ["union", best]


## Sem pretendente: a dinastia de um país casado com ele, de mais prestígio e de quem ele gosta (wiki, Placing your dynasty
## on foreign thrones; opinião > 0 é APROXIMAÇÃO de "alta").
func _foreign_dynasty(tag: String) -> String:
	var best := ""
	for t in diplomacy.marriages(tag):
		if _dynasty(t) == "" or prestige.of(t) <= prestige.of(tag) or diplo.opinion(tag, t) <= 0:
			continue
		if best == "" or prestige.of(t) > prestige.of(best):
			best = t
	return _dynasty(best) if best != "" else ""


## `sub` passa a sócio menor de `over` (perde as alianças e os casamentos).
func unite(over: String, sub: String) -> void:
	for t in diplomacy.allies(sub).duplicate():
		diplomacy.remove_relation("alliance", sub, t)
	for t in diplomacy.marriages(sub).duplicate():
		diplomacy.remove_relation("royal_marriage", sub, t)
	if not diplomacy.overlord(sub).is_empty():
		diplomacy.release(sub)
	for x in diplomacy.subjects(sub).duplicate():      # as uniões dele passam para o novo maior; os outros súditos ficam
		if is_union(str(x[1])):
			diplomacy.release(str(x[0]))
			diplomacy.add_subject("union", over, str(x[0]))
			started[str(x[0])] = [over, _today()]
	diplomacy.add_subject("union", over, sub)
	started[sub] = [over, _today()]
	_drop_claims(sub)
	power.invalidate(sub)
	succession._sync(over)
	economy._recount()


## Guerra de sucessão: o mais forte entre os outros pretendentes e os rivais do novo suserano que tenha força para isso.
func _dispute(over: String, sub: String, others: Array) -> void:
	var pool := others.duplicate()
	for t in rivals.enemies_of(over) if rivals else []:
		if not (t in pool) and t in diplomacy.marriages(sub) + rivals.enemies_of(sub) and eligible(t):
			pool.append(t)
	var need := _strength(over) + _strength(sub)
	var best := ""
	for t in pool:
		if war.at_war(t) or war.why_not_declare(t, over) != "" or diplo._distance(t, over) > 400.0:
			continue
		if t == power.player:
			ask.emit(Loc.s("Guerra de sucessão", "Succession war"),
					Loc.s("%s caiu em união pessoal sob %s. Disputar o trono numa guerra de sucessão?",
					"%s has fallen under a personal union with %s. Contest the throne in a succession war?") % [_name(sub), _name(over)],
					succession_war.bind(t, over, sub))
			return
		if _strength(t) >= need and (best == "" or _strength(t) > _strength(best)):
			best = t
	if best != "":
		succession_war(best, over, sub)


func _strength(tag: String) -> float:
	var s := 0.0
	for a in army.armies_of(tag):
		s += army.strength(a)
	return s


func succession_war(who: String, over: String, sub: String) -> void:
	if diplomacy.overlord(sub).is_empty() or str(diplomacy.overlord(sub)[0]) != over:
		return
	var w := war.declare(who, over, "", "take_capital_throne")
	if w.is_empty():
		return
	w["succession"] = sub
	w["name"] = Loc.clean(Loc.f("SUCCESSION_WAR_NAME", {"ORDER": "", "TARGET": _name(sub)}, "Guerra de sucessão: %s" % _name(sub)))
	_tell([who, over, sub], Loc.s("Guerra de sucessão por %s: %s contra %s", "Succession war over %s: %s against %s") % [_name(sub), _name(who), _name(over)])


# ------------------------------------------------------------------ troca de governante do maior
func ruler_changed(tag: String) -> void:
	_drop_claims(tag)
	for x in diplomacy.subjects(tag).duplicate():
		var sub := str(x[0])
		if not is_union(str(x[1])):
			continue
		if breaks(tag, sub):
			break_union(tag, sub)
		elif _rng.randf() * 100.0 < inherit_chance(tag, sub):
			_tell([tag, sub], Loc.clean(Loc.f("MDEATH_INHERITED", {"COUNTRY1": _name(sub), "COUNTRY2": _name(tag)},
					"%s foi herdado por %s" % [_name(sub), _name(tag)])))
			absorb(tag, sub, 0.0)


func breaks(over: String, sub: String) -> bool:
	return diplo.opinion(sub, over) < 0


## A união acaba: o menor ganha um governante próprio e o ex-suserano o casus belli de restauração (restoration_cb).
func break_union(over: String, sub: String, by_choice := false) -> void:
	var cb := str(diplomacy.subject_type("union").get("restoration_cb", "cb_restore_personal_union"))
	diplomacy.release(sub)
	started.erase(sub)
	annexing.erase(sub)
	if not by_choice and cbs.cbs.has(cb):
		cbs.grant(over, sub, cb, roundi(float(cbs.cbs[cb].get("months", 240)) * 365.0 / 12.0))
	power.invalidate(over)
	economy._recount()
	_tell([over, sub], Loc.clean(Loc.f("MDEATH_PU_BREAKS", {"COUNTRY": _name(sub)}, "A união pessoal com %s acabou" % _name(sub))))


func own_ruler(sub: String) -> void:
	if not map.owns_any(sub):
		return
	var c: Dictionary = map.countries[sub]
	c["monarch"] = succession._new_person(sub, 20 + _rng.randi_range(0, 30))
	c["heir"] = {}
	succession.consort.erase(sub)
	succession.reign_start[sub] = _today()
	Eu4DiplomacyTab._regency[sub] = false
	power.invalidate(sub)
	succession._sync(sub)


## Chance (%) de herdar o menor quando o governante do maior muda.
func inherit_chance(over: String, sub: String) -> float:
	if years(sub) < _d("INTEGRATE_UNION_MIN_YEARS", 50.0) or war.at_war(over) or war.at_war(sub):
		return 0.0
	return maxf(0.0, stability.of(over) + 5.0 * power.modifier(over, "diplomatic_reputation")
			+ (5.0 if _same_group(over, sub) else 0.0) - map.provinces_of(sub).size())


func years(sub: String) -> float:
	if not started.has(sub):
		return 0.0
	var s := int(started[sub][1])
	return clock.year - s / 10000 + (clock.month - (s / 100) % 100) / 12.0


func _same_group(a: String, b: String) -> bool:
	var ca := str(map.countries[a].get("primary_culture", ""))
	var cb := str(map.countries[b].get("primary_culture", ""))
	return ca == cb or (map.cultures.has(ca) and map.cultures.has(cb) and map.cultures[ca]["group"] == map.cultures[cb]["group"])


## Linhas "On Monarch Death" da dica do governante (textos do EU4).
func death_text(tag: String) -> String:
	var out := [Loc.t("ON_MONARCH_DEATH", "Na morte do governante") + ":"]
	var ov := diplomacy.overlord(tag)
	if not ov.is_empty() and is_union(str(ov[1])):
		return death_text(str(ov[0]))
	var h: Variant = map.countries[tag].get("heir")
	if h is Dictionary and str(h.get("name", "")) != "":
		out.append(Loc.clean(Loc.f("MDEATH_HEIR_SUCCEEDS", {"HEIR_NAME": str(h["name"])}, "%s assume o trono" % h["name"])))
	else:
		var list := candidates(tag)
		if not list.is_empty():
			out.append(Loc.s("%s pode assumir o trono, herdar o país ou formar uma união pessoal", "%s may place its dynasty on the throne, inherit the country or form a personal union") % _name(list[0]))
			if list.size() > 1:
				out.append(Loc.s("Outros pretendentes: %s", "Other claimants: %s") % ", ".join(list.slice(1, 6).map(_name)))
		else:
			var dyn := _foreign_dynasty(tag)
			out.append(Loc.clean(Loc.f("MDEATH_KNOWN_DYNASTY", {"DYNASTY": dyn}, "Um nobre da casa %s assume o trono" % dyn)) if dyn != "" \
					else Loc.s("Um nobre local assume o trono", "A local noble succeeds to the throne"))
	for x in diplomacy.subjects(tag):
		if is_union(str(x[1])):
			var sub := str(x[0])
			var end := breaks(tag, sub)
			out.append(Loc.clean(Loc.f("MDEATH_PU_BREAKS" if end else "MDEATH_PU_CONTINUES", {"COUNTRY": _name(sub)},
					("A união com %s acaba" if end else "A união com %s continua") % _name(sub))))
			var ch := inherit_chance(tag, sub)
			if not end and ch > 0.0:
				out[-1] += " (%s %d%%)" % [Loc.t("HINT_INHERIT_TITLE", "Herança"), roundi(ch)]
	return "\n".join(out)


# ------------------------------------------------------------------ reivindicar o trono
func why_not_claim(actor: String, target: String) -> String:
	if claims.has(actor + ">" + target):
		return Loc.s("Já reivindicamos este trono", "We already claim this throne")
	if not eligible(actor) or not eligible(target):
		return Loc.s("Só entre monarquias cristãs independentes", "Only between independent Christian monarchies")
	if not (target in diplomacy.marriages(actor)):
		return Loc.s("É preciso um casamento real", "Requires a royal marriage")
	if _dynasty(actor) == "" or _dynasty(actor) != _dynasty(target):
		return Loc.s("É preciso a mesma dinastia no trono", "Requires the same dynasty on the throne")
	if succession.heir_claim(target) >= _d("CLAIM_STRENGTH_WEAK_THRESHOLD", 33.3, "NCountry"):
		return Loc.s("O herdeiro deles tem pretensão forte demais", "Their heir's claim is too strong")
	if prestige.of(actor) <= prestige.of(target):
		return Loc.s("Nosso prestígio precisa ser maior que o deles", "Our prestige must be higher than theirs")
	return ""


func claim(actor: String, target: String) -> void:
	claims[actor + ">" + target] = true
	prestige.add(actor, _d("CLAIM_THRONE_PRESTIGE_PENALTY", -20.0, "NCountry"))
	diplo._add_timed(target, actor, CLAIM_OPINION)
	if diplo.trust:
		diplo.trust.add(target, actor, -float(Eu4Data.define("NDiplomacy", "CLAIM_THRONE_TRUST", 25)))
	for t in diplomacy.marriages(target):
		if t != actor:
			diplo._add_timed(t, actor, "claimed_throne_other_rm")
	_tell([target], Loc.s("%s reivindica o nosso trono", "%s claims our throne") % _name(actor))


func has_claim(a: String, b: String) -> bool:
	return claims.has(a + ">" + b)


func _drop_claims(target: String) -> void:
	for k in claims.keys():
		if str(k).ends_with(">" + target):
			claims.erase(k)


# ------------------------------------------------------------------ integrar e anexar
func _annex_years(over: String, kind: String) -> float:
	if is_union(kind):
		return maxf(0.0, _d("INTEGRATE_UNION_MIN_YEARS", 50.0) + power.modifier(over, "years_to_integrate_personal_union"))
	return _d("INTEGRATE_VASSAL_MIN_YEARS", 10.0)


func why_not_annex(over: String, sub: String) -> String:
	if annexing.has(sub):
		return ""                         # clicar de novo cancela
	var ov := diplomacy.overlord(sub)
	if ov.is_empty() or str(ov[0]) != over:
		return Loc.s("Não é nosso súdito", "Not our subject")
	var kind := str(ov[1])
	var st := diplomacy.subject_type(kind)
	if not (bool(st.get("can_be_annexed", false)) or bool(st.get("can_be_integrated", false))):
		return Loc.s("Este tipo de súdito não pode ser anexado", "This kind of subject cannot be annexed")
	var need := _annex_years(over, kind)
	if years(sub) < need:
		return Loc.clean(Loc.f("INTEGRATEINVALID", {"YEARS": str(roundi(need))}, "Só depois de %d anos de união" % roundi(need))) if is_union(kind) \
				else Loc.s("Só depois de %d anos como súdito", "Only after %d years as a subject") % roundi(need)
	if diplo.opinion(sub, over) < 190:
		return Loc.clean(Loc.t("INTEGRATETOOLOWDESC", "Opinião deles precisa ser pelo menos 190"))
	if is_union(kind) and map.provinces_of(over).size() <= map.provinces_of(sub).size():
		return Loc.s("Precisamos ter mais províncias que eles", "We must own more provinces than they do")
	if diplo.free_diplomats(over) <= 0:
		return Loc.s("Sem diplomata livre", "No free diplomat")
	return _paused(over, sub)


func _paused(over: String, sub: String) -> String:
	if liberty and liberty.of(sub) >= _d("DIPLOANNEX_LIBERTY_THRESHOLD", 50.0):
		return Loc.s("Desejo de liberdade alto demais", "Liberty desire is too high")
	if war.at_war(sub):
		return Loc.s("Está em guerra", "They are at war")
	var cap := int(map.countries[sub].get("capital", -1))
	if cap >= 0 and war.controller_of(cap) != sub:
		return Loc.s("A capital deles está ocupada", "Their capital is occupied")
	return ""


func annex_cost(over: String, sub: String) -> float:
	var per := float(diplomacy.subject_type(str(diplomacy.overlord(sub)[1])).get("annex_cost_per_development", 8.0))
	var dev := 0.0
	for p in map.provinces_of(sub):
		if not (over in p.get("cores", [])):
			dev += float(p["development"]) * (0.5 if p.get("territorial", false) else 1.0)
	return floorf(dev * per * (1.0 - clampf(power.modifier(over, "administrative_efficiency"), 0.0, 0.9))
			* maxf(0.1, 1.0 + power.power_cost(over, "diplomatic_annexation_cost")))


func annex_rate(over: String, sub: String) -> float:
	return 2.0 + (1.0 if map.countries[over].get("religion", "") == map.countries[sub].get("religion", "") else 0.0) \
			+ (1.0 if _same_group(over, sub) else 0.0) + roundf(power.modifier(over, "diplomatic_reputation"))


func toggle_annex(over: String, sub: String) -> void:
	if annexing.has(sub):
		annexing.erase(sub)
	else:
		annexing[sub] = {"over": over, "paid": 0.0}


func annex_text(over: String, sub: String) -> String:
	var out := Loc.s("Custo: %d pontos diplomáticos, %d por mês", "Cost: %d diplomatic power, %d per month") % [roundi(annex_cost(over, sub)), roundi(annex_rate(over, sub))]
	if annexing.has(sub):
		out += "\n" + Loc.s("Pago até agora: %d", "Paid so far: %d") % roundi(annexing[sub]["paid"])
		var why := _paused(over, sub)
		if why != "":
			out += "\n" + Loc.s("Parado: %s", "Paused: %s") % why
	return out


func used_diplomats(tag: String) -> int:
	var n := 0
	for s in annexing:
		if annexing[s]["over"] == tag:
			n += 1
	return n


func _month_annex(sub: String) -> void:
	if not annexing.has(sub):
		return
	var over := str(annexing[sub]["over"])
	var ov := diplomacy.overlord(sub)
	if ov.is_empty() or str(ov[0]) != over or not map.owns_any(sub):
		annexing.erase(sub)
		return
	if is_union(str(ov[1])) and not _same_faith(over, sub):
		annexing.erase(sub)                # INTEGRATE: sem o mesmo grupo religioso a integração é cancelada
		return
	var have := power.points(over, "dip")
	var rate := annex_rate(over, sub)
	var total := annex_cost(over, sub)
	if have > 0 and rate > 0.0 and _paused(over, sub) == "":
		var pay := minf(minf(rate, float(have)), maxf(0.0, total - float(annexing[sub]["paid"])))
		power.state[over]["points"]["dip"] = maxi(0, have - ceili(pay))
		annexing[sub]["paid"] = float(annexing[sub]["paid"]) + pay
		power.notify(over)
	if float(annexing[sub]["paid"]) >= total:
		finish_annex(over, sub, str(ov[1]))


func _same_faith(a: String, b: String) -> bool:
	var ra := str(map.countries[a].get("religion", ""))
	var rb := str(map.countries[b].get("religion", ""))
	return ra == rb or (map.religions.has(ra) and map.religions.has(rb) and map.religions[ra]["group"] == map.religions[rb]["group"])


## Anexação pronta: +5 de prestígio, −30 de opinião dos outros súditos e −25 dos membros do Império, autonomia 60%.
func finish_annex(over: String, sub: String, kind: String) -> void:
	var hit := float(diplomacy.subject_type(kind).get("opinion_on_subject_integration", 30.0)) \
			* maxf(0.0, 1.0 + power.modifier(over, "annexation_relations_impact"))
	var hre: bool = diplomacy.in_hre(sub)
	if events:
		events.on_action("on_integrate" if is_union(kind) else "on_diplomatic_annex", over, -1, sub)
	absorb(over, sub, _d("AUTONOMY_AT_DIPLO_ANNEX", 60.0, "NEconomy"))
	prestige.add(over, _d("ANNEX_OR_INTEGRATE_PRESTIGE", 5.0, "NCountry"))
	for x in diplomacy.subjects(over):
		if str(x[1]) != "march":
			_opinion(str(x[0]), over, "opinion_annex_vassal", -hit)
	if hre:
		for t in map.countries:
			if t != over and map.owns_any(t) and diplomacy.in_hre(t):
				_opinion(t, over, "opinion_annex_part_of_empire", -25.0)
	_tell([over, sub], Loc.s("%s foi integrado a %s", "%s has been integrated into %s") % [_name(sub), _name(over)])


## Soma à opinião temporária de `a` sobre `b` (até −200), some em 20 anos.
func _opinion(a: String, b: String, id: String, v: float) -> void:
	var t: Dictionary = diplo.timed.get_or_add(a + ">" + b, {})
	var old := float(t[id][0]) if t.has(id) else 0.0
	t[id] = [maxf(-200.0, old + v), 240]


## `over` recebe tudo de `sub`: províncias (com núcleo onde ele tinha), exércitos, frotas e súditos. `aut` = autonomia mínima
## nas que não eram núcleo nosso.
func absorb(over: String, sub: String, aut: float) -> void:
	for p in map.provinces_of(sub):
		var pid := int(p["id"])
		var cores: Array = p.get("cores", [sub])
		var had := over in cores
		var full := sub in cores
		war.controller.erase(pid)
		if full:                          # o núcleo vem antes de trocar o dono: sem separatismo
			p["cores"] = cores.filter(func(x): return x != sub)
			if not had:
				p["cores"].append(over)
			p.erase("territorial")
		map.set_owner_of(pid, over)
		p.erase("hidden_autonomy")
		p["local_autonomy"] = 0.0 if had else maxf(aut, float(p.get("local_autonomy", 0.0)) if aut > 0.0 else 0.0)
	for a in army.armies_of(sub):
		a["tag"] = over
	army._dirty = true
	if navy:
		for f in navy.fleets_of(sub):
			f["tag"] = over
	if succession.leaders:
		for l in succession.leaders.of(sub):
			l["tag"] = over
	for x in diplomacy.subjects(sub).duplicate():          # os súditos dele passam para nós
		diplomacy.release(str(x[0]))
		diplomacy.add_subject(str(x[1]), over, str(x[0]))
	peace._annexed(sub, over)
	succession._sync(over)
	started.erase(sub)
	annexing.erase(sub)
	_drop_claims(sub)
	if economy.autonomy:
		economy.autonomy.version += 1
	map.owner_version += 1
	economy._recount()
	power.invalidate(over)
	army.moved.emit()
	changed.emit(over)


# ------------------------------------------------------------------ abandonar a união
func why_not_abandon(over: String, sub: String) -> String:
	var ov := diplomacy.overlord(sub)
	if ov.is_empty() or str(ov[0]) != over or not is_union(str(ov[1])):
		return Loc.s("Não há união pessoal", "No personal union")
	if war.at_war(over):
		return Loc.clean(Loc.t("NOABANDONUNION_ATWAR", "Não se abandona uma união pessoal em guerra"))
	return ""


func abandon(over: String, sub: String) -> void:
	var ld := liberty.of(sub) if liberty else 0.0
	break_union(over, sub, true)
	prestige.add(over, _d("ABANDON_UNION_PRESTIGE", -25.0))
	war.add_truce(over, sub, 5.0)
	_opinion(sub, over, "opinion_annex_vassal", -200.0 * (1.0 - clampf(ld / 100.0, 0.0, 1.0)))


# ------------------------------------------------------------------ mês e IA
func _on_month() -> void:
	for t in map.countries:                 # súditos novos (vassalagem, marcas...): a contagem dos anos começa
		var ov := diplomacy.overlord(t)
		if ov.is_empty():
			started.erase(t)
		elif not started.has(t) or str(started[t][0]) != str(ov[0]):
			started[t] = [ov[0], _today()]
	for k in claims.keys():
		var ab: PackedStringArray = str(k).split(">")
		if not (ab[1] in diplomacy.marriages(ab[0])) or not map.owns_any(ab[0]) or not eligible(ab[1]) \
				or succession.heir_claim(ab[1]) >= _d("CLAIM_STRENGTH_WEAK_THRESHOLD", 33.3, "NCountry"):
			claims.erase(k)
	for s in annexing.keys():
		_month_annex(s)
	for t in map.countries:
		if t != power.player and absi(hash(t + "u")) % 12 == clock.month - 1 and map.owns_any(t):
			_ai(t)


## IA, uma vez por ano: integra o súdito que pode (com pontos de sobra) e reivindica o trono de quem não é aliado, com 20 de
## prestígio a mais e até o dobro do desenvolvimento dela (NAI DIPLOMATIC_ACTION_CLAIM_THRONE_*).
func _ai(t: String) -> void:
	if power.points(t, "dip") >= 100:
		for x in diplomacy.subjects(t):
			if not annexing.has(str(x[0])) and annex_rate(t, str(x[0])) > 0.0 and why_not_annex(t, str(x[0])) == "":
				toggle_annex(t, str(x[0]))
				break
	for m in diplomacy.marriages(t):
		if not (m in diplomacy.allies(t)) and prestige.of(t) - prestige.of(m) >= 20.0 \
				and economy.development(m) <= 2.0 * economy.development(t) and not has_claim(t, m) and why_not_claim(t, m) == "":
			claim(t, m)
			return


func _tell(tags: Array, text: String) -> void:
	if power.player in tags:
		notice.emit(text)
