class_name Estates
extends RefCounted
## Estamentos do EU4 (common/estates, common/estate_privileges, common/estate_crown_land e as
## constantes ESTATE_* do NCountry), com os números conferidos nas dicas do EU4 (Suécia e Noruega,
## 11/11/1444):
##  - estamentos do país = os de common/estates cujo `trigger` vale (clero, nobreza, burgueses...);
##  - influência (0–100) = base_influence + influence_modifier cujo trigger vale + `<estamento>_
##    influence_modifier` do país × 100 (reformas: monarchy_mechanic e feudalism_reform +5 para a
##    nobreza) + `influence` dos privilégios × 100 + terras × ESTATE_INFLUENCE_PER_DEV (0,5) ×
##    influence_from_dev_modifier (até ESTATE_MAX_INFLUENCE_FROM_DEV). Suécia: nobreza 42 (EU4 42),
##    burgueses 23,5 (23), clero 15,5 (15); Noruega: 65, 10, 20 (iguais);
##  - terras (% do país): na partida cada estamento recebe 2 × a influência sem terras (ainda sem
##    renda comercial e sem os privilégios), até 100 −
##    ESTATE_MIN_DISTRIBUTED_CROWNLAND (30) no total (reduz na proporção); depois os
##    change_estate_land_share e os land_share dos privilégios do history/countries — APROXIMAÇÃO
##    (o EU4 não publica a regra), que dá as terras exatas da Suécia (17/11/45) e da Noruega
##    (10/20/50); coroa = o resto;
##  - lealdade (0–100) começa em 50 (como no EU4) e anda para o equilíbrio = ESTATE_DEFAULT_LOYALTY
##    (30) + land_ownership_modifier × terras + loyalty_modifier cujo trigger vale + `<estamento>_
##    loyalty_modifier` do país × 100 + `loyalty` dos privilégios × 100, de ESTATE_LOYALTY_DECAY_
##    BASE_MIN (2) a _MAX (5) pontos por ano conforme a distância;
##  - efeitos no país: country_modifier_happy (lealdade ≥ ESTATE_HAPPY_THRESHOLD 60) / _neutral /
##    _angry (< ESTATE_ANGRY_THRESHOLD 30) × a faixa da influência (< 20: ¼, < 40: ½, < 60: ¾,
##    senão 1 — ESTATE_INFLUENCE_LEVEL_1/2/3), mais benefits/penalties dos privilégios,
##    modifier_by_land_ownership × terras do estamento e o bônus da terra da coroa
##    (estate_crown_land). Burgueses neutros com 23% = +10% de eficiência comercial (EU4: +10%).
## Ainda não há: conceder/revogar privilégios, agendas, tomar/vender terras, desastres de estamento.

signal changed(tag: String)

const START_LOYALTY := 50.0

var map: MapView
var clock: GameClock
var power: MonarchPower
var cbs: CasusBelli
var economy: Economy
var defs := {}                      # id -> árvore (common/estates)
var privs := {}                     # id -> árvore (common/estate_privileges)
var crown_bonus := []               # [{from, to, modifier}] (estate_crown_land)
var of := {}                        # tag -> [ids dos estamentos do país]
var land := {}                      # tag -> {id: % das terras}
var loyalty := {}                   # tag -> {id: lealdade}
var privileges := {}                # tag -> [ids dos privilégios]
var _eff := {}                      # tag -> efeitos somados (refeitos todo mês)
var _inf_mods := {}                 # id -> [[trigger, influência]] (sem o EST_VAL_COT)
var _loy_mods := {}                 # id -> [[trigger, lealdade]]
var _base_cache := {}               # "tag|id" -> influência sem terras (do mês)
var _eq_cache := {}                 # "tag|id" -> equilíbrio da lealdade (do mês)
var _busy := false
var _month := 0
var _slots := {}


func _slot(t: String) -> int:
	if not _slots.has(t):
		_slots[t] = _slots.size() % 12
	return _slots[t]


