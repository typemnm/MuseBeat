extends Control
## 곡마다 정해지는 표지 그림(웹 ui.js drawJacket의 포팅). 곡의 제목·아티스트·id로 시드를 정해 항상 같은 그림이 나온다.
## 정면에서 본 면 깎인 보석 + 뒤의 반투명 조각들 + 동심원 박자 고리 + 별. 둥근 모서리 안으로 잘라 그린다.
##   const Jacket := preload("res://ui/select/jacket.gd")
##   var j: Jacket = Jacket.new(); j.custom_minimum_size = Vector2(152, 152); j.radius = 14.0; j.set_song(meta)
## 다시 그리기는 곡이 바뀌거나 크기가 바뀔 때만 한다(그림은 캔버스 명령으로 남는다).

const M32 := 0xFFFFFFFF

## 둥근 모서리 반지름(px)
var radius: float = 10.0:
	set(v):
		radius = v
		queue_redraw()
## 바깥 그림자 + 1px 흰 테두리(웹 .jacket box-shadow)
var framed: bool = true:
	set(v):
		framed = v
		queue_redraw()

var _title: String = ""
var _artist: String = ""
var _id: String = ""
var _keep: Array = []   # 그리기 명령이 쓰는 텍스처를 살려 둔다


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## meta: {title, artist, id}
func set_song(meta: Dictionary) -> void:
	var t: String = str(meta.get("title", ""))
	var a: String = str(meta.get("artist", ""))
	var i: String = str(meta.get("id", ""))
	if t == _title and a == _artist and i == _id:
		return
	_title = t
	_artist = a
	_id = i
	queue_redraw()


## 웹 hueOf(song): hashString(title|artist|id) % 360
static func hue_of(meta: Dictionary) -> int:
	return PBUtil.hash_string(_seed_text(str(meta.get("title", "")), str(meta.get("artist", "")), str(meta.get("id", "")))) % 360


static func _seed_text(t: String, a: String, i: String) -> String:
	return t + "|" + a + "|" + i


