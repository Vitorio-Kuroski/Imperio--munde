class_name Events
extends RefCounted
## Eventos do EU4 (events/ e common/on_actions, importados em `Eu4Data`).
##  - Eventos com mean_time_to_happen (sem is_triggered_only): verificados a cada EVENT_PROCESS_OFFSET (20,
##    NGui) dias por país e por província, com o trigger verdadeiro; chance = 1 − 0,5^(20 ÷ MTTH em dias)
##    (no EU4 o MTTH é o tempo com 50% de chance), MTTH × factor de cada `modifier` cujas condições valem.
##  - Pulsos do on_actions (on_yearly_pulse, on_bi_yearly_pulse, on_thri_yearly_pulse, on_five_year_pulse...):
##    cada país no seu dia do ano; `events` = todos os que valem, `random_events` = um sorteado pelos pesos
##    entre os que valem (o 0 = nada).
##  - Efeitos country_event/province_event (`Eu4Effects`) mandam eventos (com `days` de atraso, `pending`).
##  - fire_only_once; `immediate` roda ao acontecer; o jogador escolhe a opção na janela do evento (sinal
##    `fired`, `choose`); a IA escolhe pelo ai_chance (factor e modifiers) entre as opções cujo trigger vale.
## APROXIMAÇÃO (desempenho): a IA não recebe eventos por MTTH nem por pulso, só os que outro evento manda
## para ela; países e províncias do jogador são vistos em rodízio (cada um a cada 20 dias).

signal fired(ev: Dictionary)          # {id, tag, pid, from, data}: evento para o jogador (a janela mostra)

const PULSES := {"on_yearly_pulse": 1, "on_yearly_pulse_2": 1, "on_yearly_pulse_3": 1, "on_yearly_pulse_4": 1,
		"on_yearly_pulse_5": 1, "on_bi_yearly_pulse": 2, "on_bi_yearly_pulse_2": 2, "on_bi_yearly_pulse_3": 2,
		"on_bi_yearly_pulse_4": 2, "on_bi_yearly_pulse_5": 2, "on_thri_yearly_pulse": 3, "on_thri_yearly_pulse_2": 3,
		"on_thri_yearly_pulse_3": 3, "on_thri_yearly_pulse_4": 3, "on_thri_yearly_pulse_5": 3,
		"on_four_year_pulse": 4, "on_four_year_pulse_2": 4, "on_four_year_pulse_3": 4, "on_four_year_pulse_4": 4,
		"on_four_year_pulse_5": 4, "on_five_year_pulse": 5, "on_five_year_pulse_2": 5, "on_five_year_pulse_3": 5,
		"on_five_year_pulse_4": 5, "on_five_year_pulse_5": 5}

var map: MapView
var clock: GameClock
var power: MonarchPower
var cbs: CasusBelli
var effects: Eu4Effects
var player := ""
var fired_once := {}                  # id -> true (fire_only_once)
var _mtth_major := []                 # eventos de país "major" com MTTH: valem para a IA também (Reforma, Concílio...)
var pending := []                     # [{id, tag, pid, from, day}] eventos mandados com atraso
var waiting := []                     # eventos do jogador esperando resposta (o primeiro está na janela)
var history := {}                     # "id|tag" -> dia em que aconteceu (para condições had_event)
var _events := {}                     # id -> {kind, id, items, trigger, mtth, options, ...}
var _mtth_country: Array = []
var _mtth_province: Array = []
var _pulses := {}                     # nome -> {events: [id], random: [[peso, id]]}
var _actions := {}                    # nome -> árvore dos outros gatilhos do common/on_actions (on_new_monarch...)
var _offset := 20
var _pcand := {}                      # pid -> [ano, ids] (filtro barato da província)
## Condições de província baratas (o mesmo filtro anual, no escopo da província).
const CHEAP_PROVINCE := ["religion", "religion_group", "culture", "culture_group", "trade_goods", "continent",
		"region", "area", "superregion", "has_port", "is_capital", "province_id", "has_terrain", "is_city"]
