class_name Autonomy
extends RefCounted
## Autonomia local das províncias (0–100%), pelas regras do EU4 (wiki, Local autonomy):
##  - Autonomia escondida (`hidden`): a real, que continua mudando por baixo do mínimo da província (`minimum`: território
##    90%, estado com núcleo territorial 50%, corrupção nas de núcleo pleno...). `p["local_autonomy"]` é a que vale (a
##    maior das duas) e `p["hidden_autonomy"]` só existe quando difere.
##  - Valor em `p["local_autonomy"]` (1444: add/set_local_autonomy do history/provinces). Nunca abaixo
##    do mínimo do país (`min_autonomy`: modificador estático `corruption` × corrupção...) e na capital
##    até CAPITAL_MAX_AUTONOMY (0, NEconomy).
##  - Por mês += global_autonomy do país (modificador estático `peace` −0,1 fora de guerra,
##    `bankruptcy` +0,05...) + local_autonomy dos modificadores da província.
##  - Efeitos (`local_autonomy_multiplicative` de common/static_modifiers): impostos, produção, efetivo
##    e limite de força × (1 − autonomia), poder comercial −0,5 × autonomia (`Economy`, `Manpower`,
##    `Trade`, `Army.force_limit`).
##  - Conquista (`MapView.owner_changed`): AUTONOMY_AT_CONQUEST_CORE (0) com núcleo do novo dono,
##    AUTONOMY_AT_CONQUEST_CLAIM (40) com reivindicação, senão AUTONOMY_AT_CONQUEST (50); nunca baixa uma maior.
##  - Aumentar: + INCREASE_AUTONOMY_STEP (25), até 100, se está abaixo de INCREASE_AUTONOMY_MAX (91); diminuir:
##    DECREASE_AUTONOMY_STEP (−25), só com pelo menos DECREASE_AUTONOMY_MIN (10); depois, a mesma
##    província só muda de novo em AUTONOMY_CHANGE_DURATION (10950) dias. Os modificadores
##    autonomy_increased/decreased só mexem na agitação, que ainda não existe.

signal changed(pid: int)

var map: MapView
var clock: GameClock
var power: MonarchPower
var war: War
var states: States                    # main.gd define (mínimo de territórios e núcleos territoriais)
var _cmin := {}                       # tag -> [min_autonomy, min_autonomy_in_territories] (cache do mês)
var version := 0                      # sobe a cada mudança (a Economy refaz as contas)
var _locked := {}                     # pid -> dia (unix) em que pode mudar de novo
var _up := {}                         # pid -> true se a última mudança aumentou
var _peace := -0.1                    # global_autonomy do modificador estático peace


func setup(m: MapView, c: GameClock, pw: MonarchPower, w: War) -> void:
	map = m
	clock = c
	power = pw
	war = w
	_peace = float(WarExhaustion._nums(Eu4Data.merged("common/static_modifiers").get("peace", [])).get(
			"global_autonomy", -0.1))
	map.owner_changed.connect(_on_owner_changed)
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float) -> float:
	return float(Eu4Data.define("NEconomy", k, def))


## Autonomia da província (0–100).
func of(pid: int) -> float:
	return clampf(float(map.provinces[pid].get("local_autonomy", 0.0)), 0.0, 100.0)


## Fração (0–1) para os efeitos.
func frac(p: Dictionary) -> float:
	return clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)


