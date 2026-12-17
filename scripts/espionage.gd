class_name Espionage
extends RefCounted
## Rede de espiões e apoio a rebeldes (NDiplomacy do EU4).
##  - Construir rede (BUILDSPYNETWORKTITLE): um diplomata no país-alvo soma por mês BUILD_SPY_NETWORK_SPEED
##    (1,5) × (1 + spy_offence + RIVAL_SPY_OFFENCE (0,25) contra um rival − global_spy_defence do alvo),
##    até 100 (SPYNETWORK_DIPLO). Sem diplomata a rede cai SPY_NETWORK_DECAY (1) por mês.
##    APROXIMAÇÃO: sem a perda pela distância das capitais (SPY_NETWORK_DISTANCE_EFFECT, unidade do motor)
##    e sem a descoberta dos espiões (BASE_SPY_DISCOVERY_CHANCE).
##  - Não se constrói em súditos (BUILDSPYNETWORK_NO_SUBJECTS: espie o suserano).
##  - Apoiar rebeldes (SUPPORTREBELSDESCDERIVED): gasta SUPPORT_REBELS_COST (30) da rede e, por
##    SUPPORT_REBELS_DURATION (5) anos, a facção de maior progresso do alvo avança SUPPORT_REBELS_EFFECT
##    (10%) mais rápido (`Rebels`, APROXIMAÇÃO: no EU4 é a chance de progresso do motor). Um apoiador por
##    facção (SUPPORTREBELSDESCALREADYPRESENTDESC); não nos próprios súditos (SUPPORT_REBELS_OVERLORD).
##  - Fabricar reivindicação (FABRICATECLAIMTITLE, FABRICATE_CLAIM_SELECT_DESC): numa província do alvo vizinha
##    das nossas ou de um súdito nosso, gasta da rede FABRICATE_CLAIM_COST (20) × (1 + FABRICATE_CLAIM_COST_
##    MODIFIER_PER_CLAIM (0,25) por reivindicação que já temos no alvo + fabricate_claims_cost) e a reivindicação
##    dura CLAIM_LOSE (25, NCountry) anos. Fora de guerra com o alvo (FABRICATECLAIMDESC_AT_WAR).
##    APROXIMAÇÃO: sem o acréscimo dentro do Sacro Império e sem o teto do custo (valores do motor).

signal changed

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var rivals: Rivals                  # main.gd define (RIVAL_SPY_OFFENCE)
var rebels: Rebels                  # main.gd define (apoiar rebeldes)
var network := {}                   # "espião>alvo" -> 0–100
var building := {}                  # espião -> [alvos com diplomata construindo]
var supported := {}                 # alvo -> {by, type, tag, until (ano × 12 + mês)}
var war: War                        # main.gd define (não fabricar em guerra)
var diplo: DiploActions             # main.gd define (diplomatas livres da IA)
var effects: Eu4Effects             # main.gd define (modificadores das ações secretas)
var discovery: Discovery            # main.gd define (roubar mapas)
var trade: Trade                    # main.gd define (justificar conflito comercial)
var cbs: CasusBelli                 # main.gd define (casus belli concedido)
var liberty: Liberty                # main.gd define (agitar pela liberdade)
var infiltrated := {}               # "espião>alvo" -> dia (Eu4Effects.day) em que a infiltração acaba
var claim_until := {}               # "pid|tag" -> mês (ano × 12 + mês) em que a reivindicação fabricada acaba


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	clock.month_passed.connect(_on_month)


var _defs := {}


func _d(k: String, def: float) -> float:
	if not _defs.has(k):
		_defs[k] = float(Eu4Data.define("NDiplomacy", k, def))
	return _defs[k]


func size(a: String, b: String) -> float:
	return float(network.get(a + ">" + b, 0.0))


func is_building(a: String, b: String) -> bool:
	return b in building.get(a, [])


func used_diplomats(a: String) -> int:
	return building.get(a, []).size()


## Ganho mensal da rede de a em b.
func rate(a: String, b: String) -> float:
	var off := _mod(a, "spy_offence") - _mod(b, "global_spy_defence")
	if rivals and rivals.is_rival(a, b):
		off += _d("RIVAL_SPY_OFFENCE", 0.25)
	return maxf(0.0, _d("BUILD_SPY_NETWORK_SPEED", 1.5) * (1.0 + off))


var _mods := {}                     # "tag|chave" -> valor; refeito todo ano (o do jogador todo mês) — desempenho


func _mod(t: String, k: String) -> float:
	var key := t + "|" + k
	if not _mods.has(key):
		_mods[key] = power.modifier(t, k)
	return float(_mods[key])


func why_not_build(a: String, b: String, free_diplomats: int) -> String:
	if a == b or not map.countries.has(b):
		return "?"
	if is_building(a, b):
		return ""                           # chamar o diplomata de volta
	var ov: Array = diplomacy.overlord(b) if diplomacy else []
	if not ov.is_empty():
		return Loc.f("BUILDSPYNETWORK_NO_SUBJECTS", {"OVERLORD": map.country_name(str(ov[0]))},
				"Não se constrói rede num súdito: espione o suserano.")
	if free_diplomats <= 0:
		return Loc.s("Sem diplomata livre", "No free diplomat")
	if size(a, b) >= 100.0:
		return Loc.s("A rede já está no máximo", "The network is already at maximum")
	return ""


func toggle_build(a: String, b: String) -> void:
	if is_building(a, b):
		building[a].erase(b)
	else:
		if not building.has(a):
			building[a] = []
		building[a].append(b)
	if a == power.player:
		changed.emit()


func tooltip(a: String, b: String) -> String:
	var t := Loc.clean(Loc.f("SPYNETWORK_DIPLO", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "SIZE": str(roundi(size(a, b)))},
			"Nossa rede de espiões tem tamanho $SIZE$ de 100."))
	if is_building(a, b):
		t += "\n" + Loc.clean(Loc.f("SPYNETWORK_OUTLINER_PLUS", {"AMT": ("%.2f" % rate(a, b)).replace(".", Loc.dec)},
				"Cresce $AMT$ por mês."))
	elif size(a, b) > 0.0:
		t += "\n" + Loc.clean(Loc.f("SPYNETWORK_OUTLINER_MINUS", {"AMT": ("%.2f" % _d("SPY_NETWORK_DECAY", 1.0)).replace(".", Loc.dec)},
				"Diminui $AMT$ por mês."))
	var ben := benefits_tooltip(a, b)
	if ben != "":
		t += "\n" + ben
	return t


