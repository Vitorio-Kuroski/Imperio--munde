class_name Rebels
extends RefCounted
## Rebeldes do EU4 (common/rebel_types, NCountry REVOLT_*/UNREST_REVOLT_FACTOR):
##  - Progresso da revolta por província (`progress[pid]`, 0–100): por mês += agitação ×
##    UNREST_REVOLT_FACTOR (0,5) quando a agitação é positiva, senão cai 1 por mês (APROXIMAÇÃO: no EU4 o
##    fator entra numa chance do motor). Com 100 a revolta estoura (`rise`).
##  - Tipo (`type_of`): religião da província diferente da do dono → `<religião>_rebels` (os do mesmo
##    grupo → heretic_rebels se a religião não tem os seus); cultura não aceita ou separatismo →
##    nationalist_rebels; senão anti_tax_rebels (APROXIMAÇÃO do spawn_chance de cada tipo).
##  - Tamanho = (REVOLT_SIZE_BASE + desenvolvimento × REVOLT_SIZE_DEVELOPMENT_MULTIPLIER) ×
##    (1 + REVOLT_TECH_IMPACT × tecnologia mil do dono) regimentos (APROXIMAÇÃO: o EU4 dá em milhares),
##    infantaria/cavalaria/artilharia pelas frações do tipo, unidades e moral do dono × `morale` do tipo.
##  - Os exércitos têm a tag REB (`War.REBELS`): inimigos do dono sem ser guerra (`War.rebel_wars`),
##    cercam e ocupam as províncias dele (`WarAI._think_rebel`) e lutam com os exércitos dele.
##    A revolta acaba quando não há mais exércitos nem províncias ocupadas por eles.
##  - Ainda não: exigências dos rebeldes (vitória deles), facções, líderes rebeldes, apoiar rebeldes.

signal notice(text: String)
signal changed

var map: MapView
var clock: GameClock
var power: MonarchPower
var army: Army
var war: War
var unrest: Unrest
var progress := {}                 # pid -> 0–100
var leaders: Leaders               # main.gd define (líderes dos tipos com general = yes)
var effects: Eu4Effects            # main.gd define (siege_won_effect, demands_enforced_effect)
var stability: Stability           # main.gd define (REBEL_BREAK_STABILITY_SET)
var war_exhaustion: WarExhaustion  # main.gd define (REBEL_BREAK_EXHAUSTION_SET)
var cbs: CasusBelli                # main.gd define (siege_won_trigger)
var held := {}                     # pid ocupada por rebeldes -> {type, tag, since (mês)}
var capital_held := {}             # dono -> mês (ano × 12 + mês) em que os rebeldes tomaram a capital
var _types := {}


func setup(m: MapView, c: GameClock, pw: MonarchPower, a: Army, w: War, u: Unrest) -> void:
	map = m
	clock = c
	power = pw
	army = a
	war = w
	unrest = u
	_types = Eu4Data.merged("common/rebel_types")
	clock.month_passed.connect(_on_month)
	if army.siege:
		army.siege.captured.connect(_on_captured)


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


func _val(tree: Variant, key: String, def: Variant) -> Variant:
	if tree is Array:
		for kv in tree:
			if kv[0] == key:
				return kv[1]
	return def


## Cada país é visto a cada EVERY meses, no seu mês (`_slot`), com o progresso desses meses de uma vez
## (desempenho: as contas do país custam ~10 µs por província).
const EVERY := 3


func _slot(tag: String) -> int:
	return absi(hash(tag)) % EVERY


func _on_month() -> void:
	var f := _d("UNREST_REVOLT_FACTOR", 0.5) * EVERY
	var turn := (clock.year * 12 + clock.month) % EVERY
	var rise_at := []
	unrest.begin_batch()
	for tag in map.countries:
		if _slot(tag) != turn or not map.owns_any(tag):
			continue
		for p in map.provinces_of(tag):
			if p.get("sea", false):
				continue
			var pid := int(p["id"])
			var u := unrest.fast(pid)
			var v := float(progress.get(pid, 0.0))
			if u > 0.0:
				v += u * f
			elif v > 0.0:
				v -= 1.0 * EVERY
			if v <= 0.0:
				progress.erase(pid)
				continue
			progress[pid] = minf(100.0, v)
			if v >= 100.0:
				rise_at.append(pid)
	unrest.end_batch()
	for pid in rise_at:
		rise(pid)
	_check_broken()
	_check_defection()
	_check_ended()


