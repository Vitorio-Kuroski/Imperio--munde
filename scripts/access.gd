class_name Access
extends RefCounted
## Ações de acesso e de influência do EU4 (wiki Diplomacy#Access actions, #Influence actions, Vassal e March; NDiplomacy).
##  - Acesso militar (`mil["A>B"]`: exércitos de A entram nas terras de B): pedir (MILACCTITLE; a IA aceita com as razões
##    da wiki: guerra com rival vizinho +150 / rival +50, aliança +50, força do exército de quem pede até +100, atitude,
##    reputação ±3, opinião +0,2/−0,5 por ponto, confiança 0,5/ponto acima de 50), oferecer (OFFERMILACCTITLE), cancelar,
##    revogar (REVOKEMILACCTITLE; não com tropas dele lá). Opinião opinion_military_access (+10) enquanto dura,
##    refused_/revoked_military_access. Na guerra o acesso de um participante vale para os do mesmo lado. Declarar guerra a
##    quem nos dá acesso custa −5 de estabilidade (wiki) e acaba o acesso.
##  - Bases da frota (`fleet["A>B"]`, NAVALACCTITLE): só de quem tem tecnologia dip ≥ 2; razões da wiki (aliado +50,
##    opinião, atitude −1000 hostil/indignado/rival, confiança +0,5, reputação ±3); taxa = 0,1 ducado por porto por mês
##    entre 0,5 e 2,0, paga a quem cede (APROXIMAÇÃO: fora das linhas da aba Economia); os portos dele ficam abertos.
##  - Aviso (`warned["A>B"]` = AAAAMMDD do fim, WARNTITLE): WARNING_YEARS (20); se B declarar guerra a um vizinho de terra de
##    A, A é chamado para a defesa (WARDEC_COBELLI_FOR_WARNINGS; `War.sides`); recusar só custa confiança. Não se avisa quem
##    já nos avisou nem quem não é ameaça (APROXIMAÇÃO: com menos da metade dos nossos regimentos); opinião `warned`.
##  - Oferecer vassalagem (VASSALTITLE; condições do EU4 em vassalaction: aliança, opinião ≥ 190, paz): desenvolvimento ≤
##    VASSALIZE_BASE_DEVELOPMENT_CAP (100), sem súditos, não eleitor; razões da wiki (`vassal_reasons`). A aliança vira vassalagem.
##  - Romper vassalagem (BREAKVASSALTITLE): BREAK_VASSAL_PRESTIGE_PENALTY (−25), vassal_abandoned (−200; não com desejo de
##    liberdade > 50) e 5 anos de trégua.
##  - Marca (DESIGNATEMARCHTITLE / CANCELMARCHTITLE): vassalo com desenvolvimento ≤ MARCH_BASE_DEVELOPMENT_CAP (200);
##    revogar: −1 de estabilidade e broke_march (−50).
##  - Ameaçar com guerra (THREATENWARTITLE): província do alvo (não a capital, não ocupada) com núcleo/reivindicação nossa ou
##    de súdito, sem trégua, nós não súditos; razões da wiki (base −20, sem núcleo −20, força relativa das alianças
##    (THREATEN_WAR_ALLIANCE_OFFSET 1,5 × THREATEN_WAR_ALLIANCE_GRADIENT 20, ±100), valor da província −1 a −200, cedeu há
##    pouco −120 + 1 por mês depois da trégua). Aceito: a província muda de dono, AE_THREATEN_WAR × a AE da conquista,
##    THREATEN_WAR_PRESTIGE (−10) e THREATEN_WAR_TRUCE_YEARS (5); recusado: guerra com cb_core/cb_conquest.
##  - Impor a paz (ENFORCEPEACETITLE): o alvo é o líder atacante de uma guerra; sem trégua com ele, opinião do líder defensor
##    sobre nós ≥ 100 (0 se somos o imperador e ele é do Império), placar do atacante ≥ −25, podemos declarar guerra ao alvo.
##    Aceito: paz branca, enforced_peace_for/_against; recusado: entramos na guerra do lado defensor. APROXIMAÇÃO: o alvo aceita
##    quando o nosso lado (nós + defensores) tem mais regimentos que o lado dele (as razões do motor não estão na wiki).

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
var prestige: Prestige              # main.gd define
var stability: Stability            # main.gd define
var trust: Trust                    # main.gd define
var coalition: Coalition            # main.gd define
var cbs: CasusBelli                 # main.gd define
var liberty: Liberty                # main.gd define
var hre: HRE                        # main.gd define
var interests: Interests            # main.gd define
var mil := {}                       # "A>B" -> true: A tem acesso militar nas terras de B
var fleet := {}                     # "A>B" -> true: A tem bases da frota nos portos de B
var warned := {}                    # "A>B" -> AAAAMMDD: A avisou B
var gave_in := {}                   # tag -> AAAAMMDD em que cedeu a uma ameaça (fim da trégua)
var version := 0                    # muda quando o acesso muda (máscaras do ImPathfinder)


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


