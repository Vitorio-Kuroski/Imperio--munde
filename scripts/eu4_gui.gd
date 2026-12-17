class_name Eu4Gui
extends RefCounted
## Monta as telas do EU4 (interface/*.gui) com as texturas e as fontes do jogo do usuário, a partir
## do que o importador gravou na pasta gui/ ao lado do mapa (gui.json + PNGs + fontes .fnt).
##  - windowType -> Control; iconType -> Eu4Gui.Icon (TextureRect que só aceita o mouse onde a
##    imagem não é transparente); guiButtonType/buttonType/checkboxType -> TextureButton (quadros
##    do sprite: normal, mouse em cima, apertado, desativado); instantTextBoxType/textBoxType -> Label
##    com a fonte bitmap do EU4.
##  - "orientation" é o ponto do pai a que a posição se refere; "origo" é o ponto do próprio elemento.
##  - Cada elemento fica em `nodes` pelo nome (o primeiro com o nome vale) para o jogo preencher.

const ANCHORS := {"upper_left": Vector2(0, 0), "upper_right": Vector2(1, 0), "lower_left": Vector2(0, 1),
		"lower_right": Vector2(1, 1), "center": Vector2(0.5, 0.5), "center_up": Vector2(0.5, 0),
		"center_down": Vector2(0.5, 1), "center_left": Vector2(0, 0.5), "center_right": Vector2(1, 0.5),
		"left": Vector2(0, 0.5), "right": Vector2(1, 0.5)}

## Cores do texto do EU4 nas telas quando o gui.json é antigo (sem textcolors): os valores da fonte
## vic_18 em interface/core.gfx. O normal é ler `text_color`.
const TEXT_GREEN := Color8(44, 171, 50)
const TEXT_RED := Color8(181, 61, 61)
const TEXT_YELLOW := Color8(219, 203, 71)


## Cores do texto (§X) da fonte `font_name` (as textcolors dela por cima da tabela global de
## core.gfx), como Color: {"R": Color, ...}. `global_first` = a tabela global ganha (dicas).
func text_colors(font_name := "vic_18", global_first := false) -> Dictionary:
	var out := {}
	var own: Dictionary = font_defs.get(font_name, {}).get("textcolors", {})
	for src in ([own, textcolors] if global_first else [textcolors, own]):
		for k in src:
			var c: Array = src[k]
			if c.size() >= 3:
				out[k] = Color8(int(c[0]), int(c[1]), int(c[2]))
	return out


## Cor §X do texto das telas (fonte vic_18), com a de reserva se o gui.json não tiver as cores.
func text_color(letter: String, fallback: Color = Color.WHITE) -> Color:
	return text_colors().get(letter, fallback)

var dir := ""
var files := {}                     # nome do .gui -> árvore [[chave, valor]]
## Quanto o Label do Godot desenha as letras abaixo do EU4 na mesma caixa (medido nos prints, ver _build).
const TEXT_DROP := 4.0
var sprites := {}                   # nome -> {kind, texture, texture2?, frames?, border?, size?}
var font_defs := {}                 # nome -> {fnt, page, color, textcolors?}
var textcolors := {}                # cores do texto do EU4 (core.gfx global): {"R": [255, 50, 50], ...}
var nodes := {}                     # nome do elemento -> Control (do último build)
## Altura de tela usada nos blocos if_resolution dos .gui (o EU4 escolhe fundos e listas maiores
## pela altura da tela; as telas daqui usam o layout padrão, de 768 px, ver main._apply_gui_scale).
var res_height := 768
var _images := {}                   # caminho -> Image
var _textures := {}                 # caminho -> Texture2D
var _frames := {}                   # "caminho#quadro#n" -> AtlasTexture
var _fonts := {}                    # nome -> [FontFile, tamanho, cor]


## Carrega a pasta gui/ (null se não houver telas importadas).
static func open(gui_dir: String) -> Eu4Gui:
	var p := gui_dir + "/gui.json"
	if not FileAccess.file_exists(p):
		return null
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	if not (d is Dictionary) or (d.get("files", {}) as Dictionary).is_empty():
		return null
	var g := Eu4Gui.new()
	g.dir = gui_dir
	g.files = d["files"]
	g.sprites = d.get("sprites", {})
	g.textcolors = d.get("textcolors", {})
	g.font_defs = d.get("fonts", {})
	return g


# ------------------------------------------------------------------ texturas
func image(path: String) -> Image:
	if not _images.has(path):
		var img: Image = null
		var full := dir + "/" + path
		if full.begins_with("user://"):
			if FileAccess.file_exists(full):
				img = Image.load_from_file(full)
		elif ResourceLoader.exists(full):
			var t := load(full) as Texture2D
			if t:
				img = t.get_image()
		if img and img.is_compressed():
			img.decompress()
		if img:
			img.convert(Image.FORMAT_RGBA8)
		_images[path] = img
	return _images[path]


