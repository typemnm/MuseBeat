extends "res://tests/ui_test_base.gd"
## 곡 선택 화면(SHELL-A) 화면 테스트: 빈 상태, 곡 추가(대화상자·끌어다 놓기 진입점), 손상 파일, 탐색·정렬·난이도,
## 곡 메뉴(정보 편집, 곡별 오프셋, BPM 조정, 재생성, 내보내기/가져오기, 삭제), Enter로 플레이 이동, 배치.
## 합성 WAV를 임시 폴더에 쓰고, 새 PB_DATA_DIR에서 돈다. 스크린샷: tests/shots/ui_select_*.png

const SongCache := preload("res://ui/select/song_cache.gd")
const Bg := preload("res://ui/select/bg.gd")

var router: Control
var wav_dir: String = ""
var wav_a: String = ""      # "Aurora Lane - 프리즘 테스트.wav" 12초 120BPM
var wav_b: String = ""      # "별빛 전주곡.wav" 10초 100BPM
var wav_c: String = ""      # "Midnight Spectra - Glass Horizon (Extended Night Mix With A Very Long Title).wav" 9초 140BPM
var wav_long: String = ""   # 취소 테스트용 90초
var bad_file: String = ""   # 손상 파일(.mp3 확장자, 내용은 쓰레기)
var short_wav: String = ""  # 1초


func before_all() -> void:
	timeout_sec = 240.0
	use_fresh_data_dir()
	wav_dir = make_temp_dir("wav")
	wav_a = wav_dir + "Aurora Lane - 프리즘 테스트.wav"
	wav_b = wav_dir + "별빛 전주곡.wav"
	wav_c = wav_dir + "Midnight Spectra - Glass Horizon (Extended Night Mix With A Very Long Title).wav"
	wav_long = wav_dir + "Long Take - 긴 곡.wav"
	bad_file = wav_dir + "깨진 파일.mp3"
	short_wav = wav_dir + "짧은 소리.wav"
	check(write_wav_mono16(wav_a, _synth(12.0, 120.0, 220.0)), "합성 WAV A")
	check(write_wav_mono16(wav_b, _synth(10.0, 100.0, 330.0)), "합성 WAV B")
	check(write_wav_mono16(wav_c, _synth(9.0, 140.0, 262.0)), "합성 WAV C")
	check(write_wav_mono16(wav_long, _synth(90.0, 128.0, 196.0)), "합성 WAV 긴 곡")
	check(write_wav_mono16(short_wav, _synth(1.0, 120.0, 440.0)), "합성 WAV 짧은 곡")
	var f: FileAccess = FileAccess.open(bad_file, FileAccess.WRITE)
	var junk: PackedByteArray = PackedByteArray()
	for i in 4096:
		junk.append((i * 73 + 11) % 251)
	f.store_buffer(junk)
	f.close()
	await set_window_size(Vector2i(1600, 900))
	router = await open_main()
	check(router != null, "메인 씬 열림")


## 박자마다 딸깍(감쇠 사인 + 잡음) + 낮은 음. 채보 생성기가 온셋을 찾을 수 있는 음원.
static func _synth(sec: float, bpm: float, freq: float, rate: int = 44100) -> PackedFloat32Array:
	var n: int = int(sec * rate)
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n)
	var beat: float = 60.0 / bpm
	var seed: int = 12345
	for i in n:
		var t: float = float(i) / rate
		var bt: float = fmod(t, beat)
		var half: float = fmod(t, beat * 0.5)
		seed = (seed * 1103515245 + 12345) & 0x7fffffff
		var noise: float = float(seed) / float(0x7fffffff) * 2.0 - 1.0
		var v: float = 0.55 * exp(-bt * 30.0) * sin(TAU * 60.0 * bt) + 0.25 * exp(-half * 60.0) * noise
		v += 0.12 * sin(TAU * freq * t) * (0.6 + 0.4 * sin(TAU * t / (beat * 4.0)))
		out[i] = clampf(v, -1.0, 1.0)
	return out


# ---------------------------------------------------------------- 도우미
func _sel() -> Control:
	return router.call("screen", "select") as Control


func _state() -> Dictionary:
	return _sel().call("debug_state")


func _go(screen: String, params: Dictionary = {}) -> void:
	router.call("go", screen, params)
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 3.0)
	await wait_frames(2)


func _toasts() -> PBToastLayer:
	return router.call("get_toast_layer") as PBToastLayer


func _toast_seen(sub: String, timeout: float = 4.0) -> bool:
	return await wait_until(func() -> bool:
		for m: String in _toasts().visible_messages():
			if m.contains(sub):
				return true
		return false, timeout)


func _no_modal() -> bool:
	return await wait_until(func() -> bool: return PBKit.top_modal() == null, 3.0)


func _top() -> PBModal:
	return PBKit.top_modal()


func _modal_titled(title: String) -> bool:
	return await wait_until(func() -> bool:
		var m: PBModal = PBKit.top_modal()
		return m != null and m.title_label.text == title, 3.0)


func _jobs() -> PBJobsModal:
	return PBKit.top_modal() as PBJobsModal


func _storage() -> Node:
	return root.get_node("Storage")


