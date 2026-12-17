class_name Eu4Importer
extends RefCounted
## Importa, dentro do jogo, o mapa e os donos de 1444 a partir dos arquivos do EU4 do
## jogador: a pasta de instalação do jogo e/ou arquivos .zip com map/, history/ e common/.
## O resultado vai para user://eu4/ (map.json + province_ids.png), que MapView prefere.
## Os arquivos do jogo nunca são copiados para o projeto nem distribuídos com ele.
## Mesma lógica de tools/import_eu4.py (o script Python continua servindo para o editor).

const OUT_DIR := "user://eu4"
const CUTOFF := 14441111            # 1444.11.11 como AAAAMMDD
const TOPS := ["map/", "history/", "common/", "localisation/", "events/", "decisions/", "missions/"]
## Pastas de script gravadas inteiras (em árvore) em eu4data/ (Eu4Data no jogo).
const SCRIPT_TOPS := ["common", "history", "events", "decisions", "missions"]
## Caracteres do cp1252 que o Latin-1 não tem (0x80-0x9F -> Unicode).
const CP1252 := {0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
		0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018,
		0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC,
		0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178}
const MAP_FILES := ["world_normal.bmp", "provinces.bmp", "definition.csv", "default.map", "climate.txt", "heightmap.bmp", "terrain.txt",
		"terrain.bmp", "trees.bmp", "rivers.bmp", "area.txt", "region.txt", "superregion.txt", "continent.txt",
		"adjacencies.csv"]

var status := ""                    # mensagem de progresso (a interface lê)
var error := ""                     # vazio = deu certo
var done := false

var _mutex := Mutex.new()
var _index := {}                    # caminho relativo -> [zip (-1 = pasta), caminho completo]
var _zips: Array[FileAccess] = []
var _zip_entries: Array[Dictionary] = []
var _loc := {}                      # localização em inglês (nomes oficiais quando não há tradução)    # por zip: nome -> [método, tam. comprimido, tam. real, crc, offset]
var _flag_re := RegEx.create_from_string("^[A-Za-z0-9]{3}\\.tga$")
var _high_re := RegEx.create_from_string("[\\x{80}-\\x{FF}]")
var _tok := RegEx.create_from_string("#[^\\n]*|\"[^\"]*\"|[{}=]|[^\\s{}=#\"]+")


static func has_import() -> bool:
	return FileAccess.file_exists(OUT_DIR + "/map.json") and FileAccess.file_exists(OUT_DIR + "/province_ids.png")


## Apaga o mapa importado (o jogo volta ao mapa padrão).
static func remove_import() -> void:
	for f in ["map.json", "province_ids.png", "rivers.png", "flags.png", "icons.png", "loc.txt"] + MAP_TEXTURES:
		if FileAccess.file_exists(OUT_DIR + "/" + f):
			DirAccess.remove_absolute(OUT_DIR + "/" + f)
	for u in UI_TEXTURES:
		if FileAccess.file_exists(OUT_DIR + "/ui/%s.png" % u[0]):
			DirAccess.remove_absolute(OUT_DIR + "/ui/%s.png" % u[0])
	_remove_tree(OUT_DIR + "/gui")
	_remove_tree(OUT_DIR + "/eu4data")
	_remove_tree(OUT_DIR + "/gfx")