func setup(m: MapView, c: GameClock, pw: MonarchPower, cb: CasusBelli, eco: Economy) -> void:
	map = m
	clock = c
	power = pw
	cbs = cb
	economy = eco
	defs = Eu4Data.merged("common/estates")
	privs = Eu4Data.merged("common/estate_privileges")
	for f in Eu4Data.folder("common/estate_crown_land").values():
		for kv in f:
			if kv[0] == "bonus" and kv[1] is Array:
				crown_bonus.append({"from": _num(kv[1], "range_from", -100.0), "to": _num(kv[1], "range_to", 100.0),
						"modifier": _mods(tget(kv[1], "modifier"))})
	if defs.is_empty():
		return
	for id in defs:
		var im := []
		var lm := []
		for kv in defs[id]:
			if not (kv[1] is Array) or not (kv[0] == "influence_modifier" or kv[0] == "loyalty_modifier"):
				continue
			var trig = tget(kv[1], "trigger")
			if not (trig is Array):
				continue
			if kv[0] == "influence_modifier":
				if not JSON.stringify(trig).contains("province_has_center_of_trade_of_level"):
					im.append([trig, _num(kv[1], "influence", 0.0)])
			else:
				lm.append([trig, _num(kv[1], "loyalty", 0.0)])
		_inf_mods[id] = im
		_loy_mods[id] = lm
	_start()
	clock.month_passed.connect(_on_month)
	clock.day_passed.connect(_on_day)


func enabled() -> bool:
	return not defs.is_empty()


# ------------------------------------------------------------------ árvores
static func tget(tree: Variant, key: String) -> Variant:
	if tree is Array:
		for kv in tree:
			if kv is Array and kv.size() == 2 and kv[0] == key:
				return kv[1]
	return null


static func _num(tree: Variant, key: String, default: float) -> float:
	var v = tget(tree, key)
	return float(str(v)) if v != null and str(v).is_valid_float() else default


## Efeitos numéricos de um bloco de modificadores.
static func _mods(tree: Variant) -> Dictionary:
	var d := {}
	if tree is Array:
		for kv in tree:
			if kv is Array and kv.size() == 2 and not (kv[1] is Array) and str(kv[1]).is_valid_float():
				d[str(kv[0])] = float(d.get(str(kv[0]), 0.0)) + float(str(kv[1]))
	return d


static func short(id: String) -> String:
	return id.trim_prefix("estate_")


# ------------------------------------------------------------------ partida
func _start() -> void:
	var hist := _history()
	var max_land := 100.0 - float(Eu4Data.define("NCountry", "ESTATE_MIN_DISTRIBUTED_CROWNLAND", 30.0))
	for t in map.countries:
		if map.provinces_of(t).is_empty():
			continue
		var mine := []
		for id in defs:
			var trig = tget(defs[id], "trigger")
			if trig is Array and cbs.check(trig, t, t) == true:
				mine.append(id)
		if mine.is_empty():
			continue
		of[t] = mine
		var h: Dictionary = hist.get(t, {})
		privileges[t] = (h.get("privileges", []) as Array).filter(func(p): return privs.has(p))
		var l := {}
		var tot := 0.0
		for id in mine:
			l[id] = maxf(0.0, 2.0 * _influence_base(t, id, true))
			tot += l[id]
		if tot > max_land and tot > 0.0:
			for id in l:
				l[id] *= max_land / tot
		for ch in h.get("land", []):
			if l.has(ch[0]):
				l[ch[0]] = clampf(float(l[ch[0]]) + float(ch[1]), 0.0, 100.0)
		for p in privileges[t]:
			var e := _estate_of_privilege(p)
			if l.has(e):
				l[e] = float(l[e]) + _num(privs[p], "land_share", 0.0)
		land[t] = l
		var lo := {}
		for id in mine:
			lo[id] = START_LOYALTY
		loyalty[t] = lo
	for t in of:
		_eff[t] = _compute(t)


