class_name PBCard
extends PanelContainer
## 카드 목록의 카드 한 장(웹 .song-card). 왼쪽 색 띠(hue), 선택되면 시안 테두리·그라디언트·빛 스윕.
## 내용은 content(HBoxContainer)에 직접 넣는다. PBCardList가 위치·선택을 관리한다.
##   var card := PBCard.new(200.0)                 # hue(0..360): 왼쪽 띠 색
##   card.content.add_child(아트)                  # 예: 58×58 Control
##   card.content.add_child(PBCard.text_block("곡 제목", "아티스트"))
##   list.add_card(card)
## 빠르게: PBCard.make("제목", "부제", "오른쪽 글", hue)

const HEIGHT := 77.0

var hue: float = 200.0:
	set(v):
		hue = v
		queue_redraw()
var selected: bool = false:
	set(v):
		if selected == v:
			return
		selected = v
		_sweep = 0.0
		set_process(selected)
		queue_redraw()
## 카드 내용 줄
var content: HBoxContainer
## PBCardList가 쓰는 값: 선택 이동량(애니메이션)
var shift: float = 0.0

var _sweep: float = 0.0
var _hover: bool = false


func _init(p_hue: float = 200.0) -> void:
	hue = p_hue
	custom_minimum_size.y = HEIGHT
	mouse_filter = Control.MOUSE_FILTER_PASS
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	clip_contents = true
	var sb: StyleBoxEmpty = StyleBoxEmpty.new()
	PBTheme.with_margins(sb, 16, 6, 16, 6)
	add_theme_stylebox_override("panel", sb)
	content = PBKit.hbox(16)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.alignment = BoxContainer.ALIGNMENT_BEGIN
	add_child(content)
	mouse_entered.connect(func() -> void:
		_hover = true
		queue_redraw())
	mouse_exited.connect(func() -> void:
		_hover = false
		queue_redraw())
	set_process(false)


## 제목(굵게) + 부제(흐리게) 두 줄 묶음. 넘치면 말줄임.
static func text_block(title: String, sub: String = "") -> VBoxContainer:
	var v: VBoxContainer = PBKit.vbox(3)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t: Label = PBKit.label(title, 17, PBTheme.TEXT, 700)
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.clip_text = true
	t.name = "Title"
	v.add_child(t)
	if not sub.is_empty():
		var s: Label = PBKit.label(sub, 13, Color(0.933, 0.953, 1.0, 0.72), 500)
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		s.clip_text = true
		s.name = "Sub"
		v.add_child(s)
	return v


static func make(title: String, sub: String = "", right: String = "", p_hue: float = 200.0) -> PBCard:
	var c: PBCard = PBCard.new(p_hue)
	c.content.add_child(text_block(title, sub))
	if not right.is_empty():
		var r: Label = PBKit.label(right, 15, PBTheme.TEXT_DIM, 700)
		r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		c.content.add_child(r)
	return c


func _process(delta: float) -> void:
	if not selected:
		set_process(false)
		return
	_sweep = fmod(_sweep + delta / 3.2, 1.0)
	queue_redraw()


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, size).grow(-0.5)
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect, 14.0)
	var a: float = 1.0 if (selected or _hover) else 0.94
	draw_colored_polygon(pts, Color(0.047, 0.063, 0.18, 0.62 * a))
	var tex: GradientTexture2D
	if selected:
		tex = PBDraw.linear_texture(PackedColorArray([Color(PBTheme.CYAN, 0.2), Color(PBTheme.VIOLET, 0.12), Color(1, 1, 1, 0.04)]), PackedFloat32Array([0.0, 0.6, 1.0]), 100.0)
	else:
		tex = PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0.1), Color(1, 1, 1, 0.04)]), PackedFloat32Array(), 100.0)
	PBDraw.fill_poly_tex(self, pts, rect, tex, Color(1, 1, 1, a))
	# 왼쪽 띠
	var bar_w: float = 5.0 if selected else 3.0
	var bar: Rect2 = Rect2(0, 0, bar_w + 14.0, size.y)
	var clip: Array[PackedVector2Array] = Geometry2D.intersect_polygons(pts, PBDraw.rounded_rect_points(Rect2(0, 0, bar_w, size.y), 0.0))
	for p in clip:
		if selected:
			PBDraw.fill_poly_tex(self, p, bar, PBDraw.linear_texture(PackedColorArray([PBTheme.CYAN, PBTheme.MAGENTA]), PackedFloat32Array(), 180.0))
		else:
			draw_colored_polygon(p, Color.from_hsv(hue / 360.0, 0.55, 1.0, 0.6))
	if selected:
		# 웹 cardSweep: 3.2초마다 45% 구간 동안 지나간다
		var t: float = _sweep / 0.45
		if t < 1.0:
			_draw_card_sweep(rect, t)
	var border: Color = Color(1, 1, 1, 0.26) if _hover else Color(1, 1, 1, 0.18)
	if selected:
		border = Color(PBTheme.CYAN, 0.75)
	PBDraw.outline(self, pts, border, 1.0)


func _draw_card_sweep(rect: Rect2, t: float) -> void:
	var w: float = rect.size.x * 0.3
	var x: float = rect.position.x + lerpf(-0.4, 1.3, smoothstep(0.0, 1.0, t)) * rect.size.x
	var k: float = tan(deg_to_rad(20.0)) * rect.size.y * 0.5
	var quad: PackedVector2Array = [Vector2(x + k, 0), Vector2(x + w + k, 0), Vector2(x + w - k, rect.size.y), Vector2(x - k, rect.size.y)]
	var parts: Array[PackedVector2Array] = Geometry2D.intersect_polygons(quad, PBDraw.rounded_rect_points(rect, 14.0))
	var tex: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0.22), Color(1, 1, 1, 0)]), PackedFloat32Array(), 100.0)
	for p in parts:
		PBDraw.fill_poly_tex(self, p, Rect2(x - k, 0, w + 2.0 * k, rect.size.y), tex)