static func _remove_tree(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		_remove_tree(dir + "/" + d)
	DirAccess.remove_absolute(dir)


# ------------------------------------------------------------------ fontes (pasta ou .zip)
## Adiciona uma pasta (a do jogo ou qualquer subpasta) ou um .zip. Retorna quantos arquivos úteis achou.
func add_source(path: String) -> int:
	var before := _index.size()
	if path.get_extension().to_lower() == "zip":
		var entries := _zip_index(path)
		if entries.is_empty():
			return 0
		_zips.append(FileAccess.open(path, FileAccess.READ))
		_zip_entries.append(entries)
		for f in entries:
			var rel := _rel(f)
			if rel != "":
				_index[rel] = [_zips.size() - 1, f]
	elif DirAccess.dir_exists_absolute(path):
		_walk(path.rstrip("/\\"), 0)
	return _index.size() - before


func _walk(dir: String, depth: int) -> void:
	if depth > 6:
		return
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		var full := dir + "/" + f
		var rel := _rel(full)
		if rel != "":
			_index[rel] = [-1, full]
	for sub in d.get_directories():
		var low: String = sub.to_lower()
		# não desce em pastas grandes que não interessam
		if low in ["sound", "music", "dlc", "launcher", "gui", "fonts", "shaders", "patchnotes"] or (low == "assets"
				and not dir.to_lower().ends_with("interface")):    # interface/assets: definições dos modelos
			continue
		if low == "gfx":             # do gfx/ só interessam as bandeiras e os ícones da interface
			for s2 in DirAccess.get_directories_at(dir + "/" + sub):
				if s2.to_lower() in ["flags", "interface", "fonts", "cursors", "mapitems", "loadingscreens", "entities"]:
					_walk(dir + "/" + sub + "/" + s2, depth + 1)
				elif s2.to_lower() == "models":     # só os modelos das unidades
					for s3 in DirAccess.get_directories_at(dir + "/" + sub + "/" + s2):
						if s3.to_lower() in ["units", "mapitems"]:
							_walk(dir + "/" + sub + "/" + s2 + "/" + s3, depth + 2)
			continue
		_walk(dir + "/" + sub, depth + 1)


## Caminho relativo à pasta do jogo ("map/definition.csv"), ou "" se o arquivo não interessa.
func _rel(p: String) -> String:
	p = p.replace("\\", "/")
	# bandeiras: gfx/flags/TAG.tga (ou flags/TAG.tga num .zip da pasta gfx)
	if p.get_extension().to_lower() == "tga" and (p.begins_with("flags/") or p.contains("/flags/")) \
			and _flag_re.search(p.get_file()) != null:
		return "gfx/flags/" + p.get_file().get_basename().to_upper() + ".tga"
	# ícones: gfx/interface/... (.dds/.tga, em minúsculas) e os sprites das interface/*.gfx
	var low := p.to_lower()
	# telas (interface/*.gui) e fontes (gfx/fonts/*.fnt + página .tga/.dds)
	if low.get_extension() == "gui" and (low.begins_with("interface/") or low.contains("/interface/")):
		return "interface/" + p.get_file()
	if low.get_extension() in ["fnt", "tga", "dds"] and (low.begins_with("fonts/") or low.contains("/fonts/")):
		return "gfx/fonts/" + low.get_file()
	if low.get_extension() == "gfx" and (low.begins_with("interface/") or low.contains("/interface/")):
		var j := 0 if low.begins_with("interface/") else low.rfind("/interface/") + 1
		return p.substr(j)
	# modelos das unidades (gfx/models/units: .mesh/.anim/.dds/.asset) e entidades (gfx/entities/*.asset)
	if low.get_extension() in ["mesh", "anim", "dds", "asset"]:
		for sub in ["gfx/models/units/", "gfx/models/mapitems/", "gfx/entities/"]:
			if low.begins_with(sub):
				return low
			if low.contains("/" + sub):
				return low.substr(low.rfind("/" + sub) + 1)
	# cursores (gfx/cursors: .png + .cur/.ani) e elementos do mapa (gfx/mapitems)
	for sub in ["cursors", "mapitems", "loadingscreens"]:
		var ok_ext: Array = {"cursors": ["png", "cur", "ani"], "mapitems": ["dds"],
				"loadingscreens": ["dds", "bmp", "tga"]}[sub]
		if low.get_extension() in ok_ext:
			if low.begins_with("gfx/%s/" % sub):
				return low
			if low.contains("/gfx/%s/" % sub):
				return low.substr(low.rfind("/gfx/%s/" % sub) + 1)
			if low.begins_with("%s/" % sub):         # .zip feito da própria pasta gfx
				return "gfx/" + low
	if low.get_extension() in ["dds", "tga"] and (low.begins_with("gfx/interface/") or low.contains("/gfx/interface/")
			or low.begins_with("interface/")):
		if low.begins_with("interface/"):     # .zip feito da própria pasta gfx
			return "gfx/" + low
		return low.substr(0 if low.begins_with("gfx/interface/") else low.find("/gfx/interface/") + 1)
	var best := -1
	for t in TOPS:
		var i := 0
		while true:
			i = p.find(t, i)
			if i < 0:
				break
			if i == 0 or p[i - 1] == "/":
				if best < 0 or i < best:
					best = i
				break
			i += 1
	var rel := p.substr(best) if best >= 0 else ""
	if rel == "" and p.get_file() in MAP_FILES:
		rel = "map/" + p.get_file()        # arquivo solto (ex.: um .zip só com provinces.bmp)
	if rel.begins_with("map/terrain/") and rel.get_extension().to_lower() == "dds" \
			and (rel.get_file().to_lower().begins_with("colormap_")
			or rel.get_file().to_lower() in ["map_overlay_tile.dds", "fogofwar.dds", "atlas0.dds", "atlas_normal0.dds",
			"underwater_terrain.dds", "noise-2d.dds", "reflection.dds", "border0.dds", "border1.dds", "border2.dds", "riversurface_diffuse.dds", "riverbottom_diffuse.dds", "occupation.dds"]):
		return "map/terrain/" + rel.get_file().to_lower()
	if rel.begins_with("map/"):
		# os arquivos do mapa usados e todos os .txt/.map da pasta (posições, ventos, estações...)
		var ok := rel.get_file() in MAP_FILES or rel.get_extension().to_lower() in ["txt", "map"]
		return rel if ok and rel.count("/") == 1 else ""
	# todos os scripts (common, history, events, decisions, missions)
	for top in SCRIPT_TOPS:
		if rel.begins_with(top + "/") and rel.to_lower().ends_with(".txt"):
			return rel
	if rel.begins_with("common/defines/") and rel.to_lower().ends_with(".lua"):
		return rel
	if rel.begins_with("localisation/") and rel.ends_with("_l_english.yml"):
		return rel
	if rel == "common/technology.txt" or rel == "common/defines.lua":
		return rel
	return ""


func _list(prefix: String) -> PackedStringArray:
	var out := PackedStringArray()
	for k in _index:
		if (k as String).begins_with(prefix):
			out.append(k)
	out.sort()
	return out


func _bytes(rel: String) -> PackedByteArray:
	var e: Array = _index[rel]
	if e[0] < 0:
		return FileAccess.get_file_as_bytes(e[1])
	return _zip_read(e[0], e[1])


# ------------------------------------------------------------------ leitura de .zip
# O ZIPReader do Godot procura o arquivo do começo do índice a cada leitura (milhares de
# arquivos de history/ levam ~40 s); aqui o índice central é lido uma vez só.

## Índice central do zip: nome -> [método, tamanho comprimido, tamanho real, crc32, offset do cabeçalho local].
func _zip_index(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var flen := f.get_length()
	var tail_len := mini(flen, 65557)
	f.seek(flen - tail_len)
	var tail := f.get_buffer(tail_len)
	var eocd := -1
	for i in range(tail_len - 22, -1, -1):
		if tail[i] == 0x50 and tail[i + 1] == 0x4B and tail[i + 2] == 0x05 and tail[i + 3] == 0x06:
			eocd = i
			break
	if eocd < 0:
		return {}
	var cd_size := tail.decode_u32(eocd + 12)
	var cd_off := tail.decode_u32(eocd + 16)
	if cd_off == 0xFFFFFFFF or cd_off + cd_size > flen:
		return {}       # zip64 (> 4 GB) não é suportado
	f.seek(cd_off)
	var cd := f.get_buffer(cd_size)
	var out := {}
	var o := 0
	while o + 46 <= cd.size() and cd.decode_u32(o) == 0x02014B50:
		var nlen := cd.decode_u16(o + 28)
		var name := cd.slice(o + 46, o + 46 + nlen).get_string_from_utf8()
		if not name.ends_with("/"):
			out[name] = [cd.decode_u16(o + 10), cd.decode_u32(o + 20), cd.decode_u32(o + 24),
					cd.decode_u32(o + 16), cd.decode_u32(o + 42)]
		o += 46 + nlen + cd.decode_u16(o + 30) + cd.decode_u16(o + 32)
	return out


func _zip_read(zi: int, name: String) -> PackedByteArray:
	var f := _zips[zi]
	var e: Array = _zip_entries[zi][name]
	f.seek(e[4])
	var head := f.get_buffer(30)
	if head.size() < 30 or head.decode_u32(0) != 0x04034B50:
		return PackedByteArray()
	f.seek(e[4] + 30 + head.decode_u16(26) + head.decode_u16(28))
	var raw := f.get_buffer(e[1])
	if e[0] == 0:
		return raw          # guardado sem compressão
	if e[0] != 8:
		return PackedByteArray()
	# DEFLATE puro: embrulha como gzip (cabeçalho + dados + crc32 + tamanho) para o Godot descomprimir
	var gz := PackedByteArray([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF])
	gz.append_array(raw)
	var trailer := PackedByteArray()
	trailer.resize(8)
	trailer.encode_u32(0, e[3])
	trailer.encode_u32(4, e[2])
	gz.append_array(trailer)
	if e[2] == 0:
		return PackedByteArray()
	return gz.decompress(e[2], FileAccess.COMPRESSION_GZIP)


## Texto: UTF-8 se tiver BOM (localização), senão Latin-1/cp1252 (resto dos arquivos do EU4).
func _text(rel: String) -> String:
	var b := _bytes(rel)
	if b.size() >= 3 and b[0] == 0xEF and b[1] == 0xBB and b[2] == 0xBF:
		return b.slice(3).get_string_from_utf8()
	var s := b.get_string_from_ascii()          # Latin-1
	var high: Array[int] = []
	for m in _high_re.search_all(s):
		high.append(m.get_start())
	if high.is_empty():
		return s                                # só ASCII
	if _is_utf8(b, high):
		return b.get_string_from_utf8()         # alguns arquivos são UTF-8 sem BOM
	for code in CP1252:                         # 0x80-0x9F do cp1252 (š, œ, ž, aspas...)
		var ch := String.chr(code)
		if s.contains(ch):
			s = s.replace(ch, String.chr(CP1252[code]))
	return s


## Os bytes >= 0x80 (posições `high`) formam sequências UTF-8 válidas?
func _is_utf8(b: PackedByteArray, high: Array[int]) -> bool:
	var k := 0
	while k < high.size():
		var i := high[k]
		var c := b[i]
		var n := 0
		if c >= 0xC2 and c <= 0xDF:
			n = 1
		elif c >= 0xE0 and c <= 0xEF:
			n = 2
		elif c >= 0xF0 and c <= 0xF4:
			n = 3
		else:
			return false
		for j in range(1, n + 1):
			if k + j >= high.size() or high[k + j] != i + j or b[i + j] > 0xBF:
				return false
		k += n + 1
	return true


func _set_status(s: String) -> void:
	_mutex.lock()
	status = s
	_mutex.unlock()


func get_status() -> String:
	_mutex.lock()
	var s := status
	_mutex.unlock()
	return s


# ------------------------------------------------------------------ parser de script Paradox
## Lista de [chave, valor]; valor = String ou Array (bloco). Itens soltos têm chave "".
func _parse(text: String) -> Array:
	var toks := PackedStringArray()
	for m in _tok.search_all(text):
		var t := m.get_string()
		if not t.begins_with("#"):
			toks.append(t)
	var pos := [0]
	return _block(toks, pos)


func _block(toks: PackedStringArray, pos: Array) -> Array:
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
				if pos[0] < n and toks[pos[0]] == "{":      # ex.: color = rgb { 1 2 3 }
					pos[0] += 1
					v = _block(toks, pos)
			items.append([t.trim_prefix("\"").trim_suffix("\""), v])
		else:
			items.append(["", t.trim_prefix("\"").trim_suffix("\"")])
	return items


func _date(k: String) -> int:
	var p := k.split(".")
	if p.size() != 3 or not (p[0].is_valid_int() and p[1].is_valid_int() and p[2].is_valid_int()):
		return -1
	return int(p[0]) * 10000 + int(p[1]) * 100 + int(p[2])


## País no dia de início: governo, reformas, grupo tecnológico, cultura principal e aceitas, religião,
## capital, posto, foco nacional, monarca e herdeiro (blocos datados até a data).
func _country_history(items: Array) -> Dictionary:
	var seq := []
	var dated := []
	for kv in items:
		if kv[0] == "":
			continue
		var d := _date(kv[0])
		if d >= 0 and kv[1] is Array:
			dated.append([d, kv[1]])
		else:
			seq.append(kv)
	dated.sort_custom(func(a, b): return a[0] < b[0])
	for e in dated:
		if e[0] <= CUTOFF:
			for kv in e[1]:
				if kv[0] != "":
					seq.append(kv)
	var h := {"reforms": [], "accepted_cultures": []}
	var keys := {"government": "government", "technology_group": "tech_group", "primary_culture": "primary_culture",
			"religion": "religion", "capital": "capital", "national_focus": "national_focus"}
	for kv in seq:
		var k: String = kv[0]
		var v = kv[1]
		if v is String:
			if keys.has(k):
				h[keys[k]] = v
			elif k == "government_rank" and (v as String).is_valid_int():
				h["rank"] = int(v)
			elif k == "add_government_reform" and not (v in h["reforms"]):
				h["reforms"].append(v)
			elif k == "add_accepted_culture" and not (v in h["accepted_cultures"]):
				h["accepted_cultures"].append(v)
			elif k == "remove_accepted_culture":
				h["accepted_cultures"].erase(v)
			elif k == "elector":
				if v == "yes":
					h["elector"] = true
				else:
					h.erase("elector")
			elif k == "mercantilism" and (v as String).is_valid_float():
				h["mercantilism"] = _int_if_whole(float(v))
			elif k == "add_prestige" and (v as String).is_valid_float():
				h["prestige"] = _int_if_whole(float(h.get("prestige", 0)) + float(v))
		elif k in ["monarch", "heir"] and v is Array:
			var person := {}
			for x in v:
				if x[0] in ["name", "dynasty", "birth_date"] and x[1] is String:
					person[x[0]] = x[1]
				elif x[0] in ["adm", "dip", "mil"] and x[1] is String and (x[1] as String).is_valid_int():
					person[x[0]] = int(x[1])
			h[k] = person
			if k == "monarch" and h.has("heir") and h["heir"].get("name") == person.get("name"):
				h.erase("heir")     # o herdeiro virou o monarca
	return h


## Estado no dia de início: chaves de topo + blocos datados até a data, em ordem.
func _state_at(items: Array) -> Dictionary:
	var st := {}
	var dated := []
	for kv in items:
		if kv[0] == "":
			continue
		var d := _date(kv[0])
		if d >= 0 and kv[1] is Array:
			dated.append([d, kv[1]])
		else:
			st[kv[0]] = kv[1]
	dated.sort_custom(func(a, b): return a[0] < b[0])
	for e in dated:
		if e[0] <= CUTOFF:
			for kv in e[1]:
				if kv[0] == "":
					continue
				if (kv[0] as String).begins_with("add_base_") and kv[1] is String:
					# add_base_tax = 1 etc.: soma ao valor base (base_tax)
					var base: String = (kv[0] as String).substr(4)
					st[base] = str(float(str(st.get(base, "0"))) + float(kv[1]))
				else:
					st[kv[0]] = kv[1]
	return st


func _ids_in_block(text: String, name: String) -> Dictionary:
	var out := {}
	var m := RegEx.create_from_string(name + "\\s*=\\s*(?:LIST\\s*)?\\{([^}]*)\\}").search(text)
	if m == null:
		return out
	var body := RegEx.create_from_string("#[^\\n]*").sub(m.get_string(1), "", true)
	for r in RegEx.create_from_string("RANGE\\s*\\{\\s*(\\d+)\\s+(\\d+)\\s*\\}").search_all(body):
		for i in range(int(r.get_string(1)), int(r.get_string(2)) + 1):
			out[i] = true
	body = RegEx.create_from_string("RANGE\\s*\\{[^}]*\\}").sub(body, "", true)
	for x in RegEx.create_from_string("\\d+").search_all(body):
		out[int(x.get_string())] = true
	return out


static func hashed_color(key: String) -> Array:
	var h := key.md5_buffer()
	var c := Color.from_hsv(h[0] / 255.0, 0.45 + 0.3 * h[1] / 255.0, 0.55 + 0.35 * h[2] / 255.0)
	return [int(c.r * 255), int(c.g * 255), int(c.b * 255)]


# ------------------------------------------------------------------ importação
## Para rodar numa Thread: faz tudo e preenche error/done.
func run() -> void:
	error = _import()
	done = true


func _import() -> String:
	var missing := []
	for need in ["map/provinces.bmp", "map/definition.csv", "map/default.map"]:
		if not _index.has(need):
			missing.append(need)
	if _list("history/provinces/").is_empty():
		missing.append("history/provinces/")
	if not missing.is_empty():
		return "Faltam arquivos do EU4: " + ", ".join(missing)

	# ---- definições de províncias
	_set_status("Lendo definition.csv...")
	var defs := {}                  # id -> nome
	var key_to_id := {}             # cor RGB (int) -> id
	var max_id := 0
	for line in _text("map/definition.csv").split("\n"):
		var p := line.strip_edges().split(";")
		if p.size() < 4 or not p[0].is_valid_int() or int(p[0]) == 0:
			continue
		var pid := int(p[0])
		defs[pid] = p[4] if p.size() > 4 else ""
		key_to_id[(int(p[1]) << 16) | (int(p[2]) << 8) | int(p[3])] = pid
		max_id = maxi(max_id, pid)
	var n_prov := max_id + 1
	var dmap := _text("map/default.map")
	var sea := _ids_in_block(dmap, "sea_starts")
	var lakes := _ids_in_block(dmap, "lakes")
	sea.merge(lakes)
	var climates := {}
	if _index.has("map/climate.txt"):
		var ct := _text("map/climate.txt")
		for k in ["tropical", "arid", "arctic", "severe_winter", "impassable"]:
			for pid in _ids_in_block(ct, k):
				if not climates.has(pid):
					climates[pid] = {}
				climates[pid][k] = true

	# ---- provinces.bmp -> imagem de ids, vizinhos e centros (uma passada)
	_set_status("Lendo o mapa de províncias (provinces.bmp)...")
	var img := Image.new()
	if img.load_bmp_from_buffer(_bytes("map/provinces.bmp")) != OK:
		return "Não consegui ler map/provinces.bmp"
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	img = null
	var out := PackedByteArray()
	out.resize(w * h * 3)
	var prev_row := PackedInt32Array()
	prev_row.resize(w)
	var cur_row := PackedInt32Array()
	cur_row.resize(w)
	var pairs := {}
	var cnt := PackedFloat64Array()
	cnt.resize(n_prov)
	var sx := PackedFloat64Array()
	sx.resize(n_prov)
	var sy := PackedFloat64Array()
	sy.resize(n_prov)
	var o := 0
	for y in h:
		if y % 128 == 0:
			_set_status("Convertendo províncias... %d%%" % (100 * y / h))
		var prev_key := -1
		var pid := 0
		var run_x := 0
		for x in w:
			var key: int = (data[o] << 16) | (data[o + 1] << 8) | data[o + 2]
			if key != prev_key:
				var nid: int = key_to_id.get(key, 0)
				if prev_key >= 0:
					if nid != pid:
						pairs[mini(pid, nid) * 65536 + maxi(pid, nid)] = true
					var ln := x - run_x
					cnt[pid] += ln
					sx[pid] += ln * (run_x + x - 1) * 0.5
					sy[pid] += ln * y
				pid = nid
				prev_key = key
				run_x = x
			if y > 0 and prev_row[x] != pid:
				var q: int = prev_row[x]
				pairs[mini(pid, q) * 65536 + maxi(pid, q)] = true
			cur_row[x] = pid
			out[o] = pid & 255
			out[o + 1] = pid >> 8
			o += 3
		var ln2 := w - run_x
		cnt[pid] += ln2
		sx[pid] += ln2 * (run_x + w - 1) * 0.5
		sy[pid] += ln2 * y
		var tmp := prev_row
		prev_row = cur_row
		cur_row = tmp
	data = PackedByteArray()
	var neigh := []
	neigh.resize(n_prov)
	for i in n_prov:
		neigh[i] = []
	for k in pairs:
		var a: int = k / 65536
		var b: int = k % 65536
		neigh[a].append(b)
		neigh[b].append(a)

	# ---- relevo (heightmap.bmp, amostrado a cada 2 px) para o terreno
	var hsum := PackedFloat64Array()
	var hsq := PackedFloat64Array()
	var hcnt := PackedFloat64Array()
	var has_height := false
	if _index.has("map/heightmap.bmp"):
		_set_status("Lendo o relevo (heightmap.bmp)...")
		var him := Image.new()
		if him.load_bmp_from_buffer(_bytes("map/heightmap.bmp")) == OK and him.get_width() == w and him.get_height() == h:
			him.convert(Image.FORMAT_L8)
			var hd := him.get_data()
			hsum.resize(n_prov)
			hsq.resize(n_prov)
			hcnt.resize(n_prov)
			for y in range(0, h, 2):
				for x in range(0, w, 2):
					var i := y * w + x
					var q: int = out[i * 3] | (out[i * 3 + 1] << 8)
					var v: float = hd[i]
					hsum[q] += v
					hsq[q] += v * v
					hcnt[q] += 1
			has_height = true

	# ---- terreno do próprio EU4 (terrain.txt + terrain.bmp + trees.bmp) e rios
	var terrains := []
	var terrain_of := _eu4_terrain(out, w, h, n_prov, terrains)
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	if FileAccess.file_exists(OUT_DIR + "/rivers.png"):
		DirAccess.remove_absolute(OUT_DIR + "/rivers.png")
	var river_vec := []
	if _index.has("map/rivers.bmp"):
		_set_status("Lendo os rios (rivers.bmp)...")
		var rv := _bmp8("map/rivers.bmp")
		if not rv.is_empty() and rv[0] == w and rv[1] == h:
			# índice da paleta (< 254 = rio; 254 = terra; 255 = mar), o shader lê direto
			Image.create_from_data(w, h, false, Image.FORMAT_L8, rv[2]).save_png(OUT_DIR + "/rivers.png")
			_set_status("Rios em linhas...")
			river_vec = _river_lines(rv[2], w, h)
	_set_status("Texturas do mapa (relevo, altitude, terreno)...")
	var map_tex := _map_textures(w, h)

	_set_status("Gravando o mapa...")
	var idimg := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, out)
	if idimg.save_png(OUT_DIR + "/province_ids.png") != OK:
		return "Não consegui gravar " + OUT_DIR + "/province_ids.png"
	idimg = null
	out = PackedByteArray()

	# ---- construções (common/buildings)
	var buildings := _buildings()
	var bids := {}
	for b in buildings:
		bids[b["id"]] = true

	# ---- história das províncias (dono, cultura, religião, desenvolvimento)
	var owner := {}
	var culture := {}
	var religion := {}
	var dev := {}
	var dev_parts := {}             # id -> [imposto, produção, efetivo]
	var goods := {}
	var prov_buildings := {}
	var hre := {}                   # províncias do Sacro Império em 1444
	var cores := {}                 # pid -> núcleos (gravados quando há algum de outro país que não o dono)
	var claims := {}                # pid -> reivindicações
	var autonomy := {}              # pid -> autonomia local em 1444 (add_local_autonomy do histórico)
	var prov_mods := {}             # pid -> modificadores permanentes (estuários, sound_toll...)
	var cot := {}                   # centro de comércio (nível)
	var files := _list("history/provinces/")
	for fi in files.size():
		if fi % 200 == 0:
			_set_status("Lendo a história das províncias... %d/%d" % [fi, files.size()])
		var f: String = files[fi]
		var m := RegEx.create_from_string("^\\s*(\\d+)").search(f.get_file())
		if m == null:
			continue
		var pid := int(m.get_string(1))
		if not defs.has(pid):
			continue
		var items := _parse(_text(f))
		var st := _state_at(items)
		var cc := _core_claims(items)
		if not cc[0].is_empty():
			cores[pid] = cc[0]
		if not cc[1].is_empty():
			claims[pid] = cc[1]
		if float(cc[2]) > 0.0:
			autonomy[pid] = float(cc[2])
		if not (cc[3] as Array).is_empty():
			prov_mods[pid] = cc[3]
		if st.get("owner") is String and st["owner"] != "":
			owner[pid] = st["owner"]
		if st.get("culture") is String:
			culture[pid] = st["culture"]
		if st.get("religion") is String:
			religion[pid] = st["religion"]
		if st.get("hre") is String and st["hre"] == "yes":
			hre[pid] = true
		if st.get("trade_goods") is String:
			goods[pid] = st["trade_goods"]
		var parts := []
		for k in ["base_tax", "base_production", "base_manpower"]:
			parts.append(int(round(float(str(st.get(k, "0"))))))
		dev_parts[pid] = parts
		var have := []
		for b in bids:
			if st.get(b) is String and st[b] == "yes":
				have.append(b)
		if not have.is_empty():
			prov_buildings[pid] = have
		var c := int(float(str(st.get("center_of_trade", "0"))))
		if c > 0:
			cot[pid] = c
		dev[pid] = parts[0] + parts[1] + parts[2]

	# ---- localização (opcional)
	_set_status("Lendo países e culturas...")
	var loc := {}
	var loc_re := RegEx.create_from_string("(?m)^\\s*([A-Za-z0-9_.\\-]+):\\d*\\s+\"(.*)\"\\s*$")   # chaves com ponto: títulos de eventos
	for f in _list("localisation/"):
		for m in loc_re.search_all(_text(f)):
			if not loc.has(m.get_string(1)):
				loc[m.get_string(1)] = m.get_string(2)
	# a localização inteira vai para user://eu4/loc.txt (o jogo usa nos nomes e nas telas)
	var lkeys := loc.keys()
	lkeys.sort()
	var lines := PackedStringArray()
	for k in lkeys:
		lines.append("%s\t%s" % [k, (loc[k] as String).replace("\t", " ")])
	var lf := FileAccess.open(OUT_DIR + "/loc.txt", FileAccess.WRITE)
	if lf:
		lf.store_string("\n".join(lines) + ("\n" if not lines.is_empty() else ""))
		lf.close()

	# ---- países
	var tags := {}
	for f in _list("common/country_tags/"):
		for m in RegEx.create_from_string("(?m)^\\s*([A-Z0-9]{3})\\s*=\\s*\"([^\"]+)\"").search_all(_text(f)):
			tags[m.get_string(1)] = m.get_string(2).replace("\\", "/")
	var file_names := {}
	var hist_country := {}
	var camel := RegEx.create_from_string("(?<=[a-z])(?=[A-Z])")
	for f in _list("history/countries/"):
		var m := RegEx.create_from_string("^\\s*([A-Z0-9]{3})\\s*-\\s*(.+?)\\.txt$").search(f.get_file())
		if m:
			file_names[m.get_string(1)] = camel.sub(m.get_string(2).strip_edges(), " ", true)
			hist_country[m.get_string(1)] = f
	var used := {}
	for t in owner.values():
		used[t] = true
	var used_tags := used.keys()
	used_tags.sort()
	if used_tags.size() > 65535:
		return "Países demais (%d)." % used_tags.size()
	var first_prov := {}
	var owned_ids := owner.keys()
	owned_ids.sort()
	for pid in owned_ids:
		if not first_prov.has(owner[pid]):
			first_prov[owner[pid]] = pid
	var countries := []
	for tag in used_tags:
		var color := hashed_color(tag)
		var rel := "common/" + str(tags.get(tag, ""))
		if tags.has(tag) and _index.has(rel):
			for kv in _parse(_text(rel)):
				if kv[0] == "color" and kv[1] is Array:
					var vals := []
					for x in kv[1]:
						if x[0] == "" and str(x[1]).is_valid_float():
							vals.append(float(x[1]))
					if vals.size() >= 3:
						if vals[0] <= 1.0 and vals[1] <= 1.0 and vals[2] <= 1.0:
							vals = [vals[0] * 255, vals[1] * 255, vals[2] * 255]
						color = [int(vals[0]), int(vals[1]), int(vals[2])]
					break
		var capital: int = first_prov.get(tag, 1)
		var hist := {}
		if hist_country.has(tag):
			hist = _country_history(_parse(_text(hist_country[tag])))
			var c := str(hist.get("capital", ""))
			hist.erase("capital")
			if c.is_valid_int() and defs.has(int(c)):
				capital = int(c)
		var name: String = loc.get(tag, file_names.get(tag, tag))
		var country := {"tag": tag, "name": name, "color": color, "capital": capital}
		country.merge(hist)
		countries.append(country)

	# tipos de governo (common/governments)
	var gov_pt: Dictionary = _json("res://data/governos_pt.json").get("governos", {})
	var governments := []
	for f in _list("common/governments/"):
		for g in _parse(_text(f)):
			if g[1] is Array:
				for kv in g[1]:
					if kv[0] == "reform_levels":
						governments.append({"id": g[0], "name": gov_pt.get(g[0], pretty_key(g[0]))})
						break

	# ---- culturas (grupos de common/cultures, se houver)
	var groups := {}
	for f in _list("common/cultures/"):
		for g in _parse(_text(f)):
			if g[1] is Array:
				for c in g[1]:
					if c[1] is Array and not (c[0] in ["graphical_culture", "male_names", "female_names", "dynasty_names", ""]):
						groups[c[0]] = g[0]
	var cult_ids := {}
	for c in culture.values():
		cult_ids[c] = true
	var cult_list := cult_ids.keys()
	cult_list.sort()
	var cultures := []
	for cid in cult_list:
		var g: String = groups.get(cid, "")
		var col := hashed_color(g if g != "" else cid)
		if g != "":     # mesma família de cor dentro do grupo
			var k := (cid as String).md5_buffer()
			var base := Color8(col[0], col[1], col[2])
			var c2 := Color.from_hsv(fposmod(base.h + (k[0] - 128) / 2600.0, 1.0),
					clampf(base.s + (k[1] - 128) / 900.0, 0.3, 1.0), clampf(base.v + (k[2] - 128) / 700.0, 0.4, 1.0))
			col = [int(c2.r * 255), int(c2.g * 255), int(c2.b * 255)]
		cultures.append({"id": cid, "name": loc.get(cid, (cid as String).capitalize()),
				"group": (loc.get(g, g.capitalize()) if g != "" else ""), "color": col})

	# ---- religiões (grupos e cores de common/religions; nomes em português de data/religioes_pt.json)
	var rel_group := {}
	var religions := _religions(religion.values(), loc, rel_group)
	var trade_goods := _trade_goods(goods.values(), loc)
	var node_of := {}
	var trade_nodes := _trade_nodes(loc, node_of)

	# ---- geografia (áreas, regiões, super-regiões, continentes) e estreitos
	_loc = loc
	var geo := _geography()
	var tech_groups := []
	var technologies := _technologies(buildings, tech_groups)
	var units := _units(technologies)
	var national_ideas := []
	var idea_groups := _ideas(countries, groups, rel_group, national_ideas)
	var advisors := []
	var advisor_types := _advisors(defs, advisors)
	var trade := _trade()
	var inst_raw := _institutions()
	var dip := _diplomacy()
	var wars := _wars()
	var tag_set := {}
	for c in countries:
		tag_set[c["tag"]] = true
	var diplomacy := []
	for r in dip[0]:
		if tag_set.has(r["first"]) and tag_set.has(r["second"]):
			diplomacy.append(r)
	var emperor: String = dip[1] if tag_set.has(dip[1]) else ""
	var celestial: String = dip[2] if tag_set.has(dip[2]) else ""
	var institutions := []
	for e in inst_raw:
		institutions.append(e[0])
	var country_of := {}
	for c in countries:
		country_of[c["tag"]] = c
	var adjacencies := []
	if _index.has("map/adjacencies.csv"):
		for line in _text("map/adjacencies.csv").split("\n"):
			var q := line.split(";")
			if q.size() >= 4 and q[0].is_valid_int() and q[1].is_valid_int() and int(q[0]) > 0 and int(q[1]) > 0:
				adjacencies.append({"from": int(q[0]), "to": int(q[1]), "type": q[2],
						"through": int(q[3]) if q[3].is_valid_int() else -1})

	# ---- map.json
	_set_status("Gravando os dados...")
	var extra_flags := _make_flags(countries)
	_make_ui()
	_make_gui()
	_extra_gfx()
	var icons := _make_icons(trade_goods, religions, institutions, advisor_types, buildings, idea_groups,
			national_ideas)
	var provinces := []
	for pid in n_prov:
		var c := cnt[pid]
		var center := [round(sx[pid] / maxf(c, 1.0) * 10) / 10.0, round(sy[pid] / maxf(c, 1.0) * 10) / 10.0]
		if pid == 0:
			provinces.append({"id": 0, "name": "—", "sea": true, "owner": "", "terrain": "mar",
					"development": 0, "center": center, "neighbors": neigh[0]})
			continue
		var is_sea := sea.has(pid)
		var nm: String = loc.get("PROV%d" % pid, "")
		if nm == "":
			nm = defs.get(pid, "")
			if nm == "" or nm == "x":
				nm = "Província %d" % pid
		var prov := {"id": pid, "name": nm, "sea": is_sea, "owner": "" if is_sea else owner.get(pid, ""),
				"terrain": "mar", "development": 0, "center": center, "neighbors": neigh[pid]}
		if not is_sea:
			var hm := -1.0
			var hs := 0.0
			if has_height and hcnt[pid] > 0:
				hm = hsum[pid] / hcnt[pid]
				hs = sqrt(maxf(hsq[pid] / hcnt[pid] - hm * hm, 0.0))
			if terrain_of.has(pid) and not climates.get(pid, {}).has("impassable"):
				prov["terrain"] = terrain_of[pid]
			else:
				prov["terrain"] = _terrain(climates.get(pid, {}), hm, hs)
			prov["development"] = dev.get(pid, 0)
			prov["base_development"] = prov["development"]
			prov["culture"] = culture.get(pid, "")
			prov["religion"] = religion.get(pid, "")
			prov["trade_goods"] = goods.get(pid, "")
			var parts: Array = dev_parts.get(pid, [0, 0, 0])
			prov["base_tax"] = parts[0]
			prov["base_production"] = parts[1]
			prov["base_manpower"] = parts[2]
			if prov_buildings.has(pid):
				prov["buildings"] = prov_buildings[pid]
			if cot.has(pid):
				prov["center_of_trade"] = cot[pid]
			if hre.has(pid):
				prov["hre"] = true
			for t in cores.get(pid, []):
				if t != owner.get(pid, ""):
					prov["cores"] = cores[pid]
					break
			if claims.has(pid):
				prov["claims"] = claims[pid]
			if autonomy.has(pid):
				prov["local_autonomy"] = autonomy[pid]
			if prov_mods.has(pid):
				prov["modifiers"] = prov_mods[pid]
			var coastal := false
			for q in neigh[pid]:
				if sea.has(q) and not lakes.has(q):      # os lagos não deixam a província costeira (EU4)
					coastal = true
					break
			prov["coastal"] = coastal
		if node_of.has(pid):
			prov["trade_node"] = node_of[pid]
		for k in ["area", "region", "superregion", "continent"]:
			if geo[k + "_of"].has(pid):
				prov[k] = geo[k + "_of"][pid]
		if not is_sea and not inst_raw.is_empty():
			var pctx := prov.duplicate()
			pctx["culture_group"] = groups.get(prov.get("culture", ""), "")
			var owner_c: Variant = country_of.get(prov["owner"], null)
			var have := []
			for e in inst_raw:
				if e[1] == null:
					continue
				var ok := true
				for x in e[1]:
					if x[0] != "" and not _eval_province(x[0], x[1], pctx, owner_c):
						ok = false
						break
				if ok:
					have.append(e[0]["id"])
			if not have.is_empty():
				prov["institutions"] = have
		provinces.append(prov)
	var cbw := _casus_belli()
	var f := FileAccess.open(OUT_DIR + "/map.json", FileAccess.WRITE)
	if f == null:
		return "Não consegui gravar " + OUT_DIR + "/map.json"
	f.store_string(JSON.stringify({"width": w, "height": h, "countries": countries, "cultures": cultures,
			"religions": religions, "trade_goods": trade_goods, "trade_nodes": trade_nodes, "buildings": buildings,
			"terrains": terrains, "areas": geo["areas"], "regions": geo["regions"], "superregions": geo["superregions"],
			"continents": geo["continents"], "adjacencies": adjacencies, "governments": governments,
			"technologies": technologies, "tech_groups": tech_groups, "units": units,
			"idea_groups": idea_groups, "national_ideas": national_ideas,
			"advisor_types": advisor_types, "advisors": advisors,
			"centers_of_trade": trade[0], "trade_rules": trade[1], "opinion_modifiers": _opinions(),
			"casus_belli": cbw[0], "war_goals": cbw[1], "diplomacy_data": _diplomacy_data(), "map_textures": map_tex, "rivers": river_vec,
			"institutions": institutions, "diplomacy": diplomacy, "emperor": emperor,
			"celestial_emperor": celestial, "wars": wars, "icons": icons, "extra_flags": extra_flags,
			"provinces": provinces}))
	f.close()
	var err := _all_data()
	if err != "":
		return err
	_set_status("Pronto: %d províncias, %d países em 11/11/1444." % [defs.size(), countries.size()])
	return ""


## Nós de comércio {id, name, color, location, inland, end, outgoing: [{to, path}]} de common/tradenodes;
## preenche node_of (província -> nó). Nomes de data/nos_comercio_pt.json.
func _trade_nodes(loc: Dictionary, node_of: Dictionary) -> Array:
	var pt := _json("res://data/nos_comercio_pt.json")
	var out := []
	for f in _list("common/tradenodes/"):
		for n in _parse(_text(f)):
			if not (n[1] is Array):
				continue
			var nid: String = n[0]
			var node := {"id": nid, "name": pt.get(nid, loc.get(nid, nid.capitalize())), "color": hashed_color(nid),
					"location": 0, "inland": false, "end": false, "outgoing": []}
			for kv in n[1]:
				match kv[0]:
					"location":
						if str(kv[1]).is_valid_int():
							node["location"] = int(kv[1])
					"color":
						var col := _numbers(kv[1])
						if col.size() >= 3:
							if col[0] <= 1.0 and col[1] <= 1.0 and col[2] <= 1.0:
								col = [col[0] * 255, col[1] * 255, col[2] * 255]
							node["color"] = [mini(255, int(col[0] + 0.5)), mini(255, int(col[1] + 0.5)),
									mini(255, int(col[2] + 0.5))]
					"inland", "end":
						node[kv[0]] = kv[1] is String and kv[1] == "yes"
					"outgoing":
						if kv[1] is Array:
							var to := ""
							var path := []
							for x in kv[1]:
								if x[0] == "name":
									to = str(x[1])
								elif x[0] == "path" and x[1] is Array:
									for y in x[1]:
										if y[0] == "" and str(y[1]).is_valid_int():
											path.append(int(y[1]))
							node["outgoing"].append({"to": to, "path": path})
					"members":
						if kv[1] is Array:
							for y in kv[1]:
								if y[0] == "" and str(y[1]).is_valid_int() and not node_of.has(int(y[1])):
									node_of[int(y[1])] = nid
			out.append(node)
	return out


## Construções de common/buildings: {id, name, cost, time, modifiers, replaces?, goods?, one_per_country?}.
func _buildings() -> Array:
	var pt: Dictionary = _json("res://data/construcoes_pt.json").get("nomes", {})
	var out := []
	var by_id := {}
	for f in _list("common/buildings/"):
		for bk in _parse(_text(f)):
			if not (bk[1] is Array):
				continue
			var b := {"id": bk[0], "name": pt.get(bk[0], (bk[0] as String).capitalize())}
			var mods := {}
			for kv in bk[1]:
				match kv[0]:
					"cost", "time":
						if str(kv[1]).is_valid_float():
							b[kv[0]] = _int_if_whole(float(kv[1]))
					"modifier":
						if kv[1] is Array:
							for m in kv[1]:
								if m[0] != "" and m[1] is String:
									if m[1] == "yes":
										mods[m[0]] = true
									elif (m[1] as String).is_valid_float():
										mods[m[0]] = _int_if_whole(float(m[1]))
									else:
										mods[m[0]] = m[1]
					"make_obsolete":
						if kv[1] is String:
							b["replaces"] = kv[1]
					"manufactory":
						if kv[1] is Array:
							var g := []
							for x in kv[1]:
								if x[0] == "":
									g.append(x[1])
							b["goods"] = g
					"one_per_country":
						if kv[1] is String and kv[1] == "yes":
							b["one_per_country"] = true
			b["modifiers"] = mods
			out.append(b)
			by_id[b["id"]] = b
	# manufaturas especiais herdam custo e tempo da "manufactory"
	for b in out:
		if b.has("goods") and not b.has("cost") and by_id.has("manufactory"):
			for k in ["cost", "time"]:
				if by_id["manufactory"].has(k):
					b[k] = by_id["manufactory"][k]
	return out


## Constantes de comércio do common/defines.lua e modificadores estáticos usados no comércio.
const TRADE_DEFINES := ["TRADE_CAPITAL_POWER", "TRADE_NON_CAPITAL_OFFICE", "TRADE_MERCHANT_PRESENT",
		"TRADE_ADDED_VALUE_MODIFER", "TRADE_PROPAGATE_DIVIDER", "TRADE_PROPAGATE_THRESHOLD", "TRADED_FRACTION_FOR_BONUS",
		"MERCHANT_MAX_POWER_BONUS", "MIN_RELATIONS_TO_ALLY", "IMPROVE_RELATION_SPEED", "INSULT_TRUST",
		"BASE_MP_TO_MANPOWER", "MAX_MANPOWER", "MIN_MONTHLY_MANPOWER", "PS_BOOST_STABILITY",
		"BREAK_MARRIAGE_STABILITY_PENALTY", "FORM_MARRIAGE_HIGHER_PRESTIGE", "FORM_MARRIAGE_HIGHER_LEGITIMACY",
		"INFANTRY_COST", "CAVALRY_COST", "ARTILLERY_COST", "INFANTRY_TIME", "CAVALRY_TIME", "ARTILLERY_TIME",
		"INFANTRY_SPEED", "LAND_MAINTENANCE_FACTOR", "LAND_TECH_MAINTENANCE_IMPACT",
		"LAND_FORCELIMIT_EXTRA_COST_FACTOR", "MONTHLY_REINFORCE", "STARTING_ARMY_SIZE",
		"INF_REGIMENT_MANPOWER_COST", "MIN_ARMY_MAINTENANCE",
		"BASE_COMBAT_WIDTH", "MAX_COMBAT_WIDTH", "DAYS_PER_PHASE", "COMBAT_DICE_SIDE", "WAR_LENGTH_DAMAGE_MODIFIER",
		"BATTLE_DAILY_MORALE_DAMAGE", "OVERRUN_FACTOR", "PRESTIGE_FROM_LAND", "MORALE_RECOVERY_SPEED",
		"MORALE_RECOVERY_SPEED_OWN_TERRITORY", "GARRISON_SIZE", "SIEGE_FORCE_NEEDED_MULTIPLIER", "DAYS_PER_SIEGE_PHASE",
		"SIEGE_WIN", "SIEGE_MEMORY", "SIEGE_ATTRITION", "SUPPLYLIMIT_BASE_MULTIPLIER", "WARSCORE_MAX_FROM_BATTLES",
		"SIEGE_BONUS_SUPPLIES_SHORTAGE", "SIEGE_BONUS_FOOD_SHORTAGE", "SIEGE_BONUS_WATER_SHORTAGE", "SIEGE_BONUS_DEFENDERS_DESERT"]
const TRADE_STATIC := [["development", "province_trade_power_value", "dev_trade_power"],
		["development", "local_missionary_strength", "dev_missionary_strength"],
		["coastal", "province_trade_power_modifier", "coastal_trade_power"],
		["mercantilism", "global_prov_trade_power_modifier", "mercantilism_trade_power"],
		["base_values", "merchants", "base_merchants"], ["core", "local_manpower_modifier", "core_manpower"]]
## Blocos inteiros de modificadores estáticos guardados em trade_rules["statics"] (efeitos numéricos).
const STATIC_BLOCKS := ["prestige", "emperor", "stability", "positive_stability", "negative_stability",
		"legitimacy", "num_of_marriages", "republican_tradition",
		"inverse_republican_tradition", "devotion", "development", "capital_city"]


## [centros de comércio, regras de comércio] (mesma saída do import_eu4.py).
func _trade() -> Array:
	var cots := []
	var cot_pt: Dictionary = _json("res://data/comercio_pt.json").get("centros", {})
	for f in _list("common/centers_of_trade/"):
		for kv in _parse(_text(f)):
			if not (kv[1] is Array):
				continue
			var d := {}
			for x in kv[1]:
				if x[0] != "" and not d.has(x[0]):
					d[x[0]] = x[1]
			if not (d.get("level", null) is String) or not (d["level"] as String).is_valid_float():
				continue
			var tp: Variant = 0
			if d.get("province_modifiers", null) is Array:
				for x in d["province_modifiers"]:
					if x[0] == "province_trade_power_value" and x[1] is String and (x[1] as String).is_valid_float():
						tp = _int_if_whole(float(x[1]))
						break
			cots.append({"id": kv[0], "name": cot_pt.get(kv[0], _loc.get(kv[0], pretty_key(kv[0]))), "level": int(float(d["level"])),
					"type": str(d.get("type", "")), "trade_power": tp})
	var rules := {}
	for f in _list("common/static_modifiers/"):
		var blocks := {}
		for kv in _parse(_text(f)):
			if kv[0] != "" and kv[1] is Array and not blocks.has(kv[0]):
				blocks[kv[0]] = kv[1]
		for t in TRADE_STATIC:
			if blocks.has(t[0]) and not rules.has(t[2]):
				for x in blocks[t[0]]:
					if x[0] == t[1] and x[1] is String and (x[1] as String).is_valid_float():
						rules[t[2]] = _int_if_whole(float(x[1]))
						break
	for f in _list("common/static_modifiers/"):
		for kv in _parse(_text(f)):
			if kv[0] == "base_values" and kv[1] is Array and not rules.has("base_values"):
				var bv := {}
				for x in kv[1]:
					if x[0] != "" and not bv.has(x[0]) and x[1] is String and (x[1] as String).is_valid_float():
						bv[x[0]] = _int_if_whole(float(x[1]))
				rules["base_values"] = bv
			if kv[0] in STATIC_BLOCKS and kv[1] is Array:
				var sts: Dictionary = rules.get("statics", {})
				rules["statics"] = sts
				if not sts.has(kv[0]):
					var st := {}
					for x in kv[1]:
						if x[0] != "" and not st.has(x[0]) and x[1] is String and (x[1] as String).is_valid_float():
							st[x[0]] = _int_if_whole(float(x[1]))
					sts[kv[0]] = st
	if _index.has("common/defines.lua"):
		var text := _text("common/defines.lua")
		for n in TRADE_DEFINES:
			var re := RegEx.create_from_string("\\b%s\\s*=\\s*(-?[0-9.]+)" % n)
			var m := re.search(text)
			if m and m.get_string(1).is_valid_float():
				rules[(n as String).to_lower()] = _int_if_whole(float(m.get_string(1)))
	return [cots, rules]


## Modificadores de opinião (common/opinion_modifiers): id -> efeitos numéricos (opinion, max, min,
## yearly_decay, months...). A 1ª definição de cada um vale; a de cada chave dentro dele também.
func _opinions() -> Dictionary:
	var out := {}
	for f in _list("common/opinion_modifiers/"):
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array) or out.has(kv[0]):
				continue
			var d := {}
			for x in kv[1]:
				if x[0] != "" and not d.has(x[0]) and x[1] is String and (x[1] as String).is_valid_float():
					d[x[0]] = _int_if_whole(float(x[1]))
			out[kv[0]] = d
	return out


