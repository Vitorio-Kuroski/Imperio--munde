class_name Eu4Triggers
extends RefCounted
## Requisitos (blocos de condição do EU4: allow, potential...) em texto como a dica do EU4: uma
## linha por condição com o ícone £yes£/£no£ (GFX_text_yes/no; `Eu4Tooltip` desenha) e os nomes e
## valores em §Y amarelo. As frases são as da localização do EU4 (OR_TRIGGER_STARTS,
## OWNS_CORE_PROVINCE, TECHNOLOGY_HIGHER_THAN, HAVE_MONARCH_WITH_HIGHER_*_THEN, IS_NOT_NOMAD,
## ATPEACE, NUM_OF_OWNED_PROVINCES_WITH, ANY_ALL_PROVINCE + IS_IN_REGION, OPINION_LOWER_THAN,
## HAVE_A_X, DONT_HAVE_THE_MODIFIER, os <gatilho>_tooltip dos scripted_triggers...), conferidas nas
## capturas do EU4 (Suécia, 1444): os filhos de um OR e de um escopo ficam recuados e sem ícone.
## O que o EU4 monta sem chave de localização segue o texto das capturas ("Have at least §Y20.0%§!
## Army Professionalism"); o que não se conhece fica "chave = valor". APROXIMAÇÃO: a ordem das
## linhas é a do arquivo (o EU4 às vezes reordena, ex.: nota militar antes da administrativa).

const YES := "£yes£"
const NO := "£no£"

var map: MapView
var cbs: CasusBelli


func _init(m: MapView, c: CasusBelli) -> void:
	map = m
	cbs = c


## Linhas do bloco (recuo de 2 espaços por nível). `root` = país avaliado; `mark` = mostrar o ícone.
func describe(tree: Array, root: String, depth := 0, mark := true, scope := {}) -> Array:
	var out := []
	var sc: Dictionary = scope if not scope.is_empty() else {"tag": root}
	for kv in tree:
		out.append_array(_one(kv, root, depth, mark, sc, false))
	return out


func text(tree: Array, root: String) -> String:
	return "\n".join(describe(tree, root))


func _check(kv: Array, root: String, scope: Dictionary) -> Variant:
	if cbs == null:
		return null
	return cbs._test([kv], scope, root, root)


func _mark(kv: Array, root: String, mark: bool, scope: Dictionary, neg := false) -> String:
	if not mark:
		return ""
	var r: Variant = _check(kv, root, scope)
	if neg and r != null:
		r = not r
	return YES if r == true else (NO if r == false else "")


func _pad(depth: int) -> String:
	return "  ".repeat(depth)


static func y(s: String) -> String:
	return "§Y" + s + "§!"


func _one(kv: Array, root: String, depth: int, mark: bool, scope: Dictionary, neg: bool) -> Array:
	var k: String = str(kv[0])
	var v = kv[1]
	var p := _pad(depth)
	match k:
		"AND":
			if v is Array:
				return describe(v, root, depth, mark, scope)
		"OR":
			if v is Array:
				var head := Loc.t("OR_TRIGGER_STARTS", "Uma destas deve valer") + ":"
				return [p + _mark(kv, root, mark, scope) + head] + _children(v, root, depth + 1, scope, false)
		"NOT":
			if v is Array:
				# NOT de um escopo só (PAP = { has_opinion }): o escopo com as frases negadas
				if v.size() == 1 and v[0][1] is Array and _is_scope(str(v[0][0])):
					var inner: Array = v[0][1]
					var sc2 := _scope_of(str(v[0][0]), scope, root)
					return [p + _mark(kv, root, mark, scope) + _scope_label(str(v[0][0]), root) + ":"] \
							+ _children(inner, root, depth + 1, sc2, true)
				if v.size() == 1 and not (v[0][1] is Array):
					return [p + _mark(kv, root, mark, scope) + _phrase(str(v[0][0]), v[0][1], true, root, scope)]
				var lines := []
				for x in v:
					lines.append_array(_one(x, root, depth, mark, scope, true))
				return lines
		"custom_trigger_tooltip":
			if v is Array:
				var tip := ""
				var rest := []
				for x in v:
					if x[0] == "tooltip":
						tip = Loc.raw(str(x[1]), "")
					else:
						rest.append(x)
				if tip != "":
					return [p + _mark(kv, root, mark, scope, neg) + Loc.scope_names(_root_names(tip, root))]
				return describe(rest, root, depth, mark, scope)
		"tooltip", "custom_tooltip":
			return []
		"if":
			if v is Array:              # só vale o que está dentro quando o limit vale
				var lim: Array = []
				var rest := []
				for x in v:
					if x[0] == "limit" and x[1] is Array:
						lim = x[1]
					else:
						rest.append(x)
				if cbs and cbs._test(lim, scope, root, root) == true:
					return describe(rest, root, depth, mark, scope)
				return []
		"else", "else_if":
			return []
		"num_of_owned_provinces_with":
			if v is Array:
				var need := 1
				var rest := []
				for x in v:
					if x[0] == "value":
						need = int(str(x[1]).to_float())
					else:
						rest.append(x)
				var cur := 0
				for pr in map.provinces_of(str(scope.get("tag", root))):
					if cbs and cbs._test(rest, {"pid": int(pr["id"])}, root, root) == true:
						cur += 1
				var head := Loc.rich("NUM_OF_OWNED_PROVINCES_WITH", {"NUMBER": str(need), "CURRENT": str(cur)},
						"$NUMBER|Y$ províncias próprias (atual: $CURRENT|Y$) com") + ":"
				return [p + _mark(kv, root, mark, scope) + head] + _children(rest, root, depth + 1, {"pid": -1}, false)
		"any_owned_province", "all_owned_province", "capital_scope":
			if v is Array:
				var head := Loc.t("ANY_ALL_PROVINCE", "Província(s)") + ":" if k != "capital_scope" else Loc.t("CAPITAL", "Capital") + ":"
				return [p + _mark(kv, root, mark, scope) + head] + _children(v, root, depth + 1, {"pid": -1}, false)
	if v is Array and _is_scope(k):  # tag, província, região... como escopo
		return [p + _mark(kv, root, mark, scope) + _scope_label(k, root) + ":"] \
				+ _children(v, root, depth + 1, _scope_of(k, scope, root), neg)
	if v is Array and k not in ["has_opinion", "num_of_owned_provinces_with"]:
		return [p + _mark(kv, root, mark, scope, neg) + Loc.t(k, k) + ":"] + _children(v, root, depth + 1, scope, neg)
	return [p + _mark(kv, root, mark, scope, neg) + _phrase(k, v, neg, root, scope)]