# ------------------------------------------------------------------ apoiar rebeldes
func _now() -> int:
	return clock.year * 12 + clock.month


## Facção que seria apoiada: a de maior progresso que ainda não se levantou (ou a ativa, se só houver ela).
func target_faction(b: String) -> Dictionary:
	if rebels == null:
		return {}
	var best := {}
	for f in rebels.factions(b):
		if best.is_empty() or float(f["progress"]) > float(best["progress"]):
			best = f
	return best


func why_not_support(a: String, b: String) -> String:
	if a == b or not map.countries.has(b):
		return "?"
	var ov: Array = diplomacy.overlord(b) if diplomacy else []
	if not ov.is_empty() and str(ov[0]) == a:
		return Loc.t("SUPPORT_REBELS_OVERLORD", "Não se apoia rebeldes nos próprios súditos.")
	if supported.has(b) and int(supported[b]["until"]) > _now():
		return Loc.t("SUPPORTREBELSDESCALREADYPRESENTDESC", "Alguém já apoia esses rebeldes.")
	if target_faction(b).is_empty():
		return Loc.t("SUPPORTREBELSDESCNOREBELSDESC", "Não há rebeldes para apoiar.")
	var cost := _d("SUPPORT_REBELS_COST", 30.0)
	if size(a, b) < cost:
		return Loc.clean(Loc.f("SPYNETWORKTOOSMALL", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "AMOUNT": str(roundi(cost))},
				"A rede de espiões precisa ter pelo menos $AMOUNT$."))
	return ""


func support(a: String, b: String) -> bool:
	if why_not_support(a, b) != "":
		return false
	var f := target_faction(b)
	network[a + ">" + b] = size(a, b) - _d("SUPPORT_REBELS_COST", 30.0)
	supported[b] = {"by": a, "type": str(f["type"]), "tag": str(f["tag"]),
			"until": _now() + int(_d("SUPPORT_REBELS_DURATION", 5.0) * 12.0)}
	if a == power.player:
		changed.emit()
	return true


func support_tooltip(a: String, b: String) -> String:
	return Loc.clean(Loc.f("SUPPORTREBELSDESCDERIVED", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)),
			"COST": str(roundi(_d("SUPPORT_REBELS_COST", 30.0))), "AMT": str(roundi(_d("SUPPORT_REBELS_EFFECT", 10.0))),
			"YEARS": str(roundi(_d("SUPPORT_REBELS_DURATION", 5.0)))},
			"Gasta $COST$ da rede e a revolta avança $AMT$% mais rápido por $YEARS$ anos."))


## Multiplicador do progresso da revolta do tipo `t` (e país `tag`) no dono `o` (`Rebels._on_month`).
func progress_factor(o: String, t: String) -> float:
	var s: Variant = supported.get(o)
	if s is Dictionary and str(s["type"]) == t and int(s["until"]) > _now():
		return 1.0 + _d("SUPPORT_REBELS_EFFECT", 10.0) / 100.0
	return 1.0


func _on_month() -> void:
	var dec := _d("SPY_NETWORK_DECAY", 1.0)
	for k in network.keys():
		var p := (k as String).split(">")
		if not is_building(p[0], p[1]):
			network[k] = float(network[k]) - dec
			if float(network[k]) <= 0.0:
				network.erase(k)
	if clock.month == 1:
		_mods.clear()
	else:
		_mods.erase(power.player + "|spy_offence")
		_mods.erase(power.player + "|global_spy_defence")
	for a in building:
		for b in building[a]:
			network[a + ">" + b] = minf(100.0, size(a, b) + rate(a, b))
	for b in supported.keys():
		if int(supported[b]["until"]) <= _now():
			supported.erase(b)
	_ai()
	for k in claim_until.keys():
		if int(claim_until[k]) <= _now():
			var kp := (k as String).split("|")
			var pid := int(kp[0])
			var o := str(map.provinces[pid].get("owner", ""))
			# vale enquanto a província é nossa ou estamos em guerra com o dono (mantém o prazo original)
			if o == kp[1] or (war and o != "" and not war.war_between(kp[1], o).is_empty()):
				continue
			remove_claim(kp[1], pid)
	if building.has(power.player):
		changed.emit()


# ------------------------------------------------------------------ reivindicações
## Temporárias e permanentes (wiki do EU4, Claim): `p["claims"]` tem todas, `p["permanent_claims"]` só as
## permanentes (não acabam, núcleo 25% mais barato em vez de 10%); as temporárias acabam em CLAIM_LOSE (25)
## anos (`claim_until`). Somem com o núcleo criado ou se o país deixa de existir. Quem reivindica (ou tem
## núcleo) em terra de outro tem opinião pior do dono: have_claim −10 ou have_core −20 (`grudge`).
var claims_version := 0
var _grudge := {}                   # "A>B" -> "have_claim" / "have_core"
var _grudge_key := ""


func add_claim(a: String, pid: int, permanent := false) -> void:
	var p: Dictionary = map.provinces[pid]
	if p.get("sea", false) or _is_core(a, p):
		return
	var cl: Array = p.get("claims", [])
	var key := "%d|%s" % [pid, a]
	if permanent:
		var pc: Array = p.get("permanent_claims", [])
		if not (a in pc):
			pc.append(a)
		p["permanent_claims"] = pc
		claim_until.erase(key)
	elif not (a in cl) or claim_until.has(key):      # nova, ou renova o prazo de uma temporária
		claim_until[key] = _now() + int(_claim_years() * 12.0)
	if not (a in cl):
		cl.append(a)
	p["claims"] = cl
	claims_version += 1


