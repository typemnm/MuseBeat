extends "res://tests/ui_test_base.gd"
## SHELL-B 설정 화면 테스트: 모든 설정 줄(값 바꾸기 → 디스크에 저장), 키 설정(입력 대기·맞바꿈·Esc 취소·키만 기본값),
## 기본값으로 되돌리기, 돌아가기(from), 오프셋 측정 모달(모의 입력으로 추천 값, 적용, 실패 경로, Esc·화면 떠날 때 정리).

const SettingsScript := preload("res://core/settings.gd")

var router: Control
var scr: Control


func before_all() -> void:
	use_fresh_data_dir()
	Settings.load_from_disk()
	await set_window_size(Vector2i(1600, 900))
	router = await open_main()
	check(router != null, "메인 씬(라우터)이 열린다")
	await _settle()


func _settle() -> void:
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 2.0)
	await wait_frames(3)


func _go(screen_name: String, params: Dictionary = {}) -> void:
	router.call("go", screen_name, params)
	await _settle()


func _focus() -> Control:
	return root.gui_get_focus_owner()


## 디스크에서 새로 읽은 설정(새 Settings 인스턴스)
func _disk() -> Dictionary:
	Settings.flush()
	var s: Node = SettingsScript.new()
	var d: Dictionary = (s.get("data") as Dictionary).duplicate(true)
	s.free()
	return d


func after_each() -> void:
	PBKit.close_all_modals(true)
	router.call("get_toast_layer").call("clear")
	await wait_frames(2)
	await wait_seconds(0.25)


func test_open() -> void:
	section("설정 화면 열기")
	await _go("settings", {"from": "title"})
	scr = router.get("current_screen")
	check_eq(router.get("current"), "settings", "설정 화면")
	await wait_seconds(0.3)
	await screenshot("ui_settings_main")
	await set_window_size(Vector2i(1280, 720))
	await wait_seconds(0.2)
	await screenshot("ui_settings_1280x720")
	await set_window_size(Vector2i(1600, 900))


## 줄의 값 칸 글(BBCode의 [right] 등을 뺀 글)
func _vtext(key: String) -> String:
	return (_row(key).value_label as RichTextLabel).get_parsed_text().strip_edges()


## 토스트가 보이거나 대기 중인지
func _toasted(msg: String) -> bool:
	var layer: Node = router.call("get_toast_layer")
	if (layer.call("visible_messages") as Array).has(msg):
		return true
	for q: Variant in layer.get("_queue"):
		if str((q as Array)[0]) == msg:
			return true
	return false


## 맨 위 모달에서 글이 label인 버튼
func _modal_button(label: String) -> PBButton:
	var m: PBModal = PBKit.top_modal()
	if m == null:
		return null
	for b: PBButton in m.get_buttons():
		if b.text == label:
			return b
	return null


func _row(key: String) -> PBSettingRow:
	return (scr.get("rows") as Dictionary).get(key) as PBSettingRow


func _ctl(key: String, idx: int = 0) -> Control:
	return _row(key).control_slot.get_child(idx) as Control


## 줄에 포커스를 주고 키 하나
func _key_on(key: String, code: Key) -> void:
	_row(key).grab_focus()
	await wait_frames(1)
	await key_tap(code)


