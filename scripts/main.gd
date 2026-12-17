extends Node2D
## Cena principal: câmera, interface e ligação entre mapa e relógio.

const MAP_SCALE := 1.0
const CAM_SPEED := 900.0
const EDGE_SCROLL := 2.0               # px da borda da tela em que o ponteiro move o mapa
const PAN_GESTURE_SPEED := 8.0     # px da tela por unidade do delta do InputEventPanGesture

var map: MapView
var clock := GameClock.new()
var power := MonarchPower.new()
var economy := Economy.new()
var advisors := Advisors.new()
var institutions := Institutions.new()
var trade := Trade.new()
var religion := Religion.new()
var construction := Construction.new()
var manpower := Manpower.new()
var prestige := Prestige.new()
var stability := Stability.new()
var legitimacy := Legitimacy.new()
var army := Army.new()
var navy := Navy.new()                 # frotas
var navy_layer: NavyLayer              # marcadores das frotas no mapa
var selected_fleet := -1
var war := War.new()
var combat := Combat.new()
var war_exhaustion := WarExhaustion.new()
var tradition := Tradition.new()
var leaders := Leaders.new()
var succession := Succession.new()
var cultures := Cultures.new()
var autonomy := Autonomy.new()
var unrest := Unrest.new()
var rebels := Rebels.new()
var espionage := Espionage.new()
var liberty := Liberty.new()           # desejo de liberdade dos súditos
var cores := Cores.new()
var siege := Siege.new()
var devastation := Devastation.new()      # devastação, saque e terra arrasada
var war_ai := WarAI.new()
var cbs := CasusBelli.new()
var estates := Estates.new()      # estamentos do EU4 (clero, nobreza, burgueses...)
var coalition := Coalition.new()
var discovery := Discovery.new()      # Terra Incógnita e névoa de guerra
var rivals := Rivals.new()            # rivais (aba Diplomacia)
var policies := Policies.new()        # políticas (aba Decisões e Políticas)
var build_ai := BuildAI.new()           # IA que constrói e desenvolve
var diplo_ai := DiploAI.new()           # IA diplomática (alianças, casamentos, relações)
var unions := Unions.new()             # uniões pessoais, sucessões disputadas e integração de súditos
var states := States.new()             # estados, territórios, éditos e capacidade de governo
var mind := AIMind.new()               # atitudes, personalidades, sorte e entusiasmo da IA
var trust := Trust.new()               # confiança entre países
var favors := Favors.new()             # favores e chamado às armas
var interests := Interests.new()       # províncias de interesse e atitude escolhida
var access := Access.new()             # acesso militar, bases da frota, avisos, vassalagem, ameaça, impor a paz
var econ_diplo := EconDiplo.new()      # presente, subsídios, poder comercial, embargo, conhecimento, vendas
var great_powers := GreatPowers.new()  # grandes potências e hegemonia
var defender := DefenderOfFaith.new()  # Defensor da Fé
var papacy := Papacy.new()             # papado (cardeais, influência papal, controlador da cúria)
var great_powers_view: Eu4GreatPowersView   # tela das grandes potências do EU4
var declare_ai := DeclareAI.new()       # IA que declara guerra
var country_maker := CountryMaker.new()   # países criados em jogo (libertar na paz)
var events := Events.new()            # eventos do EU4 (events/, on_actions)
var event_window: Eu4EventWindow     # janela do evento do EU4 (eventwindow.gui)
var hre := HRE.new()                  # Sacro Império: autoridade imperial e reformas
var effects := Eu4Effects.new()       # efeitos do EU4 (decisões), flags e modificadores de país
var peace := Peace.new()
var peace_view: Eu4PeaceView        # tela de paz do EU4
var siege_view: Eu4SiegeView        # janela de cerco do EU4
var hre_view: Eu4HreView            # tela do Sacro Império do EU4
var papacy_view: Eu4PapacyView      # tela "The Holy See" do EU4
var frontend: Eu4Frontend
var main_menu: Eu4MainMenu          # menu principal do EU4 (primeira tela)
var map_names: MapNames            # nomes dos países e províncias no mapa
var eu4_gui: Eu4Gui          # tela de escolha de país do EU4 (frontend.gui)
var army_layer: ArmyLayer          # marcadores dos exércitos no mapa
var cursors := Eu4Cursors.new()    # cursores do mouse do EU4
var fog_layer: FogLayer            # Terra Incógnita e névoa de guerra
var unit_panel: Eu4UnitPanel       # painel do exército selecionado (telas do EU4)
var selected_army := -1
var selected_armies: Array = []    # vários exércitos (seleção por área: arrastar com o botão esquerdo)
var _boxing := false               # o botão esquerdo desceu fora de marcador: arrastar desenha a área
var _box: ReferenceRect            # retângulo da seleção por área (branco, 1 px, como o EU4)
var claim_pick := ""                  # "Fabricar reivindicação": país-alvo enquanto o jogador escolhe a província
var _press_pos := Vector2.ZERO     # onde o botão/dedo desceu (ordem de marcha só num toque, não ao arrastar)
var _press_army := false           # o toque começou num marcador de exército
var _dragged := false              # o botão/dedo andou mais que DRAG_THRESHOLD desde que desceu
const DRAG_THRESHOLD := 12.0       # px da tela: abaixo disso é clique, acima é arrastar o mapa
var diplomacy := Diplomacy.new()
var diplo := DiploActions.new()
var camera: MapCamera
var player_tag := ""

# UI
var ui: CanvasLayer
var top_bar: PanelContainer
var country_label: Label
var top_flag: TextureRect
var date_label: Label
var speed_label: Label
var pause_button: Button
var mode_button: Button
var side_panel: PanelContainer
var info_label: Label
var prov_icons: HFlowContainer     # ícones da província (produto, religião, construções, instituições)
var tooltip: MapTooltip
var eu4_tooltip: Eu4Tooltip           # dica dos controles como a do EU4 (core.gui ToolTip)
var eu4_hud: Eu4Hud               # interface montada com os .gui do EU4 (null sem as telas importadas)
var province_view: Eu4ProvinceView  # tela da província do EU4 (no lugar do painel de texto)
var country_view: Eu4CountryView    # tela do país do EU4 (no lugar do painel do país; este vira o "resumo")
var macro_builder: Eu4MacroBuilder  # tela "construir" do EU4 (construções, desenvolvimento, missionários)
var country_panel: CountryPanel
var tech_window: TechWindow
var ideas_window: IdeasWindow
var advisors_window: AdvisorsWindow
var start_panel: CenterContainer
var _start_outer: VBoxContainer
var eu4_status: Label
var eu4_buttons: Array[Button] = []
var importer: Eu4Importer
var import_thread: Thread


func _ready() -> void:
	# tela de carregamento do EU4 (gfx/loadingscreens/init) enquanto o mapa e os sistemas carregam
	var splash := _loading_screen()
	if splash:
		await get_tree().process_frame
		await get_tree().process_frame
	_setup()
	_loaded = true
	if splash:
		splash.queue_free()


var _loaded := false                   # _setup terminou (antes disso _process e a entrada não rodam)


## Tela de carregamento do EU4 (load_screen.gui), se o EU4 foi importado com gfx/loadingscreens: uma das
## load_N sorteada cobrindo a tela (sem elas, a init), a faixa de cima (GFX_loadingstatus_bg) com
## LOADING_DATABASES, a de baixo (GFX_loadingtip_bg) com uma LOADING_TIP_N sorteada e os logotipos, no
## layout de 768 px escalado pela altura da tela como as outras telas. Sem o load_screen.gui importado,
## só a imagem.
func _loading_screen() -> CanvasLayer:
	var paths := MapView.map_paths()
	var base: String = (paths[1] as String).get_base_dir()
	var names := []
	var info_path := base + "/gfx/gfx.json"
	if FileAccess.file_exists(info_path):
		var info = JSON.parse_string(FileAccess.get_file_as_string(info_path))
		if info is Dictionary:
			for n in info.get("loadingscreens", []):
				if str(n).begins_with("load_"):
					names.append(str(n))
	var pick: String = names[randi() % names.size()] if not names.is_empty() else "init"
	var tex := _gfx_texture(base + "/gfx/loadingscreens/" + pick + ".png")
	if tex == null:
		tex = _gfx_texture(base + "/gfx/loadingscreens/init.png")
	if tex == null:
		return null
	var layer := CanvasLayer.new()
	layer.layer = 100
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bg)
	var tr := TextureRect.new()
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(tr)
	add_child(layer)
	Loc.load_file((paths[0] as String).get_base_dir() + "/loc.txt")
	var g := Eu4Gui.open(base + "/gui")
	var w: Control = g.build("load_screen") if g else null
	if w:
		var vs := get_viewport().get_visible_rect().size
		var sc := vs.y / 768.0
		var holder := Control.new()
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		holder.scale = Vector2(sc, sc)
		holder.size = vs / sc
		layer.add_child(holder)
		holder.add_child(w)
		w.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var tips := 0
		while Loc.has("LOADING_TIP_%d" % tips):
			tips += 1
		for part in [["status", Loc.t("LOADING_DATABASES", "Carregando bancos de dados...")],
				["tip", Loc.t("LOADING_TIP_%d" % (randi() % tips), "") if tips > 0 else ""]]:
			var win := w.find_child(part[0], true, false)
			var lb := win.find_child("text", true, false) as Label if win else null
			if lb:
				lb.text = str(part[1]).replace("\\n", "\n")
	return layer


func _gfx_texture(path: String) -> Texture2D:
	if path.begins_with("user://"):
		return ImageTexture.create_from_image(Image.load_from_file(path)) if FileAccess.file_exists(path) else null
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