func remove_claim(a: String, pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	p.get("claims", []).erase(a)
	p.get("permanent_claims", []).erase(a)
	claim_until.erase("%d|%s" % [pid, a])
	claims_version += 1


## O país deixou de existir: as reivindicações dele somem.
func forget_claims(a: String) -> void:
	for p in map.provinces:
		if a in p.get("claims", []):
			remove_claim(a, int(p["id"]))


## "have_core", "have_claim" ou "": o que pesa na opinião de `a` sobre `b` (dono da terra). O núcleo não soma
## com a reivindicação, e o número de províncias não muda o valor.
func grudge(a: String, b: String) -> String:
	var key := "%d|%d" % [map.owner_version, claims_version]
	if key != _grudge_key:
		_grudge_key = key
		_grudge.clear()
		for p in map.provinces:
			var o := str(p.get("owner", ""))
			if o == "" or p.get("sea", false):
				continue
			for t in p.get("claims", []):
				if t != o and not _grudge.has(t + ">" + o):
					_grudge[t + ">" + o] = "have_claim"
			for t in p.get("cores", []):
				if t != o:
					_grudge[t + ">" + o] = "have_core"
	return str(_grudge.get(a + ">" + b, ""))


## " (permanente)" ou " (até 11 November 1469)" para a dica do escudo na tela da província.
func claim_text(a: String, pid: int) -> String:
	if a in map.provinces[pid].get("permanent_claims", []):
		return Loc.s(" (permanente)", " (permanent)")
	var k := "%d|%s" % [pid, a]
	if not claim_until.has(k):
		return ""
	var m := int(claim_until[k]) - 1
	return Loc.s(" (até %s)", " (until %s)") % Loc.date(m / 12, m % 12 + 1, 1)


# ------------------------------------------------------------------ fabricar reivindicação
## Reivindicações (e núcleos) que `a` já tem em províncias de `b`.
func claims_on(a: String, b: String) -> int:
	var n := 0
	for p in map.provinces_of(b):
		if a in p.get("claims", []):
			n += 1
	return n


func fabricate_cost(a: String, b: String) -> float:
	return clampf(_d("FABRICATE_CLAIM_COST", 20.0) * (1.0 + _d("FABRICATE_CLAIM_COST_MODIFIER_PER_CLAIM", 0.25)
			* claims_on(a, b) + power.modifier(a, "fabricate_claims_cost")), 2.0, 90.0)     # limites da wiki (Claim)


## Dica do custo (FABRICATE_CLAIM_ENTRY_TT com FABRICATE_CLAIM_BASE e FABRICATE_ALREADY_CLAIMS).
func fabricate_cost_tooltip(a: String, b: String) -> String:
	var base := _d("FABRICATE_CLAIM_COST", 20.0)
	var why := Loc.clean(Loc.f("FABRICATE_CLAIM_BASE", {"VAL": str(roundi(base))}, "O custo de fabricar se baseia em:\nCusto básico: $VAL$\n"))
	var n := claims_on(a, b)
	if n > 0:
		why += "\n" + Loc.clean(Loc.f("FABRICATE_ALREADY_CLAIMS", {"CLAIM": str(n),
				"VAL": "+%s%%" % ("%.1f" % (n * _d("FABRICATE_CLAIM_COST_MODIFIER_PER_CLAIM", 0.25) * 100.0)).replace(".", Loc.dec)},
				"Já temos $CLAIM$ reivindicações: $VAL$\n"))
	var m := power.modifier(a, "fabricate_claims_cost")
	if m != 0.0:
		why += "\n%s: %+d%%" % [Loc.modifier("fabricate_claims_cost", "Custo de fabricar reivindicações"), roundi(m * 100.0)]
	return Loc.clean(Loc.f("FABRICATE_CLAIM_ENTRY_TT", {"VAL": str(roundi(fabricate_cost(a, b))), "WHY": why.strip_edges()},
			"Reduz a rede de espiões em $VAL$ por:\n$WHY$"))


## Países cujas províncias contam como nossas para a vizinhança: nós e os nossos súditos.
func _ours(a: String) -> Array:
	var r := [a]
	if diplomacy:
		for sv in diplomacy.subjects(a):
			r.append(str(sv[0]))
	return r


## Províncias de `b` onde `a` pode fabricar (vizinhas das nossas ou dos súditos, sem núcleo/reivindicação nossos).
func candidates(a: String, b: String) -> Array:
	var ours := _ours(a)
	var r := []
	for p in map.provinces_of(b):
		if why_not_at(a, int(p["id"]), ours) == "":
			r.append(int(p["id"]))
	return r


var _strait_map := {}
var _strait_ready := false


## Estreitos (map.adjacencies) por província, montado uma vez.
func _straits() -> Dictionary:
	if not _strait_ready:
		_strait_ready = true
		for adj in map.adjacencies:
			var x := int(adj.get("from", -1))
			var y := int(adj.get("to", -1))
			if x < 0 or y < 0 or x >= map.provinces.size() or y >= map.provinces.size():
				continue
			for pair in [[x, y], [y, x]]:
				if not _strait_map.has(pair[0]):
					_strait_map[pair[0]] = []
				_strait_map[pair[0]].append(pair[1])
	return _strait_map


## Vizinhas por estreito ou por uma única zona de mar (wiki do EU4, Claim#Fabrication), montado uma vez.
var _across := {}


func _near() -> Dictionary:
	if _across.is_empty():
		for pid in _straits():
			_across[pid] = _strait_map[pid].duplicate()
		for s in map.provinces:
			if not s.get("sea", false):
				continue
			var coast := []
			for n in s.get("neighbors", []):
				if not map.provinces[int(n)].get("sea", false):
					coast.append(int(n))
			for x in coast:
				var l: Array = _across.get_or_add(x, [])
				for y in coast:
					if x != y and not (y in l):
						l.append(y)
	return _across


## Há província de `b` onde `a` pode fabricar? (parte das nossas fronteiras; mais rápido que `candidates`)
func has_candidate(a: String, b: String) -> bool:
	var ours := _ours(a)
	var seen := {}
	for t in ours:
		for p in map.provinces_of(t):
			var pid := int(p["id"])
			for n in p.get("neighbors", []) + _near().get(pid, []):
				var q := int(n)
				if seen.has(q):
					continue
				seen[q] = true
				if str(map.provinces[q].get("owner", "")) == b and why_not_at(a, q, ours) == "":
					return true
	return false


func _is_core(a: String, p: Dictionary) -> bool:
	return a in p.get("cores", [p["owner"]])


## Motivo de não poder fabricar em `pid` ("" = pode; não olha a rede).
func why_not_at(a: String, pid: int, ours := []) -> String:
	if pid < 0 or pid >= map.provinces.size():
		return Loc.t("FABRICATE_NO_PROVINCE", "Nenhuma província escolhida")
	var p: Dictionary = map.provinces[pid]
	var o := str(p.get("owner", ""))
	if p.get("sea", false) or o == "" or o == a:
		return Loc.t("FABRICATE_NO_PROVINCE", "Nenhuma província escolhida")
	if _is_core(a, p):
		return Loc.t("FABRICATE_HAVE_CORE", "Já é um núcleo nosso.")
	if a in p.get("claims", []):
		return Loc.t("FABRICATE_HAVE_CLAIM", "Já é uma reivindicação nossa.")
	if ours.is_empty():
		ours = _ours(a)
	for n in p.get("neighbors", []):
		var q: Dictionary = map.provinces[int(n)]
		if not q.get("sea", false) and str(q.get("owner", "")) in ours:
			return ""
	for other in _near().get(pid, []):
		if str(map.provinces[other].get("owner", "")) in ours:
			return ""
	return Loc.t("FABRICATECLAIMDESC", "Fabrique uma reivindicação numa província vizinha.")


## Motivo de não poder começar a fabricar contra `b` (a ação da aba Diplomacia).
func why_not_fabricate(a: String, b: String) -> String:
	if a == b or not map.countries.has(b):
		return "?"
	if war and not war.war_between(a, b).is_empty():
		return Loc.t("FABRICATECLAIMDESC_AT_WAR", "Não se fabrica reivindicação contra quem está em guerra conosco.")
	var cost := fabricate_cost(a, b)
	if size(a, b) < cost:
		return Loc.clean(Loc.f("SPYNETWORKTOOSMALL", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "AMOUNT": str(roundi(cost))},
				"A rede de espiões precisa ter pelo menos $AMOUNT$."))
	if candidates(a, b).is_empty():
		return Loc.t("FABRICATECLAIMDESC_NOPROV", "Não há província vizinha onde fabricar uma reivindicação.")
	return ""