## Filhos de um bloco (OR, escopo): recuados e sem ícone, como o EU4.
func _children(items: Array, root: String, depth: int, scope: Dictionary, neg: bool) -> Array:
	var out := []
	for x in items:
		out.append_array(_one(x, root, depth, false, scope, neg))
	return out


func _is_scope(k: String) -> bool:
	return (k.length() == 3 and k == k.to_upper() and map.countries.has(k)) or k in ["ROOT", "FROM", "owner"] \
			or (k.is_valid_int() and int(k) > 0 and int(k) < map.provinces.size()) \
			or map.regions.has(k) or map.areas.has(k)


func _scope_of(k: String, scope: Dictionary, root: String) -> Dictionary:
	if k == "ROOT" or k == "FROM":
		return {"tag": root}
	if k.is_valid_int():
		return {"pid": int(k)}
	if map.countries.has(k):
		return {"tag": k}
	return scope


func _scope_label(k: String, root: String) -> String:
	if k == "ROOT" or k == "FROM":
		return y(_country(root))
	if map.countries.has(k):
		return y(_country(k))
	if k.is_valid_int() and int(k) < map.provinces.size():
		return y(str(map.provinces[int(k)]["name"]))
	if map.regions.has(k):
		return y(str(map.regions[k]["name"]))
	if map.areas.has(k):
		return y(str(map.areas[k]["name"]))
	return Loc.t(k, Eu4Importer.pretty_key(k))


func _country(t: String) -> String:
	return str(map.countries.get(t, {}).get("name", Loc.t(t, t)))


func _prov(id: String) -> String:
	if id.is_valid_int() and int(id) >= 0 and int(id) < map.provinces.size():
		return str(map.provinces[int(id)]["name"])
	return id


func _root_names(s: String, root: String) -> String:
	return RegEx.create_from_string("\\[(Root|Country)\\.GetName\\]").sub(s, _country(root), true)


## Texto da chave com os espaços das pontas (" at least "), sem a quebra de linha final.
func _raw(key: String, fallback: String) -> String:
	return Loc.raw(key, fallback).trim_suffix("\n")


func _tag_of(s: String, root: String) -> String:
	if s.to_upper() == "ROOT" or s.to_upper() == "FROM" or s == "THIS":
		return root
	return s


