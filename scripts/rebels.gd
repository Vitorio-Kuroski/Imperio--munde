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


static func _val(tree: Variant, key: String, def: Variant) -> Variant:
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
				v += u * f * (espionage.progress_factor(tag, type_of(pid)) if espionage and espionage.supported.has(tag) else 1.0)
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


## Tipo de rebelde da província: sorteio pelos pesos do spawn_chance de cada tipo (`spawn_weight`), como o
## EU4; o sorteio usa uma semente fixa por província e dono (APROXIMAÇÃO: o motor sorteia de novo, aqui a
## facção não muda a cada olhada) e fica em cache por mês. Nacionalistas só com um país para a
## independência (`rebel_tag`). Sem nenhum peso, anti_tax_rebels.
var _type_cache := {}                 # pid -> [mês, dono, tipo]


func type_of(pid: int) -> String:
	var o: String = map.provinces[pid].get("owner", "")
	var now := clock.year * 12 + clock.month if clock else 0
	var c: Variant = _type_cache.get(pid)
	if c is Array and int(c[0]) == now and c[1] == o:
		return c[2]
	var ws := []
	var tot := 0.0
	for t in _types:
		var w := spawn_weight(t, pid)
		if w <= 0.0 or (t == "nationalist_rebels" and rebel_tag(pid) == ""):
			continue
		ws.append([t, w])
		tot += w
	var res := "anti_tax_rebels"
	if tot > 0.0:
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(str(pid) + "|" + o)
		var x := rng.randf() * tot
		for e in ws:
			x -= float(e[1])
			res = e[0]
			if x <= 0.0:
				break
	_type_cache[pid] = [now, o, res]
	return res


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
func rise(pid: int, factor := 1.0) -> Dictionary:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	if o == "":
		return {}
	var t := type_of(pid)
	var tree: Variant = _types.get(t, [])
	var n := maxi(1, int(round(size_of(pid) * factor)))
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
		var oc := occupied_count(o)
		if oc.y > 0 and oc.x * 2 > oc.y:     # CV_BREAK_COUNTRY_CITIES (APROXIMAÇÃO: "may break" = quebra já)
			break_country(o)
			continue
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
		var ids := []
		for a in army.armies.values():
			if a["tag"] == War.REBELS and a.get("rebel_of", "") == o and str(a.get("rebel_type", "")) == t:
				ids.append(int(a["id"]))
		_run_demands(o, t, ids)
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


## Facções do país (lista da aba Estabilidade): revoltas ativas (exércitos REB contra o dono) e possíveis
## (províncias com progresso), agrupadas por tipo e país da revolta, as ativas primeiro e depois pelo
## maior progresso. Cada uma = {type, tag, active, armies [ids], regs, leader, provinces [pids com
## progresso], progress (o maior), occupied (províncias ocupadas por ela)}.
func factions(o: String) -> Array:
	var by := {}
	for a in army.armies.values():
		if a["tag"] != War.REBELS or a.get("rebel_of", "") != o or a["regs"].is_empty():
			continue
		var f := _faction(by, str(a.get("rebel_type", "")), str(a.get("rebel_tag", "")))
		f["active"] = true
		f["armies"].append(int(a["id"]))
		f["regs"] += a["regs"].size()
		if leaders and not leaders.of_army(int(a["id"])).is_empty():
			f["leader"] = true
	for pid in progress:
		if map.provinces[pid].get("owner", "") != o:
			continue
		var t := type_of(pid)
		var f := _faction(by, t, rebel_tag(pid) if t == "nationalist_rebels" else "")
		f["provinces"].append(pid)
		f["progress"] = maxf(float(f["progress"]), float(progress[pid]))
		if not f["active"]:
			f["regs"] = maxi(int(f["regs"]), size_of(pid))
	for pid in held:
		if map.provinces[pid].get("owner", "") == o and war.controller_of(pid) == War.REBELS:
			var f := _faction(by, str(held[pid]["type"]), str(held[pid]["tag"]))
			f["occupied"] += 1
	var out: Array = by.values()
	out.sort_custom(func(a, b): return a["active"] if a["active"] != b["active"] else float(a["progress"]) > float(b["progress"]))
	return out


func _faction(by: Dictionary, t: String, tag: String) -> Dictionary:
	var k := t + "|" + tag
	if not by.has(k):
		by[k] = {"type": t, "tag": tag, "active": false, "armies": [], "regs": 0, "leader": false,
				"provinces": [], "progress": 0.0, "occupied": 0}
	return by[k]