func why_not_fabricate_at(a: String, pid: int) -> String:
	var why := why_not_at(a, pid)
	if why != "":
		return why
	return why_not_fabricate(a, str(map.provinces[pid]["owner"]))


## Texto da confirmação (CONFIRMFABRICATECLAIMDESC + FABRICATE_CLAIM_SELECT_DESC).
func fabricate_text(a: String, pid: int) -> String:
	var b := str(map.provinces[pid]["owner"])
	var prov := str(map.provinces[pid]["name"])
	return Loc.clean(Loc.f("CONFIRMFABRICATECLAIMDESC", {"PROV": prov}, "Fabricar uma reivindicação em $PROV$?")) + "\n\n" \
			+ Loc.clean(Loc.f("FABRICATE_CLAIM_SELECT_DESC", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)),
			"COST": str(roundi(fabricate_cost(a, b))), "PROV": prov, "YEARS": str(roundi(_claim_years()))},
			"A rede de espiões diminui $COST$ e ganhamos uma reivindicação em $PROV$ por $YEARS$ anos."))


func _claim_years() -> float:
	return float(Eu4Data.define("NCountry", "CLAIM_LOSE", 25.0))


func fabricate(a: String, pid: int, checked := false) -> bool:
	if not checked and why_not_fabricate_at(a, pid) != "":
		return false
	var b := str(map.provinces[pid]["owner"])
	network[a + ">" + b] = size(a, b) - fabricate_cost(a, b)
	add_claim(a, pid)
	if a == power.player:
		changed.emit()
	return true


# ------------------------------------------------------------------ benefícios da rede
## SPYNETWORK_BENEFITS: AE −30%, cerco +20% e tecnologia −5% por nível que o alvo está à frente
## (até −30%), proporcionais ao tamanho da rede (APROXIMAÇÃO: a escala é do motor).
func ae_factor(taker: String, observer: String) -> float:
	return 1.0 + _d("SPY_NETWORK_AE_EFFECT", -0.3) * size(taker, observer) / 100.0


func siege_bonus(a: String, b: String) -> float:
	return _d("SPY_NETWORK_SIEGE_EFFECT", 0.2) * size(a, b) / 100.0


func _tech_bonus_from(a: String, b: String, cat: String) -> float:
	var ahead := power.tech(b, cat) - power.tech(a, cat)
	if ahead <= 0:
		return 0.0
	return maxf(_d("SPY_NETWORK_TECH_EFFECT_MAX", -0.3), _d("SPY_NETWORK_TECH_EFFECT", -0.05) * ahead) * size(a, b) / 100.0


## Redução do custo da tecnologia `cat`: só a maior de todas as redes vale (SPYNETWORK_BENEFITS_TECH).
func tech_bonus(a: String, cat: String) -> float:
	var best := 0.0
	if network.is_empty() or not _can_study(a):
		return best
	for k in network:
		var kp := (k as String).split(">")
		if kp[0] == a and map.countries.has(kp[1]):
			best = minf(best, _tech_bonus_from(a, kp[1], cat))
	return best


var _study := {}                    # tag -> [ano×12+mês, liberado] (may_study_technology, dip 9)


func _can_study(a: String) -> bool:
	var c: Variant = _study.get(a)
	if c == null or int(c[0]) != _now():
		c = [_now(), unlocked(a, "may_study_technology")]
		_study[a] = c
	return bool(c[1])


