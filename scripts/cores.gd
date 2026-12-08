class_name Cores
extends RefCounted
## Criar núcleos (add_core_button da tela da província), pelas regras do EU4 (NCountry):
##  - Custo = PS_MAKE_PROVINCE_CORE (10) pontos adm × desenvolvimento × (1 + core_creation do país
##    − CORE_HAD_CLAIM (0,1) com reivindicação − CORE_HAD_PERMANENT_CLAIM (0,25) com permanente
##    + CORE_SAME_CONTINENT (0,75) fora do continente da capital, senão + CORE_SAME_REGION (0,25) fora
##    da região dela) (APROXIMAÇÃO: o motor pode combinar esses fatores de outro jeito);
##  - Tempo = MONTHS_TO_CORE (36) meses × (1 + core_creation_time), entre MONTHS_TO_CORE_MINIMUM (6)
##    e MONTHS_TO_CORE_MAXIMUM (240);
##  - Só na província própria e controlada, sem núcleo do dono; um núcleo por vez em cada província.
## O núcleo vai para `p["cores"]` (que Manpower, Unrest, CasusBelli, Peace já usam). A IA cria núcleos
## nas províncias sem núcleo quando tem os pontos.
## Sobre-extensão (HINT_OVEREXTENSION_TEXT: "each 1 Development is equal to 1%"): Σ desenvolvimento
## das províncias sem núcleo do dono × (1 + overextension_impact_modifier), em %; efeitos =
## modificador estático `over_extension` × sobre-extensão ÷ 100 (fora do cache do MonarchPower).

signal changed(pid: int)

var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War
var making := {}                       # pid -> {tag, months_left, total}
var _oe := {}                          # tag -> sobre-extensão (%) (limpo todo mês e quando donos/núcleos mudam)
var _oe_version := -1
var _oe_mods := {}                     # modificador estático over_extension


func setup(m: MapView, c: GameClock, pw: MonarchPower, w: War) -> void:
	map = m
	clock = c
	power = pw
	war = w
	map.owner_changed.connect(_on_owner_changed)
	clock.month_passed.connect(_on_month)
	_oe_mods = WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("over_extension", []))
	if _oe_mods.is_empty():
		_oe_mods = {"global_unrest": 5.0, "stability_cost_modifier": 0.5, "yearly_corruption": 0.5}
	pw.cores = self


## Sem a lista `cores`, o dono antigo era o núcleo implícito: grava-o antes de a província mudar de mãos.
func _on_owner_changed(pid: int, old: String, _new: String) -> void:
	making.erase(pid)
	var p: Dictionary = map.provinces[pid]
	if not p.has("cores") and old != "":
		p["cores"] = [old]
	_oe_version = -1


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


## O dono tem núcleo na província? (sem a lista `cores`, o dono conta como núcleo, como no importador)
func is_core(tag: String, pid: int) -> bool:
	var p: Dictionary = map.provinces[pid]
	if not p.has("cores"):
		return str(p.get("owner", "")) == tag
	return tag in p["cores"]


func cost(tag: String, pid: int) -> int:
	var p: Dictionary = map.provinces[pid]
	var mod := power.power_cost(tag, "core_creation")
	if tag in p.get("claims", []):
		mod -= _d("CORE_HAD_CLAIM", 0.1)
	if tag in p.get("permanent_claims", []):
		mod -= _d("CORE_HAD_PERMANENT_CLAIM", 0.25)
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap >= 0:
		var cp: Dictionary = map.provinces[cap]
		if str(cp.get("continent", "")) != str(p.get("continent", "")):
			mod += _d("CORE_SAME_CONTINENT", 0.75)
		elif str(cp.get("region", "")) != str(p.get("region", "")):
			mod += _d("CORE_SAME_REGION", 0.25)
	return maxi(1, roundi(_d("PS_MAKE_PROVINCE_CORE", 10.0) * float(p["development"]) * maxf(0.1, 1.0 + mod)))


func months(tag: String) -> int:
	var m := roundi(_d("MONTHS_TO_CORE", 36.0) * maxf(0.0, 1.0 + power.modifier(tag, "core_creation_time")))
	return clampi(m, int(_d("MONTHS_TO_CORE_MINIMUM", 6.0)), int(_d("MONTHS_TO_CORE_MAXIMUM", 240.0)))


