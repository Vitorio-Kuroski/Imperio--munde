class_name Leaders
extends RefCounted
## Generais, regras do EU4:
##  - Recrutar custa PS_BUY_GENERAL (50, NCountry) pontos mil × (1 + leader_cost).
##  - Pontos (fogo/choque/manobra/cerco, até LEADER_MAX_PIPS 6 cada, no mínimo LEADER_MIN_PIPS 1 no
##    total) sorteados pela tradição militar: total = tradição ÷ 20 × REGULAR_LEADER_POWER + 0–4
##    sorteado, o cerco com ¼ do peso dos outros. APROXIMAÇÃO: o sorteio é do motor do EU4.
##  - Líderes além do grátis (free_leader_pool dos valores básicos (1) + efeitos) custam
##    LEADER_MAINTENANCE_COST (1) ponto mil por mês cada.
##  - Em 1444: os `leader = { type = general ... }` datados do history/countries até a data de início
##    e sem death_date passada (os generais-governantes de dentro de monarch/heir ainda não existem).
##  - Nome: um dos monarch_names e um dos leader_names do país (common/countries); idade entre
##    LEADER_MINIMUM_AGE (16) e + LEADER_MAX_RANDOM_YEARS (25).
##  - Morte: chance anual (idade ÷ LEADER_AGE_DEATH_FACTOR + anos de serviço ÷
##    LEADER_WORK_YEARS_DEATH_FACTOR) % (APROXIMAÇÃO da fórmula), sorteada todo mês.
##  - Batalha: a diferença de fogo/choque entre os generais dos dois lados (só a favor de quem tem
##    mais) soma ao dado da fase; cerco: os pontos de cerco somam ao dado do cerco.
##  - IA: em guerra, um general para cada REGIMENTS_PER_GENERAL (15) regimentos, até o grátis,
##    colocado nos maiores exércitos.

signal changed(tag: String)

var map: MapView
var clock: GameClock
var power: MonarchPower
var army: Army
var war: War
var tradition: Tradition
var leaders := {}                # id -> {id, tag, name, type, fire, shock, maneuver, siege, birth, since, army, traits}
var personalities := {}          # traço -> {allow: árvore, mods: {chave: número}} (common/leader_personalities)
var _next := 1
var _rng := RandomNumberGenerator.new()
var _names := {}                 # tag -> [primeiros nomes, sobrenomes]


func setup(m: MapView, c: GameClock, pw: MonarchPower, a: Army, w: War, tr: Tradition) -> void:
	map = m
	clock = c
	power = pw
	army = a
	war = w
	tradition = tr
	_rng.seed = 1444
	_load_personalities()
	_history()
	clock.month_passed.connect(_on_month)


func _load_personalities() -> void:
	var lp := Eu4Data.merged("common/leader_personalities")
	for id in lp:
		if not (lp[id] is Array):
			continue
		var p := {"allow": [], "mods": {}}
		for kv in lp[id]:
			if str(kv[0]) == "allow" and kv[1] is Array:
				p["allow"] = kv[1]
			elif str(kv[1]).is_valid_float():
				p["mods"][str(kv[0])] = float(kv[1])
		personalities[str(id)] = p


## O traço vale para o general no exército `army_id`? (allow: is_admiral, always, <tipo>_fraction).
func trait_allowed(t: String, army_id: int) -> bool:
	if not personalities.has(t):
		return false
	var a: Dictionary = army.armies.get(army_id, {})
	for kv in personalities[t]["allow"]:
		var k := str(kv[0])
		var v := str(kv[1])
		if k == "is_admiral":
			if v == "yes":
				return false
		elif k == "always":
			if v != "yes":
				return false
		elif k.ends_with("_fraction"):
			var ty := k.trim_suffix("_fraction")
			if not ty in ["infantry", "cavalry", "artillery"] or a.is_empty() or a["regs"].is_empty():
				return false
			var n := 0
			for r in a["regs"]:
				if r["type"] == ty:
					n += 1
			if float(n) / float(a["regs"].size()) < float(v):
				return false
		else:
			return false
	return true


## Efeitos somados dos traços do general.
func trait_mods(l: Dictionary) -> Dictionary:
	var out := {}
	for t in l.get("traits", []):
		var m: Dictionary = personalities.get(t, {}).get("mods", {})
		for k in m:
			out[k] = float(out.get(k, 0.0)) + float(m[k])
	return out


