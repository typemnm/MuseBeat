class_name PBKit
extends RefCounted
## 공용 위젯 진입점(정적 함수 모음). 사용법은 ui/kit/README.md.
##   PBKit.sfx("uiMove") · PBKit.toast("저장했어요", "ok") · var ok: bool = await PBKit.confirm(...)
##   var m: PBModal = PBKit.modal({...}) · var jobs: PBJobsModal = PBKit.jobs("곡 추가")
## 모달·토스트는 라우터(그룹 "router")의 모달 층·토스트 층에 붙는다. 라우터가 없으면(단독 테스트)
## 루트 창에 임시 겹층(PBKitOverlay)을 만들어 쓴다.

const OVERLAY_NAME := "PBKitOverlay"


## 메인 씬 루트(ui/router.gd). 없으면 null.
static func router() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	return tree.get_first_node_in_group("router")


## 효과음(AudioEngine.sfx). AudioEngine이 없거나 스텁이어도 안전.
static func sfx(sfx_name: String) -> void:
	if sfx_name.is_empty():
		return
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var ae: Node = tree.root.get_node_or_null("AudioEngine")
	if ae != null and ae.has_method("sfx"):
		ae.call("sfx", sfx_name)


## 토스트(화면 아래 가운데 알림). kind: ""(정보) | "ok" | "err". ms: 보이는 시간.
static func toast(msg: String, kind: String = "", ms: int = 2600) -> void:
	var layer: Node = toast_layer()
	if layer != null:
		layer.call("show_toast", msg, kind, ms)


## 모달을 연다. opts는 PBModal.open()과 같다. 닫힐 때 값: var v: Variant = await m.closed
static func modal(opts: Dictionary) -> PBModal:
	var m: PBModal = PBModal.new()
	m.open(opts)
	return m


## 확인 대화상자. 확인이면 true. danger면 확인 버튼이 위험 스타일이고 처음 포커스가 취소에 있다.
## focus_cancel이면 위험이 아니어도 처음 포커스를 취소에 둔다(실수로 Enter를 눌러도 진행되지 않게).
## body: 문자열(BBCode) 또는 Control.
static func confirm(title: String, body: Variant, ok_label: String = "확인", danger: bool = false, focus_cancel: bool = false) -> bool:
	var m: PBModal = modal({
		"title": title,
		"body": body,
		"buttons": [
			{"label": "취소", "value": false},
			{"label": ok_label, "value": true, "kind": "danger" if danger else "primary"},
		],
		"focus_button": false if (danger or focus_cancel) else true,
	})
	var v: Variant = await m.closed
	return typeof(v) == TYPE_BOOL and bool(v)


## 작업 진행 모달(곡 추가·채보 재생성 등). 작업마다 add_job(name) → PBJobRow.
static func jobs(title: String) -> PBJobsModal:
	var m: PBJobsModal = PBJobsModal.new()
	m.open_jobs(title)
	return m


## 지금 열린 맨 위 모달(닫히는 중인 것 제외). 없으면 null.
static func top_modal() -> PBModal:
	var layer: Control = modal_layer()
	if layer == null:
		return null
	for i in range(layer.get_child_count() - 1, -1, -1):
		var m: PBModal = layer.get_child(i) as PBModal
		if m != null and not m.is_closing():
			return m
	return null


static func modal_open() -> bool:
	return top_modal() != null


## 열린 모달 수(닫히는 중인 것 제외)
static func modal_count() -> int:
	var layer: Control = modal_layer()
	var n: int = 0
	if layer != null:
		for c in layer.get_children():
			if c is PBModal and not (c as PBModal).is_closing():
				n += 1
	return n


## 열린 모달을 모두 닫는다(값 null). 닫을 수 없는(closable=false) 모달도 force면 닫는다.
static func close_all_modals(force: bool = false) -> void:
	var layer: Control = modal_layer()
	if layer == null:
		return
	for c in layer.get_children():
		var m: PBModal = c as PBModal
		if m != null and not m.is_closing() and (force or m.closable):
			m.close(null)


static func modal_layer() -> Control:
	var r: Node = router()
	if r != null and r.has_method("get_modal_layer"):
		return r.call("get_modal_layer")
	var ov: Control = _overlay()
	return ov.get_node("Modals") as Control if ov != null else null


static func toast_layer() -> Node:
	var r: Node = router()
	if r != null and r.has_method("get_toast_layer"):
		return r.call("get_toast_layer")
	var ov: Control = _overlay()
	return ov.get_node("Toasts") if ov != null else null


static func _overlay() -> Control:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var ov: Control = tree.root.get_node_or_null(OVERLAY_NAME) as Control
	if ov != null:
		return ov
	ov = Control.new()
	ov.name = OVERLAY_NAME
	ov.set_anchors_preset(Control.PRESET_FULL_RECT)
	ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ov.theme = PBTheme.theme()
	var ml: Control = Control.new()
	ml.name = "Modals"
	ml.set_anchors_preset(Control.PRESET_FULL_RECT)
	ml.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ov.add_child(ml)
	var tl: PBToastLayer = PBToastLayer.new()
	tl.name = "Toasts"
	ov.add_child(tl)
	tree.root.add_child(ov)
	return ov


# ---------------------------------------------------------------- 작은 생성 도우미
## 글자 Label. weight: 글꼴 굵기, color: 글자색.
static func label(text: String, size: int = PBTheme.FS_MD, color: Color = PBTheme.TEXT, weight: int = 500) -> Label:
	var l: Label = Label.new()
	l.text = text
	l.add_theme_font_override("font", PBTheme.font(weight))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## BBCode 글(여러 줄 자동 줄바꿈, 내용 높이에 맞춤). 사용자 문자열은 PBTheme.esc()로 감싼다.
static func rich(bbcode: String, size: int = PBTheme.FS_MD, color: Color = PBTheme.TEXT_DIM) -> RichTextLabel:
	var r: RichTextLabel = RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.add_theme_font_size_override("normal_font_size", size)
	r.add_theme_font_size_override("bold_font_size", size)
	r.add_theme_color_override("default_color", color)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.text = bbcode
	return r


static func hbox(sep: int = 12) -> HBoxContainer:
	var b: HBoxContainer = HBoxContainer.new()
	b.add_theme_constant_override("separation", sep)
	return b


static func vbox(sep: int = 12) -> VBoxContainer:
	var b: VBoxContainer = VBoxContainer.new()
	b.add_theme_constant_override("separation", sep)
	return b


## 남는 공간을 채우는 빈 Control
static func spacer() -> Control:
	var c: Control = Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## 여백을 준 컨테이너
static func margin(child: Control, l: float, t: float, r: float, b: float) -> MarginContainer:
	var m: MarginContainer = MarginContainer.new()
	m.add_theme_constant_override("margin_left", int(l))
	m.add_theme_constant_override("margin_top", int(t))
	m.add_theme_constant_override("margin_right", int(r))
	m.add_theme_constant_override("margin_bottom", int(b))
	if child != null:
		m.add_child(child)
	return m
