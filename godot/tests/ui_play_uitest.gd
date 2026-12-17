extends "res://tests/ui_test_base.gd"
## SHELL-B 플레이·결과 화면 테스트. 새 PB_DATA_DIR + 합성 WAV(7초, 120 BPM) + 손으로 만든 채보로 곡을 넣고:
## 오토플레이 완주(1,000,000 · SS · 기록 저장 안 함), 수동 플레이(합성 키 입력 → 최고 기록 저장 · NEW RECORD),
## 결과 화면에서 R = 다시하기(NEW RECORD +차이, 이전 최고), 일시정지 메뉴(계속하기 → 카운트다운, 다시 시작, 곡 선택으로),
## 음원 없음 / 손상 음원 / 채보 없는 난이도 오류 경로. 스크린샷: tests/shots/ui_play_*.png, ui_result_*.png

const SongCache := preload("res://ui/select/song_cache.gd")

var router: Control
var wav_path: String = ""
var song_id: String = ""

## normal 채보: 탭·플릭·홀드 섞어서 10개(레인 0..5)
const NOTES: Array = [
	{"t": 1.0, "lane": 0, "type": "tap"},
	{"t": 1.5, "lane": 1, "type": "tap"},
	{"t": 2.0, "lane": 2, "type": "flick"},
	{"t": 2.5, "lane": 3, "type": "tap"},
	{"t": 3.0, "lane": 4, "type": "tap"},
	{"t": 3.5, "lane": 5, "type": "flick"},
	{"t": 4.0, "lane": 2, "type": "hold", "dur": 0.75},
	{"t": 4.5, "lane": 4, "type": "tap"},
	{"t": 5.0, "lane": 1, "type": "tap"},
	{"t": 5.5, "lane": 3, "type": "flick"},
]
const TAP_KEYS: Array[Key] = [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L]
const FLICK_KEYS: Array[Key] = [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O]


func before_all() -> void:
	timeout_sec = 300.0
	use_fresh_data_dir()
	Settings.load_from_disk()
	var dir: String = make_temp_dir("wav")
	wav_path = dir + "Prism Test - 결과 화면.wav"
	check(write_wav_mono16(wav_path, _synth(7.0, 120.0)), "합성 WAV 7초")
	song_id = _add("프리즘 러너", "Test Unit")
	check(not song_id.is_empty(), "곡 추가")
	await set_window_size(Vector2i(1600, 900))
	router = await open_main()
	check(router != null, "메인 씬 열림")
	await _settle()


func after_all() -> void:
	# 끝날 때 곡 선택 화면의 미리듣기·음악 시계에 남은 음원이 재생 중이면 종료 때 누수 경고가 난다
	AudioEngine.stop_preview()
	AudioEngine.music_load(null)
	SongCache.clear()
	await wait_seconds(0.3)



static func _synth(sec: float, bpm: float, rate: int = 44100) -> PackedFloat32Array:
	var n: int = int(sec * rate)
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n)
	var beat: float = 60.0 / bpm
	for i in n:
		var t: float = float(i) / rate
		var bt: float = fmod(t, beat)
		out[i] = clampf(0.5 * exp(-bt * 30.0) * sin(TAU * 80.0 * bt) + 0.1 * sin(TAU * 330.0 * t), -1.0, 1.0)
	return out


static func _analysis() -> Dictionary:
	var easy: Array = [NOTES[0], NOTES[2], NOTES[4]]
	return {
		"bpm": 120, "bpmAuto": 120, "offset": 0.0, "duration": 7.0, "previewStart": 0.0,
		"charts": {
			"easy": {"level": 1, "notes": easy.duplicate(true)},
			"normal": {"level": 4, "notes": NOTES.duplicate(true)},
		},
	}


func _add(title: String, artist: String) -> String:
	return str(root.get_node("Storage").call("add_song", {"title": title, "artist": artist, "sourcePath": wav_path,
		"fileName": wav_path.get_file(), "analysis": _analysis()}))


# ---------------------------------------------------------------- 도우미
func _settle() -> void:
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 3.0)
	await wait_frames(2)


