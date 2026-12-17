extends "res://tests/ui_test_base.gd"
## UIKIT 화면 테스트: 라우터·타이틀·자리표시 화면·키트 위젯(갤러리)·모달·확인·작업·토스트·파일 대화상자·배치 넘침.

var router: Control


func before_all() -> void:
	await set_window_size(Vector2i(1600, 900))
	router = await open_main()
	check(router != null, "메인 씬(라우터)이 열린다")
	await _settle()


func _settle() -> void:
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 2.0)
	await wait_frames(3)


func _go(screen_name: String, dir: String = "fwd") -> void:
	router.call("go", screen_name, {}, dir)
	await _settle()


func _focus() -> Control:
	return root.gui_get_focus_owner()


func _gallery() -> Control:
	return router.call("screen", "kit_gallery") as Control


func after_each() -> void:
	PBKit.close_all_modals(true)
	await wait_frames(2)
	await wait_seconds(0.25)


# ---------------------------------------------------------------- 타이틀
func test_title_screen() -> void:
	section("타이틀")
	check_eq(router.get("current"), "title", "처음 화면은 타이틀")
	check(router.is_in_group("router"), "라우터 그룹")
	check(find_text("플레이") != null, "플레이 버튼")
	check(find_text("곡 추가") != null, "곡 추가 버튼")
	check(find_text("설정") != null, "설정 버튼")
	check(find_text("종료") != null, "종료 버튼")
	check(find_text("또는 클릭으로 시작") != null, "시작 안내")
	check(find_text("PRISMA BEAT · v") != null, "버전 표시")
	var lib: Control = find_text("라이브러리")
	check(lib != null and str(lib.get("text")).contains("비어 있어요"), "빈 라이브러리 안내")
	await wait_seconds(0.4)
	var path: String = await screenshot("ui_kit_title")
	check(FileAccess.file_exists(path), "타이틀 스크린샷")
	check(not is_blank(last_shot), "빈 화면이 아니다")
	# 로고 영역에 그림이 있다
	var gem_ink: int = count_pixels_unlike(last_shot, PBTheme.BG0, 0.2, Rect2i(700, 120, 200, 200))
	check(gem_ink > 3000, "보석 로고가 그려진다 (%d)" % gem_ink)
	var bg: PBBackground = router.call("get_background")
	check(bg.visible and bg.is_animating(), "타이틀에서 배경이 움직인다")

	section("타이틀 키보드")
	var title: Control = router.get("current_screen")
	var play: PBButton = title.get("btn_play")
	var add: PBButton = title.get("btn_add")
	var quit_b: PBButton = title.get("btn_quit")
	check(_focus() == play, "처음 포커스는 플레이")
	await key_tap(KEY_DOWN)
	check(_focus() == add, "↓ → 곡 추가")
	await key_tap(KEY_UP)
	await key_tap(KEY_UP)
	check(_focus() == quit_b, "맨 위에서 ↑ → 맨 아래(종료)로 돈다")
	await key_tap(KEY_DOWN)
	check(_focus() == play, "맨 아래에서 ↓ → 플레이")
	# 마우스를 움직여 올리면 포커스
	mouse_move(add.get_global_rect().get_center() + Vector2(0, -3))
	await wait_frames(1)
	mouse_move(add.get_global_rect().get_center())
	await wait_frames(2)
	check(_focus() == add, "마우스를 올리면 포커스가 옮겨진다")
	mouse_move(Vector2(40, 40))
	play.grab_focus()
	await wait_frames(1)

	section("Enter로 화면 전환 + 전환 중 입력 막힘")
	await key_tap(KEY_ENTER)
	check_eq(router.get("current"), "select", "Enter(플레이) → 곡 선택")
	check(bool(router.call("is_transitioning")), "전환 중")
	await key_tap(KEY_ESCAPE)
	check_eq(router.get("current"), "select", "전환 중 키는 막힌다")
	await _settle()
	check(not bool(router.call("is_transitioning")), "250ms 뒤 전환 끝")
	var sel: Control = router.get("current_screen")
	check(sel != null and sel.visible and sel.position == Vector2.ZERO and is_equal_approx(sel.modulate.a, 1.0), "새 화면이 제자리에 보인다")
	check(not title.visible, "타이틀은 숨겨진다")
	await _go("title", "back")
	check_eq(router.get("current"), "title", "뒤로 → 타이틀")
	await wait_frames(2)
	check(_focus() == play, "타이틀로 돌아오면 플레이에 포커스")

	section("클릭")
	await click_node(title.get("btn_settings"))
	check_eq(router.get("current"), "settings", "설정 클릭 → settings")
	await _settle()
	await _go("title", "back")


