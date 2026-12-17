class_name PBSliderRow
extends PBSettingRow
## 슬라이더 설정 줄(웹 .set-row + .slider). ←→ = step, Shift+←→ = fine, 마우스로 누르고 끌기.
##   var r := PBSliderRow.new("노트 속도", "높을수록 노트가 빠르게 내려옵니다", 1.0, 12.0, 0.5, 0.5, Settings.data["noteSpeed"],
##       func(v: float) -> String: return "%.1f" % v + PBTheme.small(" · %.2f초" % (0.35 + (12.0 - v) * 0.2)))
##   r.key = "noteSpeed"
##   r.value_changed.connect(func(v: float) -> void: Settings.set_value("noteSpeed", v))
## zero_mark = true면 0 위치에 눈금을 긋고 채움을 0부터 그린다(오프셋처럼 음수가 있는 값).

signal value_changed(value: float)

var min_value: float = 0.0
var max_value: float = 1.0
var step: float = 0.05
var fine_step: float = 0.01
var value: float = 0.0
var zero_mark: bool = false:
	set(v):
		zero_mark = v
		if _bar != null:
			_bar.queue_redraw()
## 값 → 표시 BBCode. 비우면 소수 둘째 자리까지.
var fmt: Callable = Callable()
## 값을 바꿀 때 내는 효과음(60ms에 한 번까지). ""이면 없음
var adjust_sfx: String = "uiMove"

var _bar: _Bar
var _last_sfx_ms: int = -1000


class _Bar extends Control:
	var row: PBSliderRow
	var dragging: bool = false

	func _init(p_row: PBSliderRow) -> void:
		row = p_row
		custom_minimum_size = Vector2(120, 26)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func frac_of(v: float) -> float:
		if row.max_value <= row.min_value:
			return 0.0
		return clampf((v - row.min_value) / (row.max_value - row.min_value), 0.0, 1.0)

	func _track() -> Rect2:
		var pad: float = 9.0
		return Rect2(pad, size.y * 0.5 - 3.0, maxf(1.0, size.x - pad * 2.0), 6.0)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event
			if mb.button_index == MOUSE_BUTTON_LEFT:
				dragging = mb.pressed
				if mb.pressed:
					row.grab_focus()
					_from_x(mb.position.x)
				accept_event()
		elif event is InputEventMouseMotion:
			var mm: InputEventMouseMotion = event
			if dragging and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
				_from_x(mm.position.x)
				accept_event()
			elif mm.relative != Vector2.ZERO and not row.has_focus() and not (get_viewport().gui_get_focus_owner() is LineEdit):
				row.grab_focus()

	func _from_x(x: float) -> void:
		var t: Rect2 = _track()
		var f: float = clampf((x - t.position.x) / t.size.x, 0.0, 1.0)
		var raw: float = row.min_value + f * (row.max_value - row.min_value)
		var snapped_v: float = roundf(raw / row.step) * row.step
		if row.set_value(snapped_v, true):
			row._play_sfx()

	func _draw() -> void:
		var t: Rect2 = _track()
		draw_colored_polygon(PBDraw.rounded_rect_points(t, 3.0, 3), Color(1, 1, 1, 0.12))
		var f: float = frac_of(row.value)
		var x0: float = t.position.x
		var x1: float = t.position.x + t.size.x * f
		if row.zero_mark:
			var z: float = t.position.x + t.size.x * frac_of(0.0)
			x0 = minf(z, x1)
			x1 = maxf(z, x1)
		if x1 - x0 > 0.5:
			var fr: Rect2 = Rect2(x0, t.position.y, x1 - x0, t.size.y)
			PBDraw.fill_poly_tex(self, PBDraw.rounded_rect_points(fr, 3.0, 3), t,
				PBDraw.linear_texture(PackedColorArray([PBTheme.VIOLET, PBTheme.CYAN]), PackedFloat32Array(), 90.0))
		if row.zero_mark:
			var zx: float = t.position.x + t.size.x * frac_of(0.0)
			draw_line(Vector2(zx, t.position.y - 4.0), Vector2(zx, t.end.y + 4.0), Color(1, 1, 1, 0.4), 2.0)
		var c: Vector2 = Vector2(t.position.x + t.size.x * f, size.y * 0.5)
		draw_circle(c, 13.0, Color(PBTheme.CYAN, 0.12), true, -1.0, true)
		draw_circle(c, 11.0, Color(PBTheme.CYAN, 0.35), true, -1.0, true)
		draw_circle(c, 8.5, Color.WHITE, true, -1.0, true)


func _init(p_label: String = "", p_desc: String = "", p_min: float = 0.0, p_max: float = 1.0, p_step: float = 0.05,
		p_fine: float = 0.01, p_value: float = 0.0, p_fmt: Callable = Callable()) -> void:
	super._init(p_label, p_desc)
	min_value = p_min
	max_value = p_max
	step = p_step if p_step > 0.0 else 0.01
	fine_step = p_fine if p_fine > 0.0 else step
	fmt = p_fmt
	_bar = _Bar.new(self)
	control_slot.add_child(_bar)
	value = _snap(p_value, fine_step)
	_paint()


func _snap(v: float, unit: float) -> float:
	var s: float = clampf(roundf(v / unit) * unit, min_value, max_value)
	return snappedf(s, 0.0001)


## 값을 바꾼다(범위·fine 단위로 맞춤). 바뀌었으면 true. emit이면 value_changed를 낸다.
func set_value(v: float, emit: bool = false) -> bool:
	var nv: float = _snap(v, fine_step)
	if is_equal_approx(nv, value):
		return false
	value = nv
	_paint()
	if emit:
		value_changed.emit(value)
	return true


func adjust(dir: int, fine: bool = false) -> bool:
	var unit: float = fine_step if fine else step
	if set_value(value + float(dir) * unit, true):
		_play_sfx()
		return true
	return false


func _play_sfx() -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_sfx_ms < 60:
		return
	_last_sfx_ms = now
	PBKit.sfx(adjust_sfx)


func _paint() -> void:
	if fmt.is_valid():
		set_value_text(str(fmt.call(value)))
	else:
		set_value_text(String.num(value, 2))
	if _bar != null:
		_bar.queue_redraw()
