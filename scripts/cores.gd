class_name Cores
extends RefCounted
## Núcleos (add_core_button da tela da província), pelas regras da wiki do EU4 (Core) e as constantes do NCountry:
##  - Custo = PS_MAKE_PROVINCE_CORE (10) pontos adm × desenvolvimento (até 30) × (1 + core_creation + all_power_cost −
##    reivindicação 0,1 ou permanente 0,25), no máximo 80% de desconto, para baixo;
##  - Tempo = MONTHS_TO_CORE (36) × (1 + core_creation + core_creation_time) × 0,9 com reivindicação × 0,5 no grupo da
##    cultura principal ou 0,75 com cultura aceita, entre MONTHS_TO_CORE_MINIMUM (6) e MAXIMUM (240);
##  - Só na província própria, controlada, sem cerco, ligada às nossas (`_reachable`), sem missionário, obra ou
##    conversão de cultura, e fora de guerra com outro país que tenha núcleo nela (nesses casos o relógio para).
## Sem núcleo não se desenvolve, não se converte a cultura nem se recruta, e o imposto e os marinheiros perdem os
## 75% do núcleo. Núcleos em terra de outro país: −0,1 de prestígio por ano cada (`uncontested_cores`), fora de guerra e
## de trégua, e acabam com o tempo (`_decay`).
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
var siege: Siege                       # main.gd define
var construction: Construction         # main.gd define
var cultures: Cultures                 # main.gd define
var states: States                     # main.gd define (núcleos territoriais)
var diplomacy: Diplomacy               # main.gd define
var since := {}                        # "pid|tag" -> mês em que o prazo de perder o núcleo começou a contar
var _held := {}                        # tag -> {dono: províncias dele com núcleo nosso}
var _held_version := -1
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
	since["%d|%s" % [pid, old]] = _now()
	if old != "" and not map.owns_any(old):
		_forget(old)


func _now() -> int:
	return clock.year * 12 + clock.month


## País destruído: perde os núcleos fora do grupo da sua cultura principal.
func _forget(tag: String) -> void:
	var g := _group(str(map.countries.get(tag, {}).get("primary_culture", "")))
	for p in map.provinces:
		if tag in p.get("cores", []) and (g == "" or _group(str(p.get("culture", ""))) != g):
			(p["cores"] as Array).erase(tag)


func _group(cul: String) -> String:
	return str(map.cultures.get(cul, {}).get("group", ""))


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


## O dono tem núcleo na província? (sem a lista `cores`, o dono conta como núcleo, como no importador)
func is_core(tag: String, pid: int) -> bool:
	var p: Dictionary = map.provinces[pid]
	if not p.has("cores"):
		return str(p.get("owner", "")) == tag
	return tag in p["cores"]


const DEV_CAP := 30.0                  # wiki: o desenvolvimento conta até 30 no custo
const MAX_DISCOUNT := 0.8


func cost(tag: String, pid: int) -> int:
	var p: Dictionary = map.provinces[pid]
	var mod := power.power_cost(tag, "core_creation")
	if tag in p.get("permanent_claims", []):
		mod -= _d("CORE_HAD_PERMANENT_CLAIM", 0.25)
	elif tag in p.get("claims", []):
		mod -= _d("CORE_HAD_CLAIM", 0.1)
	var half := 1.0                    # num território o núcleo é territorial e custa a metade
	if states and not states.is_state(tag, states.area_of(p)):
		half = 0.5
	# a eficiência administrativa e o território multiplicam depois dos modificadores somados (wiki Core)
	var eff := clampf(admin_efficiency(tag), 0.0, 0.9)
	return maxi(1, floori(_d("PS_MAKE_PROVINCE_CORE", 10.0) * minf(DEV_CAP, float(p["development"])) \
			* maxf(1.0 - MAX_DISCOUNT, 1.0 + mod) * (1.0 - eff) * half + 0.001))


