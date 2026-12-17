class_name PBCardList
extends Control
## 스크롤되는 카드 목록(웹 #song-list). 선택된 카드는 오른쪽으로 살짝 나오고 목록 가운데로 부드럽게 스크롤된다.
## 위아래 끝은 흐리게 사라진다. ↑↓/PageUp/PageDown/Home/End, 휠(한 칸 = 한 카드), 클릭 = 선택, 더블클릭·Enter = activated.
##   var list := PBCardList.new()
##   list.add_card(PBCard.make("곡 제목", "아티스트", "", 200.0))
##   list.selection_changed.connect(func(i: int) -> void: ...)
##   list.activated.connect(func(i: int) -> void: ...)
##   list.select(0)
## 화면이 포커스 없이 목록을 움직이려면 screen_input에서 list.handle_key(event)를 부른다(처리하면 true).

signal selection_changed(index: int)
signal activated(index: int)

const GAP := 10.0
const PAD_TOP := 38.0
const PAD_BOTTOM := 38.0
const PAD_RIGHT := 32.0
const SELECT_SHIFT := 22.0
const FADE := 0.06

var selected: int = -1
## 끝에서 반대쪽 끝으로 돌기
var wrap_around: bool = false
## 선택이 바뀔 때 효과음
var move_sfx: String = "uiMove"

var _cards: Array[PBCard] = []
var _scroll: float = 0.0
var _target: float = 0.0
var _wheel_acc: float = 0.0


func _init() -> void:
	clip_contents = false
	clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	set_process(false)


func _ready() -> void:
	resized.connect(func() -> void:
		_target = _target_for(selected)
		_scroll = _target
		_relayout())


func count() -> int:
	return _cards.size()


func get_card(i: int) -> PBCard:
	return _cards[i] if i >= 0 and i < _cards.size() else null


func get_cards() -> Array[PBCard]:
	return _cards.duplicate()


func add_card(card: PBCard) -> int:
	add_child(card)
	_cards.append(card)
	card.selected = _cards.size() - 1 == selected
	_relayout()
	return _cards.size() - 1


## 모든 카드를 지운다(선택 -1).
func clear() -> void:
	for c in _cards:
		remove_child(c)
		c.queue_free()
	_cards.clear()
	selected = -1
	_scroll = 0.0
	_target = 0.0
	queue_redraw()


## i번 카드를 고른다. animate=false면 스크롤을 바로 맞춘다. emit=false면 selection_changed를 내지 않는다.
func select(i: int, animate: bool = true, emit: bool = true) -> void:
	if _cards.is_empty():
		selected = -1
		return
	var ni: int = clampi(i, 0, _cards.size() - 1)
	var changed: bool = ni != selected
	selected = ni
	for k in _cards.size():
		_cards[k].selected = k == selected
	_target = _target_for(selected)
	if not animate:
		_scroll = _target
		for k in _cards.size():
			_cards[k].shift = SELECT_SHIFT if k == selected else 0.0
	_relayout()
	set_process(true)
	if changed and emit:
		selection_changed.emit(selected)


## 선택을 delta만큼 옮긴다(효과음). 움직였으면 true.
func move(delta: int) -> bool:
	if _cards.is_empty():
		return false
	var ni: int = selected + delta
	if wrap_around:
		ni = posmod(ni, _cards.size())
	ni = clampi(ni, 0, _cards.size() - 1)
	if ni == selected:
		return false
	select(ni)
	PBKit.sfx(move_sfx)
	return true


