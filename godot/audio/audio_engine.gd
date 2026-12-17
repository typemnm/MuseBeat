extends Node
## autoload AudioEngine — 음악 재생과 음악 시계, 합성 효과음, 미리듣기, 음량 버스.
## 웹 js/audio.js(효과음·미리듣기·음량)와 js/game.js의 시계 계산을 옮겼다. 계약은 PORT_SPEC.md 3절 AUDIO.
##
## 버스: "Music"(게임 음악·미리듣기), "SFX"(효과음) → "Master". 없으면 코드로 만든다.
##   Master에는 웹처럼 가벼운 리미터(컴프레서 -6 dB, 8:1)를 단다.
## 음악 시계(music_time):
##   원시값 = 재생 위치 + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency() (- 리드인)
##   원시값은 믹스 덩어리 단위로만 갱신되고 가끔 조금씩 되돌아가므로, 벽시계(Time.get_ticks_usec)로 흐르는
##   매끄러운 시계를 두고 프레임마다 원시값 쪽으로 천천히 끌어당긴다(속도 변화 최대 ±8%). 차이가 0.25초를 넘는
##   상태가 이어지면(멈춤·탐색 등) 바로 맞춘다. 돌려주는 값은 재생 중 절대 줄지 않는다.
##   리드인은 재생할 음원 앞에 리드인 길이의 무음을 붙인 AudioStreamPlaylist로 처리해, 리드인 동안에도 시계가
##   오디오 장치 기준으로 흐르고 곡의 첫 표본이 정확히 시계 0에 나온다.
##   일시정지는 stream_paused(이미 믹스한 소리는 그대로 나가고 재개하면 끊긴 곳부터 이어서 믹스: 잃거나
##   겹치는 소리 없음). 일시정지 동안 시계는 멈춘 값에 고정되고, 재개하면 그 값에서 이어서 흐른다.

const SfxSynth := preload("res://audio/sfx_synth.gd")

const MUSIC_BUS: StringName = &"Music"
const SFX_BUS: StringName = &"SFX"

## 미리듣기(웹 PREVIEW_LEN, FADE_IN, FADE_OUT, GAP과 같은 값)
const PREVIEW_LEN: float = 15.0
const PREVIEW_FADE_IN: float = 0.9
const PREVIEW_FADE_OUT: float = 1.6
const PREVIEW_GAP: float = 0.35
const PREVIEW_STOP_FADE: float = 0.25

## 동시에 겹쳐 낼 수 있는 목소리 수(넘으면 가장 오래된 것부터 끊긴다)
const SFX_VOICES: Dictionary = {"tap": 10, "flick": 6, "holdStart": 6, "holdEnd": 6, "miss": 6}
const SFX_VOICES_DEFAULT: int = 3

## 시계 보정
const CLOCK_GAIN: float = 4.0         # 1/s — 오차를 줄이는 속도(시간 상수 약 0.25초)
const CLOCK_MAX_SLEW: float = 0.08    # 보정으로 바꿀 수 있는 시계 속도 비율의 최대
const CLOCK_RESYNC: float = 0.25      # 이보다 큰 오차가 이어지면 바로 맞춘다
const CLOCK_RESYNC_FRAMES: int = 3
const MIX_STALL: float = 0.5          # 마지막 믹스가 이보다 오래되면 오디오가 멈춘 것으로 보고 보정하지 않는다
const PREVIEW_PLAYERS: int = 3        # 곡을 빠르게 넘겨도 페이드아웃이 끊기지 않게

enum _M { IDLE, LOADED, PLAYING, PAUSED, FINISHED }

var _vol_music: float = 0.8
var _vol_sfx: float = 0.7

var _sfx_players: Dictionary = {}          # 이름 → AudioStreamPlayer
var _sfx_task: int = -1
var _sfx_rate: int = 44100

var _music: AudioStreamPlayer
var _music_stream: AudioStream = null
var _m: int = _M.IDLE
var _paused_from: int = _M.PLAYING
var _lead: float = 0.0                     # 실제 리드인(무음 프레임 수 / 표본율)
var _anchor_pos: float = 0.0               # 매끄러운 시계: _anchor_usec 시각에 _anchor_pos
var _anchor_usec: int = 0
var _last: float = -INF                    # 마지막으로 돌려준 값(단조 증가 보장)
var _frozen: float = 0.0
var _last_sync_usec: int = 0
var _resync_count: int = 0
var _last_err: float = 0.0
var _last_raw: float = 0.0
var _latency: float = 0.0
var _latency_next_usec: int = 0
var _silence_cache: Dictionary = {}        # 프레임 수 → AudioStreamWAV

