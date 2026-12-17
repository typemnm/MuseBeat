extends Control
## 곡 선택(라이브러리) 화면 — 웹 #screen-select와 ui.js의 곡 선택 부분.
## 왼쪽: 곡 카드 목록(↑↓·휠·클릭), 오른쪽: 상세(재킷, 제목, 칩, 난이도 탭, 최고 기록, 플레이/곡 메뉴, 설정 요약).
## 키: ↑↓ 곡(누르고 있지 않으면 끝에서 돌기), PageUp/PageDown ±5, Home/End, ←→ 난이도, Enter 시작(빈 라이브러리면 곡 추가),
##     Tab 정렬, M(또는 메뉴 키) 곡 메뉴, A 곡 추가, Esc/Backspace 타이틀로.
## enter(params): params.action == "add"면 파일 대화상자를 연다. params.songId가 있으면 그 곡을 고른다.
## 창에 끌어다 놓은 파일은 이 화면이 한 번 만들어진 뒤에는 어느 화면에서든 곡 추가로 들어온다(플레이 중 제외).

const Bg := preload("res://ui/select/bg.gd")
const SongCache := preload("res://ui/select/song_cache.gd")
const Jacket := preload("res://ui/select/jacket.gd")
const RankText := preload("res://ui/select/rank_text.gd")
const LvChip := preload("res://ui/select/lv_chip.gd")
const DiffTabs := preload("res://ui/select/diff_tabs.gd")
const AddSongs := preload("res://ui/select/add_songs.gd")
const SongMenu := preload("res://ui/select/song_menu.gd")

const SORT_ORDER: Array[String] = ["added", "title", "artist"]
const SORT_LABEL := {"added": "추가순", "title": "제목순", "artist": "아티스트순"}
const QUIT_WAIT_MS := 5000    # 앱 종료 때 채보 생성 스레드를 기다리는 최대 시간
const BODY_PAD_X := 38.0
const BODY_PAD_TOP := 13.0
const BODY_GAP := 32.0

## 정렬된 곡 메타 목록
var songs: Array = []
var sel: int = 0
var diff: String = "normal"
var sort_mode: String = "added"

var top_bar: PBTopBar
var btn_sort: PBButton
var btn_add: PBButton
var btn_settings: PBButton
var btn_back: PBButton
var body: Control
var list: PBCardList
var detail: PBGlassPanel
var jacket: Control
var title_label: Label
var artist_label: Label
var chips: HFlowContainer
var tabs: Control
var best_box: PanelContainer
var best_rank: Control
var best_score: Label
var best_meta: HBoxContainer
var btn_play: PBButton
var btn_menu: PBButton
var foot: HFlowContainer
var empty_box: Control
var empty_add: PBButton
var hints: PBKeyHints

var adder: AddSongs
var menu: SongMenu

var _active: bool = false
var _loaded_ui: bool = false
var _preview_token: int = 0
var _picking: bool = false
var _narrow: bool = false
## 마지막으로 플레이 화면에 넘긴 값(테스트용)
var last_play_params: Dictionary = {}


# ================================================================ 만들기
func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	adder = AddSongs.new()
	adder.on_refresh = func(select_id: String) -> void: refresh_library(select_id)
	adder.on_session_closed = _on_add_session_closed
	menu = SongMenu.new()
	menu.refresh = func(select_id: String) -> void: refresh_library(select_id)
	menu.stop_preview = stop_preview
	menu.schedule_preview = schedule_preview
	_build()
	get_window().files_dropped.connect(_on_files_dropped)
	var st: Node = get_node_or_null("/root/Settings")
	if st != null and st.has_signal("changed"):
		st.connect("changed", func(_k: String) -> void: _render_foot())


