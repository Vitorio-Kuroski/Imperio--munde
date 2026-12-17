class_name DiploActions
extends RefCounted
## Opiniões entre países e ações diplomáticas do jogador (regras do EU4, aproximadas):
##  - opinion(a, b) = o que `a` acha de `b`: soma dos modificadores do EU4 (common/opinion_modifiers,
##    importados em map.opinion_modifiers): mesma religião (+25) ou religião diferente do mesmo
##    grupo (−20) / de outro grupo (−10), aliança (+50), casamento real (+25), garantido por `b`
##    (+10), mesma dinastia (+15), guerra (−20); mais os que duram e somem com o tempo: relações
##    melhoradas (até +100, caem 3/ano sem diplomata), insultado (−50, sobe 5/ano, 10 anos),
##    quebrou aliança (−50, 1/ano) e quebrou casamento (−75, 3/ano).
##  - Diplomatas = diplomats dos valores básicos do EU4 (2) + efeitos. Melhorar relações ocupa um
##    diplomata até ser chamado de volta: +3 por mês × IMPROVE_RELATION_SPEED × (1 +
##    improve_relation_modifier) na opinião do alvo sobre o país, até o máximo do modificador.
##  - Ações: melhorar relações, propor aliança (opinião ≥ MIN_RELATIONS_TO_ALLY dos dois lados),
##    propor casamento real (dois governos monárquicos), garantir independência, romper aliança,
##    romper casamento e insultar. Aliança e casamento dependem da resposta do outro país
##    (`acceptance`: pontos a favor e contra, aceita se a soma for > 0 — uma aproximação do EU4,
##    com a opinião sobre nós, religião, tamanho relativo, distância e alianças que ele já tem);
##    as outras são unilaterais.
##  - Coalizões (`Coalition`): entrar (com expansão agressiva ≥ 50 contra o alvo, ação form_coalition do
##    EU4) e sair; aliança é impossível entre quem está em coalizão um contra o outro.
##  - A IA ainda não propõe nada nem usa diplomatas.

signal changed(tag: String)

const ACTIONS := ["improve", "alliance", "royal_marriage", "guarantee", "break_alliance", "break_marriage", "insult",
		"declare_war", "white_peace", "join_coalition", "leave_coalition", "build_spy_network", "support_rebels", "fabricate_claim",
		"slander_merchants", "sabotage_recruitment", "sow_discontent", "sabotage_reputation", "corrupt_officials",
		"infiltrate_administration", "steal_maps", "justify_trade_conflict", "agitate_for_liberty",
		"support_independence", "ask_support_independence", "share_maps", "claim_throne", "annex", "abandon_union",
		"grant_free_city", "revoke_free_city", "grant_electorate", "remove_electorate", "imperial_grace",
		"demand_unlawful", "invite_hre", "curry_favors", "prepare_for_war", "favors_for_trust", "favors_for_gold",
		"favors_for_men", "favors_for_sailors", "ask_military_access", "offer_military_access", "revoke_military_access",
		"ask_fleet_basing", "warn", "vassalize", "break_vassal", "toggle_march", "threaten_war", "enforce_peace",
		"send_gift", "give_subsidies", "transfer_trade_power", "embargo", "knowledge_sharing", "sell_province", "sell_ships",
		"take_on_debt", "influence_nation", "force_break_alliance", "excommunicate", "lift_excommunication", "call_crusade"]
const IMPROVE_BASE := 3.0

var liberty: Liberty                 # main.gd define (apoiar a independência)
var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var economy: Economy
var stability: Stability           # main.gd define (romper casamento custa estabilidade)
var succession: Succession         # main.gd define (consorte novo no casamento real)
var legitimacy: Legitimacy         # main.gd define (casar com quem tem menos prestígio/legitimidade custa)
var war: War                       # main.gd define (declarar guerra, paz branca)
var cbs: CasusBelli                # main.gd define (casus belli; sem motivo custa estabilidade)
var coalition: Coalition           # main.gd define (entrar/sair de coalizões, guerra de coalizão)
var rivals: Rivals                 # main.gd define (opinião rival/enemy, sem aliança entre rivais)
var prestige: Prestige             # main.gd define (pedir mapas transfere prestígio)
var espionage: Espionage           # main.gd define (rede de espiões e apoiar rebeldes; os diplomatas são os mesmos)
var hre: HRE                       # main.gd define (ações do imperador)
var trust: Trust                   # main.gd define (confiança)
var favors: Favors                 # main.gd define (favores)
var interests: Interests           # main.gd define (províncias de interesse)
var access: Access                 # main.gd define (acesso, avisos, vassalagem, marca, ameaça, impor a paz)
var econ_diplo: EconDiplo          # main.gd define (presente, subsídios, comércio, embargo, vendas)
var defender: DefenderOfFaith      # main.gd define (opinião defender_of_faith)
var papacy: Papacy                 # main.gd define (excomunhão, cruzada, opinião excommunicated)
var great_powers: GreatPowers      # main.gd define (ações das grandes potências, opinião do hegemon)
var mind: AIMind                   # main.gd define (atitudes, na aceitação de aliança)
var navy: Navy                     # main.gd define (força naval, na aceitação de aliança)
var unions: Unions                  # main.gd define
var mods := {}                     # opinion_modifiers do EU4
var timed := {}                    # "A>B" -> {modificador: [valor, meses restantes ou -1]} (opinião de A sobre B)
var improving := {}                # país -> [alvos com diplomata melhorando relações]
var _rules := {}


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy, eco: Economy) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	economy = eco
	mods = map.opinion_modifiers
	_rules = map.trade_rules
	clock.month_passed.connect(_on_month)


func enabled() -> bool:
	return not mods.is_empty()


func _mod(id: String, key: String, default: float) -> float:
	return float(mods.get(id, {}).get(key, default))


