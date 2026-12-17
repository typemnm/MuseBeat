extends VBoxContainer
## 오프셋 측정 모달(웹 openCalibration). 100 BPM 클릭(4박마다 강세)에 맞춰 연습 4번 + 측정 16번 누르면
## PBCalib.calibrate_offset으로 추천 오디오 오프셋을 계산한다.
## 시계: 클릭 트랙(AudioEngine.make_click_track)을 음악으로 재생하고, 누른 시각을 입력 순간의 AudioEngine.music_time()으로 잰다.
## k번째 클릭은 music_time 축에서 정확히 k * 0.6초이므로 탭 − 클릭 편차의 중앙값이 곧 게임에 필요한 audioOffsetMs다
## (게임도 같은 시계를 쓴다. 늦게 들으면/누르면 양수).
##   var cal := Calibration.new(); cal.open()      # 모달을 연다(이 노드가 모달 본문)
##   cal.close()                                   # 정리하며 닫기(화면을 떠날 때)
## 입력: Space · 탭 키 · 플릭 키 · 가운데 원 클릭(첫 입력이 클릭을 시작한다), 포커스된 원에서 Enter = 시작.

signal applied(ms: int)
signal closed

const BPM: float = 100.0
const WARMUP: int = 4
const COUNT: int = 16
const MAX_CLICKS: int = 40
const LEAD: float = 0.6
const BEAT: float = 60.0 / BPM

## ready | starting | running | result | fail | closed
var phase: String = "ready"
var clicks: Array[float] = []       # 지금까지 "예약된"(곧 울릴) 클릭 시각(웹처럼 0.2초 앞까지)
var taps: Array[float] = []
var result: Variant = null
var fail_message: String = ""
var modal: PBModal = null
var pad: _Pad
var run: int = 0

var _lead_label: RichTextLabel
var _dots: _Dots
var _result_box: VBoxContainer
var _audio: Node = null
var _audio_started: bool = false
var _click_loaded: bool = false
var _click_stream: AudioStreamWAV = null


## 가운데 큰 원(웹 .calib-pad)
class _Pad extends Control:
	var owner_cal: Object
	var main_text: String = ""
	var sub_text: String = ""
	var pulse: float = 0.0
	var ring: float = 0.0
	var hit: float = 0.0

	func _init(p_owner: Object) -> void:
		owner_cal = p_owner
		focus_mode = Control.FOCUS_ALL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = Vector2(180, 180)
		size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)

	func set_text(m: String, s: String) -> void:
		main_text = m
		sub_text = s
		queue_redraw()

	## Enter(포커스된 원) = 시작
	func kit_activate() -> void:
		owner_cal.call("_pad_activate")

	func _gui_input(event: InputEvent) -> void:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			accept_event()
			owner_cal.call("tap")

	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var r: float = 84.0
		# 바탕: 가운데 위쪽이 밝은 원형 그라디언트(펄스에 따라 시안이 밝아짐)
		var steps: int = 14
		for i in steps:
			var k: float = 1.0 - float(i) / float(steps)
			var col: Color = Color(0.02, 0.03, 0.11, 0.55).lerp(Color(PBTheme.VIOLET, 0.1), clampf((1.0 - k) * 1.6, 0.0, 1.0))
			col = col.lerp(Color(PBTheme.CYAN, 0.12 + pulse * 0.3), clampf((1.0 - k) * 1.6 - 0.6, 0.0, 1.0))
			draw_circle(c + Vector2(0, -r * 0.12 * (1.0 - k)), r * k, col, true, -1.0, true)
		var border: Color = PBTheme.LINE_STRONG
		if has_focus():
			border = PBTheme.CYAN
			draw_arc(c, r + 3.0, 0, TAU, 72, Color(PBTheme.CYAN, 0.25), 6.0, true)
		draw_arc(c, r, 0, TAU, 72, border, 1.2, true)
		if hit > 0.0:
			var a: float = hit / 0.26
			draw_arc(c, r + 1.0, 0, TAU, 72, Color(PBTheme.LEMON, a), 2.0 + a * 2.0, true)
			draw_arc(c, r + 6.0, 0, TAU, 72, Color(PBTheme.LEMON, 0.35 * a), 10.0, true)
		if ring > 0.001:
			var rr: float = (r + 6.0) * (1.0 + (1.0 - ring) * 0.22)
			draw_arc(c, rr, 0, TAU, 80, Color(PBTheme.CYAN, ring), 2.0, true)
			draw_arc(c, rr, 0, TAU, 80, Color(PBTheme.CYAN, ring * 0.25), 9.0, true)
		var fm: Font = PBTheme.font(800)
		var fs: Font = PBTheme.font(500)
		var h1: float = fm.get_height(24)
		var h2: float = fs.get_height(12)
		var top: float = c.y - (h1 + h2 + 3.0) * 0.5
		PBDraw.text(self, main_text, Rect2(10, top, size.x - 20, h1), fm, 24, PBTheme.TEXT, 0)
		PBDraw.text(self, sub_text, Rect2(10, top + h1 + 3.0, size.x - 20, h2), fs, 12, PBTheme.TEXT_DIM, 0)


