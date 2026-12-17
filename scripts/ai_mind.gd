class_name AIMind
extends RefCounted
## O que a IA pensa (wiki do EU4, Artificial intelligence e Luck):
##  - Vantagens dos países da IA: modificador estático `ai_nation` (+1 diplomata, +1 general grátis, +25% na
##    recuperação de marinheiros); o atrito deles conta só o próprio exército (`Army._attrition`).
##  - Nações com sorte: as 8 primeiras da lista histórica que existem, são independentes do jogador e não são dele,
##    ganham o modificador estático `luck` e +1 em cada habilidade do governante. Refeito uma vez por ano.
##  - Personalidade (common/ai_personalities): sorteada pelos pesos do arquivo quando muda o governante.
##  - Atitude de um país sobre outro (`attitude`): as descrições vêm da localização (attitude_*); as regras são do motor
##    e aqui são APROXIMAÇÃO a partir dessas descrições.
##  - Entusiasmo de guerra (`enthusiasm`), de −100 a +100, com as constantes PEACE_* do NAI (APROXIMAÇÃO da soma).

const LUCKY_MAX := 8
## [nomes do mesmo país (vale o primeiro que existe), ano em que deixa ou começa a valer]
const LUCKY := [[["SPA", "CAS"], 0, 1700], [["TUR"], 0, 1700], [["RUS", "MOS"], 0, 9999], [["GBR", "ENG"], 0, 9999],
		[["FRA"], 0, 9999], [["HAB"], 0, 9999], [["PRU"], 1700, 9999], [["NED"], 0, 9999], [["POR"], 0, 1700],
		[["QNG", "MCH", "MJZ"], 0, 9999], [["BRA"], 0, 9999], [["SWE"], 0, 1700], [["PLC", "POL"], 0, 1700]]
## Peso da personalidade na vontade de declarar guerra (APROXIMAÇÃO: o uso é do motor).
const WAR_WILL := {"ai_militarist": 1.75, "ai_balanced": 1.0, "ai_colonialist": 0.8, "ai_diplomat": 0.7, "ai_capitalist": 0.6}
const FRIENDLY_OPINION := 50
const THREAT_RATIO := 2.5              # quantas vezes mais regimentos para ser ameaça
const DOMINATE_RATIO := 4.0            # quantas vezes mais desenvolvimento para querer dominar ou proteger

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var diplo: DiploActions
var war: War
var army: Army
var cbs: CasusBelli
var rivals: Rivals
var economy: Economy
var liberty: Liberty
var coalition: Coalition
var war_exhaustion: WarExhaustion
var interests: Interests              # main.gd define (atitude escolhida pelo jogador)
var lucky := {}                       # tag -> true
var _pers := {}                       # tag -> [governante, personalidade]
var _att := {}                        # "A>B" -> atitude (do mês)
var _mods := {}                       # bloco -> efeitos
var _rng := RandomNumberGenerator.new()


func setup(main: Node) -> void:
	for k in ["map", "clock", "power", "diplomacy", "diplo", "war", "army", "cbs", "rivals", "economy", "liberty",
			"coalition", "war_exhaustion"]:
		set(k, main.get(k))
	_rng.seed = 14441114
	clock.month_passed.connect(func():
		_att.clear()
		if clock.month == 1:
			refresh_lucky())


# ------------------------------------------------------------------ vantagens e sorte
func _block(name: String) -> Dictionary:
	if not _mods.has(name):
		_mods[name] = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get(name, []))
	return _mods[name]


## Efeitos somados em `MonarchPower._sum_mods`.
func modifiers(tag: String) -> Dictionary:
	if power == null or power.player == "" or tag == power.player:
		return {}
	var out := _block("ai_nation").duplicate()
	if lucky.has(tag):
		for k in _block("luck"):
			out[k] = float(out.get(k, 0.0)) + float(_mods["luck"][k])
	return out


