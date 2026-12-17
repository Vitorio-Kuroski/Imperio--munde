"""Conta, nas missões do EU4, as condições e efeitos que o jogo não sabe avaliar.

Uso: python missoes_faltam.py <pasta eu4 importada (user://eu4)> <pasta do projeto>
Uma chave é "conhecida" se aparece como texto entre aspas no avaliador (casus_belli.gd / eu4_effects.gd),
ou é escopo (área, região, tag, id de província...), estrutura (AND/OR/if...) ou gatilho/efeito pronto
sem parâmetros $. "Mecânica ausente" = conhecida, mas o jogo responde sempre falso/0 porque a mecânica não existe.
"""
import json, re, sys, collections

base, proj = sys.argv[1], sys.argv[2]
load = lambda p: json.load(open(p, encoding="utf-8"))
missions = load(base + "/eu4data/missions.json")
mp = load(base + "/map.json")
st = load(base + "/eu4data/common/scripted_triggers.json")
se = load(base + "/eu4data/common/scripted_effects.json")
cb_src = open(proj + "/scripts/casus_belli.gd", encoding="utf-8").read()
ef_src = open(proj + "/scripts/eu4_effects.gd", encoding="utf-8").read()


def top_keys(files):
    out = {}
    for tree in files.values():
        for kv in tree:
            out[str(kv[0])] = kv[1]
    return out


scr_trig = top_keys(st)
scr_eff = top_keys(se)
has_param = lambda body: "$" in json.dumps(body)

lit = lambda src: set(re.findall(r'"([A-Za-z_][A-Za-z0-9_]*)"', src))
cb_known = lit(cb_src)
ef_known = lit(ef_src)


def missing_mech(src):
    """Chaves cujos casos devolvem falso fixo (mecânica que não existe) + listas ALWAYS_FALSE."""
    out = set()
    m = re.search(r"const ALWAYS_FALSE := \[(.*?)\]", src, re.S)
    if m:
        out |= set(re.findall(r'"([^"]+)"', m.group(1)))
    lines = src.split("\n")
    for i, l in enumerate(lines):
        s = l.strip()
        if s.startswith('"') and s.endswith(":") or (s.startswith('"') and s.endswith("\\")):
            # junta as linhas do caso (continuação com \) e olha a primeira linha do corpo
            keys = set(re.findall(r'"([^"]+)"', s))
            j = i + 1
            while s.endswith("\\") and j < len(lines):
                s = lines[j].strip()
                keys |= set(re.findall(r'"([^"]+)"', s))
                j += 1
            while j < len(lines) and lines[j].strip() == "":
                j += 1
            body = lines[j].strip() if j < len(lines) else ""
            if body.startswith("return false") or body.startswith("return not _yes(v)") \
                    or "0.0 >= float(s)" in body:
                out |= keys
    return out


cb_missing = missing_mech(cb_src)

areas = {a["id"] for a in mp.get("areas", [])}
regions = {r["id"] for r in mp.get("regions", [])}
supers = {s["id"] if isinstance(s, dict) else s for s in mp.get("superregions", [])}
conts = {c["id"] if isinstance(c, dict) else c for c in mp.get("continents", [])}
tags = {c["tag"] for c in mp["countries"]}
advisor_types = {a["id"] for a in mp.get("advisor_types", [])}
STRUCT = {"AND", "OR", "NOT", "or", "not", "and", "if", "else", "else_if", "limit", "tooltip", "custom_tooltip",
          "custom_trigger_tooltip", "hidden_trigger", "hidden_effect", "ROOT", "FROM", "PREV", "THIS", "root", "from",
          "prev", "this", "owner", "controller", "capital_scope", "type", "calc_true_if", "amount", "while", "count",
          "trigger_switch", "on_trigger", "random_list", "random", "chance", "modifier", "factor", "desc", "value",
          "who", "which", "duration", "name", "id", "days", "months", "years", "flag", "estate", "share", "province", "target"}
SCOPE_PREFIX = ("any_", "every_", "random_", "all_")


def kind(k, side):
    if k in STRUCT or k.isdigit() or (len(k) == 3 and k.isupper()) or k in tags:
        return "ok"
    if k.startswith("event_target:") or k.startswith("@") or "$" in k or k.startswith("[["):
        return "ok"
    if side == "trigger" and k in advisor_types:
        return "ok"
    known = cb_known if side == "trigger" else ef_known
    if k in areas or k in regions or k in supers or k in conts:
        if side == "trigger":
            return "ok"                   # escopo geográfico (CasusBelli._geo_scope)
        return "ok"
    scr = scr_trig if side == "trigger" else scr_eff
    if k in scr:
        return "scripted"                 # pronto (com ou sem $parâmetros): olha o corpo
    if k.startswith(SCOPE_PREFIX):
        return "ok" if k in known else "unknown"
    if k in known:
        return "missing" if side == "trigger" and k in cb_missing else "ok"
    return "unknown"


