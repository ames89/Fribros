class_name Sounds
extends Node
## Sonidos generados por código, para no depender de archivos.

const RATE := 22050
var _players := {}


func _ready() -> void:
	_add("lanzar", 0.35, func(t: float, k: float) -> float:
		return randf_range(-1, 1) * sin(PI * k) * 0.35 * (0.6 + 0.4 * sin(TAU * 18.0 * t)))
	_add("boing", 0.5, func(t: float, k: float) -> float:
		return sin(TAU * (190.0 * t + 6.0 * sin(TAU * 9.0 * t) * (1.0 - k))) * exp(-5.0 * t) * 0.7)
	_add("cuac", 0.28, func(t: float, k: float) -> float:
		return (fmod(t * (430.0 - 150.0 * k), 1.0) * 2.0 - 1.0) * sin(PI * k) * 0.45 * (0.5 + 0.5 * sin(TAU * 1100.0 * t)))
	_add("caer", 0.18, func(t: float, _k: float) -> float:
		return sin(TAU * 110.0 * t) * exp(-22.0 * t) * 0.8)
	_add("atrapar", 0.12, func(t: float, k: float) -> float:
		return (sin(TAU * (320.0 + 500.0 * k) * t) * 0.6 + randf_range(-0.3, 0.3) * (1.0 - k)) * exp(-18.0 * t))
	_add("diana", 0.6, func(t: float, _k: float) -> float:
		var note := 660.0 if t < 0.12 else (880.0 if t < 0.24 else 1320.0)
		return sin(TAU * note * t) * exp(-4.0 * t) * 0.4)


func _add(id: String, seconds: float, wave: Callable) -> void:
	var n := int(seconds * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v: float = wave.call(float(i) / RATE, float(i) / n)
		data.encode_s16(i * 2, int(clampf(v, -1, 1) * 32000))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	var p := AudioStreamPlayer.new()
	p.stream = wav
	add_child(p)
	_players[id] = p


func play(id: String) -> void:
	_players[id].pitch_scale = randf_range(0.93, 1.07)
	_players[id].play()
