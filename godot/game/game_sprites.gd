extends SubViewport
## 게임 렌더러의 스프라이트 아틀라스(웹 render.js의 오프스크린 캔버스 스프라이트). 화면 크기가 바뀔 때 한 번 GPU로 그린다.
## 내용: 색별 글로우(흰 심)·부드러운 글로우·링, 노트(tap/flick/hold/꼬리/MISS), 플릭 셰브론.
## 결과 텍스처는 투명 배경 위에 그린 것이라 "미리 곱한 알파"다. 쓰는 층은 PREMULT 블렌드나 전용 가산 셰이더로 그린다.

const D := preload("res://game/draw_util.gd")

const GAP: int = 3

## 칸 위치(아틀라스 픽셀 좌표)
var glow_rects: Array[Rect2] = []
var soft_rects: Array[Rect2] = []
var ring_rects: Array[Rect2] = []
## 노트 스프라이트: 이름 → {rect: Rect2(패딩 포함 전체), iw, ih, pad}
var notes: Dictionary = {}
var chev: Dictionary = {}

var _painter: Node2D
var _gs: int = 0
var _nw: int = 0
var _nh: int = 0
var _cw: int = 0
var _built_key: Vector4i = Vector4i(-1, -1, -1, -1)


class _Painter extends Node2D:
	var owner_atlas: Object

	func _draw() -> void:
		owner_atlas.call(&"_paint", self)


func _init() -> void:
	transparent_bg = true
	disable_3d = true
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
	size = Vector2i(16, 16)
	_painter = _Painter.new()
	_painter.owner_atlas = self
	add_child(_painter)


## 레이아웃 값으로 칸을 다시 배치하고 다시 그린다. 값이 같으면 아무것도 안 한다.
func build(gs: int, note_w: int, note_h: int, chev_w: int) -> void:
	var key: Vector4i = Vector4i(gs, note_w, note_h, chev_w)
	if key == _built_key:
		return
	_built_key = key
	_gs = gs
	_nw = maxi(4, note_w)
	_nh = maxi(4, note_h)
	_cw = maxi(4, chev_w)
	var rs: int = int(round(gs * 1.4))
	glow_rects.clear()
	soft_rects.clear()
	ring_rects.clear()
	var y: int = GAP
	var x: int = GAP
	for c in D.COLS.size():
		glow_rects.append(Rect2(x, y, gs, gs))
		soft_rects.append(Rect2(x, y + gs + GAP, gs, gs))
		ring_rects.append(Rect2(x, y + (gs + GAP) * 2, rs, rs))
		x += maxi(gs, rs) + GAP
	var width: int = x
	y += (gs + GAP) * 2 + rs + GAP
	notes.clear()
	var specs: Array = [["tap", _nw, _nh], ["flick", _nw, _nh], ["hold", _nw, _nh], ["miss", _nw, _nh],
		["tail", int(round(_nw * 0.82)), int(round(_nh * 0.7))], ["miss_tail", int(round(_nw * 0.82)), int(round(_nh * 0.7))]]
	for sp: Array in specs:
		var iw: int = sp[1]
		var ih: int = sp[2]
		var pad: int = int(ceil(ih * 0.9))
		notes[sp[0]] = {"rect": Rect2(GAP, y, iw + pad * 2, ih + pad * 2), "iw": iw, "ih": ih, "pad": pad}
		width = maxi(width, GAP * 2 + iw + pad * 2)
		y += ih + pad * 2 + GAP
	var ch: int = int(round(_cw * 0.5))
	var cpad: int = int(ceil(_cw * 0.25))
	chev = {"rect": Rect2(GAP, y, _cw + cpad * 2, ch + cpad * 2), "iw": _cw, "ih": ch, "pad": cpad}
	y += ch + cpad * 2 + GAP
	size = Vector2i(mini(width, 4096), mini(y, 4096))
	_painter.queue_redraw()
	render_target_update_mode = SubViewport.UPDATE_ONCE


func _paint(ci: Node2D) -> void:
	var rid: RID = ci.get_canvas_item()
	for c in D.COLS.size():
		var col: Color = D.COLS[c]
		var g: Rect2 = glow_rects[c]
		var rr: float = g.size.x * 0.5
		D.radial(rid, g.get_center(), Vector2.ONE, PackedFloat32Array([0.0, rr * 0.12, rr * 0.4, rr]),
			PackedColorArray([Color(1, 1, 1, 1), D.with_a(col, 0.95), D.with_a(col, 0.32), D.with_a(col, 0.0)]), 40)
		var s: Rect2 = soft_rects[c]
		var sr: float = s.size.x * 0.5
		D.radial(rid, s.get_center(), Vector2.ONE, PackedFloat32Array([0.0, sr * 0.45, sr]),
			PackedColorArray([D.with_a(col, 0.75), D.with_a(col, 0.25), D.with_a(col, 0.0)]), 40)
		var r: Rect2 = ring_rects[c]
		var radii: PackedFloat32Array = PackedFloat32Array()
		var cols: PackedColorArray = PackedColorArray()
		D.ring_profile(col, radii, cols)
		for i in radii.size():
			radii[i] *= r.size.x * 0.5
		D.radial(rid, r.get_center(), Vector2.ONE, radii, cols, 56)
	_note_sprite(ci, rid, notes["tap"], D.C_CYAN, "tap")
	_note_sprite(ci, rid, notes["flick"], D.C_MAGENTA, "flick")
	_note_sprite(ci, rid, notes["hold"], D.C_MINT, "hold")
	_note_sprite(ci, rid, notes["miss"], D.C_GRAY, "miss")
	_note_sprite(ci, rid, notes["tail"], D.C_MINT, "tail")
	_note_sprite(ci, rid, notes["miss_tail"], D.C_GRAY, "miss")
	_chevron(ci, chev, D.C_MAGENTA)


