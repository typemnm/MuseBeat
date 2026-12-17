class_name PBKbd
extends Control
## 키 모양 표시(웹 <kbd>). 키 힌트 바, 안내 문구 안에서 쓴다.
##   var k := PBKbd.new("Enter")      # 기본 글자 크기 11

var key_text: String = "":
	set(v):
		key_text = v
		update_minimum_size()
		queue_redraw()
var font_size: int = 11:
	set(v):
		font_size = v
		update_minimum_size()
		queue_redraw()


func _init(p_text: String = "", p_size: int = 11) -> void:
	key_text = p_text
	font_size = p_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _get_minimum_size() -> Vector2:
	var w: float = PBDraw.text_width(key_text, PBTheme.font(600), font_size) + 12.0
	return Vector2(maxf(w, float(font_size) * 1.9), float(font_size) * 1.75)


func _draw() -> void:
	draw_kbd(self, Rect2(Vector2.ZERO, size), key_text, font_size, PBTheme.TEXT, false)


## 아무 CanvasItem의 _draw 안에서 키 모양을 그린다. on_light: 밝은 바탕(주 버튼) 위.
static func draw_kbd(ci: CanvasItem, rect: Rect2, s: String, fs: int, color: Color, on_light: bool) -> void:
	var bg: Color = Color(0.043, 0.063, 0.15, 0.12) if on_light else Color(1, 1, 1, 0.06)
	var border: Color = Color(0.043, 0.063, 0.15, 0.45) if on_light else PBTheme.LINE_STRONG
	var r: Rect2 = rect.grow_side(SIDE_BOTTOM, -1.0)
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(r, 5.0, 4)
	ci.draw_colored_polygon(pts, bg)
	PBDraw.outline(ci, pts, border, 1.0)
	# 아래쪽 두꺼운 테두리(눌리는 키 느낌)
	ci.draw_line(Vector2(r.position.x + 4.0, r.end.y + 0.5), Vector2(r.end.x - 4.0, r.end.y + 0.5), border, 1.5, true)
	PBDraw.text(ci, s, r, PBTheme.font(600), fs, color, 0)
