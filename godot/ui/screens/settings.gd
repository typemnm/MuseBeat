extends Control
## 설정 화면(웹 #screen-settings, renderSettings/makeRow/settingsKey).
## 왼쪽: 게임플레이(노트 속도·간편 플릭·오토플레이), 오디오(오디오 오프셋·오프셋 측정·음악/효과음 음량·타격음).
## 오른쪽: 화면(배경 어둡기 + Godot 전용 전체 화면·수직 동기화·최대 FPS), 키 설정, 오프셋 맞추기 안내.
## 값은 바꾸는 즉시 Settings.set_value로 저장한다. Esc/Backspace·"돌아가기" = 연 곳(params.from: "title" | "select")으로.
## 키: ↑↓(Tab) 항목, ←→ 값 조절(Shift 미세), Enter 전환·키 변경, Esc 돌아가기.

const KeyMap := preload("res://ui/settings/key_map.gd")
const Calibration := preload("res://ui/settings/calibration.gd")

## 슬라이더·토글 정의(웹 SETTING_ROWS와 같은 이름·설명·범위·단계)
const ROWS := {
	"noteSpeed": {"type": "slider", "label": "노트 속도", "desc": "높을수록 노트가 빠르게 내려옵니다", "min": 1.0, "max": 12.0, "step": 0.5, "fine": 0.5},
	"audioOffsetMs": {"type": "slider", "label": "오디오 오프셋", "desc": "양수 = 노트 판정을 늦게 (소리가 늦게 들릴 때)", "min": -300.0, "max": 300.0, "step": 5.0, "fine": 1.0, "zero": true},
	"musicVolume": {"type": "slider", "label": "음악 음량", "desc": "", "min": 0.0, "max": 1.0, "step": 0.05, "fine": 0.01},
	"sfxVolume": {"type": "slider", "label": "효과음 음량", "desc": "", "min": 0.0, "max": 1.0, "step": 0.05, "fine": 0.01},
	"hitSound": {"type": "toggle", "label": "타격음", "desc": "노트를 칠 때 효과음 재생"},
	"easyFlick": {"type": "toggle", "label": "간편 플릭", "desc": "탭 키로도 플릭 노트를 처리"},
	"autoplay": {"type": "toggle", "label": "오토플레이", "desc": "자동 연주 감상 (기록 저장 안 됨)"},
	"bgDim": {"type": "slider", "label": "배경 어둡기", "desc": "플레이 화면 배경의 밝기", "min": 0.0, "max": 1.0, "step": 0.05, "fine": 0.01},
	# Godot 전용(창·렌더)
	"fullscreen": {"type": "toggle", "label": "전체 화면", "desc": "창 대신 화면 전체에 표시"},
	"vsync": {"type": "toggle", "label": "수직 동기화", "desc": "화면 찢어짐 방지 (끄면 지연이 조금 줄어요)"},
	"maxFps": {"type": "fps", "label": "최대 FPS", "desc": "초당 프레임 상한 (0 = 제한 없음)"},
}
const FPS_CHOICES: Array[int] = [0, 30, 60, 75, 90, 120, 144, 165, 240, 360]

var top_bar: PBTopBar
var btn_reset: PBButton
var btn_back: PBButton
var rows: Dictionary = {}            # 설정 키 → PBSettingRow
var calib_row: PBActionRow
var key_map: KeyMap
var calibration: Calibration = null
var return_to: String = "title"
var scroll: ScrollContainer

