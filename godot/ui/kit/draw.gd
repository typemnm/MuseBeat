class_name PBDraw
extends RefCounted
## 키트 위젯이 _draw에서 쓰는 그리기 도우미(둥근 사각형 점, 그라디언트 채우기, 빛 스윕, 육각형).
## 그라디언트는 GradientTexture2D를 캐시해 UV로 칠한다(픽셀마다 정확하고 싸다).

static var _tex_cache: Dictionary = {}
static var _pts_cache: Dictionary = {}


## 둥근 사각형의 외곽 점(시계 방향). seg: 모서리 하나의 분할 수.
static func rounded_rect_points(rect: Rect2, radius: float, seg: int = 6) -> PackedVector2Array:
	var key: String = "%s|%.1f|%d" % [rect, radius, seg]
	if _pts_cache.has(key):
		return _pts_cache[key]
	var r: float = minf(radius, minf(rect.size.x, rect.size.y) * 0.5)
	var pts: PackedVector2Array = PackedVector2Array()
	if r <= 0.5:
		pts.append(rect.position)
		pts.append(Vector2(rect.end.x, rect.position.y))
		pts.append(rect.end)
		pts.append(Vector2(rect.position.x, rect.end.y))
	else:
		var centers: Array[Vector2] = [
			Vector2(rect.end.x - r, rect.position.y + r),
			Vector2(rect.end.x - r, rect.end.y - r),
			Vector2(rect.position.x + r, rect.end.y - r),
			Vector2(rect.position.x + r, rect.position.y + r),
		]
		var start_ang: Array[float] = [-PI * 0.5, 0.0, PI * 0.5, PI]
		for c in 4:
			for i in seg + 1:
				var a: float = start_ang[c] + (PI * 0.5) * float(i) / float(seg)
				var q: Vector2 = centers[c] + Vector2(cos(a), sin(a)) * r
				# 반지름이 변 길이의 절반이면 모서리끼리 점이 겹친다 → 겹친 점은 빼야 삼각분할이 된다.
				if pts.is_empty() or pts[pts.size() - 1].distance_squared_to(q) > 0.0004:
					pts.append(q)
		if pts.size() > 1 and pts[0].distance_squared_to(pts[pts.size() - 1]) <= 0.0004:
			pts.remove_at(pts.size() - 1)
	if _pts_cache.size() > 512:
		_pts_cache.clear()
	_pts_cache[key] = pts
	return pts


## 선형 그라디언트 텍스처(캐시). angle_deg는 CSS linear-gradient 각도(0 = 아래→위, 90 = 왼→오, 180 = 위→아래).
static func linear_texture(colors: PackedColorArray, offsets: PackedFloat32Array = PackedFloat32Array(), angle_deg: float = 90.0) -> GradientTexture2D:
	var key: String = "L|%s|%s|%.1f" % [colors, offsets, angle_deg]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var g: Gradient = _gradient(colors, offsets)
	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.gradient = g
	tex.width = 128
	tex.height = 128
	tex.fill = GradientTexture2D.FILL_LINEAR
	var a: float = deg_to_rad(angle_deg)
	var dir: Vector2 = Vector2(sin(a), -cos(a))
	tex.fill_from = Vector2(0.5, 0.5) - dir * 0.5
	tex.fill_to = Vector2(0.5, 0.5) + dir * 0.5
	_tex_cache[key] = tex
	return tex


## 원형 그라디언트 텍스처(캐시). 가운데에서 가장자리로 colors.
static func radial_texture(colors: PackedColorArray, offsets: PackedFloat32Array = PackedFloat32Array()) -> GradientTexture2D:
	var key: String = "R|%s|%s" % [colors, offsets]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.gradient = _gradient(colors, offsets)
	tex.width = 128
	tex.height = 128
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	_tex_cache[key] = tex
	return tex


static func _gradient(colors: PackedColorArray, offsets: PackedFloat32Array) -> Gradient:
	var g: Gradient = Gradient.new()
	var offs: PackedFloat32Array = offsets
	if offs.size() != colors.size():
		offs = PackedFloat32Array()
		for i in colors.size():
			offs.append(float(i) / float(maxi(1, colors.size() - 1)))
	g.offsets = offs
	g.colors = colors
	return g


## points 다각형을 tex로 칠한다(UV는 rect 기준).
static func fill_poly_tex(ci: CanvasItem, pts: PackedVector2Array, rect: Rect2, tex: Texture2D, modulate: Color = Color.WHITE) -> void:
	if pts.size() < 3 or rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var uvs: PackedVector2Array = PackedVector2Array()
	uvs.resize(pts.size())
	var cols: PackedColorArray = PackedColorArray()
	cols.resize(pts.size())
	for i in pts.size():
		uvs[i] = (pts[i] - rect.position) / rect.size
		cols[i] = modulate
	ci.draw_polygon(pts, cols, uvs, tex)


