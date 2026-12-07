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


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NDiplomacy", k, def))


func size(a: String, b: String) -> float:
	return float(network.get(a + ">" + b, 0.0))


func is_building(a: String, b: String) -> bool:
	return b in building.get(a, [])


func used_diplomats(a: String) -> int:
	return building.get(a, []).size()


## Ganho mensal da rede de a em b.
func rate(a: String, b: String) -> float:
	var off := power.modifier(a, "spy_offence") - power.modifier(b, "global_spy_defence")
	if rivals and rivals.is_rival(a, b):
		off += _d("RIVAL_SPY_OFFENCE", 0.25)
	return maxf(0.0, _d("BUILD_SPY_NETWORK_SPEED", 1.5) * (1.0 + off))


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
	for a in building:
		for b in building[a]:
			network[a + ">" + b] = minf(100.0, size(a, b) + rate(a, b))
	for b in supported.keys():
		if int(supported[b]["until"]) <= _now():
			supported.erase(b)
	if building.has(power.player):
		changed.emit()
