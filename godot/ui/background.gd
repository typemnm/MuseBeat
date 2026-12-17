class_name PBBackground
extends Control
## 화면 뒤 배경(웹 body 배경 + #bg-glow + #bg-canvas): 남색 그라디언트, 은은한 빛 번짐, 반짝이는 별,
## 천천히 떠오르는 삼각 프리즘 파편(가산 혼합). 약 30fps로만 다시 그린다. 마우스를 따라 살짝 시차 이동.
## 라우터가 맨 아래 층에 하나 둔다. 플레이 화면에서는 라우터가 멈추거나 숨긴다(router.set_background_mode).
## mode: "normal"(움직임) | "static"(멈춘 그림) | "dim"(멈춘 그림 + 어둡게) | "hidden"(안 그림, 처리 없음)

const COLORS: Array[Color] = [Color("#4de8ff"), Color("#ff5fa8"), Color("#ffe45c"), Color("#8a7dff"), Color("#7dffb8"), Color("#eef3ff")]
const FRAME_SEC := 1.0 / 30.0

var mode: String = "normal"
var _shards: Array[Dictionary] = []
var _stars: Array[Dictionary] = []
var _layer: _ShardLayer
var _t: float = 0.0
var _acc: float = 0.0
var _mouse: Vector2 = Vector2.ZERO        # -0.5..0.5
var _mouse_target: Vector2 = Vector2.ZERO
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _size_seen: Vector2 = Vector2.ZERO
## 마지막 1초 동안 다시 그린 횟수(테스트·진단용)
var frames_drawn: int = 0


class _ShardLayer extends Control:
	var bg: PBBackground

	func _init(p_bg: PBBackground) -> void:
		bg = p_bg
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_FULL_RECT)
		var mat: CanvasItemMaterial = CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = mat

	func _draw() -> void:
		bg._draw_shards(self)


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rng.seed = 20240521
	_layer = _ShardLayer.new(self)
	add_child(_layer)


func _ready() -> void:
	resized.connect(_rebuild)
	_rebuild()
	set_mode(mode)


## 배경 모드 바꾸기(위 설명)
func set_mode(m: String) -> void:
	mode = m
	visible = m != "hidden"
	set_process(m == "normal")
	queue_redraw()
	_layer.queue_redraw()


func is_animating() -> bool:
	return is_processing()


func _rebuild() -> void:
	var s: Vector2 = size
	if s.x < 2.0 or s.y < 2.0:
		return
	if _size_seen.distance_to(s) < 1.0 and not _shards.is_empty():
		return
	_size_seen = s
	_shards.clear()
	var n_shards: int = int(round(14.0 + s.x * s.y / 90000.0))
	for i in n_shards:
		_shards.append(_make_shard(true))
	_stars.clear()
	var n_stars: int = int(round(s.x * s.y / 9000.0))
	for i in n_stars:
		_stars.append({
			"x": _rng.randf() * s.x, "y": _rng.randf() * s.y * 0.95, "r": _rng.randf_range(0.6, 1.6),
			"p": _rng.randf() * TAU, "sp": _rng.randf_range(0.4, 1.6),
		})
	queue_redraw()
	_layer.queue_redraw()


func _make_shard(initial: bool) -> Dictionary:
	var s: Vector2 = size
	var sz: float = _rng.randf_range(18.0, 120.0) * (s.x / 1600.0 + 0.4)
	return {
		"x": _rng.randf_range(-0.05, 1.05) * s.x,
		"y": _rng.randf_range(-0.1, 1.1) * s.y if initial else s.y + sz * 1.5,
		"s": sz,
		"r": _rng.randf() * TAU,
		"vr": _rng.randf_range(-0.12, 0.12),
		"vx": _rng.randf_range(-6.0, 6.0),
		"vy": -_rng.randf_range(4.0, 16.0),
		"depth": _rng.randf_range(0.2, 1.0),
		"c": COLORS[_rng.randi() % COLORS.size()],
		"a": _rng.randf_range(0.05, 0.16),
		"squash": _rng.randf_range(0.55, 1.05),
		"glint": _rng.randf() * 10.0,
	}


func _input(event: InputEvent) -> void:
	if mode == "normal" and event is InputEventMouseMotion:
		var p: Vector2 = (event as InputEventMouseMotion).position
		if size.x > 0.0 and size.y > 0.0:
			_mouse_target = p / size - Vector2(0.5, 0.5)


func _process(delta: float) -> void:
	_acc += delta
	if _acc < FRAME_SEC:
		return
	var dt: float = minf(_acc, 0.2)
	_acc = 0.0
	_t += dt
	_mouse += (_mouse_target - _mouse) * 0.05
	var s: Vector2 = size
	for i in _shards.size():
		var sh: Dictionary = _shards[i]
		sh["x"] = float(sh["x"]) + float(sh["vx"]) * dt
		sh["y"] = float(sh["y"]) + float(sh["vy"]) * dt
		sh["r"] = float(sh["r"]) + float(sh["vr"]) * dt
		var sz: float = sh["s"]
		if float(sh["y"]) < -sz * 2.0 or float(sh["x"]) < -sz * 3.0 or float(sh["x"]) > s.x + sz * 3.0:
			_shards[i] = _make_shard(false)
	frames_drawn += 1
	queue_redraw()
	_layer.queue_redraw()


