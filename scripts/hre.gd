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
		out.append([Loc.s("Paz no Império", "Peace in the Empire"), 0.1, "PEACE_IN_EMPIRE", {}])
	var fc := free_cities().size()
	if fc > 0:
		out.append([Loc.s("Cidades livres", "Free cities"), fc * _d("IMPERIAL_CITY_IA", 0.005)
				* (1.0 + power.modifier(emp, "free_city_imperial_authority")), "FREE_CITIES_IA", {"NUM": str(fc)}])
	var th := _d("HRE_PRINCE_AUTHORITY_THRESHOLD", 25.0)
	var per := _d("IMPERIAL_AUTHORITY_FROM_PRINCES", 0.075) / maxf(1.0, th)
	out.append([Loc.s("Príncipes (%d)", "Princes (%d)") % mem.size(), (mem.size() - th) * per, "HRE_NUM_PRINCES_IMPACT",
			{"CURR": str(mem.size()), "NEED": str(int(th))}])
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
				foreign * _d("HRE_FOREIGN_CONTROL_PENALTY", -0.005), "HRE_FOREIGN_CONTROL_IMPACT", {"NUM": str(foreign)}])
	var her := 0
	for t in mem:
		if str(map.countries[t].get("religion", "")) != religion:
			her += 1
	if her > 0:
		out.append([Loc.s("Príncipes de outra religião (%d)", "Heretic princes (%d)") % her,
				her * _d("HRE_HERETIC_PENALTY", -0.01) * (0.5 if treaty else 1.0),
				"HRE_HERETIC_IMPACT", {"NUM": str(her)}])
	var want := int(_d("DESIRED_NUM_OF_ELECTORS", 7.0) + power.modifier(emp, "max_electors"))
	var el := electors()
	var lack := maxi(0, want - el.size())
	if lack > 0:
		out.append([Loc.s("Eleitores faltando", "Missing electors"), lack * _d("LACK_OF_ELECTORS_HIT", -0.1), "LACK_OF_ELECTORS",
				{"CURR": str(el.size()), "NEED": str(want)}])
	var vas := 0
	for t in el:
		if not diplomacy.overlord(t).is_empty():
			vas += 1
	if vas > 0:
		out.append([Loc.s("Eleitores vassalos", "Vassal electors"), vas * _d("LACK_OF_ELECTORS_HIT", -0.1), "VASSALIZED_ELECTORS",
				{"CURR": str(vas)}])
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


## Dica da mudança mensal como a do EU4 (IA_CHANGE_TOTAL e um parágrafo por parcela: PEACE_IN_EMPIRE, FREE_CITIES_IA...).
func authority_tooltip() -> String:
	var mo := monthly()
	var t := Loc.rich("IA_CHANGE_TOTAL", {"VAL": _signed(mo)}, "A autoridade imperial muda %s por mês." % _signed(mo)) + "\n--------------"
	for e in monthly_parts():
		var vars: Dictionary = (e[3] as Dictionary).duplicate() if e.size() > 3 else {}
		var key: String = e[2] if e.size() > 2 else ""
		# PEACE_IN_EMPIRE já traz "§G+$VAL$§!": o valor vai sem sinal e sem cor
		vars["VAL"] = ("%.2f" % float(e[1])).replace(".", Loc.dec) if key == "PEACE_IN_EMPIRE" else _signed(float(e[1]))
		var line := Loc.rich(key, vars, "") if key != "" else ""
		if line == "":
			line = "%s: %s" % [e[0], _signed(float(e[1]))]
		t += "\n" + line + "\n"
	return t.strip_edges()


## Descrição da autoridade imperial (HRE_INFLUENCE_DESC, _GAIN, _LOSS), a dica do ícone e do rótulo.
func authority_desc() -> String:
	return Loc.rich("HRE_INFLUENCE_DESC", {}, "A autoridade imperial é o controle do imperador sobre os príncipes.") \
			+ "\n--------------\n" + Loc.rich("HRE_INFLUENCE_GAIN", {}, "") + "\n\n" + Loc.rich("HRE_INFLUENCE_LOSS", {}, "")


static func _signed(v: float) -> String:
	var s := ("%+.2f" % v).replace(".", Loc.dec)
	return ("§G" if v >= 0.0 else "§R") + s + "§!"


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
	_check_free_cities()
	_ai_princes()
	_ai_leagues()
	_incident_month()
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
	if (not treaty and str(c.get("religion", "")) != religion) or (treaty and not _christian(tag)):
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


# ------------------------------------------------------------------ príncipes (passo 4)
## Cidades livres (wiki #Free Imperial Cities; NCountry MIN_DEV_FOR_FREE_CITY, MAX_PROVINCES_FOR_FREE_CITY; NDiplomacy
## MAX_FREE_CITIES + max_free_cities do imperador): conceder (GRANTFREECITYTITLE) a um príncipe independente com 1
## província de 10+ de desenvolvimento, que não é eleitor, em paz; aceita pela tabela da wiki (`free_city_acceptance`:
## opinião, reputação ×3, ameaçado +20, amigo/aliado +10, monarquia −50, teocracia −100, república mercante/hostil/
## súdito/eleitor −1000) > 0 (APROXIMAÇÃO do limite); vira república com a reforma free_city (rompe casamentos), grant_freecity
## (+25). Revogar (REMOVE_FREECITY_TITLE): −5 de autoridade, removed_our_freecity (−100), vira oligarchy_reform. Perde o
## posto com 2 províncias ou fora do Império (`_check_free_cities`). IA imperadora completa até o máximo.
func max_free_cities() -> int:
	return int(_d("MAX_FREE_CITIES", 12.0) + power.modifier(diplomacy.emperor, "max_free_cities"))


