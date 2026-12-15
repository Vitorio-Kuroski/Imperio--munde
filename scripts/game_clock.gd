class_name GameClock
extends RefCounted
## Relógio do jogo: data, pausa e velocidades (estilo EU4, 1 a 5).

signal day_passed
signal month_passed
signal year_passed
signal changed   # data, pausa ou velocidade mudaram

const DAYS_IN_MONTH := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
const MONTHS := ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"]
## Segundos reais por dia de jogo, para cada velocidade
const SECONDS_PER_DAY := [1.0, 0.5, 0.25, 0.1, 0.03]

var year := 1444
var month := 11   # 1..12
var day := 11
var speed := 2    # 1..5
var paused := true
var _acc := 0.0


# ------------------------------------------------------------------ fila de trabalho
## O trabalho de cada dia e de cada mês não roda todo no mesmo quadro (a virada do mês parava a tela
## ~1,5 s): os `day_passed`/`month_passed` ligados entram em filas e cada quadro gasta só `BUDGET_US` com
## elas (`BUDGET_LATE_US` quando o relógio está atrasado). O dia só avança com a fila do dia vazia; a do mês
## vai rodando ao longo do mês (até o dia `MONTH_DONE_DAY`) e tem de estar vazia antes do mês seguinte. A ordem
## é a mesma dos sinais. Laços longos se dividem com `each` (um item por vez) e `steps` (funções em seguida).
const BUDGET_US := 8000
const BUDGET_LATE_US := 28000
const MONTH_DONE_DAY := 24.0

var _day_jobs: Array = []             # Callable ou [itens, posição, função(item)]
var _month_jobs: Array = []
var _running: Array = []              # a fila que está rodando (`each`/`steps` entram na frente dela)
var _insert := 0
var _month_us := 0                    # gasto da fila do mês até agora e o do mês passado (para o ritmo)
var _month_total := 1000000


func process(delta: float) -> void:
	var step: float = SECONDS_PER_DAY[speed - 1]
	if not paused:
		_acc += delta
	var late := not paused and _acc >= step
	var limit := Time.get_ticks_usec() + (BUDGET_LATE_US if late else BUDGET_US)
	_run(_day_jobs, limit)
	while not paused and _acc >= step and _day_jobs.is_empty() and Time.get_ticks_usec() < limit and _month_on_time(limit):
		_acc = minf(_acc - step, step)      # atrasado: não acumula dias para correr depois
		_next_day()
		_run(_day_jobs, limit)
	if _day_jobs.is_empty():
		_run_month(limit)


## Um dia inteiro de uma vez (testes e medições): termina o que está na fila, avança e roda tudo.
func _advance_day() -> void:
	flush()
	_next_day()
	flush()


## Termina já tudo o que está nas filas (antes de salvar).
func flush() -> void:
	_run(_day_jobs, -1)
	_run_month(-1)


## Esvazia as filas sem rodar (ao carregar um jogo salvo).
func drop_jobs() -> void:
	_day_jobs.clear()
	_month_jobs.clear()


func _next_day() -> void:
	day += 1
	var new_month: bool = day > DAYS_IN_MONTH[month - 1]
	var new_year := false
	if new_month:
		day = 1
		month += 1
		if month > 12:
			month = 1
			year += 1
			new_year = true
	_queue(_day_jobs, "day_passed")
	_day_jobs.append(func(): changed.emit())
	if new_month:
		_month_total = maxi(_month_us, 1)
		_month_us = 0
		if new_year:
			_queue(_month_jobs, "year_passed")
		_queue(_month_jobs, "month_passed")


func _queue(q: Array, sig: String) -> void:
	for c in get_signal_connection_list(sig):
		q.append(c["callable"])


## A fila do mês está no ritmo? Senão roda até alcançá-lo (ou até `limit`); no último dia tem de acabar.
func _month_on_time(limit: int) -> bool:
	var last: bool = day >= DAYS_IN_MONTH[month - 1]
	while not _month_jobs.is_empty() and (last or _month_us < _month_total * day / MONTH_DONE_DAY):
		if Time.get_ticks_usec() >= limit:
			return false
		_run_month(limit, true)
	return true


func _run_month(limit: int, one := false) -> void:
	var t := Time.get_ticks_usec()
	_run(_month_jobs, limit, one)
	_month_us += Time.get_ticks_usec() - t


## Medição por trabalho (testes): com `profile_on`, `profile` soma os ms de cada "script.método".
var profile_on := false
var profile := {}


func _job_name(c: Callable) -> String:
	var o: Object = c.get_object()
	var sc: Variant = o.get_script() if o else null
	return (str(sc.resource_path.get_file()) if sc else str(o)) + "." + str(c.get_method())


## Roda a fila até `limit` (µs; −1 = até o fim); `one` = só um trabalho.
func _run(q: Array, limit: int, one := false) -> void:
	while not q.is_empty() and (limit < 0 or Time.get_ticks_usec() < limit):
		_running = q
		_insert = 0
		var j: Variant = q[0]
		var t0 := Time.get_ticks_usec() if profile_on else 0
		var key := ""
		if j is Array:
			var pos: int = j[1]
			if pos >= j[0].size():
				q.pop_front()
				continue
			j[1] = pos + 1
			j[2].call(j[0][pos])
			if profile_on:
				key = _job_name(j[2])
		else:
			q.pop_front()
			if (j as Callable).is_valid():
				j.call()
				if profile_on:
					key = _job_name(j)
		if profile_on and key != "":
			profile[key] = float(profile.get(key, 0.0)) + float(Time.get_ticks_usec() - t0) / 1000.0
		if one:
			break


## Dentro de um trabalho do dia/mês: chama `fn(item)` para cada item, um por vez, pelos quadros seguintes,
## antes dos outros trabalhos da fila. O item pode ter deixado de existir: `fn` confere.
func each(items: Array, fn: Callable) -> void:
	_running.insert(_insert, [items, 0, fn])
	_insert += 1


## Dentro de um trabalho do dia/mês: chama as funções em seguida, cada uma como um trabalho.
func steps(fns: Array) -> void:
	for f in fns:
		_running.insert(_insert, f)
		_insert += 1


## Dia do mês (1–28) em que o país `tag` faz o trabalho anual/mensal de uma IA (`salt` separa as IAs):
## espalha o trabalho pelos dias em vez de juntar tudo no primeiro dia do mês (a pausa do fim do mês).
static func spread_day(tag: String, salt: String) -> int:
	if not _spread.has(salt):
		_spread[salt] = {}
	var d: Dictionary = _spread[salt]
	if not d.has(tag):
		d[tag] = absi(hash(tag + salt + "#d")) % 28 + 1
	return d[tag]


static var _spread := {}               # salt -> {tag: dia}


func toggle_pause() -> void:
	paused = not paused
	changed.emit()


func set_speed(s: int) -> void:
	speed = clampi(s, 1, 5)
	changed.emit()


func date_text() -> String:
	if Loc.active():
		return Loc.date(year, month, day)
	return "%d %s %d" % [day, MONTHS[month - 1], year]
