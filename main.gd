extends Node2D
## Muestra el partido y convierte el trazo del dedo en un lanzamiento. Las reglas viven en rally.gd.

const FONT := preload("res://fonts/lilita.woff2")
const W := 720.0
const H := 1280.0
const FOCAL := 900.0
const PITCH := 0.21
const DISC_R := 0.34
const CAM_OFFSET := Vector3(0, 4.6, -5.4)
const HAND_AHEAD := 0.4
const LIE_DOWN := 0.35  # Segundos en el piso tras atrapar lanzándose.
const GET_UP := 0.4

const INK := Color("2b2440")
const SKY := Color("6bc7ed")
const GRASS := Color("4fa36a")
const GRASS_DARK := Color("3d8758")
const CLAY := Color("dd6b45")
const CLAY_LIGHT := Color("ee8a5b")
const CREAM := Color("fff6df")
const YELLOW := Color("ffd23f")
const SKIN := Color("f2b98a")
const SKIN_2 := Color("a9683f")

const HINTS := [
	"Pon el dedo y arrastra sin soltar",
	"Línea más larga = más fuerza",
	"Tu personaje corre y atrapa solo",
	"Inclina la línea para que curve",
	"Lanza lejos del rival",
	"Empieza más arriba o más abajo",
]

const HELP := [
	"Línea más larga = más fuerza",
	"Empieza a un lado para apuntar hacia ahí",
	"Inclina la línea para que curve",
	"Tu personaje corre y atrapa solo",
	"Si cae en la cancha rival, punto tuyo",
]
const HELP_OPEN := Rect2(262, 24, 96, 96)
const HELP_PLAY := Rect2(180, 1044, 360, 100)

# Control: el inicio del trazo es la mano; el largo da la fuerza y la dirección, la inclinación.
const MIN_LINE := 50.0
const FULL_LINE := 330.0
const LIFT_JITTER := 0.06  # Ignora lo que se mueva el dedo justo al levantarlo.
const PREVIEW := 0.5  # Parte del vuelo que se muestra antes de soltar. Bajar para hacerlo más difícil.

var rally := Rally.new()
var clock := 0.0
var cam := CAM_OFFSET + Vector3(0, 0, 1.5)
var stroke := PackedVector2Array()
var stroke_times := PackedFloat64Array()
var finger := -1
var trail: Array[Vector3] = []
var my_trail: Array[Vector3] = []
var my_throws := 0
var message := ""
var detail := ""
var message_at := -10.0
var spin := 0.0
var bits: Array[Dictionary] = []
var sounds: Sounds
var help := true  # Se muestra al abrir el juego; el partido espera mientras tanto.
var help_at := 0.0


func _ready() -> void:
	randomize()
	sounds = Sounds.new()
	add_child(sounds)


func _my_turn() -> bool:
	return rally.phase == Rally.Phase.HOLD and rally.holder == Rally.ME


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		finger = -1
		stroke.clear()


# --- Entrada ---------------------------------------------------------------

func _seconds() -> float:
	return Time.get_ticks_usec() / 1e6


func _input(raw: InputEvent) -> void:
	var event := make_input_local(raw)
	if event is InputEventScreenTouch:
		if help:
			if event.pressed and HELP_PLAY.has_point(event.position):
				help = false
			return
		if event.pressed and finger == -1:
			if HELP_OPEN.has_point(event.position):
				help = true
				help_at = clock
				return
			if Rect2(20, 24, 200, 96).has_point(event.position):
				if _my_turn():
					rally.wind_on = not rally.wind_on
					rally.points = maxi(rally.points, Rally.CALM_POINTS)
					rally.roll_wind()
				return
			var waited := rally.clock - rally.phase_at
			if (rally.phase == Rally.Phase.POINT and waited > 0.5) or (rally.phase == Rally.Phase.OVER and waited > 1.0):
				_next_point()
			elif _my_turn():
				finger = event.index
				stroke = PackedVector2Array([event.position])
				stroke_times = PackedFloat64Array([_seconds()])
		elif not event.pressed and event.index == finger:
			finger = -1
			if event.canceled:
				stroke.clear()
			else:
				_drop_jitter()
				_release()
	elif event is InputEventScreenDrag and event.index == finger:
		if stroke[-1].distance_to(event.position) > 1.0:
			stroke.append(event.position)
			stroke_times.append(_seconds())


func _drop_jitter() -> void:
	var now := _seconds()
	# Solo si el dedo estaba quieto antes: un trazo rápido se respeta completo.
	var keep := stroke.size()
	while keep > 1 and now - stroke_times[keep - 1] < LIFT_JITTER:
		keep -= 1
	if stroke[keep - 1].distance_to(stroke[-1]) < 25.0:
		stroke.resize(keep)
		stroke_times.resize(keep)