## Efeito `key` do traço do general do exército (0 sem general).
func army_mod(army_id: int, key: String) -> float:
	var l := of_army(army_id)
	return float(trait_mods(l).get(key, 0.0)) if not l.is_empty() else 0.0


## Depois de vencer uma batalha, o general de cada exército vencedor sem traço ganha um com
## LEADER_GAIN_PERSONALITY_BASE_CHANCE (20%) (APROXIMAÇÃO: a regra do motor não está nos arquivos),
## sorteado entre os que o `allow` permite para o exército dele.
func battle_won(ids: Array) -> void:
	var chance := _d("NMilitary", "LEADER_GAIN_PERSONALITY_BASE_CHANCE", 20.0)
	for id in ids:
		var l := of_army(int(id))
		if l.is_empty() or not l.get("traits", []).is_empty() or _rng.randf() * 100.0 >= chance:
			continue
		var opts := []
		for t in personalities:
			if trait_allowed(t, int(id)):
				opts.append(t)
		if not opts.is_empty():
			l["traits"] = [opts[_rng.randi_range(0, opts.size() - 1)]]
			if l["tag"] == power.player:
				changed.emit(l["tag"])


## Dica dos traços: nome e efeitos (`fmt_mods` = o formatador da janela de ideias).
func traits_text(l: Dictionary, fmt_mods: Callable) -> String:
	var out := []
	for t in l.get("traits", []):
		var s := trait_name(t)
		var m: Dictionary = personalities.get(t, {}).get("mods", {})
		if not m.is_empty() and fmt_mods.is_valid():
			s += "\n" + str(fmt_mods.call(m))
		out.append(s)
	return "\n".join(out)


## Nome do traço (localização do EU4).
static func trait_name(t: String) -> String:
	return Loc.t(t, t.trim_suffix("_personality").capitalize())


func _d(block: String, k: String, def: float) -> float:
	return float(Eu4Data.define(block, k, def))


static func _date_num(s: String) -> int:
	var p := s.split(".")
	if p.size() != 3 or not p[0].is_valid_int():
		return 0
	return int(p[0]) * 10000 + int(p[1]) * 100 + int(p[2])


func _today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


func _history() -> void:
	var cutoff := _today()
	var hc := Eu4Data.folder("history/countries")
	for fname in hc:
		var tag := str(fname).substr(0, 3)
		if not map.countries.has(tag):
			continue
		for kv in hc[fname]:
			var dn := _date_num(str(kv[0]))
			if dn == 0 or dn > cutoff or not (kv[1] is Array):
				continue
			for e in kv[1]:
				if str(e[0]) != "leader" or not (e[1] is Array):
					continue
				var l := {}
				for x in e[1]:
					l[str(x[0])] = str(x[1])
				if l.get("type", "") != "general":
					continue
				if l.has("death_date") and _date_num(l["death_date"]) <= cutoff:
					continue
				var id := _add(tag, l.get("name", "?").replace("\"", ""), int(l.get("fire", "0")),
						int(l.get("shock", "0")), int(l.get("manuever", l.get("maneuver", "0"))), int(l.get("siege", "0")))
				leaders[id]["since"] = dn / 10000
				if personalities.has(l.get("personality", "")):
					leaders[id]["traits"] = [l["personality"]]


func _add(tag: String, name: String, f: int, s: int, m: int, sg: int) -> int:
	var id := _next
	_next += 1
	var age := int(_d("NMilitary", "LEADER_MINIMUM_AGE", 16)) + _rng.randi_range(0, int(_d("NMilitary", "LEADER_MAX_RANDOM_YEARS", 25)))
	leaders[id] = {"id": id, "tag": tag, "name": name, "type": "general", "fire": f, "shock": s,
			"maneuver": m, "siege": sg, "birth": clock.year - age, "since": clock.year, "army": -1, "traits": []}
	return id


# ------------------------------------------------------------------ consultas
func of(tag: String) -> Array:
	var out := []
	for l in leaders.values():
		if l["tag"] == tag:
			out.append(l)
	out.sort_custom(func(a, b): return int(a["id"]) < int(b["id"]))
	return out


