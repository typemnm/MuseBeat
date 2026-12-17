extends Control
## 결과 화면(웹 #screen-result, showResult/resultAction/resultKey).
## params: {songId, difficulty, result: PBJudge.build_result(), newBest: bool, previous: 이전 최고 기록 | null, autoplay: bool}
## 왼쪽: 표지·제목·아티스트·난이도/BPM 칩. 가운데: 랭크(1.45초에 등장, 빛살·고리) + 점수(0.25초부터 1.15초 동안 올라감)
## + 배지(2초: ALL PERFECT / FULL COMBO, NEW RECORD(+차이) / AUTO PLAY · 기록 미저장, 이전 최고). 오른쪽: 판정 분포 막대 + 플레이 기록.
## 키: R = 다시하기, Esc/Backspace = 곡 선택, Enter = 포커스된 버튼(처음에는 "곡 선택"), ←→ 버튼 이동. 효과음: result, rankUp(A 이상) / uiSelect.

const Jacket := preload("res://ui/select/jacket.gd")
const RankText := preload("res://ui/select/rank_text.gd")

const RANK_ORDER: Array[String] = ["D", "C", "B", "A", "S", "SS"]
const JUDGES: Array = [
	["perfect", "PERFECT", Color("#ffe45c")],
	["great", "GREAT", Color("#4de8ff")],
	["good", "GOOD", Color("#7dffb8")],
	["miss", "MISS", Color("#8d93b5")],
]
const T_BARS := 0.2
const T_BAR_STEP := 0.09
const BAR_DUR := 0.9
const T_SCORE := 0.25
const SCORE_DUR := 1.15
const T_RANK := 1.45
const RANK_DUR := 0.72
const T_BADGES := 2.0
const BADGE_STEP := 0.14
const BADGE_DUR := 0.42
const T_FOCUS := 0.3

var top_bar: PBTopBar
var jacket: Jacket
var title_label: Label
var artist_label: Label
var chips: HFlowContainer
var rank_stage: _RankStage
var rank_text: RankText
var score_label: Label
var badges_box: HFlowContainer
var prev_label: Label
var bars: Array[_Bar] = []
var bar_counts: Array[Label] = []
var stat_values: Array[RichTextLabel] = []
var btn_retry: PBButton
var btn_back: PBButton

var song_id: String = ""
var difficulty: String = "normal"
var result: Dictionary = {}
var rank: String = "D"
var target_score: int = 0
var autoplay: bool = false
var new_best: bool = false
var previous: Variant = null
var badge_texts: Array[String] = []

var _t: float = 0.0
var _running: bool = false
var _rank_shown: bool = false
var _badges_shown: bool = false
var _focused: bool = false
var _badge_nodes: Array[PBBadge] = []


## 판정 막대 한 줄의 막대(웹 .jb-track/.jb-fill)
class _Bar extends Control:
	var color: Color = Color.WHITE
	var frac: float = 0.0       ## 지금 채움(0..1)
	var target: float = 0.0     ## 최종 채움

	func _init(c: Color) -> void:
		color = c
		custom_minimum_size = Vector2(60, 13)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r: Rect2 = Rect2(Vector2.ZERO, size)
		draw_colored_polygon(PBDraw.rounded_rect_points(r, size.y * 0.5, 6), Color(1, 1, 1, 0.08))
		var w: float = size.x * clampf(frac, 0.0, 1.0)
		if w < 0.5:
			return
		var fr: Rect2 = Rect2(0, 0, maxf(w, minf(size.y, w)), size.y)
		# 빛(box-shadow 0 0 12px currentColor)
		for i in 3:
			var g: float = 2.0 + float(i) * 3.0
			draw_colored_polygon(PBDraw.rounded_rect_points(fr.grow(g), size.y * 0.5 + g, 6), Color(color, 0.09 - float(i) * 0.025))
		draw_colored_polygon(PBDraw.rounded_rect_points(fr, size.y * 0.5, 6), color)