# ------------------------------------------------------------------ opinião
## Modificadores da opinião de `a` sobre `b`: [[id, valor]].
func breakdown(a: String, b: String) -> Array:
	var out := []
	if a == b or not map.countries.has(a) or not map.countries.has(b):
		return out
	var ca: Dictionary = map.countries[a]
	var cb: Dictionary = map.countries[b]
	var ra: String = ca.get("religion", "")
	var rb: String = cb.get("religion", "")
	if ra != "" and ra == rb:
		out.append(["same_religion", _mod("same_religion", "opinion", 25)])
	elif map.religions.has(ra) and map.religions.has(rb):
		if map.religions[ra]["group"] == map.religions[rb]["group"]:
			out.append(["different_religion_same_group", _mod("different_religion_same_group", "opinion", -20)])
		else:
			out.append(["different_religions_group", _mod("different_religions_group", "opinion", -10)])
	var da := str(ca.get("monarch", {}).get("dynasty", ""))
	if da != "" and da == str(cb.get("monarch", {}).get("dynasty", "")):
		out.append(["same_dynasty", _mod("same_dynasty", "opinion", 15)])
	if b in diplomacy.allies(a):
		out.append(["alliance", _mod("alliance", "opinion", 50)])
	if b in diplomacy.marriages(a):
		out.append(["royal_marriage", _mod("royal_marriage", "opinion", 25)])
	if b in diplomacy.guarantors(a):
		out.append(["guaranteed", _mod("guaranteed", "opinion", 10)])
	if diplomacy.enemies(a, b) == true:
		out.append(["at_war", _mod("at_war", "opinion", -20)])
	if rivals:                         # a escolheu b como rival / b escolheu a
		if rivals.is_rival(a, b):
			out.append(["rival", _mod("rival", "opinion", -100)])
		if rivals.is_rival(b, a):
			out.append(["enemy", _mod("enemy", "opinion", -50)])
	if access:                         # acesso militar/bases da frota que `b` nos dá (+10 enquanto dura)
		if access.has_mil(a, b):
			out.append(["opinion_military_access", _mod("opinion_military_access", "opinion", 10)])
		if access.has_fleet(a, b):
			out.append(["opinion_fleet_access", _mod("opinion_fleet_access", "opinion", 10)])
	if defender and a != b and defender.is_defender(b) and power.religion \
			and power.religion.state_religion(a) == power.religion.state_religion(b):     # defender_of_faith (+10)
		out.append(["defender_of_faith", _mod("defender_of_faith", "opinion", 10)])
	if papacy and a != b and papacy.is_excommunicated(b) and papacy.is_catholic(a):   # excommunicated (−50; teocracias −200)
		var theo := str(map.countries.get(a, {}).get("government", "")) == "theocracy"
		var em := "excommunicated_theocracy" if theo else "excommunicated"
		out.append([em, _mod(em, "opinion", -200 if theo else -50)])
	if great_powers and great_powers.is_hegemon(b):       # is_hegemon (−50) de todos menos dos súditos
		var ovh := diplomacy.overlord(a)
		if ovh.is_empty() or str(ovh[0]) != b:
			out.append(["is_hegemon", _mod("is_hegemon", "opinion", -50)])
	if econ_diplo:
		if econ_diplo.embargoes.has(b + ">" + a):
			out.append(["embargo", _mod("embargo", "opinion", -15)])
		var tp := maxf(econ_diplo.transfer_part(a, b), econ_diplo.transfer_part(b, a))
		if tp > 0.0:
			out.append(["transfers_trade_power", _mod("transfers_trade_power", "opinion", 20) * tp])
	if espionage:                      # núcleo (−20) ou reivindicação (−10) nossos em terra deles
		var g := espionage.grudge(a, b)
		if g != "":
			out.append([g, _mod(g, "opinion", -20 if g == "have_core" else -10)])
	for id in timed.get(a + ">" + b, {}):
		var v: float = timed[a + ">" + b][id][0]
		if absf(v) >= 0.5:
			out.append([id, v])
	return out


func opinion(a: String, b: String) -> int:
	var s := 0.0
	for x in breakdown(a, b):
		s += float(x[1])
	return clampi(roundi(s), -200, 200)


static func breakdown_text(items: Array) -> String:
	var lines := []
	for x in items:
		lines.append("%s: %+d" % [Loc.t(str(x[0]), Eu4Importer.pretty_key(str(x[0]))), roundi(float(x[1]))])
	return "\n".join(lines)


func _add_timed(a: String, b: String, id: String) -> void:
	var key := a + ">" + b
	if not timed.has(key):
		timed[key] = {}
	# duração: months ou years do EU4 (0 ou nada = até a opinião voltar a 0)
	var months := int(_mod(id, "months", 0)) + int(_mod(id, "years", 0)) * 12
	timed[key][id] = [_mod(id, "opinion", 0), months if months > 0 else -1]


# ------------------------------------------------------------------ diplomatas
func diplomats(tag: String) -> int:
	return int(_rules.get("base_values", {}).get("diplomats", 2)) + int(power.modifier(tag, "diplomats"))


func free_diplomats(tag: String) -> int:
	return maxi(0, diplomats(tag) - improving.get(tag, []).size() - (espionage.used_diplomats(tag) if espionage else 0)
			- (unions.used_diplomats(tag) if unions else 0) - (favors.used_diplomats(tag) if favors else 0))


## Países com quem há acordos que ocupam relação diplomática (wiki, Diplomacy#Diplomatic relations cap): cada país conta uma vez.
func relations_used(tag: String) -> int:
	var d := {}
	for t in diplomacy.allies(tag) + diplomacy.marriages(tag) + diplomacy.guarantees(tag):
		d[t] = true
	for x in diplomacy.subjects(tag):
		if bool(diplomacy.subject_type(str(x[1])).get("takes_diplo_slot", true)):
			d[str(x[0])] = true
	var ov := diplomacy.overlord(tag)
	if not ov.is_empty():
		d.erase(str(ov[0]))
	return d.size()


func relation_slots(tag: String) -> int:
	return int(_rules.get("base_values", {}).get("diplomatic_upkeep", 4)) + int(power.modifier(tag, "diplomatic_upkeep"))


func is_improving(tag: String, target: String) -> bool:
	return target in improving.get(tag, [])


func improve_rate(tag: String) -> float:
	return IMPROVE_BASE * float(_rules.get("improve_relation_speed", 1)) \
			* maxf(0.0, 1.0 + power.modifier(tag, "improve_relation_modifier"))


# ------------------------------------------------------------------ ações
func _monarchy(tag: String) -> bool:
	return str(map.countries.get(tag, {}).get("government", "")) == "monarchy"


func _distance(a: String, b: String) -> float:
	var pa := int(map.countries.get(a, {}).get("capital", -1))
	var pb := int(map.countries.get(b, {}).get("capital", -1))
	if pa < 0 or pb < 0 or pa >= map.provinces.size() or pb >= map.provinces.size():
		return 0.0
	var ca: Array = map.provinces[pa]["center"]
	var cb: Array = map.provinces[pb]["center"]
	return map.wrap_distance(Vector2(float(ca[0]), float(ca[1])), Vector2(float(cb[0]), float(cb[1])))