# ---------------------------------------------------------------- 자리표시 화면
func test_placeholder_screen() -> void:
	section("없는 화면 → 자리표시")
	await _go("zz_missing_screen")
	check_eq(router.get("current"), "zz_missing_screen", "없는 화면으로도 전환된다")
	check(find_text("아직 준비 중인 화면이에요") != null, "자리표시 안내")
	check(find_text("res://ui/screens/zz_missing_screen.gd") != null, "찾은 경로를 보여 준다")
	await screenshot("ui_kit_placeholder")
	check(not is_blank(last_shot), "자리표시 스크린샷")
	await key_tap(KEY_ESCAPE)
	check_eq(router.get("current"), "title", "Esc → 타이틀")
	await _settle()
	await _go("zz_missing_screen")
	await key_tap(KEY_ENTER)
	check_eq(router.get("current"), "title", "Enter(타이틀로) → 타이틀")
	await _settle()
	await _go("bad.name")
	check(find_text("화면 이름이 올바르지 않아요") != null, "이상한 이름도 자리표시")
	await _go("title", "back")


# ---------------------------------------------------------------- 배경
func test_background_modes() -> void:
	section("배경")
	var bg: PBBackground = router.call("get_background")
	await _go("play")
	check_eq(bg.mode, "hidden", "play 화면에서는 배경을 숨긴다")
	check(not bg.is_animating(), "play 화면에서는 배경 처리를 멈춘다")
	router.call("set_background_mode", "dim")
	await wait_frames(2)
	check(bg.visible and not bg.is_animating(), "set_background_mode(dim): 보이지만 멈춤")
	await _go("title", "back")
	check_eq(bg.mode, "normal", "타이틀로 오면 다시 normal")
	var n0: int = bg.frames_drawn
	await wait_seconds(0.4)
	check(bg.frames_drawn - n0 >= 5 and bg.frames_drawn - n0 <= 16, "배경은 약 30fps로만 갱신 (%d/0.4s)" % (bg.frames_drawn - n0))