## Núcleos e reivindicações da província no dia de início (add_core/remove_core/add_claim/
## remove_claim no topo e nos blocos datados até a data, em ordem): [núcleos, reivindicações] ordenados.
func _core_claims(items: Array) -> Array:
	var seq := []
	var dated := []
	for kv in items:
		if kv[0] == "":
			continue
		var d := _date(kv[0])
		if d >= 0 and kv[1] is Array:
			dated.append([d, dated.size(), kv[1]])
		else:
			seq.append(kv)
	dated.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))   # estável
	for e in dated:
		if e[0] <= CUTOFF:
			for kv in e[2]:
				if kv[0] != "":
					seq.append(kv)
	var cores := []
	var claims := []
	var autonomy := 0.0
	var mods := []
	for kv in seq:
		if (kv[0] == "add_permanent_province_modifier" or kv[0] == "add_province_modifier") and kv[1] is Array:
			for x in kv[1]:
				if x[0] == "name" and x[1] is String and not (x[1] in mods):
					mods.append(x[1])
					break
			continue
		if kv[0] == "remove_province_modifier" and kv[1] is String:
			mods.erase(kv[1])
			continue
		if not (kv[1] is String):
			continue
		if (kv[0] == "add_local_autonomy" or kv[0] == "set_local_autonomy") and (kv[1] as String).is_valid_float():
			autonomy = clampf((autonomy if kv[0] == "add_local_autonomy" else 0.0) + (kv[1] as String).to_float(), 0.0, 100.0)
		match kv[0]:
			"add_core":
				if not (kv[1] in cores):
					cores.append(kv[1])
			"remove_core":
				cores.erase(kv[1])
			"add_claim":
				if not (kv[1] in claims):
					claims.append(kv[1])
			"remove_claim":
				claims.erase(kv[1])
	cores.sort()
	claims.sort()
	return [cores, claims, autonomy, mods]