func _setup() -> void:
	map = MapView.new()
	add_child(map)
	map.load_map(MAP_SCALE)
	cursors.setup(map)
	power.setup(map, clock)
	power.advisors = advisors
	economy.setup(map, clock, power, advisors)
	economy.war = war
	economy.notice.connect(_toast)
	advisors.setup(map, clock, power, economy)
	institutions.setup(map, clock, power, economy)
	power.institutions = institutions
	map.inst_view = institutions
	diplomacy.setup(map)
	economy.diplomacy = diplomacy
	trade.clock = clock
	trade.setup(map, power)
	economy.trade = trade
	religion.setup(map, clock, power, economy)
	construction.setup(map, clock, power, economy)
	manpower.setup(map, clock, power)
	prestige.setup(map, clock, power, diplomacy)
	stability.setup(map, clock, power)
	legitimacy.setup(map, clock, power, diplomacy, prestige)
	economy.religion = religion
	trade.recompute()
	economy._recount()
	power.economy = economy
	power.cbs = cbs
	power.diplomacy = diplomacy
	map.diplo_view = diplomacy
	diplo.setup(map, clock, power, diplomacy, economy)
	diplo.stability = stability
	diplo.legitimacy = legitimacy
	war.setup(map, clock, power, diplomacy)
	army.war = war
	war.army = army
	manpower.war = war
	diplomacy.war = war
	diplo.war = war
	cbs.setup(map, power, diplomacy, war)
	diplo.cbs = cbs
	rivals.setup(map, clock, power, diplomacy, war, cbs)
	policies.setup(map, clock, power, cbs)
	power.policies = policies
	effects.setup(map, clock, power, cbs)
	effects.economy = economy
	cbs.economy = economy
	effects.prestige = prestige
	effects.stability = stability
	effects.legitimacy = legitimacy
	effects.diplomacy = diplomacy
	effects.religion = religion
	diplo.rivals = rivals
	diplo.prestige = prestige
	army.setup(map, clock, power, economy, manpower, diplomacy)
	economy.army = army
	navy.setup(map, clock, power, economy, diplomacy)
	economy.navy = navy
	war.navy = navy
	war.cbs = cbs
	combat.setup(map, clock, power, army, war, prestige)
	siege.setup(map, clock, army, war)
	siege.power = power
	devastation.setup(map, clock, power, war, siege, army, navy, economy)
	economy.devastation = devastation
	autonomy.setup(map, clock, power, war)
	cores.setup(map, clock, power, war)
	hre.setup(map, clock, power, war, diplomacy, cbs)
	hre.effects = effects
	hre.succession = succession
	hre.events = events
	hre.army = army
	hre.cbs = cbs
	war.hre = hre
	hre.ask.connect(func(t: String, txt: String, yes: Callable, no: Callable): _on_ask(t, txt, yes, no))
	succession.action.connect(func(n: String, t: String):
		if n == "on_monarch_death":
			hre.on_ruler_died(t))
	hre.notice.connect(func(t: String): _toast(t))
	power.hre = hre
	map.hre = hre
	cbs.hre = hre
	effects.hre = hre
	cbs.unrest = unrest
	cbs.institutions = institutions
	institutions.cbs = cbs
	institutions.siege = siege
	cbs.cores = cores
	effects.autonomy = autonomy
	economy.autonomy = autonomy
	army.autonomy = autonomy
	siege.economy = economy
	siege.diplomacy = diplomacy
	war_exhaustion.setup(map, clock, power, war)
	army.war_exhaustion = war_exhaustion
	combat.war_exhaustion = war_exhaustion
	effects.war_exhaustion = war_exhaustion
	cbs.war_exhaustion = war_exhaustion
	peace.war_exhaustion = war_exhaustion
	tradition.setup(map, clock, power)
	combat.tradition = tradition
	effects.tradition = tradition
	cbs.tradition = tradition
	leaders.setup(map, clock, power, army, war, tradition)
	leaders.navy = navy
	navy.leaders = leaders
	navy.war = war
	navy.prestige = prestige
	navy.army = army
	siege.navy = navy
	war_ai.navy = navy
	power.navy = navy
	trade.navy = navy
	navy.battle_ended.connect(func(pid: int, w: String, l: String):
		if player_tag in [w, l]:
			_toast(Loc.s("Batalha naval em %s: %s venceu %s", "Naval battle at %s: %s defeated %s") % [
					map.provinces[pid]["name"], map.country_name(w), map.country_name(l)]))
	combat.leaders = leaders
	army.leaders = leaders
	siege.leaders = leaders
	succession.setup(map, clock, power, stability, leaders, diplomacy)
	power.succession = succession
	effects.succession = succession
	events.setup(map, clock, power, cbs, effects)
	institutions.events = events
	effects.events = events
	cbs.succession = succession
	cbs.trade = trade
	cbs.manpower = manpower
	cbs.discovery = discovery
	cbs.navy = navy
	cbs.army = army
	cbs.rivals = rivals
	succession.notice.connect(_toast)
	succession.action.connect(func(n: String, t: String): events.on_action(n, t))
	succession.legitimacy = legitimacy
	diplo.succession = succession
	succession.prestige = prestige
	succession.war = war
	cultures.setup(map, clock, power)
	cores.siege = siege
	cores.construction = construction
	cores.cultures = cultures
	cores.diplomacy = diplomacy
	cultures.war = war
	cultures.unrest = unrest
	war_ai.setup(map, clock, power, army, war)
	peace.setup(map, clock, power, diplomacy, war, economy, army, prestige, cbs)
	peace.offered.connect(_on_peace_offered)
	coalition.setup(map, clock, power, diplomacy, war, diplo, army, economy, cbs, peace)
	cbs.diplo = diplo
	cbs.estates = estates
	power.estates = estates
	estates.eu4_effects = effects
	effects.estates = estates
	effects.construction = construction
	estates.setup(map, clock, power, cbs, economy)
	cbs.coalition = coalition
	diplo.coalition = coalition
	peace.coalition = coalition
	coalition.notice.connect(_toast)
	coalition.changed.connect(func():
		if country_view:
			country_view.refresh())
	combat.battle_ended.connect(_on_battle_ended)
	siege.captured.connect(_on_captured)
	# gatilhos dos cercos do common/on_actions: _country com ROOT = país, _province com ROOT = a província e
	# FROM = quem cercou (APROXIMAÇÃO: no EU4 o FROM do _country é a província; aqui fica sem FROM)
	siege.captured.connect(func(pid: int, by: String, _from: String):
		var ow: String = map.provinces[pid]["owner"]
		if ow == by or not war.hostile(by, ow):
			return                         # província retomada pelo dono ou aliado
		events.on_action("on_siege_won_country", by)
		events.on_action("on_siege_won_province", ow, pid, by)
		events.on_action("on_siege_lost_country", ow)
		events.on_action("on_siege_lost_province", ow, pid, by))
	war.changed.connect(func():
		_update_war_borders()
		if country_view:
			country_view.refresh()
		if map.map_mode == MapView.MapMode.DIPLOMACIA:
			map.refresh_colors())
	discovery.setup(map, clock, power, diplomacy, prestige)
	discovery.army = army
	discovery.war = war
	army.discovery = discovery
	map.discovery = discovery
	army_layer = ArmyLayer.new()
	map.add_child(army_layer)
	army_layer.setup(map, army)
	army_layer.war = war
	army_layer.combat = combat
	army_layer.siege = siege
	army_layer.discovery = discovery
	discovery.view_changed.connect(army_layer.queue_redraw)
	navy.discovery = discovery
	navy_layer = NavyLayer.new()
	map.add_child(navy_layer)
	navy_layer.setup(map, navy)
	navy_layer.discovery = discovery
	navy_layer.war = war
	discovery.view_changed.connect(navy_layer.queue_redraw)

	camera = MapCamera.new()           # zoom do EU4 (altura da câmera, em direção ao ponteiro)
	add_child(camera)
	camera.wrap_x = map.wraps
	camera.setup(Vector2(map.map_w, map.map_h) * MAP_SCALE)
	camera.make_current()
	var map_wrap := MapWrap.new()      # o mundo dá a volta: a cópia do outro lado da emenda (antes da interface)
	add_child(map_wrap)
	map_wrap.setup(map, camera)
	if map.season:                     # estações do EU4 na tela do mundo (restorescene.shader), sob a interface
		var season_post := SeasonPost.new()
		add_child(season_post)
		season_post.setup(map, camera)

	power.invalidate_all()
	_build_ui()
	_setup_eu4_hud()
	if not map.river_lines.is_empty():   # rios em curvas, sob os nomes
		var rl := RiverLayer.new()
		map.add_child(rl)
		map.move_child(rl, army_layer.get_index())
		rl.setup(map, camera)
	var occ := OccupationLayer.new()    # listras de ocupação: sobre o mapa e a água, sob o resto
	map.add_child(occ)
	map.move_child(occ, 1 if map.water else 0)
	if occ.setup(map, war):
		map.occupation = occ
		occ.set_map_mode(map.map_mode)
	else:
		occ.queue_free()
	var bl := BorderLayer.new()         # fronteiras em curvas lisas (C++), sobre os rios
	map.add_child(bl)
	map.move_child(bl, army_layer.get_index())
	if bl.setup(map):
		map.enable_curved_borders(bl)
	else:
		bl.queue_free()
	map_names = MapNames.new()          # sob os exércitos
	map.add_child(map_names)
	map.move_child(map_names, army_layer.get_index())
	map_names.setup(map, camera, eu4_gui)
	map_names.visible = not (main_menu and main_menu.visible)   # o menu principal mostra o mapa sem nomes
	fog_layer = FogLayer.new()          # Terra Incógnita e névoa: sobre rios e nomes, sob os exércitos
	map.add_child(fog_layer)
	map.move_child(fog_layer, army_layer.get_index())
	fog_layer.setup(map, discovery)
	_apply_eu4_theme()
	_setup_watch_panel()
	clock.changed.connect(_refresh_top_bar)
	clock.month_passed.connect(_on_month_passed)
	if map.season:                    # colormap da estação (map/seasons.txt)
		clock.day_passed.connect(func() -> void: map.season.set_date(clock.month, clock.day))
		map.season.set_date(clock.month, clock.day)
	_refresh_top_bar()


## Painel de acompanhamento (`WatchPanel`): diplomatas, mercadores, exércitos, frotas, cercos, obras e
## estamentos do jogador, no canto direito. Some enquanto o painel de texto do país ocupa o mesmo lugar.
var watch_panel: WatchPanel


func _setup_watch_panel() -> void:
	watch_panel = WatchPanel.new()
	for x in [["map", map], ["clock", clock], ["diplo", diplo], ["espionage", espionage], ["trade", trade], ["army", army],
			["navy", navy], ["siege", siege], ["war", war], ["construction", construction], ["estates", estates]]:
		watch_panel.set(x[0], x[1])
	ui.add_child(watch_panel)
	ui.move_child(watch_panel, 1 if eu4_hud else 0)      # atrás das janelas
	watch_panel.hide()
	var go := func(pid: int):
		if pid >= 0:
			camera.position = map.province_center(pid)
			_clamp_camera()
	watch_panel.place_pressed.connect(go)
	watch_panel.army_pressed.connect(func(id: int):
		if army.armies.has(id):
			go.call(int(army.armies[id]["loc"]))
			_select_army(id))
	watch_panel.fleet_pressed.connect(func(id: int):
		if navy.fleets.has(id):
			go.call(int(navy.fleets[id]["loc"]))
			_select_fleet(id))
	watch_panel.country_pressed.connect(_show_country)
	clock.changed.connect(watch_panel.queue_refresh)
	army.moved.connect(watch_panel.queue_refresh)
	army.changed.connect(func(_t): watch_panel.queue_refresh())
	navy.moved.connect(watch_panel.queue_refresh)
	diplo.changed.connect(func(_t = ""): watch_panel.queue_refresh())
	country_panel.visibility_changed.connect(func(): watch_panel.visible = player_tag != "" and not country_panel.visible)
	_apply_gui_scale()


# ------------------------------------------------------------------ interface
## Visual do EU4 (molduras, botões, rolagem) quando as texturas foram importadas; senão o padrão.
func _apply_eu4_theme() -> void:
	var th := Eu4Theme.build(map.ui_dir) if map.ui_dir != "" else null
	if th == null:
		return
	for c in ui.get_children():          # o tema não atravessa o CanvasLayer: vai em cada painel
		if c is Control:
			(c as Control).theme = th
	for w in [tech_window, ideas_window, advisors_window, tooltip]:
		if w:
			(w as Control).remove_theme_stylebox_override("panel")
	tooltip.theme_type_variation = "Eu4Small"
	top_bar.theme_type_variation = "Eu4Small"


## As telas do EU4 usam o layout padrão dos .gui (o de telas com menos de 900 px: os blocos
## if_resolution de 900+ px não valem), desenhado para 768 px de altura; elas são reduzidas (ou
## aumentadas) pela altura da tela ÷ 768, mantendo-se presas aos cantos.
const EU4_GUI_HEIGHT := 768.0
var gui_scale := 1.0
var gui_design_height := EU4_GUI_HEIGHT


