class_name PBRibbon
extends Control
## 살짝 기울어진 헤더 리본(웹 .ribbon). 시안→바이올렛→마젠타 그라디언트에 어두운 글자.
##   var r := PBRibbon.new("설정")              # 화면 머리(PBTopBar가 왼쪽 끝에 붙여 쓴다)
##   var r2 := PBRibbon.new("일시정지", true)    # 가운데용(양쪽이 기울어진 띠)
## bleed_left: 왼쪽으로 화면 밖까지 이어지는 길이(px). 그만큼 글자가 오른쪽으로 밀린다.

var text: String = "":
	set(v):
		text = v
		update_minimum_size()
		queue_redraw()
var centered: bool = false
var bleed_left: float = 0.0:
	set(v):
		bleed_left = v
		update_minimum_size()
		queue_redraw()
var font_size: int = 18

const SKEW := 0.249   # tan(14°)


func _init(p_text: String = "", p_centered: bool = false) -> void:
	text = p_text
	centered = p_centered
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _font() -> Font:
	return PBTheme.font_var(800, 2.0)


func _get_minimum_size() -> Vector2:
	var w: float = PBDraw.text_width(text, _font(), font_size)
	var h: float = _font().get_height(font_size) + 16.0
	return Vector2(w + 70.0 + h * SKEW, h)


func _draw() -> void:
	var h: float = size.y
	var k: float = h * SKEW
	var x0: float = -bleed_left
	var x1: float = size.x - k
	var pts: PackedVector2Array = PackedVector2Array([Vector2(x0 + k, 0), Vector2(x1 + k, 0), Vector2(x1, h), Vector2(x0, h)])
	var r: Rect2 = Rect2(Vector2(x0, 0), Vector2(x1 + k - x0, h))
	# 은은한 빛
	var glow: StyleBoxFlat = PBTheme.glow_style(PBTheme.CYAN, 4, 16, 0.22)
	glow.border_color = Color(0, 0, 0, 0)
	glow.shadow_offset = Vector2(0, 5)
	draw_set_transform_matrix(Transform2D(Vector2(1, 0), Vector2(-SKEW, 1), Vector2(k, 0)))
	draw_style_box(glow, Rect2(Vector2(x0, 0), Vector2(x1 - x0, h)))
	draw_set_transform_matrix(Transform2D.IDENTITY)
	var tex: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([PBTheme.CYAN, PBTheme.VIOLET, PBTheme.MAGENTA]), PackedFloat32Array([0.0, 0.62, 1.0]), 90.0)
	PBDraw.fill_poly_tex(self, pts, r, tex)
	draw_line(pts[0] + Vector2(1, 0.5), pts[1] + Vector2(-1, 0.5), Color(1, 1, 1, 0.6), 1.0, true)
	draw_line(pts[1], pts[2], Color(1, 1, 1, 0.35), 1.0, true)
	if centered:
		draw_line(pts[3], pts[0], Color(1, 1, 1, 0.35), 1.0, true)
	var tx: float = 0.0
	var tw: float = size.x - k
	if not centered:
		tx = 32.0
		tw = size.x - k - 32.0 - 38.0
		PBDraw.text(self, text, Rect2(tx + k * 0.5, 0, maxf(tw, 1.0), h), _font(), font_size, PBTheme.INK, -1)
	else:
		PBDraw.text(self, text, Rect2(k * 0.5, 0, tw, h), _font(), font_size, PBTheme.INK, 0)
