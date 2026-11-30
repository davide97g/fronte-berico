extends Node
## Procedural sound bank (autoload "Sfx"): every sound is synthesised at startup into an
## AudioStreamWAV, no audio files. Gunshots = sharp transient + low body + noisy tail with a
## street-canyon echo; plus reloads, hits, footsteps, explosions, UI.
##
##   Sfx.play("shot_ar")                      # 2D (the player's own weapon, UI)
##   Sfx.play_at("shot_ar", pos, -2.0)        # 3D, distance-attenuated (bots, impacts)

const RATE := 44100

var bank := {}
var _rng := RandomNumberGenerator.new()
var _pool2d: Array[AudioStreamPlayer] = []
var _pool3d: Array[AudioStreamPlayer3D] = []
var _i2 := 0
var _i3 := 0


func _ready() -> void:
	_rng.seed = 1977
	bank["shot_ar"] = _gunshot(0.42, 115.0, 0.9, 0.55)
	bank["shot_smg"] = _gunshot(0.30, 150.0, 0.75, 0.4)
	bank["shot_sniper"] = _gunshot(0.95, 70.0, 1.0, 1.1)
	bank["shot_pistol"] = _gunshot(0.32, 180.0, 0.7, 0.45)
	bank["shot_far"] = _gunshot(0.6, 90.0, 0.35, 0.9)
	bank["dry"] = _click(0.03, 2400.0)
	bank["mag_out"] = _clack(0.12, 900.0)
	bank["mag_in"] = _clack(0.1, 1300.0)
	bank["bolt"] = _clack(0.18, 700.0)
	bank["hit"] = _click(0.05, 3200.0)
	bank["hit_head"] = _ding()
	bank["kill"] = _ding(1.4)
	bank["hurt"] = _thud(0.22, 70.0)
	bank["step"] = _step()
	bank["impact"] = _impact()
	bank["boom"] = _explosion(2.4)
	bank["pin"] = _click(0.08, 1800.0)
	bank["ui"] = _click(0.04, 1100.0)
	bank["whiz"] = _whiz()
	bank["streak"] = _chime()
	for i in 12:
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_pool2d.append(p)
	for i in 40:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 14.0
		p.max_distance = 420.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.panning_strength = 1.2
		add_child(p)
		_pool3d.append(p)


func play(name: String, db := 0.0, pitch := 1.0) -> void:
	if not bank.has(name):
		return
	var p := _pool2d[_i2]
	_i2 = (_i2 + 1) % _pool2d.size()
	p.stream = bank[name]
	p.volume_db = db
	p.pitch_scale = pitch * _rng.randf_range(0.97, 1.03)
	p.play()


func play_at(name: String, pos: Vector3, db := 0.0, pitch := 1.0) -> void:
	if not bank.has(name) or not is_inside_tree():
		return
	var p := _pool3d[_i3]
	_i3 = (_i3 + 1) % _pool3d.size()
	p.stream = bank[name]
	p.global_position = pos
	p.volume_db = db
	p.pitch_scale = pitch * _rng.randf_range(0.95, 1.05)
	p.play()


# --------------------------------------------------------------------------------------
# Synthesis
# --------------------------------------------------------------------------------------

