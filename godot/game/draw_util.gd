class_name PBGameDraw
extends RefCounted
## 게임 렌더러가 쓰는 그리기 도우미(정적 함수). 웹 Canvas 2D의 그라디언트를 꼭짓점 색 삼각형 메시로 그린다.
## 전부 RenderingServer.canvas_item_add_triangle_array 한 번으로 그려서 _draw의 다른 그리기 명령과 순서가 섞이지 않는다.

const FONT_NAMES: PackedStringArray = ["Pretendard", "Noto Sans KR", "Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR", "sans-serif"]

const C_CYAN: Color = Color8(77, 232, 255)
const C_MAGENTA: Color = Color8(255, 95, 168)
const C_LEMON: Color = Color8(255, 228, 92)
const C_VIOLET: Color = Color8(138, 125, 255)
const C_MINT: Color = Color8(125, 255, 184)
const C_GRAY: Color = Color8(141, 147, 173)
const C_WHITE: Color = Color(1, 1, 1)
const C_TEXT: Color = Color8(238, 243, 255)
const C_BG0: Color = Color8(11, 16, 38)
const C_BG1: Color = Color8(26, 20, 70)

## 색 이름(웹 RGB 표의 키) → 번호. 스프라이트 아틀라스의 칸 순서와 같다.
const COL_NAMES: PackedStringArray = ["cyan", "magenta", "lemon", "violet", "mint", "gray", "white"]
const COL_CYAN: int = 0
const COL_MAGENTA: int = 1
const COL_LEMON: int = 2
const COL_VIOLET: int = 3
const COL_MINT: int = 4
const COL_GRAY: int = 5
const COL_WHITE: int = 6
const COLS: Array[Color] = [C_CYAN, C_MAGENTA, C_LEMON, C_VIOLET, C_MINT, C_GRAY, C_WHITE]

static var _fonts: Dictionary = {}


static func rgba(col: int, a: float) -> Color:
	var c: Color = COLS[col]
	return Color(c.r, c.g, c.b, a)


static func with_a(c: Color, a: float) -> Color:
	return Color(c.r, c.g, c.b, a)


## 미리 곱한 알파 색(premultiplied 블렌드 층용)
static func pm(c: Color) -> Color:
	return Color(c.r * c.a, c.g * c.a, c.b * c.a, c.a)


