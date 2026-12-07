class_name Cultures
extends RefCounted
## Culturas aceitas (promover/rebaixar, como o EU4 1.37):
##  - Vagas = num_accepted_cultures dos base_values (2) + efeito num_accepted_cultures (ideias, reformas...);
##    a cultura principal não ocupa vaga.
##  - Promover (`promote`): uma cultura presente nas províncias do país, com vaga livre, custa
##    PS_ADD_ACCEPTED_CULTURE (100) pontos diplomáticos × (1 + all_power_cost).
##  - Rebaixar (`demote`): PS_REMOVE_ACCEPTED_CULTURE (10) pontos diplomáticos; as províncias dela ganham o
##    modificador estático `accepted_culture_demoted` (+5 de agitação) por PS_REMOVE_ACCEPTED_CULTURE_UNREST_DURATION
##    (5) anos (`demoted`, lido pela `Unrest`).
## Mudar a cultura aceita sobe `map.owner_version` (impostos, efetivo e agitação refazem as contas).
## A IA ainda não promove culturas.

signal changed(tag: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var demoted := {}                  # "TAG|cultura" -> AAAAMMDD do fim da agitação


func setup(m: MapView, c: GameClock, pw: MonarchPower) -> void:
	map = m
	clock = c
	power = pw


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NCountry", k, def))


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func slots(tag: String) -> int:
	return int(float(map.trade_rules.get("base_values", {}).get("num_accepted_cultures", 2))
			+ power.modifier(tag, "num_accepted_cultures"))


func accepted(tag: String) -> Array:
	return map.countries.get(tag, {}).get("accepted_cultures", [])


func is_accepted(tag: String, cid: String) -> bool:
	var c: Dictionary = map.countries.get(tag, {})
	return cid == str(c.get("primary_culture", "")) or cid in c.get("accepted_cultures", [])


func free_slots(tag: String) -> int:
	return slots(tag) - accepted(tag).size()


func promote_cost(tag: String) -> int:
	return int(round(_d("PS_ADD_ACCEPTED_CULTURE", 100.0) * maxf(0.0, 1.0 + power.power_cost(tag, "promote_culture_cost"))))


func demote_cost(tag: String) -> int:
	return int(round(_d("PS_REMOVE_ACCEPTED_CULTURE", 10.0) * maxf(0.0, 1.0 + power.power_cost(tag, "promote_culture_cost"))))


func _present(tag: String, cid: String) -> bool:
	for p in map.provinces_of(tag):
		if str(p.get("culture", "")) == cid:
			return true
	return false


func why_not_promote(tag: String, cid: String) -> String:
	if is_accepted(tag, cid):
		return Loc.s("Já é aceita", "Already accepted")
	if not _present(tag, cid):
		return Loc.s("Nenhuma província com essa cultura", "No province with this culture")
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


## A cultura foi rebaixada há menos de 5 anos neste país? (agitação accepted_culture_demoted)
func recently_demoted(tag: String, cid: String) -> bool:
	var k := tag + "|" + cid
	if not demoted.has(k):
		return false
	if _today() >= int(demoted[k]):
		demoted.erase(k)
		return false
	return true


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