func _shot() -> Dictionary:
	if stroke.size() < 2:
		return {}
	var start := stroke[0]
	var d := stroke[-1] - start
	var length := d.length()
	if length < MIN_LINE:
		return {}
	if d.x < 0.0:
		d = -d
	var angle := atan2(d.y, d.x)
	if absf(angle) < deg_to_rad(5):
		angle = 0.0
	elif absf(angle) > deg_to_rad(84):
		angle = PI / 2 * signf(angle)
	# La mano se mide desde la vista fija detrás de ti, aunque la cámara aún se esté acomodando.
	var me: Vector3 = rally.pos[Rally.ME]
	var hand := _unproject_from(start, CAM_OFFSET, HAND_AHEAD)
	hand.x = clampf(hand.x, -1.7, 1.7)
	hand.y = clampf(hand.y, 0.15, 2.6)
	return {
		"angle": angle,
		"power": clampf((length - MIN_LINE) / (FULL_LINE - MIN_LINE), 0.0, 1.0),
		"hand": hand + me,
		"aim": hand.x / 1.7,
		"heading": Rally.heading_for(Rally.ME, me),
	}


func _release() -> void:
	var s := _shot()
	stroke.clear()
	if s.is_empty() or not _my_turn():
		return
	my_throws += 1
	message = ""
	rally.throw_from(Rally.ME, s.angle, s.power, s.hand, s.aim, s.heading)


# --- Partido ---------------------------------------------------------------

func _next_point() -> void:
	rally.serve()
	message = ""
	trail = []


func _process(delta: float) -> void:
	delta = minf(delta, 0.05)
	# El área de juego queda centrada; el cielo y la cancha cubren lo que sobre.
	position = (get_viewport_rect().size - Vector2(W, H)) * 0.5
	clock += delta
	if help:
		_move_camera(delta)
		queue_redraw()
		return
	rally.advance(delta)
	for e in rally.events:
		_react(e)
	rally.events.clear()
	if rally.phase == Rally.Phase.POINT and rally.clock - rally.phase_at > 2.6:
		_next_point()
	if rally.phase == Rally.Phase.FLYING:
		spin += delta * 22.0
		if trail.is_empty() or trail[-1].distance_to(rally.disc.pos) > 0.25:
			trail.append(rally.disc.pos)
	_move_camera(delta)
	for side in 2:
		# Polvo mientras resbala.
		var slid: float = rally.clock - rally.dive_at[side] - Rally.LEAP
		if slid > 0.0 and slid < Rally.SLIDE and randf() < delta * 40.0:
			_burst(rally.pos[side], CLAY_LIGHT, 1)
	for b in bits:
		b.vel.y -= 5.0 * delta
		b.pos += b.vel * delta
		b.life -= delta
	bits = bits.filter(func(b: Dictionary) -> bool: return b.life > 0.0)
	queue_redraw()


func _move_camera(delta: float) -> void:
	var goal: Vector3 = rally.pos[Rally.ME] + CAM_OFFSET
	if finger == -1 and not _my_turn():
		goal.x *= 0.75
	cam = cam.lerp(goal, 1.0 - exp(-(8.0 if _my_turn() else 4.0) * delta))


func _react(e: String) -> void:
	match e:
		"lanzar":
			trail = []
			sounds.play("lanzar")
		"saltar":
			sounds.play("lanzar")
			var jumper := 1 - rally.thrower
			_burst(rally.pos[jumper], CLAY_LIGHT, 8)
		"atrapar":
			sounds.play("atrapar")
			var side := rally.holder
			if rally.clock - rally.dive_at[side] < Rally.LEAP + 0.1:
				_burst(rally.pos[side], CLAY_LIGHT, 12)
				_say("¡Qué atrapada!" if side == Rally.ME else "¡Se lanzó!", "")
			_keep_my_trail(1 - side)
		"cara":
			sounds.play("boing")
			_burst(rally.disc.pos, YELLOW, 12)
			_say("¡En la cara!", "")
		"cuac":
			sounds.play("cuac")
			_burst(rally.bird, CREAM, 14)
			_say("¡Cuac!", "")
		"punto", "caer":
			sounds.play("diana" if e == "punto" else "caer")
			_burst(rally.disc.pos, YELLOW if e == "punto" else CLAY_LIGHT, 16)
			_keep_my_trail(rally.thrower)
			_say_point()


func _keep_my_trail(side: int) -> void:
	if side == Rally.ME:
		my_trail = trail


func _say(big: String, small: String) -> void:
	message = big
	detail = small
	message_at = clock


func _say_point() -> void:
	var mine := rally.winner == Rally.ME
	var why := ""
	match rally.reason:
		"piso": why = "El rival no llegó" if mine else "No alcanzaste a llegar"
		"cara": why = "Le rebotó en la cara"
		_:
			if mine:
				why = "El rival la tiró afuera"
			elif rally.reason == "corto":
				why = "Se quedó corto: haz la línea más larga"
			elif rally.reason == "largo":
				why = "Se pasó: haz la línea más corta"
			else:
				why = "Tu disco salió por la " + rally.reason
	if rally.phase == Rally.Phase.OVER:
		_say("¡Ganaste!" if mine else "Ganó el rival", "Toca para jugar otra vez")
	else:
		_say("¡Punto tuyo!" if mine else "Punto del rival", why)