## Motivo de não poder criar o núcleo ("" = pode).
func why_not(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if str(p.get("owner", "")) != tag:
		return Loc.s("Só nas suas províncias", "Only in your provinces")
	if is_core(tag, pid):
		return Loc.s("Já é núcleo", "Already a core")
	if making.has(pid):
		return Loc.s("Núcleo em criação: faltam %d meses", "Core being created: %d months left") % int(making[pid]["left"])
	if war and war.controller_of(pid) != tag:
		return Loc.s("A província está ocupada", "The province is occupied")
	if power.points(tag, "adm") < cost(tag, pid):
		return Loc.s("Faltam pontos administrativos (%d de %d)", "Not enough administrative power (%d of %d)") % [
				power.points(tag, "adm"), cost(tag, pid)]
	return ""


func start(tag: String, pid: int) -> bool:
	if why_not(tag, pid) != "":
		return false
	power.state[tag]["points"]["adm"] -= cost(tag, pid)
	var mo := months(tag)
	making[pid] = {"tag": tag, "left": mo, "total": mo}
	power.notify(tag)
	if tag == power.player:
		changed.emit(pid)
	return true


## Fração já feita (0–1) do núcleo em criação.
func progress(pid: int) -> float:
	var m: Dictionary = making.get(pid, {})
	if m.is_empty():
		return 0.0
	return 1.0 - float(m["left"]) / maxf(1.0, float(m["total"]))


func _on_month() -> void:
	for pid in making.keys():
		var m: Dictionary = making[pid]
		if str(map.provinces[pid].get("owner", "")) != m["tag"]:
			making.erase(pid)
			continue
		if war and war.controller_of(pid) != m["tag"]:
			continue                       # ocupada: o relógio para
		m["left"] = int(m["left"]) - 1
		if int(m["left"]) <= 0:
			making.erase(pid)
			_add_core(m["tag"], pid)
	_ai()


# ------------------------------------------------------------------ sobre-extensão
func _oe_table() -> Dictionary:
	if _oe_version != map.owner_version:
		_oe_version = map.owner_version
		_oe.clear()
		for p in map.provinces:
			var o: String = p.get("owner", "")
			if o != "" and not p["sea"] and p.has("cores") and not o in p["cores"]:
				_oe[o] = float(_oe.get(o, 0.0)) + float(p["development"])
	return _oe


## Sobre-extensão do país em % (0 = nenhuma).
func overextension(tag: String) -> float:
	var dev := float(_oe_table().get(tag, 0.0))
	if dev <= 0.0:
		return 0.0
	return dev * maxf(0.0, 1.0 + power.modifier(tag, "overextension_impact_modifier"))


func effect(tag: String, key: String) -> float:
	if not _oe_mods.has(key):
		return 0.0
	var oe := float(_oe_table().get(tag, 0.0))
	return float(_oe_mods[key]) * overextension(tag) / 100.0 if oe > 0.0 else 0.0


func effects(tag: String) -> Dictionary:
	var out := {}
	if float(_oe_table().get(tag, 0.0)) <= 0.0:
		return out
	var oe := overextension(tag)
	for k in _oe_mods:
		out[k] = float(_oe_mods[k]) * oe / 100.0
	return out


func _add_core(tag: String, pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	if not p.has("cores"):
		p["cores"] = [tag]
	elif not tag in p["cores"]:
		p["cores"].append(tag)
	_oe_version = -1
	power.invalidate(tag)
	if tag == power.player:
		changed.emit(pid)


## IA: uma província sem núcleo por vez, a mais barata, quando sobram os pontos (APROXIMAÇÃO).
func _ai() -> void:
	var busy := {}
	for pid in making:
		busy[making[pid]["tag"]] = true
	for p in map.provinces:
		var o: String = p.get("owner", "")
		if o == "" or o == power.player or busy.has(o) or not p.has("cores") or o in p["cores"]:
			continue
		var pid := int(p["id"])
		if why_not(o, pid) == "" and power.points(o, "adm") >= cost(o, pid) + 100:
			start(o, pid)
			busy[o] = true


func tooltip(tag: String, pid: int) -> String:
	var t := Loc.rich("MAKECORECOST_INFO", {"PROVINCE": map.provinces[pid]["name"], "COST": str(cost(tag, pid)),
			"TYPE": Loc.s("administrativos", "administrative")}, "Criar o núcleo custa $COST$ pontos $TYPE$.")
	t += "\n" + Loc.s("Leva %d meses", "Takes %d months") % months(tag)
	var why := why_not(tag, pid)
	if why != "":
		t += "\n" + why
	return t


# ------------------------------------------------------------------ mudar a capital
## Custo (NCountry PS_MOVE_CAPITAL*): PS_MOVE_CAPITAL (200) + PS_MOVE_CAPITAL_EXTRA (20) a cada
## PS_MOVE_CAPITAL_DISTANCE (10) px de distância até a capital atual, com a distância limitada a
## PS_MOVE_CAPITAL_DISTANCE_CAP (300) (APROXIMAÇÃO: a fórmula é do motor), × (1 + all_power_cost).
func capital_cost(tag: String, pid: int) -> int:
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	var dist := 0.0
	if cap >= 0 and cap < map.provinces.size():
		var a: Array = map.provinces[cap]["center"]
		var b: Array = map.provinces[pid]["center"]
		dist = map.wrap_distance(Vector2(a[0], a[1]), Vector2(b[0], b[1]))
	dist = minf(dist, _d("PS_MOVE_CAPITAL_DISTANCE_CAP", 300.0))
	var base := _d("PS_MOVE_CAPITAL", 200.0) + _d("PS_MOVE_CAPITAL_EXTRA", 20.0) * floorf(dist / maxf(1.0, _d("PS_MOVE_CAPITAL_DISTANCE", 10.0)))
	return int(round(base * maxf(0.0, 1.0 + power.power_cost(tag, "move_capital_cost_modifier"))))


## Motivo de não poder mudar a capital para `pid` (textos MOVE_CAPITAL_* do EU4); "" = pode.
func why_not_move_capital(tag: String, pid: int) -> String:
	var c: Dictionary = map.countries.get(tag, {})
	var p: Dictionary = map.provinces[pid]
	if str(p.get("owner", "")) != tag:
		return Loc.s("A província não é nossa", "Not our province")
	var cap := int(c.get("capital", -1))
	if cap == pid:
		return Loc.t("MOVE_CAPITAL_ALREADY_CAPITAL", "Já é a nossa capital.")
	if not is_core(tag, pid):
		return Loc.t("MOVE_CAPITAL_SHORT_CORE", "A província precisa ser um núcleo.")
	if war and war.at_war(tag):
		return Loc.t("MOVE_CAPITAL_AT_WAR", "Não se muda a capital em guerra.")
	if war and war.controller_of(pid) != tag:
		return Loc.t("MOVE_CAPITAL_AT_WAR", "Não se muda a capital em guerra.")
	if cap >= 0 and cap < map.provinces.size():
		var old: Dictionary = map.provinces[cap]
		if bool(old.get("hre", false)) != bool(p.get("hre", false)):
			return Loc.t("MOVE_CAPITAL_HRE_RULE", "Não se muda a capital para dentro ou para fora do Sacro Império.")
		var cont := str(p.get("continent", ""))
		if cont != "" and cont != str(old.get("continent", "")):
			var have := 0
			var total := 0
			for q in map.provinces_of(tag):
				total += int(q["development"])
				if str(q.get("continent", "")) == cont:
					have += int(q["development"])
			if have * 2 < total:
				return Loc.f("MOVE_CAPITAL_MORE_DEVELOPMENT_ON_CONTINENT", {"CONTINENT": Loc.t(cont, cont),
						"HAVE": str(have), "TOTAL": str(total)}, "É preciso 50% do desenvolvimento no continente.")
	if power.points(tag, "adm") < capital_cost(tag, pid):
		return Loc.f("MOVE_CAPITAL_COST", {"POWER": str(capital_cost(tag, pid))}, "Custo: %d adm" % capital_cost(tag, pid))
	return ""


func move_capital(tag: String, pid: int) -> bool:
	if why_not_move_capital(tag, pid) != "":
		return false
	power.state[tag]["points"]["adm"] -= capital_cost(tag, pid)
	map.countries[tag]["capital"] = pid
	map.owner_version += 1
	power.invalidate(tag)
	return true


func move_capital_tooltip(tag: String, pid: int) -> String:
	var why := why_not_move_capital(tag, pid)
	var t := Loc.t("MOVE_CAPITAL_SHORT", "Clique para mudar a capital para esta província.") + "\n" \
			+ Loc.f("MOVE_CAPITAL_COST", {"POWER": str(capital_cost(tag, pid))}, "Custo: %d adm" % capital_cost(tag, pid))
	if why != "" and not why.begins_with(Loc.f("MOVE_CAPITAL_COST", {"POWER": str(capital_cost(tag, pid))}, "Custo: %d adm" % capital_cost(tag, pid))):
		t += "\n§R" + why + "§!"
	elif why != "":
		t += "\n§R" + Loc.s("Pontos administrativos insuficientes", "Not enough administrative power") + "§!"
	return t