## Pontos a favor e contra `target` aceitar a proposta de `actor`: [[motivo, valor]].
func acceptance(action: String, actor: String, target: String) -> Array:
	var out := []
	var op := opinion(target, actor)
	out.append([Loc.s("Opinião sobre nós", "Opinion of us"), roundi(op / 4.0)])
	var ra: String = map.countries[actor].get("religion", "")
	var rt: String = map.countries[target].get("religion", "")
	var same_group: bool = map.religions.has(ra) and map.religions.has(rt) \
			and map.religions[ra]["group"] == map.religions[rt]["group"]
	match action:
		"alliance":
			out.clear()
			out.append_array(_alliance_reasons(actor, target, op))
		"royal_marriage":
			out.append([Loc.s("Relutância básica", "Base reluctance"), -10])
			if ra == rt:
				out.append([Loc.s("Mesma religião", "Same religion"), 10])
			elif not same_group:
				out.append([Loc.s("Religião de outro grupo", "Different religion group"), -1000])
			var n := diplomacy.marriages(target).size()
			if n >= 2:
				out.append([Loc.s("Já tem %d casamentos", "Already has %d marriages") % n, -10 * (n - 1)])
		"white_peace":
			out.clear()
			var w: Dictionary = war.war_between(actor, target) if war else {}
			if not w.is_empty():
				out.append([Loc.s("Aceita se não estiver ganhando", "Accepts unless winning"), 10])
				out.append([Loc.s("Placar da guerra para eles", "Their war score"), -roundi(war.score_for(w, target))])
				if w.get("coalition", false) and target in w["attackers"]:
					out.append([Loc.s("Guerra de coalizão", "Coalition war"), -roundi(float(map.diplomacy_data.get(
							"defines", {}).get("PEACE_COALITION_FACTOR", 30)))])
	return out


## Razões da IA para aceitar aliança (wiki Alliance#Alliance with AI): força do exército de quem propõe (+20 a −30) e da
## frota (+10 a −20, se o alvo tem porto), atitude (amigo/protetor +50, ameaçado +20, neutro −20, hostil −100, rival −1000),
## súdito −1000 (quem propõe ou o alvo), rival em comum +10, casamento real +10, opinião positiva × 0,25, confiança
## (acima de 50 +0,5/ponto, abaixo −2/ponto, ≤ 30 −1000), aliado de um rival −50 (cada lado), reputação diplomática ±5/ponto,
## quem propõe em guerra ofensiva −1000 cada e defensiva −50 cada, outro grupo religioso −20, distância (só neutro)
## −0,2 por unidade acima de 30, ameaçado pelo rival do alvo +20. APROXIMAÇÕES: força = regimentos/navios de quem propõe ÷ os
## do alvo (a escala exata é do motor); distância entre fronteiras = entre capitais em px do mapa ÷ 2.
func _alliance_reasons(actor: String, target: String, op: float) -> Array:
	var out := []
	var army_ref: Army = war.army if war else null
	if army_ref:
		var ra := float(army_ref.regiments(actor))
		var rt := maxf(1.0, float(army_ref.regiments(target)))
		out.append([Loc.s("Força do exército", "Army strength"), clampi(roundi((ra / rt - 1.0) * 20.0), -30, 20)])
	if navy and map.provinces_of(target).any(func(p): return bool(p.get("coastal", false))):
		var na := float(navy.fleets_of(actor).reduce(func(acc, f): return acc + f["ships"].size(), 0))
		var nt := maxf(1.0, float(navy.fleets_of(target).reduce(func(acc, f): return acc + f["ships"].size(), 0)))
		out.append([Loc.s("Força naval", "Navy strength"), clampi(roundi((na / nt - 1.0) * 10.0), -20, 10)])
	if mind:
		var att := str(mind.attitude(target, actor))
		var v: int = {"friendly": 50, "protective": 50, "threatened": 20, "neutral": -20, "hostile": -100, "rivalry": -1000}.get(att, 0)
		if v != 0:
			out.append([Loc.s("Atitude: %s", "Attitude: %s") % att, v])
	if not diplomacy.overlord(actor).is_empty():
		out.append([Loc.s("Quem propõe é súdito", "Proposer is a subject"), -1000])
	if not diplomacy.overlord(target).is_empty():
		out.append([Loc.s("É súdito", "Is a subject"), -1000])
	if rivals:
		var common := rivals.of(actor).filter(func(x): return x in rivals.of(target))
		if not common.is_empty():
			out.append([Loc.s("Rival em comum", "Common rival"), 10])
		for al in diplomacy.allies(target):
			if rivals.is_rival(actor, al):
				out.append([Loc.s("Aliado de um rival nosso", "Allied to our rival"), -50])
				break
		for al in diplomacy.allies(actor):
			if rivals.is_rival(target, al):
				out.append([Loc.s("Somos aliados de um rival dele", "We are allied to their rival"), -50])
				break
	if target in diplomacy.marriages(actor):
		out.append([Loc.s("Casamento real", "Royal marriage"), 10])
	if op > 0.0:
		out.append([Loc.s("Opinião sobre nós", "Opinion of us"), roundi(op * 0.25)])
	if trust:
		var t := trust.of(target, actor)
		if t <= 30.0:
			out.append([Loc.t("DIPLO_TRUST", "Confiança: "), -1000])
		elif t != 50.0:
			out.append([Loc.t("DIPLO_TRUST", "Confiança: "), roundi((t - 50.0) * (0.5 if t > 50.0 else 2.0))])
	var rep := power.modifier(actor, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.s("Reputação diplomática", "Diplomatic reputation"), roundi(rep * 5.0)])
	if war:
		for w in war.wars_of(actor):
			if actor in w["attackers"]:
				out.append([Loc.s("Em guerra ofensiva", "In an offensive war"), -1000])
			else:
				out.append([Loc.s("Em guerra defensiva", "In a defensive war"), -50])
	var r1 := str(map.countries[actor].get("religion", ""))
	var r2 := str(map.countries[target].get("religion", ""))
	if map.religions.has(r1) and map.religions.has(r2) and map.religions[r1]["group"] != map.religions[r2]["group"]:
		out.append([Loc.s("Outro grupo religioso", "Not the same religious group"), -20])
	if mind and str(mind.attitude(target, actor)) == "neutral":
		var dist := _distance(actor, target) / 2.0
		if dist > 30.0:
			out.append([Loc.s("Distância entre as fronteiras", "Distance between borders"), -roundi((dist - 30.0) * 0.2)])
	if interests:                       # mesma província de interesse vital: −10 cada (wiki Diplomatic feedback)
		var sv := interests.shared_vital(actor, target)
		if sv > 0:
			out.append([Loc.s("Interesses vitais em conflito (%d)", "Conflicting vital interests (%d)") % sv, -10 * sv])
	if rivals and mind:
		for rv in rivals.of(target):
			if str(mind.attitude(actor, rv)) == "threatened":
				out.append([Loc.s("Ameaçados pelo rival dele", "Threatened by their rival"), 20])
				break
	return out


