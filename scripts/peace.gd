class_name Peace
extends RefCounted
## Tratados de paz pelo placar da guerra, regras do EU4 (constantes do bloco NDiplomacy do
## common/defines.lua, em `map.diplomacy_data.defines`):
##  - Termos: tomar província (valor da província, `province_value`, × PEACE_COST_DEMAND_PROVINCE 0,8;
##    × 1,1 se quem recebe não a ocupa — PEACE_COST_DEMAND_NON_OCCUPIED_PROVINCE_MULT; × peace_cost_factor do
##    objetivo de guerra quando a província está nos allowed_provinces dele), vassalizar (Σ dos valores ×
##    PEACE_COST_BECOME_VASSAL 0,8), os de `treaties`, ouro (cada
##    "empréstimo" do tamanho dos do país que paga custa PEACE_COST_GOLD_STEP 5, até
##    PEACE_COST_GOLD_MAX 5) e conceder derrota (PEACE_COST_CONCEDE 10, +10 de prestígio).
##  - Dá para pedir província ocupada pelo seu lado, vizinha das suas terras ou onde você tem núcleo
##    ou reivindicação. Negociando com o líder do outro lado, valem as províncias de todos os países
##    dele e a paz acaba a guerra; com outro país, é paz separada só com ele (e os súditos dele).
##  - A IA aceita uma exigência se o custo não passa do placar a seu favor (`score_for` de quem
##    pede); aceita uma oferta se o que recebe vale pelo menos o placar dela; paz branca se ela não
##    está ganhando (placar ≤ 10).
##  - Ao assinar: províncias mudam de dono (`MapView.set_owner_of`; país sem províncias é anexado e
##    perde os exércitos; capital perdida passa para a maior província que sobrou), vassalagem,
##    ouro, prestígio (PO_DEMAND_PROVINCES_PRESTIGE 0,25 por desenvolvimento, PO_BECOME_VASSAL_PRESTIGE,
##    PO_CONCEDE_DEFEAT_PRESTIGE) e trégua de TRUCE_YEARS (5) + SCALED_TRUCE_YEARS (10) × custo ÷ 100.
##  - A IA que está ganhando (placar ≥ 25, guerra com 6 meses ou mais) pede as províncias que ocupa e
##    ouro até o placar: ao jogador é uma proposta (sinal `offered`), entre a IA a paz é assinada;
##    guerra da IA empatada há 5 anos acaba em paz branca. A coalizão só aceita paz branca com placar
##    ≤ 10 − PEACE_COALITION_FACTOR (30). Tomar províncias gera expansão agressiva (`Coalition`).

signal offered(deal: Dictionary)        # proposta da IA para o jogador
var unions: Unions                     # main.gd define
signal signed(deal: Dictionary)

var map: MapView
var clock: GameClock
var power: MonarchPower
var diplomacy: Diplomacy
var war: War
var economy: Economy
var army: Army
var prestige: Prestige
var cbs: CasusBelli
var coalition: Coalition          # main.gd define (expansão agressiva ao assinar)
var war_exhaustion: WarExhaustion
var mind: AIMind                     # main.gd define (entusiasmo de guerra)
var rivals: Rivals                   # main.gd define (interesse em anular tratados)
var defender: DefenderOfFaith      # main.gd define (perde o título ao perder para infiéis)
var country_maker: CountryMaker      # main.gd define (libertar países anexados) # main.gd define (a IA cansada aceita paz mais fácil)
var _defs := {}
var _rng := RandomNumberGenerator.new()


func setup(m: MapView, c: GameClock, pw: MonarchPower, d: Diplomacy, w: War, eco: Economy, a: Army,
		pr: Prestige, cb: CasusBelli) -> void:
	map = m
	clock = c
	power = pw
	diplomacy = d
	war = w
	economy = eco
	army = a
	prestige = pr
	cbs = cb
	_defs = map.diplomacy_data.get("defines", {})
	_rng.randomize()
	clock.month_passed.connect(_on_month)


func _d(k: String, def: float) -> float:
	return float(_defs.get(k, def))


## Líder de um lado (o primeiro da lista) e se `tag` é líder.
static func leader(w: Dictionary, side: String) -> String:
	return str(w[side][0]) if not w[side].is_empty() else ""


func side_of(w: Dictionary, tag: String) -> String:
	return "attackers" if tag in w["attackers"] else ("defenders" if tag in w["defenders"] else "")


## Países que entregam termos quando `giver` negocia: o lado inteiro se ele é o líder, senão ele e
## os súditos dele que estão na guerra.
func giver_bloc(w: Dictionary, giver: String) -> Array:
	var side := side_of(w, giver)
	if side == "":
		return []
	if leader(w, side) == giver:
		return w[side].duplicate()
	var out := [giver]
	for s in diplomacy.subjects(giver):
		if s[0] in w[side]:
			out.append(s[0])
	return out


func is_full_peace(w: Dictionary, a: String, b: String) -> bool:
	return leader(w, side_of(w, a)) == a and leader(w, side_of(w, b)) == b


# ------------------------------------------------------------------ termos e custos
## Valor da província na paz (wiki do EU4, Warfare#Province cost): (5 + desenvolvimento até 30 + 0,2 × poder
## comercial básico, + 20% de 5 + desenvolvimento se é capital) × 1,2 com manufatura × (1 − 33% × autonomia) ×
## (1 − 1% a cada 15 de desenvolvimento do dono, até 33%) × modificadores de quem recebe. Cada termo multiplica este
## valor (0,8 tomar/devolver/libertar, 0,4 renunciar/soltar súdito). APROXIMAÇÃO: sem grandes projetos, colônias e
## eficiência administrativa (não existem).
const PROV_BASE := 5.0
const PROV_DEV_CAP := 30.0


func province_value(pid: int, receiver := "") -> float:
	var p: Dictionary = map.provinces[pid]
	var dev := float(p["development"])
	var tp := float(economy.trade.base_power.get(pid, 0.0)) if economy.trade else 0.0
	var v := PROV_BASE + minf(PROV_DEV_CAP, dev) + 0.2 * tp
	var o := str(p.get("owner", ""))
	if int(map.countries.get(o, {}).get("capital", -1)) == pid:
		v += (_d("PEACE_COST_DEMAND_CAPITAL_MULT", 1.2) - 1.0) * (PROV_BASE + dev)
	for b in p.get("buildings", []):
		if map.buildings.get(b, {}).has("goods"):
			v *= 1.2
	v *= 1.0 - _d("AUTONOMY_WARSCORE_COST_MODIFIER", 0.33) * clampf(float(p.get("local_autonomy", 0.0)) / 100.0, 0.0, 1.0)
	v *= 1.0 - minf(0.33, economy.development(o) / 1500.0)
	if receiver != "":
		v *= maxf(0.1, 1.0 + power.modifier(receiver, "province_warscore_cost"))
		var rr := str(map.countries.get(receiver, {}).get("religion", ""))
		if str(p.get("religion", "")) != rr:
			v *= maxf(0.1, 1.0 + power.modifier(receiver, "warscore_cost_vs_other_religion"))
	return v


func country_value(tag: String, receiver := "") -> float:
	var v := 0.0
	for p in map.provinces_of(tag):
		v += province_value(int(p["id"]), receiver)
	return v


## Custo (placar) de tomar a província `pid` para `receiver` na guerra `w`.
func province_cost(w: Dictionary, pid: int, receiver: String) -> float:
	var c := province_value(pid, receiver) * _d("PEACE_COST_DEMAND_PROVINCE", 0.8)
	if not (war.controller.get(pid, "") in w.get(side_of(w, receiver), [])):
		c *= _d("PEACE_COST_DEMAND_NON_OCCUPIED_PROVINCE_MULT", 1.1)
	elif int(w.get("goal_pid", -1)) == pid and str(cbs.goals.get(w.get("war_goal", ""), {}).get("type", "")) != "take_capital":
		c *= _d("WARGOAL_PEACE_FRACTION", 0.66)        # a província do objetivo, ocupada, sai por um terço menos
	return c * _goal_factor(w, pid, receiver)


# ------------------------------------------------------------------ o que o casus belli permite
## Bloco (attacker/defender) do objetivo de guerra que vale para `receiver`, só se ele negocia com o líder do
## outro lado (em paz separada não há casus belli).
func _goal_block(w: Dictionary, receiver: String, giver: String) -> Array:
	var gid := str(w.get("war_goal", ""))
	if gid == "" or cbs == null or not cbs.goals.has(gid) or leader(w, side_of(w, giver)) != giver:
		return []
	return cbs.goals[gid].get("attacker" if receiver in w["attackers"] else "defender", [])


## O termo `opt` (po_demand_provinces, po_become_vassal...) está nas peace_options do objetivo?
func has_option(w: Dictionary, receiver: String, giver: String, opt: String) -> bool:
	for kv in _goal_block(w, receiver, giver):
		if kv[0] == "peace_options" and kv[1] is Array:
			for x in kv[1]:
				if str(x[1]) == opt or str(x[0]) == opt:
					return true
	return false


