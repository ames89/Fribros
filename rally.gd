class_name Rally
extends RefCounted
## Reglas del partido, sin nada visual ni táctil. Lado 0 = tú (z 0..12), lado 1 = rival (z 12..24).

enum Phase { HOLD, FLYING, POINT, OVER }
enum Catch { NONE, STANDING, DIVE }
const ME := 0
const RIVAL := 1
const WIN_SCORE := 7

# Perillas de dificultad, por lado [tú, rival].
const RUN_SPEED := [4.3, 3.7]
const REACTION := [0.25, 0.35]
const REACH := [0.75, 0.7]
const DIVE_REACH := [1.35, 1.1]
const LEAP := 0.3  # Segundos en el aire antes de atrapar lanzándose.
const SLIDE := 0.4  # Segundos que resbala después de atrapar.
const SLIDE_SPEED := 3.4
const RIVAL_ERROR := 1.0  # Metros de imprecisión al apuntar.
const RIVAL_FUMBLE := 0.1  # Probabilidad de que el disco le pegue en la cara.
const CALM_POINTS := 2  # Primeros puntos sin viento.

const HOME := [Vector3(0, 0, 4.5), Vector3(0, 0, 19.0)]
const HAND_Y := 1.9

var phase := Phase.HOLD
var holder := ME
var thrower := ME
var score := [0, 0]
var pos := [Vector3(0, 0, 1.5), Vector3(0, 0, 19)]
var speed := [0.0, 0.0]
var disc: Flight
var wind := Vector3.ZERO
var wind_on := true
var clock := 0.0
var phase_at := 0.0
var throws := 0
var points := 0
var winner := ME
var reason := ""
var dive_at := [-10.0, -10.0]
var dive_dir := [Vector3.RIGHT, Vector3.RIGHT]  # Hacia dónde se lanza, sobre el piso.
var face_hit_at := -10.0
var bird := Vector3(-9, 2.4, 14)
var bird_dir := 1.0
var bird_hit_at := -10.0
var events: Array[String] = []

var _path: Array[Vector4] = []
var _goal := Vector3.ZERO
var _fumble := false
var _dead := false
var _leap_at := INF  # Momento en que quien recibe debe saltar.
var _think := 1.0
var _left := 0.0


func advance(delta: float) -> void:
	_left += delta
	while _left >= Flight.DT:
		_left -= Flight.DT
		_tick()


func throw_from(side: int, angle: float, power: float, release: Vector3, aim: float, heading: float) -> void:
	disc = Flight.throw_disc(angle, power, release, aim, wind, heading)
	thrower = side
	throws += 1
	_dead = false
	_fumble = side == ME and randf() < RIVAL_FUMBLE
	_set_phase(Phase.FLYING)
	_predict()
	events.append("lanzar")


## Rumbo base: hacia el centro de la cancha contraria, sin girar del todo.
static func heading_for(side: int, from: Vector3) -> float:
	var z := 18.0 if side == ME else 6.0
	return atan2(-from.x * 0.5, z - from.z)


## Busca fuerza y rumbo para caer cerca de un punto.
static func solve(from: Vector3, angle: float, goal: Vector3, wind_now: Vector3) -> Dictionary:
	var want := Vector2(goal.x - from.x, goal.z - from.z)
	var heading := atan2(want.x, want.y)
	var power := 0.4
	for i in 7:
		var f := Flight.throw_disc(angle, power, from, 0.0, wind_now, heading)
		while not f.landed and f.time < 6.0:
			f.step()
		var got := Vector2(f.pos.x - from.x, f.pos.z - from.z)
		heading += wrapf(atan2(want.x, want.y) - atan2(got.x, got.y), -PI, PI)
		power = clampf(power + (want.length() - got.length()) * 0.05, 0.0, 1.0)
	return {"power": power, "heading": heading}


func auto_throw(side: int, error: float) -> void:
	var angle := deg_to_rad([0.0, 20.0, -20.0, 40.0, -40.0, 65.0, -65.0].pick_random())
	var from: Vector3 = pos[side] + Vector3(0, randf_range(0.7, 1.9), 0.4 if side == ME else -0.4)
	var near := 13.8 if side == ME else 1.8
	var goal := Vector3(randf_range(-3.9, 3.9), 0, near + randf() * 8.4)
	goal += Vector3(randfn(0.0, error), 0, randfn(0.0, error))
	var s := solve(from, angle, goal, wind)
	throw_from(side, angle, s.power, from, 0.0, s.heading)


func serve() -> void:
	if phase == Phase.OVER:
		score = [0, 0]
		points = 0
		winner = RIVAL
	# Saca quien perdió el punto.
	holder = 1 - winner
	disc = null
	dive_at = [-10.0, -10.0]
	pos = [Vector3(0, 0, 1.5 if holder == ME else HOME[0].z), HOME[1]]
	roll_wind()
	_start_hold(holder)


func roll_wind() -> void:
	if not wind_on or points < CALM_POINTS:
		wind = Vector3.ZERO
	else:
		wind = Vector3(randf_range(-2.8, 2.8), 0, randf_range(-1.2, 1.2))


static func inside(side: int, p: Vector3) -> bool:
	var z0 := 0.0 if side == ME else Flight.MID
	return absf(p.x) <= Flight.COURT_HALF_W and p.z >= z0 and p.z <= z0 + Flight.MID


func _set_phase(p: Phase) -> void:
	phase = p
	phase_at = clock


func _start_hold(side: int) -> void:
	holder = side
	_think = randf_range(0.9, 1.4)
	_set_phase(Phase.HOLD)