func acceptance_score(action: String, actor: String, target: String) -> int:
	var s := 0
	for x in acceptance(action, actor, target):
		s += int(x[1])
	return s


## Ação do jogo -> ação do EU4 (common/diplomatic_actions), cujas condições também valem.
func _annul_text(key: String, a: String, b: String) -> String:
	var d := war.annul_until(a, b)
	return Loc.clean(Loc.f(key, {"DATE": Loc.date(d / 10000, (d / 100) % 100, d % 100)},
			"Tratados anulados até $DATE$."))


const EU4_ACTION := {"improve": "improve_relation", "alliance": "allianceaction", "royal_marriage": "royal_marriage",
		"guarantee": "guaranteeaction", "break_alliance": "break_alliance", "break_marriage": "break_marriage",
		"insult": "insultaction", "declare_war": "declarewar", "white_peace": "requestpeace",
		"join_coalition": "form_coalition", "vassalize": "vassalaction", "enforce_peace": "enforce_peace",
		"threaten_war": "threaten_war"}


## Condições da ação no EU4: cada `condition` cujo `potential` vale e cujo `allow` dá falso bloqueia,
## com a dica do EU4. Condições desconhecidas não bloqueiam.
func eu4_why_not(action: String, actor: String, target: String) -> String:
	if cbs == null:
		return ""
	var a: Dictionary = map.diplomacy_data.get("actions", {}).get(EU4_ACTION.get(action, ""), {})
	for c in a.get("conditions", []):
		var pot: Variant = cbs.check(c["potential"], actor, target) if not c["potential"].is_empty() else true
		if pot != true:
			continue
		if cbs.check(c["allow"], actor, target) == false:
			return Loc.t(c["tooltip"], Loc.s("Não permitido (regra do EU4: %s)", "Not allowed (EU4 rule: %s)") % c["tooltip"]) \
					if c["tooltip"] != "" else Loc.s("Não permitido pelas regras do EU4", "Not allowed by the EU4 rules")
	return ""


## Texto de um insulto do EU4 (common/insults) cuja condição vale, com os nomes no lugar.
func insult_text(actor: String, target: String) -> String:
	var ok := []
	for i in map.diplomacy_data.get("insults", []):
		if cbs == null or i["trigger"].is_empty() or cbs.check(i["trigger"], actor, target) == true:
			ok.append(i["id"])
	if ok.is_empty() or not Loc.active():
		return ""
	var t := Loc.t(ok[randi() % ok.size()], "")
	t = RegEx.create_from_string("(?i)\\[From\\.[^\\]]*\\]").sub(t, map.countries[target]["name"], true)
	t = RegEx.create_from_string("(?i)\\[Root\\.[^\\]]*\\]").sub(t, map.countries[actor]["name"], true)
	return RegEx.create_from_string("\\[[^\\]]*\\]").sub(t, "", true)


## "" se `actor` pode fazer a ação com `target`, senão o motivo.
func why_not(action: String, actor: String, target: String) -> String:
	var own := _why_not(action, actor, target)
	return own if own != "" else eu4_why_not(action, actor, target)


