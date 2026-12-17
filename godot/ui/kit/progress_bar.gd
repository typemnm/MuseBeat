class_name PBProgressBar
extends Control
## 진행 막대(웹 .job-bar). 진행 중에는 시안·바이올렛·마젠타·레몬 그라디언트가 흐른다.
##   var bar := PBProgressBar.new()
##   bar.value = 0.4            # 0..1(부드럽게 따라감)
##   bar.state = "done"         # "run"(기본) | "done"(민트) | "error"(마젠타)

var value: float = 0.0:
	set(v):
		value = clampf(v, 0.0, 1.0)
		set_process(true)
var state: String = "run":
	set(v):
		state = v
		set_process(true)
		queue_redraw()
var bar_height: float = 7.0

var _shown: float = 0.0
var _phase: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(40, 7)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


## 지금 그려진 값(애니메이션 중간값)
func shown_value() -> float:
	return _shown


func _process(delta: float) -> void:
	var target: float = value
	# 웹 transition: width 200ms linear
	var speed: float = delta / 0.2
	if absf(_shown - target) <= speed:
		_shown = target
	else:
		_shown += signf(target - _shown) * speed
	if state == "run" and _shown > 0.0 and is_visible_in_tree():
		_phase = fmod(_phase + delta / 2.4, 1.0)
	elif is_equal_approx(_shown, target):
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var h: float = minf(bar_height, size.y)
	var track: Rect2 = Rect2(0, (size.y - h) * 0.5, size.x, h)
	draw_colored_polygon(PBDraw.rounded_rect_points(track, h * 0.5, 4), Color(1, 1, 1, 0.08))
	if _shown <= 0.0:
		return
	var fr: Rect2 = Rect2(track.position, Vector2(maxf(h, track.size.x * _shown), h))
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(fr, h * 0.5, 4)
	match state:
		"done":
			draw_colored_polygon(pts, PBTheme.MINT)
		"error":
			draw_colored_polygon(pts, PBTheme.MAGENTA)
		_:
			# 300% 너비 그라디언트를 흘린다: UV x = 위치/(3*트랙) - phase (반복 텍스처)
			var tex: GradientTexture2D = PBDraw.linear_texture(
				PackedColorArray([PBTheme.CYAN, PBTheme.VIOLET, PBTheme.MAGENTA, PBTheme.LEMON, PBTheme.CYAN]), PackedFloat32Array(), 90.0)
			var uvs: PackedVector2Array = PackedVector2Array()
			var cols: PackedColorArray = PackedColorArray()
			for p in pts:
				uvs.append(Vector2((p.x - fr.position.x) / maxf(1.0, fr.size.x) / 3.0 - _phase, 0.5))
				cols.append(Color.WHITE)
			draw_polygon(pts, cols, uvs, tex)
