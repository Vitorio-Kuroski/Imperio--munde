class_name Tradition
extends RefCounted
## Tradição militar (exército) e naval, regras do EU4:
##  - De 0 a 100. Em 1444 = soma dos add_army_tradition / add_navy_tradition do history/countries
##    até a data de início (Timúridas, Afeganistão... +20); os outros começam em 0.
##  - Por mês += (tradição anual − tradição × decaimento) ÷ 12: anual = efeito `army_tradition` /
##    `navy_tradition` (ideias, políticas, conselheiros...), decaimento = army_tradition_decay /
##    navy_tradition_decay dos valores básicos (5%) + efeitos.
##  - Batalhas em terra: cada lado ganha TRADITION_GAIN_LAND (20, NMilitary) × baixas que causou ÷
##    homens com que começou (até TRADITION_GAIN_LAND), × (1 + army_tradition_from_battle).
##    APROXIMAÇÃO: a fórmula do ganho em batalha é do motor do EU4.
##  - Efeitos: modificadores estáticos `army_tradition` / `navy_tradition` × tradição ÷ 100 (+25% de
##    moral, +10% de recuperação de efetivo, +5% de cerco... com 100), somados em
##    `MonarchPower.modifier` fora do cache, como o prestígio.
## A frota não existe: a tradição naval só decai e recebe os efeitos anuais.

signal changed(tag: String)

const MAX := 100.0
## Efeitos mostrados nas dicas (os de estamentos, tércios, sociedade militarizada ficam de fora).
const TIP_ARMY := ["land_morale", "recover_army_morale_speed", "manpower_recovery_speed", "siege_ability"]
const TIP_NAVY := ["naval_morale", "recover_navy_morale_speed", "trade_steering", "privateer_efficiency"]

var map: MapView
var clock: GameClock
var power: MonarchPower
var army := {}                   # tag -> tradição militar
var navy := {}                   # tag -> tradição naval
var _eff := {"army": {}, "navy": {}}     # efeitos com tradição 100
var _decay := {"army": 0.05, "navy": 0.05}


func setup(m: MapView, c: GameClock, pw: MonarchPower) -> void:
	map = m
	clock = c
	power = pw
	var st := Eu4Data.merged("common/static_modifiers")
	for k in ["army", "navy"]:
		_eff[k] = WarExhaustion._nums(st.get(k + "_tradition", []))
	if _eff["army"].is_empty():   # sem os dados importados: os principais efeitos do EU4
		_eff["army"] = {"land_morale": 0.25, "recover_army_morale_speed": 0.1, "manpower_recovery_speed": 0.1,
				"siege_ability": 0.05}
	if _eff["navy"].is_empty():
		_eff["navy"] = {"naval_morale": 0.25, "recover_navy_morale_speed": 0.1, "trade_steering": 1.0}
	var bv: Dictionary = map.trade_rules.get("base_values", {})
	_decay["army"] = float(bv.get("army_tradition_decay", 0.05))
	_decay["navy"] = float(bv.get("navy_tradition_decay", 0.05))
	var hist := _history()
	for t in map.countries:
		var h: Array = hist.get(t, [0.0, 0.0])
		army[t] = clampf(float(h[0]), 0.0, MAX)
		navy[t] = clampf(float(h[1]), 0.0, MAX)
	pw.tradition = self
	clock.month_passed.connect(_on_month)


## add_army_tradition / add_navy_tradition do history/countries até a data de início: tag -> [exército, marinha].
func _history() -> Dictionary:
	var out := {}
	var cutoff := clock.year * 10000 + clock.month * 100 + clock.day
	var hc := Eu4Data.folder("history/countries")
	for fname in hc:
		var tag := str(fname).substr(0, 3)
		var seq := []
		var dated := []
		for kv in hc[fname]:
			var parts := str(kv[0]).split(".")
			if parts.size() == 3 and parts[0].is_valid_int() and kv[1] is Array:
				dated.append([int(parts[0]) * 10000 + int(parts[1]) * 100 + int(parts[2]), kv[1]])
			else:
				seq.append(kv)
		dated.sort_custom(func(a, b): return a[0] < b[0])
		for d in dated:
			if d[0] <= cutoff:
				seq.append_array(d[1])
		var a := 0.0
		var n := 0.0
		for kv in seq:
			if str(kv[0]) == "add_army_tradition" and str(kv[1]).is_valid_float():
				a += float(kv[1])
			elif str(kv[0]) == "add_navy_tradition" and str(kv[1]).is_valid_float():
				n += float(kv[1])
		if a != 0.0 or n != 0.0:
			out[tag] = [a, n]
	return out


