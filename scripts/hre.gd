class_name HRE
extends RefCounted
## Sacro Império Romano (wiki Holy Roman Empire (mechanic); constantes NDiplomacy do defines.lua; reformas de
## common/imperial_reforms). Passo 1: autoridade imperial e reformas imperiais; passo 2: eleição (ver lá embaixo).
##  - Membros (príncipes) = países com a capital em província do Império (`Diplomacy.in_hre`); cidades livres = a
##    reforma free_city; eleitores = `elector` do país.
##  - Autoridade imperial (0–100), por mês (`monthly_parts`): +0,1 com paz interna (nenhuma guerra entre membros),
##    + IMPERIAL_CITY_IA (0,005) por cidade livre × (1 + free_city_imperial_authority), + IMPERIAL_AUTHORITY_FROM_PRINCES
##    ÷ HRE_PRINCE_AUTHORITY_THRESHOLD (0,003) por príncipe acima de 25 (− abaixo), HRE_FOREIGN_CONTROL_PENALTY (−0,005)
##    por província do Império de um país de fora (ou de súdito não soberano de um de fora), HRE_HERETIC_PENALTY (−0,01)
##    por príncipe de outra religião da oficial (católica), LACK_OF_ELECTORS_HIT (−0,1) por eleitor a menos que
##    DESIRED_NUM_OF_ELECTORS (7, + max_electors) e por eleitor vassalo, + o modificador imperial_authority do imperador;
##    os ganhos × (1 + imperial_authority_growth_modifier).
##  - Reformas: as de common/imperial_reforms com empire = hre cujo `potential` vale (com o DLC Emperor: as 17 de
##    00_hre_emperor.txt), na ordem de required_reform; mainline primeiro, depois um dos ramos (left_branch =
##    descentralização, right_branch = centralização), que se excluem. Aprovar (`why_not_pass`/`pass_reform`): autoridade ≥
##    IMPERIAL_REFORM_COST (50), metade dos membros a favor, imperador em paz; a autoridade vai a 0 (wiki) e roda o
##    on_effect (`Eu4Effects`, ROOT = imperador).
##  - Apoio de cada príncipe (`support_parts`, tabela da wiki): −0,1 por desenvolvimento (× 0,5 na descentralização),
##    monarquia com monarquia +2, teocracia com teocracia −5, opinião sobre o imperador (+5% da positiva, −50% da
##    negativa), herege −20, pagão −50, súdito do imperador +25, −25% da sobre-extensão do imperador, aliança +5, mesma
##    dinastia +3, mesma cultura principal +5 (comum e centralização), outro grupo −5, cultura não aceita pelo imperador
##    −10 (centralização), +1 por autoridade acima de 50 (IMPERIAL_REFORM_AUTHORITY_ACCEPTANCE), −2 por reforma já
##    aprovada, + a reputação diplomática do imperador. O jogador é contra até marcar o apoio (`player_support`).
##    APROXIMAÇÃO: sem o "imperador fraco" (fórmula com o desenvolvimento) e sem as ligas religiosas.
##  - Efeitos (`modifiers_of`, somados no MonarchPower._sum_mods): emperor (imperador), all (imperador e membros),
##    member (membros), elector (eleitores), emperor_per_prince/elector_per_prince × número de príncipes; `province`
##    nas províncias do Império (`MapView.building_mod`).
##  - IA imperadora aprova a próxima reforma quando pode; no ramo, o de mais apoio.
## APROXIMAÇÃO: a autoridade de 1444 não está nos arquivos (START_AUTHORITY 0 até medir num print).

signal changed

const START_AUTHORITY := 0.0
const OFFICIAL_RELIGION := "catholic"   # até as ligas religiosas (passo 6)

var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War
var diplomacy: Diplomacy
var effects: Eu4Effects            # main.gd define (on_effect)
var authority := START_AUTHORITY
var passed: Array = []             # reformas aprovadas, na ordem
var player_support := {}           # reforma -> true (o jogador a favor)
var ban_allowed := false           # imperial_ban_allowed (on_effect da 1ª reforma)
var reforms := {}                  # id -> árvore
var order: Array = []              # ids na ordem do arquivo
var _members_cache := []
var _members_key := -1


func setup(m: MapView, c: GameClock, pw: MonarchPower, w: War, d: Diplomacy, cb: CasusBelli) -> void:
	map = m
	clock = c
	power = pw
	war = w
	diplomacy = d
	for f in Eu4Data.folder("common/imperial_reforms").values():
		for kv in f:
			if not (kv[1] is Array) or str(_v(kv[1], "empire")) != "hre":
				continue
			var pot := _b(kv[1], "potential")
			if not pot.is_empty() and cb and cb.check(pot, diplomacy.emperor, "") == false:
				continue
			reforms[kv[0]] = kv[1]
			order.append(kv[0])
	clock.month_passed.connect(_on_month)


func enabled() -> bool:
	return not reforms.is_empty() and diplomacy.emperor != ""


static func _v(items: Array, key: String) -> Variant:
	for kv in items:
		if kv[0] == key:
			return kv[1]
	return ""


