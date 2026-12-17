class_name War
extends RefCounted
## Guerras durante o jogo (as de 1444 em history/wars ficam na `Diplomacy`, só leitura):
##  - `declare(atacante, alvo)`: o alvo e os aliados dele (e o suserano/súditos) defendem; os aliados
##    do atacante que não são aliados do alvo entram do lado dele (no EU4 eles podem recusar).
##    Guerra de coalizão (`declare(..., membros)`): atacam só os membros da coalizão e os súditos
##    deles; ao fim, todos ficam com trégua com o alvo.
##  - Ocupação: `controller[pid]` = quem controla a província (só as ocupadas; senão o dono).
##  - Placar (`score`, −100 a +100 para os atacantes): províncias ocupadas (desenvolvimento ocupado
##    ÷ desenvolvimento total do lado inimigo × 100) + batalhas (até WARSCORE_MAX_FROM_BATTLES = 40).
##  - `white_peace(id)`: paz branca, tudo volta como era (ocupações desfeitas, exércitos em terra
##    inimiga voltam para a capital). A IA aceita se não está ganhando (placar dela ≤ 10).

signal changed

var liberty: Liberty                 # main.gd define (apoio à independência)
var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var wars := {}                    # id -> {id, name, attackers, defenders, start, battle_score}
var controller := {}              # pid -> tag que ocupa
var truces := {}                  # "A|B" (ordenado) -> data AAAAMMDD em que a trégua acaba
var rebel_wars := {}              # dono -> true: há rebeldes (tag REBELS) levantados contra ele
const REBELS := "REB"             # tag dos exércitos rebeldes (no EU4 "REB")
var army: Army                    # main.gd define (paz: exércitos voltam para casa)
var trust: Trust                  # main.gd define (confiança: chamados atendidos e declarar guerra)
var favors: Favors                # main.gd define (chamado às armas: aceitar, gastar favores, recusar)
var access: Access                # main.gd define (avisos: quem avisou o atacante defende o vizinho)
var econ_diplo: EconDiplo         # main.gd define (transferência de poder comercial impede a guerra)
var last_refused: Array = []      # [[quem chamou, aliado, é garantia]] que recusaram a defesa no último `sides`
var _next := 1
var _start_unix := 0               # data de início do jogo (DAYS_TO_DECLARE_WAR conta a partir dela)
var _rules := {}


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	_start_unix = _today_unix()
	power = pw
	diplomacy = d
	_rules = map.trade_rules
	clock.month_passed.connect(_on_month)


# ------------------------------------------------------------------ objetivo da guerra
## Placar do objetivo (wiki do EU4, Casus belli#War goals; NMilitary): o lado que cumpre o objetivo ganha
## DEFAULT_WARGOAL_TICKINGWARSCORE_BONUS (0,4) por mês, até WARGOAL_MAX_BONUS (25). Tomar/defender província ou
## capital: quem a controla (um terceiro, como rebeldes: ninguém); superioridade: quem tem ao menos
## SUPERIORITY_WARGOAL_WARSCORE_THRESHOLD (10) de placar em batalhas; bloquear portos: na proporção dos portos
## bloqueados. Sem casus belli não há objetivo. `w["ticking"]` é dos atacantes (negativo = dos defensores).
var cbs: CasusBelli                  # main.gd define
var navy: Navy                       # main.gd define
var mind: AIMind                     # main.gd define (aliados defensivos não entram em ataques)
var defender: DefenderOfFaith        # main.gd define (o Defensor da Fé defende os da sua religião)
var hre: HRE                         # main.gd define (o imperador defende os príncipes)
var cb_for_sides := ""               # casus belli da guerra que `sides` está montando (o imperador entra sem cb)


func _on_month() -> void:
	for w in wars.values():
		var r := goal_rate(w)
		if r != 0.0:
			var mx := float(Eu4Data.define("NMilitary", "WARGOAL_MAX_BONUS", 25))
			w["ticking"] = clampf(float(w.get("ticking", 0.0)) + r, -mx, mx)