func benefits_tooltip(a: String, b: String) -> String:
	if size(a, b) <= 0.0:
		return ""
	var who := map.country_name(b)
	var lines := [Loc.t("SPYNETWORK_BENEFITS", "Isso nos dá:")]
	lines.append(Loc.clean(Loc.f("SPYNETWORK_BENEFITS_AE", {"AMT": "%+.1f%%" % ((ae_factor(a, b) - 1.0) * 100.0), "WHO": who},
			"  $AMT$ de expansão agressiva com $WHO$")).replace(".", Loc.dec))
	lines.append(Loc.clean(Loc.f("SPYNETWORK_BENEFITS_SIEGE", {"AMT": "%+.1f%%" % (siege_bonus(a, b) * 100.0), "WHO": who},
			"  $AMT$ de capacidade de cerco contra $WHO$")).replace(".", Loc.dec))
	for cat in (["adm", "dip", "mil"] if _can_study(a) else []):
		var t := _tech_bonus_from(a, b, cat)
		if t < 0.0:
			lines.append(Loc.clean(Loc.f("SPYNETWORK_BENEFITS_TECH_" + cat.to_upper(), {"AMT": "%.1f%%" % (t * 100.0)},
					"$AMT$ no custo da tecnologia")).replace(".", Loc.dec))
	lines.append(Loc.t("SPYNETWORK_BENEFITS_TECH", "Só a maior redução de custo de tecnologia entre as redes vale."))
	return "\n".join(lines)


# ------------------------------------------------------------------ IA
const AI_MAX_CLAIMS := 2            # a IA não fabrica mais que isso num mesmo país (APROXIMAÇÃO)
## IA (cada país uma vez por ano, no seu mês; APROXIMAÇÃO das prioridades da IA do EU4): fabrica uma
## reivindicação na província possível de maior desenvolvimento de cada rede que já paga o custo; com um
## diplomata livre, constrói rede num rival vizinho (onde poderá fabricar); chama de volta com a rede cheia
## ou quando o alvo deixa de ser rival.
func _ai() -> void:
	var m := clock.month - 1
	var by_spy := {}
	for k in network:
		var kp := (k as String).split(">")
		if not by_spy.has(kp[0]):
			by_spy[kp[0]] = []
		by_spy[kp[0]].append(kp[1])
	for tag in map.countries:
		if tag == power.player or not power.state.has(tag) or absi(hash(tag)) % 12 != m or not map.owns_any(tag):
			continue
		for tb in by_spy.get(tag, []):
			var kp := [tag, tb]
			if not map.countries.has(kp[1]) or size(tag, kp[1]) < _d("FABRICATE_CLAIM_COST", 20.0) * 0.5 					or claims_on(tag, kp[1]) >= AI_MAX_CLAIMS or size(tag, kp[1]) < fabricate_cost(tag, kp[1]) 					or (war and not war.war_between(tag, kp[1]).is_empty()):
				continue
			var best := -1
			for pid in candidates(tag, kp[1]):
				if best < 0 or float(map.provinces[pid]["development"]) > float(map.provinces[best]["development"]):
					best = pid
			if best >= 0:
				fabricate(tag, best, true)
		for tb in by_spy.get(tag, []):
			_ai_covert(tag, tb)
		for b in building.get(tag, []).duplicate():
			if size(tag, b) >= 100.0 or rivals == null or not rivals.is_rival(tag, b):
				building[tag].erase(b)
		if diplo == null or rivals == null or not building.get(tag, []).is_empty() or diplo.free_diplomats(tag) <= 0:
			continue
		for b in rivals.of(tag):
			if map.countries.has(b) and why_not_build(tag, b, diplo.free_diplomats(tag)) == "" and has_candidate(tag, b):
				toggle_build(tag, b)
				break


## IA: com a rede num rival, usa uma ação secreta liberada (a primeira de `AI_COVERT` que pode) guardando o
## custo de fabricar enquanto ainda quer reivindicações; sabotar recrutamento só em guerra com ele
## (APROXIMAÇÃO das prioridades da IA do EU4).
const AI_STEAL_MIN := 5      # províncias que a região roubada tem de render para a IA roubar mapas (APROXIMAÇÃO)
const AI_COVERT := ["sow_discontent", "sabotage_recruitment", "sabotage_reputation", "slander_merchants", "corrupt_officials"]


func _ai_covert(tag: String, b: String) -> void:
	if rivals == null or not rivals.is_rival(tag, b) or not map.countries.has(b) or effects == null:
		return
	var keep := 0.0 if claims_on(tag, b) >= AI_MAX_CLAIMS else fabricate_cost(tag, b)
	var at_war := war != null and not war.war_between(tag, b).is_empty()
	# conflito comercial: o casus belli contra o rival que nos tira poder comercial
	if size(tag, b) - _d("JUSTIFY_TRADE_CONFLICT_COST", 10.0) >= keep and why_not_justify(tag, b) == "":
		justify(tag, b)
		return
	# mapas: só quando a região rende pelo menos AI_STEAL_MIN províncias; rival do mesmo grupo
	# tecnológico conhece quase o mesmo mapa (a descoberta se espalha pelo grupo) e não é visto (desempenho)
	if size(tag, b) - _d("STEAL_MAPS_COST", 50.0) >= keep and unlocked(tag, "may_steal_maps") 			and str(map.countries[tag].get("tech_group", "")) != str(map.countries[b].get("tech_group", "")):
		var st := steal_target(tag, b)
		if not st.is_empty() and st[1].size() >= AI_STEAL_MIN:
			steal_maps(tag, b)
			return
	for act in AI_COVERT:
		if act == "sabotage_recruitment" and not at_war:
			continue
		if size(tag, b) - covert_cost(act) < keep:
			continue
		if why_not_covert(act, tag, b) == "":
			covert(act, tag, b)
			return


