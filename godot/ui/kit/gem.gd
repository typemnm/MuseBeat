class_name PBGem
extends Control
## 육각 보석 그림(게임의 오리지널 로고 모티프, 웹 .logo-gem / .gem-icon / .spinner). 크기는 Control 크기에 맞춘다.
## style:
##   "logo"    면이 나뉜 육각 보석 + 박자 고리 3개가 퍼지고 보석이 박자마다 살짝 뛰며 반짝임이 지나간다(타이틀)
##   "icon"    여섯 색 조각 육각형 + 가운데 흰 점, 위아래로 천천히 떠 있음(빈 라이브러리·끌어다 놓기 안내)
##   "spinner" "icon" 모양이 돈다(불러오는 중)
##   var g := PBGem.new("icon"); g.custom_minimum_size = Vector2(80, 90)
## animate = false면 멈춘 그림.

var style: String = "logo"
var animate: bool = true:
	set(v):
		animate = v
		set_process(v)
		queue_redraw()

var _t: float = 0.0

## 로고 면(SVG 200×200 좌표): [점 3개, 색, 불투명도, 별빛 그라디언트인지]
const _O := [Vector2(100, 32), Vector2(158.89, 66), Vector2(158.89, 134), Vector2(100, 168), Vector2(41.11, 134), Vector2(41.11, 66)]
const _I := [Vector2(100, 66), Vector2(129.44, 83), Vector2(129.44, 117), Vector2(100, 134), Vector2(70.56, 117), Vector2(70.56, 83)]


func _init(p_style: String = "logo") -> void:
	style = p_style
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_t += delta
	queue_redraw()


func _draw() -> void:
	match style:
		"icon", "spinner":
			_draw_icon()
		_:
			_draw_logo()