## 랭크 무대: 회전하는 빛살(뒤) + 퍼지는 고리(앞, ring 노드)
class _RankStage extends Control:
	var rays: float = 0.0       ## 빛살 불투명도
	var spin: float = 0.0       ## 빛살 회전(라디안)
	var ring_t: float = -1.0    ## 고리 진행(0..1, 음수면 없음)
	var ring: Control

	func _init() -> void:
		custom_minimum_size = Vector2(240, 208)
		size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		ring = Control.new()
		ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ring.set_anchors_preset(Control.PRESET_FULL_RECT)
		ring.draw.connect(_draw_ring)

	func _ready() -> void:
		add_child(ring)

	func _draw() -> void:
		if rays <= 0.001:
			return
		var c: Vector2 = size * 0.5
		var r_full: float = 240.0 * 0.10
		var r_end: float = 240.0 * 0.75
		var col_in: Color = Color(1, 1, 1, 0.16 * rays)
		var col_out: Color = Color(1, 1, 1, 0.0)
		for i in 20:
			var a0: float = spin + deg_to_rad(float(i) * 18.0)
			var a1: float = a0 + deg_to_rad(4.0)
			var d0: Vector2 = Vector2(cos(a0), sin(a0))
			var d1: Vector2 = Vector2(cos(a1), sin(a1))
			draw_polygon(PackedVector2Array([c, c + d0 * r_full, c + d1 * r_full]),
				PackedColorArray([col_in, col_in, col_in]))
			draw_polygon(PackedVector2Array([c + d0 * r_full, c + d0 * r_end, c + d1 * r_end, c + d1 * r_full]),
				PackedColorArray([col_in, col_out, col_out, col_in]))

	func _draw_ring() -> void:
		if ring_t < 0.0 or ring_t >= 1.0:
			return
		var e: float = PBTheme.ease_out(ring_t)
		var rad: float = 32.0 * lerpf(0.6, 5.5, e)
		var w: float = lerpf(3.0, 1.0, e)
		ring.draw_arc(size * 0.5, rad, 0.0, TAU, 96, Color(1, 1, 1, 0.85 * (1.0 - ring_t)), w, true)


## 난이도 색 칩(웹: border-color·color = 난이도 색)
class _DiffChip extends PBChip:
	var tint: Color = Color.WHITE

	func _colors() -> Array[Color]:
		return [Color(tint, 0.9), Color(tint, 0.06), tint, tint]


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root: VBoxContainer = PBKit.vbox(0)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	top_bar = PBTopBar.new("결과", "")
	root.add_child(top_bar)

	var body: HBoxContainer = PBKit.hbox(26)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	var body_m: MarginContainer = PBKit.margin(body, PBTheme.SCREEN_PAD, 10, PBTheme.SCREEN_PAD, 0)
	body_m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body_m)
	body.add_child(_info_panel())
	body.add_child(_main_panel())
	body.add_child(_stats_panel())

	var actions: HBoxContainer = PBKit.hbox(16)
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_retry = PBButton.new("다시하기", "normal", "big", "", "R")
	btn_retry.name = "RetryButton"
	btn_retry.press_sfx = ""
	btn_retry.min_width = 220
	btn_retry.pressed.connect(retry)
	actions.add_child(btn_retry)
	btn_back = PBButton.new("곡 선택", "primary", "big", "", "Enter")
	btn_back.name = "BackButton"
	btn_back.press_sfx = ""
	btn_back.min_width = 220
	btn_back.pressed.connect(go_back)
	actions.add_child(btn_back)
	root.add_child(PBKit.margin(actions, 32, 26, 32, 32))
	set_process(false)


func _panel(ratio: float) -> PBGlassPanel:
	var p: PBGlassPanel = PBGlassPanel.new()
	p.set_padding(26, 24, 26, 24)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_stretch_ratio = ratio
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.custom_minimum_size = Vector2(0, 480)
	return p


