class_name PBButton
extends BaseButton
## 버튼(웹 .btn). 종류 normal/primary/danger/ghost, 크기 sm/md/big/row, 코드로 그린 아이콘, 오른쪽 설명(desc),
## 키 표시(kbd). 마우스를 올리거나 포커스를 받으면 빛이 한 번 스윕한다. 포커스는 시안(위험은 마젠타) 빛 테두리.
## 누르면(마우스·Enter·Space) press_sfx(기본 "uiSelect")를 내고 pressed 시그널을 낸다.
##   var b := PBButton.new("플레이", "primary", "big", "play", "Enter")
##   b.pressed.connect(_on_play)

## 표시 글자(테스트의 find_text도 이것을 본다)
var text: String = "":
	set(v):
		text = v
		_relayout()
## "normal" | "primary" | "danger" | "ghost"
var kind: String = "normal":
	set(v):
		kind = v
		queue_redraw()
## "sm" | "md" | "big" | "row"(메뉴 목록 한 줄: 왼쪽 정렬, 오른쪽 설명)
var size_class: String = "md":
	set(v):
		size_class = v
		_relayout()
## 아이콘 이름(PBDraw.icon: play, plus, gear, exit, back, check, cross, folder, music, menu, chevron_right, chevron_left, refresh). ""이면 없음
var icon_name: String = "":
	set(v):
		icon_name = v
		_relayout()
## 글자 뒤의 작은 키 표시(예: "Enter", "M"). ""이면 없음
var key_hint: String = "":
	set(v):
		key_hint = v
		_relayout()
## 오른쪽 끝에 붙는 흐린 설명(메뉴 목록). ""이면 없음
var desc: String = "":
	set(v):
		desc = v
		_relayout()
## 둘째 줄 작은 글(웹 BPM 옵션의 값 표시처럼 글자 아래). ""이면 없음
var sub_text: String = "":
	set(v):
		sub_text = v
		_relayout()
## -1 왼쪽 정렬, 0 가운데. row는 기본 왼쪽.
var align: int = 0:
	set(v):
		align = v
		queue_redraw()
## 골라 둔 상태(웹 .btn.picked: 레몬색 테두리)
var picked: bool = false:
	set(v):
		picked = v
		queue_redraw()
## 마우스를 움직여 올리면 포커스를 가져온다(웹 wireHoverFocus). LineEdit에 포커스가 있으면 뺏지 않는다.
var hover_focus: bool = true
## 눌렀을 때 낼 효과음 이름(""이면 없음). 뒤로 가기 버튼은 "uiBack"
var press_sfx: String = "uiSelect"
## 최소 너비(0이면 크기별 기본값)
var min_width: float = 0.0:
	set(v):
		min_width = v
		_relayout()

var _sweep_t: float = -1.0

const _SIZES := {
	# font, pad_x, pad_y, radius, min_w
	"sm": [14, 15.0, 8.0, 10.0, 0.0],
	"md": [16, 22.0, 11.0, 12.0, 0.0],
	"big": [18, 29.0, 15.0, 12.0, 240.0],
	"row": [16, 19.0, 13.0, 12.0, 0.0],
}


func _init(p_text: String = "", p_kind: String = "normal", p_size: String = "md", p_icon: String = "", p_key: String = "") -> void:
	text = p_text
	kind = p_kind
	size_class = p_size
	icon_name = p_icon
	key_hint = p_key
	align = -1 if p_size == "row" else 0
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	set_process(false)


func _ready() -> void:
	mouse_entered.connect(_on_hover_in)
	mouse_exited.connect(queue_redraw)
	focus_entered.connect(_on_focus_in)
	focus_exited.connect(queue_redraw)
	button_down.connect(queue_redraw)
	button_up.connect(queue_redraw)
	_relayout()


func _spec() -> Array:
	return _SIZES.get(size_class, _SIZES["md"])


func _font() -> Font:
	return PBTheme.font(700)


func _relayout() -> void:
	update_minimum_size()
	queue_redraw()


