class_name WatchPanel
extends Control
## Painel de acompanhamento (canto direito): o que o país do jogador tem em andamento — diplomatas,
## mercadores, exércitos, frotas, cercos, obras e estamentos. Visual próprio do Imperium Mundi (cartões
## escuros com uma faixa de cor por categoria), todo montado em código, sem arquivos importados.
## Clicar numa linha leva ao que ela mostra; clicar no título abre ou fecha a categoria.
## Coordenadas do layout de 768 px de altura (a escala vem de `main._apply_gui_scale`).

signal army_pressed(id: int)
signal fleet_pressed(id: int)
signal place_pressed(pid: int)
signal country_pressed(tag: String)

const WIDTH := 236.0
const TOP := 104.0                     # abaixo da data e da velocidade
const BOTTOM := 232.0                  # acima do minimapa
const REFRESH_MS := 400                # no máximo uma atualização a cada tanto (velocidade 5)

const BG := Color(0.07, 0.09, 0.12, 0.86)
const ROW_HOVER := Color(1, 1, 1, 0.08)
const INK := Color(0.91, 0.92, 0.94)
const DIM := Color(0.62, 0.67, 0.73)
const GOOD := Color(0.49, 0.83, 0.62)
const WARN := Color(0.96, 0.70, 0.38)
const BAD := Color(0.94, 0.45, 0.42)
const ACCENT := {
	"dip": Color(0.40, 0.68, 0.93), "trade": Color(0.93, 0.76, 0.35), "army": Color(0.88, 0.42, 0.38),
	"navy": Color(0.30, 0.75, 0.78), "siege": Color(0.93, 0.55, 0.28), "build": Color(0.62, 0.78, 0.42),
	"estate": Color(0.70, 0.56, 0.88),
}

var player := ""
var map: MapView
var clock: GameClock
var diplo: DiploActions
var espionage: Espionage
var trade: Trade
var army: Army
var navy: Navy
var siege: Siege
var war: War
var construction: Construction
var estates: Estates

var _box: VBoxContainer
var _scroll: ScrollContainer
var _panel: PanelContainer
var _closed := {}                      # categoria -> true (fechada)
var _sig := ""                         # o que está desenhado (só refaz os nós quando muda)
var _next := 0
var _dirty := true


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(6)
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_panel.add_child(_scroll)
	_box = VBoxContainer.new()
	_box.size_flags_horizontal = SIZE_EXPAND_FILL
	_box.add_theme_constant_override("separation", 1)
	_scroll.add_child(_box)
	_box.minimum_size_changed.connect(_fit)
	resized.connect(_fit)


func queue_refresh() -> void:
	_dirty = true


func _process(_delta: float) -> void:
	if not _dirty or player == "" or not is_visible_in_tree() or Time.get_ticks_msec() < _next:
		return
	_dirty = false
	_next = Time.get_ticks_msec() + REFRESH_MS
	refresh()


func _fit() -> void:
	var h := minf(_box.get_combined_minimum_size().y, maxf(60.0, size.y - TOP - BOTTOM - 12.0))
	_scroll.custom_minimum_size = Vector2(WIDTH - 12.0, h)
	_panel.reset_size()
	_panel.position = Vector2(size.x - WIDTH - 8.0, TOP)


# ------------------------------------------------------------------ conteúdo
func refresh() -> void:
	var secs := sections()
	var sig := str(_closed)
	for s in secs:
		sig += s["id"] + s["title"]
		for r in s["rows"]:
			sig += "|%s|%s|%s|%s" % [r["left"], r["right"], r["tip"], r["color"]]
	if sig == _sig:
		return
	_sig = sig
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()
	for s in secs:
		_add_section(s)
	_panel.visible = not secs.is_empty()
	_fit()


