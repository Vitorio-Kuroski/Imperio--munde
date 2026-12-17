class_name Eu4Effects
extends RefCounted
## Executor dos blocos de efeito do EU4 (`effect` das decisões, e no futuro eventos e missões) sobre
## os sistemas que o jogo já tem. Também guarda o estado que os efeitos criam e as condições leem:
##  - flags de país e globais (`set_country_flag`/`clr_country_flag`, `set_global_flag`; o
##    `CasusBelli` lê has_country_flag/has_global_flag daqui);
##  - modificadores de país com duração (`add_country_modifier` com `name` de common/event_modifiers e
##    `duration` em dias, −1 = para sempre; `remove_country_modifier`; os efeitos numéricos entram em
##    `MonarchPower.modifier` por `modifiers(tag)`; has_country_modifier no `CasusBelli`);
##  - formação de nação (`change_tag`): APROXIMAÇÃO — o país continua com a chave interna (todos os
##    sistemas guardam o estado pela tag), mas passa a se chamar e ter a cor da nova tag (common/
##    countries, localização), as ideias nacionais dela (common/ideas) e as condições `tag`, `exists`,
##    `was_tag` e os valores "SCA" passam a apontar para ele (`current_tag`, `key_of`). A bandeira
##    continua a antiga (o atlas só tem as bandeiras dos países de 1444).
## Escopos: país e província ({"tag"} / {"pid"}, os mesmos do avaliador do `CasusBelli`), ROOT, FROM,
## PREV, owner, capital_scope, every_/random_ owned_province, province, country, subject_country,
## neighbor_country, e áreas/regiões/superregiões/continentes, ids de província e tags como escopo
## (com `limit`). if/else_if/else, hidden_effect, custom_tooltip e os efeitos prontos de
## common/scripted_effects ("x = yes", sem parâmetros $). Efeito desconhecido é ignorado e contado em
## `unknown` (chave -> vezes); `describe` dá as linhas da dica com o que vai acontecer.

signal changed(tag: String)

const ITER := ["every_owned_province", "random_owned_province", "every_province", "random_province",
		"every_country", "random_country", "every_subject_country", "random_subject_country",
		"every_neighbor_country", "random_neighbor_country", "every_core_province", "random_core_province"]
## Efeitos que só mexem em coisas que o jogo não tem e não mudam nada visível aqui (nem contam como
## desconhecidos): textos, pré-visualizações, missões trocadas...
const NOOP := ["custom_tooltip", "tooltip", "swap_non_generic_missions", "update_mission_previews",
		"restore_country_name", "restore_country_color", "save_event_target_as", "save_global_event_target_as",
		"log", "show_ambient_object"]
const IDEA_SKIP := ["start", "bonus", "trigger", "free", "ai_will_do", "important", "category"]

var papacy: Papacy                 # main.gd define (influência papal, desejo de reforma)
var hre: HRE                       # main.gd define (efeitos do Sacro Império)
var map: MapView
var clock: GameClock
var power: MonarchPower
var cbs: CasusBelli
var economy: Economy
var prestige: Prestige
var stability: Stability
var war_exhaustion: WarExhaustion
var tradition: Tradition
var legitimacy: Legitimacy
var diplomacy: Diplomacy
var religion: Religion
var autonomy: Autonomy            # main.gd define (add_local_autonomy)
var succession: Succession        # main.gd define (define_ruler, kill_heir, kill_consort)
var estates: Estates              # main.gd define (add_estate_loyalty...)
var construction: Construction    # main.gd define (add_building...)
var events: Events                # main.gd define (country_event/province_event mandam eventos)
var rebel_context := {}           # Rebels define ao rodar demands_enforced_effect: {government, leader}

var day := 0                      # dias desde o início (para as durações)
var flags := {}                   # tag -> {flag: dia}
var global_flags := {}            # flag -> dia
var prov_mods_until := {}          # pid -> {nome: dia em que acaba} (add_province_modifier com duration)
var province_flags := {}          # pid -> {flag: dia} (set_province_flag; condições has/had_province_flag)
var variables := {}               # "TAG" ou "p<pid>" -> {nome: valor} (set/change/subtract_variable; check_variable)
const WHILE_MAX := 1000           # limite de voltas do `while` (o do motor do EU4 também para)


## Chave das variáveis do escopo: a tag (país) ou "p<id>" (província).
func var_key(scope: Dictionary) -> String:
	if scope.has("tag"):
		return str(scope["tag"])
	var pid := int(scope.get("pid", -1))
	return "p%d" % pid if pid >= 0 else ""


func var_of(vk: String, name: String) -> float:
	return float((variables.get(vk, {}) as Dictionary).get(name, 0.0))


## [nome, valor] de { which = nome value = n } / { which = nome which = outra } / { nome = n }.
func _var_args(v: Array, vk: String) -> Array:
	var name := ""
	var val := 0.0
	for x in v:
		var k := str(x[0])
		if k == "which":
			if name == "":
				name = str(x[1])
			else:
				val = var_of(vk, str(x[1]))
		elif k == "value":
			var s := str(x[1])
			val = float(s) if s.is_valid_float() else var_of(vk, s)
		elif name == "" and k != "":
			name = k
			var s2 := str(x[1])
			val = float(s2) if s2.is_valid_float() else var_of(vk, s2)
	return [name, val]
var country_mods := {}            # tag -> {nome: dia em que acaba (−1 = nunca)}
var formed := {}                  # chave interna -> tag atual (change_tag)
var former := {}                  # chave interna -> [tags que já teve]
var unknown := {}                 # efeitos ignorados: chave -> vezes
var _mod_defs := {}               # nome -> {efeito: valor} (common/event_modifiers)


func setup(m: MapView, c: GameClock, pw: MonarchPower, cb: CasusBelli) -> void:
	map = m
	clock = c
	power = pw
	cbs = cb
	cbs.effects = self
	power.effects = self
	clock.day_passed.connect(func(): day += 1)
	clock.month_passed.connect(_expire)


# ------------------------------------------------------------------ estado lido pelas condições
func has_flag(tag: String, f: String) -> bool:
	return flags.get(tag, {}).has(f)


func has_global_flag(f: String) -> bool:
	return global_flags.has(f)


func has_modifier(tag: String, name: String) -> bool:
	var end: Variant = country_mods.get(tag, {}).get(name)
	return end != null and (int(end) < 0 or int(end) > day)


## Tag que o país usa hoje (a de quem formou outra nação; senão a própria chave).
func current_tag(key: String) -> String:
	return str(formed.get(key, key))


## Chave interna do país que usa `tag` hoje ("" se ninguém usa; a chave antiga de quem formou outra
## nação também deixa de existir).
func key_of(tag: String) -> String:
	for k in formed:
		if formed[k] == tag:
			return k
	if formed.has(tag) and formed[tag] != tag:
		return ""
	return tag if map.countries.has(tag) else ""


func was_tag(key: String, tag: String) -> bool:
	return key == tag or current_tag(key) == tag or tag in former.get(key, [])


## Efeitos somados dos modificadores de país ativos (entram em MonarchPower._sum_mods).
func modifiers(tag: String) -> Dictionary:
	var out := {}
	for n in country_mods.get(tag, {}):
		if not has_modifier(tag, n):
			continue
		var d: Dictionary = mod_def(n)
		for k in d:
			out[k] = float(out.get(k, 0.0)) + float(d[k])
	return out