func refresh_lucky() -> void:
	var old := lucky
	lucky = {}
	for e in LUCKY:
		if lucky.size() >= LUCKY_MAX:
			break
		if clock.year < int(e[1]) or clock.year >= int(e[2]):
			continue
		for t in e[0]:
			if map.owns_any(t):
				var ov: Array = diplomacy.overlord(t)
				if t != power.player and (ov.is_empty() or ov[0] != power.player):
					lucky[t] = true
				break
	for t in old.keys() + lucky.keys():
		if old.has(t) != lucky.has(t):
			power.invalidate(t)


# ------------------------------------------------------------------ personalidade
func personality(tag: String) -> String:
	if tag == power.player:
		return "human"
	var ruler := str(map.countries.get(tag, {}).get("monarch", {}).get("name", ""))
	var p: Array = _pers.get(tag, [])
	if not p.is_empty() and p[0] == ruler:
		return p[1]
	var all := Eu4Data.merged("common/ai_personalities")
	var w := {}
	var total := 0.0
	for id in all:
		if id == "human":
			continue
		w[id] = _weight(Estates.tget(all[id], "chance"), tag)
		total += w[id]
	var pick := "ai_balanced"
	var r := _rng.randf() * total
	for id in w:
		r -= w[id]
		if r <= 0.0 and w[id] > 0.0:
			pick = id
			break
	_pers[tag] = [ruler, pick]
	return pick


## factor × o factor de cada modifier cujas condições valem.
func _weight(tree: Variant, tag: String) -> float:
	if not (tree is Array):
		return 0.0
	var w := 1.0
	for kv in tree:
		if kv[0] == "factor":
			w *= float(str(kv[1]))
		elif kv[0] == "modifier" and kv[1] is Array:
			var f := 1.0
			var cond := []
			for x in kv[1]:
				if x[0] == "factor":
					f = float(str(x[1]))
				else:
					cond.append(x)
			if cbs.check(cond, tag, tag) == true:
				w *= f
	return w


func war_will(tag: String) -> float:
	return float(WAR_WILL.get(personality(tag), 1.0))


## Atitude de antes da guerra (durante ela é sempre hostil): para decidir se a IA quer o outro como súdito.
func attitude_before_war(a: String, b: String) -> String:
	if economy.development(a) >= economy.development(b) * DOMINATE_RATIO and diplomacy.overlord(b).is_empty() and _same_group(a, b):
		return "domineering"
	return attitude(a, b)


static func personality_name(id: String) -> String:
	match id:
		"ai_capitalist":
			return Loc.t(id, "Administrador")
		"ai_diplomat":
			return Loc.t(id, "Diplomata")
		"ai_militarist":
			return Loc.t(id, "Militarista")
		"ai_colonialist":
			return Loc.t(id, "Colonialista")
		"ai_balanced":
			return Loc.t(id, "Equilibrado")
	return Loc.t(id, "Jogador")


# ------------------------------------------------------------------ atitudes
## Como `a` vê `b`: "allied", "defensive", "friendly", "protective", "threatened", "domineering", "hostile",
## "rivalry", "outraged", "loyal", "disloyal", "rebellious", "overlord" ou "neutral".
func attitude(a: String, b: String) -> String:
	var key := a + ">" + b
	if not _att.has(key):
		_att[key] = _attitude(a, b)
	return _att[key]