static func _b(items: Array, key: String) -> Array:
	var v: Variant = _v(items, key)
	return v if v is Array else []


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NDiplomacy", k, def))


# ------------------------------------------------------------------ membros
## Príncipes (países com a capital no Império), em cache até os donos mudarem.
func members() -> Array:
	if _members_key != map.border_version:
		_members_key = map.border_version
		_members_cache = []
		for t in map.countries:
			if map.owns_any(t) and diplomacy.in_hre(t):
				_members_cache.append(t)
	return _members_cache


func is_member(tag: String) -> bool:
	return tag in members()


func is_free_city(tag: String) -> bool:
	return "free_city" in map.countries.get(tag, {}).get("reforms", [])


func electors() -> Array:
	var out := []
	for t in members():
		if diplomacy.is_elector(t):
			out.append(t)
	return out


func free_cities() -> Array:
	return members().filter(func(t): return is_free_city(t))


## Príncipes que contam para os efeitos "por príncipe" (todos os membros menos o imperador).
func princes() -> int:
	return members().filter(func(t): return t != diplomacy.emperor).size()


# ------------------------------------------------------------------ autoridade imperial
func monthly_parts() -> Array:
	var out := []
	var emp := diplomacy.emperor
	if emp == "":
		return out
	var mem := members()
	var peace := true
	for i in mem.size():
		for j in range(i + 1, mem.size()):
			if not war.war_between(mem[i], mem[j]).is_empty():
				peace = false
				break
		if not peace:
			break
	if peace:
		out.append([Loc.s("Paz no Império", "Peace in the Empire"), 0.1])
	var fc := free_cities().size()
	if fc > 0:
		out.append([Loc.s("Cidades livres", "Free cities"), fc * _d("IMPERIAL_CITY_IA", 0.005)
				* (1.0 + power.modifier(emp, "free_city_imperial_authority"))])
	var th := _d("HRE_PRINCE_AUTHORITY_THRESHOLD", 25.0)
	var per := _d("IMPERIAL_AUTHORITY_FROM_PRINCES", 0.075) / maxf(1.0, th)
	out.append([Loc.s("Príncipes (%d)", "Princes (%d)") % mem.size(), (mem.size() - th) * per])
	var foreign := 0
	for p in map.provinces:
		if not p.get("hre", false) or p.get("sea", false):
			continue
		var o := str(p.get("owner", ""))
		if o == "":
			continue
		var top := o
		var ov: Array = diplomacy.overlord(o)
		if not ov.is_empty():
			top = str(ov[0])
		if not is_member(o) or not is_member(top):
			foreign += 1
	if foreign > 0:
		out.append([Loc.s("Províncias do Império em mãos de fora (%d)", "Imperial provinces held by outsiders (%d)") % foreign,
				foreign * _d("HRE_FOREIGN_CONTROL_PENALTY", -0.005)])
	var her := 0
	for t in mem:
		if str(map.countries[t].get("religion", "")) != OFFICIAL_RELIGION:
			her += 1
	if her > 0:
		out.append([Loc.s("Príncipes de outra religião (%d)", "Heretic princes (%d)") % her, her * _d("HRE_HERETIC_PENALTY", -0.01)])
	var want := int(_d("DESIRED_NUM_OF_ELECTORS", 7.0) + power.modifier(emp, "max_electors"))
	var el := electors()
	var lack := maxi(0, want - el.size())
	for t in el:
		if not diplomacy.overlord(t).is_empty():
			lack += 1
	if lack > 0:
		out.append([Loc.s("Eleitores faltando ou vassalos", "Missing or vassal electors"), lack * _d("LACK_OF_ELECTORS_HIT", -0.1)])
	var mod := power.modifier(emp, "imperial_authority")
	if mod != 0.0:
		out.append([Loc.s("Efeitos", "Effects"), mod])
	var grow := power.modifier(emp, "imperial_authority_growth_modifier")
	if grow != 0.0:
		for e in out:
			if float(e[1]) > 0.0:
				e[1] = float(e[1]) * (1.0 + grow)
	return out


func monthly() -> float:
	var s := 0.0
	for e in monthly_parts():
		s += float(e[1])
	return s


func authority_tooltip() -> String:
	var t := Loc.t("IMPERIAL_AUTHORITY", "Autoridade imperial") + ": " + _n(authority) + "\n"
	for e in monthly_parts():
		t += "%s: %s%s\n" % [e[0], "+" if float(e[1]) >= 0.0 else "", ("%.3f" % float(e[1])).replace(".", Loc.dec)]
	return t.strip_edges()


static func _n(v: float) -> String:
	return ("%.2f" % v).replace(".", Loc.dec)


func add_authority(v: float) -> void:
	authority = clampf(authority + v, 0.0, 100.0)


func _on_month() -> void:
	if not enabled():
		return
	_check_emperor()
	add_authority(monthly())
	_update_votes()
	_ai_reform()
	_ai_demand()
	changed.emit()


