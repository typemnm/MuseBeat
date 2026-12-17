class_name PBToggleRow
extends PBSettingRow
## 켜기/끄기 설정 줄(웹 .set-row + .toggle). Enter/Space/←→/클릭 = 전환. 값 칸에 "켜짐"/"꺼짐".
##   var r := PBToggleRow.new("간편 플릭", "탭 키로도 플릭 노트를 처리", Settings.data["easyFlick"])
##   r.toggled.connect(func(on: bool) -> void: Settings.set_value("easyFlick", on))

signal toggled(on: bool)

var on: bool = false
var _sw: _Switch


class _Switch extends Control:
	var row: PBToggleRow
	var t: float = 0.0          # 0 = 꺼짐, 1 = 켜짐(애니메이션 중간값)
	var _tween: Tween

	func _init(p_row: PBToggleRow) -> void:
		row = p_row
		custom_minimum_size = Vector2(52, 28)
		size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func animate_to(v: float) -> void:
		if _tween != null:
			_tween.kill()
		if not is_inside_tree():
			t = v
			queue_redraw()
			return
		_tween = create_tween()
		_tween.tween_method(func(x: float) -> void:
			t = x
			queue_redraw(), t, v, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event
			if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
				row.grab_focus()
				row.kit_activate()
				accept_event()

	func _draw() -> void:
		var r: Rect2 = Rect2(Vector2(0, (size.y - 27.0) * 0.5), Vector2(51, 27))
		var pts: PackedVector2Array = PBDraw.rounded_rect_points(r, 13.5, 8)
		var k: float = clampf(t, 0.0, 1.0)
		draw_colored_polygon(pts, Color(1, 1, 1, 0.12 * (1.0 - k)))
		if k > 0.0:
			PBDraw.fill_poly_tex(self, pts, r, PBDraw.linear_texture(PackedColorArray([PBTheme.VIOLET, PBTheme.CYAN]), PackedFloat32Array(), 90.0), Color(1, 1, 1, k))
		PBDraw.outline(self, pts, PBTheme.LINE.lerp(Color(1, 1, 1, 0.5), k), 1.0)
		var kx: float = r.position.x + 3.0 + 9.75 + t * 23.2
		draw_circle(Vector2(kx, r.get_center().y), 9.75, Color("#cfd6f5").lerp(Color.WHITE, k), true, -1.0, true)


func _init(p_label: String = "", p_desc: String = "", p_on: bool = false) -> void:
	super._init(p_label, p_desc)
	on = p_on
	_sw = _Switch.new(self)
	_sw.t = 1.0 if on else 0.0
	control_slot.add_child(_sw)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_paint()


## 값을 바꾼다. 바뀌었으면 true. emit이면 toggled를 낸다.
func set_on(v: bool, emit: bool = false) -> bool:
	if v == on:
		return false
	on = v
	_paint()
	_sw.animate_to(1.0 if on else 0.0)
	if emit:
		toggled.emit(on)
	return true


func flip() -> void:
	set_on(not on, true)
	PBKit.sfx("uiSelect")


func adjust(_dir: int, _fine: bool = false) -> bool:
	flip()
	return true


func kit_activate() -> void:
	flip()


func _on_row_clicked() -> void:
	flip()


func _paint() -> void:
	set_value_text("켜짐" if on else PBTheme.small("꺼짐", 12))