func test_rows_change_and_persist() -> void:
	section("설정 줄: 키보드·마우스로 바꾸면 바로 저장")
	await _go("settings", {"from": "title"})
	scr = router.get("current_screen")
	check(_focus() == _row("noteSpeed"), "들어오면 노트 속도 줄에 포커스")
	# 노트 속도: → 한 번 = +0.5
	await key_tap(KEY_RIGHT)
	check_eq(Settings.data["noteSpeed"], 8.5, "노트 속도 → = 8.5")
	check(_vtext("noteSpeed").begins_with("8.5"), "노트 속도 표시 8.5")
	# ↓로 다음 줄(간편 플릭), Enter = 켜기
	await key_tap(KEY_DOWN)
	check(_focus() == _row("easyFlick"), "↓ = 간편 플릭 줄")
	await key_tap(KEY_ENTER)
	check_eq(Settings.data["easyFlick"], true, "간편 플릭 Enter = 켜짐")
	# 오토플레이: 줄 클릭
	await click_node(_row("autoplay").name_label)
	check_eq(Settings.data["autoplay"], true, "오토플레이 줄 클릭 = 켜짐")
	# 오디오 오프셋: → = +5, Shift+→ = +1
	await _key_on("audioOffsetMs", KEY_RIGHT)
	check_eq(Settings.data["audioOffsetMs"], 5.0, "오프셋 → = +5")
	key_down(KEY_SHIFT)
	await key_tap(KEY_RIGHT)
	key_up(KEY_SHIFT)
	await wait_frames(1)
	check_eq(Settings.data["audioOffsetMs"], 6.0, "오프셋 Shift+→ = +1")
	check(_vtext("audioOffsetMs").begins_with("+6"), "오프셋 표시 +6")
	# 음악 음량: 슬라이더 막대 25% 지점 클릭
	var bar: Control = _ctl("musicVolume")
	var r: Rect2 = bar.get_global_rect()
	await click(Vector2(r.position.x + 9.0 + (r.size.x - 18.0) * 0.25, r.get_center().y))
	check_near(float(Settings.data["musicVolume"]), 0.25, 0.001, "음악 음량 막대 클릭 = 0.25")
	check_near(AudioEngine.get_volumes().x, 0.25, 0.001, "음악 음량이 AudioEngine에 바로 적용")
	# 효과음 음량: ← = -0.05
	await _key_on("sfxVolume", KEY_LEFT)
	check_near(float(Settings.data["sfxVolume"]), 0.65, 0.001, "효과음 음량 ← = 0.65")
	check_near(AudioEngine.get_volumes().y, 0.65, 0.001, "효과음 음량이 AudioEngine에 바로 적용")
	# 타격음: 스위치 클릭
	await click_node(_ctl("hitSound"))
	check_eq(Settings.data["hitSound"], false, "타격음 스위치 클릭 = 꺼짐")
	# 배경 어둡기: 끌기
	var bb: Rect2 = _ctl("bgDim").get_global_rect()
	await drag(Vector2(bb.position.x + 9.0 + (bb.size.x - 18.0) * 0.5, bb.get_center().y), Vector2(bb.position.x + 9.0 + (bb.size.x - 18.0) * 0.8, bb.get_center().y))
	check_near(float(Settings.data["bgDim"]), 0.8, 0.001, "배경 어둡기 끌기 = 0.8")
	# 전체 화면: Enter 켜고 다시 끄기
	await _key_on("fullscreen", KEY_ENTER)
	check_eq(Settings.data["fullscreen"], true, "전체 화면 Enter = 켜짐")
	await wait_frames(3)
	var mode: int = DisplayServer.window_get_mode()
	check(mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN, "창이 전체 화면이 된다(apply_display)")
	await _key_on("fullscreen", KEY_ENTER)
	check_eq(Settings.data["fullscreen"], false, "전체 화면 다시 Enter = 꺼짐")
	await wait_frames(3)
	check_eq(DisplayServer.window_get_mode(), DisplayServer.WINDOW_MODE_WINDOWED, "창 모드로 돌아온다")
	await set_window_size(Vector2i(1600, 900))
	# 수직 동기화: 줄 클릭 = 꺼짐
	await click_node(_row("vsync").name_label)
	check_eq(Settings.data["vsync"], false, "수직 동기화 클릭 = 꺼짐")
	# 최대 FPS: → = 30, › 클릭 = 60
	await _key_on("maxFps", KEY_RIGHT)
	check_eq(Settings.data["maxFps"], 30, "최대 FPS → = 30")
	check_eq(Engine.max_fps, 30, "Engine.max_fps 적용")
	await click_node(_ctl("maxFps", 2))
	check_eq(Settings.data["maxFps"], 60, "최대 FPS › 클릭 = 60")
	check_eq(str((_row("maxFps") as PBStepperRow).value_text()), "60", "최대 FPS 표시 60")
	await screenshot("ui_settings_changed")
	# 디스크에 저장되었는지(새 인스턴스로 다시 읽기)
	var d: Dictionary = _disk()
	check_eq(d["noteSpeed"], 8.5, "디스크: noteSpeed")
	check_eq(d["easyFlick"], true, "디스크: easyFlick")
	check_eq(d["autoplay"], true, "디스크: autoplay")
	check_eq(d["audioOffsetMs"], 6.0, "디스크: audioOffsetMs")
	check_near(float(d["musicVolume"]), 0.25, 0.001, "디스크: musicVolume")
	check_near(float(d["sfxVolume"]), 0.65, 0.001, "디스크: sfxVolume")
	check_eq(d["hitSound"], false, "디스크: hitSound")
	check_near(float(d["bgDim"]), 0.8, 0.001, "디스크: bgDim")
	check_eq(d["fullscreen"], false, "디스크: fullscreen")
	check_eq(d["vsync"], false, "디스크: vsync")
	check_eq(d["maxFps"], 60, "디스크: maxFps")
	# 화면 밖에서 바뀐 값도 줄에 반영(Settings.changed)
	Settings.set_value("noteSpeed", 3.0)
	await wait_frames(1)
	check_eq((_row("noteSpeed") as PBSliderRow).value, 3.0, "다른 곳에서 바꾼 값이 줄에 반영")
	Settings.set_value("maxFps", 0)
	Settings.set_value("vsync", true)
	await wait_frames(1)