## Eficiência administrativa: Σ administrative_efficiency das tecnologias adm pesquisadas + efeitos.
func admin_efficiency(tag: String) -> float:
	var lvl := TechWindow.level_of(map, tag, "adm", power)
	var s := 0.0
	var techs: Array = map.technologies.get("adm", [])
	for i in mini(lvl + 1, techs.size()):
		s += float(techs[i].get("modifiers", {}).get("administrative_efficiency", 0.0))
	return s + power.modifier(tag, "administrative_efficiency")


## Alcance colonial (= alcance dos núcleos pelo mar, wiki Core#Range): Σ `range` das tecnologias dip pesquisadas
## × (1 + `range` das ideias, conselheiro navegador...), em px do mapa (APROXIMAÇÃO da unidade de distância do motor).
func colonial_range(tag: String) -> float:
	var lvl := TechWindow.level_of(map, tag, "dip", power)
	var s := 0.0
	var techs: Array = map.technologies.get("dip", [])
	for i in mini(lvl + 1, techs.size()):
		s += float(techs[i].get("modifiers", {}).get("range", 0.0))
	return s * maxf(0.0, 1.0 + power.modifier(tag, "range"))


## Núcleo territorial num estado → pleno, na hora, pela outra metade do custo.
func upgrade_cost(tag: String, pid: int) -> int:
	return maxi(1, floori(cost(tag, pid) * 0.5))


