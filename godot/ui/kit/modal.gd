class_name PBModal
extends Control
## 모달 대화상자(웹 openModal). 어두운 배경 위 가운데 글래스 패널: 머리(육각 표식 + 제목 + 흐린 부제), 본문, 버튼 줄.
## 열면 모달 층(라우터)에 쌓이고 맨 위 모달만 키를 받는다. 포커스는 패널 안에 갇힌다(↑↓←→/Tab 이동, 둘레 돌기).
## Esc·배경 클릭 = 닫기(closable일 때, 값 esc_value), Enter/Space = 포커스된 버튼.
##   var m := PBKit.modal({
##       "title": "곡 메뉴", "sub": song_title,
##       "body": list,                                   # Control 또는 BBCode 문자열
##       "buttons": [{"label": "취소", "value": null}, {"label": "저장", "value": "save", "kind": "primary"}],
##   })
##   var v: Variant = await m.closed
## opts 전체:
##   title, sub: String
##   body: Control | String(BBCode)
##   buttons: Array[Dictionary]  {label, value, kind("normal"|"primary"|"danger"|"ghost"), primary: bool, danger: bool,
##                                close(기본 true: 누르면 그 값으로 닫힘), disabled, id, key_hint}
##   wide: bool(704px, 기본 544px), width: float(직접 지정)
##   closable: bool(기본 true), esc_value: Variant(Esc·배경 클릭으로 닫을 때 값, 기본 null)
##   focus: Control(처음 포커스) | focus_button: Variant(그 값의 버튼에 처음 포커스)
##     둘 다 없으면 첫 주(primary) 버튼, 없으면 패널 안 첫 항목
##   on_button: Callable(value, modal) -> 결과가 false면 닫지 않음
##   on_key: Callable(event: InputEventKey) -> bool(true면 처리함). 기본 키 처리보다 먼저
##   on_submit: Callable() — 글자 칸에서 Enter
##   body_max_height: float(본문 최대 높이, 넘으면 스크롤)

signal closed(value: Variant)
signal button_pressed(value: Variant)

var closable: bool = true
var esc_value: Variant = null
var panel: PBGlassPanel
var title_label: Label
var sub_label: Label
## 본문이 들어가는 컨테이너(본문 Control의 부모)
var body_box: VBoxContainer
var actions: HBoxContainer

var _opts: Dictionary = {}
var _scroll: ScrollContainer
var _body_pad: MarginContainer
var _closing: bool = false
var _prev_focus: WeakRef = null
var _last_inside: WeakRef = null
var _buttons: Array[PBButton] = []
var _body_max: float = -1.0


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE


## 모달 층에 붙이고 연다. PBKit.modal(opts)가 이것을 부른다.
func open(opts: Dictionary) -> void:
	_opts = opts
	closable = bool(opts.get("closable", true))
	esc_value = opts.get("esc_value", null)
	_body_max = float(opts.get("body_max_height", -1.0))
	_build()
	var layer: Control = PBKit.modal_layer()
	var vp: Viewport = layer.get_viewport() if layer != null else null
	if vp != null:
		var f: Control = vp.gui_get_focus_owner()
		_prev_focus = weakref(f) if f != null else null
	if layer != null:
		layer.add_child(self)
	_set_initial_focus.call_deferred()


func _build() -> void:
	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	panel = PBGlassPanel.new("modal")
	panel.set_padding(29, 25, 29, 24)
	center.add_child(panel)
	var v: VBoxContainer = PBKit.vbox(18)
	panel.add_child(v)

	var head: HBoxContainer = PBKit.hbox(12)
	v.add_child(head)
	var mark: _HexMark = _HexMark.new()
	head.add_child(mark)
	title_label = PBKit.label(str(_opts.get("title", "")), 21, PBTheme.TEXT, 800)
	title_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(title_label)
	sub_label = PBKit.label(str(_opts.get("sub", "")), 14, PBTheme.TEXT_DIM, 500)
	sub_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sub_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub_label.clip_text = true
	head.add_child(sub_label)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_scroll)
	_body_pad = MarginContainer.new()
	_body_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_pad.add_theme_constant_override("margin_right", 0)
	_scroll.add_child(_body_pad)
	body_box = PBKit.vbox(12)
	body_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_pad.add_child(body_box)
	body_box.minimum_size_changed.connect(_fit_body)
	set_body(_opts.get("body", null))

	actions = PBKit.hbox(11)
	actions.alignment = BoxContainer.ALIGNMENT_END
	v.add_child(actions)
	set_buttons(_opts.get("buttons", []))
	_apply_width()


