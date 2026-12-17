extends Control
## 카드 오른쪽의 난이도 레벨 칩(웹 .lv-chip): 난이도 색 테두리·옅은 바탕, 위에 작은 "NORMAL", 아래 큰 레벨 숫자.
##   const LvChip := preload("res://ui/select/lv_chip.gd")
##   var c: LvChip = LvChip.new(); c.set_value("normal", 12)    # 레벨이 없으면 null → "-"

var diff: String = "normal"
var level: Variant = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(62, 45)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func set_value(d: String, lv: Variant) -> void:
	diff = d
	level = lv
	queue_redraw()


func _draw() -> void:
	var dc: Color = PBTheme.DIFF_COLORS.get(diff, PBTheme.CYAN)
	var rect: Rect2 = Rect2(Vector2.ZERO, size).grow(-0.5)
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect, 10.0)
	draw_colored_polygon(pts, Color(dc, 0.16))
	PBDraw.outline(self, pts, Color(dc, 0.7), 1.0)
	var small: Font = PBTheme.font_var(800, 0.6)
	PBDraw.text(self, str(PBUtil.DIFF_LABEL.get(diff, diff.to_upper())), Rect2(2, 5, size.x - 4, 12), small, 9, dc, 0)
	var lv_text: String = "-" if level == null else str(level)
	PBDraw.text(self, lv_text, Rect2(2, 17, size.x - 4, size.y - 21), PBTheme.font(800), 18, PBTheme.TEXT, 0)