## A autonomia real, por baixo do mínimo.
func hidden(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	return clampf(float(p.get("hidden_autonomy", p.get("local_autonomy", 0.0))), 0.0, 100.0)


## Piso da autonomia da província: em território ou com núcleo territorial, o mínimo deles + min_autonomy_in_territories do
## dono; num estado com núcleo pleno, o min_autonomy do dono (corrupção, privilégios); + min_local_autonomy da província.
func minimum(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	if o == "" or power == null:
		return 0.0
	if not _cmin.has(o):
		_cmin[o] = [power.modifier(o, "min_autonomy"), power.modifier(o, "min_autonomy_in_territories")]
	var local := states.min_autonomy(pid) if states else 0.0
	var v := local + float(_cmin[o][1]) if local > 0.0 else float(_cmin[o][0])
	return clampf(v + map.building_mod(p, "min_local_autonomy"), 0.0, 100.0)


## Teto (capital: CAPITAL_MAX_AUTONOMY).
func maximum(pid: int) -> float:
	var o: String = map.provinces[pid].get("owner", "")
	if o != "" and int(map.countries.get(o, {}).get("capital", -1)) == pid:
		return _d("CAPITAL_MAX_AUTONOMY", 0.0)
	return 100.0


## Põe a autonomia real em `v`; a que vale é a maior entre ela e o mínimo (a capital fica no teto dela).
func _put(pid: int, v: float) -> void:
	var p: Dictionary = map.provinces[pid]
	var mx := maximum(pid)
	var hid := clampf(minf(v, mx), 0.0, 100.0)
	var nv := minf(maxf(hid, minimum(pid)), mx)
	if absf(nv - hid) > 0.0001:
		p["hidden_autonomy"] = hid
	else:
		p.erase("hidden_autonomy")
	if absf(nv - float(p.get("local_autonomy", 0.0))) < 0.0001:
		return
	p["local_autonomy"] = nv
	version += 1
	var o: String = p.get("owner", "")
	if power and o != "":
		power.invalidate(o)
	if o == (power.player if power else ""):
		changed.emit(pid)


## O mínimo mudou (estado, núcleo): refaz a que vale.
func reapply(pid: int) -> void:
	_cmin.erase(map.provinces[pid].get("owner", ""))
	_put(pid, hidden(pid))


## Mudança mensal da província (global_autonomy do dono + local_autonomy da província).
func monthly(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	if o == "":
		return 0.0
	var v := power.modifier(o, "global_autonomy") + map.building_mod(p, "local_autonomy")
	if war == null or not war.at_war(o):
		v += _peace
	return v


func _on_month() -> void:
	_cmin.clear()
	for p in map.provinces:
		if p["sea"] or p.get("owner", "") == "":
			continue
		var pid := int(p["id"])
		var h := hidden(pid)
		if h <= 0.0 and absf(float(p.get("local_autonomy", 0.0)) - minimum(pid)) < 0.0001:
			continue                 # o comum: nada a fazer (só sobe por efeitos/conquista)
		_put(pid, h + monthly(pid))


func _on_owner_changed(pid: int, _old: String, tag: String) -> void:
	if tag == "":
		return
	var p: Dictionary = map.provinces[pid]
	var v := _d("AUTONOMY_AT_CONQUEST", 50.0)
	if tag in p.get("cores", []):
		v = _d("AUTONOMY_AT_CONQUEST_CORE", 0.0)
	elif tag in p.get("claims", []):
		v = _d("AUTONOMY_AT_CONQUEST_CLAIM", 40.0)
	_put(pid, maxf(v, hidden(pid)))
	_locked.erase(pid)


## Soma à autonomia real (efeito add_local_autonomy do EU4).
func add(pid: int, v: float) -> void:
	_put(pid, hidden(pid) + v)


# ------------------------------------------------------------------ aumentar/diminuir
func _today() -> int:
	return int(Time.get_unix_time_from_datetime_dict({"year": clock.year, "month": clock.month, "day": clock.day}) / 86400)


## Motivo de não poder mudar ("" = pode); `up` = aumentar.
func why_not_change(tag: String, pid: int, up: bool) -> String:
	var p: Dictionary = map.provinces[pid]
	if str(p.get("owner", "")) != tag:
		return Loc.s("Só nas suas províncias", "Only in your provinces")
	if _locked.has(pid) and _today() < int(_locked[pid]):
		return Loc.s("Mudada há pouco: de novo em %d dias", "Changed recently: again in %d days") % (int(_locked[pid]) - _today())
	var a := of(pid)
	if up:
		if a >= _d("INCREASE_AUTONOMY_MAX", 91.0) or a >= maximum(pid):
			return Loc.s("Autonomia já está no máximo", "Autonomy is already at the maximum")
	else:
		if a < _d("DECREASE_AUTONOMY_MIN", 10.0) or a <= minimum(pid):
			return Loc.s("Autonomia baixa demais para diminuir", "Autonomy is too low to decrease")
	return ""


func change(tag: String, pid: int, up: bool) -> bool:
	if why_not_change(tag, pid, up) != "":
		return false
	var a := of(pid)
	if up:
		_put(pid, minf(a + _d("INCREASE_AUTONOMY_STEP", 25.0), 100.0))
	else:
		_put(pid, a + _d("DECREASE_AUTONOMY_STEP", -25.0))
	_locked[pid] = _today() + int(_d("AUTONOMY_CHANGE_DURATION", 10950.0))
	_up[pid] = up
	return true


## Mudança recente (ainda no prazo): true = aumentou, false = diminuiu, null = nenhuma.
func recent_change(pid: int) -> Variant:
	if _locked.has(pid) and _today() < int(_locked[pid]):
		return bool(_up.get(pid, true))
	return null


## Dica: autonomia, mudança mensal, mínimo e efeitos.
func tooltip(pid: int) -> String:
	var a := of(pid)
	var t := Loc.t("LOCAL_AUTONOMY", "Autonomia local") + ": %s%%" % AdvisorsWindow._n(a)
	t += "\n" + Loc.s("Muda %s por mês", "Changes by %s per month") % AdvisorsWindow._n(monthly(pid), true)
	if minimum(pid) > 0.0:
		t += "\n" + Loc.s("Mínimo: %s%%", "Minimum: %s%%") % AdvisorsWindow._n(minimum(pid))
	if hidden(pid) < a:
		t += "\n" + Loc.s("Sem o mínimo seria %s%%", "Without the minimum it would be %s%%") % AdvisorsWindow._n(hidden(pid))
	if a > 0.0:
		t += "\n" + Loc.s("Impostos, produção, efetivo e limite de força −%s%%; poder comercial −%s%%",
				"Tax, production, manpower and force limit −%s%%; trade power −%s%%") % [
				AdvisorsWindow._n(a), AdvisorsWindow._n(a * 0.5)]
	return t