var _pre := {}                        # "tag|country/province" -> [ano, ids que passam no filtro barato]
## Condições de país baratas e que mudam pouco: com uma delas falsa no alto do trigger o evento é tirado
## da lista do país por um ano (desempenho; nos eventos de província valem as do bloco `owner`).
const CHEAP := ["tag", "religion", "religion_group", "culture_group", "primary_culture", "technology_group",
		"government", "has_dlc", "is_religion_enabled", "has_reform", "is_emperor", "is_part_of_hre",
		"normal_or_historical_nations", "is_subject", "is_free_or_tributary_trigger", "has_government_mechanic"]
var _rng := RandomNumberGenerator.new()


func setup(m: MapView, c: GameClock, pw: MonarchPower, cb: CasusBelli, ef: Eu4Effects) -> void:
	map = m
	clock = c
	power = pw
	cbs = cb
	effects = ef
	_offset = maxi(1, int(Eu4Data.define("NGui", "EVENT_PROCESS_OFFSET", 20)))
	_rng.randomize()
	clock.day_passed.connect(_on_day)


func available() -> bool:
	return Eu4Data.available() and not Eu4Data.folder("events").is_empty()


## Lê os eventos e os pulsos (uma vez, ao começar a partida).
func load_events() -> void:
	if not _events.is_empty() or not available():
		return
	for f in Eu4Data.folder("events").values():
		for kv in f:
			if (kv[0] != "country_event" and kv[0] != "province_event") or not (kv[1] is Array):
				continue
			var e := {"kind": "country" if kv[0] == "country_event" else "province", "options": []}
			for x in kv[1]:
				var k := str(x[0])
				if k == "option":
					e["options"].append(x[1])
				elif not e.has(k):
					e[k] = x[1]
			var id := str(e.get("id", ""))
			if id == "" or _events.has(id):
				continue
			_events[id] = e
			if str(e.get("is_triggered_only", "no")) != "yes" and e.get("mean_time_to_happen") is Array:
				(_mtth_country if e["kind"] == "country" else _mtth_province).append(id)
				if e["kind"] == "country" and str(e.get("major", "no")) == "yes":
					_mtth_major.append(id)
	for f in Eu4Data.folder("common/on_actions").values():
		for kv in f:
			if not (kv[1] is Array):
				continue
			if not PULSES.has(str(kv[0])):
				if not _actions.has(str(kv[0])):
					_actions[str(kv[0])] = kv[1]          # gatilhos de acontecimentos (on_action)
				continue
			var p := {"events": [], "random": []}
			for x in kv[1]:
				if x[0] == "events" and x[1] is Array:
					for y in x[1]:
						p["events"].append(str(y[0]) if str(y[1]) == "" else str(y[1]))
				elif x[0] == "random_events" and x[1] is Array:
					for y in x[1]:
						p["random"].append([float(str(y[0])), str(y[1])])
			_pulses[kv[0]] = p


func event(id: String) -> Dictionary:
	return _events.get(id, {})


func count() -> int:
	return _events.size()


# ------------------------------------------------------------------ condições
func _true(tree: Variant, tag: String, pid: int, from: String) -> bool:
	if not (tree is Array):
		return true
	var r: Variant = cbs.check_province(tree, pid, tag, from) if pid >= 0 else cbs.check(tree, tag, from)
	return r == true


## O evento pode acontecer agora (trigger, fire_only_once)?
func can_fire(id: String, tag: String, pid := -1, from := "") -> bool:
	var e := event(id)
	if e.is_empty() or (fired_once.has(id) and str(e.get("fire_only_once", "no")) == "yes"):
		return false
	return _true(e.get("trigger"), tag, pid, from)


