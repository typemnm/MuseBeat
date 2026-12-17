class_name PBSettingRow
extends PanelContainer
## 설정 한 줄의 바탕(웹 .set-row): [이름 + 작은 설명 | 조작부 | 값]. 줄 전체가 포커스를 받는다.
## 직접 쓰지 않고 PBSliderRow / PBToggleRow / PBStepperRow / PBActionRow를 쓴다.
## 공통: ←→ = adjust(-1/+1, Shift=미세), Enter/Space/클릭 = kit_activate(), 마우스를 움직여 올리면 포커스.
## key: 자유롭게 쓰는 식별자(예: Settings 키 이름). 화면이 Settings.set_value(row.key, v)처럼 쓴다.

var key: String = ""
var label_box: VBoxContainer
var name_label: Label
var desc_label: Label
## 조작부가 들어가는 자리(슬라이더·토글·스테퍼)
var control_slot: HBoxContainer
## 오른쪽 값 표시(BBCode, 오른쪽 정렬)
var value_label: RichTextLabel

var _row: HBoxContainer


func _init(p_label: String = "", p_desc: String = "") -> void:
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb: StyleBoxEmpty = StyleBoxEmpty.new()
	PBTheme.with_margins(sb, 13, 9, 13, 9)
	add_theme_stylebox_override("panel", sb)
	_row = PBKit.hbox(16)
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_row)
	label_box = PBKit.vbox(1)
	label_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label_box.size_flags_stretch_ratio = 1.0
	label_box.custom_minimum_size.x = 128
	label_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_row.add_child(label_box)
	name_label = PBKit.label(p_label, 16, PBTheme.TEXT, 700)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label_box.add_child(name_label)
	desc_label = PBKit.label(p_desc, 12, PBTheme.TEXT_FAINT, 500)
	desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_label.visible = not p_desc.is_empty()
	label_box.add_child(desc_label)
	control_slot = PBKit.hbox(8)
	control_slot.mouse_filter = Control.MOUSE_FILTER_PASS
	control_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control_slot.size_flags_stretch_ratio = 1.3
	control_slot.custom_minimum_size.x = 160
	control_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_row.add_child(control_slot)
	value_label = PBKit.rich("", 22, PBTheme.TEXT)
	value_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	value_label.add_theme_font_override("normal_font", PBTheme.font(800))
	value_label.custom_minimum_size.x = 90
	value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_row.add_child(value_label)
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


func set_label(t: String) -> void:
	name_label.text = t


func set_desc(t: String) -> void:
	desc_label.text = t
	desc_label.visible = not t.is_empty()


func set_value_text(bbcode: String) -> void:
	value_label.text = "[right]" + bbcode + "[/right]"


## 값을 dir(-1/+1)만큼 바꾼다. 바뀌었으면 true. 하위 클래스가 덮어쓴다.
func adjust(_dir: int, _fine: bool = false) -> bool:
	return false


## Enter/Space/클릭. 하위 클래스가 덮어쓴다.
func kit_activate() -> void:
	pass


func kit_wants_key(ev: InputEventKey) -> bool:
	var k: Key = PBNav.key_of(ev)
	return k == KEY_LEFT or k == KEY_RIGHT


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		var ev: InputEventKey = event
		var k: Key = PBNav.key_of(ev)
		if k == KEY_LEFT or k == KEY_RIGHT:
			adjust(-1 if k == KEY_LEFT else 1, PBNav.shift_held(ev))
			accept_event()
		elif (k == KEY_ENTER or k == KEY_KP_ENTER or k == KEY_SPACE) and not ev.echo:
			kit_activate()
			accept_event()
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		if mm.relative != Vector2.ZERO and not has_focus() and not (get_viewport().gui_get_focus_owner() is LineEdit):
			grab_focus()
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			_on_row_clicked()


## 줄을 클릭했을 때(조작부 밖). 토글·동작 줄이 덮어쓴다.
func _on_row_clicked() -> void:
	pass


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	if has_focus():
		var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect.grow(-0.5), 10.0)
		draw_colored_polygon(pts, Color(PBTheme.CYAN, 0.08))
		PBDraw.outline(self, pts, Color(PBTheme.CYAN, 0.55), 1.0)
	elif get_global_rect().has_point(get_global_mouse_position()) and is_visible_in_tree():
		draw_colored_polygon(PBDraw.rounded_rect_points(rect, 10.0), Color(1, 1, 1, 0.04))
