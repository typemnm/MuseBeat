extends "res://tests/test_base.gd"
## GAME — 판정·점수·홀드·플릭·autoplay 순수 로직(PBJudge + PBLaneInput). 웹 test/engine-test.js의 시나리오를 옮겼다.

const TAP: Array[int] = [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L]
const FLK: Array[int] = [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O]
const FRAME: float = 1.0 / 60.0

## 웹 test/engine-harness.html의 채보
const HARNESS_CHART: Dictionary = {
	"version": 1, "difficulty": "hard", "level": 18,
	"notes": [
		{"t": 2.0, "lane": 0, "type": "tap"},
		{"t": 2.5, "lane": 1, "type": "tap"},
		{"t": 3.0, "lane": 2, "type": "tap"},
		{"t": 3.5, "lane": 3, "type": "tap"},
		{"t": 4.0, "lane": 4, "type": "flick"},
		{"t": 4.5, "lane": 5, "type": "flick"},
		{"t": 5.0, "lane": 0, "type": "hold", "dur": 1.0},
		{"t": 5.0, "lane": 5, "type": "tap"},
		{"t": 6.5, "lane": 2, "type": "hold", "dur": 1.0},
		{"t": 6.5, "lane": 3, "type": "hold", "dur": 1.0},
		{"t": 8.0, "lane": 1, "type": "tap"},
		{"t": 8.0, "lane": 4, "type": "tap"},
		{"t": 8.5, "lane": 1, "type": "hold", "dur": 0.8},
		{"t": 9.5, "lane": 2, "type": "flick"},
		{"t": 9.5, "lane": 3, "type": "flick"},
		{"t": 10.0, "lane": 0, "type": "tap"},
		{"t": 10.5, "lane": 0, "type": "tap"},
		{"t": 10.65, "lane": 0, "type": "tap"},
		{"t": 11.2, "lane": 2, "type": "hold", "dur": 0.6},
	],
}


# ---------------------------------------------------------------- 도우미
static func _press(list: Array, code: int, t: float, up: float) -> void:
	list.append({"t": t, "code": code, "down": true})
	list.append({"t": up, "code": code, "down": false})


## engine-test.js scriptA
static func script_a() -> Array:
	var a: Array = []
	_press(a, TAP[0], 2.0, 2.05)            # 0 PERFECT
	_press(a, TAP[1], 2.568, 2.62)          # 1 GREAT (late)
	_press(a, TAP[2], 2.89, 2.95)           # 2 GOOD (early)
	# 3: 누르지 않음 → MISS
	_press(a, TAP[4], 4.0, 4.04)            # 4 탭 키로 플릭 → 무시
	_press(a, FLK[4], 4.02, 4.06)           #   그다음 플릭 키 → PERFECT
	_press(a, TAP[5], 4.5, 4.55)            # 5 탭 키만 → MISS (easyFlick → PERFECT)
	_press(a, TAP[0], 5.0, 6.1)             # 6 hold 끝까지 → P + 꼬리 P
	_press(a, TAP[5], 5.0, 5.05)            # 7 동시타 → P
	_press(a, TAP[2], 6.5, 7.0)             # 8 hold 일찍 뗌 → P + 꼬리 MISS
	_press(a, TAP[3], 6.5, 7.4)             # 9 마지막 150ms 안에 뗌 → P + 꼬리 P
	_press(a, TAP[1], 8.0, 8.05)            # 10
	_press(a, TAP[4], 8.0, 8.05)            # 11
	# 12: hold 누르지 않음 → MISS + MISS
	_press(a, FLK[2], 9.5, 9.55)            # 13 플릭
	_press(a, FLK[3], 9.5, 9.55)            # 14 플릭
	_press(a, TAP[0], 9.8, 9.85)            # 15 너무 이름 → 효과 없음
	_press(a, TAP[0], 9.97, 10.02)          #    → PERFECT
	_press(a, TAP[0], 10.56, 10.6)          # 16 가장 이른 노트 하나만 → GREAT (late)
	_press(a, TAP[0], 10.65, 10.7)          # 17 PERFECT
	_press(a, TAP[2], 11.2, 11.85)          # 18 hold 끝까지 → P + P
	return a