var _pv: Array[AudioStreamPlayer] = []
var _pv_cur: int = -1                      # 지금 미리듣기 중인 플레이어 번호(-1: 없음)
var _pv_start: float = 0.0
var _pv_len: float = 0.0
var _pv_cycle_usec: int = 0
var _pv_fading: Dictionary = {}           # 플레이어 번호 → [시작 usec, 시작 이득]
var _mfade_usec: int = 0                   # 곡 페이드아웃(music_stop(fade_sec)) 시작 시각
var _mfade_len: float = 0.0                # 0이면 페이드아웃 중이 아님
var _quitting: bool = false


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000   # 다른 노드의 _process보다 먼저 시계를 맞춘다


func _ready() -> void:
	_ensure_buses()
	_music = AudioStreamPlayer.new()
	_music.name = "Music"
	_music.bus = MUSIC_BUS
	_music.finished.connect(_on_music_finished)
	add_child(_music)
	for i in PREVIEW_PLAYERS:
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.name = "Preview%d" % i
		p.bus = MUSIC_BUS
		add_child(p)
		_pv.append(p)
	_sfx_rate = int(AudioServer.get_mix_rate())
	_sfx_task = WorkerThreadPool.add_task(_build_sfx, false, "PB 효과음 합성")
	var st: Node = get_node_or_null(^"/root/Settings")
	if st != null and "data" in st:
		_apply_settings_volumes(st)
		if st.has_signal(&"changed"):
			st.connect(&"changed", _on_settings_changed.bind(st))
	_latency = AudioServer.get_output_latency()
	# 창 닫기: 바로 끝내지 않고 request_quit()이 소리를 멈춘 뒤 끝낸다(재생 중인 스트림이 종료 때 누수로 남지 않게)
	var tree: SceneTree = get_tree()
	tree.auto_accept_quit = false
	tree.root.close_requested.connect(request_quit.bind(true))


## 앱 종료(타이틀의 "종료", 창 닫기 버튼). 창 닫기 요청 알림을 돌려(설정 저장·작업 정리) 모든 소리를 멈추고,
## 오디오 서버가 멈춘 재생을 실제로 지울 때까지 잠깐(0.2초) 기다린 뒤 끝낸다. from_window: 엔진이 이미 알림을 보낸 경우.
func request_quit(from_window: bool = false) -> void:
	if _quitting:
		return
	_quitting = true
	var tree: SceneTree = get_tree()
	if not from_window:
		tree.root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	_release_players()
	await tree.create_timer(0.2, true, false, true).timeout
	await tree.process_frame
	tree.quit()


func _release_players() -> void:
	_mfade_len = 0.0
	_music_stream = null
	_m = _M.IDLE
	if _music != null:
		_music.stop()
		_music.stream = null
	for p: AudioStreamPlayer in _pv:
		p.stop()
		p.stream = null
	_pv_cur = -1
	_pv_fading.clear()
	for k: String in _sfx_players:
		(_sfx_players[k] as AudioStreamPlayer).stop()


func _exit_tree() -> void:
	if _sfx_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_sfx_task)
		_sfx_task = -1
	# 종료: 재생 중인 스트림을 놓아 AudioStream·Playback이 누수로 남지 않게 한다
	_release_players()
	_silence_cache.clear()


func _process(_delta: float) -> void:
	var now: int = Time.get_ticks_usec()
	if now >= _latency_next_usec:
		_latency = maxf(0.0, AudioServer.get_output_latency())
		_latency_next_usec = now + 1000000
	if _m == _M.PLAYING:
		if not _music.playing:
			_m = _M.FINISHED
		else:
			_sync_clock()
	if _mfade_len > 0.0:
		_update_music_fade(now)
	_update_preview(now)


# =====================================================================
#  음량
# =====================================================================

## 0..1 선형 이득(웹과 같은 선형 매핑). 0이면 버스를 음소거. 숫자가 아니면 그 값은 그대로 둔다.
func set_volumes(music: float, sfx_vol: float) -> void:
	_vol_music = _clamp01(music, _vol_music)
	_vol_sfx = _clamp01(sfx_vol, _vol_sfx)
	_apply_bus(MUSIC_BUS, _vol_music)
	_apply_bus(SFX_BUS, _vol_sfx)