func _changed() -> void:
	version += 1
	changed.emit()


func _att(a: String, b: String) -> String:
	return str(diplo.mind.attitude(a, b)) if diplo and diplo.mind else "neutral"


func _line(key: String, vars: Dictionary, pt: String, v: float) -> Array:
	return [Loc.clean(Loc.f(key, vars, pt)) if key != "" else pt, v]


static func sum(reasons: Array) -> float:
	var s := 0.0
	for x in reasons:
		s += float(x[1])
	return s


# ------------------------------------------------------------------ acesso militar
func has_mil(a: String, b: String) -> bool:
	return mil.has(a + ">" + b)


## Países em cujas terras `tag` entra pelo acesso (o próprio e o dos companheiros de guerra).
var _mt_cache := {}                 # tag -> [carimbo, lista] (refeito quando muda o dia, o acesso ou as guerras)


func mil_targets(tag: String) -> Array:
	var stamp := "%d|%d|%d" % [_today(), version, war.wars.size() if war else 0]
	var c: Array = _mt_cache.get(tag, [])
	if not c.is_empty() and c[0] == stamp:
		return c[1]
	var out := _mil_targets(tag)
	_mt_cache[tag] = [stamp, out]
	return out


func _mil_targets(tag: String) -> Array:
	var out := []
	var who := [tag]
	if war:
		for w in war.wars.values():
			var side: Array = w["attackers"] if tag in w["attackers"] else (w["defenders"] if tag in w["defenders"] else [])
			for t in side:
				if not (t in who):
					who.append(t)
	for k in mil:
		var p: PackedStringArray = (k as String).split(">")
		if p[0] in who and not (p[1] in out):
			out.append(p[1])
	return out


func mil_reasons(a: String, b: String) -> Array:
	var out := []
	if war and rivals_ref():
		var best := 0
		for e in war.enemies_of(a):
			if rivals_ref().is_rival(b, e):
				best = maxi(best, 150 if cbs and cbs._neighbors(b).has(e) else 50)
		if best > 0:
			out.append([Loc.s("Em guerra com um rival nosso", "At war with our rival"), best])
	if a in diplomacy.allies(b):
		out.append([Loc.s("Aliança", "Alliance"), 50])
	if army:
		# APROXIMAÇÃO da escala: 50 × regimentos de quem pede ÷ os do alvo, até 100
		out.append([Loc.s("Força do exército de quem pede", "Requester army strength"),
				clampi(roundi(50.0 * float(army.regiments(a)) / maxf(1.0, float(army.regiments(b)))), 0, 100)])
	var at := _att(b, a)
	var av: int = {"friendly": 20, "defensive": 20, "protective": 20, "threatened": 20, "hostile": -100, "rivalry": -100}.get(at, 0)
	if av != 0:
		out.append(_line("DIPLO_ATTITUDE", {"ATTITUDE": Loc.t("attitude_" + at, at), "COUNTRY": map.country_name(a)}, "Atitude", av))
	var rep := power.modifier(a, "diplomatic_reputation")
	if rep != 0.0:
		out.append(_line("DIPLO_DIPLOMATIC_REP", {"WHO": map.country_name(a)}, "Reputação", roundi(rep * 3.0)))
	if diplo:
		var op := diplo.opinion(b, a)
		if op != 0.0:
			out.append([Loc.s("Opinião sobre nós", "Opinion of us"), roundi(op * (0.2 if op > 0.0 else 0.5))])
	if trust:
		var tv := trust.of(b, a) - 50.0
		if tv != 0.0:
			out.append([Loc.t("DIPLO_TRUST", "Confiança: "), roundi(tv * 0.5)])
	return out