func mod_def(name: String) -> Dictionary:
	if not _mod_defs.has(name):
		var out := {}
		var tree: Variant = _mod_tree(name)
		if tree is Array:
			for kv in tree:
				if str(kv[1]).is_valid_float():
					out[str(kv[0])] = float(str(kv[1]))
		_mod_defs[name] = out
	return _mod_defs[name]


## Bloco do modificador: common/event_modifiers ou, se não houver, common/static_modifiers (os das ações
## secretas, como reputation_sabotaged, são estáticos "usados pelo sistema diplomático").
func _mod_tree(name: String) -> Variant:
	var tree: Variant = Eu4Data.merged("common/event_modifiers").get(name)
	if tree == null:
		tree = Eu4Data.merged("common/static_modifiers").get(name)
	return tree


## Põe o modificador `name` no país por `days` dias (ações secretas, `Espionage`).
func add_timed_modifier(tag: String, name: String, days: int) -> void:
	if not country_mods.has(tag):
		country_mods[tag] = {}
	country_mods[tag][name] = day + days
	power.invalidate(tag)
	_changed(tag)


func _expire() -> void:
	for pid in prov_mods_until.keys():
		for n in prov_mods_until[pid].keys():
			if int(prov_mods_until[pid][n]) <= day:
				prov_mods_until[pid].erase(n)
				var mods: Array = map.provinces[int(pid)].get("modifiers", [])
				mods.erase(n)
				map.owner_version += 1
		if prov_mods_until[pid].is_empty():
			prov_mods_until.erase(pid)
	for tag in country_mods:
		for n in country_mods[tag].keys():
			if not has_modifier(tag, n):
				country_mods[tag].erase(n)
				power.invalidate(tag)
				_changed(tag)


# ------------------------------------------------------------------ execução
## Roda um bloco de efeitos com ROOT = `root` (no escopo do país) e FROM = `from`.
func run(tree: Array, root: String, from := "") -> void:
	_run(tree, {"tag": root}, {}, root, from if from != "" else root)
	power.invalidate(root)
	if economy:
		economy.invalidate(root)
	_changed(root)


## Bloco de efeito no escopo de uma província (ROOT = o país `root`; ex.: siege_won_effect dos rebeldes).
func run_province(tree: Array, pid: int, root: String) -> void:
	_run(tree, {"pid": pid}, {}, root, root)
	power.invalidate(root)
	if economy:
		economy.invalidate(root)
	_changed(root)


func _run(items: Array, scope: Dictionary, prev: Dictionary, root: String, from: String) -> void:
	var chain_done := false            # algum if/else_if anterior da corrente já rodou
	for it in items:
		var k := str(it[0])
		var v: Variant = it[1]
		match k:
			"if":
				chain_done = _if(v, scope, prev, root, from)
				continue
			"else_if":
				if not chain_done:
					chain_done = _if(v, scope, prev, root, from)
				continue
			"else":
				if not chain_done and v is Array:
					_run(v, scope, prev, root, from)
				chain_done = true
				continue
		chain_done = false
		_effect(k, v, scope, prev, root, from)


func _if(v: Variant, scope: Dictionary, prev: Dictionary, root: String, from: String) -> bool:
	if not (v is Array):
		return false
	if not _limit(v, scope, root, from):
		return false
	_run(_without_limit(v), scope, prev, root, from)
	return true


func _limit(block: Array, scope: Dictionary, root: String, from: String) -> bool:
	for kv in block:
		if kv[0] == "limit":
			return kv[1] is Array and cbs._test(kv[1], scope, root, from) == true
	return true


## Opção de random_list sem o `modifier` (que só muda o peso; APROXIMAÇÃO: o peso não é mudado).
func _without_modifier(block: Array) -> Array:
	return block.filter(func(x): return x[0] != "modifier")


func _without_limit(block: Array) -> Array:
	return block.filter(func(kv): return kv[0] != "limit")


## País indicado pelo valor (ROOT, FROM, PREV, THIS, tag atual) ou "".
func _who(v: Variant, scope: Dictionary, prev: Dictionary, root: String, from: String) -> String:
	var s := str(v)
	match s.to_upper():
		"ROOT":
			return root
		"FROM":
			return from
		"THIS":
			return str(scope.get("tag", _owner(scope)))
		"PREV":
			return str(prev.get("tag", _owner(prev)))
		"OWNER":
			return _owner(scope)
	return key_of(s)


func _owner(scope: Dictionary) -> String:
	if scope.has("tag"):
		return str(scope["tag"])
	var pid := int(scope.get("pid", -1))
	return str(map.provinces[pid]["owner"]) if pid >= 0 and pid < map.provinces.size() else ""


## Valor de `key` num bloco { chave = valor ... } ("" se não tem).
static func _arg(v: Variant, key: String) -> String:
	for kv in (v if v is Array else []):
		if str(kv[0]) == key and not (kv[1] is Array):
			return str(kv[1])
	return ""


## Dias de um casus belli dado por script: `months` do efeito, senão os do próprio casus belli, senão sem
## prazo (100 anos).
func cb_days(cb: String, months: String) -> int:
	var m := _num(months) if months != "" else float(cbs.cbs[cb].get("months", 0))
	return roundi((m if m > 0.0 else 1200.0) * 365.0 / 12.0)


func _num(v: Variant) -> float:
	var s := str(v)
	return float(s) if s.is_valid_float() else 0.0


func _effect(k: String, v: Variant, scope: Dictionary, prev: Dictionary, root: String, from: String) -> void:
	if k in NOOP:
		return
	var tag: String = scope.get("tag", "")
	var pid: int = int(scope.get("pid", -1))
	# mudanças de escopo
	match k:
		"hidden_effect":
			if v is Array:
				_run(v, scope, prev, root, from)
			return
		"ROOT", "root", "FROM", "from", "PREV", "prev", "owner", "controller":
			var t := _who(k if k != "controller" else "owner", scope, prev, root, from)
			if t != "" and v is Array and _limit(v, {"tag": t}, root, from):
				_run(_without_limit(v), {"tag": t}, scope, root, from)
			return
		"capital_scope":
			var cap := int(map.countries.get(tag, {}).get("capital", -1)) if tag != "" else -1
			if cap >= 0 and v is Array and _limit(v, {"pid": cap}, root, from):
				_run(_without_limit(v), {"pid": cap}, scope, root, from)
			return
	match k:
		"set_variable", "change_variable", "subtract_variable", "multiply_variable", "divide_variable":
			# { which = nome value = n } ou { which = nome which = outra } (copia/usa a outra variável)
			var vk := var_key(scope)
			if vk == "" or not (v is Array):
				return
			var p := _var_args(v, vk)
			if p[0] == "":
				return
			var cur := var_of(vk, p[0])
			var nv: float = p[1]
			match k:
				"change_variable":
					nv = cur + p[1]
				"subtract_variable":
					nv = cur - p[1]
				"multiply_variable":
					nv = cur * p[1]
				"divide_variable":
					nv = cur / p[1] if p[1] != 0.0 else cur
			if not variables.has(vk):
				variables[vk] = {}
			variables[vk][p[0]] = nv
			return
		"while":                          # while = { limit = {...} efeitos } ou { count = n efeitos }
			if not (v is Array):
				return
			var count := -1
			for x in v:
				if x[0] == "count":
					count = int(_num(x[1]))
			var body := (v as Array).filter(func(x): return x[0] != "limit" and x[0] != "count")
			var guard := 0
			while guard < WHILE_MAX and (count < 0 or guard < count) and (count >= 0 or _limit(v, scope, root, from)):
				_run(body, scope, prev, root, from)
				guard += 1
			return
		"random_list":                    # random_list = { 50 = { efeitos } 50 = { ... } }: um pelos pesos
			if v is Array:
				var total := 0.0
				for x in v:
					total += maxf(0.0, str(x[0]).to_float())
				var r := randf() * total
				for x in v:
					r -= maxf(0.0, str(x[0]).to_float())
					if r <= 0.0 and x[1] is Array:
						_run(_without_modifier(x[1]), scope, prev, root, from)
						break
			return
		"country_event", "province_event":
			if events and v is Array:
				var id := ""
				var days := 0
				for x in v:
					if x[0] == "id":
						id = str(x[1])
					elif x[0] == "days":
						days = int(_num(x[1]))
					elif x[0] == "random":
						days += randi() % maxi(1, int(_num(x[1])) + 1)
				var t := _owner(scope)
				if id != "" and t != "":
					events.send(id, t, int(scope.get("pid", -1)) if k == "province_event" else -1,
							root if root != t else from, days)
			return
	if k in ITER:
		if v is Array:
			_iterate(k, v, scope, root, from)
		return
	if v is Array and _geo_scope(k, v, scope, root, from):
		return
	var r := false
	if tag != "":
		r = _country_effect(k, v, tag, scope, prev, root, from)
	elif pid >= 0:
		r = _province_effect(k, v, pid, scope, prev, root, from)
	if not r and (v is Array or str(v) == "yes" or str(v) == "no"):
		# efeito pronto (common/scripted_effects): "x = yes" ou "x = { arg = valor }" com os $arg$ trocados
		var se: Variant = Eu4Data.merged("common/scripted_effects").get(k)
		if se is Array:
			if v is Array or str(v) == "yes":
				var body: Array = Eu4Script.expand(k, se, Eu4Script.args_of(v) if v is Array else {}) \
						if v is Array or Eu4Script.has_params(se) else se
				_run(body, scope, prev, root, from)
			r = true
	if not r:
		unknown[k] = int(unknown.get(k, 0)) + 1