func _draw() -> void:
	var r: Rect2 = Rect2(Vector2.ZERO, size)
	var pts: PackedVector2Array = PackedVector2Array([r.position, Vector2(r.end.x, 0), r.end, Vector2(0, r.end.y)])
	PBDraw.fill_poly_tex(self, pts, r, PBDraw.linear_texture(PackedColorArray([PBTheme.BG0, PBTheme.BG_MID, PBTheme.BG1]), PackedFloat32Array([0.0, 0.55, 1.0]), 160.0))
	# 오른쪽 위 바이올렛, 왼쪽 아래 시안 빛
	_radial(Vector2(0.78, -0.08), Vector2(0.7, 0.55), Color(0.54, 0.49, 1.0, 0.32))
	_radial(Vector2(0.08, 1.08), Vector2(0.6, 0.5), Color(0.3, 0.91, 1.0, 0.16))
	# 천천히 떠도는 마젠타 빛(웹 glowDrift 28초 왕복)
	var k: float = 0.5 - 0.5 * cos(_t * PI / 28.0)
	var gsize: Vector2 = Vector2(size.x * 0.8, size.y * 0.8) * lerpf(1.0, 1.25, k)
	var gpos: Vector2 = Vector2(-size.x * 0.2, -size.y * 0.2) + Vector2(size.x * 0.6, size.y * 0.5) * k
	var gr: Rect2 = Rect2(gpos + (Vector2(size.x * 0.8, size.y * 0.8) - gsize) * 0.5, gsize)
	draw_texture_rect(PBDraw.radial_texture(PackedColorArray([Color(1.0, 0.37, 0.66, 0.1), Color(1.0, 0.37, 0.66, 0.0)])), gr, false)
	if mode == "dim":
		draw_rect(r, Color(0.01, 0.015, 0.05, 0.55))
	# 별
	var off: Vector2 = _mouse * 4.0
	for st: Dictionary in _stars:
		var a: float = 0.25 + 0.55 * (0.5 + 0.5 * sin(_t * float(st["sp"]) + float(st["p"])))
		if mode == "dim":
			a *= 0.5
		var rr: float = st["r"]
		draw_rect(Rect2(float(st["x"]) - off.x, float(st["y"]) - off.y, rr, rr), Color(0.933, 0.953, 1.0, a))


## 타원형 원형 그라디언트(중심과 반지름은 화면 비율)
func _radial(center: Vector2, radius: Vector2, color: Color) -> void:
	var c: Vector2 = center * size
	var rad: Vector2 = radius * size
	var tex: GradientTexture2D = PBDraw.radial_texture(PackedColorArray([color, Color(color, color.a * 0.45), Color(color, 0.0)]), PackedFloat32Array([0.0, 0.4, 0.7]))
	draw_texture_rect(tex, Rect2(c - rad, rad * 2.0), false)


func _draw_shards(ci: CanvasItem) -> void:
	var tex: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([Color.WHITE, Color(1, 1, 1, 0)]), PackedFloat32Array(), 180.0)
	var dim: float = 0.5 if mode == "dim" else 1.0
	for sh: Dictionary in _shards:
		var s: float = sh["s"]
		var depth: float = sh["depth"]
		var p: Vector2 = Vector2(float(sh["x"]) - _mouse.x * 30.0 * depth, float(sh["y"]) - _mouse.y * 20.0 * depth)
		var rot: float = sh["r"]
		var sq: float = sh["squash"]
		var local: Array[Vector2] = [Vector2(0, -s), Vector2(s * 0.87, s * 0.5), Vector2(-s * 0.87, s * 0.5)]
		var pts: PackedVector2Array = PackedVector2Array()
		var uvs: PackedVector2Array = PackedVector2Array()
		var cols: PackedColorArray = PackedColorArray()
		var col: Color = sh["c"]
		var a: float = float(sh["a"]) * dim
		for v in local:
			pts.append(p + Vector2(v.x, v.y * sq).rotated(rot))
			uvs.append(Vector2(0.5, (v.y + s) / (1.6 * s)))
			cols.append(Color(col, minf(1.0, a * 1.6 * 0.8)))
		ci.draw_polygon(pts, cols, uvs, tex)
		var gl: float = 0.5 + 0.5 * sin(_t * 0.7 + float(sh["glint"]))
		var outline: PackedVector2Array = pts.duplicate()
		outline.append(pts[0])
		# 캔버스의 1px 선은 두 픽셀에 반씩 번져 더 흐리게 보인다 → 웹과 비슷한 밝기로 낮춘다.
		ci.draw_polyline(outline, Color(1, 1, 1, a * (0.6 + gl * 1.4) * 0.6), 1.0, true)