func free_pool(tag: String) -> int:
	var bv: Dictionary = map.trade_rules.get("base_values", {})
	return maxi(0, roundi(float(bv.get("free_leader_pool", 1)) + power.modifier(tag, "free_leader_pool")))


func upkeep(tag: String) -> float:
	var n := 0                          # governante/herdeiro general não custa manutenção
	var sea := 0
	for l in of(tag):
		if str(l.get("ruler", "")) == "":
			if l["type"] in ["admiral", "explorer"]:
				sea += 1
			else:
				n += 1
	# cada 100 de limite de força dá 1,25 general grátis em terra, e o naval, no mar (modificadores estáticos)
	n = maxi(0, n - (floori(army.force_limit(tag) * 0.0125) if army else 0))
	sea = maxi(0, sea - (floori(navy.force_limit(tag) * 0.0125) if navy else 0))
	return maxf(0.0, n + sea - free_pool(tag)) * _d("NMilitary", "LEADER_MAINTENANCE_COST", 1.0)


func cost(tag: String) -> int:
	return roundi(_d("NCountry", "PS_BUY_GENERAL", 50) * maxf(0.0, 1.0 + power.power_cost(tag, "leader_cost")))


func of_army(army_id: int) -> Dictionary:
	for l in leaders.values():
		if int(l["army"]) == army_id:
			return l
	return {}


func age(l: Dictionary) -> int:
	return clock.year - int(l["birth"])


func pips(l: Dictionary) -> int:
	return int(l["fire"]) + int(l["shock"]) + int(l["maneuver"]) + int(l["siege"])


## General de um lado de uma batalha (exércitos `ids`): o de mais pontos.
func best_of(ids: Array) -> Dictionary:
	var best := {}
	for id in ids:
		var l := of_army(int(id))
		if not l.is_empty() and (best.is_empty() or pips(l) > pips(best)):
			best = l
	return best


static func short(l: Dictionary) -> String:
	return "%d/%d/%d/%d" % [int(l["fire"]), int(l["shock"]), int(l["maneuver"]), int(l["siege"])]


# ------------------------------------------------------------------ ações
func why_not_recruit(tag: String) -> String:
	if power.points(tag, "mil") < cost(tag):
		return Loc.s("Faltam pontos militares (%d de %d)", "Not enough military power (%d of %d)") % [
				power.points(tag, "mil"), cost(tag)]
	return ""


## Conquistador (RECRUIT_CONQUISTADOR): exige o efeito may_explore (ideias de exploração e nacionais);
## PS_BUY_CONQUISTADOR (50) mil × (1 + leader_cost); pontos sorteados com EXPLORER_LEADER_POWER (0,8) no
## lugar do REGULAR_LEADER_POWER. O exército dele entra na Terra Incógnita (`Army.can_enter`).
func may_explore(tag: String) -> bool:
	return power.modifier(tag, "may_explore") > 0.0


func conquistador_cost(tag: String) -> int:
	return roundi(_d("NCountry", "PS_BUY_CONQUISTADOR", 50) * maxf(0.0, 1.0 + power.power_cost(tag, "leader_cost")))


func why_not_recruit_conquistador(tag: String) -> String:
	if not may_explore(tag):
		return Loc.s("Precisa de ideias que liberem a exploração (may_explore)", "Requires ideas that allow exploration (may_explore)")
	if power.points(tag, "mil") < conquistador_cost(tag):
		return Loc.s("Faltam pontos militares (%d de %d)", "Not enough military power (%d of %d)") % [
				power.points(tag, "mil"), conquistador_cost(tag)]
	return ""


func recruit_conquistador(tag: String) -> int:
	if why_not_recruit_conquistador(tag) != "":
		return -1
	power.state[tag]["points"]["mil"] -= conquistador_cost(tag)
	var p := _roll(tag, 0, "EXPLORER_LEADER_POWER")
	var id := _add(tag, _gen_name(tag), p["fire"], p["shock"], p["maneuver"], p["siege"])
	leaders[id]["type"] = "conquistador"
	power.notify(tag)
	_changed(tag)
	return id


