class_name Unrest
extends RefCounted
## Agitação das províncias pelas regras do EU4 (só o valor; rebeldes ainda não existem):
##  - global_unrest do dono (estabilidade, cansaço de guerra, legitimidade, corrupção... — todos já
##    somados em `MonarchPower.modifier`) + local_unrest dos modificadores/construções da província;
##  - religião: tolerância do dono pela religião da província (própria: tolerance_own; mesmo grupo:
##    tolerance_heretic; outro grupo: tolerance_heathen; base_values + efeitos) × local_unrest do
##    modificador estático `tolerance` (−1) se positiva ou `intolerance` (−1,25) se negativa;
##  - cultura fora da principal/aceitas: `non_accepted_culture` (+2);
##  - missionário convertendo: `active_missionary` (+6);
##  - tropas do dono (`suppression`): INF/CAV/ART_SUPPRESSION por regimento × `friendly_regiments` (−1);
##  - autonomia mudada há menos de AUTONOMY_CHANGE_DURATION: `autonomy_increased` (−10) /
##    `autonomy_decreased` (+10).
##  - nacionalismo (separatismo): província que muda de dono sem núcleo dele ganha YEARS_OF_NATIONALISM
##    (30, NCountry) + years_of_nationalism do país anos; agitação = `nationalism` (+0,5) × anos que
##    faltam (até MAX_NATIONALISM).
## Ainda não: sobre-extensão, unidade religiosa.

var map: MapView
var power: MonarchPower
var religion: Religion
var army: Army
var autonomy: Autonomy
var _st := {}                          # modificador estático -> {chave: número}
var clock: GameClock
var cultures: Cultures                 # main.gd define (agitação de cultura rebaixada)
var nationalism := {}                  # pid -> ano (fracionário) em que o separatismo acaba
var rebels: Rebels                     # main.gd define (progresso da revolta na dica)
var _batch := {}                       # pid -> regimentos do dono ali (`begin_batch`, contas em lote)
var _batching := false
var _bg := {}                          # em lote: dono -> global_unrest
var _btol := {}                        # em lote: "dono|religião" -> tolerância


func setup(m: MapView, pw: MonarchPower, rel: Religion, a: Army, aut: Autonomy) -> void:
	map = m
	power = pw
	religion = rel
	army = a
	autonomy = aut
	map.owner_changed.connect(_on_owner_changed)
	var sm := Eu4Data.merged("common/static_modifiers")
	for k in ["nationalism", "tolerance", "intolerance", "non_accepted_culture", "active_missionary", "friendly_regiments",
			"autonomy_increased", "autonomy_decreased", "accepted_culture_demoted", "base_values"]:
		_st[k] = WarExhaustion._nums(sm.get(k, []))


func _s(block: String, key: String, def: float) -> float:
	return float(_st.get(block, {}).get(key, def))


func _now() -> float:
	return float(clock.year) + float(clock.month - 1) / 12.0 + float(clock.day - 1) / 365.0 if clock else 1444.0


func _on_owner_changed(pid: int, _old: String, tag: String) -> void:
	if tag == "" or tag in map.provinces[pid].get("cores", []):
		nationalism.erase(pid)
		return
	var yrs := float(Eu4Data.define("NCountry", "YEARS_OF_NATIONALISM", 30)) + power.modifier(tag, "years_of_nationalism")
	yrs = clampf(yrs, float(Eu4Data.define("NCountry", "MIN_NATIONALISM", -30)), float(Eu4Data.define("NCountry", "MAX_NATIONALISM", 30)))
	if yrs > 0.0:
		nationalism[pid] = _now() + yrs
	else:
		nationalism.erase(pid)


## Anos de separatismo que faltam (0 se nenhum).
func years_left(pid: int) -> float:
	return maxf(0.0, float(nationalism.get(pid, 0.0)) - _now())


## Tolerância do país `tag` pela religião `rid`.
func tolerance(tag: String, rid: String) -> float:
	var own: String = map.countries.get(tag, {}).get("religion", "")
	var kind := "tolerance_own"
	if rid != own:
		var same: bool = map.religions.has(rid) and map.religions.has(own) \
				and map.religions[rid]["group"] == map.religions[own]["group"]
		kind = "tolerance_heretic" if same else "tolerance_heathen"
	var base := {"tolerance_own": 3.0, "tolerance_heretic": -2.0, "tolerance_heathen": -3.0}
	return _s("base_values", kind, base[kind]) + power.modifier(tag, kind)