## Exigências injustificadas (wiki do EU4, Warfare#Unjustified demands): tomar ou devolver província, soltar súdito,
## libertar país e vassalizar, quando não fazem parte do objetivo de guerra, custam PS_DEMAND_NON_WARGOAL_PEACE
## (2,5) pontos diplomáticos por desenvolvimento × (1 + unjustified_demands + all_power_cost − 33% se é de rival − 20%
## com núcleo − 10% com reivindicação, só ao tomar). Ofertas (quem perde propõe) não custam nada.
func dip_cost(deal: Dictionary) -> int:
	var w: Dictionary = war.wars.get(int(deal["war"]), {})
	if w.is_empty() or deal.get("offer", false):
		return 0
	var rec: String = deal["receiver"]
	var giv: String = deal["giver"]
	var c := 0.0
	for pid in deal.get("provinces", []):
		c += province_dip(w, int(pid), rec, giv)
	for x in deal.get("return_cores", []):
		c += term_dip(w, rec, giv, "po_return_cores", float(map.provinces[int(x[0])]["development"]))
	for t in deal.get("release", []):
		c += term_dip(w, rec, giv, "po_release_vassals", economy.development(str(t)))
	for t in deal.get("release_nations", {}):
		for pid in deal["release_nations"][t]:
			c += term_dip(w, rec, giv, "po_release_annexed", float(map.provinces[int(pid)]["development"]))
	if deal.get("vassal", false):
		c += vassal_dip(w, rec, giv)
	return ceili(c - 0.001)


func province_dip(w: Dictionary, pid: int, rec: String, giv: String) -> float:
	var p: Dictionary = map.provinces[pid]
	if has_option(w, rec, giv, "po_demand_provinces") and _allowed(w, pid, rec):
		return 0.0
	var f := 0.0
	if rivals and rivals.is_rival(rec, str(p.get("owner", ""))):
		f -= 0.33
	if rec in p.get("cores", []):
		f += _d("CORE_PEACE_COST_DIP_FRACTION", -0.2)
	elif rec in p.get("claims", []):
		f += _d("CLAIM_PEACE_COST_DIP_FRACTION", -0.1)
	return minf(float(Eu4Data.define("NCountry", "PS_DEMAND_NON_WARGOAL_PROVINCE", 50)), _dip(rec, float(p["development"]), f))


func vassal_dip(w: Dictionary, rec: String, giv: String) -> float:
	if has_option(w, rec, giv, "po_subjugate_vassal"):
		return 0.0
	return minf(200.0, term_dip(w, rec, giv, "po_become_vassal", economy.development(giv)))     # teto da wiki


func term_dip(w: Dictionary, rec: String, giv: String, opt: String, dev: float) -> float:
	return 0.0 if has_option(w, rec, giv, opt) else _dip(rec, dev, 0.0)


func _dip(rec: String, dev: float, f: float) -> float:
	return dev * float(Eu4Data.define("NCountry", "PS_DEMAND_NON_WARGOAL_PEACE", 2.0)) \
			* maxf(0.0, 1.0 + f + power.power_cost(rec, "unjustified_demands"))


func can_pay(deal: Dictionary) -> bool:
	var c := dip_cost(deal)
	return c <= 0 or power.points(deal["receiver"], "dip") >= c


## peace_cost_factor do objetivo de guerra se a província está nos allowed_provinces dele.
func _goal_factor(w: Dictionary, pid: int, receiver: String) -> float:
	return _goal_value(w, pid, receiver, "peace_cost_factor", false)


## badboy_factor do objetivo de guerra (expansão agressiva): nas províncias dos allowed_provinces
## dele, ou em todas se ele não limita as províncias.
func badboy_factor(w: Dictionary, pid: int, receiver: String) -> float:
	return _goal_value(w, pid, receiver, "badboy_factor", true)


func _goal_value(w: Dictionary, pid: int, receiver: String, key: String, unrestricted: bool) -> float:
	var gid: String = w.get("war_goal", "")
	if gid == "" or cbs == null or not cbs.goals.has(gid):
		return 1.0
	var block: Array = cbs.goals[gid].get("attacker" if receiver in w["attackers"] else "defender", [])
	var v: Variant = Estates.tget(block, key)
	var factor := float(str(v)) if v != null and str(v).is_valid_float() else 1.0
	var allowed: Variant = Estates.tget(block, "allowed_provinces")
	if not (allowed is Array) or allowed.is_empty():
		return factor if unrestricted else 1.0
	return factor if factor == 1.0 or _allowed(w, pid, receiver) else 1.0


## A província está nas allowed_provinces do objetivo para quem recebe? (sem lista, todas)
func _allowed(w: Dictionary, pid: int, receiver: String) -> bool:
	var gid := str(w.get("war_goal", ""))
	if gid == "" or cbs == null or not cbs.goals.has(gid):
		return false
	var att: bool = receiver in w["attackers"]
	var allowed: Variant = Estates.tget(cbs.goals[gid].get("attacker" if att else "defender", []), "allowed_provinces")
	if not (allowed is Array) or allowed.is_empty():
		return true
	# ROOT é sempre o líder atacante e FROM o defensor (take_claim: o bloco do defensor usa is_claim = FROM)
	return cbs.check_province(allowed, pid, leader(w, "attackers"), leader(w, "defenders")) == true


## Províncias que `receiver` pode pedir de `giver` (e do bloco dele).
func demandable(w: Dictionary, receiver: String, giver: String) -> Array:
	var rside := side_of(w, receiver)
	var mine := {}
	for p in map.provinces_of(receiver):
		mine[int(p["id"])] = true
	var out := []
	for t in giver_bloc(w, giver):
		for p in map.provinces_of(t):
			var pid := int(p["id"])
			var ok: bool = war.controller.get(pid, "") in w[rside] or receiver in p.get("cores", []) \
					or receiver in p.get("claims", [])
			if not ok:
				for n in p.get("neighbors", []):
					if mine.has(int(n)):
						ok = true
						break
			if ok:
				out.append(pid)
	var val := {}                        # uma vez por província: o custo é caro de calcular na ordenação
	for pid in out:
		val[pid] = province_cost(w, pid, receiver)
	out.sort_custom(func(a, b): return val[a] > val[b])
	return out


## Devolver núcleos (PEACE_RETURN_CORES): províncias do bloco de quem entrega, ocupadas pelo lado de quem
## recebe, com núcleo de um país que existe e não está do lado de quem entrega (o núcleo de quem recebe é
## "tomar província"); [[pid, país]]. Custo desenvolvimento × PEACE_COST_RETURN_CORE (0,8), prestígio
## PO_RETURN_CORES_PRESTIGE (0,25) por desenvolvimento. APROXIMAÇÃO: exigir a ocupação; sem a AE
## PO_RETURN_CORES_AE de devolver aos súditos de quem vence.
func returnable(w: Dictionary, receiver: String, giver: String) -> Array:
	var rside := side_of(w, receiver)
	var gside := side_of(w, giver)
	var out := []
	for t in giver_bloc(w, giver):
		for p in map.provinces_of(t):
			var pid := int(p["id"])
			if not (war.controller.get(pid, "") in w[rside]):
				continue
			for c in p.get("cores", []):
				var ct := str(c)
				if ct != t and ct != receiver and map.countries.has(ct) and map.owns_any(ct) and not (ct in w[gside]):
					out.append([pid, ct])
					break
	return out


func return_cost(pid: int) -> float:
	return province_value(pid) * _d("PEACE_COST_RETURN_CORE", 0.8)


## Renunciar aos núcleos (GIVE_UP_CORES, REVOKE_CORE_TOOLTIP): quem entrega perde os núcleos que tem nas
## províncias de quem recebe. Custo desenvolvimento × PEACE_COST_REVOKE_CORE (0,4), prestígio
## PO_REVOKE_CORES_PRESTIGE (0,1) por desenvolvimento.
func revocable(receiver: String, giver: String) -> Array:
	var out := []
	var cul := str(map.countries.get(giver, {}).get("primary_culture", ""))
	for p in map.provinces_of(receiver):           # não nas províncias da cultura principal de quem entrega
		# nem onde quem recebe não tem o próprio núcleo (wiki Core#Losing cores: contra a perda pela criação hostil)
		if giver in p.get("cores", []) and str(p.get("culture", "")) != cul and receiver in p.get("cores", []):
			out.append(int(p["id"]))
	return out


func revoke_cost(receiver: String, giver: String) -> float:
	var c := 0.0
	for pid in revocable(receiver, giver):
		c += province_value(pid) * _d("PEACE_COST_REVOKE_CORE", 0.4)
	return c