## Explorador (RECRUIT_EXPLORER): como o conquistador (may_explore, PS_BUY_EXPLORER pontos dip — £dip da
## RECRUIT_EXPLORER_IRO —, EXPLORER_LEADER_POWER),
## mas lidera uma frota (`fleet` = id da frota em `Navy`): a frota com explorador entra no mar desconhecido.
var navy: Navy                     # main.gd define (frotas dos exploradores)


func explorer_cost(tag: String) -> int:
	return roundi(_d("NCountry", "PS_BUY_EXPLORER", 50) * maxf(0.0, 1.0 + power.power_cost(tag, "leader_cost")))


func why_not_recruit_explorer(tag: String) -> String:
	if not may_explore(tag):
		return Loc.s("Precisa de ideias que liberem a exploração (may_explore)", "Requires ideas that allow exploration (may_explore)")
	if power.points(tag, "dip") < explorer_cost(tag):
		return Loc.s("Faltam pontos diplomáticos (%d de %d)", "Not enough diplomatic power (%d of %d)") % [
				power.points(tag, "dip"), explorer_cost(tag)]
	return ""


func recruit_explorer(tag: String) -> int:
	if why_not_recruit_explorer(tag) != "":
		return -1
	power.state[tag]["points"]["dip"] -= explorer_cost(tag)
	var p := _roll(tag, 0, "EXPLORER_LEADER_POWER")
	var id := _add(tag, _gen_name(tag), p["fire"], p["shock"], p["maneuver"], p["siege"])
	leaders[id]["type"] = "explorer"
	leaders[id]["fleet"] = -1
	# APROXIMAÇÃO: o painel da frota ainda não existe; o explorador vai para a maior frota sem líder
	if navy:
		var best := {}
		for f in navy.fleets_of(tag):
			if of_fleet(int(f["id"])).is_empty() and (best.is_empty() or f["ships"].size() > best["ships"].size()):
				best = f
		if not best.is_empty():
			leaders[id]["fleet"] = int(best["id"])
	power.notify(tag)
	_changed(tag)
	return id


## Almirante (RECRUIT_ADMIRAL): PS_BUY_ADMIRAL (50) pontos dip (£dip da RECRUIT_ADMIRAL_IRO) × (1 + leader_cost),
## pontos sorteados pela tradição naval (REGULAR_LEADER_POWER); vai para a maior frota sem líder (APROXIMAÇÃO:
## o painel da frota não existe). No combate naval os pontos de fogo/choque somam ao dado (`Navy._round`).
func admiral_cost(tag: String) -> int:
	return roundi(_d("NCountry", "PS_BUY_ADMIRAL", 50) * maxf(0.0, 1.0 + power.power_cost(tag, "leader_cost")))


func why_not_recruit_admiral(tag: String) -> String:
	if power.points(tag, "dip") < admiral_cost(tag):
		return Loc.s("Faltam pontos diplomáticos (%d de %d)", "Not enough diplomatic power (%d of %d)") % [
				power.points(tag, "dip"), admiral_cost(tag)]
	return ""


func recruit_admiral(tag: String) -> int:
	if why_not_recruit_admiral(tag) != "":
		return -1
	power.state[tag]["points"]["dip"] -= admiral_cost(tag)
	var p := _roll(tag, 0, "REGULAR_LEADER_POWER", true)
	var id := _add(tag, _gen_name(tag), p["fire"], p["shock"], p["maneuver"], p["siege"])
	leaders[id]["type"] = "admiral"
	leaders[id]["fleet"] = -1
	if navy:
		var best := {}
		for f in navy.fleets_of(tag):
			if of_fleet(int(f["id"])).is_empty() and (best.is_empty() or f["ships"].size() > best["ships"].size()):
				best = f
		if not best.is_empty():
			leaders[id]["fleet"] = int(best["id"])
	power.notify(tag)
	_changed(tag)
	return id


func explorer_of_fleet(fid: int) -> bool:
	for l in leaders.values():
		if str(l.get("type", "")) == "explorer" and int(l.get("fleet", -1)) == fid:
			return true
	return false


func of_fleet(fid: int) -> Dictionary:
	for l in leaders.values():
		if int(l.get("fleet", -1)) == fid:
			return l
	return {}


## Põe o explorador `id` na frota `fid` (−1 tira); a frota antiga dele fica sem.
func assign_fleet(id: int, fid: int) -> void:
	var l: Dictionary = leaders.get(id, {})
	if l.is_empty():
		return
	if fid >= 0:
		var old := of_fleet(fid)
		if not old.is_empty():
			old["fleet"] = -1
	l["fleet"] = fid
	_changed(l["tag"])


