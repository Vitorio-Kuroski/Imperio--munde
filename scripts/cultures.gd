class_name Cultures
extends RefCounted
## Culturas aceitas (promover/rebaixar, como o EU4 1.37):
##  - Vagas = num_accepted_cultures dos base_values (2) + efeito num_accepted_cultures (ideias, reformas...);
##    a cultura principal não ocupa vaga.
##  - Promover (`promote`): uma cultura presente nas províncias do país, com vaga livre, custa
##    PS_ADD_ACCEPTED_CULTURE (100) pontos diplomáticos × (1 + all_power_cost); a cultura precisa de
##    CULTURE_MIN_DEVELOPMENT_TO_PROMOTE (20) de desenvolvimento no país.
##  - Cultura principal (`set_primary`): uma aceita ou do mesmo grupo da principal, com pelo menos
##    CULTURE_GAIN_THRESHOLD (20%) do desenvolvimento (APROXIMAÇÃO: o EU4 conta só os estados e não diz
##    qual constante usa), custa PS_SET_PRIMARY_CULTURE (100) dip; a antiga vira aceita (APROXIMAÇÃO).
##  - Rebaixar (`demote`): PS_REMOVE_ACCEPTED_CULTURE (10) pontos diplomáticos; as províncias dela ganham o
##    modificador estático `accepted_culture_demoted` (+5 de agitação) por PS_REMOVE_ACCEPTED_CULTURE_UNREST_DURATION
##    (5) anos (`demoted`, lido pela `Unrest`).
##  - Converter a cultura de uma província (`start_conversion`, botão change_culture_button da tela da
##    província): para a cultura principal, custa PS_CHANGE_CULTURE (10) dip × desenvolvimento ×
##    (1 + culture_conversion_cost + all_power_cost) e leva MONTHS_TO_CHANGE_CULTURE (10) meses ×
##    (1 + culture_conversion_time + local_culture_conversion_time) (APROXIMAÇÃO da combinação);
##    uma por vez por país; o relógio para se a província estiver ocupada; cancelar não devolve.
## Mudar a cultura aceita sobe `map.owner_version` (impostos, efetivo e agitação refazem as contas).
## Wiki Culture (VALE SOBRE o que está acima):
##  - Castigo (`penalty`, usado por Economy, Manpower, Navy, Unrest e Religion): 0 = principal/aceita, 1 = mesmo grupo
##    da principal (modificador estático same_culture_group: −15% imposto/efetivo, −10% marinheiros, sem agitação),
##    2 = outro grupo (non_accepted_culture: −33%, −20% marinheiros, −2% força missionária, +2 de agitação); repúblicas
##    (não tribais) somam non_accepted_culture_republic (+10%/+10%/+5%, −0,5 de agitação) no outro grupo.
##  - União cultural (`cultural_union`): o país império (posto 3) ou com 1000 de desenvolvimento aceita todas as
##    culturas do grupo da principal (sem vaga).
##  - Vagas: + num_accepted_cultures das tecnologias dip pesquisadas (+1 nas 8, 14, 20, 26, 31).
##  - Promover: CULTURE_MIN_DEVELOPMENT_TO_PROMOTE (20) de desenvolvimento em núcleos de estados (`state_dev`).
##  - Vagas a menos que as aceitas: a última aceita é rebaixada no fim do mês, sem custo nem agitação.
##  - Cultura principal: CULTURE_GAIN_THRESHOLD do desenvolvimento dos núcleos de estados (não da união cultural).
##  - Conversão: só em núcleo, com a religião do dono e sem separatismo; custo PS_CHANGE_CULTURE × desenvolvimento (até
##    30) × (1 + culture_conversion_cost + all_power_cost + CULTURE_COST_DIFF_ADJACENT −25% se vizinha de uma
##    província própria com a cultura), no mínimo 1 por desenvolvimento; prazo MONTHS_TO_CHANGE_CULTURE (10) meses POR
##    desenvolvimento (o comentário do defines.lua) × (1 + tempo); cancelar antes de 10% devolve os pontos; ao acabar,
##    os países com a cultura antiga como principal ganham converted_our_culture (−30).
## A IA ainda não promove culturas.

