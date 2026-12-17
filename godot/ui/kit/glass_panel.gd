class_name PBGlassPanel
extends PanelContainer
## 글래스 패널(웹 .glass): 반투명 남색 채움 + 위에서 비스듬히 내려오는 옅은 광택 + 1px 밝은 테두리 + 16px 둥근 모서리
## + 아래 그림자 + 안쪽 위 하이라이트 선. 실제 배경 흐림은 쓰지 않는다(반투명만으로 충분하고 싸다).
##   var p := PBGlassPanel.new()            # 기본 여백 24/20
##   p.set_padding(28, 24, 28, 22)          # 왼, 위, 오른, 아래
##   p.add_child(내용)
## variant: "glass"(기본) | "modal"(더 진함) | "shade"(패널 안의 어두운 상자, 광택 없음)

var variant: String = "glass":
	set(v):
		variant = v
		_apply()
var radius: int = PBTheme.RADIUS:
	set(v):
		radius = v
		_apply()

var _pad: Array[float] = [24.0, 20.0, 24.0, 20.0]


func _init(p_variant: String = "glass") -> void:
	variant = p_variant
	mouse_filter = Control.MOUSE_FILTER_STOP


func set_padding(l: float, t: float, r: float, b: float) -> PBGlassPanel:
	_pad = [l, t, r, b]
	_apply()
	return self


func _apply() -> void:
	var sb: StyleBoxFlat
	match variant:
		"modal":
			sb = PBTheme.modal_style()
			sb.set_corner_radius_all(radius)
		"shade":
			sb = PBTheme.shade_style(radius)
		_:
			sb = PBTheme.glass_style(radius)
	PBTheme.with_margins(sb, _pad[0], _pad[1], _pad[2], _pad[3])
	add_theme_stylebox_override("panel", sb)
	queue_redraw()


func _draw() -> void:
	if variant == "shade":
		return
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	var pts: PackedVector2Array = PBDraw.rounded_rect_points(rect.grow(-1.0), float(radius) - 1.0)
	# 광택: 155deg, 흰 9.5% → 2.5%(60%) → 바이올렛 5%
	var tex: GradientTexture2D = PBDraw.linear_texture(
		PackedColorArray([Color(1, 1, 1, 0.095), Color(1, 1, 1, 0.025), Color(0.54, 0.49, 1.0, 0.05)]),
		PackedFloat32Array([0.0, 0.6, 1.0]), 155.0)
	PBDraw.fill_poly_tex(self, pts, rect, tex)
	# 안쪽 위 하이라이트(inset 0 1px 0 rgba(255,255,255,.14))
	var r: float = float(radius)
	draw_line(Vector2(r, 1.5), Vector2(size.x - r, 1.5), Color(1, 1, 1, 0.14), 1.0, true)