func revoke_prestige(receiver: String, giver: String) -> float:
	var c := 0.0
	for pid in revocable(receiver, giver):
		c += float(map.provinces[pid]["development"]) * _d("PO_REVOKE_CORES_PRESTIGE", 0.1)
	return c


## Libertar súditos (PEACE_CANCEL_VASSALLS, RELEASE_VASSAL_TOOLTIP): os súditos diretos de quem entrega
## ficam livres. Custo desenvolvimento do súdito × PEACE_COST_RELEASE_VASSAL (0,4), prestígio
## PO_RELEASE_VASSAL_PRESTIGE (0,25) por desenvolvimento (APROXIMAÇÃO: o defines não diz a escala).
func releasable(giver: String) -> Array:
	var out := []
	for sv in diplomacy.subjects(giver):
		if map.owns_any(str(sv[0])):
			out.append(str(sv[0]))
	return out


func release_cost(sub: String) -> float:
	return country_value(sub) * _d("PEACE_COST_RELEASE_VASSAL", 0.4)


## Anular tratados (PEACE_ANNUL, ANNUL_TREATY_WITH): quem entrega rompe a aliança e as garantias com o
## país escolhido e fica ANNUL_TREATIES_YEARS (10) anos sem refazê-las (`War.add_annul`). Custo
## PEACE_COST_ANNUL (10) e prestígio PO_ANNUL_TREATY_PRESTIGE (1) por país.
func annullable(receiver: String, giver: String) -> Array:
	var out := []
	for t in diplomacy.allies(giver) + diplomacy.guarantees(giver) + diplomacy.guarantors(giver):
		if str(t) != receiver and not (str(t) in out) and map.owns_any(str(t)):
			out.append(str(t))
	return out


## Libertar países anexados (PEACE_RELEASE): países que não existem e têm núcleo em províncias do bloco de
## quem entrega voltam a existir com elas (`CountryMaker`); {tag: [pid]}. Custo desenvolvimento ×
## PEACE_COST_RELEASE_ANNEXED (0,8), prestígio PO_RELEASE_ANNEXED_PRESTIGE (0,25) por província.
## APROXIMAÇÃO: a capital de quem entrega não é libertada.
func releasable_nations(w: Dictionary, giver: String) -> Dictionary:
	var out := {}
	if country_maker == null:
		return out
	var ok := {}
	for t in giver_bloc(w, giver):
		var cap := int(map.countries.get(t, {}).get("capital", -1))
		for p in map.provinces_of(t):
			if int(p["id"]) == cap:
				continue
			for c in p.get("cores", []):
				var ct := str(c)
				if ct == t or (map.countries.has(ct) and map.owns_any(ct)):
					continue
				if not ok.has(ct):
					ok[ct] = country_maker.can_create(ct)
				if ok[ct]:
					if not out.has(ct):
						out[ct] = []
					out[ct].append(int(p["id"]))
	return out


func release_nation_cost(pids: Array) -> float:
	var c := 0.0
	for pid in pids:
		c += province_value(int(pid)) * _d("PEACE_COST_RELEASE_ANNEXED", 0.8)
	return c


## Custo de tornar `giver` vassalo: 0,8 × o valor do país; acima de 100 não dá para pedir, salvo com o casus belli de
## subjugação (PEACE_COST_SUBJUGATE, no máximo 90).
func vassal_cost(giver: String, w := {}, receiver := "") -> float:
	var c := country_value(giver, receiver) * _d("PEACE_COST_BECOME_VASSAL", 0.8)
	if not w.is_empty() and has_option(w, receiver, giver, "po_subjugate_vassal"):
		return minf(_d("PEACE_COST_SUBJUGATE", 90), c)
	return c


func can_vassalize(w: Dictionary, receiver: String, giver: String) -> bool:
	return _can_subject(w, receiver, giver) and vassal_cost(giver, w, receiver) <= 100.0


func _can_subject(w: Dictionary, receiver: String, giver: String) -> bool:
	return diplomacy.overlord(giver).is_empty() and diplomacy.overlord(receiver).is_empty() \
			and giver != leader(w, side_of(w, receiver))


## Os outros tratados: {id: [custo, prestígio]} dos que `receiver` pode pedir de `giver`.
##  - claims: desistir das reivindicações nas terras de quem recebe (também os súditos de quem entrega);
##  - reparations: reparações de guerra (`Economy.reparations`); trade: transferir poder comercial (`Trade.transfers`);
##  - religion: adotar a religião de quem recebe (mesmo grupo religioso), no país e na capital;
##  - union: união pessoal, só com o casus belli que a permite, entre monarquias;
##  - tributary: estado tributário, só para o imperador celestial, hordas ou com o casus belli próprio.
func treaties(w: Dictionary, receiver: String, giver: String) -> Dictionary:
	var out := {}
	var dev := economy.development(giver)
	if not _claims_of(receiver, giver).is_empty():
		out["claims"] = [_d("PEACE_COST_GIVE_UP_CLAIM", 20), _d("PO_GIVE_UP_CLAIM_PRESTIGE", 2)]
	if not economy.reparations.has(giver):
		out["reparations"] = [_d("PEACE_COST_WAR_REPARATIONS", 10), _d("PO_WAR_REPARATIONS_PRESTIGE", 2)]
	if economy.trade and not economy.trade.transfers.has(giver):
		for i in economy.trade.node_power.size():
			if economy.trade.node_power[i].has(giver) and economy.trade.node_power[i].has(receiver):
				out["trade"] = [_d("PEACE_COST_TRADE_POWER", 30), _d("PO_TRADE_POWER_PRESTIGE", 2)]
				break
	var rr := str(map.countries.get(receiver, {}).get("religion", ""))
	var gr := str(map.countries.get(giver, {}).get("religion", ""))
	if rr != gr and map.religions.has(rr) and map.religions.has(gr) and map.religions[rr]["group"] == map.religions[gr]["group"] \
			and diplomacy.overlord(giver).is_empty():
		out["religion"] = [country_value(giver, receiver) * _d("PEACE_COST_CONVERSION", 0.8), _d("PO_CHANGE_RELIGION_PRESTIGE", 5)]
	if _can_subject(w, receiver, giver):
		if has_option(w, receiver, giver, "po_form_personal_union") and _monarchy(receiver) and _monarchy(giver):
			out["union"] = [_d("PEACE_COST_UNION", 60) * _treaty_factor(w, receiver), dev * _d("PO_FORM_PU_PRESTIGE", 0.25)]
		if map.celestial_emperor == receiver or "steppe_horde" in map.countries.get(receiver, {}).get("reforms", []) \
				or has_option(w, receiver, giver, "po_become_tributary_state"):
			out["tributary"] = [country_value(giver, receiver) * _d("PEACE_COST_BECOME_VASSAL", 0.8), dev * _d("PO_BECOME_VASSAL_PRESTIGE", 0.25)]
	var sc := _contested(w, receiver, giver)
	if sc != "":                                # guerra de sucessão: a união em disputa passa para quem vence
		out["union"] = [_d("PEACE_COST_UNION", 60) * _treaty_factor(w, receiver), economy.development(sc) * _d("PO_FORM_PU_PRESTIGE", 0.25)]
	for k in out.keys():
		if float(out[k][0]) > 100.0:            # termo que passa de 100% sozinho não dá para pedir
			out.erase(k)
	return out


## Sócio menor disputado na guerra de sucessão, se `receiver` é quem a declarou e `giver` o suserano atual ("" = nenhum).
func _contested(w: Dictionary, receiver: String, giver: String) -> String:
	var t := str(w.get("succession", ""))
	if t == "" or leader(w, "attackers") != receiver or leader(w, "defenders") != giver:
		return ""
	var ov := diplomacy.overlord(t)
	return t if not ov.is_empty() and str(ov[0]) == giver and map.owns_any(t) else ""


## peace_cost_factor do objetivo de guerra também nos tratados (reivindicar o trono: 60 × 1,4 = 84%).
func _treaty_factor(w: Dictionary, receiver: String) -> float:
	var gid := str(w.get("war_goal", ""))
	if cbs == null or not cbs.goals.has(gid):
		return 1.0
	var v: Variant = Estates.tget(cbs.goals[gid].get("attacker" if receiver in w["attackers"] else "defender", []), "peace_cost_factor")
	return float(str(v)) if v != null and str(v).is_valid_float() else 1.0


const TREATIES := ["claims", "reparations", "trade", "religion", "union", "tributary"]


static func treaty_name(k: String) -> String:
	match k:
		"claims":
			return Loc.s("Desistir das reivindicações", "Give up claims")
		"reparations":
			return Loc.s("Reparações de guerra", "War reparations")
		"trade":
			return Loc.s("Transferir poder comercial", "Transfer trade power")
		"religion":
			return Loc.s("Impor a religião do vencedor", "Force religion")
		"union":
			return Loc.s("União pessoal", "Personal union")
		"tributary":
			return Loc.s("Estado tributário", "Tributary state")
	return k