func get_volumes() -> Vector2:
	return Vector2(_vol_music, _vol_sfx)


func _apply_bus(bus: StringName, v: float) -> void:
	var idx: int = AudioServer.get_bus_index(bus)
	if idx < 0:
		return
	AudioServer.set_bus_mute(idx, v <= 0.0)
	AudioServer.set_bus_volume_db(idx, linear_to_db(v) if v > 0.0 else -80.0)


func _clamp01(v: float, fallback: float) -> float:
	if is_nan(v) or is_inf(v):
		return fallback
	return clampf(v, 0.0, 1.0)


func _apply_settings_volumes(st: Node) -> void:
	var d: Variant = st.get("data")
	if typeof(d) != TYPE_DICTIONARY:
		return
	var dd: Dictionary = d
	var mv: Variant = dd.get("musicVolume", _vol_music)
	var sv: Variant = dd.get("sfxVolume", _vol_sfx)
	var m: float = float(mv) if (typeof(mv) == TYPE_FLOAT or typeof(mv) == TYPE_INT) else _vol_music
	var s: float = float(sv) if (typeof(sv) == TYPE_FLOAT or typeof(sv) == TYPE_INT) else _vol_sfx
	set_volumes(m, s)


func _on_settings_changed(key: String, st: Node) -> void:
	if key == "" or key == "musicVolume" or key == "sfxVolume":
		_apply_settings_volumes(st)


func _ensure_buses() -> void:
	for bus: StringName in [MUSIC_BUS, SFX_BUS]:
		var idx: int = AudioServer.get_bus_index(bus)
		if idx < 0:
			AudioServer.add_bus()
			idx = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus)
		AudioServer.set_bus_send(idx, &"Master")
	# 가벼운 리미터 — 효과음이 많이 겹쳐도 클리핑 방지(웹 DynamicsCompressor와 같은 설정)
	var master: int = AudioServer.get_bus_index(&"Master")
	for i in AudioServer.get_bus_effect_count(master):
		if AudioServer.get_bus_effect(master, i).has_meta(&"pb_limiter"):
			return
	var comp: AudioEffectCompressor = AudioEffectCompressor.new()
	comp.threshold = -6.0
	comp.ratio = 8.0
	comp.attack_us = 2000.0
	comp.release_ms = 120.0
	comp.set_meta(&"pb_limiter", true)
	AudioServer.add_bus_effect(master, comp)
	_apply_bus(MUSIC_BUS, _vol_music)
	_apply_bus(SFX_BUS, _vol_sfx)


# =====================================================================
#  효과음
# =====================================================================

## 이름: 'tap','flick','holdStart','holdEnd','miss','uiMove','uiSelect','uiBack','start','result','rankUp'.
## 시작할 때 백그라운드에서 한 번 합성해 두고(전부 약 0.5초, 'tap'이 가장 먼저 준비됨) 준비된 것만 즉시 낸다.
func sfx(sfx_name: String) -> void:
	if _vol_sfx <= 0.0:
		return
	var p: AudioStreamPlayer = _sfx_players.get(sfx_name) as AudioStreamPlayer
	if p != null:
		p.play()


## 그 효과음이 합성되어 바로 낼 수 있는지(name이 비면 전부)
func sfx_ready(sfx_name: String = "") -> bool:
	if sfx_name.is_empty():
		return _sfx_players.size() == SfxSynth.NAMES.size()
	return _sfx_players.has(sfx_name)


## 합성한 효과음 스트림(테스트·다른 화면에서 미리 확인용). 아직 없으면 null.
func sfx_stream(sfx_name: String) -> AudioStreamWAV:
	var p: AudioStreamPlayer = _sfx_players.get(sfx_name) as AudioStreamPlayer
	return p.stream as AudioStreamWAV if p != null else null


func _build_sfx() -> void:
	# 워커 스레드: 순수 합성만 하고 노드 작업은 메인 스레드로 넘긴다
	for n: String in SfxSynth.NAMES:
		var w: AudioStreamWAV = SfxSynth.to_wav(SfxSynth.render(n, _sfx_rate), _sfx_rate)
		_add_sfx_player.call_deferred(n, w)


