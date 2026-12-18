## Background music: one quiet looping track (data/audio.json), with a volume
## the player sets in Options (saved by main.gd in user://settings.cfg). Fades in
## at start. On the web, browsers hold sound back until the first click or key,
## so it starts then.
extends Node

const AUDIO_CONFIG_PATH := "res://data/audio.json"

var player: AudioStreamPlayer
var _cfg := {}
## 0..1, linear (what the slider shows).
var volume := 0.45
var muted := false
var _fade := 1.0
var _fade_time := 4.0
var _sfx_cfg := {}
var _sfx: AudioStreamPlayer


static func load_audio_config() -> Dictionary:
	if not FileAccess.file_exists(AUDIO_CONFIG_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(AUDIO_CONFIG_PATH))
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func _ready() -> void:
	var all := load_audio_config()
	_cfg = all.get("music", {})
	_sfx_cfg = all.get("sfx", {})
	_sfx = AudioStreamPlayer.new()
	add_child(_sfx)
	volume = float(_cfg.get("volume", volume))
	_fade_time = float(_cfg.get("fade_in", 4.0))
	player = AudioStreamPlayer.new()
	add_child(player)
	var path := str(_cfg.get("track", ""))
	var stream: AudioStream = load(path) as AudioStream if ResourceLoader.exists(path) else null
	if stream == null:
		push_warning("No music track at '%s'" % path)
		return
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	player.stream = stream
	_fade = 0.0 if _fade_time > 0.0 else 1.0
	_apply()
	# No screen means no speakers either (the CI smoke run): playing there only
	# leaves the track's playback behind at exit, which Godot reports as an error.
	if DisplayServer.get_name() == "headless":
		return
	player.play()


func _exit_tree() -> void:
	if player != null:
		player.stop()
	if _sfx != null:
		_sfx.stop()


## The stream of one-shot sound `key` (audio.json sfx), or null.
func sfx_stream(key: String) -> AudioStream:
	var entry: Variant = _sfx_cfg.get(key, {})
	if typeof(entry) != TYPE_DICTIONARY:
		return null
	var path := str(entry.get("file", ""))
	return load(path) as AudioStream if path != "" and ResourceLoader.exists(path) else null


## Play one-shot sound `key` (audio.json sfx); false when muted, missing or
## there are no speakers (headless).
func play_sfx(key: String) -> bool:
	if muted or _sfx == null or DisplayServer.get_name() == "headless":
		return false
	var stream := sfx_stream(key)
	if stream == null:
		return false
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = false
	_sfx.stream = stream
	_sfx.volume_db = volume_db(float(_sfx_cfg.get(key, {}).get("volume", 0.8)), float(_cfg.get("db_floor", -40.0)))
	_sfx.play()
	return true


func _process(delta: float) -> void:
	if _fade < 1.0:
		_fade = minf(1.0, _fade + delta / _fade_time)
		_apply()


func set_volume(v: float) -> void:
	volume = clampf(v, 0.0, 1.0)
	_apply()


func set_muted(m: bool) -> void:
	muted = m
	_apply()


## Slider value -> dB: 0 is silent, otherwise a curve from db_floor up to 0 dB so
## the low end of the slider is still usable.
static func volume_db(v: float, floor_db: float) -> float:
	if v <= 0.001:
		return -80.0
	return lerpf(floor_db, 0.0, sqrt(clampf(v, 0.0, 1.0)))


func _apply() -> void:
	if player == null:
		return
	var v := 0.0 if muted else volume * _fade
	player.volume_db = volume_db(v, float(_cfg.get("db_floor", -40.0)))