func _meta_by_title(title: String) -> Dictionary:
	for m: Dictionary in _storage().call("list_songs"):
		if str(m.get("title", "")) == title:
			return m
	return {}


func _select_title(title: String) -> void:
	var titles: PackedStringArray = _state()["titles"]
	var i: int = titles.find(title)
	_sel().call("select_index", i, false, false, true)
	await wait_frames(2)


## 곡 메뉴를 M 키로 열고 항목을 클릭한다.
func _menu(act: String) -> bool:
	await key_tap(KEY_M)
	if not await _modal_titled("곡 메뉴"):
		fail("곡 메뉴가 열리지 않음")
		return false
	await wait_seconds(0.3)
	var list: PBMenuList = _find_type(_top(), "PBMenuList") as PBMenuList
	var item: PBButton = list.get_item(act) if list != null else null
	if item == null:
		fail("메뉴 항목 없음: " + act)
		return false
	await click_node(item)
	await wait_seconds(0.35)
	return true


func _find_type(n: Node, cls: String) -> Node:
	if n == null:
		return null
	if n.get_class() == cls or (n.get_script() != null and (n.get_script() as Script).get_global_name() == cls):
		return n
	for c in n.get_children():
		var hit: Node = _find_type(c, cls)
		if hit != null:
			return hit
	return null


## 모달 버튼 줄에서 글자로 버튼 찾기
func _button_text(m: PBModal, text: String) -> PBButton:
	for b: PBButton in m.get_buttons():
		if b.text == text:
			return b
	return null


func _find_named(n: Node, node_name: String) -> Node:
	if n == null:
		return null
	if n.name == node_name:
		return n
	for c in n.get_children():
		var hit: Node = _find_named(c, node_name)
		if hit != null:
			return hit
	return null


func _wait_jobs_finished(jm: PBJobsModal, timeout: float = 90.0) -> bool:
	return await wait_until(func() -> bool: return is_instance_valid(jm) and not jm.is_busy(), timeout)


func _close_jobs(jm: PBJobsModal) -> void:
	# 처리가 끝나면 "확인"에 포커스가 간다 → Enter
	await wait_frames(2)
	await key_tap(KEY_ENTER)
	await _no_modal()


func _chips_text() -> String:
	var chips: Node = _sel().get("chips")
	var out: PackedStringArray = PackedStringArray()
	for c in chips.get_children():
		if not c.is_queued_for_deletion():
			out.append(str(c.get("text")).replace("[b]", "").replace("[/b]", ""))
	return " | ".join(out)


func _layout_check(tag: String) -> void:
	var vp: Rect2 = Rect2(Vector2.ZERO, viewport_size())
	var probs: Array[String] = []
	_walk(_sel(), vp, probs)
	check(probs.is_empty(), "%s: 넘침 없음 %s" % [tag, "" if probs.is_empty() else str(probs.slice(0, 4))])


func _walk(n: Node, vp: Rect2, out: Array[String]) -> void:
	var c: Control = n as Control
	if c != null:
		if not c.is_visible_in_tree():
			return
		var r: Rect2 = c.get_global_rect()
		if r.size.x > 0.0 and r.size.y > 0.0 and not vp.grow(1.0).encloses(r) and not (c.get_parent() is PBCardList) and not (c is PBCard):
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
		return
	for ch in n.get_children():
		_walk(ch, vp, out)


# ---------------------------------------------------------------- 테스트
func test_empty_state() -> void:
	section("빈 라이브러리")
	await _go("select")
	check_eq(str(router.get("current")), "select", "곡 선택 화면")
	var st: Dictionary = _state()
	check(bool(st["empty"]), "곡 0개")
	check(find_text("라이브러리가 비어 있어요") != null, "빈 상태 제목")
	check(find_text("아래 버튼으로 추가하면 채보가 자동으로 만들어집니다.") != null, "빈 상태 설명")
	var sort_btn: PBButton = _sel().get("btn_sort")
	check(not sort_btn.is_visible_in_tree(), "빈 라이브러리에서는 정렬 버튼 숨김")
	check(find_text("곡 추가") != null, "곡 추가 버튼")
	await wait_seconds(0.3)
	await screenshot("ui_select_empty")
	_layout_check("빈 상태 1600x900")
	# Tab·M·←→는 아무것도 하지 않는다
	await key_tap(KEY_TAB)
	await key_tap(KEY_M)
	await wait_frames(3)
	check(PBKit.top_modal() == null, "빈 라이브러리에서 M은 메뉴를 열지 않음")