## 웹 mulberry32
class _Rng extends RefCounted:
	var a: int = 0

	func _init(seed_value: int) -> void:
		a = seed_value & 0xFFFFFFFF

	func next() -> float:
		a = (a + 0x6D2B79F5) & 0xFFFFFFFF
		var t: int = _imul(a ^ (a >> 15), 1 | a)
		t = ((t + _imul(t ^ (t >> 7), 61 | t)) & 0xFFFFFFFF) ^ t
		return float((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0

	static func _imul(x: int, y: int) -> int:
		var lo: int = (x & 0xFFFF) * y
		var hi: int = ((x >> 16) & 0xFFFF) * y
		return (lo + ((hi & 0xFFFF) << 16)) & 0xFFFFFFFF


## CSS hsla(h, s%, l%, a) → Color
static func hsla(h: float, s: float, l: float, a: float) -> Color:
	var ss: float = s / 100.0
	var ll: float = l / 100.0
	var c: float = (1.0 - absf(2.0 * ll - 1.0)) * ss
	var hp: float = fposmod(h, 360.0) / 60.0
	var x: float = c * (1.0 - absf(fmod(hp, 2.0) - 1.0))
	var r: float = 0.0
	var g: float = 0.0
	var b: float = 0.0
	if hp < 1.0:
		r = c; g = x
	elif hp < 2.0:
		r = x; g = c
	elif hp < 3.0:
		g = c; b = x
	elif hp < 4.0:
		g = x; b = c
	elif hp < 5.0:
		r = x; b = c
	else:
		r = c; b = x
	var m: float = ll - c * 0.5
	return Color(r + m, g + m, b + m, a)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	_keep.clear()
	var W: float = size.x
	var H: float = size.y
	if W < 4.0 or H < 4.0:
		return
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	var shape: PackedVector2Array = PBDraw.rounded_rect_points(rect, radius, 6)
	if framed:
		var sh: StyleBoxFlat = StyleBoxFlat.new()
		sh.bg_color = Color(0, 0, 0, 0.35)
		sh.set_corner_radius_all(int(radius))
		sh.shadow_color = Color(0, 0, 0, 0.4)
		sh.shadow_size = int(maxf(4.0, W * 0.09))
		sh.shadow_offset = Vector2(0, maxf(2.0, W * 0.05))
		draw_style_box(sh, rect)
	var seed_value: int = PBUtil.hash_string(_seed_text(_title, _artist, _id))
	var R: _Rng = _Rng.new(seed_value)
	var hA: float = float(seed_value % 360)
	var hB: float = fmod(hA + 45.0 + floorf(R.next() * 150.0), 360.0)

	# 바탕: (0,0) → (W·(0.6..1), H) 선형 그라디언트
	var gv: Vector2 = Vector2(W * (0.6 + R.next() * 0.4), H)
	var c0: Color = hsla(hA, 50, 17, 1.0)
	var c1: Color = hsla(hB, 55, 8, 1.0)
	var cols: PackedColorArray = PackedColorArray()
	for p in shape:
		cols.append(c0.lerp(c1, clampf(p.dot(gv) / gv.length_squared(), 0.0, 1.0)))
	draw_polygon(shape, cols)

	# 별
	for i in 40:
		var sa: float = 0.12 + R.next() * 0.5
		var sr: float = (R.next() * 1.4 + 0.4) * W / 320.0
		var sx: float = R.next() * W
		var sy: float = R.next() * H
		if _inside(Vector2(sx + sr * 0.5, sy + sr * 0.5), W, H):
			draw_rect(Rect2(sx, sy, maxf(sr, 0.6), maxf(sr, 0.6)), Color(1, 1, 1, sa))

	var cx: float = W * (0.38 + R.next() * 0.24)
	var cy: float = H * (0.38 + R.next() * 0.24)
	var gem_r: float = W * (0.22 + R.next() * 0.07)
	# 보석 뒤 번짐
	_radial_fill(shape, Vector2(cx, cy), W * 0.6, [hsla(hA, 90, 62, 0.32), hsla(hB, 90, 50, 0.0)], [0.0, 1.0])

	# 동심원 박자 고리
	var rings: int = 2 + int(floorf(R.next() * 4.0))
	var step: float = gem_r * (0.32 + R.next() * 0.3)
	var lw: float = maxf(1.0, W / 200.0)
	for k in rings:
		var rr: float = gem_r * 1.25 + float(k) * step
		var col: Color = hsla(hB if k % 2 == 1 else hA, 90, 75, 0.5 * (1.0 - float(k) / float(rings + 1)))
		var dashed: bool = R.next() < 0.35
		_ring(Vector2(cx, cy), rr, col, lw, dashed, W / 80.0, W / 50.0, shape)

	# 조각 무리
	var shards: int = 5 + int(floorf(R.next() * 5.0))
	for j in shards:
		var ang: float = R.next() * TAU
		var dist: float = gem_r * (0.6 + R.next() * 1.5)
		var sxx: float = cx + cos(ang) * dist
		var syy: float = cy + sin(ang) * dist
		var sz: float = gem_r * (0.35 + R.next() * 0.8)
		var rot: float = R.next() * TAU
		var nv: int = 3 if R.next() < 0.5 else 4
		var hh: float = hA if R.next() < 0.5 else hB
		var poly: PackedVector2Array = PackedVector2Array()
		for v in nv:
			var va: float = float(v) / float(nv) * TAU
			var vr: float = sz * (0.55 + R.next() * 0.45)
			poly.append(Vector2(sxx, syy) + Vector2(cos(va) * vr, sin(va) * vr).rotated(rot))
		var ca: Color = hsla(hh, 90, 72, 0.1 + R.next() * 0.22)
		var cb: Color = hsla(hh, 90, 60, 0.02)
		var stroke_a: float = 0.1 + R.next() * 0.2
		var axis_from: Vector2 = Vector2(sxx, syy) + Vector2(-sz, -sz).rotated(rot)
		var axis_to: Vector2 = Vector2(sxx, syy) + Vector2(sz, sz).rotated(rot)
		for part in Geometry2D.intersect_polygons(poly, shape):
			var pc: PackedColorArray = PackedColorArray()
			var ax: Vector2 = axis_to - axis_from
			for p in part:
				pc.append(ca.lerp(cb, clampf((p - axis_from).dot(ax) / ax.length_squared(), 0.0, 1.0)))
			draw_polygon(part, pc)
			_stroke(part, Color(1, 1, 1, stroke_a), maxf(1.0, W / 260.0))

	# 면 깎인 보석(정면)
	var n: int = 5 + int(floorf(R.next() * 4.0))
	var rot0: float = -PI * 0.5 + (0.0 if R.next() < 0.5 else PI / float(n))
	var inner: float = 0.45 + R.next() * 0.15
	var O: PackedVector2Array = PackedVector2Array()
	var I: PackedVector2Array = PackedVector2Array()
	for q in n:
		var a1: float = rot0 + float(q) / float(n) * TAU
		var a2: float = a1 + (R.next() - 0.5) * 0.25
		O.append(Vector2(cx + cos(a1) * gem_r, cy + sin(a1) * gem_r))
		I.append(Vector2(cx + cos(a2) * gem_r * inner, cy + sin(a2) * gem_r * inner))
	# 빛 번짐(shadowBlur 대신 몇 겹의 옅은 다각형)
	var glow: Color = hsla(hA, 90, 65, 0.6)
	for g in 4:
		var s: float = 1.0 + 0.09 * float(g + 1)
		var big: PackedVector2Array = PackedVector2Array()
		for p in O:
			big.append(Vector2(cx, cy) + (p - Vector2(cx, cy)) * s)
		for part in Geometry2D.intersect_polygons(big, shape):
			draw_colored_polygon(part, Color(glow, 0.1 - 0.02 * float(g)))
	draw_colored_polygon(O, Color(10.0 / 255.0, 12.0 / 255.0, 40.0 / 255.0, 0.6))
	var flw: float = maxf(1.0, W / 220.0)
	var light_ang: float = R.next() * TAU
	for c in n:
		var c1i: int = (c + 1) % n
		var mid: float = rot0 + (float(c) + 0.5) / float(n) * TAU
		var lit: float = 0.5 + 0.5 * cos(mid - light_ang)
		var hue: float = hB if c % 2 == 1 else hA
		var f1: PackedVector2Array = PackedVector2Array([O[c], O[c1i], I[c1i]])
		_tri(f1, hsla(hue, 85, 42 + lit * 32, 0.6 + lit * 0.32), Color(1, 1, 1, 0.55), flw)
		var f2: PackedVector2Array = PackedVector2Array([O[c], I[c1i], I[c]])
		_tri(f2, hsla(hue, 70, 78 + lit * 15, 0.18 + lit * 0.4), Color(1, 1, 1, 0.5), flw)
	# 가운데 판(table)
	var tc: Vector2 = Vector2(cx - gem_r * 0.15, cy - gem_r * 0.2)
	if Geometry2D.triangulate_polygon(I).size() >= 3:
		_radial_fill(I, tc, gem_r * inner * 1.2 + (tc - Vector2(cx, cy)).length(),
			[Color(1, 1, 1, 0.95), hsla(hA, 90, 85, 0.6), hsla(hB, 80, 65, 0.45)], [0.0, 0.6, 1.0])
	_stroke(I, Color(1, 1, 1, 0.7), flw)
	_stroke(O, Color(1, 1, 1, 0.9), maxf(1.5, W / 120.0))
	# 반짝임
	var gx: float = O[0].x + (cx - O[0].x) * 0.2 - gem_r * 0.35
	var gy: float = O[0].y + gem_r * 0.3
	var gs: float = gem_r * 0.16
	draw_colored_polygon(PackedVector2Array([
		Vector2(gx, gy - gs), Vector2(gx + gs * 0.25, gy - gs * 0.25), Vector2(gx + gs, gy), Vector2(gx + gs * 0.25, gy + gs * 0.25),
		Vector2(gx, gy + gs), Vector2(gx - gs * 0.25, gy + gs * 0.25), Vector2(gx - gs, gy), Vector2(gx - gs * 0.25, gy - gs * 0.25),
	]), Color(1, 1, 1, 0.95))
	# 비네트
	_radial_fill(shape, Vector2(W * 0.5, H * 0.5), W * 0.75, [Color(0, 0, 0, 0), Color(0, 0, 0, 0.45)], [0.4, 1.0])
	if framed:
		PBDraw.outline(self, shape, Color(1, 1, 1, 0.25), 1.0)


func _inside(p: Vector2, W: float, H: float) -> bool:
	var r: float = radius
	var q: Vector2 = Vector2(clampf(p.x, r, W - r), clampf(p.y, r, H - r))
	return p.x >= 0.0 and p.y >= 0.0 and p.x <= W and p.y <= H and p.distance_to(q) <= r


func _radial_fill(pts: PackedVector2Array, center: Vector2, rad: float, colors: Array, offsets: Array) -> void:
	if rad <= 0.0 or pts.size() < 3:
		return
	var g: Gradient = Gradient.new()
	g.offsets = PackedFloat32Array(offsets)
	g.colors = PackedColorArray(colors)
	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.gradient = g
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	_keep.append(tex)
	PBDraw.fill_poly_tex(self, pts, Rect2(center - Vector2(rad, rad), Vector2(rad, rad) * 2.0), tex)


func _tri(pts: PackedVector2Array, fill: Color, stroke: Color, w: float) -> void:
	if absf((pts[1] - pts[0]).cross(pts[2] - pts[0])) < 0.01:
		return
	draw_colored_polygon(pts, fill)
	_stroke(pts, stroke, w)


func _stroke(pts: PackedVector2Array, color: Color, w: float) -> void:
	if pts.size() < 2:
		return
	var closed: PackedVector2Array = pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, color, w, true)


## 원(점선 가능)을 그리되 둥근 사각형 안쪽만 남긴다.
func _ring(center: Vector2, r: float, color: Color, w: float, dashed: bool, dash: float, gap: float, clip: PackedVector2Array) -> void:
	var seg: int = clampi(int(r * TAU / 3.0), 24, 160)
	var circle: PackedVector2Array = PackedVector2Array()
	for i in seg + 1:
		var a: float = TAU * float(i) / float(seg)
		circle.append(center + Vector2(cos(a), sin(a)) * r)
	var pieces: Array[PackedVector2Array] = []
	if dashed:
		var period: float = dash + gap
		var circ: float = r * TAU
		var t: float = 0.0
		while t < circ:
			var a0: float = t / r
			var a1: float = minf(t + dash, circ) / r
			var piece: PackedVector2Array = PackedVector2Array()
			var steps: int = maxi(2, int((a1 - a0) * r / 3.0))
			for i in steps + 1:
				var a: float = lerpf(a0, a1, float(i) / float(steps))
				piece.append(center + Vector2(cos(a), sin(a)) * r)
			pieces.append(piece)
			t += period
	else:
		pieces.append(circle)
	for piece in pieces:
		for inside in Geometry2D.intersect_polyline_with_polygon(piece, clip):
			if inside.size() >= 2:
				draw_polyline(inside, color, w, true)