func _monarchy(tag: String) -> bool:
	return str(map.countries.get(tag, {}).get("government", "")) == "monarchy"


## [[pid, país]] das reivindicações de `giver` e dos súditos dele nas terras de `receiver`.
func _claims_of(receiver: String, giver: String) -> Array:
	var who := [giver]
	for sv in diplomacy.subjects(giver):
		who.append(str(sv[0]))
	var out := []
	for p in map.provinces_of(receiver):
		for t in p.get("claims", []):
			if t in who:
				out.append([int(p["id"]), t])
	return out


func gold_amount(giver: String, steps: int) -> float:
	return economy.loan_size(giver) * steps


## Custo total de um acordo {war, receiver, giver, provinces [pid], vassal bool, gold int, concede bool}.
func cost(deal: Dictionary) -> float:
	var w: Dictionary = war.wars.get(int(deal["war"]), {})
	if w.is_empty():
		return 0.0
	var c := 0.0
	for pid in deal.get("provinces", []):
		c += province_cost(w, int(pid), deal["receiver"])
	if deal.get("vassal", false):
		c += vassal_cost(deal["giver"], w, deal["receiver"])
	if TREATIES.any(func(k): return deal.get(k, false)):
		var tr := treaties(w, deal["receiver"], deal["giver"])
		for k in TREATIES:
			if deal.get(k, false) and tr.has(k):
				c += float(tr[k][0])
	c += float(deal.get("gold", 0)) * _d("PEACE_COST_GOLD_STEP", 5)
	if deal.get("concede", false):
		c += _d("PEACE_COST_CONCEDE", 10)
	for rc in deal.get("return_cores", []):
		c += return_cost(int(rc[0]))
	if deal.get("revoke", false):
		c += revoke_cost(deal["receiver"], deal["giver"])
	for t in deal.get("release", []):
		c += release_cost(str(t))
	c += deal.get("annul", []).size() * _d("PEACE_COST_ANNUL", 10)
	for t in deal.get("release_nations", {}):
		c += release_nation_cost(deal["release_nations"][t])
	return c


func prestige_gain(deal: Dictionary) -> float:
	var g := 0.0
	for pid in deal.get("provinces", []):
		g += float(map.provinces[int(pid)]["development"]) * _d("PO_DEMAND_PROVINCES_PRESTIGE", 0.25)
	if deal.get("vassal", false):
		g += economy.development(deal["giver"]) * _d("PO_BECOME_VASSAL_PRESTIGE", 0.25)
	if deal.get("concede", false):
		g += _d("PO_CONCEDE_DEFEAT_PRESTIGE", 10)
	for rc in deal.get("return_cores", []):
		g += float(map.provinces[int(rc[0])]["development"]) * _d("PO_RETURN_CORES_PRESTIGE", 0.25)
	if deal.get("revoke", false):
		g += revoke_prestige(deal["receiver"], deal["giver"])
	for t in deal.get("release", []):
		g += economy.development(str(t)) * _d("PO_RELEASE_VASSAL_PRESTIGE", 0.25)
	g += deal.get("annul", []).size() * _d("PO_ANNUL_TREATY_PRESTIGE", 1)
	for t in deal.get("release_nations", {}):
		g += deal["release_nations"][t].size() * _d("PO_RELEASE_ANNEXED_PRESTIGE", 0.25)
	if TREATIES.any(func(k): return deal.get(k, false)):
		var tr := treaties(war.wars.get(int(deal["war"]), {}), deal["receiver"], deal["giver"])
		for k in TREATIES:
			if deal.get(k, false) and tr.has(k):
				g += float(tr[k][1])
	return minf(g, _d("MAX_PEACE_TREATY_PRESTIGE", 100))


## O outro lado aceita? (wiki Warfare#Negotiating peace e a dica do EU4): a IA aceita com pelo menos GOOD_BAD_RATIO (1)
## razão positiva a mais que negativas (`acceptance_parts`). Com 100% de placar, aceita qualquer termo até 100%.
func accepts(deal: Dictionary, asker: String) -> bool:
	var w: Dictionary = war.wars.get(int(deal["war"]), {})
	if w.is_empty():
		return false
	if deal["receiver"] == asker and war.score_for(w, asker) >= 100.0 and cost(deal) <= 100.0:
		return true
	return acceptance(deal, asker) >= ACCEPT_THRESHOLD


const ACCEPT_THRESHOLD := 1.0


func acceptance(deal: Dictionary, asker: String) -> float:
	var s := 0.0
	for e in acceptance_parts(deal, asker):
		s += float(e[1])
	return s


## Razões da IA (o outro lado) para aceitar, como a dica do EU4: [texto, valor].
##  - Exigência (o jogador recebe): + o placar dele (DIPLO_WAR_SCORE), − o custo (DIPLO_PEACEOFFER_VALUE), −1000 com menos de
##    10 de placar (DIPLO_WAR_INCONCLUSIVE), − até 100 pelo que passa do placar (DIPLO_HIGH_DEMANDS: excesso ×
##    100 ÷ PEACE_EXCESSIVE_DEMANDS_THRESHOLD — APROXIMAÇÃO da escala), −1000 acima de 100%, −1000 por província pedida sem
##    ocupar nenhum forte ligado a ela (DIPLO_WAR_UNOCCUPIED_FORTS; o forte dela ou os vizinhos — APROXIMAÇÃO de "via land").
##  - Oferta (o jogador dá): + o valor da oferta (DIPLO_PEACE_SCORE), − o placar do outro (DIPLO_WAR_SCORE).
##  - Paz branca: + o placar de quem propõe.
##  - Entusiasmo de guerra do outro (negativo = quer continuar; NAI PEACE_*): duração (DIPLO_WAR_TIME_PASSED: nos primeiros
##    PEACE_TIME_MONTHS (60) meses −(60 − meses) × PEACE_TIME_EARLY_FACTOR (0,75) — o print do EU4 dá −45 no 1º mês),
##    força das alianças (DIPLO_WAR_FORCE_BALANCE: −(força dele ÷ a nossa − 1) × 100 × PEACE_FORCE_BALANCE_FACTOR —
##    APROXIMAÇÃO), segurar a própria capital (DIPLO_HOLD_CAPITAL: −PEACE_CAPITAL_FACTOR), força militar
##    (DIPLO_MILITARY_STRENGTH: −PEACE_MILITARY_STRENGTH_FACTOR × efetivo ÷ máximo × regimentos ÷ limite — APROXIMAÇÃO),
##    batalhas em curso (DIPLO_WAR_BATTLE_RELUCTANCE: −PEACE_BATTLE_RELUCTANCE × fração dos regimentos em batalha),
##    cansaço de guerra (DIPLO_WAR_EXHAUSTION: + cansaço × PEACE_WAR_EXHAUSTION_FACTOR + o que passa de 10 ×
##    PEACE_HIGH_WAR_EXHAUSTION_FACTOR), coalizão atacante (−PEACE_COALITION_FACTOR).
func acceptance_parts(deal: Dictionary, asker: String) -> Array:
	var out := []
	var w: Dictionary = war.wars.get(int(deal["war"]), {})
	if w.is_empty():
		return out
	var c := cost(deal)
	var other: String = deal["giver"] if deal["receiver"] == asker else deal["receiver"]
	var sc := war.score_for(w, asker)
	if c <= 0.0:
		out.append([Loc.t("DIPLO_WAR_SCORE", "Placar: "), sc])
	elif deal["receiver"] == asker:
		out.append([Loc.t("DIPLO_WAR_SCORE", "Placar: "), sc])
		out.append([Loc.t("DIPLO_PEACEOFFER_VALUE", "Oferta de paz atual: "), -c])
		if sc < 10.0:
			out.append([Loc.f("DIPLO_WAR_INCONCLUSIVE", {"VAL": "10"}, "Precisa de 10 de placar para exigir: "), -1000.0])
		if c > 100.0:
			out.append([Loc.t("DIPLO_PEACE_SCORE_TOO_HIGH", "Oferta grande demais: "), -1000.0])
		elif c > sc:
			# abaixo de PEACE_EXCESSIVE_DEMANDS_THRESHOLD (20) de placar pesa o máximo (o print do EU4: 0% de placar, −100)
			var th := _ai("PEACE_EXCESSIVE_DEMANDS_THRESHOLD", 20.0)
			out.append([Loc.t("DIPLO_HIGH_DEMANDS", "Exigências acima do placar: "),
					-100.0 if sc < th else -minf(100.0, (c - sc) * 100.0 / th)])
		for pid in deal.get("provinces", []):
			if not _forts_ok(int(pid), w, asker):
				out.append([Loc.f("DIPLO_WAR_UNOCCUPIED_FORTS", {"PROV": str(map.provinces[int(pid)]["name"])},
						"Exigindo %s sem ocupar nenhum forte ligado a ela: " % map.provinces[int(pid)]["name"]), -1000.0])
	else:
		out.append([Loc.t("DIPLO_PEACE_SCORE", "Valor da oferta: "), c])
		out.append([Loc.t("DIPLO_WAR_SCORE", "Placar: "), -war.score_for(w, other)])
	if other != power.player:
		out.append_array(_enthusiasm_reasons(w, other))
	return out