func test_add_songs() -> void:
	section("곡 추가: A 키 → 파일 대화상자 → 두 곡 + 손상 파일")
	var picked: Dictionary = {"mode": "", "filters": PackedStringArray()}
	PBFilePicker.override = func(mode: String, filters: PackedStringArray, _name: String) -> PackedStringArray:
		picked["mode"] = mode
		picked["filters"] = filters
		return PackedStringArray([wav_a, wav_b, bad_file])
	_toasts().clear()
	var t0: int = Time.get_ticks_msec()
	await key_tap(KEY_A)
	PBFilePicker.override = Callable()
	check_eq(str(picked["mode"]), "open_multi", "여러 파일 열기 대화상자")
	check(await wait_until(func() -> bool: return _jobs() != null, 3.0), "작업 모달 열림")
	var jm: PBJobsModal = _jobs()
	check_eq(jm.title_label.text, "곡 추가", "작업 모달 제목")
	check_eq(jm.get_jobs().size(), 3, "작업 3줄")
	# 진행 중 화면(단계 이름)
	var stages: Dictionary = {}
	var frames: Dictionary = {"n": 0, "max_gap": 0.0, "last": Time.get_ticks_usec()}
	await wait_until(func() -> bool:
		var now: int = Time.get_ticks_usec()
		frames["max_gap"] = maxf(float(frames["max_gap"]), float(now - int(frames["last"])) / 1000.0)
		frames["last"] = now
		frames["n"] = int(frames["n"]) + 1
		for j in jm.get_jobs():
			stages[j.stage_label.text] = true
		return jm.get_jobs()[0].progress > 0.4, 30.0)
	await screenshot("ui_select_add_progress")
	check(await _wait_jobs_finished(jm), "작업 끝남")
	var ms: int = Time.get_ticks_msec() - t0
	log_line("곡 3개 처리 %d ms, 진행 중 가장 긴 프레임 간격 %.1f ms" % [ms, float(frames["max_gap"])])
	check(float(frames["max_gap"]) < 250.0, "처리 중에도 화면이 멈추지 않음(프레임 간격 %.0fms)" % float(frames["max_gap"]))
	var stage_names: Array = stages.keys()
	check(stage_names.has("파일 읽는 중") or stage_names.has("오디오 디코딩 중") or stage_names.has("분석 준비 중") or stage_names.size() > 1, "단계 이름 표시 %s" % str(stage_names))
	var jobs: Array[PBJobRow] = jm.get_jobs()
	check_eq(jobs[0].state, "done", "A 완료")
	check_eq(jobs[0].stage_label.text, "Aurora Lane — 프리즘 테스트", "A 단계 칸 = 아티스트 — 제목")
	check_eq(jobs[1].state, "done", "B 완료")
	check_eq(jobs[1].stage_label.text, "별빛 전주곡", "B 단계 칸 = 제목")
	check_eq(jobs[2].state, "error", "손상 파일 실패")
	check_eq(jobs[2].status_label.text, "디코드 실패", "손상 파일 상태 문구")
	check(jobs[2].stage_label.text.contains("형식") or jobs[2].stage_label.text.contains("손상"), "손상 파일 이유(한국어): " + jobs[2].stage_label.text)
	check_eq(jm.sub_label.text, "완료 2 · 실패 1", "작업 요약")
	await screenshot("ui_select_add_done")
	await _close_jobs(jm)
	check(await _toast_seen("2곡을 추가했어요 · 1개 실패"), "추가 토스트")
	var st: Dictionary = _state()
	check_eq(int(st["count"]), 2, "곡 2개")
	var a: Dictionary = _meta_by_title("프리즘 테스트")
	check_eq(str(a.get("artist", "")), "Aurora Lane", "파일 이름에서 아티스트")
	check_eq(str(st["songId"]), str(a.get("id", "")), "처음 추가한 곡이 선택됨")
	check(SongCache.ids().size() >= 1, "추가한 음원이 캐시에 들어감")
	await wait_seconds(0.4)
	await screenshot("ui_select_list")

	section("곡 추가: 창에 끌어다 놓기 — 너무 짧은 음원")
	_toasts().clear()
	root.files_dropped.emit(PackedStringArray([short_wav]))
	check(await wait_until(func() -> bool: return _jobs() != null, 3.0), "끌어다 놓기로 작업 모달")
	jm = _jobs()
	check(await _wait_jobs_finished(jm), "짧은 곡 처리 끝")
	check_eq(jm.get_jobs()[0].stage_label.text, "음원이 너무 짧아요 (3초 이상 필요)", "짧은 곡 이유")
	await _close_jobs(jm)
	check(await _toast_seen("추가된 곡이 없어요"), "추가 없음 토스트")
	check_eq(int(_state()["count"]), 2, "곡 수 그대로")

	section("곡 추가: 타이틀의 곡 추가(action=add) → 긴 제목 곡")
	await _go("title")
	PBFilePicker.override = func(_m: String, _f: PackedStringArray, _n: String) -> PackedStringArray:
		return PackedStringArray([wav_c])
	router.call("go", "select", {"action": "add"})
	check(await wait_until(func() -> bool: return _jobs() != null, 4.0), "action=add로 대화상자 → 작업 모달")
	PBFilePicker.override = Callable()
	jm = _jobs()
	check(await _wait_jobs_finished(jm), "긴 제목 곡 처리 끝")
	await _close_jobs(jm)
	check_eq(int(_state()["count"]), 3, "곡 3개")
	check_eq(str(_state()["songId"]), str(_meta_by_title("Glass Horizon (Extended Night Mix With A Very Long Title)").get("id", "")), "새 곡 선택")
	await wait_seconds(0.4)
	await screenshot("ui_select_long_title")