var _body: HBoxContainer
var _left: VBoxContainer
var _right: VBoxContainer
var _refreshing: bool = false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root: VBoxContainer = PBKit.vbox(0)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	top_bar = PBTopBar.new("설정", "변경 사항은 바로 저장됩니다")
	btn_reset = PBButton.new("기본값으로", "normal", "sm")
	btn_reset.pressed.connect(func() -> void: reset_all())
	top_bar.actions.add_child(btn_reset)
	btn_back = PBButton.new("돌아가기", "primary", "sm")
	btn_back.press_sfx = ""
	btn_back.pressed.connect(go_back)
	top_bar.actions.add_child(btn_back)
	root.add_child(top_bar)

	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	root.add_child(scroll)
	_body = PBKit.hbox(26)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(PBKit.margin(_body, PBTheme.SCREEN_PAD, 6, PBTheme.SCREEN_PAD, 14))
	(_body.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_left = PBKit.vbox(18)
	_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(_left)
	_right = PBKit.vbox(18)
	_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(_right)

	var g_play: PBGroup = _group("게임플레이", ["noteSpeed", "easyFlick", "autoplay"])
	_left.add_child(g_play)
	var g_audio: PBGroup = _group("오디오", ["audioOffsetMs"])
	calib_row = PBActionRow.new("오프셋 측정", "박자 소리에 맞춰 눌러 추천 값을 찾아요", "측정하기")
	calib_row.key = "calibrate"
	_widen_label(calib_row)
	calib_row.activated.connect(open_calibration)
	g_audio.add_row(calib_row)
	for k: String in ["musicVolume", "sfxVolume", "hitSound"]:
		g_audio.add_row(_make_row(k))
	_left.add_child(g_audio)

	_right.add_child(_group("화면", ["bgDim", "fullscreen", "vsync", "maxFps"]))
	var g_keys: PBGroup = PBGroup.new("키 설정")
	key_map = KeyMap.new()
	g_keys.add_row(PBKit.margin(key_map, 13, 2, 13, 2))
	_right.add_child(g_keys)
	_right.add_child(_help_group())

	var hints: PBKeyHints = PBKeyHints.new([
		[["↑", "↓"], "항목"], [["←", "→"], "값 조절 (", ["Shift"], "미세)"], ["Enter", "전환 · 키 변경"], ["Esc", "돌아가기"],
	])
	root.add_child(PBKit.margin(hints, 32, 8, 32, 22))
	Settings.changed.connect(_on_settings_changed)


func _group(title: String, keys: Array) -> PBGroup:
	var g: PBGroup = PBGroup.new(title)
	for k: String in keys:
		g.add_row(_make_row(k))
	return g


func _make_row(key: String) -> PBSettingRow:
	var def: Dictionary = ROWS[key]
	var row: PBSettingRow
	match str(def["type"]):
		"slider":
			var sl: PBSliderRow = PBSliderRow.new(def["label"], def["desc"], def["min"], def["max"], def["step"], def["fine"],
				float(Settings.data.get(key, 0.0)), _formatter(key))
			sl.zero_mark = bool(def.get("zero", false))
			if key == "sfxVolume":
				sl.adjust_sfx = "tap"
			sl.value_changed.connect(func(v: float) -> void: _apply(key, v))
			row = sl
		"toggle":
			var tg: PBToggleRow = PBToggleRow.new(def["label"], def["desc"], bool(Settings.data.get(key, false)))
			tg.toggled.connect(func(on: bool) -> void: _apply(key, on))
			row = tg
		"fps":
			var st: PBStepperRow = PBStepperRow.new(def["label"], def["desc"], _fps_options(int(Settings.data.get(key, 0))), int(Settings.data.get(key, 0)))
			st.value_changed.connect(func(v: Variant) -> void: _apply(key, int(v)))
			row = st
	row.key = key
	row.name = "Row_" + key
	_widen_label(row)
	rows[key] = row
	return row


## 이름 칸을 조금 넓힌다(대체 한글 글꼴이 웹 글꼴보다 넓어 설명이 두 줄로 꺾이지 않게). 모든 줄이 같은 비율이라 조작부는 줄 맞춤이 유지된다.
static func _widen_label(row: PBSettingRow) -> void:
	row.label_box.size_flags_stretch_ratio = 1.25


func _formatter(key: String) -> Callable:
	match key:
		"noteSpeed":
			return func(v: float) -> String: return "%.1f" % v + PBTheme.small(" · %.2f초" % PBUtil.approach_time(v))
		"audioOffsetMs":
			return func(v: float) -> String: return ("+" if v > 0.0 else "") + str(int(roundf(v))) + PBTheme.small(" ms")
	return func(v: float) -> String: return str(int(roundf(v * 100.0))) + PBTheme.small("%")


## 최대 FPS 선택지. 저장된 값이 목록에 없으면(손으로 고친 파일) 그 값도 넣는다.
static func _fps_options(cur: int) -> Array:
	var vals: Array[int] = FPS_CHOICES.duplicate()
	if not vals.has(cur):
		vals.append(cur)
		vals.sort()
	var out: Array = []
	for v in vals:
		out.append([v, "제한 없음" if v == 0 else str(v)])
	return out


func _help_group() -> PBGroup:
	var g: PBGroup = PBGroup.new("오프셋 맞추기")
	var b: Callable = func(s: String) -> String: return PBTheme.strong(s)
	var late: String = PBTheme.strong("LATE", PBTheme.MAGENTA)
	var early: String = PBTheme.strong("EARLY", PBTheme.CYAN)
	var items: PackedStringArray = [
		"노트가 판정선에 닿을 때 %s 들리면 오디오 오프셋을 %s 쪽으로 올리세요." % [b.call("소리가 늦게"), b.call("+")],
		"판정이 계속 %s로 나오면 %s, %s로 나오면 %s 쪽으로 5~10ms씩 조정해 보세요." % [late, b.call("+"), early, b.call("−")],
		"%s을 열고 일정한 박자 소리에 맞춰 키를 누르면 추천 값을 계산해 줘요. 이어폰을 바꿨을 때 한 번씩 측정해 보세요." % b.call("오프셋 측정"),
		"블루투스 이어폰은 지연이 커서 +100ms 이상이 필요할 수 있어요. 특정 곡만 어긋나면 곡 메뉴의 ‘곡별 오프셋’을 쓰세요.",
	]
	var txt: String = "[ul]" + "\n".join(items) + "[/ul]"
	var r: RichTextLabel = PBKit.rich(txt, 13, PBTheme.TEXT_DIM)
	r.name = "OffsetHelp"
	r.add_theme_constant_override("line_separation", 4)
	g.add_row(PBKit.margin(r, 13, 0, 13, 4))
	return g


# ---------------------------------------------------------------- 값
func _apply(key: String, v: Variant) -> void:
	if _refreshing:
		return
	Settings.set_value(key, v)
	if key == "musicVolume" or key == "sfxVolume":
		var ae: Node = get_node_or_null(^"/root/AudioEngine")
		if ae != null and ae.has_method(&"set_volumes"):
			ae.call(&"set_volumes", float(Settings.data["musicVolume"]), float(Settings.data["sfxVolume"]))


func _on_settings_changed(_key: String) -> void:
	refresh()


## 모든 줄을 Settings.data에 맞춘다(시그널 없이).
func refresh() -> void:
	_refreshing = true
	for k: String in rows:
		var row: PBSettingRow = rows[k]
		var v: Variant = Settings.data.get(k)
		if row is PBSliderRow:
			(row as PBSliderRow).set_value(float(v))
		elif row is PBToggleRow:
			(row as PBToggleRow).set_on(bool(v))
		elif row is PBStepperRow:
			var st: PBStepperRow = row
			st.set_options(_fps_options(int(v)), int(v))
	if key_map != null:
		key_map.refresh()
	_refreshing = false


# ---------------------------------------------------------------- 화면
func enter(params: Dictionary) -> void:
	var from: String = str(params.get("from", ""))
	if from == "title" or from == "select":
		return_to = from
	elif not params.has("from"):
		var r: Node = PBKit.router()
		var prev: String = str(r.get("previous")) if r != null else ""
		return_to = "select" if prev == "select" else "title"
	refresh()
	scroll.scroll_vertical = 0
	_focus_first.call_deferred()


func leave() -> void:
	if key_map != null:
		key_map.cancel_capture()
	close_calibration()


func _focus_first() -> void:
	if is_visible_in_tree() and PBKit.top_modal() == null:
		var r: PBSettingRow = rows.get("noteSpeed") as PBSettingRow
		if r != null:
			r.grab_focus()


func go_back() -> void:
	if key_map != null:
		key_map.cancel_capture()
	PBKit.sfx("uiBack")
	var r: Node = PBKit.router()
	if r != null:
		r.call("go", "select" if return_to == "select" else "title", {}, "back")


## 기본값으로 되돌리기(확인)
func reset_all() -> void:
	if key_map != null:
		key_map.cancel_capture()
	var ok: bool = await PBKit.confirm("기본값으로 되돌리기", "모든 설정(키 설정 포함)을 기본값으로 되돌릴까요?", "되돌리기", true)
	if not ok or not is_inside_tree():
		return
	Settings.reset()
	refresh()
	var ae: Node = get_node_or_null(^"/root/AudioEngine")
	if ae != null and ae.has_method(&"set_volumes"):
		ae.call(&"set_volumes", float(Settings.data["musicVolume"]), float(Settings.data["sfxVolume"]))
	PBKit.toast("설정을 기본값으로 되돌렸어요")
	_focus_first()


func open_calibration() -> void:
	if calibration_open():
		return
	if key_map != null:
		key_map.cancel_capture()
	calibration = Calibration.new()
	calibration.applied.connect(func(_ms: int) -> void: refresh())
	calibration.closed.connect(_on_calibration_closed.bind(calibration))
	calibration.open()


func close_calibration() -> void:
	if calibration_open():
		calibration.close()
	calibration = null


## 측정 창이 열려 있는지(닫힌 창의 본문은 모달과 함께 해제된다)
func calibration_open() -> bool:
	return calibration != null and is_instance_valid(calibration) and calibration.is_open()


func _on_calibration_closed(which: Node) -> void:
	if calibration == which:
		calibration = null


func screen_input(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null:
		return false
	if key_map != null and key_map.is_capturing():
		return key_map.handle_capture(ev)
	if not ev.pressed:
		return false
	if PBNav.is_back(ev):
		if not ev.echo:
			go_back()
		return true
	return PBNav.handle_key(event, self, {})


## 키 칸이 키를 기다리는 동안 다른 곳을 누르면 취소(웹 document pointerdown)
func _input(event: InputEvent) -> void:
	var mb: InputEventMouseButton = event as InputEventMouseButton
	if mb == null or not mb.pressed or key_map == null or not key_map.is_capturing() or not is_visible_in_tree():
		return
	for c: Variant in key_map.caps.values():
		var cap: Control = c
		if cap.get_global_rect().has_point(mb.position):
			return
	key_map.cancel_capture()