func _iterate(k: String, v: Array, scope: Dictionary, root: String, from: String) -> void:
	var tag := _owner(scope)
	var kind := k.trim_prefix("every_").trim_prefix("random_")
	var list := []                     # escopos candidatos
	match kind:
		"owned_province":
			for p in map.provinces_of(tag):
				list.append({"pid": int(p["id"])})
		"core_province":
			for p in map.provinces:
				if not p["sea"] and cbs._prov_cond("is_core", tag, int(p["id"]), root, from) == true:
					list.append({"pid": int(p["id"])})
		"province":
			for p in map.provinces:
				if not p["sea"]:
					list.append({"pid": int(p["id"])})
		"country":
			for t in map.countries:
				if not map.provinces_of(t).is_empty():
					list.append({"tag": t})
		"subject_country":
			for s in (diplomacy.subjects(tag) if diplomacy else []):
				list.append({"tag": s[0]})
		"neighbor_country":
			for t in cbs._neighbors(tag):
				list.append({"tag": t})
	list = list.filter(func(sc): return _limit(v, sc, root, from))
	if list.is_empty():
		return
	var body := _without_limit(v)
	if k.begins_with("random_"):
		_run(body, list[randi() % list.size()], scope, root, from)
	else:
		for sc in list:
			_run(body, sc, scope, root, from)


## Área, região, superregião, continente, id de província ou tag usados como escopo.
func _geo_scope(k: String, v: Array, scope: Dictionary, root: String, from: String) -> bool:
	if k.is_valid_int():
		var pid := int(k)
		if pid > 0 and pid < map.provinces.size() and _limit(v, {"pid": pid}, root, from):
			_run(_without_limit(v), {"pid": pid}, scope, root, from)
		return pid > 0 and pid < map.provinces.size()
	var field := ""
	if map.areas.has(k):
		field = "area"
	elif map.regions.has(k):
		field = "region"
	elif map.superregions.has(k):
		field = "superregion"
	elif map.continents.has(k):
		field = "continent"
	if field == "":
		var t := key_of(k)
		if t != "" and k == k.to_upper() and k.length() == 3:
			if _limit(v, {"tag": t}, root, from):
				_run(_without_limit(v), {"tag": t}, scope, root, from)
			return true
		return false
	var body := _without_limit(v)
	for p in map.provinces:
		if str(p.get(field, "")) == k and _limit(v, {"pid": int(p["id"])}, root, from):
			_run(body, {"pid": int(p["id"])}, scope, root, from)
	return true