## 둥근 사각형을 그라디언트로 채우고(선택) 1px 테두리를 그린다. 테두리는 안티에일리어싱으로 가장자리를 다듬는다.
static func rounded_gradient(ci: CanvasItem, rect: Rect2, radius: float, tex: Texture2D, border: Color = Color(0, 0, 0, 0), modulate: Color = Color.WHITE) -> void:
	var pts: PackedVector2Array = rounded_rect_points(rect, radius)
	fill_poly_tex(ci, pts, rect, tex, modulate)
	if border.a > 0.0:
		outline(ci, pts, border, 1.0)


static func outline(ci: CanvasItem, pts: PackedVector2Array, color: Color, width: float = 1.0) -> void:
	if pts.size() < 2:
		return
	var closed: PackedVector2Array = pts.duplicate()
	closed.append(pts[0])
	ci.draw_polyline(closed, color, width, true)


## 둥근 사각형 안에서만 보이는 빛 스윕(웹 .btn::after). t: 0..1 진행.
static func sweep(ci: CanvasItem, rect: Rect2, radius: float, t: float, alpha: float = 1.0) -> void:
	if t <= 0.0 or t >= 1.0 or alpha <= 0.0:
		return
	var w: float = rect.size.x * 0.45
	var x: float = rect.position.x + lerpf(-0.7, 1.3, t) * rect.size.x
	var skew: float = tan(deg_to_rad(22.0)) * rect.size.y * 0.6
	var top: float = rect.position.y - rect.size.y * 0.1
	var bot: float = rect.end.y + rect.size.y * 0.1
	var quad: PackedVector2Array = [Vector2(x + skew, top), Vector2(x + w + skew, top), Vector2(x + w - skew, bot), Vector2(x - skew, bot)]
	var shape: PackedVector2Array = rounded_rect_points(rect, radius)
	var parts: Array[PackedVector2Array] = Geometry2D.intersect_polygons(quad, shape)
	var tex: GradientTexture2D = linear_texture(
		PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0.42), Color(0.3, 0.91, 1.0, 0.25), Color(1, 1, 1, 0)]),
		PackedFloat32Array([0.0, 0.4, 0.62, 1.0]), 100.0)
	var qrect: Rect2 = Rect2(Vector2(x - skew, top), Vector2(w + 2.0 * skew, bot - top))
	for p in parts:
		fill_poly_tex(ci, p, qrect, tex, Color(1, 1, 1, alpha))


## 육각형 꼭짓점(꼭짓점이 위로, 웹 clip-path polygon(50% 0, 100% 25%, 100% 75%, 50% 100%, 0 75%, 0 25%)과 같은 모양)
static func hex_points(rect: Rect2) -> PackedVector2Array:
	var p: Vector2 = rect.position
	var s: Vector2 = rect.size
	return PackedVector2Array([
		p + Vector2(s.x * 0.5, 0), p + Vector2(s.x, s.y * 0.25), p + Vector2(s.x, s.y * 0.75),
		p + Vector2(s.x * 0.5, s.y), p + Vector2(0, s.y * 0.75), p + Vector2(0, s.y * 0.25)])


## 작은 육각 표식(제목 앞 장식, 웹 .modal-head::before 등)
static func hex_mark(ci: CanvasItem, rect: Rect2, colors: PackedColorArray = PackedColorArray([PBTheme.CYAN, PBTheme.VIOLET])) -> void:
	var pts: PackedVector2Array = hex_points(rect)
	fill_poly_tex(ci, pts, rect, linear_texture(colors, PackedFloat32Array(), 135.0))
	outline(ci, pts, Color(1, 1, 1, 0.25), 1.0)