func _get_minimum_size() -> Vector2:
	var sp: Array = _spec()
	var fs: int = sp[0]
	var f: Font = _font()
	var w: float = PBDraw.text_width(text, f, fs)
	if not icon_name.is_empty():
		w += float(fs) * 0.95 + float(fs) * 0.55
	if not key_hint.is_empty():
		w += _kbd_width(fs) + 6.0
	if not desc.is_empty():
		w += 24.0 + PBDraw.text_width(desc, PBTheme.font(500), _desc_size())
	if not sub_text.is_empty():
		w = maxf(w, PBDraw.text_width(sub_text, PBTheme.font(600), _desc_size()))
	var h: float = f.get_height(fs) + float(sp[2]) * 2.0
	if not sub_text.is_empty():
		h += PBTheme.font(600).get_height(_desc_size()) + 2.0
	w += float(sp[1]) * 2.0
	return Vector2(maxf(maxf(w, float(sp[4])), min_width), ceilf(h))


func _desc_size() -> int:
	return 13 if size_class != "sm" else 12


func _kbd_width(fs: int) -> float:
	var ks: int = maxi(9, int(round(float(fs) * 0.7)))
	return PBDraw.text_width(key_hint, PBTheme.font(600), ks) + 12.0


# ---------------------------------------------------------------- 상호작용
func _on_hover_in() -> void:
	_start_sweep()
	queue_redraw()


func _on_focus_in() -> void:
	_start_sweep()
	queue_redraw()


func _start_sweep() -> void:
	if disabled:
		return
	_sweep_t = 0.0
	set_process(true)


func _process(delta: float) -> void:
	if _sweep_t < 0.0:
		set_process(false)
		return
	_sweep_t += delta / 0.72
	if _sweep_t >= 1.0:
		_sweep_t = -1.0
		set_process(false)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if hover_focus and event is InputEventMouseMotion and not has_focus() and not disabled and focus_mode != Control.FOCUS_NONE:
		var mm: InputEventMouseMotion = event
		if mm.relative != Vector2.ZERO:
			var cur: Control = get_viewport().gui_get_focus_owner()
			if not (cur is LineEdit):
				grab_focus()


func _pressed() -> void:
	PBKit.sfx(press_sfx)


## 키보드(Enter/Space, PBNav)로 실행할 때
func kit_activate() -> void:
	if disabled:
		return
	_pressed()
	pressed.emit()