func _country_effect(k: String, v: Variant, tag: String, scope: Dictionary, prev: Dictionary, root: String, from: String) -> bool:
	var c: Dictionary = map.countries[tag]
	var n := _num(v)
	match k:
		"enable_hre_leagues":
			if hre and str(v) == "yes":
				hre.enable_leagues()
		"join_league":
			if hre:
				hre.join_league(tag, str(v))
		"set_hre_religion":
			if hre:
				hre.set_religion(str(v))
		"set_hre_heretic_religion":
			if hre:
				hre.heretic_religion = str(v)
		"set_hre_religion_locked":
			if hre:
				hre.set_locked(str(v) == "yes")
		"set_hre_religion_treaty":
			if hre:
				hre.set_treaty(str(v) == "yes")
		"set_imperial_incident":
			if hre:
				hre.start_incident(str(v))
		"imperial_ban_allowed":            # on_effect da 1ª reforma imperial (o casus belli do banimento)
			if hre:
				hre.ban_allowed = str(v) == "yes"
		"add_imperial_influence":
			if hre:
				hre.add_authority(float(str(v)))
		"add_prestige":
			if prestige:
				prestige.add(tag, n)
		"add_papal_influence":
			if papacy:
				papacy.add_influence(tag, n)
		"enable_religion":
			if papacy:
				papacy.enable_religion(str(v))
		"enable_council":
			if papacy and str(v) == "yes":
				papacy.enable_council()
		"finish_council":
			if papacy and str(v) == "yes":
				papacy.finish_council()
		"add_curia_treasury":
			if papacy:
				papacy.curia_treasury = maxf(0.0, papacy.curia_treasury + n)
		"excommunicate":                  # excommunicate = TAG: o país do escopo excomunga (sem as condições do botão)
			if papacy:
				var et := _who(v, scope, prev, root, from)
				if et != "":
					papacy.excommunicated[et] = true
					papacy._invalidate_all()
		"add_reform_desire":
			if papacy:
				papacy.reform_desire = clampf(papacy.reform_desire + n, 0.0, 1.0)
		"add_stability":
			if stability:
				stability.add(tag, int(n))
		"add_war_exhaustion":
			if war_exhaustion:
				war_exhaustion.add(tag, n)
		"add_army_tradition":
			if tradition:
				tradition.add(tag, n)
		"add_navy_tradition":
			if tradition:
				tradition.add_navy(tag, n)
		"add_treasury":
			if economy:
				economy.treasury[tag] = economy.money(tag) + n
		"add_years_of_income":
			if economy:
				economy.treasury[tag] = economy.money(tag) + n * 12.0 * float(economy.income(tag).get("total", 0.0))
		"add_adm_power", "add_dip_power", "add_mil_power":
			var cat := k.substr(4, 3)
			if power.state.has(tag):
				power.state[tag]["points"][cat] = clampi(power.points(tag, cat) + int(n), -999, MonarchPower.MAX_POINTS)
		"add_legitimacy", "add_republican_tradition", "add_devotion":
			if legitimacy and legitimacy.kind(tag) == k.trim_prefix("add_"):
				legitimacy.add(tag, n)
		"set_country_flag":
			if not flags.has(tag):
				flags[tag] = {}
			flags[tag][str(v)] = day
		"clr_country_flag":
			flags.get(tag, {}).erase(str(v))
		"add_opinion", "reverse_add_opinion", "remove_opinion", "reverse_remove_opinion":
			# { who = X modifier = id }: add_opinion = o país do escopo passa a ter o modificador sobre X;
			# reverse_ = X sobre o país do escopo (common/opinion_modifiers: opinion, months/years, decay)
			if not (v is Array) or cbs == null or cbs.diplo == null:
				return true
			var who := ""
			var mod := ""
			for kv in v:
				if kv[0] == "who":
					who = _who(kv[1], scope, prev, root, from)
				elif kv[0] == "modifier":
					mod = str(kv[1])
			if who == "" or mod == "" or who == tag:
				return true
			var a := who if k.begins_with("reverse_") else tag
			var b := tag if k.begins_with("reverse_") else who
			if k.ends_with("remove_opinion"):
				cbs.diplo.timed.get(a + ">" + b, {}).erase(mod)
			else:
				cbs.diplo._add_timed(a, b, mod)
		"add_trust":                   # { who = X value = n mutual = yes }: o país do escopo confia n a mais em X
			if not (v is Array) or cbs == null or cbs.diplo == null or cbs.diplo.trust == null:
				return true
			var who := _who(_arg(v, "who"), scope, prev, root, from)
			var tval := _num(_arg(v, "value"))
			if who != "" and who != tag:
				cbs.diplo.trust.add(tag, who, tval)
				if _arg(v, "mutual") == "yes":
					cbs.diplo.trust.add(who, tag, tval)
		"add_estate_loyalty":          # { estate = x ou all, loyalty = n }
			if estates:
				estates.add_loyalty(tag, _arg(v, "estate"), _num(_arg(v, "loyalty")))
		"add_estate_loyalty_modifier", "add_estate_influence_modifier":     # { estate desc loyalty/influence duration }
			if estates:
				var kind := "loyalty" if k == "add_estate_loyalty_modifier" else "influence"
				var dur := _arg(v, "duration")
				estates.add_timed(tag, _arg(v, "estate"), kind, _arg(v, "desc"), _num(_arg(v, kind)), int(_num(dur)) if dur != "" else -1)
		"change_estate_land_share":    # { estate = x ou all, share = n }
			if estates:
				estates.add_land(tag, _arg(v, "estate"), _num(_arg(v, "share")))
		"add_casus_belli", "reverse_add_casus_belli", "remove_casus_belli":   # { target type months }
			# add_ = o país do escopo ganha contra o target; reverse_ = o target ganha contra o país do escopo
			var other := _who(_arg(v, "target"), scope, prev, root, from)
			var cb := _arg(v, "type")
			if cbs == null or other == "" or other == tag or not cbs.cbs.has(cb):
				return true
			if k == "remove_casus_belli":
				cbs.granted.get(tag + ">" + other, {}).erase(cb)
			else:
				var days := cb_days(cb, _arg(v, "months"))
				if k == "add_casus_belli":
					cbs.grant(tag, other, cb, days)
				else:
					cbs.grant(other, tag, cb, days)
		"set_global_flag":
			global_flags[str(v)] = day
		"clr_global_flag":
			global_flags.erase(str(v))
		"add_country_modifier":
			if not (v is Array):
				return false
			var name := ""
			var dur := -1
			for kv in v:
				match str(kv[0]):
					"name":
						name = str(kv[1])
					"duration":
						dur = int(_num(kv[1]))
			if name == "":
				return false
			if not country_mods.has(tag):
				country_mods[tag] = {}
			country_mods[tag][name] = -1 if dur < 0 else day + dur
		"remove_country_modifier":
			country_mods.get(tag, {}).erase(str(v))
		"change_tag":
			_change_tag(tag, str(v))
		"set_government_rank":
			c["rank"] = int(n)
		"change_government":
			var g := str(v)
			if g == "REB":                # o governo que os rebeldes querem (government do tipo)
				g = str(rebel_context.get("government", "any"))
			if g != "any" and g != "":
				c["government"] = g
		"define_ruler":
			if succession == null:
				return false
			succession.define_ruler(tag, v if v is Array else [], str(rebel_context.get("leader", "")))
		"kill_heir":
			c["heir"] = {}
		"kill_consort":
			if succession == null:
				return false
			succession.consort.erase(tag)
		"add_government_reform":
			if not c.has("reforms"):
				c["reforms"] = []
			if not (str(v) in c["reforms"]):
				c["reforms"].append(str(v))
		"remove_government_reform":
			c.get("reforms", []).erase(str(v))
		"change_religion":
			var o := _who(v, scope, prev, root, from)
			c["religion"] = str(map.countries[o]["religion"]) if o != "" else str(v)
			if power.religion:
				power.religion._unity.erase(tag)
		"change_primary_culture":
			var o := _who(v, scope, prev, root, from)
			c["primary_culture"] = str(map.countries[o]["primary_culture"]) if o != "" else str(v)
		"add_accepted_culture":
			if not c.has("accepted_cultures"):
				c["accepted_cultures"] = []
			if not (str(v) in c["accepted_cultures"]):
				c["accepted_cultures"].append(str(v))
		"remove_accepted_culture":
			c.get("accepted_cultures", []).erase(str(v))
		"set_capital":
			var pid := int(n)
			if pid > 0 and pid < map.provinces.size() and map.provinces[pid]["owner"] == tag:
				c["capital"] = pid
				map.owner_version += 1
		"change_country_color":
			if v is Array:
				for kv in v:
					if kv[0] == "color" and kv[1] is Array and kv[1].size() >= 3:
						c["color"] = [int(_num(kv[1][0][1])), int(_num(kv[1][1][1])), int(_num(kv[1][2][1]))]
				_recolor()
		"override_country_name":
			c["name"] = Loc.t(str(v), Eu4Importer.pretty_key(str(v)))
			map.owner_version += 1
		"add_core", "add_claim", "add_permanent_claim", "remove_core", "remove_claim":
			var pid := int(n)               # no escopo de país o valor é a província
			if pid > 0 and pid < map.provinces.size():
				_province_effect(k, "PREV", pid, {"pid": pid}, scope, root, from)
		_:
			return false
	return true