## Quanto o placar do objetivo muda por mês (positivo = a favor dos atacantes).
func goal_rate(w: Dictionary) -> float:
	var gid := str(w.get("war_goal", ""))
	if gid == "" or cbs == null or not cbs.goals.has(gid) or w["attackers"].is_empty() or w["defenders"].is_empty():
		return 0.0
	var rate := float(Eu4Data.define("NMilitary", "DEFAULT_WARGOAL_TICKINGWARSCORE_BONUS", 0.4))
	match str(cbs.goals[gid].get("type", "")):
		"superiority":
			var b := _battle_points(w)
			var need := float(Eu4Data.define("NMilitary", "SUPERIORITY_WARGOAL_WARSCORE_THRESHOLD", 10))
			return rate if b >= need else (-rate if b <= -need else 0.0)
		"blockade_ports":
			if navy == null:
				return 0.0
			return rate * (navy.blockade_share(w["defenders"][0]) - navy.blockade_share(w["attackers"][0]))
		_:
			var pid := int(w.get("goal_pid", -1))
			if pid < 0:
				return 0.0
			var c := controller_of(pid)
			return rate if c in w["attackers"] else (-rate if c in w["defenders"] else 0.0)


## Província do objetivo, escolhida ao declarar: a capital do defensor (take_capital), a do atacante
## (defend_capital) ou a de maior desenvolvimento do alvo entre as allowed_provinces do objetivo
## (take_province...; APROXIMAÇÃO: no EU4 o jogador escolhe). −1 se o objetivo não é uma província.
func _goal_province(a: String, b: String, goal: String) -> int:
	if goal == "" or cbs == null or not cbs.goals.has(goal):
		return -1
	match str(cbs.goals[goal].get("type", "")):
		"superiority", "blockade_ports", "defend_country":
			return -1
		"take_capital":
			return int(map.countries[b].get("capital", -1))
		"defend_capital":
			return int(map.countries[a].get("capital", -1))
	var allowed: Variant = Estates.tget(cbs.goals[goal].get("attacker", []), "allowed_provinces")
	var best := -1
	for p in map.provinces_of(b):
		var pid := int(p["id"])
		if allowed is Array and cbs.check_province(allowed, pid, a, b) != true:
			continue
		if best < 0 or float(p["development"]) > float(map.provinces[best]["development"]):
			best = pid
	if best < 0:                          # o motivo é de um súdito: a província que ele reivindica
		var hs: Dictionary = cbs.holders(a)
		for p in map.provinces_of(b):
			for t in p.get("claims", []) + p.get("cores", []):
				if t != b and hs.has(t) and (best < 0 or float(p["development"]) > float(map.provinces[best]["development"])):
					best = int(p["id"])
	return best


func _battle_points(w: Dictionary) -> float:
	var cap := float(_rules.get("warscore_max_from_battles", 40))
	return clampf(float(w["battle_score"]), -cap, cap)


## Dica do placar visto por `tag`: ocupação, batalhas e objetivo da guerra.
func score_text(w: Dictionary, tag: String) -> String:
	var f := 1.0 if tag in w["attackers"] else -1.0
	var occ := (_occupation(w["defenders"], w["attackers"]) - _occupation(w["attackers"], w["defenders"])) * f
	var t := Loc.s("Ocupação: %+d%%", "Occupation: %+d%%") % roundi(occ)
	t += "\n" + Loc.s("Batalhas: %+d%%", "Battles: %+d%%") % roundi(_battle_points(w) * f)
	if str(w.get("war_goal", "")) == "":
		return t + "\n" + Loc.s("Sem casus belli, não há objetivo de guerra", "No casus belli, no war goal")
	t += "\n" + Loc.s("Objetivo da guerra: %s (%s por mês)", "War goal: %s (%s per month)") % [
			("%+.1f%%" % (float(w.get("ticking", 0.0)) * f)).replace(".", Loc.dec), ("%+.1f" % (goal_rate(w) * f)).replace(".", Loc.dec)]
	if int(w.get("goal_pid", -1)) >= 0:
		t += "\n" + Loc.s("Controlar %s", "Control %s") % map.provinces[int(w["goal_pid"])]["name"]
	return t


