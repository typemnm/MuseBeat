extends "res://tests/ui_test_base.gd"
## INTEGRATE 끝에서 끝까지 흐름 테스트. 진짜 메인 씬(main.tscn) + 새 PB_DATA_DIR.
##   타이틀 → 곡 선택(빈 라이브러리) → 합성 WAV 두 곡 추가(32초 128 BPM 곡: 감지 BPM 1% 안, 네 난이도 모두 노트)
##   → 곡 고르기·난이도 바꾸기(→) → 오토플레이 끄고 채보대로 합성 키 입력(탭·플릭·홀드 떼기) → 결과 ALL PERFECT · 1,000,000
##   → 최고 기록 저장·곡 선택 화면 표시 → 설정 화면에서 노트 속도·오토플레이 바꿈(디스크 확인)
##   → 오토플레이로 다른 난이도 완주(기록 저장 안 함) → 메인 씬을 닫고 다시 열어 라이브러리·설정·마지막 곡/난이도 유지
##   → 별도 Godot 프로세스(진짜 재시작)에서 같은 폴더를 열어 확인(tests/flow_restart_probe.gd)
##   → 곡 선택 화면이 아직 없는 상태에서 창에 MP3·OGG 끌어다 놓기(ffmpeg가 있을 때) → 분석 → 둘 다 오토플레이 완주
##   → 1280x720에서 화면마다 넘침 검사
##   → 4분 WAV 추가 시간과 처리 중 프레임(화면이 멈추지 않는지)
## 스크린샷: tests/shots/flow_*.png

const SongCache := preload("res://ui/select/song_cache.gd")

const BPM_A: float = 128.0
const BPM_B: float = 100.0
const BPM_C: float = 140.0

var router: Control
var dir: String = ""
var wav_a: String = ""
var wav_b: String = ""
var id_a: String = ""
var id_b: String = ""
var samples_a: PackedFloat32Array


func before_all() -> void:
	timeout_sec = 600.0
	use_fresh_data_dir()
	Settings.load_from_disk()
	dir = make_temp_dir("flow")
	var t0: int = Time.get_ticks_msec()
	samples_a = synth_song(32.0, BPM_A, 7)
	wav_a = dir + "Night Prism - 프리즘 행진.wav"
	wav_b = dir + "별빛 소품.wav"
	check(write_wav_mono16(wav_a, samples_a), "합성 WAV A (32초, 128 BPM)")
	check(write_wav_mono16(wav_b, synth_song(12.0, BPM_B, 11)), "합성 WAV B (12초, 100 BPM)")
	log_line("합성 %d ms" % (Time.get_ticks_msec() - t0))
	await set_window_size(Vector2i(1600, 900))
	router = await open_main()
	check(router != null, "메인 씬 열림")
	await _settle()


func after_all() -> void:
	AudioEngine.stop_preview()
	AudioEngine.music_load(null)
	SongCache.clear()
	await set_window_size(Vector2i(1600, 900))
	await wait_seconds(0.4)


# ================================================================ 합성 음원
## 박이 뚜렷한 곡: 박마다 킥, 2·4박 스네어, 8분 하이햇, 8분 자리의 짧은 멜로디(음높이 바뀜), 2마디마다 긴 음(hold 후보).
## 첫 박은 0.25초. 결정적(seed).
static func synth_song(sec: float, bpm: float, seed_v: int, rate: int = 44100) -> PackedFloat32Array:
	var n: int = int(sec * rate)
	var x: PackedFloat32Array = PackedFloat32Array()
	x.resize(n)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_v
	var beat: float = 60.0 / bpm
	var scale: Array[float] = [261.63, 293.66, 329.63, 392.0, 440.0, 523.25, 587.33, 659.25, 783.99, 880.0]
	var b: int = 0
	while 0.25 + b * beat < sec - 0.5:
		var t: float = 0.25 + b * beat
		_kick(x, rate, t, 0.85)
		if b % 4 == 1 or b % 4 == 3:
			_snare(x, rate, t, 0.5, rng)
		_hat(x, rate, t, 0.22, rng)
		_hat(x, rate, t + beat * 0.5, 0.16, rng)
		if b % 8 == 0:
			_tone(x, rate, t, scale[rng.randi_range(0, 3)] * 0.5, beat * 3.2, 0.32, 0.02)
		else:
			for half in 2:
				if rng.randf() < 0.55:
					_tone(x, rate, t + half * beat * 0.5, scale[rng.randi_range(0, scale.size() - 1)], 0.14, 0.22, 0.004)
		b += 1
	var peak: float = 0.0
	for v in x:
		peak = maxf(peak, absf(v))
	if peak > 0.0:
		var g: float = 0.9 / peak
		for i in n:
			x[i] *= g
	return x


