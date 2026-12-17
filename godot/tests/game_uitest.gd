extends "res://tests/ui_test_base.gd"
## GAME 화면 테스트: 가짜 시계(game_fake_clock.gd)와 코드로 만든 채보로 PBGame 전체를 돌린다.
##   autoplay 완주 → finished(결과), 합성 키 입력 스크립트 → 판정 수, 포인터 탭/쓸기, 일시정지·카운트다운·재개(hold 유예),
##   창 포커스 잃음 자동 일시정지, 창 크기 변경, 스크린샷, 조밀한 채보의 프레임 시간.

const FakeClock := preload("res://tests/game_fake_clock.gd")
const JudgeTest := preload("res://tests/game_judge_test.gd")

const TAP: Array[int] = [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L]
const FLK: Array[int] = [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O]
const STEP: float = 1.0 / 60.0

var _finished_log: Array = []
var _pause_log: Array = []


func before_all() -> void:
	timeout_sec = 240.0
	await set_window_size(Vector2i(1600, 900))


func after_all() -> void:
	await set_window_size(Vector2i(1600, 900))


func _settings(over: Dictionary = {}) -> Dictionary:
	var s: Dictionary = {
		"noteSpeed": 8.0, "audioOffsetMs": 0.0, "musicVolume": 0.8, "sfxVolume": 0.7,
		"keysTap": TAP.duplicate(), "keysFlick": FLK.duplicate(),
		"easyFlick": false, "autoplay": false, "bgDim": 0.5, "hitSound": true,
	}
	for k: Variant in over:
		s[k] = over[k]
	return s


func _make_game(clock: FakeClock, chart: Dictionary, over: Dictionary = {}, meta_over: Dictionary = {}, song_len: float = 12.5) -> PBGame:
	_finished_log = []
	_pause_log = []
	var host: Control = Control.new()
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_node(host)
	add_node(clock)
	var g: PBGame = PBGame.new()
	host.add_child(g)
	var meta: Dictionary = {"title": "Glass Lattice (Engine Test)", "artist": "PRISMA BEAT Harness", "bpm": 120, "difficulty": "hard", "level": 18}
	for k: Variant in meta_over:
		meta[k] = meta_over[k]
	g.setup({"stream": FakeClock.silent_stream(song_len), "chart": chart, "meta": meta, "settings": _settings(over), "clock": clock})
	g.finished.connect(func(r: Dictionary) -> void: _finished_log.append(r))
	g.pause_changed.connect(func(p: bool) -> void: _pause_log.append(p))
	return g


## 수동 시계로 [from, to] 구간을 프레임마다 STEP씩 진행한다. 그 사이의 키 동작(actions: {t, code, down})은
## 정확한 시각에 시계를 맞춘 뒤 합성 키 이벤트로 넣는다(게임의 _input이 그 순간 clock.music_time()을 읽는다).
func _drive(g: PBGame, clock: FakeClock, actions: Array, to: float, on_time: Dictionary = {}) -> void:
	var q: Array = actions
	var ft: float = float(clock.t)
	var shots: Array = on_time.keys()
	shots.sort()
	while ft < to and g.state() != "finished":
		ft += STEP
		while not q.is_empty() and float(q[0]["t"]) <= ft:
			var a: Dictionary = q.pop_front()
			clock.t = float(a["t"])
			if a["down"]:
				key_down(int(a["code"]) as Key)
			else:
				key_up(int(a["code"]) as Key)
		clock.t = ft
		await wait_frames(1)
		if not shots.is_empty() and ft >= float(shots[0]):
			var at: float = shots.pop_front()
			await screenshot(str(on_time[at]))


static func _sorted(actions: Array) -> Array:
	var q: Array = actions.duplicate(true)
	q.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t"]) < float(b["t"]))
	return q


static func _heads(d: Dictionary) -> Array:
	return d["notes"].map(func(n: Dictionary) -> Variant: return n["head"])