func controller_of(pid: int) -> String:
	return str(controller.get(pid, map.provinces[pid]["owner"]))


func wars_of(tag: String) -> Array:
	var out := []
	for w in wars.values():
		if tag in w["attackers"] or tag in w["defenders"]:
			out.append(w)
	return out


## Quem é inimigo de quem, pronto (desempenho: a IA, as frotas e os combates perguntam milhares de vezes por dia):
## tag -> {inimigo: id da primeira guerra entre os dois}. Refeito quando uma guerra começa, acaba ou alguém sai dela.
var _foes := {}
var _foes_ok := false


func _foe_table() -> Dictionary:
	if not _foes_ok:
		_foes_ok = true
		_foes.clear()
		for id in wars:
			var w: Dictionary = wars[id]
			for a in w["attackers"]:
				var da: Dictionary = _foes.get_or_add(a, {})
				for d in w["defenders"]:
					if not da.has(d):
						da[d] = id
					var dd: Dictionary = _foes.get_or_add(d, {})
					if not dd.has(a):
						dd[a] = id
	return _foes


func at_war(tag: String) -> bool:
	return _foe_table().has(tag)


## Países em alguma guerra (tag -> true): só os exércitos deles podem lutar ou cercar.
func tags_at_war() -> Dictionary:
	var out := {}
	for t in rebel_wars:              # rebeldes: inimigos sem ser guerra (cercos e batalhas valem)
		out[t] = true
		out[REBELS] = true
	for t in _foe_table():
		out[t] = true
	return out


## `a` e `b` estão em lados opostos de alguma guerra?
func hostile(a: String, b: String) -> bool:
	if a == b or a == "" or b == "":
		return false
	if a == REBELS:
		return rebel_wars.has(b)
	if b == REBELS:
		return rebel_wars.has(a)
	var t := _foe_table()
	return t.has(a) and t[a].has(b)


func enemies_of(tag: String) -> Array:
	var out := []
	if tag == REBELS:
		return rebel_wars.keys()
	if rebel_wars.has(tag):
		out.append(REBELS)
	out.append_array(_foe_table().get(tag, {}).keys())
	return out


## Guerra em que `a` e `b` se enfrentam (vazio se nenhuma).
func war_between(a: String, b: String) -> Dictionary:
	var t := _foe_table()
	return wars.get(t[a][b], {}) if t.has(a) and t[a].has(b) else {}


## "" se `a` pode declarar guerra a `b`, senão o motivo.
func why_not_declare(a: String, b: String) -> String:
	if a == b or not map.countries.has(b):
		return "?"
	# DAYS_TO_DECLARE_WAR (30) dias depois do início antes de qualquer guerra (CANNOT_DECLARE_WAR_FIRST_MONTH)
	var wait := int(Eu4Data.define("NDiplomacy", "DAYS_TO_DECLARE_WAR", 30))
	if _start_unix != 0 and _today_unix() - _start_unix < wait * 86400:
		var d := Time.get_datetime_dict_from_unix_time(_start_unix + wait * 86400)
		var ds := Loc.date(int(d["year"]), int(d["month"]), int(d["day"]))
		return Loc.rich("CANNOT_DECLARE_WAR_FIRST_MONTH", {"DATE": ds}, "Só dá para declarar guerra a partir de $DATE|Y$.")
	if map.provinces_of(b).is_empty():
		return Loc.s("Não tem províncias", "Has no provinces")
	if hostile(a, b):
		return Loc.s("Já estão em guerra", "Already at war")
	if econ_diplo and (econ_diplo.transfers.has(a + ">" + b) or econ_diplo.transfers.has(b + ">" + a)):
		return Loc.s("Há transferência de poder comercial entre os dois", "There is a trade power transfer between them")
	if has_truce(a, b):
		var t := int(truces[_tkey(a, b)])
		return Loc.s("Trégua até %s", "Truce until %s") % Loc.date(t / 10000, (t / 100) % 100, t % 100)
	if b in diplomacy.allies(a):
		return Loc.s("São aliados (rompa a aliança antes)", "Allied (break the alliance first)")
	if diplomacy.top_overlord(a) == diplomacy.top_overlord(b) and not is_independence(a, b):
		return Loc.s("Mesmo suserano ou súdito", "Same overlord or subject")
	if b in diplomacy.guarantees(a):
		return Loc.s("Você garante a independência dele", "You guarantee their independence")
	if hre and hre.why_not_war(a, b) != "":
		return hre.why_not_war(a, b)
	return ""