## 모든 노트를 정확히 치는 스크립트(engine-test.js scriptPerfect)
static func script_perfect(chart: Dictionary) -> Array:
	var a: Array = []
	for nv: Variant in chart["notes"]:
		var n: Dictionary = nv
		var lane: int = int(n["lane"])
		var code: int = FLK[lane] if n["type"] == "flick" else TAP[lane]
		var t: float = float(n["t"])
		if n["type"] == "hold":
			_press(a, code, t, t + float(n["dur"]) + 0.03)
		else:
			_press(a, code, t, t + 0.04)
	return a


static func expected_score(c: Dictionary, max_combo: int, total: int) -> int:
	var w: float = float(c["perfect"]) + 0.7 * float(c["great"]) + 0.4 * float(c["good"])
	return int(floorf(1e6 * (0.9 * w / float(total) + 0.1 * float(max_combo) / float(total)) + 0.5))


## 프레임 단위 시뮬레이션: 프레임 시각마다 그때까지의 키 이벤트를 (정확한 시각으로) 넣고 advance(now).
## 끝나면 build_result()를 돌려준다. opts: easy_flick, autoplay, end(초), pauses:[{at, resume_at, grace}]
func simulate(chart: Dictionary, actions: Array, opts: Dictionary = {}) -> Dictionary:
	var judge: PBJudge = PBJudge.new(chart, bool(opts.get("easy_flick", false)), bool(opts.get("autoplay", false)))
	var inp: PBLaneInput = PBLaneInput.new(TAP, FLK)
	inp.on_press = func(lane: int, kind: String, t: float) -> void: judge.press(lane, kind, t)
	inp.on_release = func(lane: int, t: float) -> void: judge.release(lane, t)
	var q: Array = actions.duplicate()
	q.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["t"]) < float(b["t"]))
	var end_t: float = float(opts.get("end", judge.last_end + 1.5))
	var now: float = -2.0
	var events: Array[Dictionary] = []
	while now < end_t:
		now += FRAME
		while not q.is_empty() and float(q[0]["t"]) <= now:
			var a: Dictionary = q.pop_front()
			if a["down"]:
				inp.key_down(int(a["code"]), float(a["t"]))
			else:
				inp.key_up(int(a["code"]), float(a["t"]))
		judge.advance(now, inp.down_mask())
		events.append_array(judge.take_events())
	var result: Dictionary = judge.build_result()
	return {"judge": judge, "result": result, "events": events}


static func heads(j: PBJudge) -> Array:
	var out: Array = []
	for n: Dictionary in j.debug_notes():
		out.append(n["head"])
	return out


static func tails(j: PBJudge) -> Array:
	var out: Array = []
	for n: Dictionary in j.debug_notes():
		out.append(n["tail"])
	return out


## 결정적인 조밀한 채보(expert 수준): tap/flick/hold, 동시타, 같은 레인 hold 겹침 없음.
static func generated_chart(seconds: float, seed_v: int) -> Dictionary:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_v
	var notes: Array = []
	var lane_free: PackedFloat64Array = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	var t: float = 1.6
	var step: float = 60.0 / 174.0 / 4.0   # 174 BPM의 1/4박
	while t < seconds:
		var picks: int = 2 if rng.randf() < 0.18 else 1
		var used: Array[int] = []
		for p in picks:
			var lane: int = rng.randi_range(0, 5)
			var tries: int = 0
			while (used.has(lane) or lane_free[lane] > t - 0.16) and tries < 12:
				lane = rng.randi_range(0, 5)
				tries += 1
			if used.has(lane) or lane_free[lane] > t - 0.16:
				continue
			used.append(lane)
			var r: float = rng.randf()
			var tt: float = snappedf(t, 0.0001)
			if r < 0.1:
				var dur: float = snappedf(0.4 + rng.randf() * 1.6, 0.001)
				notes.append({"t": tt, "lane": lane, "type": "hold", "dur": dur})
				lane_free[lane] = tt + dur + 0.05
			elif r < 0.18:
				notes.append({"t": tt, "lane": lane, "type": "flick"})
				lane_free[lane] = tt + 0.25
			else:
				notes.append({"t": tt, "lane": lane, "type": "tap"})
				lane_free[lane] = tt
		t += step * float(rng.randi_range(1, 2))
	return {"version": 1, "difficulty": "expert", "level": 27, "notes": notes}