## A província pedida tem um forte ocupado por quem pede (o dela, ou um vizinho de quem entrega, se ela não tem forte)?
func _forts_ok(pid: int, w: Dictionary, asker: String) -> bool:
	if army == null or army.siege == null:
		return true
	var side: Array = w["attackers"] if asker in w["attackers"] else w["defenders"]
	if army.siege.fort_level(pid) > 0:
		return war.controller_of(pid) in side
	# os fortes do lado que entrega a até 2 passos por terra (APROXIMAÇÃO de "ligados a ela via terra")
	var forts := []
	var seen := {pid: true}
	var ring := [pid]
	for _step in 2:
		var nxt := []
		for c0 in ring:
			for n in map.provinces[c0].get("neighbors", []):
				var q: Dictionary = map.provinces[int(n)]
				if seen.has(int(n)) or q.get("sea", false):
					continue
				seen[int(n)] = true
				nxt.append(int(n))
				if not (str(q.get("owner", "")) in side) and army.siege.fort_level(int(n)) > 0:
					forts.append(int(n))
		ring = nxt
	if forts.is_empty():
		return true
	for f in forts:
		if war.controller_of(f) in side:
			return true
	return false


func _enthusiasm_reasons(w: Dictionary, tag: String) -> Array:
	var out := []
	var mine: Array = w["attackers"] if tag in w["attackers"] else w["defenders"]
	var them: Array = w["defenders"] if tag in w["attackers"] else w["attackers"]
	var months := float(war.months_since_start(w))
	var pt := _ai("PEACE_TIME_MONTHS", 60.0)
	if months < pt:
		out.append([Loc.t("DIPLO_WAR_TIME_PASSED", "Duração da guerra: "), -(pt - months) * _ai("PEACE_TIME_EARLY_FACTOR", 0.75)])
	var us := 0.0
	var op := 0.0
	var in_battle := 0
	var regs := 0
	for a in army.armies.values():
		if a["tag"] in mine:
			us += army.strength(a)
			if a["tag"] == tag:
				regs += a["regs"].size()
				if army.combat and army.combat.in_battle(int(a["id"])):
					in_battle += a["regs"].size()
		elif a["tag"] in them:
			op += army.strength(a)
	if op > 0.0 and us > 0.0:
		var fb := -(us / op - 1.0) * 100.0 * _ai("PEACE_FORCE_BALANCE_FACTOR", 0.2)
		out.append([Loc.t("DIPLO_WAR_FORCE_BALANCE", "Força relativa das alianças: "), clampf(fb, -100.0, 100.0)])
	var cap := int(map.countries.get(tag, {}).get("capital", -1))
	if cap >= 0 and war.controller_of(cap) == tag:
		out.append([Loc.f("DIPLO_HOLD_CAPITAL", {"WHO": map.country_name(tag), "CAPITAL": str(map.provinces[cap]["name"])},
				"%s segura a capital: " % map.country_name(tag)), -_ai("PEACE_CAPITAL_FACTOR", 5.0)])
	if army.manpower:
		var mx := army.manpower.max_of(tag)
		var fl := army.force_limit(tag)
		var ms := (army.manpower.of(tag) / mx if mx > 0.0 else 0.0) * (float(army.regiments(tag)) / fl if fl > 0.0 else 0.0)
		out.append([Loc.f("DIPLO_MILITARY_STRENGTH", {"WHO": Loc.t(tag + "_ADJ", map.country_name(tag))}, "Força militar: "),
				-_ai("PEACE_MILITARY_STRENGTH_FACTOR", 10.0) * clampf(ms, 0.0, 2.0)])
	if regs > 0 and in_battle > 0:
		out.append([Loc.t("DIPLO_WAR_BATTLE_RELUCTANCE", "Batalhas em curso: "),
				-_ai("PEACE_BATTLE_RELUCTANCE", 60.0) * float(in_battle) / regs])
	if war_exhaustion:
		var we := war_exhaustion.of(tag)
		var v := we * _ai("PEACE_WAR_EXHAUSTION_FACTOR", 1.0) + maxf(0.0, we - _ai("PEACE_HIGH_WAR_EXHAUSTION_THRESHOLD", 10.0)) \
				* _ai("PEACE_HIGH_WAR_EXHAUSTION_FACTOR", 2.0)
		if v > 0.0:
			out.append([Loc.f("DIPLO_WAR_EXHAUSTION", {"WHO": map.country_name(tag)}, "Cansaço de guerra: "), v])
	if w.get("coalition", false) and tag in w["attackers"]:
		out.append([Loc.s("Coalizão: ", "Coalition: "), -_d("PEACE_COALITION_FACTOR", 30)])
	return out


## Dica da aceitação como a do EU4: Positive/Negative, GOOD_BAD_RATIO e as razões da mais negativa à mais positiva.
func acceptance_tooltip(deal: Dictionary, asker: String) -> String:
	var parts := acceptance_parts(deal, asker)
	var pos := 0.0
	var neg := 0.0
	for e in parts:
		if float(e[1]) > 0.0:
			pos += float(e[1])
		else:
			neg += float(e[1])
	var t := Loc.rich("DIPLO_POSITIVE", {"VAL": str(roundi(pos))}, "Positivas: %d" % roundi(pos)) + "\n" \
			+ Loc.rich("DIPLO_NEGATIVE", {"VAL": str(roundi(neg))}, "Negativas: %d" % roundi(neg)) + "\n\n" \
			+ Loc.rich("GOOD_BAD_RATIO", {"THRESHOLD": str(int(ACCEPT_THRESHOLD)), "RATIO": str(roundi(pos + neg))},
			"Precisa de %d razão positiva a mais; tem %d." % [int(ACCEPT_THRESHOLD), roundi(pos + neg)]) + "\n"
	parts.sort_custom(func(a, b): return float(a[1]) < float(b[1]))
	for e in parts:
		if roundi(float(e[1])) == 0:
			continue
		t += "\n" + Loc.clean(str(e[0])).strip_edges() + " " + ("§G%+d§!" if float(e[1]) > 0.0 else "§R%d§!") % roundi(float(e[1]))
	return t


## O outro lado aceita? (regra antiga, guardada para referência das IAs) `asker` = quem propõe, `deal.receiver` = quem ganha.
func accepts_old(deal: Dictionary, asker: String) -> bool:
	var w: Dictionary = war.wars.get(int(deal["war"]), {})
	if w.is_empty():
		return false
	var c := cost(deal)
	var other: String = deal["giver"] if deal["receiver"] == asker else deal["receiver"]
	if c <= 0.0:                                          # paz branca (a coalizão resiste mais)
		var coal := _d("PEACE_COALITION_FACTOR", 30) if w.get("coalition", false) and other in w["attackers"] else 0.0
		return war.score_for(w, other) <= 10.0 - coal + exhaustion_will(other)
	if deal["receiver"] == asker:                         # exigência (a IA recusa tudo com menos de 10 de placar)
		if war.score_for(w, asker) < 10.0 or not can_pay(deal):
			return false
		return c <= demand_limit(w, asker, other) + 0.001
	return c + 0.001 + exhaustion_will(other) >= war.score_for(w, other)   # oferta: o que recebem paga o placar deles


## Vontade de paz da IA: o contrário do entusiasmo de guerra (`AIMind.enthusiasm`) × WILL_WEIGHT. Quem quer continuar
## aceita menos; quem quer sair aceita paz branca e ofertas piores. APROXIMAÇÃO: no EU4 as parcelas entram direto na
## aceitação.
const WILL_WEIGHT := 0.2


func exhaustion_will(tag: String) -> float:
	if mind == null or tag == power.player:
		return 0.0
	for w in war.wars_of(tag):
		return -mind.enthusiasm(w, tag) * WILL_WEIGHT
	return 0.0


## Até quanto de placar `other` cede a `asker`: o placar dele, menos o que o entusiasmo de `other` segura (nada com 100).
func demand_limit(w: Dictionary, asker: String, other: String) -> float:
	var sc := war.score_for(w, asker)
	if sc >= 100.0:
		return 100.0
	return sc + minf(0.0, exhaustion_will(other))


# ------------------------------------------------------------------ assinar
func deal_is_empty(deal: Dictionary) -> bool:
	return deal.get("provinces", []).is_empty() and not deal.get("vassal", false) and int(deal.get("gold", 0)) == 0 \
			and not deal.get("concede", false) and deal.get("release", []).is_empty() and deal.get("return_cores", []).is_empty()