# ------------------------------------------------------------------ reformas
func branch_of(rid: String) -> String:
	return str(_v(reforms.get(rid, []), "gui_container"))


## Tipo da reforma para o apoio: comum (mainline), descentralização (left_branch), centralização (right_branch).
func kind_of(rid: String) -> String:
	match branch_of(rid):
		"left_branch":
			return "decentralization"
		"right_branch":
			return "centralization"
	return "common"


## Próximas reformas que podem ser votadas (a da linha principal, ou a do ramo escolhido).
func next_reforms() -> Array:
	var out := []
	var chosen := ""
	for r in passed:
		if branch_of(r) in ["left_branch", "right_branch"]:
			chosen = branch_of(r)
	for r in order:
		if r in passed:
			continue
		var req := str(_v(reforms[r], "required_reform"))
		if req != "" and not (req in passed):
			continue
		var br := branch_of(r)
		if chosen != "" and br in ["left_branch", "right_branch"] and br != chosen:
			continue
		out.append(r)
	return out


func support_parts(tag: String, rid: String) -> Array:
	var out := []
	var emp := diplomacy.emperor
	if tag == emp or emp == "":
		return out
	var kind := kind_of(rid)
	var c: Dictionary = map.countries.get(tag, {})
	var e: Dictionary = map.countries.get(emp, {})
	var dev := 0.0
	for p in map.provinces_of(tag):
		dev += float(p["development"])
	out.append([Loc.s("Poder econômico", "Economic power"), -0.1 * dev * (0.5 if kind == "decentralization" else 1.0)])
	var g1 := str(c.get("government", ""))
	var g2 := str(e.get("government", ""))
	if g1 == g2 and g1 == "monarchy":
		out.append([Loc.s("Mesmo tipo de governo", "Same government type"), 2.0])
	elif g1 == g2 and g1 == "theocracy":
		out.append([Loc.s("Mesmo tipo de governo", "Same government type"), -5.0])
	if power.diplo:
		var op := float(power.diplo.opinion(tag, emp))
		out.append([Loc.s("Opinião", "Opinion"), op * (0.05 if op > 0.0 else 0.5)])
	var r1 := str(c.get("religion", ""))
	var r2 := str(e.get("religion", ""))
	if r1 != r2:
		var same_group: bool = map.religions.has(r1) and map.religions.has(r2) and map.religions[r1]["group"] == map.religions[r2]["group"]
		out.append([Loc.s("Herege", "Heretic") if same_group else Loc.s("Pagão", "Heathen"), -20.0 if same_group else -50.0])
	var ov: Array = diplomacy.overlord(tag)
	if not ov.is_empty() and str(ov[0]) == emp:
		out.append([Loc.s("Súdito do imperador", "Subject of the Emperor"), 25.0])
	if power.cores:
		var oe := power.cores.overextension(emp)
		if oe > 0.0:
			out.append([Loc.s("Sobre-extensão do imperador", "Emperor's overextension"), -0.25 * oe])
	if emp in diplomacy.allies(tag):
		out.append([Loc.s("Aliança com o imperador", "Alliance with the Emperor"), 5.0])
	var d1 := str(c.get("monarch", {}).get("dynasty", ""))
	if d1 != "" and d1 == str(e.get("monarch", {}).get("dynasty", "")):
		out.append([Loc.s("Mesma dinastia", "Same dynasty"), 3.0])
	var pc := str(c.get("primary_culture", ""))
	var pe := str(e.get("primary_culture", ""))
	if pc != "" and pc == pe and kind != "decentralization":
		out.append([Loc.s("Mesma cultura", "Same culture"), 5.0])
	elif str(map.cultures.get(pc, {}).get("group", "")) != str(map.cultures.get(pe, {}).get("group", "")):
		out.append([Loc.s("Outro grupo de cultura", "Different culture group"), -5.0])
	if kind == "centralization" and Cultures.penalty(map, emp, pc) != 0:
		out.append([Loc.s("Cultura não aceita pelo imperador", "Culture not accepted by the Emperor"), -10.0])
	var over := authority - _d("IMPERIAL_REFORM_COST", 50.0)
	if over > 0.0:
		out.append([Loc.t("IMPERIAL_AUTHORITY", "Autoridade imperial"), over * _d("IMPERIAL_REFORM_AUTHORITY_ACCEPTANCE", 1.0)])
	if not passed.is_empty():
		out.append([Loc.s("Reformas já aprovadas", "Previous reforms"), -2.0 * passed.size()])
	var rep := power.modifier(emp, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.s("Reputação diplomática", "Diplomatic reputation"), rep])
	return out


func supports(tag: String, rid: String) -> bool:
	if tag == power.player:
		return player_support.get(rid, false)
	var s := 0.0
	for e in support_parts(tag, rid):
		s += float(e[1])
	return s > 0.0


## [a favor, total] dos membros (sem o imperador).
func votes(rid: String) -> Array:
	var yes := 0
	var tot := 0
	for t in members():
		if t == diplomacy.emperor:
			continue
		tot += 1
		if supports(t, rid):
			yes += 1
	return [yes, tot]