## O exército tem um conquistador?
func explores(army_id: int) -> bool:
	return army_id >= 0 and str(of_army(army_id).get("type", "")) == "conquistador"


## Quadro do GFX_leader_types: 0 general, 2 conquistador, 4 governante general, 5 herdeiro general.
static func type_frame(l: Dictionary) -> int:
	if str(l.get("type", "")) == "conquistador":
		return 2
	if str(l.get("type", "")) == "explorer":
		return 3
	if str(l.get("type", "")) == "admiral":
		return 1
	match str(l.get("ruler", "")):
		"ruler":
			return 4
		"heir":
			return 5
	return 0


func recruit(tag: String) -> int:
	if why_not_recruit(tag) != "":
		return -1
	power.state[tag]["points"]["mil"] -= cost(tag)
	var p := _roll(tag, 0)
	var id := _add(tag, _gen_name(tag), p["fire"], p["shock"], p["maneuver"], p["siege"])
	power.notify(tag)
	_changed(tag)
	return id


## Pontos sorteados pela tradição militar (+ `bonus` pontos no total).
func _roll(tag: String, bonus: int, power_key := "REGULAR_LEADER_POWER", naval := false) -> Dictionary:
	var at := (tradition.navy_of(tag) if naval else tradition.of(tag)) if tradition else 0.0
	var total := clampi(roundi(at / 20.0 * _d("NMilitary", power_key, 1.0)) + _rng.randi_range(0, 4) + bonus,
			int(_d("NMilitary", "LEADER_MIN_PIPS", 1)), 4 * int(_d("NMilitary", "LEADER_MAX_PIPS", 6)))
	var p := {"fire": 0, "shock": 0, "maneuver": 0, "siege": 0}
	var mx := int(_d("NMilitary", "LEADER_MAX_PIPS", 6))
	var weights := {"fire": 1.0, "shock": 1.0, "maneuver": 1.0, "siege": 0.25}
	for i in total:
		var opts := []
		var sum := 0.0
		for k in p:
			if int(p[k]) < mx:
				opts.append(k)
				sum += weights[k]
		if opts.is_empty():
			break
		var r := _rng.randf() * sum
		for k in opts:
			r -= weights[k]
			if r <= 0.0:
				p[k] = int(p[k]) + 1
				break
	return p


# ------------------------------------------------------------------ governante/herdeiro general
## O governante ("ruler") ou o herdeiro ("heir") já é general?
func ruler_general(tag: String, who: String) -> Dictionary:
	for l in leaders.values():
		if l["tag"] == tag and str(l.get("ruler", "")) == who:
			return l
	return {}


func _person(tag: String, who: String) -> Dictionary:
	var c: Dictionary = map.countries.get(tag, {})
	var p: Variant = c.get("monarch" if who == "ruler" else "heir", {})
	return p if p is Dictionary else {}


## Motivo de não poder fazer do governante/herdeiro um general ("" = pode).
func why_not_ruler_general(tag: String, who: String) -> String:
	var p := _person(tag, who)
	if p.is_empty() or str(p.get("name", "")) == "":
		return Loc.t("NO_HEIR", "Sem herdeiro") if who == "heir" else Loc.s("Sem governante", "No ruler")
	if who == "ruler" and Eu4DiplomacyTab.is_regency(tag):
		return Loc.s("Regência", "Regency")
	if not ruler_general(tag, who).is_empty():
		return Loc.s("Já é general", "Already a general")
	return why_not_recruit(tag)