func _nc(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


func why_not_free_city(emp: String, t: String) -> String:
	if emp != diplomacy.emperor:
		return Loc.s("Só o imperador", "Emperor only")
	if not is_member(t) or t == emp:
		return Loc.s("Não é príncipe do Império", "Not a prince of the Empire")
	if is_free_city(t):
		return Loc.s("Já é cidade livre", "Already a free city")
	if diplomacy.is_elector(t):
		return Loc.s("Eleitores não podem ser cidades livres", "Electors cannot be free cities")
	if not diplomacy.overlord(t).is_empty():
		return Loc.s("É súdito de outro país", "Is a subject of another country")
	var ps := map.provinces_of(t)
	if ps.size() > int(_nc("MAX_PROVINCES_FOR_FREE_CITY", 1.0)):
		return Loc.s("Tem mais de uma província", "Has more than one province")
	if ps.is_empty() or float(ps[0]["development"]) < _nc("MIN_DEV_FOR_FREE_CITY", 10.0):
		return Loc.s("Precisa de %d de desenvolvimento", "Needs %d development") % int(_nc("MIN_DEV_FOR_FREE_CITY", 10.0))
	if war.at_war(t):
		return Loc.s("Está em guerra", "Is at war")
	if free_cities().size() >= max_free_cities():
		return Loc.s("Já há %d cidades livres", "There are already %d free cities") % max_free_cities()
	return ""


func free_city_acceptance(emp: String, t: String) -> float:
	var s := 0.0
	var c: Dictionary = map.countries[t]
	if power.diplo:
		s += float(power.diplo.opinion(t, emp))
	s += 3.0 * floorf(power.modifier(t, "diplomatic_reputation"))
	if power.mind:
		var att := str(power.mind.attitude(t, emp))
		if att == "threatened":
			s += 20.0
		elif att in ["friendly", "loyal"]:
			s += 10.0
		elif att in ["hostile", "outraged"]:
			s -= 1000.0
	if emp in diplomacy.allies(t):
		s += 10.0
	match str(c.get("government", "")):
		"monarchy":
			s -= 50.0
		"theocracy":
			s -= 100.0
	if "merchants_reform" in c.get("reforms", []):
		s -= 1000.0
	return s


func grant_free_city(emp: String, t: String) -> String:
	var why := why_not_free_city(emp, t)
	if why != "":
		return why
	if t != power.player and free_city_acceptance(emp, t) <= 0.0:
		return Loc.s("%s recusou", "%s declined") % map.country_name(t)
	var c: Dictionary = map.countries[t]
	c["government"] = "republic"
	c["reforms"] = ["free_city"]
	for m in diplomacy.marriages(t).duplicate():
		diplomacy.remove_relation("royal_marriage", t, m)
	if power.diplo:
		power.diplo._add_timed(t, emp, "grant_freecity")
	power.invalidate_all()
	changed.emit()
	return ""


func revoke_free_city(emp: String, t: String) -> String:
	if emp != diplomacy.emperor or not is_free_city(t):
		return "?"
	add_authority(-5.0)
	_lose_free_city(t)
	if power.diplo:
		power.diplo._add_timed(t, emp, "removed_our_freecity")
	changed.emit()
	return ""


func _lose_free_city(t: String) -> void:
	var c: Dictionary = map.countries[t]
	c["reforms"] = ["oligarchy_reform"]
	power.invalidate_all()


func _check_free_cities() -> void:
	for t in map.countries:
		if is_free_city(t) and map.owns_any(t) and (not is_member(t) or map.provinces_of(t).size() > int(_nc("MAX_PROVINCES_FOR_FREE_CITY", 1.0))):
			_lose_free_city(t)


## Eleitorado (wiki #Grant Electorate / #Remove Electorate): conceder com menos eleitores que o máximo a um príncipe
## independente da religião oficial, que não é cidade livre (grant_electorate +50, GRANT_ELECTORATE_INFLUENCE);
## tirar de um eleitor herege, com ao menos MIN_NUM_ELECTORS_FOR_REMOVE_ELECTORATE: −REMOVE_ELECTORATE_INFLUENCE_COST
## (10) de autoridade, removed_our_electorate (−200) e removed_electorate_same/other_religion dos outros eleitores.
func max_electors() -> int:
	return int(_d("DESIRED_NUM_OF_ELECTORS", 7.0) + power.modifier(diplomacy.emperor, "max_electors"))


func why_not_grant_elector(emp: String, t: String) -> String:
	if emp != diplomacy.emperor:
		return Loc.s("Só o imperador", "Emperor only")
	if not is_member(t) or t == emp:
		return Loc.s("Não é príncipe do Império", "Not a prince of the Empire")
	if diplomacy.is_elector(t):
		return Loc.s("Já é eleitor", "Already an elector")
	if electors().size() >= max_electors():
		return Loc.s("Já há %d eleitores", "There are already %d electors") % max_electors()
	if is_free_city(t):
		return Loc.s("Cidades livres não podem ser eleitoras", "Free cities cannot be electors")
	if not diplomacy.overlord(t).is_empty():
		return Loc.s("É súdito", "Is a subject")
	if str(map.countries[t].get("religion", "")) != religion and not treaty:
		return Loc.s("Não é da religião do Império", "Not of the Empire's religion")
	return ""


func grant_elector(emp: String, t: String) -> String:
	var why := why_not_grant_elector(emp, t)
	if why != "":
		return why
	map.countries[t]["elector"] = true
	add_authority(_d("GRANT_ELECTORATE_INFLUENCE", 0.0))
	if power.diplo:
		power.diplo._add_timed(t, emp, "grant_electorate")
	power.invalidate_all()
	changed.emit()
	return ""


func why_not_remove_elector(emp: String, t: String) -> String:
	if emp != diplomacy.emperor or not diplomacy.is_elector(t):
		return "?"
	if str(map.countries[t].get("religion", "")) == religion or treaty:
		return Loc.s("Só de eleitor herege", "Only from a heretic elector")
	if electors().size() < int(_d("MIN_NUM_ELECTORS_FOR_REMOVE_ELECTORATE", 2.0)):
		return Loc.s("Eleitores de menos", "Too few electors")
	if authority < _d("REMOVE_ELECTORATE_INFLUENCE_COST", 10.0):
		return Loc.s("Precisa de %d de autoridade imperial", "Needs %d imperial authority") % int(_d("REMOVE_ELECTORATE_INFLUENCE_COST", 10.0))
	return ""


func remove_elector(emp: String, t: String) -> String:
	var why := why_not_remove_elector(emp, t)
	if why != "":
		return why
	map.countries[t]["elector"] = false
	add_authority(-_d("REMOVE_ELECTORATE_INFLUENCE_COST", 10.0))
	if power.diplo:
		power.diplo._add_timed(t, emp, "removed_our_electorate")
		var rel := str(map.countries[t].get("religion", ""))
		for e in electors():
			power.diplo._add_timed(e, emp, "removed_electorate_same_religion" if str(map.countries[e].get("religion", "")) == rel
					else "removed_electorate_other_religion")
	votes_of.erase(t)
	power.invalidate_all()
	changed.emit()
	return ""


## Graça imperial (IMPERIALRELATIONSTITLE): improved_imperial_relations (+40, 240 meses) a um príncipe, −1 de autoridade.
func why_not_grace(emp: String, t: String) -> String:
	if emp != diplomacy.emperor:
		return Loc.s("Só o imperador", "Emperor only")
	if not is_member(t) or t == emp:
		return Loc.s("Não é príncipe do Império", "Not a prince of the Empire")
	if authority < 1.0:
		return Loc.s("Precisa de 1 de autoridade imperial", "Needs 1 imperial authority")
	if power.diplo and power.diplo.timed.get(t + ">" + emp, {}).has("improved_imperial_relations"):
		return Loc.s("Já recebeu a graça imperial", "Already received imperial grace")
	return ""


func grace(emp: String, t: String) -> String:
	var why := why_not_grace(emp, t)
	if why != "":
		return why
	add_authority(-1.0)
	if power.diplo:
		power.diplo._add_timed(t, emp, "improved_imperial_relations")
	changed.emit()
	return ""


# ------------------------------------------------------------------ entrar, sair, províncias
func _christian(tag: String) -> bool:
	var r := str(map.countries.get(tag, {}).get("religion", ""))
	return str(map.religions.get(r, {}).get("group", "")) == str(map.religions.get(OFFICIAL_RELIGION, {}).get("group", ""))


func _europe(p: Dictionary) -> bool:
	return str(p.get("continent", "")) == "europe"


## A província pode entrar no Império: na Europa, vizinha (por terra, estreito ou mar) de uma província do Império.
func _touches_hre(pid: int) -> bool:
	for n in map.provinces[pid].get("neighbors", []):
		var q: Dictionary = map.provinces[int(n)]
		if q.get("hre", false):
			return true
		if q.get("sea", false):               # mesmo mar
			for m in q.get("neighbors", []):
				if int(m) != pid and map.provinces[int(m)].get("hre", false):
					return true
	return false


## Opinião que o imperador precisa ter para deixar entrar (wiki #Joining the HRE): 100 + desenvolvimento ÷ 2 + o dos
## súditos (÷ 2, ou inteiro no grupo de cultura germânico), até JOIN_HRE_DEVELOPMENT_CAP_VASSAL nos súditos.
func join_opinion_needed(tag: String) -> float:
	var need := 100.0 + _dev(tag) / 2.0
	var subs := 0.0
	for sv in diplomacy.subjects(tag):
		var st := str(sv[0])
		var g := str(map.cultures.get(str(map.countries.get(st, {}).get("primary_culture", "")), {}).get("group", ""))
		subs += _dev(st) if g == "germanic" else _dev(st) / 2.0
	return need + minf(subs, _d("JOIN_HRE_DEVELOPMENT_CAP_VASSAL", 200.0))


func why_not_join(tag: String) -> String:
	if not enabled() or is_member(tag):
		return Loc.s("Já é membro", "Already a member")
	if not _christian(tag):
		return Loc.s("Precisa ser cristão", "Must be Christian")
	if not diplomacy.overlord(tag).is_empty():
		return Loc.s("É súdito", "Is a subject")
	var cap := int(map.countries[tag].get("capital", -1))
	if cap < 0 or not _europe(map.provinces[cap]):
		return Loc.s("A capital precisa estar na Europa", "The capital must be in Europe")
	if not _join_path(tag).has(cap):
		return Loc.s("A capital não se liga ao Império", "The capital cannot be connected to the Empire")
	if tag != diplomacy.emperor and power.diplo:
		var need := join_opinion_needed(tag)
		var op := float(power.diplo.opinion(diplomacy.emperor, tag))
		if op < need:
			return Loc.s("O imperador precisa ter %d de opinião sobre nós (tem %d)", "The Emperor needs %d opinion of us (has %d)") % [
					int(need), int(op)]
	return ""


## Províncias próprias (na Europa) ligadas por terra às que tocam o Império (a capital precisa estar entre elas).
func _join_path(tag: String) -> Dictionary:
	var out := {}
	var todo := []
	for p in map.provinces_of(tag):
		if _europe(p) and _touches_hre(int(p["id"])):
			out[int(p["id"])] = true
			todo.append(int(p["id"]))
	while not todo.is_empty():
		var c: int = todo.pop_back()
		for n in map.provinces[c].get("neighbors", []):
			var q: Dictionary = map.provinces[int(n)]
			if not out.has(int(n)) and str(q.get("owner", "")) == tag and _europe(q):
				out[int(n)] = true
				todo.append(int(n))
	return out


## Entrar: as províncias europeias ligadas à capital (e as dos súditos, se é o imperador) entram;
## + VOLUNTARY_JOIN_HRE_AUTHORITY_PER_DEVELOPMENT × desenvolvimento de autoridade.
func join(tag: String) -> String:
	var why := why_not_join(tag)
	if why != "":
		return why
	var dev := 0.0
	var path := _join_path(tag)
	for pid in path:
		map.provinces[pid]["hre"] = true
		dev += float(map.provinces[pid]["development"])
	if tag == diplomacy.emperor:
		for sv in diplomacy.subjects(tag):
			for p in map.provinces_of(str(sv[0])):
				if _europe(p):
					p["hre"] = true
	add_authority(dev * _d("VOLUNTARY_JOIN_HRE_AUTHORITY_PER_DEVELOPMENT", 0.1))
	map.border_version += 1
	map.owner_version += 1
	changed.emit()
	return ""


func why_not_leave(tag: String) -> String:
	if not is_member(tag):
		return Loc.s("Não é membro", "Not a member")
	if tag == diplomacy.emperor:
		return Loc.s("O imperador não pode sair", "The Emperor cannot leave")
	if war.at_war(tag):
		return Loc.s("Em guerra", "At war")
	return ""


## Sair: as províncias sem núcleo no Império vão para o imperador, as com núcleo saem do Império;
## LEAVE_HRE_AUTHORITY_PER_DEVELOPMENT × desenvolvimento; hre_country_left (−100) do imperador; perde o eleitorado.
func leave(tag: String) -> String:
	var why := why_not_leave(tag)
	if why != "":
		return why
	var emp := diplomacy.emperor
	var dev := 0.0
	for p in map.provinces_of(tag).duplicate():
		if not p.get("hre", false):
			continue
		dev += float(p["development"])
		if p.has("cores") and not (tag in p["cores"]):
			map.set_owner_of(int(p["id"]), emp)
		else:
			p["hre"] = false
	add_authority(dev * _d("LEAVE_HRE_AUTHORITY_PER_DEVELOPMENT", -0.2))
	map.countries[tag]["elector"] = false
	votes_of.erase(tag)
	if power.diplo:
		power.diplo._add_timed(emp, tag, "hre_country_left")
	map.border_version += 1
	map.owner_version += 1
	changed.emit()
	return ""


## Acrescentar uma província ao Império (membro, província própria com núcleo, na Europa, vizinha do Império).
func why_not_add_province(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if p.get("hre", false):
		return Loc.s("Já é do Império", "Already in the Empire")
	if not is_member(tag) or str(p.get("owner", "")) != tag:
		return Loc.s("Só um príncipe, na própria província", "Only a prince, in their own province")
	if p.has("cores") and not (tag in p["cores"]):
		return Loc.s("Precisa de núcleo", "Needs a core")
	if not _europe(p):
		return Loc.s("Só na Europa", "Only in Europe")
	if not _touches_hre(pid):
		return Loc.s("Precisa ser vizinha do Império", "Must border the Empire")
	return ""


func add_province(tag: String, pid: int) -> String:
	var why := why_not_add_province(tag, pid)
	if why != "":
		return why
	map.provinces[pid]["hre"] = true
	map.border_version += 1
	map.owner_version += 1
	changed.emit()
	return ""


## Tirar uma província do Império: só quem não é membro, província própria com núcleo, em paz; −1 de autoridade e
## hre_province_left (−50) do imperador.
func why_not_remove_province(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if not p.get("hre", false) or str(p.get("owner", "")) != tag:
		return "?"
	if is_member(tag):
		return Loc.s("Membros só saem do Império inteiros", "Members can only leave the Empire as a whole")
	if p.has("cores") and not (tag in p["cores"]):
		return Loc.s("Precisa de núcleo", "Needs a core")
	if war.at_war(tag):
		return Loc.s("Em guerra", "At war")
	return ""


func remove_province(tag: String, pid: int) -> String:
	var why := why_not_remove_province(tag, pid)
	if why != "":
		return why
	map.provinces[pid]["hre"] = false
	add_authority(-1.0)
	if power.diplo:
		power.diplo._add_timed(diplomacy.emperor, tag, "hre_province_left")
	map.border_version += 1
	map.owner_version += 1
	changed.emit()
	return ""


## IA imperadora, uma vez por ano (em março): completa as cidades livres e os eleitores (príncipes pequenos, da religião
## oficial, de opinião alta — wiki #Grant Electorate; APROXIMAÇÃO da escolha), acrescenta províncias próprias.
func _ai_princes() -> void:
	var emp := diplomacy.emperor
	if emp == "" or emp == power.player or clock.month != 3:
		return
	for t in members():
		if free_cities().size() >= max_free_cities():
			break
		if why_not_free_city(emp, t) == "" and free_city_acceptance(emp, t) > 0.0:
			grant_free_city(emp, t)
	while electors().size() < max_electors():
		var best := ""
		var bs := -INF
		for t in members():
			if why_not_grant_elector(emp, t) != "":
				continue
			var s := (float(power.diplo.opinion(emp, t)) if power.diplo else 0.0) - 10.0 * maxi(0, map.provinces_of(t).size() - 3)
			if s > bs:
				bs = s
				best = t
		if best == "" or bs < 0.0:
			break
		grant_elector(emp, best)
	for p in map.provinces_of(emp):
		if why_not_add_province(emp, int(p["id"])) == "" and _christian(emp):
			add_province(emp, int(p["id"]))


## Convidar ao Império (INVITETOHRETITLE; wiki #Invite to Empire): o país precisa poder entrar (menos a opinião do
## imperador); aceita com a soma da tabela da wiki > 0: −100, reino −50, império −100, Estado Papal −150, herege −80,
## atitudes (protetor −30, rival −80, hostil −130, dominador −180, ultrajado −1000; aliado/defensivo/amigo/leal +50,
## ameaçado +30), opinião ÷ 10, suserano é o imperador +100.
func why_not_invite(emp: String, t: String) -> String:
	if emp != diplomacy.emperor:
		return Loc.s("Só o imperador", "Emperor only")
	if is_member(t):
		return Loc.s("Já é membro", "Already a member")
	var w := _why_not_join_base(t)
	return w


func _why_not_join_base(tag: String) -> String:
	if not _christian(tag):
		return Loc.s("Precisa ser cristão", "Must be Christian")
	var cap := int(map.countries[tag].get("capital", -1))
	if cap < 0 or not _europe(map.provinces[cap]):
		return Loc.s("A capital precisa estar na Europa", "The capital must be in Europe")
	if not _join_path(tag).has(cap):
		return Loc.s("A capital não se liga ao Império", "The capital cannot be connected to the Empire")
	return ""


func invite_acceptance(emp: String, t: String) -> float:
	var s := -100.0
	var rk := power.states.rank(t) if power.states else 2
	if rk == 2:
		s -= 50.0
	elif rk >= 3:
		s -= 100.0
	if t == "PAP":
		s -= 150.0
	if str(map.countries[t].get("religion", "")) != religion:
		s -= 80.0
	if power.mind:
		s += float({"protective": -30, "rivalry": -80, "hostile": -130, "domineering": -180, "outraged": -1000,
				"allied": 50, "defensive": 50, "friendly": 50, "loyal": 50, "threatened": 30}.get(str(power.mind.attitude(t, emp)), 0))
	if power.diplo:
		s += float(power.diplo.opinion(t, emp)) / 10.0
	var ov: Array = diplomacy.overlord(t)
	if not ov.is_empty() and str(ov[0]) == emp:
		s += 100.0
	return s


func invite(emp: String, t: String) -> String:
	var why := why_not_invite(emp, t)
	if why != "":
		return why
	if t != power.player and invite_acceptance(emp, t) <= 0.0:
		return Loc.s("%s recusou", "%s declined") % map.country_name(t)
	for pid in _join_path(t):
		map.provinces[pid]["hre"] = true
	map.border_version += 1
	map.owner_version += 1
	changed.emit()
	return ""


# ------------------------------------------------------------------ ligas religiosas (passo 6)
## Wiki #Religious leagues; eventos de events/ReligiousLeagues.txt (religious_leagues.5 "The Evangelical Union" liga
## as ligas com enable_hre_leagues) e os gatilhos on_lock_hre_religion / on_change_hre_religion /
## on_hre_religion_white_peace de common/on_actions.
##  - Estado: `religion` (fé oficial, católica em 1444), `heretic_religion` (oposição, protestante), `locked`
##    (fé oficial travada), `treaty` (paz religiosa: qualquer cristão pode ser imperador, o −0,01 por príncipe herege cai
##    à metade), `leagues_enabled`, `leagues` {religião: [membros]}.
##  - Efeitos (Eu4Effects): enable_hre_leagues (o imperador lidera a liga da fé oficial), join_league = religião,
##    set_hre_religion, set_hre_heretic_religion, set_hre_religion_locked, set_hre_religion_treaty.
##  - Condições (CasusBelli): hre_religion, hre_heretic_religion, hre_leagues_enabled, hre_religion_locked,
##    hre_religion_treaty, is_league_leader, is_in_league_war, is_league_enemy, is_league_friend.
##  - Líder da liga herege: o protestante de maior força (regimentos × 0,2 em guerra × 1,5 eleitor — APROXIMAÇÃO do
##    "military score" do motor); troca só com LEAGUE_LEADER_CHANGE_SCORE_THRESHOLD (1,5) × o atual.
##  - Entrar (join_league_button / join_heretic_league_button): capital na Europa, cristão, o imperador não sai da sua.
##    IA: os membros do Império entram na liga da própria religião (APROXIMAÇÃO).
##  - Guerra das ligas (cb_religious_league, `league_war`): todos os membros entram dos seus lados e ganham
##    joined_league_war por 100 anos. Fim: atacantes ≥ +50 de placar → a fé herege vira a oficial e travada
##    (on_change_hre_religion), defensores ≥ +50 → a oficial travada (on_lock_hre_religion), senão (ou 25 anos de guerra)
##    paz religiosa (on_hre_religion_white_peace) — APROXIMAÇÃO: o EU4 decide pelo termo de paz "supremacia religiosa".
##    IA: o líder herege declara quando a liga dele tem mais regimentos que a do imperador (APROXIMAÇÃO).
var religion := OFFICIAL_RELIGION
var heretic_religion := "protestant"
var locked := false
var treaty := false
var leagues_enabled := false
var leagues := {}                  # religião -> [membros]
var heretic_leader := ""
var league_war := -1
var league_war_start := 0
var events: Events                 # main.gd define (gatilhos on_*_hre_religion e o evento do incidente)


func league_of(tag: String) -> String:
	for r in leagues:
		if tag in leagues[r]:
			return r
	return ""


func league_leader(rel: String) -> String:
	if rel == religion:
		return diplomacy.emperor
	return heretic_leader


func enable_leagues() -> void:
	if leagues_enabled:
		return
	leagues_enabled = true
	leagues = {religion: [diplomacy.emperor], heretic_religion: []}
	changed.emit()


func why_not_join_league(tag: String, rel: String) -> String:
	if not leagues_enabled:
		return Loc.s("As ligas ainda não existem", "The leagues do not exist yet")
	if tag == diplomacy.emperor:
		return Loc.s("O imperador lidera a liga da fé oficial", "The Emperor leads the official faith's league")
	if league_of(tag) != "":
		return Loc.s("Já está numa liga", "Already in a league")
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap < 0 or not _europe(map.provinces[cap]) or not _christian(tag):
		return Loc.s("Só países cristãos da Europa", "Only Christian European countries")
	if league_war >= 0 and war.wars.has(league_war):
		return Loc.s("Durante a guerra das ligas", "During the league war")
	return ""


func join_league(tag: String, rel: String) -> String:
	if not leagues_enabled:
		enable_leagues()
	var why := why_not_join_league(tag, rel)
	if why != "":
		return why
	var key := religion if rel == religion else heretic_religion
	if not leagues.has(key):
		leagues[key] = []
	leagues[key].append(tag)
	if key == heretic_religion and heretic_leader == "" and str(map.countries[tag].get("religion", "")) == "protestant":
		heretic_leader = tag
	changed.emit()
	return ""


func _league_score(tag: String) -> float:
	var s := float(army.regiments(tag)) if army else 0.0
	if war.at_war(tag):
		s *= 0.2
	if diplomacy.is_elector(tag):
		s *= 1.5
	return s


func _update_leader() -> void:
	var best := heretic_leader
	var bs := _league_score(best) if best != "" else 0.0
	for t in leagues.get(heretic_religion, []):
		if str(map.countries.get(t, {}).get("religion", "")) != "protestant" or not map.owns_any(t):
			continue
		var s := _league_score(t)
		if best == "" or (s > bs * float(Eu4Data.define("NAI", "LEAGUE_LEADER_CHANGE_SCORE_THRESHOLD", 1.5)) and t != best):
			best = t
			bs = s
	heretic_leader = best


func is_league_enemy(a: String, b: String) -> bool:
	var la := league_of(a)
	var lb := league_of(b)
	return la != "" and lb != "" and la != lb


func set_religion(rel: String) -> void:
	var old := religion
	religion = rel
	if rel == heretic_religion:
		heretic_religion = old
	if events:
		events.on_action("on_change_hre_religion", diplomacy.emperor)
	power.invalidate_all()
	changed.emit()


func set_locked(v: bool) -> void:
	locked = v
	if v:
		_end_leagues()
		if events:
			events.on_action("on_lock_hre_religion", diplomacy.emperor)
	changed.emit()


func set_treaty(v: bool) -> void:
	treaty = v
	if v:
		_end_leagues()
	changed.emit()


func _end_leagues() -> void:
	leagues_enabled = false
	leagues = {}
	heretic_leader = ""


## A guerra declarada com cb_religious_league: os membros entram dos seus lados (chamado pelo War.declare).
func on_league_war(w: Dictionary, a: String, b: String) -> void:
	league_war = int(w["id"])
	league_war_start = _today()
	for t in leagues.get(heretic_religion, []):
		if map.owns_any(t) and not (t in w["defenders"]):
			war.join_war(league_war, t, true)
	for t in leagues.get(religion, []):
		if map.owns_any(t) and not (t in w["attackers"]):
			war.join_war(league_war, t, false)
	if effects:
		for t in w["attackers"] + w["defenders"]:
			effects.add_timed_modifier(t, "joined_league_war", 36500)
	changed.emit()


## Fim da guerra das ligas (chamado pelo War.end_war com o placar dos atacantes).
func on_war_ended(id: int, score: float) -> void:
	if id != league_war:
		return
	league_war = -1
	if score >= 50.0:
		set_religion(heretic_religion)
		set_locked(true)
	elif score <= -50.0:
		set_locked(true)
	else:
		set_treaty(true)
		if events:
			events.on_action("on_hre_religion_white_peace", diplomacy.emperor)


func _ai_leagues() -> void:
	if not leagues_enabled:
		return
	for t in map.countries:
		if t == power.player or not map.owns_any(t) or league_of(t) != "":
			continue
		if not is_member(t):          # APROXIMAÇÃO: a IA de fora do Império não entra nas ligas
			continue
		var r := str(map.countries[t].get("religion", ""))
		if r == religion or r == heretic_religion:
			join_league(t, r)
	_update_leader()
	# 25 anos de guerra das ligas = paz religiosa
	if league_war >= 0 and war.wars.has(league_war) and _today() - league_war_start >= 250000:
		war.end_war(league_war)
		return
	var lead := heretic_leader
	if lead == "" or lead == power.player or league_war >= 0 or war.at_war(lead):
		return
	if cbs and not cbs.available(lead, diplomacy.emperor).has("cb_religious_league"):
		return
	var mine := 0
	var theirs := 0
	for t in leagues.get(heretic_religion, []):
		mine += army.regiments(t) if army else 0
	for t in leagues.get(religion, []):
		theirs += army.regiments(t) if army else 0
	if mine > theirs and war.why_not_declare(lead, diplomacy.emperor) == "":
		war.declare(lead, diplomacy.emperor, "cb_religious_league", "superiority_religious_league")


# ------------------------------------------------------------------ incidentes imperiais
## Wiki #Imperial incidents; common/imperial_incidents (event, default_option, can_stop, 0/1/2 = { factor modifier });
## NDiplomacy HRE_INCIDENT_*. set_imperial_incident = chave (efeito dos eventos) abre o incidente por
## HRE_INCIDENT_DAYS_ACTIVE (365) dias; cada membro apoia uma saída (IA: pelos factor/modifier com ROOT = ele +
## HRE_INCIDENT_AI_EMPEROR_OPINION × opinião do imperador na saída que o imperador prefere ± HRE_INCIDENT_AI_RANDOM_FACTOR;
## o jogador escolhe na tela); no fim o imperador decide (IA pelos factor com ROOT = ele; o jogador na tela) e o evento
## do incidente roda com a opção escolhida; o imperador ganha HRE_INCIDENT_MEMBER_SUPPORT_IA (0,2) por príncipe e
## HRE_INCIDENT_ELECTOR_SUPPORT_IA (1) por eleitor que apoiou a escolhida e perde o mesmo pelos da saída mais apoiada
## que ficou de fora; picked_wrong_incident_option (−25) / picked_right_incident_option (+10) dos membros. can_stop
## verdadeiro encerra sem decisão. Os 4 últimos ficam em `past`.
var incidents := {}                # chave -> árvore
var incident := {}                 # {key, start, votes {tag: opção}, emperor_pick}
var past: Array = []               # [{key, option}]


func _load_incidents() -> void:
	if not incidents.is_empty():
		return
	for f in Eu4Data.folder("common/imperial_incidents").values():
		for kv in f:
			if kv[1] is Array:
				incidents[kv[0]] = kv[1]


func incident_options(key: String) -> Array:
	var out := []
	for kv in incidents.get(key, []):
		if str(kv[0]).is_valid_int():
			out.append(int(kv[0]))
	out.sort()
	return out


func start_incident(key: String) -> void:
	_load_incidents()
	if not incidents.has(key) or not incident.is_empty():
		return
	incident = {"key": key, "start": _today(), "votes": {}, "emperor_pick": -1}
	notice.emit(Loc.s("Incidente imperial: %s", "Imperial incident: %s") % incident_name(key))
	changed.emit()


func incident_name(key: String) -> String:
	return Loc.t(key, key)


func option_name(key: String, opt: int) -> String:
	var ev := _incident_event(key)
	var e: Dictionary = events.event(ev) if events else {}
	var opts: Array = e.get("options", [])
	if opt < opts.size():
		return Loc.t(str(HRE._v(opts[opt], "name")), str(opt))
	return str(opt)


func _incident_event(key: String) -> String:
	return str(_v(incidents.get(key, []), "event"))


func _option_weight(key: String, opt: int, tag: String) -> float:
	var blk: Array = []
	for kv in incidents.get(key, []):
		if str(kv[0]) == str(opt) and kv[1] is Array:
			blk = kv[1]
	var f := float(str(_v(blk, "factor"))) if str(_v(blk, "factor")).is_valid_float() else 1.0
	for kv in blk:
		if kv[0] == "modifier" and kv[1] is Array and cbs:
			var cond: Array = (kv[1] as Array).filter(func(x): return x[0] != "factor")
			if cbs.check(cond, tag, "") == true:
				f *= float(str(_v(kv[1], "factor")))
	return f


func _pick_for(tag: String) -> int:
	var key: String = incident["key"]
	var best := 0
	var bs := -INF
	var fav := int(incident.get("emperor_pick", -1))
	if fav < 0:
		fav = _emperor_choice()
	for o in incident_options(key):
		var s := _option_weight(key, o, tag)
		if tag != diplomacy.emperor:
			if o == fav and power.diplo:
				s += float(power.diplo.opinion(tag, diplomacy.emperor)) * _d("HRE_INCIDENT_AI_EMPEROR_OPINION", 0.05)
			var r := _d("HRE_INCIDENT_AI_RANDOM_FACTOR", 10.0)
			s += randf_range(-r, r)
		if s > bs:
			bs = s
			best = o
	return best


func _emperor_choice() -> int:
	var key: String = incident["key"]
	var best := int(str(_v(incidents.get(key, []), "default_option"))) if str(_v(incidents.get(key, []), "default_option")).is_valid_int() else 0
	var bs := -INF
	for o in incident_options(key):
		var s := _option_weight(key, o, diplomacy.emperor)
		if s > bs:
			bs = s
			best = o
	return best


func support(tag: String, opt: int) -> void:
	if incident.is_empty():
		return
	incident["votes"][tag] = opt
	if tag == diplomacy.emperor:
		incident["emperor_pick"] = opt
	changed.emit()


func incident_tally() -> Dictionary:
	var t := {}
	for tag in incident.get("votes", {}):
		var o := int(incident["votes"][tag])
		t[o] = int(t.get(o, 0)) + 1
	return t


func _incident_month() -> void:
	if incident.is_empty():
		return
	var key: String = incident["key"]
	var cs := _b(incidents.get(key, []), "can_stop")
	if not cs.is_empty() and cbs and cbs.check(cs, diplomacy.emperor, "") == true:
		past.push_front({"key": key, "option": -1})
		past = past.slice(0, 4)
		incident = {}
		changed.emit()
		return
	for t in members():
		if t != power.player and t != diplomacy.emperor and not incident["votes"].has(t):
			incident["votes"][t] = _pick_for(t)
	var days := int(_d("HRE_INCIDENT_DAYS_ACTIVE", 365.0))
	if _days_between(int(incident["start"]), _today()) < days:
		return
	var emp := diplomacy.emperor
	var pick := int(incident.get("emperor_pick", -1))
	if pick < 0:
		pick = _emperor_choice()
	var t := incident_tally()
	var top := -1
	var tn := -1
	for o in t:
		if o != pick and int(t[o]) > tn:
			tn = int(t[o])
			top = o
	for tag in incident["votes"]:
		var o := int(incident["votes"][tag])
		var w := _d("HRE_INCIDENT_ELECTOR_SUPPORT_IA", 1.0) if diplomacy.is_elector(tag) else _d("HRE_INCIDENT_MEMBER_SUPPORT_IA", 0.2)
		if o == pick:
			add_authority(w)
			if power.diplo:
				power.diplo._add_timed(tag, emp, "picked_right_incident_option")
		else:
			if o == top:
				add_authority(-w)
			if power.diplo:
				power.diplo._add_timed(tag, emp, "picked_wrong_incident_option")
	past.push_front({"key": key, "option": pick})
	past = past.slice(0, 4)
	incident = {}
	if events:
		events.fire_option(_incident_event(key), emp, pick)
	changed.emit()


static func _days_between(a: int, b: int) -> int:
	var da := Time.get_unix_time_from_datetime_dict({"year": a / 10000, "month": (a / 100) % 100, "day": a % 100})
	var db := Time.get_unix_time_from_datetime_dict({"year": b / 10000, "month": (b / 100) % 100, "day": b % 100})
	return int((db - da) / 86400)