func _today_unix() -> int:
	return Time.get_unix_time_from_datetime_dict({"year": clock.year, "month": clock.month, "day": clock.day,
			"hour": 0, "minute": 0, "second": 0})


## `a` é súdito direto de `b` num tipo que pode lutar pela independência (can_fight_independence_war)?
func is_independence(a: String, b: String) -> bool:
	var ov: Array = diplomacy.overlord(a)
	return not ov.is_empty() and ov[0] == b and diplomacy.subject_type(str(ov[1])).get("can_fight_independence_war", false) == true


## Bloco de um país: ele, o suserano no topo e todos os súditos desse suserano (só sobe/desce por
## tipos de súdito que entram nas guerras do suserano — `joins_overlords_wars` do EU4).
func _bloc(tag: String) -> Array:
	var top := tag
	var guard := 0
	while guard < 10:
		var ov := diplomacy.overlord(top)
		if ov.is_empty() or diplomacy.subject_type(ov[1]).get("joins_overlords_wars", true) == false:
			break
		top = ov[0]
		guard += 1
	var out := [top]
	var i := 0
	while i < out.size():
		for s in diplomacy.subjects(out[i]):
			# tipos de súdito que não entram nas guerras do suserano (tributários...) ficam de fora
			if not (s[0] in out) and diplomacy.subject_type(s[1]).get("joins_overlords_wars", true) != false:
				out.append(s[0])
		i += 1
	if not (tag in out):
		out.append(tag)
	return out


## Declara guerra de `a` a `b` com o casus belli `cb` ("" = sem motivo). Com `coalition` (membros da
## coalizão contra `b`), atacam só eles e os súditos deles (guerra de coalizão).
func declare(a: String, b: String, cb := "", goal := "", coalition: Array = [], called: Variant = null) -> Dictionary:
	if why_not_declare(a, b) != "":
		return {}
	cb_for_sides = cb
	var s := sides(a, b, coalition, called)
	cb_for_sides = ""
	var refused := last_refused.duplicate()
	var attackers: Array = s[0]
	var defenders: Array = s[1]
	var w := {"id": _next, "name": Loc.s("Guerra %s–%s", "%s–%s War") % [map.countries[a]["name"], map.countries[b]["name"]],
			"attackers": attackers, "defenders": defenders, "start": [clock.year, clock.month, clock.day],
			"battle_score": 0.0, "cb": cb, "war_goal": goal, "coalition": not coalition.is_empty(),
			"ticking": 0.0, "goal_pid": _goal_province(a, b, goal)}
	if not coalition.is_empty():
		w["name"] = Loc.s("Coalizão contra %s", "Coalition against %s") % map.countries[b]["name"]
	wars[_next] = w
	_foes_ok = false
	_next += 1
	if favors:
		for r in refused:                        # recusaram a defesa: prestígio, aliança, opinião e confiança
			if r[2]:
				favors.prestige.add(r[1], float(Eu4Data.define("NCountry", "CALL_ALLY_DECLINE_PRESTIGE_PENALTY", -25.0))) if favors.prestige else null
			else:
				favors.decline(r[0], r[1])
		for al in diplomacy.allies(a):           # aliado que entrou na guerra ofensiva: gasta os favores
			if al in attackers and coalition.is_empty():
				favors.joined_offensive(a, al)
	if trust:
		# confiança (wiki Diplomatic feedback#Trust): atender um chamado às armas +10 com quem chamou; ir à guerra −5 com o inimigo
		for al in diplomacy.allies(a):
			if al in attackers:
				trust.honored_call(a, al)
		for al in diplomacy.allies(b):
			if al in defenders:
				trust.honored_call(b, al)
		for d in defenders:
			trust.add(d, a, -5.0)
	if hre:
		hre.on_war_declared(w, a, b, cb)
	if defender:
		defender.on_war_declared(w, a, b)
		if cb == "cb_religious_league":
			hre.on_league_war(w, a, b)
	changed.emit()
	return w


