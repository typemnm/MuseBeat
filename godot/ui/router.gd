class_name PBRouter
extends Control
## 메인 씬 루트(그룹 "router"). 화면 전환, 배경·모달·토스트 층, 화면 전환 중 입력 막기, 키 입력 배분.
## 화면: res://ui/screens/<이름>.gd (Control을 상속, enter(params)/leave()). 처음 go() 때 만들어 계속 재사용한다.
## 스크립트가 없으면 "준비 중" 자리표시 화면을 보여 준다(실패하지 않는다).
##   router.go("select")                          # 앞으로(오른쪽에서 들어옴)
##   router.go("title", {}, "back")               # 뒤로(왼쪽에서 들어옴)
## 층(아래→위): 배경(PBBackground) · 화면 · 모달 · 토스트 · 전환 중 입력 막이
## 키 입력: 모달이 열려 있으면 맨 위 모달이 받는다(PBModal). 아니면 지금 화면의 screen_input(event) -> bool을
## GUI보다 먼저 부른다(true면 소비). 화면 전환 중에는 키·마우스를 막는다.

signal screen_changed(name: String)

const SCREENS_DIR := "res://ui/screens/"
## 이름 → 스크립트 경로(기본 경로가 아닌 화면). 숨은 키트 갤러리.
const EXTRA_SCREENS := {"kit_gallery": "res://ui/kit/gallery.gd"}
const SCREEN_TITLES := {"title": "타이틀", "select": "곡 선택", "settings": "설정", "play": "플레이", "result": "결과", "kit_gallery": "키트 갤러리"}

## 지금 화면 이름("" = 아직 없음)
var current: String = ""
## 지금 화면 노드
var current_screen: Control = null
## 바로 전 화면 이름
var previous: String = ""

var _background: PBBackground
var _screen_layer: Control
var _modal_layer: Control
var _toast_layer: PBToastLayer
var _blocker: Control
var _screens: Dictionary = {}        # 이름 → Control
var _transitioning: bool = false
var _tween: Tween = null
var _bg_override: String = ""        # 화면이 고른 배경 모드("" = 기본)


func _init() -> void:
	add_to_group("router")


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = PBTheme.theme()
	get_tree().root.theme = PBTheme.theme()
	Input.use_accumulated_input = false

	_background = PBBackground.new()
	_background.name = "Background"
	add_child(_background)
	_screen_layer = _layer("Screens")
	_modal_layer = _layer("Modals")
	_toast_layer = PBToastLayer.new()
	_toast_layer.name = "Toasts"
	add_child(_toast_layer)
	_blocker = _layer("TransitionBlocker")
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_blocker.visible = false

	var st: Node = get_node_or_null("/root/Settings")
	if st != null and st.has_method("apply_display"):
		st.call("apply_display")
	get_window().files_dropped.connect(_on_files_dropped)
	if current.is_empty():
		go("title", {}, "none")


func _layer(n: String) -> Control:
	var c: Control = Control.new()
	c.name = n
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	return c


# ---------------------------------------------------------------- 층 접근(PBKit이 쓴다)
func get_modal_layer() -> Control:
	return _modal_layer


func get_toast_layer() -> PBToastLayer:
	return _toast_layer


func get_background() -> PBBackground:
	return _background


## 토스트(PBKit.toast와 같음)
func toast(msg: String, kind: String = "", ms: int = 2600) -> void:
	_toast_layer.show_toast(msg, kind, ms)


## 배경 모드를 고른다: "normal" | "static" | "dim" | "hidden" | ""(기본: play 화면은 "hidden", 나머지는 "normal").
## 화면을 바꾸면 기본으로 돌아간다. 플레이 화면이 배경을 보이게 하려면 enter()에서 set_background_mode("dim").
func set_background_mode(m: String) -> void:
	_bg_override = m
	_apply_background()


func background_mode() -> String:
	return _background.mode


func _apply_background() -> void:
	var m: String = _bg_override
	if m.is_empty():
		m = "hidden" if current == "play" else "normal"
	_background.set_mode(m)


func is_transitioning() -> bool:
	return _transitioning


## 이미 만들어 둔 화면 노드(없으면 null)
func screen(screen_name: String) -> Control:
	return _screens.get(screen_name) as Control