func test_key_capture() -> void:
	section("키 설정: 입력 대기·맞바꿈·Esc 취소·키만 기본값")
	await _go("settings", {"from": "title"})
	var km: Node = scr.get("key_map")
	var cap_s: Control = km.call("get_cap", "keysTap", 0)
	await click_node(cap_s)
	check(bool(km.call("is_capturing")), "탭 레인 1 칸 클릭 = 입력 대기")
	check_eq(str(cap_s.get("label")), "…", "기다리는 칸은 …")
	await wait_seconds(0.1)
	await screenshot("ui_settings_key_capture")
	await key_tap(KEY_A)
	check(not bool(km.call("is_capturing")), "키를 누르면 대기 끝")
	check_eq(Settings.data["keysTap"][0], KEY_A, "탭 레인 1 = A")
	check_eq(str(cap_s.get("label")), "A", "칸 표시 A")
	# 키보드로: 탭 레인 2 칸에 포커스 → Enter → 이미 쓰는 W(플릭 1) → 맞바꿈
	var cap_d: Control = km.call("get_cap", "keysTap", 1)
	cap_d.grab_focus()
	await wait_frames(1)
	await key_tap(KEY_ENTER)
	check(bool(km.call("is_capturing")), "Enter = 입력 대기")
	await key_tap(KEY_W)
	check_eq(Settings.data["keysTap"][1], KEY_W, "탭 레인 2 = W")
	check_eq(Settings.data["keysFlick"][0], KEY_D, "플릭 레인 1 = D(맞바꿈)")
	check(_toasted("W 키가 이미 플릭 레인 1에 있어서 D 키와 서로 바꿨어요"), "맞바꿈 안내 토스트")
	await wait_seconds(0.15)
	await screenshot("ui_settings_key_swap")
	# Esc 취소(화면은 그대로)
	var cap_r: Control = km.call("get_cap", "keysFlick", 2)
	await click_node(cap_r)
	check(bool(km.call("is_capturing")), "플릭 레인 3 입력 대기")
	await key_tap(KEY_ESCAPE)
	check(not bool(km.call("is_capturing")), "Esc = 취소")
	check_eq(router.get("current"), "settings", "Esc 취소는 화면을 떠나지 않는다")
	check_eq(Settings.data["keysFlick"][2], KEY_R, "취소하면 키 그대로")
	check_eq(str(cap_r.get("label")), "R", "칸 표시 R로 복원")
	# 다른 곳 클릭 = 취소
	await click_node(cap_r)
	check(bool(km.call("is_capturing")), "다시 입력 대기")
	await click(Vector2(800, 870))
	check(not bool(km.call("is_capturing")), "칸 밖 클릭 = 취소")
	# 같은 칸 다시 누르기 = 취소
	await click_node(cap_r)
	check(bool(km.call("is_capturing")), "칸 클릭 = 입력 대기(세 번째)")
	await click_node(cap_r)
	check(not bool(km.call("is_capturing")), "같은 칸 다시 클릭 = 취소")
	var d: Dictionary = _disk()
	check_eq(d["keysTap"], [KEY_A, KEY_W, KEY_F, KEY_J, KEY_K, KEY_L], "디스크: 탭 키")
	check_eq(d["keysFlick"], [KEY_D, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O], "디스크: 플릭 키")
	# 키만 기본값으로
	await click_node(km.get("reset_button"))
	check_eq(Settings.data["keysTap"], [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L], "키만 기본값: 탭")
	check_eq(Settings.data["keysFlick"], [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O], "키만 기본값: 플릭")
	check(_toasted("키 설정을 기본값으로 되돌렸어요"), "키 기본값 토스트")
	check_near(float(Settings.data["bgDim"]), 0.8, 0.001, "키만 기본값은 다른 설정을 건드리지 않는다")
	check_eq(str(cap_s.get("label")), "S", "칸 표시 S")
	var d2: Dictionary = _disk()
	check_eq(d2["keysTap"], [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L], "디스크: 탭 키 기본값")


