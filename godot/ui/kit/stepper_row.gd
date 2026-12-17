class_name PBStepperRow
extends PBSettingRow
## 값 고르기 설정 줄: ‹ 값 › . ←→(또는 ‹ › 클릭)로 이전/다음. 끝에서 멈춘다(wrap_around이면 돈다).
## 두 가지 방식:
##   1) 선택지 목록
##     var r := PBStepperRow.new("최대 FPS", "0이면 제한 없음", [[0, "제한 없음"], [60, "60"], [144, "144"]], Settings.data["maxFps"])
##   2) 숫자 범위(Shift = 미세 단위)
##     var r := PBStepperRow.numeric("곡별 오프셋", "", -300.0, 300.0, 10.0, 1.0, 0.0,
##         func(v: float) -> String: return "%+d ms" % int(v))
##   r.value_changed.connect(func(v: Variant) -> void: ...)
## value: 지금 값(선택지 방식이면 선택지의 값). 값 칸에는 fmt 결과(BBCode) 또는 선택지 이름이 나온다.

signal value_changed(value: Variant)

var value: Variant = null
var wrap_around: bool = false
## 값을 바꿀 때 효과음
var adjust_sfx: String = "uiMove"
var fmt: Callable = Callable()

var _options: Array = []      # [[값, 이름]]
var _index: int = 0
var _numeric: bool = false
var _min: float = 0.0
var _max: float = 0.0
var _step: float = 1.0
var _fine: float = 1.0
var _prev_btn: PBButton
var _next_btn: PBButton
var _center: Label


func _init(p_label: String = "", p_desc: String = "", p_options: Array = [], p_value: Variant = null) -> void:
	super._init(p_label, p_desc)
	_prev_btn = _arrow("chevron_left", -1)
	control_slot.add_child(_prev_btn)
	_center = PBKit.label("", 16, PBTheme.TEXT, 700)
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_center.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_center.clip_text = true
	control_slot.add_child(_center)
	_next_btn = _arrow("chevron_right", 1)
	control_slot.add_child(_next_btn)
	set_options(p_options, p_value)


## 숫자 범위 방식으로 만든다. 돌려주는 값은 PBStepperRow다(`as PBStepperRow`로 받는다).
## 이 스크립트 안에서 자기 class_name(PBStepperRow)을 정적 함수의 타입으로 쓰면 종료 때 스크립트들이 해제되지 않아
## (Godot 4.7에서 확인: 테마·그리기 캐시까지 누수로 남는다) 자기 자신은 이름 대신 불러온 스크립트로 만든다.
static func numeric(p_label: String, p_desc: String, p_min: float, p_max: float, p_step: float, p_fine: float,
		p_value: float, p_fmt: Callable = Callable()) -> PBSettingRow:
	var r: Variant = (load("res://ui/kit/stepper_row.gd") as GDScript).new(p_label, p_desc)
	r.set_numeric(p_min, p_max, p_step, p_fine, p_value, p_fmt)
	return r as PBSettingRow


## 숫자 범위 방식으로 바꾼다(numeric()이 쓴다).
func set_numeric(p_min: float, p_max: float, p_step: float, p_fine: float, p_value: float, p_fmt: Callable = Callable()) -> void:
	_numeric = true
	_min = p_min
	_max = p_max
	_step = p_step if p_step > 0.0 else 1.0
	_fine = p_fine if p_fine > 0.0 else _step
	fmt = p_fmt
	value = clampf(p_value, p_min, p_max)
	_paint()


func _arrow(icon: String, dir: int) -> PBButton:
	var b: PBButton = PBButton.new("", "ghost", "sm", icon)
	b.focus_mode = Control.FOCUS_NONE
	b.hover_focus = false
	b.press_sfx = ""
	b.custom_minimum_size = Vector2(34, 30)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.pressed.connect(func() -> void:
		grab_focus()
		adjust(dir, false))
	return b


## 선택지 방식: options = [[값, 이름], ...]. selected와 같은 값을 고른다(없으면 첫 번째).
func set_options(options: Array, selected: Variant = null) -> void:
	_numeric = false
	_options = options.duplicate()
	_index = 0
	for i in _options.size():
		if _same(_options[i][0], selected):
			_index = i
			break
	value = _options[_index][0] if not _options.is_empty() else null
	_paint()


static func _same(a: Variant, b: Variant) -> bool:
	if (typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT) and (typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT):
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


## 값을 고른다(선택지 방식은 같은 값의 선택지, 숫자 방식은 범위로 자름). 바뀌었으면 true.
func set_value(v: Variant, emit: bool = false) -> bool:
	if _numeric:
		var nv: float = clampf(snappedf(float(v), 0.0001), _min, _max)
		if value != null and is_equal_approx(nv, float(value)):
			return false
		value = nv
	else:
		var found: int = -1
		for i in _options.size():
			if _same(_options[i][0], v):
				found = i
				break
		if found < 0 or found == _index:
			return false
		_index = found
		value = _options[_index][0]
	_paint()
	if emit:
		value_changed.emit(value)
	return true


func adjust(dir: int, fine: bool = false) -> bool:
	var changed: bool = false
	if _numeric:
		var unit: float = _fine if fine else _step
		var nv: float = float(value) + float(dir) * unit
		if wrap_around:
			if nv > _max + 1e-6:
				nv = _min
			elif nv < _min - 1e-6:
				nv = _max
		changed = set_value(nv, true)
	elif not _options.is_empty():
		var ni: int = _index + dir
		if wrap_around:
			ni = posmod(ni, _options.size())
		ni = clampi(ni, 0, _options.size() - 1)
		changed = set_value(_options[ni][0], true)
	if changed:
		PBKit.sfx(adjust_sfx)
	return changed


func kit_activate() -> void:
	# Enter: 다음 값(끝이면 처음으로)
	var old_wrap: bool = wrap_around
	wrap_around = true
	adjust(1, false)
	wrap_around = old_wrap


## 지금 값의 표시 글자
func value_text() -> String:
	if _numeric:
		return str(fmt.call(value)) if fmt.is_valid() else String.num(float(value), 2)
	if _options.is_empty():
		return ""
	return str(_options[_index][1])


func _paint() -> void:
	if _center == null:
		return
	var t: String = value_text()
	_center.text = t if not t.contains("[") else ""
	set_value_text("")
	if t.contains("["):
		set_value_text(t)
		_center.text = ""
	var at_min: bool
	var at_max: bool
	if _numeric:
		at_min = float(value) <= _min + 1e-6
		at_max = float(value) >= _max - 1e-6
	else:
		at_min = _index <= 0
		at_max = _index >= _options.size() - 1
	_prev_btn.disabled = at_min and not wrap_around
	_next_btn.disabled = at_max and not wrap_around
	_prev_btn.queue_redraw()
	_next_btn.queue_redraw()