func _info_panel() -> PBGlassPanel:
	var p: PBGlassPanel = _panel(0.9)
	p.name = "InfoPanel"
	var col: VBoxContainer = PBKit.vbox(5)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(col)
	jacket = Jacket.new()
	jacket.custom_minimum_size = Vector2(240, 240)
	jacket.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	jacket.radius = 14.0
	col.add_child(PBKit.margin(jacket, 0, 0, 0, 10))
	title_label = PBKit.label("", 23, PBTheme.TEXT, 800)
	title_label.name = "ResultTitle"
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.max_lines_visible = 2
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(title_label)
	artist_label = PBKit.label("", 16, PBTheme.TEXT_DIM, 500)
	artist_label.name = "ResultArtist"
	artist_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	artist_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	artist_label.clip_text = true
	col.add_child(artist_label)
	chips = HFlowContainer.new()
	chips.alignment = FlowContainer.ALIGNMENT_CENTER
	chips.add_theme_constant_override("h_separation", 8)
	chips.add_theme_constant_override("v_separation", 8)
	col.add_child(PBKit.margin(chips, 0, 6, 0, 0))
	return p


func _main_panel() -> PBGlassPanel:
	var p: PBGlassPanel = _panel(1.25)
	p.name = "MainPanel"
	# 빛살은 패널 안으로 자른다. 패널 자체에 clip_contents를 주면 패널의 그림자까지 네모로 잘려 모서리에 어두운 사각형이
	# 보이므로, 여백 없는 패널 안에 자르는 MarginContainer를 두고 그 안에 원래 여백을 준다.
	p.set_padding(0, 0, 0, 0)
	var clip: MarginContainer = MarginContainer.new()
	clip.name = "RankClip"
	clip.clip_contents = true
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: Array in [["margin_left", 26], ["margin_top", 24], ["margin_right", 26], ["margin_bottom", 24]]:
		clip.add_theme_constant_override(str(side[0]), int(side[1]))
	p.add_child(clip)
	var col: VBoxContainer = PBKit.vbox(10)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	clip.add_child(col)
	rank_stage = _RankStage.new()
	rank_stage.name = "RankStage"
	col.add_child(rank_stage)
	rank_text = RankText.new("D", 176)
	rank_text.name = "RankLetter"
	rank_text.modulate.a = 0.0
	rank_stage.add_child(rank_text)
	rank_stage.resized.connect(_place_rank)
	score_label = PBKit.label(PBUtil.format_score(0), 51, PBTheme.TEXT, 800)
	score_label.name = "ResultScore"
	score_label.add_theme_font_override("font", PBTheme.font_var(800, 2.0))
	score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_label.add_theme_color_override("font_shadow_color", Color(PBTheme.CYAN, 0.12))
	score_label.add_theme_constant_override("shadow_outline_size", 22)
	score_label.add_theme_constant_override("shadow_offset_x", 0)
	score_label.add_theme_constant_override("shadow_offset_y", 0)
	col.add_child(score_label)
	badges_box = HFlowContainer.new()
	badges_box.name = "Badges"
	badges_box.alignment = FlowContainer.ALIGNMENT_CENTER
	badges_box.add_theme_constant_override("h_separation", 10)
	badges_box.add_theme_constant_override("v_separation", 8)
	badges_box.custom_minimum_size = Vector2(0, 32)
	col.add_child(badges_box)
	prev_label = PBKit.label("", 14, PBTheme.TEXT_DIM, 500)
	prev_label.name = "PrevBest"
	prev_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prev_label.custom_minimum_size = Vector2(0, 20)
	col.add_child(prev_label)
	return p