static func _kick(x: PackedFloat32Array, rate: int, t: float, amp: float) -> void:
	var s0: int = int(t * rate)
	var len: int = int(0.32 * rate)
	var ph: float = 0.0
	for i in mini(len, x.size() - s0):
		var tt: float = float(i) / rate
		ph += TAU * (48.0 + 110.0 * exp(-tt / 0.03)) / rate
		x[s0 + i] += amp * sin(ph) * exp(-tt / 0.09)


static func _snare(x: PackedFloat32Array, rate: int, t: float, amp: float, rng: RandomNumberGenerator) -> void:
	var s0: int = int(t * rate)
	var len: int = int(0.2 * rate)
	var prev: float = 0.0
	for i in mini(len, x.size() - s0):
		var tt: float = float(i) / rate
		var nz: float = rng.randf() * 2.0 - 1.0
		x[s0 + i] += amp * (0.55 * (nz - prev) * exp(-tt / 0.06) + 0.5 * sin(TAU * 185.0 * tt) * exp(-tt / 0.04))
		prev = nz


static func _hat(x: PackedFloat32Array, rate: int, t: float, amp: float, rng: RandomNumberGenerator) -> void:
	var s0: int = int(t * rate)
	var len: int = int(0.06 * rate)
	var p1: float = 0.0
	var p2: float = 0.0
	for i in mini(len, x.size() - s0):
		var tt: float = float(i) / rate
		var nz: float = rng.randf() * 2.0 - 1.0
		var h1: float = nz - p1
		p1 = nz
		var h2: float = h1 - p2
		p2 = h1
		x[s0 + i] += amp * 0.5 * h2 * exp(-tt / 0.015)


static func _tone(x: PackedFloat32Array, rate: int, t: float, freq: float, len_s: float, amp: float, attack: float) -> void:
	var s0: int = int(t * rate)
	var rel: float = 0.04
	var len: int = int((len_s + rel) * rate)
	var tau: float = len_s * 1.6 + 0.15
	var w: float = TAU * freq / rate
	for i in mini(len, x.size() - s0):
		var tt: float = float(i) / rate
		var env: float = tt / attack if tt < attack else exp(-(tt - attack) / tau)
		if tt > len_s:
			env *= maxf(0.0, 1.0 - (tt - len_s) / rel)
		x[s0 + i] += amp * env * 0.6 * (sin(w * i) + 0.5 * sin(2.0 * w * i) + 0.25 * sin(3.0 * w * i))


# ================================================================ 도우미
func _settle() -> void:
	await wait_until(func() -> bool: return not bool(router.call("is_transitioning")), 3.0)
	await wait_frames(2)


func _cur() -> String:
	return str(router.get("current"))


func _sel() -> Control:
	return router.call("screen", "select") as Control


func _sel_state() -> Dictionary:
	return _sel().call("debug_state")


func _play() -> Control:
	return router.call("screen", "play") as Control


func _res() -> Control:
	return router.call("screen", "result") as Control


func _game() -> PBGame:
	var p: Control = _play()
	return p.get("game") as PBGame if p != null else null


func _storage() -> Node:
	return root.get_node("Storage")


func _meta(id: String) -> Dictionary:
	return _storage().call("get_song_meta", id)


func _id_by_title(title: String) -> String:
	for m: Dictionary in _storage().call("list_songs"):
		if str(m.get("title", "")) == title:
			return str(m.get("id", ""))
	return ""


func _jobs() -> PBJobsModal:
	return PBKit.top_modal() as PBJobsModal


## 작업 모달이 끝날 때까지 기다렸다가 Enter로 닫는다. → 작업 줄 상태 배열
func _finish_jobs(timeout: float) -> Array[String]:
	var states: Array[String] = []
	if not await wait_until(func() -> bool: return _jobs() != null, 5.0):
		fail("작업 모달이 열리지 않음")
		return states
	var jm: PBJobsModal = _jobs()
	if not await wait_until(func() -> bool: return is_instance_valid(jm) and not jm.is_busy(), timeout):
		fail("작업이 %.0f초 안에 끝나지 않음" % timeout)
		return states
	for j: PBJobRow in jm.get_jobs():
		states.append(j.state)
		if j.state != "done":
			log_line("작업 실패: %s / %s" % [j.status_label.text, j.stage_label.text])
	await wait_frames(2)
	await key_tap(KEY_ENTER)
	await wait_until(func() -> bool: return PBKit.top_modal() == null, 3.0)
	await wait_frames(2)
	return states


## 곡 선택 화면에서 ↑↓ 키로 id 곡까지 간다.
func _select_song_by_keys(id: String) -> bool:
	for i in 12:
		if str(_sel_state()["songId"]) == id:
			return true
		await key_tap(KEY_DOWN)
		await wait_frames(1)
	return str(_sel_state()["songId"]) == id