func test_navigation_sort_diff() -> void:
	section("탐색")
	await _go("select")
	_sel().call("select_index", 0, false, true, true)
	await wait_frames(2)
	check_eq(int(_state()["sel"]), 0, "처음 곡")
	await key_tap(KEY_DOWN)
	check_eq(int(_state()["sel"]), 1, "↓")
	await key_tap(KEY_UP)
	await key_tap(KEY_UP)
	check_eq(int(_state()["sel"]), 2, "↑로 끝에서 돌기")
	key_down(KEY_DOWN, true)
	key_up(KEY_DOWN)
	await wait_frames(2)
	check_eq(int(_state()["sel"]), 2, "누르고 있는 ↓는 돌지 않음")
	await key_tap(KEY_HOME)
	check_eq(int(_state()["sel"]), 0, "Home")
	await key_tap(KEY_END)
	check_eq(int(_state()["sel"]), 2, "End")
	await key_tap(KEY_PAGEUP)
	check_eq(int(_state()["sel"]), 0, "PageUp(−5, 처음에서 멈춤)")
	var list: PBCardList = _sel().get("list")
	await wait_until(func() -> bool: return list.is_settled(), 2.0)
	await wheel(list.get_global_rect().get_center(), 1)
	await wait_frames(2)
	check_eq(int(_state()["sel"]), 1, "휠 한 칸 = 한 곡")
	await wait_until(func() -> bool: return list.is_settled(), 2.0)
	await click_node(list.get_card(2))
	await wait_frames(2)
	check_eq(int(_state()["sel"]), 2, "카드 클릭")
	check_eq(str((root.get_node("Settings").get("ui_state") as Dictionary).get("songId", "")), str(_state()["songId"]), "ui_state에 마지막 곡")

	section("미리듣기")
	var ae: Node = root.get_node("AudioEngine")
	check(await wait_until(func() -> bool: return bool((ae.call("debug_preview") as Dictionary)["active"]), 3.0), "선택한 곡 미리듣기 시작")

	section("난이도")
	var d0: String = str(_state()["diff"])
	check_eq(d0, "normal", "기본 난이도 normal")
	await key_tap(KEY_RIGHT)
	check_eq(str(_state()["diff"]), "hard", "→ hard")
	await key_tap(KEY_RIGHT)
	await key_tap(KEY_RIGHT)
	check_eq(str(_state()["diff"]), "expert", "→ 끝에서 멈춤")
	var lv: Control = list.get_card(0).get_meta("lv") as Control
	check_eq(str(lv.get("diff")), "expert", "카드 레벨 칩도 바뀜")
	await key_tap(KEY_LEFT)
	check_eq(str(_state()["diff"]), "hard", "← hard")
	var tabs: Control = _sel().get("tabs")
	var r: Rect2 = tabs.call("tab_rect", 0)
	await click(tabs.get_global_rect().position + r.get_center())
	await wait_frames(2)
	check_eq(str(_state()["diff"]), "easy", "탭 클릭 → easy")
	check_eq(str((root.get_node("Settings").get("ui_state") as Dictionary).get("diff", "")), "easy", "ui_state에 난이도")
	await key_tap(KEY_RIGHT)
	await wait_seconds(0.3)
	await screenshot("ui_select_diff_normal")

	section("정렬")
	_toasts().clear()
	await key_tap(KEY_TAB)
	check_eq(str(_state()["sort"]), "title", "Tab → 제목순")
	check(await _toast_seen("정렬: 제목순"), "정렬 토스트")
	var titles: PackedStringArray = _state()["titles"]
	check_eq(titles[0], "별빛 전주곡", "한글 제목이 라틴보다 앞(ko 정렬)")
	check_eq(titles[1], "프리즘 테스트", "제목순 둘째(한글끼리 가나다)")
	check_eq(titles[2], "Glass Horizon (Extended Night Mix With A Very Long Title)", "라틴 제목은 한글 뒤")
	check_eq((_sel().get("btn_sort") as PBButton).text, "정렬: 제목순", "정렬 버튼 글")
	await key_tap(KEY_TAB)
	titles = _state()["titles"]
	check_eq(str(_state()["sort"]), "artist", "Tab → 아티스트순")
	check_eq(titles[2], "별빛 전주곡", "아티스트 없는 곡이 마지막")
	check_eq(titles[0], "프리즘 테스트", "Aurora Lane이 Midnight Spectra보다 앞")
	await click_node(_sel().get("btn_sort"))
	await wait_frames(2)
	check_eq(str(_state()["sort"]), "added", "정렬 버튼 클릭 → 추가순")
	check_eq(str((root.get_node("Settings").get("ui_state") as Dictionary).get("sort", "")), "added", "ui_state에 정렬")
	titles = _state()["titles"]
	check_eq(titles[0], "프리즘 테스트", "추가순 첫 곡")


func test_restore_ui_state() -> void:
	section("다시 들어오면 마지막 곡·난이도·정렬 유지")
	await _go("select")
	await _select_title("별빛 전주곡")
	_sel().call("set_diff", "hard", true)
	await _go("title")
	await _go("select")
	check_eq(str(_state()["songId"]), str(_meta_by_title("별빛 전주곡").get("id", "")), "곡 유지")
	check_eq(str(_state()["diff"]), "hard", "난이도 유지")
	var ui: Dictionary = root.get_node("Settings").get("ui_state")
	check_eq(str(ui.get("diff", "")), "hard", "ui_state 저장")
	_sel().call("set_diff", "normal", true)