func rivals_ref() -> Rivals:
	return diplo.rivals if diplo else null


func why_not_ask_mil(a: String, b: String) -> String:
	if has_mil(a, b):
		return ""                          # cancelar
	if b in army.allowed_owners(a) if army else false:
		return Loc.s("Já podemos entrar nas terras deles", "We can already enter their land")
	if war and war.hostile(a, b):
		return Loc.s("Em guerra", "At war")
	return ""


func ask_mil(a: String, b: String) -> bool:
	if has_mil(a, b):
		mil.erase(a + ">" + b)
		_changed()
		return true
	if b != power.player and sum(mil_reasons(a, b)) <= 0.0:
		if diplo:
			diplo._add_timed(a, b, "refused_military_access")
		return false
	mil[a + ">" + b] = true
	_changed()
	return true


## Revogar o acesso que `a` deu a `b` (não com tropas de `b` nas terras de `a`).
func why_not_revoke_mil(a: String, b: String) -> String:
	if not has_mil(b, a):
		return "?"
	if army:
		for ar in army.armies_of(b):
			if str(map.provinces[int(ar["loc"])].get("owner", "")) == a:
				return Loc.s("Há tropas deles nas nossas terras", "They have troops in our land")
	return ""


func revoke_mil(a: String, b: String) -> void:
	if why_not_revoke_mil(a, b) != "":
		return
	mil.erase(b + ">" + a)
	if diplo:
		diplo._add_timed(b, a, "revoked_military_access")
	_changed()


func offer_mil(a: String, b: String) -> void:
	mil[b + ">" + a] = true
	_changed()


# ------------------------------------------------------------------ bases da frota
func has_fleet(a: String, b: String) -> bool:
	return fleet.has(a + ">" + b)


func fleet_reasons(a: String, b: String) -> Array:
	var out := []
	if a in diplomacy.allies(b):
		out.append([Loc.s("Aliado", "Allied"), 50])
	if diplo:
		var op := diplo.opinion(b, a)
		if op != 0.0:
			out.append([Loc.s("Opinião sobre nós", "Opinion of us"), roundi(op * (0.2 if op > 0.0 else 0.5))])
	var at := _att(b, a)
	var av: int = {"friendly": 20, "defensive": 20, "protective": 20, "neutral": -20, "threatened": -30, "hostile": -1000,
			"outraged": -1000, "rivalry": -1000}.get(at, 0)
	if av != 0:
		out.append(_line("DIPLO_ATTITUDE", {"ATTITUDE": Loc.t("attitude_" + at, at), "COUNTRY": map.country_name(a)}, "Atitude", av))
	if trust:
		var tv := trust.of(b, a) - 50.0
		if tv > 0.0:
			out.append([Loc.t("DIPLO_TRUST", "Confiança: "), roundi(tv * 0.5)])
	var rep := power.modifier(a, "diplomatic_reputation")
	if rep != 0.0:
		out.append(_line("DIPLO_DIPLOMATIC_REP", {"WHO": map.country_name(a)}, "Reputação", roundi(rep * 3.0)))
	return out


func _ports(t: String) -> int:
	var n := 0
	for p in map.provinces_of(t):
		if p.get("coastal", false):
			n += 1
	return n


func fleet_fee(a: String, b: String) -> float:
	return clampf(0.1 * float(_ports(b)), 0.5, 2.0)


func why_not_ask_fleet(a: String, b: String) -> String:
	if has_fleet(a, b):
		return ""
	if power.tech(b, "dip") < 2:
		return Loc.s("Só quem tem tecnologia diplomática 2 cede bases", "Only countries with diplomatic technology 2 can grant fleet basing")
	if _ports(b) == 0:
		return Loc.s("Não tem portos", "Has no ports")
	if war and war.hostile(a, b):
		return Loc.s("Em guerra", "At war")
	return ""