func _build() -> void:
	var root: VBoxContainer = PBKit.vbox(0)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	top_bar = PBTopBar.new("곡 선택", "")
	root.add_child(top_bar)
	btn_sort = _bar_button("정렬: 추가순", "normal", "", func() -> void: cycle_sort())
	btn_add = _bar_button("곡 추가", "normal", "plus", func() -> void: pick_files())
	btn_settings = _bar_button("설정", "normal", "gear", _go_settings)
	btn_back = _bar_button("뒤로", "ghost", "", _go_back)
	btn_back.press_sfx = "uiBack"

	body = Control.new()
	body.name = "SelectBody"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.resized.connect(_layout_body)
	root.add_child(body)

	list = PBCardList.new()
	list.name = "SongList"
	list.focus_mode = Control.FOCUS_NONE
	list.size_flags_horizontal = Control.SIZE_FILL
	list.size_flags_vertical = Control.SIZE_FILL
	list.selection_changed.connect(_on_list_selection)
	list.activated.connect(func(i: int) -> void:
		if i == sel:
			start_selected())
	body.add_child(list)

	_build_detail()
	body.add_child(detail)
	_build_empty()

	hints = PBKeyHints.new([
		[["↑", "↓"], "곡"], [["←", "→"], "난이도"], ["Enter", "시작"], ["M", "곡 메뉴"],
		["A", "곡 추가"], ["Tab", "정렬"], ["Esc", "뒤로"],
	])
	root.add_child(PBKit.margin(hints, 32, 8, 32, 20))


func _bar_button(text: String, kind: String, icon: String, cb: Callable) -> PBButton:
	var b: PBButton = PBButton.new(text, kind, "sm", icon)
	b.focus_mode = Control.FOCUS_NONE
	b.hover_focus = false
	b.pressed.connect(cb)
	top_bar.actions.add_child(b)
	return b


func _build_detail() -> void:
	detail = PBGlassPanel.new("glass")
	detail.name = "Detail"
	detail.set_padding(32, 29, 32, 22)
	var v: VBoxContainer = PBKit.vbox(21)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.add_child(v)

	var top: HBoxContainer = PBKit.hbox(26)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	jacket = Jacket.new()
	jacket.name = "DetailJacket"
	jacket.custom_minimum_size = Vector2(152, 152)
	jacket.set("radius", 14.0)
	jacket.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(jacket)
	var info: VBoxContainer = PBKit.vbox(0)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(info)
	title_label = PBKit.label("", 30, PBTheme.TEXT, 800)
	title_label.name = "DetailTitle"
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.max_lines_visible = 2
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_label.custom_minimum_size.x = 120
	info.add_child(title_label)
	artist_label = PBKit.label("", 17, PBTheme.TEXT_DIM, 500)
	artist_label.name = "DetailArtist"
	artist_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	artist_label.clip_text = true
	info.add_child(PBKit.margin(artist_label, 0, 5, 0, 0))
	chips = HFlowContainer.new()
	chips.name = "DetailChips"
	chips.add_theme_constant_override("h_separation", 7)
	chips.add_theme_constant_override("v_separation", 7)
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(PBKit.margin(chips, 0, 14, 0, 0))

	tabs = DiffTabs.new()
	tabs.name = "DiffTabs"
	tabs.connect("tab_clicked", func(d: String) -> void: set_diff(d))
	v.add_child(tabs)

	best_box = PanelContainer.new()
	best_box.name = "BestBox"
	var sb: StyleBoxFlat = PBTheme.box(PBTheme.SHADE, 12, Color(1, 1, 1, 0.08), 1)
	PBTheme.with_margins(sb, 19, 12, 19, 12)
	best_box.add_theme_stylebox_override("panel", sb)
	best_box.custom_minimum_size.y = 80
	best_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(best_box)
	var bh: HBoxContainer = PBKit.hbox(19)
	bh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	best_box.add_child(bh)
	best_rank = RankText.new("", 45)
	best_rank.name = "BestRank"
	best_rank.set("none_size", 45)
	best_rank.custom_minimum_size.x = 40
	bh.add_child(best_rank)
	var bv: VBoxContainer = PBKit.vbox(0)
	bv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bh.add_child(bv)
	var bl: Label = PBKit.label("최고 기록", 12, PBTheme.TEXT_DIM, 500)
	bl.add_theme_font_override("font", PBTheme.font_var(500, 1.7))
	bv.add_child(bl)
	best_score = PBKit.label("", 29, PBTheme.TEXT, 800)
	best_score.name = "BestScore"
	bv.add_child(best_score)
	best_meta = PBKit.hbox(6)
	best_meta.name = "BestMeta"
	best_meta.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bv.add_child(best_meta)

	var actions: HBoxContainer = PBKit.hbox(13)
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(actions)
	btn_play = PBButton.new("플레이", "primary", "big", "play", "Enter")
	btn_play.name = "PlayButton"
	btn_play.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_play.focus_mode = Control.FOCUS_NONE
	btn_play.hover_focus = false
	btn_play.press_sfx = ""
	btn_play.pressed.connect(func() -> void: start_selected())
	actions.add_child(btn_play)
	btn_menu = PBButton.new("곡 메뉴", "normal", "md", "", "M")
	btn_menu.name = "MenuButton"
	btn_menu.focus_mode = Control.FOCUS_NONE
	btn_menu.hover_focus = false
	btn_menu.press_sfx = ""
	btn_menu.pressed.connect(func() -> void: open_song_menu())
	actions.add_child(btn_menu)

	foot = HFlowContainer.new()
	foot.name = "DetailFoot"
	foot.add_theme_constant_override("h_separation", 16)
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(foot)