## Privilégios e mudanças de terra do history/countries até a data de início.
func _history() -> Dictionary:
	var out := {}
	var cutoff := clock.year * 10000 + clock.month * 100 + clock.day
	for fname in Eu4Data.folder("history/countries"):
		var tag := str(fname).substr(0, 3)
		var seq := []
		var dated := []
		for kv in Eu4Data.folder("history/countries")[fname]:
			var k := str(kv[0])
			var parts := k.split(".")
			if parts.size() == 3 and parts[0].is_valid_int() and kv[1] is Array:
				dated.append([int(parts[0]) * 10000 + int(parts[1]) * 100 + int(parts[2]), kv[1]])
			else:
				seq.append(kv)
		dated.sort_custom(func(a, b): return a[0] < b[0])
		for d in dated:
			if d[0] <= cutoff:
				seq.append_array(d[1])
		var pr := []
		var ld := []
		for kv in seq:
			match str(kv[0]):
				"set_estate_privilege":
					if not (str(kv[1]) in pr):
						pr.append(str(kv[1]))
				"remove_estate_privilege":
					pr.erase(str(kv[1]))
				"change_estate_land_share":
					var e = tget(kv[1], "estate")
					if e != null:
						ld.append([str(e), _num(kv[1], "share", 0.0)])
		if not pr.is_empty() or not ld.is_empty():
			out[tag] = {"privileges": pr, "land": ld}
	return out


func _estate_of_privilege(p: String) -> String:
	for id in defs:
		if p.begins_with(id + "_"):
			return id
	return ""


# ------------------------------------------------------------------ mudanças por eventos e decisões
## Modificadores com prazo (add_estate_loyalty_modifier muda o equilíbrio, add_estate_influence_modifier a
## influência): tag -> [{estate, kind "loyalty"/"influence", desc, value, until}], until em `Eu4Effects.day`
## (−1 = para sempre).
var timed := {}


## Estamentos do país a que o efeito se refere ("all" = todos).
func targets(tag: String, id: String) -> Array:
	if id == "all":
		return (of.get(tag, []) as Array).duplicate()
	return [id] if has(tag, id) else []


func add_loyalty(tag: String, id: String, n: float) -> void:
	for e in targets(tag, id):
		loyalty[tag][e] = clampf(loyalty_of(tag, e) + n, 0.0, 100.0)
	_refresh(tag)


func add_timed(tag: String, id: String, kind: String, desc: String, value: float, days: int) -> void:
	for e in targets(tag, id):
		var l: Array = (timed.get(tag, []) as Array).filter(func(x): return not (x["estate"] == e and x["kind"] == kind and x["desc"] == desc))
		l.append({"estate": e, "kind": kind, "desc": desc, "value": value, "until": _today() + days if days >= 0 else -1})
		timed[tag] = l
	_refresh(tag)


func _today() -> int:
	return eu4_effects.day if eu4_effects else 0


func _live(x: Dictionary) -> bool:
	return int(x["until"]) < 0 or int(x["until"]) > _today()


func timed_sum(tag: String, id: String, kind: String) -> float:
	var s := 0.0
	for x in timed.get(tag, []):
		if x["estate"] == id and x["kind"] == kind and _live(x):
			s += float(x["value"])
	return s


## has_estate_loyalty_modifier / has_estate_influence_modifier = { estate modifier }.
func has_timed(tag: String, id: String, kind: String, desc: String) -> bool:
	for x in timed.get(tag, []):
		if (x["estate"] == id or id == "any") and x["kind"] == kind and x["desc"] == desc and _live(x):
			return true
	return false


## change_estate_land_share: o estamento ganha (da coroa) ou perde (para a coroa) `n`% das terras; "all" =
## cada um. Se a coroa não tem o bastante, o que ela tem é dividido igualmente (APROXIMAÇÃO).
func add_land(tag: String, id: String, n: float) -> void:
	var ids := targets(tag, id)
	if ids.is_empty() or not land.has(tag):
		return
	if n > 0.0:
		n = minf(n, crown_land(tag) / ids.size())
	for e in ids:
		land[tag][e] = maxf(0.0, land_of(tag, e) + n)
	_refresh(tag)