func _burst(at: Vector3, color: Color, n: int) -> void:
	for i in n:
		bits.append({
			"pos": at, "color": color, "life": randf_range(0.5, 1.2),
			"vel": Vector3(randf_range(-2.5, 2.5), randf_range(1, 4), randf_range(-1, 1)),
		})


# --- Cámara ----------------------------------------------------------------

func _p(w: Vector3) -> Vector2:
	var r := w - cam
	var depth := maxf(r.z * cos(PITCH) - r.y * sin(PITCH), 0.5)
	var up := r.y * cos(PITCH) + r.z * sin(PITCH)
	return Vector2(W * 0.5 + r.x * FOCAL / depth, H * 0.5 - up * FOCAL / depth)


func _scale_at(w: Vector3) -> float:
	var r := w - cam
	return FOCAL / maxf(r.z * cos(PITCH) - r.y * sin(PITCH), 0.5)


func _seen(w: Vector3) -> bool:
	return w.z > cam.z + 1.5


func _unproject_from(s: Vector2, eye: Vector3, z: float) -> Vector3:
	var x := (s.x - W * 0.5) / FOCAL
	var y := (H * 0.5 - s.y) / FOCAL
	var ray := Vector3(x, y * cos(PITCH) - sin(PITCH), cos(PITCH) + y * sin(PITCH))
	return eye + ray * ((z - eye.z) / ray.z)


# --- Dibujo ----------------------------------------------------------------

func _draw() -> void:
	_draw_background()
	_draw_court()
	if _my_turn():
		_draw_trail(my_trail, 0.4)
	_draw_sock()
	# De lejos a cerca.
	var things := [
		[rally.pos[Rally.RIVAL].z, _draw_rival],
		[rally.pos[Rally.ME].z, _draw_player],
		[rally.bird.z, _draw_bird],
	]
	if rally.disc:
		_draw_shadow(rally.disc.pos, 0.36)
		things.append([rally.disc.pos.z, _draw_flying_disc])
	_draw_shadow(rally.bird, 0.3)
	things.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	for t in things:
		t[1].call()
	for b in bits:
		if _seen(b.pos):
			draw_circle(_p(b.pos), maxf(2.0, _scale_at(b.pos) * 0.07), b.color)
	if help:
		_draw_hud()
		_draw_help()
		return
	_draw_stroke()
	_draw_hud()


func _draw_background() -> void:
	draw_rect(Rect2(-position, Vector2(W, H) + position * 2.0), SKY)
	draw_circle(Vector2(585, 210), 74, Color("ffe58a"))
	draw_circle(Vector2(585, 210), 56, YELLOW)
	for i in 4:
		var x := fposmod(i * 260.0 + clock * (6.0 + rally.wind.x * 7.0), W + 300.0) - 150.0
		var y := 170.0 + (i % 3) * 62.0
		for c in [Vector3(0, 0, 34), Vector3(36, 6, 28), Vector3(-36, 8, 26), Vector3(8, -18, 26)]:
			draw_circle(Vector2(x + c.x, y + c.y), c.z, CREAM)
	var base := _p(Vector3(0, 0, 60)).y
	for i in range(-12, 21):
		draw_circle(Vector2(i * 95.0 - 20.0, base + 30.0), 92.0 + 22.0 * sin(i * 2.3), Color("7cc08a"))
	draw_rect(Rect2(-position.x, base, W + position.x * 2.0, H - base + position.y), GRASS)
	# Público detrás del seto
	var hop := 0.35 if rally.phase >= Rally.Phase.POINT else 0.06
	for i in 17:
		var at := Vector3(-9.6 + i * 1.2, 1.35 + absf(sin(clock * 7.0 + i * 1.7)) * hop, 29)
		var s := _scale_at(at)
		var c: Color = [Color("7b5cd6"), Color("f25f5c"), YELLOW, Color("2ec4b6"), CREAM][i % 5]
		draw_circle(_p(at - Vector3(0, 0.6, 0)), s * 0.42, c)
		draw_circle(_p(at), s * 0.3, SKIN if i % 3 else SKIN_2)
		draw_circle(_p(at + Vector3(-0.1, 0.03, 0)), s * 0.045, INK)
		draw_circle(_p(at + Vector3(0.1, 0.03, 0)), s * 0.045, INK)
	var l := _p(Vector3(-60, 0.95, 28))
	var r := _p(Vector3(60, 0, 28))
	draw_rect(Rect2(l, r - l), GRASS_DARK)


func _quad(x0: float, x1: float, z0: float, z1: float, c: Color) -> void:
	# Recorta lo que queda detrás de la cámara.
	z0 = maxf(z0, cam.z + 2.2)
	if z1 <= z0:
		return
	draw_colored_polygon(PackedVector2Array([
		_p(Vector3(x0, 0, z0)), _p(Vector3(x1, 0, z0)), _p(Vector3(x1, 0, z1)), _p(Vector3(x0, 0, z1))]), c)


func _draw_court() -> void:
	var w := Flight.COURT_HALF_W
	var far := Flight.COURT_LEN
	_quad(-w - 1.2, w + 1.2, -3.0, far + 1.2, Color("c25636"))
	_quad(-w, w, 0, Flight.MID, CLAY)
	_quad(-w, w, Flight.MID, far, CLAY_LIGHT)
	for x in [-w, w]:
		_quad(x - 0.06, x + 0.06, 0, far, CREAM)
	for z in [0.0, Flight.MID, far]:
		_quad(-w, w, z - 0.07, z + 0.07, CREAM)