func type_tree(t: String) -> Variant:
	return _types.get(t, [])


## Nome da facção (<tipo>_name do EU4: "$COUNTRY$ Peasants", "$INDEP$ Separatists", "$RELIGION$ Zealots").
func faction_name(o: String, f: Dictionary) -> String:
	return Loc.f(str(f["type"]) + "_name", _vars(o, f), Loc.t(str(f["type"]) + "_title", str(f["type"])))


## O que exigem (demands_description do tipo: "Lowered Taxes", "Independence for $INDEPENDENCE_COUNTRY$").
func demand_name(o: String, f: Dictionary) -> String:
	var k := str(_val(_types.get(str(f["type"]), []), "demands_description", ""))
	return Loc.f(k, _vars(o, f), k) if k != "" else ""


func _vars(o: String, f: Dictionary) -> Dictionary:
	var t := str(f["tag"])
	var rid := ""
	for pid in f["provinces"]:
		rid = str(map.provinces[pid].get("religion", ""))
		break
	if rid == "":
		for id in f["armies"]:
			rid = str(map.provinces[int(army.armies[id]["loc"])].get("religion", ""))
			break
	var rname := str(map.religions.get(rid, {}).get("name", rid))
	var pretender := ""                # general da facção (o pretendente), senão um nome da dinastia do país
	if leaders:
		for id in f["armies"]:
			var l: Dictionary = leaders.of_army(int(id))
			if not l.is_empty():
				pretender = str(l.get("name", ""))
				break
	if pretender == "":
		var m: Variant = map.countries.get(o, {}).get("monarch", {})
		pretender = str(m.get("dynasty", "")) if m is Dictionary else ""
		if pretender == "" and m is Dictionary:
			pretender = str(m.get("name", ""))
	return {"PRETENDER_MONARCH": pretender, "HERETIC": _heresy(rid, f), "HERETIC_RELIGION": _heresy(rid, f),
"COUNTRY": Loc.t(o + "_ADJ", map.country_name(o)), "COUNTRYNAME": map.country_name(o),
			"INDEP": Loc.t(t + "_ADJ", map.country_name(t)) if t != "" else "",
			"INDEPENDENCE_COUNTRY": map.country_name(t) if t != "" else "",
			"RELIGION": rname}


## Aceitar as exigências (CV_ACCEPT_DEMANDS; handle_action_negotiate do tipo): só revoltas ativas cujo
## can_negotiate_trigger vale (CANT_NEGOTIATE). APROXIMAÇÃO: o EU4 também espera um prazo entre negociações.
func why_not_accept(o: String, f: Dictionary) -> String:
	var tree: Variant = _types.get(str(f["type"]), [])
	if str(_val(tree, "handle_action_negotiate", "no")) != "yes":
		return Loc.t("CV_GOVREBELS_HASNOTACCEPTDEMANDS", "Eles nunca vão negociar")
	if not f["active"]:
		return Loc.s("Só com os rebeldes em armas", "Only with rebels in arms")
	var trig: Variant = _val(tree, "can_negotiate_trigger", null)
	if trig is Array and cbs and cbs.check(trig, o, o) != true:
		return Loc.t("CANT_NEGOTIATE", "As exigências são inaceitáveis")
	return ""


## Aceita: roda o demands_enforced_effect do tipo para o dono; os exércitos da facção se dispersam,
## as províncias ocupadas por ela voltam e o progresso das províncias dela zera.
func accept_demands(o: String, f: Dictionary) -> bool:
	if why_not_accept(o, f) != "":
		return false
	_run_demands(o, str(f["type"]), f["armies"])
	_end_faction(o, f)
	if o == power.player:
		notice.emit(Loc.s("Exigências aceitas: %s", "Demands accepted: %s") % faction_name(o, f))
	return true


func _end_faction(o: String, f: Dictionary) -> void:
	for id in f["armies"]:
		if army.armies.has(id):
			army.disband(int(id))
	for pid in held.keys():
		if map.provinces[pid].get("owner", "") == o and str(held[pid]["type"]) == str(f["type"]) \
				and str(held[pid]["tag"]) == str(f["tag"]):
			if war.controller_of(pid) == War.REBELS:
				war.controller.erase(pid)
			held.erase(pid)
	for pid in f["provinces"]:
		progress.erase(pid)
	_check_ended()
	army.moved.emit()
	war.changed.emit()
	changed.emit()


