class_name Eu4Script
extends RefCounted
## Gatilhos e efeitos prontos do EU4 com parâmetros (common/scripted_triggers e scripted_effects):
## a chamada `give_claims = { area = normandy_area }` passa os argumentos, e o corpo usa `$area$`
## (também colado: `change_$type$`) e `$nome|padrão$`, e blocos `[[nome] ... ]` (só quando o argumento foi
## passado) e `[[!nome] ... ]` (só quando não foi) — no arquivo já lido eles aparecem como itens
## ["", "[[nome]"] ... ["", "]"]. `expand` devolve o corpo com tudo trocado (em cache por chamada).
## Argumentos que são blocos de script em texto (option_1 = "add_country_modifier = {...}") ficam como texto.

static var _cache := {}
static var _tok := RegEx.create_from_string("#[^\\n]*|\"[^\"]*\"|[{}=]|[^\\s{}=#\"]+")


## Lê texto de script do EU4 em árvore [chave, valor] (o mesmo formato do Eu4Importer._parse): argumentos
## que são pedaços de script em texto (`effect = "add_prestige = 1"`) viram itens de verdade.
static func parse(text: String) -> Array:
	var toks := PackedStringArray()
	for m in _tok.search_all(text):
		var t := m.get_string()
		if not t.begins_with("#"):
			toks.append(t)
	var pos := [0]
	return _block(toks, pos)


static func _block(toks: PackedStringArray, pos: Array) -> Array:
	var items := []
	var n := toks.size()
	while pos[0] < n:
		var t: String = toks[pos[0]]
		pos[0] += 1
		if t == "}":
			return items
		if t == "{" or t == "=":
			continue
		if pos[0] < n and toks[pos[0]] == "=":
			pos[0] += 1
			var v: Variant = ""
			if pos[0] < n and toks[pos[0]] == "{":
				pos[0] += 1
				v = _block(toks, pos)
			elif pos[0] < n:
				v = toks[pos[0]].trim_prefix("\"").trim_suffix("\"")
				pos[0] += 1
			items.append([t.trim_prefix("\"").trim_suffix("\""), v])
		else:
			items.append(["", t.trim_prefix("\"").trim_suffix("\"")])
	return items


## Argumentos da chamada: [[chave, valor], ...] -> {chave: valor}.
static func args_of(v: Array) -> Dictionary:
	var out := {}
	for x in v:
		if x is Array and x.size() >= 2:
			out[str(x[0])] = x[1]
	return out


static func has_params(body: Variant) -> bool:
	return JSON.stringify(body).contains("$")


## Corpo `body` do pronto `name` com os argumentos `args` aplicados.
static func expand(name: String, body: Array, args: Dictionary) -> Array:
	var key := name + "|" + JSON.stringify(args)
	if _cache.has(key):
		return _cache[key]
	var out := _items(body, args)
	if _cache.size() > 4000:
		_cache.clear()
	_cache[key] = out
	return out


static func _items(items: Array, args: Dictionary) -> Array:
	var out := []
	var skip := 0                          # profundidade dentro de blocos [[...]] que não valem
	var depth := 0                         # profundidade dentro de blocos [[...]] que valem
	for x in items:
		if not (x is Array) or x.size() < 2:
			continue
		var k := str(x[0])
		var v: Variant = x[1]
		if k == "" and v is String:
			var s := (v as String).strip_edges()
			if s.begins_with("[[") and s.ends_with("]"):
				var cond := s.substr(2, s.length() - 3)
				var want := not cond.begins_with("!")
				var ok := args.has(cond.trim_prefix("!")) == want
				if skip > 0 or not ok:
					skip += 1
				else:
					depth += 1
				continue
			if s == "]":
				if skip > 0:
					skip -= 1
				elif depth > 0:
					depth -= 1
				continue
		if k.begins_with("[[") and k.contains("]"):
			# bloco condicional colado na chave: "[[custom_tooltip]custom_tooltip" = valor (o "]" vem depois)
			var close := k.find("]")
			var cond2 := k.substr(2, close - 2)
			var ok2 := args.has(cond2.trim_prefix("!")) == (not cond2.begins_with("!"))
			k = k.substr(close + 1)
			if v is String and (v as String).strip_edges().ends_with("]"):
				# bloco de um item só, fechado no próprio valor: "[[x]chave" = "valor]"
				if skip > 0 or not ok2 or k == "":
					continue
				v = (v as String).strip_edges().trim_suffix("]")
			else:
				if skip > 0 or not ok2:
					skip += 1
				else:
					depth += 1
				if k == "" or skip > 0:
					continue
		if skip > 0:
			continue
		var nk := _text(k, args)
		var nv: Variant = _items(v, args) if v is Array else (_text(v, args) if v is String else v)
		if nk == "" and nv is String and nv != v and (nv as String).contains("="):
			out.append_array(parse(nv))    # argumento com pedaço de script: vira itens
			continue
		if nv is String and nv != v and (nv as String).contains("=") and not (v as String).strip_edges().begins_with("\""):
			out.append([nk, parse(nv)])    # chave = $arg$ com um bloco de script em texto
			continue
		out.append([nk, nv])
	return out


## Troca $nome$ e $nome|padrão$ pelos argumentos (sem o argumento e sem padrão, fica como está).
static func _text(s: String, args: Dictionary) -> String:
	if not s.contains("$"):
		return s
	var out := ""
	var i := 0
	while i < s.length():
		var a := s.find("$", i)
		if a < 0:
			out += s.substr(i)
			break
		var b := s.find("$", a + 1)
		if b < 0:
			out += s.substr(i)
			break
		out += s.substr(i, a - i)
		var inner := s.substr(a + 1, b - a - 1)
		var name := inner
		var def := ""
		var has_def := false
		if inner.contains("|"):
			name = inner.get_slice("|", 0)
			def = inner.get_slice("|", 1)
			has_def = true
		if args.has(name) and not (args[name] is Array):
			out += str(args[name])
		elif has_def:
			out += def
		else:
			out += s.substr(a, b - a + 1)
		i = b + 1
	return out