func why_not_pass(rid: String) -> String:
	if not (rid in next_reforms()):
		return Loc.s("Ainda não pode ser votada", "Cannot be voted yet")
	var cost := _d("IMPERIAL_REFORM_COST", 50.0)
	if authority < cost:
		return Loc.s("Precisa de %d de autoridade imperial (tem %s)", "Needs %d imperial authority (has %s)") % [int(cost), _n(authority)]
	if war.at_war(diplomacy.emperor):
		return Loc.s("O imperador está em guerra", "The Emperor is at war")
	var v := votes(rid)
	if int(v[0]) * 2 < int(v[1]):
		return Loc.s("Só %d de %d príncipes a favor (precisa da metade)", "Only %d of %d princes in favour (needs half)") % [v[0], v[1]]
	return ""


func pass_reform(rid: String) -> bool:
	if why_not_pass(rid) != "":
		return false
	authority = 0.0                    # wiki: aprovar zera a autoridade
	passed.append(rid)
	var eff := _b(reforms[rid], "on_effect")
	if effects and not eff.is_empty():
		effects.run(eff, diplomacy.emperor, "")
	power.invalidate_all()
	map.owner_version += 1             # efeitos de província
	changed.emit()
	return true


func is_passed(rid: String) -> bool:
	return rid in passed


func _ai_reform() -> void:
	var emp := diplomacy.emperor
	if emp == "" or emp == power.player:
		return
	var best := ""
	var best_yes := -1
	for r in next_reforms():
		if why_not_pass(r) == "" and int(votes(r)[0]) > best_yes:
			best = r
			best_yes = int(votes(r)[0])
	if best != "":
		pass_reform(best)


# ------------------------------------------------------------------ efeitos
## Modificadores que as reformas aprovadas dão ao país (somados no MonarchPower._sum_mods).
func modifiers_of(tag: String) -> Dictionary:
	var out := {}
	if passed.is_empty() or not map.countries.has(tag):
		return out
	var emp := tag == diplomacy.emperor
	var mem := is_member(tag)
	var el := diplomacy.is_elector(tag) and mem
	var np := princes()
	for r in passed:
		var t: Array = reforms.get(r, [])
		if emp:
			_add(out, _b(t, "emperor"), 1.0)
			_add(out, _b(t, "emperor_per_prince"), np)
		if emp or mem:
			_add(out, _b(t, "all"), 1.0)
		if mem and not emp:
			_add(out, _b(t, "member"), 1.0)
		if el:
			_add(out, _b(t, "elector"), 1.0)
			_add(out, _b(t, "elector_per_prince"), np)
	return out


static func _add(out: Dictionary, items: Array, k: float) -> void:
	for kv in items:
		var s := str(kv[1])
		if s.is_valid_float():
			out[kv[0]] = float(out.get(kv[0], 0.0)) + float(s) * k
		elif s == "yes":
			out[kv[0]] = 1.0


var _prov_mods := {}
var _prov_key := -1


## Efeito `province` das reformas aprovadas numa província do Império.
func province_mod(p: Dictionary, key: String) -> float:
	if passed.is_empty() or not p.get("hre", false):
		return 0.0
	if _prov_key != passed.size():
		_prov_key = passed.size()
		_prov_mods = {}
		for r in passed:
			_add(_prov_mods, _b(reforms.get(r, []), "province"), 1.0)
	return float(_prov_mods.get(key, 0.0))


func name_of(rid: String) -> String:
	return Loc.t(rid, rid)


func desc_of(rid: String) -> String:
	return Loc.t(rid + "_desc", "")


# ------------------------------------------------------------------ eleição (passo 2)
## Eleição do imperador (wiki #Electing the Emperor, #AI voting criteria; HRE_VOTE_* do NDiplomacy):
##  - Pode ser eleito (`why_not_eligible`): governante homem, da religião oficial, país independente, monarquia, capital
##    no continente da capital do imperador, sem regência e sem as reformas Revolutionary Empire/States General/
##    Stadhouder; do imperador atual conta o herdeiro (homem).
##  - Cada eleitor vota (`votes_of`), revendo o voto a cada EMPEROR_VOTE_DAYS (60) dias: em si mesmo se pode e outro
##    eleitor vota nele ou tem 200 de desenvolvimento; senão no candidato de maior pontuação (`vote_parts`: opinião,
##    legitimidade − 50, prestígio ÷ 4 (±25), a autoridade para o imperador atual, aliança +30, casamento +10, uma
##    província ou menos de 50 de desenvolvimento −25, membro com 100–200 +25 e com 200+ +50, mesmo grupo de cultura
##    +5, herege −50, suserano do eleitor +50, eleitor vassalo de outro −50, de fora do Império −50, reputação
##    diplomática ×10 (×5 negativa), em guerra −200, inelegível −1000). O jogador eleitor escolhe com `cast_vote`.
##  - Morre o governante do imperador (ou o país some): ganha quem tem mais votos; empate = o imperador anterior se
##    estiver entre eles, senão o de mais prestígio. Reeleito: +10 de autoridade. Com a reforma emperor_erbkaisertum não
##    há mais eleição.
## APROXIMAÇÃO: o candidato do imperador é avaliado pelo governante novo (o herdeiro já subiu quando o sinal chega).