func test_reset_all_and_back() -> void:
	section("기본값으로 되돌리기(확인)와 돌아가기")
	await _go("settings", {"from": "title"})
	Settings.set_value("noteSpeed", 10.0)
	Settings.set_value("autoplay", true)
	await wait_frames(1)
	await click_node(scr.get("btn_reset"))
	await wait_seconds(0.3)
	check_eq(PBKit.modal_count(), 1, "확인 창이 열린다")
	check(find_text("모든 설정(키 설정 포함)을 기본값으로 되돌릴까요?") != null, "확인 문구")
	await screenshot("ui_settings_reset_confirm")
	# 취소(Esc) → 그대로
	await key_tap(KEY_ESCAPE)
	await wait_seconds(0.25)
	check_eq(PBKit.modal_count(), 0, "Esc = 확인 창 닫힘")
	check_eq(router.get("current"), "settings", "확인 창 Esc는 화면을 떠나지 않는다")
	check_eq(Settings.data["noteSpeed"], 10.0, "취소하면 그대로")
	# 다시 열고 되돌리기
	await click_node(scr.get("btn_reset"))
	await wait_seconds(0.3)
	var okb: PBButton = _modal_button("되돌리기")
	check(okb != null, "되돌리기 버튼")
	check(_focus() == _modal_button("취소"), "위험한 확인: 처음 포커스는 취소")
	await click_node(okb)
	await wait_seconds(0.3)
	var def: Dictionary = SettingsScript.defaults()
	for k: String in def:
		check_eq(Settings.data[k], def[k], "기본값: " + k)
	check(_toasted("설정을 기본값으로 되돌렸어요"), "되돌림 토스트")
	check_eq((_row("noteSpeed") as PBSliderRow).value, 8.0, "줄 표시도 기본값")
	check_near(AudioEngine.get_volumes().x, 0.8, 0.001, "음량도 기본값으로 적용")
	var d: Dictionary = _disk()
	check_eq(d["noteSpeed"], 8.0, "디스크: 기본값")
	check_eq(d["autoplay"], false, "디스크: autoplay 기본값")
	# 돌아가기: from select → Esc = 곡 선택
	await _go("title")
	await _go("settings", {"from": "select"})
	await key_tap(KEY_ESCAPE)
	await _settle()
	check_eq(router.get("current"), "select", "from select: Esc = 곡 선택으로")
	await _go("settings", {"from": "title"})
	await key_tap(KEY_BACKSPACE)
	await _settle()
	check_eq(router.get("current"), "title", "from title: Backspace = 타이틀로")
	await _go("settings", {"from": "title"})
	await click_node(scr.get("btn_back"))
	await _settle()
	check_eq(router.get("current"), "title", "돌아가기 버튼 = 타이틀로")


var _max_late: float = -1.0