func _why_not(action: String, actor: String, target: String) -> String:
	if actor == target or not map.countries.has(target):
		return "?"
	var allied: bool = target in diplomacy.allies(actor)
	var married: bool = target in diplomacy.marriages(actor)
	match action:
		"improve":
			if is_improving(actor, target):
				return ""                       # chamar o diplomata de volta
			if free_diplomats(actor) <= 0:
				return Loc.s("Sem diplomata livre", "No free diplomat")
			var cur := float(timed.get(target + ">" + actor, {}).get("improved_relation", [0.0])[0])
			if cur >= _mod("improved_relation", "max", 100):
				return Loc.s("Relações já no máximo", "Relations already at maximum")
		"alliance":
			if rivals and rivals.is_rival(actor, target):
				return Loc.t("THEY_ARE_OUR_RIVAL", "Não há aliança com um rival")
			if rivals and rivals.is_rival(target, actor):
				return Loc.t("THEY_RIVAL_US", "Eles nos têm como rival")
			if allied:
				return Loc.s("Já são aliados", "Already allied")
			if war and war.annul_until(actor, target) > 0:
				return _annul_text("ANNUL_TREATIES_CANT_ALLIANCE", actor, target)
			var lim := int(_rules.get("min_relations_to_ally", -25))
			if opinion(target, actor) < lim or opinion(actor, target) < lim:
				return Loc.s("Opinião abaixo de %d", "Opinion below %d") % lim
			if diplomacy.overlord(target).size() > 0:
				return Loc.s("É súdito de outro país", "Is a subject")
			if coalition and (coalition.target_of(target) == actor or coalition.target_of(actor) == target):
				return Loc.s("Coalizão entre vocês", "In a coalition against each other")
		"royal_marriage":
			if married:
				return Loc.s("Já há casamento real", "Already married")
			if not _monarchy(actor) or not _monarchy(target):
				return Loc.s("Só entre monarquias", "Monarchies only")
		"guarantee":
			if target in diplomacy.guarantees(actor):
				return Loc.s("Já garantido", "Already guaranteed")
			if war and war.annul_until(actor, target) > 0:
				return _annul_text("ANNUL_TREATIES_CANT_GUARANTEE", actor, target)
			if diplomacy.overlord(target).size() > 0:
				return Loc.s("É súdito de outro país", "Is a subject")
		"break_alliance":
			if not allied:
				return Loc.s("Não são aliados", "Not allied")
		"break_marriage":
			if not married:
				return Loc.s("Não há casamento real", "Not married")
		"insult":
			if timed.get(target + ">" + actor, {}).has("insulted"):
				return Loc.s("Já foi insultado", "Already insulted")
		"declare_war":
			return war.why_not_declare(actor, target) if war else "?"
		"white_peace":
			if war == null or war.war_between(actor, target).is_empty():
				return Loc.s("Não estão em guerra", "Not at war")
		"join_coalition":
			return coalition.why_not_join(actor, target) if coalition else "?"
		"leave_coalition":
			if coalition == null or coalition.target_of(actor) != target:
				return Loc.s("Não está na coalizão", "Not in the coalition")
		"build_spy_network":
			return espionage.why_not_build(actor, target, free_diplomats(actor)) if espionage else "?"
		"support_independence":
			return liberty.why_not_support(actor, target) if liberty else "?"
		"ask_support_independence":
			return liberty.why_not_ask(actor, target) if liberty else "?"
		"support_rebels":
			return espionage.why_not_support(actor, target) if espionage else "?"
		"fabricate_claim":
			return espionage.why_not_fabricate(actor, target) if espionage else "?"
		"steal_maps":
			return espionage.why_not_steal(actor, target) if espionage else "?"
		"share_maps":
			return why_not_share(actor, target)
		"curry_favors":
			if favors == null:
				return "?"
			if favors.is_currying(actor, target):
				return ""                       # chamar o diplomata de volta
			if free_diplomats(actor) <= 0:
				return Loc.s("Sem diplomata livre", "No free diplomat")
			if war and war.hostile(actor, target):
				return Loc.s("Em guerra", "At war")
		"prepare_for_war":
			return favors.why_not_prepare(actor, target) if favors else "?"
		"ask_military_access":
			return access.why_not_ask_mil(actor, target) if access else "?"
		"offer_military_access":
			return "" if access else "?"
		"revoke_military_access":
			return access.why_not_revoke_mil(actor, target) if access else "?"
		"ask_fleet_basing":
			return access.why_not_ask_fleet(actor, target) if access else "?"
		"warn":
			return access.why_not_warn(actor, target) if access else "?"
		"vassalize":
			return access.why_not_vassalize(actor, target) if access else "?"
		"break_vassal":
			return access.why_not_break_vassal(actor, target) if access else "?"
		"toggle_march":
			return access.why_not_march(actor, target) if access else "?"
		"threaten_war":
			return access.why_not_threaten(actor, target) if access else "?"
		"enforce_peace":
			return access.why_not_enforce(actor, target) if access else "?"
		"send_gift", "give_subsidies", "sell_province", "sell_ships":
			if econ_diplo == null:
				return "?"
			if action == "sell_ships" and (econ_diplo.navy == null or econ_diplo.navy.fleets_of(actor).is_empty()):
				return Loc.s("Sem frota", "No fleet")
		"transfer_trade_power":
			return econ_diplo.why_not_transfer(actor, target) if econ_diplo else "?"
		"embargo":
			return econ_diplo.why_not_embargo(actor, target) if econ_diplo else "?"
		"take_on_debt", "influence_nation", "force_break_alliance":
			return great_powers.why_not_action(action, actor, target) if great_powers else "?"
		"excommunicate":
			return papacy.why_not_excommunicate(actor, target) if papacy else "?"
		"lift_excommunication":
			return "" if papacy and papacy.controller == actor and papacy.is_excommunicated(target) else "?"
		"call_crusade":
			return papacy.why_not_crusade(actor, target) if papacy else "?"
		"knowledge_sharing":
			return econ_diplo.why_not_knowledge(actor, target) if econ_diplo else "?"
		"favors_for_trust", "favors_for_gold", "favors_for_men", "favors_for_sailors":
			return favors.why_not_trade(action.trim_prefix("favors_for_"), actor, target) if favors else "?"
		"claim_throne":
			return unions.why_not_claim(actor, target) if unions else "?"
		"annex":
			return unions.why_not_annex(actor, target) if unions else "?"
		"abandon_union":
			return unions.why_not_abandon(actor, target) if unions else "?"
		"grant_free_city":
			return hre.why_not_free_city(actor, target) if hre else "?"
		"revoke_free_city":
			return "" if hre and actor == hre.diplomacy.emperor and hre.is_free_city(target) else "?"
		"grant_electorate":
			return hre.why_not_grant_elector(actor, target) if hre else "?"
		"remove_electorate":
			return hre.why_not_remove_elector(actor, target) if hre else "?"
		"imperial_grace":
			return hre.why_not_grace(actor, target) if hre else "?"
		"demand_unlawful":
			return hre.why_not_demand(actor, target) if hre else "?"
		"invite_hre":
			return hre.why_not_invite(actor, target) if hre else "?"
		"agitate_for_liberty":
			return espionage.why_not_agitate(actor, target) if espionage else "?"
		"justify_trade_conflict":
			return espionage.why_not_justify(actor, target) if espionage else "?"
		"slander_merchants", "sabotage_recruitment", "sow_discontent", "sabotage_reputation", "corrupt_officials", 				"infiltrate_administration":
			return espionage.why_not_covert(action, actor, target) if espionage else "?"
	return ""


## Declarar guerra pela janela do EU4: com o casus belli escolhido ("" = sem casus belli, −2 de
## estabilidade) e só os aliados marcados.
func declare_war_with(actor: String, target: String, cb: String, called: Array) -> String:
	var why := why_not("declare_war", actor, target)
	if why != "":
		return why
	var co: Array = coalition.members_against(target) if coalition and cb == Coalition.COALITION_CB else []
	var costs := _war_costs(actor, target, cb)
	var w := war.declare(actor, target, cb, cbs.war_goal_of(cb) if cbs and cb != "" else "", co, called)
	var msg := Loc.s("Guerra declarada a %s (%d contra %d países)", "War declared on %s (%d against %d countries)") % [
			map.countries[target]["name"], w.get("attackers", []).size(), w.get("defenders", []).size()]
	if cb != "":
		msg += " — " + CasusBelli.name_of(cb)
	msg += costs
	return msg