# ------------------------------------------------------------------ ações secretas com prazo
## Ações liberadas pelas tecnologias diplomáticas (`may_<ação>` nos unlocks de common/technologies/dip):
## gastam <AÇÃO>_COST da rede e põem no alvo o modificador estático do EU4 por <AÇÃO>_DURATION
## (em dias quando o defines.lua diz "days"; os outros, 60, em meses — APROXIMAÇÃO da unidade).
## Um por alvo de cada vez (…ALREADYPRESENT…). Infiltrar a administração tira a névoa do alvo para nós
## e os aliados de guerra (INFILTRATEDESC, `Discovery`).
const COVERT := {
	"slander_merchants": {"title": "SLANDERMERCHANTSTITLE", "pt": "Difamar mercadores", "desc": "SLANDERMERCHANTSDESCDERIVED",
		"already": "SLANDERMERCHANTSALREADYPRESENTDESC", "cost": "SLANDER_MERCHANTS_COST", "dur": "SLANDER_MERCHANTS_DURATION",
		"days": false, "mod": "merchants_slandered"},
	"sabotage_recruitment": {"title": "SABOTAGERECRUITMENTTITLE", "pt": "Sabotar recrutamento", "desc": "SABOTAGERECRUITMENTDESCDERIVED",
		"already": "SABOTAGERECRUITMENTALREADYPRESENT", "cost": "SABOTAGE_RECRUITMENT_COST", "dur": "SABOTAGE_RECRUITMENT_DURATION",
		"days": false, "mod": "recruitment_sabotaged"},
	"sow_discontent": {"title": "SOWDISCONTENTTITLE", "pt": "Semear descontentamento", "desc": "SOWDISCONTENTDESCDERIVED",
		"already": "SOWDISCONTENTALREADYPRESENT", "cost": "SOW_DISCONTENT_COST", "dur": "SOW_DISCONTENT_DURATION",
		"days": true, "mod": "discontent_sowed"},
	"sabotage_reputation": {"title": "SABOTAGETITLE", "pt": "Sabotar reputação", "desc": "SABOTAGEDESCDERIVED",
		"already": "SABOTAGEALREADYPRESENTDESC", "cost": "SABOTAGE_REPUTATION_COST", "dur": "SABOTAGE_REPUTATION_DURATION",
		"days": true, "mod": "reputation_sabotaged"},
	"corrupt_officials": {"title": "CORRUPTOFFICIALSTITLE", "pt": "Corromper funcionários", "desc": "CORRUPTOFFICIALSDESCDERIVED",
		"already": "CORRUPTOFFICIALSALREADYPRESENTDESC", "cost": "CORRUPT_OFFICIALS_COST", "dur": "CORRUPT_OFFICIALS_DURATION",
		"days": true, "mod": "corrupt_officials"},
	"infiltrate_administration": {"title": "INFILTRATETITLE", "pt": "Infiltrar a administração", "desc": "INFILTRATEDESC",
		"already": "", "cost": "INFILTRATE_ADMINISTRATION_COST", "dur": "INFILTRATE_ADMINISTRATION_DURATION",
		"days": false, "mod": ""}}
const COVERT_DEFAULTS := {"SLANDER_MERCHANTS_COST": 70.0, "SABOTAGE_RECRUITMENT_COST": 80.0, "SOW_DISCONTENT_COST": 80.0,
	"SABOTAGE_REPUTATION_COST": 60.0, "CORRUPT_OFFICIALS_COST": 25.0, "INFILTRATE_ADMINISTRATION_COST": 40.0,
	"SLANDER_MERCHANTS_DURATION": 60.0, "SABOTAGE_RECRUITMENT_DURATION": 60.0, "SOW_DISCONTENT_DURATION": 1825.0,
	"SABOTAGE_REPUTATION_DURATION": 1825.0, "CORRUPT_OFFICIALS_DURATION": 1825.0, "INFILTRATE_ADMINISTRATION_DURATION": 60.0}


## A tecnologia (ou um efeito) libera `may_<ação>`?
func unlocked(tag: String, flag: String) -> bool:
	if power.modifier(tag, flag) > 0.0:
		return true
	for cat in map.technologies:
		var lvl := power.tech(tag, cat) if power.state.has(tag) else 0
		for t in map.technologies[cat]:
			if int(t["level"]) <= lvl and flag in t.get("unlocks", []):
				return true
	return false


## Nível da tecnologia que libera `flag` (para o motivo), ou -1.
func _unlock_level(flag: String) -> Array:
	for cat in map.technologies:
		for t in map.technologies[cat]:
			if flag in t.get("unlocks", []):
				return [cat, int(t["level"])]
	return []


func covert_cost(action: String) -> float:
	var k: String = COVERT[action]["cost"]
	return _d(k, COVERT_DEFAULTS[k])


## Duração em dias do jogo.
func covert_days(action: String) -> int:
	var k: String = COVERT[action]["dur"]
	var v := _d(k, COVERT_DEFAULTS[k])
	return int(v) if COVERT[action]["days"] else roundi(v * 365.0 / 12.0)


func is_infiltrated(a: String, b: String) -> bool:
	return effects != null and int(infiltrated.get(a + ">" + b, -1)) > effects.day


## Alvos cuja névoa some para os países de `share` (Discovery).
func infiltrated_by(share: Dictionary) -> Dictionary:
	var out := {}
	for k in infiltrated:
		var kp := (k as String).split(">")
		if share.has(kp[0]) and is_infiltrated(kp[0], kp[1]):
			out[kp[1]] = true
	return out


func why_not_covert(action: String, a: String, b: String) -> String:
	if a == b or not map.countries.has(b) or effects == null:
		return "?"
	var info: Dictionary = COVERT[action]
	var flag := "may_" + action
	if not unlocked(a, flag):
		var lv := _unlock_level(flag)
		return Loc.s("Liberado na tecnologia %s %d", "Unlocked at %s technology %d") % [str(lv[0]).to_upper(), int(lv[1])] \
				if not lv.is_empty() else Loc.t("SOW_DISCONTENT_NOIDEA", "Falta a tecnologia.")
	if action == "infiltrate_administration":
		if is_infiltrated(a, b):
			return Loc.s("Já infiltramos a administração deles", "We already infiltrated their administration")
	elif effects.has_modifier(b, str(info["mod"])):
		return Loc.clean(Loc.f(str(info["already"]), {"TARGET": map.country_name(b)}, "Isso já está acontecendo com eles."))
	var cost := covert_cost(action)
	if size(a, b) < cost:
		return Loc.clean(Loc.f("SPYNETWORKTOOSMALL", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "AMOUNT": str(roundi(cost))},
				"A rede de espiões precisa ter pelo menos $AMOUNT$."))
	return ""


func _end_date(days: int) -> String:
	var d := Time.get_unix_time_from_datetime_dict({"year": clock.year, "month": clock.month, "day": clock.day}) + days * 86400
	var dt := Time.get_datetime_dict_from_unix_time(d)
	return Loc.date(int(dt["year"]), int(dt["month"]), int(dt["day"]))


