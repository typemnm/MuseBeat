class_name PBNav
extends RefCounted
## 키보드 탐색(웹 ui.js의 navKey/spatialMove를 옮김). 화살표로 가장 가까운 항목에 포커스, Enter/Space로 실행.
## 화면은 screen_input(event)에서, 모달은 자동으로 이것을 쓴다.
##
## 포커스 받을 수 있는 항목: 보이고(is_visible_in_tree), focus_mode가 FOCUS_ALL이고, 비활성(disabled)이 아니며,
## 메타 "kit_nav"가 false가 아닌 Control. 포커스된 컨트롤이 kit_wants_key(event) -> bool을 갖고 true를 돌려주면
## 그 키는 건드리지 않는다(슬라이더 행의 ←→ 등). LineEdit에서는 ←→와 글자 입력을 건드리지 않는다.

const DIRS := {KEY_UP: Vector2.UP, KEY_DOWN: Vector2.DOWN, KEY_LEFT: Vector2.LEFT, KEY_RIGHT: Vector2.RIGHT}


## 이벤트의 키(논리 키코드, 없으면 물리 키코드)
static func key_of(ev: InputEventKey) -> Key:
	return ev.keycode if ev.keycode != KEY_NONE else ev.physical_keycode


static func is_enter(ev: InputEventKey) -> bool:
	var k: Key = key_of(ev)
	return k == KEY_ENTER or k == KEY_KP_ENTER


static func is_back(ev: InputEventKey) -> bool:
	var k: Key = key_of(ev)
	return k == KEY_ESCAPE or k == KEY_BACKSPACE


## root 아래 포커스 받을 수 있는 컨트롤(트리 순서)
static func focusables(root: Control) -> Array[Control]:
	var out: Array[Control] = []
	if root != null and root.is_visible_in_tree():
		_collect(root, out)
	return out


static func _collect(n: Node, out: Array[Control]) -> void:
	for c in n.get_children():
		var ctl: Control = c as Control
		if ctl == null:
			if c is CanvasItem and not (c as CanvasItem).visible:
				continue
			_collect(c, out)
			continue
		if not ctl.visible:
			continue
		if is_navigable(ctl):
			out.append(ctl)
		_collect(ctl, out)


## Shift가 눌려 있는지(이벤트 수식키 또는 현재 키 상태).
static func shift_held(ev: InputEvent = null) -> bool:
	var k: InputEventWithModifiers = ev as InputEventWithModifiers
	if k != null and k.shift_pressed:
		return true
	return Input.is_physical_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_SHIFT)


static func is_navigable(c: Control) -> bool:
	# FOCUS_ALL만 키보드 이동 대상(FOCUS_CLICK·화면 읽기 전용 포커스는 뺀다).
	if c == null or not c.is_visible_in_tree() or c.focus_mode != Control.FOCUS_ALL:
		return false
	if c is BaseButton and (c as BaseButton).disabled:
		return false
	if c is LineEdit and not (c as LineEdit).editable:
		return false
	if c.has_meta("kit_nav") and not bool(c.get_meta("kit_nav")):
		return false
	return true


static func focus_owner(root: Control) -> Control:
	if root == null or not root.is_inside_tree():
		return null
	return root.get_viewport().gui_get_focus_owner()


static func contains(root: Control, c: Control) -> bool:
	return c != null and root != null and (c == root or root.is_ancestor_of(c))


## 공간 이동: dir 쪽에서 가장 가까운 항목으로 포커스. wrap_around이면 위/아래 끝에서 반대쪽 끝으로. 움직였으면 true.
static func move(root: Control, dir: Vector2, wrap_around: bool = false, sound: bool = true) -> bool:
	var items: Array[Control] = focusables(root)
	if items.is_empty():
		return false
	var cur: Control = focus_owner(root)
	if not items.has(cur):
		focus(items[0], sound)
		return true
	var r0: Rect2 = cur.get_global_rect()
	var c0: Vector2 = r0.get_center()
	var best: Control = null
	var best_score: float = INF
	for el in items:
		if el == cur:
			continue
		var c: Vector2 = el.get_global_rect().get_center()
		var d: Vector2 = c - c0
		var main: float = d.dot(dir)
		var cross: float = absf(d.dot(Vector2(dir.y, -dir.x)))
		if main <= 4.0:
			continue
		var score: float = main + cross * 2.2
		if score < best_score:
			best_score = score
			best = el
	if best == null and wrap_around and dir.y != 0.0:
		best = items[0] if dir.y > 0.0 else items[items.size() - 1]
		if best == cur:
			best = null
	if best != null:
		focus(best, sound)
		return true
	return false


## 포커스를 주고 스크롤 컨테이너 안이면 보이게 한다. sound면 uiMove.
static func focus(c: Control, sound: bool = false) -> void:
	if c == null:
		return
	c.grab_focus()
	ensure_visible(c)
	if sound:
		PBKit.sfx("uiMove")


static func ensure_visible(c: Control) -> void:
	var p: Node = c.get_parent()
	while p != null:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
			return
		p = p.get_parent()


## 항목 실행(Enter/Space와 같은 동작)
static func activate(c: Control) -> void:
	if c == null:
		return
	if c.has_method("kit_activate"):
		c.call("kit_activate")
	elif c is BaseButton:
		var b: BaseButton = c
		if b.disabled:
			return
		if b.toggle_mode:
			b.button_pressed = not b.button_pressed
		else:
			b.pressed.emit()


## 메뉴형 화면·모달의 키 처리(웹 navKey). 처리했으면 true(호출자가 입력을 소비).
## opts: wrap(bool, 위아래 끝에서 돌기), tab(bool, 기본 true: Tab/Shift+Tab = 다음/이전),
##       on_enter(Callable, 포커스된 항목이 없을 때 Enter), on_submit(Callable, LineEdit에서 Enter)
static func handle_key(event: InputEvent, root: Control, opts: Dictionary = {}) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or not ev.pressed:
		return false
	var k: Key = key_of(ev)
	var cur: Control = focus_owner(root)
	var inside: bool = contains(root, cur)
	var in_text: bool = inside and cur is LineEdit
	if inside and cur.has_method("kit_wants_key") and bool(cur.call("kit_wants_key", ev)):
		return false
	if DIRS.has(k):
		if in_text and (k == KEY_LEFT or k == KEY_RIGHT):
			return false
		move(root, DIRS[k], bool(opts.get("wrap", false)))
		return true
	if k == KEY_TAB and bool(opts.get("tab", true)) and not ev.ctrl_pressed and not ev.alt_pressed:
		move(root, Vector2.UP if shift_held(ev) else Vector2.DOWN, true)
		return true
	if k == KEY_ENTER or k == KEY_KP_ENTER or (k == KEY_SPACE and not in_text):
		if in_text:
			var submit: Callable = opts.get("on_submit", Callable())
			if k != KEY_SPACE and submit.is_valid():
				if not ev.echo:
					submit.call()
				return true
			return false
		if inside and is_navigable(cur):
			if not ev.echo:
				activate(cur)
			return true
		var on_enter: Callable = opts.get("on_enter", Callable())
		if on_enter.is_valid():
			if not ev.echo:
				on_enter.call()
			return true
		var items: Array[Control] = focusables(root)
		if not items.is_empty():
			focus(items[0], false)
			return true
	return false