func of(tag: String) -> float:
	return float(army.get(tag, 0.0))


func navy_of(tag: String) -> float:
	return float(navy.get(tag, 0.0))


func add(tag: String, v: float) -> void:
	army[tag] = clampf(of(tag) + v, 0.0, MAX)
	if tag == power.player:
		changed.emit(tag)


func add_navy(tag: String, v: float) -> void:
	navy[tag] = clampf(navy_of(tag) + v, 0.0, MAX)
	if tag == power.player:
		changed.emit(tag)


## Ganho de uma batalha em terra: `inflicted` = homens que o lado matou, `start` = homens com que começou.
func battle_gain(tag: String, inflicted: float, start: float, extra := 0.0) -> float:
	if start <= 0.0 or inflicted <= 0.0:
		return 0.0
	var base := float(Eu4Data.define("NMilitary", "TRADITION_GAIN_LAND", 20.0))
	return minf(base, base * inflicted / start) * maxf(0.0, 1.0 + power.modifier(tag, "army_tradition_from_battle") + extra)


func effect(tag: String, key: String) -> float:
	var v := 0.0
	var a := of(tag)
	if a > 0.0:
		v += float(_eff["army"].get(key, 0.0)) * a / 100.0
	var n := navy_of(tag)
	if n > 0.0:
		v += float(_eff["navy"].get(key, 0.0)) * n / 100.0
	return v


func effects(tag: String) -> Dictionary:
	var out := {}
	for k in ["army", "navy"]:
		var x := of(tag) if k == "army" else navy_of(tag)
		if x <= 0.0:
			continue
		for e in _eff[k]:
			out[e] = float(out.get(e, 0.0)) + float(_eff[k][e]) * x / 100.0
	return out


## Mudança anual: [anual, decaimento] (o decaimento já negativo).
func yearly(tag: String, naval := false) -> Array:
	var k := "navy" if naval else "army"
	var x := navy_of(tag) if naval else of(tag)
	var gain := power.modifier(tag, k + "_tradition") - effect(tag, k + "_tradition")
	var decay := -x * maxf(0.0, _decay[k] + power.modifier(tag, k + "_tradition_decay"))
	return [gain, decay]


## Texto da dica: valor, mudança anual e efeitos.
func tooltip(tag: String, naval := false, fmt_mods := Callable()) -> String:
	var x := navy_of(tag) if naval else of(tag)
	var y := yearly(tag, naval)
	var t := "%s: %s" % [Loc.t("NAVY_TRADITION" if naval else "ARMY_TRADITION",
			"Tradição naval" if naval else "Tradição militar"), fmt(x)]
	t += "\n" + Loc.s("Por ano: %+.2f (efeitos %+.2f, decaimento %+.2f)", "Yearly: %+.2f (modifiers %+.2f, decay %+.2f)") % [
			float(y[0]) + float(y[1]), float(y[0]), float(y[1])]
	var shown := {}
	for e in (TIP_NAVY if naval else TIP_ARMY):
		var v := float(_eff["navy" if naval else "army"].get(e, 0.0)) * x / 100.0
		if v != 0.0:
			shown[e] = v
	if not shown.is_empty() and fmt_mods.is_valid():
		t += "\n" + str(fmt_mods.call(shown)).replace(", ", "\n")
	return t


static func fmt(v: float) -> String:
	return ("%.1f" % v).replace(".", Loc.dec)


func _on_month() -> void:
	clock.each(army.keys(), _month_of)


func _month_of(t: String) -> void:
	var ya := yearly(t, false)
	var yn := yearly(t, true)
	var da := (float(ya[0]) + float(ya[1])) / 12.0
	var dn := (float(yn[0]) + float(yn[1])) / 12.0
	if da == 0.0 and dn == 0.0:
		return
	army[t] = clampf(of(t) + da, 0.0, MAX)
	navy[t] = clampf(navy_of(t) + dn, 0.0, MAX)
	if t == power.player:
		changed.emit(t)
