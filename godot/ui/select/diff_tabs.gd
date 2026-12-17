extends Control
## 난이도 탭 4개(웹 .diff-tabs): 기울어진 탭에 난이도 이름(난이도 색)과 "Lv 12". 고른 탭은 4px 떠오르고
## 난이도 색 그라디언트·빛을 받는다. 채보가 없는 난이도는 흐리게(.35). 클릭하면 tab_clicked(diff).
##   const DiffTabs := preload("res://ui/select/diff_tabs.gd")
##   tabs.set_state("normal", {"easy": 3, "normal": 7, "hard": null, "expert": 14})

signal tab_clicked(diff: String)

const GAP := 11.0
const PAD_X := 5.0
const LIFT := 4.0
const TOP_ROOM := 6.0
const TAB_H := 64.0
const SKEW := 0.2126   # tan(12°)

var active: String = "normal"
var levels: Dictionary = {}

var _lift: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _hover: int = -1


func _init() -> void:
	custom_minimum_size = Vector2(320, TAB_H + TOP_ROOM + 12.0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_exited.connect(func() -> void:
		_hover = -1
		queue_redraw())
	set_process(false)


func set_state(p_active: String, p_levels: Dictionary, animate: bool = true) -> void:
	active = p_active
	levels = p_levels
	if not animate:
		for i in 4:
			_lift[i] = LIFT if PBUtil.DIFFS[i] == active else 0.0
	set_process(true)
	queue_redraw()


func tab_rect(i: int) -> Rect2:
	var w: float = (size.x - PAD_X * 2.0 - GAP * 3.0) / 4.0
	return Rect2(PAD_X + float(i) * (w + GAP), TOP_ROOM, w, TAB_H)


func index_at(p: Vector2) -> int:
	for i in 4:
		var r: Rect2 = tab_rect(i)
		# 기울기를 되돌려 사각형 안인지 본다
		var cy: float = r.get_center().y - _lift[i]
		var q: Vector2 = Vector2(p.x + SKEW * (p.y - cy), p.y + _lift[i])
		if r.grow(GAP * 0.5).has_point(q):
			return i
	return -1


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h: int = index_at((event as InputEventMouseMotion).position)
		if h != _hover:
			_hover = h
			queue_redraw()
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			var i: int = index_at(mb.position)
			if i >= 0:
				tab_clicked.emit(PBUtil.DIFFS[i])
			accept_event()


func _process(delta: float) -> void:
	var done: bool = true
	for i in 4:
		var goal: float = LIFT if PBUtil.DIFFS[i] == active else 0.0
		_lift[i] = lerpf(_lift[i], goal, 1.0 - exp(-delta * 18.0))
		if absf(_lift[i] - goal) < 0.05:
			_lift[i] = goal
		else:
			done = false
	queue_redraw()
	if done:
		set_process(false)


func _skew(pts: PackedVector2Array, cy: float) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	out.resize(pts.size())
	for k in pts.size():
		var p: Vector2 = pts[k]
		out[k] = Vector2(p.x - SKEW * (p.y - cy), p.y)
	return out


func _draw() -> void:
	var name_font: Font = PBTheme.font_var(800, 1.6)
	var lv_font: Font = PBTheme.font(900)
	var lv_small: Font = PBTheme.font_var(600, 0.8)
	for i in 4:
		var d: String = PBUtil.DIFFS[i]
		var dc: Color = PBTheme.DIFF_COLORS[d]
		var lv: Variant = levels.get(d, null)
		var is_active: bool = d == active
		var alpha: float = 0.35 if lv == null else 1.0
		var r: Rect2 = tab_rect(i)
		r.position.y -= _lift[i]
		var cy: float = r.get_center().y
		var t: float = _lift[i] / LIFT
		var shape: PackedVector2Array = _skew(PBDraw.rounded_rect_points(r, 8.0), cy)
		# 빛(0 8px 26px dc 35%)
		if t > 0.01:
			for g in 5:
				var grow: float = 4.0 + float(g) * 4.5
				var gr: Rect2 = r.grow(grow)
				gr.position.y += 8.0
				var gp: PackedVector2Array = _skew(PBDraw.rounded_rect_points(gr, 8.0 + grow), cy + 8.0)
				draw_colored_polygon(gp, Color(dc, 0.055 * t * alpha))
		# 바탕
		draw_colored_polygon(shape, Color(dc, 0.07 * alpha))
		draw_colored_polygon(shape, Color(1, 1, 1, 0.02 * alpha))
		if t > 0.01:
			var tex: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([Color(dc, 0.42), Color(dc, 0.12)]), PackedFloat32Array(), 180.0)
			PBDraw.fill_poly_tex(self, shape, Rect2(r.position.x - SKEW * r.size.y, r.position.y, r.size.x + SKEW * r.size.y * 2.0, r.size.y), tex, Color(1, 1, 1, t * alpha))
			# inset 0 1px 0 흰 .5
			var hl: PackedVector2Array = _skew(PackedVector2Array([Vector2(r.position.x + 8.0, r.position.y + 1.5), Vector2(r.end.x - 8.0, r.position.y + 1.5)]), cy)
			draw_line(hl[0], hl[1], Color(1, 1, 1, 0.5 * t * alpha), 1.0, true)
		var border: Color = Color(dc, 0.45)
		if is_active or _hover == i:
			border = dc
		PBDraw.outline(self, shape, Color(border, border.a * alpha), 1.0)
		# 글자(기울이지 않음 — 웹은 안쪽 div를 되돌려 똑바로 세운다)
		var name_col: Color = Color.WHITE.lerp(dc, 1.0 - t) if is_active else dc
		PBDraw.text(self, str(PBUtil.DIFF_LABEL[d]), Rect2(r.position.x, r.position.y + 9.0, r.size.x, 14.0), name_font, 11, Color(name_col, alpha), 0)
		var lv_text: String = "-" if lv == null else str(lv)
		var w_small: float = PBDraw.text_width("Lv", lv_small, 10)
		var w_num: float = PBDraw.text_width(lv_text, lv_font, 27)
		var gap: float = 3.0
		var x0: float = r.get_center().x - (w_small + gap + w_num) * 0.5
		var base_y: float = r.position.y + 24.0
		var lv_h: float = lv_font.get_height(27)
		var asc: float = lv_font.get_ascent(27)
		var baseline: float = base_y + asc + (32.0 - lv_h) * 0.5
		draw_string(lv_small, Vector2(round(x0), round(baseline)), "Lv", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(PBTheme.TEXT_FAINT, PBTheme.TEXT_FAINT.a * alpha))
		draw_string(lv_font, Vector2(round(x0 + w_small + gap), round(baseline)), lv_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 27, Color(PBTheme.TEXT, alpha))