# ---------------------------------------------------------------- 그리기
func _draw() -> void:
	var sp: Array = _spec()
	var fs: int = sp[0]
	var radius: float = sp[3]
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	var a: float = 0.4 if disabled else 1.0
	var hovered: bool = is_hovered() and not disabled
	var down: bool = get_draw_mode() == BaseButton.DRAW_PRESSED or get_draw_mode() == BaseButton.DRAW_HOVER_PRESSED
	var focused: bool = has_focus() and not disabled
	if down:
		var c: Vector2 = size * 0.5
		draw_set_transform(c - c * 0.97, 0.0, Vector2(0.97, 0.97))

	# 바깥 빛(주 버튼의 은은한 그림자, 포커스/골라 둠 테두리)
	if kind == "primary" and not disabled:
		var sh: StyleBoxFlat = PBTheme.glow_style(PBTheme.CYAN, int(radius), 14, 0.2)
		sh.border_color = Color(0, 0, 0, 0)
		sh.shadow_offset = Vector2(0, 7)
		draw_style_box(sh, rect)
	if picked and not disabled:
		draw_style_box(PBTheme.glow_style(PBTheme.LEMON, int(radius), 10, 0.35), rect)
	elif focused:
		var gc: Color = PBTheme.MAGENTA if kind == "danger" else PBTheme.CYAN
		draw_style_box(PBTheme.glow_style(gc, int(radius), 12, 0.48), rect)

	# 바탕
	var tex: Texture2D
	var border: Color
	match kind:
		"primary":
			if hovered:
				tex = PBDraw.linear_texture(PackedColorArray([Color("#7beaff"), Color("#a39bff"), Color("#ff8cc2")]), PackedFloat32Array([0.0, 0.46, 1.0]), 115.0)
			else:
				tex = PBDraw.linear_texture(PackedColorArray([Color("#59e3ff"), Color("#8f86ff"), Color("#d27cc9")]), PackedFloat32Array([0.0, 0.46, 1.0]), 115.0)
			border = Color(1, 1, 1, 0.5)
		"danger":
			tex = PBDraw.linear_texture(PackedColorArray([Color(1.0, 0.373, 0.659, 0.55 if hovered else 0.45), Color(1.0, 0.373, 0.659, 0.2 if hovered else 0.15)]), PackedFloat32Array(), 160.0)
			border = Color(1.0, 0.373, 0.659, 0.7)
		"ghost":
			tex = PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0.06 if hovered else 0.0), Color(1, 1, 1, 0.02 if hovered else 0.0)]), PackedFloat32Array(), 160.0)
			border = Color(1, 1, 1, 0.3) if hovered else PBTheme.LINE
		_:
			tex = PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0.18 if hovered else 0.12), Color(1, 1, 1, 0.05 if hovered else 0.03)]), PackedFloat32Array(), 160.0)
			border = Color(1, 1, 1, 0.55) if hovered else PBTheme.LINE_STRONG
	if focused:
		border = PBTheme.MAGENTA if kind == "danger" else PBTheme.CYAN
	if picked and not disabled:
		border = PBTheme.LEMON
	PBDraw.rounded_gradient(self, rect, radius, tex, Color(border, border.a * a), Color(1, 1, 1, a))
	if kind == "primary":
		# 위쪽 하이라이트 선
		draw_line(Vector2(radius, 1.0), Vector2(size.x - radius, 1.0), Color(1, 1, 1, 0.35 * a), 1.0, true)
	if _sweep_t > 0.0 and _sweep_t < 1.0:
		PBDraw.sweep(self, rect, radius, PBTheme.ease_out(_sweep_t), a)

	# 내용
	var fg: Color = PBTheme.INK if kind == "primary" else PBTheme.TEXT
	fg.a *= a
	var f: Font = _font()
	var pad_x: float = sp[1]
	var inner: Rect2 = Rect2(pad_x, 0.0, size.x - pad_x * 2.0, size.y)
	var line_h: float = f.get_height(fs)
	var sub_h: float = 0.0
	if not sub_text.is_empty():
		sub_h = PBTheme.font(600).get_height(_desc_size()) + 2.0
	var top: float = (size.y - line_h - sub_h) * 0.5
	var content_w: float = PBDraw.text_width(text, f, fs)
	var icon_w: float = 0.0
	if not icon_name.is_empty():
		icon_w = float(fs) * 0.95 + float(fs) * 0.55
	var kbd_w: float = _kbd_width(fs) + 6.0 if not key_hint.is_empty() else 0.0
	var desc_w: float = 0.0
	if not desc.is_empty():
		desc_w = PBDraw.text_width(desc, PBTheme.font(500), _desc_size()) + 24.0
	var avail_text: float = maxf(10.0, inner.size.x - icon_w - kbd_w - desc_w)
	var shown_w: float = minf(content_w, avail_text)
	var x: float = inner.position.x
	if align == 0:
		x = inner.position.x + (inner.size.x - (icon_w + shown_w + kbd_w)) * 0.5
	if not icon_name.is_empty():
		var isz: float = float(fs) * 0.82
		PBDraw.icon(self, icon_name, Vector2(x + isz * 0.5, top + line_h * 0.5), isz, Color(fg, fg.a * 0.92))
		x += icon_w
	PBDraw.text(self, text, Rect2(x, top, avail_text, line_h), f, fs, fg, -1)
	x += shown_w
	if not key_hint.is_empty():
		var ks: int = maxi(9, int(round(float(fs) * 0.7)))
		var kr: Rect2 = Rect2(x + 6.0, top + (line_h - float(ks) * 1.6) * 0.5, _kbd_width(fs), float(ks) * 1.6)
		var kc: Color = PBTheme.INK if kind == "primary" else PBTheme.TEXT
		PBKbd.draw_kbd(self, kr, key_hint, ks, Color(kc, 0.85 * a), kind == "primary")
	if not desc.is_empty():
		var dc: Color = PBTheme.TEXT_FAINT if kind != "primary" else Color(PBTheme.INK, 0.6)
		PBDraw.text(self, desc, Rect2(inner.position.x, top, inner.size.x, line_h), PBTheme.font(500), _desc_size(), Color(dc, dc.a * a), 1)
	if not sub_text.is_empty():
		var sc: Color = PBTheme.LEMON if picked else (Color(PBTheme.INK, 0.6) if kind == "primary" else PBTheme.TEXT_FAINT)
		PBDraw.text(self, sub_text, Rect2(inner.position.x, top + line_h + 2.0, inner.size.x, sub_h - 2.0), PBTheme.font(600), _desc_size(), Color(sc, sc.a * a), align)
	if down:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