func _build_empty() -> void:
	var center: CenterContainer = CenterContainer.new()
	center.name = "EmptyLib"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	empty_box = center
	add_child(center)
	var panel: PBGlassPanel = PBGlassPanel.new("glass")
	panel.set_padding(38, 42, 38, 38)
	panel.custom_minimum_size.x = 640
	center.add_child(PBKit.margin(panel, 0, 0, 0, 72))
	var v: VBoxContainer = PBKit.vbox(0)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(v)
	var gem: PBGem = PBGem.new("icon")
	gem.custom_minimum_size = Vector2(80, 90)
	gem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(gem)
	var h: Label = PBKit.label("라이브러리가 비어 있어요", 26, PBTheme.TEXT, 800)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(PBKit.margin(h, 0, 19, 0, 10))
	var p: Label = PBKit.label("MP3 · OGG · WAV 음원 파일을 이 창 아무 곳에나 끌어다 놓거나\n아래 버튼으로 추가하면 채보가 자동으로 만들어집니다.", 16, PBTheme.TEXT_DIM, 500)
	p.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_theme_constant_override("line_spacing", 8)
	v.add_child(PBKit.margin(p, 0, 0, 0, 26))
	empty_add = PBButton.new("곡 추가", "primary", "md", "plus")
	empty_add.name = "EmptyAdd"
	empty_add.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	empty_add.focus_mode = Control.FOCUS_NONE
	empty_add.hover_focus = false
	empty_add.pressed.connect(func() -> void: pick_files())
	v.add_child(empty_add)


# ================================================================ 배치
func _layout_body() -> void:
	var w: float = body.size.x
	var h: float = body.size.y
	var vp: Vector2 = get_viewport_rect().size
	_narrow = vp.x <= vp.y * 4.0 / 3.0 + 0.5
	var dh: float = detail.get_combined_minimum_size().y
	if _narrow:
		var cw: float = w - BODY_PAD_X * 2.0
		dh = minf(dh, h - BODY_PAD_TOP)
		detail.position = Vector2(BODY_PAD_X, h - dh)
		detail.size = Vector2(cw, dh)
		list.position = Vector2(BODY_PAD_X, BODY_PAD_TOP)
		list.size = Vector2(cw, maxf(0.0, h - dh - BODY_GAP - BODY_PAD_TOP))
	else:
		var avail: float = w - BODY_PAD_X * 2.0 - BODY_GAP
		var w1: float = avail * 1.0 / 2.12
		var w2: float = avail - w1
		list.position = Vector2(BODY_PAD_X, BODY_PAD_TOP)
		list.size = Vector2(w1, h - BODY_PAD_TOP)
		var ah: float = h - BODY_PAD_TOP
		dh = minf(dh, ah)
		detail.position = Vector2(BODY_PAD_X + w1 + BODY_GAP, BODY_PAD_TOP + (ah - dh) * 0.5)
		detail.size = Vector2(w2, dh)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		# 앱 종료: 채보 생성 스레드가 멈출 때까지 기다린다(돌고 있는 채로 엔진이 내려가면 프로세스가 죽는다)
		if what == NOTIFICATION_PREDELETE:
			# 트리가 해제되는 중: 토스트·화면 이동 콜백은 부르지 않는다
			if adder != null:
				adder.on_refresh = Callable()
				adder.on_session_closed = Callable()
			if menu != null:
				menu.refresh = Callable()
		if adder != null:
			adder.cancel_all(QUIT_WAIT_MS)
		if menu != null:
			menu.cancel_all(QUIT_WAIT_MS)