func _wait_result(timeout: float) -> bool:
	return await wait_until(func() -> bool: return _cur() == "result" and not bool(router.call("is_transitioning")), timeout)


func _wait_badges() -> void:
	var rs: Control = _res()
	await wait_until(func() -> bool: return (rs.call("debug_state")["badges"] as Array).size() > 0, 6.0)
	await wait_seconds(0.6)


## 곡 시각 t가 되는 순간 fn(): 프레임으로 가까이 간 뒤 바쁜 대기
func _at(g: PBGame, t: float, fn: Callable) -> void:
	while is_instance_valid(g) and g.state() != "finished" and (g.state() != "playing" or g.song_time() < t - 0.12):
		await wait_frames(1)
	while is_instance_valid(g) and g.state() == "playing" and g.song_time() < t:
		pass
	fn.call()


func _key(code: Key, down: bool) -> void:
	if down:
		key_down(code)
	else:
		key_up(code)


## 채보의 모든 노트를 정확한 시각에 친다. tap/flick: 누르고 50ms 뒤 뗌, hold: 끝 + 20ms에 뗌.
## 같은 레인의 다음 노트보다 늦게 떼지 않는다. 키는 Settings의 물리 키코드.
func _perform_chart(g: PBGame, notes: Array, shot_at: float) -> void:
	var taps: Array = Settings.data["keysTap"]
	var flicks: Array = Settings.data["keysFlick"]
	var next_same: Dictionary = {}     # 노트 번호 → 같은 레인 다음 노트 시각
	var last_at_lane: Dictionary = {}
	for i in range(notes.size() - 1, -1, -1):
		var ln: int = int(notes[i]["lane"])
		next_same[i] = float(last_at_lane.get(ln, INF))
		last_at_lane[ln] = float(notes[i]["t"])
	var evs: Array = []
	for i in notes.size():
		var n: Dictionary = notes[i]
		var lane: int = int(n["lane"])
		var key: Key = int(flicks[lane] if str(n["type"]) == "flick" else taps[lane]) as Key
		var t: float = float(n["t"]) + 0.002
		var up: float = t + 0.05
		if str(n["type"]) == "hold":
			up = float(n["t"]) + float(n["dur"]) + 0.02
		up = minf(up, float(next_same[i]) - 0.015)
		evs.append([t, key, true, 1])
		evs.append([up, key, false, 0])
	# 같은 시각이면 떼기 먼저
	evs.sort_custom(func(a: Array, b: Array) -> bool:
		return float(a[0]) < float(b[0]) or (float(a[0]) == float(b[0]) and int(a[3]) < int(b[3])))
	var shot_done: bool = false
	for e: Array in evs:
		if not shot_done and float(e[0]) > shot_at:
			shot_done = true
			await screenshot("flow_05_play_manual")
		await _at(g, float(e[0]), _key.bind(e[1], e[2]))


## 화면 안의 보이는 Control이 화면 밖으로 나가거나 최소 크기보다 작게 눌렸는지, 한 줄 Label 글자가 넘치는지
func _layout_problems(n: Node) -> Array[String]:
	var out: Array[String] = []
	_walk(n, Rect2(Vector2.ZERO, viewport_size()), out)
	return out


func _walk(n: Node, vp: Rect2, out: Array[String]) -> void:
	var c: Control = n as Control
	if c != null:
		if not c.is_visible_in_tree():
			return
		var r: Rect2 = c.get_global_rect()
		if r.size.x > 0.0 and r.size.y > 0.0 and not vp.grow(1.0).encloses(r):
			out.append("%s 화면 밖 %s" % [c.name, r])
		var minsz: Vector2 = c.get_combined_minimum_size()
		if minsz.x > c.size.x + 1.0 or minsz.y > c.size.y + 1.0:
			out.append("%s 최소 크기 %s > 크기 %s" % [c.name, minsz, c.size])
		if c is Label:
			var l: Label = c
			if l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and l.autowrap_mode == TextServer.AUTOWRAP_OFF and not l.clip_text:
				var f: Font = l.get_theme_font("font")
				var w: float = f.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
				if w > l.size.x + 2.0:
					out.append("%s 글자 넘침 %.0f > %.0f (%s)" % [l.name, w, l.size.x, l.text.left(30)])
		# 스크롤되는 목록 안은 화면 밖에 있어도 정상
		if c is ScrollContainer or c is PBCardList:
			return
	for ch in n.get_children():
		_walk(ch, vp, out)