# ------------------------------------------------------------------ valores
func has(tag: String, id: String) -> bool:
	return id in of.get(tag, [])


func land_of(tag: String, id: String) -> float:
	return float(land.get(tag, {}).get(id, 0.0))


func crown_land(tag: String) -> float:
	var s := 0.0
	for id in land.get(tag, {}):
		s += float(land[tag][id])
	return maxf(0.0, 100.0 - s)


func loyalty_of(tag: String, id: String) -> float:
	return float(loyalty.get(tag, {}).get(id, 0.0))


func privileges_of(tag: String, id: String) -> Array:
	return (privileges.get(tag, []) as Array).filter(func(p): return _estate_of_privilege(p) == id)


## Influência sem a parte das terras. `at_start` = a conta da partida, quando o EU4 reparte as
## terras: ainda sem renda comercial (trade_income_percentage = 0) e sem os privilégios.
## O EST_VAL_COT (+5 com centro de comércio) não entra: nas dicas do EU4 1.37 a Suécia e a Noruega
## têm centro de comércio e não ganham os +5 (APROXIMAÇÃO pelos números: Suécia 23, Noruega 10).
func _influence_base(tag: String, id: String, at_start := false) -> float:
	var key := "%s|%s" % [tag, id]
	if not at_start and _base_cache.has(key):
		return _base_cache[key]
	var d: Array = defs[id]
	var v := _num(d, "base_influence", 0.0)
	if at_start:
		cbs.trade_share_override = 0.0
	for m in _inf_mods[id]:
		if cbs.check(m[0], tag, tag) == true:
			v += m[1]
	cbs.trade_share_override = -1.0
	v += power.modifier(tag, short(id) + "_influence_modifier") * 100.0
	if not at_start:
		for p in privileges.get(tag, []):
			if _estate_of_privilege(p) == id:
				v += _num(privs[p], "influence", 0.0) * 100.0
		_base_cache[key] = v
	return v


func influence(tag: String, id: String) -> float:
	if not defs.has(id):
		return 0.0
	var per := float(Eu4Data.define("NCountry", "ESTATE_INFLUENCE_PER_DEV", 0.5)) * _num(defs[id], "influence_from_dev_modifier", 1.0)
	var from_land := minf(land_of(tag, id) * per, float(Eu4Data.define("NCountry", "ESTATE_MAX_INFLUENCE_FROM_DEV", 100.0)))
	return clampf(_influence_base(tag, id) + from_land + timed_sum(tag, id, "influence"), 0.0, 100.0)


func equilibrium(tag: String, id: String) -> float:
	var key := "%s|%s" % [tag, id]
	if _eq_cache.has(key):
		return _eq_cache[key]
	var d: Array = defs[id]
	var v := float(Eu4Data.define("NCountry", "ESTATE_DEFAULT_LOYALTY", 30.0))
	var own := _mods(tget(d, "land_ownership_modifier"))     # × terras (0–1): ex. burghers_loyalty_modifier 0,2
	v += float(own.get(short(id) + "_loyalty_modifier", 0.0)) * land_of(tag, id)
	for m in _loy_mods[id]:
		if cbs.check(m[0], tag, tag) == true:
			v += m[1]
	v += power.modifier(tag, short(id) + "_loyalty_modifier") * 100.0
	for p in privileges.get(tag, []):
		if _estate_of_privilege(p) == id:
			v += _num(privs[p], "loyalty", 0.0) * 100.0
	v += timed_sum(tag, id, "loyalty")
	_eq_cache[key] = clampf(v, 0.0, 100.0)
	return _eq_cache[key]


## Faixa da influência que multiplica os efeitos do estamento (¼, ½, ¾, 1).
static func influence_scale(inf: float) -> float:
	if inf < float(Eu4Data.define("NCountry", "ESTATE_INFLUENCE_LEVEL_1", 20)):
		return 0.25
	if inf < float(Eu4Data.define("NCountry", "ESTATE_INFLUENCE_LEVEL_2", 40)):
		return 0.5
	if inf < float(Eu4Data.define("NCountry", "ESTATE_INFLUENCE_LEVEL_3", 60)):
		return 0.75
	return 1.0