# ---------------------------------------------------------------- 테스트
func test_rules_constants() -> void:
	section("규칙 상수")
	check_eq([PBJudge.W_PERFECT, PBJudge.W_GREAT, PBJudge.W_GOOD], [0.045, 0.090, 0.130], "판정 창 45/90/130ms")
	check_eq(PBJudge.HOLD_TAIL_LENIENCY, 0.150, "hold 끝 150ms 허용")
	section("랭크")
	check_eq(PBJudge.rank_of(1000000), "SS", "1000000 → SS")
	check_eq(PBJudge.rank_of(990000), "SS", "990000 → SS")
	check_eq(PBJudge.rank_of(989999), "S", "989999 → S")
	check_eq(PBJudge.rank_of(950000), "S", "950000 → S")
	check_eq(PBJudge.rank_of(900000), "A", "900000 → A")
	check_eq(PBJudge.rank_of(899999), "B", "899999 → B")
	check_eq(PBJudge.rank_of(800000), "B", "800000 → B")
	check_eq(PBJudge.rank_of(700000), "C", "700000 → C")
	check_eq(PBJudge.rank_of(699999), "D", "699999 → D")
	check_eq(PBJudge.rank_of(0), "D", "0 → D")


func test_normalize() -> void:
	section("채보 정규화")
	var chart: Dictionary = {"notes": [
		{"t": 3.0, "lane": 2, "type": "tap"},
		{"t": 1.0, "lane": 5, "type": "hold", "dur": 0.05},   # 0.1초 미만 hold → tap
		{"t": 1.0, "lane": 1, "type": "weird"},               # 모르는 type → tap
		{"t": "x", "lane": 0, "type": "tap"},                 # t가 숫자 아님 → 버림
		{"t": 2.0, "lane": 6, "type": "tap"},                 # 레인 범위 밖 → 버림
		{"t": 2.0, "lane": -1, "type": "tap"},                # 버림
		{"t": 2.0, "lane": 3.7, "type": "flick"},             # lane | 0 → 3
		{"t": 2.5, "lane": 4, "type": "hold", "dur": 0.5},
		"not a note",
	]}
	var j: PBJudge = PBJudge.new(chart)
	var ns: Array = j.debug_notes()
	check_eq(ns.size(), 5, "잘못된 노트 3개(+문자열) 버림")
	check_eq(ns.map(func(n: Dictionary) -> float: return n["t"]), [1.0, 1.0, 2.0, 2.5, 3.0], "t 오름차순 정렬")
	check_eq(ns.map(func(n: Dictionary) -> int: return n["lane"]), [1, 5, 3, 4, 2], "같은 t는 lane 오름차순, 소수 lane 자르기")
	check_eq(ns.map(func(n: Dictionary) -> String: return n["type"]), ["tap", "tap", "flick", "hold", "tap"], "짧은 hold·모르는 type → tap")
	check_eq(j.total, 6, "totalNotes: hold는 2로 계산")
	check_near(j.last_end, 3.0, 1e-9, "마지막 끝 시각")
	check_eq(PBJudge.new({}).total, 0, "빈 채보")
	check_eq(PBJudge.new(null).build_result()["score"], 0, "채보 없음 → 점수 0")
	check_eq(PBJudge.new(null).build_result()["accuracy"], 100.0, "채보 없음 → 정확도 100")


func test_autoplay_harness() -> void:
	section("autoplay (harness 채보)")
	var r: Dictionary = simulate(HARNESS_CHART, [], {"autoplay": true})
	var res: Dictionary = r["result"]
	log_line("result: " + JSON.stringify(res))
	check(res["counts"]["perfect"] == res["totalNotes"] and res["totalNotes"] == 24, "모두 PERFECT (24)")
	check_eq(res["score"], 1000000, "점수 1000000")
	check_eq(res["rank"], "SS", "랭크 SS")
	check(res["fullCombo"] and res["allPerfect"], "fullCombo & allPerfect")
	check_eq(res["maxCombo"], 24, "maxCombo == total")
	check_eq(res["accuracy"], 100.0, "정확도 100")
	var presses: int = 0
	var flick_presses: int = 0
	for ev: Dictionary in r["events"]:
		if ev["type"] == "press":
			presses += 1
			if ev["kind"] == "flick":
				flick_presses += 1
	check_eq(presses, 19, "autoplay 가상 누름 이벤트 = 노트 수")
	check_eq(flick_presses, 4, "플릭 노트는 flick 누름")
	var ja: PBJudge = PBJudge.new(HARNESS_CHART, false, true)
	ja.advance(5.0)
	check(ja.auto_lane_down(0, 5.5) and ja.auto_lane_down(0, 6.0) and not ja.auto_lane_down(0, 6.01), "autoplay hold 동안 레인 눌림 표시")
	check(ja.auto_lane_down(5, 5.05) and not ja.auto_lane_down(5, 5.09), "autoplay 탭은 0.08초 눌림")
	check(not ja.press(1, "tap", 8.0), "autoplay 중 키 입력은 판정하지 않음")


