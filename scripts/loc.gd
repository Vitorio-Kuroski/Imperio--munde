class_name Loc
extends RefCounted
## Localização original do EU4 (localisation/*_l_english.yml), que os importadores gravam em
## loc.txt ao lado do map.json ("chave<TAB>texto" por linha). Com ela, nomes e textos das telas
## ficam como no jogo original; sem ela (mapa padrão), valem os textos em português do projeto.
##  - t("CV_INCOMES", "Receitas") -> "Income" (sem os códigos de cor §Y…§! e ícones £gold£)
##  - f("CV_BALANCE", {"VAL": "+6,07"}) troca $VAL$ (também aceita $VAL|Y$ etc.)
##  - modifier("tolerance_own") -> "Tolerance of the True Faith"

static var table := {}
static var dec := ","                  # separador decimal: "." com a localização do EU4 (inglês)
static var _color := RegEx.create_from_string("§[A-Za-z!]")
static var _icon := RegEx.create_from_string("£[A-Za-z0-9_|]*£?")


static var _path := ""                 # arquivo já carregado (a tela de carregamento lê antes do mapa)


static func load_file(path: String) -> void:
	if path == _path and not table.is_empty():
		return
	_path = path
	table = {}
	dec = ","
	if not FileAccess.file_exists(path):
		return
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var i := line.find("\t")
		if i > 0:
			table[line.substr(0, i)] = line.substr(i + 1)
	dec = "." if active() else ","


static func active() -> bool:
	return not table.is_empty()


static func has(key: String) -> bool:
	return table.has(key)


static func clean(s: String) -> String:
	s = _color.sub(s, "", true)
	s = _icon.sub(s, "", true)
	return s.replace("\\n", "\n").strip_edges()


## Texto da chave (limpo) ou `fallback` (o próprio texto em português quando não há localização).
static func t(key: String, fallback := "") -> String:
	if table.has(key):
		return clean(table[key])
	return fallback


## Texto da chave com os códigos de cor do EU4 (§R…§!) e $VAR|Y$ virando §Y valor§! — para as dicas
## (`Eu4Tooltip` os pinta pelo `bbcode`; os ícones £…£ saem).
static func rich(key: String, vars: Dictionary, fallback := "") -> String:
	var s: String = table.get(key, "")
	if s == "":
		s = fallback
	s = s.replace("\\n", "\n")
	for k in vars:
		s = s.replace("$%s$" % k, str(vars[k]))
		var re := RegEx.create_from_string("\\$%s\\|([^$]*)\\$" % k)
		var m := re.search(s)
		while m:
			var fmt := m.get_string(1)
			var col := ""
			for ch in fmt:
				if ch in "RGYBWgOTMlPVJ":
					col = ch
			var val := str(vars[k])
			s = s.substr(0, m.get_start()) + (("§%s%s§!" % [col, val]) if col != "" else val) + s.substr(m.get_end())
			m = re.search(s)
	return s.strip_edges()


## Texto com §X…§! (códigos de cor do EU4) em BBCode do RichTextLabel, com as cores `colors`
## ({"R": Color...}); um § sem cor conhecida some. Os códigos não aninham: a cor anterior volta no §!.
static func bbcode(s: String, colors: Dictionary) -> String:
	s = s.replace("[", "[lb]")
	var out := ""
	var stack := 0
	var i := 0
	while i < s.length():
		var ch := s[i]
		if ch == "§" and i + 1 < s.length():
			var c := s[i + 1]
			if c == "!":
				if stack > 0:
					out += "[/color]"
					stack -= 1
			elif colors.has(c):
				out += "[color=#%s]" % (colors[c] as Color).to_html(false)
				stack += 1
			i += 2
			continue
		out += ch
		i += 1
	for k in stack:
		out += "[/color]"
	return out


## Texto com variáveis $NOME$ trocadas.
static func f(key: String, vars: Dictionary, fallback := "") -> String:
	var s := t(key, "")
	if s == "":
		s = fallback
	for k in vars:
		s = s.replace("$%s$" % k, str(vars[k]))
		var re := RegEx.create_from_string("\\$%s\\|[^$]*\\$" % k)
		s = re.sub(s, str(vars[k]), true)
	return s


## Inteiro com separador de milhar como no EU4 ("7,371"; em português "7.371").
static func num(v: float) -> String:
	var n := roundi(v)
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = ("," if dec == "." else ".") + s.right(3) + out
		s = s.left(-3)
	return ("-" if n < 0 else "") + s + out


## Nome de um efeito (modificador) do EU4, como as dicas do EU4 o mostram: MODIFIER_X, YEARLY_X
## ("Yearly Prestige"), X, X_MOD ("Monthly Autonomy Change") e a chave em minúsculas, nessa ordem;
## [Country.Get<Estamento>Name] vira o nome do estamento ("Clergy Loyalty Equilibrium").
static func modifier(key: String, fallback := "") -> String:
	var u := key.to_upper()
	for k in ["MODIFIER_" + u, "YEARLY_" + u, u, u + "_MOD", key]:
		if table.has(k):
			return scope_names(clean(table[k]))
	return fallback


const ESTATE_OF_NAME := {"Clergy": "estate_church", "Church": "estate_church", "Nobility": "estate_nobles",
		"Nobles": "estate_nobles", "Burghers": "estate_burghers"}


## [Root.GetClergyName] / [Country.GetNobilityOrFallbackName] -> nome do estamento (localização do EU4).
static func scope_names(s: String) -> String:
	var re := RegEx.create_from_string("\\[(?:Root|Country|From)\\.Get(\\w+?)(?:OrFallback)?Name\\]")
	var m := re.search(s)
	while m:
		var w := m.get_string(1)
		var name: String = t(ESTATE_OF_NAME[w], w) if ESTATE_OF_NAME.has(w) else w
		s = s.substr(0, m.get_start()) + name + s.substr(m.get_end())
		m = re.search(s)
	return s


## Texto cru da chave (com os códigos de cor §X e os ícones £x£), ou `fallback`.
static func raw(key: String, fallback := "") -> String:
	var s: String = table.get(key, fallback)
	return s.replace("\\n", "\n")


## Texto fixo de uma tela: vazio se a chave não existe ou se o texto depende de variáveis ($VAL$, [Root...]).
static func plain(key: String, fallback := "") -> String:
	var s := t(key, fallback)
	return "" if s.contains("$") or s.contains("[") else s


## Texto do jogo sem chave no EU4: o inglês com a localização importada, senão o português.
static func s(pt: String, en: String) -> String:
	return en if active() else pt


const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
		"November", "December"]


## Data como no EU4 ("11 November 1444") com a localização; senão "11/11/1444".
static func date(y: int, m: int, d: int) -> String:
	if active() and m >= 1 and m <= 12:
		return "%d %s %d" % [d, t(MONTHS[m - 1], MONTHS[m - 1]), y]
	return "%d/%d/%d" % [d, m, y]