func _ring(c: Vector3, r: float, color: Color) -> void:
	if c.z - r < cam.z + 1.5:
		return
	var pts := PackedVector2Array()
	for i in 28:
		var a := TAU * i / 28.0
		pts.append(_p(c + Vector3(cos(a) * r, 0, sin(a) * r)))
	draw_colored_polygon(pts, color)


func _draw_shadow(at: Vector3, r: float) -> void:
	_ring(Vector3(at.x, 0, at.z), r, Color(INK, 0.35))


func _draw_trail(points: Array[Vector3], alpha: float) -> void:
	for i in range(0, points.size(), 2):
		if _seen(points[i]):
			draw_circle(_p(points[i]), maxf(1.5, _scale_at(points[i]) * 0.045), Color(CREAM, alpha))


func _draw_flying_disc() -> void:
	var disc := rally.disc
	if not _seen(disc.pos):
		return
	for i in range(maxi(0, trail.size() - 26), trail.size()):
		if not _seen(trail[i]):
			continue
		var k := 1.0 - (trail.size() - i) / 26.0
		draw_circle(_p(trail[i]), maxf(1.0, _scale_at(trail[i]) * 0.09 * k), Color(CREAM, 0.7 * k))
	_draw_disc(disc.pos, disc.normal)


func _draw_disc(at: Vector3, n: Vector3) -> void:
	var u := n.cross(Vector3.FORWARD if absf(n.z) < 0.9 else Vector3.RIGHT).normalized()
	var v := n.cross(u)
	var rim := PackedVector2Array()
	var face := PackedVector2Array()
	var seen_top := (cam - at).dot(n) > 0.0
	for i in 24:
		var a := TAU * i / 24.0
		var e := u * cos(a) + v * sin(a)
		rim.append(_p(at + e * DISC_R + n * 0.045))
		rim.append(_p(at + e * DISC_R - n * 0.045))
		face.append(_p(at + e * DISC_R * 0.8 + n * (0.045 if seen_top else -0.045)))
	var hull := Geometry2D.convex_hull(rim)
	draw_colored_polygon(hull, YELLOW)
	draw_polyline(hull, INK, maxf(1.5, _scale_at(at) * 0.02), true)
	draw_polyline(face, Color("f08a24"), maxf(1.0, _scale_at(at) * 0.02), true)
	for k in 2:
		var a := spin + PI * k
		draw_circle(_p(at + (u * cos(a) + v * sin(a)) * DISC_R * 0.5), maxf(1.0, _scale_at(at) * 0.035), INK)


func _hose(points: Array, width: float, color: Color) -> void:
	var pts := PackedVector2Array(points)
	draw_polyline(pts, color, width, true)
	for p in pts:
		draw_circle(p, width * 0.5, color)


func _bend(a: Vector2, b: Vector2, out: Vector2) -> Array:
	var pts := []
	for i in 9:
		var t := i / 8.0
		pts.append(a.lerp(b, t) + out * sin(PI * t))
	return pts


## Postura del clavado: salta estirado hacia el disco, resbala y se levanta.
## down: 0 = de pie, 1 = acostado. at y lean: origen y giro de la figura en pantalla.
func _dive_pose(side: int, s: float) -> Dictionary:
	var foot: Vector3 = rally.pos[side]
	var base := _p(foot)
	var t: float = rally.clock - rally.dive_at[side]
	var up_at := Rally.LEAP + LIE_DOWN
	if t < 0.0 or t >= up_at + GET_UP:
		return {"down": 0.0, "lean": 0.0, "at": base, "leaping": false}
	var down := smoothstep(0.0, Rally.LEAP * 0.7, t) * (1.0 - smoothstep(up_at, up_at + GET_UP, t))
	var dir: Vector3 = rally.dive_dir[side]
	var flat := _p(foot + dir) - base
	# Siempre cae algo de lado, para que se lea aunque el disco venga de frente.
	var lean := clampf(absf(Vector2.UP.angle_to(flat)), 1.1, 1.9) * (1.0 if dir.x >= 0.0 else -1.0)
	var hop := sin(PI * clampf(t / Rally.LEAP, 0.0, 1.0)) * 0.45 * s
	return {
		"down": down, "lean": lean * down, "leaping": t < Rally.LEAP,
		"at": base - Vector2(0, hop + 0.2 * s * down),
	}


## Pasa un punto de la pantalla a las coordenadas de la figura inclinada.
func _to_figure(pose: Dictionary, screen: Vector2) -> Vector2:
	return (screen - pose.at).rotated(-pose.lean)


## Rayas de velocidad detrás de quien salta, en coordenadas de la figura.
func _draw_dash(s: float, alpha: float) -> void:
	for i in 4:
		var x := (i - 1.5) * 0.24 * s
		var y := (0.2 + 0.12 * (i % 2)) * s
		draw_line(Vector2(x, y), Vector2(x, y + (0.75 - 0.2 * (i % 2)) * s), Color(CREAM, 0.8 * alpha), 0.06 * s, true)