func _stats_panel() -> PBGlassPanel:
	var p: PBGlassPanel = _panel(1.0)
	p.name = "StatsPanel"
	var col: VBoxContainer = PBKit.vbox(16)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	p.add_child(col)
	col.add_child(PBHexLabel.new("판정 분포", 12))
	var jb: VBoxContainer = PBKit.vbox(17)
	col.add_child(jb)
	for j: Array in JUDGES:
		var row: HBoxContainer = PBKit.hbox(14)
		var nm: Label = PBKit.label(str(j[1]), 16, j[2], 800)
		nm.add_theme_font_override("font", PBTheme.font_var(800, 1.6))
		nm.custom_minimum_size = Vector2(102, 0)
		row.add_child(nm)
		var b: _Bar = _Bar.new(j[2])
		row.add_child(b)
		bars.append(b)
		var cnt: Label = PBKit.label("0", 22, PBTheme.TEXT, 700)
		cnt.name = "Count_" + str(j[0])
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cnt.custom_minimum_size = Vector2(64, 0)
		row.add_child(cnt)
		bar_counts.append(cnt)
		jb.add_child(row)
	var gap: Control = Control.new()
	gap.custom_minimum_size = Vector2(0, 4)
	col.add_child(gap)
	col.add_child(PBHexLabel.new("플레이 기록", 12))
	var grid: GridContainer = GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 13)
	grid.add_theme_constant_override("v_separation", 13)
	col.add_child(grid)
	for lab: String in ["최대 콤보", "정확도", "EARLY 빠름", "LATE 느림"]:
		var box: PBGlassPanel = PBGlassPanel.new("shade")
		box.set_padding(14, 11, 14, 11)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var v: VBoxContainer = PBKit.vbox(2)
		box.add_child(v)
		var l: Label = PBKit.label(lab, 12, PBTheme.TEXT_DIM, 600)
		l.add_theme_font_override("font", PBTheme.font_var(600, 1.4))
		v.add_child(l)
		var val: RichTextLabel = PBKit.rich("", 26, PBTheme.TEXT)
		val.name = "Stat_" + str(stat_values.size())
		val.add_theme_font_override("normal_font", PBTheme.font(800))
		val.autowrap_mode = TextServer.AUTOWRAP_OFF
		v.add_child(val)
		stat_values.append(val)
		grid.add_child(box)
	return p


func _place_rank() -> void:
	var ms: Vector2 = rank_text.get_combined_minimum_size()
	rank_text.size = ms
	rank_text.position = (rank_stage.size - ms) * 0.5
	rank_text.pivot_offset = ms * 0.5


# ---------------------------------------------------------------- 화면
func enter(params: Dictionary) -> void:
	song_id = str(params.get("songId", ""))
	var d: String = str(params.get("difficulty", "normal"))
	difficulty = d if d in PBUtil.DIFFS else "normal"
	var r: Variant = params.get("result")
	result = (r as Dictionary).duplicate(true) if r is Dictionary else {}
	autoplay = bool(params.get("autoplay", false))
	new_best = bool(params.get("newBest", false))
	previous = params.get("previous")
	var meta: Dictionary = Storage.get_song_meta(song_id) if not song_id.is_empty() else {}
	_fill(meta)
	_t = 0.0
	_running = true
	_rank_shown = false
	_badges_shown = false
	_focused = false
	set_process(true)
	PBKit.sfx("result")
	_apply_time()


func leave() -> void:
	_running = false
	set_process(false)


