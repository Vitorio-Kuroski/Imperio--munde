class_name Manpower
extends RefCounted
## Efetivo (manpower) dos países, fórmulas da wiki do EU4 (Manpower), em milhares de homens:
##  - Máximo = global_manpower (10 de base + efeitos) × (1 + global_manpower_modifier) + Σ das províncias;
##  - Província = (efetivo base × BASE_MP_TO_MANPOWER (250 homens) + local_manpower) × (1 + modificadores da província +
##    global_manpower_modifier do país) × (1 − autonomia). Os da província: núcleo +75%, terra +25%, construções, cultura
##    não aceita −15%/−33%, ocupada −50%, e os bônus de religião do Estado, cultura aceita, própria e do grupo.
##  - Recuperação por mês = máximo ÷ (MAX_MANPOWER anos × 12) × (1 + manpower_recovery_speed), no mínimo
##    MIN_MONTHLY_MANPOWER (100 homens); não passa do máximo.
##  - Em 1444 todo país começa com o efetivo cheio (no EU4 não: Suécia 9.505 e Noruega 9.886; a regra não está nos arquivos
##    nem na wiki).

signal changed(tag: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War                       # main.gd define (províncias ocupadas)
var current := {}                  # tag -> efetivo atual (milhares)
var _max := {}                     # tag -> máximo (milhares), refeito quando um dono muda
var _version := -1
var _rules := {}


func setup(m: MapView, c: GameClock, pw: MonarchPower) -> void:
	map = m
	clock = c
	power = pw
	_rules = map.trade_rules
	for t in map.countries:
		if map.owns_any(t):
			current[t] = max_of(t)
	clock.month_passed.connect(_on_month)


func _rule(k: String, default: float) -> float:
	return float(_rules.get(k, default))


## Efetivo que a província dá ao máximo do país (milhares); `nat` = modificadores do país (`_national`), para não refazê-los
## a cada província.
func province_manpower(p: Dictionary, nat := {}) -> float:
	if p["sea"] or p["owner"] == "":
		return 0.0
	var owner: String = p["owner"]
	if nat.is_empty():
		nat = _national(owner)
	var base := float(p.get("base_manpower", float(p["development"]) / 3.0))
	# as parcelas somam a partir de zero (terra 25% + núcleo 75%...), como o imposto: Estocolmo 3 × 250 = 750 no print do
	# EU4 (antes 1 + 0,25 + 0,75 dava o dobro)
	var mod: float = _static("land_province", 0.25) + map.building_mod(p, "local_manpower_modifier") + nat["all"]
	if not p.has("cores") or owner in p["cores"]:
		mod += _rule("core_manpower", 0.75)
	var cul: String = p.get("culture", "")
	var c: Dictionary = map.countries.get(owner, {})
	var prim: String = c.get("primary_culture", "")
	if cul != "" and prim != "":
		var same := _group_of(cul) != "" and _group_of(cul) == _group_of(prim)
		if cul == prim:
			mod += nat["own"] + nat["accepted"]
		elif Cultures.penalty(map, owner, cul) == 0:
			mod += nat["accepted"]
		elif same:
			mod += _static("same_culture_group", -0.15)
		else:
			mod += _static("non_accepted_culture", -0.33)
			if Cultures.republic_sufferance(map, owner):
				mod += _static("non_accepted_culture_republic", 0.1)
		if same or cul == prim:
			mod += nat["group"]
	if str(p.get("religion", "")) == str(c.get("religion", "")):
		mod += nat["faith"]
	if war and war.controller_of(int(p["id"])) != owner:
		mod += _static("occupied", -0.5)
	var autonomy := clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
	return (base * _rule("base_mp_to_manpower", 0.25) + map.building_mod(p, "local_manpower")) * maxf(0.0, mod) \
			* (1.0 - autonomy)


func _national(tag: String) -> Dictionary:
	return {"all": power.modifier(tag, "global_manpower_modifier"), "faith": power.modifier(tag, "manpower_in_true_faith_provinces"),
			"accepted": power.modifier(tag, "manpower_in_accepted_culture_provinces"),
			"own": power.modifier(tag, "manpower_in_own_culture_provinces"),
			"group": power.modifier(tag, "manpower_in_culture_group_provinces")}


var _statics := {}
var _groups := {}


## local_manpower_modifier de um modificador estático do EU4 (common/static_modifiers).
func _static(block: String, default: float) -> float:
	if not _statics.has(block):
		var v := default
		var tree = Eu4Data.merged("common/static_modifiers").get(block, [])
		if tree is Array:
			for kv in tree:
				if kv is Array and kv.size() == 2 and kv[0] == "local_manpower_modifier" and str(kv[1]).is_valid_float():
					v = float(str(kv[1]))
		_statics[block] = v
	return _statics[block]


func _group_of(cul: String) -> String:
	if _groups.is_empty():
		for id in map.cultures:
			_groups[id] = str(map.cultures[id].get("group", ""))
	return str(_groups.get(cul, ""))


## Máximo do país, em cache até `owner_version` mudar; cada país só quando alguém pede (refazer todos a
## cada mudança no mapa custava ~65 ms).
func max_of(tag: String) -> float:
	if _version != map.owner_version:
		_version = map.owner_version
		_max.clear()
	if not _max.has(tag):
		var nat := _national(tag)
		var sum := 0.0
		for p in map.provinces_of(tag):
			sum += province_manpower(p, nat)
		_max[tag] = 0.0 if not map.owns_any(tag) else maxf(0.0, sum + maxf(0.0, 1.0 + nat["all"]) \
				* (float(_rules.get("base_values", {}).get("global_manpower", 10)) + power.modifier(tag, "global_manpower")))
	return _max[tag]


func of(tag: String) -> float:
	return minf(float(current.get(tag, 0.0)), max_of(tag))


func monthly(tag: String) -> float:
	var m := max_of(tag)
	if m <= 0.0:
		return 0.0
	var rec := m / (_rule("max_manpower", 10) * 12.0) * maxf(0.0, 1.0 + power.modifier(tag, "manpower_recovery_speed"))
	return maxf(rec, _rule("min_monthly_manpower", 0.1))


## "12,3k" / "850" como no EU4.
static func fmt(thousands: float) -> String:
	if thousands < 1.0:
		return str(roundi(thousands * 1000.0))
	if thousands < 10.0:
		var s := "%.1f" % thousands
		if s.ends_with(".0"):           # como o EU4: "3k", não "3.0k"
			s = s.left(-2)
		return s.replace(".", Loc.dec) + "k"
	return "%dk" % roundi(thousands)


## Fração do máximo com que cada país começa em 11/11/1444. APROXIMAÇÃO: a regra é do motor (não está no
## history/countries nem no defines.lua); "metade do máximo" vem da comunidade (r/eu4) e confere com os números do
## EU4 que o usuário mandou: Suécia 9.505 (50% do nosso máximo = 9.024), Noruega 9.886 (7.532).
const START_FRACTION := 0.5


## Partida nova: START_FRACTION do máximo, já com todos os bônus do país (no `setup` os outros sistemas ainda não existem).
func fill() -> void:
	_max.clear()
	for t in map.countries:
		if map.owns_any(t):
			current[t] = max_of(t) * START_FRACTION


## Homens que voltam ao efetivo (metade dos que sobravam num exército aniquilado).
func give_back(tag: String, k: float) -> void:
	if map.owns_any(tag) and k > 0.0:
		current[tag] = minf(max_of(tag), of(tag) + k)
		if tag == power.player:
			changed.emit(tag)


func _on_month() -> void:
	_max.clear()                       # ideias, ocupações e autonomia do mês
	clock.each(map.countries.keys(), _month_of)


func _month_of(t: String) -> void:
	if not map.owns_any(t):
		return
	var m := max_of(t)
	var cur := float(current.get(t, m))
	if cur < m:
		current[t] = minf(m, cur + monthly(t))
	elif cur > m:
		current[t] = m
	if t == power.player:
		changed.emit(t)