func covert_tooltip(action: String, a: String, b: String) -> String:
	var info: Dictionary = COVERT[action]
	var days := covert_days(action)
	var desc := ""
	if str(info["mod"]) != "":
		desc = "\n".join(effects.modifier_lines(str(info["mod"])).map(func(x): return Loc.clean(x)))
	return Loc.clean(Loc.f(str(info["desc"]), {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "COST": str(roundi(covert_cost(action))),
			"DESC": desc, "DATE": _end_date(days)}, "Gasta $COST$ da rede de espiões:\n$DESC$\n\nAté $DATE$."))


func covert(action: String, a: String, b: String) -> bool:
	if why_not_covert(action, a, b) != "":
		return false
	network[a + ">" + b] = size(a, b) - covert_cost(action)
	var days := covert_days(action)
	if action == "infiltrate_administration":
		infiltrated[a + ">" + b] = effects.day + days
	else:
		effects.add_timed_modifier(b, str(COVERT[action]["mod"]), days)
	if a == power.player or b == power.player:
		changed.emit()
	return true


# ------------------------------------------------------------------ roubar mapas
## Roubar mapas (STEALMAPTITLE, may_steal_maps — dip 6): gasta STEAL_MAPS_COST (50) da rede e descobre as
## províncias que o alvo conhece e nós não numa região (STEALMAP_OFFDESC). APROXIMAÇÃO: o EU4 deixa escolher a
## região; aqui vai a que tem mais províncias novas.
## `known_only`: só regiões em que já conhecemos alguma província (Request to Share Maps).
func steal_target(a: String, b: String, known_only := false) -> Array:
	if discovery == null:
		return []
	var mine := discovery.known_of(a)
	var theirs := discovery.known_of(b)
	var by_reg := {}
	var seen := {}
	for i in mini(mine.size(), theirs.size()):
		var r := str(map.provinces[i].get("region", ""))
		if r == "":
			continue
		if mine[i] == 1:
			seen[r] = true
		elif theirs[i] == 1 and str(map.provinces[i]["owner"]) != a:
			if not by_reg.has(r):
				by_reg[r] = []
			by_reg[r].append(i)
	var best := ""
	for r in by_reg:
		if known_only and not seen.has(r):
			continue
		if best == "" or by_reg[r].size() > by_reg[best].size():
			best = r
	return [] if best == "" else [best, by_reg[best]]


func why_not_steal(a: String, b: String) -> String:
	if a == b or not map.countries.has(b):
		return "?"
	if not unlocked(a, "may_steal_maps"):
		var lv := _unlock_level("may_steal_maps")
		return Loc.s("Liberado na tecnologia %s %d", "Unlocked at %s technology %d") % [str(lv[0]).to_upper(), int(lv[1])] 				if not lv.is_empty() else "?"
	var cost := _d("STEAL_MAPS_COST", 50.0)
	if size(a, b) < cost:
		return Loc.clean(Loc.f("SPYNETWORKTOOSMALL", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "AMOUNT": str(roundi(cost))},
				"A rede de espiões precisa ter pelo menos $AMOUNT$."))
	if steal_target(a, b).is_empty():
		return Loc.s("Eles não conhecem nada que nós não conheçamos", "They know nothing we do not")
	return ""


func steal_tooltip(a: String, b: String) -> String:
	var t := Loc.t("STEALMAPDESC", "Rouba os mapas de uma região do alvo.")
	var st := steal_target(a, b)
	if not st.is_empty():
		var rname := Loc.t(str(st[0]), str(map.regions.get(st[0], {}).get("name", st[0])))
		t += "\n" + Loc.clean(Loc.f("STEALMAP_OFFDESC", {"ACTOR": map.country_name(a), "REGION": rname,
				"RECIPIENT_ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "NUM_PROVS": str(st[1].size()),
				"COST": str(roundi(_d("STEAL_MAPS_COST", 50.0)))},
				"$ACTOR$ conhecerá a região de $REGION$ ($NUM_PROVS$ províncias) por $COST$ da rede."))
	return t


func steal_maps(a: String, b: String) -> bool:
	if why_not_steal(a, b) != "":
		return false
	var st := steal_target(a, b)
	network[a + ">" + b] = size(a, b) - _d("STEAL_MAPS_COST", 50.0)
	for pid in st[1]:
		discovery.discover(a, int(pid))
	if a == power.player:
		changed.emit()
	return true


# ------------------------------------------------------------------ justificar conflito comercial
## Justificar conflito comercial (JUSTIFY_TRADE_CONFLICTTITLE): num nó onde temos mercador e ≥
## JUSTIFY_TRADE_CONFLICT_ACTOR_LIMIT (10%) do poder, o alvo precisa de ≥ JUSTIFY_TRADE_CONFLICT_LIMIT (20%);
## gasta JUSTIFY_TRADE_CONFLICT_COST (10) da rede e dá cb_trade_conflict pelos `months` dele (24).
func _trade_check(a: String, b: String) -> Dictionary:
	var lim := float(Eu4Data.define("NDiplomacy", "JUSTIFY_TRADE_CONFLICT_LIMIT", 0.2))
	var alim := float(Eu4Data.define("NDiplomacy", "JUSTIFY_TRADE_CONFLICT_ACTOR_LIMIT", 0.1))
	var best := {"ok": false, "max": -1.0, "ours": 0.0, "node": -1, "any": false}
	for i in (trade.merchants.get(a, []) if trade else []):
		var ours := trade.share(a, i)
		if ours < alim:
			continue
		var th := trade.share(b, i)
		if th > 0.0:
			best["any"] = true
		if th > float(best["max"]):
			best = {"ok": th >= lim, "max": th, "ours": ours, "node": int(i), "any": best["any"] or th > 0.0}
	best["lim"] = lim
	best["alim"] = alim
	return best