func _fill(meta: Dictionary) -> void:
	var counts: Dictionary = result.get("counts", {}) if result.get("counts") is Dictionary else {}
	var total: int = int(_num(result.get("totalNotes")))
	if total <= 0:
		for j: Array in JUDGES:
			total += int(_num(counts.get(j[0])))
	var total_div: int = maxi(total, 1)
	var rk: String = str(result.get("rank", "D"))
	rank = rk if rk in RANK_ORDER else "D"
	target_score = int(PBUtil.js_round(_num(result.get("score"))))
	var level: Variant = null
	var levels: Variant = meta.get("levels")
	if levels is Dictionary:
		level = (levels as Dictionary).get(difficulty)
	var lv_text: String = str(int(_num(level))) if PBUtil.is_num(level) else "-"
	var diff_label: String = str(PBUtil.DIFF_LABEL.get(difficulty, difficulty))
	top_bar.set_sub(diff_label + " · Lv." + lv_text)
	title_label.text = str(meta.get("title", ""))
	var artist: String = str(meta.get("artist", ""))
	artist_label.text = artist if not artist.is_empty() else "아티스트 미상"
	jacket.set_song({"title": meta.get("title", ""), "artist": meta.get("artist", ""), "id": song_id})
	for c in chips.get_children():
		chips.remove_child(c)
		c.queue_free()
	var dc: _DiffChip = _DiffChip.new("[b]%s %s[/b]" % [diff_label, lv_text])
	dc.tint = PBTheme.DIFF_COLORS.get(difficulty, PBTheme.CYAN)
	chips.add_child(dc)
	chips.add_child(PBChip.new("BPM [b]%d[/b]" % int(PBUtil.js_round(_num(meta.get("bpm"))))))

	rank_text.rank = rank
	rank_text.modulate.a = 0.0
	rank_text.scale = Vector2.ONE
	rank_text.rotation = 0.0
	_place_rank()
	rank_stage.rays = 0.0
	rank_stage.ring_t = -1.0
	rank_stage.queue_redraw()
	score_label.text = PBUtil.format_score(0)
	for c in badges_box.get_children():
		badges_box.remove_child(c)
		c.queue_free()
	_badge_nodes.clear()
	badge_texts.clear()
	prev_label.text = ""

	for i in JUDGES.size():
		var c: int = int(_num(counts.get(JUDGES[i][0])))
		bars[i].target = minf(1.0, float(c) / float(total_div))
		bars[i].frac = 0.0
		bars[i].queue_redraw()
		bar_counts[i].text = PBUtil.format_int(c)
	var acc: float = _num(result.get("accuracy"))
	stat_values[0].text = PBUtil.format_int(result.get("maxCombo", 0)) + PBTheme.small(" / " + PBUtil.format_int(total if total > 0 else total_div), 12)
	stat_values[1].text = "%.2f" % acc + PBTheme.small("%", 12)
	stat_values[2].text = PBTheme.colored(PBUtil.format_int(result.get("early", 0)), PBTheme.CYAN)
	stat_values[3].text = PBTheme.colored(PBUtil.format_int(result.get("late", 0)), PBTheme.MAGENTA)


static func _num(v: Variant) -> float:
	return float(v) if PBUtil.is_num(v) else 0.0


# ---------------------------------------------------------------- 애니메이션
func _process(delta: float) -> void:
	if not _running:
		set_process(false)
		return
	_t += delta
	_apply_time()


## 애니메이션을 끝 상태로 건너뛴다(테스트·스크린샷용)
func skip_animation() -> void:
	if not _running:
		return
	_t = maxf(_t, T_BADGES + BADGE_STEP * 3.0 + BADGE_DUR + 0.1)
	_apply_time()