# ================================================================ 1. 타이틀 → 빈 곡 선택 → 두 곡 추가
func test_1_add_songs() -> void:
	section("타이틀")
	check_eq(_cur(), "title", "처음 화면은 타이틀")
	check(find_text("플레이") != null, "타이틀 메뉴: 플레이")
	await wait_seconds(0.4)
	await screenshot("flow_01_title")
	check(not is_blank(last_shot), "타이틀이 그려짐")

	section("곡 선택(빈 라이브러리)")
	await key_tap(KEY_ENTER)
	await _settle()
	check_eq(_cur(), "select", "Enter = 곡 선택")
	check(bool(_sel_state()["empty"]), "라이브러리가 비어 있음")
	check(find_text("라이브러리가 비어 있어요") != null, "빈 상태 문구")
	await wait_seconds(0.3)
	await screenshot("flow_02_select_empty")

	section("곡 추가(WAV 두 곡)")
	var t0: int = Time.get_ticks_msec()
	_sel().call("add_files", PackedStringArray([wav_a, wav_b]))
	await wait_until(func() -> bool: return _jobs() != null and _jobs().get_jobs()[0].progress > 0.3, 30.0)
	await screenshot("flow_03_add_progress")
	var states: Array[String] = await _finish_jobs(120.0)
	log_line("두 곡 추가 %d ms" % (Time.get_ticks_msec() - t0))
	check_eq(states, ["done", "done"], "두 곡 모두 완료")
	var st: Dictionary = _sel_state()
	check_eq(int(st["count"]), 2, "곡 2개")
	id_a = _id_by_title("프리즘 행진")
	id_b = _id_by_title("별빛 소품")
	check(not id_a.is_empty() and not id_b.is_empty(), "두 곡의 id")
	check_eq(str(_meta(id_a).get("artist", "")), "Night Prism", "파일 이름에서 아티스트")

	section("곡 A 분석 결과")
	var full: Dictionary = _storage().call("get_song", id_a)
	var an: Dictionary = full.get("analysis", {})
	var bpm: float = float(an.get("bpm", 0.0))
	log_line("곡 A: bpm %.3f, bpmAuto %s, offset %.3f, duration %.2f" % [bpm, str(an.get("bpmAuto")), float(an.get("offset", 0.0)), float(an.get("duration", 0.0))])
	check(absf(bpm - BPM_A) / BPM_A <= 0.01, "감지 BPM이 128의 1%% 안 (%.3f)" % bpm)
	check_near(float(an.get("duration", 0.0)), 32.0, 0.05, "곡 길이 32초")
	var charts: Dictionary = an.get("charts", {})
	var counts: PackedStringArray = PackedStringArray()
	for d: String in PBUtil.DIFFS:
		var ch: Dictionary = charts.get(d, {})
		var notes: Array = ch.get("notes", [])
		var kinds: Dictionary = {"tap": 0, "flick": 0, "hold": 0}
		for nn: Dictionary in notes:
			kinds[str(nn["type"])] = int(kinds.get(str(nn["type"]), 0)) + 1
		counts.append("%s %d개(Lv.%d, 탭 %d·플릭 %d·홀드 %d)" % [d, notes.size(), int(ch.get("level", 0)), kinds["tap"], kinds["flick"], kinds["hold"]])
		check(notes.size() >= 20, "%s 채보에 노트가 있음 (%d개)" % [d, notes.size()])
		var v: Dictionary = PBChartGenCore.validate_chart(ch, float(an.get("duration", 0.0)))
		check(bool(v.get("ok", false)), "%s 채보 검증 통과 %s" % [d, str(v.get("errors", []))])
	log_line("곡 A 채보: " + ", ".join(counts))
	var hard: Array = (charts.get("hard", {}) as Dictionary).get("notes", [])
	var has_kind: Dictionary = {}
	for nn: Dictionary in hard:
		has_kind[str(nn["type"])] = true
	check(has_kind.has("tap") and has_kind.has("flick") and has_kind.has("hold"), "hard 채보에 탭·플릭·홀드가 모두 있음 %s" % str(has_kind.keys()))