func test_edit_info() -> void:
	section("정보 편집")
	await _go("select")
	await _select_title("별빛 전주곡")
	if not await _menu("edit"):
		return
	check(await _modal_titled("정보 편집"), "정보 편집 모달")
	var m: PBModal = _top()
	var f_title: PBTextField = _find_named(m, "EdTitle") as PBTextField
	var f_artist: PBTextField = _find_named(m, "EdArtist") as PBTextField
	check(f_title != null and f_artist != null, "제목·아티스트 칸")
	check_eq(f_title.text, "별빛 전주곡", "제목 채워짐")
	check(f_title.line_edit.has_focus(), "제목 칸에 포커스")
	await screenshot("ui_select_edit_info")
	# 빈 제목 → 오류 토스트
	f_title.line_edit.text = "   "
	_toasts().clear()
	await key_tap(KEY_ENTER)
	check(await _toast_seen("제목을 입력해 주세요"), "빈 제목 거부")
	check(PBKit.top_modal() == m, "모달 그대로")
	f_title.line_edit.text = ""
	f_title.line_edit.grab_focus()
	await type_text("별빛 전주곡 (편집)")
	f_artist.line_edit.grab_focus()
	await type_text("새벽 악단")
	_toasts().clear()
	await key_tap(KEY_ENTER)
	check(await _no_modal(), "저장 후 닫힘")
	check(await _toast_seen("곡 정보를 저장했어요"), "저장 토스트")
	var meta: Dictionary = _meta_by_title("별빛 전주곡 (편집)")
	check_eq(str(meta.get("artist", "")), "새벽 악단", "아티스트 저장")
	check_eq(str(_state()["songId"]), str(meta.get("id", "")), "편집한 곡이 선택된 채")
	check_eq((_sel().get("title_label") as Label).text, "별빛 전주곡 (편집)", "상세 제목 갱신")


func test_song_offset() -> void:
	section("곡별 오프셋")
	await _go("select")
	await _select_title("프리즘 테스트")
	if not await _menu("offset"):
		return
	check(await _modal_titled("곡별 오프셋"), "오프셋 모달")
	var m: PBModal = _top()
	var val: Label = _find_named(m, "OffsetValue") as Label
	check_eq(val.text, "0", "처음 0")
	await key_tap(KEY_RIGHT)
	await key_tap(KEY_RIGHT)
	check_eq(val.text, "+2", "→ 두 번 = +2")
	key_down(KEY_SHIFT)
	await key_tap(KEY_RIGHT)
	key_up(KEY_SHIFT)
	check_eq(val.text, "+12", "Shift+→ = +10")
	await click_node(_find_named(m, "Offm10") as Control)
	check_eq(val.text, "+2", "−10 버튼")
	await click_node(_find_named(m, "Offp1") as Control)
	check_eq(val.text, "+3", "+1 버튼")
	check(find_text("전체 오디오 오프셋(0ms)에 더해집니다.") != null, "설명 문구")
	await screenshot("ui_select_offset")
	_toasts().clear()
	await click_node(_button_text(m, "저장"))
	check(await _no_modal(), "저장 후 닫힘")
	check(await _toast_seen("곡별 오프셋을 +3ms로 저장했어요"), "오프셋 토스트")
	check_eq(float(_meta_by_title("프리즘 테스트").get("offsetMs", 0.0)), 3.0, "offsetMs 저장")
	check(_chips_text().contains("곡 오프셋 +3ms"), "곡 오프셋 칩: " + _chips_text())
	await wait_seconds(0.3)
	await screenshot("ui_select_after_offset")