## Disco en la mano: sigue el brazo estirado y vuelve a su lugar al levantarse.
func _draw_held_disc(pose: Dictionary, hand: Vector2, foot: Vector3, rest: Vector3, n: Vector3) -> void:
	var at := foot + rest
	if pose.down > 0.0:
		var grip := _unproject_from(pose.at + hand.rotated(pose.lean), cam, at.z)
		at = at.lerp(grip, pose.down)
	_draw_disc(at, n)


func _draw_player() -> void:
	var foot: Vector3 = rally.pos[Rally.ME]
	_ring(foot, 0.5, Color(INK, 0.3))
	var s := _scale_at(foot)
	var base := _p(foot)
	var pose := _dive_pose(Rally.ME, s)
	var down: float = pose.down
	draw_set_transform(pose.at, pose.lean)
	if pose.leaping:
		_draw_dash(s, down)
	var o := Vector2.ZERO
	var running: bool = rally.speed[Rally.ME] > 0.0 and down == 0.0
	var run := sin(clock * 16.0) * 0.16 * s if running else 0.0
	var sway := sin(clock * (16.0 if running else 2.4)) * 0.03 * s
	var hip := o + Vector2(sway, -0.62 * s)
	var neck := o + Vector2(sway * 2.0, -1.2 * s)
	var stretched := neck + Vector2(0.2, -0.8) * s
	var hand := (o + Vector2(0.62 * s, -0.75 * s)).lerp(stretched, down)
	var s2 := _shot() if finger != -1 else {}
	var receiving := rally.phase == Rally.Phase.FLYING and rally.thrower == Rally.RIVAL
	if not s2.is_empty():
		hand = _to_figure(pose, _p(s2.hand))
	elif receiving:
		hand = neck + (_to_figure(pose, _p(rally.disc.pos)) - neck).limit_length(0.85 * s)
	elif rally.phase == Rally.Phase.FLYING and rally.disc.time < 0.5:
		hand = neck + Vector2(0.3, -0.7) * s
	_hose([hip + Vector2(-0.13 * s, 0), o + Vector2(-0.24 * s, -maxf(run, 0.0))], 0.15 * s, SKIN)
	_hose([hip + Vector2(0.13 * s, 0), o + Vector2(0.24 * s, minf(run, 0.0))], 0.15 * s, SKIN)
	draw_circle(o + Vector2(-0.26 * s, -maxf(run, 0.0)), 0.12 * s, CREAM)
	draw_circle(o + Vector2(0.26 * s, minf(run, 0.0)), 0.12 * s, CREAM)
	_hose([hip, hip + Vector2(0, -0.04 * s)], 0.5 * s, INK)
	_hose([hip + Vector2(0, -0.1 * s), neck + Vector2(0, 0.14 * s)], 0.52 * s, Color("7b5cd6"))
	_text("1", (hip + neck) * 0.5 + Vector2(0, 0.12 * s), int(0.34 * s), CREAM)
	var free_hand := (hip + Vector2(-0.42 * s, 0)).lerp(neck + Vector2(-0.3, -0.7) * s, down)
	_hose(_bend(neck + Vector2(-0.22 * s, 0.14 * s), free_hand, Vector2(-0.12 * s, 0)), 0.12 * s, SKIN)
	_hose(_bend(neck + Vector2(0.22 * s, 0.14 * s), hand, Vector2(0.05 * s, 0.1 * s)), 0.12 * s, SKIN)
	draw_circle(hand, 0.1 * s, SKIN)
	var head := neck + Vector2(sway, -0.22 * s)
	draw_circle(head, 0.29 * s, Color("5a3422"))
	draw_circle(head + Vector2(-0.28 * s, 0.03 * s), 0.07 * s, SKIN)
	draw_circle(head + Vector2(0.28 * s, 0.03 * s), 0.07 * s, SKIN)
	_hose([head + Vector2(-0.25 * s, -0.06 * s), head + Vector2(0.25 * s, -0.06 * s)], 0.08 * s, Color("f25f5c"))
	draw_set_transform(Vector2.ZERO)
	if _my_turn() and s2.is_empty():
		_draw_held_disc(pose, hand, foot, Vector3(0.62, 0.8, 0.1), Vector3(0, 0.97, -0.24))