func _play() -> Control:
	return router.call("screen", "play") as Control


func _res() -> Control:
	return router.call("screen", "result") as Control


func _game() -> PBGame:
	var p: Control = _play()
	return p.get("game") as PBGame if p != null else null


func _toasted(sub: String) -> bool:
	var layer: Node = router.call("get_toast_layer")
	for m: String in layer.call("visible_messages"):
		if m.contains(sub):
			return true
	for q: Variant in layer.get("_queue"):
		if str((q as Array)[0]).contains(sub):
			return true
	return false


func _start(diff: String = "normal", id: String = "") -> bool:
	router.call("go", "play", {"songId": id if not id.is_empty() else song_id, "difficulty": diff})
	return await wait_until(func() -> bool:
		var g: PBGame = _game()
		return g != null and g.state() != "ready", 10.0)


## 곡 시각 t가 되는 순간 fn(): 프레임으로 가까이 간 뒤 바쁜 대기
func _at(g: PBGame, t: float, fn: Callable) -> void:
	while is_instance_valid(g) and g.state() != "finished" and (g.state() != "playing" or g.song_time() < t - 0.12):
		await wait_frames(1)
	while is_instance_valid(g) and g.state() == "playing" and g.song_time() < t:
		pass
	fn.call()


## 채보대로 누른다. skip에 든 노트 번호는 건너뛴다(MISS).
func _perform(g: PBGame, skip: Array = []) -> void:
	var evs: Array = []
	for i in NOTES.size():
		if i in skip:
			continue
		var n: Dictionary = NOTES[i]
		var lane: int = int(n["lane"])
		var key: Key = FLICK_KEYS[lane] if n["type"] == "flick" else TAP_KEYS[lane]
		var t: float = float(n["t"]) + 0.004
		evs.append([t, key, true])
		var up: float = t + 0.05
		if n["type"] == "hold":
			up = float(n["t"]) + float(n["dur"]) + 0.02
		evs.append([up, key, false])
	evs.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for e: Array in evs:
		await _at(g, float(e[0]), _key.bind(e[1], e[2]))


func _key(code: Key, down: bool) -> void:
	if down:
		key_down(code)
	else:
		key_up(code)


func _wait_result(timeout: float = 25.0) -> bool:
	return await wait_until(func() -> bool:
		return str(router.get("current")) == "result" and not bool(router.call("is_transitioning")), timeout)


func _meta() -> Dictionary:
	return root.get_node("Storage").call("get_song_meta", song_id)