func texture(path: String) -> Texture2D:
	if not _textures.has(path):
		var img := image(path)
		_textures[path] = ImageTexture.create_from_image(img) if img else null
	return _textures[path]


## Número de quadros do sprite (tira horizontal). No escudo (maskedShieldType) os quadros são de
## outra textura (símbolos de súdito), a moldura é uma só.
func frames_of(sprite: String) -> int:
	var s: Dictionary = sprites.get(sprite, {})
	if s.get("kind", "") == "maskedshieldtype":
		return 1
	return int(s.get("frames", 1))


## Quadro `frame` (0 = primeiro) do sprite, ou null.
func sprite_frame(sprite: String, frame := 0) -> Texture2D:
	var s: Dictionary = sprites.get(sprite, {})
	if s.is_empty():
		return null
	var tex := texture(s["texture"])
	if tex == null:
		return null
	var n := maxi(1, frames_of(sprite))
	if n == 1:
		return tex
	frame = clampi(frame, 0, n - 1)
	var key := "%s#%d#%d" % [s["texture"], frame, n]
	if not _frames.has(key):
		var at := AtlasTexture.new()
		at.atlas = tex
		var w := tex.get_width() / n
		at.region = Rect2(frame * w, 0, w, tex.get_height())
		_frames[key] = at
	return _frames[key]


## Imagem do quadro (para o teste de clique nas partes transparentes).
func frame_image(sprite: String, frame := 0) -> Image:
	var s: Dictionary = sprites.get(sprite, {})
	if s.is_empty():
		return null
	var img := image(s["texture"])
	if img == null:
		return null
	var n := maxi(1, frames_of(sprite))
	if n == 1:
		return img
	var w := img.get_width() / n
	return img.get_region(Rect2i(clampi(frame, 0, n - 1) * w, 0, w, img.get_height()))


# ------------------------------------------------------------------ fontes bitmap (.fnt do EU4)
## [FontFile, tamanho, cor] da fonte do EU4 com esse nome (null se não houver).
func font(name: String) -> Array:
	if _fonts.has(name):
		return _fonts[name]
	var out: Array = []
	var fd: Dictionary = font_defs.get(name, {})
	if not fd.is_empty():
		var page := image(fd["page"])
		var text := ""
		var full: String = dir + "/" + fd["fnt"]
		if FileAccess.file_exists(full):
			text = FileAccess.get_file_as_bytes(full).get_string_from_ascii()
		if page and text != "":
			out = _bitmap_font(text, page)
			if not out.is_empty():
				var c := str(fd.get("color", "0xffffffff")).trim_prefix("0x")
				var col := Color.WHITE
				if c.length() == 8 and c.is_valid_hex_number():
					var v := c.hex_to_int()
					col = Color8((v >> 16) & 255, (v >> 8) & 255, v & 255, (v >> 24) & 255)
				out.append(col)
	_fonts[name] = out
	return out


static func _fields(line: String) -> Dictionary:
	var d := {}
	for part in line.split(" ", false):
		var i := part.find("=")
		if i > 0:
			d[part.substr(0, i)] = part.substr(i + 1).trim_prefix("\"").trim_suffix("\"")
	return d


## BMFont em texto (o EU4 usa ids do cp1252) -> [FontFile, tamanho].
func _bitmap_font(text: String, page: Image) -> Array:
	var ff := FontFile.new()
	var size := 0
	var line_h := 0
	var base := 0
	var chars := []
	var kerns := []
	for line in text.split("\n"):
		line = line.strip_edges()
		if line.begins_with("info "):
			size = absi(int(_fields(line).get("size", "0")))
		elif line.begins_with("common "):
			var c := _fields(line)
			line_h = int(c.get("lineHeight", "0"))
			base = int(c.get("base", "0"))
		elif line.begins_with("char "):
			chars.append(_fields(line))
		elif line.begins_with("kerning "):
			kerns.append(_fields(line))
	if line_h <= 0 or chars.is_empty():
		return []
	if size <= 0:
		size = line_h
	var sz := Vector2i(size, 0)
	ff.fixed_size = size
	ff.set_texture_image(0, sz, 0, page)
	ff.set_cache_ascent(0, size, base)
	ff.set_cache_descent(0, size, line_h - base)
	for c in chars:
		var cp := _codepoint(int(c.get("id", "0")))
		if cp <= 0:
			continue
		var w := int(c.get("width", "0"))
		var h := int(c.get("height", "0"))
		ff.set_glyph_advance(0, size, cp, Vector2(int(c.get("xadvance", "0")), 0))
		ff.set_glyph_offset(0, sz, cp, Vector2(int(c.get("xoffset", "0")), int(c.get("yoffset", "0")) - base))
		ff.set_glyph_size(0, sz, cp, Vector2(w, h))
		ff.set_glyph_uv_rect(0, sz, cp, Rect2(int(c.get("x", "0")), int(c.get("y", "0")), w, h))
		ff.set_glyph_texture_idx(0, sz, cp, 0)
	for k in kerns:
		var a := _codepoint(int(k.get("first", "0")))
		var b := _codepoint(int(k.get("second", "0")))
		ff.set_kerning(0, size, Vector2i(a, b), Vector2(int(k.get("amount", "0")), 0))
	ff.fallbacks = [ThemeDB.fallback_font]
	return [ff, size]


