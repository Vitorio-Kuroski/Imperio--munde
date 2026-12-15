class_name Interests
extends RefCounted
## Províncias de interesse e atitude escolhida pelo jogador (wiki Diplomatic feedback#Provinces of interest e
## #Managing attitude, Relations#Manually setting attitude).
##  - Interesse vital (`vital[tag]` = {pid: true}): o jogador marca clicando no mapa com o painel de feedback da aba
##    Diplomacia aberto no próprio país (VITAL_PROVINCES_DESC), não durante a guerra. A IA escolhe uma vez por ano
##    pela personalidade (APROXIMAÇÃO das regras do motor: militaristas e equilibrados marcam as províncias vizinhas
##    de vizinhos com menos regimentos, além dos núcleos/reivindicações vizinhos; administradores, diplomatas e
##    colonialistas só os núcleos/reivindicações vizinhos). Utilidade estratégica: núcleos e reivindicações que não são
##    vitais (DIPLO_PROVINCE_NO_STRATEGIC_INTEREST). Mesma província vital nos dois: −10 por província na aceitação
##    de aliança (`shared_vital`).
##  - Atitude manual (`manual["A>B"]`): só neutro, amigável, hostil ou ameaçado; não com súditos, aliados ou rivais
##    (MANAGE_ATTITUDE_CANNOT_*); ameaçado só se o outro é mais forte (mais regimentos e desenvolvimento) e alcança
##    (vizinho por terra ou capitais a até DIPLOMATIC_INTEREST_DISTANCE). Vale em `AIMind.attitude` (o rival do
##    ameaçador dá +20 na aliança, DIPLO_THREATENED_BY_RIVAL) e a IA não propõe aliança a quem o jogador marcou como
##    neutro ou hostil (APROXIMAÇÃO de "prevent them from sending multiple alliance offers").

const MANUAL_CHOICES := ["neutral", "friendly", "hostile", "threatened"]

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var war: War                       # main.gd define
var army: Army                     # main.gd define
var economy: Economy               # main.gd define
var rivals: Rivals                 # main.gd define
var mind: AIMind                   # main.gd define
var cbs: CasusBelli                # main.gd define
var vital := {}                    # tag -> {pid: true}
var manual := {}                   # "A>B" -> atitude escolhida


func setup(m: MapView, c: GameClock, p: MonarchPower, d: Diplomacy) -> void:
	map = m
	clock = c
	power = p
	diplomacy = d
	clock.day_passed.connect(_on_day)


func is_vital(tag: String, pid: int) -> bool:
	return vital.get(tag, {}).has(pid)


func _claims(tag: String, p: Dictionary) -> bool:
	return tag in p.get("cores", []) or tag in p.get("claims", [])


## "owned", "owned_vassal", "vital", "interesting" ou "none" (textos DESIRE_PROV_*).
func level(tag: String, pid: int) -> String:
	var p: Dictionary = map.provinces[pid]
	var o := str(p.get("owner", ""))
	if o == tag:
		return "owned"
	var ov := diplomacy.overlord(o) if o != "" else []
	if not ov.is_empty() and str(ov[0]) == tag:
		return "owned_vassal"
	if is_vital(tag, pid):
		return "vital"
	if _claims(tag, p):
		return "interesting"
	return "none"


func desire_text(tag: String, pid: int) -> String:
	var key: String = {"owned": "DESIRE_PROV_OWNED", "owned_vassal": "DESIRE_PROV_OWNED_VASSAL", "vital": "DESIRE_PROV_VITAL",
			"interesting": "DESIRE_PROV_INTERESTING", "none": "DESIRE_PROV_NONE"}[level(tag, pid)]
	return Loc.clean(Loc.f(key, {"COUNTRY": map.country_name(tag), "PROV": str(map.provinces[pid]["name"])}, ""))


func why_not_toggle(tag: String, pid: int) -> String:
	if pid < 0 or pid >= map.provinces.size() or bool(map.provinces[pid].get("sea", false)):
		return "?"
	if war and war.at_war(tag):
		return Loc.s("Não dá para mudar as províncias de interesse em guerra", "Provinces of interest cannot be changed during a war")
	if str(map.provinces[pid].get("owner", "")) == tag:
		return Loc.clean(Loc.f("DESIRE_PROV_OWNED", {"COUNTRY": map.country_name(tag), "PROV": str(map.provinces[pid]["name"])}, ""))
	return ""


func toggle(tag: String, pid: int) -> void:
	if why_not_toggle(tag, pid) != "":
		return
	if not vital.has(tag):
		vital[tag] = {}
	if vital[tag].has(pid):
		vital[tag].erase(pid)
	else:
		vital[tag][pid] = true


