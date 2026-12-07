class_name Eu4EventWindow
extends Control
## Janela do evento do EU4 (EventWindow de eventwindow.gui; abre no centro da tela). O tamanho é montado
## pelo motor do EU4 conforme o texto: aqui o topo (event_bg_top, com a imagem do evento em
## event_picture) fica fixo, a Description começa em y 230, o event_bg_middle (58 px) se repete até
## depois do texto e das opções (event_option_entry, botão GFX_event_button_547 de 31 px, espaçamento
## 1 do listbox, a partir de x 13 — event_option_start) e o event_bg_bottom_S fecha (APROXIMAÇÃO das
## posições que o motor calcula). Título/descrição/opções pela localização do EU4 com [Root.GetName],
## [Root.Monarch.GetName], [From.GetName], [Root.Capital.GetName], [This.GetName]... trocados; dica da
## opção = os efeitos (`Eu4Effects.describe`). Província: botão event_goto_province (sinal `goto`).
## As opções ficam apagadas por DELAY_ACCEPT_EVENT (0,5 s, NGui) ao abrir, como no EU4.

signal goto(pid: int)

const DESC_Y := 230.0
const TOP_H := 223.0
const MIDDLE_H := 58.0
const BOTTOM_PARCHMENT := 24.0       # parte de pergaminho no alto do event_bg_bottom_S
const OPTION_H := 31.0
const OPTION_GAP := 1.0
const OPTION_X := 13.0

var gui: Eu4Gui
var map: MapView
var events: Events
var effects: Eu4Effects
var win: Control
var _ev := {}
var _middles: Array = []
var _rows: Array = []
var _subst := RegEx.create_from_string("\\[([A-Za-z_.]+)\\]")


func setup(g: Eu4Gui, m: MapView, ev: Events, ef: Eu4Effects) -> bool:
	gui = g
	map = m
	events = ev
	effects = ef
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	win = g.build("EventWindow")
	if win == null:
		return false
	add_child(win)
	win.mouse_filter = Control.MOUSE_FILTER_STOP
	var lb := g.nodes.get("event_option_listbox") as Control
	if lb:
		lb.hide()                     # as opções são montadas à mão (posição pelo texto)
	var d := g.nodes.get("Description") as Label
	if d:
		d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d.custom_minimum_size.x = 512
		d.size.x = 512
	var go := g.nodes.get("event_goto_province") as BaseButton
	if go:
		go.pressed.connect(func():
			if int(_ev.get("pid", -1)) >= 0:
				goto.emit(int(_ev["pid"])))
	events.fired.connect(show_event)
	hide()
	return true


func _node(n: String) -> Control:
	return win.find_child(n, true, false) as Control


## Texto da localização com os [X.Y] do EU4 trocados.
func text(key: String) -> String:
	var t := Loc.t(key, key).replace("\\n", "\n")
	var out := ""
	var last := 0
	for m in _subst.search_all(t):
		out += t.substr(last, m.get_start() - last) + _value(m.get_string(1))
		last = m.get_end()
	return out + t.substr(last)


func _value(path: String) -> String:
	var parts := path.split(".")
	var who := str(_ev.get("tag", ""))
	var pid := int(_ev.get("pid", -1))
	var i := 0
	match parts[0].to_lower():
		"root", "this":
			pass
		"from":
			who = str(_ev.get("from", who))
			pid = -1
		_:
			return path
	i = 1
	if parts[0].to_lower() == "this" and pid >= 0 and parts.size() > 1 and parts[1] == "GetName":
		return str(map.provinces[pid]["name"])
	var c: Dictionary = map.countries.get(who, {})
	if i < parts.size() and parts[i] == "Capital":
		var cap := int(c.get("capital", -1))
		return str(map.provinces[cap]["name"]) if cap >= 0 else ""
	if i < parts.size() and (parts[i] == "Monarch" or parts[i] == "Heir" or parts[i] == "Consort"):
		var person: Dictionary = c.get({"Monarch": "monarch", "Heir": "heir", "Consort": "consort"}[parts[i]], {})
		if person.is_empty() and parts[i] == "Consort" and events.effects.succession:
			person = events.effects.succession.consort.get(who, {})
		if i + 1 < parts.size() and parts[i + 1] == "GetName":
			return str(person.get("name", ""))
		return str(person.get("name", ""))
	if pid >= 0 and parts[0].to_lower() == "root" and i < parts.size():
		match parts[i]:
			"GetName":
				return str(map.provinces[pid]["name"])
			"Owner":
				who = str(map.provinces[pid]["owner"])
				c = map.countries.get(who, {})
				i += 1
	if i < parts.size():
		match parts[i]:
			"GetName", "GetUsableName":
				return map.country_name(who)
			"GetAdjective":
				return Loc.t(who + "_ADJ", map.country_name(who))
			"GetReligionName", "Religion":
				return Loc.t(str(c.get("religion", "")), str(c.get("religion", "")))
			"GetDynastyName", "Dynasty":
				return str(c.get("monarch", {}).get("dynasty", ""))
	return map.country_name(who)


