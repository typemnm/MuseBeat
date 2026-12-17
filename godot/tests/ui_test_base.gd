extends "res://tests/test_base.gd"
## 렌더가 필요한 화면 테스트의 바탕 클래스. `extends "res://tests/ui_test_base.gd"`.
## ui_run.gd(xvfb + opengl3)에서만 쓴다. 좌표는 전부 "뷰포트(캔버스) 좌표" = 기준 해상도 1600×900 축
## (stretch canvas_items + expand이므로 창이 더 넓으면 x 또는 y 범위가 늘어난다. viewport_size()로 확인).

const SHOTS_DIR := "res://tests/shots"

var _mouse_pos: Vector2 = Vector2.ZERO
var _buttons_down: int = 0
var _main: Node = null


# ---------------------------------------------------------------- 창·씬
## 창(OS 창) 크기를 바꾸고 두 프레임 기다린다.
func set_window_size(size: Vector2i) -> void:
	DisplayServer.window_set_size(size)
	root.size = size
	await wait_frames(2)


## 지금 캔버스 좌표계에서 보이는 영역의 크기(기준 1600×900, expand로 늘어날 수 있음).
func viewport_size() -> Vector2:
	return root.get_visible_rect().size


## 진짜 메인 씬(res://main.tscn, 루트 = ui/router.gd)을 현재 씬으로 연다. 스위트가 끝나면 러너가 닫는다.
func open_main() -> Control:
	var err: Error = tree.change_scene_to_file("res://main.tscn")
	if err != OK:
		fail("main.tscn 열기", error_string(err))
		return null
	await wait_until(func() -> bool: return tree.current_scene != null, 5.0)
	await wait_frames(2)
	_main = tree.current_scene
	return _main as Control


## 지금 화면을 res://tests/shots/<name>.png로 저장하고 절대 경로를 돌려준다. 저장한 Image는 last_shot에 남는다.
var last_shot: Image = null


func screenshot(name: String) -> String:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	last_shot = img
	var dir: String = ProjectSettings.globalize_path(SHOTS_DIR)
	DirAccess.make_dir_recursive_absolute(dir)
	# 에디터·--import가 스크린샷을 리소스로 가져오지(.import 파일 생성) 않게 한다.
	if not FileAccess.file_exists(dir.path_join(".gdignore")):
		var gi: FileAccess = FileAccess.open(dir.path_join(".gdignore"), FileAccess.WRITE)
		if gi != null:
			gi.close()
	var path: String = dir.path_join(name + ".png")
	var err: Error = img.save_png(path)
	if err != OK:
		fail("스크린샷 저장 %s" % name, error_string(err))
	return path


# ---------------------------------------------------------------- 키보드
## 물리 키코드(KEY_S 등, InputEventKey.physical_keycode)로 누름을 보낸다. 실제 키보드처럼 Input 싱글턴을 거친다.
func key_down(physical_keycode: Key, echo: bool = false) -> void:
	_send_key(physical_keycode, true, echo, 0)


func key_up(physical_keycode: Key) -> void:
	_send_key(physical_keycode, false, false, 0)


## 누르고 hold초 뒤(기본: 한 프레임 뒤) 뗀다.
func key_tap(physical_keycode: Key, hold: float = 0.0) -> void:
	key_down(physical_keycode)
	if hold > 0.0:
		await wait_seconds(hold)
	else:
		await wait_frames(1)
	key_up(physical_keycode)
	await wait_frames(1)


## 글자 입력(LineEdit 등). 글자마다 unicode가 든 키 누름/뗌을 보낸다. 한글도 된다.
func type_text(text: String) -> void:
	for i in text.length():
		var code: int = text.unicode_at(i)
		var ev: InputEventKey = InputEventKey.new()
		ev.pressed = true
		ev.unicode = code
		if code >= 0x20 and code < 0x7f:
			var up: int = String.chr(code).to_upper().unicode_at(0)
			if (up >= KEY_A and up <= KEY_Z) or (up >= KEY_0 and up <= KEY_9) or code == KEY_SPACE:
				ev.keycode = up as Key
				ev.physical_keycode = up as Key
		_dispatch(ev)
		var rel: InputEventKey = ev.duplicate() as InputEventKey
		rel.pressed = false
		rel.unicode = 0
		_dispatch(rel)
	await wait_frames(1)


func _send_key(code: Key, pressed: bool, echo: bool, unicode: int) -> void:
	var ev: InputEventKey = InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = pressed
	ev.echo = echo
	ev.unicode = unicode
	_dispatch(ev)