## Lista das províncias de interesse de `tag` (vitais e depois as estratégicas), sem as próprias.
func list_of(tag: String) -> Array:
	var out := []
	for pid in vital.get(tag, {}):
		if str(map.provinces[pid].get("owner", "")) != tag:
			out.append(int(pid))
	for p in map.provinces:
		var pid := int(p["id"])
		if not p.get("sea", false) and str(p.get("owner", "")) != tag and not is_vital(tag, pid) and _claims(tag, p):
			out.append(pid)
	return out


## Províncias vitais para os dois países.
func shared_vital(a: String, b: String) -> int:
	var n := 0
	var vb: Dictionary = vital.get(b, {})
	for pid in vital.get(a, {}):
		if vb.has(pid):
			n += 1
	return n


# ------------------------------------------------------------------ IA
func _on_day() -> void:
	if clock.month != 1 and clock.month != 7:
		return
	for t in map.countries:
		if t == power.player or GameClock.spread_day(t, "interest") != clock.day or not map.owns_any(t):
			continue
		if clock.month == 1 or not vital.has(t):
			_ai_pick(t)


func _ai_pick(t: String) -> void:
	var aggressive: bool = mind != null and mind.personality(t) in ["ai_militarist", "ai_balanced"]
	var mine := army.regiments(t) if army else 0
	var friends := {}
	for x in diplomacy.allies(t):
		friends[x] = true
	for s in diplomacy.subjects(t):
		friends[s[0]] = true
	var ov := diplomacy.overlord(t)
	if not ov.is_empty():
		friends[ov[0]] = true
	var out := {}
	for pp in map.provinces_of(t):
		for nb in pp.get("neighbors", []):
			var q: Dictionary = map.provinces[int(nb)]
			var o := str(q.get("owner", ""))
			if q.get("sea", false) or o == "" or o == t or friends.has(o):
				continue
			if _claims(t, q) or (aggressive and army and army.regiments(o) < mine):
				out[int(nb)] = true
	vital[t] = out


# ------------------------------------------------------------------ atitude manual
func manual_of(a: String, b: String) -> String:
	return str(manual.get(a + ">" + b, ""))


func why_not_manage(a: String, b: String) -> String:
	var cn := {"COUNTRY": map.country_name(b)}
	var ob := diplomacy.overlord(b)
	if not ob.is_empty() and str(ob[0]) == a:
		return Loc.clean(Loc.t("MANAGE_ATTITUDE_CANNOT_SUBJECT", "Não com súditos."))
	if b in diplomacy.allies(a):
		return Loc.clean(Loc.t("MANAGE_ATTITUDE_CANNOT_ALLY", "Não com aliados."))
	if rivals and rivals.is_rival(a, b):
		return Loc.clean(Loc.t("MANAGE_ATTITUDE_CANNOT_RIVAL", "Não com rivais."))
	return ""


func why_not_set(a: String, b: String, att: String) -> String:
	var w := why_not_manage(a, b)
	if w != "":
		return w
	if att == "threatened":
		var stronger: bool = army != null and economy != null and army.regiments(b) > army.regiments(a) \
				and economy.development(b) > economy.development(a)
		var reach: bool = cbs != null and (cbs._neighbors(a).has(b) or _capital_distance(a, b) <= float(Eu4Data.define("NAI", "DIPLOMATIC_INTEREST_DISTANCE", 150)))
		if not (stronger and reach):
			return Loc.s("%s não é uma ameaça real para nós", "%s is not a plausible threat to us") % map.country_name(b)
	return ""


func _capital_distance(a: String, b: String) -> float:
	var ca := int(map.countries.get(a, {}).get("capital", -1))
	var cb := int(map.countries.get(b, {}).get("capital", -1))
	if ca < 0 or cb < 0:
		return INF
	var p1: Array = map.provinces[ca]["center"]
	var p2: Array = map.provinces[cb]["center"]
	return map.wrap_distance(Vector2(float(p1[0]), float(p1[1])), Vector2(float(p2[0]), float(p2[1])))


## Liga/desliga a atitude manual (começa na atitude calculada se ela é uma das quatro, senão neutro).
func toggle_manage(a: String, b: String) -> void:
	var k := a + ">" + b
	if manual.has(k):
		manual.erase(k)
	elif why_not_manage(a, b) == "":
		var cur := str(mind._attitude(a, b)) if mind else "neutral"
		manual[k] = cur if cur in MANUAL_CHOICES and cur != "threatened" else "neutral"
	if mind:
		mind._att.erase(k)


func set_attitude(a: String, b: String, att: String) -> void:
	if not manual.has(a + ">" + b) or why_not_set(a, b, att) != "":
		return
	manual[a + ">" + b] = att
	if mind:
		mind._att.erase(a + ">" + b)