func sign(deal: Dictionary) -> void:
	var w: Dictionary = war.wars.get(int(deal["war"]), {})
	if w.is_empty():
		return
	var rec: String = deal["receiver"]
	var giv: String = deal["giver"]
	var c := cost(deal)
	var dip := dip_cost(deal)
	if dip > 0 and power.state.has(rec):
		power.state[rec]["points"]["dip"] = maxi(0, power.points(rec, "dip") - dip)
		power.notify(rec)
	var gain := prestige_gain(deal)       # antes de as províncias mudarem de dono
	var claims := _claims_of(rec, giv) if deal.get("claims", false) else []
	if coalition:
		coalition.apply_deal(deal)
	var losers := {}
	for pid in deal.get("provinces", []):
		var p: Dictionary = map.provinces[int(pid)]
		losers[p["owner"]] = true
		war.controller.erase(int(pid))
		map.set_owner_of(int(pid), rec)
	for rc in deal.get("return_cores", []):
		var p: Dictionary = map.provinces[int(rc[0])]
		losers[p["owner"]] = true
		war.controller.erase(int(rc[0]))
		map.set_owner_of(int(rc[0]), str(rc[1]))
		_drop_core(giv, int(rc[0]))
	if deal.get("revoke", false):
		for pid in revocable(rec, giv):
			(map.provinces[pid]["cores"] as Array).erase(giv)
	for t in losers:
		_fix_capital(t)
	if defender and not deal_is_empty(deal):                   # o Defensor da Fé perde o título para infiéis
		defender.on_lost_war(giv, rec)
	if power.great_powers and not deal_is_empty(deal):          # hegemon que perde uma guerra perde a hegemonia
		power.great_powers.on_lost_war(giv)
	var bloc_before := giver_bloc(w, giv)
	for t in deal.get("release", []):
		diplomacy.release(str(t))
	for t in deal.get("release_nations", {}):
		var pids: Array = deal["release_nations"][t]
		for pid in pids:
			losers[map.provinces[int(pid)]["owner"]] = true
			war.controller.erase(int(pid))
		if country_maker:
			country_maker.create(str(t), pids)
			for pid in pids:
				_drop_core(giv, int(pid))
			war.add_truce(str(t), rec, 15.0)          # o país libertado tem 15 anos de trégua com os dois
			war.add_truce(str(t), giv, 15.0)
	for t in deal.get("annul", []):
		var o := str(t)
		if o in diplomacy.allies(giv):
			diplomacy.remove_relation("alliance", giv, o)
		if o in diplomacy.guarantees(giv):
			diplomacy.remove_relation("guarantee", giv, o)
		if giv in diplomacy.guarantees(o):
			diplomacy.remove_relation("guarantee", o, giv)
		war.add_annul(giv, o, _d("ANNUL_TREATIES_YEARS", 10))
	if deal.get("vassal", false):
		diplomacy.add_relation("vassal", rec, giv)
	elif deal.get("union", false):
		var jr := _contested(w, rec, giv)
		if jr == "":
			jr = giv
		if unions:
			unions.unite(rec, jr)
			unions._opinion(jr, rec, "they_force_unioned_us", -100.0)
		else:
			diplomacy.add_subject("union", rec, jr)
		if power.succession:
			power.succession._sync(rec)               # o sócio menor recebe o governante do maior
	elif deal.get("tributary", false):
		diplomacy.add_subject("tributary_state", rec, giv)
	for x in claims:
		if power.espionage:
			power.espionage.remove_claim(x[1], x[0])
	if deal.get("reparations", false):
		economy.reparations[giv] = [rec, _in_years(_d("WAR_REPARATIONS_YEARS", 10))]
	if deal.get("religion", false):
		var rr := str(map.countries[rec].get("religion", ""))
		map.countries[giv]["religion"] = rr
		var gcap := int(map.countries[giv].get("capital", -1))
		if gcap >= 0 and map.provinces[gcap]["owner"] == giv:
			map.set_religion_of(gcap, rr)
		if power.religion:
			power.religion._unity.erase(giv)
	# guerra de independência: o súdito que vence a paz fica livre (o suserano aceitou os termos)
	if not diplomacy.overlord(rec).is_empty() and diplomacy.overlord(rec)[0] == giv and war.is_independence(rec, giv):
		diplomacy.release(rec)
	var g := minf(gold_amount(giv, int(deal.get("gold", 0))), maxf(0.0, economy.money(giv)))
	if g > 0.0:
		economy.treasury[giv] = economy.money(giv) - g
		economy.treasury[rec] = economy.money(rec) + g
	if prestige:
		prestige.add(rec, gain)
		if deal.get("concede", false):
			prestige.add(giv, -_d("PO_CONCEDE_DEFEAT_PRESTIGE", 10))
	# fim da guerra (ou paz separada)
	var full := is_full_peace(w, rec, giv)
	var leaving := bloc_before if not full else []
	if not full and not (giv in leaving):
		leaving.append(giv)
	var years := _d("TRUCE_YEARS", 5) + _d("SCALED_TRUCE_YEARS", 10) * clampf(c / 100.0, 0.0, 1.0)
	if deal.get("concede", false):
		years += 1.0                                  # conceder derrota: um ano a mais de trégua
	war.add_truce(rec, giv, years)
	if deal.get("trade", false) and economy.trade:
		economy.trade.transfers[giv] = [rec, _in_years(years)]
	if full:
		war.end_war(int(w["id"]))
	else:
		# paz separada: os que ficam do mesmo lado perdem TRUST_PENALTY_FOR_SEPARATE_PEACE (10) de confiança em quem sai
		if power.diplo and power.diplo.trust:
			for side in [w["attackers"], w["defenders"]]:
				for t in leaving:
					if t in side:
						for o in side:
							if not (o in leaving):
								power.diplo.trust.add(o, t, -float(Eu4Data.define("NDiplomacy", "TRUST_PENALTY_FOR_SEPARATE_PEACE", 10)))
		# paz desonrosa (DISHONORABLE_PEACE_MONTHS/_WARSCORE): sair antes de 12 meses com placar acima de −10 custa
		# CALL_ALLY_DECLINE_PRESTIGE_PENALTY (−25); APROXIMAÇÃO: o placar do lado no lugar do placar individual
		var dm := int(Eu4Data.define("NDiplomacy", "DISHONORABLE_PEACE_MONTHS", 12))
		if prestige and dm > 0 and war.months_since_start(w) < dm:
			for t in leaving:
				var sc: float = war.score(w) if t in w["attackers"] else -war.score(w)
				if sc > float(Eu4Data.define("NDiplomacy", "DISHONORABLE_PEACE_WARSCORE", -10)):
					prestige.add(t, float(Eu4Data.define("NCountry", "CALL_ALLY_DECLINE_PRESTIGE_PENALTY", -25.0)))
		war.leave_war(int(w["id"]), leaving)
	for t in losers:
		if map.provinces_of(t).is_empty():
			_annexed(t, rec)
	economy._recount()
	power.invalidate(rec)
	power.invalidate(giv)
	signed.emit(deal)


func _in_years(y: float) -> int:
	var m := clock.year * 12 + clock.month - 1 + roundi(y * 12.0)
	return (m / 12) * 10000 + (m % 12 + 1) * 100 + clock.day


## Devolver um núcleo ou libertar um país tira o núcleo de quem perde, fora da cultura principal dele.
func _drop_core(tag: String, pid: int) -> void:
	var p: Dictionary = map.provinces[pid]
	if tag in p.get("cores", []) and str(p.get("culture", "")) != str(map.countries.get(tag, {}).get("primary_culture", "")):
		(p["cores"] as Array).erase(tag)


func _fix_capital(tag: String) -> void:
	var c: Dictionary = map.countries.get(tag, {})
	var cap := int(c.get("capital", -1))
	if cap >= 0 and cap < map.provinces.size() and map.provinces[cap]["owner"] == tag:
		return
	var best := -1
	var dev := -1
	for p in map.provinces_of(tag):
		if int(p["development"]) > dev:
			dev = int(p["development"])
			best = int(p["id"])
	if best >= 0:
		c["capital"] = best


## País sem províncias: sai das guerras e os exércitos somem. Os súditos passam a quem o anexou (`by`), salvo os
## sócios menores de união pessoal, que ficam livres.
func _annexed(tag: String, by := "") -> void:
	if power.hre:
		power.hre.on_annexed(tag, by)
	for sv in diplomacy.subjects(tag).duplicate():
		diplomacy.release(str(sv[0]))
		if by != "" and str(sv[0]) != by and str(sv[1]) != "union" and diplomacy.overlord(by).is_empty():
			diplomacy.add_subject(str(sv[1]), by, str(sv[0]))
	diplomacy.release(tag)
	if power.espionage:
		power.espionage.forget_claims(tag)
	for a in army.armies_of(tag):
		army.disband(int(a["id"]))
	for w in war.wars.values().duplicate():
		if tag in w["attackers"] or tag in w["defenders"]:
			war.leave_war(int(w["id"]), [tag])