func _apply_gui_scale() -> void:
	var vp := get_viewport().get_visible_rect().size
	gui_scale = clampf(vp.y / gui_design_height, 0.5, 3.0)
	for c in [eu4_hud, province_view, country_view, macro_builder, unit_panel, peace_view, siege_view, hre_view, papacy_view, great_powers_view, frontend, main_menu,
			event_window, watch_panel]:
		if c:
			c.set_anchors_preset(Control.PRESET_TOP_LEFT)
			c.position = Vector2.ZERO
			c.scale = Vector2(gui_scale, gui_scale)
			c.size = vp / gui_scale
	if army_layer:
		army_layer.ui_scale = gui_scale
		army_layer.queue_redraw()
	country_panel.top_margin = 112.0 * gui_scale
	country_panel.bottom_margin = 240.0 * gui_scale


## Barra superior, data/velocidade e modos de mapa do próprio EU4, se as telas foram importadas.
func _setup_eu4_hud() -> void:
	var g := Eu4Gui.open(map.gui_dir) if map.gui_dir != "" else null
	if g == null:
		return
	g.res_height = int(gui_design_height)      # layout padrão em qualquer tela
	eu4_gui = g
	if army_layer:
		army_layer.gui = g
		army_layer.leaders = leaders
		if map.gfx_dir != "":
			army_layer.models = UnitModels.open(map.gfx_dir)
			if army_layer.models:
				army_layer.units3d = UnitLayer3D.new()
				map.add_child(army_layer.units3d)
				army_layer.units3d.setup(map, army_layer.models)
		army_layer.ui_scale = gui_scale
	eu4_tooltip = Eu4Tooltip.new()
	add_child(eu4_tooltip)
	eu4_tooltip.setup(g, func(): return gui_scale)
	eu4_hud = Eu4Hud.new()
	eu4_hud.religion = religion
	eu4_hud.manpower = manpower
	eu4_hud.navy = navy
	eu4_hud.prestige = prestige
	eu4_hud.stability = stability
	eu4_hud.war_exhaustion = war_exhaustion
	eu4_hud.fmt_mods = ideas_window.fmt_mods
	eu4_hud.legitimacy = legitimacy
	eu4_hud.liberty = liberty
	ui.add_child(eu4_hud)
	ui.move_child(eu4_hud, 0)            # atrás dos painéis e janelas
	if not eu4_hud.setup(g, map, clock, power, economy):
		eu4_hud.queue_free()
		eu4_hud = null
		return
	top_bar.hide()
	get_viewport().size_changed.connect(_apply_gui_scale)
	eu4_hud.shield_pressed.connect(func():
		if player_tag != "":
			_show_country(player_tag))
	eu4_hud.reforms_pressed.connect(func():
		if player_tag != "":
			if country_view:
				country_view.tab = "gov"
			_show_country(player_tag))
	province_view = Eu4ProvinceView.new()
	province_view.autonomy = autonomy
	unrest.clock = clock
	unrest.setup(map, power, religion, army, autonomy)
	rebels.setup(map, clock, power, army, war, unrest)
	unrest.rebels = rebels
	rebels.effects = effects
	army.rebels = rebels
	for x in [["diplo", diplo], ["succession", succession], ["war", war], ["army", army], ["navy", navy], ["economy", economy],
			["prestige", prestige], ["stability", stability], ["liberty", liberty], ["cbs", cbs], ["rivals", rivals],
			["peace", peace], ["events", events]]:
		unions.set(x[0], x[1])
	unions.setup(map, clock, power, diplomacy)
	unions.notice.connect(_toast)
	unions.ask.connect(_on_ask)
	succession.unions = unions
	diplo.unions = unions
	diplo.hre = hre
	power.diplo = diplo
	peace.unions = unions
	power.subject_mods = SubjectMods.new()
	power.subject_mods.diplomacy = diplomacy
	power.subject_mods.cbs = cbs
	rebels.leaders = leaders
	rebels.stability = stability
	rebels.war_exhaustion = war_exhaustion
	rebels.cbs = cbs
	rebels.siege = siege
	espionage.setup(map, clock, power, diplomacy)
	espionage.rivals = rivals
	espionage.rebels = rebels
	rebels.espionage = espionage
	diplo.espionage = espionage
	espionage.changed.connect(func(): diplo.changed.emit(power.player))
	espionage.war = war
	espionage.diplo = diplo
	espionage.effects = effects
	discovery.espionage = espionage
	espionage.discovery = discovery
	trust.setup(map, clock, diplomacy)
	trust.rivals = rivals
	diplo.trust = trust
	war.trust = trust
	diplo.mind = mind
	diplo.navy = navy
	rivals.diplo_ref = diplo
	favors.setup(map, clock, power, diplomacy)
	favors.diplo = diplo
	favors.war = war
	favors.army = army
	favors.economy = economy
	favors.manpower = manpower
	favors.navy = navy
	favors.prestige = prestige
	favors.trust = trust
	favors.hre = hre
	diplo.favors = favors
	war.favors = favors
	interests.setup(map, clock, power, diplomacy)
	interests.war = war
	interests.army = army
	interests.economy = economy
	interests.rivals = rivals
	interests.mind = mind
	interests.cbs = cbs
	diplo.interests = interests
	mind.interests = interests
	map.interests = interests
	access.setup(map, clock, power, diplomacy)
	for k in ["war", "army", "navy", "economy", "prestige", "stability", "trust", "coalition", "cbs", "liberty", "hre", "interests"]:
		access.set(k, get(k))
	access.diplo = diplo
	diplo.access = access
	army.access = access
	navy.access = access
	war.access = access
	econ_diplo.setup(map, clock, power, diplomacy)
	for k in ["war", "army", "navy", "economy", "trade", "prestige", "trust", "institutions", "cbs", "cores", "hre"]:
		econ_diplo.set(k, get(k))
	econ_diplo.diplo = diplo
	diplo.econ_diplo = econ_diplo
	war.econ_diplo = econ_diplo
	trade.econ_diplo = econ_diplo
	great_powers.setup(map, clock, power, diplomacy)
	for k in ["economy", "institutions", "war", "army", "navy", "cbs", "trust", "favors"]:
		great_powers.set(k, get(k))
	great_powers.diplo = diplo
	diplo.great_powers = great_powers
	cbs.great_powers = great_powers
	power.great_powers = great_powers
	defender.setup(map, clock, power, economy, war, diplomacy, religion, cbs)
	defender.trust = trust
	defender.eff_sys = effects
	defender.notice.connect(_toast)
	defender.ask.connect(_on_ask)
	power.defender = defender
	war.defender = defender
	peace.defender = defender
	diplo.defender = defender
	cbs.defender = defender
	religion.defender = defender
	papacy.setup(map, clock, power, religion, cbs, effects)
	papacy.diplo = diplo
	papacy.notice.connect(_toast)
	for k in ["economy", "estates", "army", "war", "defender"]:
		papacy.set(k, get(k))
	diplo.papacy = papacy
	power.papacy = papacy
	cbs.papacy = papacy
	effects.papacy = papacy
	religion.papacy = papacy
	succession.action.connect(func(n: String, t: String):
		if n == "on_monarch_death":
			papacy.on_ruler_died(t))
	liberty.setup(map, clock, power, diplomacy)
	war_ai.liberty = liberty
	liberty.diplo = diplo
	liberty.army = army
	liberty.prestige = prestige
	liberty.war_exhaustion = war_exhaustion
	liberty.economy = economy
	liberty.legitimacy = legitimacy
	espionage.liberty = liberty
	liberty.war = war
	liberty.cbs = cbs
	economy.liberty = liberty
	war.liberty = liberty
	liberty.rivals = rivals
	diplo.liberty = liberty
	for k in ["map", "clock", "power", "prestige", "stability", "legitimacy", "tradition", "war_exhaustion",
			"economy", "institutions", "succession", "effects"]:
		country_maker.set(k, get(k))
	peace.country_maker = country_maker
	peace.rivals = rivals
	build_ai.setup(map, clock, power, economy, construction, war, siege)
	diplo_ai.setup(map, clock, power, diplomacy, diplo, rivals, cbs, war)
	declare_ai.setup(map, clock, power, diplomacy, war, army, cbs)
	declare_ai.rivals = rivals
	declare_ai.stability = stability
	declare_ai.economy = economy
	declare_ai.war_exhaustion = war_exhaustion
	states.setup(self)
	power.states = states
	cores.states = states
	autonomy.states = states
	mind.setup(self)
	for x in [power, declare_ai, diplo_ai, war, peace]:
		x.mind = mind
	cbs.liberty = liberty
	espionage.trade = trade
	espionage.cbs = cbs
	power.espionage = espionage
	siege.espionage = espionage
	coalition.espionage = espionage
	rebels.notice.connect(_toast)
	unrest.cultures = cultures
	province_view.cultures = cultures
	province_view.unrest = unrest
	province_view.espionage = espionage
	province_view.states = states
	province_view.fmt_mods = ideas_window.fmt_mods
	province_view.core_maker = cores
	ui.add_child(province_view)
	ui.move_child(province_view, 1)
	if province_view.setup(g, map, institutions):
		province_view.manpower = manpower
		province_view.terrain_tip = _terrain_info
		province_view.army = army
		province_view.siege = siege
		province_view.construction = construction
		province_view.power = power
		province_view.diplo = diplo
		province_view.rebels = rebels
		province_view.peace = peace
		province_view.navy = navy
	else:
		province_view.queue_free()
		province_view = null
	country_view = Eu4CountryView.new()
	ui.add_child(country_view)
	ui.move_child(country_view, 2)
	if country_view.setup(g, map, clock):
		country_view.power = power
		country_view.economy = economy
		country_view.advisors = advisors
		country_view.institutions = institutions
		country_view.religion = religion
		country_view.defender = defender
		country_view.diplomacy = diplomacy
		country_view.diplo = diplo
		country_view.policies = policies
		country_view.effects = effects
		effects.changed.connect(func(_t): country_view.refresh())
		country_view.manpower = manpower
		country_view.prestige = prestige
		country_view.stability = stability
		country_view.succession = succession
		country_view.cultures = cultures
		country_view.war_exhaustion = war_exhaustion
		country_view.tradition = tradition
		country_view.leaders = leaders
		country_view.navy = navy
		country_view.cores = cores
		country_view.rebels = rebels
		country_view.army = army
		if country_view.military_tab:
			country_view.military_tab.combat = combat
			country_view.military_tab.siege = siege
		country_view.estates = estates
		diplo.changed.connect(func(_t): country_view.refresh())
		country_view.fmt_mods = ideas_window.fmt_mods
		country_view.techs_requested.connect(func(t: String):
			ideas_window.hide()
			advisors_window.hide()
			tech_window.show_for(map, t))
		country_view.ideas_requested.connect(func(t: String):
			tech_window.hide()
			advisors_window.hide()
			ideas_window.show_for(map, t))
		country_view.advisors_requested.connect(func(t: String):
			tech_window.hide()
			ideas_window.hide()
			advisors_window.show_for(map, t))
		country_view.summary_requested.connect(func(t: String):
			country_panel.show_country(map, t))
		country_view.visibility_changed.connect(func():
			if not country_view.visible and country_view.diplomacy_tab:
				country_view.diplomacy_tab.close_feedback())
		country_view.shown.connect(func(t: String):
			if map.diplo_focus != t:
				map.diplo_focus = t
				if map.map_mode == MapView.MapMode.DIPLOMACIA:
					map.refresh_colors())
		if province_view:
			province_view.owner_requested.connect(_show_country)
			province_view.diplomacy_requested.connect(func(t: String):
				_show_country(t)
				country_view.tab = "diplomacy"
				country_view.refresh())
	else:
		country_view.queue_free()
		country_view = null
	macro_builder = Eu4MacroBuilder.new()
	ui.add_child(macro_builder)
	ui.move_child(macro_builder, 3)
	macro_builder.army = army
	macro_builder.navy = navy
	if macro_builder.setup(g, map, power, economy, religion, construction):
		eu4_hud.build_pressed.connect(func():
			if player_tag == "":
				return
			if macro_builder.visible:
				macro_builder.hide()
				return
			if country_view:
				country_view.hide()
			if province_view:
				province_view.hide()
			macro_builder.player = player_tag
			macro_builder.open())
		if province_view:
			province_view.build_requested.connect(func():
				if player_tag == "":
					return
				if country_view:
					country_view.hide()
				province_view.hide()
				macro_builder.player = player_tag
				macro_builder.open())
	else:
		macro_builder.queue_free()
		macro_builder = null
	event_window = Eu4EventWindow.new()
	ui.add_child(event_window)
	if event_window.setup(g, map, events, effects):
		event_window.goto.connect(func(pid: int):
			camera.position = map.province_center(pid)
			_clamp_camera())
		events.fired.connect(func(_ev): clock.paused = true)     # o EU4 pausa nos eventos do jogador
	else:
		event_window.queue_free()
		event_window = null
	peace_view = Eu4PeaceView.new()
	ui.add_child(peace_view)
	if peace_view.setup(g, map, peace, war):
		peace_view.message.connect(_toast)
		if country_view:
			country_view.message.connect(_toast)
			country_view.fabricate_requested.connect(_start_claim_pick)
			country_view.liberty = liberty
			country_view.peace_requested.connect(func(t: String):
				peace_view.player = player_tag
				for c in [country_view, province_view, macro_builder]:
					if c:
						c.hide()
				_select_army(-1)
				peace_view.open_with(t))
	else:
		peace_view.queue_free()
		peace_view = null
	siege_view = Eu4SiegeView.new()
	ui.add_child(siege_view)
	if siege_view.setup(g, map, siege, army, war):
		siege_view.message.connect(_toast)
		siege_view.province_requested.connect(_show_province)
		siege_view.army_requested.connect(_select_army)
		clock.day_passed.connect(func(): siege_view.refresh())
		if province_view:
			province_view.siege_requested.connect(func(pid: int):
				siege_view.player = player_tag
				for c in [country_view, province_view, macro_builder, peace_view]:
					if c:
						c.hide()
				siege_view.open(pid))
	else:
		siege_view.queue_free()
		siege_view = null
	great_powers_view = Eu4GreatPowersView.new()
	ui.add_child(great_powers_view)
	if great_powers_view.setup(g, map, great_powers):
		great_powers_view.message.connect(_toast)
		great_powers_view.country_requested.connect(func(t: String):
			great_powers_view.close()
			if country_view:
				country_view.player = player_tag
				country_view.show_country(t))
		if eu4_hud:
			eu4_hud.great_powers = great_powers
			eu4_hud.papacy = papacy
			eu4_hud.great_powers_pressed.connect(func():
				great_powers_view.player = player_tag
				for c in [country_view, province_view, macro_builder, peace_view, siege_view, hre_view]:
					if c:
						c.hide()
				great_powers_view.open())
	else:
		great_powers_view.queue_free()
		great_powers_view = null
	hre_view = Eu4HreView.new()
	ui.add_child(hre_view)
	if hre_view.setup(g, map, hre, diplomacy):
		hre_view.message.connect(_toast)
		hre_view.country_requested.connect(func(t: String):
			hre_view.close()
			if country_view:
				country_view.player = player_tag
				country_view.show_country(t))
		if eu4_hud:
			eu4_hud.hre = hre
			eu4_hud.hre_pressed.connect(func():
				hre_view.player = player_tag
				for c in [country_view, province_view, macro_builder, peace_view, siege_view]:
					if c:
						c.hide()
				hre_view.open())
			eu4_hud.papacy_pressed.connect(func():
				hre_view.close()
				if papacy_view:
					papacy_view.player = player_tag
					for c in [country_view, province_view, macro_builder, peace_view, siege_view]:
						if c:
							c.hide()
					papacy_view.open()
				elif country_view:
					country_view.player = player_tag
					country_view.tab = "religion"
					country_view.show_country(player_tag))
		if province_view:
			province_view.hre_requested.connect(func():
				hre_view.player = player_tag
				for c in [country_view, province_view, macro_builder, peace_view, siege_view]:
					if c:
						c.hide()
				hre_view.open())
	else:
		hre_view.queue_free()
		hre_view = null
	papacy_view = Eu4PapacyView.new()
	ui.add_child(papacy_view)
	if papacy_view.setup(g, map, papacy):
		papacy_view.message.connect(_toast)
		if country_view:
			papacy_view.fmt_mods = country_view.fmt_mods
		papacy_view.country_requested.connect(func(t: String):
			papacy_view.close()
			if country_view:
				country_view.player = player_tag
				country_view.show_country(t))
	else:
		papacy_view.queue_free()
		papacy_view = null
	_setup_frontend(g)
	unit_panel = Eu4UnitPanel.new()
	ui.add_child(unit_panel)
	ui.move_child(unit_panel, 4)
	unit_panel.leaders = leaders
	unit_panel.devastation = devastation
	unit_panel.fmt_mods = ideas_window.fmt_mods
	if unit_panel.setup(g, map, army):
		unit_panel.closed.connect(func(): _select_army(-1))
		unit_panel.goto.connect(func(pid: int):
			camera.position = map.province_center(pid)
			_clamp_camera())
		unit_panel.selected_changed.connect(_select_army)
		unit_panel.multi_changed.connect(_set_selection)
	else:
		unit_panel.queue_free()
		unit_panel = null
	eu4_hud.zoom_requested.connect(camera.zoom_center)
	eu4_hud.save_requested.connect(func(): _save_game())
	eu4_hud.minimap_pressed.connect(func(f: Vector2):
		camera.position = f * Vector2(map.map_w, map.map_h)
		camera.clamp_to_map())
	eu4_hud.view_rect = func() -> Rect2:
		var vs := camera.get_viewport_rect().size
		var a := camera.screen_to_world(Vector2.ZERO)
		var b := camera.screen_to_world(vs)
		var ms := Vector2(map.map_w, map.map_h)
		return Rect2(a / ms, (b - a) / ms)
	_apply_gui_scale()