# ---------------------------------------------------------------- 갤러리 위젯
func test_gallery_widgets() -> void:
	section("갤러리")
	await _go("kit_gallery")
	var g: Control = _gallery()
	check(g != null and g.visible, "숨은 갤러리 화면")
	await wait_seconds(0.3)
	await screenshot("ui_kit_gallery")
	var buttons: Dictionary = g.get("buttons")

	section("버튼")
	await click_node(buttons["normal"])
	check_eq(g.get("last_event"), "button:normal", "클릭 → pressed")
	(buttons["danger"] as PBButton).grab_focus()
	await key_tap(KEY_ENTER)
	check_eq(g.get("last_event"), "button:danger", "Enter → pressed")
	g.set("last_event", "")
	(buttons["primary"] as PBButton).grab_focus()
	await key_tap(KEY_SPACE)
	check_eq(g.get("last_event"), "button:primary", "Space → pressed")
	g.set("last_event", "")
	await click_node(buttons["disabled"])
	check_eq(g.get("last_event"), "", "비활성 버튼은 눌리지 않는다")
	(buttons["ghost"] as PBButton).grab_focus()
	await key_tap(KEY_RIGHT)
	check(_focus() != buttons["disabled"], "→ 이동은 비활성 버튼을 건너뛴다")

	section("슬라이더 줄")
	var slider: PBSliderRow = g.get("slider")
	slider.grab_focus()
	await key_tap(KEY_RIGHT)
	check_near(slider.value, 8.5, 0.001, "→ = 한 칸(0.5)")
	await key_tap(KEY_LEFT)
	await key_tap(KEY_LEFT)
	check_near(slider.value, 7.5, 0.001, "← ← = 두 칸 내림")
	check(str(slider.value_label.text).contains("7.5"), "값 칸이 바뀐다")
	var off: PBSliderRow = g.get("offset_slider")
	off.grab_focus()
	await key_tap(KEY_RIGHT)
	check_near(off.value, 5.0, 0.001, "오프셋 → = 5")
	key_down(KEY_SHIFT)
	await key_tap(KEY_RIGHT)
	key_up(KEY_SHIFT)
	check_near(off.value, 6.0, 0.001, "Shift+→ = 미세(1)")
	var bar: Control = off.control_slot.get_child(0)
	var br: Rect2 = bar.get_global_rect()
	var box: Dictionary = {"n": 0}
	off.value_changed.connect(func(_v: float) -> void: box["n"] = int(box["n"]) + 1)
	await click(Vector2(br.position.x + 9.0 + (br.size.x - 18.0) * 0.75, br.get_center().y))
	check_near(off.value, 150.0, 5.0, "마우스 클릭 위치로 값이 간다(¾ → +150)")
	await drag(Vector2(br.position.x + 9.0 + (br.size.x - 18.0) * 0.75, br.get_center().y), Vector2(br.position.x + 9.0, br.get_center().y), 6)
	check_near(off.value, -300.0, 0.001, "왼쪽 끝으로 끌면 최솟값")
	check(int(box["n"]) >= 2, "value_changed가 난다")
	check(off.has_focus(), "슬라이더를 누르면 그 줄에 포커스")

	section("토글 줄")
	var tg: PBToggleRow = g.get("toggle")
	tg.grab_focus()
	await key_tap(KEY_ENTER)
	check(tg.on, "Enter → 켜짐")
	check(str(tg.value_label.text).contains("켜짐"), "값 칸 '켜짐'")
	await click_node(tg)
	check(not tg.on, "클릭 → 꺼짐")
	await key_tap(KEY_LEFT)
	check(tg.on, "← → 전환")

	section("스테퍼 줄")
	var st: PBStepperRow = g.get("stepper")
	st.grab_focus()
	await key_tap(KEY_RIGHT)
	check_eq(st.value, 60, "→ = 다음 선택지")
	var next_btn: Control = st.control_slot.get_child(2)
	await click_node(next_btn)
	check_eq(st.value, 120, "› 클릭 = 다음")
	await key_tap(KEY_LEFT)
	await key_tap(KEY_LEFT)
	await key_tap(KEY_LEFT)
	check_eq(st.value, 0, "처음에서 멈춘다")
	check_eq(st.value_text(), "제한 없음", "선택지 이름")
	var ns: PBStepperRow = g.get("num_stepper")
	ns.grab_focus()
	await key_tap(KEY_RIGHT)
	key_down(KEY_SHIFT)
	await key_tap(KEY_RIGHT)
	key_up(KEY_SHIFT)
	check_near(float(ns.value), 11.0, 0.001, "숫자 스테퍼 → 10, Shift+→ 1")

	section("동작 줄")
	var ar: PBActionRow = g.get("action_row")
	ar.grab_focus()
	await key_tap(KEY_ENTER)
	check_eq(g.get("last_event"), "action", "Enter → activated")

	section("글자 칸 검증")
	var f: PBTextField = g.get("field")
	await click_node(f.line_edit)
	check(f.line_edit.has_focus(), "클릭하면 입력 칸에 포커스")
	await type_text("12a")
	check_eq(f.get_message(), "40~300 사이의 숫자를 입력해 주세요", "잘못된 값이면 메시지")
	check(f.message.visible, "메시지가 보인다")
	await screenshot("ui_kit_field_error")
	f.text = ""
	await type_text("128")
	check_eq(f.get_message(), "", "맞는 값이면 메시지가 사라진다")
	check(f.validate(), "validate() 통과")
	await key_tap(KEY_LEFT)
	check(f.line_edit.has_focus(), "입력 칸에서 ←는 글자 이동(포커스 유지)")
	await key_tap(KEY_DOWN)
	check(not f.line_edit.has_focus(), "입력 칸에서 ↓는 다음 항목으로")

	section("카드 목록")
	var cl: PBCardList = g.get("card_list")
	var changes: Dictionary = {"n": 0, "act": -1}
	cl.selection_changed.connect(func(_i: int) -> void: changes["n"] = int(changes["n"]) + 1)
	cl.activated.connect(func(i: int) -> void: changes["act"] = i)
	var c1: PBCard = cl.get_card(1)
	await click_node(c1)
	check_eq(cl.selected, 1, "클릭 → 선택")
	check(cl.has_focus(), "목록에 포커스")
	await key_tap(KEY_DOWN)
	check_eq(cl.selected, 2, "↓ → 다음 카드")
	await wheel(cl.get_global_rect().get_center(), 3)
	check_eq(cl.selected, 5, "휠 세 칸 → 세 카드 아래")
	await wheel(cl.get_global_rect().get_center(), -1)
	check_eq(cl.selected, 4, "휠 위로 한 칸")
	await key_tap(KEY_END)
	check_eq(cl.selected, cl.count() - 1, "End → 마지막")
	await wait_until(func() -> bool: return cl.is_settled(), 2.0)
	var last: PBCard = cl.get_card(cl.count() - 1)
	check(cl.get_global_rect().encloses(last.get_global_rect().grow(-1.0)), "선택한 카드가 보이도록 스크롤된다")
	await key_tap(KEY_ENTER)
	check_eq(changes["act"], cl.count() - 1, "Enter → activated")
	check(int(changes["n"]) >= 4, "selection_changed")
	await screenshot("ui_kit_cards_scrolled")

	section("메뉴 목록")
	var ml: PBMenuList = g.get("menu_list")
	ml.focus_item()
	await key_tap(KEY_DOWN)
	await key_tap(KEY_DOWN)
	check(_focus() == ml.get_item("delete"), "↓↓: 비활성 줄은 건너뛴다")
	await key_tap(KEY_ENTER)
	await wait_frames(2)
	check_eq(g.get("last_event"), "menu:delete", "Enter → item_activated")