## Tipo de rebelde que estoura na província.
func type_of(pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	var c: Dictionary = map.countries.get(o, {})
	var rid: String = p.get("religion", "")
	if rid != "" and rid != str(c.get("religion", "")):
		if _types.has(rid + "_rebels"):
			return rid + "_rebels"
		if _types.has("heretic_rebels"):
			return "heretic_rebels"
	var cul: String = p.get("culture", "")
	if ((cul != "" and cul != c.get("primary_culture", "") and not (cul in c.get("accepted_cultures", []))) \
			or unrest.years_left(pid) > 0.0) and rebel_tag(pid) != "":
		return "nationalist_rebels"      # "Will not spawn at all if there is no suitable tag"
	return "anti_tax_rebels"


## País pelo qual os nacionalistas lutam (independence = nation_rebel_tag): um núcleo da província que
## não é o dono, de preferência da cultura dela (APROXIMAÇÃO: o EU4 também cria países liberáveis novos).
func rebel_tag(pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	var best := ""
	for t in p.get("cores", []):
		if t == o or not map.countries.has(t):
			continue
		if str(map.countries[t].get("primary_culture", "")) == str(p.get("culture", "")):
			return t
		if best == "":
			best = t
	return best


func size_of(pid: int) -> int:
	var o: String = map.provinces[pid].get("owner", "")
	var dev := float(map.provinces[pid].get("development", 0))
	var n := (_d("REVOLT_SIZE_BASE", 5.0) + dev * _d("REVOLT_SIZE_DEVELOPMENT_MULTIPLIER", 0.1)) \
			* (1.0 + _d("REVOLT_TECH_IMPACT", 0.03) * power.tech(o, "mil"))
	return maxi(1, int(round(n)))


## Nome do exército rebelde (<tipo>_army do EU4: "Peasant Army", "$RELIGION$ Army").
func army_name(t: String, pid: int) -> String:
	var rid: String = map.provinces[pid].get("religion", "")
	var rname := str(map.religions.get(rid, {}).get("name", rid))
	return Loc.f(t + "_army", {"RELIGION": rname}, Loc.t("REB", "Rebeldes"))


## A revolta estoura na província: exército REB nela e o dono passa a ter rebeldes.
func rise(pid: int) -> Dictionary:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	if o == "":
		return {}
	var t := type_of(pid)
	var tree: Variant = _types.get(t, [])
	var n := size_of(pid)
	var inf := float(str(_val(tree, "infantry", "0.9")))
	var cav := float(str(_val(tree, "cavalry", "0.1")))
	var art := float(str(_val(tree, "artillery", "0.0")))
	var tot := maxf(0.001, inf + cav + art)
	var n_cav := int(round(n * cav / tot))
	var n_art := int(round(n * art / tot))
	var n_inf := maxi(1, n - n_cav - n_art)
	var a := army._new_army(War.REBELS, pid)
	a["name"] = army_name(t, pid)
	a["rebel_of"] = o
	a["rebel_type"] = t
	if t == "nationalist_rebels":
		a["rebel_tag"] = rebel_tag(pid)
	var units := army.units(o)
	var mor := army.max_morale(o) * float(str(_val(tree, "morale", "1.0")))
	for pair in [["infantry", n_inf], ["cavalry", n_cav], ["artillery", n_art]]:
		for i in int(pair[1]):
			a["regs"].append({"type": pair[0], "unit": str(units.get(pair[0], {}).get("id", "")), "str": 1.0, "morale": mor})
	if leaders and str(_val(tree, "general", "no")) == "yes":
		leaders.add_rebel_leader(int(a["id"]), o)
	war.rebel_wars[o] = true
	progress.erase(pid)
	army.moved.emit()
	war.changed.emit()
	changed.emit()
	if o == power.player:
		notice.emit(Loc.s("Revolta em %s: %s (%d regimentos)", "Revolt in %s: %s (%d regiments)") % [p.get("name", ""), a["name"], n])
	return a


## Rebeldes tomaram uma província: siege_won_effect do tipo se o siege_won_trigger vale.
func _on_captured(pid: int, by: String, _from: String) -> void:
	if by != War.REBELS or effects == null:
		return
	var o: String = map.provinces[pid].get("owner", "")
	var t := ""
	var rt := ""
	for a in army.armies_at(pid):
		if a["tag"] == War.REBELS:
			t = str(a.get("rebel_type", ""))
			rt = str(a.get("rebel_tag", ""))
			break
	held[pid] = {"type": t, "tag": rt, "since": clock.year * 12 + clock.month}
	var tree: Variant = _types.get(t, [])
	var eff: Variant = _val(tree, "siege_won_effect", null)
	if o == "" or not eff is Array:
		return
	var trig: Variant = _val(tree, "siege_won_trigger", null)
	if trig is Array and cbs and cbs.check_province(trig, pid, o, o) != true:
		return
	effects.run_province(eff, pid, o)


## País quebrado (CV_BREAK_COUNTRY_DESC): rebeldes com a capital por YEARS_UNTIL_BROKEN (2) anos → todas as
## revoltas vencem: demands_enforced_effect de cada tipo, estabilidade REBEL_BREAK_STABILITY_SET (0),
## cansaço de guerra REBEL_BREAK_EXHAUSTION_SET (0), os exércitos rebeldes somem e as ocupações acabam.
## (APROXIMAÇÃO: no EU4 as revoltas também vencem sozinhas pelo motor; aqui só pela capital.)
func _check_broken() -> void:
	var now := clock.year * 12 + clock.month
	for o in war.rebel_wars.keys():
		var cap := int(map.countries.get(o, {}).get("capital", -1))
		if cap < 0 or war.controller_of(cap) != War.REBELS:
			capital_held.erase(o)
			continue
		if not capital_held.has(o):
			capital_held[o] = now
		elif now - int(capital_held[o]) >= int(_d("YEARS_UNTIL_BROKEN", 2.0) * 12.0):
			break_country(o)


func break_country(o: String) -> void:
	var types := {}
	for a in army.armies.values().duplicate():
		if a["tag"] == War.REBELS and a.get("rebel_of", "") == o:
			types[str(a.get("rebel_type", ""))] = true
	for t in types:
		var eff: Variant = _val(_types.get(t, []), "demands_enforced_effect", null)
		if eff is Array and effects:
			effects.run(eff, o)
	for a in army.armies.values().duplicate():
		if a["tag"] == War.REBELS and a.get("rebel_of", "") == o:
			army.disband(int(a["id"]))
	for pid in war.controller.keys():
		if war.controller[pid] == War.REBELS and map.provinces[pid].get("owner", "") == o:
			war.controller.erase(pid)
	if stability:
		stability.add(o, int(_d("REBEL_BREAK_STABILITY_SET", 0.0)) - stability.of(o))
	if war_exhaustion:
		war_exhaustion.value[o] = _d("REBEL_BREAK_EXHAUSTION_SET", 0.0)
	war.rebel_wars.erase(o)
	capital_held.erase(o)
	army.moved.emit()
	war.changed.emit()
	changed.emit()
	if o == power.player:
		var names := []
		for t in types:
			names.append(Loc.t(t + "_title", t))
		notice.emit(Loc.t("REBELS_ENFORCE_1", "Os rebeldes venceram!") + " " + ", ".join(names))


## Deserção (defection/defect_delay do tipo): províncias ocupadas por rebeldes de um tipo com `defection`
## passam, depois de defect_delay meses, para o país da revolta (nacionalistas: a independência do
## núcleo da cultura). Tipos com defection = none não desertam.
func _check_defection() -> void:
	var now := clock.year * 12 + clock.month
	for pid in held.keys():
		if war.controller_of(pid) != War.REBELS:
			held.erase(pid)
			continue
		var h: Dictionary = held[pid]
		var tree: Variant = _types.get(str(h["type"]), [])
		var defection := str(_val(tree, "defection", "none"))
		var tag := str(h["tag"])
		if defection == "none" or tag == "" or not map.countries.has(tag):
			continue
		if now - int(h["since"]) < int(float(str(_val(tree, "defect_delay", "120")))):
			continue
		var o: String = map.provinces[pid].get("owner", "")
		war.controller.erase(pid)
		held.erase(pid)
		map.set_owner_of(pid, tag)
		war.changed.emit()
		army.moved.emit()
		if o == power.player or tag == power.player:
			notice.emit(Loc.s("%s se separou e passou para %s", "%s has defected to %s") % [
					map.provinces[pid].get("name", ""), map.country_name(tag)])


## Revoltas acabadas: sem exércitos rebeldes contra o dono e sem províncias ocupadas por eles.
func _check_ended() -> void:
	for o in war.rebel_wars.keys():
		var alive := false
		for a in army.armies.values():
			if a["tag"] == War.REBELS and a.get("rebel_of", "") == o and not a["regs"].is_empty():
				alive = true
				break
		if not alive:
			for pid in war.controller:
				if war.controller[pid] == War.REBELS and map.provinces[pid].get("owner", "") == o:
					alive = true
					break
		if not alive:
			war.rebel_wars.erase(o)
			war.changed.emit()
			changed.emit()
			if o == power.player:
				notice.emit(Loc.s("A revolta acabou", "The revolt is over"))


## Texto do progresso da revolta da província para a dica da agitação.
func progress_text(pid: int) -> String:
	if not progress.has(pid):
		return ""
	return Loc.s("Progresso da revolta (%s): %d%%", "Revolt progress (%s): %d%%") % [
			Loc.t(type_of(pid) + "_title", type_of(pid)), int(progress[pid])]