## `tag` (com o bloco dele) entra numa guerra que já existe, do lado atacante ou defensor.
func join_war(id: int, tag: String, attacking: bool) -> void:
	var w: Dictionary = wars.get(id, {})
	if w.is_empty():
		return
	var side: Array = w["attackers"] if attacking else w["defenders"]
	var other: Array = w["defenders"] if attacking else w["attackers"]
	for x in _bloc(tag):
		if not (x in side) and not (x in other):
			side.append(x)
	_foes_ok = false
	changed.emit()


## Lados de uma guerra de `a` contra `b`: [atacantes, defensores]. `called` = aliados de `a` chamados
## (null = todos, como antes; a janela Declarar guerra do EU4 deixa escolher). Na guerra de
## independência o súdito sai do bloco do suserano e luta só com os próprios súditos e aliados.
func sides(a: String, b: String, coalition: Array = [], called: Variant = null) -> Array:
	var indep := is_independence(a, b)
	var own := [a]
	if indep:
		for sub in diplomacy.subjects(a):
			own.append(sub[0])
	var defenders := _bloc(b)
	last_refused = []
	if indep:
		for t in own:
			defenders.erase(t)
	for t in defenders.duplicate():
		var gs := diplomacy.guarantors(t)
		for al in diplomacy.allies(t) + gs:
			if not (al in defenders) and al != a and not (al in _bloc(a)):
				# chamado defensivo (wiki Alliance#Calling the AI into wars): a IA pode recusar
				if favors and not favors.accepts_call(t, al, a, false):
					last_refused.append([t, al, al in gs and not (al in diplomacy.allies(t))])
					continue
				for x in _bloc(al):
					if not (x in defenders):
						defenders.append(x)
	# aviso (WARDEC_COBELLI_FOR_WARNINGS): quem avisou o atacante e é vizinho do alvo defende; recusar só custa confiança
	if access and not indep:
		for wn in access.warners(a, b):
			if wn in defenders or wn in _bloc(a):
				continue
			if favors and not favors.accepts_call(b, wn, a, false):
				if trust:
					trust.add(b, wn, -float(Eu4Data.define("NDiplomacy", "DISHONOR_CALL_TRUST_CALLER", 20)))
				continue
			for x in _bloc(wn):
				if not (x in defenders):
					defenders.append(x)
	# o imperador defende o príncipe (WARDEC_COBELLI_FOR_HOLY_ROMAN_EMPEROR; a IA decide aqui, o jogador depois)
	# o Defensor da Fé defende o alvo principal da sua religião atacado por infiéis (WARDEC_COBELLI_FOR_DEFENDER_OF_THE_FAITH)
	if defender and not indep:
		var dh: String = defender.called(a, b)
		if dh != "" and defender.accepts(dh, a) and not (dh in _bloc(a)):
			for x in _bloc(dh):
				if not (x in defenders) and not (x in _bloc(a)):
					defenders.append(x)
	if hre and hre.emperor_called(a, b, cb_for_sides) and hre.emperor_accepts(a):
		for x in _bloc(map.emperor):
			if not (x in defenders) and not (x in _bloc(a)):
				defenders.append(x)
	var attackers := []
	for t in (own if indep else _bloc(a)):
		if not (t in defenders):
			attackers.append(t)
	if indep and liberty:                    # quem apoia a independência entra do lado do súdito
		for sp in liberty.supporters(a):
			for x in _bloc(sp):
				if not (x in defenders) and not (x in attackers):
					attackers.append(x)
	for m in coalition:
		for x in _bloc(m):
			if not (x in defenders) and not (x in attackers):
				attackers.append(x)
	for al in (diplomacy.allies(a) if coalition.is_empty() else []):
		if al in defenders or al in attackers:
			continue
		if called is Array and not (al in called):
			continue
		if favors:
			if not favors.accepts_call(a, al, b, true):
				continue                  # razões negativas ou sem os favores (wiki Alliance#Calling the AI into wars)
		elif called == null and mind and not mind.joins_offensive(al, a):
			continue                      # aliado só para a defesa
		var ok := true
		for d in defenders:              # aliado dos dois lados fica de fora
			if d in diplomacy.allies(al):
				ok = false
		if ok:
			for x in _bloc(al):
				if not (x in defenders) and not (x in attackers):
					attackers.append(x)
	return [attackers, defenders]