const BAD_REFORMS := ["revolutionary_empire_reform", "revolutionary_empire", "states_general_reform"]
var votes_of := {}                 # eleitor -> candidato
var _vote_day := {}                # eleitor -> AAAAMMDD da última mudança de voto
var player_vote := ""              # voto escolhido pelo jogador eleitor ("" = como a IA)
var succession: Succession         # main.gd define (governantes)
var army: Army                     # main.gd define (força para aceitar exigências)
var cbs: CasusBelli                # main.gd define (casus belli concedidos)


func _female(tag: String) -> bool:
	return bool(map.countries.get(tag, {}).get("monarch", {}).get("female", false))


func why_not_eligible(tag: String) -> String:
	var c: Dictionary = map.countries.get(tag, {})
	if c.is_empty() or not map.owns_any(tag):
		return "?"
	if str(c.get("government", "")) != "monarchy":
		return Loc.s("Não é monarquia", "Not a monarchy")
	if str(c.get("religion", "")) != OFFICIAL_RELIGION:
		return Loc.s("Não é da religião do Império", "Not of the Empire's religion")
	if not diplomacy.overlord(tag).is_empty():
		return Loc.s("Não é independente", "Not independent")
	for r in c.get("reforms", []):
		if str(r) in BAD_REFORMS or str(r).contains("stadhouder"):
			return Loc.s("Reforma de governo impede", "Government reform prevents it")
	if tag == diplomacy.emperor:
		var h: Dictionary = c.get("heir", {})
		if h.is_empty() or bool(h.get("female", false)):
			return Loc.s("O imperador não tem herdeiro homem", "The Emperor has no male heir")
	elif _female(tag):
		return Loc.s("Governante mulher", "Female ruler")
	if Eu4DiplomacyTab._regency.get(tag, Eu4DiplomacyTab.is_regency(tag)):
		return Loc.s("Em regência", "In regency")
	var emp := diplomacy.emperor
	if emp != "" and emp != tag and map.countries.has(emp):
		var ce := int(map.countries[emp].get("capital", -1))
		var cc := int(c.get("capital", -1))
		if ce >= 0 and cc >= 0 and str(map.provinces[ce].get("continent", "")) != str(map.provinces[cc].get("continent", "")):
			return Loc.s("Capital em outro continente", "Capital on another continent")
	return ""


func _dev(tag: String) -> float:
	var d := 0.0
	for p in map.provinces_of(tag):
		d += float(p["development"])
	return d


## Pontuação do candidato `cand` para o eleitor `el`, em parcelas [texto, valor].
func vote_parts(el: String, cand: String) -> Array:
	var out := []
	if why_not_eligible(cand) != "":
		out.append([Loc.s("Inelegível", "Ineligible"), -1000.0])
		return out
	var nd := func(k: String, def: float) -> float: return _d(k, def)
	if power.diplo and el != cand:
		out.append([Loc.s("Opinião", "Opinion"), clampf(float(power.diplo.opinion(el, cand)), -200.0, 200.0)])
	if power.legitimacy and power.legitimacy.value.has(cand):
		out.append([Loc.t("LEGITIMACY", "Legitimidade"), float(power.legitimacy.value[cand]) - 50.0])
	if power.prestige:
		out.append([Loc.t("PRESTIGE", "Prestígio"), clampf(float(power.prestige.value.get(cand, 0.0)) / 4.0, -25.0, 25.0)])
	if cand == diplomacy.emperor:
		out.append([Loc.t("IMPERIAL_AUTHORITY", "Autoridade imperial"), authority])
	if cand in diplomacy.allies(el):
		out.append([Loc.s("Aliança", "Alliance"), nd.call("HRE_VOTE_ALLIANCE", 30.0)])
	if cand in diplomacy.marriages(el):
		out.append([Loc.s("Casamento real", "Royal marriage"), nd.call("HRE_VOTE_ROYAL_MARRIAGE", 10.0)])
	var dev := _dev(cand)
	if map.provinces_of(cand).size() <= 1 or dev < 50.0:
		out.append([Loc.s("País pequeno demais", "Too small nation"), nd.call("HRE_VOTE_TOO_SMALL", -25.0)])
	elif is_member(cand) and dev >= 200.0:
		out.append([Loc.s("País grande no Império", "Large nation in the Empire"), nd.call("HRE_VOTE_VERY_BIG_COUNTRY", 50.0)])
	elif is_member(cand) and dev > 100.0:
		out.append([Loc.s("País grande no Império", "Large nation in the Empire"), nd.call("HRE_VOTE_BIG_COUNTRY", 25.0)])
	var c1 := str(map.countries[el].get("primary_culture", ""))
	var c2 := str(map.countries[cand].get("primary_culture", ""))
	var g1 := str(map.cultures.get(c1, {}).get("group", ""))
	if g1 != "" and g1 == str(map.cultures.get(c2, {}).get("group", "")):
		out.append([Loc.s("Mesmo grupo de cultura", "Same culture group"), nd.call("HRE_VOTE_SAME_CULTURE_GROUP", 5.0)])
	if str(map.countries[cand].get("religion", "")) != str(map.countries[el].get("religion", "")):
		out.append([Loc.s("Herege", "Heretic"), nd.call("HRE_VOTE_HERETIC", -50.0)])
	var ov: Array = diplomacy.overlord(el)
	if not ov.is_empty() and str(ov[0]) == cand:
		out.append([Loc.s("Suserano", "Overlord"), nd.call("HRE_VOTE_OVERLORD", 50.0)])
	elif ov.is_empty():
		for sv in diplomacy.subjects(cand):
			if diplomacy.is_elector(str(sv[0])):
				out.append([Loc.s("Tem eleitor como súdito", "Has an elector as subject"), nd.call("HRE_VOTE_VASSAL_ELECTOR", -50.0)])
	if not is_member(cand):
		out.append([Loc.s("Fora do Império", "Not in the Empire"), nd.call("HRE_VOTE_NON_MEMBER", -50.0)])
	var rep := power.modifier(cand, "diplomatic_reputation")
	if rep != 0.0:
		out.append([Loc.s("Reputação diplomática", "Diplomatic reputation"), rep * (10.0 if rep > 0.0 else 5.0)])
	if not war.war_between(el, cand).is_empty():
		out.append([Loc.s("Em guerra", "At war"), nd.call("HRE_VOTE_ENEMY", -200.0)])
	return out