## Faz do governante/herdeiro um general: custa como recrutar (PS_BUY_GENERAL); os pontos somam
## a habilidade militar × LEADER_PIPS_MONARCH_SKILL_INFLUENCE ÷ 2 (APROXIMAÇÃO: a fórmula é do motor);
## sem manutenção (RULER_AS_GENERAL_DESC). Morrer em batalha ainda não existe.
func make_ruler_general(tag: String, who: String) -> int:
	if why_not_ruler_general(tag, who) != "":
		return -1
	power.state[tag]["points"]["mil"] -= cost(tag)
	var person := _person(tag, who)
	var bonus := roundi(float(person.get("mil", 0)) * _d("NCountry", "LEADER_PIPS_MONARCH_SKILL_INFLUENCE", 1.0) / 2.0)
	var p := _roll(tag, bonus)
	var id := _add(tag, str(person.get("name", "?")), p["fire"], p["shock"], p["maneuver"], p["siege"])
	leaders[id]["ruler"] = who
	var b := str(person.get("birth_date", "")).split(".")
	if b.size() == 3 and b[0].is_valid_int():
		leaders[id]["birth"] = int(b[0])
	power.notify(tag)
	_changed(tag)
	return id


func dismiss(id: int) -> void:
	var l: Dictionary = leaders.get(id, {})
	if l.is_empty():
		return
	leaders.erase(id)
	_changed(l["tag"])


## Líder rebelde (tipos com general = yes): pontos sorteados como os do país com tradição zero +
## REBEL_LEADER_POWER ÷ 20 (APROXIMAÇÃO: o sorteio é do motor), nome do país `origin`; some com o exército.
func add_rebel_leader(army_id: int, origin: String) -> int:
	var p := _roll(War.REBELS, roundi(_d("NMilitary", "REBEL_LEADER_POWER", 20.0) / 20.0 * _d("NMilitary", "REGULAR_LEADER_POWER", 1.0)))
	var id := _add(War.REBELS, _gen_name(origin), int(p["fire"]), int(p["shock"]), int(p["maneuver"]), int(p["siege"]))
	leaders[id]["army"] = army_id
	return id


## Põe o general no exército (tira o que estava lá); `army_id` −1 só tira.
func assign(id: int, army_id: int) -> void:
	var l: Dictionary = leaders.get(id, {})
	if l.is_empty():
		return
	if army_id >= 0:
		var old := of_army(army_id)
		if not old.is_empty():
			old["army"] = -1
	l["army"] = army_id
	_changed(l["tag"])


## Próximo general livre do país (o de mais pontos), ou {}.
func best_free(tag: String) -> Dictionary:
	var best := {}
	for l in of(tag):
		if str(l.get("type", "")) in ["explorer", "admiral"]:
			continue                      # explorador e almirante só lideram frotas
		if int(l["army"]) < 0 or not army.armies.has(int(l["army"])):
			if best.is_empty() or pips(l) > pips(best):
				best = l
	return best


func _gen_name(tag: String) -> String:
	if not _names.has(tag):
		var file := ""
		for f in Eu4Data.folder("common/country_tags").values():
			for kv in f:
				if kv[0] == tag:
					file = str(kv[1]).get_file().get_basename()
					break
			if file != "":
				break
		var first := []
		var female := []
		var last := []
		for kv in Eu4Data.folder("common/countries").get(file, []):
			if kv[0] == "monarch_names" and kv[1] is Array:
				for it in kv[1]:
					var n := str(it[0]).replace("\"", "")
					var cut := n.find(" #")
					if cut > 0:
						n = n.substr(0, cut)
					if float(str(it[1])) >= 0.0 and not (n in first):    # pesos negativos = nomes de mulher
						first.append(n)
					elif float(str(it[1])) < 0.0 and not (n in female):
						female.append(n)
			elif kv[0] == "leader_names" and kv[1] is Array:
				for it in kv[1]:
					last.append(str(it[1]).replace("\"", ""))
		_names[tag] = [first, last, female]
	var nm: Array = _names[tag]
	var a: String = nm[0][_rng.randi() % nm[0].size()] if not nm[0].is_empty() else ""
	var b: String = nm[1][_rng.randi() % nm[1].size()] if not nm[1].is_empty() else ""
	var full := ("%s %s" % [a, b]).strip_edges()
	return full if full != "" else Loc.t("GENERAL", "General")


## Nome feminino de monarch_names (peso negativo no EU4); "" se o país não tem.
func female_name(tag: String) -> String:
	_gen_name(tag)
	var f: Array = _names[tag][2]
	return f[_rng.randi() % f.size()] if not f.is_empty() else ""


func _changed(tag: String) -> void:
	if tag == power.player:
		changed.emit(tag)