func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)

	# Barra superior
	top_bar = PanelContainer.new()
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	ui.add_child(top_bar)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 14)
	top_bar.add_child(hb)

	top_flag = TextureRect.new()
	top_flag.custom_minimum_size = Vector2(24, 24)
	top_flag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	top_flag.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hb.add_child(top_flag)
	country_label = Label.new()
	country_label.custom_minimum_size.x = 640
	hb.add_child(country_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(spacer)

	mode_button = Button.new()
	mode_button.tooltip_text = "Modo de mapa: político, terreno, cultura, religião, produtos, comércio, regiões, instituições, diplomacia (T)"
	mode_button.pressed.connect(_toggle_map_mode)
	hb.add_child(mode_button)

	date_label = Label.new()
	date_label.custom_minimum_size.x = 130
	hb.add_child(date_label)

	pause_button = Button.new()
	pause_button.text = "▶"
	pause_button.custom_minimum_size.x = 40
	pause_button.pressed.connect(clock.toggle_pause)
	hb.add_child(pause_button)

	var slower := Button.new()
	slower.text = "−"
	slower.pressed.connect(func(): clock.set_speed(clock.speed - 1))
	hb.add_child(slower)

	speed_label = Label.new()
	speed_label.custom_minimum_size.x = 70
	speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hb.add_child(speed_label)

	var faster := Button.new()
	faster.text = "+"
	faster.pressed.connect(func(): clock.set_speed(clock.speed + 1))
	hb.add_child(faster)

	# Painel lateral (informações da província)
	side_panel = PanelContainer.new()
	side_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	side_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	side_panel.offset_left = 12
	side_panel.offset_bottom = -12
	side_panel.custom_minimum_size = Vector2(300, 150)
	ui.add_child(side_panel)
	info_label = Label.new()
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size.x = 340
	info_label.text = "Clique em uma província."
	var side_vb := VBoxContainer.new()
	side_panel.add_child(side_vb)
	prov_icons = HFlowContainer.new()
	prov_icons.add_theme_constant_override("h_separation", 4)
	side_vb.add_child(prov_icons)
	side_vb.add_child(info_label)
	side_panel.hide()

	# Tela de escolha de país
	start_panel = CenterContainer.new()
	start_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.add_child(start_panel)
	var box := PanelContainer.new()
	start_panel.add_child(box)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	box.add_child(outer)
	_start_outer = outer
	var title := Label.new()
	title.text = "Imperium Mundi — escolha seu país"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(title)
	_build_eu4_box(outer)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(380, 520)
	outer.add_child(scroll)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 4)
	scroll.add_child(vb)
	# Países ordenados do maior para o menor número de províncias
	var counts := {}
	for p in map.provinces:
		if p["owner"] != "":
			counts[p["owner"]] = int(counts.get(p["owner"], 0)) + 1
	var tags: Array = map.countries.keys()
	tags.sort_custom(func(a, b): return int(counts.get(a, 0)) > int(counts.get(b, 0)))
	for tag in tags:
		var c: Dictionary = map.countries[tag]
		var b := Button.new()
		b.text = "%s  (%d prov.)" % [c["name"], int(counts.get(tag, 0))]
		b.custom_minimum_size = Vector2(340, 32)
		b.icon = map.flag_texture(tag)
		b.add_theme_constant_override("icon_max_width", 24)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(_start_game.bind(tag))
		vb.add_child(b)

	# Painel do país (dono da província selecionada ou o país do jogador)
	country_panel = CountryPanel.new()
	ui.add_child(country_panel)
	tech_window = TechWindow.new()
	tech_window.power = power
	ui.add_child(tech_window)
	country_panel.power = power
	ideas_window = IdeasWindow.new()
	ideas_window.power = power
	ui.add_child(ideas_window)
	country_panel.ideas_requested.connect(func(t: String):
		tech_window.hide()
		ideas_window.show_for(map, t))
	advisors_window = AdvisorsWindow.new()
	advisors_window.advisors = advisors
	advisors_window.economy = economy
	advisors_window.fmt = ideas_window.fmt_mods
	prestige.fmt_mods = ideas_window.fmt_mods
	stability.fmt_mods = ideas_window.fmt_mods
	legitimacy.fmt_mods = ideas_window.fmt_mods
	ui.add_child(advisors_window)
	country_panel.economy = economy
	country_panel.advisors = advisors
	country_panel.advisors_requested.connect(func(t: String):
		tech_window.hide()
		ideas_window.hide()
		advisors_window.show_for(map, t))
	var refresh_all := func(_t):
		country_panel.refresh()
		if country_view:
			country_view.refresh()
		tech_window.refresh()
		ideas_window.refresh()
		advisors_window.refresh()
		_refresh_top_bar()
	power.changed.connect(refresh_all)
	country_panel.institutions = institutions
	country_panel.diplomacy = diplomacy
	country_panel.shown.connect(func(t: String):
		if map.diplo_focus != t:
			map.diplo_focus = t
			if map.map_mode == MapView.MapMode.DIPLOMACIA:
				map.refresh_colors())
	institutions.changed.connect(func(_t):
		if map.map_mode == MapView.MapMode.INSTITUICOES:
			map.refresh_colors()
		refresh_all.call(_t))
	economy.changed.connect(refresh_all)
	succession.changed.connect(refresh_all)
	cultures.changed.connect(refresh_all)
	religion.changed.connect(refresh_all)
	advisors.changed.connect(func(t):
		if t == player_tag:
			refresh_all.call(t))
	country_panel.techs_requested.connect(func(t: String):
		if ideas_window:
			ideas_window.hide()
		tech_window.show_for(map, t))

	# Dica do mapa (criada por último para ficar por cima)
	tooltip = MapTooltip.new()
	ui.add_child(tooltip)


