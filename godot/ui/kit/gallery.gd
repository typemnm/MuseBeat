extends Control
## 숨은 키트 갤러리 화면(테스트·눈 확인용). 타이틀에서 Ctrl+Shift+K, 또는 router.go("kit_gallery").
## 모든 공용 위젯을 한 화면에 늘어놓고 모달·확인·작업·토스트·파일 대화상자를 열어 볼 수 있다. Esc = 타이틀.

var top_bar: PBTopBar
var buttons: Dictionary = {}          # 이름 → PBButton
var menu_list: PBMenuList
var slider: PBSliderRow
var offset_slider: PBSliderRow
var toggle: PBToggleRow
var stepper: PBStepperRow
var num_stepper: PBStepperRow
var action_row: PBActionRow
var field: PBTextField
var card_list: PBCardList
var key_hints: PBKeyHints
var last_event: String = ""
var _left: VBoxContainer
var _mid: VBoxContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var root: VBoxContainer = PBKit.vbox(0)
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	top_bar = PBTopBar.new("키트 갤러리", "공용 위젯 모음 · 테스트용 숨은 화면")
	var back: PBButton = PBButton.new("돌아가기", "ghost", "sm", "back")
	back.press_sfx = "uiBack"
	back.pressed.connect(_back)
	top_bar.actions.add_child(back)
	root.add_child(top_bar)

	var body: HBoxContainer = PBKit.hbox(24)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(PBKit.margin(body, PBTheme.SCREEN_PAD, 8, PBTheme.SCREEN_PAD, 0))
	body.get_parent().set("size_flags_vertical", Control.SIZE_EXPAND_FILL)

	# 왼쪽: 버튼 · 칩 · 메뉴 목록
	var lp: PBGlassPanel = PBGlassPanel.new()
	lp.set_padding(22, 18, 22, 18)
	lp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lp.size_flags_stretch_ratio = 1.0
	body.add_child(lp)
	_left = PBKit.vbox(12)
	lp.add_child(_left)
	_left.add_child(PBHexLabel.new("버튼"))
	var r1: HBoxContainer = PBKit.hbox(10)
	_left.add_child(r1)
	_add_btn(r1, "primary", PBButton.new("주 버튼", "primary", "md", "play", "Enter"))
	_add_btn(r1, "normal", PBButton.new("보통", "normal", "md", "gear"))
	_add_btn(r1, "danger", PBButton.new("삭제", "danger", "md"))
	var r2: HBoxContainer = PBKit.hbox(10)
	_left.add_child(r2)
	_add_btn(r2, "ghost", PBButton.new("뒤로", "ghost", "sm", "back"))
	var dis: PBButton = PBButton.new("비활성", "normal", "sm")
	dis.disabled = true
	_add_btn(r2, "disabled", dis)
	var pk: PBButton = PBButton.new("÷2", "normal", "md")
	pk.sub_text = "64"
	pk.picked = true
	_add_btn(r2, "picked", pk)
	_add_btn(r2, "kbd", PBButton.new("곡 메뉴", "normal", "sm", "", "M"))

	_left.add_child(PBHexLabel.new("칩 · 배지"))
	var chips: HFlowContainer = HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", 7)
	chips.add_theme_constant_override("v_separation", 7)
	_left.add_child(chips)
	chips.add_child(PBChip.new("BPM [b]128[/b]"))
	chips.add_child(PBChip.new("길이 [b]3:42[/b]"))
	chips.add_child(PBChip.new("BPM [b]174[/b] · 수동", "warn"))
	chips.add_child(PBBadge.new("FULL COMBO", "fc"))
	chips.add_child(PBBadge.new("ALL PERFECT", "ap"))
	chips.add_child(PBBadge.new("NEW RECORD", "newrec"))
	chips.add_child(PBBadge.new("AUTO", "auto"))
	chips.add_child(PBBadge.new("CLEAR", "mint"))

	_left.add_child(PBHexLabel.new("메뉴 목록"))
	menu_list = PBMenuList.new()
	menu_list.add_item("edit", "정보 편집", "제목 · 아티스트")
	menu_list.add_item("bpm", "BPM 조정", "BPM 120 · 자동 감지")
	menu_list.add_item("off", "채보 내보내기", "준비 중", "normal", true)
	menu_list.add_item("delete", "곡 삭제", "되돌릴 수 없음", "danger")
	menu_list.item_activated.connect(func(id: String) -> void:
		last_event = "menu:" + id
		PBKit.toast("메뉴: " + id))
	_left.add_child(menu_list)

	# 가운데: 설정 줄 · 입력 칸
	_mid = PBKit.vbox(16)
	_mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mid.size_flags_stretch_ratio = 1.25
	body.add_child(_mid)
	var g: PBGroup = PBGroup.new("설정 줄")
	_mid.add_child(g)
	slider = PBSliderRow.new("노트 속도", "높을수록 노트가 빠르게 내려옵니다", 1.0, 12.0, 0.5, 0.5, 8.0,
		func(v: float) -> String: return "%.1f" % v + PBTheme.small(" · %.2f초" % (0.35 + (12.0 - v) * 0.2)))
	g.add_row(slider)
	offset_slider = PBSliderRow.new("오디오 오프셋", "양수 = 노트 판정을 늦게 (소리가 늦게 들릴 때)", -300.0, 300.0, 5.0, 1.0, 0.0,
		func(v: float) -> String: return ("+" if v > 0.0 else "") + str(int(v)) + PBTheme.small(" ms"))
	offset_slider.zero_mark = true
	g.add_row(offset_slider)
	toggle = PBToggleRow.new("간편 플릭", "탭 키로도 플릭 노트를 처리", false)
	g.add_row(toggle)
	stepper = PBStepperRow.new("최대 FPS", "0이면 제한 없음", [[0, "제한 없음"], [60, "60"], [120, "120"], [144, "144"], [240, "240"]], 0)
	g.add_row(stepper)
	num_stepper = PBStepperRow.numeric("곡별 오프셋", "Shift = 1ms", -300.0, 300.0, 10.0, 1.0, 0.0,
		func(v: float) -> String: return ("+" if v > 0.0 else "") + str(int(v)) + " ms") as PBStepperRow
	g.add_row(num_stepper)
	action_row = PBActionRow.new("오프셋 측정", "박자 소리에 맞춰 눌러 추천 값을 찾아요", "측정하기")
	action_row.activated.connect(func() -> void:
		last_event = "action"
		PBKit.toast("측정하기"))
	g.add_row(action_row)
	var fp: PBGlassPanel = PBGlassPanel.new()
	fp.set_padding(22, 18, 22, 18)
	_mid.add_child(fp)
	field = PBTextField.new("직접 입력 (40–300, 소수점 가능)", "", "예: 174", 8)
	field.live_validate = true
	field.validator = func(t: String) -> String:
		var raw: String = t.strip_edges().replace(",", ".")
		if raw.is_empty():
			return ""
		if not raw.is_valid_float() or float(raw) < 40.0 or float(raw) > 300.0:
			return "40~300 사이의 숫자를 입력해 주세요"
		return ""
	fp.add_child(field)

	# 오른쪽: 카드 목록
	card_list = PBCardList.new()
	card_list.size_flags_stretch_ratio = 0.95
	body.add_child(card_list)
	var names: Array = [["Aurora Lane", "프리즘 테스트"], ["별빛 전주곡", "아티스트 미상"], ["Glass Horizon", "Midnight Spectra"],
		["Neon Tide", "Coral Arcade"], ["Paper Comet", "Hoshi"], ["Violet Hour", "Seren"], ["Mint Static", "Lumen"],
		["Lemon Drop", "Kite"], ["Deep Blue Run", "Oriel"], ["Cascade", "Nova"]]
	for i in names.size():
		var c: PBCard = PBCard.make(names[i][0], names[i][1], "Lv %d" % (8 + i), float(i * 37 % 360))
		card_list.add_card(c)
	card_list.select(0, false, false)
	card_list.activated.connect(func(i: int) -> void:
		last_event = "card:%d" % i
		PBKit.toast("카드 %d 실행" % i))

	# 아래: 대화상자 버튼 줄 + 키 힌트
	var dlg: HBoxContainer = PBKit.hbox(10)
	dlg.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(PBKit.margin(dlg, PBTheme.SCREEN_PAD, 16, PBTheme.SCREEN_PAD, 4))
	_add_btn(dlg, "modal", PBButton.new("모달", "normal", "sm"))
	_add_btn(dlg, "confirm", PBButton.new("확인 대화상자", "normal", "sm"))
	_add_btn(dlg, "jobs", PBButton.new("작업 진행", "normal", "sm"))
	_add_btn(dlg, "toast", PBButton.new("토스트", "normal", "sm"))
	_add_btn(dlg, "toast_err", PBButton.new("오류 토스트", "normal", "sm"))
	_add_btn(dlg, "file", PBButton.new("파일 열기", "normal", "sm", "folder"))
	buttons["modal"].pressed.connect(func() -> void: demo_modal())
	buttons["confirm"].pressed.connect(func() -> void: await demo_confirm())
	buttons["jobs"].pressed.connect(func() -> void: demo_jobs())
	buttons["toast"].pressed.connect(func() -> void: PBKit.toast("정렬: 제목순"))
	buttons["toast_err"].pressed.connect(func() -> void: PBKit.toast("채보를 가져오지 못했어요 · 파일이 너무 커요", "err"))
	buttons["file"].pressed.connect(func() -> void: await demo_file())
	key_hints = PBKeyHints.new([[["↑", "↓"], "항목"], [["←", "→"], "값 조절 (", ["Shift"], "미세)"], ["Enter", "전환"], ["Esc", "돌아가기"]])
	root.add_child(PBKit.margin(key_hints, 32, 10, 32, 18))


