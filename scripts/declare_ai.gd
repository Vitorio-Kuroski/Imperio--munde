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
var mind: AIMind                   # main.gd define (atitudes e personalidade)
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
	clock.each(map.countries.keys(), _month_of.bind(base, easy_bonus))


func _month_of(tag: String, base: float, easy_bonus: float) -> void:
	if tag == power.player:
		return
	# a personalidade muda a vontade (até 1,75×) e a atitude sobre o alvo também (ATTITUDE_WILL)
	var roll := _rng.randf()
	if roll >= (base + easy_bonus) * 1.75 * 1.5:          # nem com todos os bônus: nem olha (desempenho)
		return
	if not _can_start(tag):
		return
	var will := mind.war_will(tag) if mind else 1.0
	if roll >= (base + easy_bonus) * will * 1.5:
		return
	var best := _best_target(tag)
	if best.is_empty():
		return
	if roll >= (base + (easy_bonus if best["easy"] else 0.0)) * will * float(best["will"]):
		return
	var cb: String = best["cb"]
	war.declare(tag, best["tag"], cb, cbs.war_goal_of(cb))


func _can_start(tag: String) -> bool:
	if not map.owns_any(tag) or not diplomacy.overlord(tag).is_empty() or war.at_war(tag):
		return false
	if stability and stability.of(tag) < 0:
		return false
	if economy and economy.is_bankrupt(tag):
		return false
	if war.favors and war.favors.is_preparing(tag):      # preparando para a guerra a pedido de um aliado
		return false
	if war_exhaustion and war_exhaustion.of(tag) >= MAX_EXHAUSTION:
		return false
	return true


## Vontade de atacar conforme a atitude (as descrições attitude_* do EU4); quem não está aqui não é atacado.
const ATTITUDE_WILL := {"hostile": 1.5, "rivalry": 1.25, "domineering": 1.25, "outraged": 1.25, "neutral": 0.5, "threatened": 0.5}


## Melhor alvo: {tag, cb, easy, ratio, will} ou {}.
func _best_target(tag: String) -> Dictionary:
	var best := {}
	for b in cbs._neighbors(tag):
		var t := str(b)
		if not map.owns_any(t) or war.why_not_declare(tag, t) != "":
			continue
		var will := float(ATTITUDE_WILL.get(mind.attitude(tag, t), 0.0)) if mind else 1.0
		if will <= 0.0:
			continue                          # não ataca quem vê como amigo, protegido ou aliado
		var s: Array = war.sides(tag, t)
		var ours := _side_regs(s[0])
		var theirs := maxi(1, _side_regs(s[1]))
		var ratio := float(ours) / float(theirs)
		if ratio < MIN_RATIO or (not best.is_empty() and ratio * will <= float(best["ratio"]) * float(best["will"])):
			continue
		var cb := cbs.best(tag, t)           # o casus belli é a parte cara: só nos alvos que valem
		if cb == "":
			continue
		var easy := ratio >= EASY_RATIO or (rivals != null and rivals.is_rival(tag, t))
		best = {"tag": t, "cb": cb, "easy": easy, "ratio": ratio, "will": will}
	return best
