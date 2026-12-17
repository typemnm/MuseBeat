extends Control
## 랭크 글자(웹 .rk-SS … .rk-D, .mini-rank, .best-rank): 굵은 기울임 글자에 랭크별 그라디언트를 입힌다.
##   const RankText := preload("res://ui/select/rank_text.gd")
##   var r: RankText = RankText.new("SS", 21)      # 빈 문자열이면 흐린 "-"
## SS = 무지개(100°), S = 레몬, A = 시안, B = 민트, C = 바이올렛(위→아래), D = 회색.

const SHADER_CODE := """
shader_type canvas_item;
uniform sampler2D grad : filter_linear, repeat_disable;
uniform vec2 box_size = vec2(100.0, 100.0);
uniform vec2 dir = vec2(0.0, 1.0);
varying vec2 lpos;
void vertex() {
	lpos = VERTEX;
}
void fragment() {
	vec2 p = lpos / max(box_size, vec2(1.0)) - vec2(0.5);
	float span = 0.5 * (abs(dir.x) + abs(dir.y));
	float t = clamp(dot(p, dir) / max(span, 0.0001) * 0.5 + 0.5, 0.0, 1.0);
	vec4 g = texture(grad, vec2(t, 0.5));
	float a = texture(TEXTURE, UV).a;
	COLOR = vec4(g.rgb, g.a * a * COLOR.a);
}
"""

static var _shader: Shader = null
static var _grads: Dictionary = {}

var rank: String = "":
	set(v):
		rank = v
		_apply()
var font_size: int = 21:
	set(v):
		font_size = v
		_apply()
## 기록이 없을 때 "-"를 흐리게(웹 .mini-rank.none: 보통 굵기, 기울이지 않음)
var none_size: int = 14
var align: int = 0

var _mat: ShaderMaterial


func _init(p_rank: String = "", p_size: int = 21) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_mat = ShaderMaterial.new()
	_mat.shader = _get_shader()
	font_size = p_size
	rank = p_rank


static func _get_shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER_CODE
	return _shader


static func _grad(r: String) -> GradientTexture1D:
	if _grads.has(r):
		return _grads[r]
	var cols: PackedColorArray
	match r:
		"SS":
			cols = PackedColorArray([PBTheme.CYAN, PBTheme.MINT, PBTheme.LEMON, PBTheme.MAGENTA, PBTheme.VIOLET])
		"S":
			cols = PackedColorArray([Color("#fffbe0"), PBTheme.LEMON])
		"A":
			cols = PackedColorArray([Color("#e2fbff"), PBTheme.CYAN])
		"B":
			cols = PackedColorArray([Color("#e8fff2"), PBTheme.MINT])
		"C":
			cols = PackedColorArray([Color("#ebe8ff"), PBTheme.VIOLET])
		_:
			cols = PackedColorArray([PBTheme.RANK_D, PBTheme.RANK_D])
	var g: Gradient = Gradient.new()
	var offs: PackedFloat32Array = PackedFloat32Array()
	for i in cols.size():
		offs.append(float(i) / float(cols.size() - 1))
	g.offsets = offs
	g.colors = cols
	var tex: GradientTexture1D = GradientTexture1D.new()
	tex.gradient = g
	tex.width = 128
	_grads[r] = tex
	return tex


func _font() -> Font:
	if rank.is_empty():
		return PBTheme.font(600)
	return PBTheme.font_var(900, 0.0, 0.2)


func _text() -> String:
	return rank if not rank.is_empty() else "-"


func _size() -> int:
	return font_size if not rank.is_empty() else none_size


func _apply() -> void:
	if _mat == null:
		return
	material = _mat if not rank.is_empty() else null
	if not rank.is_empty():
		_mat.set_shader_parameter("grad", _grad(rank))
		var dir: Vector2 = Vector2(0, 1)
		if rank == "SS":
			var a: float = deg_to_rad(100.0)
			dir = Vector2(sin(a), -cos(a))
		_mat.set_shader_parameter("dir", dir)
	_mat.set_shader_parameter("box_size", size)
	update_minimum_size()
	queue_redraw()


func _get_minimum_size() -> Vector2:
	var f: Font = _font()
	return Vector2(ceilf(PBDraw.text_width(_text(), f, _size()) + float(_size()) * 0.25), ceilf(f.get_height(_size())))


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _mat != null:
		_mat.set_shader_parameter("box_size", size)


func _draw() -> void:
	var col: Color = Color.WHITE if not rank.is_empty() else PBTheme.TEXT_FAINT
	PBDraw.text(self, _text(), Rect2(Vector2.ZERO, size), _font(), _size(), col, align)
