extends SceneTree
## Juega partidos solo, con un "jugador" de precisión fija, para medir el equilibrio.

func _init() -> void:
	seed(7)
	var fails := 0
	for error in [0.8, 1.5, 2.5]:
		var g := Rally.new()
		var won := 0
		var n := 0
		var caught := 0
		var why := {}
		var t := 0.0
		while n < 150 and t < 9000.0:
			g.advance(0.05)
			t += 0.05
			if g.phase == Rally.Phase.HOLD and g.holder == Rally.ME and g.clock - g.phase_at > 1.0:
				g.auto_throw(Rally.ME, error)
			for e in g.events:
				caught += int(e == "atrapar")
			g.events.clear()
			if g.phase >= Rally.Phase.POINT:
				n += 1
				won += int(g.winner == Rally.ME)
				var k := "%s:%s" % ["yo" if g.winner == Rally.ME else "rival", g.reason]
				why[k] = why.get(k, 0) + 1
				g.serve()
		print("error %.1f m: gano %d%% de los puntos, %.1f atrapadas por punto  %s" % [error, 100 * won / maxi(n, 1), float(caught) / maxi(n, 1), why])
		if n < 150:
			fails += 1
	# El rival apunta bien cuando no se equivoca.
	var worst := 0.0
	for i in 40:
		var from := Vector3(randf_range(-4, 4), 1.2, randf_range(14, 23))
		var goal := Vector3(randf_range(-3.5, 3.5), 0, randf_range(2.5, 9.5))
		var a := deg_to_rad(randf_range(-60, 60))
		var s := Rally.solve(from, a, goal, Vector3(2, 0, 1))
		var f := Flight.throw_disc(a, s.power, from, 0, Vector3(2, 0, 1), s.heading)
		while not f.landed:
			f.step()
		if s.power > 0.01 and s.power < 0.99:
			worst = maxf(worst, Vector2(f.pos.x - goal.x, f.pos.z - goal.z).length())
	print("peor error de punteria: %.2f m" % worst)
	if worst > 1.0:
		fails += 1
	print("FALLA" if fails else "ok")
	quit(fails)