func vote_score(el: String, cand: String) -> float:
	var s := 0.0
	for e in vote_parts(el, cand):
		s += float(e[1])
	return s


## Candidatos: os países elegíveis com capital no continente do imperador (no Império ou vizinhos dele).
func candidates() -> Array:
	var out := []
	for t in map.countries:
		if map.owns_any(t) and why_not_eligible(t) == "":
			out.append(t)
	return out


func _best_for(el: String, cands: Array) -> String:
	var best := ""
	var bs := -INF
	for c in cands:
		var s := vote_score(el, c)
		if s > bs:
			bs = s
			best = c
	return best


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


## Revê os votos dos eleitores da IA (no máximo a cada EMPEROR_VOTE_DAYS).
func _update_votes(force := false) -> void:
	var cands := candidates()
	var els := electors()
	for e in votes_of.keys():
		if not (e in els):
			votes_of.erase(e)
	var days := int(_d("EMPEROR_VOTE_DAYS", 60.0))
	for el in els:
		if el == power.player and player_vote != "":
			votes_of[el] = player_vote
			continue
		var last := int(_vote_day.get(el, 0))
		if not force and last > 0 and _today() - last < (days / 30) * 100 and votes_of.has(el):
			continue
		var pick := _best_for(el, cands)
		# vota em si se pode e outro eleitor vota nele, ou se tem 200 de desenvolvimento
		if why_not_eligible(el) == "":
			var backed := false
			for o in votes_of:
				if o != el and votes_of[o] == el:
					backed = true
			if backed or _dev(el) >= 200.0:
				pick = el
		if votes_of.get(el, "") != pick:
			_vote_day[el] = _today()
		votes_of[el] = pick


func cast_vote(cand: String) -> void:
	player_vote = cand
	if diplomacy.is_elector(power.player):
		votes_of[power.player] = cand
	changed.emit()


## Votos por candidato: {candidato: n}.
func tally() -> Dictionary:
	var t := {}
	for el in votes_of:
		var c: String = votes_of[el]
		if c != "":
			t[c] = int(t.get(c, 0)) + 1
	return t


func hereditary() -> bool:
	return is_passed("emperor_erbkaisertum") or electors().is_empty()


## Eleição: quem tem mais votos; empate = o imperador atual se estiver entre eles, senão o de mais prestígio.
func elect() -> void:
	var old := diplomacy.emperor
	if hereditary() and old != "" and map.owns_any(old):
		return
	_update_votes(true)
	var t := tally()
	var best := []
	var most := 0
	for c in t:
		if int(t[c]) > most:
			most = int(t[c])
			best = [c]
		elif int(t[c]) == most:
			best.append(c)
	var winner := ""
	if old in best:
		winner = old
	else:
		var bp := -INF
		for c in best:
			var pr := float(power.prestige.value.get(c, 0.0)) if power.prestige else 0.0
			if pr > bp:
				bp = pr
				winner = c
	if winner == "":
		return
	if winner == old:
		if not is_passed("emperor_erbkaisertum"):
			add_authority(10.0)          # wiki: reeleito +10
	else:
		set_emperor(winner)
	notice.emit(Loc.s("%s foi eleito imperador do Sacro Império", "%s was elected Holy Roman Emperor") % map.country_name(winner))


signal notice(text: String)


func set_emperor(tag: String) -> void:
	map.emperor = tag
	diplomacy.emperor = tag
	power.invalidate_all()
	map.owner_version += 1
	changed.emit()