## [{id, title, rows: [{left, right, color, tip, action}]}], só as categorias com algo a mostrar.
func sections() -> Array:
	var out := []
	for s in [
			["dip", Loc.s("Diplomatas", "Diplomats"), _diplomats()],
			["trade", Loc.s("Mercadores", "Merchants"), _merchants()],
			["army", Loc.s("Exércitos", "Armies"), _armies()],
			["navy", Loc.s("Frotas", "Fleets"), _fleets()],
			["siege", Loc.s("Cercos", "Sieges"), _sieges()],
			["build", Loc.s("Obras", "Construction"), _works()],
			["estate", Loc.s("Estamentos", "Estates"), _estates()]]:
		if not s[2].is_empty():
			out.append({"id": s[0], "title": s[1], "rows": s[2]})
	return out


func _row(left: String, right: String, action := Callable(), color := DIM, tip := "") -> Dictionary:
	return {"left": left, "right": right, "action": action, "color": color, "tip": tip}


func _diplomats() -> Array:
	var out := []
	if diplo == null or not diplo.enabled():
		return out
	for t in diplo.improving.get(player, []):
		out.append(_row(map.country_name(t), Loc.s("melhora relações", "improving relations"),
				country_pressed.emit.bind(t)))
	if espionage:
		for t in espionage.building.get(player, []):
			out.append(_row(map.country_name(t), Loc.s("espiões %d%%", "spies %d%%") % int(espionage.size(player, t)),
					country_pressed.emit.bind(t)))
	var free := diplo.free_diplomats(player)
	if free > 0:
		out.append(_row(Loc.s("Sem missão", "Unassigned"), str(free), Callable(), GOOD))
	return out


func _merchants() -> Array:
	var out := []
	if trade == null or not trade.enabled():
		return out
	for i in trade.merchants.get(player, []):
		var n: Dictionary = map.trade_nodes.get(trade.nodes[i], {})
		var what := Loc.s("a caminho", "travelling")
		var col := DIM
		if trade.collecting[i].has(player):
			what = Loc.s("coleta %s", "collects %s") % ("%.2f" % float(trade.collected[i].get(player, 0.0))).replace(".", Loc.dec)
			col = GOOD
		elif trade.steering[i].has(player):
			what = Loc.s("direciona", "steers")
			col = INK
		out.append(_row(str(n.get("name", "?")), what, place_pressed.emit.bind(int(n.get("location", -1))), col,
				Loc.s("Parte do poder no nó: %d%%", "Share of power in the node: %d%%") % roundi(trade.share(player, i) * 100.0)))
	return out


func _armies() -> Array:
	var out := []
	for a in army.armies_of(player):
		var id := int(a["id"])
		var pid := int(a["loc"])
		var st := ""
		var col := DIM
		if army.combat and army.combat.in_battle(id):
			st = Loc.s("em batalha", "in battle")
			col = BAD
		elif a.get("retreat", false):
			st = Loc.s("recuando", "retreating")
			col = BAD
		elif a.has("aboard"):
			st = Loc.s("embarcado", "aboard")
		elif not a["path"].is_empty():
			st = Loc.s("%d dias", "%d days") % army.eta(a)
			col = WARN
		elif siege and siege.sieges.has(pid) and siege.sieges[pid]["tag"] == player:
			st = Loc.s("cercando", "sieging")
			col = WARN
		var men := Loc.num(army.strength(a) * 1000.0)
		out.append(_row(str(a["name"]), men + (" · " + st if st != "" else ""), army_pressed.emit.bind(id), col,
				str(map.provinces[pid]["name"])))
	return out


func _fleets() -> Array:
	var out := []
	if navy == null:
		return out
	for f in navy.fleets_of(player):
		var st := ""
		var col := DIM
		if navy.battles.has(int(f["loc"])):
			st = Loc.s(" · em batalha", " · in battle")
			col = BAD
		elif not f["path"].is_empty():
			st = Loc.s(" · %d dias", " · %d days") % navy.eta(f)
			col = WARN
		out.append(_row(str(f["name"]), Loc.s("%d navios", "%d ships") % f["ships"].size() + st,
				fleet_pressed.emit.bind(int(f["id"])), col, str(map.provinces[int(f["loc"])]["name"])))
	return out