# ================================================================ autoplay
func test_autoplay_run() -> void:
	section("autoplay 완주 (step 시계)")
	var clock: FakeClock = FakeClock.new("step")
	var g: PBGame = _make_game(clock, JudgeTest.HARNESS_CHART, {"autoplay": true})
	check_eq(g.debug_state()["state"], "ready", "setup 뒤 ready")
	g.start()
	await wait_frames(2)
	check_eq(g.debug_state()["state"], "leadin", "리드인 상태")
	check(float(g.debug_state()["songTime"]) < 0.0, "리드인 동안 곡 시각 < 0")
	var marks: Array = [[4.03, "game_auto_flick"], [5.5, "game_auto_hold"], [9.52, "game_auto_dflick"], [12.3, "game_auto_clear"]]
	for m: Array in marks:
		var ok: bool = await wait_until(func() -> bool: return g.song_time() >= float(m[0]) or g.state() == "finished", 60.0)
		check(ok, "곡 시각 %.2f 도달" % m[0])
		await screenshot(str(m[1]))
	var done: bool = await wait_until(func() -> bool: return not _finished_log.is_empty(), 60.0)
	check(done, "finished 시그널")
	await wait_frames(5)
	check_eq(_finished_log.size(), 1, "finished는 한 번만")
	if _finished_log.is_empty():
		return
	var r: Dictionary = _finished_log[0]
	log_line("result: " + JSON.stringify(r))
	check_eq(r["counts"], {"perfect": 24, "great": 0, "good": 0, "miss": 0}, "모두 PERFECT (24)")
	check_eq(r["score"], 1000000, "점수 1000000")
	check_eq(r["rank"], "SS", "랭크 SS")
	check(r["fullCombo"] and r["allPerfect"], "fullCombo & allPerfect")
	check_eq(r["maxCombo"], 24, "maxCombo 24")
	check_eq(r["totalNotes"], 24, "totalNotes 24 (hold는 2)")
	check_eq(r.keys().size(), 10, "Result 키 10개(SPEC 2절)")
	var d: Dictionary = g.debug_state()
	check_eq(d["state"], "finished", "state finished")
	check_eq(d["result"], r, "debug_state.result = finished 결과")
	check_eq(Array(clock.calls), ["load", "start", "stop"], "시계 호출 순서 load → start → stop")
	check(float(r["score"]) == float(d["score"]), "debug_state 점수")


# ================================================================ 키 입력 스크립트
func test_scripted_keys() -> void:
	section("합성 키 입력 (easyFlick=false)")
	var clock: FakeClock = FakeClock.new("manual")
	var g: PBGame = _make_game(clock, JudgeTest.HARNESS_CHART)
	g.start()
	await wait_frames(1)
	var marks: Dictionary = {5.4: "game_play_hold", 7.1: "game_play_holdbreak"}
	await _drive(g, clock, _sorted(JudgeTest.script_a()), 20.0, marks)
	check_eq(_finished_log.size(), 1, "finished 한 번")
	var d: Dictionary = g.debug_state(true)
	var r: Dictionary = d["result"] if d["result"] != null else {}
	var heads: Array = _heads(d)
	log_line("heads: " + ",".join(heads.map(func(x: Variant) -> String: return str(x))))
	log_line("result: " + JSON.stringify(r))
	var exp_heads: Array = ["perfect", "great", "good", "miss", "perfect", "miss", "perfect", "perfect", "perfect", "perfect",
		"perfect", "perfect", "miss", "perfect", "perfect", "perfect", "great", "perfect", "perfect"]
	check_eq(heads, exp_heads, "머리 판정 19개 (웹 engine-test와 같음)")
	var tails: Array = d["notes"].map(func(n: Dictionary) -> Variant: return n["tail"])
	check_eq([tails[6], tails[8], tails[9], tails[12], tails[18]], ["perfect", "miss", "perfect", "miss", "perfect"], "hold 꼬리(끝까지/일찍 뗌/150ms/머리 MISS/끝까지)")
	check_eq(r.get("counts"), {"perfect": 16, "great": 2, "good": 1, "miss": 5}, "PERFECT/GREAT/GOOD/MISS 16/2/1/5")
	check_eq([r.get("early"), r.get("late")], [1, 2], "EARLY 1 / LATE 2")
	check_eq(r.get("maxCombo"), 7, "maxCombo 7")
	check_eq(r.get("score"), JudgeTest.expected_score(r.get("counts", {"perfect": 0, "great": 0, "good": 0}), 7, 24), "점수 공식")
	check_eq(r.get("rank"), "D", "랭크 D")
	check_eq(_finished_log[0] if not _finished_log.is_empty() else {}, r, "finished 결과 = debug 결과")

	section("합성 키 입력 (easyFlick=true, 오디오 오프셋 +40ms)")
	var clock2: FakeClock = FakeClock.new("manual")
	var g2: PBGame = _make_game(clock2, JudgeTest.HARNESS_CHART, {"easyFlick": true, "audioOffsetMs": 40})
	g2.start()
	clock2.t = 1.0
	await wait_frames(1)
	check_near(float(g2.debug_state()["songTime"]), 0.96, 1e-6, "곡 시각 = 시계 - 오프셋")
	clock2.t = -2.0
	# 오프셋만큼 늦게 누르면(시계 기준 +40ms) 곡 시각으로는 정확
	var acts: Array = JudgeTest.script_a()
	for a: Dictionary in acts:
		a["t"] = float(a["t"]) + 0.04
	await _drive(g2, clock2, _sorted(acts), 20.0)
	var r2: Variant = g2.debug_state()["result"]
	check(r2 != null, "끝남")
	if r2 != null:
		check_eq(r2["counts"]["perfect"], 17, "easyFlick: 탭 키로 플릭 → perfect 17")
		check_eq(r2["counts"]["miss"], 4, "easyFlick: miss 4")


