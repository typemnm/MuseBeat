class_name PBActionRow
extends PBSettingRow
## 동작을 여는 설정 줄(웹 .set-action, 예: "오프셋 측정 … 측정하기 ›"). Enter/Space/클릭 = activated.
##   var r := PBActionRow.new("오프셋 측정", "박자 소리에 맞춰 눌러 추천 값을 찾아요", "측정하기")
##   r.activated.connect(_open_calibration)

signal activated

var action_button: PBButton


func _init(p_label: String = "", p_desc: String = "", p_action: String = "열기") -> void:
	super._init(p_label, p_desc)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	control_slot.alignment = BoxContainer.ALIGNMENT_END
	action_button = PBButton.new(p_action, "normal", "sm", "")
	action_button.key_hint = ""
	action_button.focus_mode = Control.FOCUS_NONE
	action_button.hover_focus = false
	action_button.press_sfx = ""
	action_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	action_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	action_button.text = p_action + " ›"
	action_button.pressed.connect(func() -> void:
		grab_focus()
		kit_activate())
	control_slot.add_child(action_button)
	value_label.custom_minimum_size.x = 0
	value_label.visible = false


func kit_wants_key(_ev: InputEventKey) -> bool:
	return false


func adjust(_dir: int, _fine: bool = false) -> bool:
	return false


func kit_activate() -> void:
	PBKit.sfx("uiSelect")
	activated.emit()


func _on_row_clicked() -> void:
	kit_activate()


func _draw() -> void:
	super._draw()
	# 포커스·호버면 버튼 글자도 시안으로(웹 .set-action:hover .set-action-btn)
	action_button.self_modulate = Color(0.75, 1.3, 1.4) if has_focus() else Color.WHITE