static func _codepoint(id: int) -> int:
	return int(Eu4Importer.CP1252.get(id, id)) if id >= 0x80 and id <= 0x9F else id


## Aplica a fonte do EU4 ao rótulo (tamanho e cor da fonte).
func style_label(l: Label, font_name: String) -> void:
	var f := font(font_name)
	if f.is_empty():
		l.add_theme_font_size_override("font_size", 15)
		return
	l.add_theme_font_override("font", f[0])
	l.add_theme_font_size_override("font_size", f[1])
	l.add_theme_color_override("font_color", f[2])
	l.add_theme_constant_override("line_spacing", 0)


# ------------------------------------------------------------------ montagem
## Bloco windowType com esse nome em qualquer .gui carregado ([] se não houver). Em cache: a busca
## varre todos os .gui (~16 ms) e as listas a faziam a cada linha (40 linhas = ~650 ms ao abrir uma aba).
var _window_cache := {}


func find_window(name: String) -> Array:
	if _window_cache.has(name):
		return _window_cache[name]
	var found: Array = []
	for f in files:
		var w := _find(files[f], name)
		if not w.is_empty():
			found = w
			break
	_window_cache[name] = found
	return found


func _find(items: Array, name: String) -> Array:
	for kv in items:
		if kv[1] is Array:
			var k := (kv[0] as String).to_lower()
			if (k == "windowtype" or k == "eu3dialogtype") and _val(kv[1], "name") == name:
				return kv[1]
			var r := _find(kv[1], name)
			if not r.is_empty():
				return r
	return []


## Valor da chave; repetida, vale a última definição (como no EU4: o topbar.gui tem font duas vezes).
static func _val(items: Array, key: String, default: Variant = "") -> Variant:
	for i in range(items.size() - 1, -1, -1):
		if (items[i][0] as String).to_lower() == key:
			return items[i][1]
	return default


static func _vec(items: Array, key: String) -> Vector2:
	var v = _val(items, key, null)
	if not (v is Array):
		return Vector2.ZERO
	return Vector2(str(_val(v, "x", "0")).to_float(), str(_val(v, "y", "0")).to_float())


static func _yes(items: Array, key: String) -> bool:
	return str(_val(items, key, "no")).to_lower() in ["yes", "1", "true"]


## Monta a janela `name`. Devolve um Control preso aos cantos do pai conforme a orientação.
func build(name: String) -> Control:
	var w := find_window(name)
	if w.is_empty():
		return null
	return _element("windowtype", w)


## Monta um elemento de qualquer tipo (botão, ícone, janela...) pelo nome, procurando em todos os
## .gui carregados, ou só em `file` (nome do .gui sem extensão) — nomes como "shield" se repetem.
func build_element(name: String, file := "") -> Control:
	var key := name + "|" + file
	if not _element_cache.has(key):       # a busca varre os .gui: em cache como a de find_window
		var found: Array = []
		for f in files:
			if file != "" and f != file:
				continue
			var e := _find_any(files[f], name)
			if not e.is_empty():
				found = e
				break
		_element_cache[key] = found
	var e2: Array = _element_cache[key]
	return _element((e2[0] as String).to_lower(), e2[1]) if not e2.is_empty() else null


var _element_cache := {}


func _find_any(items: Array, name: String) -> Array:
	for kv in items:
		if kv[1] is Array:
			if _val(kv[1], "name") == name and (kv[0] as String).to_lower().ends_with("type"):
				return kv
			var r := _find_any(kv[1], name)
			if not r.is_empty():
				return r
	return []


