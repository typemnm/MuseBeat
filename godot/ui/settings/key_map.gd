extends VBoxContainer
## 설정 화면의 "키 설정" 묶음 내용(웹 makeKeyGroup/onKeycapClick/handleCapture/cancelCapture).
## 6레인 × (플릭, 탭) 키 칸. 칸을 누르면(클릭·Enter) 그 칸이 새 키를 기다린다("…", 레몬색).
## 기다리는 동안 누른 키가 그 칸의 키가 된다. 이미 다른 칸에서 쓰는 키면 두 칸의 키를 서로 바꾼다. Esc = 취소.
## 키는 물리 키코드(InputEventKey.physical_keycode)로 Settings.keysTap / keysFlick에 저장한다.
##   var km := KeyMap.new()
##   group.add_row(km)
##   # 화면의 screen_input 맨 앞에서: if km.is_capturing(): return km.handle_capture(event)

const SettingsScript := preload("res://core/settings.gd")

const KINDS: Array[String] = ["keysFlick", "keysTap"]
const KIND_LABEL := {"keysFlick": "플릭", "keysTap": "탭"}

## 키 칸 하나(웹 .keycap)
class Keycap extends Control:
	signal pressed
	var kind: String = "keysTap"
	var idx: int = 0
	var label: String = "":
		set(v):
			label = v
			queue_redraw()
	var capturing: bool = false:
		set(v):
			capturing = v
			set_process(capturing or _flash > 0.0)
			queue_redraw()
	var _flash: float = 0.0
	var _t: float = 0.0
	var _hover: bool = false

	func _init(p_kind: String, p_idx: int) -> void:
		kind = p_kind
		idx = p_idx
		focus_mode = Control.FOCUS_ALL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		custom_minimum_size = Vector2(56, 44)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tooltip_text = "%s · 레인 %d — 클릭 후 새 키를 누르세요" % [KIND_LABEL[kind], idx + 1]
		set_process(false)
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)
		mouse_entered.connect(func() -> void:
			_hover = true
			queue_redraw())
		mouse_exited.connect(func() -> void:
			_hover = false
			queue_redraw())

	## 바뀐 칸을 잠깐 레몬색으로 빛나게(웹 .keycap.flash)
	func flash() -> void:
		_flash = 0.6
		set_process(true)

	func kit_activate() -> void:
		pressed.emit()

	func _process(delta: float) -> void:
		_t += delta
		_flash = maxf(0.0, _flash - delta)
		if not capturing and _flash <= 0.0:
			set_process(false)
		queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				grab_focus()
				pressed.emit()
				accept_event()
		elif event is InputEventMouseMotion:
			var mm: InputEventMouseMotion = event
			if mm.relative != Vector2.ZERO and not has_focus() and not (get_viewport().gui_get_focus_owner() is LineEdit):
				grab_focus()

	func _draw() -> void:
		var lift: float = -1.0 if _hover else 0.0
		var r: Rect2 = Rect2(Vector2(0.5, 0.5 + lift), size - Vector2(1, 1))
		var pts: PackedVector2Array = PBDraw.rounded_rect_points(r, 10.0)
		var base: Color = Color(PBTheme.MAGENTA, 0.45) if kind == "keysFlick" else Color(PBTheme.CYAN, 0.45)
		var border: Color = base
		var text_col: Color = PBTheme.TEXT
		if capturing:
			var pulse: float = 0.5 - 0.5 * cos(_t * TAU / 0.9)
			border = PBTheme.LEMON
			text_col = PBTheme.LEMON
			draw_style_box(PBTheme.glow_style(PBTheme.LEMON, 10, int(lerpf(4.0, 16.0, pulse)), lerpf(0.3, 0.7, pulse)), r)
		elif has_focus():
			border = PBTheme.CYAN
			draw_style_box(PBTheme.glow_style(PBTheme.CYAN, 10, 12, 0.5), r)
		PBDraw.fill_poly_tex(self, pts, r, PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0.12), Color(1, 1, 1, 0.03)]), PackedFloat32Array(), 180.0))
		if _flash > 0.0:
			draw_colored_polygon(pts, Color(PBTheme.LEMON, 0.5 * _flash / 0.6))
		PBDraw.outline(self, pts, border, 1.0 if not (capturing or has_focus()) else 1.5)
		# 아래쪽 두꺼운 테두리(웹 border-bottom-width 3px)
		draw_line(Vector2(r.position.x + 8.0, r.end.y - 1.0), Vector2(r.end.x - 8.0, r.end.y - 1.0), border, 3.0, true)
		if kind == "keysFlick":
			var c: Vector2 = Vector2(size.x * 0.5, 6.0 + lift)
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, -3.5), c + Vector2(4.0, 3.0), c + Vector2(-4.0, 3.0)]), PBTheme.MAGENTA)
		PBDraw.text(self, label, Rect2(4.0, lift + 2.0, size.x - 8.0, size.y - 2.0), PBTheme.font(800), 15, text_col, 0)