## Frase de uma condição simples, com as chaves de localização do EU4 (`neg` = negada).
func _phrase(k: String, v: Variant, neg: bool, root: String, scope: Dictionary) -> String:
	var s := str(v)
	var yes := s == "yes"
	var who := str(scope.get("tag", root))
	match k:
		"adm_tech", "dip_tech", "mil_tech":
			return y(Loc.t(k, k)) + _raw("TECHNOLOGY_LOWER_THAN" if neg else "TECHNOLOGY_HIGHER_THAN",
					" menor que " if neg else " pelo menos ") + y(s)
		"adm", "dip", "mil":
			return Loc.t("HAVE_MONARCH_WITH_HIGHER_%s_THEN" % k.to_upper(), k).strip_edges() + " " + y(s)
		"owns_core_province":
			return _raw("OWNS_CORE_PROVINCE", "Possui a província núcleo: ") + y(_prov(s))
		"owns":
			return _raw("OWNS", "Possui ") + y(_prov(s))
		"is_nomad":
			return y(_country(who)) + _raw("IS_NOMAD" if yes != neg else "IS_NOT_NOMAD", " é uma nação nômade.")
		"is_at_war":
			if yes == neg:
				return Loc.t("ATPEACE", "Em paz")
			return Loc.rich("IS_AT_WAR", {"WHO": y(_country(who))}, "$WHO$ está em guerra.")
		"region", "area", "superregion", "continent":
			var nm: String = str(map.regions.get(s, map.areas.get(s, {})).get("name", Loc.t(s, s)))
			return y(Loc.t("ANY_ALL_PROVINCE", "Província(s)")) + " " + Loc.t("IS_IN_REGION", "fica na região") + " " + y(nm)
		"has_opinion":
			var tgt := root
			var val := "0"
			for x in v if v is Array else []:
				if x[0] == "who":
					tgt = _tag_of(str(x[1]), root)
				elif x[0] == "value":
					val = str(x[1])
			if neg:
				return Loc.rich("OPINION_LOWER_THAN", {"WHO": _country(who), "TARGET": _country(tgt), "VAL": val},
						"§Y$WHO$§! tem opinião de §Y$TARGET$§! menor que §Y$VAL$§!.")
			return Loc.rich("OPINION_AT_LEAST", {"WHO": _country(who), "TARGET": _country(tgt), "VAL": val},
					"§Y$WHO$§! tem opinião de §Y$TARGET$§! de pelo menos §Y$VAL$§!.")
		"advisor":
			var nm := Loc.t(s, Eu4Importer.pretty_key(s))
			return Loc.rich("DONT_HAVE_A_X" if neg else "HAVE_A_X", {"X": y(nm)}, "Ter um $X$")
		"has_country_modifier":
			return _raw("DONT_HAVE_THE_MODIFIER" if neg else "HAVE_THE_MODIFIER", "Ter o modificador ") + y(Loc.t(s, Eu4Importer.pretty_key(s)))
		"army_professionalism":       # sem chave de localização: o texto das capturas do EU4
			return Loc.s("Ter pelo menos %s de profissionalismo do exército", "Have at least %s Army Professionalism") \
					% y(("%.1f%%" % (s.to_float() * 100.0)).replace(".", Loc.dec))
		"tag":
			return (Loc.s("Não é ", "Is not ") if neg else Loc.s("É ", "Is ")) + y(_country(s))
		"exists":
			if yes or s == "no":
				return y(_country(who)) + Loc.t("EXISTS", " existe")
			return y(_country(s)) + (Loc.s(" não existe", " does not exist") if neg else Loc.t("EXISTS", " existe"))
		"religion":
			return Loc.t("RELIGION", "Religião") + ": " + y(str(map.religions.get(s, {}).get("name", Loc.t(s, s))))
		"religion_group":
			return Loc.rich("IS_IN_RELIGION_GROUP", {"RELIGION_GROUP": y(Loc.t(s, Eu4Importer.pretty_key(s)))}, "No grupo $RELIGION_GROUP$")
		"is_subject":
			return Loc.t("IS_SUBJECT", "É súdito") if yes != neg else Loc.s("Não é súdito", "Is not a subject nation")
		"is_subject_of":
			return _raw("IS_SUBJECT_OF", "É súdito de ") + y(_country(s))
		"is_great_power":
			return Loc.t("IS_NOT_GREAT_POWER", "Não é uma grande potência") if neg != yes else Loc.s("É uma grande potência", "Is a Great Power")
		"total_development":
			return Loc.t("TOTAL_DEVELOPMENT", "Desenvolvimento total") + " " + y(s)
		"adm_power", "dip_power", "mil_power":
			return Loc.t(k.to_upper(), k) + " " + y(s)
		"has_dlc":
			return "DLC " + y(s)
	# gatilho pronto do EU4 (common/scripted_triggers) com o texto dele (<gatilho>_tooltip / _tt)
	if Eu4Data.merged("common/scripted_triggers").get(k) is Array:
		for key in [k + "_tooltip", k + "_tt", k]:
			if Loc.has(key):
				return Loc.scope_names(_root_names(Loc.raw(key), root))
	return "%s = %s" % [Loc.t(k, k), y(Loc.t(s, s))]