func _draw_rival() -> void:
	var hurt := rally.clock - rally.face_hit_at < 1.5
	var foot: Vector3 = rally.pos[Rally.RIVAL]
	if not _seen(foot):
		return
	_ring(foot, 0.5, Color(INK, 0.3))
	var s := _scale_at(foot) * 1.15
	var base := _p(foot)
	var pose := _dive_pose(Rally.RIVAL, s)
	var down: float = pose.down
	draw_set_transform(pose.at, pose.lean)
	if pose.leaping:
		_draw_dash(s, down)
	var o := Vector2.ZERO
	var holding := rally.phase == Rally.Phase.HOLD and rally.holder == Rally.RIVAL
	var running: bool = rally.speed[Rally.RIVAL] > 0.0 and down == 0.0
	var run := sin(clock * 16.0) * 0.16 * s if running and not hurt else 0.0
	var lean := sin(clock * 24.0) * 0.12 * s if hurt else sin(clock * 3.0) * 0.04 * s
	var hip := o + Vector2(0, -0.6 * s)
	var neck := o + Vector2(lean, -1.15 * s)
	_hose([hip, o + Vector2(-0.2 * s + run, 0)], 0.14 * s, SKIN_2)
	_hose([hip, o + Vector2(0.2 * s - run, 0)], 0.14 * s, SKIN_2)
	_hose([hip, neck + Vector2(0, 0.12 * s)], 0.48 * s, Color("2ec4b6"))
	var panic := rally.phase == Rally.Phase.FLYING and rally.thrower == Rally.ME
	var lift := (-0.45 + 0.1 * sin(clock * 20.0)) * s if panic else 0.45 * s
	for d in [-1.0, 1.0]:
		var shoulder := neck + Vector2(d * 0.2 * s, 0.14 * s)
		var palm := (shoulder + Vector2(d * 0.38 * s, lift)).lerp(neck + Vector2(d * 0.2, -0.85) * s, down)
		_hose(_bend(shoulder, palm, Vector2(d * 0.1 * s, 0)), 0.11 * s, SKIN_2)
	var head := neck + Vector2(lean * 0.5, -0.24 * s)
	draw_circle(head, 0.32 * s, SKIN_2)
	draw_circle(head + Vector2(0, -0.27 * s), 0.17 * s, INK)
	var look := Vector2(0, 0.3)
	if rally.disc:
		look = (_to_figure(pose, _p(rally.disc.pos)) - head).limit_length(1.0)
	for d in [-1.0, 1.0]:
		var eye := head + Vector2(d * 0.12 * s, -0.02 * s)
		if hurt:
			for q in [-1.0, 1.0]:
				draw_line(eye + Vector2(-0.07, -0.07 * q) * s, eye + Vector2(0.07, 0.07 * q) * s, INK, 0.04 * s)
		else:
			draw_circle(eye, 0.1 * s, Color.WHITE)
			draw_circle(eye + look * 0.045 * s, 0.05 * s, INK)
	draw_circle(head + Vector2(0, 0.17 * s), (0.09 if panic or hurt else 0.04) * s, INK)
	draw_set_transform(Vector2.ZERO)
	if holding:
		# Balancea el disco antes de lanzarlo.
		var rest := Vector3(-0.75, 1.0 + 0.25 * sin(clock * 9.0), -0.2)
		_draw_held_disc(pose, neck + Vector2(0, -0.9 * s), foot, rest, Vector3(0, 0.95, -0.3))


func _draw_bird() -> void:
	var bird := rally.bird
	if not _seen(bird):
		return
	var s := _scale_at(bird) * 1.3
	var o := _p(bird) + Vector2(0, sin(clock * 6.0) * 0.06 * s)
	var d := rally.bird_dir
	var flap := sin(clock * (40.0 if rally.clock - rally.bird_hit_at < 1.0 else 13.0))
	draw_circle(o, 0.25 * s, CREAM)
	draw_circle(o + Vector2(d * 0.24, -0.16) * s, 0.16 * s, CREAM)
	draw_colored_polygon(PackedVector2Array([
		o + Vector2(d * 0.36, -0.22) * s, o + Vector2(d * 0.6, -0.12) * s, o + Vector2(d * 0.36, -0.06) * s]), Color("f08a24"))
	draw_circle(o + Vector2(d * 0.28, -0.2) * s, 0.04 * s, INK)
	draw_colored_polygon(PackedVector2Array([
		o + Vector2(-0.16, -0.05) * s, o + Vector2(0.14, -0.05) * s, o + Vector2(-d * 0.12, -0.05 - 0.45 * flap - 0.06) * s]), Color("b9c4d6"))


func _draw_sock() -> void:
	var base := Vector3(6.1, 0, 13)
	var s := _scale_at(base)
	var top := _p(base + Vector3(0, 2.8, 0))
	draw_line(_p(base), top, CREAM, 0.09 * s)
	var force := clampf(rally.wind.length() / 3.0, 0.0, 1.0)
	var dir := Vector2(signf(rally.wind.x) * force, 1.05 - force).normalized() if rally.wind.length() > 0.2 else Vector2.DOWN
	for i in 5:
		var wob := Vector2(0, sin(clock * 7.0 - i) * 0.05 * s * force)
		draw_line(top + dir * i * 0.27 * s + wob, top + dir * (i + 1) * 0.27 * s + wob,
			Color("f25f5c") if i % 2 == 0 else CREAM, (0.34 - i * 0.04) * s)