# ------------------------------------------------------------------ mês
func _on_month() -> void:
	var by_tag := {}
	for l in leaders.values():
		by_tag[l["tag"]] = int(by_tag.get(l["tag"], 0)) + 1
	# manutenção além do grátis
	for t in by_tag:
		var up := upkeep(t)
		if up > 0.0 and power.state.has(t):
			power.state[t]["points"]["mil"] = maxi(0, int(power.state[t]["points"]["mil"]) - roundi(up))
	# exércitos que deixaram de existir; mortes
	var dead := []
	var af := _d("NMilitary", "LEADER_AGE_DEATH_FACTOR", 3.0)
	var wf := _d("NMilitary", "LEADER_WORK_YEARS_DEATH_FACTOR", 2.0)
	for l in leaders.values():
		if int(l.get("fleet", -1)) >= 0 and navy != null and not navy.fleets.has(int(l["fleet"])):
			l["fleet"] = -1
		if int(l["army"]) >= 0 and not army.armies.has(int(l["army"])):
			l["army"] = -1
			if l["tag"] == War.REBELS:       # líder rebelde some com o exército
				dead.append(l)
				continue
		var yearly := (float(age(l)) / af + float(clock.year - int(l["since"])) / wf) / 100.0
		if _rng.randf() < yearly / 12.0:
			dead.append(l)
	for l in dead:
		leaders.erase(int(l["id"]))
		_changed(l["tag"])
	_ai()


func _ai() -> void:
	if war == null:
		return
	clock.steps([_ai_explore])
	clock.each(war.tags_at_war().keys(), _ai_war)


func _ai_war(t: String) -> void:
	var per := int(_d("NAI", "REGIMENTS_PER_GENERAL", 15))
	if t == power.player:
		return
	var regs := army.regiments(t)
	var mine := of(t)
	var want := mini(ceili(float(regs) / float(per)), free_pool(t))
	if mine.size() < want and power.points(t, "mil") >= cost(t) + 100:
		recruit(t)
	# generais livres nos maiores exércitos sem general
	var armies := army.armies_of(t)
	armies.sort_custom(func(a, b): return army.strength(a) > army.strength(b))
	for a in armies:
		if not of_army(int(a["id"])).is_empty():
			continue
		var f := best_free(t)
		if f.is_empty():
			break
		assign(int(f["id"]), int(a["id"]))


## IA dos conquistadores (APROXIMAÇÃO das prioridades do EU4): o exército com conquistador parado anda até a
## Terra Incógnita alcançável mais perto; uma vez por ano (cada país no seu mês), quem pode explorar, está em
## paz, não tem conquistador e alcança Terra Incógnita por terra recruta um (com 100 mil de sobra) e o põe no
## menor exército sem general, separado (`Army.split`) até ter no máximo REGIMENTS_FOR_CONQUISTADOR (5) regimentos.
func _ai_explore() -> void:
	for l in leaders.values():
		if l["type"] != "conquistador" or l["tag"] == power.player or int(l["army"]) < 0:
			continue
		var a: Dictionary = army.armies.get(int(l["army"]), {})
		if a.is_empty() or not a["path"].is_empty() or war.at_war(l["tag"]):
			continue
		var t := army.nearest_unknown(l["tag"], int(a["loc"]))
		if t >= 0:
			army.move(int(a["id"]), t)
	var m := clock.month - 1
	var maxr := int(_d("NAI", "REGIMENTS_FOR_CONQUISTADOR", 5))
	for t in power.state:
		if t == power.player or absi(hash(t + "conq")) % 12 != m or war.at_war(t) or not may_explore(t):
			continue
		var has := false
		for l in of(t):
			if l["type"] == "conquistador":
				has = true
		if has or power.points(t, "mil") < conquistador_cost(t) + 100:
			continue
		var small := {}
		for a in army.armies.values():
			if a["tag"] == t and of_army(int(a["id"])).is_empty() and (small.is_empty() or a["regs"].size() < small["regs"].size()):
				small = a
		if small.is_empty() or army.nearest_unknown(t, int(small["loc"])) < 0:
			continue
		while small["regs"].size() > maxr:          # separa até REGIMENTS_FOR_CONQUISTADOR
			var b := army.split(int(small["id"]))
			if b.is_empty():
				break
			small = b
		var id := recruit_conquistador(t)
		if id >= 0:
			assign(id, int(small["id"]))