func ask_fleet(a: String, b: String) -> bool:
	if has_fleet(a, b):
		fleet.erase(a + ">" + b)
		_changed()
		return true
	if b != power.player and sum(fleet_reasons(a, b)) <= 0.0:
		if diplo:
			diplo._add_timed(a, b, "refused_fleet_access")
		return false
	fleet[a + ">" + b] = true
	_changed()
	return true


# ------------------------------------------------------------------ aviso
func has_warned(a: String, b: String) -> bool:
	return int(warned.get(a + ">" + b, 0)) > _today()


func why_not_warn(a: String, b: String) -> String:
	if has_warned(a, b):
		return Loc.s("Já avisamos", "Already warned")
	if has_warned(b, a):
		return Loc.s("Eles já nos avisaram", "They already warned us")
	if army and float(army.regiments(b)) < 0.5 * float(army.regiments(a)):
		return Loc.clean(Loc.t("DIPLO_NO_THREAT", "Não são ameaça"))
	if war and war.hostile(a, b):
		return Loc.s("Em guerra", "At war")
	return ""


func warn(a: String, b: String) -> void:
	if why_not_warn(a, b) != "":
		return
	warned[a + ">" + b] = _in_years(_d("WARNING_YEARS", 20, "NCountry"))
	if diplo:
		diplo._add_timed(b, a, "warned")


## Quem avisou `attacker` e é vizinho de terra de `target` (é chamado para a defesa).
func warners(attacker: String, target: String) -> Array:
	var out := []
	for k in warned:
		var p: PackedStringArray = (k as String).split(">")
		if p[1] == attacker and int(warned[k]) > _today() and p[0] != target and cbs and cbs._neighbors(p[0]).has(target):
			out.append(p[0])
	return out


# ------------------------------------------------------------------ vassalagem e marca
func vassal_reasons(a: String, b: String) -> Array:
	var out := []
	var at := _att(b, a)
	var av: int = {"allied": 10, "friendly": 10, "threatened": 10, "neutral": -20, "hostile": -1000, "outraged": -1000}.get(at, 0)
	if av != 0:
		out.append(_line("DIPLO_ATTITUDE", {"ATTITUDE": Loc.t("attitude_" + at, at), "COUNTRY": map.country_name(a)}, "Atitude", av))
	if b in diplomacy.marriages(a):
		out.append([Loc.s("Casamento real", "Royal marriage"), 10])
	if trust:
		var tv := trust.of(b, a)
		var v := 0.0
		if tv < 30.0:
			v = -2000.0
		elif tv < 50.0:
			v = lerpf(-40.0, 0.0, (tv - 30.0) / 20.0)
		else:
			v = lerpf(0.0, 10.0, (tv - 50.0) / 50.0)
		if v != 0.0:
			out.append([Loc.t("DIPLO_TRUST", "Confiança: "), roundi(v)])
	var rep := power.modifier(a, "diplomatic_reputation")
	if rep != 0.0:
		out.append(_line("DIPLO_DIPLOMATIC_REP", {"WHO": map.country_name(a)}, "Reputação", roundi(rep * 3.0)))
	if true:
		var ra := _rank(a)
		var rb := _rank(b)
		if ra != rb:
			out.append([Loc.s("Diferença de posto", "Difference in government rank"), (ra - rb) * 10 if ra > rb else (ra - rb) * 30])
		if rb == 2:
			out.append([Loc.s("Posto de reino", "Kingdom rank"), -10])
		elif rb >= 3:
			out.append([Loc.s("Posto de império", "Empire rank"), -20])
	var r1 := str(map.countries[a].get("religion", ""))
	var r2 := str(map.countries[b].get("religion", ""))
	if r1 != r2 and map.religions.has(r1) and map.religions.has(r2):
		out.append([Loc.s("Outra religião", "Different religion"), -10 if map.religions[r1]["group"] == map.religions[r2]["group"] else -20])
	if economy:
		# APROXIMAÇÃO da fórmula da wiki: tamanho necessário = 3 × ((desenv. do alvo + 10) ÷ 2)² − 6; +30 a −90
		var need := 3.0 * pow((economy.development(b) + 10.0) / 2.0, 2.0) - 6.0
		var r := economy.development(a) / maxf(1.0, need)
		out.append([Loc.s("Base econômica", "Economic base"), roundi(clampf(30.0 * (r - 1.0) if r >= 1.0 else -90.0 * (1.0 - r), -90.0, 30.0))])
	if army:
		var rr := float(army.regiments(a)) / maxf(1.0, float(army.regiments(b)))
		out.append([Loc.s("Poder militar", "Military power"), roundi(clampf(20.0 * (rr - 1.0) if rr >= 1.0 else -40.0 * (1.0 - rr), -40.0, 20.0))])
	if hre and hre.is_member(b):
		out.append([Loc.s("Membro do Império", "Member of the Empire"), -25 if hre.is_member(a) else -75])
	if diplomacy.is_elector(b):
		out.append([Loc.s("É eleitor", "Is an elector"), -1000])
	if not diplomacy.subjects(b).is_empty():
		out.append([Loc.s("Tem súditos", "Has subjects"), -1000])
	if economy and economy.development(b) > _d("VASSALIZE_BASE_DEVELOPMENT_CAP", 100, "NCountry"):
		out.append([Loc.s("Mais de 100 de desenvolvimento", "More than 100 development"), -1000])
	if interests and cbs and not cbs._neighbors(a).has(b) and interests.vital.get(a, {}).keys().filter(func(p): return map.provinces[p]["owner"] == b).is_empty():
		out.append([Loc.s("Não é interesse estratégico", "Not a strategic interest"), -1000])
	for p in map.provinces_of(a):
		if b in p.get("cores", []):
			out.append([Loc.s("Temos núcleos deles", "We own their cores"), -1000])
			break
	return out


