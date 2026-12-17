class_name SaveGame
extends RefCounted
## Salvar e carregar a partida. O arquivo (comprimido, `var_to_bytes`) guarda:
##  - o país do jogador e a data (`GameClock`);
##  - o estado do mapa que muda em jogo: províncias (dono, desenvolvimento, construções, cultura,
##    religião, núcleos...), países (inclusive os criados em jogo), índices da paleta, imperadores;
##  - todas as variáveis de dados (dicionários, listas, números, textos) de cada sistema do `main`
##    listado em `SYSTEMS` — sem as que guardam objetos (referências a outros sistemas, AStar...), que
##    continuam as do jogo aberto. Caches entram junto, ainda coerentes com o `owner_version` salvo;
##    ao carregar ele sobe 1 e os caches por versão são refeitos.
## Carregar = começar a partida com o país salvo (`main._start_game`, que liga tudo) e por cima
## escrever o estado salvo. APROXIMAÇÃO: o EU4 salva em texto (.eu4); aqui o formato é próprio.

const DIR := "user://save games"
const EXT := "imsave"
const VERSION := 1
## Sistemas do main.gd cujo estado é salvo.
const SYSTEMS := ["power", "economy", "advisors", "institutions", "trade", "religion", "construction",
		"manpower", "prestige", "stability", "legitimacy", "army", "war", "combat", "war_exhaustion",
		"tradition", "leaders", "succession", "cultures", "autonomy", "unrest", "rebels", "espionage",
		"liberty", "cores", "siege", "war_ai", "cbs", "estates", "coalition", "discovery", "rivals",
		"policies", "build_ai", "diplo_ai", "declare_ai", "country_maker", "effects", "peace", "diplomacy", "hre",
		"diplo", "events", "navy", "mind", "states", "unions", "devastation", "trust", "favors", "interests", "access", "econ_diplo", "great_powers", "defender", "papacy"]
## Variáveis grandes que são só dados lidos dos arquivos do EU4 (refeitas ao carregar): fora do arquivo.
const SKIP := {"events": ["_events", "_mtth_country", "_mtth_province", "_pulses", "_mtth_major"],
		"papacy": ["_actions", "_bulls", "_positions", "_concession_defs", "_concession_order", "_tm", "_statics", "_eff_cache"],
		"institutions": ["_defs", "_border", "_node_members"]}
## Variáveis do mapa salvas.
const MAP_VARS := ["provinces", "countries", "country_index", "emperor", "celestial_emperor", "owner_version"]
const CLOCK_VARS := ["year", "month", "day", "speed"]


static func path_for(tag: String, year: int, month: int, day: int) -> String:
	return "%s/%s_%04d_%02d_%02d.%s" % [DIR, tag, year, month, day, EXT]


## Valor só com dados (sem objetos nem Callables)?
static func _plain(v) -> bool:
	match typeof(v):
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return false
		TYPE_DICTIONARY:
			for k in v:
				if not _plain(k) or not _plain(v[k]):
					return false
		TYPE_ARRAY:
			for x in v:
				if not _plain(x):
					return false
	return true


static func _vars_of(o: Object) -> Dictionary:
	var out := {}
	for p in o.get_property_list():
		if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var n: String = p["name"]
		var v = o.get(n)
		if _plain(v):
			out[n] = v
	return out


static func _set_vars(o: Object, vals: Dictionary) -> void:
	var names := {}
	for p in o.get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			names[p["name"]] = true
	for n in vals:
		if names.has(n):
			o.set(n, vals[n])


## Salva a partida em `path` (cria a pasta). Devolve "" ou o erro.
static func save(main: Node, path: String) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var data := {"version": VERSION, "player": main.player_tag, "map_source": main.map.source,
			"clock": {}, "map": {}, "systems": {}}
	for n in CLOCK_VARS:
		data["clock"][n] = main.clock.get(n)
	for n in MAP_VARS:
		data["map"][n] = main.map.get(n)
	for s in SYSTEMS:
		var o = main.get(s)
		if o is Object:
			var vals := _vars_of(o)
			for n in SKIP.get(s, []):
				vals.erase(n)
			data["systems"][s] = vals
	var f := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return error_string(FileAccess.get_open_error())
	f.store_var(data)
	f.close()
	return ""


static func read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return {}
	var d = f.get_var()
	f.close()
	return d if d is Dictionary and int(d.get("version", 0)) == VERSION else {}


## Escreve o estado salvo na partida já começada com o mesmo país (ver `main._load_game`).
static func apply(main: Node, data: Dictionary) -> void:
	for n in data.get("clock", {}):
		main.clock.set(n, data["clock"][n])
	main.clock.paused = true
	var m: Dictionary = data.get("map", {})
	for n in m:
		main.map.set(n, m[n])
	main.map.owner_version = int(m.get("owner_version", 0)) + 1     # caches por versão são refeitos
	main.map.border_version += 1
	for s in data.get("systems", {}):
		var o = main.get(s)
		if o is Object:
			_set_vars(o, data["systems"][s])
	main.map.refresh_colors()


## Jogos salvos, do mais novo ao mais velho: [{path, player, date (texto), time (modificação)}].
static func list() -> Array:
	var out := []
	var d := DirAccess.open(DIR)
	if d == null:
		return out
	for f in d.get_files():
		if f.get_extension() != EXT:
			continue
		var p := DIR + "/" + f
		out.append({"path": p, "file": f.get_basename(), "time": FileAccess.get_modified_time(p)})
	out.sort_custom(func(a, b): return int(a["time"]) > int(b["time"]))
	return out