# ================================================================ 화면 진입·이탈
func enter(params: Dictionary) -> void:
	_active = true
	if not _loaded_ui:
		_loaded_ui = true
		var ui: Dictionary = _ui_state()
		var s: String = str(ui.get("sort", "added"))
		sort_mode = s if SORT_ORDER.has(s) else "added"
		var d: String = str(ui.get("diff", "normal"))
		diff = d if PBUtil.DIFFS.has(d) else "normal"
	var want: String = str(params.get("songId", "")) if params.get("songId") is String else ""
	refresh_library(want)
	schedule_preview(150)
	if str(params.get("action", "")) == "add":
		pick_files.call_deferred()
	var dropped: Variant = params.get("files")
	if dropped is PackedStringArray and not (dropped as PackedStringArray).is_empty():
		# 라우터가 넘긴 끌어다 놓은 파일(곡 선택 화면이 만들어지기 전에 놓은 것)
		_on_files_dropped.call_deferred(dropped)


func leave() -> void:
	_active = false
	_preview_token += 1
	stop_preview()
	adder.cancel_all()
	menu.cancel_all()
	var st: Node = get_node_or_null("/root/Settings")
	if st != null:
		st.call("save_ui_state")


func _is_current() -> bool:
	var r: Node = PBKit.router()
	return _active and r != null and r.get("current_screen") == self


# ================================================================ 라이브러리
func current_song() -> Dictionary:
	return songs[sel] if sel >= 0 and sel < songs.size() else {}


## 라이브러리를 다시 읽어 정렬하고 select_id(없으면 지금 곡, 그것도 없으면 마지막으로 고른 곡)를 고른다.
func refresh_library(select_id: String = "") -> void:
	var st: Node = get_node_or_null("/root/Storage")
	var raw: Array = st.call("list_songs") if st != null else []
	var cur_id: String = select_id
	if cur_id.is_empty():
		cur_id = str(current_song().get("id", ""))
	if cur_id.is_empty():
		cur_id = str(_ui_state().get("songId", ""))
	songs = _sorted(raw)
	var idx: int = -1
	for i in songs.size():
		if str(songs[i].get("id", "")) == cur_id:
			idx = i
			break
	sel = idx if idx >= 0 else mini(sel, maxi(0, songs.size() - 1))
	_render_list()


func _sorted(raw: Array) -> Array:
	var arr: Array = []
	for i in raw.size():
		arr.append([raw[i], i])
	var mode: String = sort_mode
	arr.sort_custom(func(a: Array, b: Array) -> bool:
		var c: int = _compare(a[0], b[0], mode)
		if c != 0:
			return c < 0
		return int(a[1]) < int(b[1]))
	var out: Array = []
	for e: Array in arr:
		out.append(e[0])
	return out


static func _compare(a: Dictionary, b: Dictionary, mode: String) -> int:
	if mode == "title":
		return locale_compare(str(a.get("title", "")), str(b.get("title", "")))
	if mode == "artist":
		var aa: String = str(a.get("artist", ""))
		var ba: String = str(b.get("artist", ""))
		var c: int = locale_compare(aa if not aa.is_empty() else "\uffff", ba if not ba.is_empty() else "\uffff")
		if c != 0:
			return c
		return locale_compare(str(a.get("title", "")), str(b.get("title", "")))
	var x: float = float(a.get("addedAt", 0)) if PBUtil.is_num(a.get("addedAt")) else 0.0
	var y: float = float(b.get("addedAt", 0)) if PBUtil.is_num(b.get("addedAt")) else 0.0
	return -1 if x < y else (1 if x > y else 0)


## 웹 localeCompare(…, 'ko')에 가까운 비교: 기호·공백 < 숫자 < 한글 < 한자 < 라틴(대소문자 무시) < 그 밖의 글자.
static func locale_compare(a: String, b: String) -> int:
	var n: int = mini(a.length(), b.length())
	for i in n:
		var ka: Vector2i = _coll_key(a.unicode_at(i))
		var kb: Vector2i = _coll_key(b.unicode_at(i))
		if ka != kb:
			return -1 if (ka.x < kb.x or (ka.x == kb.x and ka.y < kb.y)) else 1
	if a.length() != b.length():
		return -1 if a.length() < b.length() else 1
	# 1차 키가 같으면 소문자가 먼저(ICU 기본)
	for i in n:
		var ca: int = a.unicode_at(i)
		var cb: int = b.unicode_at(i)
		if ca != cb:
			var la: bool = String.chr(ca) == String.chr(ca).to_lower()
			return -1 if la else 1
	return 0