# ---------------------------------------------------------------- 테스트
func test_autoplay_to_result() -> void:
	section("오토플레이 완주 → 결과 1,000,000 · SS · 기록 저장 안 함")
	Settings.set_value("autoplay", true)
	var t0: int = Time.get_ticks_msec()
	router.call("go", "play", {"songId": song_id, "difficulty": "normal"})
	await wait_frames(1)
	var p: Control = _play()
	check_eq(str(p.call("debug_state")["phase"]), "loading", "처음엔 불러오는 중")
	check(find_text("불러오는 중…") != null, "불러오는 중… 표시")
	await screenshot("ui_play_loading")
	var started: bool = await wait_until(func() -> bool: return _game() != null and _game().state() != "ready", 10.0)
	check(started, "게임 시작")
	log_line("go(play) → 게임 시작: %d ms (전환 250ms + 생성 지연 120ms 포함)" % (Time.get_ticks_msec() - t0))
	var g: PBGame = _game()
	check(not bool(p.call("debug_state")["loading"]), "불러오기 표시 사라짐")
	check_eq(str(router.call("background_mode")), "hidden", "라우터 배경 숨김(게임이 배경을 그림)")
	check(g.get_global_rect().size.is_equal_approx(Vector2(1600, 900)), "게임이 화면 전체")
	await wait_until(func() -> bool: return g.song_time() >= 2.05, 10.0)
	await screenshot("ui_play_autoplay")
	var ok: bool = await _wait_result()
	check(ok, "곡이 끝나면 결과 화면")
	var rs: Control = _res()
	await wait_seconds(0.8)
	await screenshot("ui_result_anim")
	await wait_until(func() -> bool: return (rs.call("debug_state")["badges"] as Array).size() > 0, 4.0)
	await wait_seconds(0.7)
	var st: Dictionary = rs.call("debug_state")
	check_eq(st["rank"], "SS", "랭크 SS")
	check_eq(st["score"], 1000000, "점수 1,000,000")
	check_eq(st["scoreText"], "1,000,000", "점수 표시 다 올라감")
	check_eq(st["badges"], ["ALL PERFECT", "AUTO PLAY · 기록 미저장"], "배지: ALL PERFECT + AUTO PLAY · 기록 미저장")
	check_eq(st["prev"], "", "오토플레이는 이전 기록 줄 없음")
	check(find_text("NORMAL · Lv.4") != null, "머리 보조: NORMAL · Lv.4")
	check(find_text("프리즘 러너") != null, "곡 제목")
	check_eq(root.gui_get_focus_owner(), rs.get("btn_back"), "곡 선택 버튼에 포커스")
	var best: Variant = (_meta().get("best", {}) as Dictionary).get("normal")
	check(best == null, "오토플레이는 기록 저장 안 함")
	await screenshot("ui_result_autoplay")
	check(_game() == null or not is_instance_valid(_game()), "결과로 가면 게임 정리")
	await wait_seconds(0.4)
	check(_play().get_node("Stage").get_child_count() == 0, "320ms 뒤 게임 노드 해제")
	check(not AudioEngine.music_playing(), "음악 멈춤")
	# Enter = 곡 선택(기본 포커스)
	await key_tap(KEY_ENTER)
	await _settle()
	check_eq(str(router.get("current")), "select", "결과 Enter = 곡 선택으로")
	Settings.set_value("autoplay", false)


func test_manual_and_retry() -> void:
	section("수동 플레이(합성 입력) → 최고 기록 저장 · NEW RECORD, R = 다시하기")
	Settings.set_value("autoplay", false)
	check(await _start(), "게임 시작")
	var g: PBGame = _game()
	await _perform(g, [3, 8])
	var ok: bool = await _wait_result()
	check(ok, "결과 화면")
	var rs: Control = _res()
	(rs as Object).call("skip_animation")
	await wait_frames(2)
	var st: Dictionary = rs.call("debug_state")
	var best: Variant = (_meta().get("best", {}) as Dictionary).get("normal")
	check(best is Dictionary, "최고 기록 저장")
	var first_score: int = int((best as Dictionary).get("score", -1)) if best is Dictionary else -1
	check_eq(first_score, int(st["score"]), "저장된 점수 = 결과 점수")
	check(int(st["score"]) > 0 and int(st["score"]) < 1000000, "두 노트를 놓친 점수 (%d)" % int(st["score"]))
	check(bool(st["newBest"]), "신기록")
	check_eq(st["badges"], ["NEW RECORD"], "배지: NEW RECORD")
	check_eq(st["prev"], "첫 플레이 기록", "첫 플레이 기록")
	check(find_text("MISS") != null and (rs.find_child("Count_miss", true, false) as Label).text == "2", "MISS 2")
	await wait_seconds(0.3)
	await screenshot("ui_result_manual")

	section("결과 R = 다시하기 → 전부 맞히면 NEW RECORD +차이")
	await key_tap(KEY_R)
	check(await wait_until(func() -> bool:
		var g2: PBGame = _game()
		return g2 != null and g2.state() != "ready", 10.0), "다시하기 = 같은 곡 다시 시작")
	check_eq(str(router.get("current")), "play", "플레이 화면")
	var g3: PBGame = _game()
	await _perform(g3)
	check(await _wait_result(), "결과 화면(두 번째)")
	(rs as Object).call("skip_animation")
	await wait_frames(2)
	st = rs.call("debug_state")
	var best2: Dictionary = (_meta().get("best", {}) as Dictionary).get("normal", {})
	check_eq(int(best2.get("score", -1)), int(st["score"]), "새 최고 기록 저장")
	check(int(st["score"]) > first_score, "점수가 올랐다 (%d)" % int(st["score"]))
	check_eq(st["badges"], ["ALL PERFECT", "NEW RECORD +" + PBUtil.format_int(int(st["score"]) - first_score)], "배지: ALL PERFECT + NEW RECORD +차이")
	check(str(st["prev"]).begins_with("이전 최고 " + PBUtil.format_score(first_score)), "이전 최고 표시 (%s)" % st["prev"])
	await wait_seconds(0.3)
	await screenshot("ui_result_newrecord")
	section("결과 Esc = 곡 선택")
	await key_tap(KEY_ESCAPE)
	await _settle()
	check_eq(str(router.get("current")), "select", "Esc = 곡 선택으로")