## Árvore do script do EU4 em listas [chave, valor] (chave "" para itens soltos), para o JSON.
static func _tree(items: Array) -> Array:
	var out := []
	for kv in items:
		out.append([kv[0], _tree(kv[1]) if kv[1] is Array else kv[1]])
	return out


## Casus belli (common/cb_types) e objetivos de guerra (common/wargoal_types), com as condições
## (prerequisites) e os blocos de paz em árvore; o jogo avalia um subconjunto das condições.
func _casus_belli() -> Array:
	var cbs := []
	var wgs := []
	var seen := {}
	for f in _list("common/cb_types/"):
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array) or seen.has(kv[0]):
				continue
			seen[kv[0]] = true
			var cb := {"id": kv[0], "triggered": false, "months": 0, "valid_for_subject": true, "exclusive": false,
					"independence": false, "prerequisites_self": [], "prerequisites": [], "war_goal": ""}
			for x in kv[1]:
				var k: String = x[0]
				var v = x[1]
				if k == "is_triggered_only" and v is String:
					cb["triggered"] = v == "yes"
				elif k in ["valid_for_subject", "exclusive", "independence"] and v is String:
					cb[k] = v == "yes"
				elif k == "months" and v is String and (v as String).is_valid_float():
					cb["months"] = _int_if_whole(float(v))
				elif k in ["prerequisites_self", "prerequisites"] and v is Array:
					cb[k] = _tree(v)
				elif k == "war_goal" and v is String:
					cb["war_goal"] = v
			cbs.append(cb)
	seen = {}
	for f in _list("common/wargoal_types/"):
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array) or seen.has(kv[0]):
				continue
			seen[kv[0]] = true
			var wg := {"id": kv[0], "type": "", "attacker": [], "defender": [], "war_name": ""}
			for x in kv[1]:
				if x[0] in ["type", "war_name"] and x[1] is String:
					wg[x[0]] = x[1]
				elif x[0] in ["attacker", "defender"] and x[1] is Array:
					wg[x[0]] = _tree(x[1])
			wgs.append(wg)
	return [cbs, wgs]


## Valor simples do script do EU4: número, yes/no -> bool, ou o texto.
func _script_value(v: String) -> Variant:
	if v == "yes" or v == "no":
		return v == "yes"
	return _int_if_whole(float(v)) if v.is_valid_float() else v


## Tudo de diplomacia do EU4 que o jogo ainda não tinha (o mesmo do import_eu4.py): condições e
## efeitos das ações (common/diplomatic_actions), ações por script (common/new_diplomatic_actions;
## static_actions), tipos de súditos resolvidos (common/subject_types, copy_from), tratados de paz
## por script (common/peace_treaties), insultos (common/insults) e as constantes NDiplomacy.
func _diplomacy_data() -> Dictionary:
	var out := {"actions": {}, "scripted_actions": {}, "static_actions": {}, "subject_types": {},
			"peace_treaties": {}, "insults": [], "defines": {}}
	for f in _list("common/diplomatic_actions/"):
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array) or out["actions"].has(kv[0]):
				continue
			var a := {"conditions": [], "effect": []}
			for x in kv[1]:
				if x[0] == "condition" and x[1] is Array:
					var c := {"tooltip": "", "potential": [], "allow": []}
					for y in x[1]:
						if y[0] == "tooltip" and y[1] is String:
							c["tooltip"] = y[1]
						elif y[0] in ["potential", "allow"] and y[1] is Array:
							c[y[0]] = _tree(y[1])
					a["conditions"].append(c)
				elif x[0] == "effect" and x[1] is Array:
					a["effect"] = _tree(x[1])
			out["actions"][kv[0]] = a
	for f in _list("common/new_diplomatic_actions/"):
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array):
				continue
			if kv[0] == "static_actions":
				for x in kv[1]:
					if x[0] != "" and x[1] is Array and not out["static_actions"].has(x[0]):
						var d := {}
						for y in x[1]:
							if y[0] != "" and y[1] is String:
								d[y[0]] = _script_value(y[1])
						out["static_actions"][x[0]] = d
			elif not out["scripted_actions"].has(kv[0]):
				out["scripted_actions"][kv[0]] = _tree(kv[1])
	var raw := {}
	var order := []
	for f in _list("common/subject_types/"):
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array):
				continue
			if not raw.has(kv[0]):
				raw[kv[0]] = []
				order.append(kv[0])
			raw[kv[0]].append_array(kv[1])
	var done := {}
	for name in order:
		if name != "default":
			out["subject_types"][name] = _resolve_subject(name, raw, done, 0)
	for f in _list("common/peace_treaties/"):
		for kv in _parse(_text(f)):
			if kv[0] != "" and kv[1] is Array and not out["peace_treaties"].has(kv[0]):
				out["peace_treaties"][kv[0]] = _tree(kv[1])
	var seen := {}
	for f in _list("common/insults/"):
		for kv in _parse(_text(f)):
			if kv[0] != "" and kv[1] is Array and not seen.has(kv[0]):
				seen[kv[0]] = true
				var trig := []
				for x in kv[1]:
					if x[0] == "trigger" and x[1] is Array:
						trig = x[1]
						break
				out["insults"].append({"id": kv[0], "trigger": _tree(trig)})
	if _index.has("common/defines.lua"):
		var m := RegEx.create_from_string("(?s)NDiplomacy\\s*=\\s*\\{(.*?)\\n\\}").search(_text("common/defines.lua"))
		if m:
			var body := RegEx.create_from_string("--[^\\n]*").sub(m.get_string(1), "", true)
			for mm in RegEx.create_from_string("\\b([A-Z][A-Z0-9_]*)\\s*=\\s*(-?[0-9.]+)").search_all(body):
				if mm.get_string(2).is_valid_float() and not out["defines"].has(mm.get_string(1)):
					out["defines"][mm.get_string(1)] = _int_if_whole(float(mm.get_string(2)))
	return out


func _resolve_subject(name: String, raw: Dictionary, done: Dictionary, depth: int) -> Dictionary:
	if done.has(name):
		return done[name]
	var own := {}
	var base := {}
	for x in raw.get(name, []):
		if x[0] == "copy_from" and x[1] is String and raw.has(x[1]) and depth < 10:
			base = {}
			var r := _resolve_subject(x[1], raw, done, depth + 1)
			for k in r:
				if k != "count":
					base[k] = r[k]
		elif x[0] != "" and x[1] is String:
			own[x[0]] = _script_value(x[1])
	var res := base.duplicate()
	for k in own:
		res[k] = own[k]
	done[name] = res
	return res


## Rios do rivers.bmp em linhas (mesma regra do tools/import_eu4.py river_lines): pixels com índice
## < 254; vizinhos nas 4 direções e na diagonal só quando nenhum dos dois pixels entre eles é rio;
## linhas de ponta/junção (grau != 2) a ponta/junção, depois os laços, na ordem dos pixels. Cada
## linha = [largura, x0, y0, x1, y1, ...]; largura = maior índice >= 3 (3 = mais fino ... 11).
func _river_lines(data: PackedByteArray, w: int, h: int) -> Array:
	var val := {}
	var keys := PackedInt32Array()
	for i in data.size():
		if data[i] < 254:
			val[i] = data[i]
			keys.append(i)
	var orth := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	var diag := [Vector2i(1, 1), Vector2i(-1, 1), Vector2i(-1, -1), Vector2i(1, -1)]
	var nb := {}
	for k in keys:
		var y := k / w
		var x := k % w
		var out := []
		for d in orth:
			var nx: int = x + d.x
			var ny: int = y + d.y
			if nx >= 0 and nx < w and ny >= 0 and ny < h and val.has(ny * w + nx):
				out.append(ny * w + nx)
		for d in diag:
			var nx: int = x + d.x
			var ny: int = y + d.y
			if nx >= 0 and nx < w and ny >= 0 and ny < h and val.has(ny * w + nx) \
					and not val.has(y * w + nx) and not val.has(ny * w + x):
				out.append(ny * w + nx)
		nb[k] = out
	var done := {}
	var lines := []
	for k in keys:
		if (nb[k] as Array).size() != 2:
			for n in nb[k]:
				if not done.has(_edge_key(k, n)):
					lines.append(_river_walk(k, n, nb, val, done, w))
	for k in keys:
		for n in nb[k]:
			if not done.has(_edge_key(k, n)):
				lines.append(_river_walk(k, n, nb, val, done, w))
	return lines


static func _edge_key(a: int, b: int) -> int:
	return mini(a, b) * 16777216 + maxi(a, b)


func _river_walk(a: int, b: int, nb: Dictionary, val: Dictionary, done: Dictionary, w: int) -> Array:
	var pts := [a, b]
	done[_edge_key(a, b)] = true
	var prev := a
	var cur := b
	while (nb[cur] as Array).size() == 2 and cur != a:
		var nxt: int = nb[cur][0] if nb[cur][0] != prev else nb[cur][1]
		var e := _edge_key(cur, nxt)
		if done.has(e):
			break
		done[e] = true
		pts.append(nxt)
		prev = cur
		cur = nxt
	var wv := 3
	var any := false
	for q in pts:
		if int(val[q]) >= 3:
			wv = int(val[q]) if not any else maxi(wv, int(val[q]))
			any = true
	var line := [wv]
	for q in pts:
		line.append(q % w)
		line.append(q / w)
	return line


# ------------------------------------------------------------------ cursores e elementos do mapa
## Setas de movimento dos exércitos de gfx/mapitems (mesma lista do tools/import_eu4.py).
const MAP_ITEMS := ["movearrow_move", "movearrow_attack", "movearrow_retreat", "trade_route_arrow", "trade_route_arrow_terrain",
		"trade_route_arrow_normal", "movearrow_normals"]


## Cursores do EU4 (gfx/cursors/*.png, com o ponto de clique do .cur/.ani do mesmo nome), as setas
## de movimento (gfx/mapitems/movearrow_*.dds) e as telas de carregamento (gfx/loadingscreens:
## init.bmp, load_N.dds) em gfx/ ao lado do mapa, com gfx.json (mesma saída do tools/import_eu4.py
## make_extra_gfx).
func _extra_gfx() -> void:
	var out := OUT_DIR + "/gfx"
	_remove_tree(out)
	var cursors := {}
	for rel in _list("gfx/cursors/"):
		var r: String = rel
		if r.get_extension() != "png" or r.count("/") != 2:
			continue
		var img := Image.new()
		if img.load_png_from_buffer(_bytes(r)) != OK:
			continue
		img.convert(Image.FORMAT_RGBA8)
		var stem := r.get_file().get_basename()
		DirAccess.make_dir_recursive_absolute(out + "/cursors")
		img.save_png(out + "/cursors/" + stem + ".png")
		var hot := [0, 0]
		for ext in ["cur", "ani"]:
			var src: String = "gfx/cursors/" + stem + "." + ext
			if _index.has(src):
				hot = cursor_hotspot(_bytes(src))
				break
		cursors[stem] = hot
	var items := []
	for n in MAP_ITEMS:
		var src: String = "gfx/mapitems/" + n + ".dds"
		if _index.has(src):
			var img := _load_icon(src, false)
			if img:
				DirAccess.make_dir_recursive_absolute(out + "/mapitems")
				img.save_png(out + "/mapitems/" + n + ".png")
				items.append(n)
	var screens := []
	for rel in _list("gfx/loadingscreens/"):
		var r: String = rel
		var stem := r.get_file().get_basename()
		if not (r.get_extension() in ["dds", "bmp", "tga"]) or r.count("/") != 2 or stem in screens:
			continue
		var img: Image = null
		if r.get_extension() == "bmp":
			img = Image.new()
			if img.load_bmp_from_buffer(_bytes(r)) != OK:
				img = null
		else:
			img = _load_icon(r, false)
		if img:
			img.convert(Image.FORMAT_RGB8)
			DirAccess.make_dir_recursive_absolute(out + "/loadingscreens")
			img.save_png(out + "/loadingscreens/" + stem + ".png")
			screens.append(stem)
	var models := _models(out + "/models")
	if not cursors.is_empty() or not items.is_empty() or not screens.is_empty() or models > 0:
		DirAccess.make_dir_recursive_absolute(out)
		var f := FileAccess.open(out + "/gfx.json", FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify({"cursors": cursors, "mapitems": items, "loadingscreens": screens, "models": models}))


## Modelos 3D das unidades (igual ao make_models do import_eu4.py): gfx/models/units (.mesh/.anim sem mudar,
## .dds em PNG menos os mapas de normais), gfx/entities/*.asset e interface/assets/*.gfx, em minúsculas.
func _models(out: String) -> int:
	var n := 0
	var jobs := []
	for r in _list("gfx/models/units/"):
		jobs.append([r, "units/" + (r as String).substr("gfx/models/units/".length())])
	for r in _list("gfx/models/mapitems/"):     # o anel de seleção, a bandeira e as animações deles, junto das unidades
		for pre in ["selection", "flag", "mapitemes_animation"]:
			if (r as String).get_file().begins_with(pre):
				jobs.append([r, "units/" + (r as String).get_file()])
	for r in _list("gfx/entities/"):
		if (r as String).ends_with(".asset"):
			jobs.append([r, "entities/" + (r as String).get_file()])
	for r in _list("interface/assets/"):
		if (r as String).ends_with(".gfx"):
			jobs.append([r, "assets/" + (r as String).get_file().to_lower()])
	for j in jobs:
		var rel: String = j[1]
		var ext := rel.get_extension()
		var dst := out + "/" + rel
		if ext in ["mesh", "anim", "asset", "gfx"]:
			DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			var f := FileAccess.open(dst, FileAccess.WRITE)
			if f:
				f.store_buffer(_bytes(j[0]))
				n += 1
		elif ext == "dds" and not rel.contains("normal"):
			var img := _load_icon(j[0], false)
			if img:
				DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
				img.save_png(dst.get_basename() + ".png")
				n += 1
	return n


## Ponto de clique de um cursor do Windows: .cur (ICONDIR + 1ª entrada: x no byte 10, y no 12) ou o
## 1º quadro de um .ani (RIFF ACON: LIST fram > chunk icon, que é um .cur).
static func cursor_hotspot(data: PackedByteArray) -> Array:
	if data.size() >= 12 and data.slice(0, 4).get_string_from_ascii() == "RIFF":
		var cur := PackedByteArray()
		var i := 12
		while i + 8 <= data.size() and cur.is_empty():
			var size := data.decode_u32(i + 4)
			if data.slice(i, i + 4).get_string_from_ascii() == "LIST" and data.slice(i + 8, i + 12).get_string_from_ascii() == "fram":
				var j := i + 12
				var end := i + 8 + size
				while j + 8 <= end:
					var sz := data.decode_u32(j + 4)
					if data.slice(j, j + 4).get_string_from_ascii() == "icon":
						cur = data.slice(j + 8, j + 8 + sz)
						break
					j += 8 + sz + (sz & 1)
			i += 8 + size + (size & 1)
		data = cur
	if data.size() >= 14 and data[2] == 2 and data[3] == 0:
		return [data.decode_u16(10), data.decode_u16(12)]
	return [0, 0]


# ------------------------------------------------------------------ texturas do mapa
## Texturas do mapa gravadas ao lado do province_ids.png (mesma saída do tools/import_eu4.py).
const MAP_TEXTURES := ["normal.png", "height.png", "terrain_idx.png", "colormap.png", "colormap_water.png",
		"terra_incognita.png", "fow_noise.png", "colormap_spring.png", "colormap_summer.png",
		"colormap_autumn.png", "colormap_winter.png", "atlas0.png", "atlas_normal0.png",
		"water_noise.png", "underwater.png", "reflection_up.png", "border0.png", "border1.png",
		"border2.png", "river_surface.png", "river_bottom.png", "occupation.png"]
const COLORMAPS := ["colormap_summer", "colormap_spring", "colormap_autumn", "colormap_winter"]