## 웹 noteSprite: 바깥 글로우 + 세로 그라디언트 몸통 + 굴절 하이라이트 띠 + 흰 테두리 (+ hold 머리 다이아몬드)
func _note_sprite(ci: Node2D, rid: RID, spec: Dictionary, col: Color, kind: String) -> void:
	var full: Rect2 = spec["rect"]
	var pad: float = spec["pad"]
	var w: float = spec["iw"]
	var h: float = spec["ih"]
	var body: Rect2 = Rect2(full.position + Vector2(pad, pad), Vector2(w, h))
	# 바깥 글로우(shadowBlur 근사: 점점 커지는 반투명 막대를 겹친다)
	# 가장자리에서 거리 d의 목표 알파 A(d) = 0.47·exp(-d²/2σ²) (σ = 0.4h, 캔버스 shadowBlur h*0.9의 모양)가 되도록
	# 바깥 층부터 겹쳐 그릴 각 층의 알파를 정한다: 1 - (1 - A(d_k)) / (1 - A(d_k+1))
	if kind != "miss":
		var layers: int = 10
		var sigma: float = h * 0.4
		var prev_a: float = 0.0
		for i in range(layers, 0, -1):
			var e: float = pad * float(i) / float(layers)
			var target: float = 0.47 * exp(-(e * e) / (2.0 * sigma * sigma))
			var a: float = 1.0 - (1.0 - target) / (1.0 - prev_a)
			prev_a = target
			if a > 0.002:
				ci.draw_colored_polygon(D.stadium_points(body.grow(e), 12), D.with_a(col, a))
	# 몸통
	var light: Color = Color((col.r * 255.0 * 0.45 + 140.0) / 255.0, (col.g * 255.0 * 0.45 + 140.0) / 255.0, (col.b * 255.0 * 0.45 + 140.0) / 255.0, 1.0)
	var dark: Color = Color(col.r * 0.55, col.g * 0.55, col.b * 0.6, 1.0)
	D.stadium_vgrad(rid, body, PackedFloat32Array([0.0, 0.45, 1.0]), PackedColorArray([light, col, dark]), 16)
	# 굴절 하이라이트 띠
	var hx0: float = body.position.x + w * 0.1
	var hx1: float = hx0 + w * 0.8
	var hy0: float = body.position.y + h * 0.16
	var hy1: float = hy0 + maxf(1.5, h * 0.2)
	var w0: Color = Color(1, 1, 1, 0)
	var w1: Color = Color(1, 1, 1, 0.95)
	D.grid(rid, PackedFloat32Array([hx0, hx0 + w * 0.24, hx0 + w * 0.56, hx1]), PackedFloat32Array([hy0, hy1]),
		PackedColorArray([w0, w1, w1, w0, w0, w1, w1, w0]))
	# 테두리
	var outline: PackedVector2Array = D.stadium_points(body.grow(-0.5), 12)
	outline.append(outline[0])
	ci.draw_polyline(outline, Color(1, 1, 1, 0.7), 1.0, true)
	# 홀드 머리: 가운데 다이아몬드
	if kind == "hold":
		var m: Vector2 = body.get_center()
		var d: float = h * 0.28
		ci.draw_colored_polygon(PackedVector2Array([m + Vector2(-d * 1.6, 0), m + Vector2(0, -d), m + Vector2(d * 1.6, 0), m + Vector2(0, d)]),
			Color(1, 1, 1, 0.95))


## 웹 chevronSprite: 둥근 꺾쇠(▲) + 글로우 + 흰 심
func _chevron(ci: Node2D, spec: Dictionary, col: Color) -> void:
	var full: Rect2 = spec["rect"]
	var pad: float = spec["pad"]
	var w: float = spec["iw"]
	var h: float = spec["ih"]
	var o: Vector2 = full.position + Vector2(pad, pad)
	var pts: PackedVector2Array = PackedVector2Array([o + Vector2(w * 0.08, h * 0.92), o + Vector2(w * 0.5, h * 0.12), o + Vector2(w * 0.92, h * 0.92)])
	var lw: float = w * 0.13
	var blur: float = w * 0.18
	for k in [1.0, 0.7, 0.45, 0.25]:
		ci.draw_polyline(pts, D.with_a(col, 0.16), lw + blur * float(k), true)
	ci.draw_polyline(pts, col, lw, true)
	for p in pts:
		ci.draw_circle(p, lw * 0.5, col, true, -1.0, true)
	ci.draw_polyline(pts, Color(1, 1, 1, 0.95), w * 0.05, true)