func _add_sfx_player(sfx_name: String, w: AudioStreamWAV) -> void:
	if not is_inside_tree():
		return
	var p: AudioStreamPlayer = AudioStreamPlayer.new()
	p.name = "Sfx_" + sfx_name
	p.stream = w
	p.bus = SFX_BUS
	p.max_polyphony = int(SFX_VOICES.get(sfx_name, SFX_VOICES_DEFAULT))
	add_child(p)
	_sfx_players[sfx_name] = p
	if _sfx_players.size() == SfxSynth.NAMES.size() and _sfx_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_sfx_task)
		_sfx_task = -1


# =====================================================================
#  오프셋 측정용 클릭 트랙
# =====================================================================

## k번째(0부터) 클릭이 정확히 k·60/bpm초(표본 단위로 반올림)에서 시작하는 트랙. music_load → music_start로 재생하면
## 클릭 시각이 곧 music_time 축의 시각이다. 웹처럼 음악 음량과 무관하게 Master 버스로 낸다(메타 "pb_bus").
func make_click_track(bpm: float, count: int, accent_every: int = 4) -> AudioStreamWAV:
	var rate: int = int(AudioServer.get_mix_rate())
	var w: AudioStreamWAV = SfxSynth.to_wav(SfxSynth.render_clicks(bpm, count, accent_every, rate), rate)
	w.set_meta(&"pb_bus", &"Master")
	return w


# =====================================================================
#  음악
# =====================================================================

## 재생할 곡을 정한다(재생 중이던 것은 멈춘다. music_stop(fade_sec)로 시작한 페이드아웃은 끝까지 이어진다). 시계는 0.
func music_load(stream: AudioStream) -> void:
	if _mfade_len > 0.0:
		_m = _M.IDLE
		_last = -INF
	else:
		music_stop()
	_music_stream = stream
	_m = _M.LOADED if stream != null else _M.IDLE


## lead_in초 뒤에 곡을 처음부터 재생한다. 리드인 동안 music_time()은 -lead_in에서 0까지 흐른다.
func music_start(lead_in: float = 2.0) -> void:
	if _music_stream == null:
		return
	stop_preview()
	_cancel_music_fade()
	_music.stop()
	_music.stream_paused = false
	var rate: int = int(AudioServer.get_mix_rate())
	var lead: float = lead_in if is_finite(lead_in) else 0.0
	var frames: int = int(round(maxf(0.0, lead) * float(rate)))
	_lead = float(frames) / float(rate)
	if frames > 0:
		var pl: AudioStreamPlaylist = AudioStreamPlaylist.new()
		pl.loop = false
		pl.shuffle = false
		pl.fade_time = 0.0
		pl.stream_count = 2
		pl.set_list_stream(0, _silence(frames, rate))
		pl.set_list_stream(1, _music_stream)
		_music.stream = pl
	else:
		_music.stream = _music_stream
	_music.bus = StringName(_music_stream.get_meta(&"pb_bus", MUSIC_BUS))
	_music.play()
	var now: int = Time.get_ticks_usec()
	_anchor_usec = now
	var raw: float = _raw_clock()   # 재생 위치 0 기준의 원시값(= -리드인 + 마지막 믹스 뒤 경과 - 지연)
	_anchor_pos = raw if not is_nan(raw) else -_lead - _latency
	_last = -INF
	_last_sync_usec = now
	_resync_count = 0
	_m = _M.PLAYING


func music_pause() -> void:
	if _m != _M.PLAYING and _m != _M.FINISHED:
		return
	_frozen = music_time()
	_paused_from = _m
	if _m == _M.PLAYING:
		_music.stream_paused = true
	_m = _M.PAUSED


func music_resume() -> void:
	if _m != _M.PAUSED:
		return
	_anchor_usec = Time.get_ticks_usec()
	_anchor_pos = _frozen
	_last = _frozen
	_last_sync_usec = _anchor_usec
	_resync_count = 0
	if _paused_from == _M.PLAYING:
		_music.stream_paused = false
	_m = _paused_from


## 곡을 멈춘다. fade_sec > 0이고 소리가 나는 중이면 그 시간 동안 줄이며 멈춘다(웹 _stopSource(fade)).
## 어느 쪽이든 시계와 상태는 바로 멈춘 상태가 된다(music_time() = 0).
func music_stop(fade_sec: float = 0.0) -> void:
	if _music != null:
		if fade_sec > 0.0 and is_finite(fade_sec) and _music.playing and not _music.stream_paused:
			_mfade_usec = Time.get_ticks_usec()
			_mfade_len = fade_sec
		else:
			_cancel_music_fade()
			_music.stop()
			_music.stream_paused = false
			_music.stream = null    # 재생 목록(무음+곡)을 놓는다. 다음 music_start가 다시 만든다
	_m = _M.LOADED if _music_stream != null else _M.IDLE
	_last = -INF