## normal.png (map/world_normal.bmp, relevo para a luz), height.png (map/heightmap.bmp a cada 2 px,
## profundidade do mar), terrain_idx.png (índice do map/terrain.bmp em cada pixel; cores da paleta
## em terrain_palette) e, se houver, colormap.png (map/terrain/colormap_summer.dds ou outra
## estação), colormap_water.png, terra_incognita.png (map_overlay_tile.dds) e fow_noise.png
## (fogofwar.dds, canal R). Devolve {"terrain_palette": [[r, g, b] × 256]}.
func _map_textures(w: int, h: int) -> Dictionary:
	var info := {}
	for f in MAP_TEXTURES:
		if FileAccess.file_exists(OUT_DIR + "/" + f):
			DirAccess.remove_absolute(OUT_DIR + "/" + f)
	if _index.has("map/world_normal.bmp"):
		var im := Image.new()
		if im.load_bmp_from_buffer(_bytes("map/world_normal.bmp")) == OK:
			im.convert(Image.FORMAT_RGB8)
			im.save_png(OUT_DIR + "/normal.png")
	if _index.has("map/heightmap.bmp"):
		var hm := Image.new()
		if hm.load_bmp_from_buffer(_bytes("map/heightmap.bmp")) == OK and hm.get_width() == w and hm.get_height() == h:
			hm.convert(Image.FORMAT_L8)
			_half(hm.get_data(), w, h).save_png(OUT_DIR + "/height.png")
	if _index.has("map/terrain.bmp"):
		var tb := _bmp8("map/terrain.bmp")
		if not tb.is_empty() and tb[0] == w and tb[1] == h:
			# resolução inteira: o TerrainIDMap do pdxmap.shader mistura os ladrilhos pixel a pixel
			Image.create_from_data(w, h, false, Image.FORMAT_L8, tb[2]).save_png(OUT_DIR + "/terrain_idx.png")
			var b := _bytes("map/terrain.bmp")
			var n := b.decode_u32(46)
			n = 256 if n == 0 else mini(n, 256)
			var pal_at := 14 + b.decode_u32(14)
			var pal := []
			for i in 256:
				if i < n and pal_at + i * 4 + 2 < b.size():
					pal.append([b[pal_at + i * 4 + 2], b[pal_at + i * 4 + 1], b[pal_at + i * 4]])
				else:
					pal.append([0, 0, 0])
			info["terrain_palette"] = pal
	var pairs := []
	for c in COLORMAPS:
		pairs.append([c, "colormap.png"])
	pairs.append(["colormap_water", "colormap_water.png"])
	# map_overlay_tile.dds = Terra Incognita (TITexture dos shaders, repetida a cada 1876×2048 px);
	# fogofwar.dds = ruído animado da névoa de guerra (FoWDiffuse, canal vermelho)
	pairs.append(["map_overlay_tile", "terra_incognita.png"])
	pairs.append(["fogofwar", "fow_noise.png"])
	for pr in pairs:
		var rel: String = "map/terrain/" + pr[0] + ".dds"
		if _index.has(rel) and not FileAccess.file_exists(OUT_DIR + "/" + pr[1]):
			var im := _dds(_bytes(rel))
			if im:
				im.convert(Image.FORMAT_RGB8)
				if pr[1] == "fow_noise.png":
					var rgb := im.get_data()
					var r := PackedByteArray()
					r.resize(rgb.size() / 3)
					for i in r.size():
						r[i] = rgb[i * 3]
					im = Image.create_from_data(im.get_width(), im.get_height(), false, Image.FORMAT_L8, r)
				im.save_png(OUT_DIR + "/" + pr[1])
	# cada estação (TerrainColorTint/TerrainColorTintSecond do pdxmap.shader, misturadas pela data);
	# atlas0/atlas_normal0 = texturas de detalhe do terreno (TerrainDiffuse/TerrainNormal, 4×4 ladrilhos
	# de 512 px; o alfa do atlas0 entra na mistura entre terrenos); noise-2d.dds = ruído das ondas
	# (WaterNoise do pdxwater.shader; o waternormal.bmp do EU4 é liso — APROXIMAÇÃO: o motor liga as
	# texturas e não diz qual); underwater_terrain.dds = fundo do mar raso; reflection.dds é um
	# cubemap: só a face +Y (o céu que a água reflete vista de cima)
	var more := []
	for c in COLORMAPS:
		more.append([c, c + ".png", Image.FORMAT_RGB8])
	more.append(["atlas0", "atlas0.png", Image.FORMAT_RGBA8])
	more.append(["atlas_normal0", "atlas_normal0.png", Image.FORMAT_RGB8])
	more.append(["underwater_terrain", "underwater.png", Image.FORMAT_RGB8])
	more.append(["noise-2d", "water_noise.png", Image.FORMAT_RGB8])
	for i in 3:                      # texturas das bordas (BorderDiffuse do gfx/FX/border.shader)
		more.append(["border%d" % i, "border%d.png" % i, Image.FORMAT_RGBA8])
	# água e fundo dos rios (DiffuseMap/DiffuseBottomMap do gfx/FX/river.shader)
	more.append(["riversurface_diffuse", "river_surface.png", Image.FORMAT_RGBA8])
	more.append(["riverbottom_diffuse", "river_bottom.png", Image.FORMAT_RGBA8])
	# listras de ocupação (OccupationMask do gfx/FX/pdxmap.shader, repetida a cada 8 px do mapa)
	more.append(["occupation", "occupation.png", Image.FORMAT_RGBA8])
	for pr in more:
		var rel: String = "map/terrain/" + pr[0] + ".dds"
		if _index.has(rel):
			var im := _dds(_bytes(rel))
			if im:
				im.convert(pr[2])
				im.save_png(OUT_DIR + "/" + pr[1])
	if _index.has("map/terrain/reflection.dds"):
		var face := _dds_cube_face(_bytes("map/terrain/reflection.dds"), 2)
		if not face.is_empty():
			var im := _dds(face)
			if im:
				im.convert(Image.FORMAT_RGB8)
				im.save_png(OUT_DIR + "/reflection_up.png")
	return info


## Bytes de um DDS só com a face n (0..5 = +X −X +Y −Y +Z −Z) de um cubemap DXT; vazio se não der.
static func _dds_cube_face(b: PackedByteArray, n: int) -> PackedByteArray:
	if b.size() < 128 or b.slice(0, 4).get_string_from_ascii() != "DDS " or not (b.decode_u32(112) & 0x200):
		return PackedByteArray()
	var h := b.decode_u32(12)
	var w := b.decode_u32(16)
	var mips := maxi(1, b.decode_u32(28))
	var four := b.slice(84, 88).get_string_from_ascii()
	if not four in ["DXT1", "DXT3", "DXT5"]:
		return PackedByteArray()
	var blk := 8 if four == "DXT1" else 16
	var size := 0
	var mw := w
	var mh := h
	for i in mips:
		size += maxi(1, (mw + 3) / 4) * maxi(1, (mh + 3) / 4) * blk
		mw = maxi(1, mw / 2)
		mh = maxi(1, mh / 2)
	var start := 128 + n * size
	if b.size() < start + size:
		return PackedByteArray()
	var out := b.slice(0, 128)
	out.encode_u32(112, 0)
	out.append_array(b.slice(start, start + size))
	return out


## Imagem de 1 byte por pixel com 1 a cada 2 pixels (linhas e colunas pares).
static func _half(data: PackedByteArray, w: int, h: int) -> Image:
	var hw := w / 2
	var hh := h / 2
	var out := PackedByteArray()
	out.resize(hw * hh)
	for y in hh:
		var src := y * 2 * w
		var dst := y * hw
		for x in hw:
			out[dst + x] = data[src + x * 2]
	return Image.create_from_data(hw, hh, false, Image.FORMAT_L8, out)


# ------------------------------------------------------------------ todos os scripts do EU4
## Todos os scripts do EU4 em árvore [chave, valor], um JSON por pasta (mesma saída do
## tools/import_eu4.py): eu4data/<pasta>.json = {arquivo sem .txt: árvore} (common/<x>, history/<x>,
## events, decisions, missions; os .txt soltos de common/ em common/_files.json), eu4data/map.json =
## os .txt/.map da pasta map, eu4data/defines.json = as constantes dos .lua (blocos + overrides de
## common/defines/) e eu4data/index.json = pasta -> número de arquivos. Grava arquivo por arquivo
## (pouca memória, mesmo com events/ inteiro).
func _all_data() -> String:
	var out := OUT_DIR + "/eu4data"
	_remove_tree(out)
	DirAccess.make_dir_recursive_absolute(out)
	var groups := {}
	var keys := []
	for rel in _list(""):
		var r: String = rel
		var key := ""
		if r.begins_with("map/"):
			if not r.get_extension().to_lower() in ["txt", "map"]:
				continue
			key = "map"
		else:
			var top := r.get_slice("/", 0)
			if not (top in SCRIPT_TOPS) or not r.to_lower().ends_with(".txt"):
				continue
			key = r.get_base_dir()
			if key == "common":
				key = "common/_files"
			elif key.count("/") > 1:
				key = key.get_slice("/", 0) + "/" + key.get_slice("/", 1)
		if not groups.has(key):
			groups[key] = []
			keys.append(key)
		groups[key].append(r)
	keys.sort()
	var index := {}
	var ext_re := RegEx.create_from_string("(?i)\\.(txt|map)$")
	var done := 0
	var total := 0
	for k in keys:
		total += groups[k].size()
	for key in keys:
		_set_status("Gravando os scripts do EU4 (%s)... %d/%d" % [key, done, total])
		var path: String = out + "/" + key + ".json"
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return "Não consegui gravar " + path
		f.store_string("{")
		var seen := {}
		for rel in groups[key]:
			var r: String = rel
			var name := r.substr(key.length() + 1) if r.begins_with(key + "/") else r.get_file()
			name = ext_re.sub(name, "")
			done += 1
			if seen.has(name):
				continue
			if not seen.is_empty():
				f.store_string(",")
			seen[name] = true
			f.store_string(JSON.stringify(name) + ":" + JSON.stringify(_tree(_parse(_text(r)))))
		f.store_string("}")
		f.close()
		index[key] = seen.size()
	var defines := {"overrides": {}}
	var luas := ["common/defines.lua"]
	for r in _list("common/defines/"):
		if (r as String).to_lower().ends_with(".lua"):
			luas.append(r)
	var com := RegEx.create_from_string("--[^\\n]*")
	var blk := RegEx.create_from_string("(?s)\\b(?!NDefines\\b)(N[A-Za-z]+)\\s*=\\s*\\{(.*?)\\n\\}")
	var kv := RegEx.create_from_string("\\b([A-Za-z_][A-Za-z0-9_]*)\\s*=\\s*(\"[^\"]*\"|-?[0-9.]+)")
	var ov := RegEx.create_from_string("\\bNDefines\\.(N[A-Za-z]+)\\.([A-Za-z_][A-Za-z0-9_]*)\\s*=\\s*(\"[^\"]*\"|-?[0-9.]+)")
	for r in luas:
		if not _index.has(r):
			continue
		var text := com.sub(_text(r), "", true)
		for m in blk.search_all(text):
			if not defines.has(m.get_string(1)):
				defines[m.get_string(1)] = {}
			var d: Dictionary = defines[m.get_string(1)]
			for mm in kv.search_all(m.get_string(2)):
				if not d.has(mm.get_string(1)):
					d[mm.get_string(1)] = _lua_value(mm.get_string(2))
		var over := {}
		for mm in ov.search_all(text):
			var k2 := mm.get_string(1) + "." + mm.get_string(2)
			if not over.has(k2):
				over[k2] = _lua_value(mm.get_string(3))
		if not over.is_empty():
			defines["overrides"][(r as String).get_file().get_basename()] = over
	for pair in [["defines.json", defines], ["index.json", index]]:
		var f := FileAccess.open(out + "/" + pair[0], FileAccess.WRITE)
		if f == null:
			return "Não consegui gravar " + out + "/" + pair[0]
		f.store_string(JSON.stringify(pair[1]))
		f.close()
	return ""


func _lua_value(v: String) -> Variant:
	if v.begins_with("\""):
		return v.trim_prefix("\"").trim_suffix("\"")
	return _int_if_whole(float(v)) if v.is_valid_float() else null


func _int_if_whole(x: float) -> Variant:
	return int(x) if x == floorf(x) else x


func _numbers(v: Variant) -> Array:
	var out := []
	if v is Array:
		for x in v:
			if x[0] == "" and str(x[1]).is_valid_float():
				out.append(float(x[1]))
	return out


func _json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


## Lista de produtos {id, name, color, price}: os de common/tradegoods (cor) com o preço base de
## common/prices, mais os usados nas províncias que não estiverem lá. Nomes de data/produtos_pt.json.
func _trade_goods(used: Array, loc: Dictionary) -> Array:
	var pt: Dictionary = {}
	if FileAccess.file_exists("res://data/produtos_pt.json"):
		pt = JSON.parse_string(FileAccess.get_file_as_string("res://data/produtos_pt.json"))
	var prices := {}
	for f in _list("common/prices/"):
		for g in _parse(_text(f)):
			if g[1] is Array:
				for kv in g[1]:
					if kv[0] == "base_price" and str(kv[1]).is_valid_float():
						prices[g[0]] = float(kv[1])
	var out := []
	var seen := {}
	for f in _list("common/tradegoods/"):
		for g in _parse(_text(f)):
			if not (g[1] is Array) or seen.has(g[0]):
				continue
			var col := []
			for kv in g[1]:
				if kv[0] == "color" and kv[1] is Array:
					for x in kv[1]:
						if x[0] == "" and str(x[1]).is_valid_float():
							col.append(float(x[1]))
					break
			if col.size() < 3:
				continue
			if col[0] <= 1.0 and col[1] <= 1.0 and col[2] <= 1.0:
				col = [col[0] * 255, col[1] * 255, col[2] * 255]
			seen[g[0]] = true
			out.append({"id": g[0], "name": pt.get(g[0], loc.get(g[0], (g[0] as String).capitalize())),
					"color": [mini(255, int(round(col[0]))), mini(255, int(round(col[1]))), mini(255, int(round(col[2])))],
					"price": prices.get(g[0], 1.0)})
	var rest := {}
	for gid in used:
		if gid != "" and not seen.has(gid):
			rest[gid] = true
	var keys := rest.keys()
	keys.sort()
	for gid in keys:
		out.append({"id": gid, "name": pt.get(gid, loc.get(gid, (gid as String).capitalize())),
				"color": hashed_color(gid), "price": prices.get(gid, 1.0)})
	return out


## Lista de religiões {id, name, group, color}: todas as de common/religions (na ordem do arquivo)
## mais as usadas nas províncias que não estiverem lá.
func _religions(used: Array, loc: Dictionary, rel_group: Dictionary) -> Array:
	var pt: Dictionary = {}
	if FileAccess.file_exists("res://data/religioes_pt.json"):
		pt = JSON.parse_string(FileAccess.get_file_as_string("res://data/religioes_pt.json"))
	var nice := func(k: String) -> String: return pt.get(k, loc.get(k, k.capitalize()))
	var out := []
	var seen := {}
	for f in _list("common/religions/"):
		for g in _parse(_text(f)):
			if not (g[1] is Array):
				continue
			for r in g[1]:
				if not (r[1] is Array) or seen.has(r[0]):
					continue
				var col := []
				for kv in r[1]:
					if kv[0] == "color" and kv[1] is Array:
						for x in kv[1]:
							if x[0] == "" and str(x[1]).is_valid_float():
								col.append(float(x[1]))
				if col.size() < 3:
					continue        # não é religião (ex.: flag_emblem_index_range)
				if col[0] <= 1.0 and col[1] <= 1.0 and col[2] <= 1.0:
					col = [col[0] * 255, col[1] * 255, col[2] * 255]
				seen[r[0]] = true
				rel_group[r[0]] = g[0]
				var rel := {"id": r[0], "name": nice.call(r[0]), "group": nice.call(g[0]),
						"color": [int(col[0]), int(col[1]), int(col[2])]}
				for kv in r[1]:
					if kv[0] == "icon" and kv[1] is String and (kv[1] as String).is_valid_float():
						rel["icon"] = int(float(kv[1]))
						break
				for kv in r[1]:
					if kv[0] == "country" and kv[1] is Array:      # efeitos da religião no país
						var mods := {}
						for x in kv[1]:
							if x[0] != "" and not mods.has(x[0]) and x[1] is String and (x[1] as String).is_valid_float():
								mods[x[0]] = _int_if_whole(float(x[1]))
						if not mods.is_empty():
							rel["modifiers"] = mods
						break
				out.append(rel)
	var rest := {}
	for r in used:
		if r != "" and not seen.has(r):
			rest[r] = true
	var keys := rest.keys()
	keys.sort()
	for r in keys:
		out.append({"id": r, "name": nice.call(r), "group": "", "color": hashed_color(r)})
	return out


const FLAG_SIZE := 64
const FLAGS_PER_ROW := 32


## Bandeiras (gfx/flags/TAG.tga) num único atlas user://eu4/flags.png (FLAG_SIZE px cada, na ordem dos
## países); cada país com bandeira ganha "flag" = posição no atlas.
const EXTRA_FLAGS := ["REB", "PIR"]   # bandeiras de gfx/flags que não são de países (rebeldes, piratas)


