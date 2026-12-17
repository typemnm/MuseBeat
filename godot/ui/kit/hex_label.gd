class_name PBHexLabel
extends Control
## 작은 육각 표식 + 자간 넓은 굵은 제목(웹 .panel-label, .set-group h3). 패널 안의 구역 제목.
##   var l := PBHexLabel.new("판정 분포")

var text: String = "":
	set(v):
		text = v
		update_minimum_size()
		queue_redraw()
var font_size: int = 13
var color: Color = PBTheme.TEXT_DIM


func _init(p_text: String = "", p_size: int = 13) -> void:
	text = p_text
	font_size = p_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _font() -> Font:
	return PBTheme.font_var(800, 1.5)


func _get_minimum_size() -> Vector2:
	return Vector2(float(font_size) + 10.0 + PBDraw.text_width(text, _font(), font_size), _font().get_height(font_size) + 2.0)


func _draw() -> void:
	var hs: float = float(font_size) * 0.95
	PBDraw.hex_mark(self, Rect2(0, (size.y - hs * 1.12) * 0.5, hs, hs * 1.12))
	PBDraw.text(self, text, Rect2(hs + 9.0, 0, size.x - hs - 9.0, size.y), _font(), font_size, color, -1)
