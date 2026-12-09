class_name WarExhaustion
extends RefCounted
## Cansaço de guerra, regras do EU4:
##  - `value[tag]` de 0 a MAX_WAR_EXHAUSTION (20, NCountry); todo país começa com 0.
##  - Por mês += efeito `war_exhaustion` (ideias, políticas...: o "cansaço de guerra mensal" do EU4)
##    + modificador estático `peace` (−0,1) quando o país não está em guerra
##    + modificador estático `total_occupation` (+0,005) × % do desenvolvimento ocupado pelo inimigo
##      (0–100; APROXIMAÇÃO da escala: o EU4 aplica o modificador pelo motor).
##  - Perdas: +LOSS_PER_THOUSAND por 1000 homens perdidos em batalha (`Combat`) ou por atrito
##    (`Army`). APROXIMAÇÃO: o EU4 calcula esse ganho no motor, não está nos arquivos.
##  - Reduzir (`reduce`): PS_REDUCE_WAREXHAUSTION (75) pontos dip × (1 + reduce_war_exhaustion_cost)
##    tiram WAREXHAUSTION_REDUCTION (2).
##  - Efeitos: modificador estático `war_exhaustion` × cansaço (+1 de agitação, −1% de recuperação de
##    efetivo, −2% de produtos produzidos... por ponto), somados em `MonarchPower.modifier` fora do
##    cache, como a estabilidade.
##  - IA: reduz em guerra com cansaço ≥ AI_REDUCE_AT e, em paz, sempre que tem os pontos (APROXIMAÇÃO).
##  - Paz: a IA cansada aceita paz branca e ofertas com placar pior (`Peace.exhaustion_will`).

signal changed(tag: String)

## Ganho por 1000 homens perdidos (APROXIMAÇÃO: regra do motor do EU4).
const LOSS_PER_THOUSAND := 0.1
## A IA em guerra reduz a partir deste cansaço (fora de guerra, sempre que pode; APROXIMAÇÃO).
const AI_REDUCE_AT := 5.0
## Efeitos mostrados na aba (os de facções, sociedade militarizada... ficam de fora).
const TIP_KEYS := ["global_unrest", "manpower_recovery_speed", "sailors_recovery_speed", "siege_ability",
		"global_trade_goods_size_modifier", "global_regiment_recruit_speed", "global_ship_recruit_speed",
		"core_creation"]

var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War
var value := {}                  # tag -> cansaço de guerra
var last_change := {}            # tag -> mudança no último mês (seta da aba)
var _per_point := {}             # efeitos por ponto (modificador estático war_exhaustion)
var _peace := -0.1
var _occupation := 0.005
var _max := 20.0
var _losses := {}                # tag -> homens perdidos no mês (milhares)


func setup(m: MapView, c: GameClock, pw: MonarchPower, w: War) -> void:
	map = m
	clock = c
	power = pw
	war = w
	var st := Eu4Data.merged("common/static_modifiers")
	_per_point = _nums(st.get("war_exhaustion", []))
	if _per_point.is_empty():        # sem os dados importados: os principais efeitos do EU4
		_per_point = {"global_unrest": 1.0, "manpower_recovery_speed": -0.01, "siege_ability": -0.01,
				"global_trade_goods_size_modifier": -0.02}
	_peace = float(_nums(st.get("peace", [])).get("war_exhaustion", -0.1))
	_occupation = float(_nums(st.get("total_occupation", [])).get("war_exhaustion", 0.005))
	_max = float(Eu4Data.define("NCountry", "MAX_WAR_EXHAUSTION", 20.0))
	for t in map.countries:
		value[t] = 0.0
	pw.war_exhaustion = self
	clock.month_passed.connect(_on_month)


## Árvore [chave, valor] de um bloco -> {chave: número}.
static func _nums(tree: Variant) -> Dictionary:
	var out := {}
	if tree is Array:
		for kv in tree:
			if kv is Array and kv.size() == 2 and str(kv[1]).is_valid_float():
				out[str(kv[0])] = float(kv[1])
	return out


func of(tag: String) -> float:
	return float(value.get(tag, 0.0))


func max_value() -> float:
	return _max


func add(tag: String, v: float) -> void:
	value[tag] = clampf(of(tag) + v, 0.0, _max)
	power.invalidate(tag)
	if tag == power.player:
		changed.emit(tag)