func test_pause_menu() -> void:
	section("일시정지: Esc → 메뉴 → 계속하기(카운트다운) → 다시 시작 → 곡 선택으로")
	Settings.set_value("autoplay", true)
	Settings.set_value("audioOffsetMs", 20.0)
	root.get_node("Storage").call("update_song", song_id, {"offsetMs": 30})
	check(await _start(), "게임 시작")
	check_near(float(_game().get("_offset_sec")), 0.05, 1e-6, "게임 오프셋 = 설정 20ms + 곡별 30ms")
	Settings.set_value("audioOffsetMs", 0.0)
	root.get_node("Storage").call("update_song", song_id, {"offsetMs": 0})
	var p: Control = _play()
	var g: PBGame = _game()
	await wait_until(func() -> bool: return g.song_time() >= 1.2, 10.0)
	await key_tap(KEY_ESCAPE)
	await wait_seconds(0.35)
	check(g.is_paused(), "Esc = 일시정지")
	check(bool(p.call("debug_state")["pauseOpen"]), "일시정지 메뉴 열림")
	check(find_text("프리즘 러너 · NORMAL") != null, "곡 이름 · 난이도")
	check_eq(root.gui_get_focus_owner(), p.get("btn_resume"), "계속하기에 포커스")
	check(not AudioEngine.music_playing(), "음악 일시정지")
	await screenshot("ui_play_pause")
	var t_paused: float = g.song_time()
	# 키보드: ↓ = 다시 시작, ↑ = 계속하기, Enter = 계속하기
	await key_tap(KEY_DOWN)
	check_eq(root.gui_get_focus_owner(), p.get("btn_restart"), "↓ = 다시 시작")
	await key_tap(KEY_UP)
	check_eq(root.gui_get_focus_owner(), p.get("btn_resume"), "↑ = 계속하기")
	await key_tap(KEY_ENTER)
	await wait_frames(2)
	check_eq(g.state(), "countdown", "계속하기 = 3-2-1 카운트다운")
	check(not bool(p.call("debug_state")["pauseOpen"]), "메뉴 닫힘")
	await wait_seconds(0.5)
	await screenshot("ui_play_countdown")
	check_near(g.song_time(), t_paused, 0.001, "카운트다운 동안 곡 시각 고정")
	check(await wait_until(func() -> bool: return g.state() == "playing", 5.0), "카운트다운 뒤 재개")
	await wait_seconds(0.3)
	check(g.song_time() > t_paused, "곡이 다시 흐른다")
	check(AudioEngine.music_playing(), "음악 재개")
	# 다시 시작(마우스)
	await key_tap(KEY_ESCAPE)
	await wait_seconds(0.35)
	check(bool(p.call("debug_state")["pauseOpen"]), "다시 일시정지")
	await click_node(p.get("btn_restart"))
	await wait_frames(2)
	var g2: PBGame = _game()
	check(g2 != null and g2 != g, "다시 시작 = 새 게임")
	check(not is_instance_valid(g) or g.get_parent() == null, "예전 게임은 트리에서 빠짐")
	check(not bool(p.call("debug_state")["pauseOpen"]), "메뉴 닫힘(다시 시작)")
	check(g2 != null and g2.song_time() < 0.0, "처음부터(리드인)")
	check_eq(_play().get_node("Stage").get_child_count(), 1, "게임 노드 하나")
	await wait_until(func() -> bool: return g2.song_time() >= 0.5, 6.0)
	check(AudioEngine.music_playing(), "새 게임 음악 재생")
	# 곡 선택으로(키보드 ↓↓ Enter)
	await key_tap(KEY_ESCAPE)
	await wait_seconds(0.35)
	await key_tap(KEY_DOWN)
	await key_tap(KEY_DOWN)
	check_eq(root.gui_get_focus_owner(), p.get("btn_quit"), "↓↓ = 곡 선택으로")
	await screenshot("ui_play_pause_quit")
	await key_tap(KEY_ENTER)
	await _settle()
	check_eq(str(router.get("current")), "select", "곡 선택으로 이동")
	check(_game() == null, "게임 없앰")
	check_eq(_play().get_node("Stage").get_child_count(), 0, "게임 노드 해제")
	check(not AudioEngine.music_playing(), "음악 멈춤")
	Settings.set_value("autoplay", false)