# ---------------------------------------------------------------- 모달
func test_modal_focus_trap_and_stack() -> void:
	section("모달")
	await _go("kit_gallery")
	var g: Control = _gallery()
	var behind: PBButton = (g.get("buttons") as Dictionary)["normal"]
	behind.grab_focus()
	var m: PBModal = g.call("demo_modal")
	await wait_seconds(0.35)
	check(PBKit.modal_open() and PBKit.top_modal() == m, "모달이 열린다")
	check(m.is_ancestor_of(_focus()), "처음 포커스가 모달 안")
	await screenshot("ui_kit_modal")
	for i in 6:
		await key_tap(KEY_DOWN)
		check(m.is_ancestor_of(_focus()), "↓ %d번째도 모달 안(포커스 가두기)" % (i + 1))
	await key_tap(KEY_TAB)
	check(m.is_ancestor_of(_focus()), "Tab도 모달 안")
	behind.grab_focus()
	await wait_frames(2)
	check(m.is_ancestor_of(_focus()), "밖으로 옮긴 포커스를 되돌린다")
	g.set("last_event", "")
	await key_tap(KEY_A)
	check(router.get("current") == "kit_gallery", "모달이 열려 있으면 화면 키가 막힌다")
	await click(behind.get_global_rect().get_center() + Vector2(0, -400))
	await wait_frames(2)
	check_eq(g.get("last_event"), "", "배경 너머 버튼은 눌리지 않는다")

	section("모달 쌓기")
	var m1: PBModal = PBKit.modal({"title": "첫째", "body": "본문", "buttons": [{"label": "닫기", "value": null}, {"label": "확인", "value": "ok", "kind": "primary"}]})
	await wait_seconds(0.3)
	var f1: Control = _focus()
	check(m1.is_ancestor_of(f1), "첫째 모달 포커스")
	var m2: PBModal = PBKit.modal({"title": "둘째", "body": "위에 쌓인 모달", "buttons": [{"label": "닫기", "value": "c2"}]})
	await wait_seconds(0.3)
	check_eq(PBKit.modal_count(), 3, "모달 3개가 쌓였다")
	check(m2.is_ancestor_of(_focus()), "맨 위 모달에 포커스")
	var res: Dictionary = {}
	m2.closed.connect(func(v: Variant) -> void: res["m2"] = v)
	await key_tap(KEY_ESCAPE)
	check(res.has("m2") and res["m2"] == null, "Esc는 맨 위 모달만 닫는다(값 null)")
	check(PBKit.top_modal() == m1, "그 아래 모달이 맨 위")
	await wait_frames(2)
	check(_focus() == f1, "아래 모달의 포커스가 돌아온다")
	m1.closed.connect(func(v: Variant) -> void: res["m1"] = v)
	await key_tap(KEY_ENTER)
	check_eq(res.get("m1"), "ok", "Enter = 포커스된 주 버튼 값")
	await wait_seconds(0.25)
	check(PBKit.top_modal() == m, "처음 모달이 남는다")
	m.closed.connect(func(v: Variant) -> void: res["m"] = v)
	var b_item: PBButton = PBNav.focusables(m.panel)[1] as PBButton
	await click_node(b_item)
	check_eq(res.get("m"), "item:b", "본문 메뉴 클릭 → 그 값으로 닫힘")
	await wait_seconds(0.25)
	check(not PBKit.modal_open(), "모두 닫혔다")
	check(_focus() == behind, "모달을 열기 전 포커스로 돌아간다")

	section("배경 클릭으로 닫기 / 닫을 수 없는 모달")
	var m3: PBModal = PBKit.modal({"title": "배경 클릭", "body": "밖을 누르면 닫혀요", "buttons": [{"label": "확인", "value": true, "kind": "primary"}]})
	await wait_seconds(0.3)
	m3.closed.connect(func(v: Variant) -> void: res["m3"] = v)
	await click(Vector2(60, 450))
	check(res.has("m3") and res["m3"] == null, "배경 클릭 → 닫힘(null)")
	await wait_seconds(0.25)
	var m4: PBModal = PBKit.modal({"title": "잠김", "body": "닫을 수 없어요", "closable": false, "buttons": [{"label": "확인", "value": 1, "kind": "primary"}]})
	await wait_seconds(0.3)
	await key_tap(KEY_ESCAPE)
	await click(Vector2(60, 450))
	check(PBKit.top_modal() == m4, "closable=false면 Esc·배경 클릭으로 닫히지 않는다")
	var kept: Dictionary = {"n": 0}
	var m5: PBModal = PBKit.modal({"title": "on_button", "body": "", "buttons": [{"label": "유지", "value": "keep", "kind": "primary"}],
		"on_button": func(v: Variant, _mm: PBModal) -> bool:
			kept["n"] = int(kept["n"]) + 1
			return v != "keep"})
	await wait_seconds(0.3)
	await key_tap(KEY_ENTER)
	check(int(kept["n"]) == 1 and PBKit.top_modal() == m5, "on_button이 false면 열린 채로")
	m5.close("x")
	m4.close(null)
	await wait_seconds(0.25)