static func _coll_key(c: int) -> Vector2i:
	if c == 0xFFFF:
		return Vector2i(9, c)
	if (c >= 0xAC00 and c <= 0xD7A3) or (c >= 0x1100 and c <= 0x11FF) or (c >= 0x3130 and c <= 0x318F):
		return Vector2i(3, c)
	if (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0x3400 and c <= 0x4DBF) or (c >= 0xF900 and c <= 0xFAFF):
		return Vector2i(4, c)
	if c >= 0x30 and c <= 0x39:
		return Vector2i(2, c)
	var s: String = String.chr(c)
	var lo: String = s.to_lower()
	if lo != s.to_upper():   # 대소문자가 있는 글자(라틴·그리스·키릴…)
		var base: int = lo.unicode_at(0)
		return Vector2i(5 if base < 0x0250 else 6, base)
	if c >= 0x3040 and c <= 0x30FF:
		return Vector2i(6, c)
	return Vector2i(1, c)


func _render_list() -> void:
	var empty: bool = songs.is_empty()
	top_bar.set_sub("" if empty else "%d곡" % songs.size())
	btn_sort.visible = not empty
	btn_sort.text = "정렬: " + str(SORT_LABEL[sort_mode])
	empty_box.visible = empty
	list.visible = not empty
	detail.visible = not empty
	list.clear()
	if empty:
		return
	for s: Dictionary in songs:
		list.add_card(_make_card(s))
	list.select(sel, false, false)
	_render_detail()


func _make_card(s: Dictionary) -> PBCard:
	var card: PBCard = PBCard.new(float(Jacket.hue_of(s)))
	var art: Control = Jacket.new()
	art.custom_minimum_size = Vector2(54, 54)
	art.set("radius", 10.0)
	art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	art.call("set_song", s)
	card.content.add_child(art)
	card.content.add_child(PBCard.text_block(str(s.get("title", "")), artist_text(str(s.get("artist", "")))))
	var right: HBoxContainer = PBKit.hbox(10)
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var lv: Control = LvChip.new()
	right.add_child(lv)
	var rk: Control = RankText.new("", 21)
	rk.custom_minimum_size.x = 35
	rk.set("align", 0)
	right.add_child(rk)
	card.content.add_child(right)
	card.set_meta("lv", lv)
	card.set_meta("rank", rk)
	_update_card_right(card, s)
	return card


func _update_card_right(card: PBCard, s: Dictionary) -> void:
	var lv: Control = card.get_meta("lv") as Control
	var rk: Control = card.get_meta("rank") as Control
	lv.call("set_value", diff, _level_of(s, diff))
	var best: Variant = _best_of(s, diff)
	rk.set("rank", str((best as Dictionary).get("rank", "")) if best is Dictionary else "")


func _update_cards_for_diff() -> void:
	for i in mini(list.count(), songs.size()):
		_update_card_right(list.get_card(i), songs[i])


static func artist_text(a: String) -> String:
	return a if not a.is_empty() else "아티스트 미상"


static func _level_of(s: Dictionary, d: String) -> Variant:
	var lv: Variant = (s.get("levels", {}) as Dictionary).get(d) if s.get("levels") is Dictionary else null
	if PBUtil.is_num(lv):
		return int(lv)
	return null


static func _best_of(s: Dictionary, d: String) -> Variant:
	var b: Variant = (s.get("best", {}) as Dictionary).get(d) if s.get("best") is Dictionary else null
	return b if b is Dictionary else null


static func _num_text(v: float) -> String:
	if is_equal_approx(v, roundf(v)):
		return str(int(roundf(v)))
	return str(v)