## MTTH em dias, com os modifiers (factor) cujas condições valem.
func mtth_days(id: String, tag: String, pid := -1) -> float:
	var m: Variant = event(id).get("mean_time_to_happen")
	if not (m is Array):
		return INF
	var days := 0.0
	var mods := []
	for x in m:
		match str(x[0]):
			"days":
				days += float(str(x[1]))
			"months":
				days += float(str(x[1])) * 30.0
			"years":
				days += float(str(x[1])) * 365.0
			"modifier":
				mods.append(x[1])
	for md in mods:
		if not (md is Array):
			continue
		var f := 1.0
		var cond := []
		for y in md:
			if y[0] == "factor":
				f = float(str(y[1]))
			else:
				cond.append(y)
		if _true(cond, tag, pid, ""):
			days *= f
	return maxf(1.0, days)


# ------------------------------------------------------------------ disparo
## Faz o evento acontecer para `tag` (e a província `pid` nos eventos de província).
func fire(id: String, tag: String, pid := -1, from := "") -> void:
	var e := event(id)
	if e.is_empty() or not map.owns_any(tag):
		return
	if str(e.get("fire_only_once", "no")) == "yes":
		fired_once[id] = true
	history[id + "|" + tag] = effects.day
	if e.get("immediate") is Array:
		_run(e["immediate"], tag, pid, from)
	var ev := {"id": id, "tag": tag, "pid": pid, "from": from if from != "" else tag}
	if tag == player and str(e.get("hidden", "no")) != "yes":
		waiting.append(ev)
		if waiting.size() == 1:
			fired.emit(ev)
	elif not e["options"].is_empty():
		_choose(ev, _ai_option(ev))


## Opções que valem (trigger da opção) para o evento.
func options_of(ev: Dictionary) -> Array:
	var out := []
	var e := event(ev["id"])
	for i in e.get("options", []).size():
		var o: Array = e["options"][i]
		var trig: Variant = null
		for x in o:
			if x[0] == "trigger":
				trig = x[1]
		if trig == null or _true(trig, ev["tag"], int(ev["pid"]), ev["from"]):
			out.append(i)
	return out


## Efeitos da opção (sem name, trigger, ai_chance, highlight, goto...).
static func option_effects(o: Array) -> Array:
	var out := []
	for x in o:
		if not str(x[0]) in ["name", "trigger", "ai_chance", "highlight", "goto", "exclusive", "is_dialog"]:
			out.append(x)
	return out


static func option_name(o: Array) -> String:
	for x in o:
		if x[0] == "name":
			return str(x[1])
	return ""


func _ai_option(ev: Dictionary) -> int:
	var opts := options_of(ev)
	if opts.is_empty():
		return -1
	var e := event(ev["id"])
	var weights := []
	var total := 0.0
	for i in opts:
		var w := 1.0
		for x in e["options"][i]:
			if x[0] == "ai_chance" and x[1] is Array:
				w = mtth_like_factor(x[1], ev)
		w = maxf(0.0, w)
		weights.append(w)
		total += w
	if total <= 0.0:
		return int(opts[0])
	var r := _rng.randf() * total
	for j in opts.size():
		r -= float(weights[j])
		if r <= 0.0:
			return int(opts[j])
	return int(opts[-1])


## ai_chance = { factor = X modifier = { factor = Y condições } }.
func mtth_like_factor(block: Array, ev: Dictionary) -> float:
	var w := 0.0
	for x in block:
		if x[0] == "factor":
			w = float(str(x[1]))
	for x in block:
		if x[0] == "modifier" and x[1] is Array:
			var f := 1.0
			var cond := []
			for y in x[1]:
				if y[0] == "factor":
					f = float(str(y[1]))
				elif y[0] == "add":
					f = 1.0
				else:
					cond.append(y)
			if _true(cond, ev["tag"], int(ev["pid"]), ev["from"]):
				w *= f
	return w


## O jogador escolheu a opção `i` do evento que está na janela.
## Roda o evento com a opção já escolhida (o incidente imperial decidido pelo imperador).
func fire_option(id: String, tag: String, opt: int) -> void:
	var e := event(id)
	if e.is_empty() or not map.owns_any(tag):
		return
	if e.get("immediate") is Array:
		_run(e["immediate"], tag, -1, tag)
	_choose({"id": id, "tag": tag, "pid": -1, "from": tag}, opt)