# ================================================================ 2. 곡 고르기 → 수동 플레이 ALL PERFECT
func test_2_manual_all_perfect() -> void:
	section("곡 고르기·난이도 바꾸기")
	check_eq(_cur(), "select", "곡 선택 화면")
	check(await _select_song_by_keys(id_a), "↓ 키로 곡 A 선택")
	var d0: String = str(_sel_state()["diff"])
	check_eq(d0, "normal", "기본 난이도 normal")
	await key_tap(KEY_RIGHT)
	await wait_frames(2)
	check_eq(str(_sel_state()["diff"]), "hard", "→ = hard")
	await wait_seconds(0.4)
	await screenshot("flow_04_select_song")
	check(find_text("프리즘 행진") != null, "곡 제목 표시")

	section("수동 플레이(합성 키 입력으로 모든 노트를 정확히)")
	check_eq(Settings.data["autoplay"], false, "오토플레이 꺼짐")
	var notes: Array = ((_storage().call("get_song", id_a)["analysis"]["charts"] as Dictionary)["hard"] as Dictionary)["notes"]
	var holds: int = 0
	for nn: Dictionary in notes:
		holds += 1 if str(nn["type"]) == "hold" else 0
	await key_tap(KEY_ENTER)
	check(await wait_until(func() -> bool: return _game() != null and _game().state() != "ready", 10.0), "Enter = 게임 시작")
	check_eq(str(_play().call("debug_state")["difficulty"]), "hard", "hard로 시작")
	var g: PBGame = _game()
	await _perform_chart(g, notes, 12.0)
	check(await _wait_result(30.0), "곡이 끝나면 결과 화면")
	await _wait_badges()
	var st: Dictionary = _res().call("debug_state")
	log_line("수동 플레이 결과: %s" % str(st))
	check_eq(st["score"], 1000000, "점수 1,000,000")
	check_eq(st["rank"], "SS", "랭크 SS")
	check((st["badges"] as Array).has("ALL PERFECT"), "ALL PERFECT 배지 %s" % str(st["badges"]))
	check((st["badges"] as Array).has("NEW RECORD"), "NEW RECORD 배지")
	check_eq(st["scoreText"], "1,000,000", "점수 표시 1,000,000")
	var perfect_label: Label = _res().find_child("Count_perfect", true, false) as Label
	check(perfect_label != null and perfect_label.text == str(notes.size() + holds), "PERFECT 수 = 노트 수 + 홀드 수 (%d)" % (notes.size() + holds))
	await screenshot("flow_06_result_manual")

	section("최고 기록 저장·곡 선택 화면 표시")
	var best: Variant = (_meta(id_a).get("best", {}) as Dictionary).get("hard")
	check(best is Dictionary and int((best as Dictionary).get("score", 0)) == 1000000, "기록 저장 hard 1,000,000")
	check(best is Dictionary and bool((best as Dictionary).get("allPerfect", false)), "기록: allPerfect")
	await key_tap(KEY_ENTER)
	await _settle()
	check_eq(_cur(), "select", "결과 Enter = 곡 선택")
	check_eq(str(_sel_state()["songId"]), id_a, "곡 A가 그대로 선택됨")
	check_eq(str(_sel_state()["diff"]), "hard", "난이도 hard 유지")
	var bs: Label = _sel().get("best_score")
	check_eq(bs.text, PBUtil.format_score(1000000), "곡 선택 화면에 최고 점수 표시")
	check(find_text("ALL PERFECT", _sel()) != null, "곡 선택 화면에 ALL PERFECT 배지")
	await wait_seconds(0.4)
	await screenshot("flow_07_select_best")


# ================================================================ 3. 설정 → 오토플레이 → 기록 저장 안 함
func test_3_settings_and_autoplay() -> void:
	section("설정 화면: 노트 속도 9.0, 오토플레이 켜기")
	await click_node(_sel().get("btn_settings"))
	await _settle()
	check_eq(_cur(), "settings", "설정 버튼 = 설정 화면")
	var sc: Control = router.call("screen", "settings")
	var rows: Dictionary = sc.get("rows")
	check_eq(root.gui_get_focus_owner(), rows["noteSpeed"], "노트 속도 줄에 포커스")
	await key_tap(KEY_RIGHT)
	await key_tap(KEY_RIGHT)
	check_eq(Settings.data["noteSpeed"], 9.0, "→ 두 번 = 노트 속도 9.0")
	await click_node((rows["autoplay"] as PBSettingRow).name_label)
	check_eq(Settings.data["autoplay"], true, "오토플레이 줄 클릭 = 켜짐")
	await wait_seconds(0.6)
	await screenshot("flow_08_settings")
	var disk: Variant = JSON.parse_string(FileAccess.get_file_as_string(PBPaths.root() + "settings.json"))
	check(disk is Dictionary and float((disk as Dictionary).get("noteSpeed", 0)) == 9.0, "디스크 settings.json: noteSpeed 9")
	check(disk is Dictionary and bool((disk as Dictionary).get("autoplay", false)), "디스크 settings.json: autoplay true")
	await key_tap(KEY_ESCAPE)
	await _settle()
	check_eq(_cur(), "select", "Esc = 곡 선택으로 돌아감")

	section("오토플레이(expert) 완주 → 기록 저장 안 함")
	await key_tap(KEY_RIGHT)
	await wait_frames(2)
	check_eq(str(_sel_state()["diff"]), "expert", "→ = expert")
	var played_before: Variant = ((_meta(id_a).get("best", {}) as Dictionary).get("hard", {}) as Dictionary).get("playedAt")
	await key_tap(KEY_ENTER)
	check(await wait_until(func() -> bool: return _game() != null and _game().state() != "ready", 10.0), "게임 시작")
	var g: PBGame = _game()
	await wait_until(func() -> bool: return is_instance_valid(g) and g.song_time() > 14.0, 25.0)
	await screenshot("flow_09_play_autoplay")
	check(await _wait_result(40.0), "결과 화면")
	await _wait_badges()
	var st: Dictionary = _res().call("debug_state")
	check_eq(st["score"], 1000000, "오토플레이 1,000,000")
	check_eq(st["badges"], ["ALL PERFECT", "AUTO PLAY · 기록 미저장"], "배지: ALL PERFECT + AUTO PLAY · 기록 미저장")
	await screenshot("flow_10_result_autoplay")
	var bests: Dictionary = _meta(id_a).get("best", {})
	check(bests.get("expert") == null, "expert 기록 없음(저장 안 함)")
	check_eq((bests.get("hard", {}) as Dictionary).get("playedAt"), played_before, "hard 기록 그대로")
	await key_tap(KEY_ENTER)
	await _settle()
	check_eq(_cur(), "select", "곡 선택으로")
	await wait_seconds(0.3)


