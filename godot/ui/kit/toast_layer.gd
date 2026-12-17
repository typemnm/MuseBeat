class_name PBToastLayer
extends Control
## 토스트 층(웹 #toast-root). 화면 아래 가운데에 알약 모양 알림을 쌓는다. 마우스는 통과.
## 한 번에 최대 MAX_VISIBLE개를 보여 주고, 넘치면 차례를 기다린다(기다리는 것이 있으면 가장 오래된 것을 빨리 내린다).
## 보통은 PBKit.toast(msg, kind, ms)로 부른다. kind: ""(정보) | "ok" | "err"("error"도 됨).

const MAX_VISIBLE := 3
const BOTTOM := 58.0
const GAP := 8.0
const QUEUE_HURRY_SEC := 0.6

var _queue: Array = []          # [msg, kind, ms]
var _items: Array[_Toast] = []


class _Toast extends Control:
	var msg: String
	var kind: String
	var life: float
	var age: float = 0.0
	var leaving: float = -1.0       # 나가는 애니메이션 진행(초), -1이면 아직
	var appear: float = 0.0
	var target_y: float = 0.0
	var y: float = 0.0
	var _w: float = 0.0
	var _h: float = 0.0

	func _init(p_msg: String, p_kind: String, p_ms: int) -> void:
		msg = p_msg
		kind = "err" if p_kind == "error" else p_kind
		life = maxf(0.3, float(p_ms) / 1000.0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func font() -> Font:
		return PBTheme.font(600)

	func measure(max_w: float) -> Vector2:
		var tw: float = minf(PBDraw.text_width(msg, font(), 15), max_w - 45.0)
		_w = tw + 45.0
		_h = font().get_height(15) + 23.0
		return Vector2(_w, _h)

	func _draw() -> void:
		var e_in: float = PBTheme.ease_back(clampf(appear / 0.26, 0.0, 1.0))
		var a: float = clampf(appear / 0.26, 0.0, 1.0)
		var dy: float = lerpf(14.0, 0.0, e_in)
		var sc: float = lerpf(0.95, 1.0, e_in)
		if leaving >= 0.0:
			var t: float = clampf(leaving / 0.22, 0.0, 1.0)
			a *= 1.0 - t
			dy += 8.0 * t
		var c: Vector2 = size * 0.5
		draw_set_transform(c + Vector2(0, dy) - c * sc, 0.0, Vector2(sc, sc))
		var rect: Rect2 = Rect2(Vector2.ZERO, size)
		var sh: StyleBoxFlat = PBTheme.box(Color(0, 0, 0, 0), int(size.y * 0.5))
		sh.draw_center = false
		sh.shadow_color = Color(0, 0, 0, 0.4 * a)
		sh.shadow_size = 16
		sh.shadow_offset = Vector2(0, 8)
		draw_style_box(sh, rect)
		var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect, size.y * 0.5, 8)
		draw_colored_polygon(pts, Color(0.07, 0.086, 0.235, 0.92 * a))
		var bc: Color = PBTheme.LINE_STRONG
		if kind == "err":
			bc = Color(PBTheme.MAGENTA, 0.7)
		elif kind == "ok":
			bc = Color(PBTheme.MINT, 0.6)
		PBDraw.outline(self, pts, Color(bc, bc.a * a), 1.0)
		PBDraw.text(self, msg, Rect2(22.0, 0, size.x - 44.0, size.y), font(), 15, Color(PBTheme.TEXT, a), 0)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


func show_toast(msg: String, kind: String = "", ms: int = 2600) -> void:
	_queue.append([msg, kind, ms])
	_pump()


## 보이는 토스트의 글(위→아래 순서, 나가는 중 제외)
func visible_messages() -> Array[String]:
	var out: Array[String] = []
	for t in _items:
		if t.leaving < 0.0:
			out.append(t.msg)
	return out


func queued_count() -> int:
	return _queue.size()


func clear() -> void:
	_queue.clear()
	for t in _items:
		t.queue_free()
	_items.clear()


func _active_count() -> int:
	var n: int = 0
	for t in _items:
		if t.leaving < 0.0:
			n += 1
	return n


func _pump() -> void:
	while not _queue.is_empty() and _active_count() < MAX_VISIBLE:
		var q: Array = _queue.pop_front()
		var t: _Toast = _Toast.new(str(q[0]), str(q[1]), int(q[2]))
		add_child(t)
		_items.append(t)
	if not _queue.is_empty():
		# 기다리는 것이 있으면 가장 오래된 토스트를 곧 내린다
		for t in _items:
			if t.leaving < 0.0:
				t.age = maxf(t.age, t.life - QUEUE_HURRY_SEC)
				break
	_layout(true)
	set_process(true)


func _layout(snap_new: bool) -> void:
	var vp: Vector2 = size
	var max_w: float = vp.x * 0.8
	var y: float = vp.y - BOTTOM
	for i in range(_items.size() - 1, -1, -1):
		var t: _Toast = _items[i]
		var s: Vector2 = t.measure(max_w)
		t.size = s
		y -= s.y
		t.target_y = y
		if snap_new and t.appear == 0.0:
			t.y = y
		t.position = Vector2(round((vp.x - s.x) * 0.5), round(t.y))
		y -= GAP


func _process(delta: float) -> void:
	var changed: bool = false
	for t in _items.duplicate():
		t.appear += delta
		if t.leaving >= 0.0:
			t.leaving += delta
			if t.leaving >= 0.22:
				_items.erase(t)
				t.queue_free()
				changed = true
				continue
		else:
			t.age += delta
			if t.age >= t.life:
				t.leaving = 0.0
				changed = true
		t.y = lerpf(t.y, t.target_y, minf(1.0, delta * 14.0))
		t.queue_redraw()
	if changed:
		_pump()
	_layout(false)
	if _items.is_empty() and _queue.is_empty():
		set_process(false)