# ---------------------------------------------------------------- 확인 대화상자
func test_confirm_dialog() -> void:
	section("확인 대화상자")
	await _go("kit_gallery")
	var box: Dictionary = {}
	var ask: Callable = func(danger: bool, focus_cancel: bool) -> void:
		box["r"] = await PBKit.confirm("곡 삭제", "정말 지울까요?", "삭제", danger, focus_cancel)
	ask.call(true, false)
	await wait_seconds(0.3)
	var top: PBModal = PBKit.top_modal()
	check(top != null and _focus() == top.get_button(false), "위험 확인: 처음 포커스는 취소")
	await screenshot("ui_kit_confirm")
	await key_tap(KEY_ENTER)
	await wait_frames(1)
	check(box.has("r") and box["r"] == false, "취소에서 Enter → false")
	await wait_seconds(0.25)
	box.clear()
	ask.call(true, false)
	await wait_seconds(0.3)
	await key_tap(KEY_RIGHT)
	await key_tap(KEY_ENTER)
	await wait_frames(1)
	check(box.get("r") == true, "→ 삭제 → Enter → true")
	await wait_seconds(0.25)
	box.clear()
	ask.call(false, false)
	await wait_seconds(0.3)
	top = PBKit.top_modal()
	check(_focus() == top.get_button(true), "보통 확인: 처음 포커스는 확인")
	await key_tap(KEY_ESCAPE)
	await wait_frames(1)
	check(box.get("r") == false, "Esc → false")
	await wait_seconds(0.25)
	box.clear()
	ask.call(false, true)
	await wait_seconds(0.3)
	top = PBKit.top_modal()
	check(_focus() == top.get_button(false), "focus_cancel: 처음 포커스는 취소")
	await click_node(top.get_button(true))
	await wait_frames(1)
	check(box.get("r") == true, "확인 클릭 → true")
	await wait_seconds(0.25)