## 진행 점(웹 .calib-dots): 연습 4개(바이올렛) + 측정 16개(시안)
class _Dots extends Control:
	var lit: int = 0:
		set(v):
			lit = v
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(20 * 14 + 8, 12)
		size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var x: float = 5.0
		for i in WARMUP + COUNT:
			if i == WARMUP:
				x += 8.0
			var warm: bool = i < WARMUP
			var on: bool = i < lit
			var col: Color
			if warm:
				col = PBTheme.VIOLET if on else Color(PBTheme.VIOLET, 0.22)
			else:
				col = PBTheme.CYAN if on else Color(1, 1, 1, 0.14)
			if on and not warm:
				draw_circle(Vector2(x, 6), 7.0, Color(PBTheme.CYAN, 0.18), true, -1.0, true)
			draw_circle(Vector2(x, 6), 4.4, col, true, -1.0, true)
			x += 14.0


func _init() -> void:
	add_theme_constant_override("separation", 16)
	alignment = BoxContainer.ALIGNMENT_CENTER
	var kbd: String = "[bgcolor=#ffffff1a][color=#eef3ff][b] Space [/b][/color][/bgcolor]"
	_lead_label = PBKit.rich("[center]일정한 박자로 ‘틱’ 소리가 납니다. 소리에 맞춰 %s(또는 탭 키)나 아래 원을 누르세요.\n처음 %d번은 연습이고, 다음 %d번으로 측정합니다.[/center]" % [kbd, WARMUP, COUNT], 15, PBTheme.TEXT_DIM)
	_lead_label.add_theme_constant_override("line_separation", 6)
	add_child(_lead_label)
	pad = _Pad.new(self)
	pad.name = "CalibPad"
	add_child(pad)
	_dots = _Dots.new()
	add_child(_dots)
	_result_box = PBKit.vbox(10)
	_result_box.visible = false
	add_child(_result_box)
	pad.set_text("시작", "Space 또는 클릭")
	set_process(false)


## 모달을 연다. 미리듣기를 먼저 멈춘다.
func open() -> PBModal:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	_audio = tree.root.get_node_or_null(^"AudioEngine") if tree != null else null
	PBKit.sfx("uiSelect")
	_stop_preview()
	modal = PBKit.modal({
		"title": "오프셋 측정", "sub": "%d BPM" % int(BPM), "body": self,
		"focus": pad,
		"buttons": [{"label": "취소", "value": null}],
		"on_key": _on_key,
		"on_button": _on_button,
		"on_close": _on_close,
	})
	return modal


## 정리하며 닫는다(값 null).
func close() -> void:
	if modal != null and not modal.is_closing():
		modal.close(null)


func is_open() -> bool:
	return modal != null and not modal.is_closing() and phase != "closed"


## 테스트·진단용 상태
func debug_state() -> Dictionary:
	return {"phase": phase, "clicks": clicks.duplicate(), "taps": taps.duplicate(),
		"result": (result as Dictionary).duplicate() if result is Dictionary else null, "fail": fail_message, "audio": _audio_started}


func _now() -> float:
	if _audio == null:
		return 0.0
	return float(_audio.call(&"music_time"))


func _stop_preview() -> void:
	if _audio != null and _audio.has_method(&"stop_preview"):
		_audio.call(&"stop_preview")


func _stop_audio() -> void:
	set_process(false)
	if _audio_started and _audio != null:
		_audio.call(&"music_stop")
	_audio_started = false
	pad.ring = 0.0
	pad.pulse = 0.0
	pad.queue_redraw()


func _set_buttons() -> void:
	if modal == null or modal.is_closing():
		return
	match phase:
		"result":
			modal.set_buttons([{"label": "취소", "value": null}, {"label": "다시 측정", "value": "retry", "close": false},
				{"label": "적용", "value": "apply", "primary": true}])
		"fail":
			modal.set_buttons([{"label": "취소", "value": null}, {"label": "다시 측정", "value": "retry", "primary": true, "close": false}])
		_:
			modal.set_buttons([{"label": "취소", "value": null}])