## 화면이 넘겨주는 키 처리(↑↓ PageUp/PageDown Home/End, Enter). 처리했으면 true.
func handle_key(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or not ev.pressed:
		return false
	match PBNav.key_of(ev):
		KEY_UP:
			move(-1)
			return true
		KEY_DOWN:
			move(1)
			return true
		KEY_PAGEUP:
			move(-_page())
			return true
		KEY_PAGEDOWN:
			move(_page())
			return true
		KEY_HOME:
			move(-selected)
			return true
		KEY_END:
			move(_cards.size() - 1 - selected)
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if selected >= 0 and not ev.echo:
				activated.emit(selected)
			return true
	return false


func _page() -> int:
	return maxi(1, int(size.y / (PBCard.HEIGHT + GAP)) - 1)


func kit_wants_key(ev: InputEventKey) -> bool:
	var k: Key = PBNav.key_of(ev)
	return k in [KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN, KEY_HOME, KEY_END, KEY_ENTER, KEY_KP_ENTER]


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if handle_key(event):
			accept_event()
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if not mb.pressed:
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN or mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			move(1 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			var i: int = index_at(mb.position)
			if i >= 0:
				if mb.double_click:
					select(i)
					activated.emit(i)
				elif i != selected:
					select(i)
					PBKit.sfx(move_sfx)
			accept_event()
	elif event is InputEventPanGesture:
		var pg: InputEventPanGesture = event
		_wheel_acc += pg.delta.y
		while absf(_wheel_acc) >= 1.0:
			move(1 if _wheel_acc > 0.0 else -1)
			_wheel_acc -= signf(_wheel_acc)
		accept_event()


## 목록 안 좌표의 카드 번호(-1이면 없음)
func index_at(local_pos: Vector2) -> int:
	for i in _cards.size():
		var c: PBCard = _cards[i]
		if Rect2(c.position, c.size).has_point(local_pos):
			return i
	return -1


func _content_height() -> float:
	if _cards.is_empty():
		return 0.0
	return PAD_TOP + PAD_BOTTOM + float(_cards.size()) * PBCard.HEIGHT + float(_cards.size() - 1) * GAP


func _target_for(i: int) -> float:
	if i < 0:
		return 0.0
	var max_scroll: float = maxf(0.0, _content_height() - size.y)
	var y: float = PAD_TOP + float(i) * (PBCard.HEIGHT + GAP) + PBCard.HEIGHT * 0.5 - size.y * 0.5
	return clampf(y, 0.0, max_scroll)


func _relayout() -> void:
	var w: float = maxf(80.0, size.x - PAD_RIGHT - SELECT_SHIFT)
	for i in _cards.size():
		var c: PBCard = _cards[i]
		var y: float = PAD_TOP + float(i) * (PBCard.HEIGHT + GAP) - _scroll
		c.size = Vector2(w, PBCard.HEIGHT)
		c.position = Vector2(4.0 + c.shift, round(y))
		c.visible = y + PBCard.HEIGHT > -20.0 and y < size.y + 20.0
	queue_redraw()


func _process(delta: float) -> void:
	var k: float = 1.0 - exp(-delta * 12.0)
	_scroll = lerpf(_scroll, _target, k)
	var settled: bool = absf(_scroll - _target) < 0.5
	if settled:
		_scroll = _target
	for i in _cards.size():
		var goal: float = SELECT_SHIFT if i == selected else 0.0
		var c: PBCard = _cards[i]
		c.shift = lerpf(c.shift, goal, 1.0 - exp(-delta * 16.0))
		if absf(c.shift - goal) < 0.3:
			c.shift = goal
		else:
			settled = false
	_relayout()
	if settled:
		set_process(false)


## 스크롤이 멈췄는지(테스트용)
func is_settled() -> bool:
	return not is_processing()


func _draw() -> void:
	# clip_children 마스크: 가운데는 불투명, 위아래 6%는 서서히 투명(웹 mask-image)
	var h: float = size.y
	var f: float = h * FADE
	# 마스크는 자기 사각형 안에만 그린다(밖으로 넘치면 호환 렌더러에서 가장자리에 검은 띠가 생긴다).
	# 선택 카드의 빛 번짐(11px)은 PAD_RIGHT(32) 안에 들어온다.
	var w: float = size.x
	var x0: float = 0.0
	var pts: PackedVector2Array = PackedVector2Array([
		Vector2(x0, 0), Vector2(x0 + w, 0), Vector2(x0 + w, f), Vector2(x0, f),
	])
	draw_polygon(pts, PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0), Color.WHITE, Color.WHITE]))
	draw_rect(Rect2(x0, f, w, h - 2.0 * f), Color.WHITE)
	pts = PackedVector2Array([Vector2(x0, h - f), Vector2(x0 + w, h - f), Vector2(x0 + w, h), Vector2(x0, h)])
	draw_polygon(pts, PackedColorArray([Color.WHITE, Color.WHITE, Color(1, 1, 1, 0), Color(1, 1, 1, 0)]))