func _draw_stroke() -> void:
	if _my_turn() and finger == -1 and my_throws < 3:
		# Demostración: apoyar, arrastrar y soltar.
		var t := clampf((fmod(clock, 2.6) - 0.4) / 1.1, 0.0, 1.0)
		var a := Vector2(360, 930)
		var b := a.lerp(Vector2(560, 930), t)
		draw_line(a, b, INK, 22.0)
		draw_line(a, b, YELLOW, 13.0)
		draw_circle(b, 26, CREAM)
		draw_arc(b, 26, 0, TAU, 32, INK, 4.0)
	if finger == -1 or stroke.is_empty():
		return
	var a := stroke[0]
	var s := _shot()
	draw_arc(a, FULL_LINE, 0, TAU, 72, Color(CREAM, 0.25), 3.0)
	if s.is_empty():
		draw_circle(a, 22, YELLOW)
		draw_arc(a, 22, 0, TAU, 32, INK, 4.0)
		return
	var tip := a + (stroke[-1] - a).limit_length(FULL_LINE)
	draw_line(a, tip, INK, 26.0)
	draw_line(a, tip, YELLOW.lerp(Color("f25f5c"), s.power), 16.0)
	draw_circle(a, 17, CREAM)
	draw_arc(a, 17, 0, TAU, 32, INK, 4.0)
	_draw_preview(s)


func _draw_preview(s: Dictionary) -> void:
	var ghost := Flight.throw_disc(s.angle, s.power, s.hand, s.aim, rally.wind, s.heading)
	var dots: Array[Vector3] = []
	var i := 0
	while not ghost.landed and i < 600:
		ghost.step()
		i += 1
		if i % 7 == 0:
			dots.append(ghost.pos)
	var shown := int(dots.size() * PREVIEW)
	for k in shown:
		var fade := 1.0 if PREVIEW >= 1.0 else clampf((shown - k) / 4.0, 0.25, 1.0)
		var size := clampf(_scale_at(dots[k]) * 0.055, 3.0, 8.0)
		draw_circle(_p(dots[k]), size + 2.0, Color(INK, 0.6 * fade))
		draw_circle(_p(dots[k]), size, Color(CREAM, fade))
	if PREVIEW >= 1.0:
		var good := Rally.inside(Rally.RIVAL, ghost.pos)
		var c := Color("35d07f") if good else Color("f25f5c")
		var pulse := 0.85 + 0.08 * sin(clock * 9.0)
		_ring(ghost.pos, pulse, INK)
		_ring(ghost.pos, pulse - 0.16, c)
		_ring(ghost.pos, 0.2, CREAM)


