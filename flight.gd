class_name Flight
extends RefCounted
## Vuelo del disco, sin nada visual: x = derecha, y = arriba, z = hacia el rival (metros).
## Debe poder copiarse tal cual al servidor cuando llegue el online.

const DT := 1.0 / 120.0
const GRAVITY := 9.8
const MASS := 0.175
const HALF_RHO_AREA := 0.5 * 1.23 * 0.057

# Perillas para ajustar la diversión.
const MIN_SPEED := 10.0
const MAX_SPEED := 16.5
const LIFT_BASE := 0.06
const LIFT_SLOPE := 1.5
const DRAG_BASE := 0.13
const DRAG_SLOPE := 0.75
const NOSE_UP := 0.05
const MAX_YAW := 0.22

const COURT_HALF_W := 5.0
const COURT_LEN := 24.0
const MID := 12.0

var pos := Vector3.ZERO
var vel := Vector3.ZERO
var normal := Vector3.UP
var tilt := 0.0
var wind := Vector3.ZERO
var time := 0.0
var landed := false
var _camber := 1.0


## angle: inclinación de la línea en pantalla (-PI/2..PI/2, positivo = lado derecho abajo).
## power: 0..1. release: punto de salida. aim: -1..1.
static func throw_disc(angle: float, power: float, release: Vector3, aim: float, wind_now: Vector3, heading := 0.0) -> Flight:
	var f := Flight.new()
	f.pos = release
	f.tilt = angle
	f.wind = wind_now
	var speed := lerpf(MIN_SPEED, MAX_SPEED, clampf(power, 0.0, 1.0))
	var high := clampf(release.y / 2.4, 0.0, 1.0)
	# De abajo se lanza hacia arriba; de arriba, casi recto. De canto necesita más globo.
	var elev := lerpf(0.17, 0.03, high) + 0.36 * pow(sin(angle), 2.0)
	var yaw := clampf(aim, -1.0, 1.0) * MAX_YAW + heading
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	f.vel = (fwd * cos(elev) + Vector3.UP * sin(elev)) * speed
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var side_up := (Vector3.UP * cos(angle) + right * sin(angle)).normalized()
	# La nariz sube solo si el disco va plano; de canto no hay sustentación inicial.
	var nose := NOSE_UP * cos(angle)
	var dir := f.vel.normalized()
	side_up = (side_up - dir * side_up.dot(dir)).normalized()
	f.normal = (side_up * cos(nose) - dir * sin(nose)).normalized()
	f._camber = clampf(cos(angle) / 0.35, 0.0, 1.0)
	return f


func step() -> void:
	if landed:
		return
	time += DT
	var air := vel - wind
	var speed := air.length()
	var acc := Vector3.DOWN * GRAVITY
	if speed > 0.01:
		var dir := air / speed
		var alpha := asin(clampf(-dir.dot(normal), -1.0, 1.0))
		var q := HALF_RHO_AREA * speed * speed / MASS
		var lift_dir := normal - dir * normal.dot(dir)
		if lift_dir.length() > 0.001:
			var cl := LIFT_BASE * _camber + LIFT_SLOPE * clampf(alpha, -0.6, 0.6)
			acc += lift_dir.normalized() * q * cl
		acc -= dir * q * (DRAG_BASE + DRAG_SLOPE * alpha * alpha)
	vel += acc * DT
	pos += vel * DT
	if pos.y <= 0.05:
		pos.y = 0.05
		landed = true


func copy() -> Flight:
	var f := Flight.new()
	f.pos = pos
	f.vel = vel
	f.normal = normal
	f.tilt = tilt
	f.wind = wind
	f.time = time
	f.landed = landed
	f._camber = _camber
	return f


func in_rival_court() -> bool:
	return absf(pos.x) <= COURT_HALF_W and pos.z >= MID and pos.z <= COURT_LEN