# ------------------------------------------------------------------ IA faz a paz
## Todo mês: o líder que está ganhando (placar ≥ 25, guerra com 6 meses ou mais, 25% de chance) pede
## o que ocupa e ouro até o placar; ao jogador é uma proposta (sinal `offered`), entre países da IA a
## paz é assinada. Guerra da IA empatada há 5 anos ou mais acaba em paz branca (10% por mês).
func _on_month() -> void:
	_asked = false
	clock.each(war.wars.values(), _month_of)


var _asked := false                    # uma proposta ao jogador por mês


func _month_of(w: Dictionary) -> void:
	var p := power.player
	if not war.wars.has(int(w["id"])):
		return
	var a := leader(w, "attackers")
	var d := leader(w, "defenders")
	if a == "" or d == "":
		return
	var s := war.score(w)
	var winner := a if s > 0.0 else d
	var loser := d if s > 0.0 else a
	var ws := absf(s)
	var months := war.months_since_start(w)
	if winner == p:
		return                                       # o jogador decide a própria paz
	if ws < 25.0:
		if loser != p and months >= 60 and _rng.randf() < 0.1:
			war.white_peace(int(w["id"]))
		return
	if months < 6 or _rng.randf() > 0.25:
		return
	if loser == p and _asked:
		return                                       # uma proposta ao jogador por mês
	var deal := ai_deal(w, winner, loser, ws if loser == p else demand_limit(w, winner, loser))
	if cost(deal) <= 0.0:
		return
	if loser == p:
		_asked = true
		offered.emit(deal)
	else:
		self.sign(deal)                                # (sem self. seria a função sign() do Godot)


## Acordo da IA vencedora até o placar `score`, pelo desejo de cada termo (constantes PEACE_TERMS_* do
## bloco NAI): desejo = PEACE_TERMS_BASE_SCORE (10) × multiplicador do termo × fatores; os termos com desejo
## ≥ PEACE_TERMS_MIN_SCORE (1) entram do maior desejo para o menor enquanto cabem no placar.
##  - província ocupada pelo lado dela: PROVINCE_BASE_MULT × núcleo 3 / reivindicação 2 × objetivo de guerra 2
##    × outra cultura 0,75 × (1 + 0,5 por província vizinha dela, ou 0,5 sem nenhuma) × capital 0,9 ×
##    sobre-extensão (1,5 com 0% até 0,75 com 99%, não em núcleos);
##  - devolver núcleos: RETURN_CORES_BASE_MULT × súdito dela 2 × não amigo (nem aliado nem súdito) 0,75;
##  - renunciar aos núcleos: REVOKE_CORES_BASE_MULT; libertar súditos: RELEASE_VASSALS_BASE_MULT ×
##    min(1 + 0,1 por província, 1,3) × mesma cultura do perdedor 0,65 / mesmo grupo 0,75; libertar anexados:
##    RELEASE_ANNEXED_BASE_MULT × min(1 + 0,01 por desenvolvimento, 1,3) × cultura (idem); anular tratados:
##    ANNUL_TREATIES_BASE_MULT, só contra aliados/garantidores do perdedor que são rivais dela (sem interesse,
##    × ANNUL_TREATIES_NO_INTEREST_MULT 0);
##  - ouro GOLD_BASE_MULT (com o que sobra) e, sem ouro que valha PEACE_TERMS_MIN_MONTHS_OF_GOLD de placar,
##    conceder derrota (CONCEDE_DEFEAT_BASE_MULT).
## APROXIMAÇÃO: sem as prioridades estratégicas da IA do EU4 (conquest list, strategic interest) e sem
## vassalizar (só com prioridade de vassalizar).
func ai_deal(w: Dictionary, winner: String, loser: String, score: float) -> Dictionary:
	var ws := side_of(w, winner)
	var deal := {"war": int(w["id"]), "receiver": winner, "giver": loser, "provinces": [], "vassal": false, "gold": 0,
			"concede": false, "return_cores": [], "revoke": false, "release": [], "annul": [], "release_nations": {},
			"union": false, "tributary": false}
	var base := _ai("PEACE_TERMS_BASE_SCORE", 10.0)
	var cands := []                          # [desejo, custo, tipo, valor]
	var mine := {}
	for p in map.provinces_of(winner):
		mine[int(p["id"])] = true
	var lcul := str(map.countries.get(loser, {}).get("primary_culture", ""))
	var wcul := str(map.countries.get(winner, {}).get("primary_culture", ""))
	var oe := 0.0
	if power.cores:
		oe = clampf(power.cores.overextension(winner) / 100.0, 0.0, 0.99)
	var oe_mult := lerpf(_ai("PEACE_TERMS_PROVINCE_OVEREXTENSION_MAX_MULT", 1.5),
			_ai("PEACE_TERMS_PROVINCE_OVEREXTENSION_MIN_MULT", 0.75), oe / 0.99)
	var returned := {}
	for rc in returnable(w, winner, loser):
		var t := str(rc[1])
		var d := base * _ai("PEACE_TERMS_RETURN_CORES_BASE_MULT", 1.0)
		var ov := diplomacy.overlord(t)
		var sub := not ov.is_empty() and str(ov[0]) == winner
		if sub:
			d *= _ai("PEACE_TERMS_RETURN_CORES_VASSAL_MULT", 2.0)
		elif not (t in diplomacy.allies(winner)):
			d *= _ai("PEACE_TERMS_RETURN_CORES_NOT_FRIEND_MULT", 0.75)
		cands.append([d, return_cost(int(rc[0])), "return", rc])
		returned[int(rc[0])] = true
	for pid in demandable(w, winner, loser):
		if returned.has(pid) or not (war.controller.get(pid, "") in w[ws]):
			continue                                      # a IA pede só o que ocupa
		var p: Dictionary = map.provinces[pid]
		var d := base * _ai("PEACE_TERMS_PROVINCE_BASE_MULT", 1.0)
		var core: bool = winner in p.get("cores", [])
		if core:
			d *= _ai("PEACE_TERMS_PROVINCE_CORE_MULT", 3.0)
		elif winner in p.get("claims", []):
			d *= _ai("PEACE_TERMS_PROVINCE_CLAIM_MULT", 2.0)
		if _goal_factor(w, pid, winner) < 1.0:
			d *= _ai("PEACE_TERMS_PROVINCE_WARGOAL_MULT", 2.0)
		if str(p.get("culture", "")) != wcul:
			d *= _ai("PEACE_TERMS_PROVINCE_NOT_CULTURE_MULT", 0.75)
		var adj := 0
		for n in p.get("neighbors", []):
			if mine.has(int(n)):
				adj += 1
		d *= (1.0 + _ai("PEACE_TERMS_PROVINCE_REAL_ADJACENT_MULT", 0.5) * adj) if adj > 0 \
				else _ai("PEACE_TERMS_PROVINCE_NOT_ADJACENT_MULT", 0.5)
		if pid == int(map.countries.get(str(p["owner"]), {}).get("capital", -1)):
			d *= _ai("PEACE_TERMS_PROVINCE_ISOLATED_CAPITAL_MULT", 0.9)
		if not core:
			d *= oe_mult
		cands.append([d, province_cost(w, pid, winner), "province", pid])
	var tr := treaties(w, winner, loser)
	for x in [["union", "UNION", 1000.0], ["religion", "CHANGE_RELIGION", 100.0], ["tributary", "TRIBUTARY", 5.0]]:
		if tr.has(x[0]) and (x[0] != "religion" or has_option(w, winner, loser, "po_change_religion")):
			cands.append([base * _ai("PEACE_TERMS_%s_BASE_MULT" % x[1], x[2]), float(tr[x[0]][0]), "treaty", x[0]])
	if mind and can_vassalize(w, winner, loser) and (mind.attitude_before_war(winner, loser) == "domineering" \
			or has_option(w, winner, loser, "po_become_vassal") or has_option(w, winner, loser, "po_subjugate_vassal")):
		cands.append([base * _ai("PEACE_TERMS_VASSAL_BASE_MULT", 500.0), vassal_cost(loser, w, winner), "vassal", true])
	if tr.has("claims"):                 # desistir das reivindicações: só as permanentes interessam à IA
		var perm := false
		for x in _claims_of(winner, loser):
			perm = perm or x[1] in map.provinces[x[0]].get("permanent_claims", [])
		cands.append([base * (_ai("PEACE_TERMS_GIVE_UP_CLAIM_PERMANENT", 0.75) if perm else _ai("PEACE_TERMS_GIVE_UP_CLAIM", 0.0)),
				float(tr["claims"][0]), "treaty", "claims"])
	if tr.has("reparations") and float(economy.income(loser)["total"]) >= float(economy.income(winner)["total"]) \
			* _ai("PEACE_TERMS_WAR_REPARATIONS_MIN_INCOME_RATIO", 0.5):
		cands.append([base * _ai("PEACE_TERMS_WAR_REPARATIONS_BASE_MULT", 0.1), float(tr["reparations"][0]), "treaty", "reparations"])
	var rv := revoke_cost(winner, loser)
	if rv > 0.0:
		cands.append([base * _ai("PEACE_TERMS_REVOKE_CORES_BASE_MULT", 1.0), rv, "revoke", true])
	for t in releasable(loser):
		var d := base * _ai("PEACE_TERMS_RELEASE_VASSALS_BASE_MULT", 0.75) * minf(1.0
				+ _ai("PEACE_TERMS_RELEASE_VASSAL_SIZE_MULT", 0.1) * map.provinces_of(t).size(),
				_ai("PEACE_TERMS_RELEASE_VASSAL_MAX_MULT", 1.3)) * _culture_mult(lcul,
				str(map.countries[t].get("primary_culture", "")), "RELEASE_VASSAL")
		cands.append([d, release_cost(t), "release", t])
	var rn := releasable_nations(w, loser)
	for t in rn:
		var dev := 0.0
		for pid in rn[t]:
			dev += float(map.provinces[int(pid)]["development"])
		var d := base * _ai("PEACE_TERMS_RELEASE_ANNEXED_BASE_MULT", 0.75) * minf(1.0
				+ _ai("PEACE_TERMS_RELEASE_ANNEXED_SIZE_MULT", 0.01) * dev, _ai("PEACE_TERMS_RELEASE_ANNEXED_MAX_MULT", 1.3)) \
				* _culture_mult(lcul, str(map.provinces[int(rn[t][0])].get("culture", "")), "RELEASE_ANNEXED")
		cands.append([d, release_nation_cost(rn[t]), "nations", [t, rn[t]]])
	for t in annullable(winner, loser):
		var interest: bool = rivals != null and rivals.is_rival(winner, t)
		var d := base * _ai("PEACE_TERMS_ANNUL_TREATIES_BASE_MULT", 0.75) \
				* (1.0 if interest else _ai("PEACE_TERMS_ANNUL_TREATIES_NO_INTEREST_MULT", 0.0))
		cands.append([d, _d("PEACE_COST_ANNUL", 10), "annul", t])
	cands.sort_custom(func(x, y): return x[0] > y[0] or (x[0] == y[0] and x[1] < y[1]))
	var left := score
	var min_score := _ai("PEACE_TERMS_MIN_SCORE", 1.0)
	var used := {}                           # cada província num termo só
	var dip := float(power.points(winner, "dip"))         # pontos para as exigências injustificadas
	for c in cands:
		if float(c[0]) < min_score:
			continue
		var kind := str(c[2])
		if kind == "nations":
			var free: Array = c[3][1].filter(func(x): return not used.has(int(x)))
			if free.is_empty():
				continue
			c = [c[0], release_nation_cost(free), kind, [c[3][0], free]]
		elif kind == "province" and used.has(int(c[3])):
			continue
		elif kind == "release":
			var taken := false
			for p in map.provinces_of(str(c[3])):
				if used.has(int(p["id"])):
					taken = true
			if taken:
				continue
		if float(c[1]) > left:
			continue
		var need := 0.0
		match kind:
			"province":
				need = province_dip(w, int(c[3]), winner, loser)
			"return":
				need = term_dip(w, winner, loser, "po_return_cores", float(map.provinces[int(c[3][0])]["development"]))
			"release":
				need = term_dip(w, winner, loser, "po_release_vassals", economy.development(str(c[3])))
			"nations":
				for x in c[3][1]:
					need += term_dip(w, winner, loser, "po_release_annexed", float(map.provinces[int(x)]["development"]))
			"treaty":
				if c[3] in ["union", "tributary"] and (deal["union"] or deal["tributary"] or deal["vassal"]):
					continue
			"vassal":
				if deal["union"] or deal["tributary"]:
					continue
				need = vassal_dip(w, winner, loser)
		if need > 0.0 and need + 1.0 > dip:
			continue
		dip -= need
		left -= float(c[1])
		match kind:
			"return":
				deal["return_cores"].append(c[3])
				used[int(c[3][0])] = true
			"province":
				deal["provinces"].append(c[3])
				used[int(c[3])] = true
			"treaty":
				deal[c[3]] = true
			"vassal":
				deal["vassal"] = true
			"revoke":
				deal["revoke"] = true
			"release":
				deal["release"].append(c[3])
				for p in map.provinces_of(str(c[3])):
					used[int(p["id"])] = true
			"nations":
				deal["release_nations"][c[3][0]] = c[3][1]
				for x in c[3][1]:
					used[int(x)] = true
			"annul":
				deal["annul"].append(c[3])
	# ouro com o que sobra; sem ouro que valha PEACE_TERMS_MIN_MONTHS_OF_GOLD de placar, conceder derrota
	var step := _d("PEACE_COST_GOLD_STEP", 5)
	var steps := mini(int(_d("PEACE_COST_GOLD_MAX", 5)), int(left / step))
	var afford := int(economy.money(loser) / maxf(1.0, economy.loan_size(loser)))
	steps = mini(steps, afford)
	if steps > 0 and steps * step >= _ai("PEACE_TERMS_MIN_MONTHS_OF_GOLD", 5.0):
		deal["gold"] = steps
		left -= steps * step
	elif left >= _d("PEACE_COST_CONCEDE", 10) and cost(deal) <= 0.0 and is_full_peace(w, winner, loser):      # só sozinho, entre líderes
		deal["concede"] = true
	return deal