func why_not_upgrade(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if states == null or str(p.get("owner", "")) != tag or not states.is_territorial(tag, p):
		return "?"
	if not states.in_state(p):
		return Loc.s("A área precisa ser um estado", "The area must be a state")
	if power.points(tag, "adm") < upgrade_cost(tag, pid):
		return Loc.s("Faltam pontos administrativos (%d de %d)", "Not enough administrative power (%d of %d)") % [
				power.points(tag, "adm"), upgrade_cost(tag, pid)]
	return ""


func upgrade(tag: String, pid: int) -> bool:
	if why_not_upgrade(tag, pid) != "":
		return false
	power.state[tag]["points"]["adm"] -= upgrade_cost(tag, pid)
	power.notify(tag)
	states.core_full(tag, pid)
	if tag == power.player:
		changed.emit(pid)
	return true


func months(tag: String, pid: int) -> int:
	var p: Dictionary = map.provinces[pid]
	var f := maxf(0.0, 1.0 + power.modifier(tag, "core_creation") + power.modifier(tag, "core_creation_time"))
	if tag in p.get("claims", []):
		f *= 0.9
	var c: Dictionary = map.countries.get(tag, {})
	var cul := str(p.get("culture", ""))
	var g := _group(cul)
	if cul != "" and (cul == str(c.get("primary_culture", "")) or (g != "" and g == _group(str(c.get("primary_culture", ""))))):
		f *= 0.5
	elif cul in c.get("accepted_cultures", []):
		f *= 0.75
	return clampi(roundi(_d("MONTHS_TO_CORE", 36.0) * f), int(_d("MONTHS_TO_CORE_MINIMUM", 6.0)), int(_d("MONTHS_TO_CORE_MAXIMUM", 240.0)))


## O que para o relógio do núcleo: ocupação, cerco ou guerra com outro país que tem núcleo ali ("" = nada).
func _halted(tag: String, pid: int) -> String:
	if war and war.controller_of(pid) != tag:
		return Loc.s("A província está ocupada", "The province is occupied")
	if siege and siege.sieges.has(pid):
		return Loc.s("A província está cercada", "The province is under siege")
	if war:
		for t in map.provinces[pid].get("cores", []):
			if t != tag and not war.war_between(tag, t).is_empty():
				return Loc.s("Em guerra com %s, que tem núcleo na província", "At war with %s, which has a core on the province") % map.country_name(t)
	return ""


## Ligação para criar o núcleo (wiki Core#Range):
##  - ligada por terra (e estreitos) à capital por províncias próprias e controladas;
##  - vizinha de uma província com núcleo nosso (de qualquer dono);
##  - vizinha de uma província de súdito com núcleo dele, se não for ultramar (APROXIMAÇÃO: no mesmo continente da
##    capital);
##  - ligada por províncias próprias a uma costeira que está no alcance colonial (`colonial_range`) de uma costeira
##    própria, controlada e com núcleo (a costeira dela mesma conta);
##  - o imperador pode em todo o Sacro Império.
func _reachable(tag: String, pid: int) -> bool:
	var p: Dictionary = map.provinces[pid]
	if bool(p.get("hre", false)) and map.emperor == tag:
		return true
	if _connected(tag).has(pid):
		return true
	var near := _near(pid)
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	var cont := str(map.provinces[cap].get("continent", "")) if cap >= 0 else ""
	var subs := {}
	if diplomacy:
		for sv in diplomacy.subjects(tag):
			subs[str(sv[0])] = true
	for n in near:
		var q: Dictionary = map.provinces[int(n)]
		if q.get("sea", false):
			continue
		if is_core(tag, int(n)) or tag in q.get("cores", []):
			return true
		var o := str(q.get("owner", ""))
		if subs.has(o) and is_core(o, int(n)) and str(p.get("continent", "")) == cont:
			return true
	# pelo mar: as costeiras da parte própria ligada a ela, no alcance de uma costeira própria, controlada e com núcleo
	var rng := colonial_range(tag)
	var comp := _owned_component(tag, pid)
	var bases := []
	for q in map.provinces_of(tag):
		var qid := int(q["id"])
		if bool(q.get("coastal", false)) and is_core(tag, qid) and (war == null or war.controller_of(qid) == tag):
			bases.append(map.province_center(qid))
	for c in comp:
		if not bool(map.provinces[c].get("coastal", false)):
			continue
		var cc := map.province_center(c)
		for b in bases:
			if map.wrap_distance(cc, b) <= rng:
				return true
	return false


func _near(pid: int) -> Array:
	var near: Array = map.provinces[pid].get("neighbors", [])
	if power.espionage:
		near = near + power.espionage._straits().get(pid, [])
	return near


var _conn := {}                       # tag -> {pid: true} ligadas à capital
var _conn_key := {}


## Províncias próprias e controladas ligadas por terra (e estreitos) à capital, em cache até mudar o dia ou os donos.
func _connected(tag: String) -> Dictionary:
	var key := "%d|%d|%d" % [map.owner_version, clock.day, clock.month]
	if _conn_key.get(tag, "") == key:
		return _conn[tag]
	var out := {}
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap >= 0 and str(map.provinces[cap].get("owner", "")) == tag:
		var todo := [cap]
		out[cap] = true
		while not todo.is_empty():
			var c: int = todo.pop_back()
			for n in _near(c):
				var q: Dictionary = map.provinces[int(n)]
				if out.has(int(n)) or q.get("sea", false) or str(q.get("owner", "")) != tag:
					continue
				if war and war.controller_of(int(n)) != tag:
					continue
				out[int(n)] = true
				todo.append(int(n))
	_conn[tag] = out
	_conn_key[tag] = key
	return out


## A parte de terras próprias (por terra e estreitos) que contém `pid`.
func _owned_component(tag: String, pid: int) -> Array:
	var seen := {pid: true}
	var todo := [pid]
	while not todo.is_empty() and seen.size() < 400:
		var c: int = todo.pop_back()
		for n in _near(c):
			var q: Dictionary = map.provinces[int(n)]
			if not seen.has(int(n)) and not q.get("sea", false) and str(q.get("owner", "")) == tag:
				seen[int(n)] = true
				todo.append(int(n))
	return seen.keys()


# ------------------------------------------------------------------ abandonar núcleo
## Abandonar o núcleo numa província de outro dono (abandon_core_button; ABANDON_CORE_*): custa
## ABANDON_CORE_PRESTIGE (−10) de prestígio.
func why_not_abandon(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if not (tag in p.get("cores", [])):
		return "?"
	if str(p.get("owner", "")) == tag:
		return Loc.t("ABANDON_CORE_OWNER", "Não dá para abandonar o núcleo numa província sua.")
	return ""


func abandon_tooltip(tag: String, pid: int) -> String:
	var t := Loc.rich("ABANDON_CORE_TITLE", {}, "Abandonar núcleo") + "\n" + Loc.rich("ABANDON_CORE_COST",
			{"COST": str(absi(int(_d("ABANDON_CORE_PRESTIGE", -10.0))))}, "Custa %d de prestígio." % absi(int(_d("ABANDON_CORE_PRESTIGE", -10.0))))
	var why := why_not_abandon(tag, pid)
	if why != "" and why != "?":
		t += "\n§R" + why + "§!"
	return t


func abandon(tag: String, pid: int) -> bool:
	if why_not_abandon(tag, pid) != "":
		return false
	var p: Dictionary = map.provinces[pid]
	p["cores"] = (p["cores"] as Array).filter(func(x): return x != tag)
	since.erase("%d|%s" % [pid, tag])
	if power.prestige:
		power.prestige.add(tag, _d("ABANDON_CORE_PRESTIGE", -10.0))
	map.owner_version += 1
	_held_version = -1
	if tag == power.player:
		changed.emit(pid)
	return true


## Motivo de não poder criar o núcleo ("" = pode).
func why_not(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if str(p.get("owner", "")) != tag:
		return Loc.s("Só nas suas províncias", "Only in your provinces")
	if is_core(tag, pid):
		return Loc.s("Já é núcleo", "Already a core")
	if making.has(pid):
		return Loc.s("Núcleo em criação: faltam %d meses", "Core being created: %d months left") % int(making[pid]["left"])
	var why := _halted(tag, pid)
	if why != "":
		return why
	if power.religion and power.religion.has_mission(tag, pid):
		return Loc.s("Há um missionário convertendo a província", "A missionary is converting the province")
	if construction and construction.queue.has(pid):
		return Loc.s("Há uma obra na província", "A building is being constructed in the province")
	if cultures and cultures.converting.has(pid):
		return Loc.s("A cultura da província está sendo convertida", "The province's culture is being converted")
	if not _reachable(tag, pid):
		return Loc.s("A província não está ligada às nossas", "The province is not connected to ours")
	if power.points(tag, "adm") < cost(tag, pid):
		return Loc.s("Faltam pontos administrativos (%d de %d)", "Not enough administrative power (%d of %d)") % [
				power.points(tag, "adm"), cost(tag, pid)]
	return ""


func start(tag: String, pid: int) -> bool:
	if why_not(tag, pid) != "":
		return false
	power.state[tag]["points"]["adm"] -= cost(tag, pid)
	var mo := months(tag, pid)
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
		if _halted(m["tag"], pid) != "":
			continue                       # ocupada, cercada ou em guerra por ela: o relógio para
		m["left"] = int(m["left"]) - 1
		if int(m["left"]) <= 0:
			making.erase(pid)
			_add_core(m["tag"], pid)
	if clock.month == 1:
		clock.steps([_decay])
	_ai()


# ------------------------------------------------------------------ perder núcleos
var _primary := {}                     # cultura -> tag do país principal dela (common/cultures `primary`)


## Uma vez por ano: o núcleo em terra de outro país acaba CORE_LOSE (50) anos depois de perdida a província, ou
## CORE_LOSE_CULTURE_GROUP (150) se a cultura dela é do grupo da dele; nunca, se ele é o país principal dessa cultura ou
## súdito do dono. Uma guerra entre os dois recomeça a contagem (APROXIMAÇÃO: vista na virada do ano). Os
## núcleos de 1444 contam a partir do início do jogo.
func _decay() -> void:
	if _primary.is_empty():
		for grp in Eu4Data.merged("common/cultures").values():
			for kv in (grp if grp is Array else []):
				var t: Variant = Estates.tget(kv[1], "primary") if kv[1] is Array else null
				if t != null:
					_primary[str(kv[0])] = str(t)
	for p in map.provinces:
		var o := str(p.get("owner", ""))
		if o == "" or not p.has("cores"):
			continue
		var pid := int(p["id"])
		for t in (p["cores"] as Array).duplicate():
			if t == o:
				since.erase("%d|%s" % [pid, t])
				continue
			var key := "%d|%s" % [pid, t]
			if not since.has(key) or (war and not war.war_between(o, t).is_empty()):
				since[key] = _now()
				continue
			var left := core_years(t, p)
			if left >= 0 and _now() - int(since[key]) >= left * 12:
				(p["cores"] as Array).erase(t)
				since.erase(key)
				_held_version = -1


## Anos que o núcleo de `t` dura na província de outro dono (−1 = para sempre).
func core_years(t: String, p: Dictionary) -> int:
	var cul := str(p.get("culture", ""))
	if str(_primary.get(cul, "")) == t:
		return int(_d("CORE_LOSE_PRIMARY_CULTURE_TAG", -1))
	if diplomacy:
		var ov: Array = diplomacy.overlord(t)
		if not ov.is_empty() and str(ov[0]) == str(p.get("owner", "")):
			return -1
	var g := _group(cul)
	return int(_d("CORE_LOSE_CULTURE_GROUP", 150)) if g != "" and g == _group(str(map.countries.get(t, {}).get("primary_culture", ""))) \
			else int(_d("CORE_LOSE", 50))


## Núcleos nossos em terra de outros países com quem não há guerra nem trégua (−0,1 de prestígio por ano cada).
func uncontested(tag: String) -> int:
	if _held_version != map.owner_version:
		_held_version = map.owner_version
		_held.clear()
		for p in map.provinces:
			var o := str(p.get("owner", ""))
			if o == "" or not p.has("cores"):
				continue
			for t in p["cores"]:
				if t != o:
					var d: Dictionary = _held.get_or_add(t, {})
					d[o] = int(d.get(o, 0)) + 1
	var n := 0
	for o in _held.get(tag, {}):
		if war == null or (not war.has_truce(tag, o) and war.war_between(tag, o).is_empty()):
			n += int(_held[tag][o])
	return n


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
	if key == "prestige":
		return _uncontested_prestige() * uncontested(tag)
	if not _oe_mods.has(key):
		return 0.0
	var oe := float(_oe_table().get(tag, 0.0))
	return float(_oe_mods[key]) * overextension(tag) / 100.0 if oe > 0.0 else 0.0


func effects(tag: String) -> Dictionary:
	var out := {}
	var un := uncontested(tag)
	if un > 0:
		out["prestige"] = _uncontested_prestige() * un
	if float(_oe_table().get(tag, 0.0)) <= 0.0:
		return out
	var oe := overextension(tag)
	for k in _oe_mods:
		out[k] = float(_oe_mods[k]) * oe / 100.0
	return out


var _unc := -1.0


func _uncontested_prestige() -> float:
	if _unc == -1.0:
		_unc = float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("uncontested_cores", [])).get("prestige", -0.1))
	return _unc


func _add_core(tag: String, pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	if not p.has("cores"):
		p["cores"] = [tag]
	elif not tag in p["cores"]:
		p["cores"].append(tag)
	if power.espionage and tag in p.get("claims", []):      # o núcleo toma o lugar da reivindicação
		power.espionage.remove_claim(tag, pid)
	map.owner_version += 1                  # imposto, marinheiros e efetivo mudam com o núcleo
	if states and str(p.get("owner", "")) == tag:
		states.core_made(tag, pid)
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
	t += "\n" + Loc.s("Leva %d meses", "Takes %d months") % months(tag, pid)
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