use = {"trigger": collections.defaultdict(set), "effect": collections.defaultdict(set)}
stats = {"trigger": collections.Counter(), "effect": collections.Counter()}
mission_bad = {"trigger": set(), "effect": set()}
total = 0
SKIP_VALUE_KEYS = {"required_missions", "provinces_to_highlight", "icon", "position", "ai_weight", "completed_by"}


_active = set()


def walk(tree, side, mid):
    if not isinstance(tree, list):
        return
    for x in tree:
        if not isinstance(x, list) or len(x) < 2:
            continue
        k, v = str(x[0]), x[1]
        if k == "":
            continue
        if side == "effect" and k in ("limit", "trigger"):
            walk(v, "trigger", mid)       # condições dentro dos efeitos (limit) vão para o avaliador de condições
            continue
        kd = kind(k, side)
        if kd == "scripted":
            scr = scr_trig if side == "trigger" else scr_eff
            if k not in _active:
                _active.add(k)
                walk(scr[k], side, mid)   # o corpo do pronto (as chaves coladas com $ ficam como estão)
                _active.discard(k)
            continue
        if kd != "ok":
            use[side][(kd, k)].add(mid)
            if kd in ("unknown", "area", "param"):
                mission_bad[side].add(mid)
            if kd != "area":
                continue                  # os filhos de uma chave desconhecida são argumentos dela, não chaves
        walk(v, side, mid)


for f, tree in missions.items():
    for kv in tree:
        if not isinstance(kv[1], list):
            continue
        for x in kv[1]:
            if not isinstance(x[1], list) or x[0] in ("potential", "potential_on_load", "ai_weight"):
                continue
            mid = str(x[0])
            total += 1
            body = {str(y[0]): y[1] for y in x[1]}
            walk(body.get("trigger", []), "trigger", mid)
            walk(body.get("effect", []), "effect", mid)

bad_any = mission_bad["trigger"] | mission_bad["effect"]
print(f"missões: {total}")
print(f"  condição com algo desconhecido: {len(mission_bad['trigger'])} ({100*len(mission_bad['trigger'])/total:.0f}%)")
print(f"  efeito com algo desconhecido:   {len(mission_bad['effect'])} ({100*len(mission_bad['effect'])/total:.0f}%)")
print(f"  as duas coisas avaliáveis:      {total-len(bad_any)} ({100*(total-len(bad_any))/total:.0f}%)")
for side, title in (("trigger", "CONDIÇÕES"), ("effect", "EFEITOS")):
    rows = sorted(((len(m), kd, k) for (kd, k), m in use[side].items()), reverse=True)
    print(f"\n--- {title}: chaves que faltam (nº de missões que usam)")
    for n, kd, k in rows[:45]:
        tag = {"unknown": "", "area": "  [escopo de área/região]", "param": "  [pronto com $parâmetro]",
               "missing": "  [mecânica que não existe: sempre falso]"}[kd]
        print(f"{n:6d}  {k}{tag}")


# ---- grupos e estimativa: quantas missões ficam inteiras a cada coisa implementada (na ordem gulosa)
def feat(side, kd, k):
    if kd == "area":
        return "escopo de área/região nas condições"
    if kd == "param":
        return "gatilhos/efeitos prontos com $parâmetros"
    return ("cond: " if side == "trigger" else "efeito: ") + k

need = collections.defaultdict(set)
for side in ("trigger", "effect"):
    for (kd, k), ms in use[side].items():
        if kd == "missing":
            continue
        for m in ms:
            need[m].add(feat(side, kd, k))
groups = collections.Counter()
for m, fs in need.items():
    for f in fs:
        groups[f] += 1
print("\n--- grupos (nº de missões que precisam):")
for f in ("escopo de área/região nas condições", "gatilhos/efeitos prontos com $parâmetros"):
    print(f"{groups[f]:6d}  {f}")
done = total - len(need)
print(f"\n--- estimativa gulosa (missões inteiramente avaliáveis): agora {done}")
left = {m: set(fs) for m, fs in need.items()}
for step in range(25):
    gain = collections.Counter()
    for m, fs in left.items():
        if len(fs) == 1:
            gain[next(iter(fs))] += 1
    cnt = collections.Counter()
    for m, fs in left.items():
        for f in fs:
            cnt[f] += 1
    if not cnt:
        break
    best = max(cnt, key=lambda f: (gain[f], cnt[f]))
    for m in list(left):
        left[m].discard(best)
        if not left[m]:
            del left[m]
            done += 1
    print(f"{step+1:3d}. + {best}  ->  {done} ({100*done/total:.0f}%)")