## Parcelas da agitação: [[rótulo, valor], ...].
func parts(pid: int) -> Array:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	var out := []
	if o == "" or p.get("sea", false):
		return out
	var c: Dictionary = map.countries.get(o, {})
	var g := 0.0
	if _batching:                     # em lote: o que é do país vale para todas as províncias dele
		if not _bg.has(o):
			_bg[o] = power.modifier(o, "global_unrest")
		g = _bg[o]
	else:
		g = power.modifier(o, "global_unrest")
	if g != 0.0:
		out.append([Loc.modifier("global_unrest"), g])
	var l := map.building_mod(p, "local_unrest")
	if l != 0.0:
		out.append([Loc.modifier("local_unrest"), l])
	var rid: String = p.get("religion", "")
	if rid != "":
		var tol := 0.0
		if _batching:
			var k := o + "|" + rid
			if not _btol.has(k):
				_btol[k] = tolerance(o, rid)
			tol = _btol[k]
		else:
			tol = tolerance(o, rid)
		var r := tol * (_s("tolerance", "local_unrest", -1.0) if tol > 0.0 else _s("intolerance", "local_unrest", -1.25))
		if r != 0.0:
			out.append([Loc.t("RELIGIOUS_TOLERANCE", Loc.s("Tolerância religiosa", "Religious tolerance")), r])
	var cul: String = p.get("culture", "")
	if Cultures.penalty(map, o, cul) == 2:      # só fora do grupo (o mesmo grupo não dá agitação)
		out.append([Loc.t("non_accepted_culture", Loc.s("Cultura não aceita", "Non-accepted culture")),
				_s("non_accepted_culture", "local_unrest", 2.0)])
		if Cultures.republic_sufferance(map, o):
			out.append([Loc.t("non_accepted_culture_republic", Loc.s("Tolerância cultural republicana", "Republican cultural sufferance")),
					_s("non_accepted_culture_republic", "local_unrest", -0.5)])
	if cultures and cul != "" and cultures.recently_demoted(o, cul):
		out.append([Loc.t("accepted_culture_demoted", Loc.s("Cultura rebaixada", "Demoted culture")),
				_s("accepted_culture_demoted", "local_unrest", 5.0)])
	if religion and religion.missions.get(o, {}).has(pid):
		out.append([Loc.t("active_missionary", Loc.s("Missionário ativo", "Active missionary")),
				_s("active_missionary", "local_unrest", 6.0)])
	var sup := suppression(pid)
	if sup != 0.0:
		out.append([Loc.t("friendly_regiments", Loc.s("Regimentos amigos", "Friendly regiments")), sup])
	var yl := years_left(pid)
	if yl > 0.0:
		out.append([Loc.t("nationalism", Loc.s("Separatismo", "Separatism")), _s("nationalism", "local_unrest", 0.5) * yl])
	if autonomy:
		var ch: Variant = autonomy.recent_change(pid)
		if ch != null:
			var k := "autonomy_increased" if ch else "autonomy_decreased"
			out.append([Loc.t(k, k), _s(k, "local_unrest", -10.0 if ch else 10.0)])
	return out