# ---------------------------------------------------------------- 마우스
## pos는 뷰포트(캔버스) 좌표.
func mouse_move(pos: Vector2) -> void:
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.position = to_window(pos)
	ev.global_position = ev.position
	ev.relative = ev.position - to_window(_mouse_pos)
	ev.button_mask = _buttons_down as MouseButtonMask
	_mouse_pos = pos
	_dispatch(ev)


func mouse_down(pos: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	if pos != _mouse_pos:
		mouse_move(pos)
	_buttons_down |= 1 << (button - 1)
	_send_button(pos, button, true)


func mouse_up(pos: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	if pos != _mouse_pos:
		mouse_move(pos)
	_buttons_down &= ~(1 << (button - 1))
	_send_button(pos, button, false)


## 이동 → 누름 → 한 프레임 → 뗌 → 한 프레임.
func click(pos: Vector2, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	mouse_move(pos)
	await wait_frames(1)
	mouse_down(pos, button)
	await wait_frames(1)
	mouse_up(pos, button)
	await wait_frames(1)


## 끌기(예: 위로 쓸기 = 플릭). steps 번에 나눠 움직이고 프레임마다 한 번씩 보낸다.
func drag(from: Vector2, to: Vector2, steps: int = 6) -> void:
	mouse_move(from)
	mouse_down(from)
	await wait_frames(1)
	for i in range(1, steps + 1):
		mouse_move(from.lerp(to, float(i) / float(steps)))
		await wait_frames(1)
	mouse_up(to)
	await wait_frames(1)


## 휠. amount > 0이면 아래로, < 0이면 위로.
func wheel(pos: Vector2, amount: int = 1) -> void:
	var button: MouseButton = MOUSE_BUTTON_WHEEL_DOWN if amount > 0 else MOUSE_BUTTON_WHEEL_UP
	for i in absi(amount):
		_send_button(pos, button, true)
		_send_button(pos, button, false)
	await wait_frames(1)


func _send_button(pos: Vector2, button: MouseButton, pressed: bool) -> void:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.position = to_window(pos)
	ev.global_position = ev.position
	ev.button_index = button
	ev.pressed = pressed
	ev.button_mask = _buttons_down as MouseButtonMask
	_dispatch(ev)


## 뷰포트(캔버스) 좌표 → 창 좌표(stretch 변환 적용).
func to_window(pos: Vector2) -> Vector2:
	return root.get_final_transform() * pos


func _dispatch(ev: InputEvent) -> void:
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


# ---------------------------------------------------------------- 노드 찾기
## 보이는 Control 중 text(Label, Button, LineEdit, RichTextLabel 등)에 substring이 들어 있는 첫 노드.
func find_text(substring: String, from: Node = null) -> Control:
	var start: Node = from if from != null else root
	return _find_text(start, substring)


func _find_text(n: Node, sub: String) -> Control:
	if n is Control and (n as Control).is_visible_in_tree():
		var t: Variant = n.get("text")
		if typeof(t) == TYPE_STRING and str(t).contains(sub):
			return n as Control
	for c in n.get_children():
		var hit: Control = _find_text(c, sub)
		if hit != null:
			return hit
	return null


## Control의 가운데를 클릭한다.
func click_node(c: Control) -> void:
	await click(c.get_global_rect().get_center())


## text에 substring이 든 보이는 Control을 찾아 클릭한다. 못 찾으면 실패로 기록하고 false.
func click_text(substring: String) -> bool:
	var c: Control = find_text(substring)
	if c == null:
		fail("클릭할 글자를 찾지 못함: %s" % substring)
		return false
	await click_node(c)
	return true


# ---------------------------------------------------------------- 이미지 검사
## rect(이미지 픽셀 좌표, 비우면 전체) 안에서 ref 색과 tol보다 다른 픽셀 수.
static func count_pixels_unlike(img: Image, ref: Color, tol: float = 0.08, rect: Rect2i = Rect2i()) -> int:
	var r: Rect2i = rect if rect.has_area() else Rect2i(Vector2i.ZERO, img.get_size())
	r = r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var n: int = 0
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var c: Color = img.get_pixel(x, y)
			if absf(c.r - ref.r) > tol or absf(c.g - ref.g) > tol or absf(c.b - ref.b) > tol:
				n += 1
	return n


## 이미지 전체가 한 색이면 true.
static func is_blank(img: Image) -> bool:
	if img == null or img.is_empty():
		return true
	return count_pixels_unlike(img, img.get_pixel(0, 0), 0.02) == 0


func _pb_end_suite() -> void:
	if _main != null and is_instance_valid(_main):
		tree.unload_current_scene()
	_main = null
	# 눌린 채 남은 마우스 버튼을 놓는다.
	if _buttons_down != 0:
		for b: int in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if _buttons_down & (1 << (b - 1)):
				mouse_up(_mouse_pos, b as MouseButton)