func _wav(buf: PackedFloat32Array) -> AudioStreamWAV:
	var peak := 0.0001
	for v in buf:
		peak = maxf(peak, absf(v))
	var bytes := PackedByteArray()
	bytes.resize(buf.size() * 2)
	var g := 0.92 / peak
	for i in buf.size():
		bytes.encode_s16(i * 2, int(clampf(buf[i] * g, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	return w


## Gunshot: crack (white noise, ~4 ms), boom (decaying sine sweep), tail (low-passed noise),
## then two slap-back echoes off the palazzi.
func _gunshot(length: float, body_hz: float, crack: float, tail: float) -> AudioStreamWAV:
	var n := int(length * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		var v := 0.0
		v += noise * crack * exp(-t * 900.0)
		var f := body_hz * (1.0 + 2.5 * exp(-t * 40.0))
		ph += TAU * f / RATE
		v += sin(ph) * 0.9 * exp(-t * 28.0)
		lp += (noise - lp) * 0.12
		v += lp * tail * 2.2 * exp(-t * 9.0 / maxf(length, 0.2))
		b[i] = v
	for echo: Array in [[0.07, 0.32], [0.16, 0.18]]:
		var off := int(float(echo[0]) * RATE)
		for i in range(n - 1, off, -1):
			b[i] += b[i - off] * float(echo[1])
	# soft clip
	for i in n:
		b[i] = tanh(b[i] * 1.6)
	return _wav(b)


func _click(length: float, hz: float) -> AudioStreamWAV:
	var n := int(length * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		var t := float(i) / RATE
		b[i] = (sin(TAU * hz * t) * 0.6 + _rng.randf_range(-1, 1) * 0.4) * exp(-t * 120.0)
	return _wav(b)


func _clack(length: float, hz: float) -> AudioStreamWAV:
	var n := int(length * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1, 1)
		lp += (noise - lp) * 0.3
		var e := exp(-t * 70.0) + 0.6 * exp(-maxf(t - 0.04, 0.0) * 90.0) * (1.0 if t > 0.04 else 0.0)
		b[i] = (sin(TAU * hz * t) * 0.4 + lp * 0.8) * e
	return _wav(b)


func _ding(pitch := 1.0) -> AudioStreamWAV:
	var n := int(0.18 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		var t := float(i) / RATE
		b[i] = (sin(TAU * 1900.0 * pitch * t) + 0.4 * sin(TAU * 3800.0 * pitch * t)) * exp(-t * 26.0)
	return _wav(b)


func _chime() -> AudioStreamWAV:
	var n := int(0.7 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		var t := float(i) / RATE
		var f := 660.0 if t < 0.15 else (880.0 if t < 0.3 else 1320.0)
		b[i] = sin(TAU * f * t) * exp(-fmod(t, 0.15) * 8.0) * 0.8
	return _wav(b)


func _thud(length: float, hz: float) -> AudioStreamWAV:
	var n := int(length * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		var t := float(i) / RATE
		b[i] = sin(TAU * hz * t * (1.0 + exp(-t * 30.0))) * exp(-t * 18.0) + _rng.randf_range(-1, 1) * 0.2 * exp(-t * 60.0)
	return _wav(b)


func _step() -> AudioStreamWAV:
	var n := int(0.12 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		lp += (_rng.randf_range(-1, 1) - lp) * 0.25
		b[i] = lp * exp(-t * 45.0) + sin(TAU * 90.0 * t) * 0.3 * exp(-t * 60.0)
	return _wav(b)


func _impact() -> AudioStreamWAV:
	var n := int(0.15 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	for i in n:
		var t := float(i) / RATE
		b[i] = _rng.randf_range(-1, 1) * exp(-t * 70.0) + sin(TAU * 260.0 * t) * 0.3 * exp(-t * 50.0)
	return _wav(b)


func _whiz() -> AudioStreamWAV:
	var n := int(0.25 * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var bp := 0.0
	var bp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		var env := sin(PI * t / 0.25)
		var noise := _rng.randf_range(-1, 1)
		bp += (noise - bp) * 0.5
		bp2 += (bp - bp2) * 0.5
		b[i] = (bp - bp2) * env * env
	return _wav(b)


func _explosion(length: float) -> AudioStreamWAV:
	var n := int(length * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1, 1)
		lp += (noise - lp) * 0.06
		lp2 += (lp - lp2) * 0.1
		b[i] = noise * exp(-t * 60.0) * 0.8 + lp * 3.0 * exp(-t * 2.2) + lp2 * 6.0 * exp(-t * 1.2) \
			+ sin(TAU * 45.0 * t) * exp(-t * 4.0)
	for i in n:
		b[i] = tanh(b[i] * 1.4)
	return _wav(b)
