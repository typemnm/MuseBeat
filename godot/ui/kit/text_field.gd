class_name PBTextField
extends VBoxContainer
## 이름표 + 글자 입력 칸 + 검증 메시지(웹 .field). 검증 함수가 ""이 아닌 문자열을 돌려주면 마젠타 메시지로 보여 준다.
##   var f := PBTextField.new("제목", song["title"], "", 200)
##   f.validator = func(t: String) -> String: return "" if not t.strip_edges().is_empty() else "제목을 입력해 주세요"
##   f.submitted.connect(func(_t: String) -> void: _save())      # Enter
##   if f.validate(): ...                                           # 검사하고 메시지 표시, 통과면 true
##   f.set_message("새 BPM [b]128[/b]", "info")                    # 안내(흐린 글자, BBCode)
## live_validate = true면 글자를 바꿀 때마다 검사한다(기본 false: validate()를 부를 때만).

signal text_changed(text: String)
signal submitted(text: String)

var label: Label
var line_edit: LineEdit
var message: RichTextLabel
var validator: Callable = Callable()
var live_validate: bool = false

var text: String:
	get:
		return line_edit.text
	set(v):
		line_edit.text = v


func _init(p_label: String = "", p_text: String = "", p_placeholder: String = "", p_max_len: int = 0) -> void:
	add_theme_constant_override("separation", 6)
	label = PBKit.label(p_label, 13, PBTheme.TEXT_DIM, 500)
	label.add_theme_font_override("font", PBTheme.font_var(500, 0.8))
	label.visible = not p_label.is_empty()
	add_child(label)
	line_edit = LineEdit.new()
	line_edit.text = p_text
	line_edit.placeholder_text = p_placeholder
	if p_max_len > 0:
		line_edit.max_length = p_max_len
	line_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line_edit.caret_blink = true
	line_edit.context_menu_enabled = false
	line_edit.select_all_on_focus = false
	line_edit.text_changed.connect(_on_changed)
	line_edit.text_submitted.connect(func(t: String) -> void: submitted.emit(t))
	add_child(line_edit)
	message = PBKit.rich("", 13, PBTheme.MAGENTA)
	message.visible = false
	add_child(message)


func _on_changed(t: String) -> void:
	if live_validate:
		validate()
	text_changed.emit(t)


## 검사하고 결과 메시지를 보여 준다. 통과면 true(메시지를 지운다).
func validate() -> bool:
	if not validator.is_valid():
		set_message("")
		return true
	var msg: String = str(validator.call(line_edit.text))
	set_message(msg, "error")
	return msg.is_empty()


## 메시지 표시. kind: "error"(마젠타) | "info"(흐린 글자) | "ok"(민트). ""이면 숨김.
func set_message(msg: String, kind: String = "error") -> void:
	message.visible = not msg.is_empty()
	var c: Color = PBTheme.MAGENTA
	if kind == "info":
		c = PBTheme.TEXT_DIM
	elif kind == "ok":
		c = PBTheme.MINT
	message.add_theme_color_override("default_color", c)
	message.text = msg
	_set_error_look(kind == "error" and not msg.is_empty())


func get_message() -> String:
	return message.text if message.visible else ""


func _set_error_look(bad: bool) -> void:
	if bad:
		var sb: StyleBoxFlat = (PBTheme.theme().get_stylebox("normal", "LineEdit") as StyleBoxFlat).duplicate()
		sb.border_color = Color(PBTheme.MAGENTA, 0.8)
		line_edit.add_theme_stylebox_override("normal", sb)
		var sf: StyleBoxFlat = (PBTheme.theme().get_stylebox("focus", "LineEdit") as StyleBoxFlat).duplicate()
		sf.border_color = PBTheme.MAGENTA
		sf.shadow_color = Color(PBTheme.MAGENTA, 0.3)
		line_edit.add_theme_stylebox_override("focus", sf)
	else:
		line_edit.remove_theme_stylebox_override("normal")
		line_edit.remove_theme_stylebox_override("focus")


func grab_input_focus() -> void:
	line_edit.grab_focus()
	line_edit.caret_column = line_edit.text.length()