func _make_flags(countries: Array) -> Dictionary:
	if FileAccess.file_exists(OUT_DIR + "/flags.png"):
		DirAccess.remove_absolute(OUT_DIR + "/flags.png")
	var with_flag := []
	for c in countries:
		if _index.has("gfx/flags/%s.tga" % c["tag"]):
			with_flag.append(c)
	var extra_tags := []
	for t in EXTRA_FLAGS:
		if _index.has("gfx/flags/%s.tga" % t):
			extra_tags.append(t)
	var extra := {}
	if with_flag.is_empty():
		return extra
	_set_status("Lendo as bandeiras...")
	var rows := (with_flag.size() + extra_tags.size() + FLAGS_PER_ROW - 1) / FLAGS_PER_ROW
	var atlas := Image.create(FLAGS_PER_ROW * FLAG_SIZE, rows * FLAG_SIZE, false, Image.FORMAT_RGBA8)
	var n := 0
	for c in with_flag:
		var img := Image.new()
		if img.load_tga_from_buffer(_bytes("gfx/flags/%s.tga" % c["tag"])) != OK:
			continue
		img.convert(Image.FORMAT_RGB8)       # bandeiras são opacas (e o leitor de TGA às vezes zera o alfa)
		img.convert(Image.FORMAT_RGBA8)
		img.resize(FLAG_SIZE, FLAG_SIZE, Image.INTERPOLATE_LANCZOS)
		atlas.blit_rect(img, Rect2i(0, 0, FLAG_SIZE, FLAG_SIZE),
				Vector2i((n % FLAGS_PER_ROW) * FLAG_SIZE, (n / FLAGS_PER_ROW) * FLAG_SIZE))
		c["flag"] = n
		n += 1
	for t in extra_tags:               # bandeiras de quem não é país (rebeldes, piratas)
		var img := Image.new()
		if img.load_tga_from_buffer(_bytes("gfx/flags/%s.tga" % t)) != OK:
			continue
		img.convert(Image.FORMAT_RGB8)
		img.convert(Image.FORMAT_RGBA8)
		img.resize(FLAG_SIZE, FLAG_SIZE, Image.INTERPOLATE_LANCZOS)
		atlas.blit_rect(img, Rect2i(0, 0, FLAG_SIZE, FLAG_SIZE),
				Vector2i((n % FLAGS_PER_ROW) * FLAG_SIZE, (n / FLAGS_PER_ROW) * FLAG_SIZE))
		extra[t] = n
		n += 1
	atlas.save_png(OUT_DIR + "/flags.png")
	return extra


const ICON_SIZE := 48
const ICONS_PER_ROW := 32


## Sprites das interface/*.gfx: nome -> caminho da textura (minúsculo, com /).
## Sprites das interface/*.gfx: nome -> textura (minúscula, com /); `frames` recebe nome -> noOfFrames.
func _gfx_sprites(frames := {}) -> Dictionary:
	var out := {}
	var stack := []
	for f in _list("interface/"):
		if f.get_extension().to_lower() == "gfx":
			stack.append(_parse(_text(f)))
		while not stack.is_empty():
			var items: Array = stack.pop_back()
			var found := []
			for kv in items:            # (em ordem: os blocos são visitados como no script Python)
				if kv[1] is Array:
					found.append(kv[1])
			for k in range(found.size() - 1, -1, -1):
				stack.append(found[k])
			var nm := ""
			var tex := ""
			var nf := ""
			for kv in items:
				var kk := (kv[0] as String).to_lower()
				if kv[1] is String:
					if kk == "name":
						nm = kv[1]
					elif kk == "texturefile":
						tex = kv[1]
					elif kk == "noofframes":
						nf = kv[1]
			if nm != "" and tex != "" and not out.has(nm):
				var t := tex.to_lower().replace("\\", "/")
				while t.contains("//"):
					t = t.replace("//", "/")
				out[nm] = t
				if nf != "":
					frames[nm] = maxi(1, int(nf.to_float()))
	return out


## (chave, caminho, quadro, quadros) de cada ícone; quadro = índice numa tira (-1 = imagem inteira),
## quadros = total da tira pelo noOfFrames do .gfx (0 = quadros quadrados).
func _icon_sources(trade_goods: Array, religions: Array, institutions: Array, advisor_types: Array,
		buildings: Array, idea_groups: Array, national: Array) -> Array:
	var frames := {}
	var sp := _gfx_sprites(frames)
	var src := []
	for i in trade_goods.size():
		src.append(["good:" + trade_goods[i]["id"], "gfx/interface/resources.dds", i, 0])
	# religiões: a tira do GFX_icon_religion (mods com mais religiões mudam a textura e o noOfFrames)
	var rtex: String = sp.get("GFX_icon_religion", "gfx/interface/icon_religion.dds")
	var rn: int = frames.get("GFX_icon_religion", 0)
	for r in religions:
		if r.has("icon") and (rn == 0 or int(r["icon"]) <= rn):
			src.append(["religion:" + r["id"], rtex, int(r["icon"]) - 1, rn])
	for inst in institutions:
		src.append(["inst:" + inst["id"], sp.get("GFX_icon_institution_" + inst["id"],
				"gfx/interface/institutions/%s.dds" % inst["id"]), -1, 0])
	for t in advisor_types:
		src.append(["advisor:" + t["id"], sp.get("GFX_advisor_" + t["id"], "gfx/interface/advisors/%s.tga" % t["id"]),
				-1, 0])
	for b in buildings:
		if sp.has("GFX_" + b["id"]):
			src.append(["building:" + b["id"], sp["GFX_" + b["id"]], -1, 0])
	for g in idea_groups:
		src.append(["group:" + g["id"], sp.get("GFX_idea_" + g["id"], "gfx/interface/ideas/idea_%s.dds" % g["id"]), -1, 0])
	var mods := []
	for st in idea_groups + national:
		for idea in st["ideas"]:
			var m: Dictionary = idea["modifiers"]
			if not m.is_empty() and not (m.keys()[0] in mods):
				mods.append(m.keys()[0])
	# todos os ícones de modificador do EU4 (gfx/interface/ideas_EU4/<modificador>.dds): as telas
	# mostram o ícone de qualquer efeito (estamentos, terra da coroa...), não só o das ideias
	for k in _list("gfx/interface/ideas_eu4/"):
		var f := (k as String).get_file()
		var mm := f.get_basename().to_lower()
		if f.to_lower().ends_with(".dds") and not (mm in mods):
			mods.append(mm)
	for m in mods:
		src.append(["mod:" + m, "gfx/interface/ideas_eu4/%s.dds" % (m as String).to_lower(), -1, 0])
	return src


## Ícones da interface (produtos, religiões, instituições, conselheiros, construções, grupos de
## ideias e ideias) num atlas user://eu4/icons.png (ICON_SIZE px); devolve chave -> posição.
func _make_icons(trade_goods: Array, religions: Array, institutions: Array, advisor_types: Array,
		buildings: Array, idea_groups: Array, national: Array) -> Dictionary:
	if FileAccess.file_exists(OUT_DIR + "/icons.png"):
		DirAccess.remove_absolute(OUT_DIR + "/icons.png")
	if _list("gfx/interface/").is_empty():
		return {}
	_set_status("Lendo os ícones...")
	var cells: Array[Image] = []
	var index := {}
	var cache := {}
	for s in _icon_sources(trade_goods, religions, institutions, advisor_types, buildings, idea_groups, national):
		var rel: String = (s[1] as String).to_lower()
		if not _index.has(rel):         # .dds <-> .tga
			var alt := rel.get_basename() + (".tga" if rel.get_extension() == "dds" else ".dds")
			if not _index.has(alt):
				continue
			rel = alt
		if not cache.has(rel):
			cache[rel] = _load_icon(rel)
		var img: Image = cache[rel]
		if img == null:
			continue
		var frame: int = s[2]
		if frame >= 0:
			var nf: int = s[3]
			var fw := img.get_width() / nf if nf > 0 else img.get_height()
			if fw <= 0 or (frame + 1) * fw > img.get_width():
				continue
			img = img.get_region(Rect2i(frame * fw, 0, fw, img.get_height()))
		else:
			img = img.duplicate()
		img.resize(ICON_SIZE, ICON_SIZE, Image.INTERPOLATE_LANCZOS)
		index[s[0]] = cells.size()
		cells.append(img)
	if cells.is_empty():
		return {}
	var rows := (cells.size() + ICONS_PER_ROW - 1) / ICONS_PER_ROW
	var atlas := Image.create(ICONS_PER_ROW * ICON_SIZE, rows * ICON_SIZE, false, Image.FORMAT_RGBA8)
	for i in cells.size():
		atlas.blit_rect(cells[i], Rect2i(0, 0, ICON_SIZE, ICON_SIZE),
				Vector2i((i % ICONS_PER_ROW) * ICON_SIZE, (i / ICONS_PER_ROW) * ICON_SIZE))
	atlas.save_png(OUT_DIR + "/icons.png")
	return index


## Texturas da interface usadas no tema do jogo (Eu4Theme): [arquivo de saída, origem, lado para reduzir ou 0].
const UI_TEXTURES := [["panel", "gfx/interface/tiles_dialog.dds", 0], ["panel_small", "gfx/interface/tiles_dialog.dds", 48],
		["button", "gfx/interface/button_straight_255_32.dds", 0], ["scroll_track", "gfx/interface/scroll_track.dds", 0],
		["scroll_grabber", "gfx/interface/scroll_drager.dds", 0]]


## Molduras de janela, botões e barra de rolagem do EU4 em user://eu4/ui/.
func _make_ui() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR + "/ui")
	for u in UI_TEXTURES:
		var out: String = OUT_DIR + "/ui/%s.png" % u[0]
		if FileAccess.file_exists(out):
			DirAccess.remove_absolute(out)
		var rel: String = u[1]
		if not _index.has(rel):
			rel = rel.get_basename() + ".tga"
			if not _index.has(rel):
				continue
		var img := _load_icon(rel)
		if img == null:
			continue
		if int(u[2]) > 0:
			img.resize(u[2], u[2], Image.INTERPOLATE_LANCZOS)
		img.save_png(out)


## Telas do EU4 que o jogo monta (Eu4Gui): interface/<nome>.gui.
const GUI_FILES := ["topbar", "speed_controls", "minimappanel", "provinceview", "countryview", "countrycourtview",
		"countrygovernmentview", "countrytechnologyview", "countryideasview",
		"countryeconomyview", "countryreligionview",
		"macrobuildinterface_override", "macrobuildinterface", "countrydiplomacyview", "countrystabilityview",
		"unitpanel_card", "unitpanel_main", "unitpanel_sub", "peaceview", "frontend", "countrydecisionsview", "countrytradeview", "countryestatesview", "estate_privileges", "countrymilitaryview", "countrysubjectsview", "core", "siege", "load_screen", "eventwindow", "mapicons", "hre", "hre_vote", "menubar", "great_powers", "papacy"]   # o _override vem antes: as janelas dele valem
## Ícones de terreno da tela da província (GFX_combat_terrain_<terreno do EU4>).
const COMBAT_TERRAINS := [
		"GFX_combat_terrain_coastal_desert", "GFX_combat_terrain_coastline", "GFX_combat_terrain_desert",
		"GFX_combat_terrain_desert_mountain", "GFX_combat_terrain_drylands", "GFX_combat_terrain_farmlands",
		"GFX_combat_terrain_forest", "GFX_combat_terrain_glacier", "GFX_combat_terrain_grasslands",
		"GFX_combat_terrain_highlands", "GFX_combat_terrain_hills", "GFX_combat_terrain_jungle",
		"GFX_combat_terrain_marsh", "GFX_combat_terrain_mountain", "GFX_combat_terrain_ocean",
		"GFX_combat_terrain_plains", "GFX_combat_terrain_savannah", "GFX_combat_terrain_steppe",
		"GFX_combat_terrain_woods"]
## Sprites usados pelo jogo além dos citados nos .gui (botões dos modos de mapa).
const GUI_EXTRA_PREFIXES := ["privilege_", "GFX_text_", "GFX_emperor_", "GFX_imperial_diet_incident_", "GFX_icon_institution_"]   # sprites usados pelo código do EU4, não pelos .gui
const GUI_EXTRA_SUFFIXES := ["_eventPicture"]   # imagens dos eventos (picture = X_eventPicture nos events/)
const GUI_EXTRA_SPRITES := ["GFX_minimap_bg", "GFX_minimap", "GFX_policy_icon_frame_free", "ToolTip", "GFX_crownland", "GFX_sale_of_titles", "GFX_summon_the_diet", "GFX_seize_land", "GFX_estate_loyalty_L", "GFX_estate_influence_L", "GFX_estate_territory_L", "GFX_diplomacy_action_economy", "GFX_mapmode_political", "GFX_mapmode_terrain", "GFX_mapmode_culture",
		"GFX_mapmode_religion", "GFX_mapmode_trade_goods", "GFX_mapmode_trade", "GFX_mapmode_areas",
		"GFX_mapmode_institutions", "GFX_mapmode_diplomatic", "GFX_scroll_up", "GFX_scroll_down", "GFX_scroll_drager",
		"GFX_scroll_track", "GFX_country_icon_religion",
		"GFX_diplomacy_alliances", "GFX_diplomacy_royalmarriage", "GFX_diplomacy_leadvassal",
		"GFX_diplomacy_amvassal", "GFX_diplomacy_leadunions", "GFX_diplomacy_inunion",
		"GFX_diplomacy_guaranteed", "GFX_diplomacy_guaranting", "GFX_diplomacy_we_increase_relation",
		"GFX_diplomacy_they_increase_relation", "GFX_diplomacy_war", "GFX_diplomacy_leadmarch",
		"GFX_diplomacy_action_relation", "GFX_diplomacy_action_alliance", "GFX_diplomacy_action_requestpeace",
		"GFX_diplomacy_action_dynasty", "GFX_diplomacy_action_influence", "GFX_diplomacy_action_favors", "GFX_diplomacy_action_access", "GFX_diplomacy_action_great_powers", "GFX_diplomacy_action_papacy", "GFX_apostolicae_servitutis", "GFX_praeclara_carissimi", "GFX_immensa_aeterni_dei", "GFX_libertas_ecclesiae", "GFX_illius_qui_se_pro_divini", "GFX_dei_gratia_rex", "GFX_golden_bull", "GFX_golden_bull_selected", "GFX_first_concession_harsh", "GFX_first_concession_concilatory", "GFX_second_concession_harsh", "GFX_second_concession_concilatory", "GFX_third_concession_harsh", "GFX_third_concession_concilatory", "GFX_fourth_concession_harsh", "GFX_fourth_concession_concilatory", "GFX_locked_building_slot", "GFX_center_of_trade_inland_1", "GFX_center_of_trade_inland_2", "GFX_center_of_trade_inland_3", "GFX_center_of_trade_coastal_1", "GFX_center_of_trade_coastal_2", "GFX_center_of_trade_coastal_3", "GFX_diplomacy_coalitions",
		"GFX_icon_vassal", "GFX_icon_march", "GFX_icon_appanage", "GFX_court_union", "GFX_subject_colony_icon", "GFX_subject_tributary_state", "GFX_icon_crown_colony", "GFX_icon_private_enterprise", "GFX_icon_self_governing_colony", "GFX_icon_eyalet", "GFX_icon_core_eyalet", "GFX_icon_commercial_enterprise", "GFX_icon_trade_protectorate", "GFX_icon_hereditary_pronoia_subject_type", "GFX_icon_pronoia_subject_type", "GFX_icon_cultural_sphere_of_influence_subject", "GFX_icon_incorporated_vassal_subject_type", "GFX_icon_nahuatl_tributary", "GFX_icon_european_colony", "GFX_icon_mongol_brother_realm_subject_type", "GFX_icon_integrated_personal_union_subject_type", "GFX_icon_soyurghal_subject_type"]
const SPRITE_KINDS := ["spritetype", "frameanimatedspritetype", "textspritetype", "corneredtilespritetype",
		"maskedshieldtype", "progressbartype"]


func _kv(items: Array) -> Dictionary:
	var d := {}
	for kv in items:
		var k := (kv[0] as String).to_lower()
		if k != "" and not d.has(k):
			d[k] = kv[1]
	return d


func _xy(v: Variant) -> Array:
	if not (v is Array):
		return [0, 0]
	var d := _kv(v)
	return [int(str(d.get("x", "0")).to_float()), int(str(d.get("y", "0")).to_float())]


## Textura de um sprite (caminho do .gfx) -> PNG em gui/ ("gfx/interface/x.png"), ou "" se não houver.
func _gui_texture(path: String, done: Dictionary) -> String:
	var rel := path.to_lower().replace("\\", "/")
	while rel.contains("//"):
		rel = rel.replace("//", "/")
	if done.has(rel):
		return done[rel]
	var src := rel
	if not _index.has(src):
		src = rel.get_basename() + (".tga" if rel.get_extension() == "dds" else ".dds")
	var out := ""
	if _index.has(src):
		# nas telas, alfa todo zerado só é erro de leitura em .tga (há .dds transparentes de propósito)
		var img := _load_icon(src, src.ends_with(".tga"))
		if img != null:
			out = rel.get_basename() + ".png"
			DirAccess.make_dir_recursive_absolute((OUT_DIR + "/gui/" + out).get_base_dir())
			img.save_png(OUT_DIR + "/gui/" + out)
	done[rel] = out
	return out


func _collect_refs(items: Array, sprites: Dictionary, fonts: Dictionary) -> void:
	for kv in items:
		var k := (kv[0] as String).to_lower()
		if kv[1] is Array:
			_collect_refs(kv[1], sprites, fonts)
		elif k in ["spritetype", "quadtexturesprite"]:
			sprites[kv[1]] = true
		elif k in ["font", "buttonfont"]:
			fonts[kv[1]] = true


func _collect_defs(items: Array, defs: Dictionary, font_defs: Dictionary, textcolors := {}) -> void:
	for kv in items:
		if not (kv[1] is Array):
			continue
		var k := (kv[0] as String).to_lower()
		var d := _kv(kv[1])
		if k in SPRITE_KINDS and d.has("name"):
			if not defs.has(d["name"]):
				defs[d["name"]] = [k, d]
		elif k == "bitmapfont" and d.has("name"):
			if not font_defs.has(d["name"]):
				var tc := {}
				for x in kv[1]:
					if (x[0] as String).to_lower() == "textcolors" and x[1] is Array:
						tc = _colors(x[1])
				d["_textcolors"] = tc
				font_defs[d["name"]] = d
		elif k == "textcolors":
			if textcolors.is_empty():
				textcolors.merge(_colors(kv[1]))
		else:
			_collect_defs(kv[1], defs, font_defs, textcolors)