func test_bpm_adjust() -> void:
	section("BPM 조정 ×2 → 재생성, 수동 BPM 저장")
	await _go("select")
	await _select_title("프리즘 테스트")
	var before: Dictionary = _meta_by_title("프리즘 테스트")
	var id: String = str(before.get("id", ""))
	_storage().call("save_score_ex", id, "normal", {"score": 912345, "rank": "S", "fullCombo": true, "allPerfect": false, "accuracy": 97.5, "maxCombo": 40})
	_sel().call("refresh_library", id)
	await wait_frames(2)
	await screenshot("ui_select_best_record")
	var bpm: float = float(before.get("bpm", 0.0))
	check(bpm > 0.0, "감지된 BPM %s" % bpm)
	if not await _menu("bpm"):
		return
	check(await _modal_titled("BPM 조정"), "BPM 모달")
	var m: PBModal = _top()
	var ok_btn: PBButton = m.get_button("bpm-ok")
	check(ok_btn.disabled, "처음엔 재생성 비활성")
	var target: RichTextLabel = _find_named(m, "BpmTarget") as RichTextLabel
	check_eq(target.get_parsed_text(), "바꿀 BPM을 고르세요", "안내 문구")
	var field: PBTextField = _find_named(m, "BpmInput") as PBTextField
	field.line_edit.grab_focus()
	await type_text("999")
	check(target.get_parsed_text().contains("40~300 사이의 숫자를 입력해 주세요"), "범위 밖 입력 거부")
	check(ok_btn.disabled, "잘못된 입력이면 비활성")
	field.line_edit.text = ""
	field.line_edit.text_changed.emit("")
	await type_text("174.5")
	check_eq(target.get_parsed_text(), "새 BPM 174.5", "직접 입력")
	check(not ok_btn.disabled, "올바른 입력이면 활성")
	var b_dbl: PBButton = _find_named(m, "BpmDouble") as PBButton
	await click_node(b_dbl)
	var dbl: float = PBUtil.js_round(bpm * 2.0 * 100.0) / 100.0
	check_eq(field.text, "", "옵션을 고르면 입력 칸 비움")
	check(b_dbl.picked, "×2 골라짐(레몬)")
	check_eq(target.get_parsed_text(), "새 BPM " + PBUtil.format_bpm(dbl), "새 BPM ×2")
	await screenshot("ui_select_bpm_modal")
	await click_node(ok_btn)
	check(await wait_until(func() -> bool: return _jobs() != null, 3.0), "재생성 작업 모달(확인 없이)")
	var jm: PBJobsModal = _jobs()
	check_eq(jm.title_label.text, "채보 재생성", "작업 모달 제목")
	check(await _wait_jobs_finished(jm), "재생성 끝")
	check_eq(jm.get_jobs()[0].state, "done", "재생성 성공")
	check(await _toast_seen("채보를 다시 만들었어요 · BPM " + PBUtil.format_bpm(dbl)), "재생성 토스트(BPM)")
	await _close_jobs(jm)
	var after: Dictionary = _meta_by_title("프리즘 테스트")
	check_near(float(after.get("bpmOverride", 0.0)), dbl, 0.001, "bpmOverride 저장")
	check(after["best"]["normal"] == null, "기록 초기화")
	check(_chips_text().contains("BPM " + PBUtil.format_bpm(dbl) + " · 수동"), "수동 BPM 칩: " + _chips_text())
	await wait_seconds(0.3)
	await screenshot("ui_select_bpm_manual")

	section("BPM 조정: 자동 감지로 되돌리기")
	if not await _menu("bpm"):
		return
	m = _top()
	var cur: Label = _find_named(m, "BpmCurrent") as Label
	check_eq(cur.text, PBUtil.format_bpm(after.get("bpm")), "현재 BPM 표시")
	var b_auto: PBButton = _find_named(m, "BpmAuto") as PBButton
	check_eq(b_auto.sub_text, "수동 지정 해제", "자동 감지 버튼 설명")
	check(find_text("수동 지정 · 자동 감지 값") != null, "수동 지정 칩")
	await click_node(b_auto)
	check_eq((_find_named(m, "BpmTarget") as RichTextLabel).get_parsed_text(), "새 BPM 자동 감지", "새 BPM 자동 감지")
	_toasts().clear()
	await key_tap(KEY_TAB)
	await click_node(m.get_button("bpm-ok"))
	check(await wait_until(func() -> bool: return _jobs() != null, 3.0), "재생성 작업 모달")
	jm = _jobs()
	check(await _wait_jobs_finished(jm), "재생성 끝")
	check(await _toast_seen("채보를 다시 만들었어요"), "재생성 토스트")
	await _close_jobs(jm)
	var auto_meta: Dictionary = _meta_by_title("프리즘 테스트")
	check(auto_meta.get("bpmOverride") == null, "bpmOverride 지움")
	check(not _chips_text().contains("수동"), "수동 칩 사라짐: " + _chips_text())


func test_regenerate() -> void:
	section("채보 재생성(확인 → 작업)")
	await _go("select")
	await _select_title("프리즘 테스트")
	var id: String = str(_meta_by_title("프리즘 테스트").get("id", ""))
	_storage().call("save_score_ex", id, "easy", {"score": 800000, "rank": "A", "fullCombo": false, "allPerfect": false, "accuracy": 90.0, "maxCombo": 12})
	_sel().call("refresh_library", id)
	if not await _menu("regen"):
		return
	check(await _modal_titled("채보 재생성"), "확인 대화상자")
	check(find_text("모든 난이도의 기록이 초기화됩니다.") != null, "기록 초기화 경고")
	await screenshot("ui_select_regen_confirm")
	await key_tap(KEY_ENTER)
	check(await wait_until(func() -> bool: return _jobs() != null, 3.0), "작업 모달")
	var jm: PBJobsModal = _jobs()
	check(await _wait_jobs_finished(jm), "끝")
	check_eq(jm.get_jobs()[0].state, "done", "성공")
	await _close_jobs(jm)
	var meta: Dictionary = _meta_by_title("프리즘 테스트")
	check(meta["best"]["easy"] == null, "기록 초기화")