# ------------------------------------------------------------------ mapa do EU4 (opcional)
## Botões da tela inicial para importar o mapa e os donos de 1444 dos arquivos do EU4 do jogador.
## Altura da câmera (fração da máxima) na escolha de país: a região do marcador inteira.
const FRONTEND_HEIGHT := 0.33


## Tela de escolha de país do EU4 no lugar da lista simples (que continua em "Voltar", com a
## importação do EU4).
func _setup_frontend(g: Eu4Gui) -> void:
	frontend = Eu4Frontend.new()
	ui.add_child(frontend)
	ui.move_child(frontend, 0)
	frontend.siege = siege
	if country_view:
		frontend.gov_name = country_view._gov_name
	frontend.focus.connect(func(pid: int, zoom: bool):
		if pid < 0 or pid >= map.provinces.size():
			return
		if zoom:            # marcador: o mapa como no frontend do EU4 (a região inteira)
			camera.focus(map.province_center(pid), FRONTEND_HEIGHT)
		else:
			camera.position = map.province_center(pid)
			camera.clamp_to_map())
	if not frontend.setup(g, map, power, diplomacy):
		frontend.queue_free()
		frontend = null
		return
	frontend.play.connect(_start_game)
	frontend.back.connect(func():
		frontend.hide()
		if main_menu:
			_show_main_menu(true)
		else:
			start_panel.show())
	start_panel.hide()
	if eu4_hud:
		eu4_hud.hide()
	army_layer.hide()                  # sem exércitos na escolha de país (como no EU4)
	var again := Button.new()
	again.text = Loc.s("Voltar à escolha de país do EU4", "Back to the EU4 nation selection")
	again.pressed.connect(func():
		start_panel.hide()
		frontend.show())
	_start_outer.add_child(again)
	_start_outer.move_child(again, 1)
	# menu principal do EU4 antes da escolha de país
	main_menu = Eu4MainMenu.new()
	ui.add_child(main_menu)
	ui.move_child(main_menu, 1)
	if not main_menu.setup(g):
		main_menu.queue_free()
		main_menu = null
		return
	main_menu.map = map
	main_menu.refresh_continue()
	main_menu.continue_game.connect(func(path: String):
		_show_main_menu(false)
		_load_game(path))
	main_menu.single_player.connect(func():
		_show_main_menu(false)
		frontend.show())
	main_menu.options.connect(func():
		_show_main_menu(false)
		frontend.hide()
		start_panel.show())
	frontend.hide()
	_show_main_menu(true)
	_apply_gui_scale()


## Menu principal: o mapa no modo terreno, sem nomes, como no EU4; ao sair volta ao político.
func _show_main_menu(on: bool) -> void:
	main_menu.visible = on
	map.set_map_mode(MapView.MapMode.TERRENO if on and map.has_map_mode(MapView.MapMode.TERRENO) else MapView.MapMode.POLITICO)
	if map_names:
		map_names.visible = not on


func _build_eu4_box(parent: VBoxContainer) -> void:
	var using_eu4 := map.source.begins_with(Eu4Importer.OUT_DIR)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	parent.add_child(box)
	eu4_status = Label.new()
	eu4_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	eu4_status.custom_minimum_size.x = 380
	eu4_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	eu4_status.add_theme_font_size_override("font_size", 13)
	eu4_status.text = "Usando o mapa importado do EU4." if using_eu4 \
			else "Tem o Europa Universalis IV? Carregue o mapa dele (pasta do jogo ou .zip com map/, history/, common/)."
	box.add_child(eu4_status)
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", 6)
	box.add_child(hb)
	var b_dir := Button.new()
	b_dir.text = "Pasta do EU4..."
	b_dir.pressed.connect(_open_eu4_dialog.bind(true))
	hb.add_child(b_dir)
	var b_zip := Button.new()
	b_zip.text = "Arquivos .zip..."
	b_zip.pressed.connect(_open_eu4_dialog.bind(false))
	hb.add_child(b_zip)
	eu4_buttons = [b_dir, b_zip]
	if Eu4Importer.has_import():
		var b_def := Button.new()
		b_def.text = "Mapa padrão"
		b_def.tooltip_text = "Apaga o mapa importado do EU4 e volta ao mapa do jogo"
		b_def.pressed.connect(func():
			Eu4Importer.remove_import()
			get_tree().reload_current_scene())
		hb.add_child(b_def)
		eu4_buttons.append(b_def)


func _open_eu4_dialog(folder: bool) -> void:
	if OS.get_name() == "Android":
		# precisa de acesso aos arquivos do aparelho (o Android pergunta ao jogador)
		OS.request_permissions()
	var dlg := FileDialog.new()
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.use_native_dialog = false
	if folder:
		dlg.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		dlg.title = "Escolha a pasta do Europa Universalis IV"
	else:
		dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILES
		dlg.title = "Escolha os .zip com map/, history/ e common/ do EU4"
		dlg.filters = PackedStringArray(["*.zip ; Arquivos zip"])
	dlg.current_dir = _guess_eu4_dir(folder)
	dlg.size = Vector2i(get_viewport_rect().size * 0.8)
	dlg.dir_selected.connect(func(d: String): _import_eu4(PackedStringArray([d])))
	dlg.files_selected.connect(_import_eu4)
	dlg.visibility_changed.connect(func(): if not dlg.visible: dlg.queue_free())
	ui.add_child(dlg)
	dlg.popup_centered()


## Pasta inicial do diálogo: instalação comum do EU4 na Steam, senão Downloads.
func _guess_eu4_dir(folder: bool) -> String:
	if folder:
		var home := OS.get_environment("HOME")
		for d in ["C:/Program Files (x86)/Steam/steamapps/common/Europa Universalis IV",
				"C:/Program Files/Steam/steamapps/common/Europa Universalis IV",
				home + "/.steam/steam/steamapps/common/Europa Universalis IV",
				home + "/.local/share/Steam/steamapps/common/Europa Universalis IV",
				home + "/Library/Application Support/Steam/steamapps/common/Europa Universalis IV"]:
			if DirAccess.dir_exists_absolute(d):
				return d.get_base_dir()
	return OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)


func _import_eu4(paths: PackedStringArray) -> void:
	if import_thread != null:
		return
	importer = Eu4Importer.new()
	var found := 0
	for p in paths:
		found += importer.add_source(p)
	if found == 0:
		eu4_status.text = "Não achei arquivos do EU4 aí. Escolha a pasta do jogo (a que tem map/, history/ e common/) ou os .zip."
		importer = null
		return
	for b in eu4_buttons:
		b.disabled = true
	eu4_status.text = "Importando..."
	import_thread = Thread.new()
	import_thread.start(importer.run)


## Acompanha a importação (chamado todo quadro). Retorna true quando a cena vai ser recarregada.
func _poll_import() -> bool:
	if import_thread == null:
		return false
	if not importer.done:
		eu4_status.text = importer.get_status()
		return false
	import_thread.wait_to_finish()
	import_thread = null
	if importer.error != "":
		eu4_status.text = importer.error
		for b in eu4_buttons:
			b.disabled = false
		return false
	get_tree().reload_current_scene()      # recarrega com o mapa novo
	return true


func _start_game(tag: String, fresh := true) -> void:
	player_tag = tag
	power.player = tag
	tech_window.player = tag
	ideas_window.player = tag
	advisors_window.player = tag
	if country_view:
		country_view.player = tag
	if unit_panel:
		unit_panel.player = tag
	start_panel.hide()
	if frontend:
		frontend.hide()
	if main_menu and main_menu.visible:
		_show_main_menu(false)          # mapa político e nomes de volta
	if eu4_hud:
		eu4_hud.show()
	army_layer.show()
	if discovery.available():
		discovery.start()
	rivals.start()                      # a IA escolhe os rivais (o jogador na aba Diplomacia)
	great_powers.refresh()              # grandes potências de 1444
	events.player = tag
	events.load_events()
	navy.start()                        # frotas de 1444
	if fresh:
		papacy.start()                  # 1444: controlador e os primeiros cardeais
	if fresh:                           # on_startup do common/on_actions: todos os países, só na partida nova
		for t in map.countries.keys():
			events.on_action("on_startup", t)
	var cap: int = int(map.countries[tag]["capital"])
	camera.focus(map.province_center(cap), float(Eu4Data.define("NGui", "PROVINCE_FOCUS_ZOOM_HEIGHT", 0.25)))
	map.select(cap)
	_show_province(cap)
	if country_view == null:
		country_panel.show_country(map, tag)
	if fresh:
		mind.refresh_lucky()
		power.invalidate_all()          # as vantagens da IA dependem de quem é o jogador
		manpower.fill()
		events.warm_up()
	watch_panel.player = tag
	watch_panel.visible = not country_panel.visible
	watch_panel.queue_refresh()
	_refresh_top_bar()


## Salva a partida (`SaveGame`) com o nome <TAG>_<data>; aviso com o resultado.
func _save_game() -> String:
	if player_tag == "":
		return ""
	clock.flush()                       # termina o trabalho do dia/mês que ainda está na fila
	var path := SaveGame.path_for(player_tag, clock.year, clock.month, clock.day)
	var err := SaveGame.save(self, path)
	if err != "":
		_toast(Loc.t("SAVEGAME_ERROR_WRITING", "Erro ao salvar") + ": " + err)
		return ""
	_toast(Loc.t("SAVE", "Salvar") + ": " + path.get_file().get_basename())
	return path


## Carrega um jogo salvo: começa a partida com o país dele (liga tudo) e escreve o estado salvo.
func _load_game(path: String) -> bool:
	var data := SaveGame.read(path)
	var tag := str(data.get("player", ""))
	if data.is_empty() or not map.countries.has(tag) and not data.get("map", {}).get("countries", {}).has(tag):
		_toast(Loc.t("SAVEGAME_ERROR_LOADING_CORRUPT", "Não foi possível carregar o jogo salvo"))
		return false
	if player_tag == "":
		_start_game(tag, false)
	clock.drop_jobs()
	SaveGame.apply(self, data)
	player_tag = tag
	events.player = tag
	selected_army = -1
	power.invalidate_all()
	economy._recount()
	trade.recompute()
	if discovery.available():
		discovery.refresh()
	army.moved.emit()
	var cap: int = int(map.countries[tag]["capital"])
	camera.focus(map.province_center(cap), float(Eu4Data.define("NGui", "PROVINCE_FOCUS_ZOOM_HEIGHT", 0.25)))
	map.select(cap)
	_show_province(cap)
	_refresh_top_bar()
	return true


