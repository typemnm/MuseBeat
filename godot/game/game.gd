class_name PBGame
extends Control
## 게임 진행·입력·일시정지(웹 js/game.js + js/input.js). 판정 규칙은 PBJudge, 그리기는 game_view.gd.
##   var g := PBGame.new(); parent.add_child(g)        # 부모 크기에 맞춰 그린다(앵커 전체)
##   g.setup({stream, chart, meta:{title,artist,bpm,offset,difficulty,level}, settings, clock(선택)})
##   g.start()                                        # 약 2초 리드인 뒤 음악 시작
##   g.pause(); g.resume()                            # resume은 3-2-1 카운트다운(게임 화면에 그림) 뒤 재개
##   signal finished(result)                          # 곡이 끝나면 한 번
##   signal pause_changed(paused)                     # Esc·창 포커스 잃음·pause()/resume()
## 시계: cfg.clock(기본 AudioEngine autoload)의 music_load/music_start/music_pause/music_resume/music_stop/music_time만 쓴다.
##   곡 시각 = clock.music_time() - settings.audioOffsetMs/1000. 효과음은 AudioEngine.sfx.
## 트리 일시정지(get_tree().paused)는 쓰지 않는다. 게임이 스스로 멈춘다.

signal finished(result: Dictionary)
signal pause_changed(paused: bool)

const View := preload("res://game/game_view.gd")

const LANES: int = 6
const LEAD_IN: float = 2.0
const COUNTDOWN: float = 3.0
const END_PAD: float = 1.5
const FINISH_FADE_SEC: float = 0.8    ## 곡이 끝나 결과로 넘어갈 때 음악을 줄이는 시간(웹 _stopSource(0.8))
const HOLD_RESUME_GRACE: float = 0.3   ## 재개 직후 이 시간 동안은 키가 떼어져 있어도 hold를 끊지 않는다
const MOUSE_ID: int = -1000

const DEFAULT_TAP: Array[int] = [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L]
const DEFAULT_FLICK: Array[int] = [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O]

## 지금 음악 시계를 쓰는 게임(나중에 만든 게임이 시작한 음악을 먼저 만든 게임이 지우면서 끄지 않게)
static var _clock_owner: int = 0

var _clock: Object = null
var _audio: Node = null
var _judge: PBJudge = null
var _lanes: PBLaneInput = null
var _view: View = null

var _stat_process_usec: int = 0
var _state: String = "idle"     ## idle, ready, playing, paused, countdown, finished
var _stream: AudioStream = null
var _meta: Dictionary = {}
var _settings: Dictionary = {}
var _autoplay: bool = false
var _hit_sound: bool = true
var _offset_sec: float = 0.0
var _approach: float = 1.15
var _beat_len: float = 0.0
var _beat_phase: float = 0.0
var _audio_dur: float = 0.0
var _finish_at: float = 1.0
var _paused_song: float = -LEAD_IN
var _resume_at_usec: int = 0
var _finished_fired: bool = false
var _clear_shown: bool = false
var _result: Dictionary = {}