var caps: Dictionary = {}          # "keysTap:0" → Keycap
var reset_button: PBButton
var capture: Keycap = null


func _init() -> void:
	add_theme_constant_override("separation", 8)
	var grid: GridContainer = GridContainer.new()
	grid.columns = 7
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(grid)
	var corner: Control = Control.new()
	corner.custom_minimum_size = Vector2(46, 0)
	corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_child(corner)
	for i in 6:
		var l: Label = PBKit.label("레인 %d" % (i + 1), 11, PBTheme.TEXT_FAINT, 500)
		l.add_theme_font_override("font", PBTheme.font_var(500, 0.9))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(l)
	for kind: String in KINDS:
		var kl: Label = PBKit.label(KIND_LABEL[kind], 12, PBTheme.MAGENTA if kind == "keysFlick" else PBTheme.CYAN, 800)
		kl.add_theme_font_override("font", PBTheme.font_var(800, 1.0))
		kl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		grid.add_child(kl)
		for j in 6:
			var cap: Keycap = Keycap.new(kind, j)
			cap.name = "Key_%s_%d" % [kind, j]
			cap.pressed.connect(_on_cap_pressed.bind(cap))
			caps["%s:%d" % [kind, j]] = cap
			grid.add_child(cap)
	var note: RichTextLabel = PBKit.rich(
		"바꿀 칸을 선택하고 새 키를 누르세요. [bgcolor=#ffffff14][color=#eef3ff] Esc [/color][/bgcolor] 취소 · 이미 쓰는 키를 고르면 두 칸의 키를 서로 바꿉니다.\n" +
		"플릭 노트(▲)는 플릭 키로 칩니다. ‘간편 플릭’을 켜면 탭 키로도 처리돼요.", 12, PBTheme.TEXT_FAINT)
	note.add_theme_constant_override("line_separation", 5)
	add_child(PBKit.margin(note, 0, 6, 0, 0))
	var row: HBoxContainer = PBKit.hbox(8)
	reset_button = PBButton.new("키 설정만 기본값으로", "normal", "sm")
	reset_button.pressed.connect(reset_keys)
	row.add_child(reset_button)
	add_child(PBKit.margin(row, 0, 2, 0, 2))
	refresh()


## Settings의 키를 칸에 다시 그린다(기다리는 칸은 "…").
func refresh() -> void:
	for kind: String in KINDS:
		var keys: Array = _keys(kind)
		for j in 6:
			var cap: Keycap = caps["%s:%d" % [kind, j]]
			cap.label = "…" if cap == capture else PBUtil.key_label(int(keys[j]) if j < keys.size() else 0)


func get_cap(kind: String, idx: int) -> Keycap:
	return caps.get("%s:%d" % [kind, idx]) as Keycap


func is_capturing() -> bool:
	return capture != null


## 칸 누름: 같은 칸이면 취소, 아니면 그 칸이 키를 기다린다.
func _on_cap_pressed(cap: Keycap) -> void:
	if capture == cap:
		cancel_capture()
		return
	cancel_capture()
	PBKit.sfx("uiSelect")
	start_capture(cap)