func _refresh_top_bar() -> void:
	top_flag.texture = map.flag_texture(player_tag) if player_tag != "" else null
	if player_tag != "":
		var mine := map.provinces_of(player_tag)
		var dev := 0
		for p in mine:
			dev += int(p["development"])
		country_label.text = "%s — %d prov., desenv. %d   %s ducados (%s)   ADM %d · DIP %d · MIL %d" % [
				map.countries[player_tag]["name"], mine.size(), dev, AdvisorsWindow._n(economy.money(player_tag)),
				AdvisorsWindow._n(economy.balance(player_tag), true), power.points(player_tag, "adm"),
				power.points(player_tag, "dip"), power.points(player_tag, "mil")]
	else:
		country_label.text = ""
	date_label.text = clock.date_text()
	pause_button.text = "▶" if clock.paused else "⏸"
	speed_label.text = "Vel. %d/5" % clock.speed
	mode_button.text = Loc.s("Mapa: %s", "Map: %s") % MapView.map_mode_name(map.map_mode)
	if eu4_hud:
		eu4_hud.player = player_tag
		eu4_hud.refresh()


## Alterna político -> terreno -> cultura -> religião -> produtos -> comércio -> regiões -> político (pula os modos sem dados no mapa).
func _toggle_map_mode() -> void:
	var mode := map.map_mode
	for i in MapView.MAP_MODE_NAMES.size():
		mode = ((mode + 1) % MapView.MAP_MODE_NAMES.size()) as MapView.MapMode
		if map.has_map_mode(mode):
			break
	map.set_map_mode(mode)
	_refresh_top_bar()
	if map.selected_id >= 0:
		_show_province(map.selected_id)


## Tela do país: a do EU4 (fecha a da província, que fica no mesmo lugar) ou o painel de texto.
func _show_country(tag: String) -> void:
	if country_view:
		if province_view:
			province_view.hide()
		if macro_builder:
			macro_builder.hide()        # as telas do EU4 ficam no mesmo lugar
		country_panel.hide()
		country_view.show_country(tag)
	else:
		country_panel.show_country(map, tag)


func _show_province(pid: int) -> void:
	if province_view and (pid < 0 or not map.provinces[pid]["sea"]):
		side_panel.hide()
		if pid >= 0 and country_view:
			country_view.hide()         # as duas telas ficam no mesmo lugar
		if pid >= 0 and macro_builder:
			macro_builder.hide()
		province_view.show_province(pid)
		return
	if province_view:
		province_view.hide()
	if pid < 0:
		side_panel.hide()
		return
	var p: Dictionary = map.provinces[pid]
	_province_icons(p)
	var txt := "%s\n" % p["name"]
	if p["sea"]:
		txt += "Águas navegáveis"
	else:
		var owner_name := "Sem dono"
		if p["owner"] != "":
			owner_name = "%s (%s)" % [map.countries[p["owner"]]["name"], p["owner"]]
		txt += "Dono: %s\nTerreno: %s%s\nDesenvolvimento: %d" % [owner_name, p["terrain"], _terrain_info(p["terrain"]),
				p["development"]]
		if p.has("base_tax"):
			txt += "\n   imposto %d · produção %d · efetivo %d" % [p["base_tax"], p["base_production"], p["base_manpower"]]
		var gid: String = p.get("trade_goods", "")
		if map.trade_goods.has(gid):
			txt += "\nProduto: %s (preço %s)" % [map.trade_goods[gid]["name"], _num(map.trade_goods[gid]["price"])]
		var nid: String = p.get("trade_node", "")
		if map.trade_nodes.has(nid):
			txt += "\nNó de comércio: %s" % map.trade_nodes[nid]["name"]
		if int(p.get("center_of_trade", 0)) > 0:
			txt += "\nCentro de comércio nível %d" % int(p["center_of_trade"])
		for bid in p.get("buildings", []):
			if map.buildings.has(bid):
				var eff := map.building_effects(bid)
				txt += "\nConstrução: %s" % map.buildings[bid]["name"] + (" (%s)" % eff if eff != "" else "")
		var cid: String = p.get("culture", "")
		if map.cultures.has(cid):
			var grp: String = map.cultures[cid]["group"]
			txt += "\nCultura: %s" % map.cultures[cid]["name"] + (" (%s)" % grp if grp != "" else "")
		var rid: String = p.get("religion", "")
		if map.religions.has(rid):
			var rgrp: String = map.religions[rid]["group"]
			txt += "\nReligião: %s" % map.religions[rid]["name"] + (" (%s)" % rgrp if rgrp != "" else "")
		if p.get("coastal", false):
			txt += "\nCosteira"
		if p.get("hre", false):
			txt += "\nSacro Império Romano"
		for b in diplomacy.battles_at(pid):
			var att: Dictionary = b.get("attacker", {})
			var de: Dictionary = b.get("defender", {})
			var winner: Dictionary = att if b.get("attacker_won", false) else de
			txt += "\nBatalha de %s (%s): %s × %s, vitória de %s" % [b.get("name", "?"), CountryPanel._fmt_date(b["date"]),
					_cname(att.get("country", "")), _cname(de.get("country", "")), _cname(winner.get("country", ""))]
	if institutions.enabled() and not p["sea"]:
		var have := []
		for inst in institutions.list:
			var pr := institutions.province_progress(inst["id"], pid)
			if pr >= 100.0:
				have.append(inst["name"])
			elif pr > 0.0:
				have.append("%s %d%%" % [inst["name"], roundi(pr)])
		if not have.is_empty():
			txt += "\nInstituições: " + ", ".join(have)
	txt += _geography_info(p)
	info_label.text = txt
	side_panel.show()
	_fit_side_panel.call_deferred()


## Fileira de ícones: produto, religião, construções e instituições presentes (com dica).
func _province_icons(p: Dictionary) -> void:
	for c in prov_icons.get_children():
		prov_icons.remove_child(c)
		c.queue_free()
	if p["sea"]:
		prov_icons.hide()
		return
	var items := []
	var gid: String = p.get("trade_goods", "")
	if map.trade_goods.has(gid):
		items.append(["good:" + gid, "Produto: " + map.trade_goods[gid]["name"]])
	var rid: String = p.get("religion", "")
	if map.religions.has(rid):
		items.append(["religion:" + rid, "Religião: " + map.religions[rid]["name"]])
	for bid in p.get("buildings", []):
		if map.buildings.has(bid):
			items.append(["building:" + bid, map.buildings[bid]["name"]])
	if institutions.enabled():
		for inst in institutions.list:
			var pr := institutions.province_progress(inst["id"], int(p["id"]))
			if pr > 0.0:
				items.append(["inst:" + inst["id"], "%s %d%%" % [inst["name"], roundi(pr)]])
	for it in items:
		var tex := map.icon_texture(it[0])
		if tex:
			prov_icons.add_child(MapView.icon_rect(tex, 32, it[1]))
	prov_icons.visible = prov_icons.get_child_count() > 0


## Ajusta o painel ao texto, mantendo-o colado no canto inferior esquerdo.
func _fit_side_panel() -> void:
	side_panel.reset_size()
	side_panel.position.y = get_viewport_rect().size.y - side_panel.size.y - 12


func _cname(t: String) -> String:
	return map.countries[t]["name"] if map.countries.has(t) else t


## " (movimento ×1,25, defesa +1)" a partir de map.terrains (só no mapa do EU4).
func _terrain_info(label: String) -> String:
	if not map.terrains.has(label):
		return ""
	var t: Dictionary = map.terrains[label]
	var parts := []
	if t.has("movement_cost"):
		parts.append(Loc.s("movimento ×", "movement ×") + _num(t["movement_cost"]))
	if float(t.get("defence", 0)) != 0.0:
		parts.append(Loc.s("defesa %+d", "defence %+d") % int(t["defence"]))
	if t.has("supply_limit"):
		parts.append(Loc.s("suprimento ", "supply ") + _num(t["supply_limit"]))
	return " (%s)" % ", ".join(parts) if not parts.is_empty() else ""


## Linhas de área / região / super-região / continente (mapa do EU4).
func _geography_info(p: Dictionary) -> String:
	var txt := ""
	var aid: String = p.get("area", "")
	if map.areas.has(aid):
		txt += "\nÁrea: " + map.areas[aid]["name"]
	var rid: String = p.get("region", "")
	if map.regions.has(rid):
		txt += "\nRegião: " + map.regions[rid]["name"]
		var sid: String = p.get("superregion", "")
		if map.superregions.has(sid):
			txt += " (%s)" % map.superregions[sid]["name"]
	var cid: String = p.get("continent", "")
	if map.continents.has(cid):
		txt += "\nContinente: " + map.continents[cid]["name"]
	return txt


## Número com vírgula decimal (2.5 -> "2,5"; 3.0 -> "3").
static func _num(x: float) -> String:
	var t := str(snappedf(x, 0.01))
	if t.ends_with(".0"):
		t = t.left(-2)
	return t.replace(".", Loc.dec)


func _on_month_passed() -> void:
	# Gancho para a economia, eventos mensais, IA etc.
	pass


# ------------------------------------------------------------------ loop e entrada
func _process(delta: float) -> void:
	if not _loaded:
		return
	if _poll_import():
		return          # a cena está sendo recarregada com o mapa novo
	clock.process(delta)
	_update_tooltip()
	_update_cursor()

	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		dir.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		dir.y += 1
	dir += _edge_scroll()
	if dir != Vector2.ZERO:
		camera.position += dir.normalized() * CAM_SPEED * delta / camera.zoom.x
		_clamp_camera()


## Ponteiro encostado na borda da tela move o mapa, como no EU4 (só com mouse, janela em foco e o
## ponteiro dentro dela; não no celular). APROXIMAÇÃO: a faixa (`EDGE_SCROLL` px) e a velocidade (a do
## teclado) são do motor, não estão nos arquivos.
func _edge_scroll() -> Vector2:
	if OS.has_feature("mobile") or not get_window().has_focus():
		return Vector2.ZERO
	var vp := get_viewport()
	var m := vp.get_mouse_position()
	var sz := vp.get_visible_rect().size
	if m.x < 0.0 or m.y < 0.0 or m.x > sz.x or m.y > sz.y:
		return Vector2.ZERO
	var d := Vector2.ZERO
	if m.x <= EDGE_SCROLL:
		d.x -= 1
	elif m.x >= sz.x - 1.0 - EDGE_SCROLL:
		d.x += 1
	if m.y <= EDGE_SCROLL:
		d.y -= 1
	elif m.y >= sz.y - 1.0 - EDGE_SCROLL:
		d.y += 1
	return d


func _update_tooltip() -> void:
	var m := get_viewport().get_mouse_position()
	var over_ui := start_panel.visible or get_viewport().gui_get_hovered_control() != null \
			or (top_bar.visible and top_bar.get_global_rect().has_point(m)) \
			or (side_panel.visible and side_panel.get_global_rect().has_point(m)) \
			or (country_panel.visible and country_panel.get_global_rect().has_point(m)) \
			or (tech_window.visible and tech_window.get_global_rect().has_point(m)) \
			or (ideas_window.visible and ideas_window.get_global_rect().has_point(m)) \
			or (advisors_window.visible and advisors_window.get_global_rect().has_point(m))
	_over_ui = over_ui
	tooltip.update_for(map, -1 if over_ui else map.province_at_mouse(), m)