## O governante do imperador morreu (Succession.action on_monarch_death).
func on_ruler_died(tag: String) -> void:
	if tag == diplomacy.emperor and enabled():
		elect()


func _check_emperor() -> void:
	var emp := diplomacy.emperor
	if emp != "" and not map.owns_any(emp):
		elect()


# ------------------------------------------------------------------ defesa do Império (passo 3)
## Chamado do imperador (wiki #Defend the Empire): quando um país de fora declara guerra a um príncipe, um príncipe
## ataca outro sem casus belli, ou alguém ataca uma cidade livre, o imperador é chamado (WARDEC_COBELLI_FOR_HOLY_ROMAN
## _EMPEROR). A IA atende se não for aliada nem do bloco de quem ataca (APROXIMAÇÃO da decisão do motor); o jogador
## imperador é perguntado (sinal `ask`). Atender: answered_call_to_empire (+50) dos príncipes e
## answered_call_to_empire_elector (+100) dos eleitores; recusar: −10 de autoridade e refused_to_defend_empire (−50) do
## atacado. Com a reforma emperor_landfriede os príncipes não declaram guerra entre si (`War.why_not_declare`).
signal ask(title: String, text: String, yes: Callable, no: Callable)


## O imperador é chamado na guerra de `a` contra `b` (cb "" = sem casus belli)?
func emperor_called(a: String, b: String, cb: String) -> bool:
	var emp := diplomacy.emperor
	if not enabled() or emp == "" or emp == a or emp == b or not is_member(b):
		return false
	if is_free_city(b):
		return true
	if not is_member(a):
		return true
	return cb == ""


## A IA imperadora atende (não é aliada de quem ataca nem do bloco dele).
func emperor_accepts(a: String) -> bool:
	var emp := diplomacy.emperor
	if emp == power.player:
		return false                      # o jogador é perguntado depois da declaração
	if a in diplomacy.allies(emp) or diplomacy.top_overlord(a) == diplomacy.top_overlord(emp):
		return false
	return true


## Chamado pelo War.declare depois de criar a guerra.
func on_war_declared(w: Dictionary, a: String, b: String, cb: String) -> void:
	if not emperor_called(a, b, cb):
		return
	var emp := diplomacy.emperor
	if emp in w["defenders"]:
		_answered(b)
		return
	if emp in w["attackers"]:
		return
	if emp == power.player:
		ask.emit(Loc.s("Chamado do Império", "Call to defend the Empire"),
				Loc.s("%s declarou guerra a %s, príncipe do Império. Como imperador, defendê-lo?\n(Recusar: −10 de autoridade imperial)",
				"%s declared war on %s, a prince of the Empire. As Emperor, defend them?\n(Refusing: −10 imperial authority)") % [
				map.country_name(a), map.country_name(b)],
				func(): _join_defense(w, b), func(): _refused(b))
	else:
		_refused(b)


func _join_defense(w: Dictionary, b: String) -> void:
	if not war.wars.has(int(w["id"])):
		return
	war.join_war(int(w["id"]), diplomacy.emperor, false)
	_answered(b)


func _answered(b: String) -> void:
	var emp := diplomacy.emperor
	if power.diplo == null:
		return
	for t in members():
		if t == emp:
			continue
		power.diplo._add_timed(t, emp, "answered_call_to_empire_elector" if diplomacy.is_elector(t) else "answered_call_to_empire")


func _refused(b: String) -> void:
	add_authority(-10.0)
	if power.diplo:
		power.diplo._add_timed(b, diplomacy.emperor, "refused_to_defend_empire")
	changed.emit()


## Ewiger Landfriede: príncipes não declaram guerra entre si (o imperador de fora do Império não é afetado).
func why_not_war(a: String, b: String) -> String:
	if is_passed("emperor_landfriede") and is_member(a) and is_member(b):
		return Loc.s("Paz eterna no Império (Ewiger Landfriede)", "Eternal peace in the Empire (Ewiger Landfriede)")
	return ""


## Príncipe anexado por um país de fora: −10 de autoridade e o casus belli de libertação (cb_hre_attacked, 60 meses).
func on_annexed(victim: String, by: String) -> void:
	if not enabled() or by == "" or not (victim in _members_cache) or is_member(by):
		return
	add_authority(-10.0)
	if cbs:
		cbs.grant(diplomacy.emperor, by, "cb_hre_attacked", 60 * 30)
	changed.emit()


# ------------------------------------------------------------------ território ilegal
## Províncias do Império de um país cristão sem núcleo nelas (wiki #Unlawful territory).
func unlawful(tag: String) -> Array:
	var out := []
	var rel := str(map.countries.get(tag, {}).get("religion", ""))
	if str(map.religions.get(rel, {}).get("group", "")) != str(map.religions.get(OFFICIAL_RELIGION, {}).get("group", "")):
		return out
	for p in map.provinces_of(tag):
		if p.get("hre", false) and p.has("cores") and not (tag in p["cores"]):
			out.append(int(p["id"]))
	return out