func test_scripted_judgements() -> void:
	section("판정 시나리오 (easyFlick=false)")
	var r: Dictionary = simulate(HARNESS_CHART, script_a())
	var j: PBJudge = r["judge"]
	var res: Dictionary = r["result"]
	var h: Array = heads(j)
	var tl: Array = tails(j)
	log_line("heads: " + ",".join(h.map(func(x: Variant) -> String: return str(x))))
	log_line("result: " + JSON.stringify(res))
	var exp_heads: Array = ["perfect", "great", "good", "miss", "perfect", "miss", "perfect", "perfect", "perfect", "perfect",
		"perfect", "perfect", "miss", "perfect", "perfect", "perfect", "great", "perfect", "perfect"]
	var exp_tails: Array = [null, null, null, null, null, null, "perfect", null, "miss", "perfect", null, null, "miss", null, null, null, null, null, "perfect"]
	var labels: Array[String] = ["tap perfect", "tap great late", "tap good early", "누르지 않음 miss", "플릭: 탭 키 무시 뒤 플릭 키",
		"플릭을 탭 키로만 → miss", "hold 머리", "동시타", "hold(일찍 뗌) 머리", "hold(마지막 구간에 뗌) 머리",
		"동시타 a", "동시타 b", "누르지 않은 hold 머리", "동시 플릭 a", "동시 플릭 b", "판정 창 밖 이른 입력은 소비 안 함",
		"키 하나 → 가장 이른 노트", "다음 노트", "마지막 hold 머리"]
	for i in exp_heads.size():
		check_eq(h[i], exp_heads[i], "note %d %s" % [i, labels[i]])
	check_eq(tl[6], "perfect", "hold 끝까지 → 꼬리 PERFECT")
	check_eq(tl[8], "miss", "hold 일찍 뗌 → 꼬리 MISS")
	check_eq(tl[9], "perfect", "hold 마지막 150ms 안에 뗌 → 꼬리 PERFECT")
	check_eq(tl[12], "miss", "hold 머리 MISS → 꼬리 MISS")
	check_eq(tl, exp_tails, "꼬리 전체")
	check_eq(res["counts"], {"perfect": 16, "great": 2, "good": 1, "miss": 5}, "counts")
	check_eq([res["early"], res["late"]], [1, 2], "early/late")
	check_eq(res["maxCombo"], 7, "maxCombo 7")
	check_eq(res["score"], expected_score(res["counts"], int(res["maxCombo"]), 24), "점수 공식")
	check_eq(res["rank"], "D", "랭크 D")
	check_near(float(res["accuracy"]), 100.0 * (16.0 + 1.4 + 0.4) / 24.0, 0.01, "정확도")
	check(not res["fullCombo"] and not res["allPerfect"], "FC/AP 아님")

	section("판정 시나리오 (easyFlick=true)")
	var c: Dictionary = simulate(HARNESS_CHART, script_a(), {"easy_flick": true})
	var ch: Array = heads(c["judge"])
	check_eq(ch[4], "perfect", "easyFlick: 탭 키로 플릭 (note 4)")
	check_eq(ch[5], "perfect", "easyFlick: 탭 키로 플릭 (note 5)")
	check_eq(c["result"]["counts"]["perfect"], 17, "easyFlick perfect 17")
	check_eq(c["result"]["counts"]["miss"], 4, "easyFlick miss 4")


