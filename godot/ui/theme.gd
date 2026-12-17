class_name PBTheme
extends RefCounted
## PRISMA BEAT UI의 디자인 값을 한곳에 모은다(SPEC.md 4절, 웹 css/style.css의 :root).
## 팔레트·글꼴·크기·StyleBox와 코드로 만든 Theme 리소스. 라우터가 자기와 루트 창에 theme()을 건다.
## 크기는 1600×900 캔버스 기준 px(웹의 1rem ≈ 16px). stretch가 canvas_items라 창 크기와 상관없이 글자가 선명하다.

# ---------------------------------------------------------------- 팔레트
const BG0 := Color("#0b1026")
const BG_MID := Color("#121646")
const BG1 := Color("#1a1446")
const CYAN := Color("#4de8ff")
const MAGENTA := Color("#ff5fa8")
const LEMON := Color("#ffe45c")
const VIOLET := Color("#8a7dff")
const MINT := Color("#7dffb8")
const TEXT := Color("#eef3ff")
const TEXT_DIM := Color(0.933, 0.953, 1.0, 0.62)
const TEXT_FAINT := Color(0.933, 0.953, 1.0, 0.38)
const LINE := Color(1, 1, 1, 0.16)
const LINE_STRONG := Color(1, 1, 1, 0.32)
const INK := Color("#0b1026")          ## 밝은 바탕(주 버튼·리본·배지) 위의 글자색
const SHADE := Color(0.02, 0.03, 0.11, 0.35)   ## 패널 안의 어두운 상자(rgba(5,8,28,.35))
const RANK_D := Color("#8d93b5")

## 난이도 색(웹 --c-easy 등)
const DIFF_COLORS := {"easy": MINT, "normal": CYAN, "hard": MAGENTA, "expert": VIOLET}
## 판정 색(SPEC 4절)
const JUDGE_COLORS := {"perfect": LEMON, "great": CYAN, "good": MINT, "miss": Color("#8d93b5")}

# ---------------------------------------------------------------- 크기
const REM := 16.0                       ## 웹 1rem
const RADIUS := 16                      ## 글래스 패널 둥근 모서리
const FONT_SIZE := 16                   ## 기본 글자 크기
const FS_XS := 11
const FS_SM := 13
const FS_MD := 16
const FS_LG := 20
const FS_XL := 28
const SCREEN_PAD := 38.0                ## 화면 좌우 여백(웹 2.4rem)
const TRANSITION_SEC := 0.25            ## 화면 전환(SPEC 4절 250ms)
const SLIDE_PX := 56.0                  ## 화면 전환 이동 거리

## 글꼴 이름 순서(PORT_SPEC 0절)
const FONT_NAMES: PackedStringArray = ["Pretendard", "Noto Sans KR", "Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR", "sans-serif"]

## 글래스 패널의 실제 배경 흐림(셰이더)을 쓸지. 기본은 끔(반투명 채움만으로 충분하고 저사양에서 싸다).
static var blur_enabled: bool = false

static var _fonts: Dictionary = {}
static var _theme: Theme = null


# ---------------------------------------------------------------- 글꼴
## 굵기별 SystemFont(캐시). weight: 400(보통), 500, 600, 700, 800, 900.
static func font(weight: int = 400) -> Font:
	var key: String = "w%d" % weight
	if _fonts.has(key):
		return _fonts[key]
	var f: SystemFont = SystemFont.new()
	f.font_names = FONT_NAMES
	f.font_weight = weight
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	f.hinting = TextServer.HINTING_LIGHT
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	f.allow_system_fallback = true
	_fonts[key] = f
	return f


## 자간(px)·기울임을 준 글꼴(캐시). spacing은 글자마다 더하는 px, slant는 기울기(0.2 ≈ 11°).
static func font_var(weight: int, spacing: float = 0.0, slant: float = 0.0, embolden: float = 0.0) -> Font:
	var key: String = "v%d_%.2f_%.2f_%.2f" % [weight, spacing, slant, embolden]
	if _fonts.has(key):
		return _fonts[key]
	var fv: FontVariation = FontVariation.new()
	fv.base_font = font(weight)
	fv.spacing_glyph = int(round(spacing))
	if slant != 0.0:
		# FreeType 행렬 순서라 x_axis.y가 가로 기울임이다(문서의 italic 예: Transform2D(1, slant, 0, 1, 0, 0)).
		fv.variation_transform = Transform2D(Vector2(1, slant), Vector2(0, 1), Vector2.ZERO)
	if embolden != 0.0:
		fv.variation_embolden = embolden
	_fonts[key] = fv
	return fv