# ---------------------------------------------------------------- 화면 전환
## 화면 전환. dir: "fwd"(기본, 오른쪽에서 들어옴) | "back"(왼쪽에서 들어옴) | "none"(즉시).
## 같은 화면으로 가면 enter(params)만 다시 부른다. 전환 중에 부르면 진행 중인 전환을 끝내고 새로 시작한다.
## 순서: 이전 화면 leave() → 새 화면 enter(params) → screen_changed → 250ms 슬라이드+페이드(입력 막힘).
func go(screen_name: String, params: Dictionary = {}, dir: String = "fwd") -> void:
	if _transitioning:
		_finish_transition()
	var prev_name: String = current
	var prev: Control = current_screen
	var next: Control = _get_or_make(screen_name)
	if next == prev and prev != null:
		if next.has_method("enter"):
			next.call("enter", params)
		return
	if prev != null and prev.has_method("leave"):
		prev.call("leave")
	previous = prev_name
	current = screen_name
	current_screen = next
	_bg_override = ""
	_apply_background()
	# 이전 화면의 포커스를 뗀다
	var f: Control = get_viewport().gui_get_focus_owner()
	if f != null and prev != null and prev.is_ancestor_of(f):
		f.release_focus()
	if prev != null:
		prev.process_mode = Node.PROCESS_MODE_DISABLED
	next.visible = true
	next.process_mode = Node.PROCESS_MODE_INHERIT
	next.position = Vector2.ZERO
	next.modulate.a = 1.0
	_screen_layer.move_child(next, -1)
	if next.has_method("enter"):
		next.call("enter", params)
	screen_changed.emit(screen_name)
	if dir == "none" or prev == null:
		if prev != null:
			_hide_screen(prev)
		return
	_transitioning = true
	_blocker.visible = true
	var sign_x: float = -1.0 if dir == "back" else 1.0
	next.position.x = PBTheme.SLIDE_PX * sign_x
	next.modulate.a = 0.0
	_tween = create_tween()
	_tween.tween_method(_step.bind(prev, next, sign_x), 0.0, 1.0, PBTheme.TRANSITION_SEC)
	_tween.tween_callback(_finish_transition)


func _step(t: float, prev: Control, next: Control, sign_x: float) -> void:
	var e: float = PBTheme.ease_out(t)
	if is_instance_valid(next):
		next.position.x = PBTheme.SLIDE_PX * sign_x * (1.0 - e)
		next.modulate.a = e
	if is_instance_valid(prev):
		prev.position.x = -PBTheme.SLIDE_PX * sign_x * e
		prev.modulate.a = 1.0 - e


func _finish_transition() -> void:
	if _tween != null:
		_tween.kill()
		_tween = null
	for n: String in _screens:
		var s: Control = _screens[n]
		if not is_instance_valid(s):
			continue
		if s == current_screen:
			s.position = Vector2.ZERO
			s.modulate.a = 1.0
			s.visible = true
		elif s.visible:
			_hide_screen(s)
	_transitioning = false
	_blocker.visible = false


func _hide_screen(s: Control) -> void:
	s.visible = false
	s.position = Vector2.ZERO
	s.modulate.a = 1.0
	s.process_mode = Node.PROCESS_MODE_DISABLED


func _get_or_make(screen_name: String) -> Control:
	if _screens.has(screen_name) and is_instance_valid(_screens[screen_name]):
		return _screens[screen_name]
	var c: Control = _instantiate(screen_name)
	c.name = "Screen_" + screen_name.validate_node_name()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.visible = false
	_screen_layer.add_child(c)
	_screens[screen_name] = c
	return c


func _instantiate(screen_name: String) -> Control:
	if screen_name.is_empty() or not screen_name.is_valid_filename() or screen_name.contains("."):
		return _Placeholder.new(screen_name, "", "화면 이름이 올바르지 않아요.")
	var path: String = str(EXTRA_SCREENS.get(screen_name, SCREENS_DIR + screen_name + ".gd"))
	if not ResourceLoader.exists(path):
		return _Placeholder.new(screen_name, path, "")
	var script: Script = load(path) as Script
	if script == null or not script.can_instantiate():
		return _Placeholder.new(screen_name, path, "화면 스크립트를 불러오지 못했어요.")
	var inst: Variant = script.new()
	if not (inst is Control):
		if inst is Node:
			(inst as Node).free()
		return _Placeholder.new(screen_name, path, "화면 스크립트가 Control을 상속하지 않아요.")
	return inst as Control