func _draw_icon() -> void:
	var s: Vector2 = size
	var c: Vector2 = s * 0.5
	var rot: float = 0.0
	var dy: float = 0.0
	if animate:
		if style == "spinner":
			rot = fmod(_t / 1.4, 1.0) * TAU
		else:
			var k: float = sin(_t * TAU / 4.0)
			dy = -4.0 * (0.5 - 0.5 * cos(_t * TAU / 4.0))
			rot = deg_to_rad(3.0 * k)
	var hw: float = s.x * 0.5
	var hh: float = s.y * 0.5
	draw_set_transform(c + Vector2(0, dy), rot, Vector2.ONE)
	# 바깥 빛
	draw_texture_rect(PBDraw.radial_texture(PackedColorArray([Color(PBTheme.CYAN, 0.45), Color(PBTheme.CYAN, 0.0)])), Rect2(-hw * 1.6, -hh * 1.6, hw * 3.2, hh * 3.2), false)
	var pts: PackedVector2Array = PBDraw.hex_points(Rect2(-hw, -hh, hw * 2.0, hh * 2.0))
	var cols: Array[Color] = [Color("#8fefff"), Color("#8a7dff"), Color("#ff8cc2"), Color("#ffe45c"), Color("#7dffb8"), Color("#4de8ff")]
	if style == "spinner":
		cols = [PBTheme.CYAN, PBTheme.VIOLET, PBTheme.MAGENTA, PBTheme.LEMON, PBTheme.MINT, Color.WHITE]
	for i in 6:
		draw_colored_polygon(PackedVector2Array([Vector2.ZERO, pts[i], pts[(i + 1) % 6]]), cols[i])
	if style == "icon":
		draw_circle(Vector2.ZERO, minf(hw, hh) * 0.36, Color(1, 1, 1, 0.85), true, -1.0, true)
	PBDraw.outline(self, pts, Color(1, 1, 1, 0.35), 1.0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_logo() -> void:
	var sc: float = minf(size.x, size.y) / 200.0
	var c: Vector2 = size * 0.5
	var period: float = 2.4
	# 바깥 보랏빛(drop-shadow)
	var glow_r: float = 105.0 * sc
	draw_texture_rect(PBDraw.radial_texture(PackedColorArray([Color(PBTheme.VIOLET, 0.42), Color(PBTheme.VIOLET, 0.12), Color(PBTheme.VIOLET, 0.0)]), PackedFloat32Array([0.0, 0.55, 1.0])),
		Rect2(c - Vector2(glow_r, glow_r), Vector2(glow_r, glow_r) * 2.0), false)
	# 박자 고리(웹 beatRing: 2.4초 동안 0.82→1.38배, 불투명 0.9→0, 0.8초 간격)
	var ring_cols: Array[Color] = [PBTheme.CYAN, PBTheme.MAGENTA, PBTheme.VIOLET]
	for i in 3:
		var t: float = fmod(_t - float(i) * 0.8 + period * 4.0, period) / period if animate else 0.35
		var e: float = PBTheme._bezier(t, 0.2, 0.6, 0.3, 1.0)
		var rs: float = lerpf(0.82, 1.38, e)
		var a: float = lerpf(0.9, 0.0, e)
		draw_arc(c, 80.0 * rs * sc, 0.0, TAU, 96, Color(ring_cols[i], a), 1.5 * sc, true)
	# 점선 고리
	var dash_n: int = 69
	for i in dash_n:
		var a0: float = TAU * float(i) / float(dash_n)
		draw_arc(c, 88.0 * sc, a0, a0 + TAU / float(dash_n) * 0.25, 3, Color(PBTheme.TEXT, 0.18), 1.5 * sc, true)
	# 보석 박동(웹 gemPulse: 8% 지점에서 1.04배)
	var pulse: float = 1.0
	if animate:
		var pt: float = fmod(_t, period) / period
		if pt < 0.08:
			pulse = lerpf(1.0, 1.04, smoothstep(0.0, 1.0, pt / 0.08))
		elif pt < 0.3:
			pulse = lerpf(1.04, 1.0, smoothstep(0.0, 1.0, (pt - 0.08) / 0.22))
	var k: float = sc * pulse
	var o: Array[Vector2] = []
	var inn: Array[Vector2] = []
	for p: Vector2 in _O:
		o.append(c + (p - Vector2(100, 100)) * k)
	for p: Vector2 in _I:
		inn.append(c + (p - Vector2(100, 100)) * k)
	var star: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([Color.WHITE, Color("#c9c2ff")]), PackedFloat32Array(), 135.0)
	var facet_cols: Array[Color] = [PBTheme.CYAN, PBTheme.VIOLET, PBTheme.MAGENTA, PBTheme.LEMON, PBTheme.MINT, PBTheme.CYAN]
	var facet_a: Array[float] = [0.78, 0.62, 0.48, 0.40, 0.52, 0.70]
	var star_a: Array[float] = [0.43, 0.34, 0.26, 0.22, 0.29, 0.39]
	var box: Rect2 = Rect2(o[5].x, o[0].y, o[1].x - o[5].x, o[3].y - o[0].y)
	var stroke: Color = Color(1, 1, 1, 0.7)
	for i in 6:
		var a_out: Vector2 = o[i]
		var b_out: Vector2 = o[(i + 1) % 6]
		var a_in: Vector2 = inn[i]
		var b_in: Vector2 = inn[(i + 1) % 6]
		# 바깥 변의 면(색)과 안쪽 면(별빛)
		var f1: PackedVector2Array = PackedVector2Array([a_out, b_out, b_in])
		var f2: PackedVector2Array = PackedVector2Array([a_out, b_in, a_in])
		draw_colored_polygon(f1, Color(facet_cols[i], facet_a[i]))
		PBDraw.fill_poly_tex(self, f2, box, star, Color(1, 1, 1, star_a[i]))
		PBDraw.outline(self, f1, stroke, 1.2 * sc)
		PBDraw.outline(self, f2, stroke, 1.2 * sc)
	# 가운데 면(table)
	var table: PackedVector2Array = PackedVector2Array(inn)
	var tbox: Rect2 = Rect2(inn[4].x - 20.0 * k, inn[0].y - 18.0 * k, (inn[1].x - inn[5].x) + 40.0 * k, (inn[3].y - inn[0].y) + 36.0 * k)
	PBDraw.fill_poly_tex(self, table, tbox, PBDraw.radial_texture(
		PackedColorArray([Color(1, 1, 1, 0.95), Color(0.749, 0.965, 1.0, 0.55), Color(0.54, 0.49, 1.0, 0.35)]), PackedFloat32Array([0.0, 0.55, 1.0])))
	PBDraw.outline(self, table, stroke, 1.2 * sc)
	PBDraw.outline(self, PackedVector2Array(o), Color(1, 1, 1, 0.95), 2.4 * sc)
	# 반짝임(웹 glint: 3.6초 중 72% 지점에서 나타남)
	if animate:
		var gt: float = fmod(_t, 3.6) / 3.6
		var ga: float = 0.0
		var gs: float = 0.4
		var gr: float = 0.0
		if gt > 0.6 and gt < 1.0:
			var u: float = (gt - 0.6) / 0.4
			var peak: float = 0.3
			if u < peak:
				ga = u / peak
				gs = lerpf(0.4, 1.0, u / peak)
				gr = PI * 0.25 * (u / peak)
			else:
				ga = 1.0 - (u - peak) / (1.0 - peak)
				gs = lerpf(1.0, 0.4, (u - peak) / (1.0 - peak))
				gr = PI * 0.25
		if ga > 0.01:
			_draw_glint(c + (Vector2(66, 64) - Vector2(100, 100)) * sc, 12.0 * sc * gs, gr, ga)


func _draw_glint(p: Vector2, r: float, rot: float, a: float) -> void:
	var pts: PackedVector2Array = PackedVector2Array()
	for i in 8:
		var ang: float = rot + PI * 0.25 * float(i) - PI * 0.5
		var rr: float = r if i % 2 == 0 else r * 0.25
		pts.append(p + Vector2(cos(ang), sin(ang)) * rr)
	draw_colored_polygon(pts, Color(1, 1, 1, a))