func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_view = View.new()
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_view)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## cfg: {stream, chart, meta:{title, artist, bpm, offset, difficulty, level}, settings(스냅샷), clock(선택)}
func setup(cfg: Dictionary) -> void:
	Input.use_accumulated_input = false
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	_audio = tree.root.get_node_or_null(^"AudioEngine") if tree != null else null
	var c: Variant = cfg.get("clock")
	_clock = c as Object if c is Object else _audio
	_stream = cfg.get("stream") as AudioStream
	var m: Variant = cfg.get("meta")
	_meta = (m as Dictionary).duplicate() if m is Dictionary else {}
	var s: Variant = cfg.get("settings")
	_settings = (s as Dictionary).duplicate(true) if s is Dictionary else {}
	_autoplay = bool(_settings.get("autoplay", false))
	_hit_sound = _settings.get("hitSound") != false
	_offset_sec = clampf(PBJudge.js_num(_settings.get("audioOffsetMs", 0.0), 0.0), -1000.0, 1000.0) / 1000.0
	if _audio != null and _audio.has_method(&"set_volumes") and (_settings.has("musicVolume") or _settings.has("sfxVolume")):
		var cur: Vector2 = _audio.call(&"get_volumes") if _audio.has_method(&"get_volumes") else Vector2(0.8, 0.7)
		_audio.call(&"set_volumes", PBJudge.js_num(_settings.get("musicVolume"), cur.x) if _settings.has("musicVolume") else cur.x,
			PBJudge.js_num(_settings.get("sfxVolume"), cur.y) if _settings.has("sfxVolume") else cur.y)
	var speed: float = clampf(PBJudge.js_num(_settings.get("noteSpeed", 8.0), 8.0), 1.0, 12.0)
	_approach = 0.35 + (12.0 - speed) * 0.2

	_judge = PBJudge.new(cfg.get("chart"), bool(_settings.get("easyFlick", false)), _autoplay)
	var keys_tap: Variant = _settings.get("keysTap", DEFAULT_TAP)
	var keys_flick: Variant = _settings.get("keysFlick", DEFAULT_FLICK)
	_lanes = PBLaneInput.new(keys_tap, keys_flick)
	_lanes.on_press = _press
	_lanes.on_release = _release

	_audio_dur = _stream.get_length() if _stream != null else 0.0
	if _judge.count > 0:
		_finish_at = maxf(_judge.last_end + END_PAD, minf(_audio_dur + 0.3, _judge.last_end + 5.0))
	else:
		_finish_at = maxf(_audio_dur + 0.3, 1.0)
	var bpm: float = PBJudge.js_num(_meta.get("bpm"), 0.0)
	_beat_len = 60.0 / bpm if bpm >= 30.0 and bpm <= 400.0 else 0.0
	_beat_phase = PBJudge.js_num(_meta.get("offset"), 0.0) if _meta.get("offset") != null else _estimate_phase(_judge, _beat_len)

	var tap_labels: PackedStringArray = PackedStringArray()
	var flick_labels: PackedStringArray = PackedStringArray()
	for k in _lanes.tap_keys:
		tap_labels.append(PBLaneInput.key_label(k))
	for k in _lanes.flick_keys:
		flick_labels.append(PBLaneInput.key_label(k))
	_view.configure({
		"meta": _meta,
		"bg_dim": clampf(PBJudge.js_num(_settings.get("bgDim", 0.5), 0.5), 0.0, 1.0),
		"tap_labels": tap_labels,
		"flick_labels": flick_labels,
		"autoplay": _autoplay,
	})
	_view.judge = _judge
	_view.approach = _approach
	_view.beat_len = _beat_len
	_view.beat_phase = _beat_phase
	_view.lead_in = LEAD_IN
	_state = "ready"
	_paused_song = -LEAD_IN
	_finished_fired = false
	_clear_shown = false
	_result = {}


## 노트 시각들로부터 박 위상 추정(meta.offset이 없을 때 비트 라인용, 웹 estimatePhase)
static func _estimate_phase(j: PBJudge, beat: float) -> float:
	if j.count == 0 or not (beat > 0.0):
		return 0.0
	var sx: float = 0.0
	var sy: float = 0.0
	for i in j.count:
		var a: float = (j.note_t[i] / beat) * TAU
		sx += cos(a)
		sy += sin(a)
	var ph: float = atan2(sy, sx) / TAU * beat
	return fmod(fmod(ph, beat) + beat, beat)


## 약 2초 리드인 뒤 음악 시작
func start() -> void:
	if _state != "ready" or _clock == null:
		return
	_clock.call(&"music_load", _stream)
	_clock.call(&"music_start", LEAD_IN)
	_clock_owner = get_instance_id()
	_state = "playing"


func pause() -> void:
	var st: String = _state
	if st != "playing" and st != "countdown":
		return
	if st == "playing":
		_paused_song = song_time()
		_clock.call(&"music_pause")
	_state = "paused"
	_view.set_paused(true)
	pause_changed.emit(true)


## 3-2-1 카운트다운 뒤 재개(카운트다운 동안 곡 시각은 멈춘 곳에 고정)
func resume() -> void:
	if _state != "paused":
		return
	_resume_at_usec = Time.get_ticks_usec() + int(COUNTDOWN * 1e6)
	_state = "countdown"
	_view.set_paused(false)
	pause_changed.emit(false)


func is_paused() -> bool:
	return _state == "paused"


func state() -> String:
	return _state


func _toggle() -> void:
	if _state == "playing" or _state == "countdown":
		pause()
	elif _state == "paused":
		resume()