# ---------------------------------------------------------------- StyleBox
## 둥근 사각형 StyleBoxFlat.
static func box(bg: Color, radius: int = 12, border: Color = Color(0, 0, 0, 0), border_w: int = 0) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.anti_aliasing = true
	sb.anti_aliasing_size = 0.8
	if border_w > 0:
		sb.border_color = border
		sb.set_border_width_all(border_w)
	return sb


## 글래스 패널(반투명 채움, 1px 밝은 테두리, 16px 둥근 모서리, 아래로 깔리는 그림자).
## 위쪽 광택과 안쪽 하이라이트 선은 PBGlassPanel이 _draw로 더한다.
static func glass_style(radius: int = RADIUS, fill_alpha: float = 0.42, shadow: bool = true) -> StyleBoxFlat:
	var sb: StyleBoxFlat = box(Color(0.055, 0.07, 0.2, fill_alpha), radius, LINE, 1)
	if shadow:
		sb.shadow_color = Color(0.008, 0.012, 0.07, 0.45)
		sb.shadow_size = 26
		sb.shadow_offset = Vector2(0, 14)
	return sb


## 모달 패널(더 진한 글래스)
static func modal_style() -> StyleBoxFlat:
	var sb: StyleBoxFlat = glass_style(RADIUS, 0.9, true)
	sb.bg_color = Color(0.063, 0.078, 0.227, 0.9)
	sb.border_color = Color(1, 1, 1, 0.2)
	return sb


## 패널 안의 어두운 상자(작업 목록 한 줄, 기록 상자 등)
static func shade_style(radius: int = 12) -> StyleBoxFlat:
	return box(Color(0.02, 0.03, 0.11, 0.4), radius, Color(1, 1, 1, 0.08), 1)


## 바깥으로 번지는 빛(포커스 테두리 등). 가운데는 비우고 테두리와 부드러운 그림자만 그린다.
static func glow_style(color: Color, radius: int = 12, spread: int = 11, alpha: float = 0.45) -> StyleBoxFlat:
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.draw_center = false
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.border_color = color
	sb.set_border_width_all(1)
	sb.shadow_color = Color(color, alpha)
	sb.shadow_size = spread
	sb.anti_aliasing = true
	return sb


static func with_margins(sb: StyleBox, l: float, t: float, r: float, b: float) -> StyleBox:
	sb.content_margin_left = l
	sb.content_margin_top = t
	sb.content_margin_right = r
	sb.content_margin_bottom = b
	return sb


# ---------------------------------------------------------------- 움직임
## 웹 --ease-out cubic-bezier(.2,.8,.2,1)
static func ease_out(t: float) -> float:
	return _bezier(clampf(t, 0.0, 1.0), 0.2, 0.8, 0.2, 1.0)


## 웹 --ease-back cubic-bezier(.3,1.6,.5,1)(살짝 튀어나왔다 돌아옴)
static func ease_back(t: float) -> float:
	return _bezier(clampf(t, 0.0, 1.0), 0.3, 1.6, 0.5, 1.0)


static func _bezier(x: float, x1: float, y1: float, x2: float, y2: float) -> float:
	if x <= 0.0:
		return 0.0
	if x >= 1.0:
		return 1.0
	# x(s) = x를 뉴턴법으로 풀고 y(s)를 돌려준다
	var s: float = x
	for i in 8:
		var xs: float = 3.0 * (1.0 - s) * (1.0 - s) * s * x1 + 3.0 * (1.0 - s) * s * s * x2 + s * s * s - x
		var dx: float = 3.0 * (1.0 - s) * (1.0 - s) * x1 + 6.0 * (1.0 - s) * s * (x2 - x1) + 3.0 * s * s * (1.0 - x2)
		if absf(dx) < 1e-6:
			break
		s = clampf(s - xs / dx, 0.0, 1.0)
	return 3.0 * (1.0 - s) * (1.0 - s) * s * y1 + 3.0 * (1.0 - s) * s * s * y2 + s * s * s