# ---------------------------------------------------------------- 작업 진행 모달
func test_jobs_modal() -> void:
	section("작업 진행 모달")
	await _go("kit_gallery")
	var jm: PBJobsModal = PBKit.jobs("곡 추가")
	var a: PBJobRow = jm.add_job("Aurora Lane - 프리즘 테스트.wav")
	var b: PBJobRow = jm.add_job("broken-file.mp3")
	await wait_seconds(0.3)
	check_eq(jm.sub_label.text, "0 / 2 처리됨", "요약: 0 / 2 처리됨")
	var close_b: PBButton = jm.get_button("jobs-close")
	check(close_b.disabled and close_b.text == "처리 중…", "처리 중에는 닫기 버튼이 꺼져 있다")
	check_eq(a.status_label.text, "대기 중", "처음 상태 '대기 중'")
	a.set_progress(0.5, "온셋 검출")
	check_eq(a.status_label.text, "50%", "진행률 표시")
	check_eq(a.stage_label.text, "온셋 검출", "단계 표시")
	await wait_seconds(0.3)
	check_near(a.bar.shown_value(), 0.5, 0.02, "막대가 따라간다")
	await screenshot("ui_kit_jobs_running")
	await key_tap(KEY_ESCAPE)
	check(PBKit.top_modal() == jm, "처리 중에는 Esc로 닫히지 않는다")
	a.done()
	check_eq(jm.sub_label.text, "1 / 2 처리됨", "하나 끝")
	b.fail("실패", "지원하지 않는 형식이에요")
	check_eq(jm.sub_label.text, "완료 1 · 실패 1", "요약: 완료 1 · 실패 1")
	check_eq(b.state, "error", "실패 상태")
	jm.finish()
	await wait_frames(2)
	check(not close_b.disabled and close_b.text == "확인", "finish → 확인 버튼")
	check(_focus() == close_b, "확인 버튼에 포커스")
	await wait_seconds(0.25)
	await screenshot("ui_kit_jobs_done")
	var res: Dictionary = {}
	jm.closed.connect(func(v: Variant) -> void: res["v"] = v)
	await key_tap(KEY_ENTER)
	check_eq(res.get("v"), "close", "Enter → 'close'로 닫힘")
	await wait_seconds(0.25)
	# auto_finish
	var jm2: PBJobsModal = PBKit.jobs("채보 재생성")
	jm2.auto_finish = true
	var j: PBJobRow = jm2.add_job("곡")
	j.done()
	check(not jm2.is_busy(), "auto_finish: 다 끝나면 자동으로 finish")
	jm2.close("close")
	await wait_seconds(0.25)


