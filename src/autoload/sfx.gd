extends Node

## Procedurally generated 16-bit-style UI sounds. No external audio assets:
## short square/triangle chiptune blips are built once at startup and played
## through a small player pool. Volume/off comes from Config.ui_sound; headless
## runs never touch the audio server.

const MIX_RATE := 22050
const POOL_SIZE := 4
const VOLUME_DB := {
	"off": -80.0,
	"low": -17.0,
	"medium": -10.0,
	"high": -4.0,
}
const WAVE_SQUARE := 0
const WAVE_TRIANGLE := 1

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0


func _ready() -> void:
	_build_streams()
	for index in POOL_SIZE:
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer%d" % index
		add_child(player)
		_players.append(player)


func has_sound(event_name: String) -> bool:
	return _streams.has(event_name)


func play(event_name: String) -> void:
	var level := Config.get_ui_sound()
	if level == "off" or DisplayServer.get_name() == "headless" or not _streams.has(event_name):
		return
	if _players.is_empty():
		return
	var player := _players[_next]
	_next = (_next + 1) % _players.size()
	player.stream = _streams[event_name]
	player.volume_db = float(VOLUME_DB.get(level, -17.0))
	player.play()


func _build_streams() -> void:
	_streams = {
		"move": _make_stream([880.0], 0.030, WAVE_SQUARE, 0.16),
		"toggle": _make_stream([1040.0], 0.030, WAVE_SQUARE, 0.16),
		"accept": _make_stream([784.0, 1175.0], 0.040, WAVE_SQUARE, 0.20),
		"back": _make_stream([587.0, 392.0], 0.040, WAVE_SQUARE, 0.18),
		"error": _make_stream([233.0, 175.0, 156.0], 0.055, WAVE_TRIANGLE, 0.34),
		"launch": _make_stream([523.0, 659.0, 784.0, 1046.0], 0.045, WAVE_SQUARE, 0.20),
		"pause": _make_stream([523.0, 392.0], 0.045, WAVE_TRIANGLE, 0.28),
		"reset": _make_stream([330.0, 659.0], 0.055, WAVE_SQUARE, 0.18),
		"save": _make_stream([659.0, 880.0, 1109.0], 0.045, WAVE_SQUARE, 0.18),
		"load": _make_stream([1109.0, 880.0, 659.0], 0.045, WAVE_SQUARE, 0.18),
	}


func _make_stream(frequencies: Array, segment_seconds: float, wave: int, volume: float) -> AudioStreamWAV:
	var segment_samples := maxi(1, int(round(segment_seconds * MIX_RATE)))
	var total := segment_samples * frequencies.size()
	var bytes := PackedByteArray()
	bytes.resize(total * 2)
	var phase := 0.0
	var sample_index := 0
	for segment in frequencies.size():
		var frequency: float = float(frequencies[segment])
		var increment := frequency / float(MIX_RATE)
		for local in segment_samples:
			phase = fposmod(phase + increment, 1.0)
			var raw := 0.0
			if wave == WAVE_SQUARE:
				raw = 1.0 if phase < 0.5 else -1.0
			else:
				raw = 1.0 - absf(phase * 4.0 - 2.0) * 0.75
			# Fast click-free envelope at both ends of the whole sound.
			var envelope := 1.0
			if sample_index < 40:
				envelope = float(sample_index) / 40.0
			elif sample_index > total - 120:
				envelope = clampf(float(total - sample_index) / 120.0, 0.0, 1.0)
			var value := clampi(int(round(raw * volume * envelope * 32767.0)), -32768, 32767)
			bytes.encode_s16(sample_index * 2, value)
			sample_index += 1
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = MIX_RATE
	stream.stereo = false
	stream.data = bytes
	return stream