var _over_ui := false
var _ui_press := {}                    # botões do mouse apertados sobre uma tela (a soltura é ignorada)
var _cursor_key := []                  # [exército, província, passo do caminho] do último cálculo
var _cursor_name := "normal"


## Cursor do EU4 conforme o que está sob o mouse (ver Eu4Cursors): com um exército do jogador
## selecionado, marchar (friendly_move), entrar em terra inimiga (move_to_enemy_province), atacar
## um exército inimigo (attack_move) ou sem caminho (cant_move); fora do mapa, "selected".
func _update_cursor() -> void:
	if import_thread != null:
		cursors.use("busy")
		return
	if claim_pick != "":
		var cp := -1 if _over_ui else map.province_at_mouse()
		cursors.use("select_hint" if cp >= 0 and not map.hidden(cp)
				and espionage.why_not_fabricate_at(player_tag, cp) == "" else "normal")
		return
	if macro_builder and macro_builder.building_mode():
		var bp := -1 if _over_ui else map.province_at_mouse()
		if bp < 0 or map.provinces[bp]["sea"] or map.hidden(bp):
			cursors.use("normal")
		else:
			cursors.use(macro_builder.cursor_at(bp))
		return
	if not _my_army_selected():
		cursors.use("normal")
		return
	var pid := -1 if _over_ui else map.province_at_mouse()
	if pid < 0 or map.provinces[pid]["sea"] or map.hidden(pid):
		cursors.use("selected")
		return
	var a: Dictionary = army.armies[selected_army]
	var key := [selected_army, pid, int(a["loc"]), army.armies.size()]
	if key != _cursor_key:
		_cursor_key = key
		if pid == int(a["loc"]):
			_cursor_name = "selected"
		elif army.find_path(player_tag, int(a["loc"]), pid, int(a.get("prev", -1)), true, selected_army).is_empty():
			_cursor_name = "cant_move"
		else:
			_cursor_name = "friendly_move"
			for b in army.armies_at(pid):
				if war.hostile(player_tag, b["tag"]) and (not discovery.enabled or discovery.visible_to_player(pid)):
					_cursor_name = "attack_move"
			if _cursor_name == "friendly_move" and war.hostile(player_tag, war.controller_of(pid)):
				_cursor_name = "move_to_enemy_province"
	cursors.use(_cursor_name)


func _clamp_camera() -> void:
	camera.clamp_to_map()


## Clique (sem arrastar) no mapa: na escolha de país escolhe o dono; no jogo seleciona a província.
func _click_province() -> void:
	if player_tag == "" and frontend and frontend.visible:
		var fp := map.province_at_mouse()
		if fp >= 0 and map.provinces[fp]["owner"] != "":
			frontend.select(map.provinces[fp]["owner"], false)
	if player_tag == "":
		return
	var pid := map.province_at_mouse()
	if map.hidden(pid):
		pid = -1                   # Terra Incógnita não se seleciona
	map.select(pid)
	_show_province(pid)
	var owner: String = map.provinces[pid]["owner"] if pid >= 0 else ""
	if country_view:
		country_view.hide()        # a tela do país e a da província ficam no mesmo lugar
		country_panel.hide()
	else:
		country_panel.show_country(map, owner if owner != "" else player_tag)


## Seleciona o exército `id` (−1 tira a seleção): marcador em destaque e o painel do EU4 no lugar
## das telas da província/país.
func _select_army(id: int) -> void:
	selected_army = id if army.armies.has(id) else -1
	selected_armies = [selected_army] if selected_army >= 0 else []
	army_layer.selected = selected_army
	army_layer.selected_set = {}
	army_layer.queue_redraw()
	if selected_army >= 0:
		for c in [province_view, country_view, macro_builder]:
			if c:
				c.hide()
		if unit_panel:
			unit_panel.show_army(selected_army)
	elif unit_panel and unit_panel.visible:
		unit_panel.hide()


## Vários exércitos (seleção por área): o painel do EU4 com um cartão por exército.
func _select_armies(list: Array) -> void:
	if list.size() <= 1:
		_select_army(int(list[0]) if not list.is_empty() else -1)
		return
	_set_selection(list)
	for c in [province_view, country_view, macro_builder]:
		if c:
			c.hide()
	if unit_panel:
		unit_panel.show_armies(selected_armies)


## Só a marcação no mapa (o painel já mostra a seleção).
func _set_selection(list: Array) -> void:
	selected_armies = list.filter(func(x): return army.armies.has(int(x)))
	selected_army = int(selected_armies[0]) if not selected_armies.is_empty() else -1
	army_layer.selected = selected_army
	army_layer.selected_set = {}
	if selected_armies.size() > 1:
		for x in selected_armies:
			army_layer.selected_set[int(x)] = true
	army_layer.queue_redraw()


## Seleção por área: os exércitos do jogador com o marcador dentro do retângulo da tela `r`.
func _select_box(r: Rect2) -> void:
	var inv := army_layer.get_global_transform_with_canvas().affine_inverse()
	var a: Vector2 = inv * r.position
	var b: Vector2 = inv * r.end
	var area := Rect2(a, Vector2.ZERO).expand(b)
	var list := []
	for id in army_layer.armies_in(area):
		if army.armies.has(id) and army.armies[id]["tag"] == player_tag:
			list.append(id)
	list.sort()
	_select_fleet(-1)
	_select_armies(list)


func _show_box(r: Rect2) -> void:
	if _box == null:
		_box = ReferenceRect.new()
		_box.editor_only = false
		_box.border_color = Color.WHITE
		_box.border_width = 1.0
		_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ui.add_child(_box)
	_box.position = r.position
	_box.size = r.size
	_box.visible = r.size != Vector2.ZERO


## Frota selecionada (sem painel próprio ainda: o aviso mostra nome, navios e destino).
func _select_fleet(id: int) -> void:
	selected_fleet = id if navy.fleets.has(id) else -1
	navy_layer.selected = selected_fleet
	navy_layer.queue_redraw()
	if selected_fleet >= 0:
		_select_army(-1)
		var f: Dictionary = navy.fleets[selected_fleet]
		var parts := []
		for t in Navy.TYPES:
			var n := 0
			for sh in f["ships"]:
				if sh["type"] == t:
					n += 1
			if n > 0:
				parts.append("%d %s" % [n, Loc.t(t.to_upper(), t)])
		var ex := leaders.of_fleet(selected_fleet)
		_toast("%s (%s): %s%s" % [f["name"], map.country_name(f["tag"]), ", ".join(parts),
				(" — " + Loc.t("EXPLORER", "Explorador") + " " + str(ex["name"])) if not ex.is_empty() else ""])


func _my_fleet_selected() -> bool:
	return selected_fleet >= 0 and navy.fleets.has(selected_fleet) and navy.fleets[selected_fleet]["tag"] == player_tag


func _order_fleet_move() -> void:
	var pid := map.province_at_mouse()
	if pid < 0:
		return
	var f: Dictionary = navy.fleets[selected_fleet]
	if not map.provinces[pid]["sea"] and not navy.cargo(f).is_empty() and f["path"].is_empty():
		var why := navy.why_not_disembark(selected_fleet, pid)
		if why == "":
			navy.disembark(selected_fleet, pid)
			_toast(Loc.s("Exército desembarcado em %s", "Army landed in %s") % map.provinces[pid]["name"])
			return
	if not navy.move(selected_fleet, pid):
		_toast(Loc.s("A frota não chega a %s (só pelo mar conhecido e portos seus, de aliados e súditos)",
				"The fleet cannot reach %s (only known seas and your, allied and subject ports)") % map.provinces[pid]["name"])


func _my_army_selected() -> bool:
	return selected_army >= 0 and army.armies.has(selected_army) and army.armies[selected_army]["tag"] == player_tag


## Os exércitos selecionados que são do jogador.
func _my_selected() -> Array:
	var out := []
	for x in (selected_armies if selected_armies.size() > 1 else [selected_army]):
		if army.armies.has(int(x)) and army.armies[int(x)]["tag"] == player_tag:
			out.append(int(x))
	return out


## Ordem de marcha do exército selecionado para a província sob o mouse.
func _order_move() -> void:
	var pid := map.province_at_mouse()
	if pid < 0 or map.provinces[pid]["sea"]:
		return
	var mine := _my_selected()
	if mine.size() > 1:                 # vários: cada um marcha; aviso só se nenhum anda
		var ok := 0
		for x in mine:
			if not army.low_morale(army.armies[x]) and army.move(x, pid):
				ok += 1
		if ok == 0:
			_toast(Loc.s("Nenhum dos exércitos chega a %s", "None of the armies can reach %s") % map.provinces[pid]["name"])
		if unit_panel:
			unit_panel.refresh()
		return
	if army.low_morale(army.armies[selected_army]):
		_toast(Loc.s("Moral baixa: o exército só anda depois de se recuperar até 0,50",
				"Low morale: the army cannot move until it recovers to 0.50"))
	elif not army.move(selected_army, pid):
		_toast(Loc.s("Não há caminho até %s (só por terras próprias, sem dono, de aliados e súditos)",
				"No path to %s (only through your own, unowned, allied and subject lands)") % map.provinces[pid]["name"])
	if unit_panel:
		unit_panel.refresh()


var _toast_label: Label


## Aviso das batalhas em que o jogador ou um aliado dele lutou.
func _on_battle_ended(info: Dictionary) -> void:
	if player_tag == "" or not (player_tag in info["tags"] or info["winner"] in diplomacy.allies(player_tag) \
			or info["loser"] in diplomacy.allies(player_tag)):
		return
	var won: bool = info["winner"] == player_tag or (info["loser"] != player_tag and war.hostile(player_tag, info["loser"]))
	var ours := 0 if (info["tags"][0] == player_tag or not war.hostile(player_tag, info["tags"][0])) else 1
	_toast(Loc.s("%s em %s (%d dias): perdemos %d, o inimigo %d%s", "%s at %s (%d days): we lost %d, the enemy %d%s") % [
			Loc.s("Vitória", "Victory") if won else Loc.s("Derrota", "Defeat"), info["name"], int(info["days"]),
			roundi(info["losses"][ours]), roundi(info["losses"][1 - ours]),
			Loc.s(" — exército aniquilado", " — army annihilated") if info["overrun"] else ""])
	_refresh_unit_panel()


## "Fabricar reivindicação" da aba Diplomacia: como no EU4, o jogador escolhe a província no mapa
## (cursor select_hint onde dá) e confirma. APROXIMAÇÃO: o EU4 também destaca as províncias possíveis.
## Bordas de guerra do mapa (BorderLayer.set_war): inimigos do jogador e as províncias dos objetivos das guerras dele.
func _update_war_borders() -> void:
	if map.borders == null or player_tag == "":
		return
	var tags := {}
	var pids := []
	for w in war.wars.values():
		var ours: bool = player_tag in w["attackers"] or player_tag in w["defenders"]
		if not ours:
			continue
		for t in (w["defenders"] if player_tag in w["attackers"] else w["attackers"]):
			tags[t] = true
		if int(w.get("goal_pid", -1)) >= 0:
			pids.append(int(w["goal_pid"]))
	map.borders.set_war(tags, pids)


func _interest_pick() -> bool:
	return country_view != null and country_view.diplomacy_tab != null and country_view.diplomacy_tab.picking_interests()


