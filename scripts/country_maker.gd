class_name CountryMaker
extends RefCounted
## Cria em jogo um país que não existe (libertar países anexados na paz), como no EU4: os dados vêm do
## history/countries da tag (governo, reformas, posto, grupo tecnológico, religião, cultura principal e
## aceitas, capital; blocos datados até a data atual), a cor de common/countries (achado por
## common/country_tags), o nome da localização e as ideias nacionais de common/ideas (`Eu4Effects`).
## Governante novo sorteado (`Succession._new_person`; APROXIMAÇÃO: o motor do EU4 também sorteia).
## O estado inicial de cada sistema é o de 1444 (pontos de monarca 50, tecnologia do grupo, prestígio,
## estabilidade e cansaço 0, legitimidade 100, tesouro inicial). Sem bandeira (o atlas só tem as de 1444).

var map: MapView
var clock: GameClock
var power: MonarchPower
var prestige: Prestige
var stability: Stability
var legitimacy: Legitimacy
var tradition: Tradition
var war_exhaustion: WarExhaustion
var economy: Economy
var institutions: Institutions
var succession: Succession
var effects: Eu4Effects


## Árvore do history/countries da tag ("FIN - Finland"); [] se não houver.
func _history(tag: String) -> Array:
	var h := Eu4Data.folder("history/countries")
	for k in h:
		if str(k).begins_with(tag + " ") or str(k) == tag:
			return h[k] if h[k] is Array else []
	return []


## Dá para criar: a tag tem histórico e não é um país que já existe com terras.
func can_create(tag: String) -> bool:
	if tag == "" or (map.countries.has(tag) and map.owns_any(tag)):
		return false
	return not _history(tag).is_empty()


static func _date_num(s: String) -> int:
	var p := s.split(".")
	if p.size() != 3 or not p[0].is_valid_int():
		return -1
	return int(p[0]) * 10000 + int(p[1]) * 100 + int(p[2])


func _apply(c: Dictionary, tree: Array) -> void:
	for kv in tree:
		var k := str(kv[0])
		var v: Variant = kv[1]
		match k:
			"government":
				c["government"] = str(v)
			"add_government_reform":
				if not (str(v) in c["reforms"]):
					c["reforms"].append(str(v))
			"government_rank":
				c["rank"] = int(str(v))
			"technology_group":
				c["tech_group"] = str(v)
			"religion":
				c["religion"] = str(v)
			"primary_culture":
				c["primary_culture"] = str(v)
			"add_accepted_culture":
				if not (str(v) in c["accepted_cultures"]):
					c["accepted_cultures"].append(str(v))
			"remove_accepted_culture":
				c["accepted_cultures"].erase(str(v))
			"capital":
				c["_capital"] = int(str(v))
			"mercantilism":
				c["mercantilism"] = float(str(v))


## Cria `tag` com as províncias `pids` (a capital do histórico se estiver entre elas, senão a de maior
## desenvolvimento). Devolve se criou.
func create(tag: String, pids: Array) -> bool:
	if pids.is_empty() or not can_create(tag):
		return false
	var c: Dictionary = map.countries.get(tag, {}).duplicate(true) if map.countries.has(tag) else {}
	c["tag"] = tag
	c["reforms"] = []
	c["accepted_cultures"] = []
	var hist := _history(tag)
	_apply(c, hist)
	var today := clock.year * 10000 + clock.month * 100 + clock.day
	for kv in hist:
		var d := _date_num(str(kv[0]))
		if d > 0 and d <= today and kv[1] is Array:
			_apply(c, kv[1])
	c["name"] = Loc.t(tag, tag)
	var file := str(Eu4Data.merged("common/country_tags").get(tag, ""))
	var def: Variant = Eu4Data.folder("common/countries").get(file.get_file().get_basename()) if file != "" else null
	c["color"] = [128, 128, 128]
	if def is Array:
		for kv in def:
			if kv[0] == "color" and kv[1] is Array and kv[1].size() >= 3:
				c["color"] = [int(float(str(kv[1][0][1]))), int(float(str(kv[1][1][1]))), int(float(str(kv[1][2][1])))]
	var cap := int(c.get("_capital", -1))
	c.erase("_capital")
	if not (cap in pids):
		cap = int(pids[0])
		for pid in pids:
			if float(map.provinces[int(pid)]["development"]) > float(map.provinces[cap]["development"]):
				cap = int(pid)
	c["capital"] = cap
	c.erase("monarch")
	c.erase("heir")
	c.erase("flag")
	if effects:
		var ideas := effects._national_ideas_of(tag)
		if ideas != "":
			c["ideas"] = ideas
	map.add_country(c)
	_init_systems(tag)
	for pid in pids:
		var p: Dictionary = map.provinces[int(pid)]
		var cores: Array = p.get("cores", [p["owner"]])
		if not (tag in cores):
			cores.append(tag)
		p["cores"] = cores
		map.set_owner_of(int(pid), tag)
	if institutions:
		for iid in institutions.born:
			if institutions.present(tag, str(iid)) >= Institutions.START_EMBRACE:
				institutions.embraced[tag][str(iid)] = true
	if succession:
		map.countries[tag]["monarch"] = succession._new_person(tag, 20 + succession._rng.randi_range(0, 20))
		succession._schedule(tag, false)
	power.invalidate(tag)
	return true


func _init_systems(tag: String) -> void:
	var g: String = map.countries[tag].get("tech_group", "")
	var lvl := int(map.tech_groups[g]["start_level"]) if map.tech_groups.has(g) else 0
	power.state[tag] = {"points": {"adm": MonarchPower.START_POINTS, "dip": MonarchPower.START_POINTS,
			"mil": MonarchPower.START_POINTS}, "tech": {"adm": lvl, "dip": lvl, "mil": lvl}, "groups": []}
	if prestige:
		prestige.value[tag] = 0.0
	if stability:
		stability.value[tag] = Stability.START
	if legitimacy:
		var k := legitimacy.kind_for(tag)
		if k != "":
			legitimacy.kinds[tag] = k
			legitimacy.value[tag] = Legitimacy.START
	if tradition:
		tradition.army[tag] = 0.0
		tradition.navy[tag] = 0.0
	if war_exhaustion:
		war_exhaustion.value[tag] = 0.0
	if economy:
		economy.treasury[tag] = Economy.START_TREASURY
	if institutions:
		institutions.embraced[tag] = {}