# ================================================================ 4. 재시작: 메인 씬 다시 열기 + 별도 프로세스
func test_4_restart() -> void:
	section("메인 씬을 닫고 다시 열기")
	# 앱 종료처럼: 창 닫기 요청 알림(설정 즉시 저장, 작업 정리) → 씬 해제 → 설정을 디스크에서 다시 읽기
	root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	AudioEngine.stop_preview()
	tree.unload_current_scene()
	await wait_frames(3)
	SongCache.clear()
	Settings.data["noteSpeed"] = 1.0     # 메모리 값을 일부러 흐트러뜨림(저장하지 않음) → 디스크에서 다시 읽어야 9.0
	Settings.load_from_disk()
	check_eq(Settings.data["noteSpeed"], 9.0, "디스크에서 다시 읽은 노트 속도 9.0")
	check_eq(Settings.data["autoplay"], true, "디스크에서 다시 읽은 오토플레이 true")
	router = await open_main()
	await _settle()
	check_eq(_cur(), "title", "다시 열면 타이틀")
	check(router.call("screen", "select") == null, "새 라우터에는 곡 선택 화면이 아직 없음")
	await key_tap(KEY_ENTER)
	await _settle()
	var st: Dictionary = _sel_state()
	check_eq(int(st["count"]), 2, "라이브러리 2곡 유지")
	check_eq(str(st["songId"]), id_a, "마지막 곡 복원")
	check_eq(str(st["diff"]), "expert", "마지막 난이도 복원")
	await key_tap(KEY_LEFT)
	await wait_frames(2)
	check_eq((_sel().get("best_score") as Label).text, PBUtil.format_score(1000000), "hard 최고 기록 1,000,000 유지")
	await wait_seconds(0.4)
	await screenshot("flow_11_after_restart")
	await click_node(_sel().get("btn_settings"))
	await _settle()
	var rows: Dictionary = (router.call("screen", "settings") as Control).get("rows")
	check_eq((rows["noteSpeed"] as PBSliderRow).value, 9.0, "설정 화면 노트 속도 9.0")
	await key_tap(KEY_ESCAPE)
	await _settle()

	section("별도 Godot 프로세스로 재시작")
	var out: Array = []
	var args: PackedStringArray = PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", "res://tests/flow_restart_probe.gd"])
	var code: int = OS.execute(OS.get_executable_path(), args, out, true)
	var text: String = "\n".join(out)
	check_eq(code, 0, "하위 프로세스 종료 코드 0")
	check(text.contains("PROBE count=2"), "하위 프로세스: 라이브러리 2곡")
	check(text.contains("PROBE noteSpeed=9"), "하위 프로세스: 노트 속도 9")
	check(text.contains("PROBE best_hard=1000000"), "하위 프로세스: hard 최고 기록 1000000")
	check(text.contains("PROBE select songId=" + id_a + " diff=hard"), "하위 프로세스: 곡 선택 화면이 마지막 곡·난이도로 열림")
	check(not text.contains("SCRIPT ERROR") and not text.contains("ERROR:"), "하위 프로세스 로그에 오류 없음")
	if code != 0 or text.contains("ERROR"):
		log_line(text.right(1500))
	for line in text.split("\n"):
		if line.begins_with("PROBE"):
			log_line("  " + line)


