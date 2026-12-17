extends Node
## GAME 테스트용 가짜 음악 시계(AudioEngine의 music_* 부분과 같은 모양). 테스트 스위트가 아니다(파일 이름이 _test.gd가 아님).
## 모드:
##   "manual"   : 테스트가 t를 직접 정한다(일시정지 중에는 멈춘 값을 돌려준다)
##   "step"     : 프레임마다 step초씩 흐른다(이 노드의 _process가 게임보다 먼저 돈다). 빠르고 결정적인 진행용
##   "realtime" : 벽시계로 흐른다(실제 AudioEngine처럼)

var mode: String = "manual"
var step: float = 1.0 / 60.0
var t: float = 0.0
var calls: PackedStringArray = PackedStringArray()

var _stream: AudioStream = null
var _playing: bool = false
var _paused: bool = false
var _frozen: float = 0.0
var _base_usec: int = 0
var _base_t: float = 0.0


func _init(p_mode: String = "manual") -> void:
	mode = p_mode
	process_priority = -1000


func _process(_delta: float) -> void:
	if mode == "step" and _playing and not _paused:
		t += step


func music_load(stream: AudioStream) -> void:
	calls.append("load")
	_stream = stream
	_playing = false
	_paused = false


func music_start(lead_in: float = 2.0) -> void:
	calls.append("start")
	t = -lead_in
	_base_t = t
	_base_usec = Time.get_ticks_usec()
	_playing = true
	_paused = false


func music_pause() -> void:
	calls.append("pause")
	if not _playing or _paused:
		return
	_frozen = music_time()
	_paused = true


func music_resume() -> void:
	calls.append("resume")
	if not _paused:
		return
	_paused = false
	t = _frozen
	_base_t = _frozen
	_base_usec = Time.get_ticks_usec()


func music_stop() -> void:
	calls.append("stop")
	_playing = false
	_paused = false


func music_time() -> float:
	if not _playing:
		return 0.0
	if _paused:
		return _frozen
	if mode == "realtime":
		return _base_t + float(Time.get_ticks_usec() - _base_usec) * 1e-6
	return t


func music_playing() -> bool:
	return _playing and not _paused


func music_finished() -> bool:
	return _playing and _stream != null and music_time() >= _stream.get_length()


func is_paused() -> bool:
	return _paused


## 길이 sec초의 무음 WAV(게임이 곡 길이를 알게)
static func silent_stream(sec: float, rate: int = 8000) -> AudioStreamWAV:
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_8_BITS
	w.mix_rate = rate
	w.stereo = false
	var data: PackedByteArray = PackedByteArray()
	data.resize(int(sec * rate))
	data.fill(0)
	w.data = data
	return w