func choose(i: int) -> void:
	if waiting.is_empty():
		return
	var ev: Dictionary = waiting.pop_front()
	_choose(ev, i)
	if not waiting.is_empty():
		fired.emit(waiting[0])


func _choose(ev: Dictionary, i: int) -> void:
	var e := event(ev["id"])
	if i < 0 or i >= e.get("options", []).size():
		return
	_run(option_effects(e["options"][i]), ev["tag"], int(ev["pid"]), ev["from"])
	if e.get("after") is Array:
		_run(e["after"], ev["tag"], int(ev["pid"]), ev["from"])


func _run(tree: Array, tag: String, pid: int, from: String) -> void:
	effects.events = self
	if pid >= 0:
		effects.run_province(tree, pid, tag)
	else:
		effects.run(tree, tag, from)


## Efeito country_event/province_event: manda o evento já (ou depois de `days`).
func send(id: String, tag: String, pid: int, from: String, days: int) -> void:
	if days <= 0:
		if can_fire(id, tag, pid, from) or str(event(id).get("is_triggered_only", "no")) == "yes" and _true(event(id).get("trigger"), tag, pid, from):
			fire(id, tag, pid, from)
	else:
		pending.append({"id": id, "tag": tag, "pid": pid, "from": from, "day": effects.day + days})


# ------------------------------------------------------------------ relógio
## Dia do ano (1–365; antes os meses tinham 30 dias e o pulso marcado em 29–30 de fevereiro nunca vinha).
func _day_of_year() -> int:
	var d := clock.day
	for i in clock.month - 1:
		d += int(GameClock.DAYS_IN_MONTH[i])
	return d


func _on_day() -> void:
	if _events.is_empty() or player == "":
		return
	# atrasados
	var due := []
	for p in pending:
		if int(p["day"]) <= effects.day:
			due.append(p)
	for p in due:
		pending.erase(p)
		send(p["id"], p["tag"], int(p["pid"]), p["from"], 0)
	var d := effects.day
	# MTTH do país do jogador: um terço dos eventos a cada dia do rodízio de 20 dias (cada evento a cada 20)
	# (um evento por vez, pela fila do relógio: não para a tela)
	var slot := d % _offset
	clock.steps([_day_country.bind(slot), _day_provinces.bind(slot), _day_major.bind(slot)])
	# pulsos: o país do jogador no seu dia do ano
	if _day_of_year() == absi(hash(player + "pulse")) % 365 + 1:
		for name in _pulses:
			var every: int = PULSES[name]
			if (clock.year - 1444) % every == absi(hash(name + player)) % every:
				clock.steps([_pulse.bind(name, player)])


## Eventos "major" por MTTH para a IA (APROXIMAÇÃO: a IA não recebe os outros eventos por MTTH, por desempenho; os
## "major" — a Reforma, o Concílio de Trento, as grandes viradas — mudam o mundo todo). Cada país uma vez por ano,
## no seu dia, com a chance do MTTH para 365 dias (o tempo esperado é o mesmo do rodízio de 20 dias — APROXIMAÇÃO);
## os que não têm `tag = X` no alto do gatilho (valem para qualquer país: preços, mercenários...) só a cada
## MAJOR_GENERIC_YEARS, com a chance desse intervalo (desempenho; ~1 s/mês com todos por ano). Candidatos filtrados
## só pelas condições baratas do alto do gatilho (tag, religião, governo...).
const MAJOR_GENERIC_YEARS := 5
func _day_major(_slot: int) -> void:
	if _mtth_major.is_empty():
		return
	var doy := _day_of_year()
	var todo := []
	for t in map.countries:
		if t != player and absi(hash(t + "major")) % 365 + 1 == doy and map.owns_any(t):
			todo.append(t)
	clock.each(todo, func(t):
		if not map.owns_any(t):
			return
		var generic_turn := (clock.year + absi(hash(t))) % MAJOR_GENERIC_YEARS == 0
		for id in _mtth_major:
			var trig: Variant = event(id).get("trigger")
			var tagged := _has_tag(trig)
			if not tagged and not generic_turn:
				continue
			if _cheap_only(trig, t) and can_fire(id, t, -1):
				var chance := 1.0 - pow(0.5, 365.0 * (1 if tagged else MAJOR_GENERIC_YEARS) / mtth_days(id, t, -1))
				if _rng.randf() < chance:
					fire(id, t, -1))