func _rank(t: String) -> int:
	return power.states.rank(t) if power.states else 2


func why_not_vassalize(a: String, b: String) -> String:
	if not diplomacy.overlord(a).is_empty():
		return Loc.s("Súditos não vassalizam", "Subjects cannot vassalize")
	if not diplomacy.overlord(b).is_empty():
		return Loc.s("Já é súdito", "Already a subject")
	if diplo:
		var w := diplo.eu4_why_not("vassalize", a, b)
		if w != "":
			return w
	return ""


func vassalize(a: String, b: String) -> bool:
	if why_not_vassalize(a, b) != "" or (b != power.player and sum(vassal_reasons(a, b)) <= 0.0):
		return false
	diplomacy.remove_relation("alliance", a, b)
	diplomacy.add_relation("vassal", a, b)
	return true


func why_not_break_vassal(a: String, b: String) -> String:
	var ov := diplomacy.overlord(b)
	if ov.is_empty() or str(ov[0]) != a or not (str(ov[1]) in ["vassal", "march"]):
		return Loc.s("Só vassalos", "Only vassals")
	return ""


func break_vassal(a: String, b: String) -> void:
	if why_not_break_vassal(a, b) != "":
		return
	if prestige:
		prestige.add(a, _d("BREAK_VASSAL_PRESTIGE_PENALTY", -25.0, "NCountry"))
	var high: bool = liberty != null and liberty.of(b) > 50.0
	diplomacy.release(b)
	if diplo and not high:
		diplo._add_timed(b, a, "vassal_abandoned")
	if war:
		war.add_truce(a, b, 5.0)


func why_not_march(a: String, b: String) -> String:
	var ov := diplomacy.overlord(b)
	if ov.is_empty() or str(ov[0]) != a or not (str(ov[1]) in ["vassal", "march"]):
		return Loc.s("Só vassalos", "Only vassals")
	if str(ov[1]) == "vassal" and economy and economy.development(b) > _d("MARCH_BASE_DEVELOPMENT_CAP", 200, "NCountry"):
		return Loc.clean(Loc.t("MARCHTOOLARGE_TITLE", "Marca grande demais"))
	return ""


func toggle_march(a: String, b: String) -> void:
	if why_not_march(a, b) != "":
		return
	var revoke: bool = str(diplomacy.overlord(b)[1]) == "march"
	diplomacy.set_subject_kind(b, "vassal" if revoke else "march")
	if revoke:
		if stability:
			stability.add(a, -1)
		if diplo:
			diplo._add_timed(b, a, "broke_march")
	if power:
		power.invalidate_all()