func why_not_justify(a: String, b: String) -> String:
	if a == b or not map.countries.has(b) or trade == null or cbs == null:
		return "?"
	if war and not war.war_between(a, b).is_empty():
		return Loc.t("JUSTIFY_TRADE_CONFLICT_DESC_AT_WAR", "Não se justifica conflito comercial contra quem está em guerra conosco.")
	if trade.merchants.get(a, []).is_empty():
		return Loc.t("JUSTIFY_TRADE_CONFLICT_NO_MERCAHNTS", "Precisamos de mercadores nos nós de comércio.")
	var c := _trade_check(a, b)
	if not c["ok"]:
		var who := map.country_name(b)
		if not c["any"]:
			return Loc.clean(Loc.f("JUSTIFY_TRADE_CONFLICT_NO_POWER", {"WHO": who, "OURVAL": "%d%%" % roundi(c["alim"] * 100.0)},
					"$WHO$ precisa ter poder comercial num nó com mercador nosso onde temos $OURVAL$."))
		return Loc.clean(Loc.f("JUSTIFY_TRADE_CONFLICT_LOW_POWER", {"WHO": who, "VAL": "%d%%" % roundi(c["lim"] * 100.0),
				"OURVAL": "%d%%" % roundi(c["alim"] * 100.0), "MAX": "%d%%" % roundi(c["max"] * 100.0),
				"NODE": Loc.t(str(trade.nodes[c["node"]]), str(trade.nodes[c["node"]])), "MAXOURS": "%d%%" % roundi(c["ours"] * 100.0)},
				"$WHO$ precisa de $VAL$ do poder num nó com mercador nosso; tem $MAX$ em $NODE$."))
	var cost := _d("JUSTIFY_TRADE_CONFLICT_COST", 10.0)
	if size(a, b) < cost:
		return Loc.clean(Loc.f("SPYNETWORKTOOSMALL", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)), "AMOUNT": str(roundi(cost))},
				"A rede de espiões precisa ter pelo menos $AMOUNT$."))
	if "cb_trade_conflict" in cbs.available(a, b):
		return Loc.s("Já temos esse casus belli", "We already have this casus belli")
	return ""


func justify_tooltip(a: String, b: String) -> String:
	return Loc.t("JUSTIFY_TRADE_CONFLICTDESC", "Justifique um conflito comercial contra quem ameaça o nosso comércio.") + "\n" \
			+ Loc.clean(Loc.f("JUSTIFY_TRADE_CONFLICT_SELECT_DESC", {"ADJ": Loc.t(b + "_ADJ", map.country_name(b)),
			"COST": str(roundi(_d("JUSTIFY_TRADE_CONFLICT_COST", 10.0)))},
			"Gasta $COST$ da rede de espiões e nos dá o casus belli de conflito comercial."))


func justify(a: String, b: String) -> bool:
	if why_not_justify(a, b) != "":
		return false
	network[a + ">" + b] = size(a, b) - _d("JUSTIFY_TRADE_CONFLICT_COST", 10.0)
	var months := 24
	for c in map.casus_belli:
		if str(c.get("id", "")) == "cb_trade_conflict":
			months = int(c.get("months", 24))
	cbs.grant(a, b, "cb_trade_conflict", roundi(months * 365.0 / 12.0))
	if a == power.player:
		changed.emit()
	return true


# ------------------------------------------------------------------ agitar pela liberdade
## Agitar pela liberdade (AGITATEFORLIBERTYTITLE, may_agitate_for_liberty — dip 27): num súdito de outro país,
## gasta AGITATE_FOR_LIBERTY_COST (90) da rede no suserano dele (não se constrói rede em súditos) e por
## AGITATE_FOR_LIBERTY_DURATION (60 meses) o desejo de liberdade dele sobe até +AGITATE_FOR_LIBERTY_DESIRE (25)
## (`Liberty`); um agitador por vez (AGITATEFORLIBERTYALREADYPRESENTDESC).
func _overlord_of(b: String) -> String:
	var ov: Array = diplomacy.overlord(b) if diplomacy else []
	return "" if ov.is_empty() else str(ov[0])


func why_not_agitate(a: String, b: String) -> String:
	if a == b or not map.countries.has(b) or liberty == null:
		return "?"
	if not unlocked(a, "may_agitate_for_liberty"):
		var lv := _unlock_level("may_agitate_for_liberty")
		return Loc.s("Liberado na tecnologia %s %d", "Unlocked at %s technology %d") % [str(lv[0]).to_upper(), int(lv[1])] if not lv.is_empty() else "?"
	var ov := _overlord_of(b)
	if ov == "" or ov == a:
		return Loc.t("AGITATEFORLIBERTYDESC", "Só em súditos de outros países.")
	if liberty.is_agitated(b):
		return Loc.t("AGITATEFORLIBERTYALREADYPRESENTDESC", "Alguém já agita pela liberdade deles.")
	var cost := _d("AGITATE_FOR_LIBERTY_COST", 90.0)
	if size(a, ov) < cost:
		return Loc.clean(Loc.f("SPYNETWORKTOOSMALL", {"ADJ": Loc.t(ov + "_ADJ", map.country_name(ov)), "AMOUNT": str(roundi(cost))},
				"A rede de espiões precisa ter pelo menos $AMOUNT$."))
	return ""


func agitate_tooltip(a: String, b: String) -> String:
	var months := int(_d("AGITATE_FOR_LIBERTY_DURATION", 60.0))
	return Loc.t("AGITATEFORLIBERTYDESC", "Convença o alvo a buscar a independência.") + "\n" + Loc.clean(Loc.f("AGITATEFORLIBERTYDESCDERIVED",
			{"LD": str(roundi(_d("AGITATE_FOR_LIBERTY_DESIRE", 25.0))), "DATE": _end_date(roundi(months * 365.0 / 12.0))},
			"O desejo de liberdade do alvo sobe $LD$ até $DATE$."))


func agitate(a: String, b: String) -> bool:
	if why_not_agitate(a, b) != "":
		return false
	var ov := _overlord_of(b)
	network[a + ">" + ov] = size(a, ov) - _d("AGITATE_FOR_LIBERTY_COST", 90.0)
	liberty.agitate(a, b, int(_d("AGITATE_FOR_LIBERTY_DURATION", 60.0)))
	if a == power.player:
		changed.emit()
	return true