func _cancel_music_fade() -> void:
	if _mfade_len > 0.0 or (_music != null and _music.volume_db != 0.0):
		_mfade_len = 0.0
		if _music != null:
			_music.volume_db = 0.0


func _update_music_fade(now: int) -> void:
	var el: float = float(now - _mfade_usec) * 1e-6
	if el >= _mfade_len or not _music.playing:
		_mfade_len = 0.0
		_music.stop()
		_music.stream_paused = false
		_music.volume_db = 0.0
		if _m == _M.IDLE or _m == _M.LOADED:
			_music.stream = null    # 다 줄였으면 스트림을 놓는다(다음 music_start가 다시 정한다)
		return
	var g: float = 1.0 - el / _mfade_len
	_music.volume_db = linear_to_db(g) if g > 0.0001 else -80.0


## 지금 "귀에 들리는" 곡 위치(초). 리드인 동안 -lead_in..0, 일시정지 중 고정, 재생 중 단조 증가.
## 곡이 끝난 뒤에도(music_finished) 벽시계로 계속 흐른다. 불러오지 않았거나 멈췄으면 0.
func music_time() -> float:
	match _m:
		_M.IDLE, _M.LOADED:
			return 0.0
		_M.PAUSED:
			return _frozen
	var t: float = _anchor_pos + float(Time.get_ticks_usec() - _anchor_usec) * 1e-6
	t = maxf(t, -_lead)
	if t < _last:
		t = _last
	_last = t
	return t


## 리드인이나 곡을 재생하는 중(일시정지·끝남이 아님)
func music_playing() -> bool:
	return _m == _M.PLAYING


## 곡이 끝까지 재생되었음(일시정지 중이어도 이미 끝났으면 true)
func music_finished() -> bool:
	return _m == _M.FINISHED or (_m == _M.PAUSED and _paused_from == _M.FINISHED)


func music_paused() -> bool:
	return _m == _M.PAUSED


## 시계 진단값: {state, raw(원시값), err(원시값 - 매끄러운 시계), lead, latency}
func debug_clock() -> Dictionary:
	return {"state": (_M.keys()[_m] as String).to_lower(), "raw": _last_raw, "err": _last_err, "lead": _lead, "latency": _latency}


func _on_music_finished() -> void:
	if _m == _M.PLAYING:
		_m = _M.FINISHED


## 재생 위치 기반 원시 시계(리드인 포함 축). AudioServer를 잠가 재생 위치와 믹스 시각을 한 번에 읽는다.
## 오디오가 한동안 믹스하지 않았으면(장치 멈춤 등) NAN.
func _raw_clock() -> float:
	AudioServer.lock()
	var pos: float = _music.get_playback_position()
	var since: float = AudioServer.get_time_since_last_mix()
	AudioServer.unlock()
	if not (since >= 0.0 and since < MIX_STALL):
		return NAN
	return pos - _lead + since - _latency


func _sync_clock() -> void:
	var raw: float = _raw_clock()
	if is_nan(raw):
		return   # 믹스가 멈춤: 벽시계로만 흐른다
	var now: int = Time.get_ticks_usec()
	var dt: float = clampf(float(now - _last_sync_usec) * 1e-6, 0.0, 0.1)
	_last_sync_usec = now
	var smooth: float = _anchor_pos + float(now - _anchor_usec) * 1e-6
	var err: float = raw - smooth
	_last_raw = raw
	_last_err = err
	if absf(err) > CLOCK_RESYNC:
		_resync_count += 1
		if _resync_count >= CLOCK_RESYNC_FRAMES:
			_anchor_pos += err
			_resync_count = 0
		return
	_resync_count = 0
	var lim: float = dt * CLOCK_MAX_SLEW
	_anchor_pos += clampf(err * minf(1.0, dt * CLOCK_GAIN), -lim, lim)


func _silence(frames: int, rate: int) -> AudioStreamWAV:
	var key: int = frames * 1000003 + rate
	if _silence_cache.has(key):
		return _silence_cache[key]
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = false
	var d: PackedByteArray = PackedByteArray()
	d.resize(frames * 2)
	w.data = d
	_silence_cache[key] = w
	return w


# =====================================================================
#  미리듣기
# =====================================================================