## Faz a ação; devolve a mensagem do resultado (aceito/recusado).
func act(action: String, actor: String, target: String) -> String:
	var why := why_not(action, actor, target)
	if why != "":
		return why
	var name: String = map.countries[target]["name"]
	var msg := ""
	match action:
		"improve":
			if is_improving(actor, target):
				improving[actor].erase(target)
				msg = Loc.s("Diplomata chamado de volta", "Diplomat recalled")
			else:
				if not improving.has(actor):
					improving[actor] = []
				improving[actor].append(target)
				msg = Loc.s("Diplomata enviado para melhorar relações com %s", "Diplomat sent to improve relations with %s") % name
		"alliance", "royal_marriage":
			if acceptance_score(action, actor, target) > 0:
				diplomacy.add_relation(action, actor, target)
				if action == "royal_marriage" and legitimacy:
					legitimacy.on_marriage(actor, target)
				if action == "royal_marriage" and succession:
					var ch := float(Eu4Data.define("NCountry", "ROYAL_MARRIAGE_QUEEN_CHANCE", 50))
					succession.maybe_new_consort(actor, ch, target)
					succession.maybe_new_consort(target, ch, actor)
				msg = Loc.s("%s aceitou", "%s accepted") % name
			else:
				msg = Loc.s("%s recusou", "%s declined") % name
		"guarantee":
			diplomacy.add_relation("guarantee", actor, target)
			msg = Loc.s("Independência de %s garantida", "Guaranteed the independence of %s") % name
		"break_alliance":
			diplomacy.remove_relation("alliance", actor, target)
			_add_timed(target, actor, "break_alliance")
			if trust:
				trust.add(target, actor, -5.0)
			msg = Loc.s("Aliança com %s rompida", "Alliance with %s broken") % name
		"break_marriage":
			diplomacy.remove_relation("royal_marriage", actor, target)
			_add_timed(target, actor, "break_marriage")
			if stability:
				stability.on_break_marriage(actor)
			if prestige:          # BREAK_MARRIAGE_PRESTIGE_PENALTY (−10)
				prestige.add(actor, float(Eu4Data.define("NCountry", "BREAK_MARRIAGE_PRESTIGE_PENALTY", -10)))
			msg = Loc.s("Casamento com %s rompido", "Marriage with %s broken") % name
		"insult":
			_add_timed(target, actor, "insulted")
			if trust:
				trust.add(target, actor, -float(Eu4Data.define("NDiplomacy", "INSULT_TRUST", 5)))
			if cbs and cbs.cbs.has("cb_insult"):      # quem foi insultado ganha o casus belli por 12 meses
				cbs.grant(target, actor, "cb_insult", roundi(float(cbs.cbs["cb_insult"].get("months", 12)) * 365.0 / 12.0))
			msg = Loc.s("%s foi insultado", "%s was insulted") % name
			var it := insult_text(actor, target)
			if it != "":
				msg += ": \"" + it + "\""
		"declare_war":
			var cb: String = cbs.best(actor, target) if cbs else ""
			# casus belli de coalizão: todos os membros entram
			var co: Array = coalition.members_against(target) if coalition and cb == Coalition.COALITION_CB else []
			var costs := _war_costs(actor, target, cb)
			var w := war.declare(actor, target, cb, cbs.war_goal_of(cb) if cbs and cb != "" else "", co)
			msg = Loc.s("Guerra declarada a %s (%d contra %d países)", "War declared on %s (%d against %d countries)") % [
					name, w.get("attackers", []).size(), w.get("defenders", []).size()]
			if cb != "":
				msg += " — " + CasusBelli.name_of(cb)
			msg += costs
		"white_peace":
			var w := war.war_between(actor, target)
			if acceptance_score("white_peace", actor, target) > 0:
				war.white_peace(int(w["id"]))
				msg = Loc.s("%s aceitou a paz branca", "%s accepted a white peace") % name
			else:
				msg = Loc.s("%s recusou a paz", "%s refused peace") % name
		"join_coalition":
			coalition.join(actor, target)
			msg = Loc.s("Você entrou na coalizão contra %s", "You joined the coalition against %s") % name
		"leave_coalition":
			coalition.leave(actor, target)
			msg = Loc.s("Você saiu da coalizão contra %s", "You left the coalition against %s") % name
		"ask_support_independence":
			var was2 := liberty.is_supporting(target, actor)
			liberty.toggle_ask(actor, target)
			msg = Loc.t("CANCELASKSUPPORTINDEPENDENCETITLE", "Fim do apoio à independência") + ": " + name if was2 \
					else Loc.t("ASKSUPPORTINDEPENDENCETITLE", "Pedir apoio à independência") + ": " + name
		"support_independence":
			var was := liberty.is_supporting(actor, target)
			liberty.toggle_support(actor, target)
			msg = Loc.t("CANCELOFFERSUPPORTINDEPENDENCETITLE", "Fim do apoio à independência") + ": " + name if was \
					else Loc.t("OFFERSUPPORTINDEPENDENCETITLE", "Apoiar independência") + ": " + name
		"build_spy_network":
			var was := espionage.is_building(actor, target)
			espionage.toggle_build(actor, target)
			msg = Loc.s("Diplomata chamado de volta", "Diplomat recalled") if was \
					else Loc.s("Construindo rede de espiões em %s", "Building a spy network in %s") % name
		"slander_merchants", "sabotage_recruitment", "sow_discontent", "sabotage_reputation", "corrupt_officials", 				"infiltrate_administration":
			espionage.covert(action, actor, target)
			msg = Loc.t(str(Espionage.COVERT[action]["title"]), str(Espionage.COVERT[action]["pt"])) + ": " + name
		"justify_trade_conflict":
			espionage.justify(actor, target)
			msg = Loc.t("JUSTIFY_TRADE_CONFLICTTITLE", "Justificar conflito comercial") + ": " + name
		"agitate_for_liberty":
			espionage.agitate(actor, target)
			msg = Loc.t("AGITATEFORLIBERTYTITLE", "Agitar pela liberdade") + ": " + name
		"steal_maps":
			espionage.steal_maps(actor, target)
			msg = Loc.t("STEALMAPTITLE", "Roubar mapas") + ": " + name
		"share_maps":
			msg = share_maps(actor, target)
		"curry_favors":
			favors.toggle_curry(actor, target)
			msg = Loc.t("CURRYFAVORSTITLE", "Pedir favores") + ": " + name if favors.is_currying(actor, target) \
					else Loc.t("CANCEL_CURRYFAVORSTITLE", "Parar de pedir favores") + ": " + name
		"ask_military_access":
			var had := access.has_mil(actor, target)
			var ok := access.ask_mil(actor, target)
			msg = (Loc.t("CANCELMILACCTITLE", "Cancelar acesso militar") if had else (Loc.s("%s deu acesso militar", "%s granted military access")
					if ok else Loc.s("%s recusou o acesso militar", "%s refused military access")) % name)
		"offer_military_access":
			access.offer_mil(actor, target)
			msg = Loc.t("OFFERMILACCTITLE", "Oferecer acesso militar") + ": " + name
		"revoke_military_access":
			access.revoke_mil(actor, target)
			msg = Loc.t("REVOKEMILACCTITLE", "Revogar acesso militar") + ": " + name
		"ask_fleet_basing":
			var hadf := access.has_fleet(actor, target)
			var okf := access.ask_fleet(actor, target)
			msg = (Loc.t("CANCELNAVALACCTITLE", "Cancelar bases da frota") if hadf else (Loc.s("%s cedeu bases da frota", "%s granted fleet basing rights")
					if okf else Loc.s("%s recusou as bases da frota", "%s refused fleet basing rights")) % name)
		"warn":
			access.warn(actor, target)
			msg = Loc.t("WARNTITLE", "Enviar aviso") + ": " + name
		"vassalize":
			msg = (Loc.s("%s aceitou a vassalagem", "%s accepted vassalization") if access.vassalize(actor, target)
					else Loc.s("%s recusou a vassalagem", "%s refused vassalization")) % name
		"break_vassal":
			access.break_vassal(actor, target)
			msg = Loc.t("BREAKVASSALTITLE", "Romper vassalagem") + ": " + name
		"toggle_march":
			access.toggle_march(actor, target)
			msg = Loc.clean(Loc.f("DESIGNATE_MARCH_LOG", {"MARCH": name}, "%s virou marca." % name)) \
					if str(diplomacy.overlord(target)[1]) == "march" else Loc.t("CANCELMARCHTITLE", "Revogar marca") + ": " + name
		"threaten_war":
			var pid := access.threaten_pick(actor, target)
			var pn: String = str(map.provinces[pid]["name"]) if pid >= 0 else ""
			msg = (Loc.s("%s cedeu %s", "%s ceded %s") if access.threaten(actor, target)
					else Loc.s("%s recusou ceder %s: guerra", "%s refused to cede %s: war")) % [name, pn]
		"take_on_debt":
			var dv := economy.debt(target)
			great_powers.take_on_debt(actor, target)
			msg = Loc.s("Pagamos %d ducados da dívida de %s", "We paid %d ducats of %s's debt") % [roundi(dv), name]
		"influence_nation":
			great_powers.influence(actor, target)
			msg = Loc.t("INFLUENCENATIONTITLE", "Influenciar nação") + ": " + name
		"excommunicate":
			papacy.excommunicate(actor, target)
			msg = Loc.t("EXCOMMUNICATETITLE", "Excomungar") + ": " + name
		"lift_excommunication":
			papacy.lift_excommunication(actor, target)
			msg = Loc.s("Excomunhão revogada", "Excommunication lifted") + ": " + name
		"call_crusade":
			papacy.call_crusade(actor, target)
			msg = Loc.t("CALL_CRUSADETITLE", "Convocar cruzada") + ": " + name
		"force_break_alliance":
			var other := great_powers.break_target(target)
			msg = (Loc.s("%s rompeu a aliança com %s", "%s broke its alliance with %s") if great_powers.force_break(actor, target)
					else Loc.s("%s recusou romper com %s", "%s refused to break with %s")) % [name, map.country_name(other)]
		"embargo":
			econ_diplo.toggle_embargo(actor, target)
			msg = (Loc.t("EMBARGOTITLE", "Embargo") if econ_diplo.embargoes.has(actor + ">" + target) else Loc.t("REVOKEEMBARGOTITLE", "Revogar embargo")) + ": " + name
		"knowledge_sharing":
			econ_diplo.share_knowledge(actor, target)
			msg = Loc.t("KNOWLEDGE_SHARING_TITLE", "Partilha de conhecimento") + ": " + name
		"enforce_peace":
			msg = (Loc.clean(Loc.f("ENFORCEPEACEACCEPT_LOG", {"RECIPIENT": name}, "%s aceitou a paz imposta." % name))
					if access.enforce(actor, target) else Loc.clean(Loc.f("ENFORCEPEACEREJECT_LOG", {"RECIPIENT": name},
					"%s recusou: entramos na guerra." % name)))
		"prepare_for_war":
			favors.prepare(actor, target)
			msg = Loc.t("PREPARE_FOR_WAR", "Preparar para a guerra") + ": " + name
		"favors_for_trust", "favors_for_gold", "favors_for_men", "favors_for_sailors":
			var kind := action.trim_prefix("favors_for_")
			msg = favors.trade_desc(kind, actor, target)
			favors.trade(kind, actor, target)
		"claim_throne":
			unions.claim(actor, target)
			msg = Loc.s("Reivindicamos o trono de %s", "We claimed the throne of %s") % name
		"annex":
			unions.toggle_annex(actor, target)
			msg = (Loc.s("Integração de %s começou", "Integration of %s has begun") if unions.annexing.has(target) \
					else Loc.s("Integração de %s cancelada", "Integration of %s cancelled")) % name
		"abandon_union":
			unions.abandon(actor, target)
			msg = Loc.s("A união com %s foi abandonada", "The union with %s was abandoned") % name
		"grant_free_city":
			var r := hre.grant_free_city(actor, target)
			msg = r if r != "" else Loc.s("%s agora é cidade livre", "%s is now a free city") % name
		"revoke_free_city":
			hre.revoke_free_city(actor, target)
			msg = Loc.s("%s deixou de ser cidade livre", "%s is no longer a free city") % name
		"grant_electorate":
			hre.grant_elector(actor, target)
			msg = Loc.s("%s agora é eleitor", "%s is now an elector") % name
		"remove_electorate":
			hre.remove_elector(actor, target)
			msg = Loc.s("%s perdeu o eleitorado", "%s lost the electorate") % name
		"imperial_grace":
			hre.grace(actor, target)
			msg = Loc.s("Graça imperial concedida a %s", "Imperial grace bestowed on %s") % name
		"demand_unlawful":
			hre.demand(target)
			msg = Loc.s("Exigimos o território ilegal de %s", "We demanded the unlawful territory of %s") % name
		"invite_hre":
			var r2 := hre.invite(actor, target)
			msg = r2 if r2 != "" else Loc.s("%s entrou no Império", "%s joined the Empire") % name
		"support_rebels":
			espionage.support(actor, target)
			msg = Loc.s("Apoiamos os rebeldes em %s", "We supported the rebels in %s") % name
	_changed(actor)
	return msg