## textcolors = { G = { 0 255 0 } ... } -> {"G": [0, 255, 0]} (letras com maiúsculas: g ≠ G).
static func _colors(items: Array) -> Dictionary:
	var out := {}
	for kv in items:
		if kv[0] != "" and kv[1] is Array:
			var rgb := []
			for x in kv[1]:
				if x[0] == "" and x[1] is String and (x[1] as String).is_valid_float():
					rgb.append(int(float(x[1])))
			if rgb.size() >= 3:
				out[kv[0]] = rgb.slice(0, 3)
	return out


## Telas do EU4 (GUI_FILES) em user://eu4/gui/: gui.json (árvores dos .gui já lidas, sprites e
## fontes usados) + texturas em PNG + fontes (.fnt e página em PNG).
func _make_gui() -> void:
	_remove_tree(OUT_DIR + "/gui")
	var by_low := {}
	for k in _list("interface/"):
		by_low[(k as String).to_lower()] = k
	var files := {}
	var used := {}
	var used_fonts := {"tahoma_60": true, "ToolTip_Font": true}   # nomes no mapa (Mapfont) e dicas
	for g in GUI_FILES:
		var rel: String = by_low.get("interface/%s.gui" % g, "")
		if rel == "":
			continue
		var tree := _parse(_text(rel))
		files[g] = tree
		_collect_refs(tree, used, used_fonts)
	if files.is_empty():
		return
	for n in GUI_EXTRA_SPRITES + COMBAT_TERRAINS:
		used[n] = true
	_set_status("Lendo as telas do EU4...")
	var defs := {}
	var font_defs := {}
	var textcolors := {}
	for k in _list("interface/"):
		if (k as String).to_lower().ends_with(".gfx"):
			_collect_defs(_parse(_text(k)), defs, font_defs, textcolors)
	for n in defs:                      # ícones dos privilégios dos estamentos (usados pelo código do EU4)
		for pre in GUI_EXTRA_PREFIXES:
			if str(n).begins_with(pre):
				used[n] = true
		for suf in GUI_EXTRA_SUFFIXES:
			if str(n).ends_with(suf):
				used[n] = true
	DirAccess.make_dir_recursive_absolute(OUT_DIR + "/gui")
	var done := {}
	var sprites := {}
	var names := used.keys()
	names.sort()
	for n in names:
		if not defs.has(n):
			continue
		var kind: String = defs[n][0]
		var d: Dictionary = defs[n][1]
		var s := {"kind": kind}
		for key in [["texturefile", "texture"], ["texturefile1", "texture"], ["texturefile2", "texture2"]]:
			if d.has(key[0]) and d[key[0]] is String and not s.has(key[1]):
				var t := _gui_texture(d[key[0]], done)
				if t != "":
					s[key[1]] = t
		if not s.has("texture"):
			continue
		if d.has("noofframes"):
			s["frames"] = maxi(1, int(str(d["noofframes"]).to_float()))
		if d.has("bordersize"):
			s["border"] = _xy(d["bordersize"])
		if d.has("size"):
			s["size"] = _xy(d["size"])
		sprites[n] = s
	var fonts := {}
	var fnames := used_fonts.keys()
	fnames.sort()
	for n in fnames:
		var fd: Dictionary = font_defs.get(n, {})
		var path: String = str(fd.get("path", "gfx/fonts/" + n)).to_lower().replace("\\", "/")
		var fnt := "gfx/fonts/" + path.get_file() + ".fnt"
		if not _index.has(fnt):
			continue
		var page := _gui_texture("gfx/fonts/" + path.get_file() + ".tga", done)
		if page == "":
			continue
		var f := FileAccess.open(OUT_DIR + "/gui/" + fnt, FileAccess.WRITE)
		f.store_buffer(_bytes(fnt))
		f.close()
		fonts[n] = {"fnt": fnt, "page": page, "color": str(fd.get("color", "0xffffffff")).to_lower()}
		if not (fd.get("_textcolors", {}) as Dictionary).is_empty():
			fonts[n]["textcolors"] = fd["_textcolors"]
	var out := FileAccess.open(OUT_DIR + "/gui/gui.json", FileAccess.WRITE)
	out.store_string(JSON.stringify({"files": files, "sprites": sprites, "fonts": fonts, "textcolors": textcolors}))
	out.close()


## .dds ou .tga -> Image RGBA8 (null se não der). Alfa todo zerado vira opaco.
func _load_icon(rel: String, fix_alpha := true) -> Image:
	var b := _bytes(rel)
	var img: Image = null
	if rel.ends_with(".dds"):
		img = _dds(b)
	else:
		img = Image.new()
		if img.load_tga_from_buffer(b) != OK:
			return null
	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	if fix_alpha and img.get_used_rect().size == Vector2i.ZERO:
		img.convert(Image.FORMAT_RGB8)
		img.convert(Image.FORMAT_RGBA8)
	return img


## Leitor de DDS (o Godot não carrega DDS de um buffer): RGB(A) sem compressão com máscaras
## e DXT1/3/5 (descomprimido pelo próprio Image).
func _dds(b: PackedByteArray) -> Image:
	if b.size() < 128 or b.slice(0, 4).get_string_from_ascii() != "DDS ":
		return null
	var h := b.decode_u32(12)
	var w := b.decode_u32(16)
	var pf_flags := b.decode_u32(80)
	var four := b.slice(84, 88).get_string_from_ascii()
	if w == 0 or h == 0 or w > 8192 or h > 8192:
		return null
	if pf_flags & 0x4:              # DDPF_FOURCC
		var fmt := {"DXT1": Image.FORMAT_DXT1, "DXT3": Image.FORMAT_DXT3, "DXT5": Image.FORMAT_DXT5}
		if not fmt.has(four):
			return null
		var size := ((w + 3) / 4) * ((h + 3) / 4) * (8 if four == "DXT1" else 16)
		if b.size() < 128 + size:
			return null
		var img := Image.create_from_data(w, h, false, fmt[four], b.slice(128, 128 + size))
		img.decompress()
		return img
	var bits := b.decode_u32(88)
	var bpp := bits / 8
	if bpp < 2 or bpp > 4 or b.size() < 128 + w * h * bpp:
		return null
	var masks := [b.decode_u32(92), b.decode_u32(96), b.decode_u32(100),
			b.decode_u32(104) if pf_flags & 0x1 else 0]
	var shift := []
	var scale := []
	for m in masks:
		var sh := 0
		var mm: int = m
		if mm == 0:
			shift.append(0)
			scale.append(0.0)
			continue
		while mm & 1 == 0:
			mm >>= 1
			sh += 1
		shift.append(sh)
		scale.append(255.0 / float(mm))
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var o := 0
	var p := 128
	for i in w * h:
		var v: int
		if bpp == 4:
			v = b.decode_u32(p)
		elif bpp == 3:
			v = b[p] | (b[p + 1] << 8) | (b[p + 2] << 16)
		else:
			v = b.decode_u16(p)
		p += bpp
		for c in 3:
			out[o + c] = int(((v & masks[c]) >> shift[c]) * scale[c] + 0.5) if masks[c] != 0 else 0
		out[o + 3] = int(((v & masks[3]) >> shift[3]) * scale[3] + 0.5) if masks[3] != 0 else 255
		o += 4
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, out)


## BMP de 8 bits (paleta) -> [largura, altura, índices de cima para baixo]; [] se não der.
func _bmp8(rel: String) -> Array:
	var b := _bytes(rel)
	if b.size() < 54 or b[0] != 0x42 or b[1] != 0x4D or b.decode_u16(28) != 8 or b.decode_u32(30) != 0:
		return []
	var off := b.decode_u32(10)
	var bw := b.decode_s32(18)
	var bh := b.decode_s32(22)
	var bottom_up := bh > 0
	bh = absi(bh)
	var row := ((bw * 8 + 31) / 32) * 4
	if off + row * bh > b.size():
		return []
	var data := PackedByteArray()
	for y in bh:
		var src := off + (bh - 1 - y if bottom_up else y) * row
		data.append_array(b.slice(src, src + bw))
	return [bw, bh, data]


## "ile_de_france_area" -> "Ile De France" (mesma regra do tools/import_eu4.py).
static func pretty_key(key: String, suffix := "") -> String:
	if suffix != "" and key.ends_with(suffix):
		key = key.left(-suffix.length())
	var words := []
	for wd in key.split("_", false):
		words.append(wd.left(1).to_upper() + wd.substr(1))
	return " ".join(words)


## Terreno do EU4: terrain_override do terrain.txt > árvores (trees.bmp, >= 30% da província) >
## terreno mais comum no terrain.bmp (sem contar água). Amostra a cada 2 px. Preenche `terrains`
## (rótulo em português, custo de movimento, defesa, limite de suprimento...) e retorna id -> rótulo.
func _eu4_terrain(ids: PackedByteArray, w: int, h: int, n_prov: int, terrains: Array) -> Dictionary:
	if not (_index.has("map/terrain.txt") and _index.has("map/terrain.bmp")):
		return {}
	_set_status("Lendo o terreno (terrain.bmp)...")
	var tb := _bmp8("map/terrain.bmp")
	if tb.is_empty() or tb[0] != w or tb[1] != h:
		return {}
	var pt: Dictionary = _json("res://data/geografia_pt.json").get("terrenos", {})
	var top := {}
	for kv in _parse(_text("map/terrain.txt")):
		if kv[0] != "" and not top.has(kv[0]):
			top[kv[0]] = kv[1]
	var override := {}
	var water := {}
	var seen := {}
	for c in top.get("categories", []):
		if not (c[1] is Array) or c[0] == "pti":
			continue
		var t := {"id": pt.get(c[0], c[0]), "eu4": c[0]}
		for kv in c[1]:
			if kv[0] in ["movement_cost", "defence", "supply_limit", "local_development_cost"] and str(kv[1]).is_valid_float():
				t[kv[0]] = float(kv[1])
			elif kv[0] == "is_water" and str(kv[1]) == "yes":
				water[c[0]] = true
			elif kv[0] == "terrain_override" and kv[1] is Array:
				for x in kv[1]:
					if x[0] == "" and str(x[1]).is_valid_int() and not override.has(int(x[1])):
						override[int(x[1])] = c[0]
		if not seen.has(t["id"]) and not water.has(c[0]):
			seen[t["id"]] = true
			terrains.append(t)
	var idx_type := {}
	for e in top.get("terrain", []):
		if e[1] is Array:
			var typ := ""
			for kv in e[1]:
				if kv[0] == "type":
					typ = str(kv[1])
			for kv in e[1]:
				if kv[0] == "color" and kv[1] is Array and typ != "":
					for x in kv[1]:
						if x[0] == "" and str(x[1]).is_valid_int():
							idx_type[int(x[1])] = typ
	var tree_type := {}
	for e in top.get("tree", []):
		if e[1] is Array:
			var typ := ""
			for kv in e[1]:
				if kv[0] == "terrain":
					typ = str(kv[1])
			if typ in ["forest", "woods", "jungle"]:
				for kv in e[1]:
					if kv[0] == "color" and kv[1] is Array:
						for x in kv[1]:
							if x[0] == "" and str(x[1]).is_valid_int():
								tree_type[int(x[1])] = typ
	# contagem por província (amostra a cada 2 px)
	var counts := PackedInt32Array()
	counts.resize(n_prov * 256)
	var total := PackedInt32Array()
	total.resize(n_prov)
	var tdata: PackedByteArray = tb[2]
	var tree_names: Array = tree_type.values()
	var tnames := {}
	for t in tree_names:
		tnames[t] = true
	var tree_list: Array = tnames.keys()
	tree_list.sort()
	var tree_cnt := []
	for t in tree_list:
		var a := PackedInt32Array()
		a.resize(n_prov)
		tree_cnt.append(a)
	var tv := PackedByteArray()
	var tw := 0
	var th := 0
	if _index.has("map/trees.bmp") and not tree_list.is_empty():
		var tr := _bmp8("map/trees.bmp")
		if not tr.is_empty():
			tw = tr[0]
			th = tr[1]
			tv = tr[2]
	var tree_slot := PackedInt32Array()      # índice do trees.bmp -> posição em tree_list (-1 = não é árvore)
	tree_slot.resize(256)
	tree_slot.fill(-1)
	for i in tree_type:
		tree_slot[i] = tree_list.find(tree_type[i])
	for y in range(0, h, 2):
		if y % 256 == 0:
			_set_status("Lendo o terreno (terrain.bmp)... %d%%" % (100 * y / h))
		var ty := y * th / h
		for x in range(0, w, 2):
			var i := y * w + x
			var q: int = ids[i * 3] | (ids[i * 3 + 1] << 8)
			counts[q * 256 + tdata[i]] += 1
			total[q] += 1
			if tw > 0:
				var s: int = tree_slot[tv[ty * tw + x * tw / w]]
				if s >= 0:
					tree_cnt[s][q] += 1
	var sorted_types: Array = []
	for i in idx_type:
		if not (idx_type[i] in sorted_types):
			sorted_types.append(idx_type[i])
	sorted_types.sort()
	var out := {}
	for pid in range(1, n_prov):
		var cat: String = override.get(pid, "")
		if cat == "" and tw > 0 and total[pid] > 0:
			var best := -1
			var best_f := -1.0
			for s in tree_list.size():
				var fr: float = float(tree_cnt[s][pid]) / total[pid]
				if fr > best_f:
					best_f = fr
					best = s
			if best >= 0 and best_f >= 0.3:
				cat = tree_list[best]
		if cat == "":
			var score := {}
			for i in idx_type:
				var c: int = counts[pid * 256 + i]
				if c > 0 and not water.has(idx_type[i]):
					score[idx_type[i]] = score.get(idx_type[i], 0) + c
			var best_s := 0
			for typ in sorted_types:
				if score.get(typ, 0) > best_s:
					best_s = score[typ]
					cat = typ
		if cat != "" and not water.has(cat):
			out[pid] = pt.get(cat, cat)
	return out


## Áreas, regiões, super-regiões e continentes (map/area.txt etc.).
func _geography() -> Dictionary:
	var pt := _json("res://data/geografia_pt.json")
	var g := {"areas": [], "regions": [], "superregions": [], "continents": [],
			"area_of": {}, "region_of": {}, "superregion_of": {}, "continent_of": {}}
	var region_of_area := {}
	var super_of_region := {}
	for e in _blocks("map/superregion.txt"):
		if e[0] == "new_world_superregion":
			continue
		g["superregions"].append({"id": e[0], "name": pt["superregioes"].get(e[0], pretty_key(e[0], "_superregion"))})
		for x in e[1]:
			if x[0] == "" and not super_of_region.has(x[1]):
				super_of_region[x[1]] = e[0]
	for e in _blocks("map/region.txt"):
		if e[0] == "random_new_world_region":
			continue
		g["regions"].append({"id": e[0], "name": pt["regioes"].get(e[0], _loc.get(e[0], pretty_key(e[0], "_region"))),
				"superregion": super_of_region.get(e[0], "")})
		for kv in e[1]:
			if kv[0] == "areas" and kv[1] is Array:
				for x in kv[1]:
					if x[0] == "" and not region_of_area.has(x[1]):
						region_of_area[x[1]] = e[0]
	for e in _blocks("map/area.txt"):
		var reg: String = region_of_area.get(e[0], "")
		var base := hashed_color(reg if reg != "" else e[0])
		var k := (e[0] as String).md5_buffer()
		var bc := Color8(base[0], base[1], base[2])
		var c2 := Color.from_hsv(fposmod(bc.h + (k[0] - 128) / 2600.0, 1.0),
				clampf(bc.s + (k[1] - 128) / 900.0, 0.3, 1.0), clampf(bc.v + (k[2] - 128) / 700.0, 0.4, 1.0))
		g["areas"].append({"id": e[0], "name": _loc.get(e[0], pretty_key(e[0], "_area")), "region": reg,
				"color": [int(c2.r * 255), int(c2.g * 255), int(c2.b * 255)]})
		for x in e[1]:
			if x[0] == "" and str(x[1]).is_valid_int():
				var pid := int(x[1])
				if not g["area_of"].has(pid):
					g["area_of"][pid] = e[0]
				if reg != "":
					if not g["region_of"].has(pid):
						g["region_of"][pid] = reg
					if super_of_region.get(reg, "") != "" and not g["superregion_of"].has(pid):
						g["superregion_of"][pid] = super_of_region[reg]
	for e in _blocks("map/continent.txt"):
		if e[0] in ["island_check_provinces", "new_world"]:
			continue
		g["continents"].append({"id": e[0], "name": pt["continentes"].get(e[0], pretty_key(e[0]))})
		for x in e[1]:
			if x[0] == "" and str(x[1]).is_valid_int() and not g["continent_of"].has(int(x[1])):
				g["continent_of"][int(x[1])] = e[0]
	return g