## Barra de rolagem vertical com os sprites do EU4 (setas, trilho e arrastador).
func style_scrollbar(vs: VScrollBar) -> void:
	var track := sprite_frame("GFX_scroll_track", 0)
	var drag := sprite_frame("GFX_scroll_drager", 0)
	if track:
		var b: Array = sprites["GFX_scroll_track"].get("border", [4, 4])
		var sb := StyleBoxTexture.new()
		sb.texture = track
		sb.set_texture_margin_all(float(b[1]))
		vs.add_theme_stylebox_override("scroll", sb)
		vs.add_theme_stylebox_override("scroll_focus", sb)
	var up := sprite_frame("GFX_scroll_up", 0)
	var down := sprite_frame("GFX_scroll_down", 0)
	if drag:
		# o Godot faz o botão do tamanho da parte visível da lista; o do EU4 tem tamanho fixo:
		# o botão do Godot fica invisível (continua arrastável) e o do EU4 é desenhado no trilho
		# na posição da rolagem (topo da lista = em cima, fim = embaixo)
		for st in ["grabber", "grabber_highlight", "grabber_pressed"]:
			vs.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		var uh: float = up.get_height() if up else 0.0
		var dh: float = down.get_height() if down else 0.0
		vs.draw.connect(func():
			var span := vs.max_value - vs.min_value
			if span <= 0.0 or vs.page >= span:
				return
			var k := drag.get_size()
			var area: float = vs.size.y - uh - dh - k.y
			var t := clampf((vs.value - vs.min_value) / (span - vs.page), 0.0, 1.0)
			var y: float = uh + t * area
			vs.draw_texture(drag, Vector2((vs.size.x - k.x) * 0.5, y)))
	if up and down:
		vs.add_theme_icon_override("decrement", up)
		vs.add_theme_icon_override("decrement_highlight", up)
		vs.add_theme_icon_override("decrement_pressed", up)
		vs.add_theme_icon_override("increment", down)
		vs.add_theme_icon_override("increment_highlight", down)
		vs.add_theme_icon_override("increment_pressed", down)
	vs.custom_minimum_size.x = maxf(16.0, drag.get_width() if drag else 16.0)


## Enche uma lista (listboxType) com `count` cópias da janela `item` (windowType); devolve as cópias.
func fill_list(list: Control, item: String, count: int) -> Array:
	var out := []
	var vb := list.get_node_or_null("Items") if list else null
	if vb == null:
		return out
	for ch in vb.get_children():
		vb.remove_child(ch)
		ch.queue_free()
	for i in count:
		var c := add_item(list, item)
		if c == null:
			break
		out.append(c)
	return out


## Acrescenta uma linha (cópia da janela `item`) ao fim da lista; devolve a janela (null se não der).
func add_item(list: Control, item: String) -> Control:
	var vb := list.get_node_or_null("Items") if list else null
	var w := find_window(item)
	if vb == null or w.is_empty():
		return null
	var sz := _vec(w, "size")
	if true:
		var holder := Control.new()
		holder.custom_minimum_size = sz
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var c := _element("windowtype", w)
		c.anchor_left = 0
		c.anchor_top = 0
		c.anchor_right = 0
		c.anchor_bottom = 0
		c.offset_left = 0
		c.offset_top = 0
		c.offset_right = sz.x
		c.offset_bottom = sz.y
		holder.add_child(c)
		vb.add_child(holder)
		return c
	return null


func _place(c: Control, items: Array, size: Vector2) -> void:
	var a: Vector2 = ANCHORS.get(str(_val(items, "orientation", "upper_left")).to_lower(), Vector2.ZERO)
	var o: Vector2 = ANCHORS.get(str(_val(items, "origo", "upper_left")).to_lower(), Vector2.ZERO)
	var pos := _vec(items, "position") - o * size
	c.anchor_left = a.x
	c.anchor_right = a.x
	c.anchor_top = a.y
	c.anchor_bottom = a.y
	c.offset_left = pos.x
	c.offset_top = pos.y
	c.offset_right = pos.x + size.x
	c.offset_bottom = pos.y + size.y


## Junta ao fim dos itens os blocos if_resolution que valem para `res_height` (como chave repetida
## vale a última, eles sobrepõem os valores normais).
func _resolve(items: Array) -> Array:
	var extra := []
	for kv in items:
		if (kv[0] as String).to_lower() == "if_resolution" and kv[1] is Array:
			var lo := int(str(_val(kv[1], "min_height", "0")).to_float())
			var hi := int(str(_val(kv[1], "max_height", "100000")).to_float())
			if res_height >= lo and res_height <= hi:
				for x in kv[1]:
					var k := (x[0] as String).to_lower()
					if k != "min_height" and k != "max_height" and k != "min_width" and k != "max_width":
						extra.append(x)
	return items if extra.is_empty() else items + extra