func _province_effect(k: String, v: Variant, pid: int, scope: Dictionary, prev: Dictionary, root: String, from: String) -> bool:
	var p: Dictionary = map.provinces[pid]
	var n := _num(v)
	match k:
		"add_reform_center":              # centro de reforma da religião na província
			if papacy:
				papacy.add_center(pid, str(v))
		"set_province_flag":
			if not province_flags.has(pid):
				province_flags[pid] = {}
			province_flags[pid][str(v)] = day
		"clr_province_flag":
			province_flags.get(pid, {}).erase(str(v))
		"add_province_modifier", "add_permanent_province_modifier":
			# { name = x duration = dias } (−1 ou sem duration = para sempre); o nome entra em p["modifiers"],
			# onde ficam os do histórico (somados por MapView.building_mod em impostos, produção, comércio...)
			if not (v is Array):
				return false
			var name := ""
			var dur := -1
			for kv in v:
				match str(kv[0]):
					"name":
						name = str(kv[1])
					"duration":
						dur = int(_num(kv[1]))
			if name == "":
				return false
			var mods: Array = p.get("modifiers", [])
			if not (name in mods):
				mods.append(name)
			p["modifiers"] = mods
			if dur >= 0 and k == "add_province_modifier":
				if not prov_mods_until.has(pid):
					prov_mods_until[pid] = {}
				prov_mods_until[pid][name] = day + dur
			elif prov_mods_until.has(pid):
				prov_mods_until[pid].erase(name)
			map.owner_version += 1          # economia/comércio refazem as contas
		"remove_province_modifier":
			var mods2: Array = p.get("modifiers", [])
			if str(v) in mods2:
				mods2.erase(str(v))
				map.owner_version += 1
			if prov_mods_until.has(pid):
				prov_mods_until[pid].erase(str(v))
		"add_core":
			var t := _who(v, scope, prev, root, from)
			if t != "":
				var cores: Array = p.get("cores", [p["owner"]] if p["owner"] != "" else [])
				if not (t in cores):
					cores.append(t)
				p["cores"] = cores
				if power.espionage and t in p.get("claims", []):
					power.espionage.remove_claim(t, pid)
		"remove_core":
			var t := _who(v, scope, prev, root, from)
			if t != "":
				var cores: Array = p.get("cores", [p["owner"]] if p["owner"] != "" else [])
				cores.erase(t)
				p["cores"] = cores
		"add_claim", "add_permanent_claim":
			var t := _who(v, scope, prev, root, from)
			if t != "" and not cbs._prov_cond("is_core", t, pid, root, from) == true:
				if power.espionage:
					power.espionage.add_claim(t, pid, k == "add_permanent_claim")
		"remove_claim":
			if power.espionage:
				power.espionage.remove_claim(_who(v, scope, prev, root, from), pid)
		"change_religion":
			var o := _who(v, scope, prev, root, from)
			map.set_religion_of(pid, str(map.countries[o]["religion"]) if o != "" else str(v))
		"change_culture":
			var o := _who(v, scope, prev, root, from)
			p["culture"] = str(map.countries[o]["primary_culture"]) if o != "" else str(v)
			map.refresh_colors()
		"add_local_autonomy":
			if autonomy:
				autonomy.add(pid, float(n))
			else:
				p["local_autonomy"] = clampf(float(p.get("local_autonomy", 0.0)) + float(n), 0.0, 100.0)
		"add_building":
			if construction:
				construction.give(pid, str(v))
		"remove_building":
			if construction:
				construction.take_away(pid, str(v))
		"add_building_construction":   # { building speed cost }
			if construction:
				var sp := _arg(v, "speed")
				var co := _arg(v, "cost")
				construction.start_paid(pid, _arg(v, "building"), _num(sp) if sp != "" else 1.0, _num(co) if co != "" else 1.0)
		"add_base_tax", "add_base_production", "add_base_manpower":
			var f := k.trim_prefix("add_")
			var add := int(n)
			p[f] = int(p.get(f, 0)) + add
			p["development"] = int(p["development"]) + add
			map.owner_version += 1
			if economy:
				economy._recount()
		"set_in_empire":
			p["hre"] = str(v) == "yes"
		"cede_province", "add_territorial_core":
			var t := _who(v, scope, prev, root, from) if k == "cede_province" else str(p["owner"])
			if k == "cede_province" and t != "":
				map.set_owner_of(pid, t)
			elif t != "":
				_province_effect("add_core", t, pid, scope, prev, root, from)
		_:
			return false
	return true


func _change_tag(key: String, new_tag: String) -> void:
	var old := current_tag(key)
	if old == new_tag:
		return
	if not former.has(key):
		former[key] = []
	if not (old in former[key]):
		former[key].append(old)
	formed[key] = new_tag
	var c: Dictionary = map.countries[key]
	c["name"] = Loc.t(new_tag, new_tag)
	var file := str(Eu4Data.merged("common/country_tags").get(new_tag, ""))      # "countries/Scandinavia.txt"
	var def: Variant = Eu4Data.folder("common/countries").get(file.get_file().get_basename()) if file != "" else null
	if def is Array:
		for kv in def:
			if kv[0] == "color" and kv[1] is Array and kv[1].size() >= 3:
				c["color"] = [int(_num(kv[1][0][1])), int(_num(kv[1][1][1])), int(_num(kv[1][2][1]))]
	var ideas := _national_ideas_of(new_tag)
	if ideas != "":
		c["ideas"] = ideas
	map.owner_version += 1             # nomes no mapa, caches por país
	map.border_version += 1
	_recolor()
	power.invalidate(key)


## Conjunto de ideias nacionais cujo trigger pede `tag` (common/ideas), acrescentado ao MonarchPower.
func _national_ideas_of(tag: String) -> String:
	var all := Eu4Data.merged("common/ideas")
	for id in all:
		var tree: Variant = all[id]
		if not (tree is Array):
			continue
		var trig: Variant = null
		for kv in tree:
			if kv[0] == "trigger":
				trig = kv[1]
		if not (trig is Array) or not JSON.stringify(trig).contains("[\"tag\",\"%s\"]" % tag):
			continue
		if power.national_ideas.has(id):
			return id
		var nat := {"id": id, "name": Loc.t(id, Eu4Importer.pretty_key(id)), "start": {}, "bonus": {}, "ideas": []}
		for kv in tree:
			if not (kv[1] is Array):
				continue
			var mods := {}
			for m in kv[1]:
				if str(m[1]).is_valid_float():
					mods[str(m[0])] = float(str(m[1]))
			if kv[0] == "start" or kv[0] == "bonus":
				nat[kv[0]] = mods
			elif not (kv[0] in IDEA_SKIP):
				nat["ideas"].append({"id": kv[0], "name": Loc.t(kv[0], Eu4Importer.pretty_key(kv[0])), "modifiers": mods})
		power.national_ideas[id] = nat
		return id
	return ""


func _recolor() -> void:
	map.refresh_colors()


func _changed(tag: String) -> void:
	if tag == power.player:
		changed.emit(tag)
		power.notify(tag)


# ------------------------------------------------------------------ dica
## Linhas legíveis com o que o bloco faz (para a dica e a confirmação). Os ramos de if só aparecem se
## a condição vale agora; hidden_effect não aparece (como no EU4).
func describe(tree: Array, root: String, from := "") -> Array:
	var out := []
	_desc(tree, {"tag": root}, root, from if from != "" else root, out, 0)
	return out