func _changed(tag: String) -> void:
	if tag == power.player:
		changed.emit(tag)


func _on_month() -> void:
	# diplomatas melhorando relações
	for actor in improving:
		for target in improving[actor]:
			var key: String = target + ">" + actor
			if not timed.has(key):
				timed[key] = {}
			var cur: Array = timed[key].get("improved_relation", [0.0, -1])
			cur[0] = minf(_mod("improved_relation", "max", 100), float(cur[0]) + improve_rate(actor))
			timed[key]["improved_relation"] = cur
	# o resto volta para 0 com o tempo (yearly_decay) e some quando acaba o prazo (months)
	for key in timed.keys():
		var parts: PackedStringArray = (key as String).split(">")
		for id in timed[key].keys():
			var e: Array = timed[key][id]
			var being_improved: bool = id == "improved_relation" and parts.size() == 2 \
					and is_improving(parts[1], parts[0])
			if not being_improved:
				var dec := _mod(id, "yearly_decay", 0) / 12.0
				e[0] = maxf(0.0, float(e[0]) - dec) if float(e[0]) > 0.0 else minf(0.0, float(e[0]) + dec)
			if int(e[1]) > 0:
				e[1] = int(e[1]) - 1
			if int(e[1]) == 0 or (absf(float(e[0])) < 0.01 and not being_improved):
				timed[key].erase(id)
		if timed[key].is_empty():
			timed.erase(key)
	if improving.has(power.player):
		changed.emit(power.player)