func test_errors() -> void:
	section("오류: 음원 파일 없음 / 손상 음원 / 채보 없는 난이도 / 없는 곡")
	var lib: String = str(root.get_node("Storage").call("library_dir"))
	# 음원 없음
	var id1: String = _add("사라진 음원", "Ghost")
	for f: String in DirAccess.get_files_at(lib + id1):
		if f.begins_with("audio."):
			DirAccess.remove_absolute(lib + id1 + "/" + f)
	router.call("go", "play", {"songId": id1, "difficulty": "normal"})
	var ok: bool = await wait_until(func() -> bool: return str(router.get("current")) == "select", 6.0)
	check(ok, "음원 없음 → 곡 선택으로")
	check(_toasted("곡을 시작할 수 없어요: 음원 데이터를 찾을 수 없습니다"), "음원 없음 토스트")
	await _settle()
	await screenshot("ui_play_error_missing_audio")
	check(_game() == null, "게임 만들지 않음")
	check_eq(str(_play().call("debug_state")["phase"]), "error", "오류 상태")
	router.call("get_toast_layer").call("clear")
	# 손상 음원
	var id2: String = _add("깨진 음원", "Broken")
	for f: String in DirAccess.get_files_at(lib + id2):
		if f.begins_with("audio."):
			var fw: FileAccess = FileAccess.open(lib + id2 + "/" + f, FileAccess.WRITE)
			var junk: PackedByteArray = PackedByteArray()
			for i in 2048:
				junk.append((i * 31 + 7) % 251)
			fw.store_buffer(junk)
			fw.close()
	router.call("go", "play", {"songId": id2, "difficulty": "normal"})
	ok = await wait_until(func() -> bool: return str(router.get("current")) == "select", 6.0)
	check(ok, "손상 음원 → 곡 선택으로")
	check(_toasted("곡을 시작할 수 없어요: "), "손상 음원 토스트")
	router.call("get_toast_layer").call("clear")
	await _settle()
	# 채보 없는 난이도
	router.call("go", "play", {"songId": song_id, "difficulty": "expert"})
	ok = await wait_until(func() -> bool: return str(router.get("current")) == "select", 6.0)
	check(ok, "채보 없음 → 곡 선택으로")
	check(_toasted("곡을 시작할 수 없어요: 채보 데이터를 찾을 수 없어요"), "채보 없음 토스트")
	router.call("get_toast_layer").call("clear")
	await _settle()
	# 없는 곡
	router.call("go", "play", {"songId": "nope-123", "difficulty": "normal"})
	ok = await wait_until(func() -> bool: return str(router.get("current")) == "select", 6.0)
	check(ok, "없는 곡 → 곡 선택으로")
	check(_toasted("곡을 시작할 수 없어요: 채보 데이터를 찾을 수 없어요"), "없는 곡 토스트")
	await _settle()
	check(not AudioEngine.music_playing(), "음악 없음")