## Províncias do dono ocupadas por rebeldes e o total (CV_BREAK_COUNTRY_CITIES).
func occupied_count(o: String) -> Vector2i:
	var n := 0
	var tot := 0
	for p in map.provinces_of(o):
		if p.get("sea", false):
			continue
		tot += 1
		if war.controller_of(int(p["id"])) == War.REBELS:
			n += 1
	return Vector2i(n, tot)


## Tratamento severo (HARSHTREATMENT_SPEND_DESC): gasta pontos mil para tirar PS_HARSH_TREATMENT_REDUCE (30)
## do progresso das províncias da facção. Custo = PS_HARSH_TREATMENT_COST (200, "Max cost ... scales to
## revolt size") × o maior progresso ÷ 100, mín. MIN_HARSH_TREATMENT_COST (5) (APROXIMAÇÃO da escala do motor).
func harsh_cost(o: String, f: Dictionary) -> int:
	var c := maxf(_d("MIN_HARSH_TREATMENT_COST", 5.0), _d("PS_HARSH_TREATMENT_COST", 200.0) * float(f["progress"]) / 100.0)
	return int(round(c * (1.0 + power.power_cost(o, "harsh_treatment_cost"))))


func why_not_harsh(o: String, f: Dictionary) -> String:
	if f["provinces"].is_empty():
		return Loc.t("HARSH_NO_RR", "Não há possíveis rebeldes para tratar com severidade aqui.")
	if int(power.state[o]["points"]["mil"]) < harsh_cost(o, f):
		return Loc.s("Pontos militares insuficientes", "Not enough military power")
	return ""


func harsh(o: String, f: Dictionary) -> bool:
	if why_not_harsh(o, f) != "":
		return false
	power.state[o]["points"]["mil"] -= harsh_cost(o, f)
	var red := _d("PS_HARSH_TREATMENT_REDUCE", 30.0)
	for pid in f["provinces"]:
		if progress.has(pid):
			var v := float(progress[pid]) - red
			if v <= 0.0:
				progress.erase(pid)
			else:
				progress[pid] = v
	power.changed.emit(o)
	changed.emit()
	return true


## Provocar a revolta (PROVOKE_REVOLT_*): a facção estoura já na província de maior progresso, com
## PROVOKE_REVOLT_SIZE_FACTOR (0,5) a mais de regimentos. Só fora de guerra, sem revolta ativa dela, com
## progresso ≥ PROVOKE_REVOLT_MIN_PROGRESS (50) e sem província dela ocupada ou cercada.
func provoke_size(f: Dictionary) -> int:
	var best := _best_province(f)
	return 0 if best < 0 else maxi(1, int(round(size_of(best) * (1.0 + _d("PROVOKE_REVOLT_SIZE_FACTOR", 0.5)))))


func _best_province(f: Dictionary) -> int:
	var best := -1
	for pid in f["provinces"]:
		if best < 0 or float(progress.get(pid, 0.0)) > float(progress.get(best, 0.0)):
			best = int(pid)
	return best


func why_not_provoke(o: String, f: Dictionary) -> String:
	if f["active"]:
		return Loc.t("PROVOKE_REVOLT_ALREADY_IN_REVOLT", "Já há uma revolta em andamento.")
	if war.at_war(o):
		return Loc.t("PROVOKE_REVOLT_AT_WAR", "Não podemos provocar revoltas em guerra.")
	var mn := _d("PROVOKE_REVOLT_MIN_PROGRESS", 50.0)
	if float(f["progress"]) < mn:
		return Loc.clean(Loc.f("PROVOKE_REVOLT_BELOW_MIN_PROGRESS", {"MIN": "%d%%" % int(mn),
				"PROGRESS": "%d%%" % int(f["progress"])}, "Só revoltas com pelo menos $MIN$ de progresso ($PROGRESS$)."))
	for pid in f["provinces"]:
		if war.controller_of(int(pid)) != o or siege_at(int(pid)):
			return Loc.t("PROVOKE_REVOLT_SIEGED_OR_OCCUPIED", "Há província rebelde ocupada ou cercada.")
	return ""


var siege: Siege                   # main.gd define (PROVOKE_REVOLT_SIEGED_OR_OCCUPIED)
var espionage: Espionage           # main.gd define (rebeldes apoiados avançam mais rápido)


func siege_at(pid: int) -> bool:
	return siege != null and siege.sieges.has(pid)


func provoke(o: String, f: Dictionary) -> bool:
	if why_not_provoke(o, f) != "":
		return false
	var a := rise(_best_province(f), 1.0 + _d("PROVOKE_REVOLT_SIZE_FACTOR", 0.5))
	return not a.is_empty()