## Desc pode ser uma chave ou blocos { trigger desc } (o primeiro cujo trigger vale).
func _pick(v: Variant) -> String:
	if v is String:
		return v
	return ""


func _desc_key(e: Dictionary) -> String:
	var v: Variant = e.get("desc", "")
	if v is String:
		return v
	# vários desc = { trigger = {...} desc = chave }: a lista guardada só tem o primeiro; procura os outros
	for x in _all(e, "desc"):
		if x is String:
			return x
		if x is Array:
			var trig: Variant = null
			var key := ""
			for y in x:
				if y[0] == "trigger":
					trig = y[1]
				elif y[0] == "desc":
					key = str(y[1])
			if key != "" and (trig == null or events._true(trig, _ev["tag"], int(_ev["pid"]), _ev["from"])):
				return key
	return ""


func _all(e: Dictionary, k: String) -> Array:
	var out := []
	for f in Eu4Data.folder("events").values():
		for kv in f:
			if (kv[0] == "country_event" or kv[0] == "province_event") and kv[1] is Array:
				var found := false
				for x in kv[1]:
					if x[0] == "id" and str(x[1]) == str(e.get("id", "")):
						found = true
				if found:
					for x in kv[1]:
						if x[0] == k:
							out.append(x[1])
					return out
	return out


func _picture(e: Dictionary) -> String:
	var v: Variant = e.get("picture", "")
	if v is String:
		return v
	for x in _all(e, "picture"):
		if x is String:
			return x
		if x is Array:
			var trig: Variant = null
			var pic := ""
			for y in x:
				if y[0] == "trigger":
					trig = y[1]
				elif y[0] == "picture":
					pic = str(y[1])
			if pic != "" and (trig == null or events._true(trig, _ev["tag"], int(_ev["pid"]), _ev["from"])):
				return pic
	return ""


func show_event(ev: Dictionary) -> void:
	_ev = ev
	var e := events.event(ev["id"])
	var t := _node("Title") as Label
	if t:
		t.text = text(str(e.get("title", "")))
	var d := _node("Description") as Label
	var desc_h := 0.0
	if d:
		d.text = text(_desc_key(e))
		d.size = Vector2(512, 0)
		desc_h = d.get_combined_minimum_size().y
		d.size.y = desc_h
	var pic := _node("event_picture") as Eu4Gui.Icon
	var pname := _picture(e)
	if pic and pname != "" and gui.sprites.has(pname):
		pic.set_sprite(gui, pname)
		pic.show()
	elif pic:
		pic.hide()
	var go := _node("event_goto_province")
	if go:
		go.visible = int(ev.get("pid", -1)) >= 0
	# opções
	for r in _rows:
		r.queue_free()
	_rows.clear()
	var opts := events.options_of(ev)
	var y := DESC_Y + desc_h + 12.0
	for i in opts:
		var o: Array = e["options"][i]
		var row := gui.build("event_option_entry")
		if row == null:
			break
		win.add_child(row)
		row.position = Vector2(OPTION_X, y)
		var b := row.find_child("event_option_button", true, false) as BaseButton
		if b:
			var lab := Label.new()
			lab.text = text(Events.option_name(o))
			lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lab.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			lab.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
			gui.style_label(lab, "vic_18")
			b.add_child(lab)
			b.tooltip_text = "\n".join(effects.describe(Events.option_effects(o), ev["tag"], ev["from"])) \
					if int(ev.get("pid", -1)) < 0 else ""
			var idx: int = i
			b.pressed.connect(func(): _choose(idx))
			b.disabled = true
			get_tree().create_timer(float(Eu4Data.define("NGui", "DELAY_ACCEPT_EVENT", 0.5))).timeout.connect(
					func(): if is_instance_valid(b): b.disabled = false)
		var gb := row.find_child("event_option_goto_button", true, false) as Control
		if gb:
			gb.hide()
		_rows.append(row)
		y += OPTION_H + OPTION_GAP
	_layout(y + 8.0)
	show()


## Repete o event_bg_middle de 223 até `bottom` e põe o event_bg_bottom_S embaixo.
func _layout(bottom: float) -> void:
	var mid := _node("event_bg_middle") as Eu4Gui.Icon
	var bot := _node("event_bg_bottom") as Control
	for m in _middles:
		m.queue_free()
	_middles.clear()
	var y := TOP_H
	var top_y := bottom - BOTTOM_PARCHMENT
	if mid:
		mid.position.y = TOP_H
		y += MIDDLE_H
		while y < top_y:
			var m2 := mid.duplicate() as Control
			m2.position.y = y
			win.add_child(m2)
			win.move_child(m2, mid.get_index() + 1)
			_middles.append(m2)
			y += MIDDLE_H
	if bot:
		bot.position.y = maxf(top_y, TOP_H + MIDDLE_H - BOTTOM_PARCHMENT)
	win.size.y = bot.position.y + bot.size.y if bot else bottom


func _choose(i: int) -> void:
	hide()
	events.choose(i)