func _start_claim_pick(tag: String) -> void:
	claim_pick = tag
	for c in [country_view, province_view, macro_builder]:
		if c:
			c.hide()
	_select_army(-1)
	_toast(Loc.t("FABRICATECLAIMDESC", "Fabrique uma reivindicação numa província vizinha."))


func _pick_claim(pid: int) -> void:
	if pid < 0 or map.hidden(pid):
		return
	var why := espionage.why_not_fabricate_at(player_tag, pid)
	if why != "":
		_toast(why)
		return
	var dlg := ConfirmationDialog.new()
	dlg.title = Loc.t("CONFIRMFABRICATECLAIM", "Fabricar reivindicação")
	dlg.dialog_text = espionage.fabricate_text(player_tag, pid)
	dlg.confirmed.connect(func():
		if espionage.fabricate(player_tag, pid):
			claim_pick = ""
			_toast(Loc.clean(Loc.f("FABRICATECLAIMSME_LOG", {"TARGET": str(map.provinces[pid]["name"])},
					"Fabricamos uma reivindicação em $TARGET$.")))
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	ui.add_child(dlg)
	var th := Eu4Theme.build(map.ui_dir) if map.ui_dir != "" else null
	if th:
		dlg.theme = th
	dlg.popup_centered()


## Proposta de paz da IA (ela está ganhando): pergunta ao jogador.
func _on_peace_offered(deal: Dictionary) -> void:
	var dlg := ConfirmationDialog.new()
	var who: String = map.countries.get(deal["receiver"], {}).get("name", deal["receiver"])
	dlg.title = Loc.s("Proposta de paz", "Peace offer")
	dlg.dialog_text = Loc.s("%s propõe paz e exige: %s\n(custo %d%% do placar da guerra)\nAceitar?",
			"%s offers peace and demands: %s\n(cost %d%% of the war score)\nAccept?") % [who, peace.describe(deal),
			roundi(peace.cost(deal))]
	dlg.ok_button_text = Loc.s("Aceitar", "Accept")
	dlg.cancel_button_text = Loc.s("Recusar", "Refuse")
	dlg.confirmed.connect(func():
		peace.sign(deal)
		_toast(Loc.s("Paz assinada com %s", "Peace signed with %s") % who)
		dlg.queue_free())
	dlg.canceled.connect(dlg.queue_free)
	ui.add_child(dlg)
	var th := Eu4Theme.build(map.ui_dir) if map.ui_dir != "" else null
	if th:
		dlg.theme = th
	dlg.popup_centered()
	clock.paused = true


## Pergunta ao jogador com Sim/Não; pausa o jogo.
func _on_ask(title: String, text: String, yes: Callable, no: Callable = Callable()) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = title
	dlg.dialog_text = text
	dlg.ok_button_text = Loc.s("Sim", "Yes")
	dlg.cancel_button_text = Loc.s("Não", "No")
	dlg.confirmed.connect(func():
		yes.call()
		dlg.queue_free())
	dlg.canceled.connect(func():
		if no.is_valid():
			no.call()
		dlg.queue_free())
	ui.add_child(dlg)
	dlg.popup_centered()
	clock.paused = true


func _on_captured(pid: int, by: String, from: String) -> void:
	if player_tag == "" or not (by == player_tag or from == player_tag or map.provinces[pid]["owner"] == player_tag):
		return
	_toast(Loc.s("%s caiu para %s", "%s fell to %s") % [map.provinces[pid]["name"], map.country_name(by)])
	_refresh_unit_panel()


func _refresh_unit_panel() -> void:
	if unit_panel and unit_panel.visible:
		unit_panel.refresh()


## Aviso curto no meio da tela (some depois de 3 s).
func _toast(text: String) -> void:
	if _toast_label == null:
		_toast_label = Label.new()
		_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_toast_label.add_theme_font_size_override("font_size", 20)
		_toast_label.add_theme_color_override("font_outline_color", Color.BLACK)
		_toast_label.add_theme_constant_override("outline_size", 6)
		_toast_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ui.add_child(_toast_label)
	var vp := get_viewport().get_visible_rect().size
	_toast_label.position = Vector2(vp.x * 0.25, vp.y * 0.2)
	_toast_label.size = Vector2(vp.x * 0.5, 60)
	_toast_label.custom_minimum_size = Vector2(vp.x * 0.5, 0)
	text = Loc.clean(text)              # sem os códigos de cor do EU4 (§R…§!)
	_toast_label.text = text
	_toast_label.show()
	get_tree().create_timer(3.0).timeout.connect(func():
		if _toast_label.text == text:
			_toast_label.hide())


func _input(event: InputEvent) -> void:
	# tela cheia é o padrão (project.godot); F11 ou Alt+Enter alternam com a janela
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.keycode == KEY_F11 or (event.keycode == KEY_ENTER and event.alt_pressed)):
		var full := DisplayServer.window_get_mode() in [DisplayServer.WINDOW_MODE_FULLSCREEN,
				DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not _loaded:
		return
	# clique sobre uma tela (fundo, lista...) não chega ao mapa: os controles com MOUSE_FILTER_PASS
	# deixam o evento não tratado passar até aqui; a soltura do mesmo clique também fica de fora
	if event is InputEventMouseButton:
		if event.pressed and get_viewport().gui_get_hovered_control() != null:
			_ui_press[event.button_index] = true
			return
		if not event.pressed and _ui_press.has(event.button_index):
			_ui_press.erase(event.button_index)
			return
	# feedback diplomático aberto no próprio país: um toque numa província marca/desmarca o interesse vital
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and _interest_pick():
		if event.pressed:
			_press_pos = event.position
			_dragged = false
		elif not _dragged:
			var ip := map.province_at_mouse()
			if ip >= 0 and not map.hidden(ip):
				var why := interests.why_not_toggle(player_tag, ip)
				if why != "":
					_toast(why)
				else:
					interests.toggle(player_tag, ip)
					map.refresh_colors()
					country_view.refresh()
		return
	# "Fabricar reivindicação": um toque numa província a escolhe; o botão direito cancela
	if event is InputEventMouseButton and claim_pick != "" and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if event.pressed:
			_press_pos = event.position
			_press_army = false
			_dragged = false
		elif not _dragged:
			if event.button_index == MOUSE_BUTTON_RIGHT:
				claim_pick = ""
			else:
				_pick_claim(map.province_at_mouse())
		return
	# tela "construir" com uma construção escolhida: um toque numa província constrói ali
	if event is InputEventMouseButton and player_tag != "" and event.button_index == MOUSE_BUTTON_LEFT \
			and macro_builder and macro_builder.building_mode():
		if event.pressed:
			_press_pos = event.position
			_press_army = false
			_dragged = false
		elif not _dragged:
			var bp := map.province_at_mouse()
			if bp >= 0 and not map.hidden(bp):
				var why := macro_builder.build_at(bp)
				if why != "":
					_toast(why)
		return
	# botão esquerdo/direito (e o toque, que o Godot emula como botão esquerdo): arrastar move o
	# mapa; soltar sem ter arrastado é um clique. Tocar no marcador seleciona o exército; com um
	# exército seu selecionado, um clique numa província manda marchar (botão direito também).
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		if not event.pressed and _boxing and event.button_index == MOUSE_BUTTON_LEFT:
			_boxing = false
			_show_box(Rect2())
			if _dragged:
				_select_box(Rect2(_press_pos, Vector2.ZERO).expand(event.position))
				return
		if event.pressed:
			_press_pos = event.position
			_press_army = false
			_dragged = false
			_boxing = false
			if event.button_index == MOUSE_BUTTON_LEFT and player_tag != "":
				var fh := navy_layer.fleet_at(map.wrap_point(navy_layer.get_local_mouse_position())) if navy_layer else -1
				var hit := army_layer.army_at(map.wrap_point(army_layer.get_local_mouse_position()))
				if fh >= 0 and hit < 0 and _my_army_selected() and navy.fleets[fh]["tag"] == player_tag:
					_press_army = true
					var why := navy.why_not_embark(fh, selected_army)
					if why == "":
						navy.embark(fh, selected_army)
						_select_army(-1)
						_toast(Loc.s("Exército embarcado", "Army embarked"))
					else:
						_toast(why)
				elif fh >= 0 and hit < 0:
					_press_army = true
					_select_fleet(-1 if fh == selected_fleet else fh)
				elif hit >= 0:
					_press_army = true
					_select_fleet(-1)
					var grp: Array = army_layer.group_of(hit)
					if grp.size() > 1:     # marcador de vários exércitos: seleciona todos
						_select_armies(grp)
					else:
						_select_army(-1 if hit == selected_army and selected_armies.size() <= 1 else hit)
				elif event.device != InputEvent.DEVICE_ID_EMULATION and not OS.has_feature("mobile"):
					_boxing = true         # mouse: arrastar com o botão esquerdo seleciona por área (o mapa não anda com o mouse)
		elif not _dragged and not _press_army:
			if player_tag != "" and _my_fleet_selected():
				_order_fleet_move()
			elif player_tag != "" and _my_army_selected():
				_order_move()
			elif event.button_index == MOUSE_BUTTON_LEFT:
				_click_province()
		return
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				camera.zoom_by(MapCamera.wheel_factor(event.factor), event.position)
			MOUSE_BUTTON_WHEEL_DOWN:
				camera.zoom_by(1.0 / MapCamera.wheel_factor(event.factor), event.position)
	elif event is InputEventScreenDrag and event.index == 0:
		# celular: arrastar com um dedo move o mapa
		camera.position -= event.relative / camera.zoom
		_clamp_camera()
	elif event is InputEventMagnifyGesture:
		# celular: pinçar com dois dedos dá zoom
		camera.zoom_by(event.factor, event.position, false)
	elif event is InputEventPanGesture and not OS.has_feature("mobile"):
		# touchpad (macOS/Linux): dois dedos movem o mapa
		camera.position += event.delta * PAN_GESTURE_SPEED / camera.zoom
		_clamp_camera()
	elif event is InputEventMouseMotion:
		if _boxing and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			if not _dragged and event.position.distance_to(_press_pos) >= DRAG_THRESHOLD:
				_dragged = true
			if _dragged:
				_show_box(Rect2(_press_pos, Vector2.ZERO).expand(event.position))
		elif event.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT) and not _press_army:
			var rel: Vector2 = event.relative
			if not _dragged:
				if event.position.distance_to(_press_pos) < DRAG_THRESHOLD:
					return
				_dragged = true
				rel = event.position - _press_pos       # o ponto agarrado fica sob o ponteiro
			# o toque já move o mapa pelo InputEventScreenDrag; o mouse emulado dele só conta o arrasto.
			# No PC o mouse não arrasta o mapa (como no EU4): só a borda da tela, WASD/setas e o minimapa.
			if event.device != InputEvent.DEVICE_ID_EMULATION and OS.has_feature("mobile"):
				camera.position -= rel / camera.zoom
				_clamp_camera()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_T:
				_toggle_map_mode()
			KEY_ESCAPE:
				claim_pick = ""
				_select_army(-1)
			KEY_SPACE:
				if player_tag != "":
					clock.toggle_pause()
			KEY_EQUAL, KEY_KP_ADD:
				clock.set_speed(clock.speed + 1)
			KEY_MINUS, KEY_KP_SUBTRACT:
				clock.set_speed(clock.speed - 1)