func _focus_primary() -> void:
	if modal == null or modal.is_closing():
		return
	for b: PBButton in modal.get_buttons():
		if b.kind == "primary" and is_instance_valid(b) and not b.is_queued_for_deletion():
			b.grab_focus()
			return


func _paint_dots() -> void:
	_dots.lit = taps.size()


func _show_pad(on: bool) -> void:
	pad.visible = on
	_dots.visible = on
	_result_box.visible = not on


func _clear_result() -> void:
	for c in _result_box.get_children():
		_result_box.remove_child(c)
		c.queue_free()


## 클릭 시작(웹 start)
func start() -> void:
	run += 1
	_stop_audio()
	_stop_preview()
	phase = "starting"
	clicks.clear()
	taps.clear()
	result = null
	fail_message = ""
	_clear_result()
	_show_pad(true)
	_paint_dots()
	_set_buttons()
	pad.set_text("준비 중…", "")
	if not pad.has_focus():
		pad.grab_focus.call_deferred()
	if _audio == null or not _audio.has_method(&"make_click_track"):
		_fail("오디오를 시작하지 못했어요. 화면을 한 번 클릭한 뒤 다시 측정해 주세요.")
		return
	if _click_stream == null:
		_click_stream = _audio.call(&"make_click_track", BPM, MAX_CLICKS, 4)
	_audio.call(&"music_load", _click_stream)
	_click_loaded = true
	_audio.call(&"music_start", LEAD)
	_audio_started = true
	phase = "running"
	pad.set_text("듣고 누르기", "연습 0 / %d" % WARMUP)
	_pump()
	set_process(true)


## 0.2초 앞까지의 클릭을 "예약"한다(웹 pump). 클릭이 다 떨어지면 마지막 클릭에 답할 시간을 준 뒤 평가한다.
func _pump() -> void:
	var now: float = _now()
	var horizon: float = now + 0.2
	while clicks.size() < MAX_CLICKS and float(clicks.size()) * BEAT < horizon:
		clicks.append(float(clicks.size()) * BEAT)
	if clicks.size() >= MAX_CLICKS and now > clicks[clicks.size() - 1] + BEAT:
		_finish()


func _process(delta: float) -> void:
	if phase != "running":
		set_process(false)
		return
	_pump()
	if phase != "running":
		return
	var now: float = _now()
	var last: float = -1.0
	for k in range(clicks.size() - 1, -1, -1):
		if clicks[k] <= now:
			last = clicks[k]
			break
	var p: float = 0.0 if last < 0.0 else exp(-(now - last) * 7.0)
	pad.ring = p
	pad.pulse = p
	pad.hit = maxf(0.0, pad.hit - delta)
	pad.queue_redraw()


func _pad_activate() -> void:
	if phase == "ready":
		start()


## 누름 한 번(웹 tap). 준비·실패 상태면 시작한다.
func tap() -> void:
	if phase == "ready" or phase == "fail":
		start()
		return
	if phase != "running" or clicks.is_empty():
		return
	var t: float = _now()
	if t < clicks[0] - BEAT / 2.0:
		return   # 첫 클릭 전: 답이 아님
	taps.append(t)
	_paint_dots()
	pad.hit = 0.26
	pad.queue_redraw()
	var n: int = taps.size()
	if n <= WARMUP:
		pad.set_text("듣고 누르기", "연습 %d / %d" % [n, WARMUP])
	else:
		pad.set_text(str(n - WARMUP), "측정 %d / %d" % [n - WARMUP, COUNT])
	if n >= WARMUP + COUNT:
		_finish()


static func _sign(v: float) -> String:
	var s: String = str(int(v)) if floorf(v) == v else String.num(v, 1)
	return ("+" if v > 0.0 else "") + s


