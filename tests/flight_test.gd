extends SceneTree
## godot --headless --path . -s tests/flight_test.gd

var fails := 0

func fly(deg: float, power: float, h := 1.2, aim := 0.0, wind := Vector3.ZERO) -> Flight:
	var f := Flight.throw_disc(deg_to_rad(deg), power, Vector3(0, h, 0.8), aim, wind)
	while not f.landed and f.time < 15.0:
		f.step()
	return f

func check(ok: bool, what: String) -> void:
	print(("ok    " if ok else "FALLA ") + what)
	if not ok:
		fails += 1

func _init() -> void:
	for d in [-90, -60, -30, 0, 15, 30, 45, 60, 75, 89, 90]:
		for p in [0.0, 0.5, 1.0]:
			var f := fly(d, p)
			print("%4d° p%.1f  x %6.1f  z %5.1f  t %.1f" % [d, p, f.pos.x, f.pos.z, f.time])
	for h in [0.2, 2.4]:
		var f := fly(0, 0.5, h)
		print("h %.1f z %.1f t %.1f" % [h, f.pos.z, f.time])
	var flat := fly(0, 0.5)
	check(flat.landed and flat.in_rival_court(), "plano a media fuerza cae en la cancha rival")
	check(absf(flat.pos.x) < 0.01, "plano va recto")
	check(fly(25, 0.5).pos.x > 0.5, "lado derecho abajo curva a la derecha")
	check(absf(fly(25, 0.5).pos.x + fly(-25, 0.5).pos.x) < 0.01, "las curvas son simetricas")
	check(absf(fly(90, 0.5).pos.x) < 0.3, "vertical no curva")
	check(absf(fly(89, 0.5).pos.x - fly(-89, 0.5).pos.x) < 1.0, "casi vertical no salta de lado a lado")
	check(fly(90, 0.5).time < flat.time, "vertical cae antes que plano")
	check(fly(0, 1.0).pos.z > flat.pos.z, "mas fuerza llega mas lejos")
	check(fly(0, 0.5, 1.2, 0, Vector3(4, 0, 0)).pos.x > 0.5, "el viento empuja")
	quit(1 if fails else 0)