func _add_btn(parent: Control, id: String, b: PBButton) -> PBButton:
	buttons[id] = b
	parent.add_child(b)
	if not b.pressed.is_connected(_note.bind(id)):
		b.pressed.connect(_note.bind(id))
	return b


func _note(id: String) -> void:
	last_event = "button:" + id


func enter(_params: Dictionary) -> void:
	(func() -> void:
		if is_visible_in_tree():
			buttons["primary"].grab_focus()).call_deferred()


func leave() -> void:
	pass


func screen_input(event: InputEvent) -> bool:
	var ev: InputEventKey = event as InputEventKey
	if ev == null or not ev.pressed:
		return false
	if PBNav.is_back(ev) and not (get_viewport().gui_get_focus_owner() is LineEdit):
		if not ev.echo:
			PBKit.sfx("uiBack")
			_back()
		return true
	return PBNav.handle_key(event, self, {"wrap": false})


func _back() -> void:
	var r: Node = PBKit.router()
	if r != null:
		r.call("go", "title", {}, "back")


# ---------------------------------------------------------------- 데모(테스트도 부른다)
func demo_modal() -> PBModal:
	var list: PBMenuList = PBMenuList.new()
	list.add_item("a", "첫 번째 항목", "설명")
	list.add_item("b", "두 번째 항목", "설명")
	var m: PBModal = PBKit.modal({
		"title": "곡 메뉴", "sub": "프리즘 테스트", "body": list,
		"buttons": [{"label": "닫기", "value": null}],
	})
	list.item_activated.connect(func(id: String) -> void: m.close("item:" + id))
	return m