# ================================================================ 상세
func _render_detail() -> void:
	var s: Dictionary = current_song()
	if s.is_empty():
		return
	title_label.text = str(s.get("title", ""))
	artist_label.text = artist_text(str(s.get("artist", "")))
	jacket.call("set_song", s)
	for c in chips.get_children():
		chips.remove_child(c)
		c.queue_free()
	if PBUtil.is_valid_bpm(s.get("bpmOverride")):
		chips.add_child(PBChip.new("BPM [b]" + PBUtil.format_bpm(s["bpmOverride"]) + "[/b] · 수동", "warn"))
	else:
		var bpm_v: Variant = s.get("bpm")
		var bpm_t: String = str(int(PBUtil.js_round(float(bpm_v)))) if PBUtil.is_num(bpm_v) and float(bpm_v) > 0.0 else "-"
		chips.add_child(PBChip.new("BPM [b]" + bpm_t + "[/b]"))
	chips.add_child(PBChip.new("길이 [b]" + PBUtil.format_time(s.get("duration", 0.0)) + "[/b]"))
	var nc: Variant = (s.get("noteCounts", {}) as Dictionary).get(diff) if s.get("noteCounts") is Dictionary else null
	if PBUtil.is_num(nc) and float(nc) > 0.0:
		chips.add_child(PBChip.new("노트 [b]" + PBUtil.format_int(nc) + "[/b]"))
	var off: float = float(s.get("offsetMs", 0.0)) if PBUtil.is_num(s.get("offsetMs")) else 0.0
	if off != 0.0:
		chips.add_child(PBChip.new("곡 오프셋 [b]" + ("+" if off > 0.0 else "") + _num_text(off) + "ms[/b]", "warn"))
	var levels: Dictionary = {}
	for d: String in PBUtil.DIFFS:
		levels[d] = _level_of(s, d)
	tabs.call("set_state", diff, levels, true)
	# 최고 기록
	for c in best_meta.get_children():
		best_meta.remove_child(c)
		c.queue_free()
	var best: Variant = _best_of(s, diff)
	if best is Dictionary:
		var b: Dictionary = best
		best_rank.set("rank", str(b.get("rank", "D")))
		best_rank.modulate.a = 1.0
		best_score.text = PBUtil.format_score(b.get("score", 0))
		best_score.add_theme_font_size_override("font_size", 29)
		best_score.add_theme_font_override("font", PBTheme.font_var(800, 0.9))
		best_score.add_theme_color_override("font_color", PBTheme.TEXT)
		if PBUtil.truthy(b.get("allPerfect")):
			best_meta.add_child(PBBadge.new("ALL PERFECT", "ap"))
		elif PBUtil.truthy(b.get("fullCombo")):
			best_meta.add_child(PBBadge.new("FULL COMBO", "fc"))
		if PBUtil.is_num(b.get("accuracy")):
			best_meta.add_child(PBBadge.new("정확도 %.2f%%" % float(b["accuracy"]), "dim"))
	else:
		best_rank.set("rank", "-")
		best_rank.modulate.a = 0.35
		best_score.text = "아직 기록이 없어요"
		best_score.add_theme_font_size_override("font_size", 18)
		best_score.add_theme_font_override("font", PBTheme.font(600))
		best_score.add_theme_color_override("font_color", PBTheme.TEXT_FAINT)
	best_meta.visible = best_meta.get_child_count() > 0
	_render_foot()
	_layout_body.call_deferred()


func _render_foot() -> void:
	if foot == null:
		return
	for c in foot.get_children():
		foot.remove_child(c)
		c.queue_free()
	var st: Node = get_node_or_null("/root/Settings")
	var data: Dictionary = st.get("data") if st != null else {}
	var b: Callable = func(t: String, col: Color = Color(PBTheme.TEXT_DIM)) -> String:
		return "[color=#%s]%s[/color]" % [col.to_html(true), t]
	var speed: float = float(data.get("noteSpeed", 8.0))
	_foot_item("노트 속도 " + b.call("%.1f" % speed))
	var off: int = int(round(float(data.get("audioOffsetMs", 0))))
	_foot_item("오디오 오프셋 " + b.call(("+" if off > 0 else "") + str(off) + "ms"))
	if PBUtil.truthy(data.get("easyFlick", false)):
		_foot_item(b.call("간편 플릭"))
	if PBUtil.truthy(data.get("autoplay", false)):
		_foot_item(b.call("오토플레이 켜짐", PBTheme.LEMON) + PBTheme.colored(" · 기록 저장 안 됨", PBTheme.LEMON))


func _foot_item(bb: String) -> void:
	var r: RichTextLabel = PBKit.rich(bb, 13, PBTheme.TEXT_FAINT)
	r.autowrap_mode = TextServer.AUTOWRAP_OFF
	r.add_theme_font_override("bold_font", PBTheme.font(600))
	foot.add_child(r)


