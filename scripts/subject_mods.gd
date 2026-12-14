class_name SubjectMods
extends RefCounted
## Modificadores que o tipo de súdito dá ao súdito (`modifier_subject`) e ao suserano (`modifier_overlord`), lidos de
## common/subject_types com as condições de cada um (`trigger`: ROOT = o súdito, FROM = o suserano) e os valores de
## common/static_modifiers ou event_modifiers. Ex.: subject_nation (imposto nacional −6, limite de força −3/−6), march_bonus
## (só com menos de 25% do desenvolvimento do suserano), pu_subject_bonus (só se o suserano tem a reforma que o dá).

var diplomacy: Diplomacy
var cbs: CasusBelli
var _types := {}                   # id do tipo -> {"modifier_subject": [[nome, trigger]], "modifier_overlord": [...]}
var _blocks := {}                  # nome do modificador -> {efeito: valor}


## Listas do tipo, com `copy_from` (primeiro a base, depois o próprio) e `clear` (esvazia a lista).
func of_type(id: String) -> Dictionary:
	if _types.has(id):
		return _types[id]
	var out := {"modifier_subject": [], "modifier_overlord": []}
	_types[id] = out                  # guarda contra copy_from em círculo
	var tree = Eu4Data.merged("common/subject_types").get(id, [])
	if not (tree is Array):
		return out
	var base: Variant = Estates.tget(tree, "copy_from")
	if base != null and str(base) != id:
		var b := of_type(str(base))
		for k in out:
			out[k] = (b[k] as Array).duplicate()
	for kv in tree:
		if not (kv is Array and kv.size() == 2 and out.has(str(kv[0]))):
			continue
		if not (kv[1] is Array):
			if str(kv[1]) == "clear":
				out[kv[0]] = []
			continue
		var trig = Estates.tget(kv[1], "trigger")
		out[kv[0]].append([str(Estates.tget(kv[1], "modifier")), trig if trig is Array else []])
	return out


func block(name: String) -> Dictionary:
	if not _blocks.has(name):
		var t = Eu4Data.merged("common/static_modifiers").get(name, null)
		if t == null:
			t = Eu4Data.merged("common/event_modifiers").get(name, [])
		_blocks[name] = WarExhaustion._nums(t)
	return _blocks[name]


func _sum(list: Array, sub: String, over: String, out: Dictionary) -> void:
	for m in list:
		if not m[1].is_empty() and (cbs == null or cbs.check(m[1], sub, over) != true):
			continue
		var b := block(m[0])
		for k in b:
			out[k] = float(out.get(k, 0.0)) + float(b[k])


## O que o suserano `over` ganha por ter o súdito `sub`.
func overlord_side(sub: String, over: String, kind: String) -> Dictionary:
	var out := {}
	_sum(of_type(Diplomacy.subject_type_id(kind))["modifier_overlord"], sub, over, out)
	return out


## Tudo o que o país ganha ou perde: como súdito e por cada súdito dele.
func modifiers(tag: String) -> Dictionary:
	var out := {}
	if diplomacy == null:
		return out
	var ov: Array = diplomacy.overlord(tag)
	if ov.size() >= 2:
		_sum(of_type(Diplomacy.subject_type_id(str(ov[1])))["modifier_subject"], tag, str(ov[0]), out)
	for s in diplomacy.subjects(tag):          # [país, tipo]
		_sum(of_type(Diplomacy.subject_type_id(str(s[1])))["modifier_overlord"], str(s[0]), tag, out)
	return out


## Limite de força que os súditos passam ao suserano (wiki do EU4, Force limit): `forcelimit_to_overlord` (10% vassalo, 20%
## marca, união 0) do limite de cada um; `bonus` = vassal_forcelimit_bonus, que também aumenta o +1 fixo de cada súdito (o
## fixo em si já vem em `modifiers`).
func force_limit_from(tag: String, key: String, flat_key: String, limit: Callable, bonus: float) -> float:
	var s := 0.0
	if diplomacy == null:
		return s
	for x in diplomacy.subjects(tag):
		var sub := str(x[0])
		var frac := float(diplomacy.subject_type(str(x[1])).get(key, 0.0))
		if frac > 0.0:
			s += frac * float(limit.call(sub)) * (1.0 + bonus)
		if bonus != 0.0:
			s += float(overlord_side(sub, tag, str(x[1])).get(flat_key, 0.0)) * bonus
	return s