# ---------------------------------------------------------------- 창에 파일 끌어다 놓기
## 곡 선택 화면이 아직 만들어지지 않았으면 만들어서 넘긴다(만들어진 뒤에는 그 화면이 files_dropped를 직접 받는다).
## 플레이 중에는 웹처럼 무시한다.
func _on_files_dropped(files: PackedStringArray) -> void:
	if files.is_empty() or current == "play":
		return
	if _screens.has("select") and is_instance_valid(_screens["select"]):
		return
	go("select", {"files": files})


# ---------------------------------------------------------------- 입력
func _input(event: InputEvent) -> void:
	if _transitioning:
		if event is InputEventKey or event is InputEventMouseButton or event is InputEventScreenTouch:
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey):
		return
	if PBKit.top_modal() != null:
		return   # 모달이 자기 _input에서 처리한다(남은 키는 모달의 _unhandled_input이 막는다)
	if current_screen != null and current_screen.has_method("screen_input"):
		if bool(current_screen.call("screen_input", event)):
			get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- 자리표시 화면
class _Placeholder extends Control:
	var screen_name: String
	var path: String
	var problem: String
	var _back: PBButton

	func _init(p_name: String, p_path: String, p_problem: String) -> void:
		screen_name = p_name
		path = p_path
		problem = p_problem

	func _ready() -> void:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		var root: VBoxContainer = PBKit.vbox(0)
		root.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(root)
		var title: String = str(SCREEN_TITLES.get(screen_name, screen_name))
		root.add_child(PBTopBar.new(title, "준비 중인 화면"))
		var center: CenterContainer = CenterContainer.new()
		center.size_flags_vertical = Control.SIZE_EXPAND_FILL
		root.add_child(center)
		var panel: PBGlassPanel = PBGlassPanel.new()
		panel.set_padding(40, 34, 40, 32)
		panel.custom_minimum_size.x = 560
		center.add_child(panel)
		var v: VBoxContainer = PBKit.vbox(14)
		v.alignment = BoxContainer.ALIGNMENT_CENTER
		panel.add_child(v)
		var gem: PBGem = PBGem.new("icon")
		gem.custom_minimum_size = Vector2(64, 72)
		gem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(gem)
		var h: Label = PBKit.label("아직 준비 중인 화면이에요", 24, PBTheme.TEXT, 800)
		h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.add_child(h)
		var msg: String = problem
		if msg.is_empty():
			msg = "‘%s’ 화면은 다음 작업에서 만들어집니다." % title
		var detail: String = PBTheme.esc(msg)
		if not path.is_empty():
			detail += "\n" + PBTheme.small(PBTheme.esc(path), 13, PBTheme.TEXT_FAINT)
		v.add_child(PBKit.rich("[center]" + detail + "[/center]", 16, PBTheme.TEXT_DIM))
		var row: HBoxContainer = PBKit.hbox(10)
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		v.add_child(PBKit.margin(row, 0, 10, 0, 0))
		_back = PBButton.new("타이틀로", "primary", "md", "back")
		_back.press_sfx = "uiBack"
		_back.pressed.connect(_go_back)
		row.add_child(_back)
		var hints: PBKeyHints = PBKeyHints.new([["Enter", "타이틀로"], ["Esc", "뒤로"]])
		root.add_child(PBKit.margin(hints, 32, 10, 32, 18))

	func enter(_params: Dictionary) -> void:
		if _back != null:
			_back.grab_focus.call_deferred()

	func leave() -> void:
		pass

	func screen_input(event: InputEvent) -> bool:
		var ev: InputEventKey = event as InputEventKey
		if ev == null or not ev.pressed:
			return false
		if PBNav.is_back(ev):
			if not ev.echo:
				PBKit.sfx("uiBack")
				_go_back()
			return true
		return PBNav.handle_key(event, self, {"wrap": true, "on_enter": _go_back})

	func _go_back() -> void:
		var r: Node = PBKit.router()
		if r != null:
			r.call("go", "title", {}, "back")
