class_name DeclareAI
extends RefCounted
## IA que declara guerra (bloco NAI do defines.lua): a cada mês cada país da IA independente, em paz,
## tenta começar uma guerra com chance (AGGRESSIVENESS 200 + AGGRESSIVENESS_BONUS_EASY_WAR 300 se há uma
## guerra fácil) ÷ 10000 por tique diplomático, × TICKS_PER_MONTH (1,5: "each diplomatic tick (~1.5 times
## a month)"). Alvos: vizinhos por terra (`CasusBelli._neighbors`) contra quem `War.why_not_declare` deixa
## e há casus belli (`CasusBelli.best`; sem motivo a IA não declara). Guerra fácil = os regimentos do nosso
## lado (com os aliados, `War.sides`) passam EASY_RATIO × os do outro, ou o alvo é rival. Só declara se o
## nosso lado tem pelo menos MIN_RATIO × os regimentos do outro; escolhe o alvo de maior vantagem.
## APROXIMAÇÃO: sem os planos de conquista, ameaças e prioridades estratégicas da IA do EU4; não declara
## com estabilidade negativa, falida ou com cansaço ≥ MAX_EXHAUSTION.

const TICKS_PER_MONTH := 1.5
const EASY_RATIO := 2.0
const MIN_RATIO := 1.2
const MAX_EXHAUSTION := 5.0

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var war: War
var army: Army
var cbs: CasusBelli
var rivals: Rivals
var stability: Stability
var economy: Economy
var war_exhaustion: WarExhaustion
var _rng := RandomNumberGenerator.new()
var _regs := {}                    # tag -> regimentos (cache do mês)


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy, w: War, a: Army, cb: CasusBelli) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	war = w
	army = a
	cbs = cb
	_rng.seed = 14441112
	clock.month_passed.connect(_on_month)


func _ai(k: String, def: float) -> float:
	return float(Eu4Data.define("NAI", k, def))


func _r(tag: String) -> int:
	if not _regs.has(tag):
		_regs[tag] = army.regiments(tag)
	return int(_regs[tag])


func _side_regs(tags: Array) -> int:
	var n := 0
	for t in tags:
		n += _r(str(t))
	return n


func _on_month() -> void:
	_regs.clear()
	var base := _ai("AGGRESSIVENESS", 200.0) / 10000.0 * TICKS_PER_MONTH
	var easy_bonus := _ai("AGGRESSIVENESS_BONUS_EASY_WAR", 300.0) / 10000.0 * TICKS_PER_MONTH
	for tag in map.countries:
		if tag == power.player:
			continue
		var roll := _rng.randf()
		if roll >= base + easy_bonus:          # nem com o bônus: nem olha (desempenho)
			continue
		if not _can_start(tag):
			continue
		var best := _best_target(tag)
		if best.is_empty():
			continue
		if roll >= base + (easy_bonus if best["easy"] else 0.0):
			continue
		var cb: String = best["cb"]
		war.declare(tag, best["tag"], cb, cbs.war_goal_of(cb))


func _can_start(tag: String) -> bool:
	if not map.owns_any(tag) or not diplomacy.overlord(tag).is_empty() or war.at_war(tag):
		return false
	if stability and stability.of(tag) < 0:
		return false
	if economy and economy.is_bankrupt(tag):
		return false
	if war_exhaustion and war_exhaustion.of(tag) >= MAX_EXHAUSTION:
		return false
	return true


## Melhor alvo: {tag, cb, easy, ratio} ou {}.
func _best_target(tag: String) -> Dictionary:
	var best := {}
	for b in cbs._neighbors(tag):
		var t := str(b)
		if not map.owns_any(t) or war.why_not_declare(tag, t) != "":
			continue
		var s: Array = war.sides(tag, t)
		var ours := _side_regs(s[0])
		var theirs := maxi(1, _side_regs(s[1]))
		var ratio := float(ours) / float(theirs)
		if ratio < MIN_RATIO or (not best.is_empty() and ratio <= float(best["ratio"])):
			continue
		var cb := cbs.best(tag, t)           # o casus belli é a parte cara: só nos alvos que valem
		if cb == "":
			continue
		var easy := ratio >= EASY_RATIO or (rivals != null and rivals.is_rival(tag, t))
		best = {"tag": t, "cb": cb, "easy": easy, "ratio": ratio}
	return best