func test_no_input() -> void:
	section("입력 없음")
	var d: Dictionary = simulate(HARNESS_CHART, [])
	var res: Dictionary = d["result"]
	check_eq(res["counts"], {"perfect": 0, "great": 0, "good": 0, "miss": 24}, "모두 MISS")
	check(res["score"] == 0 and res["rank"] == "D" and res["maxCombo"] == 0, "점수 0 / 랭크 D / 콤보 0")
	check(not res["fullCombo"] and not res["allPerfect"], "FC/AP 아님")
	var miss_sfx: int = 0
	for ev: Dictionary in d["events"]:
		if ev["sfx"] == "miss":
			miss_sfx += 1
	check_eq(miss_sfx, 0, "콤보가 없으면 miss 효과음 없음")


func test_perfect_script() -> void:
	section("정확한 입력")
	var e: Dictionary = simulate(HARNESS_CHART, script_perfect(HARNESS_CHART))
	check_eq(e["result"]["counts"]["perfect"], 24, "harness 채보 전부 PERFECT")
	check_eq(e["result"]["score"], 1000000, "점수 1000000")


func test_details() -> void:
	section("세부 규칙")
	var chart: Dictionary = {"notes": [
		{"t": 1.0, "lane": 0, "type": "tap"},
		{"t": 1.5, "lane": 0, "type": "tap"},
		{"t": 2.0, "lane": 0, "type": "tap"},
		{"t": 3.0, "lane": 1, "type": "hold", "dur": 1.0},
		{"t": 5.0, "lane": 2, "type": "flick"},
	]}
	var j: PBJudge = PBJudge.new(chart)
	# 판정 창 경계
	check(j.press(0, "tap", 1.0 - 0.13 - 1e-6) == false, "-130ms 밖: 소비 안 함")
	check(j.press(0, "tap", 1.0 + 0.12), "+120ms: 판정")
	var ev: Array[Dictionary] = j.take_events()
	check_eq(ev[0]["judgement"], "good", "+120ms → GOOD")
	check_eq(ev[0]["timing"], 1, "LATE 표시")
	check_eq(j.combo, 1, "GOOD은 콤보 유지(증가)")
	j.press(0, "tap", 1.5 - 0.07)
	ev = j.take_events()
	check_eq(ev[0]["judgement"], "great", "-70ms → GREAT")
	check_eq(ev[0]["timing"], -1, "EARLY 표시")
	j.press(0, "tap", 2.0 + 0.045)
	ev = j.take_events()
	check_eq(ev[0]["judgement"], "perfect", "+45ms → PERFECT")
	check_eq(ev[0]["timing"], 0, "PERFECT는 EARLY/LATE 없음")
	check_eq([j.early, j.late], [1, 1], "early/late는 PERFECT 제외")
	# 플릭 키로 hold 머리 → 무시
	check(j.press(1, "flick", 3.0) == false, "플릭 키로 hold → 무시")
	check(j.press(1, "tap", 3.0), "탭 키로 hold 머리")
	ev = j.take_events()
	check_eq(ev[0]["sfx"], "holdStart", "hold 머리 효과음 holdStart")
	check_eq(int(j.active_hold[1]), 3, "hold 진행 중")
	# 일시정지 중에 키를 뗀 상황: 재개 유예 동안은 키가 떼어져 있어도 유지
	j.hold_grace_until = 3.5
	j.advance(3.4, 0)
	check_eq(int(j.active_hold[1]), 3, "재개 유예(0.3초) 동안은 떼어져 있어도 hold 유지")
	j.advance(3.51, 1 << 1)
	check_eq(int(j.active_hold[1]), 3, "다시 누르고 있으면 유지")
	# 정확히 150ms 경계
	j.release(1, 4.0 - 0.15)
	ev = j.take_events()
	check_eq(ev[0]["judgement"], "perfect", "끝 150ms 전에 뗌 → 꼬리 PERFECT")
	check_eq(ev[0]["note_type"], "holdEnd", "꼬리 이벤트 종류 holdEnd")
	check_eq(ev[0]["sfx"], "holdEnd", "꼬리 효과음 holdEnd")
	# 탭 키로 플릭 → 노트 소비 안 함, 플릭 키는 판정
	check(j.press(2, "tap", 5.0) == false, "탭 키로 플릭 → 무시(소비 안 함)")
	check(j.press(2, "flick", 5.01), "그 뒤 플릭 키 → 판정")
	ev = j.take_events()
	check_eq(ev[0]["sfx"], "flick", "플릭 효과음")
	check_eq(j.build_result()["counts"], {"perfect": 4, "great": 1, "good": 1, "miss": 0}, "counts (hold 머리·꼬리 각각)")

	section("hold 일찍 뗌 / 유예 끝")
	var j2: PBJudge = PBJudge.new({"notes": [{"t": 1.0, "lane": 3, "type": "hold", "dur": 1.0}]})
	j2.press(3, "tap", 1.0)
	j2.release(3, 2.0 - 0.151)
	check_eq(tails(j2)[0], "miss", "끝 151ms 전에 뗌 → 꼬리 MISS")
	var j3: PBJudge = PBJudge.new({"notes": [{"t": 1.0, "lane": 3, "type": "hold", "dur": 1.0}]})
	j3.press(3, "tap", 1.0)
	j3.hold_grace_until = 1.2
	j3.advance(1.25, 0)
	check_eq(tails(j3)[0], "miss", "유예가 끝났는데 떼어져 있으면 꼬리 MISS")
	var j4: PBJudge = PBJudge.new({"notes": [{"t": 1.0, "lane": 3, "type": "hold", "dur": 1.0}]})
	j4.press(3, "tap", 1.0)
	j4.advance(2.0, 1 << 3)
	check_eq(tails(j4)[0], "perfect", "끝까지 누르면 끝 시각에 꼬리 PERFECT")

	section("miss 효과음과 콤보")
	var many: Array = []
	for i in 12:
		many.append({"t": 1.0 + i * 0.5, "lane": i % 6, "type": "tap"})
	many.append({"t": 8.0, "lane": 0, "type": "tap"})
	var acts: Array = []
	for i in 12:
		_press(acts, TAP[i % 6], 1.0 + i * 0.5, 1.0 + i * 0.5 + 0.03)
	var r: Dictionary = simulate({"notes": many}, acts)
	var sfx_miss: Array = r["events"].filter(func(e: Dictionary) -> bool: return e["sfx"] == "miss")
	check_eq(sfx_miss.size(), 1, "콤보 10 이상에서 끊기면 miss 효과음")
	check_eq(r["result"]["maxCombo"], 12, "maxCombo 12")
	check_eq(r["result"]["score"], expected_score(r["result"]["counts"], 12, 13), "점수 공식(콤보 비율 포함)")