func _element(kind: String, items: Array) -> Control:
	items = _resolve(items)
	var name := str(_val(items, "name", ""))
	var c: Control = null
	match kind:
		"windowtype", "containerwindowtype", "eu3dialogtype":   # eu3dialogtype = diálogo (DeclareWarDialog)
			c = Control.new()
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
			if _yes(items, "fullscreen"):
				c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
				c.offset_top = _vec(items, "position").y
			else:
				_place(c, items, _vec(items, "size"))
			var bg := str(_val(items, "background", ""))
			if bg != "" and sprites.has(bg):
				var b := _icon(bg, 0, _vec(items, "size"))
				b.set_anchors_preset(Control.PRESET_FULL_RECT)
				c.add_child(b)
			for kv in items:
				if kv[1] is Array:
					var child := _element((kv[0] as String).to_lower(), kv[1])
					if child:
						c.add_child(child)
		"icontype":
			var spr := str(_val(items, "spritetype", _val(items, "quadtexturesprite", "")))
			if not sprites.has(spr):
				return null
			var sc := str(_val(items, "scale", "1")).to_float()
			var ic := _icon(spr, int(str(_val(items, "frame", "1")).to_float()) - 1, Vector2.ZERO)
			if _yes(items, "alwaystransparent"):
				ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			ic.scale = Vector2(sc, sc) if sc > 0.0 else Vector2.ONE
			c = ic
			_place(c, items, ic.custom_minimum_size)
		"guibuttontype", "buttontype", "checkboxtype", "shieldtype":   # shieldtype = escudo do país (set_flag)
			var spr := str(_val(items, "quadtexturesprite", _val(items, "spritetype", "")))
			var b := Button2.new()
			if sprites.has(spr):
				b.setup(self, spr)
			var sc := str(_val(items, "scale", "1")).to_float()
			b.scale = Vector2(sc, sc) if sc > 0.0 else Vector2.ONE
			b.toggle_mode = kind == "checkboxtype"
			var txt := str(_val(items, "buttontext", ""))
			if txt != "":
				var l := Label.new()
				l.set_anchors_preset(Control.PRESET_FULL_RECT)
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				l.mouse_filter = Control.MOUSE_FILTER_IGNORE
				l.text = Loc.plain(txt, txt if not txt.contains("_") else "")
				style_label(l, str(_val(items, "buttonfont", "vic_18")))
				l.name = "Text"
				b.add_child(l)
			var tip := str(_val(items, "tooltip", ""))
			if tip != "":
				b.tooltip_text = Loc.plain(tip, tip if not tip.contains("_") else "")
			var sc_key := str(_val(items, "shortcut", ""))
			if sc_key != "":                 # atalho do teclado (a dica mostra "Shortcut: g", como o EU4)
				b.set_meta("shortcut", sc_key)
			c = b
			_place(c, items, b.custom_minimum_size)
		"scrollbartype":
			var sl := ScrollBar2.new()
			var parts := {}
			for kv in items:
				if kv[1] is Array and (kv[0] as String).to_lower() in ["guibuttontype", "buttontype"]:
					parts[str(_val(kv[1], "name", ""))] = str(_val(kv[1], "quadtexturesprite", _val(kv[1], "spritetype", "")))
			var sz := _vec(items, "size")
			sl.setup(self, sz, parts.get(str(_val(items, "track", "")), ""), parts.get(str(_val(items, "slider", "")), ""),
					parts.get(str(_val(items, "leftbutton", "")), ""), parts.get(str(_val(items, "rightbutton", "")), ""))
			sl.set_value(str(_val(items, "startvalue", "0")).to_float())
			_place(sl, items, sz)
			c = sl
		"listboxtype", "smoothlistboxtype":
			var sc := ScrollContainer.new()
			sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			sc.mouse_filter = Control.MOUSE_FILTER_PASS
			var sz := _vec(items, "size")
			_place(sc, items, sz if sz.x > 0 and sz.y > 0 else Vector2(300, 200))
			style_scrollbar(sc.get_v_scroll_bar())
			var vb := VBoxContainer.new()
			vb.name = "Items"
			vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			vb.add_theme_constant_override("separation", int(str(_val(items, "spacing", "0")).to_float()))
			sc.add_child(vb)
			c = sc
		"overlappingelementsboxtype":
			c = HBoxContainer.new()
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE
			c.add_theme_constant_override("separation", 2)
			_place(c, items, _vec(items, "size"))
		"instanttextboxtype", "textboxtype", "edittextboxtype", "editboxtype":
			var l := Label.new()
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			style_label(l, str(_val(items, "font", "vic_18")))
			var fmt := str(_val(items, "format", "left")).to_lower()
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if fmt in ["centre", "center"] \
					else (HORIZONTAL_ALIGNMENT_RIGHT if fmt == "right" else HORIZONTAL_ALIGNMENT_LEFT)
			var mw := str(_val(items, "maxwidth", "0")).to_float()
			var mh := str(_val(items, "maxheight", "0")).to_float()
			var lh := 18.0
			var f := font(str(_val(items, "font", "vic_18")))
			if not f.is_empty():
				lh = float(f[1])
			if mh > lh * 1.6:
				l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			var bs := _vec(items, "bordersize")
			var box := Vector2(mw if mw > 0 else 200.0, maxf(mh, lh))
			_place(l, items, box)
			# borda (borderSize), medida nos prints do EU4 (barra superior com borda 4 e aba do estado da Suécia com
			# borda 2): recua pela esquerda e por cima, mas o alinhado à direita termina em x + maxWidth; o nosso
			# Label desenha as letras TEXT_DROP (4) px mais baixo que o EU4, então a borda de cima entra menos isso
			l.offset_left += bs.x
			l.offset_top += bs.y - TEXT_DROP
			l.clip_text = false
			l.set_meta("box_w", box.x - bs.x)
			# texto maior que a caixa cresce para o lado certo (à direita: para a esquerda, como no EU4)
			l.grow_horizontal = Control.GROW_DIRECTION_BOTH if fmt in ["centre", "center"] \
					else (Control.GROW_DIRECTION_BEGIN if fmt == "right" else Control.GROW_DIRECTION_END)
			# texto fixo da tela (chave da localização do EU4: "TAX", "CV_INCOMES"...); os valores
			# são preenchidos pelas telas
			var tk := str(_val(items, "text", ""))
			l.text = Loc.plain(tk) if tk != "" else ""
			c = l
		_:
			return null
	if c and name != "":
		c.name = name.validate_node_name()
		if not nodes.has(name):
			nodes[name] = c
	return c


