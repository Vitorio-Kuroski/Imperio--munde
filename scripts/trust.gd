class_name Trust
extends RefCounted
## Confiança entre países (wiki Diplomatic feedback#Trust; NDiplomacy). `of(a, b)` = quanto `a` confia em `b`, de 0 a 100.
##  - Sem registro, vale o equilíbrio: RIVAL_TRUST_EQUILIBRIUM (30) entre rivais, SUBJECT_TRUST_EQUILIBRIUM (70) entre
##    súdito e suserano, senão NORMAL_TRUST_EQUILIBRIUM (50). Com o tempo anda para o equilíbrio (`DRIFT_PER_YEAR` —
##    APROXIMAÇÃO: a velocidade não está nos arquivos); entre aliados e súditos não desce se estiver acima.
##  - Mudanças (`add`): atender um chamado às armas +10 (quem chamou), recusar −DISHONOR_CALL_TRUST_CALLER (20) com quem
##    chamou e −DISHONOR_CALL_TRUST (5) com todos os outros, declarar guerra −5 (cada inimigo), reivindicar o trono
##    −CLAIM_THRONE_TRUST (25), insultar −INSULT_TRUST (5), romper aliança −5, paz separada −TRUST_PENALTY_FOR_SEPARATE_PEACE
##    (10) dos que ficam na guerra do mesmo lado; efeito add_trust = { who value mutual } dos eventos.
##  - Efeitos: aceitação de aliança (`DiploActions.acceptance`: acima de 50 +0,5 por ponto, abaixo −2, 30 ou menos −1000),
##    desejo de liberdade (LIBERTY_DESIRE_TRUST −0,4 por ponto acima de 50), a IA não escolhe rival em quem confia mais de 80,
##    aliança com 30 ou menos de confiança se rompe (no mês).
##  - O jogador: a IA confia nele pelas mesmas regras (o EU4 mostra TRUST_HUMAN para a confiança do jogador nos outros).

signal changed

const DRIFT_PER_YEAR := 1.0

var map: MapView
var clock: GameClock
var diplomacy: Diplomacy
var rivals: Rivals                 # main.gd define
var values := {}                   # "A>B" -> confiança de A em B


func setup(m: MapView, c: GameClock, d: Diplomacy) -> void:
	map = m
	clock = c
	diplomacy = d
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NDiplomacy", k, def))


func equilibrium(a: String, b: String) -> float:
	if rivals and (rivals.is_rival(a, b) or rivals.is_rival(b, a)):
		return _d("RIVAL_TRUST_EQUILIBRIUM", 30.0)
	var oa: Array = diplomacy.overlord(a)
	var ob: Array = diplomacy.overlord(b)
	if (not oa.is_empty() and str(oa[0]) == b) or (not ob.is_empty() and str(ob[0]) == a):
		return _d("SUBJECT_TRUST_EQUILIBRIUM", 70.0)
	return _d("NORMAL_TRUST_EQUILIBRIUM", 50.0)


func of(a: String, b: String) -> float:
	return float(values.get(a + ">" + b, equilibrium(a, b)))


func add(a: String, b: String, v: float) -> void:
	if a == b or a == "" or b == "":
		return
	values[a + ">" + b] = clampf(of(a, b) + v, 0.0, 100.0)
	changed.emit()


## O país que chamou às armas perde ou ganha confiança no aliado (recusar: também os outros países conhecidos).
func honored_call(caller: String, ally: String) -> void:
	add(caller, ally, 10.0)


func dishonored_call(caller: String, ally: String) -> void:
	add(caller, ally, -_d("DISHONOR_CALL_TRUST_CALLER", 20.0))
	for t in map.countries:
		if t != caller and t != ally and map.owns_any(t):
			add(t, ally, -_d("DISHONOR_CALL_TRUST", 5.0))


func _on_month() -> void:
	var step := DRIFT_PER_YEAR / 12.0
	for k in values.keys():
		var p: PackedStringArray = (k as String).split(">")
		var a := p[0]
		var b := p[1]
		var eq := equilibrium(a, b)
		var v := float(values[k])
		var bonded: bool = b in diplomacy.allies(a) or eq == _d("SUBJECT_TRUST_EQUILIBRIUM", 70.0)
		if v > eq and not bonded:
			v = maxf(eq, v - step)
		elif v < eq:
			v = minf(eq, v + step)
		if absf(v - eq) < 0.001:
			values.erase(k)
		else:
			values[k] = v
	# aliança com 30 ou menos de confiança se rompe
	for r in diplomacy.relations.duplicate():
		if r["type"] != "alliance":
			continue
		var x: String = r["first"]
		var y: String = r["second"]
		if of(x, y) <= 30.0 or of(y, x) <= 30.0:
			diplomacy.remove_relation("alliance", x, y)


## Texto de nível da confiança (wiki: 90 "utterly" ... 0 "would not trust to die properly").
static func level_text(v: float) -> String:
	if v >= 90.0:
		return Loc.s("Confia totalmente", "Trusts utterly")
	if v >= 80.0:
		return Loc.s("Confia implicitamente", "Trusts implicitly")
	if v >= 70.0:
		return Loc.s("Acha muito confiável", "Finds highly trustworthy")
	if v >= 60.0:
		return Loc.s("Confia que cumpriremos os acordos", "Trusts us to uphold our bargains")
	if v >= 40.0:
		return Loc.s("Confia um pouco", "Willing to trust somewhat")
	if v >= 30.0:
		return Loc.s("Desconfia", "Views with distrust")
	if v >= 20.0:
		return Loc.s("Desconfia muito", "Deeply distrusts")
	if v >= 10.0:
		return Loc.s("Espera que quebremos todo acordo", "Expects us to break every deal")
	return Loc.s("Não confiaria em nós nem para morrer direito", "Would not trust us to die properly")