func _text(t: String, center: Vector2, size: int, color: Color, outline := 0) -> void:
	var width := FONT.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var at := center - Vector2(width * 0.5, 0)
	if outline:
		draw_string_outline(FONT, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, outline, INK)
	draw_string(FONT, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func _pill(r: Rect2, c: Color) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = c
	box.set_corner_radius_all(26)
	draw_style_box(box, r)


func _draw_hud() -> void:
	_pill(Rect2(20, 24, 200, 96), INK)
	var c := Vector2(64, 72)
	draw_circle(c, 32, Color("453b63"))
	if rally.wind.length() > 0.2:
		# La flecha se lee como un mapa: arriba es hacia el rival.
		var d := Vector2(rally.wind.x, -rally.wind.z).normalized()
		draw_line(c - d * 20, c + d * 12, YELLOW, 8.0)
		draw_colored_polygon(PackedVector2Array([c + d * 27, c + d * 7 + d.orthogonal() * 14, c + d * 7 - d.orthogonal() * 14]), YELLOW)
	_text("Viento", Vector2(156, 62), 26, Color("c9bfe8"))
	_text("%.1f m/s" % rally.wind.length() if rally.wind_on else "apagado", Vector2(156, 98), 27, CREAM)
	draw_circle(HELP_OPEN.get_center(), 38, INK)
	_text("?", HELP_OPEN.get_center() + Vector2(0, 17), 48, YELLOW)
	_pill(Rect2(400, 24, 300, 96), INK)
	draw_circle(Vector2(430, 72), 11, Color("7b5cd6"))
	draw_circle(Vector2(670, 72), 11, Color("2ec4b6"))
	_text("Tú", Vector2(485, 54), 24, Color("c9bfe8"))
	_text("Rival", Vector2(615, 54), 24, Color("c9bfe8"))
	_text(str(rally.score[Rally.ME]), Vector2(485, 106), 52, YELLOW)
	_text(str(rally.score[Rally.RIVAL]), Vector2(615, 106), 52, CREAM)
	_text("a %d" % Rally.WIN_SCORE, Vector2(550, 88), 26, Color("c9bfe8"))
	var age := clock - message_at
	if help:
		return
	if message != "" and finger == -1 and (rally.phase >= Rally.Phase.POINT or age < 1.1):
		var pop := 1.0 + 0.35 * exp(-7.0 * age) * cos(16.0 * age)
		_text(message, Vector2(360, 330), int(80 * pop), YELLOW, 20)
		if detail != "":
			_text(detail, Vector2(360, 386), 34, CREAM, 12)
	elif _my_turn() and finger == -1:
		_text("Te toca lanzar", Vector2(360, 330), 48, CREAM, 14)
	if _my_turn() and finger == -1 and my_throws < HINTS.size():
		_text(HINTS[my_throws], Vector2(360, 1240), 36, CREAM, 14)
	if finger != -1:
		var s := _shot()
		var bar := Rect2(130, 330, 460, 40)
		_pill(bar.grow(8), INK)
		if s.is_empty():
			_text("Arrastra para lanzar", Vector2(360, 306), 44, CREAM, 14)
		else:
			_text("Fuerza %d%%" % roundi(s.power * 100), Vector2(360, 306), 54, YELLOW, 16)
			_pill(Rect2(bar.position, Vector2(maxf(40.0, bar.size.x * s.power), 40)), YELLOW.lerp(Color("f25f5c"), s.power))
			_text("Suelta para lanzar", Vector2(360, 424), 34, CREAM, 12)


# --- Cómo se juega ---------------------------------------------------------

func _draw_help() -> void:
	draw_rect(Rect2(-position, Vector2(W, H) + position * 2.0), Color(INK, 0.7))
	_pill(Rect2(32, 142, 656, 1036), INK)
	_pill(Rect2(40, 150, 640, 1020), CREAM)
	_text("Cómo se juega", Vector2(360, 226), 58, INK)
	_draw_help_demo()
	_text("Arrastra el dedo y suelta para lanzar", Vector2(360, 630), 32, INK)
	for i in HELP.size():
		var y := 694.0 + i * 70.0
		_draw_help_icon(i, Vector2(108, y))
		draw_string(FONT, Vector2(166, y + 10), HELP[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 27, INK)
	_pill(HELP_PLAY.grow(6), INK)
	_pill(HELP_PLAY, YELLOW)
	_text("¡A jugar!", HELP_PLAY.get_center() + Vector2(0, 17), 50, INK)


## Minicancha animada: el dedo dibuja la línea, suelta y el disco vuela al otro lado.
func _draw_help_demo() -> void:
	_pill(Rect2(72, 256, 576, 324), GRASS)
	draw_colored_polygon(PackedVector2Array([
		Vector2(130, 560), Vector2(590, 560), Vector2(500, 290), Vector2(220, 290)]), CLAY)
	draw_line(Vector2(187, 390), Vector2(533, 390), CREAM, 5.0)
	var t := fmod(clock - help_at, 3.4)
	var drag := smoothstep(0.3, 1.3, t)
	var fly := clampf((t - 1.6) / 1.1, 0.0, 1.0)
	_draw_help_buddy(Vector2(440, 372), SKIN_2, Color("2ec4b6"))
	_draw_help_buddy(Vector2(360, 470), SKIN, Color("7b5cd6"))
	if fly <= 0.0:
		var a := Vector2(260, 520)
		var b := a.lerp(Vector2(460, 520), drag)
		_draw_help_line(a, b, 13.0)
		draw_circle(b, 25, CREAM)
		draw_arc(b, 25, 0, TAU, 32, INK, 4.0, true)
		_draw_help_disc(Vector2(396, 446), 1.0)
	else:
		var at := Vector2(396, 446).lerp(Vector2(280, 345), fly) - Vector2(0, 65.0 * sin(PI * fly))
		_draw_help_disc(at, lerpf(1.0, 0.7, fly))
		if fly >= 1.0:
			_text("¡Punto!", Vector2(280, 322), 34, YELLOW, 12)


func _draw_help_buddy(foot: Vector2, skin: Color, shirt: Color) -> void:
	_hose([foot + Vector2(0, -12), foot + Vector2(0, -34)], 30.0, shirt)
	draw_circle(foot + Vector2(0, -62), 17, skin)


func _draw_help_disc(at: Vector2, size: float) -> void:
	draw_set_transform(at, 0.0, Vector2(size, size * 0.45))
	draw_circle(Vector2.ZERO, 25, INK)
	draw_circle(Vector2.ZERO, 20, YELLOW)
	draw_set_transform(Vector2.ZERO)


func _draw_help_line(a: Vector2, b: Vector2, width: float) -> void:
	_hose([a, b], width + 8.0, INK)
	_hose([a, b], width, YELLOW)


func _draw_help_icon(i: int, c: Vector2) -> void:
	match i:
		0:
			_draw_help_line(c + Vector2(-28, -12), c + Vector2(-8, -12), 7.0)
			_draw_help_line(c + Vector2(-28, 12), c + Vector2(28, 12), 7.0)
		1:
			_draw_help_line(c + Vector2(-26, 16), c + Vector2(20, 16), 7.0)
			draw_circle(c + Vector2(-26, 16), 11, INK)
			draw_circle(c + Vector2(-26, 16), 7, CREAM)
			draw_line(c + Vector2(-26, 0), c + Vector2(-26, -12), INK, 6.0)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-38, -10), c + Vector2(-14, -10), c + Vector2(-26, -27)]), INK)
		2:
			_draw_help_line(c + Vector2(-20, 18), c + Vector2(20, -18), 7.0)
		3:
			_draw_help_buddy(c + Vector2(0, 38), SKIN, Color("7b5cd6"))
		4:
			draw_rect(Rect2(c - Vector2(26, 26), Vector2(52, 52)), CLAY)
			draw_line(c + Vector2(-26, 0), c + Vector2(26, 0), CREAM, 4.0)
			_draw_help_disc(c + Vector2(0, -13), 0.6)