## 지금 곡 시각(초)
func song_time() -> float:
	match _state:
		"idle", "ready":
			return -LEAD_IN
		"paused", "countdown":
			return _paused_song
	if _clock == null:
		return -LEAD_IN
	return float(_clock.call(&"music_time")) - _offset_sec


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			if _state == "playing" or _state == "countdown":
				pause()
			if _lanes != null:
				_lanes.release_all(song_time())
		NOTIFICATION_EXIT_TREE:
			# 웹 destroy(): 이 게임이 시작한 음악이면 멈춘다
			if _clock_owner == get_instance_id():
				_clock_owner = 0
				if _clock != null and _state != "finished":
					_clock.call(&"music_stop")


# ---------------------------------------------------------------- 입력
func _input(event: InputEvent) -> void:
	if _lanes == null or _state == "idle" or _state == "finished" or not is_visible_in_tree():
		return
	var ek: InputEventKey = event as InputEventKey
	if ek != null:
		var code: int = ek.physical_keycode if ek.physical_keycode != KEY_NONE else ek.keycode
		if code == KEY_ESCAPE:
			if ek.pressed and not ek.echo:
				_toggle()
			get_viewport().set_input_as_handled()
			return
		if not _lanes.is_lane_key(code):
			return
		get_viewport().set_input_as_handled()
		if ek.echo:
			return
		var t: float = song_time()
		if ek.pressed:
			_lanes.key_down(code, t)
		else:
			_lanes.key_up(code, t)
		return
	var mb: InputEventMouseButton = event as InputEventMouseButton
	if mb != null:
		if mb.device == InputEvent.DEVICE_ID_EMULATION or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		_pointer(MOUSE_ID, mb.pressed, mb.position, true)
		return
	var mm: InputEventMouseMotion = event as InputEventMouseMotion
	if mm != null:
		if mm.device != InputEvent.DEVICE_ID_EMULATION and _lanes.has_pointer(MOUSE_ID):
			_pointer_move(MOUSE_ID, mm.position)
		return
	var st: InputEventScreenTouch = event as InputEventScreenTouch
	if st != null:
		if st.device != InputEvent.DEVICE_ID_EMULATION:
			_pointer(st.index, st.pressed, st.position, false)
		return
	var sd: InputEventScreenDrag = event as InputEventScreenDrag
	if sd != null and sd.device != InputEvent.DEVICE_ID_EMULATION and _lanes.has_pointer(sd.index):
		_pointer_move(sd.index, sd.position)


func _local(p: Vector2) -> Vector2:
	return _view.get_global_transform_with_canvas().affine_inverse() * p


func _pointer(id: int, pressed: bool, pos: Vector2, _is_mouse: bool) -> void:
	var t: float = song_time()
	if pressed:
		if _state != "playing":
			return
		var lp: Vector2 = _local(pos)
		if not Rect2(Vector2.ZERO, _view.size).has_point(lp):
			return
		_lanes.pointer_down(id, _view.lane_at(lp), lp.y, t, Time.get_ticks_msec())
	else:
		_lanes.pointer_up(id, t)


func _pointer_move(id: int, pos: Vector2) -> void:
	_lanes.pointer_move(id, _local(pos).y, song_time(), Time.get_ticks_msec())


func _press(lane: int, kind: String, t: float) -> void:
	if _state != "playing":
		return
	_view.press(lane, kind)
	if kind == "tap":
		_sfx("tap")
	if _autoplay:
		return
	_judge.press(lane, kind, t)


func _release(lane: int, t: float) -> void:
	if _state != "playing" or _autoplay:
		return
	_judge.release(lane, t)


func _sfx(sfx_name: String) -> void:
	if _hit_sound and _audio != null:
		_audio.call(&"sfx", sfx_name)