## Linhas da dica de efeitos como o EU4 as escreve (localização do EU4 com §G/§R/§Y): PRESTIGE_EFFECT
## ("Gain §G10§! Prestige."), MODIFIER_ADDED ("Sweden gets '§YX§!' until the end of the game, giving
## the following effects:" + os efeitos + ONLY_RELIGIOUS_MODIFIER), OPINION_CHANGE (um por país do
## escopo: "Denmark's opinion of Sweden changed by §R-60§!."), REFORM_DESIRE_EFFECT, TAG_CHANGE,
## MISSIONS_SWAPPED, custom_tooltip (texto da chave)... Escopos de país (every_neighbor_country,
## tag) viram uma linha por país, como o EU4; os de província ficam com o cabeçalho. Marcas
## (set_country_flag...) e efeitos escondidos não aparecem.
func _desc(items: Array, scope: Dictionary, root: String, from: String, out: Array, depth: int) -> void:
	var chain_done := false
	var pad := "  ".repeat(depth)
	for it in items:
		var k := str(it[0])
		var v: Variant = it[1]
		match k:
			"if", "else_if":
				if k == "if" or not chain_done:
					chain_done = v is Array and _limit(v, scope, root, from)
					if chain_done:
						_desc(_without_limit(v), scope, root, from, out, depth)
				continue
			"else":
				if not chain_done and v is Array:
					_desc(v, scope, root, from, out, depth)
				chain_done = true
				continue
			"hidden_effect", "set_country_flag", "clr_country_flag", "set_global_flag", "clr_global_flag", \
					"set_province_flag", "clr_province_flag", "set_variable", "change_variable", "subtract_variable", \
					"multiply_variable", "divide_variable", "while":
				chain_done = false
				continue
		chain_done = false
		if v is Array and k in ITER and ("country" in k):
			for sc in _scopes(k, v, scope, root, from):   # uma linha por país, como o EU4
				_desc(_without_limit(v), sc, root, from, out, depth)
			continue
		if v is Array and k.length() == 3 and k == k.to_upper() and key_of(k) != "":
			_desc(_without_limit(v), {"tag": key_of(k)}, root, from, out, depth)
			continue
		if v is Array and k in ["ROOT", "FROM"]:
			_desc(_without_limit(v), {"tag": root if k == "ROOT" else from}, root, from, out, depth)
			continue
		if v is Array or str(v) == "yes":
			var se: Variant = Eu4Data.merged("common/scripted_effects").get(k)
			if se is Array:
				var body: Array = Eu4Script.expand(k, se, Eu4Script.args_of(v) if v is Array else {}) \
						if v is Array or Eu4Script.has_params(se) else se
				_desc(body, scope, root, from, out, depth)
				continue
		# região/área com uma reivindicação/núcleo: uma linha só, como o EU4 ("X gains a permanent claim on Y")
		if v is Array and (map.regions.has(k) or map.areas.has(k)):
			var body := _without_limit(v)
			if body.size() == 1 and str(body[0][0]) in ["add_permanent_claim", "add_claim"]:
				var w := str(body[0][1])
				var claimant := root if w == "ROOT" else (from if w == "FROM" else key_of(w))
				out.append(pad + Loc.rich("TARGET_GETS_NEW_PERMANENT_CLAIM_EFFECT", {"WHO": _cname(claimant) if claimant != "" else Loc.t(w, w), "NEW": Loc.t(k, k)},
						"§Y$WHO$§! ganha uma reivindicação permanente sobre §Y$NEW$§!."))
				continue
		var line := _line(k, v, scope, root, from)
		if line != "":
			for l in line.split("\n"):
				out.append(pad + l)
		elif v is Array and (k in ITER or k == "capital_scope" or map.areas.has(k) or map.regions.has(k) \
				or map.superregions.has(k) or k == "owner"):
			var sub := []
			_desc(_without_limit(v), scope, root, from, sub, depth + 1)
			if not sub.is_empty():
				out.append(pad + _scope_name(k) + ":")
				out.append_array(sub)


## Escopos (países ou províncias) de um every_/random_ que cumprem o limit.
func _scopes(k: String, v: Array, scope: Dictionary, root: String, from: String) -> Array:
	var tag := _owner(scope)
	var list := []
	match k.trim_prefix("every_").trim_prefix("random_"):
		"country":
			for t in map.countries:
				if not map.provinces_of(t).is_empty():
					list.append({"tag": t})
		"subject_country":
			for s in (diplomacy.subjects(tag) if diplomacy else []):
				list.append({"tag": s[0]})
		"neighbor_country":
			for t in cbs._neighbors(tag):
				list.append({"tag": t})
	list = list.filter(func(sc): return _limit(v, sc, root, from))
	if k.begins_with("random_") and list.size() > 1:
		list = [list[0]]
	return list


func _scope_name(k: String) -> String:
	if map.areas.has(k):
		return Eu4Triggers.y(str(map.areas[k]["name"]))
	if map.regions.has(k):
		return Eu4Triggers.y(str(map.regions[k]["name"]))
	if map.superregions.has(k):
		return Eu4Triggers.y(str(map.superregions[k].get("name", k)) if map.superregions[k] is Dictionary else k)
	return Loc.t(k, Eu4Importer.pretty_key(k))


func _cname(tag: String) -> String:
	return str(map.countries.get(tag, {}).get("name", tag))


## "Gain §G10§! Prestige." / "Lose §R5§! Prestige." (chave com $DIRECTION$ $VALUE$ do EU4).
func _gain(key: String, n: float, good_up := true, fallback := "") -> String:
	var up := n >= 0.0
	var col := "G" if up == good_up else "R"
	return Loc.rich(key, {"DIRECTION": Loc.t("GAIN", "Ganha") if up else Loc.t("LOSE", "Perde"),
			"VALUE": "§%s%s§!" % [col, _numtxt(absf(n))]}, fallback)


static func _numtxt(n: float) -> String:
	return str(int(n)) if n == floorf(n) else ("%.2f" % n).replace(".", Loc.dec)


static var _absolute := []


## Valor de um modificador como o EU4: absolutos com 2 casas, percentuais com 1, com sinal, em verde
## (bom) ou vermelho (ruim). APROXIMAÇÃO: o que é absoluto e o que é bom vem de listas do projeto
## (`absolutos` de data/ideias_pt.json, `Eu4EstatesTab.good`): o EU4 guarda isso no motor.
static func mod_value(k: String, v: float) -> String:
	if _absolute.is_empty() and FileAccess.file_exists("res://data/ideias_pt.json"):
		var d = JSON.parse_string(FileAccess.get_file_as_string("res://data/ideias_pt.json"))
		if d is Dictionary:
			_absolute = d.get("absolutos", [])
	var t := ("%+.2f" % v) if k in _absolute else ("%+.1f%%" % (v * 100.0))
	return "§%s%s§!" % ["G" if Eu4EstatesTab.good(k, v) else "R", t.replace(".", Loc.dec)]


## Linhas "Nome: §G+10.0%§!" dos efeitos de um modificador de common/event_modifiers (ordem do arquivo).
func modifier_lines(name: String) -> Array:
	var out := []
	var tree: Variant = _mod_tree(name)
	for kv in (tree if tree is Array else []):
		if str(kv[1]).is_valid_float():
			var k := str(kv[0])
			out.append("%s: %s" % [Loc.modifier(k, Eu4Importer.pretty_key(k)), mod_value(k, float(str(kv[1])))])
	return out


func _mod_religious(name: String) -> bool:
	var tree: Variant = Eu4Data.merged("common/event_modifiers").get(name)
	for kv in (tree if tree is Array else []):
		if str(kv[0]) == "religion" and str(kv[1]) == "yes":
			return true
	return false