# ================================================================ 선택·난이도·정렬
func select_index(i: int, wrap: bool = false, force: bool = false, silent: bool = false) -> void:
	var n: int = songs.size()
	if n == 0:
		return
	var ni: int = posmod(i, n) if wrap else clampi(i, 0, n - 1)
	if ni == sel and not force:
		return
	sel = ni
	list.select(sel, true, false)
	_remember("songId", str(songs[sel].get("id", "")), false)
	_render_detail()
	if not silent:
		PBKit.sfx("uiMove")
	schedule_preview(320)


func _on_list_selection(i: int) -> void:
	if i == sel or i < 0 or i >= songs.size():
		return
	sel = i
	_remember("songId", str(songs[sel].get("id", "")), false)
	_render_detail()
	schedule_preview(320)


func set_diff(d: String, silent: bool = false) -> void:
	if not PBUtil.DIFFS.has(d) or d == diff:
		return
	diff = d
	_remember("diff", d, true)
	if not silent:
		PBKit.sfx("uiMove")
	_render_detail()
	_update_cards_for_diff()


func cycle_sort() -> void:
	if songs.is_empty():
		return
	sort_mode = SORT_ORDER[(SORT_ORDER.find(sort_mode) + 1) % SORT_ORDER.size()]
	_remember("sort", sort_mode, true)
	var cur_id: String = str(current_song().get("id", ""))
	songs = _sorted(songs)
	sel = 0
	for i in songs.size():
		if str(songs[i].get("id", "")) == cur_id:
			sel = i
	PBKit.sfx("uiMove")
	_render_list()
	PBKit.toast("정렬: " + str(SORT_LABEL[sort_mode]))


func _ui_state() -> Dictionary:
	var st: Node = get_node_or_null("/root/Settings")
	if st == null:
		return {}
	var v: Variant = st.get("ui_state")
	return v if v is Dictionary else {}


func _remember(key: String, value: Variant, save_now: bool) -> void:
	var st: Node = get_node_or_null("/root/Settings")
	if st == null:
		return
	var ui: Dictionary = st.get("ui_state")
	ui[key] = value
	if save_now:
		st.call("save_ui_state")


# ================================================================ 미리듣기
## delay_ms 뒤 지금 곡의 미리듣기를 튼다. 그 사이 곡이 바뀌거나 화면을 떠나면 하지 않는다(늦게 끝난 읽기도 버린다).
func schedule_preview(delay_ms: int) -> void:
	_preview_token += 1
	var token: int = _preview_token
	await get_tree().create_timer(float(delay_ms) / 1000.0, true).timeout
	if token != _preview_token or not _is_current():
		return
	var s: Dictionary = current_song()
	if s.is_empty():
		return
	var id: String = str(s.get("id", ""))
	var stream: AudioStream = SongCache.get_cached(id)
	if stream == null:
		var path: String = ""
		var st: Node = get_node_or_null("/root/Storage")
		if st != null:
			var full: Variant = await Bg.run(func() -> Variant: return st.call("get_song", id))
			if full is Dictionary:
				path = str((full as Dictionary).get("audioPath", ""))
		if token != _preview_token or not _is_current():
			return
		var r: Dictionary = await SongCache.load_async(id, path)
		if not bool(r.get("ok", false)):
			return
		stream = r["stream"]
	if token != _preview_token or not _is_current() or str(current_song().get("id", "")) != id:
		return
	var ae: Node = get_node_or_null("/root/AudioEngine")
	if ae != null:
		var ps: float = float(s.get("previewStart", 0.0)) if PBUtil.is_num(s.get("previewStart")) else 0.0
		ae.call("preview", stream, ps)


func stop_preview() -> void:
	_preview_token += 1
	var ae: Node = get_node_or_null("/root/AudioEngine")
	if ae != null:
		ae.call("stop_preview")


# ================================================================ 시작·메뉴·추가
func start_selected() -> void:
	var s: Dictionary = current_song()
	if s.is_empty():
		return
	if _level_of(s, diff) == null:
		PBKit.toast("이 난이도의 채보가 없어요", "err")
		return
	stop_preview()
	PBKit.sfx("start")
	last_play_params = {"songId": str(s.get("id", "")), "difficulty": diff}
	var r: Node = PBKit.router()
	if r != null:
		r.call("go", "play", last_play_params.duplicate())


func open_song_menu() -> void:
	var s: Dictionary = current_song()
	if s.is_empty():
		return
	menu.open(s)