func _has_tag(trig: Variant) -> bool:
	if trig is Array:
		for x in trig:
			if str(x[0]) == "tag" and not (x[1] is Array):
				return true
	return false


## Só as condições baratas (CHEAP) do alto do gatilho; as outras ficam para o can_fire.
func _cheap_only(trig: Variant, tag: String) -> bool:
	if not (trig is Array):
		return true
	for x in trig:
		if str(x[0]) in CHEAP and not (x[1] is Array) and cbs.check([x], tag, "") == false:
			return false
	return true


func _day_country(slot: int) -> void:
	var cc := _candidates(player, "country")
	var todo := []
	for j in range(slot, cc.size(), _offset):
		todo.append(cc[j])
	clock.each(todo, func(id): _try_mtth(id, player, -1))


## Províncias do jogador: cada uma no seu dia do rodízio.
func _day_provinces(slot: int) -> void:
	var pc := _candidates(player, "province")
	var pids := []
	for p in map.provinces_of(player):
		if int(p["id"]) % _offset == slot:
			pids.append(int(p["id"]))
	clock.each(pids, func(pid):
		clock.each(_province_candidates(pid, pc), func(id): _try_mtth(id, player, pid)))


## Monta as listas de eventos possíveis antes de o relógio andar (~0,5 s, ao começar a partida).
func warm_up() -> void:
	if not _events.is_empty() and player != "":
		_candidates(player, "country")
		_candidates(player, "province")


## Eventos MTTH que passam no filtro barato para o país (refeito uma vez por ano). A lista nova do ano é
## montada aos poucos, `REFILTER_DAYS` dias, enquanto a do ano anterior continua valendo (antes todos os
## ~2.700 eventos eram testados no 1º dia do ano: pico de ~550 ms); só a 1ª vez é inteira.
const REFILTER_DAYS := 60


func _candidates(tag: String, kind: String) -> Array:
	var key := tag + "|" + kind
	var all: Array = _mtth_country if kind == "country" else _mtth_province
	var c: Array = _pre.get(key, [])          # [ano, ids, ids_novos, posição]
	if c.size() < 4:                          # vazio ou do formato antigo [ano, ids] (jogo salvo antes)
		var ids0 := []
		for id in all:
			if _cheap_ok(event(id).get("trigger"), tag, kind == "province"):
				ids0.append(id)
		_pre[key] = [clock.year, ids0, [], all.size()]
		return ids0
	if int(c[0]) != clock.year:
		if int(c[3]) >= all.size():           # começa a lista do ano novo
			c[2] = []
			c[3] = 0
		var step := maxi(1, ceili(float(all.size()) / REFILTER_DAYS))
		var end := mini(all.size(), int(c[3]) + step)
		for i in range(int(c[3]), end):
			if _cheap_ok(event(all[i]).get("trigger"), tag, kind == "province"):
				(c[2] as Array).append(all[i])
		c[3] = end
		if end >= all.size():                 # pronta: passa a valer
			c[0] = clock.year
			c[1] = c[2]
			c[2] = []
	return c[1]


func _province_candidates(pid: int, base: Array) -> Array:
	var c: Array = _pcand.get(pid, [])
	if not c.is_empty() and int(c[0]) == clock.year and int(c[2]) == base.size():
		return c[1]
	var ids := []
	for id in base:
		var trig: Variant = event(id).get("trigger")
		var ok := true
		for x in (trig if trig is Array else []):
			if str(x[0]) != "owner" and not _item_ok(x, player, pid):
				ok = false
				break
		if ok:
			ids.append(id)
	_pcand[pid] = [clock.year, ids, base.size()]
	return ids