func demo_confirm() -> bool:
	var ok: bool = await PBKit.confirm("곡 삭제", PBTheme.strong("프리즘 테스트") + " 을(를) 삭제할까요?\n음원, 채보, 기록이 모두 사라지며 되돌릴 수 없습니다.", "삭제", true)
	PBKit.toast("확인" if ok else "취소")
	return ok


func demo_jobs() -> PBJobsModal:
	var jm: PBJobsModal = PBKit.jobs("곡 추가")
	var a: PBJobRow = jm.add_job("Aurora Lane - 프리즘 테스트.wav")
	var b: PBJobRow = jm.add_job("broken-file.mp3")
	var c: PBJobRow = jm.add_job("Midnight Spectra — Glass Horizon (Extended Night Mix With A Very Long Title).ogg")
	a.set_progress(0.6, "온셋 검출")
	b.fail("실패", "지원하지 않는 형식이에요")
	c.set_progress(0.1, "디코드 중")
	var tw: Tween = create_tween()
	tw.tween_method(func(p: float) -> void:
		if is_instance_valid(a):
			a.set_progress(p, "박자 추정")
		if is_instance_valid(c):
			c.set_progress(p * 0.8, "노트 배치"), 0.6, 1.0, 1.2)
	tw.tween_callback(func() -> void:
		if is_instance_valid(a):
			a.done()
			c.done("완료 · 4개 난이도")
			jm.finish())
	return jm


func demo_file() -> void:
	var paths: PackedStringArray = await PBFilePicker.open_files("곡 추가", PBFilePicker.AUDIO_FILTERS)
	PBKit.toast("고른 파일 %d개" % paths.size())