# ------------------------------------------------------------------ ameaçar com guerra
## Províncias que dá para exigir: do alvo, não a capital, não ocupadas, com núcleo/reivindicação nossa ou de súdito.
func threaten_targets(a: String, b: String) -> Array:
	var holders := [a]
	for s in diplomacy.subjects(a):
		holders.append(s[0])
	var out := []
	var cap := int(map.countries.get(b, {}).get("capital", -1))
	for p in map.provinces_of(b):
		var pid := int(p["id"])
		if pid == cap or (war and war.controller.has(pid)):
			continue
		for h in holders:
			if h in p.get("cores", []) or h in p.get("claims", []):
				out.append(pid)
				break
	return out


func why_not_threaten(a: String, b: String) -> String:
	if not diplomacy.overlord(a).is_empty():
		return Loc.s("Súditos não ameaçam", "Subjects cannot threaten war")
	var ob := diplomacy.overlord(b)
	if not ob.is_empty():
		return Loc.clean(Loc.f("THREATENWAR_THEY_SUBJECT", {"OVERLORD": map.country_name(str(ob[0]))}, "É súdito."))
	if war and war.has_truce(a, b):
		return Loc.clean(Loc.t("THREATENWAR_TRUCE", "Há trégua."))
	if war and (war.at_war(a) or war.hostile(a, b)):
		return Loc.s("Em guerra", "At war")
	if threaten_targets(a, b).is_empty():
		return Loc.clean(Loc.t("THREATENWAR_NO_ELIGIBLE", "Sem províncias que dê para exigir."))
	return ""


## A mais valiosa das províncias exigíveis (APROXIMAÇÃO: o EU4 deixa escolher).
func threaten_pick(a: String, b: String) -> int:
	var best := -1
	var bv := -1.0
	for pid in threaten_targets(a, b):
		var v := float(map.provinces[pid]["development"]) + (100.0 if a in map.provinces[pid].get("cores", []) else 0.0)
		if v > bv:
			bv = v
			best = pid
	return best


func _bloc_regiments(t: String) -> float:
	if army == null:
		return 1.0
	var s := float(army.regiments(t))
	for al in diplomacy.allies(t):
		s += float(army.regiments(al))
	for x in diplomacy.subjects(t):
		s += float(army.regiments(x[0]))
	return maxf(1.0, s)


func threaten_reasons(a: String, b: String, pid: int) -> Array:
	var out := [[Loc.s("Valor básico", "Base value"), -20]]
	if not (a in map.provinces[pid].get("cores", [])):
		out.append([Loc.s("Não é núcleo de quem ameaça", "Not a core of the threatening nation"), -20])
	var rel := _bloc_regiments(a) / _bloc_regiments(b)
	out.append([Loc.s("Força relativa das alianças", "Relative strength of alliances"),
			roundi(clampf((rel - _d("THREATEN_WAR_ALLIANCE_OFFSET", 1.5)) * _d("THREATEN_WAR_ALLIANCE_GRADIENT", 20), -100.0, 100.0))])
	if economy:
		var share := float(map.provinces[pid]["development"]) / maxf(1.0, economy.development(b))
		out.append([Loc.s("Valor da província", "Relative worth of province"), -roundi(clampf(200.0 * share, 1.0, 200.0))])
	if gave_in.has(b):
		var months := (clock.year * 12 + clock.month) - (int(gave_in[b]) / 10000 * 12 + (int(gave_in[b]) / 100) % 100)
		if months < 120:
			out.append([Loc.s("Cedeu a uma ameaça há pouco", "Recently gave in to threat"), mini(0, -120 + maxi(0, months))])
	return out


