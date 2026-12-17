extends Control
## 타이틀 화면(웹 #screen-title). 육각 보석 로고, PRISMA BEAT 글자, 메뉴(플레이 · 곡 추가 · 설정 · 종료),
## "Enter 또는 클릭으로 시작" 안내, 아래 줄의 라이브러리 곡 수와 버전.
## 키: ↑↓ 이동(돌기), Enter/Space 실행(포커스가 없으면 플레이), A = 곡 추가, Ctrl+Shift+K = 숨은 키트 갤러리.
## 곡 추가는 곡 선택 화면으로 가며 params {"action": "add"}를 넘긴다(곡 선택 화면이 파일 대화상자를 연다).

const GRAD_SHADER := """
shader_type canvas_item;
uniform sampler2D grad : repeat_enable, filter_linear;
uniform vec2 box_size = vec2(100.0, 100.0);
uniform vec2 dir = vec2(1.0, 0.0);
uniform float span = 1.0;
uniform float shift = 0.0;
varying vec2 lpos;
void vertex() {
	lpos = VERTEX;
}
void fragment() {
	vec2 p = lpos / box_size;
	float t = dot(p, dir) * span + shift;
	vec4 g = texture(grad, vec2(t, 0.5));
	float a = texture(TEXTURE, UV).a;
	COLOR = vec4(g.rgb, g.a * a * COLOR.a);
}
"""

var menu: VBoxContainer
var btn_play: PBButton
var btn_add: PBButton
var btn_settings: PBButton
var btn_quit: PBButton
var lib_label: Label
var version_label: Label
var gem: PBGem

var _hint: HBoxContainer
var _t: float = 0.0
var _word_b: _GradText