# ================================================================ 포인터
func test_pointer() -> void:
	section("포인터 (마우스 탭 + 위로 쓸기 플릭)")
	var clock: FakeClock = FakeClock.new("manual")
	var g: PBGame = _make_game(clock, JudgeTest.HARNESS_CHART)
	g.start()
	await wait_frames(1)
	await _drive(g, clock, [], 1.995)
	var p0: Vector2 = g.lane_point(0)
	var p4: Vector2 = g.lane_point(4)
	clock.t = 2.0
	mouse_down(p0)
	await wait_frames(1)
	mouse_up(p0)
	await _drive(g, clock, [], 3.99)
	clock.t = 4.0
	mouse_down(p4)
	await wait_frames(1)
	clock.t = 4.01
	mouse_move(p4 + Vector2(0, -25))
	await wait_frames(1)
	clock.t = 4.02
	mouse_move(p4 + Vector2(0, -60))
	await wait_frames(1)
	mouse_up(p4 + Vector2(0, -60))
	await _drive(g, clock, [], 4.3)
	var h: Array = _heads(g.debug_state(true))
	check_eq(h[0], "perfect", "포인터 탭 → 탭 노트")
	check_eq(h[4], "perfect", "위로 쓸기 → 플릭 노트")
	check_eq(h[1], "miss", "누르지 않은 노트는 MISS")