signal changed(tag: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var demoted := {}                  # "TAG|cultura" -> AAAAMMDD do fim da agitação
var converting := {}               # pid -> {tag, culture, left, total}
var war: War                       # main.gd define (ocupação)
var unrest: Unrest                 # main.gd define (separatismo)
static var inst: Cultures          # para o `penalty` estático
var _union := {}                   # tag -> [owner_version, união cultural?]


func setup(m: MapView, c: GameClock, pw: MonarchPower) -> void:
	inst = self
	map = m
	clock = c
	power = pw
	clock.month_passed.connect(_on_month)
	map.owner_changed.connect(func(pid: int, _o: String, _n: String): converting.erase(pid))


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func slots(tag: String) -> int:
	var t := 0.0                       # num_accepted_cultures das tecnologias dip pesquisadas
	var techs: Array = map.technologies.get("dip", [])
	for i in mini(TechWindow.level_of(map, tag, "dip", power) + 1, techs.size()):
		t += float(techs[i].get("modifiers", {}).get("num_accepted_cultures", 0.0))
	return int(float(map.trade_rules.get("base_values", {}).get("num_accepted_cultures", 2))
			+ power.modifier(tag, "num_accepted_cultures") + t)


## União cultural (wiki Culture#Cultural union): império (posto 3) ou 1000 de desenvolvimento.
func cultural_union(tag: String) -> bool:
	var u: Array = _union.get(tag, [-1, false])
	if int(u[0]) == map.owner_version:
		return bool(u[1])
	var yes := (power.states != null and power.states.rank(tag) >= 3) or _total_dev(tag) >= 1000
	_union[tag] = [map.owner_version, yes]
	return yes


static func _group_of(map: MapView, cul: String) -> String:
	return str(map.cultures.get(cul, {}).get("group", ""))


## Castigo de cultura na província do país: 0 = principal/aceita (ou do grupo, com a união cultural), 1 = mesmo grupo da
## principal, 2 = outro grupo.
static func penalty(map: MapView, tag: String, cul: String) -> int:
	var c: Dictionary = map.countries.get(tag, {})
	var prim := str(c.get("primary_culture", ""))
	if cul == "" or prim == "" or cul == prim or cul in c.get("accepted_cultures", []):
		return 0
	var g := _group_of(map, cul)
	if g != "" and g == _group_of(map, prim):
		return 0 if inst and inst.cultural_union(tag) else 1
	return 2


## Repúblicas (não tribais) somam non_accepted_culture_republic no outro grupo.
static func republic_sufferance(map: MapView, tag: String) -> bool:
	return str(map.countries.get(tag, {}).get("government", "")) == "republic"


func accepted(tag: String) -> Array:
	return map.countries.get(tag, {}).get("accepted_cultures", [])


func is_accepted(tag: String, cid: String) -> bool:
	return penalty(map, tag, cid) == 0


func free_slots(tag: String) -> int:
	return slots(tag) - accepted(tag).size()


func promote_cost(tag: String) -> int:
	return int(round(_d("PS_ADD_ACCEPTED_CULTURE", 100.0) * maxf(0.0, 1.0 + power.power_cost(tag, "promote_culture_cost"))))


func demote_cost(tag: String) -> int:
	return int(round(_d("PS_REMOVE_ACCEPTED_CULTURE", 10.0) * maxf(0.0, 1.0 + power.power_cost(tag, "promote_culture_cost"))))


func _present(tag: String, cid: String) -> bool:
	return dev_of(tag, cid) > 0


## Desenvolvimento das províncias do país com a cultura.
func dev_of(tag: String, cid: String) -> int:
	var n := 0
	for p in map.provinces_of(tag):
		if str(p.get("culture", "")) == cid:
			n += int(p["development"])
	return n


## Desenvolvimento da cultura em núcleos de estados (wiki: promover exige 20 disso).
func state_dev(tag: String, cid: String = "") -> int:
	var n := 0
	var st: States = power.states
	for p in map.provinces_of(tag):
		if cid != "" and str(p.get("culture", "")) != cid:
			continue
		if p.has("cores") and not (tag in p["cores"]):
			continue
		if st and not st.is_state(tag, st.area_of(p)):
			continue
		n += int(p["development"])
	return n


func _total_dev(tag: String) -> int:
	var n := 0
	for p in map.provinces_of(tag):
		n += int(p["development"])
	return n


func why_not_promote(tag: String, cid: String) -> String:
	if is_accepted(tag, cid):
		return Loc.s("Já é aceita", "Already accepted")
	if not _present(tag, cid):
		return Loc.s("Nenhuma província com essa cultura", "No province with this culture")
	var need := int(_d("CULTURE_MIN_DEVELOPMENT_TO_PROMOTE", 20.0))
	if state_dev(tag, cid) < need:
		return Loc.s("Precisa de %d de desenvolvimento com essa cultura em núcleos de estados (tem %d)",
				"Needs %d development of this culture in state cores (has %d)") % [need, state_dev(tag, cid)]
	if free_slots(tag) <= 0:
		return Loc.f("ACCEPTED_CULTURE_SLOTS_DESC", {"FREE": "0", "MAX": str(slots(tag))}, "Sem vagas livres").split("\n")[0]
	if power.points(tag, "dip") < promote_cost(tag):
		return Loc.s("Pontos diplomáticos insuficientes (%d)", "Not enough diplomatic power (%d)") % promote_cost(tag)
	return ""


func why_not_demote(tag: String, cid: String) -> String:
	if not (cid in accepted(tag)):
		return Loc.s("Não é uma cultura promovida", "Not a promoted culture")
	if power.points(tag, "dip") < demote_cost(tag):
		return Loc.s("Pontos diplomáticos insuficientes (%d)", "Not enough diplomatic power (%d)") % demote_cost(tag)
	return ""


func promote(tag: String, cid: String) -> bool:
	if why_not_promote(tag, cid) != "":
		return false
	power.state[tag]["points"]["dip"] -= promote_cost(tag)
	var c: Dictionary = map.countries[tag]
	var acc: Array = (c.get("accepted_cultures", []) as Array).duplicate()
	acc.append(cid)
	c["accepted_cultures"] = acc
	demoted.erase(tag + "|" + cid)
	_changed(tag)
	return true


func demote(tag: String, cid: String) -> bool:
	if why_not_demote(tag, cid) != "":
		return false
	power.state[tag]["points"]["dip"] -= demote_cost(tag)
	var c: Dictionary = map.countries[tag]
	c["accepted_cultures"] = (c.get("accepted_cultures", []) as Array).filter(func(x): return x != cid)
	demoted[tag + "|" + cid] = _today() + int(_d("PS_REMOVE_ACCEPTED_CULTURE_UNREST_DURATION", 5.0)) * 10000
	_changed(tag)
	return true


func primary_cost(tag: String) -> int:
	return int(round(_d("PS_SET_PRIMARY_CULTURE", 100.0) * maxf(0.0, 1.0 + power.power_cost(tag, "promote_culture_cost"))))


func _name(cid: String) -> String:
	return Loc.t(cid, str(map.cultures.get(cid, {}).get("name", cid)))


func why_not_set_primary(tag: String, cid: String) -> String:
	var c: Dictionary = map.countries.get(tag, {})
	var pc := str(c.get("primary_culture", ""))
	if cid == pc:
		return Loc.f("CULTURE_VIEW_IS_PRIMARY_CULTURE", {"NAME": _name(cid)}, "Já é a cultura principal.")
	var grp := str(map.cultures.get(pc, {}).get("group", ""))
	if not (cid in accepted(tag)) and (grp == "" or str(map.cultures.get(cid, {}).get("group", "")) != grp):
		return Loc.f("SET_PRIMARY_CULTURE_WRONG_TYPE", {"NAME": _name(cid), "GROUP": Loc.t(grp, grp)},
				"Precisa ser aceita ou do mesmo grupo.")
	var need := _d("CULTURE_GAIN_THRESHOLD", 0.2) * 100.0
	var total := maxi(1, state_dev(tag))
	var share := 100.0 * state_dev(tag, cid) / total
	if share < need:
		return Loc.f("SET_PRIMARY_CULTURE_TOO_WEAK", {"NAME": _name(cid), "NEED": str(int(need)), "VAL": str(int(share))},
				"Precisa de %d%% do desenvolvimento." % int(need))
	if power.points(tag, "dip") < primary_cost(tag):
		return Loc.f("SET_PRIMARY_CULTURE_NO_POINTS", {"COST": str(primary_cost(tag)), "VAL": str(power.points(tag, "dip"))},
				"Pontos diplomáticos insuficientes.")
	return ""


func set_primary(tag: String, cid: String) -> bool:
	if why_not_set_primary(tag, cid) != "":
		return false
	power.state[tag]["points"]["dip"] -= primary_cost(tag)
	var c: Dictionary = map.countries[tag]
	var old := str(c.get("primary_culture", ""))
	var acc: Array = (c.get("accepted_cultures", []) as Array).filter(func(x): return x != cid)
	if old != "" and not (old in acc):
		acc.append(old)
	c["accepted_cultures"] = acc
	c["primary_culture"] = cid
	_changed(tag)
	return true


func primary_tooltip(tag: String, cid: String) -> String:
	var t := Loc.f("SET_PRIMARY_CULTURE_COST", {"NAME": _name(cid), "COST": str(primary_cost(tag))},
			"Trocar a cultura principal para %s custa %d dip." % [_name(cid), primary_cost(tag)])
	var why := why_not_set_primary(tag, cid)
	return t + ("\n§R" + why + "§!" if why != "" else "")


## A cultura foi rebaixada há menos de 5 anos neste país? (agitação accepted_culture_demoted)
func recently_demoted(tag: String, cid: String) -> bool:
	var k := tag + "|" + cid
	if not demoted.has(k):
		return false
	if _today() >= int(demoted[k]):
		demoted.erase(k)
		return false
	return true


# ------------------------------------------------------------------ conversão de cultura
func conversion_cost(tag: String, pid: int) -> int:
	var dev := mini(int(map.provinces[pid]["development"]), 30)       # como os núcleos, até 30 de desenvolvimento
	var mod := power.power_cost(tag, "culture_conversion_cost")
	if _adjacent_culture(tag, pid):
		mod += _d("CULTURE_COST_DIFF_ADJACENT", -25.0) / 100.0
	return maxi(dev, int(round(_d("PS_CHANGE_CULTURE", 10.0) * dev * maxf(0.0, 1.0 + mod))))


## Vizinha (ou pelo mar) de uma província própria com a cultura principal (CULTURE_COST_DIFF_ADJACENT).
func _adjacent_culture(tag: String, pid: int) -> bool:
	var target := str(map.countries.get(tag, {}).get("primary_culture", ""))
	for n in map.provinces[pid].get("neighbors", []):
		var q: Dictionary = map.provinces[int(n)]
		if str(q.get("owner", "")) == tag and str(q.get("culture", "")) == target:
			return true
	return false


func conversion_months(tag: String, pid: int) -> int:
	var f := 1.0 + power.modifier(tag, "culture_conversion_time") + map.building_mod(map.provinces[pid], "local_culture_conversion_time")
	var dev := int(map.provinces[pid]["development"])
	return maxi(1, int(round(_d("MONTHS_TO_CHANGE_CULTURE", 10.0) * dev * maxf(0.0, f))))


func _converting_of(tag: String) -> int:
	for pid in converting:
		if converting[pid]["tag"] == tag:
			return pid
	return -1


func why_not_convert(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	if str(p.get("owner", "")) != tag:
		return Loc.s("A província não é nossa", "Not our province")
	var target := str(map.countries[tag].get("primary_culture", ""))
	if target == "" or str(p.get("culture", "")) == target:
		return Loc.s("A província já tem a nossa cultura principal", "The province already has our primary culture")
	if str(map.countries[tag].get("government", "")) == "native":
		return Loc.t("MIGRATORY_TRIBE_CULTURE_CONV", "Tribos não convertem culturas.")
	var busy := _converting_of(tag)
	if busy >= 0 and busy != pid:
		return Loc.s("Já estamos convertendo %s", "Already converting %s") % map.provinces[busy]["name"]
	if war and war.controller_of(pid) != tag:
		return Loc.s("A província está ocupada", "The province is occupied")
	if p.has("cores") and not (tag in p["cores"]):
		return Loc.s("A província não é um núcleo nosso", "The province is not one of our cores")
	if str(p.get("religion", "")) != str(map.countries[tag].get("religion", "")):
		return Loc.s("A província precisa ter a nossa religião", "The province must have our religion")
	if unrest and unrest.years_left(pid) > 0.0:
		return Loc.s("A província tem separatismo", "The province has separatism")
	if power.points(tag, "dip") < conversion_cost(tag, pid):
		return Loc.s("Pontos diplomáticos insuficientes (%d)", "Not enough diplomatic power (%d)") % conversion_cost(tag, pid)
	return ""


func start_conversion(tag: String, pid: int) -> bool:
	if converting.has(pid) or why_not_convert(tag, pid) != "":
		return false
	power.state[tag]["points"]["dip"] -= conversion_cost(tag, pid)
	var m := conversion_months(tag, pid)
	converting[pid] = {"tag": tag, "culture": str(map.countries[tag]["primary_culture"]), "left": m, "total": m,
			"paid": conversion_cost(tag, pid)}
	if tag == power.player:
		changed.emit(tag)
	return true


## Cancelar: antes de 10% do caminho os pontos voltam (wiki Culture#Culture conversion).
func cancel_conversion(pid: int) -> void:
	var t: String = converting.get(pid, {}).get("tag", "")
	if t != "" and conversion_progress(pid) < 0.1 and power.state.has(t):
		power.state[t]["points"]["dip"] += int(converting[pid].get("paid", 0))
	converting.erase(pid)
	if t == power.player:
		changed.emit(t)


func conversion_progress(pid: int) -> float:
	var c: Dictionary = converting.get(pid, {})
	return 0.0 if c.is_empty() else 1.0 - float(c["left"]) / maxf(1.0, float(c["total"]))


const AI_RESERVE := 200          # pontos dip que a IA guarda além do custo (APROXIMAÇÃO)


func _on_month() -> void:
	_ai()
	for pid in converting.keys():
		var c: Dictionary = converting[pid]
		if war and war.controller_of(pid) != c["tag"]:
			continue
		c["left"] = int(c["left"]) - 1
		if int(c["left"]) <= 0:
			converting.erase(pid)
			var old := str(map.provinces[pid].get("culture", ""))
			map.set_culture_of(pid, c["culture"])
			_converted_opinion(c["tag"], old)
			_changed(c["tag"])
	_trim_slots()


## Os países com a cultura antiga como principal: converted_our_culture (−30, common/opinion_modifiers).
func _converted_opinion(tag: String, old: String) -> void:
	if old == "" or power.diplo == null:
		return
	for t in map.countries:
		if t != tag and str(map.countries[t].get("primary_culture", "")) == old and map.owns_any(t):
			power.diplo._add_timed(t, tag, "converted_our_culture")


## Mais aceitas que vagas: a última aceita é rebaixada, sem custo nem agitação (wiki Culture#Accepted cultures).
var _last_slots := {}              # tag -> vagas no mês anterior (só corta quando as vagas diminuem)


func _trim_slots() -> void:
	for tag in map.countries:
		var acc: Array = map.countries[tag].get("accepted_cultures", [])
		if acc.is_empty() or not power.state.has(tag):
			continue
		var s := slots(tag)
		var before := int(_last_slots.get(tag, s))
		_last_slots[tag] = s
		if s < before and acc.size() > s and s >= 0:
			map.countries[tag]["accepted_cultures"] = acc.slice(0, s)
			_changed(tag)


## IA (cada país uma vez por ano, no seu mês; APROXIMAÇÃO): promove a não aceita de maior desenvolvimento
## quando há vaga e, sem nada a promover, converte a província de cultura não aceita mais barata.
func _ai() -> void:
	var m := clock.month - 1
	for tag in map.countries:
		if tag == power.player or not power.state.has(tag) or absi(hash(tag)) % 12 != m or not map.owns_any(tag):
			continue
		var dip := power.points(tag, "dip")
		if free_slots(tag) > 0 and dip >= promote_cost(tag) + AI_RESERVE:
			var best := ""
			var bd := 0
			var devs := {}
			for p in map.provinces_of(tag):
				var cid := str(p.get("culture", ""))
				if cid != "" and not is_accepted(tag, cid):
					devs[cid] = int(devs.get(cid, 0)) + int(p["development"])
			for cid in devs:
				if devs[cid] > bd:
					bd = devs[cid]
					best = cid
			if best != "" and why_not_promote(tag, best) == "":
				promote(tag, best)
				continue
		if _converting_of(tag) < 0 and dip >= AI_RESERVE * 2:
			var pick := -1
			var pc := 1 << 30
			for p in map.provinces_of(tag):
				var cid := str(p.get("culture", ""))
				if cid != "" and not is_accepted(tag, cid) and why_not_convert(tag, p["id"]) == "":
					var c := conversion_cost(tag, p["id"])
					if c < pc:
						pc = c
						pick = p["id"]
			if pick >= 0 and dip >= pc + AI_RESERVE:
				start_conversion(tag, pick)


func conversion_tooltip(tag: String, pid: int) -> String:
	if converting.has(pid):
		return Loc.t("CANCEL_CULTURE_CONVERT", "Cancelar a conversão de cultura.") + "\n" + Loc.s("Progresso: %d%%", "Progress: %d%%") \
				% roundi(conversion_progress(pid) * 100.0)
	var target := str(map.countries[tag].get("primary_culture", ""))
	var t := Loc.f("CHANGE_CULTURE_TO", {"CULTURE": _name(target)}, "Converter para " + _name(target)) + "\n" \
			+ Loc.f("CHANGE_CULTURE_EXPLAIN_BUY", {"POINTS": str(conversion_cost(tag, pid)), "CULTURE": _name(target)},
			"Gastar %d dip para converter." % conversion_cost(tag, pid)) + "\n" \
			+ Loc.s("Leva %d meses", "Takes %d months") % conversion_months(tag, pid)
	var why := why_not_convert(tag, pid)
	return t + ("\n§R" + why + "§!" if why != "" else "")


func _changed(tag: String) -> void:
	map.owner_version += 1
	power.invalidate(tag)
	if tag == power.player:
		changed.emit(tag)


func promote_tooltip(tag: String, cid: String) -> String:
	var name := Loc.t(cid, str(map.cultures.get(cid, {}).get("name", cid)))
	var t := Loc.t("PROMOTE_CULTURE", "Promover cultura") + "\n" + Loc.f("PROMOTE_CULTURE_CONFIRM_DESC",
			{"NAME": name, "COST": str(promote_cost(tag))}, "Promover %s custa %d pontos diplomáticos." % [name, promote_cost(tag)]).split("\n")[0]
	var why := why_not_promote(tag, cid)
	return t + ("\n§R" + why + "§!" if why != "" else "")


func demote_tooltip(tag: String, cid: String) -> String:
	var t := Loc.t("DEMOTE_CULTURE", "Rebaixar cultura") + "\n" + demote_desc(tag, cid)
	var why := why_not_demote(tag, cid)
	return t + ("\n§R" + why + "§!" if why != "" else "")


func demote_desc(tag: String, cid: String) -> String:
	var name := Loc.t(cid, str(map.cultures.get(cid, {}).get("name", cid)))
	var sm := WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("accepted_culture_demoted", []))
	return Loc.f("DEMOTE_CULTURE_CONFIRM_DESC", {"NAME": name, "COST": str(demote_cost(tag)),
			"UNREST": str(snappedf(float(sm.get("local_unrest", 5.0)), 0.01)), "YEARS": str(int(_d("PS_REMOVE_ACCEPTED_CULTURE_UNREST_DURATION", 5.0)))},
			"Rebaixar %s custa %d pontos diplomáticos." % [name, demote_cost(tag)])


func slots_tooltip(tag: String) -> String:
	return Loc.f("ACCEPTED_CULTURE_SLOTS_DESC", {"FREE": str(maxi(0, free_slots(tag))), "MAX": str(slots(tag))},
			"%d de %d vagas livres" % [maxi(0, free_slots(tag)), slots(tag)]).strip_edges()