func _tick() -> void:
	clock += Flight.DT
	_move_bird()
	speed = [0.0, 0.0]
	for side in 2:
		_slide(side)
	match phase:
		Phase.HOLD:
			_run(1 - holder, HOME[1 - holder], 3.0)
			if holder == RIVAL and clock - phase_at > _think:
				auto_throw(RIVAL, RIVAL_ERROR)
		Phase.FLYING:
			_run(thrower, HOME[thrower], 3.0)
			var r := 1 - thrower
			if clock - phase_at > REACTION[r] and not _dead:
				_run(r, _goal, RUN_SPEED[r])
			if clock >= _leap_at and not _dead:
				_leap_at = INF
				dive_at[r] = clock
				events.append("saltar")
			disc.step()
			_bird_check()
			if not _dead and _try_catch(r):
				return
			if disc.landed or disc.time > 12.0:
				_finish_point()


func _run(side: int, goal: Vector3, top: float) -> void:
	var d: Vector3 = goal - pos[side]
	d.y = 0
	if d.length() < 0.05:
		return
	pos[side] += d.limit_length(top * Flight.DT)
	speed[side] = top


## Tras atrapar en el aire, sigue resbalando hasta frenar, sin salirse de su cancha.
func _slide(side: int) -> void:
	var t: float = (clock - dive_at[side] - LEAP) / SLIDE
	if t < 0.0 or t >= 1.0:
		return
	var p: Vector3 = pos[side] + dive_dir[side] * SLIDE_SPEED * (1.0 - t) * Flight.DT
	if inside(side, p):
		pos[side] = p


## Simula el resto del vuelo y elige dónde conviene esperar el disco.
func _predict() -> void:
	_choose_goal()
	_plan_leap()


func _choose_goal() -> void:
	var f := disc.copy()
	_path.clear()
	var n := 0
	while not f.landed and f.time < 12.0:
		f.step()
		n += 1
		if n % 6 == 0 or f.landed:
			_path.append(Vector4(f.pos.x, f.pos.y, f.pos.z, f.time - disc.time))
	var r := 1 - thrower
	var here: Vector3 = pos[r]
	var fall := f.pos
	# Si va para afuera, lo deja pasar.
	if not inside(r, fall):
		_goal = here
		return
	_goal = Vector3(fall.x, 0, fall.z)
	for p in _path:
		var spot := Vector3(p.x, 0, p.z)
		if p.y <= HAND_Y and inside(r, spot) and here.distance_to(spot) <= (p.w - REACTION[r]) * RUN_SPEED[r]:
			_goal = spot
			return


## Adelanta la carrera para saltar antes de la atrapada y no después.
func _plan_leap() -> void:
	_leap_at = INF
	var r := 1 - thrower
	if not inside(r, _path[-1].x * Vector3.RIGHT + _path[-1].z * Vector3.BACK):
		return
	var f := disc.copy()
	var at: Vector3 = pos[r]
	var t := clock
	while not f.landed and f.time < 12.0:
		t += Flight.DT
		if t - phase_at > REACTION[r]:
			at = at.move_toward(_goal, RUN_SPEED[r] * Flight.DT)
		f.step()
		var how := _reach(r, at, f.pos)
		if how == Catch.NONE:
			continue
		if how == Catch.DIVE:
			_leap_at = t - LEAP
			dive_dir[r] = at.direction_to(Vector3(f.pos.x, 0, f.pos.z))
		return


static func _reach(r: int, at: Vector3, d: Vector3) -> Catch:
	var far := Vector2(d.x - at.x, d.z - at.z).length()
	if far <= REACH[r] and d.y <= 2.2:
		return Catch.STANDING
	# Solo se lanza al piso cuando el disco está por caer.
	if far <= DIVE_REACH[r] and d.y <= 0.45:
		return Catch.DIVE
	return Catch.NONE


func _try_catch(r: int) -> bool:
	if not inside(r, _path[-1].x * Vector3.RIGHT + _path[-1].z * Vector3.BACK):
		return false
	if _reach(r, pos[r], disc.pos) == Catch.NONE:
		return false
	if r == RIVAL and _fumble:
		_dead = true
		face_hit_at = clock
		disc.vel = Vector3(randf_range(-1.5, 1.5), 3.5, 1.5)
		events.append("cara")
		return false
	disc = null
	events.append("atrapar")
	_start_hold(r)
	return true


func _finish_point() -> void:
	var r := 1 - thrower
	var p := disc.pos
	if inside(r, p) or _dead:
		winner = thrower
		reason = "cara" if _dead else "piso"
	else:
		winner = r
		var gone := p.z if thrower == ME else Flight.COURT_LEN - p.z
		if gone < Flight.MID:
			reason = "corto"
		elif gone > Flight.COURT_LEN:
			reason = "largo"
		else:
			reason = "derecha" if p.x > 0 else "izquierda"
	score[winner] += 1
	points += 1
	events.append("punto" if winner == ME else "caer")
	_set_phase(Phase.OVER if score[winner] >= WIN_SCORE else Phase.POINT)


func _move_bird() -> void:
	if clock - bird_hit_at < 1.0:
		bird.y += Flight.DT * 6.0
		return
	bird.x += bird_dir * Flight.DT * 2.6
	if absf(bird.x) > 10.0 or bird.y > 5.0:
		bird_dir = -1.0 if randf() < 0.5 else 1.0
		bird = Vector3(-9.5 * bird_dir, randf_range(1.2, 3.0), randf_range(9.0, 16.0))


func _bird_check() -> void:
	if clock - bird_hit_at > 1.5 and disc.pos.distance_to(bird) < 0.65:
		bird_hit_at = clock
		disc.vel = Vector3(bird_dir * 2.0, 2.0, disc.vel.z * 0.5)
		events.append("cuac")
		_predict()