func _icon(spr: String, frame: int, size: Vector2) -> Control:
	var s: Dictionary = sprites[spr]
	if s.get("kind", "") == "progressbartype":
		var pb := Progress.new()
		var sz: Array = s.get("size", [0, 0])
		pb.setup(texture(s["texture"]), texture(s.get("texture2", "")) if s.has("texture2") else null,
				Vector2(sz[0], sz[1]))
		return pb
	if s.get("kind", "") == "corneredtilespritetype":
		var np := NinePatchRect.new()
		np.texture = texture(s["texture"])
		var b: Array = s.get("border", [0, 0])
		np.patch_margin_left = b[0]
		np.patch_margin_right = b[0]
		np.patch_margin_top = b[1]
		np.patch_margin_bottom = b[1]
		var sz: Array = s.get("size", [0, 0])
		np.custom_minimum_size = size if size != Vector2.ZERO else Vector2(sz[0], sz[1])
		np.mouse_filter = Control.MOUSE_FILTER_STOP
		return np
	var ic := Icon.new()
	ic.set_sprite(self, spr, frame)
	return ic


## Ícone que só pega o mouse onde a imagem não é transparente (a arte do EU4 tem muito vazio).
class Icon extends TextureRect:
	var gui: Eu4Gui
	var sprite := ""
	var frame := 0
	var _img: Image

	func set_sprite(g: Eu4Gui, spr: String, f := 0) -> void:
		gui = g
		sprite = spr
		frame = f
		texture = g.sprite_frame(spr, f)
		_img = g.frame_image(spr, f)
		stretch_mode = TextureRect.STRETCH_SCALE
		expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		custom_minimum_size = texture.get_size() if texture else Vector2.ZERO
		size = custom_minimum_size

	func set_frame(f: int) -> void:
		if gui and f != frame:
			set_sprite(gui, sprite, f)

	## Quadro da religião (`icon` do map.json, 1 = primeiro) numa tira de religiões
	## (GFX_icon_religion, _small, province_view_religion, country_icon_religion); some se a tira
	## não tem esse quadro (o noOfFrames vem do .gfx, então religiões de mods aparecem se o mod
	## aumentou a tira).
	func set_religion(rel: Dictionary) -> void:
		var icon := int(rel.get("icon", 0))
		var n := int(gui.sprites.get(sprite, {}).get("frames", 1)) if gui else 0
		visible = icon > 0 and icon <= n
		if visible:
			set_frame(icon - 1)
		tooltip_text = str(rel.get("name", ""))

	## Troca a imagem mantendo o tamanho do elemento (ex.: ícone de ideia, retrato).
	func set_tex(tex: Texture2D) -> void:
		texture = tex
		_img = null

	func _has_point(p: Vector2) -> bool:
		if not Rect2(Vector2.ZERO, size).has_point(p):
			return false
		if _img == null:
			return texture != null
		var q := Vector2i(int(p.x * _img.get_width() / maxf(size.x, 1.0)), int(p.y * _img.get_height() / maxf(size.y, 1.0)))
		q = q.clamp(Vector2i.ZERO, Vector2i(_img.get_width() - 1, _img.get_height() - 1))
		return _img.get_pixelv(q).a > 0.1