func _attitude(a: String, b: String) -> String:
	var ov: Array = diplomacy.overlord(a)
	if not ov.is_empty() and ov[0] == b:
		if liberty and liberty.is_high(a):
			return "rebellious" if not liberty.supporters(a).is_empty() else "disloyal"
		return "loyal"
	var ob: Array = diplomacy.overlord(b)
	if not ob.is_empty() and ob[0] == a:
		return "overlord"
	if not war.war_between(a, b).is_empty():
		return "hostile"
	if interests and interests.manual.has(a + ">" + b):      # atitude escolhida (Manage Attitude)
		return str(interests.manual[a + ">" + b])
	if rivals.is_rival(a, b):
		return "rivalry"
	var op := diplo.opinion(a, b)
	if coalition and op < 0 and coalition.ae(a, b) >= coalition.threshold():
		return "outraged"
	if b in diplomacy.allies(a):
		# aliado só para se defender: cansado da guerra, no vermelho ou sem muita simpatia
		if op < FRIENDLY_OPINION or (war_exhaustion and war_exhaustion.of(a) >= 5.0) or economy.is_bankrupt(a):
			return "defensive"
		return "allied"
	var da := maxf(1.0, economy.development(a))
	var db := maxf(1.0, economy.development(b))
	var near: bool = cbs._neighbors(a).has(b)
	if not near:
		return "friendly" if op >= FRIENDLY_OPINION and _common_rival(a, b) else "neutral"
	if op >= FRIENDLY_OPINION or _common_rival(a, b) and op >= 0:
		return "protective" if da >= db * DOMINATE_RATIO else "friendly"
	if float(army.regiments(b)) >= float(maxi(1, army.regiments(a))) * THREAT_RATIO and op < FRIENDLY_OPINION and db > da:
		return "threatened"
	if _wants_land(a, b):
		return "hostile"
	if da >= db * DOMINATE_RATIO and ob.is_empty() and _same_group(a, b):
		return "domineering"
	return "neutral"


## `a` tem núcleo ou reivindicação em terra de `b`, ou é militarista e mais forte sem gostar dele.
func _wants_land(a: String, b: String) -> bool:
	if power.espionage and power.espionage.grudge(a, b) != "":
		return true
	return personality(a) == "ai_militarist" and diplo.opinion(a, b) < 0 and army.regiments(a) > army.regiments(b)


func _common_rival(a: String, b: String) -> bool:
	for r in rivals.of(a):
		if rivals.is_rival(b, r):
			return true
	return false


func _same_group(a: String, b: String) -> bool:
	var ca := str(map.cultures.get(str(map.countries[a].get("primary_culture", "")), {}).get("group", ""))
	return ca != "" and ca == str(map.cultures.get(str(map.countries[b].get("primary_culture", "")), {}).get("group", ""))


const NAMES := {"allied": "Aliado", "defensive": "Aliado defensivo", "friendly": "Amigável", "protective": "Protetor",
		"threatened": "Ameaçado", "domineering": "Dominador", "hostile": "Hostil", "rivalry": "Rivalidade", "outraged": "Indignado",
		"loyal": "Leal", "disloyal": "Desleal", "rebellious": "Rebelde", "overlord": "Suserano", "neutral": "Neutro"}
const DESC := {"allied": "Vê o outro como um aliado valioso.", "defensive": "Aliado só para se defender: não entra em guerras de ataque.",
		"friendly": "Aliado natural; deve procurar uma aliança.", "protective": "Quer proteger o outro, com uma garantia.",
		"threatened": "Teme pela própria independência e procura aliados.", "domineering": "Quer tornar o outro seu súdito.",
		"hostile": "Quer tomar terras do outro.", "rivalry": "Escolheu o outro como rival.",
		"outraged": "Indignado com as conquistas do outro; pode entrar numa coalizão.", "loyal": "Aceita o suserano.",
		"disloyal": "Não deve ajudar muito nas guerras.", "rebellious": "Deve declarar guerra de independência.",
		"overlord": "Vê o outro como seu súdito.", "neutral": "Sem interesse no outro."}


## "Atitude: Hostil — ..." de `a` sobre `b`, com a personalidade, para as dicas.
func text(a: String, b: String) -> String:
	if a == power.player:
		return ""
	var t := attitude(a, b)
	return Loc.s("Atitude: %s\n%s\nPersonalidade: %s", "Attitude: %s\n%s\nPersonality: %s") % [Loc.t("attitude_" + t, NAMES[t]),
			Loc.clean(Loc.f("attitude_%s_desc" % t, {"COUNTRY": map.country_name(a), "TARGET": map.country_name(b)}, DESC[t])),
			personality_name(personality(a))]