## Perdas (em milhares de homens) de batalha ou atrito: somadas ao mês.
func add_losses(tag: String, thousands: float) -> void:
	if thousands > 0.0:
		_losses[tag] = float(_losses.get(tag, 0.0)) + thousands


## Parte de um efeito que vem do cansaço de guerra.
func effect(tag: String, key: String) -> float:
	var w := of(tag)
	return float(_per_point.get(key, 0.0)) * w if w > 0.0 else 0.0


func effects(tag: String) -> Dictionary:
	var out := {}
	var w := of(tag)
	if w <= 0.0:
		return out
	for k in _per_point:
		out[k] = float(_per_point[k]) * w
	return out


## % (0–100) do desenvolvimento do país ocupado por inimigos.
func occupied_pct(tag: String) -> float:
	var tot := 0.0
	var occ := 0.0
	for p in map.provinces_of(tag):
		var d := float(p["development"])
		tot += d
		var c := war.controller_of(int(p["id"])) if war else tag
		if c != "" and c != tag:
			occ += d
	return occ / tot * 100.0 if tot > 0.0 else 0.0


## Mudança mensal sem as perdas: [total, [[rótulo, valor]...]] (para a dica).
func monthly_parts(tag: String) -> Array:
	var parts := []
	var m := power.modifier(tag, "war_exhaustion") - effect(tag, "war_exhaustion")
	if m != 0.0:
		parts.append([Loc.s("Efeitos", "Modifiers"), m])
	var at_war := war != null and war.at_war(tag)
	if not at_war:
		parts.append([Loc.t("peace", Loc.s("Paz", "Peace")), _peace])
	else:
		var occ := occupied_pct(tag)
		if occ > 0.0:
			parts.append([Loc.t("total_occupation", Loc.s("Ocupação", "Occupation")), _occupation * occ])
	var tot := 0.0
	for p in parts:
		tot += float(p[1])
	return [tot, parts]


func reduce_cost(tag: String) -> int:
	return roundi(float(Eu4Data.define("NCountry", "PS_REDUCE_WAREXHAUSTION", 75)) \
			* maxf(0.0, 1.0 + power.power_cost(tag, "reduce_war_exhaustion_cost")))


func why_not_reduce(tag: String) -> String:
	if of(tag) <= 0.0:
		return Loc.s("Não há cansaço de guerra", "There is no war exhaustion")
	if power.points(tag, "dip") < reduce_cost(tag):
		return Loc.s("Faltam pontos diplomáticos (%d de %d)", "Not enough diplomatic power (%d of %d)") % [
				power.points(tag, "dip"), reduce_cost(tag)]
	return ""


func reduce(tag: String) -> bool:
	if why_not_reduce(tag) != "":
		return false
	power.state[tag]["points"]["dip"] -= reduce_cost(tag)
	add(tag, -float(Eu4Data.define("NCountry", "WAREXHAUSTION_REDUCTION", 2)))
	power.notify(tag)
	return true


static func fmt(v: float) -> String:
	return ("%.2f" % v).replace(".", Loc.dec)


func _on_month() -> void:
	for t in value:
		var old := of(t)
		var d := float(monthly_parts(t)[0]) + float(_losses.get(t, 0.0)) * LOSS_PER_THOUSAND
		if d != 0.0 and not (old <= 0.0 and d < 0.0):
			value[t] = clampf(old + d, 0.0, _max)
			power.invalidate(t)
		last_change[t] = of(t) - old
		if t == power.player and of(t) != old:
			changed.emit(t)
		elif t != power.player and _ai_wants_reduce(t):
			reduce(t)
	_losses.clear()


## IA: reduz quando o cansaço passa de AI_REDUCE_AT (em guerra) ou ainda sobra depois da paz.
## APROXIMAÇÃO: a decisão da IA do EU4 é do motor.
func _ai_wants_reduce(t: String) -> bool:
	var w := of(t)
	var step := float(Eu4Data.define("NCountry", "WAREXHAUSTION_REDUCTION", 2))
	if w < step:
		return false
	var at_war := war != null and war.at_war(t)
	return (w >= AI_REDUCE_AT or not at_war) and why_not_reduce(t) == ""