## Cercos do jogador e os que estão contra ele.
func _sieges() -> Array:
	var out := []
	if siege == null:
		return out
	for pid in siege.sieges:
		var by: String = siege.sieges[pid]["tag"]
		var ours := by == player
		if not ours and map.provinces[pid]["owner"] != player:
			continue
		out.append(_row(str(map.provinces[pid]["name"]), "%d%%" % int(siege.phase_progress(pid) * 100.0),
				place_pressed.emit.bind(int(pid)), GOOD if ours else BAD, map.country_name(by)))
	return out


func _works() -> Array:
	var out := []
	if construction:
		for pid in construction.queue:
			var q: Dictionary = construction.queue[pid]
			if q["tag"] == player:
				out.append(_row(str(map.buildings.get(q["id"], {}).get("name", q["id"])),
						Loc.s("%d meses", "%d months") % ceili(float(q["left"])), place_pressed.emit.bind(int(pid)), DIM,
						str(map.provinces[pid]["name"])))
	for s in [[army, Loc.s("Regimentos", "Regiments")], [navy, Loc.s("Navios", "Ships")]]:
		if s[0] == null:
			continue
		var n := 0
		var soon := 1 << 30
		var at := -1
		for pid in s[0].queue:
			for q in s[0].queue[pid]:
				if q["tag"] == player:
					n += 1
					if int(q["left"]) < soon:
						soon = int(q["left"])
						at = int(pid)
		if n > 0:
			out.append(_row("%s: %d" % [s[1], n], Loc.s("%d dias", "%d days") % soon, place_pressed.emit.bind(at)))
	return out


func _estates() -> Array:
	var out := []
	if estates == null:
		return out
	for id in estates.of.get(player, []):
		var l := estates.loyalty_of(player, id)
		out.append(_row(estates.name_of(id), Loc.s("leal. %d%% · infl. %d%%", "loy. %d%% · infl. %d%%") % [
				int(l), int(estates.influence(player, id))], country_pressed.emit.bind(player),
				GOOD if l >= 60.0 else (BAD if l < 30.0 else DIM),
				Loc.s("Terras: %d%%", "Land: %d%%") % int(estates.land_of(player, id))))
	return out


# ------------------------------------------------------------------ montagem
func _add_section(s: Dictionary) -> void:
	var id: String = s["id"]
	var closed: bool = _closed.get(id, false)
	var head := _line(("▸ " if closed else "▾ ") + s["title"], str(s["rows"].size()) if closed and id != "dip" else "", INK, DIM, ACCENT[id].darkened(0.62),
			ACCENT[id], func():
		_closed[id] = not closed
		refresh())
	_box.add_child(head)
	if closed:
		return
	for r in s["rows"]:
		var l := _line(r["left"], r["right"], INK, r["color"], Color.TRANSPARENT, ACCENT[id].darkened(0.35), r["action"])
		l.tooltip_text = r["tip"]
		_box.add_child(l)


## Uma linha: faixa de cor à esquerda, texto, valor à direita. Com ação, acende ao passar o mouse.
func _line(left: String, right: String, lc: Color, rc: Color, bg: Color, bar: Color, action: Callable) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = bar
	sb.border_width_left = 3
	sb.content_margin_left = 9
	sb.content_margin_right = 5
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = MOUSE_FILTER_STOP
	var h := HBoxContainer.new()
	h.mouse_filter = MOUSE_FILTER_IGNORE
	p.add_child(h)
	var a := _label(left, lc)
	a.size_flags_horizontal = SIZE_EXPAND_FILL
	a.clip_text = true
	a.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	h.add_child(a)
	h.add_child(_label(right, rc))
	if action.is_valid():
		p.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		p.mouse_entered.connect(func(): sb.bg_color = bg.lightened(0.12) if bg.a > 0.0 else ROW_HOVER)
		p.mouse_exited.connect(func(): sb.bg_color = bg)
		p.gui_input.connect(func(e: InputEvent):
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				p.accept_event()
				action.call_deferred())
	return p


func _label(t: String, c: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.mouse_filter = MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", ThemeDB.fallback_font)
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", c)
	l.add_theme_constant_override("outline_size", 0)
	return l