func _line(k: String, v: Variant, scope: Dictionary, root: String, from: String) -> String:
	var s := str(v)
	var n := _num(v)
	var tag := _owner(scope)
	match k:
		"add_prestige":
			return _gain("PRESTIGE_EFFECT", n, true, "$DIRECTION$ $VALUE$ de prestígio.")
		"add_stability":
			return _gain("STABILITY_EFFECT", n, true, "$DIRECTION$ $VALUE$ de estabilidade.")
		"add_army_tradition":
			return _gain("ARMYTRADITION_EFFECT", n, true, "$DIRECTION$ $VALUE$ de tradição militar.")
		"add_navy_tradition":
			return _gain("NAVYTRADITION_EFFECT", n, true, "$DIRECTION$ $VALUE$ de tradição naval.")
		"add_war_exhaustion":
			return _gain("WAREXHAUSTION_EFFECT", n, false, "$DIRECTION$ $VALUE$ de cansaço de guerra.")
		"add_treasury":
			return _gain("TREASURY_EFFECT", n, true, "$DIRECTION$ $VALUE$ ducados.")
		"add_adm_power":
			return _gain("ADM_POWER_EFFECT", n, true, "$DIRECTION$ $VALUE$ de poder administrativo.")
		"add_dip_power":
			return _gain("DIP_POWER_EFFECT", n, true, "$DIRECTION$ $VALUE$ de poder diplomático.")
		"add_mil_power":
			return _gain("MIL_POWER_EFFECT", n, true, "$DIRECTION$ $VALUE$ de poder militar.")
		"add_legitimacy":
			return _gain("LEGITIMACY_EFFECT", n, true, "$DIRECTION$ $VALUE$ de legitimidade.")
		"add_republican_tradition":
			return _gain("ADD_REPUBLIC_TRAD", n, true, "$DIRECTION$ $VALUE$ de tradição republicana.")
		"add_devotion":
			return _gain("DEVOTION_EFFECT", n, true, "$DIRECTION$ $VALUE$ de devoção.")
		"add_corruption":
			return _gain("ADD_CORRUPTION", n, false, "$DIRECTION$ $VALUE$ de corrupção.")
		"add_mercantilism":
			return _gain("ADD_MERCANTILISM", n, true, "$DIRECTION$ $VALUE$ de mercantilismo.")
		"add_papal_influence":
			return _gain("ADD_PAPAL_INFLUENCE", n, true, "$DIRECTION$ $VALUE$ de influência papal.")
		"add_reform_desire":
			var up := n >= 0.0
			return Loc.rich("REFORM_DESIRE_EFFECT", {"DIRECTION": Loc.t("GAIN", "Ganha") if up else Loc.t("LOSE", "Perde"),
					"PERC": "§%s%s§!" % ["R" if up else "G", ("%.2f%%" % absf(n * 100.0)).replace(".", Loc.dec)]},
					"Catolicismo: $DIRECTION$ $PERC$ de desejo de reforma.")
		"add_years_of_income":
			return _gain("TREASURY_EFFECT", n * 12.0 * float(economy.income(tag).get("total", 0.0)) if economy else n, true,
					"$DIRECTION$ $VALUE$ ducados.")
		"add_trust":
			var tw := str(_arg(v, "who"))
			tw = root if tw == "ROOT" else (from if tw == "FROM" else key_of(tw))
			var tv := _num(_arg(v, "value"))
			return Loc.rich("ADD_TRUST_EFFECT" if tv >= 0.0 else "ADD_TRUST_EFFECT_NEG",
					{"VAL": "§%s%d§!" % ["G" if tv >= 0.0 else "R", absi(roundi(tv))], "TOWARDS": map.country_name(tw)},
					"Confiança em $TOWARDS$: $VAL$")
		"add_opinion":
			var who := tag
			var mod := ""
			for kv in v if v is Array else []:
				if kv[0] == "who":
					var w := str(kv[1])
					who = root if w == "ROOT" else (from if w == "FROM" else key_of(w))
				elif kv[0] == "modifier":
					mod = str(kv[1])
			var val := float(map.opinion_modifiers.get(mod, {}).get("opinion", 0))
			return Loc.rich("OPINION_CHANGE", {"ACTIVE": _cname(tag), "PASSIVE": _cname(who),
					"MUCH": "§%s%s§!" % ["G" if val >= 0.0 else "R", "%+d" % int(val) if val != 0.0 else "0"]},
					"§Y$ACTIVE$§! muda a opinião sobre §Y$PASSIVE$§! em $MUCH$.")
		"add_estate_loyalty", "add_estate_loyalty_modifier", "add_estate_influence_modifier", "change_estate_land_share":
			return _estate_line(k, v, tag)
		"add_casus_belli", "reverse_add_casus_belli", "remove_casus_belli":
			var w := _arg(v, "target")
			var other := root if w.to_upper() == "ROOT" else (from if w.to_upper() == "FROM" else key_of(w))
			var cb := _arg(v, "type")
			if other == "" or other == tag or cbs == null or not cbs.cbs.has(cb):
				return ""
			var a := other if k == "reverse_add_casus_belli" else tag
			var b := tag if k == "reverse_add_casus_belli" else other
			var args := [_cname(a), cbs.name_of(cb), _cname(b)]
			if k == "remove_casus_belli":
				return Loc.s("§Y%s§! perde o casus belli §Y%s§! contra §Y%s§!.", "§Y%s§! loses the casus belli §Y%s§! against §Y%s§!.") % args
			var e := eu4_date_after(clock.year, clock.month, clock.day, cb_days(cb, _arg(v, "months")))
			return Loc.s("§Y%s§! ganha o casus belli §Y%s§! contra §Y%s§! até §Y%s§!.",
					"§Y%s§! gains the casus belli §Y%s§! against §Y%s§! until §Y%s§!.") % (args + [Loc.date(e[0], e[1], e[2])])
		"add_building":
			return Loc.rich("ADD_BUILDING", {"NAME": str(map.buildings.get(s, {}).get("name", s)), "WHERE": _scope_where(scope)},
					"Ganha $NAME|Y$ em $WHERE|Y$.").strip_edges()
		"remove_building":
			return Loc.s("Perde §Y%s§! em §Y%s§!.", "Lose §Y%s§! in §Y%s§!.") % [str(map.buildings.get(s, {}).get("name", s)), _scope_where(scope)]
		"add_building_construction":
			var sp := _arg(v, "speed")
			var co := _arg(v, "cost")
			var bid := _arg(v, "building")
			return Loc.rich("ADD_BUILDING_CONSTRUCTION_EFFECT", {"BUILDING": str(map.buildings.get(bid, {}).get("name", bid)),
					"COST": str(roundi((_num(co) if co != "" else 1.0) * 100.0)), "SPEED": str(roundi((_num(sp) if sp != "" else 1.0) * 100.0))},
					"Começa a construir §Y$BUILDING$§! por §Y$COST$%§! do preço e §Y$SPEED$%§! do prazo.").strip_edges()
		"change_tag":
			return Loc.rich("TAG_CHANGE", {"NEW": Eu4Triggers.y(Loc.t(s, s))}, "O país passa a ser $NEW$.")
		"swap_non_generic_missions":
			return Loc.t("MISSIONS_SWAPPED", "Novas missões")
		"custom_tooltip":
			return Loc.scope_names(Loc.raw(s, "").replace("[Root.GetName]", _cname(tag)))
		"add_country_modifier", "add_ruler_modifier", "add_province_modifier", "add_permanent_province_modifier":
			var name := ""
			var dur := -1
			for kv in v if v is Array else []:
				if kv[0] == "name":
					name = str(kv[1])
				elif kv[0] == "duration":
					dur = int(_num(kv[1]))
			var time := Loc.t("MODIFIER_ADDED_TIME_FOREVER", "até o fim do jogo")
			if dur >= 0 and clock:
				var dd := eu4_date_after(clock.year, clock.month, clock.day, dur)
				time = Loc.rich("MODIFIER_ADDED_TIME_DATE", {"DATE": Loc.date(dd[0], dd[1], dd[2])}, "até $DATE|Y$")
			var where := str(map.provinces[int(scope["pid"])]["name"]) if scope.has("pid") and int(scope["pid"]) >= 0 else _cname(tag)
			if k == "add_permanent_province_modifier":
				time = Loc.t("MODIFIER_ADDED_TIME_FOREVER", "até o fim do jogo")
			var txt := Loc.rich("MODIFIER_ADDED", {"WHERE": where, "WHAT": Loc.t(name, Eu4Importer.pretty_key(name)),
					"TIME": time, "EFFECT": "\n".join(modifier_lines(name))},
					"$WHERE$ recebe '$WHAT|Y$' $TIME$, com os efeitos:\n$EFFECT$")
			if _mod_religious(name):
				txt += "\n" + Loc.raw("ONLY_RELIGIOUS_MODIFIER", "§YEste modificador some quando a religião do Estado muda.§!")
			return txt + "\n"           # MODIFIER_ADDED termina com uma linha em branco
		"remove_country_modifier", "remove_province_modifier":
			return Loc.t("DONT_HAVE_THE_MODIFIER", "Perde o modificador ") + Eu4Triggers.y(Loc.t(s, Eu4Importer.pretty_key(s)))
		"add_accepted_culture":
			return Loc.rich("ADD_ACCEPTED_CULTURE", {"NEW": Loc.t(s, s)}, "Aceita a cultura §Y$NEW$§!.")
		"add_permanent_claim":
			return Loc.rich("TARGET_GETS_NEW_PERMANENT_CLAIM_EFFECT", {"WHO": _cname(tag), "NEW": Loc.t(s, s)},
					"§Y$WHO$§! ganha uma reivindicação permanente sobre §Y$NEW$§!.")
		"country_event", "province_event":
			var id := ""
			for kv in v if v is Array else []:
				if kv[0] == "id":
					id = str(kv[1])
			var ev_title := _event_title(id)
			return Loc.rich("SPAWN_EVENT", {"WHICH": ev_title, "TIME": ""}, "Acontece o evento '§Y$WHICH$§!'.") if ev_title != "" else ""
		"change_religion":
			return Loc.t("RELIGION", "Religião") + ": " + Eu4Triggers.y(Loc.t(s, s))
		"change_primary_culture":
			return Loc.s("Cultura principal: ", "Primary culture: ") + Eu4Triggers.y(Loc.t(s, s))
		"add_core", "add_claim":
			return "%s: %s" % [Loc.t(k.to_upper(), Eu4Importer.pretty_key(k)), Eu4Triggers.y(Loc.t(s, s))]
		"add_local_autonomy":
			return Loc.rich("ADD_LOCAL_AUTONOMY_EFFECT", {"DIRECTION": Loc.t("GAIN", "Ganha") if n >= 0.0 else Loc.t("LOSE", "Perde"),
					"PERC": "%s%%" % AdvisorsWindow._n(absf(n)), "WHERE": _scope_where(scope)},
					"$DIRECTION$ $PERC$ de autonomia local em $WHERE$").strip_edges()
		"add_base_tax":
			return _gain("CHANGE_BASE_TAX", n, true, "$DIRECTION$ $VALUE$ de imposto base em $WHERE$.").replace("$WHERE$", _scope_where(scope))
		"add_base_production":
			return _gain("CHANGE_BASE_PROD", n, true, "$DIRECTION$ $VALUE$ de produção base em $WHERE$.").replace("$WHERE$", _scope_where(scope))
		"add_base_manpower":
			return _gain("CHANGE_BASE_MP", n, true, "$DIRECTION$ $VALUE$ de efetivo base em $WHERE$.").replace("$WHERE$", _scope_where(scope))
		"set_capital":
			return Loc.s("Capital em ", "Capital moves to ") + Eu4Triggers.y(str(map.provinces[int(n)]["name"]) if int(n) > 0 and int(n) < map.provinces.size() else s)
		"change_government":
			return Loc.s("Governo: ", "Government: ") + Eu4Triggers.y(Loc.t(s, s))
		"add_government_reform":
			return Loc.s("Reforma: ", "Reform: ") + Eu4Triggers.y(Loc.t(s, s))
		"set_government_rank":
			return Loc.s("Posto do governo: ", "Government rank: ") + Eu4Triggers.y(str(int(n)))
	return ""