static func ease_out(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return 1.0 - (1.0 - x) * (1.0 - x) * (1.0 - x)


## 웹 FONT와 같은 이름 순서의 SystemFont(굵기별로 하나씩 공유)
static func font(weight: int) -> SystemFont:
	if _fonts.has(weight):
		return _fonts[weight]
	var f: SystemFont = SystemFont.new()
	f.font_names = FONT_NAMES
	f.font_weight = weight
	f.allow_system_fallback = true
	_fonts[weight] = f
	return f


## 그라디언트 정지점 stops(0..1, 오름차순)·colors에서 u 위치의 색
static func grad_at(stops: PackedFloat32Array, colors: PackedColorArray, u: float) -> Color:
	var n: int = stops.size()
	if u <= stops[0]:
		return colors[0]
	for i in range(1, n):
		if u <= stops[i]:
			var span: float = stops[i] - stops[i - 1]
			var k: float = (u - stops[i - 1]) / span if span > 0.0 else 1.0
			return colors[i - 1].lerp(colors[i], k)
	return colors[n - 1]


## 두 줄(left[i], right[i])을 이어 띠 모양으로 채운다. 꼭짓점 색은 lc[i], rc[i].
static func strip(rid: RID, left: PackedVector2Array, right: PackedVector2Array, lc: PackedColorArray, rc: PackedColorArray) -> void:
	var n: int = left.size()
	if n < 2:
		return
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(n * 2)
	var cols: PackedColorArray = PackedColorArray()
	cols.resize(n * 2)
	var idx: PackedInt32Array = PackedInt32Array()
	idx.resize((n - 1) * 6)
	for i in n:
		pts[i * 2] = left[i]
		pts[i * 2 + 1] = right[i]
		cols[i * 2] = lc[i]
		cols[i * 2 + 1] = rc[i]
	for i in n - 1:
		var a: int = i * 2
		var o: int = i * 6
		idx[o] = a
		idx[o + 1] = a + 1
		idx[o + 2] = a + 2
		idx[o + 3] = a + 1
		idx[o + 4] = a + 3
		idx[o + 5] = a + 2
	RenderingServer.canvas_item_add_triangle_array(rid, idx, pts, cols)


## 격자(xs × ys) 꼭짓점 색 메시. colors는 행 우선(ys 행마다 xs 개).
static func grid(rid: RID, xs: PackedFloat32Array, ys: PackedFloat32Array, colors: PackedColorArray) -> void:
	var nx: int = xs.size()
	var ny: int = ys.size()
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(nx * ny)
	for j in ny:
		for i in nx:
			pts[j * nx + i] = Vector2(xs[i], ys[j])
	var idx: PackedInt32Array = PackedInt32Array()
	idx.resize((nx - 1) * (ny - 1) * 6)
	var o: int = 0
	for j in ny - 1:
		for i in nx - 1:
			var a: int = j * nx + i
			idx[o] = a
			idx[o + 1] = a + 1
			idx[o + 2] = a + nx
			idx[o + 3] = a + 1
			idx[o + 4] = a + nx + 1
			idx[o + 5] = a + nx
			o += 6
	RenderingServer.canvas_item_add_triangle_array(rid, idx, pts, colors)


## 방사형 그라디언트(동심원 고리 메시). radii는 반지름(오름차순, 첫 값 0이면 가운데 점부터), scale로 타원.
static func radial(rid: RID, center: Vector2, scale: Vector2, radii: PackedFloat32Array, colors: PackedColorArray, segs: int = 40) -> void:
	var m: int = radii.size()
	if m < 2:
		return
	var pts: PackedVector2Array = PackedVector2Array()
	var cols: PackedColorArray = PackedColorArray()
	var idx: PackedInt32Array = PackedInt32Array()
	var ring0: int = 0
	var first: int = 0
	if radii[0] <= 0.0:
		pts.append(center)
		cols.append(colors[0])
		ring0 = 1
		first = 1
	var dirs: PackedVector2Array = PackedVector2Array()
	dirs.resize(segs)
	for s in segs:
		var a: float = TAU * float(s) / float(segs)
		dirs[s] = Vector2(cos(a) * scale.x, sin(a) * scale.y)
	for r in range(first, m):
		for s in segs:
			pts.append(center + dirs[s] * radii[r])
			cols.append(colors[r])
	if first == 1:
		for s in segs:
			idx.append(0)
			idx.append(1 + s)
			idx.append(1 + (s + 1) % segs)
	for r in range(0, m - first - 1):
		var b0: int = ring0 + r * segs
		var b1: int = b0 + segs
		for s in segs:
			var s1: int = (s + 1) % segs
			idx.append(b0 + s)
			idx.append(b0 + s1)
			idx.append(b1 + s)
			idx.append(b0 + s1)
			idx.append(b1 + s1)
			idx.append(b1 + s)
	RenderingServer.canvas_item_add_triangle_array(rid, idx, pts, cols)


## 고리(링) 이펙트의 반지름 방향 색 정의(웹 ringSprite: 0.72r 위치의 빛나는 선 + 흰 심). r=1 기준.
static func ring_profile(col: Color, out_radii: PackedFloat32Array, out_colors: PackedColorArray) -> void:
	out_radii.clear()
	out_colors.clear()
	var rs: PackedFloat32Array = [0.50, 0.62, 0.685, 0.708, 0.732, 0.755, 0.82, 0.96]
	var cs: Array[Color] = [with_a(col, 0.0), with_a(col, 0.22), with_a(col, 0.9), Color(1, 1, 1, 0.95),
		Color(1, 1, 1, 0.95), with_a(col, 0.9), with_a(col, 0.22), with_a(col, 0.0)]
	for i in rs.size():
		out_radii.append(rs[i])
		out_colors.append(cs[i])


## 가로로 긴 둥근 끝 막대(스타디움, 끝 반지름 = 높이/2)의 윤곽 점(시계 방향)
static func stadium_points(rect: Rect2, seg: int = 10) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	var r: float = minf(rect.size.y, rect.size.x) * 0.5
	var cy: float = rect.position.y + rect.size.y * 0.5
	var cl: Vector2 = Vector2(rect.position.x + r, cy)
	var cr: Vector2 = Vector2(rect.end.x - r, cy)
	for i in seg + 1:
		var a: float = -PI * 0.5 + PI * float(i) / float(seg)
		pts.append(cr + Vector2(cos(a), sin(a)) * r)
	for i in seg + 1:
		var a: float = PI * 0.5 + PI * float(i) / float(seg)
		pts.append(cl + Vector2(cos(a), sin(a)) * r)
	return pts


## 둥근 사각형 윤곽 점(모서리 반지름 r)
static func round_rect_points(rect: Rect2, r: float, seg: int = 5) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	r = minf(r, minf(rect.size.x, rect.size.y) * 0.5)
	var cs: Array[Vector2] = [
		Vector2(rect.end.x - r, rect.position.y + r), Vector2(rect.end.x - r, rect.end.y - r),
		Vector2(rect.position.x + r, rect.end.y - r), Vector2(rect.position.x + r, rect.position.y + r)]
	for c in 4:
		var a0: float = -PI * 0.5 + PI * 0.5 * float(c)
		for i in seg + 1:
			var a: float = a0 + PI * 0.5 * float(i) / float(seg)
			pts.append(cs[c] + Vector2(cos(a), sin(a)) * r)
	return pts


## 세로 그라디언트로 채운 스타디움(가로로 긴 둥근 막대). stops는 0(위)..1(아래).
static func stadium_vgrad(rid: RID, rect: Rect2, stops: PackedFloat32Array, colors: PackedColorArray, rows: int = 14) -> void:
	var r: float = rect.size.y * 0.5
	var cy: float = rect.position.y + r
	var left: PackedVector2Array = PackedVector2Array()
	var right: PackedVector2Array = PackedVector2Array()
	var lc: PackedColorArray = PackedColorArray()
	for i in rows + 1:
		var u: float = float(i) / float(rows)
		# 둥근 끝 가장자리에서 더 촘촘하게
		u = 0.5 - 0.5 * cos(u * PI)
		var y: float = rect.position.y + rect.size.y * u
		var dy: float = y - cy
		var dx: float = sqrt(maxf(0.0, r * r - dy * dy))
		left.append(Vector2(rect.position.x + r - dx, y))
		right.append(Vector2(rect.end.x - r + dx, y))
		lc.append(grad_at(stops, colors, u))
	strip(rid, left, right, lc, lc)
