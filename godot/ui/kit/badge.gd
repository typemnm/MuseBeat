class_name PBBadge
extends Control
## 작은 강조 배지(웹 .badge). 굵은 자간 글자.
##   PBBadge.new("FULL COMBO", "fc")     PBBadge.new("ALL PERFECT", "ap")    PBBadge.new("NEW RECORD", "newrec")
## kind: "mint"(기본) | "fc" | "ap" | "dim" | "newrec" | "auto" | "warn"
## big = true면 결과 화면용 큰 배지(글자 14px).

var text: String = "":
	set(v):
		text = v
		update_minimum_size()
		queue_redraw()
var kind: String = "mint":
	set(v):
		kind = v
		queue_redraw()
var big: bool = false:
	set(v):
		big = v
		update_minimum_size()
		queue_redraw()


func _init(p_text: String = "", p_kind: String = "mint", p_big: bool = false) -> void:
	text = p_text
	kind = p_kind
	big = p_big
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _fs() -> int:
	return 14 if big else 11


func _font() -> Font:
	return PBTheme.font_var(800, 1.4 if big else 1.1)


func _get_minimum_size() -> Vector2:
	var px: float = 14.0 if big else 10.0
	var py: float = 6.0 if big else 3.0
	return Vector2(ceilf(PBDraw.text_width(text, _font(), _fs())) + px * 2.0, ceilf(_font().get_height(_fs())) + py * 2.0)


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	var tex: Texture2D
	var fg: Color = PBTheme.INK
	match kind:
		"ap":
			tex = PBDraw.linear_texture(PackedColorArray([PBTheme.LEMON, Color("#fff6b8"), PBTheme.LEMON]), PackedFloat32Array(), 90.0)
		"fc":
			tex = PBDraw.linear_texture(PackedColorArray([PBTheme.CYAN, PBTheme.MINT]), PackedFloat32Array(), 90.0)
		"dim":
			tex = PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0.1), Color(1, 1, 1, 0.1)]), PackedFloat32Array(), 90.0)
			fg = PBTheme.TEXT_DIM
		"newrec":
			tex = PBDraw.linear_texture(PackedColorArray([PBTheme.MAGENTA, Color("#ff9bc9")]), PackedFloat32Array(), 90.0)
			fg = Color.WHITE
		"auto":
			tex = PBDraw.linear_texture(PackedColorArray([Color(1, 1, 1, 0.14), Color(1, 1, 1, 0.14)]), PackedFloat32Array(), 90.0)
			fg = PBTheme.TEXT
		"warn":
			tex = PBDraw.linear_texture(PackedColorArray([PBTheme.LEMON, PBTheme.LEMON]), PackedFloat32Array(), 90.0)
		_:
			tex = PBDraw.linear_texture(PackedColorArray([PBTheme.MINT, PBTheme.MINT]), PackedFloat32Array(), 90.0)
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect, 6.0, 4)
	PBDraw.fill_poly_tex(self, pts, rect, tex)
	PBDraw.outline(self, pts, Color(1, 1, 1, 0.12), 1.0)
	PBDraw.text(self, text, rect, _font(), _fs(), fg, 0)