func test_export_import() -> void:
	section("채보 내보내기")
	await _go("select")
	await _select_title("프리즘 테스트")
	var out_dir: String = make_temp_dir("charts")
	var saved: Dictionary = {"name": ""}
	var out_path: String = out_dir + "exported.pbchart.json"
	PBFilePicker.override = func(mode: String, _f: PackedStringArray, default_name: String) -> PackedStringArray:
		saved["name"] = default_name
		saved["mode"] = mode
		return PackedStringArray([out_path])
	_toasts().clear()
	if not await _menu("export"):
		PBFilePicker.override = Callable()
		return
	check(await _toast_seen("‘exported.pbchart.json’ 파일로 내보냈어요"), "내보내기 토스트")
	PBFilePicker.override = Callable()
	check_eq(str(saved.get("mode", "")), "save", "저장 대화상자")
	check_eq(str(saved["name"]), "Aurora Lane - 프리즘 테스트.pbchart.json", "기본 파일 이름")
	check(FileAccess.file_exists(out_path), "파일 생김")
	var meta: Dictionary = _meta_by_title("프리즘 테스트")
	var id: String = str(meta.get("id", ""))
	var parsed: Dictionary = PBChartFile.parse_file(out_path, float(meta.get("duration", 0.0)))
	check(bool(parsed.get("ok", false)), "내보낸 파일이 올바른 채보 파일")

	section("채보 가져오기(같은 곡)")
	_storage().call("save_score_ex", id, "normal", {"score": 700000, "rank": "B", "fullCombo": false, "allPerfect": false, "accuracy": 80.0, "maxCombo": 9})
	_sel().call("refresh_library", id)
	PBFilePicker.override = func(_m: String, _f: PackedStringArray, _n: String) -> PackedStringArray:
		return PackedStringArray([out_path])
	if not await _menu("import"):
		PBFilePicker.override = Callable()
		return
	check(await _modal_titled("채보 가져오기"), "가져오기 확인")
	check(_find_named(_top(), "ImportWarn") == null, "길이가 같으면 경고 없음")
	_toasts().clear()
	await key_tap(KEY_ENTER)
	check(await _toast_seen("채보를 가져왔어요"), "가져오기 토스트")
	PBFilePicker.override = Callable()
	var after: Dictionary = _meta_by_title("프리즘 테스트")
	check(after["best"]["normal"] == null, "기록 초기화")
	check_eq(after.get("levels"), meta.get("levels"), "같은 채보(레벨 같음)")

	section("잘못된 채보 파일 3종 → 곡 그대로")
	var bad_json: String = out_dir + "not-json.pbchart.json"
	var fj: FileAccess = FileAccess.open(bad_json, FileAccess.WRITE)
	fj.store_string("{ 이건 JSON이 아니에요")
	fj.close()
	var wrong_fmt: String = out_dir + "wrong-format.pbchart.json"
	var fw: FileAccess = FileAccess.open(wrong_fmt, FileAccess.WRITE)
	fw.store_string(JSON.stringify({"format": "other-game", "version": 1, "analysis": {}}))
	fw.close()
	var too_big: String = out_dir + "too-big.pbchart.json"
	var fb: FileAccess = FileAccess.open(too_big, FileAccess.WRITE)
	var chunk: PackedByteArray = PackedByteArray()
	chunk.resize(1024 * 1024)
	chunk.fill(32)
	for i in 6:
		fb.store_buffer(chunk)
	fb.close()
	var snap: String = JSON.stringify(_storage().call("get_song", id))
	var cases: Array = [
		[bad_json, "JSON 형식이 아니에요"],
		[wrong_fmt, "PRISMA BEAT 채보 파일이 아니에요"],
		[too_big, "파일이 너무 커요 (5MB 이하만 가져올 수 있어요)"],
	]
	for c: Array in cases:
		_toasts().clear()
		var p: String = c[0]
		PBFilePicker.override = func(_m: String, _f: PackedStringArray, _n: String) -> PackedStringArray:
			return PackedStringArray([p])
		if not await _menu("import"):
			break
		var want: String = "채보를 가져오지 못했어요 · " + str(c[1])
		check(await _toast_seen(want), "%s: 오류 토스트 %s" % [p.get_file(), str(_toasts().visible_messages())])
		check(PBKit.top_modal() == null, "%s: 확인 대화상자 없음" % p.get_file())
		check_eq(JSON.stringify(_storage().call("get_song", id)), snap, "%s: 곡 그대로" % p.get_file())
	PBFilePicker.override = Callable()
	await screenshot("ui_select_import_error")

	section("곡 길이가 다른 채보 → 경고, 취소에 포커스")
	# 내보낸 파일의 analysis.duration만 2.5초 늘린다(노트는 곡 안에 그대로)
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(out_path))
	(j["analysis"] as Dictionary)["duration"] = float(j["analysis"]["duration"]) + 2.5
	var mism_path: String = out_dir + "mismatch.pbchart.json"
	var fm: FileAccess = FileAccess.open(mism_path, FileAccess.WRITE)
	fm.store_string(JSON.stringify(j))
	fm.close()
	var other_id: String = id
	var snap_b: String = JSON.stringify(_storage().call("get_song", other_id))
	PBFilePicker.override = func(_m: String, _f: PackedStringArray, _n: String) -> PackedStringArray:
		return PackedStringArray([mism_path])
	if await _menu("import"):
		check(await _modal_titled("채보 가져오기"), "가져오기 확인")
		var warn: Node = _find_named(_top(), "ImportWarn")
		check(warn != null, "길이 경고 상자")
		check(find_text("그래도 가져올까요?") != null, "그래도 가져올까요?")
		check(find_text("2.5초 달라요. 다른 음원용 채보일 수 있어요.") != null, "길이 차이 문구")
		var cancel: PBButton = _top().get_button(false)
		await wait_frames(3)
		check(cancel != null and cancel.has_focus(), "취소에 포커스")
		await wait_seconds(0.3)
		await screenshot("ui_select_import_mismatch")
		await key_tap(KEY_ENTER)
		check(await _no_modal(), "Enter = 취소")
		check_eq(JSON.stringify(_storage().call("get_song", other_id)), snap_b, "곡 그대로")
	PBFilePicker.override = Callable()