func _apply_time() -> void:
	var t: float = _t
	for i in bars.size():
		var k: float = clampf((t - T_BARS - float(i) * T_BAR_STEP) / BAR_DUR, 0.0, 1.0)
		var f: float = bars[i].target * PBTheme.ease_out(k)
		if not is_equal_approx(f, bars[i].frac):
			bars[i].frac = f
			bars[i].queue_redraw()
	var ks: float = clampf((t - T_SCORE) / SCORE_DUR, 0.0, 1.0)
	var e: float = 1.0 - pow(1.0 - ks, 3.0)
	score_label.text = PBUtil.format_score(float(target_score) * e)
	if t >= T_FOCUS and not _focused:
		_focused = true
		if is_visible_in_tree() and PBKit.top_modal() == null:
			btn_back.grab_focus()
	if t >= T_RANK:
		if not _rank_shown:
			_rank_shown = true
			PBKit.sfx("rankUp" if RANK_ORDER.find(rank) >= RANK_ORDER.find("A") else "uiSelect")
		var kr: float = clampf((t - T_RANK) / RANK_DUR, 0.0, 1.0)
		var eb: float = PBTheme.ease_back(kr)
		rank_text.scale = Vector2.ONE * lerpf(2.6, 1.0, eb)
		rank_text.rotation = deg_to_rad(lerpf(-8.0, 0.0, eb))
		rank_text.modulate.a = clampf(kr / 0.55, 0.0, 1.0)
		var flash: float = 1.0 + 0.8 * clampf(1.0 - absf(kr - 0.55) / 0.45, 0.0, 1.0) if kr < 1.0 else 1.0
		rank_text.self_modulate = Color(flash, flash, flash, 1.0)
		rank_stage.rays = clampf((t - T_RANK - 0.15) / 0.9, 0.0, 1.0)
		rank_stage.spin = (t - T_RANK) * TAU / 30.0
		var kring: float = (t - T_RANK - 0.38) / 0.8
		rank_stage.ring_t = kring if kring >= 0.0 and kring < 1.0 else -1.0
		rank_stage.queue_redraw()
		rank_stage.ring.queue_redraw()
	if t >= T_BADGES:
		if not _badges_shown:
			_badges_shown = true
			_make_badges()
		for i in _badge_nodes.size():
			var b: PBBadge = _badge_nodes[i]
			var kb: float = clampf((t - T_BADGES - float(i) * BADGE_STEP) / BADGE_DUR, 0.0, 1.0)
			var ebb: float = PBTheme.ease_back(kb)
			b.modulate.a = clampf(kb * 1.6, 0.0, 1.0)
			b.pivot_offset = b.size * 0.5
			b.scale = Vector2.ONE * lerpf(0.85, 1.0, ebb)
			b.position.y = lerpf(10.0, 0.0, ebb)


func _make_badges() -> void:
	var r: Dictionary = result
	if bool(r.get("allPerfect", false)):
		_add_badge("ALL PERFECT", "ap")
	elif bool(r.get("fullCombo", false)):
		_add_badge("FULL COMBO", "fc")
	var prev: Dictionary = previous if previous is Dictionary else {}
	if autoplay:
		_add_badge("AUTO PLAY · 기록 미저장", "auto")
	elif new_best:
		if not prev.is_empty():
			_add_badge("NEW RECORD +" + PBUtil.format_int(target_score - int(_num(prev.get("score")))), "newrec")
		else:
			_add_badge("NEW RECORD", "newrec")
	if autoplay:
		prev_label.text = ""
	elif not prev.is_empty():
		prev_label.text = "이전 최고 %s (%s)" % [PBUtil.format_score(prev.get("score", 0)), str(prev.get("rank", ""))]
	else:
		prev_label.text = "첫 플레이 기록"


func _add_badge(text: String, kind: String) -> void:
	var b: PBBadge = PBBadge.new(text, kind, true)
	b.modulate.a = 0.0
	badges_box.add_child(b)
	_badge_nodes.append(b)
	badge_texts.append(text)


# ---------------------------------------------------------------- 동작
func retry() -> void:
	if song_id.is_empty():
		return
	_running = false
	PBKit.sfx("uiSelect")
	PBKit.sfx("start")
	var r: Node = PBKit.router()
	if r != null:
		r.call(&"go", "play", {"songId": song_id, "difficulty": difficulty})


func go_back() -> void:
	_running = false
	PBKit.sfx("uiBack")
	var r: Node = PBKit.router()
	if r != null:
		r.call(&"go", "select", {}, "back")


func screen_input(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or not ev.pressed:
		return false
	var code: int = ev.physical_keycode if ev.physical_keycode != KEY_NONE else ev.keycode
	if code == KEY_R and not ev.echo and not ev.ctrl_pressed and not ev.alt_pressed and not ev.meta_pressed:
		retry()
		return true
	if PBNav.is_back(ev):
		if not ev.echo:
			go_back()
		return true
	return PBNav.handle_key(event, self, {"on_enter": go_back})


## 테스트·진단용
func debug_state() -> Dictionary:
	return {"rank": rank, "score": target_score, "scoreText": score_label.text, "badges": badge_texts.duplicate(),
		"prev": prev_label.text, "rankShown": _rank_shown, "t": _t, "autoplay": autoplay, "newBest": new_best}