## "happy", "neutral" ou "angry" pela lealdade.
static func mood(loy: float) -> String:
	if loy >= float(Eu4Data.define("NCountry", "ESTATE_HAPPY_THRESHOLD", 60)):
		return "happy"
	if loy >= float(Eu4Data.define("NCountry", "ESTATE_ANGRY_THRESHOLD", 30)):
		return "neutral"
	return "angry"


## Efeitos de um estamento no país: {chave: valor}.
func estate_effects(tag: String, id: String) -> Dictionary:
	var out := {}
	var sc := influence_scale(influence(tag, id))
	var mm := _mods(tget(defs[id], "country_modifier_" + mood(loyalty_of(tag, id))))
	for k in mm:
		out[k] = float(out.get(k, 0.0)) + mm[k] * sc
	for p in privileges.get(tag, []):
		if _estate_of_privilege(p) != id:
			continue
		var pe := privilege_effects(tag, p)
		for k in pe:
			out[k] = float(out.get(k, 0.0)) + pe[k]
	return out


## Efeitos de um privilégio no país: benefits/penalties, conditional_modifier cujo trigger vale,
## loyalty_/influence_scaled_conditional_modifier × lealdade/influência ÷ 100 e
## modifier_by_land_ownership × terras do estamento ÷ 100 (como as dicas do EU4: "Scaled with
## Estate Loyalty", "17% land ownership giving: Global Trade Power +5.7%").
func privilege_effects(tag: String, p: String) -> Dictionary:
	var out := {}
	var tree: Array = privs.get(p, [])
	var id := _estate_of_privilege(p)
	var add := func(d: Dictionary, f: float):
		for k in d:
			if k != "max_absolutism":
				out[k] = float(out.get(k, 0.0)) + d[k] * f
	for blk in ["benefits", "penalties"]:
		add.call(_mods(tget(tree, blk)), 1.0)
	add.call(_mods(tget(tree, "modifier_by_land_ownership")), land_of(tag, id) / 100.0)
	for kv in tree:
		if not (kv[1] is Array):
			continue
		var f := -1.0
		match str(kv[0]):
			"conditional_modifier":
				f = 1.0
			"loyalty_scaled_conditional_modifier":
				f = loyalty_of(tag, id) / 100.0
			"influence_scaled_conditional_modifier":
				f = influence(tag, id) / 100.0
		if f < 0.0:
			continue
		var trig = tget(kv[1], "trigger")
		if trig == null or (trig is Array and cbs.check(trig, tag, tag) == true):
			add.call(_mods(tget(kv[1], "modifier")), f)
	return out


# ------------------------------------------------------------------ privilégios
var eu4_effects: Eu4Effects         # main.gd define (on_granted/on_revoked)
var granted_at := {}                # "tag|privilégio" -> data em que foi concedido (AAAAMMDD)


## Privilégios do estamento que podem aparecer na janela (is_valid não falso), na ordem do arquivo.
func grantable(tag: String, id: String) -> Array:
	var out := []
	for p in privs:
		if _estate_of_privilege(p) != id:
			continue
		var v = tget(privs[p], "is_valid")
		if v is Array and cbs.check(v, tag, tag) == false:
			continue
		out.append(p)
	return out


func max_privileges(_tag: String) -> int:
	return int(Eu4Data.define("NCountry", "ESTATE_PRIVILEGES_MAX_CONCURRENT", 6))