## Peso do tipo na província: spawn_chance do tipo (factor × o factor de cada modifier cuja condição vale;
## ROOT = a província, `CasusBelli.root_pid`). Condições que o jogo não conhece não aplicam o modifier.
func spawn_weight(t: String, pid: int) -> float:
	var sc: Variant = _val(_types.get(t, []), "spawn_chance", null)
	if not (sc is Array) or cbs == null:
		return 0.0
	var o: String = map.provinces[pid].get("owner", "")
	var est := _estate_of_type(t)     # rebeldes de um estamento (qizilbash, ghulams...): só quem o tem
	if est != "" and cbs.estates and not cbs.estates.has(o, est):
		return 0.0
	var w := float(str(_val(sc, "factor", "1")))
	cbs.root_pid = pid
	for kv in sc:
		if kv[0] != "modifier" or not (kv[1] is Array):
			continue
		var cond := []
		var f := 1.0
		for x in kv[1]:
			if x[0] == "factor":
				f = float(str(x[1]))
			else:
				cond.append(x)
		if f != 1.0 and cbs.check_province(cond, pid, o, o) == true:
			w *= f
			if w == 0.0:
				break
	cbs.root_pid = -1
	return w


## Estamento citado no spawn_chance do tipo (estate = estate_x), "" se nenhum. APROXIMAÇÃO: o EU4 não diz
## por que os rebeldes de estamento não aparecem em quem não tem o estamento; aqui eles exigem o estamento.
var _type_estate := {}


func _estate_of_type(t: String) -> String:
	if not _type_estate.has(t):
		var m := RegEx.create_from_string("estate = (estate_[a-z_]+)").search(
				JSON.stringify(_val(_types.get(t, []), "spawn_chance", [])).replace('","', " = ").replace('"', ""))
		_type_estate[t] = m.get_string(1) if m else ""
	return _type_estate[t]


## Heresia da facção: uma da lista `heretic` da religião (common/religions), fixa pela facção.
func _heresy(rid: String, f: Dictionary) -> String:
	var list := []
	for grp in Eu4Data.merged("common/religions").values():
		if grp is Array:
			var r: Variant = _val(grp, rid, null)
			if r is Array:
				var h: Variant = _val(r, "heretic", [])
				if h is Array:
					for x in h:
						list.append(str(x[1]) if x is Array else str(x))
	if list.is_empty():
		return str(map.religions.get(rid, {}).get("name", rid))
	var k: String = list[absi(hash(str(f["type"]) + str(f.get("tag", "")) + rid)) % list.size()]
	return Loc.t(k, k.capitalize())


## demands_enforced_effect do tipo para o dono, com o contexto dos rebeldes (`Eu4Effects.rebel_context`:
## o governo que querem — change_government = REB — e o líder — define_ruler = { rebel = yes }).
func _run_demands(o: String, t: String, army_ids: Array) -> void:
	var eff: Variant = _val(_types.get(t, []), "demands_enforced_effect", null)
	if not (eff is Array) or effects == null:
		return
	var leader := ""
	if leaders:
		for id in army_ids:
			var l: Dictionary = leaders.of_army(int(id))
			if not l.is_empty():
				leader = str(l.get("name", ""))
				break
	effects.rebel_context = {"government": str(_val(_types.get(t, []), "government", "any")), "leader": leader}
	effects.run(eff, o)
	effects.rebel_context = {}
	_ally_supporter(o, t)


## Quem apoiava esses rebeldes (`Espionage.supported`) vira aliado do país que eles tomaram
## (SUPPORTREBELSDESCDERIVED: "If the rebels gain power they will become your ally"); nacionalistas com
## país da revolta que existe: aliado dele (APROXIMAÇÃO).
func _ally_supporter(o: String, t: String) -> void:
	if espionage == null or army.diplomacy == null:
		return
	var s: Variant = espionage.supported.get(o)
	if not (s is Dictionary) or str(s["type"]) != t:
		return
	var by := str(s["by"])
	var who := str(s.get("tag", ""))
	if who == "" or not map.countries.has(who) or not map.owns_any(who):
		who = o
	espionage.supported.erase(o)
	if by == who or not map.owns_any(by) or by in army.diplomacy.allies(who) 			or not war.war_between(by, who).is_empty():
		return
	army.diplomacy.add_relation("alliance", by, who)
	if by == power.player or who == power.player:
		notice.emit(Loc.s("%s agora é aliado de %s", "%s is now allied with %s") % [map.country_name(who), map.country_name(by)])
