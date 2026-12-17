class_name PBTopBar
extends MarginContainer
## 화면 머리 줄(웹 .topbar): 왼쪽 끝에 붙은 리본 + 흐린 부제 + 오른쪽 버튼들.
##   var bar := PBTopBar.new("곡 선택", "3곡")
##   bar.actions.add_child(PBButton.new("곡 추가", "normal", "sm", "plus"))
##   bar.set_sub("4곡")
## 화면 위쪽에 붙여(VBoxContainer 첫 줄 등) 쓴다.

var ribbon: PBRibbon
var sub_label: Label
var actions: HBoxContainer


func _init(p_title: String = "", p_sub: String = "") -> void:
	add_theme_constant_override("margin_left", 0)
	add_theme_constant_override("margin_top", 26)
	add_theme_constant_override("margin_right", int(PBTheme.SCREEN_PAD))
	add_theme_constant_override("margin_bottom", 10)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row: HBoxContainer = PBKit.hbox(19)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	ribbon = PBRibbon.new(p_title)
	ribbon.bleed_left = 24.0
	row.add_child(ribbon)
	sub_label = PBKit.label(p_sub, 15, PBTheme.TEXT_DIM, 500)
	sub_label.add_theme_font_override("font", PBTheme.font_var(500, 0.6))
	sub_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sub_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub_label.clip_text = true
	row.add_child(sub_label)
	actions = PBKit.hbox(10)
	actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(actions)


func set_title(t: String) -> void:
	ribbon.text = t


func set_sub(s: String) -> void:
	sub_label.text = s