func why_not_grant(tag: String, p: String) -> String:
	var id := _estate_of_privilege(p)
	if p in privileges.get(tag, []):
		return Loc.s("Já concedido", "Already granted")
	if privileges_of(tag, id).size() >= max_privileges(tag):
		return Loc.s("O estamento já tem o máximo de privilégios", "The estate already has the maximum number of privileges")
	var cs = tget(privs[p], "can_select")
	if cs is Array and not cs.is_empty() and cbs.check(cs, tag, tag) == false:
		return Loc.s("As condições do privilégio não são cumpridas", "The privilege's requirements are not met")
	var share := _num(privs[p], "land_share", 0.0)
	if share > 0.0 and crown_land(tag) < share:
		return Loc.s("Não há terra da coroa suficiente", "Not enough crown land")
	return ""


## Concede: o estamento ganha a terra (land_share, tirada da coroa) e roda o on_granted.
func grant(tag: String, p: String) -> bool:
	if why_not_grant(tag, p) != "":
		return false
	var id := _estate_of_privilege(p)
	privileges[tag].append(p)
	granted_at["%s|%s" % [tag, p]] = clock.year * 10000 + clock.month * 100 + clock.day
	land[tag][id] = land_of(tag, id) + minf(_num(privs[p], "land_share", 0.0), crown_land(tag))
	var og = tget(privs[p], "on_granted")
	if eu4_effects and og is Array:
		eu4_effects.run(og, tag, tag)
	_refresh(tag)
	return true


## Data até a qual o privilégio não pode ser revogado (cooldown_years depois de concedido; "" se pode).
func locked_until(tag: String, p: String) -> String:
	var years := int(_num(privs.get(p, []), "cooldown_years", 0.0))
	if years <= 0:
		return ""
	var at := int(granted_at.get("%s|%s" % [tag, p], clock.year * 10000 + clock.month * 100 + clock.day))
	var y := at / 10000 + years
	var m := (at / 100) % 100
	var d := at % 100
	if y * 10000 + m * 100 + d <= clock.year * 10000 + clock.month * 100 + clock.day:
		return ""
	return "%d.%d.%d" % [y, m, d]


func why_not_revoke(tag: String, p: String) -> String:
	var id := _estate_of_privilege(p)
	if not (p in privileges.get(tag, [])):
		return "?"
	if locked_until(tag, p) != "":
		return Loc.s("Não pode ser revogado até %s", "Can't be revoked until %s") % locked_until(tag, p)
	if loyalty_of(tag, id) <= influence(tag, id):
		return Loc.f("ESTATE_LOYALTY_VS_INFLUENCE_NOT_GREATER_THAN", {"ESTATE": name_of(id)},
				Loc.s("A lealdade do estamento é menor que a influência", "The estate's loyalty is lower than its influence"))
	var cr = tget(privs[p], "can_revoke")
	if cr is Array and not cr.is_empty() and cbs.check(cr, tag, tag) == false:
		return Loc.s("As condições para revogar não são cumpridas", "The requirements to revoke are not met")
	return ""


## Revoga: o estamento perde ESTATE_DROP_LOYALTY_IF_LOST_PRIVILEDGE (20) de lealdade e roda o
## on_revoked (a terra concedida não volta, como no EU4).
func revoke(tag: String, p: String) -> bool:
	if why_not_revoke(tag, p) != "":
		return false
	var id := _estate_of_privilege(p)
	privileges[tag].erase(p)
	granted_at.erase("%s|%s" % [tag, p])
	loyalty[tag][id] = clampf(loyalty_of(tag, id) + 100.0 * float(Eu4Data.define("NCountry",
			"ESTATE_DROP_LOYALTY_IF_LOST_PRIVILEDGE", -0.2)), 0.0, 100.0)
	var orv = tget(privs[p], "on_revoked")
	if eu4_effects and orv is Array:
		eu4_effects.run(orv, tag, tag)
	_refresh(tag)
	return true


func _refresh(tag: String) -> void:
	for id in of.get(tag, []):
		_base_cache.erase("%s|%s" % [tag, id])
		_eq_cache.erase("%s|%s" % [tag, id])
	_eff[tag] = _compute(tag)
	power.invalidate(tag)
	if tag == power.player:
		changed.emit(tag)


