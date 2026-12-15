class_name HRE
extends RefCounted
## Sacro Império Romano (wiki Holy Roman Empire (mechanic); constantes NDiplomacy do defines.lua; reformas de
## common/imperial_reforms). Passo 1: autoridade imperial e reformas imperiais.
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
	add_authority(monthly())
	_ai_reform()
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