class _HexMark extends Control:
	func _init() -> void:
		custom_minimum_size = Vector2(16, 18)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		PBDraw.hex_mark(self, Rect2(Vector2.ZERO, size), PackedColorArray([PBTheme.CYAN, PBTheme.VIOLET, PBTheme.MAGENTA]))


func _apply_width() -> void:
	var vp_w: float = 1600.0
	if is_inside_tree():
		vp_w = get_viewport_rect().size.x
	var w: float = float(_opts.get("width", 704.0 if bool(_opts.get("wide", false)) else 544.0))
	panel.custom_minimum_size.x = minf(w, vp_w * 0.92)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and panel != null:
		_apply_width()
		_fit_body()


## 본문 높이를 내용에 맞추고 화면의 88%를 넘으면 스크롤한다.
func _fit_body() -> void:
	if _scroll == null:
		return
	var content_h: float = body_box.get_combined_minimum_size().y
	var vp_h: float = get_viewport_rect().size.y if is_inside_tree() else 900.0
	var max_h: float = vp_h * 0.88 - 160.0
	if _body_max > 0.0:
		max_h = minf(max_h, _body_max)
	var limit: float = maxf(80.0, max_h)
	_scroll.custom_minimum_size.y = clampf(content_h, 0.0, limit)
	# 스크롤할 때는 스크롤 막대와 내용 사이를 띄운다(웹 .jobs padding-right).
	_body_pad.add_theme_constant_override("margin_right", 10 if content_h > limit + 0.5 else 0)


# ---------------------------------------------------------------- 내용 바꾸기
func set_title(t: String) -> void:
	title_label.text = t


func set_sub(t: String) -> void:
	sub_label.text = t


## 본문 바꾸기: Control이면 그대로, 문자열이면 BBCode 글(흐린 글자, 줄바꿈).
func set_body(body: Variant) -> void:
	for c in body_box.get_children():
		body_box.remove_child(c)
		c.queue_free()
	if body is Control:
		var c: Control = body
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_box.add_child(c)
	elif body != null and not str(body).is_empty():
		var r: RichTextLabel = PBKit.rich(str(body), 16, PBTheme.TEXT_DIM)
		r.add_theme_constant_override("line_separation", 8)
		body_box.add_child(r)
	_scroll.visible = body_box.get_child_count() > 0
	_fit_body.call_deferred()


## 버튼 줄 바꾸기(opts.buttons와 같은 형식)
func set_buttons(buttons: Array) -> void:
	for b in _buttons:
		if is_instance_valid(b):
			b.queue_free()
	_buttons.clear()
	for spec_v: Variant in buttons:
		if not (spec_v is Dictionary):
			continue
		var spec: Dictionary = spec_v
		var k: String = str(spec.get("kind", "normal"))
		if bool(spec.get("primary", false)):
			k = "primary"
		if bool(spec.get("danger", false)):
			k = "danger"
		var b: PBButton = PBButton.new(str(spec.get("label", "")), k, "md")
		b.key_hint = str(spec.get("key_hint", ""))
		b.disabled = bool(spec.get("disabled", false))
		var val: Variant = spec.get("value", null)
		b.set_meta("modal_value", [val])    # 배열로 감싼다: set_meta(key, null)은 메타를 지워 버린다
		b.set_meta("modal_id", str(spec.get("id", "")))
		b.press_sfx = "uiBack" if (val == null or (typeof(val) == TYPE_BOOL and not bool(val))) else "uiSelect"
		var closes: bool = bool(spec.get("close", true))
		b.pressed.connect(_on_button.bind(val, closes))
		actions.add_child(b)
		_buttons.append(b)
	actions.visible = not _buttons.is_empty()


## 값(또는 id)으로 버튼 찾기
func get_button(value_or_id: Variant) -> PBButton:
	for b in _buttons:
		if typeof(value_or_id) == TYPE_STRING and str(b.get_meta("modal_id", "")) == str(value_or_id) and not str(value_or_id).is_empty():
			return b
	for b in _buttons:
		var box: Variant = b.get_meta("modal_value", [])
		if not (box is Array) or (box as Array).is_empty():
			continue
		var v: Variant = (box as Array)[0]
		if typeof(v) == typeof(value_or_id) and v == value_or_id:
			return b
	return null


func get_buttons() -> Array[PBButton]:
	return _buttons.duplicate()


func _on_button(value: Variant, closes: bool) -> void:
	if _closing:
		return
	button_pressed.emit(value)
	var keep: Variant = true
	var cb: Callable = _opts.get("on_button", Callable())
	if cb.is_valid():
		keep = cb.call(value, self)
	if typeof(keep) == TYPE_BOOL and not bool(keep):
		return
	if closes and not _closing:
		close(value)