# ================================================================ 5. MP3·OGG를 창에 끌어다 놓기 → 분석 → 오토플레이
func test_5_compressed_drop() -> void:
	section("MP3·OGG(ffmpeg) 끌어다 놓기")
	if not FileAccess.file_exists("/usr/bin/ffmpeg"):
		log_line("ffmpeg 없음: 건너뜀")
		return
	var src: String = dir + "comp.wav"
	write_wav_mono16(src, synth_song(10.0, BPM_C, 23))
	var mp3: String = dir + "Glass Unit - 압축 테스트 MP3.mp3"
	var ogg: String = dir + "Glass Unit - 압축 테스트 OGG.ogg"
	var out: Array = []
	var c1: int = OS.execute("/usr/bin/ffmpeg", PackedStringArray(["-y", "-loglevel", "error", "-i", src, "-ac", "2", "-c:a", "libmp3lame", "-b:a", "192k", mp3]), out, true)
	var c2: int = OS.execute("/usr/bin/ffmpeg", PackedStringArray(["-y", "-loglevel", "error", "-i", src, "-ac", "2", "-ar", "48000", "-c:a", "libvorbis", "-q:a", "5", ogg]), out, true)
	check(c1 == 0 and FileAccess.file_exists(mp3), "MP3 만듦")
	check(c2 == 0 and FileAccess.file_exists(ogg), "OGG(48 kHz 스테레오) 만듦")
	# 곡 선택 화면이 아직 없는 새 메인 씬에서 놓는다(라우터가 곡 선택 화면을 만들어 넘긴다)
	tree.unload_current_scene()
	await wait_frames(3)
	SongCache.clear()
	router = await open_main()
	await _settle()
	check(router.call("screen", "select") == null, "곡 선택 화면이 아직 없음")
	router.get_window().files_dropped.emit(PackedStringArray([mp3, ogg]))
	await _settle()
	check_eq(_cur(), "select", "놓으면 곡 선택 화면으로")
	var states: Array[String] = await _finish_jobs(90.0)
	check_eq(states, ["done", "done"], "MP3·OGG 둘 다 분석 완료(한 번씩만)")
	check_eq(int(_sel_state()["count"]), 4, "곡 4개(중복 추가 없음)")
	var ids: Array[String] = [_id_by_title("압축 테스트 MP3"), _id_by_title("압축 테스트 OGG")]
	for k in 2:
		var id: String = ids[k]
		var label: String = ["MP3", "OGG"][k]
		var full: Dictionary = _storage().call("get_song", id)
		check(not full.is_empty(), "%s 곡 저장" % label)
		if full.is_empty():
			continue
		check(str(full.get("audioPath", "")).ends_with("." + label.to_lower()), "%s 원본 복사본 확장자" % label)
		var an: Dictionary = full["analysis"]
		var nn: Array = (an["charts"]["normal"] as Dictionary)["notes"]
		log_line("%s: bpm %.2f, 길이 %.3f, normal 노트 %d" % [label, float(an["bpm"]), float(an["duration"]), nn.size()])
		check(nn.size() > 5, "%s normal 채보에 노트 (%d)" % [label, nn.size()])
		check(absf(float(an["bpm"]) - BPM_C) / BPM_C <= 0.01, "%s 감지 BPM 140의 1%% 안 (%.2f)" % [label, float(an["bpm"])])
		check_near(float(an["duration"]), 10.0, 0.1, "%s 길이 약 10초" % label)
		# 오토플레이(설정에서 켜 둠)로 완주
		router.call("go", "play", {"songId": id, "difficulty": "normal"})
		check(await wait_until(func() -> bool: return _game() != null and _game().state() != "ready", 10.0), "%s 게임 시작" % label)
		var g: PBGame = _game()
		await wait_until(func() -> bool: return is_instance_valid(g) and g.song_time() > 4.0, 10.0)
		check(AudioEngine.music_playing(), "%s 음악 재생 중" % label)
		if k == 0:
			await screenshot("flow_12_play_mp3")
		check(await _wait_result(20.0), "%s 결과 화면" % label)
		await _wait_badges()
		check_eq(_res().call("debug_state")["score"], 1000000, "%s 오토플레이 1,000,000" % label)
		await key_tap(KEY_ENTER)
		await _settle()
	await screenshot("flow_13_select_four")