## Faz a ameaça: true se o alvo cedeu (senão começa a guerra).
func threaten(a: String, b: String) -> bool:
	if why_not_threaten(a, b) != "":
		return false
	var pid := threaten_pick(a, b)
	if pid < 0:
		return false
	if b != power.player and sum(threaten_reasons(a, b, pid)) > 0.0:
		var taker := a
		for h in [a] + diplomacy.subjects(a).map(func(x): return x[0]):
			if h in map.provinces[pid].get("cores", []) or h in map.provinces[pid].get("claims", []):
				taker = h
				break
		if coalition:
			var got: Dictionary = coalition._spread([[pid, minf(float(map.provinces[pid]["development"]),
					_d("AE_PROVINCE_CAP", 30)) * _d("AE_THREATEN_WAR", 1.0)]], a, {})
			for o in got:
				coalition.add_ae(o, a, got[o])
		map.set_owner_of(pid, taker)
		if prestige:
			prestige.add(b, -_d("THREATEN_WAR_PRESTIGE", 10, "NCountry"))
		if war:
			war.add_truce(a, b, _d("THREATEN_WAR_TRUCE_YEARS", 5, "NCountry"))
		gave_in[b] = _in_years(_d("THREATEN_WAR_TRUCE_YEARS", 5, "NCountry"))
		return true
	var cb := "cb_core" if a in map.provinces[pid].get("cores", []) else "cb_conquest"
	if war and diplo:
		diplo.declare_war_with(a, b, cb if cbs and cbs.cbs.has(cb) else "", [])
	return false


# ------------------------------------------------------------------ impor a paz
## A guerra em que `b` é o líder atacante (a primeira) ou {}.
func enforce_war(b: String) -> Dictionary:
	if war == null:
		return {}
	for w in war.wars.values():
		if not w["attackers"].is_empty() and w["attackers"][0] == b and not w.get("coalition", false):
			return w
	return {}


func why_not_enforce(a: String, b: String) -> String:
	var w := enforce_war(b)
	if w.is_empty():
		return Loc.s("Não lidera um ataque", "Not leading an offensive war")
	if a in w["attackers"] or a in w["defenders"]:
		return Loc.s("Já estamos nessa guerra", "Already in that war")
	if war.has_truce(a, b):
		return Loc.clean(Loc.t("ENFORCEPEACE_TRUCE", "Há trégua."))
	var d: String = w["defenders"][0]
	var need := 0.0 if (hre and diplomacy.emperor == a and hre.is_member(d)) else 100.0
	var op: float = diplo.opinion(d, a) if diplo else 0.0
	if op < need:
		return Loc.clean(Loc.f("ENFORCEPEACE_LOW_RELATION", {"WHO": map.country_name(d), "NEED": str(roundi(need)), "VAL": str(roundi(op))}, ""))
	if war.score(w) < -25.0:
		return Loc.clean(Loc.t("ENFORCEPEACE_NOINTERESTWHITEPEACE", "Não tem interesse na paz branca."))
	var wd := war.why_not_declare(a, b)
	if wd != "":
		return wd
	return ""


func enforce(a: String, b: String) -> bool:
	if why_not_enforce(a, b) != "":
		return false
	var w := enforce_war(b)
	var d: String = w["defenders"][0]
	var ours := _bloc_regiments(a)
	var theirs := 0.0
	for t in w["attackers"]:
		theirs += float(army.regiments(t)) if army else 0.0
	for t in w["defenders"]:
		ours += float(army.regiments(t)) if army else 0.0
	if diplo:
		diplo._add_timed(b, a, "enforced_peace_against")
		diplo._add_timed(d, a, "enforced_peace_for")
	if b != power.player and ours > theirs:
		war.white_peace(int(w["id"]))
		return true
	war.join_war(int(w["id"]), a, false)
	return false


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	# taxa das bases da frota
	if economy:
		for k in fleet.keys():
			var p: PackedStringArray = (k as String).split(">")
			if not map.owns_any(p[0]) or not map.owns_any(p[1]):
				fleet.erase(k)
				continue
			var fee := fleet_fee(p[0], p[1])
			economy.treasury[p[0]] = economy.money(p[0]) - fee
			economy.treasury[p[1]] = economy.money(p[1]) + fee
	var today := _today()
	for k in warned.keys():
		if int(warned[k]) <= today:
			warned.erase(k)
	for k in mil.keys():
		var q: PackedStringArray = (k as String).split(">")
		if not map.owns_any(q[0]) or not map.owns_any(q[1]):
			mil.erase(k)
			version += 1