## start_sec부터 약 15초 구간을 페이드인 → 유지 → 페이드아웃 → 0.35초 쉼으로 반복한다(웹 PB.Audio.preview와 같다).
func preview(stream: AudioStream, start_sec: float) -> void:
	stop_preview()
	if stream == null:
		return
	var dur: float = stream.get_length()
	if not (dur > 0.0):
		return
	var length: float = minf(PREVIEW_LEN, dur)
	var st: float = start_sec if is_finite(start_sec) else 0.0
	st = clampf(st, 0.0, maxf(0.0, dur - length))
	var idx: int = -1
	for i in _pv.size():
		if not _pv_fading.has(i):
			idx = i
			break
	if idx < 0:   # 전부 페이드아웃 중이면 가장 많이 줄어든 것을 다시 쓴다
		var oldest: int = 1 << 62
		for i: int in _pv_fading.keys():
			if int(_pv_fading[i][0]) < oldest:
				oldest = int(_pv_fading[i][0])
				idx = i
	_pv_fading.erase(idx)
	var p: AudioStreamPlayer = _pv[idx]
	p.stop()
	p.stream = stream
	_set_gain(p, 0.0)
	_pv_cur = idx
	_pv_start = st
	_pv_len = length
	_pv_cycle_usec = Time.get_ticks_usec()
	p.play(st)


## 지금 미리듣기를 0.25초 동안 줄이며 멈춘다.
func stop_preview() -> void:
	if _pv_cur < 0:
		return
	var p: AudioStreamPlayer = _pv[_pv_cur]
	if p.playing:
		_pv_fading[_pv_cur] = [Time.get_ticks_usec(), float(p.get_meta(&"pb_gain", 1.0))]
	else:
		p.stop()
		p.stream = null
	_pv_cur = -1


func preview_playing() -> bool:
	return _pv_cur >= 0


## 미리듣기 진단값: {active, playing(소리를 내는 플레이어가 있음), gain, position(초), start, length}
func debug_preview() -> Dictionary:
	var any_playing: bool = false
	for q: AudioStreamPlayer in _pv:
		any_playing = any_playing or q.playing
	if _pv_cur < 0:
		return {"active": false, "playing": any_playing, "gain": 0.0, "position": 0.0, "start": 0.0, "length": 0.0}
	var p: AudioStreamPlayer = _pv[_pv_cur]
	return {"active": true, "playing": any_playing, "gain": float(p.get_meta(&"pb_gain", 0.0)),
		"position": p.get_playback_position(), "start": _pv_start, "length": _pv_len}


func _update_preview(now: int) -> void:
	for i: int in _pv_fading.keys():
		var f: Array = _pv_fading[i]
		var el_f: float = float(now - int(f[0])) * 1e-6
		var p_f: AudioStreamPlayer = _pv[i]
		if el_f >= PREVIEW_STOP_FADE or not p_f.playing:
			p_f.stop()
			p_f.stream = null    # 스트림은 곡 캐시가 들고 있다. 플레이어가 붙잡아 두지 않는다
			_set_gain(p_f, 0.0)
			_pv_fading.erase(i)
		else:
			_set_gain(p_f, float(f[1]) * (1.0 - el_f / PREVIEW_STOP_FADE))
	if _pv_cur < 0:
		return
	var p: AudioStreamPlayer = _pv[_pv_cur]
	var el: float = float(now - _pv_cycle_usec) * 1e-6
	if el >= _pv_len + PREVIEW_GAP:
		_pv_cycle_usec = now
		el = 0.0
		_set_gain(p, 0.0)
		p.play(_pv_start)
	elif el >= _pv_len:
		if p.playing:
			p.stop()
		return
	var fi: float = minf(PREVIEW_FADE_IN, _pv_len / 3.0)
	var hold_end: float = maxf(_pv_len - PREVIEW_FADE_OUT, _pv_len * 0.6)
	var g: float = 1.0
	if el < fi:
		g = el / fi
	elif el > hold_end:
		g = maxf(0.0, 1.0 - (el - hold_end) / (_pv_len - hold_end))
	_set_gain(p, g)


## 미리듣기 엔벨로프 이득(0..1). 0은 -80 dB로(무한대 dB를 피한다).
func _set_gain(p: AudioStreamPlayer, g: float) -> void:
	p.volume_db = linear_to_db(g) if g > 0.0001 else -80.0
	p.set_meta(&"pb_gain", g)