## Árvores adm/dip/mil (common/technologies) e grupos tecnológicos (common/technology.txt).
func _technologies(buildings: Array, groups: Array) -> Dictionary:
	var bids := {}
	for b in buildings:
		bids[b["id"]] = true
	var techs := {}
	for cat in ["adm", "dip", "mil"]:
		var rel := "common/technologies/%s.txt" % cat
		if not _index.has(rel):
			continue
		var lst := []
		for kv in _parse(_text(rel)):
			if kv[0] != "technology" or not (kv[1] is Array):
				continue
			var t := {"level": lst.size(), "year": 0, "modifiers": {}, "buildings": [], "unlocks": [], "units": [],
					"institutions": {}}
			var lk := "%s_tech_cs_%d_name" % [cat, lst.size()]
			if _loc.has(lk):
				t["name"] = _loc[lk]
			for x in kv[1]:
				var k: String = x[0]
				var v = x[1]
				if k == "":
					continue
				if k == "year" and str(v).is_valid_float():
					t["year"] = int(float(v))
				elif k == "expects_institution" and v is Array:
					for y in v:
						if y[0] != "" and str(y[1]).is_valid_float():
							t["institutions"][y[0]] = _int_if_whole(float(y[1]))
				elif k == "enable" and v is String:
					t["units"].append(v)
				elif v is String and v == "yes":
					t["buildings" if bids.has(k) else "unlocks"].append(k)
				elif k != "sprite_level" and v is String and (v as String).is_valid_float():
					t["modifiers"][k] = _int_if_whole(float(v))
			lst.append(t)
		techs[cat] = lst
	if _index.has("common/technology.txt"):
		for kv in _parse(_text("common/technology.txt")):
			if kv[0] == "groups" and kv[1] is Array:
				for g in kv[1]:
					if g[0] != "" and g[1] is Array:
						var d := {"id": g[0], "start_level": 0, "cost_modifier": 0}
						for x in g[1]:
							if x[0] == "start_level" and str(x[1]).is_valid_float():
								d["start_level"] = int(float(x[1]))
							elif x[0] == "start_cost_modifier" and str(x[1]).is_valid_float():
								d["cost_modifier"] = _int_if_whole(float(x[1]))
						groups.append(d)
	return techs


const TRIGGER_KEYS := {"tag": "tag", "primary_culture": "primary_culture", "culture_group": "culture_group",
		"religion": "religion", "religion_group": "religion_group", "technology_group": "tech_group",
		"government": "government"}
const FALSE_AT_START := ["is_revolutionary", "is_revolution_target", "is_federation_nation", "is_colonial_nation",
		"is_client_nation", "has_country_flag", "primitives"]


## Condição de trigger do EU4 (só as que dá para saber em 1444; o resto conta como falsa).
func _eval_cond(k: String, v: Variant, ctx: Dictionary) -> bool:
	if k == "":
		return true
	var kl := k.to_lower()
	if kl in ["or", "and", "not"]:
		if not (v is Array):
			return false
		var any := false
		var all := true
		for x in v:
			if x[0] == "":
				continue
			if _eval_cond(x[0], x[1], ctx):
				any = true
			else:
				all = false
		return any if kl == "or" else (all if kl == "and" else not any)
	if not (v is String):
		return false
	if kl == "always":
		return v == "yes"
	if TRIGGER_KEYS.has(kl):
		return str(ctx.get(TRIGGER_KEYS[kl], "")) == v
	if kl in FALSE_AT_START:
		return v == "no"        # nada disso é verdade em 1444
	return false


func _idea_mods(items: Array) -> Dictionary:
	var out := {}
	for kv in items:
		if kv[0] != "" and kv[1] is String:
			if (kv[1] as String).is_valid_float():
				out[kv[0]] = _int_if_whole(float(kv[1]))
			elif kv[1] == "yes":
				out[kv[0]] = true
	return out


## Grupos de ideias (com category) e ideias nacionais (free = yes). Cada país recebe em "ideas" o
## primeiro conjunto livre (na ordem dos arquivos) cujo trigger ele cumpre: nacional > de grupo > genérico.
func _ideas(countries: Array, culture_group_of: Dictionary, religion_group_of: Dictionary, national: Array) -> Array:
	var pt: Dictionary = _json("res://data/ideias_pt.json").get("grupos", {})
	var groups := []
	var free_sets := []
	for f in _list("common/ideas/"):
		for e in _parse(_text(f)):
			if e[0] == "" or not (e[1] is Array):
				continue
			var name: String = e[0]
			var st := {"id": name, "name": pt.get(name, _loc.get(name, pretty_key(name, "_ideas"))), "start": {},
					"bonus": {}, "ideas": []}
			var trigger = null
			var free := false
			# prefixo das ideias: "norse_ideas_x" e "fra_x" (FRA_ideas) viram "X"
			var prefix := name.to_lower() + "_"
			var full := false
			for kv in e[1]:
				if (kv[0] as String).to_lower().begins_with(prefix):
					full = true
					break
			if not full:
				prefix = name.to_lower().trim_suffix("_ideas") + "_"
			for kv in e[1]:
				var k: String = kv[0]
				if k == "category" and kv[1] is String:
					st["category"] = (kv[1] as String).to_lower()
				elif k in ["start", "bonus"] and kv[1] is Array:
					st[k] = _idea_mods(kv[1])
				elif k == "free":
					free = kv[1] is String and kv[1] == "yes"
				elif k == "trigger" and kv[1] is Array:
					trigger = kv[1]
				elif k != "" and not (k in ["ai_will_do", "important"]) and kv[1] is Array:
					st["ideas"].append({"id": k, "name": _loc.get(k,
							pretty_key(k.substr(prefix.length()) if k.to_lower().begins_with(prefix) else k)),
							"modifiers": _idea_mods(kv[1])})
			if free:
				free_sets.append([st, trigger])
			elif st.has("category"):
				if trigger != null:
					st["restricted"] = true     # exige governo/condição especial
				groups.append(st)
	var used := {}
	for c in countries:
		var ctx: Dictionary = c.duplicate()
		ctx["culture_group"] = culture_group_of.get(c.get("primary_culture", ""), "")
		ctx["religion_group"] = religion_group_of.get(c.get("religion", ""), "")
		for fs in free_sets:
			var ok := true
			if fs[1] != null:
				for x in fs[1]:
					if x[0] != "" and not _eval_cond(x[0], x[1], ctx):
						ok = false
						break
			if ok:
				c["ideas"] = fs[0]["id"]
				used[fs[0]["id"]] = true
				break
	for fs in free_sets:
		if used.has(fs[0]["id"]):
			national.append(fs[0])
	return groups


const COUNTRY_TRIGGERS := {"technology_group": "tech_group", "government": "government",
		"primary_culture": "primary_culture", "religion": "religion", "tag": "tag"}


## Condição de país (owner = { ... }) para o history das instituições.
func _eval_country(k: String, v: Variant, c: Dictionary) -> bool:
	if k == "":
		return true
	var kl := k.to_lower()
	if kl in ["or", "and", "not"]:
		if not (v is Array):
			return false
		var any := false
		var all := true
		for x in v:
			if x[0] == "":
				continue
			if _eval_country(x[0], x[1], c):
				any = true
			else:
				all = false
		return any if kl == "or" else (all if kl == "and" else not any)
	if not (v is String):
		return false
	if COUNTRY_TRIGGERS.has(kl):
		return str(c.get(COUNTRY_TRIGGERS[kl], "")) == v
	if kl == "has_reform":
		return v in c.get("reforms", [])
	if kl in FALSE_AT_START or kl == "is_playing_custom_nation":
		return v == "no"
	return false


## Condição de província (history das instituições). p = província (com culture_group), c = dono.
func _eval_province(k: String, v: Variant, p: Dictionary, c: Variant) -> bool:
	if k == "":
		return true
	var kl := k.to_lower()
	if kl in ["or", "and", "not"]:
		if not (v is Array):
			return false
		var any := false
		var all := true
		for x in v:
			if x[0] == "":
				continue
			if _eval_province(x[0], x[1], p, c):
				any = true
			else:
				all = false
		return any if kl == "or" else (all if kl == "and" else not any)
	if kl == "owner":
		if c == null or not (v is Array):
			return false
		for x in v:
			if x[0] != "" and not _eval_country(x[0], x[1], c):
				return false
		return true
	if not (v is String):
		return false
	if kl == "is_year":
		return (v as String).is_valid_int() and int(v) <= CUTOFF / 10000
	if kl in ["continent", "region", "superregion", "area", "culture", "culture_group", "religion", "trade_goods"]:
		return str(p.get(kl, "")) == v
	if kl == "province_id":
		return (v as String).is_valid_int() and int(v) == int(p["id"])
	return false


func _date_or(s: String, default: int) -> int:
	var p := s.split(".")
	while p.size() < 3:
		p.append("1")
	if not (p[0].is_valid_int() and p[1].is_valid_int() and p[2].is_valid_int()):
		return default
	return int(p[0]) * 10000 + int(p[1]) * 100 + int(p[2])


## Relações ativas na data (history/diplomacy) [{type, first, second, subject_type?}], imperador do
## Sacro Império e imperador celestial.
func _diplomacy() -> Array:
	var rel := []
	var emperor := ""
	var celestial := ""
	for f in _list("history/diplomacy/"):
		var dated := []
		for kv in _parse(_text(f)):
			if kv[0] == "" or not (kv[1] is Array):
				continue
			var dd := _date(kv[0])
			if dd >= 0:
				dated.append([dd, kv[1]])
				continue
			var d := {}
			for x in kv[1]:
				if x[0] != "" and x[1] is String:
					d[x[0]] = x[1]
			if d.has("first") and d.has("second") and _date_or(d.get("start_date", "1.1.1"), 99999999) <= CUTOFF \
					and CUTOFF < _date_or(d.get("end_date", "9999.1.1"), 99999999):
				var r := {"type": kv[0], "first": d["first"], "second": d["second"]}
				if d.has("subject_type"):
					r["subject_type"] = d["subject_type"]
				rel.append(r)
		dated.sort_custom(func(a, b): return a[0] < b[0])
		for e in dated:
			if e[0] <= CUTOFF:
				for x in e[1]:
					if x[0] == "emperor" and x[1] is String:
						emperor = "" if x[1] == "---" else x[1]
					elif x[0] == "celestial_emperor" and x[1] is String:
						celestial = "" if x[1] == "---" else x[1]
	return [rel, emperor, celestial]


const RECENT_WAR_YEARS := 10


func _dstr(d: int) -> String:
	return "%d.%d.%d" % [d / 10000, (d / 100) % 100, d % 100]


## Guerras ativas na data e as que acabaram nos últimos RECENT_WAR_YEARS anos (mesma regra do script Python).
func _wars() -> Array:
	var out := []
	var since := CUTOFF - RECENT_WAR_YEARS * 10000
	for f in _list("history/wars/"):
		var items := _parse(_text(f))
		var dated := []
		for kv in items:
			if kv[0] != "" and kv[1] is Array:
				var d := _date(kv[0])
				if d >= 0 and d <= CUTOFF:
					dated.append([d, kv[1]])
		if dated.is_empty():
			continue
		dated.sort_custom(func(a, b): return a[0] < b[0])
		var att := []
		var de := []
		var att_now := {}
		var de_now := {}
		var battles := []
		for e in dated:
			for x in e[1]:
				var k: String = x[0]
				var v = x[1]
				if k == "add_attacker" and v is String:
					att_now[v] = true
					if not (v in att):
						att.append(v)
				elif k == "add_defender" and v is String:
					de_now[v] = true
					if not (v in de):
						de.append(v)
				elif k == "rem_attacker" and v is String:
					att_now.erase(v)
				elif k == "rem_defender" and v is String:
					de_now.erase(v)
				elif k == "battle" and v is Array:
					var b := {"date": _dstr(e[0])}
					for bv in v:
						if bv[0] == "name" and bv[1] is String:
							b["name"] = bv[1]
						elif bv[0] == "location" and str(bv[1]).is_valid_int() and not str(bv[1]).begins_with("-"):
							b["location"] = int(bv[1])
						elif bv[0] == "result" and bv[1] is String:
							b["attacker_won"] = bv[1] == "yes"
						elif bv[0] in ["attacker", "defender"] and bv[1] is Array:
							var side := {}
							for y in bv[1]:
								if y[0] in ["country", "commander"] and y[1] is String:
									side[y[0]] = y[1]
								elif y[0] in ["infantry", "cavalry", "artillery", "losses"] and y[1] is String \
										and (y[1] as String).is_valid_int() and not (y[1] as String).begins_with("-"):
									side[y[0]] = int(y[1])
							b[bv[0]] = side
					battles.append(b)
		var active := not att_now.is_empty() and not de_now.is_empty()
		if not active and dated[dated.size() - 1][0] < since:
			continue
		var name := f.get_file()
		for kv in items:
			if kv[0] == "name" and kv[1] is String:
				name = kv[1]
				break
		var w := {"name": name, "start": _dstr(dated[0][0]), "end": "" if active else _dstr(dated[dated.size() - 1][0]),
				"attackers": att, "defenders": de, "battles": battles}
		if active:
			var a1 := att_now.keys()
			a1.sort()
			var d1 := de_now.keys()
			d1.sort()
			w["active"] = a1 + d1
		for kv in items:
			if kv[0] == "war_goal" and kv[1] is Array:
				var g := {}
				for y in kv[1]:
					if y[0] in ["type", "casus_belli"] and y[1] is String:
						g[y[0]] = y[1]
					elif y[0] == "province" and str(y[1]).is_valid_int() and not str(y[1]).begins_with("-"):
						g["province"] = int(y[1])
				if not g.is_empty():
					w["war_goal"] = g
				break
		out.append(w)
	return out


## Instituições [{id, name, color, bonus, start_date, start_province}, trigger history ou null].
func _institutions() -> Array:
	var pt := _json("res://data/instituicoes_pt.json")
	var out := []
	for f in _list("common/institutions/"):
		for e in _parse(_text(f)):
			if e[0] == "" or not (e[1] is Array):
				continue
			var inst := {"id": e[0], "name": pt.get("nomes", {}).get(e[0], pretty_key(e[0])),
					"color": pt.get("cores", {}).get(e[0], hashed_color(e[0])), "bonus": {}}
			var hist = null
			for kv in e[1]:
				if kv[0] == "bonus" and kv[1] is Array:
					inst["bonus"] = _idea_mods(kv[1])
				elif kv[0] == "historical_start_date" and kv[1] is String:
					inst["start_date"] = kv[1]
				elif kv[0] == "historical_start_province" and str(kv[1]).is_valid_int():
					inst["start_province"] = int(kv[1])
				elif kv[0] == "history" and kv[1] is Array:
					hist = kv[1]
			out.append([inst, hist])
	return out


## Tipos de conselheiro (categoria e efeitos) e conselheiros históricos (nome, província, nível, datas).
func _advisors(defs: Dictionary, advisors: Array) -> Array:
	var pt := _json("res://data/conselheiros_pt.json")
	var types := []
	var known := {}
	for f in _list("common/advisortypes/"):
		for e in _parse(_text(f)):
			if e[0] == "" or not (e[1] is Array):
				continue
			var cat := ""
			var rest := []
			for kv in e[1]:
				if kv[0] == "monarch_power" and kv[1] is String:
					cat = kv[1]
				elif kv[0] != "chance":
					rest.append(kv)
			if cat == "":
				continue
			types.append({"id": e[0], "name": pt.get(e[0], pretty_key(e[0])), "category": cat.to_lower(),
					"modifiers": _idea_mods(rest)})
			known[e[0]] = true
	for f in _list("history/advisors/"):
		for e in _parse(_text(f)):
			if e[0] != "advisor" or not (e[1] is Array):
				continue
			var a := {}
			for kv in e[1]:
				var k: String = kv[0]
				if k in ["name", "type", "date", "death_date"] and kv[1] is String:
					a[k] = kv[1]
				elif k in ["advisor_id", "location", "skill"] and kv[1] is String and (kv[1] as String).is_valid_int() \
						and not (kv[1] as String).begins_with("-"):
					a["id" if k == "advisor_id" else k] = int(kv[1])
				elif k == "female" and kv[1] is String and kv[1] == "yes":
					a["female"] = true
			if known.has(a.get("type", "")) and defs.has(a.get("location", -1)) and a.has("name"):
				advisors.append(a)
	return types


const UNIT_NUM_KEYS := ["maneuver", "offensive_morale", "defensive_morale", "offensive_fire", "defensive_fire",
		"offensive_shock", "defensive_shock", "hull_size", "base_cannons", "blockade", "sailors", "sail_speed",
		"trade_power"]


## Unidades (common/units/<id>.txt) com o nível e a árvore da tecnologia que as libera.
func _units(technologies: Dictionary) -> Array:
	var unlock := {}
	for cat in ["mil", "dip"]:
		for t in technologies.get(cat, []):
			for u in t["units"]:
				if not unlock.has(u):
					unlock[u] = [cat, t["level"]]
	var out := []
	for f in _list("common/units/"):
		var uid := f.get_file().get_basename()
		var u := {"id": uid, "name": _loc.get(uid, pretty_key(uid)), "type": ""}
		for kv in _parse(_text(f)):
			if kv[0] == "type" and kv[1] is String:
				u["type"] = kv[1]
			elif kv[0] == "unit_type" and kv[1] is String:
				u["unit_type"] = kv[1]
			elif kv[0] in UNIT_NUM_KEYS and str(kv[1]).is_valid_float():
				u[kv[0]] = _int_if_whole(float(kv[1]))
		if unlock.has(uid):
			u["tech"] = unlock[uid][0]
			u["level"] = unlock[uid][1]
		out.append(u)
	return out


## Blocos de topo [nome, itens] de um arquivo de script (vazio se o arquivo não existir).
func _blocks(rel: String) -> Array:
	var out := []
	if _index.has(rel):
		for kv in _parse(_text(rel)):
			if kv[0] != "" and kv[1] is Array:
				out.append(kv)
	return out


func _terrain(c: Dictionary, hm: float, hs: float) -> String:
	if c.has("impassable"):
		return "intransitável"
	if hm >= 0.0:
		if hm > 165 or hs > 16:
			return "montanhas"
		if hm > 125 or hs > 8:
			return "deserto" if c.has("arid") else "colinas"
	if c.has("arid"):
		return "deserto"
	if c.has("arctic"):
		return "tundra"
	if c.has("tropical"):
		return "selva"
	if c.has("severe_winter"):
		return "floresta"
	return "planície"