# ================================================================ 일시정지
func test_pause_resume() -> void:
	section("일시정지·카운트다운·재개 (Esc 키, hold 걸침)")
	var clock: FakeClock = FakeClock.new("manual")
	var g: PBGame = _make_game(clock, JudgeTest.HARNESS_CHART)
	g.start()
	await wait_frames(1)
	var q: Array = _sorted(JudgeTest.script_perfect(JudgeTest.HARNESS_CHART))
	await _drive(g, clock, q, 5.3)   # 레인 0 hold 진행 중
	key_down(KEY_ESCAPE)
	key_up(KEY_ESCAPE)
	await wait_frames(2)
	var p1: Dictionary = g.debug_state()
	await screenshot("game_pause")
	# 일시정지 중 사용자가 hold 키를 놓았다가 카운트다운 중에 다시 잡는다
	key_up(KEY_S)
	clock.t = 6.0   # 시계가 흘러도(실제 장치라면 멈춰 있음) 곡 시각은 고정이어야 한다
	await wait_seconds(0.7)
	var p2: Dictionary = g.debug_state()
	check(p1["state"] == "paused" and p2["state"] == "paused", "paused 상태")
	check_eq(p1["songTime"], p2["songTime"], "일시정지 중 곡 시각 고정")
	check_eq(_pause_log, [true], "pause_changed(true)")
	var paused_at: float = p1["songTime"]
	check_near(paused_at, 5.3, 0.02, "멈춘 곡 시각")
	key_down(KEY_ESCAPE)
	key_up(KEY_ESCAPE)
	await wait_seconds(1.3)
	var p3: Dictionary = g.debug_state()
	await screenshot("game_countdown")
	check_eq(p3["state"], "countdown", "재개하면 카운트다운")
	check_near(float(p3["songTime"]), paused_at, 1e-6, "카운트다운 동안 곡 시각 고정")
	check_eq(_pause_log, [true, false], "pause_changed(false)")
	key_down(KEY_S)
	var ok: bool = await wait_until(func() -> bool: return g.state() == "playing", 5.0)
	check(ok, "약 3초 뒤 playing")
	check(Array(clock.calls).has("resume"), "카운트다운이 끝나면 music_resume")
	var p4: Dictionary = g.debug_state()
	check(float(p4["songTime"]) - paused_at >= -0.001 and float(p4["songTime"]) - paused_at < 0.1, "멈춘 곳에서 이어서")
	# 남은 스크립트(hold의 떼기 6.03 포함)를 이어서
	clock.t = float(p4["songTime"])
	await _drive(g, clock, q, 20.0)
	var r: Variant = g.debug_state()["result"]
	check(r != null, "끝남")
	if r != null:
		log_line("result: " + JSON.stringify(r))
		check_eq(r["counts"]["perfect"], 24, "일시정지를 걸친 hold 포함 전부 PERFECT")

	section("재개 직후 hold 유예(0.3초) 뒤 끊김")
	var clock2: FakeClock = FakeClock.new("manual")
	var g2: PBGame = _make_game(clock2, {"notes": [{"t": 1.0, "lane": 2, "type": "hold", "dur": 3.0}]})
	g2.start()
	await wait_frames(1)
	await _drive(g2, clock2, [{"t": 1.0, "code": KEY_F, "down": true}], 1.5)
	g2.pause()
	key_up(KEY_F)   # 일시정지 중에 놓음(판정 안 함)
	await wait_frames(2)
	check_eq(g2._judge.active_hold[2], 0, "일시정지 중 뗀 키는 판정하지 않음")
	g2.resume()
	await wait_until(func() -> bool: return g2.state() == "playing", 5.0)
	clock2.t = float(g2.debug_state()["songTime"])
	await _drive(g2, clock2, [], clock2.t + 0.25)
	check_eq(g2._judge.active_hold[2], 0, "유예 0.3초 안에는 유지")
	await _drive(g2, clock2, [], clock2.t + 0.1)
	check_eq(g2._judge.active_hold[2], -1, "유예가 지나도 떼어져 있으면 끊김")
	check_eq(g2._judge.debug_notes()[0]["tail"], "miss", "꼬리 MISS")

	section("창 포커스 잃음 → 자동 일시정지")
	var clock3: FakeClock = FakeClock.new("manual")
	var g3: PBGame = _make_game(clock3, JudgeTest.HARNESS_CHART)
	g3.start()
	await wait_frames(1)
	await _drive(g3, clock3, [], 1.0)
	g3.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await wait_frames(1)
	check_eq(g3.state(), "paused", "포커스 잃으면 paused")
	check_eq(_pause_log, [true], "pause_changed(true)")
	check(Array(clock3.calls).has("pause"), "music_pause")


# ================================================================ 창 크기
func test_resize_and_shots() -> void:
	section("창 크기 변경·스크린샷")
	var clock: FakeClock = FakeClock.new("manual")
	var g: PBGame = _make_game(clock, JudgeTest.HARNESS_CHART, {"autoplay": true})
	g.start()
	clock.t = -1.2
	await wait_frames(3)
	await screenshot("game_leadin_1600")
	await _drive(g, clock, [], 4.03)
	await screenshot("game_mid_1600")
	var vp: Vector2 = viewport_size()
	check_eq(g.size, vp, "게임 크기 = 부모(뷰포트) 크기 1600×900")
	var lp_a: Vector2 = g.lane_point(5)
	await set_window_size(Vector2i(1280, 720))
	await _drive(g, clock, [], 4.06)
	await screenshot("game_mid_1280")
	check(not is_blank(last_shot), "1280×720 그림")
	await set_window_size(Vector2i(1000, 1000))
	await _drive(g, clock, [], 5.5)
	await screenshot("game_square_1000")
	vp = viewport_size()
	check_eq(g.size, vp, "정사각형 창에서도 부모 크기")
	check(g.lane_point(5) != lp_a, "레이아웃이 크기를 따라감")
	await set_window_size(Vector2i(2000, 800))
	await _drive(g, clock, [], 5.6)
	await screenshot("game_wide_2000x800")
	check_eq(g.size, viewport_size(), "넓은 창에서도 부모 크기")
	await set_window_size(Vector2i(1280, 720))
	g.pause()
	await wait_frames(2)
	await screenshot("game_pause_1280")
	g.resume()
	await wait_seconds(0.4)
	await screenshot("game_countdown_1280")
	await set_window_size(Vector2i(1600, 900))