## O aliado da IA entra numa guerra de ataque de `starter`? (attitude_defensive: "unlikely to join in any wars of
## aggression")
func joins_offensive(ally: String, starter: String) -> bool:
	return ally == power.player or attitude(ally, starter) != "defensive"


# ------------------------------------------------------------------ entusiasmo de guerra
## Vontade de `tag` de continuar a guerra `w`, de −100 (quer sair) a +100: {parcela: valor}.
func enthusiasm_parts(w: Dictionary, tag: String) -> Dictionary:
	var out := {}
	var mine := "attackers" if tag in w["attackers"] else "defenders"
	var other := "defenders" if mine == "attackers" else "attackers"
	var us := 0.0
	var them := 0.0
	for a in army.armies.values():
		if a["tag"] in w[mine]:
			us += army.strength(a)
		elif a["tag"] in w[other]:
			them += army.strength(a)
	var d := (us - them) / maxf(1.0, us + them)
	out[Loc.s("Força dos exércitos", "Military strength")] = d * 5.0 * _ai("PEACE_MILITARY_STRENGTH_FACTOR", 10.0)
	out[Loc.s("Rumo da guerra", "Direction of the war")] = war.score_for(w, tag) * _ai("PEACE_WAR_DIRECTION_FACTOR", 0.5)
	if war_exhaustion:
		var we := war_exhaustion.of(tag)
		out[Loc.s("Cansaço de guerra", "War exhaustion")] = -we * _ai("PEACE_WAR_EXHAUSTION_FACTOR", 1.0) \
				- maxf(0.0, we - _ai("PEACE_HIGH_WAR_EXHAUSTION_THRESHOLD", 10.0)) * _ai("PEACE_HIGH_WAR_EXHAUSTION_FACTOR", 2.0)
	var late := war.months_since_start(w) - _ai("PEACE_TIME_MONTHS", 60.0)
	if late > 0.0:
		out[Loc.s("Duração da guerra", "Length of the war")] = -minf(50.0, late / 12.0 * _ai("PEACE_TIME_LATE_FACTOR", 1.0) * 5.0)
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap >= 0 and map.provinces[cap]["owner"] == tag and war.controller_of(cap) != tag:
		out[Loc.s("Capital ocupada", "Capital occupied")] = -5.0 * _ai("PEACE_CAPITAL_FACTOR", 5.0)
	if war.rebel_wars.has(tag):
		out[Loc.s("Rebeldes", "Rebels")] = -_ai("PEACE_REBELS_FACTOR", 20.0)
	if w.get("coalition", false) and mine == "attackers":
		out[Loc.s("Coalizão", "Coalition")] = _ai("PEACE_COALITION_FACTOR", 30.0)
	return out


func enthusiasm(w: Dictionary, tag: String) -> float:
	var s := 0.0
	var p := enthusiasm_parts(w, tag)
	for k in p:
		s += p[k]
	return clampf(s, -100.0, 100.0)


func enthusiasm_text(w: Dictionary, tag: String) -> String:
	var e := enthusiasm(w, tag)
	var word := Loc.clean(Loc.t("WAR_ENTHUSIASM_HIGH", "Alto") if e >= 34.0 else (Loc.t("WAR_ENTHUSIASM_LOW", "Baixo") if e <= -34.0 \
			else Loc.t("WAR_ENTHUSIASM_MEDIUM", "Médio")))
	var t := Loc.s("Entusiasmo de guerra de %s: %s (%+d)", "War enthusiasm of %s: %s (%+d)") % [map.country_name(tag), word, roundi(e)]
	var p := enthusiasm_parts(w, tag)
	for k in p:
		if absf(p[k]) >= 0.5:
			t += "\n%s: %+d" % [k, roundi(p[k])]
	return t


func _ai(k: String, def: float) -> float:
	return float(Eu4Data.define("NAI", k, def))