## Barra de progresso do EU4 (progressbarType): fundo (textureFile2) e o preenchido (textureFile1)
## cortado na fração `set_value`.
class Progress extends Control:
	var _fill: TextureRect
	var _tex: Texture2D

	func setup(fill: Texture2D, bg: Texture2D, sz: Vector2) -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS
		_tex = fill
		if sz == Vector2.ZERO and fill:
			sz = fill.get_size()
		custom_minimum_size = sz
		size = sz
		if bg:
			var b := TextureRect.new()
			b.texture = bg
			b.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			b.stretch_mode = TextureRect.STRETCH_SCALE
			b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			b.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(b)
		_fill = TextureRect.new()
		_fill.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_fill.stretch_mode = TextureRect.STRETCH_SCALE
		_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_fill)
		set_value(0.0)

	## Barra vertical (progressbarType com horizontal = no, ex.: moral no cartão do exército):
	## enche de baixo para cima. O .gfx guarda isso, mas os importadores não; quem usa liga.
	var vertical := false

	func set_value(r: float) -> void:
		r = clampf(r, 0.0, 1.0)
		if _tex == null:
			return
		var at := AtlasTexture.new()
		at.atlas = _tex
		var w := _tex.get_width()
		var h := _tex.get_height()
		if vertical:
			at.region = Rect2(0, h * (1.0 - r), w, maxf(1.0, h * r))
			_fill.position = Vector2(0, custom_minimum_size.y * (1.0 - r))
			_fill.size = Vector2(custom_minimum_size.x, custom_minimum_size.y * r)
		else:
			at.region = Rect2(0, 0, maxf(1.0, w * r), h)
			_fill.position = Vector2.ZERO
			_fill.size = Vector2(custom_minimum_size.x * r, custom_minimum_size.y)
		_fill.texture = at
		_fill.visible = r > 0.0