## music_time이 t가 되는 순간 tap(): 프레임으로 가까이 간 뒤 바쁜 대기로 맞춘다.
func _at(t: float, fn: Callable) -> void:
	while AudioEngine.music_time() < t - 0.12:
		await wait_frames(1)
	var late: float = AudioEngine.music_time() - t
	if late > _max_late:
		_max_late = late
	while AudioEngine.music_time() < t:
		pass
	fn.call()


## 측정 입력 하나: 0 Space, 1 탭 키(S), 2 플릭 키(W), 3 원 클릭
func _press(kind: int, pc: Vector2) -> void:
	match kind:
		0:
			key_down(KEY_SPACE)
			key_up(KEY_SPACE)
		1:
			key_down(KEY_S)
			key_up(KEY_S)
		2:
			key_down(KEY_W)
			key_up(KEY_W)
		_:
			mouse_down(pc)
			mouse_up(pc)


func _cal() -> Node:
	return scr.get("calibration")


func _cal_open(cal: Variant) -> bool:
	return is_instance_valid(cal) and bool((cal as Node).call("is_open"))


func test_calibration() -> void:
	section("오프셋 측정: 모의 입력 40ms 늦게 → 추천 +40ms, 적용")
	await _go("settings", {"from": "title"})
	Settings.set_value("audioOffsetMs", 0.0)
	await wait_frames(1)
	var crow: Control = scr.get("calib_row")
	crow.grab_focus()
	await wait_frames(1)
	await key_tap(KEY_ENTER)
	await wait_seconds(0.35)
	var cal: Node = _cal()
	check(_cal_open(cal), "Enter = 측정 창 열림")
	check(find_text("오프셋 측정") != null, "제목")
	check_eq(str(cal.call("debug_state")["phase"]), "ready", "준비 상태")
	check(not AudioEngine.music_playing(), "열기만 하면 소리 없음")
	await screenshot("ui_settings_calib_ready")
	# Space = 시작(첫 입력은 탭이 아님)
	await key_tap(KEY_SPACE)
	check_eq(str(cal.call("debug_state")["phase"]), "running", "Space = 클릭 시작")
	check(AudioEngine.music_playing(), "클릭 트랙 재생")
	var pad: Control = cal.get("pad")
	var pc: Vector2 = pad.get_global_rect().get_center()
	mouse_move(pc)
	const LAG := 0.040
	for k in 20:
		var kind: int = k % 4
		await _at(k * 0.6 + LAG, _press.bind(kind, pc))
		if k == 9:
			await wait_seconds(0.12)
			await screenshot("ui_settings_calib_running")
	await wait_frames(2)
	var st: Dictionary = cal.call("debug_state")
	check_eq(str(st["phase"]), "result", "20번 누르면 결과")
	check_eq((st["taps"] as Array).size(), 20, "누름 20번 기록")
	check(not AudioEngine.music_playing(), "결과가 나오면 클릭 멈춤")
	var res: Dictionary = st["result"] if st["result"] is Dictionary else {}
	check_near(float(res.get("suggestedMs", -999)), 40.0, 3.0, "추천 값 ≈ +40ms (%s)" % str(res.get("suggestedMs")))
	check_near(float(res.get("medianMs", -999)), 40.0, 3.0, "중앙값 ≈ 40ms")
	check(int(res.get("spreadMs", 99)) <= 3, "편차가 작다")
	check_eq(int(res.get("used", 0)), 16, "유효 입력 16")
	log_line("calibration result: %s (프레임 대기 뒤 남은 여유 최소 %.0fms)" % [str(res), -_max_late * 1000.0])
	var val: Control = find_text("+%d" % int(res.get("suggestedMs", 0)), cal)
	check(val != null, "추천 값 표시")
	check(find_text("유효 입력", cal) != null and find_text("현재 설정", cal) != null, "중앙값·편차·유효 입력·현재 설정 칩")
	await wait_seconds(0.3)
	await screenshot("ui_settings_calib_result")
	# Enter = 적용(기본 포커스)
	await key_tap(KEY_ENTER)
	await wait_seconds(0.3)
	check_eq(float(Settings.data["audioOffsetMs"]), float(res.get("suggestedMs", 0)), "적용 = 오디오 오프셋 설정")
	check(not _cal_open(cal), "적용하면 창이 닫힌다")
	check(_toasted("오디오 오프셋을 +%dms로 설정했어요" % int(res.get("suggestedMs", 0))), "적용 토스트")
	check(_vtext("audioOffsetMs").begins_with("+%d" % int(res.get("suggestedMs", 0))), "오프셋 줄 갱신")
	check_eq(float(_disk()["audioOffsetMs"]), float(res.get("suggestedMs", 0)), "디스크: audioOffsetMs")
	check_eq(router.get("current"), "settings", "설정 화면에 남는다")
	check(_focus() == crow, "닫으면 포커스가 측정 줄로 돌아간다")
	await screenshot("ui_settings_calib_applied")