# ---------------------------------------------------------------- 토스트
func test_toast_queue() -> void:
	section("토스트")
	await _go("kit_gallery")
	var layer: PBToastLayer = router.call("get_toast_layer")
	layer.clear()
	PBKit.toast("첫 번째 알림")
	PBKit.toast("저장했어요", "ok")
	PBKit.toast("채보를 가져오지 못했어요 · 파일이 너무 커요", "err")
	PBKit.toast("네 번째(기다림)")
	PBKit.toast("다섯 번째(기다림)", "", 800)
	await wait_seconds(0.35)
	check_eq(layer.visible_messages().size(), 3, "한 번에 3개까지 보인다")
	check_eq(layer.queued_count(), 2, "나머지 2개는 기다린다")
	await screenshot("ui_kit_toasts")
	check(await wait_until(func() -> bool: return layer.visible_messages().has("다섯 번째(기다림)"), 6.0), "기다리던 토스트가 차례로 나온다")
	check(await wait_until(func() -> bool: return layer.visible_messages().is_empty() and layer.queued_count() == 0, 8.0), "시간이 지나면 모두 사라진다")
	PBKit.toast("짧게", "", 300)
	check(await wait_until(func() -> bool: return layer.visible_messages().is_empty(), 1.5), "ms 뒤 자동으로 사라진다")


# ---------------------------------------------------------------- 파일 대화상자
func test_file_picker() -> void:
	section("파일 대화상자")
	PBFilePicker.override = func(mode: String, _filters: PackedStringArray, default_name: String) -> PackedStringArray:
		if mode == "save":
			return PackedStringArray(["/tmp/x/" + default_name])
		return PackedStringArray(["/a/1.mp3", "/a/2.ogg"] if mode == "open_multi" else ["/a/1.mp3"])
	var many: PackedStringArray = await PBFilePicker.open_files("곡 추가", PBFilePicker.AUDIO_FILTERS)
	check_eq(many, PackedStringArray(["/a/1.mp3", "/a/2.ogg"]), "override: 여러 파일")
	var one: String = await PBFilePicker.open_file("채보 가져오기", PBFilePicker.CHART_FILTERS)
	check_eq(one, "/a/1.mp3", "override: 파일 하나")
	var sv: String = await PBFilePicker.save_file("내보내기", PBFilePicker.CHART_FILTERS, "a - b.pbchart.json")
	check_eq(sv, "/tmp/x/a - b.pbchart.json", "override: 저장 이름")
	PBFilePicker.override = Callable()

	PBFilePicker.force_fallback = true
	var dir: String = make_temp_dir("picker")
	var fa: FileAccess = FileAccess.open(dir + "song.wav", FileAccess.WRITE)
	fa.store_string("x")
	fa.close()
	PBFilePicker.last_dir = dir
	var box: Dictionary = {}
	var opener: Callable = func() -> void:
		box["p"] = await PBFilePicker.open_file("곡 추가", PBFilePicker.AUDIO_FILTERS)
	opener.call()
	await wait_frames(4)
	var dlg: FileDialog = PBFilePicker.active_dialog
	check(dlg != null and dlg.visible, "대체 FileDialog가 뜬다")
	if dlg != null:
		check_eq(dlg.file_mode, FileDialog.FILE_MODE_OPEN_FILE, "열기 모드")
		check(dlg.current_dir.trim_suffix("/") == dir.trim_suffix("/"), "마지막 폴더에서 시작")
		check_eq(dlg.title, "곡 추가", "대화상자 제목")
		await wait_seconds(0.2)
		await screenshot("ui_kit_file_dialog")
		dlg.file_selected.emit(dir + "song.wav")
		await wait_frames(2)
		check_eq(box.get("p"), dir + "song.wav", "고른 경로가 await로 돌아온다")
	box.clear()
	var saver: Callable = func() -> void:
		box["s"] = await PBFilePicker.save_file("채보 내보내기", PBFilePicker.CHART_FILTERS, "아티스트 - 제목.pbchart.json")
	saver.call()
	await wait_frames(4)
	dlg = PBFilePicker.active_dialog
	check(dlg != null and dlg.file_mode == FileDialog.FILE_MODE_SAVE_FILE, "저장 모드")
	if dlg != null:
		check_eq(dlg.current_file, "아티스트 - 제목.pbchart.json", "기본 파일 이름")
		dlg.canceled.emit()
		await wait_frames(2)
		check(box.has("s") and box["s"] == "", "취소 → 빈 문자열")
	check(PBFilePicker.active_dialog == null, "대화상자가 정리된다")
	PBFilePicker.force_fallback = false
	await wait_frames(2)