## Barra deslizante do EU4 (scrollbarType horizontal): setas nas pontas, trilho e o botão na
## posição do valor (0 a 1). Com `editable`, clicar ou arrastar muda o valor (sinal value_changed).
class ScrollBar2 extends Control:
	signal value_changed(v: float)
	var _knob: Control
	var _track_w := 0.0
	var value := 0.0
	var editable := false

	func _gui_input(e: InputEvent) -> void:
		if not editable:
			return
		var drag: bool = e is InputEventMouseMotion and (e.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
		var click: bool = e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT
		if drag or click:
			var arrow: float = get_meta("arrow", 0.0)
			var v := clampf((e.position.x - arrow) / maxf(1.0, _track_w), 0.0, 1.0)
			if click and e.position.x < arrow:
				v = value - 0.1
			elif click and e.position.x > size.x - arrow:
				v = value + 0.1
			v = snappedf(clampf(v, 0.0, 1.0), 0.01)
			if v != value:
				set_value(v)
				value_changed.emit(v)
			accept_event()

	func setup(g: Eu4Gui, sz: Vector2, track: String, knob: String, left: String, right: String) -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS
		custom_minimum_size = sz
		size = sz
		var arrow := 0.0
		for a in [[left, 0.0], [right, -1.0]]:
			if g.sprites.has(a[0]):
				var ic := Icon.new()
				ic.set_sprite(g, a[0], 0)
				ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
				arrow = ic.custom_minimum_size.x
				ic.position = Vector2(0.0 if a[1] == 0.0 else sz.x - arrow, (sz.y - ic.custom_minimum_size.y) / 2.0)
				add_child(ic)
		if g.sprites.has(track):
			var t := g._icon(track, 0, Vector2(sz.x - 2.0 * arrow, sz.y))
			t.mouse_filter = Control.MOUSE_FILTER_IGNORE
			t.position = Vector2(arrow, 0)
			t.size = Vector2(sz.x - 2.0 * arrow, sz.y)
			add_child(t)
			move_child(t, 0)
		_track_w = sz.x - 2.0 * arrow
		if g.sprites.has(knob):
			var k := Icon.new()
			k.set_sprite(g, knob, 0)
			k.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_knob = k
			add_child(k)
		set_meta("arrow", arrow)

	func set_value(v: float) -> void:
		value = clampf(v, 0.0, 1.0)
		if _knob:
			var arrow: float = get_meta("arrow", 0.0)
			var kw := _knob.custom_minimum_size.x
			_knob.position = Vector2(arrow + (_track_w - kw) * value, (size.y - _knob.custom_minimum_size.y) / 2.0)


## Botão do EU4: quadros do sprite = normal, mouse em cima, apertado, desativado (com menos
## quadros, o mouse em cima clareia o normal). `set_frame` troca o quadro base (estados como a velocidade).
class Button2 extends TextureButton:
	var gui: Eu4Gui
	var sprite := ""
	var base_frame := 0

	var _flag_rect: TextureRect          # escudo: bandeira recortada pela máscara, sob a moldura

	func setup(g: Eu4Gui, spr: String) -> void:
		gui = g
		sprite = spr
		_apply()
		var s: Dictionary = g.sprites.get(spr, {})
		if s.get("kind", "") == "maskedshieldtype" and s.has("texture2"):
			var mask := g.texture(s["texture2"])
			var over := texture_normal
			texture_normal = null
			texture_hover = null
			texture_pressed = null
			_flag_rect = TextureRect.new()
			_flag_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_flag_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			_flag_rect.stretch_mode = TextureRect.STRETCH_SCALE
			var ms := mask.get_size() if mask else Vector2(64, 64)
			_flag_rect.position = (custom_minimum_size - ms) / 2.0
			_flag_rect.size = ms
			var mat := ShaderMaterial.new()
			mat.shader = preload("res://shaders/masked_flag.gdshader")
			mat.set_shader_parameter("mask", mask)
			_flag_rect.material = mat
			add_child(_flag_rect)
			var o := TextureRect.new()
			o.texture = over
			o.mouse_filter = Control.MOUSE_FILTER_IGNORE
			o.size = custom_minimum_size
			add_child(o)

	## Escudo: bandeira (Texture2D comum, não AtlasTexture) mostrada dentro da moldura.
	func set_flag(tex: Texture2D) -> void:
		if _flag_rect:
			_flag_rect.texture = tex

	func set_frame(f: int) -> void:
		base_frame = f
		_apply()

	func _apply() -> void:
		var n := gui.frames_of(sprite)
		ignore_texture_size = true
		stretch_mode = TextureButton.STRETCH_SCALE
		texture_normal = gui.sprite_frame(sprite, base_frame)
		if base_frame == 0 and n in [3, 4]:
			texture_hover = gui.sprite_frame(sprite, 1)
			texture_pressed = gui.sprite_frame(sprite, 2)
			texture_disabled = gui.sprite_frame(sprite, 3) if n >= 4 else null
		else:
			texture_hover = null
			texture_pressed = null
			texture_disabled = null
		var img := gui.frame_image(sprite, base_frame)
		if img:
			var bm := BitMap.new()
			bm.create_from_image_alpha(img, 0.1)
			texture_click_mask = bm
		custom_minimum_size = texture_normal.get_size() if texture_normal else Vector2.ZERO
		size = custom_minimum_size
		if not mouse_entered.is_connected(_hover):
			mouse_entered.connect(_hover.bind(true))
			mouse_exited.connect(_hover.bind(false))

	## Apagado em cinza (Effect Disable/Greyed* do buttonstate.shader), por quem usa o botão.
	var greyed := false:
		set(v):
			greyed = v
			_state()

	var _over := false
	var _state_mat: ShaderMaterial

	func _hover(on: bool) -> void:
		_over = on
		_state()

	## Estado como o gfx/FX/buttonstate.shader do EU4: mouse em cima +0,1, apertado −0,1 (só nos
	## botões sem quadro próprio de mouse/apertado), cinza quando `greyed`.
	func _state() -> void:
		if not button_down.is_connected(_state):
			button_down.connect(_state)
			button_up.connect(_state)
		var add := 0.0
		if texture_hover == null and not disabled:
			add = (-0.1 if is_pressed() else 0.1) if _over else 0.0
		if _flag_rect != null:              # escudo: o maskedflag.shader faz o mesmo na bandeira
			var fm := _flag_rect.material as ShaderMaterial
			fm.set_shader_parameter("add", add)
			fm.set_shader_parameter("grey", greyed)
			return
		if add == 0.0 and not greyed:
			if _state_mat:
				material = null
			return
		if _state_mat == null:
			_state_mat = ShaderMaterial.new()
			_state_mat.shader = preload("res://shaders/button_state.gdshader")
		_state_mat.set_shader_parameter("add", add)
		_state_mat.set_shader_parameter("grey", greyed)
		material = _state_mat


## Botão ativo ou apagado como o EU4: o quadro "desativado" do sprite (4º) ou, sem ele, o cinza do
## Effect Disable do gfx/FX/buttonstate.shader.
static func set_enabled(b: BaseButton, on: bool) -> void:
	b.disabled = not on
	b.mouse_filter = Control.MOUSE_FILTER_PASS
	var has_frame := b is TextureButton and (b as TextureButton).texture_disabled != null
	b.modulate = Color.WHITE
	b.self_modulate = Color.WHITE
	if b is Button2:
		(b as Button2).greyed = not on and not has_frame
		(b as Button2)._state()
	elif not on and not has_frame:
		var m := ShaderMaterial.new()
		m.shader = preload("res://shaders/button_state.gdshader")
		m.set_shader_parameter("grey", true)
		b.material = m
	else:
		b.material = null


## Texto de uma linha mais largo que a caixa do .gui ("116k" numa caixa de 36 px): diminui o rótulo
## (escala a partir do lado alinhado) para caber, como o EU4 faz.
static func fit_label(l: Label) -> void:
	if not l.has_meta("box_w") or l.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return
	var w: float = l.get_meta("box_w")
	var f := l.get_theme_font("font")
	var tw := f.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x if f else 0.0
	var r := clampf(w / tw, 0.6, 1.0) if tw > w and w > 0.0 else 1.0
	l.scale = Vector2(r, r)
	var sw := maxf(w, tw)       # a caixa cresce até o texto (para a esquerda se alinhado à direita)
	var ax := sw if l.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT \
			else (sw * 0.5 if l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER else 0.0)
	l.pivot_offset = Vector2(ax, l.size.y * 0.5)