## Nome do estamento (localização do EU4).
func name_of(id: String) -> String:
	return Loc.t(id, short(id).capitalize())


## Texto da localização do EU4 com [Root.Get<Estamento>Name] e $ESTATE_NAME$ trocados pelo nome
## do estamento e os outros [Root.*] pelo nome do país.
func text(key: String, tag: String, id: String, fallback := "") -> String:
	var t := Loc.t(key, fallback)
	var en := name_of(id)
	t = t.replace("$ESTATE_NAME$", en)
	var re := RegEx.create_from_string("\\[Root\\.Get(\\w+?)Name\\]")
	t = re.sub(t, en, true)
	t = RegEx.create_from_string("\\[Root\\.\\w+\\]").sub(t, str(map.countries.get(tag, {}).get("name", tag)), true)
	return t


func _compute(tag: String) -> Dictionary:
	_busy = true
	var out := {}
	for id in of.get(tag, []):
		var e := estate_effects(tag, id)
		for k in e:
			out[k] = float(out.get(k, 0.0)) + e[k]
	var cl := crown_land(tag)
	for b in crown_bonus:
		if cl >= float(b["from"]) and cl < float(b["to"]):
			for k in b["modifier"]:
				out[k] = float(out.get(k, 0.0)) + float(b["modifier"][k])
	_busy = false
	return out


## Efeito somado de todos os estamentos (fora do cache do MonarchPower, como o prestígio).
func effect(tag: String, key: String) -> float:
	if _busy:
		return 0.0
	return float(_eff.get(tag, {}).get(key, 0.0))


func effects(tag: String) -> Dictionary:
	return {} if _busy else _eff.get(tag, {})


# ------------------------------------------------------------------ tempo
## Por mês a lealdade anda para o equilíbrio. As condições (influência e equilíbrio) são caras
## (~0,6 s para todos): o jogador é refeito todo mês e cada país da IA uma vez por ano, um doze
## avos por mês (`_slot`).
## Recálculo da IA (condições caras): cada país uma vez por ano, no mês `_slot` e no seu dia
## (`GameClock.spread_day`), em vez de todos no primeiro dia do mês.
func _on_day() -> void:
	for t in of:
		if t == power.player or _slot(t) != _month % 12 or GameClock.spread_day(t, "est") != clock.day:
			continue
		clock.steps([_refresh_ai.bind(t)])


func _refresh_ai(t: String) -> void:
	for id in of.get(t, []):
		_base_cache.erase("%s|%s" % [t, id])
		_eq_cache.erase("%s|%s" % [t, id])
	_eff[t] = _compute(t)


func _on_month() -> void:
	_month += 1
	clock.each(of.keys(), _month_of)       # um país por vez, pela fila do relógio


func _month_of(t: String) -> void:
	if not of.has(t):
		return
	if timed.has(t):                  # modificadores com prazo que acabaram
		var left: Array = (timed[t] as Array).filter(_live)
		if left.size() != (timed[t] as Array).size():
			timed[t] = left
			_refresh(t)
	var lo_rate := float(Eu4Data.define("NCountry", "ESTATE_LOYALTY_DECAY_BASE_MIN", 2.0))
	var hi_rate := float(Eu4Data.define("NCountry", "ESTATE_LOYALTY_DECAY_BASE_MAX", 5.0))
	var fresh: bool = t == power.player
	if fresh:
		for id in of[t]:
			_base_cache.erase("%s|%s" % [t, id])
			_eq_cache.erase("%s|%s" % [t, id])
	for id in of[t]:
		var cur := loyalty_of(t, id)
		var eq := equilibrium(t, id)
		var diff := eq - cur
		if absf(diff) < 0.001:
			continue
		var rate := lerpf(lo_rate, hi_rate, clampf(absf(diff) / 50.0, 0.0, 1.0)) / 12.0
		loyalty[t][id] = cur + clampf(diff, -rate, rate)
	if fresh or not _eff.has(t):
		_eff[t] = _compute(t)
	if t == power.player:
		changed.emit(t)