## 글자 한 줄을 rect 안에 그린다. align: -1 왼쪽, 0 가운데, 1 오른쪽. 넘치면 말줄임(…). 그린 너비를 돌려준다.
static func text(ci: CanvasItem, s: String, rect: Rect2, font: Font, size: int, color: Color, align: int = -1) -> float:
	if s.is_empty():
		return 0.0
	var w: float = font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var shown: String = s
	if w > rect.size.x + 0.5:
		shown = ellipsize(s, font, size, rect.size.x)
		w = font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var x: float = rect.position.x
	if align == 0:
		x = rect.position.x + (rect.size.x - w) * 0.5
	elif align > 0:
		x = rect.end.x - w
	var asc: float = font.get_ascent(size)
	var hgt: float = font.get_height(size)
	var y: float = rect.position.y + (rect.size.y - hgt) * 0.5 + asc
	ci.draw_string(font, Vector2(round(x), round(y)), shown, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	return w


## 폭에 맞게 끝을 …로 줄인 문자열
static func ellipsize(s: String, font: Font, size: int, max_w: float) -> String:
	if font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= max_w:
		return s
	var lo: int = 0
	var hi: int = s.length()
	while lo < hi:
		var mid: int = (lo + hi + 1) >> 1
		if font.get_string_size(s.substr(0, mid) + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= max_w:
			lo = mid
		else:
			hi = mid - 1
	return s.substr(0, lo).strip_edges(false, true) + "…"


static func text_width(s: String, font: Font, size: int) -> float:
	return font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


## 코드로 그린 작은 아이콘. kind: play, plus, gear, exit, back, check, cross, folder, music, menu, chevron_right, chevron_left, refresh
static func icon(ci: CanvasItem, kind: String, center: Vector2, sz: float, color: Color) -> void:
	var h: float = sz * 0.5
	match kind:
		"play":
			ci.draw_colored_polygon(PackedVector2Array([center + Vector2(-h * 0.7, -h), center + Vector2(h * 0.95, 0), center + Vector2(-h * 0.7, h)]), color)
		"plus":
			ci.draw_line(center + Vector2(-h, 0), center + Vector2(h, 0), color, maxf(2.0, sz * 0.16), true)
			ci.draw_line(center + Vector2(0, -h), center + Vector2(0, h), color, maxf(2.0, sz * 0.16), true)
		"gear":
			var teeth: PackedVector2Array = PackedVector2Array()
			for i in 16:
				var a: float = TAU * float(i) / 16.0
				var r: float = h if (i % 2) == 0 else h * 0.72
				teeth.append(center + Vector2(cos(a - 0.12), sin(a - 0.12)) * r)
				teeth.append(center + Vector2(cos(a + 0.12), sin(a + 0.12)) * r)
			teeth.append(teeth[0])
			ci.draw_polyline(teeth, color, maxf(1.5, sz * 0.1), true)
			ci.draw_arc(center, h * 0.32, 0, TAU, 20, color, maxf(1.5, sz * 0.1), true)
		"exit":
			var w: float = maxf(1.6, sz * 0.12)
			ci.draw_polyline(PackedVector2Array([center + Vector2(h * 0.1, -h), center + Vector2(-h, -h), center + Vector2(-h, h), center + Vector2(h * 0.1, h)]), color, w, true)
			ci.draw_line(center + Vector2(-h * 0.35, 0), center + Vector2(h, 0), color, w, true)
			ci.draw_polyline(PackedVector2Array([center + Vector2(h * 0.55, -h * 0.45), center + Vector2(h, 0), center + Vector2(h * 0.55, h * 0.45)]), color, w, true)
		"back", "chevron_left":
			ci.draw_polyline(PackedVector2Array([center + Vector2(h * 0.4, -h), center + Vector2(-h * 0.5, 0), center + Vector2(h * 0.4, h)]), color, maxf(1.8, sz * 0.14), true)
		"chevron_right":
			ci.draw_polyline(PackedVector2Array([center + Vector2(-h * 0.4, -h), center + Vector2(h * 0.5, 0), center + Vector2(-h * 0.4, h)]), color, maxf(1.8, sz * 0.14), true)
		"check":
			ci.draw_polyline(PackedVector2Array([center + Vector2(-h, 0), center + Vector2(-h * 0.25, h * 0.7), center + Vector2(h, -h * 0.7)]), color, maxf(2.0, sz * 0.15), true)
		"cross":
			ci.draw_line(center + Vector2(-h, -h) * 0.8, center + Vector2(h, h) * 0.8, color, maxf(2.0, sz * 0.14), true)
			ci.draw_line(center + Vector2(h, -h) * 0.8, center + Vector2(-h, h) * 0.8, color, maxf(2.0, sz * 0.14), true)
		"folder":
			var w2: float = maxf(1.5, sz * 0.1)
			ci.draw_polyline(PackedVector2Array([center + Vector2(-h, -h * 0.7), center + Vector2(-h * 0.25, -h * 0.7), center + Vector2(0, -h * 0.4),
				center + Vector2(h, -h * 0.4), center + Vector2(h, h * 0.75), center + Vector2(-h, h * 0.75), center + Vector2(-h, -h * 0.7)]), color, w2, true)
		"music":
			var w3: float = maxf(1.6, sz * 0.12)
			ci.draw_circle(center + Vector2(-h * 0.45, h * 0.6), h * 0.32, color)
			ci.draw_line(center + Vector2(-h * 0.17, h * 0.6), center + Vector2(-h * 0.17, -h), color, w3, true)
			ci.draw_line(center + Vector2(-h * 0.17, -h), center + Vector2(h * 0.75, -h * 0.65), color, w3, true)
		"menu":
			for k in 3:
				var y: float = -h * 0.7 + float(k) * h * 0.7
				ci.draw_line(center + Vector2(-h, y), center + Vector2(h, y), color, maxf(2.0, sz * 0.13), true)
		"refresh":
			var w4: float = maxf(1.6, sz * 0.12)
			ci.draw_arc(center, h * 0.85, -PI * 0.15, PI * 1.45, 24, color, w4, true)
			var tip: Vector2 = center + Vector2(cos(-PI * 0.15), sin(-PI * 0.15)) * h * 0.85
			ci.draw_colored_polygon(PackedVector2Array([tip + Vector2(-h * 0.45, -h * 0.05), tip + Vector2(h * 0.25, -h * 0.35), tip + Vector2(h * 0.15, h * 0.4)]), color)
		_:
			pass