# ---------------------------------------------------------------- 프레임
func _process(delta: float) -> void:
	if _judge == null:
		return
	var t0: int = Time.get_ticks_usec()
	var st: String = _state
	var now: float = song_time()
	var cd: float = -1.0
	if st == "countdown":
		var remain: float = float(_resume_at_usec - Time.get_ticks_usec()) * 1e-6
		if remain <= 0.0:
			_clock.call(&"music_resume")
			_state = "playing"
			st = _state
			now = song_time()
			_judge.hold_grace_until = now + HOLD_RESUME_GRACE
		else:
			cd = remain
	if st == "playing":
		_judge.advance(now, _lanes.down_mask())
		_drain_events()
		if not _clear_shown and _judge.all_judged() and now > _judge.last_end:
			_clear_shown = true
			var c: PackedInt32Array = _judge.counts
			var txt: String = "ALL PERFECT" if c[PBJudge.J_PERFECT] == _judge.total else ("FULL COMBO" if c[PBJudge.J_MISS] == 0 else "CLEAR")
			_view.banner(txt)
		if now >= _finish_at:
			_finish()
	else:
		_drain_events()
	var v: View = _view
	v.song_time = now
	v.state = _state
	v.score = _judge.score()
	v.combo = _judge.combo
	v.accuracy = _judge.live_accuracy()
	v.countdown = cd
	var dur: float = maxf(maxf(_judge.last_end, _audio_dur), 1.0)
	v.progress = clampf(now / dur, 0.0, 1.0)
	var hold_mask: int = 0
	var down_mask: int = 0
	for l in LANES:
		if _judge.active_hold[l] >= 0:
			hold_mask |= 1 << l
		if _autoplay:
			if _judge.auto_lane_down(l, now):
				down_mask |= 1 << l
		elif _lanes.is_down(l):
			down_mask |= 1 << l
	v.holding_mask = hold_mask
	v.lane_down_mask = down_mask
	v.frame(delta)
	_stat_process_usec = Time.get_ticks_usec() - t0


func _drain_events() -> void:
	if not _judge.has_events():
		return
	for ev: Dictionary in _judge.take_events():
		if ev["type"] == "press":
			_view.press(int(ev["lane"]), str(ev["kind"]))
			if ev["kind"] == "tap":
				_sfx("tap")
			continue
		var j: int = PBJudge.J_NAMES.find(str(ev["judgement"]))
		_view.judge_fx(int(ev["lane"]), j, str(ev["note_type"]), int(ev["timing"]), int(ev["combo"]))
		var sfx_name: String = ev["sfx"]
		if not sfx_name.is_empty():
			_sfx(sfx_name)


func _finish() -> void:
	if _finished_fired:
		return
	_finished_fired = true
	_result = _judge.build_result()
	_judge.take_events()
	_state = "finished"
	if _clock_owner == get_instance_id():
		# 웹 _finish(): _stopSource(0.8) — 남은 소리를 0.8초 동안 줄이며 멈춘다
		if _clock.has_method(&"music_stop") and _clock.get_method_argument_count(&"music_stop") >= 1:
			_clock.call(&"music_stop", FINISH_FADE_SEC)
		else:
			_clock.call(&"music_stop")
		_clock_owner = 0
	finished.emit(_result.duplicate(true))


# ---------------------------------------------------------------- 테스트·디버그
## {songTime, score, combo, maxCombo, counts, state('leadin' = 리드인 중), total, early, late, result(끝난 뒤), notes(with_notes일 때)}
func debug_state(with_notes: bool = false) -> Dictionary:
	var t: float = song_time()
	var st: String = _state
	if st == "playing" and t < 0.0:
		st = "leadin"
	var d: Dictionary = {
		"songTime": t,
		"score": _judge.score() if _judge != null else 0,
		"combo": _judge.combo if _judge != null else 0,
		"maxCombo": _judge.max_combo if _judge != null else 0,
		"counts": _judge.counts_dict() if _judge != null else {"perfect": 0, "great": 0, "good": 0, "miss": 0},
		"state": st,
		"total": _judge.total if _judge != null else 0,
		"early": _judge.early if _judge != null else 0,
		"late": _judge.late if _judge != null else 0,
		"result": _result.duplicate(true) if not _result.is_empty() else null,
	}
	if with_notes and _judge != null:
		d["notes"] = _judge.debug_notes()
	return d


## 판정선 위 레인 중심의 캔버스(뷰포트) 좌표. 포인터 입력 테스트용
func lane_point(lane: int) -> Vector2:
	return _view.get_global_transform_with_canvas() * _view.lane_point(lane)


## 렌더러 진단: 마지막 프레임에 그린 노트·살아 있는 파티클 수, 스크립트 시간(마이크로초: _process, 레이어 _draw 합계)
func debug_render() -> Dictionary:
	return {"notes": _view.stat_notes_drawn, "particles": _view.stat_particles,
		"processUsec": _stat_process_usec, "drawUsec": _view.stat_draw_usec_last}