## Príncipe com núcleo na província que a receberia de volta ("" = nenhum).
func rightful(pid: int) -> String:
	for t in map.provinces[pid].get("cores", []):
		if t != str(map.provinces[pid].get("owner", "")) and map.owns_any(str(t)) and is_member(str(t)):
			return str(t)
	return ""


func demandable(tag: String) -> Array:
	return unlawful(tag).filter(func(pid): return rightful(pid) != "")


func why_not_demand(emp: String, target: String) -> String:
	if emp != diplomacy.emperor:
		return Loc.s("Só o imperador", "Emperor only")
	if demandable(target).is_empty():
		return Loc.s("Não tem território ilegal para devolver", "Holds no unlawful territory to return")
	if not war.war_between(emp, target).is_empty():
		return Loc.s("Em guerra", "At war")
	return ""


## O alvo da IA aceita devolver se o bloco dele tem menos regimentos que o do imperador (APROXIMAÇÃO).
func _accepts_demand(target: String) -> bool:
	var s := war.sides(diplomacy.emperor, target)
	var mine := 0
	var theirs := 0
	for t in s[0]:
		mine += army.regiments(t) if army else 0
	for t in s[1]:
		theirs += army.regiments(t) if army else 0
	return theirs < mine


## Exigir o território ilegal: aceito, as províncias voltam ao príncipe com núcleo (opinion_forced_return_territory
## −100 do alvo, hre_province_restored +20 de quem recebe); recusado, −1 de autoridade, opinion_unlawful_territory (−25)
## de todos os príncipes com o alvo, o modificador unlawful_territory por 10 anos nas províncias e o casus belli de
## libertação (cb_hre_attacked, 60 meses).
func demand(target: String) -> void:
	if why_not_demand(diplomacy.emperor, target) != "":
		return
	if target == power.player:
		ask.emit(Loc.s("Território ilegal", "Unlawful territory"),
				Loc.s("O imperador exige que devolvamos %d província(s) do Império. Devolver?",
				"The Emperor demands that we return %d Imperial province(s). Return them?") % demandable(target).size(),
				func(): _return_territory(target), func(): _refuse_demand(target))
	elif _accepts_demand(target):
		_return_territory(target)
	else:
		_refuse_demand(target)


func _return_territory(target: String) -> void:
	for pid in demandable(target):
		var to := rightful(pid)
		map.set_owner_of(pid, to)
		if power.diplo:
			power.diplo._add_timed(to, diplomacy.emperor, "hre_province_restored")
	if power.diplo:
		power.diplo._add_timed(target, diplomacy.emperor, "opinion_forced_return_territory")
	notice.emit(Loc.s("%s devolveu o território ilegal do Império", "%s returned the unlawful Imperial territory") % map.country_name(target))
	changed.emit()


func _refuse_demand(target: String) -> void:
	add_authority(-1.0)
	var lst := demandable(target)
	if power.diplo:
		for t in members():
			if t != target:
				for _i in lst.size():
					power.diplo._add_timed(t, target, "opinion_unlawful_territory")
	if effects:
		for pid in lst:
			effects.run_province([["add_province_modifier", [["name", "unlawful_territory"], ["duration", "3650"]]]], pid, target)
	if cbs:
		cbs.grant(diplomacy.emperor, target, "cb_hre_attacked", 60 * 30)
	notice.emit(Loc.s("%s recusou devolver o território ilegal do Império", "%s refused to return the unlawful Imperial territory") % map.country_name(target))
	changed.emit()


## IA imperadora (uma vez por ano, em janeiro): exige do alvo de maior desejo (DEMAND_UNLAWFUL_TERRITORY_*: base 100,
## súdito −100, aliado −80, rival +100, − opinião do imperador sobre ele), se o desejo passar de 0 (APROXIMAÇÃO do limite).
func _ai_demand() -> void:
	var emp := diplomacy.emperor
	if emp == "" or emp == power.player or clock.month != 1:
		return
	var best := ""
	var bd := 0.0
	for t in map.countries:
		if t == emp or not map.owns_any(t) or why_not_demand(emp, t) != "":
			continue
		var d := _d("DEMAND_UNLAWFUL_TERRITORY_BASE_DESIRE", 100.0)
		if diplomacy.top_overlord(t) == emp:
			d += _d("DEMAND_UNLAWFUL_TERRITORY_DEPENDENCY_DESIRE", -100.0)
		if t in diplomacy.allies(emp):
			d += _d("DEMAND_UNLAWFUL_TERRITORY_ALLIANCE_DESIRE", -80.0)
		if power.diplo and power.diplo.rivals and power.diplo.rivals.is_rival(emp, t):
			d += _d("DEMAND_UNLAWFUL_TERRITORY_RIVALRY_DESIRE", 100.0)
		if power.diplo:
			d += float(power.diplo.opinion(emp, t)) * _d("DEMAND_UNLAWFUL_TERRITORY_DESIRE_OPINION_MODIFIER", -1.0)
		if d > bd:
			bd = d
			best = t
	if best != "":
		demand(best)