## 그라디언트를 입힌 큰 글자(웹 .logo-text). 글자 둘레에 은은한 빛.
class _GradText extends Control:
	var text: String
	var font: Font
	var font_size: int
	var glow: Color
	var mat: ShaderMaterial
	var _ink: Control

	func _init(p_text: String, p_font: Font, p_size: int, p_tex: Texture2D, p_dir: Vector2, p_span: float, p_glow: Color) -> void:
		text = p_text
		font = p_font
		font_size = p_size
		glow = p_glow
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sh: Shader = Shader.new()
		sh.code = GRAD_SHADER
		mat = ShaderMaterial.new()
		mat.shader = sh
		mat.set_shader_parameter("grad", p_tex)
		mat.set_shader_parameter("dir", p_dir)
		mat.set_shader_parameter("span", p_span)
		_ink = Control.new()
		_ink.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_ink.material = mat
		_ink.draw.connect(_draw_ink)
		add_child(_ink)

	func _get_minimum_size() -> Vector2:
		return Vector2(PBDraw.text_width(text, font, font_size) + font_size * 0.12, font.get_height(font_size))

	func set_shift(v: float) -> void:
		mat.set_shader_parameter("shift", v)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED and _ink != null:
			_ink.size = size
			mat.set_shader_parameter("box_size", size)
			_ink.queue_redraw()

	func _baseline() -> Vector2:
		return Vector2(font_size * 0.04, (size.y - font.get_height(font_size)) * 0.5 + font.get_ascent(font_size))

	func _draw() -> void:
		# 빛(drop-shadow를 굵은 외곽선 몇 겹으로 흉내)
		var p: Vector2 = _baseline() + Vector2(0, 4)
		for i in 3:
			var w: int = [26, 16, 8][i]
			var a: float = [0.05, 0.08, 0.12][i]
			draw_string_outline(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, w, Color(glow, glow.a * a / 0.45))

	func _draw_ink() -> void:
		_ink.draw_string(font, _baseline(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var col: VBoxContainer = PBKit.vbox(0)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(PBKit.margin(col, 0, 0, 0, 34))

	gem = PBGem.new("logo")
	gem.custom_minimum_size = Vector2(184, 184)
	gem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(gem)

	# 글자(웹 .logo-text: 5.4rem, 900, 기울임, 자간 0.08em)
	var word: HBoxContainer = PBKit.hbox(10)
	word.alignment = BoxContainer.ALIGNMENT_CENTER
	word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(PBKit.margin(word, 0, 10, 0, 0))
	var lf: Font = PBTheme.font_var(900, 7.0, 0.2)
	var tex_a: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([Color.WHITE, Color("#dfe6ff"), Color("#a9b6ff")]), PackedFloat32Array([0.0, 0.55, 1.0]), 90.0)
	var word_a: _GradText = _GradText.new("PRISMA", lf, 86, tex_a, Vector2(0, 1), 1.0, Color(PBTheme.VIOLET, 0.45))
	word_a.name = "WordPrisma"
	word.add_child(word_a)
	var tex_b: GradientTexture2D = PBDraw.linear_texture(PackedColorArray([PBTheme.CYAN, PBTheme.MINT, PBTheme.LEMON, PBTheme.MAGENTA, PBTheme.VIOLET, PBTheme.CYAN]),
		PackedFloat32Array([0.0, 0.15, 0.25, 0.375, 0.5, 1.0]), 90.0)
	_word_b = _GradText.new("BEAT", lf, 86, tex_b, Vector2(0.97, 0.26), 0.5, Color(PBTheme.MAGENTA, 0.35))
	_word_b.name = "WordBeat"
	word.add_child(_word_b)

	var sub: Label = PBKit.label("밤하늘의 프리즘을 두드리는 6레인 리듬", 15, PBTheme.TEXT_DIM, 500)
	sub.add_theme_font_override("font", PBTheme.font_var(500, 4.8))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(PBKit.margin(sub, 0, 14, 0, 0))

	menu = PBKit.vbox(13)
	menu.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(PBKit.margin(menu, 0, 36, 0, 0))
	btn_play = _menu_button("플레이", "primary", "play", _on_play)
	btn_add = _menu_button("곡 추가", "normal", "plus", _on_add)
	btn_settings = _menu_button("설정", "normal", "gear", _on_settings)
	btn_quit = _menu_button("종료", "normal", "exit", _on_quit)
	btn_quit.press_sfx = "uiBack"

	_hint = PBKit.hbox(6)
	_hint.alignment = BoxContainer.ALIGNMENT_CENTER
	_hint.add_child(PBKbd.new("Enter", 11))
	_hint.add_child(PBKit.label("또는 클릭으로 시작", 14, PBTheme.TEXT_DIM, 500))
	col.add_child(PBKit.margin(_hint, 0, 34, 0, 0))

	# 아래 줄(웹 .title-foot)
	var foot: HBoxContainer = PBKit.hbox(20)
	foot.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	foot.offset_left = 32
	foot.offset_right = -32
	foot.offset_top = -44
	foot.offset_bottom = -14
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(foot)
	lib_label = PBKit.label("라이브러리 불러오는 중…", 13, PBTheme.TEXT_FAINT, 500)
	lib_label.add_theme_font_override("font", PBTheme.font_var(500, 0.8))
	lib_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lib_label.size_flags_vertical = Control.SIZE_SHRINK_END
	foot.add_child(lib_label)
	version_label = PBKit.label("PRISMA BEAT · v" + _version(), 13, PBTheme.TEXT_FAINT, 500)
	version_label.add_theme_font_override("font", PBTheme.font_var(500, 0.8))
	version_label.size_flags_vertical = Control.SIZE_SHRINK_END
	foot.add_child(version_label)


func _menu_button(label: String, kind: String, icon: String, cb: Callable) -> PBButton:
	var b: PBButton = PBButton.new(label, kind, "big", icon)
	b.align = -1
	b.min_width = 240.0
	b.pressed.connect(cb)
	menu.add_child(b)
	return b


static func _version() -> String:
	var v: String = str(ProjectSettings.get_setting("application/config/version", ""))
	return v if not v.is_empty() else "1.0"


func enter(_params: Dictionary) -> void:
	update_library_count()
	_focus_first.call_deferred()


func leave() -> void:
	pass


func _focus_first() -> void:
	if is_visible_in_tree() and PBKit.top_modal() == null:
		btn_play.grab_focus()


## 아래 줄의 라이브러리 곡 수를 다시 센다(웹 updateTitleCount).
func update_library_count() -> void:
	var n: int = 0
	var storage: Node = get_node_or_null("/root/Storage")
	if storage != null and storage.has_method("list_songs"):
		n = (storage.call("list_songs") as Array).size()
	lib_label.text = "라이브러리 %d곡" % n if n > 0 else "라이브러리가 비어 있어요 · 음원 파일을 끌어다 놓아 시작하세요"


func _process(delta: float) -> void:
	_t += delta
	# 안내 깜빡임(웹 blink 2.4초, 0.35↔1)
	_hint.modulate.a = lerpf(0.35, 1.0, 0.5 - 0.5 * cos(_t * TAU / 2.4))
	# BEAT 글자 색이 흐름(웹 hueSlide 6초)
	_word_b.set_shift(-fmod(_t / 6.0, 1.0))


func screen_input(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or not ev.pressed:
		return false
	if ev.ctrl_pressed and ev.shift_pressed and ev.physical_keycode == KEY_K:
		_router_go("kit_gallery", {}, "fwd")
		return true
	if PBNav.handle_key(event, menu, {"wrap": true, "on_enter": _on_play_key, "tab": false}):
		return true
	if ev.physical_keycode == KEY_A and not ev.echo and not ev.ctrl_pressed and not ev.alt_pressed:
		PBKit.sfx("uiSelect")
		_on_add()
		return true
	return false


func _router_go(screen_name: String, params: Dictionary, dir: String = "fwd") -> void:
	var r: Node = PBKit.router()
	if r != null:
		r.call("go", screen_name, params, dir)


func _on_play_key() -> void:
	PBKit.sfx("uiSelect")
	_on_play()


func _on_play() -> void:
	_router_go("select", {})


func _on_add() -> void:
	_router_go("select", {"action": "add"})


func _on_settings() -> void:
	_router_go("settings", {"from": "title"})


func _on_quit() -> void:
	var ae: Node = get_node_or_null(^"/root/AudioEngine")
	if ae != null and ae.has_method(&"request_quit"):
		ae.call(&"request_quit")    # 설정 저장·작업 정리 알림 → 소리 정리 → 종료
		return
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	get_tree().quit()