## Agitação só em número, para contas em lote (`begin_batch`; mesmas parcelas de `parts`, sem textos).
func fast(pid: int) -> float:
	var p: Dictionary = map.provinces[pid]
	var o: String = p.get("owner", "")
	if o == "" or p.get("sea", false):
		return 0.0
	if not _bg.has(o):
		_bg[o] = power.modifier(o, "global_unrest")
	var v: float = _bg[o]
	if not p.get("buildings", []).is_empty() or not p.get("modifiers", []).is_empty() or p.has("state_mods"):
		v += map.building_mod(p, "local_unrest")
	var rid: String = p.get("religion", "")
	if rid != "":
		var k := o + "!" + rid          # agitação pela tolerância (em `parts`, "dono|religião" = a tolerância)
		if not _btol.has(k):
			var tol := tolerance(o, rid)
			_btol[k] = tol * (_s("tolerance", "local_unrest", -1.0) if tol > 0.0 else _s("intolerance", "local_unrest", -1.25))
		v += float(_btol[k])
	var cul: String = p.get("culture", "")
	if cul != "":
		var ck := o + "#" + cul
		if not _btol.has(ck):
			var c: Dictionary = map.countries.get(o, {})
			var x := 0.0
			if cul != c.get("primary_culture", "") and not (cul in c.get("accepted_cultures", [])):
				x += _s("non_accepted_culture", "local_unrest", 2.0)
			if cultures and cultures.recently_demoted(o, cul):
				x += _s("accepted_culture_demoted", "local_unrest", 5.0)
			_btol[ck] = x
		v += float(_btol[ck])
	if religion and religion.missions.has(o) and religion.missions[o].has(pid):
		v += _s("active_missionary", "local_unrest", 6.0)
	v += suppression(pid)
	if nationalism.has(pid):
		v += _s("nationalism", "local_unrest", 0.5) * years_left(pid)
	if autonomy and autonomy._locked.has(pid):
		var ch: Variant = autonomy.recent_change(pid)
		if ch != null:
			v += _s("autonomy_increased" if ch else "autonomy_decreased", "local_unrest", -10.0 if ch else 10.0)
	return v


## Contas de muitas províncias seguidas (`Rebels`): conta os regimentos do dono por província uma vez.
func begin_batch() -> void:
	_batch = _suppression_all()
	_batching = true


## Redução da agitação pelas tropas (NMilitary): cada regimento do dono na província suprime
## INF/CAV/ART_SUPPRESSION (0,25); exércitos caçando rebeldes (`hunt_rebels`) somam
## AREA_REBEL_SUPPRESSION_MULTIPLIER (5) ÷ número de províncias do dono na área a cada uma delas
## (APROXIMAÇÃO: "suppressed provinces" = as da área); × local_unrest de `friendly_regiments` (−1),
## no máximo MAX_REBEL_SUPPRESSION (5) por província.
func suppression(pid: int) -> float:
	var s: float = float((_batch if _batching else _suppression_all()).get(pid, 0.0))
	if s == 0.0:
		return 0.0
	var mx := float(Eu4Data.define("NMilitary", "MAX_REBEL_SUPPRESSION", 5.0))
	return minf(s, mx) * _s("friendly_regiments", "local_unrest", -1.0)


func _suppression_all() -> Dictionary:
	var out := {}
	if army == null:
		return out
	var per := {"infantry": float(Eu4Data.define("NMilitary", "INF_SUPPRESSION", 0.25)),
			"cavalry": float(Eu4Data.define("NMilitary", "CAV_SUPPRESSION", 0.25)),
			"artillery": float(Eu4Data.define("NMilitary", "ART_SUPPRESSION", 0.25))}
	var area_mult := float(Eu4Data.define("NMilitary", "AREA_REBEL_SUPPRESSION_MULTIPLIER", 5.0))
	for a in army.armies.values():
		var pid := int(a["loc"])
		var p: Dictionary = map.provinces[pid]
		var t: String = a["tag"]
		if p.get("owner", "") == t:
			var v := 0.0
			for r in a["regs"]:
				v += float(per.get(r["type"], 0.25))
			out[pid] = float(out.get(pid, 0.0)) + v
		if a.get("hunt_rebels", false) and str(p.get("area", "")) != "":
			var ids := []
			for q in map.provinces_of(t):
				if str(q.get("area", "")) == str(p["area"]) and not q.get("sea", false):
					ids.append(int(q["id"]))
			for q in ids:
				out[q] = float(out.get(q, 0.0)) + area_mult / ids.size()
	return out


func end_batch() -> void:
	_batching = false
	_batch.clear()
	_bg.clear()
	_btol.clear()


## Agitação da província (pode ser negativa, como no EU4).
func of(pid: int) -> float:
	var s := 0.0
	for x in parts(pid):
		s += float(x[1])
	return s


func tooltip(pid: int) -> String:
	var t := Loc.t("UNREST", Loc.s("Agitação", "Unrest")) + ": " + AdvisorsWindow._n(of(pid))
	for x in parts(pid):
		t += "\n%s: %s" % [x[0], AdvisorsWindow._n(float(x[1]), true)]
	if rebels and rebels.progress_text(pid) != "":
		t += "\n" + rebels.progress_text(pid)
	return t