func test_same_lane_hold_override() -> void:
	section("같은 레인 hold 겹침(가져온 채보)")
	var j: PBJudge = PBJudge.new({"notes": [
		{"t": 1.0, "lane": 0, "type": "hold", "dur": 2.0},
		{"t": 2.0, "lane": 0, "type": "hold", "dur": 0.5},
	]})
	j.press(0, "tap", 1.0)
	j.press(0, "tap", 2.0)
	var tl: Array = tails(j)
	check_eq(tl[0], "miss", "새 hold 머리가 앞 hold를 끝냄(끝 150ms 전보다 이르면 MISS)")
	check_eq(int(j.active_hold[0]), 1, "새 hold가 진행 중")
	var evs: Array[Dictionary] = j.take_events()
	check_eq(evs.map(func(e: Dictionary) -> String: return e["part"]), ["head", "head", "tail"], "이벤트 순서(웹과 같음)")


func test_generated_autoplay() -> void:
	section("생성한 조밀한 채보 autoplay")
	var chart: Dictionary = generated_chart(150.0, 20261217)
	var n: int = chart["notes"].size()
	var holds: int = chart["notes"].filter(func(x: Dictionary) -> bool: return x["type"] == "hold").size()
	var flicks: int = chart["notes"].filter(func(x: Dictionary) -> bool: return x["type"] == "flick").size()
	log_line("notes %d (hold %d, flick %d)" % [n, holds, flicks])
	check(n > 1000 and holds > 50 and flicks > 50, "채보에 tap/flick/hold가 충분")
	var t0: int = Time.get_ticks_msec()
	var r: Dictionary = simulate(chart, [], {"autoplay": true})
	var res: Dictionary = r["result"]
	log_line("autoplay %d ms: %s" % [Time.get_ticks_msec() - t0, JSON.stringify(res)])
	check_eq(res["score"], 1000000, "autoplay 1,000,000")
	check_eq(res["rank"], "SS", "autoplay SS")
	check_eq(res["counts"]["perfect"], n + holds, "autoplay 전부 PERFECT (hold는 2)")
	check(res["allPerfect"] and res["fullCombo"], "allPerfect & fullCombo")
	check_eq(res["early"] + res["late"], 0, "early/late 0")
	section("생성한 채보 정확한 입력")
	var p: Dictionary = simulate(chart, script_perfect(chart))
	check_eq(p["result"]["score"], 1000000, "정확한 입력 1,000,000")
	check_eq(p["result"]["counts"]["perfect"], n + holds, "정확한 입력 전부 PERFECT")
	section("생성한 채보 60ms 늦은 입력")
	var late_acts: Array = script_perfect(chart)
	for a: Dictionary in late_acts:
		a["t"] = float(a["t"]) + 0.06
	var lr: Dictionary = simulate(chart, late_acts)
	check_eq(lr["result"]["counts"]["great"], n, "+60ms → 머리는 전부 GREAT")
	check_eq(lr["result"]["late"], n, "late 수 = 머리 수")
	check_eq(lr["result"]["counts"]["miss"], 0, "MISS 없음")