# ---------------------------------------------------------------- 배치 넘침
func _overflow_problems(start: Node, vp: Rect2) -> Array[String]:
	var out: Array[String] = []
	_walk(start, vp, out)
	return out


func _walk(n: Node, vp: Rect2, out: Array[String]) -> void:
	var c: Control = n as Control
	if c != null:
		if not c.is_visible_in_tree():
			return
		if c is PBModal or c is PBToastLayer or c is PBBackground:
			return
		var r: Rect2 = c.get_global_rect()
		if r.size.x > 0.0 and r.size.y > 0.0 and not vp.grow(1.0).encloses(r) and not (c.get_parent() is PBCardList) \
				and not (c is PBCard) and c.name != "Screens" and c.name != "TransitionBlocker":
			out.append("%s 화면 밖 %s" % [c.get_path(), r])
		var minsz: Vector2 = c.get_combined_minimum_size()
		if minsz.x > c.size.x + 1.0 or minsz.y > c.size.y + 1.0:
			out.append("%s 최소 크기 %s > 크기 %s" % [c.get_path(), minsz, c.size])
		if c is Label:
			var l: Label = c
			if l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and l.autowrap_mode == TextServer.AUTOWRAP_OFF and not l.clip_text:
				var f: Font = l.get_theme_font("font")
				var w: float = f.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
				if w > l.size.x + 2.0:
					out.append("%s 글자 넘침 %.0f > %.0f" % [l.get_path(), w, l.size.x])
	if c is PBCardList:
		return  # 카드 목록은 안쪽을 잘라서(clip) 그린다. 스크롤로 밖에 걸친 카드는 정상.
	for ch in n.get_children():
		_walk(ch, vp, out)


func test_layout_no_overflow() -> void:
	for ws: Vector2i in [Vector2i(1600, 900), Vector2i(1280, 720), Vector2i(1280, 1024)]:
		await set_window_size(ws)
		await wait_frames(3)
		var vp: Rect2 = Rect2(Vector2.ZERO, viewport_size())
		section("배치 %dx%d (캔버스 %s)" % [ws.x, ws.y, vp.size])
		for scr: String in ["title", "kit_gallery", "zz_missing_screen"]:
			await _go(scr)
			await wait_frames(3)
			var probs: Array[String] = _overflow_problems(router.get("current_screen"), vp)
			check(probs.is_empty(), "%s: 넘침 없음 %s" % [scr, "" if probs.is_empty() else str(probs.slice(0, 4))])
			if ws == Vector2i(1280, 720) and scr != "zz_missing_screen":
				await screenshot("ui_kit_%s_1280x720" % scr)
		var g: Control = _gallery()
		var m: PBJobsModal = PBKit.jobs("곡 추가")
		for i in 6:
			m.add_job("아주 긴 파일 이름 — Midnight Spectra Glass Horizon Extended Night Mix %d.ogg" % i).set_progress(0.1 * i, "분석 중")
		await wait_seconds(0.35)
		var mp: Rect2 = m.panel.get_global_rect()
		check(vp.encloses(mp), "작업 모달(6개)이 화면 안 %s" % mp)
		if ws == Vector2i(1280, 1024):
			await screenshot("ui_kit_jobs_tall")
		m.finish()
		m.close("close")
		await wait_seconds(0.25)
		if g != null:
			pass
	await set_window_size(Vector2i(1600, 900))
	await _go("title", "back")