func test_song_menu_and_delete() -> void:
	section("곡 메뉴 화면")
	await _go("select")
	await _select_title("Glass Horizon (Extended Night Mix With A Very Long Title)")
	await key_tap(KEY_M)
	check(await _modal_titled("곡 메뉴"), "M으로 곡 메뉴")
	await wait_seconds(0.35)
	var ml: PBMenuList = _find_type(_top(), "PBMenuList") as PBMenuList
	check(ml != null and ml.get_item("delete").desc == "되돌릴 수 없음", "삭제 설명")
	check(ml != null and ml.get_item("offset").desc == "0 ms", "오프셋 설명")
	await screenshot("ui_select_song_menu")
	await key_tap(KEY_ESCAPE)
	check(await _no_modal(), "Esc로 닫힘")
	check_eq(str(router.get("current")), "select", "화면 그대로")

	section("곡 삭제")
	await _select_title("별빛 전주곡 (편집)")
	var n0: int = int(_state()["count"])
	var id: String = str(_state()["songId"])
	if not await _menu("delete"):
		return
	check(await _modal_titled("곡 삭제"), "삭제 확인")
	await wait_frames(3)
	check(_top().get_button(false).has_focus(), "위험 확인은 취소에 포커스")
	await screenshot("ui_select_delete_confirm")
	_toasts().clear()
	await click_node(_top().get_button(true))
	check(await _toast_seen("을(를) 삭제했어요"), "삭제 토스트")
	check_eq(int(_state()["count"]), n0 - 1, "곡 하나 줄어듦")
	check((_storage().call("get_song_meta", id) as Dictionary).is_empty(), "저장소에서 지워짐")
	check(not SongCache.ids().has(id), "캐시에서도 지워짐")


func test_enter_starts_play() -> void:
	section("Enter → 플레이")
	await _go("select")
	await _select_title("프리즘 테스트")
	_sel().call("set_diff", "hard", true)
	var id: String = str(_state()["songId"])
	await key_tap(KEY_ENTER)
	await wait_frames(2)
	check_eq(str(router.get("current")), "play", "플레이 화면으로")
	check_eq(_sel().get("last_play_params"), {"songId": id, "difficulty": "hard"}, "params {songId, difficulty}")
	var ae: Node = root.get_node("AudioEngine")
	check(not bool((ae.call("debug_preview") as Dictionary)["active"]), "미리듣기 멈춤")
	await _go("select")
	_sel().call("set_diff", "normal", true)
	section("버튼으로 설정·뒤로")
	await click_node(_sel().get("btn_settings"))
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 3.0)
	check_eq(str(router.get("current")), "settings", "설정 버튼")
	await _go("select")
	await key_tap(KEY_ESCAPE)
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 3.0)
	check_eq(str(router.get("current")), "title", "Esc → 타이틀")
	await _go("select")


func test_leave_cancels_add() -> void:
	section("곡 추가 중 화면을 떠나면 깨끗이 취소")
	await _go("select")
	var n0: int = int(_state()["count"])
	_sel().call("add_files", PackedStringArray([wav_long, wav_a]))
	check(await wait_until(func() -> bool: return _jobs() != null, 3.0), "작업 모달")
	var jm: PBJobsModal = _jobs()
	await wait_until(func() -> bool: return jm.get_jobs()[0].progress > 0.1, 20.0)
	router.call("go", "title", {}, "back")
	check(await wait_until(func() -> bool: return not bool(_state()["adding"]), 10.0), "작업 멈춤")
	check(await _no_modal(), "작업 모달 닫힘")
	check(await wait_until(func() -> bool: return Bg.pending == 0, 10.0), "작업 스레드 정리")
	await wait_seconds(0.5)
	check_eq((_storage().call("list_songs") as Array).size(), n0, "곡이 추가되지 않음")
	await _go("select")


func test_layout() -> void:
	section("배치")
	await _go("select")
	await _select_title("Glass Horizon (Extended Night Mix With A Very Long Title)")
	for ws: Vector2i in [Vector2i(1600, 900), Vector2i(1280, 720), Vector2i(1200, 900)]:
		await set_window_size(ws)
		await wait_seconds(0.4)
		_layout_check("%dx%d" % [ws.x, ws.y])
		await screenshot("ui_select_%dx%d" % [ws.x, ws.y])
	await set_window_size(Vector2i(1280, 720))
	await key_tap(KEY_M)
	await wait_seconds(0.4)
	await screenshot("ui_select_song_menu_1280x720")
	await key_tap(KEY_ESCAPE)
	await _no_modal()
	await set_window_size(Vector2i(1600, 900))
	await wait_frames(3)
	# 미리듣기를 멈춘 채로 끝낸다(재생 중인 미리듣기는 종료 때 AudioEngine 쪽 누수로 남는다)
	await _go("title")
	await wait_seconds(0.5)