func start_capture(cap: Keycap) -> void:
	capture = cap
	cap.capturing = true
	cap.label = "…"
	if not cap.has_focus() and cap.is_visible_in_tree():
		cap.grab_focus()


func cancel_capture() -> void:
	var c: Keycap = capture
	if c == null:
		return
	capture = null
	c.capturing = false
	refresh()


## 기다리는 중의 키 입력(화면이 다른 처리보다 먼저 넘긴다). 키 이벤트면 언제나 소비(true).
func handle_capture(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or capture == null:
		return false
	if not ev.pressed or ev.echo:
		return true
	var code: int = ev.physical_keycode
	if code == KEY_ESCAPE or (code == KEY_NONE and ev.keycode == KEY_ESCAPE):
		PBKit.sfx("uiBack")
		cancel_capture()
		return true
	if code == KEY_NONE or code >= SettingsScript.KEY_CODE_LIMIT:
		PBKit.toast("이 키는 사용할 수 없어요", "err")
		return true
	assign(capture.kind, capture.idx, code)
	return true


## kind/idx 칸에 code를 넣는다. 이미 다른 칸에 있던 키면 그 칸에는 이 칸의 예전 키를 넣는다(맞바꿈).
## 맞바꾼 칸 {kind, idx} 또는 {}를 돌려준다.
func assign(kind: String, idx: int, code: int) -> Dictionary:
	var tap: Array[int] = _keys(KINDS[1])
	var flick: Array[int] = _keys(KINDS[0])
	var lists: Dictionary = {"keysTap": tap, "keysFlick": flick}
	var cur: Array[int] = lists[kind]
	var old: int = cur[idx]
	var swapped: Dictionary = {}
	for k: String in ["keysTap", "keysFlick"]:
		var arr: Array[int] = lists[k]
		for i in arr.size():
			if arr[i] == code and not (k == kind and i == idx):
				arr[i] = old
				swapped = {"kind": k, "idx": i}
	cur[idx] = code
	_store(tap, flick)
	var el: Keycap = capture
	if el != null:
		capture = null
		el.capturing = false
	refresh()
	var target: Keycap = get_cap(kind, idx)
	if target != null:
		target.flash()
	PBKit.sfx("uiSelect")
	if not swapped.is_empty():
		var other: Keycap = get_cap(str(swapped["kind"]), int(swapped["idx"]))
		if other != null:
			other.flash()
		PBKit.toast("%s 키가 이미 %s 레인 %d에 있어서 %s 키와 서로 바꿨어요" % [
			PBUtil.key_label(code), "탭" if swapped["kind"] == "keysTap" else "플릭", int(swapped["idx"]) + 1, PBUtil.key_label(old)])
	return swapped


## 키 설정만 기본값으로(웹 "키 설정만 기본값으로")
func reset_keys() -> void:
	cancel_capture()
	var d: Dictionary = SettingsScript.defaults()
	var tap: Array[int] = []
	var flick: Array[int] = []
	for c: Variant in d["keysTap"]:
		tap.append(int(c))
	for c: Variant in d["keysFlick"]:
		flick.append(int(c))
	_store(tap, flick)
	refresh()
	PBKit.toast("키 설정을 기본값으로 되돌렸어요")


## 두 목록을 한 번에 저장한다. Settings.set_value는 키 하나씩 보정하므로(겹치면 둘 다 기본값),
## 플릭 목록을 먼저 data에 넣은 뒤 탭 목록을 set_value해 두 목록이 함께 검사되게 한다.
func _store(tap: Array[int], flick: Array[int]) -> void:
	Settings.data["keysFlick"] = flick.duplicate()
	Settings.set_value("keysTap", tap.duplicate())
	Settings.changed.emit("keysFlick")


func _keys(kind: String) -> Array[int]:
	var out: Array[int] = []
	var v: Variant = Settings.data.get(kind, [])
	if v is Array:
		for c: Variant in v:
			out.append(int(c))
	while out.size() < 6:
		out.append(0)
	return out