## Placar dos atacantes (−100 a +100).
func score(w: Dictionary) -> float:
	var occ := _occupation(w["defenders"], w["attackers"]) - _occupation(w["attackers"], w["defenders"])
	return clampf(occ + _battle_points(w) + float(w.get("ticking", 0.0)), -100.0, 100.0)


## % do desenvolvimento de `victims` ocupado por `occupiers`.
func _occupation(victims: Array, occupiers: Array) -> float:
	var total := 0.0
	var occ := 0.0
	for p in map.provinces:
		if p["sea"] or not (p["owner"] in victims):
			continue
		var d := float(p["development"])
		total += d
		if controller.get(int(p["id"]), "") in occupiers:
			occ += d
	return occ / total * 100.0 if total > 0.0 else 0.0


## Placar visto pelo lado de `tag` (positivo = ganhando).
func score_for(w: Dictionary, tag: String) -> float:
	return score(w) if tag in w["attackers"] else -score(w)


## Vitória numa batalha: soma ao placar (perdas do inimigo em milhares ÷ 2, como aproximação).
func add_battle(winner: String, loser: String, enemy_losses_k: float) -> void:
	var w := war_between(winner, loser)
	if w.is_empty():
		return
	add_part(w, winner, enemy_losses_k)
	var pts := maxf(1.0, enemy_losses_k / 2.0)
	w["battle_score"] = float(w["battle_score"]) + (pts if winner in w["attackers"] else -pts)


## Contribuição de `tag` na guerra (favores do fim da guerra): baixas inflingidas (milhares) e desenvolvimento ocupado.
func add_part(w: Dictionary, tag: String, v: float) -> void:
	if w.is_empty():
		return
	if not w.has("part"):
		w["part"] = {}
	w["part"][tag] = float(w["part"].get(tag, 0.0)) + v


## A IA do outro lado aceitaria a paz branca? (se ela não está ganhando)
func accepts_white_peace(w: Dictionary, asker: String) -> bool:
	var other: String = w["defenders"][0] if asker in w["attackers"] else w["attackers"][0]
	return other == power.player or score_for(w, other) <= 10.0


func white_peace(id: int) -> void:
	var w: Dictionary = wars.get(id, {})
	if w.is_empty():
		return
	if not w["attackers"].is_empty() and not w["defenders"].is_empty():
		add_truce(w["attackers"][0], w["defenders"][0], float(map.diplomacy_data.get("defines", {}).get("TRUCE_YEARS", 5)))
	end_war(id)