# ---------------------------------------------------------------- BBCode 도우미
## 사용자 문자열(곡 제목 등)을 RichTextLabel BBCode에 넣기 전에 '['를 이스케이프한다.
static func esc(s: String) -> String:
	return s.replace("[", "[lb]")


## 강조(웹 <strong>/<b>): 밝은 글자색 + 굵게. s는 이스케이프하지 않으므로 사용자 문자열은 esc()를 먼저.
static func strong(s: String, color: Color = TEXT) -> String:
	return "[color=#%s][b]%s[/b][/color]" % [color.to_html(true), s]


## 작은 보조 글자(웹 <small>)
static func small(s: String, size: int = FS_XS, color: Color = TEXT_DIM) -> String:
	return "[font_size=%d][color=#%s]%s[/color][/font_size]" % [size, color.to_html(true), s]


static func colored(s: String, color: Color) -> String:
	return "[color=#%s]%s[/color]" % [color.to_html(true), s]


# ---------------------------------------------------------------- Theme
## 라우터 루트(와 루트 창)에 거는 Theme. 처음 부를 때 한 번 만든다.
static func theme() -> Theme:
	if _theme != null:
		return _theme
	var t: Theme = Theme.new()
	t.default_font = font(500)
	t.default_font_size = FONT_SIZE
	var empty: StyleBoxEmpty = StyleBoxEmpty.new()

	# Label / RichTextLabel
	t.set_color("font_color", "Label", TEXT)
	t.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0))
	t.set_constant("line_spacing", "Label", 3)
	t.set_color("default_color", "RichTextLabel", TEXT_DIM)
	t.set_font("normal_font", "RichTextLabel", font(500))
	t.set_font("bold_font", "RichTextLabel", font(800))
	t.set_font("italics_font", "RichTextLabel", font_var(500, 0.0, 0.2))
	t.set_font("bold_italics_font", "RichTextLabel", font_var(800, 0.0, 0.2))
	t.set_font_size("normal_font_size", "RichTextLabel", FONT_SIZE)
	t.set_font_size("bold_font_size", "RichTextLabel", FONT_SIZE)
	t.set_constant("line_separation", "RichTextLabel", 6)
	t.set_stylebox("normal", "RichTextLabel", empty)
	t.set_stylebox("focus", "RichTextLabel", empty)

	# Button(코드 기본 Button을 쓰는 곳 — 키트는 PBButton을 쓴다)
	var bn: StyleBoxFlat = box(Color(1, 1, 1, 0.08), 12, LINE_STRONG, 1)
	with_margins(bn, 18, 9, 18, 9)
	var bh: StyleBoxFlat = bn.duplicate()
	bh.border_color = Color(1, 1, 1, 0.55)
	bh.bg_color = Color(1, 1, 1, 0.12)
	var bf: StyleBoxFlat = glow_style(CYAN, 12)
	t.set_stylebox("normal", "Button", bn)
	t.set_stylebox("hover", "Button", bh)
	t.set_stylebox("pressed", "Button", bh)
	t.set_stylebox("hover_pressed", "Button", bh)
	t.set_stylebox("disabled", "Button", bn)
	t.set_stylebox("focus", "Button", bf)
	for c: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		t.set_color(c, "Button", TEXT)
	t.set_color("font_disabled_color", "Button", TEXT_FAINT)
	t.set_font("font", "Button", font(700))

	# LineEdit (웹 .field input)
	var le: StyleBoxFlat = box(Color(0.02, 0.03, 0.11, 0.5), 10, LINE_STRONG, 1)
	with_margins(le, 14, 10, 14, 10)
	var lef: StyleBoxFlat = le.duplicate()
	lef.border_color = CYAN
	lef.shadow_color = Color(CYAN, 0.3)
	lef.shadow_size = 8
	t.set_stylebox("normal", "LineEdit", le)
	t.set_stylebox("focus", "LineEdit", lef)
	t.set_stylebox("read_only", "LineEdit", le)
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	t.set_color("caret_color", "LineEdit", CYAN)
	t.set_color("selection_color", "LineEdit", Color(CYAN, 0.35))
	t.set_color("font_selected_color", "LineEdit", TEXT)
	t.set_color("clear_button_color", "LineEdit", TEXT_DIM)
	t.set_font_size("font_size", "LineEdit", FONT_SIZE)
	t.set_constant("caret_width", "LineEdit", 2)

	# 스크롤바(얇고 은은하게)
	for sbn: String in ["VScrollBar", "HScrollBar"]:
		var track: StyleBoxFlat = box(Color(1, 1, 1, 0.03), 4)
		with_margins(track, 2, 2, 2, 2)
		var grab: StyleBoxFlat = box(Color(1, 1, 1, 0.2), 4)
		var grab_h: StyleBoxFlat = box(Color(1, 1, 1, 0.32), 4)
		t.set_stylebox("scroll", sbn, track)
		t.set_stylebox("scroll_focus", sbn, track)
		t.set_stylebox("grabber", sbn, grab)
		t.set_stylebox("grabber_highlight", sbn, grab_h)
		t.set_stylebox("grabber_pressed", sbn, grab_h)
	t.set_stylebox("panel", "ScrollContainer", empty)
	t.set_stylebox("focus", "ScrollContainer", empty)

	# 패널
	t.set_stylebox("panel", "PanelContainer", glass_style())
	t.set_stylebox("panel", "Panel", glass_style())

	# 툴팁
	var tip: StyleBoxFlat = box(Color(0.07, 0.086, 0.235, 0.95), 8, LINE_STRONG, 1)
	with_margins(tip, 10, 6, 10, 6)
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", TEXT)

	# 파일 대화상자 대체(FileDialog) 등 내장 창·목록
	var win: StyleBoxFlat = modal_style()
	win.expand_margin_top = 34
	with_margins(win, 8, 8, 8, 8)
	t.set_stylebox("embedded_border", "Window", win)
	t.set_stylebox("embedded_unfocused_border", "Window", win)
	t.set_color("title_color", "Window", TEXT)
	t.set_font("title_font", "Window", font(800))
	t.set_font_size("title_font_size", "Window", FS_MD)
	t.set_constant("title_height", "Window", 34)
	t.set_stylebox("panel", "AcceptDialog", empty)
	t.set_stylebox("panel", "Tree", box(Color(0.02, 0.03, 0.11, 0.5), 8, LINE, 1))
	t.set_stylebox("focus", "Tree", box(Color(0, 0, 0, 0), 8, Color(CYAN, 0.6), 1))
	t.set_color("font_color", "Tree", TEXT)
	t.set_color("font_selected_color", "Tree", TEXT)
	t.set_stylebox("selected", "Tree", box(Color(CYAN, 0.22), 6))
	t.set_stylebox("selected_focus", "Tree", box(Color(CYAN, 0.3), 6))
	t.set_stylebox("cursor", "Tree", box(Color(0, 0, 0, 0), 6, Color(CYAN, 0.5), 1))
	t.set_stylebox("cursor_unfocused", "Tree", box(Color(0, 0, 0, 0), 6, Color(1, 1, 1, 0.2), 1))
	t.set_stylebox("panel", "ItemList", box(Color(0.02, 0.03, 0.11, 0.5), 8, LINE, 1))
	t.set_color("font_color", "ItemList", TEXT)
	var opt: StyleBoxFlat = bn.duplicate()
	with_margins(opt, 12, 6, 12, 6)
	t.set_stylebox("normal", "OptionButton", opt)
	t.set_stylebox("hover", "OptionButton", bh)
	t.set_stylebox("pressed", "OptionButton", bh)
	t.set_stylebox("focus", "OptionButton", bf)
	t.set_color("font_color", "OptionButton", TEXT)
	var pm: StyleBoxFlat = box(Color(0.07, 0.086, 0.235, 0.98), 10, LINE_STRONG, 1)
	with_margins(pm, 6, 6, 6, 6)
	t.set_stylebox("panel", "PopupMenu", pm)
	t.set_stylebox("hover", "PopupMenu", box(Color(CYAN, 0.2), 6))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", TEXT)
	_theme = t
	return t