# ================================================================ 6. 1280x720 넘침 검사
func test_6_layout_1280() -> void:
	section("1280x720 화면 배치")
	await set_window_size(Vector2i(1280, 720))
	await wait_frames(3)
	router.call("go", "title", {}, "none")
	await _settle()
	await wait_seconds(0.3)
	var probs: Array[String] = _layout_problems(router.call("screen", "title"))
	check(probs.is_empty(), "타이틀 넘침 없음 %s" % str(probs.slice(0, 4)))
	await screenshot("flow_20_title_1280")
	router.call("go", "select", {"songId": id_a}, "none")
	await _settle()
	await wait_seconds(0.3)
	probs = _layout_problems(_sel())
	check(probs.is_empty(), "곡 선택 넘침 없음 %s" % str(probs.slice(0, 4)))
	await screenshot("flow_21_select_1280")
	router.call("go", "settings", {"from": "select"}, "none")
	await _settle()
	await wait_seconds(0.3)
	probs = _layout_problems(router.call("screen", "settings"))
	check(probs.is_empty(), "설정 넘침 없음 %s" % str(probs.slice(0, 4)))
	await screenshot("flow_22_settings_1280")
	router.call("go", "play", {"songId": id_b, "difficulty": "normal"})
	await wait_until(func() -> bool: return _game() != null and _game().state() != "ready", 10.0)
	var g: PBGame = _game()
	await wait_until(func() -> bool: return is_instance_valid(g) and g.song_time() > 5.0, 15.0)
	await screenshot("flow_23_play_1280")
	await key_tap(KEY_ESCAPE)
	await wait_seconds(0.4)
	probs = _layout_problems(_play())
	check(probs.is_empty(), "플레이·일시정지 넘침 없음 %s" % str(probs.slice(0, 4)))
	await screenshot("flow_24_pause_1280")
	_play().call("pause_action", "resume")
	check(await _wait_result(25.0), "결과 화면")
	await _wait_badges()
	probs = _layout_problems(_res())
	check(probs.is_empty(), "결과 넘침 없음 %s" % str(probs.slice(0, 4)))
	await screenshot("flow_25_result_1280")
	await key_tap(KEY_ENTER)
	await _settle()
	await set_window_size(Vector2i(1600, 900))


# ================================================================ 7. 4분 곡 추가 성능
func test_7_long_song_perf() -> void:
	section("4분 WAV 추가: 시간과 화면 반응")
	var t_syn: int = Time.get_ticks_msec()
	var long: PackedFloat32Array = PackedFloat32Array()
	while long.size() < 240 * 44100:
		long.append_array(samples_a)
	long.resize(240 * 44100)
	var path: String = dir + "Long Run - 사분 곡.wav"
	check(write_wav_mono16(path, long), "4분 WAV(44.1 kHz 모노 16비트)")
	log_line("4분 WAV 준비 %d ms" % (Time.get_ticks_msec() - t_syn))
	Settings.set_value("autoplay", false)
	var t0: int = Time.get_ticks_usec()
	var fr: Dictionary = {"n": 0, "max_gap": 0.0, "last": Time.get_ticks_usec(), "listed_us": 0}
	_sel().call("add_files", PackedStringArray([path]))
	var shot: bool = false
	var until_us: int = t0 + 120_000_000
	while Time.get_ticks_usec() < until_us:
		await tree.process_frame
		var now: int = Time.get_ticks_usec()
		fr["max_gap"] = maxf(float(fr["max_gap"]), float(now - int(fr["last"])) / 1000.0)
		fr["last"] = now
		fr["n"] = int(fr["n"]) + 1
		if (_sel_state()["titles"] as PackedStringArray).has("사분 곡"):
			fr["listed_us"] = now
			break
		var jm: PBJobsModal = _jobs()
		if not shot and jm != null and not jm.get_jobs().is_empty() and jm.get_jobs()[0].progress > 0.5:
			shot = true
			await screenshot("flow_30_long_progress")
			fr["last"] = Time.get_ticks_usec()
	var listed_ms: float = float(int(fr["listed_us"]) - t0) / 1000.0
	var secs: float = listed_ms / 1000.0
	log_line("4분 곡: 추가 → 목록에 나타남 %.0f ms, 그동안 %d 프레임(평균 %.1f fps), 가장 긴 프레임 간격 %.0f ms" % [listed_ms, int(fr["n"]), float(fr["n"]) / maxf(0.001, secs), float(fr["max_gap"])])
	check(int(fr["listed_us"]) != 0, "4분 곡이 목록에 나타남")
	check(listed_ms < 30000.0, "30초 안에 끝남 (%.1f초)" % secs)
	check(float(fr["n"]) / maxf(0.001, secs) >= 5.0, "처리 중에도 프레임이 계속 그려짐 (%d 프레임)" % int(fr["n"]))
	check(float(fr["max_gap"]) < 1000.0, "가장 긴 프레임 간격 1초 미만 (%.0f ms)" % float(fr["max_gap"]))
	var states: Array[String] = await _finish_jobs(10.0)
	check_eq(states, ["done"], "작업 완료")
	var an: Dictionary = (_storage().call("get_song", _id_by_title("사분 곡")) as Dictionary).get("analysis", {})
	check(absf(float(an.get("bpm", 0.0)) - BPM_A) / BPM_A <= 0.01, "4분 곡 BPM (%.3f)" % float(an.get("bpm", 0.0)))
	check_near(float(an.get("duration", 0.0)), 240.0, 0.05, "4분 곡 길이")