func _ai(k: String, def: float) -> float:
	var key := "NAI." + k
	if not _defs.has(key):
		_defs[key] = float(Eu4Data.define("NAI", k, def))
	return float(_defs[key])


## Multiplicador de cultura para libertar (RELEASE_VASSAL/RELEASE_ANNEXED): a mesma cultura de quem liberta
## (o perdedor) × _SAME_CULTURE_MULT, o mesmo grupo × _SAME_CULTURE_GROUP_MULT.
func _culture_mult(releaser: String, culture: String, kind: String) -> float:
	if culture == "" or releaser == "":
		return 1.0
	if culture == releaser:
		return _ai("PEACE_TERMS_%s_SAME_CULTURE_MULT" % kind, 0.65)
	var g1 := str(map.cultures.get(culture, {}).get("group", ""))
	if g1 != "" and g1 == str(map.cultures.get(releaser, {}).get("group", "")):
		return _ai("PEACE_TERMS_%s_SAME_CULTURE_GROUP_MULT" % kind, 0.75)
	return 1.0


## Texto curto do acordo (para a proposta da IA e o aviso).
func describe(deal: Dictionary) -> String:
	var parts := []
	var provs: Array = deal.get("provinces", [])
	if not provs.is_empty():
		parts.append(Loc.s("províncias: ", "provinces: ") + ", ".join(provs.map(func(x): return map.provinces[int(x)]["name"])))
	if deal.get("vassal", false):
		parts.append(Loc.s("vassalagem", "vassalization"))
	if int(deal.get("gold", 0)) > 0:
		parts.append(Loc.s("%d ducados", "%d ducats") % roundi(gold_amount(deal["giver"], int(deal["gold"]))))
	if deal.get("concede", false):
		parts.append(Loc.s("conceder derrota", "concede defeat"))
	var rcs: Array = deal.get("return_cores", [])
	if not rcs.is_empty():
		parts.append(Loc.t("PEACE_RETURN_CORES", "devolver núcleos") + ": " + ", ".join(rcs.map(func(x):
				return "%s → %s" % [map.provinces[int(x[0])]["name"], map.country_name(str(x[1]))])))
	if deal.get("revoke", false):
		parts.append(Loc.s("renunciar aos núcleos", "revoke cores"))
	var rn: Dictionary = deal.get("release_nations", {})
	if not rn.is_empty():
		parts.append(Loc.t("PEACE_RELEASE", "libertar países") + ": " + ", ".join(rn.keys().map(func(x): return Loc.t(str(x), str(x)))))
	var ann: Array = deal.get("annul", [])
	if not ann.is_empty():
		parts.append(Loc.t("PEACE_ANNUL", "anular tratados") + ": " + ", ".join(ann.map(func(x): return map.country_name(str(x)))))
	var rel: Array = deal.get("release", [])
	if not rel.is_empty():
		parts.append(Loc.t("PEACE_CANCEL_VASSALLS", "libertar súditos") + ": " + ", ".join(rel.map(func(x): return map.country_name(str(x)))))
	for k in TREATIES:
		if deal.get(k, false):
			parts.append(treaty_name(k).to_lower())
	if parts.is_empty():
		parts.append(Loc.s("paz branca", "white peace"))
	return "; ".join(parts)