func test_calibration_fail_and_cleanup() -> void:
	section("오프셋 측정: 입력 부족 → 다시 측정, Esc·화면 떠날 때 정리")
	await _go("settings", {"from": "title"})
	await wait_seconds(0.2)
	# 마우스로 열기
	await click_node(scr.get("calib_row").control_slot.get_child(0))
	await wait_seconds(0.35)
	var cal: Node = _cal()
	check(_cal_open(cal), "측정하기 클릭 = 창 열림")
	var pad: Control = cal.get("pad")
	await click_node(pad)
	check_eq(str(cal.call("debug_state")["phase"]), "running", "원 클릭 = 시작")
	for k in 6:
		await _at(k * 0.6 + 0.02, _press.bind(0, Vector2.ZERO))
	var ok: bool = await wait_until(func() -> bool: return str(cal.call("debug_state")["phase"]) == "fail", 30.0)
	check(ok, "클릭 40번이 끝나면 평가 → 실패")
	check(find_text("입력이 부족해요 (2 / 16번). 소리에 맞춰 끝까지 눌러 주세요.") != null, "입력 부족 안내")
	check(not AudioEngine.music_playing(), "실패하면 소리 멈춤")
	await wait_seconds(0.3)
	await screenshot("ui_settings_calib_fail")
	# 다시 측정(기본 포커스) = 바로 다시 시작
	await key_tap(KEY_ENTER)
	check_eq(str(cal.call("debug_state")["phase"]), "running", "다시 측정 = 다시 시작")
	check(AudioEngine.music_playing(), "다시 클릭 재생")
	check_eq((cal.call("debug_state")["taps"] as Array).size(), 0, "누름 기록 초기화")
	# Esc = 닫고 정리(설정 화면은 그대로)
	await key_tap(KEY_ESCAPE)
	await wait_seconds(0.3)
	check(not _cal_open(cal), "Esc = 창 닫힘")
	check(not is_instance_valid(cal) or str(cal.call("debug_state")["phase"]) == "closed", "상태 closed")
	check(not AudioEngine.music_playing(), "Esc로 닫으면 소리 멈춤")
	check_eq(router.get("current"), "settings", "Esc는 측정 창만 닫는다")
	check_eq(PBKit.modal_count(), 0, "모달 없음")
	# 측정 중 화면을 떠나면 정리
	scr.call("open_calibration")
	await wait_seconds(0.35)
	cal = _cal()
	await key_tap(KEY_SPACE)
	check(AudioEngine.music_playing(), "측정 중")
	router.call("go", "title", {}, "back")
	await _settle()
	await wait_seconds(0.3)
	check(not _cal_open(cal), "화면을 떠나면 측정 창이 닫힌다")
	check(not AudioEngine.music_playing(), "화면을 떠나면 소리 멈춤")
	check_eq(PBKit.modal_count(), 0, "모달 없음(떠난 뒤)")
	check_eq(router.get("current"), "title", "타이틀로")
	# 미리듣기 중에 열면 미리듣기를 먼저 멈춘다
	await _go("settings", {"from": "title"})
	AudioEngine.preview(AudioEngine.make_click_track(100.0, 8, 4), 0.0)
	await wait_frames(2)
	var was: bool = AudioEngine.preview_playing()
	scr.call("open_calibration")
	await wait_frames(2)
	check(not was or not AudioEngine.preview_playing(), "측정 창을 열면 미리듣기 멈춤")
	scr.call("close_calibration")
	await wait_seconds(0.3)