## Acaba a guerra: desfaz as ocupações entre os lados e manda para casa quem ficou em terra proibida.
func end_war(id: int) -> void:
	var w: Dictionary = wars.get(id, {})
	if w.is_empty():
		return
	var final_score := score(w)
	wars.erase(id)
	if favors:
		favors.on_war_ended(w)
	if hre:
		hre.on_war_ended(id, final_score)
	_foes_ok = false
	if w.get("coalition", false) and not w["defenders"].is_empty():
		# guerra de coalizão: trégua de todos os membros com o alvo (saem da coalizão)
		for t in w["attackers"]:
			add_truce(t, w["defenders"][0], float(map.diplomacy_data.get("defines", {}).get("TRUCE_YEARS", 5)))
	_clear_occupation(w["attackers"], w["defenders"])
	if army:
		army.send_home_after_peace()
	changed.emit()


## Paz separada: `tags` saem da guerra (ocupações entre eles e o outro lado desfeitas); se um lado
## fica vazio, a guerra acaba.
func leave_war(id: int, tags: Array) -> void:
	var w: Dictionary = wars.get(id, {})
	if w.is_empty():
		return
	for side in ["attackers", "defenders"]:
		var other: Array = w["defenders"] if side == "attackers" else w["attackers"]
		var gone: Array = w[side].filter(func(t): return t in tags)
		if not gone.is_empty():
			_clear_occupation(gone, other)
			w[side] = w[side].filter(func(t): return not (t in tags))
			_foes_ok = false
	if w["attackers"].is_empty() or w["defenders"].is_empty():
		end_war(id)
		return
	if army:
		army.send_home_after_peace()
	changed.emit()


func _clear_occupation(a: Array, b: Array) -> void:
	for pid in controller.keys():
		var o: String = map.provinces[pid]["owner"]
		var c: String = controller[pid]
		if (o in a and c in b) or (o in b and c in a):
			controller.erase(pid)


# ------------------------------------------------------------------ trégua
static func _tkey(a: String, b: String) -> String:
	return a + "|" + b if a < b else b + "|" + a


func today() -> int:
	return clock.year * 10000 + clock.month * 100 + clock.day


## Trégua de `years` anos (com fração em meses) entre `a` e `b`.
func add_truce(a: String, b: String, years: float) -> void:
	var months := roundi(years * 12.0)
	var y := clock.year + (clock.month - 1 + months) / 12
	var m := (clock.month - 1 + months) % 12 + 1
	truces[_tkey(a, b)] = maxi(int(truces.get(_tkey(a, b), 0)), y * 10000 + m * 100 + clock.day)


## Tratados anulados na paz (PEACE_ANNUL): sem aliança, garantia nem acesso militar entre os dois até a
## data (ANNUL_TREATIES_YEARS, 10 anos; textos ANNUL_TREATIES_CANT_*).
var annulled := {}                 # "A|B" -> AAAAMMDD


func add_annul(a: String, b: String, years: float) -> void:
	var months := roundi(years * 12.0)
	var y := clock.year + (clock.month - 1 + months) / 12
	var m := (clock.month - 1 + months) % 12 + 1
	annulled[_tkey(a, b)] = maxi(int(annulled.get(_tkey(a, b), 0)), y * 10000 + m * 100 + clock.day)


## Data (AAAAMMDD) até quando valem os tratados anulados entre os dois; 0 = nenhum.
func annul_until(a: String, b: String) -> int:
	var d := int(annulled.get(_tkey(a, b), 0))
	return d if d > today() else 0


func has_truce(a: String, b: String) -> bool:
	return int(truces.get(_tkey(a, b), 0)) > today()


func months_since_start(w: Dictionary) -> int:
	var s: Array = w.get("start", [clock.year, clock.month, clock.day])
	return (clock.year - int(s[0])) * 12 + clock.month - int(s[1])