# ------------------------------------------------------------------ pedir mapas
## Request to Share Maps (SHAREMAPTITLE): pede ao outro os mapas da região que ele conhece e nós não, entre
## as em que já conhecemos alguma província (a com mais províncias — APROXIMAÇÃO: o EU4 deixa escolher a
## região vizinha das conhecidas); não com rivais (SHAREMAP_RIVAL/SHAREMAP_ENEMY). Aceito: descobrimos as
## províncias, perdemos SHAREMAP_PRESTIGE_TRANSFER_LOSE (−15) de prestígio e ele ganha
## SHAREMAP_PRESTIGE_TRANSFER_GAIN (10). A IA aceita com opinião ≥ 0 sobre nós (APROXIMAÇÃO).
func share_target(actor: String, target: String) -> Array:
	return espionage.steal_target(actor, target, true) if espionage else []


func why_not_share(actor: String, target: String) -> String:
	if espionage == null or espionage.discovery == null:
		return "?"
	if rivals and rivals.is_rival(actor, target):
		return Loc.t("SHAREMAP_RIVAL", "Não se pede mapas a um rival")
	if rivals and rivals.is_rival(target, actor):
		return Loc.t("SHAREMAP_ENEMY", "Eles nos têm como rival e não compartilham mapas")
	if share_target(actor, target).is_empty():
		return Loc.t("SHAREMAP_NO_REGIONS", "Eles não conhecem regiões que não conheçamos")
	return ""


func share_accepts(actor: String, target: String) -> bool:
	return target == power.player or opinion(target, actor) >= 0


func share_tooltip(actor: String, target: String) -> String:
	var st := share_target(actor, target)
	if st.is_empty():
		return ""
	var rname := Loc.t(str(st[0]), str(map.regions.get(st[0], {}).get("name", st[0])))
	return Loc.clean(Loc.f("SHAREMAP_OFFDESC", {"REGION": rname, "NUM_PROVS": str(st[1].size()),
			"LOSE": str(-roundi(_share_d("SHAREMAP_PRESTIGE_TRANSFER_LOSE", -15.0))),
			"GAIN": str(roundi(_share_d("SHAREMAP_PRESTIGE_TRANSFER_GAIN", 10.0)))},
			"Pediremos os mapas de $REGION$ ($NUM_PROVS$ províncias); perdemos $LOSE$ de prestígio e eles ganham $GAIN$."))


func _share_d(k: String, def: float) -> float:
	return float(Eu4Data.define("NDiplomacy", k, def))


func share_maps(actor: String, target: String) -> String:
	var name := map.country_name(target)
	if not share_accepts(actor, target):
		return Loc.s("%s recusou", "%s declined") % name
	var st := share_target(actor, target)
	for pid in st[1]:
		espionage.discovery.discover(actor, int(pid))
	if prestige:
		prestige.add(actor, _share_d("SHAREMAP_PRESTIGE_TRANSFER_LOSE", -15.0))
		prestige.add(target, _share_d("SHAREMAP_PRESTIGE_TRANSFER_GAIN", 10.0))
	return Loc.t("SHAREMAP_TITLE", "Mapas compartilhados") + ": " + name


## Custos de declarar guerra (wiki do EU4, Warfare): sem casus belli, −2 de estabilidade, +2 de cansaço de guerra
## e +20 de expansão agressiva base (`Coalition.no_cb`); contra quem tem opinião acima de 100 sobre nós, −1 de
## estabilidade e +1 de cansaço (acima de 150, −2 e +2). Chamado antes de a guerra mudar as opiniões.
func _war_costs(actor: String, target: String, cb: String) -> String:
	var st := war_stability(actor, target, cb)
	var t := war_cost_text(actor, target, cb)
	if access:                         # quem nos dá acesso militar: −5 de estabilidade (wiki Diplomacy#Access actions)
		if access.has_mil(actor, target):
			st -= 5
		for k in [actor + ">" + target, target + ">" + actor]:
			access.mil.erase(k)
			access.fleet.erase(k)
		access.version += 1
	if cb == "" and coalition:
		coalition.no_cb(actor, target)
	if st != 0:
		if stability:
			stability.add(actor, st)
		if power.war_exhaustion:
			power.war_exhaustion.add(actor, float(-st))
	return " — " + t if t != "" else ""


## Estabilidade que se perde ao declarar (o cansaço de guerra sobe o mesmo tanto).
func war_stability(actor: String, target: String, cb: String) -> int:
	var op := opinion(target, actor)
	return (CasusBelli.NO_CB_STABILITY if cb == "" else 0) - (2 if op > 150 else (1 if op > 100 else 0))


func war_cost_text(actor: String, target: String, cb: String) -> String:
	var st := war_stability(actor, target, cb)
	if st == 0:
		return ""
	var t := Loc.s("%s: %d de estabilidade, %+d de cansaço de guerra", "%s: %d stability, %+d war exhaustion") % [
			Loc.s("Sem casus belli", "No casus belli") if cb == "" else Loc.s("Boas relações", "Good relations"), st, -st]
	if cb == "":
		t += Loc.s(", expansão agressiva", ", aggressive expansion")
	return t