func test_dense_shots_and_perf() -> void:
	section("조밀한 expert 채보: 스크린샷·프레임 시간")
	var clock: FakeClock = FakeClock.new("manual")
	var chart: Dictionary = JudgeTest.generated_chart(70.0, 4242)
	var g: PBGame = _make_game(clock, chart, {"autoplay": true, "noteSpeed": 5.0}, {"title": "프리즘 야경 — 시연", "artist": "테스트 합성음", "bpm": 174, "offset": 0.0, "difficulty": "expert", "level": 27}, 72.0)
	g.start()
	await _drive(g, clock, [], 8.0)
	await screenshot("game_dense_1600")
	# 프레임 시간: 같은 장면을 매 프레임 진행하며 잰다
	var times: PackedFloat64Array = PackedFloat64Array()
	var draws: PackedInt32Array = PackedInt32Array()
	var prev: int = Time.get_ticks_usec()
	var max_notes: int = 0
	var max_parts: int = 0
	var cpu: Array = []
	for i in 240:
		clock.t = float(clock.t) + STEP
		await wait_frames(1)
		var now: int = Time.get_ticks_usec()
		times.append(float(now - prev) / 1000.0)
		prev = now
		draws.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		var dr: Dictionary = g.debug_render()
		cpu.append(float(int(dr["processUsec"]) + int(dr["drawUsec"])) / 1000.0)
		max_notes = maxi(max_notes, int(dr["notes"]))
		max_parts = maxi(max_parts, int(dr["particles"]))
	var arr: Array = Array(times)
	arr.sort()
	var dc: Array = Array(draws)
	dc.sort()
	var dense_med: float = arr[arr.size() / 2]
	cpu.sort()
	log_line("dense: 게임 스크립트(_process + 레이어 _draw) median %.3f ms, p95 %.3f ms, max %.3f ms" % [cpu[cpu.size() / 2], cpu[int(cpu.size() * 0.95)], cpu[-1]])
	log_line("dense: frame median %.2f ms, p95 %.2f ms, max %.2f ms; draw calls median %d max %d; notes drawn max %d; particles max %d"
		% [dense_med, arr[int(arr.size() * 0.95)], arr[-1], dc[dc.size() / 2], dc[-1], max_notes, max_parts])
	# 비교: 노트 없는 같은 화면(리드인)
	var clock2: FakeClock = FakeClock.new("manual")
	var g2: PBGame = _make_game(clock2, {"notes": []}, {"autoplay": true}, {}, 30.0)
	g.queue_free()
	await wait_frames(2)
	g2.start()
	var times2: Array = []
	prev = Time.get_ticks_usec()
	for i in 120:
		clock2.t = float(clock2.t) + STEP
		await wait_frames(1)
		var now2: int = Time.get_ticks_usec()
		times2.append(float(now2 - prev) / 1000.0)
		prev = now2
	times2.sort()
	var empty_med: float = times2[times2.size() / 2]
	log_line("empty: frame median %.2f ms (llvmpipe 소프트웨어 렌더링 기준, 상대 비교용)" % empty_med)
	check(max_notes >= 20, "조밀한 장면에서 노트 20개 이상 그림")
	check(dc[dc.size() / 2] < 400, "드로 콜 중앙값 400 미만")
	check(cpu[cpu.size() / 2] < 8.0, "게임 스크립트 시간 중앙값 8ms 미만")