## Dica dos efeitos de estamento, uma linha por estamento que o país tem ("all" = todos).
func _estate_line(k: String, v: Variant, tag: String) -> String:
	if estates == null:
		return ""
	var out := []
	var id := _arg(v, "estate")
	for e in estates.targets(tag, id):
		var nm := estates.name_of(e)
		match k:
			"add_estate_loyalty":
				var n := _num(_arg(v, "loyalty"))
				out.append(Loc.rich("ESTATE_LOYALTY_GAIN" if n >= 0.0 else "ESTATE_LOYALTY_LOSS", {"ESTATE": nm,
						"LOYALTY": _numtxt(absf(n)), "CURRENT": "%d" % int(estates.loyalty_of(tag, e))},
						"O estamento §Y$ESTATE$§! " + ("ganha §G" if n >= 0.0 else "perde §R") + "$LOYALTY$§! de lealdade (hoje $CURRENT$)."))
			"change_estate_land_share":
				var n := _num(_arg(v, "share"))
				out.append(Loc.s("§Y%s§!: §%s%+d%%§! das terras", "§Y%s§!: §%s%+d%%§! of the land") % [nm, "G" if n <= 0.0 else "R", int(n)])
			_:
				var loy := k == "add_estate_loyalty_modifier"
				var n := _num(_arg(v, "loyalty" if loy else "influence"))
				var dur := _arg(v, "duration")
				var time := Loc.s("para sempre", "the end of the game")
				if dur != "" and _num(dur) >= 0.0:
					var d := eu4_date_after(clock.year, clock.month, clock.day, int(_num(dur)))
					time = Loc.date(d[0], d[1], d[2])
				if loy:
					out.append(Loc.rich("ESTATE_LOYALTY_GAIN_TEMP" if n >= 0.0 else "ESTATE_LOYALTY_LOSS_TEMP", {"ESTATE": nm,
							"LOYALTY": _numtxt(absf(n)), "DATE": time}, "O equilíbrio da lealdade do estamento §Y$ESTATE$§! " \
							+ ("sobe §G" if n >= 0.0 else "cai §R") + "$LOYALTY$%§! até $DATE|Y$."))
				else:
					out.append(Loc.rich("ESTATE_INFLUENCE_GAIN", {"ESTATE": nm, "CHANGE": ("%+d" % int(n)),
							"CURRENT": "%d" % int(estates.influence(tag, e)), "DATE": time},
							"O estamento §Y$ESTATE$§! muda §Y$CHANGE$§! de influência (hoje $CURRENT$) até $DATE|Y$."))
	return "\n".join(out.map(func(t): return str(t).strip_edges()))


const MONTH_DAYS := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]


## Data `days` dias depois, no calendário do EU4 (365 dias por ano, sem bissextos): [ano, mês, dia].
static func eu4_date_after(y: int, m: int, d: int, days: int) -> Array:
	y += days / 365
	days %= 365
	d += days
	while d > MONTH_DAYS[m - 1]:
		d -= MONTH_DAYS[m - 1]
		m += 1
		if m > 12:
			m = 1
			y += 1
	return [y, m, d]


func _scope_where(scope: Dictionary) -> String:
	var pid := int(scope.get("pid", -1))
	return Eu4Triggers.y(str(map.provinces[pid]["name"]) if pid > 0 and pid < map.provinces.size() else _cname(_owner(scope)))


## Título de um evento (events/: title = chave da localização), "" se não houver.
func _event_title(id: String) -> String:
	if id == "":
		return ""
	for f in Eu4Data.folder("events").values():
		for kv in f:
			if (kv[0] == "country_event" or kv[0] == "province_event") and kv[1] is Array:
				var eid := ""
				var title := ""
				for x in kv[1]:
					if x[0] == "id":
						eid = str(x[1])
					elif x[0] == "title":
						title = str(x[1])
				if eid == id:
					return Loc.t(title, title)
	return ""


static func _sg(n: float) -> String:
	return ("%+d" % int(n)) if n == floorf(n) else ("%+.2f" % n).replace(".", Loc.dec)