# ---------------------------------------------------------------- 열기·닫기
func _ready() -> void:
	get_viewport().gui_focus_changed.connect(_on_focus_changed)
	_apply_width()
	_fit_body()
	# 웹 fadeIn 180ms + popIn 260ms(ease-back)
	modulate.a = 0.0
	panel.pivot_offset = panel.size * 0.5
	var tw: Tween = create_tween().set_parallel(true)
	tw.tween_property(self, "modulate:a", 1.0, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(_pop, 0.0, 1.0, 0.26)


func _pop(t: float) -> void:
	if panel == null:
		return
	var e: float = PBTheme.ease_back(t)
	panel.pivot_offset = panel.size * 0.5
	var s: float = lerpf(0.92, 1.0, e)
	panel.scale = Vector2(s, s)
	panel.modulate.a = clampf(t * 3.0, 0.0, 1.0)


func _set_initial_focus() -> void:
	if _closing or not is_inside_tree():
		return
	var f: Control = _opts.get("focus", null) as Control
	if f == null and _opts.has("focus_button"):
		f = get_button(_opts["focus_button"])
	if f == null:
		for b in _buttons:
			if b.kind == "primary" and not b.disabled:
				f = b
				break
	var items: Array[Control] = PBNav.focusables(panel)
	if f == null or not PBNav.is_navigable(f):
		f = items[0] if not items.is_empty() else null
	if f != null:
		f.grab_focus()
		_last_inside = weakref(f)


func is_closing() -> bool:
	return _closing


## 맨 위의 열린 모달인지
func is_top() -> bool:
	return not _closing and PBKit.top_modal() == self


## 닫는다(closed(value)를 바로 낸다). 이미 닫는 중이면 아무것도 안 한다.
func close(value: Variant = null) -> void:
	if _closing:
		return
	_closing = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_mouse_ignore(self)
	var cb: Callable = _opts.get("on_close", Callable())
	if cb.is_valid():
		cb.call(value)
	_restore_focus()
	closed.emit(value)
	if is_inside_tree():
		var tw: Tween = create_tween()
		tw.tween_property(self, "modulate:a", 0.0, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_callback(queue_free)
	else:
		queue_free()


func _set_mouse_ignore(n: Node) -> void:
	for c in n.get_children():
		if c is Control:
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
			(c as Control).focus_mode = Control.FOCUS_NONE
		_set_mouse_ignore(c)


func _restore_focus() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	var cur: Control = vp.gui_get_focus_owner()
	var top: PBModal = PBKit.top_modal()
	if top != null:
		top._focus_back()
		return
	var prev: Control = _prev_focus.get_ref() as Control if _prev_focus != null else null
	if prev != null and is_instance_valid(prev) and PBNav.is_navigable(prev):
		prev.grab_focus()
	elif cur != null and is_ancestor_of(cur):
		cur.release_focus()


func _focus_back() -> void:
	var last: Control = _last_inside.get_ref() as Control if _last_inside != null else null
	if last != null and is_instance_valid(last) and PBNav.is_navigable(last) and is_ancestor_of(last):
		last.grab_focus()
		return
	var items: Array[Control] = PBNav.focusables(panel)
	if not items.is_empty():
		items[0].grab_focus()


func _on_focus_changed(c: Control) -> void:
	if _closing or not is_top():
		return
	if c != null and is_ancestor_of(c):
		_last_inside = weakref(c)
	elif c != null:
		# 포커스 가두기: 모달 밖으로 나간 포커스를 되돌린다
		_focus_back.call_deferred()


# ---------------------------------------------------------------- 입력
func _input(event: InputEvent) -> void:
	if not (event is InputEventKey) or _closing or not is_top():
		return
	if _handle_key(event as InputEventKey):
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	# 모달이 열려 있으면 아래 화면으로 키가 새지 않게 한다
	if event is InputEventKey and not _closing and is_top():
		get_viewport().set_input_as_handled()


func _handle_key(ev: InputEventKey) -> bool:
	var cb: Callable = _opts.get("on_key", Callable())
	if cb.is_valid() and ev.pressed and bool(cb.call(ev)):
		return true
	if ev.pressed and PBNav.key_of(ev) == KEY_ESCAPE:
		if closable and not ev.echo:
			PBKit.sfx("uiBack")
			close(esc_value)
		return true
	return PBNav.handle_key(ev, panel, {"wrap": true, "on_submit": _opts.get("on_submit", Callable())})


func _gui_input(event: InputEvent) -> void:
	# 패널 밖(배경) 클릭
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed and not _closing:
		accept_event()
		if closable and is_top():
			PBKit.sfx("uiBack")
			close(esc_value)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.016, 0.024, 0.078, 0.74))