## Filtro anual de um trigger: falso se uma condição barata (CHEAP) do alto é falsa, ou se uma condição
## simples do alto dá nulo (desconhecida para o avaliador: o AND nunca dá verdadeiro).
func _cheap_ok(trig: Variant, tag: String, province: bool) -> bool:
	if not (trig is Array):
		return true
	for x in trig:
		var k := str(x[0])
		if province and k == "owner" and x[1] is Array:
			for y in x[1]:
				if not _item_ok(y, tag, -1):
					return false
		elif not province and not _item_ok(x, tag, -1):
			return false
	return true


func _item_ok(x: Array, tag: String, pid: int) -> bool:
	var k := str(x[0])
	if x[1] is Array and not (k in ["NOT", "OR", "AND"]):
		return true                   # escopos (any_owned_province...): caros, ficam para a hora
	var r: Variant = cbs.check_province([x], pid, tag, "") if pid >= 0 else cbs.check([x], tag, "")
	if r == null:
		return false
	return r != false or not (k in CHEAP or k in CHEAP_PROVINCE)


func _try_mtth(id: String, tag: String, pid: int) -> void:
	if not can_fire(id, tag, pid):
		return
	var chance := 1.0 - pow(0.5, float(_offset) / mtth_days(id, tag, pid))
	if _rng.randf() < chance:
		fire(id, tag, pid)


## Gatilho de acontecimento do common/on_actions (on_startup, on_new_monarch, on_monarch_death, on_new_heir,
## on_new_consort, on_regent, on_extended_regency, on_siege_won_country...), como os pulsos: `events` = todos
## os que valem, `random_events` = um sorteado pelos pesos; o resto do bloco (if, efeitos prontos
## "x_effect = yes", country_event...) roda pelo `Eu4Effects`. ROOT = `tag` (país) ou `pid` (gatilhos de
## província), FROM = `from`. Vale para a IA também (o EU4 manda estes eventos a todos os países).
func on_action(name: String, tag: String, pid := -1, from := "") -> void:
	var tree: Variant = _actions.get(name)
	if not (tree is Array) or tag == "" or not map.owns_any(tag):
		return
	var rest := []
	for x in tree:
		match str(x[0]):
			"events":
				for y in (x[1] if x[1] is Array else []):
					var id := str(y[0]) if str(y[1]) == "" else str(y[1])
					var ep := _event_pid(id, pid)
					if ep != -2 and can_fire(id, tag, ep, from):
						fire(id, tag, ep, from)
			"random_events":
				var cand := []
				var total := 0.0
				for y in (x[1] if x[1] is Array else []):
					var id := str(y[1])
					var ep := _event_pid(id, pid)
					if id == "0" or (ep != -2 and can_fire(id, tag, ep, from)):
						cand.append([float(str(y[0])), id, ep])
						total += float(str(y[0]))
				var r := _rng.randf() * total
				for c in cand:
					r -= float(c[0])
					if r <= 0.0:
						if c[1] != "0":
							fire(c[1], tag, int(c[2]), from)
						break
			_:
				rest.append(x)
	if not rest.is_empty() and effects:
		if pid >= 0:
			effects.run_province(rest, pid, tag)
		else:
			effects.run(rest, tag, from)


## Província com que o evento `id` roda num gatilho: −1 nos de país, `pid` nos de província; −2 = não dá
## (evento de província num gatilho de país).
func _event_pid(id: String, pid: int) -> int:
	if str(event(id).get("kind", "country")) != "province":
		return -1
	return pid if pid >= 0 else -2


func _pulse(name: String, tag: String) -> void:
	var p: Dictionary = _pulses[name]
	for id in p["events"]:
		if can_fire(id, tag):
			fire(id, tag)
	var cand := []
	var total := 0.0
	for x in p["random"]:
		var id: String = x[1]
		if id == "0" or can_fire(id, tag):
			cand.append(x)
			total += float(x[0])
	if total <= 0.0:
		return
	var r := _rng.randf() * total
	for x in cand:
		r -= float(x[0])
		if r <= 0.0:
			if x[1] != "0":
				fire(x[1], tag)
			return