func _finish() -> void:
	if phase != "running":
		return
	_stop_audio()
	var measured: Array = taps.slice(WARMUP)
	var r: Variant = PBCalib.calibrate_offset(measured, clicks, {"outlierMs": 200, "minValid": 10})
	if r == null:
		var got: int = maxi(0, taps.size() - WARMUP)
		if got < COUNT:
			_fail("입력이 부족해요 (%d / %d번). 소리에 맞춰 끝까지 눌러 주세요." % [got, COUNT])
		else:
			_fail("소리와 많이 어긋난 입력이 많아 값을 계산하지 못했어요. 다시 측정해 주세요.")
		return
	result = r
	phase = "result"
	var res: Dictionary = r
	var cur: float = float(Settings.data.get("audioOffsetMs", 0.0))
	var sug: int = int(res["suggestedMs"])
	var spread: int = int(res["spreadMs"])
	_clear_result()
	var lab: Label = PBKit.label("추천 오디오 오프셋", 13, PBTheme.TEXT_DIM, 500)
	lab.add_theme_font_override("font", PBTheme.font_var(500, 0.8))
	lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result_box.add_child(lab)
	var big: RichTextLabel = PBKit.rich("[center]%s%s[/center]" % [_sign(float(sug)), PBTheme.small("ms", 16)], 40, PBTheme.TEXT)
	big.name = "CalibValue"
	big.add_theme_font_override("normal_font", PBTheme.font(800))
	_result_box.add_child(big)
	var chips: HFlowContainer = HFlowContainer.new()
	chips.alignment = FlowContainer.ALIGNMENT_CENTER
	chips.add_theme_constant_override("h_separation", 8)
	chips.add_theme_constant_override("v_separation", 8)
	chips.add_child(PBChip.new("중앙값 [b]%sms[/b]" % _sign(float(res["medianMs"]))))
	chips.add_child(PBChip.new("편차 [b]±%dms[/b]" % spread, "warn" if spread > 50 else ""))
	chips.add_child(PBChip.new("유효 입력 [b]%d / %d[/b]" % [int(res["used"]), int(res["used"]) + int(res["dropped"])]))
	chips.add_child(PBChip.new("현재 설정 [b]%sms[/b]" % _sign(cur)))
	_result_box.add_child(chips)
	var note: String
	if spread > 50:
		note = "입력 간격이 많이 흔들렸어요. 정확한 값을 원하면 다시 측정해 보세요."
	else:
		note = "적용하면 오디오 오프셋이 %sms로 바뀝니다. 양수일수록 노트 판정이 늦어집니다." % _sign(float(sug))
	var nl: RichTextLabel = PBKit.rich("[center]" + note + "[/center]", 14, PBTheme.TEXT_DIM)
	_result_box.add_child(PBKit.margin(nl, 0, 4, 0, 0))
	_show_pad(false)
	_set_buttons()
	_focus_primary.call_deferred()
	PBKit.sfx("uiSelect")


func _fail(msg: String) -> void:
	_stop_audio()
	phase = "fail"
	fail_message = msg
	_clear_result()
	var l: RichTextLabel = PBKit.rich("[center]" + msg + "[/center]", 15, PBTheme.MAGENTA)
	l.name = "CalibFail"
	l.add_theme_font_override("normal_font", PBTheme.font(600))
	_result_box.add_child(PBKit.margin(l, 0, 6, 0, 6))
	_show_pad(false)
	_set_buttons()
	_focus_primary.call_deferred()


# ---------------------------------------------------------------- 모달 콜백
func _on_key(ev: InputEventKey) -> bool:
	var code: int = ev.physical_keycode if ev.physical_keycode != KEY_NONE else ev.keycode
	var is_tap: bool = code == KEY_SPACE or _in_keys("keysTap", code) or _in_keys("keysFlick", code)
	if is_tap and (phase == "ready" or phase == "starting" or phase == "running"):
		if not ev.echo:
			tap()
		return true
	return false


func _in_keys(kind: String, code: int) -> bool:
	var v: Variant = Settings.data.get(kind, [])
	if v is Array:
		for c: Variant in v:
			if int(c) == code:
				return true
	return false


func _on_button(value: Variant, _m: PBModal) -> bool:
	if typeof(value) == TYPE_STRING and value == "retry":
		start()
		return false
	if typeof(value) == TYPE_STRING and value == "apply" and result is Dictionary:
		var ms: int = clampi(int((result as Dictionary)["suggestedMs"]), -300, 300)
		Settings.set_value("audioOffsetMs", float(ms))
		var shown: int = int(Settings.data.get("audioOffsetMs", 0.0))
		PBKit.toast("오디오 오프셋을 %s%dms로 설정했어요" % ["+" if shown > 0 else "", shown], "ok")
		applied.emit(shown)
	return true


func _on_close(_value: Variant) -> void:
	run += 1
	_stop_audio()
	if _click_loaded and _audio != null:
		_audio.call(&"music_load", null)   # 클릭 트랙을 음악 시계에서 내린다
		_click_loaded = false
	phase = "closed"
	closed.emit()