## 파일 대화상자로 곡 추가
func pick_files() -> void:
	if _picking:
		return
	_picking = true
	var paths: PackedStringArray = await PBFilePicker.open_files("곡 추가", PBFilePicker.AUDIO_FILTERS)
	_picking = false
	if not paths.is_empty():
		add_files(paths)


## 곡 추가(파일 대화상자·끌어다 놓기·테스트 공용 진입점)
func add_files(paths: PackedStringArray) -> void:
	adder.add_files(paths)


func _on_files_dropped(files: PackedStringArray) -> void:
	if not is_inside_tree():
		return
	var r: Node = PBKit.router()
	if r != null and bool(r.call("is_transitioning")):
		await get_tree().create_timer(PBTheme.TRANSITION_SEC + 0.05, true).timeout
	add_files(files)


func _on_add_session_closed(added: PackedStringArray, failed: int) -> void:
	var n: int = added.size()
	if n > 0:
		PBKit.toast("%d곡을 추가했어요" % n + (" · %d개 실패" % failed if failed > 0 else ""), "ok")
		refresh_library(added[0])
		var r: Node = PBKit.router()
		if r != null and str(r.get("current")) != "select":
			r.call("go", "select", {"songId": added[0]})
		else:
			select_index(sel, false, true, true)
	elif failed > 0:
		PBKit.toast("추가된 곡이 없어요", "err")


func _go_settings() -> void:
	var r: Node = PBKit.router()
	if r != null:
		r.call("go", "settings", {"from": "select"})


func _go_back() -> void:
	var r: Node = PBKit.router()
	if r != null:
		r.call("go", "title", {}, "back")


# ================================================================ 키
func screen_input(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or not ev.pressed:
		return false
	var n: int = songs.size()
	var k: Key = PBNav.key_of(ev)
	var pk: Key = ev.physical_keycode
	var plain: bool = not ev.ctrl_pressed and not ev.alt_pressed and not ev.meta_pressed
	match k:
		KEY_UP:
			if n > 0:
				select_index(sel - 1, not ev.echo)
			return true
		KEY_DOWN:
			if n > 0:
				select_index(sel + 1, not ev.echo)
			return true
		KEY_PAGEUP:
			select_index(sel - 5)
			return true
		KEY_PAGEDOWN:
			select_index(sel + 5)
			return true
		KEY_HOME:
			select_index(0)
			return true
		KEY_END:
			select_index(n - 1)
			return true
		KEY_LEFT:
			set_diff(PBUtil.DIFFS[maxi(0, PBUtil.DIFFS.find(diff) - 1)])
			return true
		KEY_RIGHT:
			set_diff(PBUtil.DIFFS[mini(3, PBUtil.DIFFS.find(diff) + 1)])
			return true
		KEY_ENTER, KEY_KP_ENTER:
			if ev.echo:
				return true
			if n > 0:
				start_selected()
			else:
				PBKit.sfx("uiSelect")
				pick_files()
			return true
		KEY_TAB:
			if n > 0 and not ev.echo:
				cycle_sort()
			return true
		KEY_ESCAPE, KEY_BACKSPACE:
			if not ev.echo:
				PBKit.sfx("uiBack")
				_go_back()
			return true
		KEY_MENU:
			if n > 0 and not ev.echo:
				open_song_menu()
			return true
	if plain and (pk == KEY_M or (pk == KEY_NONE and k == KEY_M)):
		if n > 0 and not ev.echo:
			open_song_menu()
		return true
	if plain and (pk == KEY_A or (pk == KEY_NONE and k == KEY_A)):
		if not ev.echo:
			PBKit.sfx("uiSelect")
			pick_files()
		return true
	return false


# ================================================================ 테스트·진단
## {count, sel, songId, diff, sort, empty, titles, preview_token, adding, regen_busy}
func debug_state() -> Dictionary:
	var titles: PackedStringArray = PackedStringArray()
	for s: Dictionary in songs:
		titles.append(str(s.get("title", "")))
	return {
		"count": songs.size(),
		"sel": sel,
		"songId": str(current_song().get("id", "")),
		"diff": diff,
		"sort": sort_mode,
		"empty": songs.is_empty(),
		"titles": titles,
		"adding": adder.is_active(),
		"regen_busy": menu.is_busy(),
		"narrow": _narrow,
	}
