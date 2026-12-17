class_name PBChip
extends Control
## 알약 모양 정보 표시(웹 .chip). [b]…[/b] 부분은 밝고 굵게.
##   PBChip.new("BPM [b]128[/b]")               # 기본: 흐린 테두리·흐린 글자
##   PBChip.new("BPM [b]174[/b] · 수동", "warn") # 레몬색 경고
## kind: "" | "warn" | "ok" | "err" | "accent"(시안)
## 사용자 문자열에 [b]가 들어 있을 수 있으면 PBChip.plain(문자열)로 감싼다.

var text: String = "":
	set(v):
		text = v
		_parse()
var kind: String = "":
	set(v):
		kind = v
		queue_redraw()
var font_size: int = 13:
	set(v):
		font_size = v
		_parse()

var _segs: Array = []   # [[문자열, 굵게?]]


func _init(p_text: String = "", p_kind: String = "") -> void:
	text = p_text
	kind = p_kind
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


## [b] 표시를 무력화(사용자 문자열용)
static func plain(s: String) -> String:
	return s.replace("[b]", "[ b]").replace("[/b]", "[/ b]")


func _parse() -> void:
	_segs.clear()
	var rest: String = text
	while not rest.is_empty():
		var i: int = rest.find("[b]")
		if i < 0:
			_segs.append([rest, false])
			break
		if i > 0:
			_segs.append([rest.substr(0, i), false])
		rest = rest.substr(i + 3)
		var j: int = rest.find("[/b]")
		if j < 0:
			_segs.append([rest, true])
			break
		_segs.append([rest.substr(0, j), true])
		rest = rest.substr(j + 4)
	update_minimum_size()
	queue_redraw()


func _seg_font(bold: bool) -> Font:
	return PBTheme.font(700) if bold else PBTheme.font(500)


func _get_minimum_size() -> Vector2:
	var w: float = 0.0
	for s: Array in _segs:
		w += PBDraw.text_width(s[0], _seg_font(s[1]), font_size)
	return Vector2(ceilf(w) + 22.0, ceilf(PBTheme.font(500).get_height(font_size)) + 7.0)


func _colors() -> Array[Color]:
	# 테두리, 바탕, 글자, 굵은 글자
	match kind:
		"warn":
			return [Color(1.0, 0.894, 0.361, 0.55), Color(1.0, 0.894, 0.361, 0.07), PBTheme.LEMON, PBTheme.LEMON]
		"ok":
			return [Color(PBTheme.MINT, 0.55), Color(PBTheme.MINT, 0.07), PBTheme.MINT, PBTheme.MINT]
		"err":
			return [Color(PBTheme.MAGENTA, 0.6), Color(PBTheme.MAGENTA, 0.08), PBTheme.MAGENTA, PBTheme.MAGENTA]
		"accent":
			return [Color(PBTheme.CYAN, 0.55), Color(PBTheme.CYAN, 0.08), PBTheme.CYAN, PBTheme.TEXT]
		_:
			return [PBTheme.LINE, Color(1, 1, 1, 0.05), PBTheme.TEXT_DIM, PBTheme.TEXT]


func _draw() -> void:
	var c: Array[Color] = _colors()
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect.grow(-0.5), size.y * 0.5, 6)
	draw_colored_polygon(pts, c[1])
	PBDraw.outline(self, pts, c[0], 1.0)
	var x: float = 11.0
	var max_x: float = size.x - 11.0
	for s: Array in _segs:
		var f: Font = _seg_font(s[1])
		var w: float = PBDraw.text(self, s[0], Rect2(x, 0, maxf(1.0, max_x - x), size.y), f, font_size, c[3] if s[1] else c[2], -1)
		x += w