func test_lane_input() -> void:
	section("PBLaneInput")
	var log: Array = []
	var inp: PBLaneInput = PBLaneInput.new(TAP, FLK)
	inp.on_press = func(lane: int, kind: String, t: float) -> void: log.append(["p", lane, kind, t])
	inp.on_release = func(lane: int, t: float) -> void: log.append(["r", lane, t])
	check(inp.key_down(KEY_S, 1.0), "탭 키 소비")
	check(inp.key_down(KEY_S, 1.1), "반복 눌림도 소비(무시)")
	check(not inp.key_down(KEY_Z, 1.0), "레인 키가 아니면 소비 안 함")
	inp.key_down(KEY_W, 1.2)
	check_eq(inp.down_mask(), 1, "탭+플릭 키가 같은 레인 0")
	inp.key_up(KEY_S, 1.3)
	check(inp.is_down(0), "한 키를 떼도 다른 키가 눌려 있으면 눌림")
	inp.key_up(KEY_W, 1.4)
	check_eq(log, [["p", 0, "tap", 1.0], ["p", 0, "flick", 1.2], ["r", 0, 1.4]], "누름·뗌 콜백")
	log.clear()
	inp.pointer_down(7, 3, 500.0, 2.0, 1000)
	inp.pointer_move(7, 480.0, 2.01, 1050)
	inp.pointer_move(7, 460.0, 2.02, 1100)
	inp.pointer_move(7, 400.0, 2.03, 1150)
	inp.pointer_up(7, 2.1)
	check_eq(log, [["p", 3, "tap", 2.0], ["p", 3, "flick", 2.02], ["r", 3, 2.1]], "포인터: 누름=탭, 위로 28px 쓸기=플릭 한 번")
	log.clear()
	inp.pointer_down(8, 2, 500.0, 3.0, 2000)
	inp.pointer_move(8, 400.0, 3.5, 2400)
	check_eq(log, [["p", 2, "tap", 3.0]], "350ms 넘은 쓸기는 플릭 아님")
	inp.key_down(KEY_L, 3.6)
	inp.release_all(3.7)
	check_eq(inp.down_mask(), 0, "release_all")
	var rel: Array = log.filter(func(e: Array) -> bool: return e[0] == "r").map(func(e: Array) -> int: return e[1])
	rel.sort()
	check_eq(rel, [2, 5], "release_all이 눌린 레인(키·포인터)을 모두 뗌")
	check_eq(PBLaneInput.key_label(KEY_S), "S", "키 이름 S")
	check_eq(PBLaneInput.key_label(KEY_SEMICOLON), ";", "키 이름 ;")
	check_eq(PBLaneInput.key_label(KEY_KP_4), "N4", "키 이름 N4")
	check_eq(PBLaneInput.key_label(KEY_SPACE), "␣", "키 이름 Space")
	var inp2: PBLaneInput = PBLaneInput.new([KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L], [KEY_S, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O])
	var got: Array = []
	inp2.on_press = func(lane: int, kind: String, _t: float) -> void: got.append([lane, kind])
	inp2.key_down(KEY_S, 0.0)
	check_eq(got, [[0, "tap"]], "탭·플릭에 같은 키면 탭 우선")
