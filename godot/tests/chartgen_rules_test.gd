extends "res://tests/test_base.gd"
## 채보 생성기 규칙 검사: 웹 test/chartgen-test.js의 검사(템포·위상 정확도, 온셋 정렬, 난이도별 밀도, 플레이 가능성
## 제약(독립 검사기), 홀드·플릭 비율, 레벨 범위, 손 균형 44..56%, 한 손 연속 제한, 결정성, 수동 BPM, 잘못된 BPM 무시,
## 견고성)를 Godot 결과에 그대로 적용한다. 합성 음원(tests/golden/*.f32)과 그 정답(golden JSON의 truth)을 쓴다.
## 그 밖에 validate_chart 단위 검사, 실수 리터럴·V8 수학 함수 일치, PBChartGen(스레드 래퍼) 동작을 본다.
## .f32가 없으면 음원이 필요한 검사는 건너뛰고 만드는 방법을 출력한다.

const GOLDEN: String = "res://tests/golden/"
const DIFFS: Array[String] = ["easy", "normal", "hard", "expert"]
const DENS: Dictionary = {"easy": [1.3, 1.8], "normal": [2.2, 3.0], "hard": [3.5, 4.5], "expert": [5.0, 6.5]}
const JACK: Dictionary = {"easy": 0.45, "normal": 0.30, "hard": 0.20, "expert": 0.16}
const LEVEL: Dictionary = {"easy": [5, 9], "normal": [10, 15], "hard": [16, 22], "expert": [23, 30]}
const FLICK: Dictionary = {"easy": [0.0, 0.03], "normal": [0.05, 0.10], "hard": [0.05, 0.10], "expert": [0.05, 0.10]}
const SR: float = 22050.0
const JsMath := preload("res://chartgen/js_math.gd")

var _have_audio: bool = false
var _cache: Dictionary = {}     # 이름 → PackedFloat32Array
var _truth: Dictionary = {}     # 이름 → golden truth


func before_all() -> void:
	timeout_sec = 600.0
	_have_audio = true
	for nm: String in ["a", "b", "c", "d", "a60", "b45", "b30", "noise", "a48k", "a240"]:
		if not FileAccess.file_exists(GOLDEN + nm + ".f32"):
			_have_audio = false
	if not _have_audio:
		log_line("건너뜀(음원이 필요한 검사): tests/golden/*.f32가 없습니다. 저장소 루트에서 `node godot/tools/make-golden.js`를 실행해 만든 뒤 다시 실행하세요.")


func _samples(nm: String) -> PackedFloat32Array:
	if not _cache.has(nm):
		_cache[nm] = FileAccess.get_file_as_bytes(GOLDEN + nm + ".f32").to_float32_array()
	return _cache[nm]


func _truth_of(nm: String) -> Dictionary:
	if not _truth.has(nm):
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(GOLDEN + nm + ".json"))
		_truth[nm] = (v as Dictionary).get("truth", {}) if typeof(v) == TYPE_DICTIONARY else {}
	return _truth[nm]


# ================================================================ 합성 곡 4개 (웹 tracks 블록)
func test_track_a() -> void:
	_track_checks("a", "(a) 120 drums+melody")

func test_track_b() -> void:
	_track_checks("b", "(b) 174 dense")

func test_track_c() -> void:
	_track_checks("c", "(c) 87 sparse+sustain")

func test_track_d() -> void:
	_track_checks("d", "(d) intro+breakdown")


func _track_checks(nm: String, title: String) -> void:
	if not _have_audio:
		return
	section(title)
	var x: PackedFloat32Array = _samples(nm)
	var T: Dictionary = _truth_of(nm)
	var box: Dictionary = {"p": []}
	var A: Dictionary = PBChartGenCore.analyze(x, SR, {"debug": true, "on_progress": func(p: float, l: String) -> void:
		(box["p"] as Array).append([p, l])})
	var dbg: Dictionary = A["debug"]
	var dur: float = x.size() / SR
	var prog: Array = box["p"]
	var mono: bool = true
	var korean: bool = true
	for i in prog.size():
		if i > 0 and float(prog[i][0]) < float(prog[i - 1][0]):
			mono = false
		if not _has_hangul(String(prog[i][1])):
			korean = false
	check(mono and prog.size() > 5 and float(prog[-1][0]) == 1.0, "진행률 단조 증가, 1로 끝남")
	check(korean, "단계 이름이 한국어")
	var bpm: float = float(A["bpm"])
	var tb: float = float(T["bpm"])
	check(absf(bpm - tb) / tb < 0.02, "BPM %s (정답 %s)" % [bpm, tb])
	check(bpm >= 70.0 and bpm < 200.0, "BPM 70..200")
	var P: float = 60.0 / tb
	var ph: float = fmod(fmod(float(A["offset"]) - float(T["t0"]), P) + P * 1.5, P) - P / 2.0
	check(absf(ph) < 0.015, "위상 오차 %.1f ms < 15 ms" % (ph * 1000.0))
	check(float(A["offset"]) >= 0.0 and float(A["offset"]) < 60.0 / bpm + 1e-6, "offset이 [0, 1박)")
	check(absf(float(A["duration"]) - dur) < 0.01, "duration")
	check(float(A["previewStart"]) >= 0.0 and float(A["previewStart"]) <= maxf(0.0, dur - 15.0) + 0.01,
		"previewStart 범위 (%s)" % A["previewStart"])
	var true_times: Array = (T["onsets"] as Array).duplicate()
	true_times.sort()
	var tt: PackedFloat64Array = PackedFloat64Array(true_times)
	var active_dur: float = float(dbg["activeDur"])
	for d: String in DIFFS:
		var c: Dictionary = A["charts"][d]
		var notes: Array = c["notes"]
		var inf: Dictionary = dbg["info"][d]
		check_eq(c["difficulty"], d, d + ": difficulty 필드")
		var errs: Array[String] = independent_validate(c, dur)
		check(errs.is_empty(), "%s: 제약 위반 없음(독립 검사기) %s" % [d, _first3(errs)])
		var errs2: Array = PBChartGenCore.validate_chart(c, dur)["errors"]
		check(errs2.is_empty(), "%s: validate_chart 통과 %s" % [d, _first3(errs2)])
		var dens: float = notes.size() / active_dur
		var rng: Array = DENS[d]
		if not bool(inf["limited"]):
			check(dens >= float(rng[0]) - 1e-9 and dens <= float(rng[1]) + 1e-9, "%s: 밀도 %.2f가 %s 안" % [d, dens, str(rng)])
		else:
			check(dens <= float(rng[1]), "%s: 온셋 부족 밀도 %.2f가 범위를 넘지 않음" % [d, dens])
		var errs_ms: Array = []
		for n: Dictionary in notes:
			errs_ms.append(nearest_err(tt, float(n["t"])) * 1000.0)
		var med: float = median(errs_ms)
		check(med < 25.0, "%s: 온셋 정렬 중앙값 %.1f ms < 25 ms" % [d, med])
		var holds: int = 0
		var flicks: int = 0
		for n: Dictionary in notes:
			if n["type"] == "hold":
				holds += 1
			elif n["type"] == "flick":
				flicks += 1
		var hr: float = float(holds) / maxi(1, notes.size())
		var fr: float = float(flicks) / maxi(1, notes.size())
		check(hr <= 0.15 + 1e-9, "%s: 홀드 비율 %.1f%% <= 15%%" % [d, hr * 100.0])
		if not bool(inf["holdLimited"]):
			check(hr >= 0.08 - 1e-9, "%s: 홀드 비율 %.1f%% >= 8%% (지속음 충분)" % [d, hr * 100.0])
		else:
			check(hr >= 0.04, "%s: 지속음 부족 홀드 비율 %.1f%% >= 4%%" % [d, hr * 100.0])
		check(fr >= float(FLICK[d][0]) - 1e-9 and fr <= float(FLICK[d][1]) + 1e-9, "%s: 플릭 비율 %.1f%%" % [d, fr * 100.0])
		check(int(c["level"]) >= int(LEVEL[d][0]) and int(c["level"]) <= int(LEVEL[d][1]), "%s: 레벨 %d" % [d, int(c["level"])])
		var ps: Dictionary = pattern_stats(notes)
		var lp: float = ps["leftPct"]
		check(lp > 30.0 and lp < 70.0, "%s: 손 균형 %.0f%% 왼손" % [d, lp])
		check(lp >= 44.0 and lp <= 56.0, "%s: 왼손 비율 %.1f%%가 44..56" % [d, lp])
		if d == "hard" or d == "expert":
			check(int(ps["maxSingleRun"]) <= 3, "%s: 한 손 단일 노트 연속 %d <= 3" % [d, int(ps["maxSingleRun"])])
		var lanes: Array = ps["lanes"]
		check(float(lanes.min()) > 0.04 * notes.size(), "%s: 모든 레인 사용 (%s)" % [d, str(lanes)])
	# 결정성
	var B: Dictionary = PBChartGenCore.analyze(x, SR, {"debug": false})
	var A2: Dictionary = A.duplicate()
	A2.erase("debug")
	check(deep_equal(A2, B) and JSON.stringify(A2) == JSON.stringify(B), "결정적(두 번 분석이 같음)")
	# 무음 인트로·브레이크다운(d)
	if T.has("musicStart"):
		var ms: float = float(T["musicStart"])
		var bd0: float = float(T["breakdown"][0])
		var bd1: float = float(T["breakdown"][1])
		var early: int = 0
		for d: String in DIFFS:
			for n: Dictionary in B["charts"][d]["notes"]:
				if float(n["t"]) < ms - 0.05:
					early += 1
		check(early == 0, "무음 인트로에 노트 없음 (%d)" % early)
		var pv: float = float(B["previewStart"])
		check(pv >= ms - 0.5 and not (pv > bd0 - 5.0 and pv < bd1), "previewStart가 인트로·브레이크다운을 피함 (%s)" % pv)
		for d: String in DIFFS:
			var nb: int = 0
			var nl: int = 0
			for n: Dictionary in B["charts"][d]["notes"]:
				var t: float = float(n["t"])
				if t >= bd0 and t < bd1:
					nb += 1
				if t >= 20.0 and t < 40.0:
					nl += 1
			var bd: float = nb / (bd1 - bd0)
			var loud: float = nl / 20.0
			check(bd < loud * 0.8, "%s: 브레이크다운이 더 성김 (%.2f vs %.2f nps)" % [d, bd, loud])
			if d != "easy":
				check(bd > 0.0, "%s: 브레이크다운이 비지 않음" % d)


# ================================================================ 수동 BPM (웹 Manual BPM override 블록)
func test_manual_bpm() -> void:
	if not _have_audio:
		return
	section("수동 BPM")
	var TA: PackedFloat32Array = _samples("a60")
	var TB: PackedFloat32Array = _samples("b45")
	var TD: PackedFloat32Array = _samples("d")
	var t0s: Dictionary = {"a60": float(_truth_of("a60")["t0"]), "b45": float(_truth_of("b45")["t0"]), "d": float(_truth_of("d")["t0"])}
	var bpms: Dictionary = {"a60": float(_truth_of("a60")["bpm"]), "b45": float(_truth_of("b45")["bpm"]), "d": float(_truth_of("d")["bpm"])}
	var autoA: Dictionary = PBChartGenCore.analyze(TA, SR)
	var autoB: Dictionary = PBChartGenCore.analyze(TB, SR)
	var autoD: Dictionary = PBChartGenCore.analyze(TD, SR)
	check(absf(float(autoA["bpm"]) - 120.0) / 120.0 < 0.02 and autoA["bpmAuto"] == autoA["bpm"], "자동: bpmAuto == bpm (%s)" % autoA["bpmAuto"])
	check(autoB["bpmAuto"] == autoB["bpm"] and autoD["bpmAuto"] == autoD["bpm"], "자동: 다른 곡도 bpmAuto == bpm")
	var autos: Dictionary = {"a60": autoA, "b45": autoB, "d": autoD}
	var tracks: Dictionary = {"a60": TA, "b45": TB, "d": TD}
	var cases: Array = [["a60", 240.0, "120 곡, bpm 240 (x2)"], ["a60", 60.0, "120 곡, bpm 60 (/2, 70 미만)"],
		["b45", 87.0, "174 곡, bpm 87 (/2)"], ["d", 256.0, "128 곡, bpm 256 (x2)"]]
	for c: Array in cases:
		var nm: String = c[0]
		var req: float = c[1]
		var label: String = c[2]
		var x: PackedFloat32Array = tracks[nm]
		var dur: float = x.size() / SR
		var a: Dictionary = PBChartGenCore.analyze(x, SR, {"bpm": req})
		check(absf(float(a["bpm"]) - req) / req <= 0.005, "%s: bpm %s가 요청의 0.5%% 안" % [label, a["bpm"]])
		check(a["bpmAuto"] == autos[nm]["bpm"], "%s: bpmAuto %s == 자동 bpm %s" % [label, a["bpmAuto"], autos[nm]["bpm"]])
		var ph: float = _grid_phase_ms(a, bpms[nm], t0s[nm])
		check(absf(ph) < 15.0, "%s: 격자가 실제 박 위 (%.1f ms)" % [label, ph])
		check(float(a["offset"]) >= 0.0 and float(a["offset"]) < 60.0 / float(a["bpm"]) + 1e-6, "%s: offset이 [0, 1박)" % label)
		check(float(a["previewStart"]) >= 0.0 and float(a["previewStart"]) <= maxf(0.0, dur - 15.0) + 0.01, "%s: previewStart 범위" % label)
		_charts_valid(a, dur, label)
		var lps: Array = []
		var lp_ok: bool = true
		for d: String in DIFFS:
			var ps: Dictionary = pattern_stats(a["charts"][d]["notes"])
			lps.append(ps)
			if float(ps["leftPct"]) < 44.0 or float(ps["leftPct"]) > 56.0:
				lp_ok = false
		check(lp_ok, "%s: 왼손 비율 44..56 (%s)" % [label, "/".join(PackedStringArray(lps.map(func(q: Dictionary) -> String: return "%.1f" % float(q["leftPct"]))))])
		check(int(lps[2]["maxSingleRun"]) <= 3 and int(lps[3]["maxSingleRun"]) <= 3,
			"%s: hard/expert 한 손 연속 <= 3 (%d/%d)" % [label, int(lps[2]["maxSingleRun"]), int(lps[3]["maxSingleRun"])])
		var a2: Dictionary = PBChartGenCore.analyze(x, SR, {"bpm": req})
		check(JSON.stringify(a) == JSON.stringify(a2), "%s: 결정적" % label)
		check(not deep_equal(a["charts"], autos[nm]["charts"]), "%s: 채보가 새 격자를 따름(자동과 다름)" % label)
	# 반올림되었거나 조금 틀린 요청은 실제 템포 쪽으로 다듬는다(주기는 최대 0.5% 이동)
	for c: Array in [["a60", 120.03, 120.0], ["a60", 119.5, 120.0], ["b45", 174.5, 174.0], ["d", 128.03, 128.0], ["d", 127.5, 128.0]]:
		var a: Dictionary = PBChartGenCore.analyze(tracks[c[0]], SR, {"bpm": c[1]})
		var req: float = c[1]
		var tru: float = c[2]
		check(absf(float(a["bpm"]) - req) / req <= 0.005 + 1e-9, "요청 %s: bpm %s가 요청의 0.5%% 안" % [req, a["bpm"]])
		check(absf(float(a["bpm"]) - tru) < 0.1, "요청 %s: 실제 %s로 0.1 BPM 안까지 다듬음 (%s)" % [req, tru, a["bpm"]])
		var ph: float = _grid_phase_ms(a, bpms[c[0]], t0s[c[0]])
		check(absf(ph) < 15.0, "요청 %s: 위상 오차 %.1f ms" % [req, ph])
	# 경계 40, 300은 받아들임
	for b: float in [40.0, 300.0]:
		var a: Dictionary = PBChartGenCore.analyze(TA, SR, {"bpm": b})
		check(absf(float(a["bpm"]) - b) / b <= 0.005, "경계 bpm %s 받아들임 (%s)" % [b, a["bpm"]])
		_charts_valid(a, TA.size() / SR, "경계 bpm %s" % b)
	# 잘못된 값은 무시: 자동과 똑같은 결과
	var auto_j: String = JSON.stringify(autoA)
	var invalid: Array = [0, -5, 1000, NAN, "abc", null, INF, -INF, 39.99, 300.01, "128", true, [120], {"bpm": 120}]
	for v: Variant in invalid:
		var j: String = JSON.stringify(PBChartGenCore.analyze(TA, SR, {"bpm": v}))
		check(j == auto_j, "잘못된 bpm %s 무시(자동과 같음)" % var_to_str(v))
	check(JSON.stringify(PBChartGenCore.analyze(TA, SR, {})) == auto_j, "bpm 키 없음 = 자동")
	# 무음 + 수동 BPM: 다듬을 템포가 없으니 요청 그대로
	var zeros: PackedFloat32Array = PackedFloat32Array()
	zeros.resize(int(SR) * 10)
	var sil: Dictionary = PBChartGenCore.analyze(zeros, SR, {"bpm": 133})
	check(float(sil["bpm"]) == 133.0 and float(sil["bpmAuto"]) == 120.0, "무음 + 수동 BPM: bpm %s, bpmAuto %s" % [sil["bpm"], sil["bpmAuto"]])
	check_eq(PBChartGenCore.manual_bpm(128), 128.0, "manual_bpm(128)")
	check_eq(PBChartGenCore.manual_bpm("128"), null, "manual_bpm(\"128\") = null")


func _grid_phase_ms(a: Dictionary, true_bpm: float, t0: float) -> float:
	var P: float = 60.0 / maxf(float(a["bpm"]), true_bpm)
	return (fmod(fmod(float(a["offset"]) - t0, P) + P * 1.5, P) - P / 2.0) * 1000.0


func _charts_valid(a: Dictionary, dur: float, label: String) -> void:
	for d: String in DIFFS:
		var e1: Array[String] = independent_validate(a["charts"][d], dur)
		var e2: Array = PBChartGenCore.validate_chart(a["charts"][d], dur)["errors"]
		check(e1.is_empty() and e2.is_empty(), "%s %s: 채보 유효 %s" % [label, d, _first3(e1 + e2)])


# ================================================================ 견고성
func test_robustness() -> void:
	section("견고성")
	var silence: PackedFloat32Array = PackedFloat32Array()
	silence.resize(int(SR) * 20)
	var tiny: PackedFloat32Array = PackedFloat32Array()
	tiny.resize(int(SR))
	for i in tiny.size():
		tiny[i] = sin(i * 0.1) * 0.5
	var cases: Dictionary = {"무음 20초": silence, "1초 사인파": tiny, "빈 입력": PackedFloat32Array()}
	if _have_audio:
		cases["잡음 30초"] = _samples("noise")
	for k: String in cases.keys():
		var x: PackedFloat32Array = cases[k]
		var res: Dictionary = PBChartGenCore.analyze(x, SR)
		var dur: float = x.size() / SR
		check(res.has("charts"), k + ": 결과 있음")
		if not res.has("charts"):
			continue
		for d: String in DIFFS:
			var e: Array[String] = independent_validate(res["charts"][d], dur)
			check(e.is_empty(), "%s %s: 유효 %s" % [k, d, _first3(e)])
		check(is_finite(float(res["bpm"])) and is_finite(float(res["offset"])) and is_finite(float(res["previewStart"])), k + ": 유한한 값")
	var odd: Dictionary = PBChartGenCore.analyze(tiny, 0.0)
	check(odd.has("charts"), "sample_rate 0이면 22050으로 봄")
	if _have_audio:
		var r48: Dictionary = PBChartGenCore.analyze(_samples("a48k"), 48000.0)
		check(absf(float(r48["bpm"]) - 120.0) / 120.0 < 0.02, "48 kHz 입력: BPM %s" % r48["bpm"])


# ================================================================ 실행 시간 (4분 곡)
func test_runtime() -> void:
	if not _have_audio:
		return
	section("실행 시간")
	var x: PackedFloat32Array = _samples("a240")
	var t0: int = Time.get_ticks_msec()
	var r: Dictionary = PBChartGenCore.analyze(x, SR)
	var ms22: int = Time.get_ticks_msec() - t0
	log_line("4분 곡 분석 @22.05 kHz: %d ms" % ms22)
	check(ms22 <= 20000, "4분 곡 분석 @22.05 kHz %d ms <= 20000 ms" % ms22)
	check(absf(float(r["bpm"]) - 120.0) / 120.0 < 0.02, "4분 곡 BPM %s" % r["bpm"])
	var x44: PackedFloat32Array = PBChartGenCore.resample(x, SR, 44100.0)   # 올려 만든 44.1 kHz 입력
	t0 = Time.get_ticks_msec()
	var r44: Dictionary = PBChartGenCore.analyze(x44, 44100.0)
	var ms44: int = Time.get_ticks_msec() - t0
	log_line("4분 곡 분석 @44.1 kHz(리샘플 포함): %d ms" % ms44)
	check(ms44 <= 20000, "4분 곡 분석 @44.1 kHz(리샘플 포함) %d ms <= 20000 ms" % ms44)
	check(absf(float(r44["bpm"]) - 120.0) / 120.0 < 0.02, "4분 곡 @44.1 kHz BPM %s" % r44["bpm"])


# ================================================================ validate_chart 단위 검사
func test_validate_chart() -> void:
	section("validate_chart")
	var ok_chart: Dictionary = {"version": 1, "difficulty": "normal", "level": 10, "notes": [
		{"t": 2.0, "lane": 0, "type": "tap"}, {"t": 2.0, "lane": 3, "type": "tap"},
		{"t": 3.0, "lane": 1, "type": "hold", "dur": 1.0}, {"t": 3.5, "lane": 4, "type": "flick"},
		{"t": 4.5, "lane": 1, "type": "tap"}]}
	var r: Dictionary = PBChartGenCore.validate_chart(ok_chart, 10.0)
	check_eq(r, {"ok": true, "errors": []}, "올바른 채보 → {ok: true, errors: []}")
	check_eq(independent_validate(ok_chart, 10.0), [], "독립 검사기도 통과")
	check_eq(PBChartGenCore.validate_chart({"difficulty": "insane", "notes": []}, 10.0)["errors"], ["unknown difficulty"], "모르는 난이도")
	check_eq(PBChartGenCore.validate_chart({"notes": []}, 10.0)["ok"], false, "난이도 없음")
	var bad: Array = [
		["easy", [{"t": 2.0, "lane": 0, "type": "tap"}, {"t": 2.0, "lane": 4, "type": "tap"}], "chordsize@2"],
		["normal", [{"t": 2.0, "lane": 0, "type": "tap"}, {"t": 2.0, "lane": 4, "type": "tap"}, {"t": 2.0, "lane": 5, "type": "tap"}], "chordsize@2"],
		["normal", [{"t": 2.0, "lane": 0, "type": "tap"}, {"t": 2.0, "lane": 1, "type": "tap"}], "chordhand@2"],
		["normal", [{"t": 2.0, "lane": 0, "type": "tap"}, {"t": 2.1, "lane": 0, "type": "tap"}], "jack@2.1 lane0 gap0.100"],
		["normal", [{"t": 2.0, "lane": 0, "type": "flick"}, {"t": 2.2, "lane": 0, "type": "tap"}], "flickgap@2.2"],
		["normal", [{"t": 3.0, "lane": 0, "type": "tap"}, {"t": 2.0, "lane": 4, "type": "tap"}], "unsorted@1"],
		["normal", [{"t": 2.0, "lane": 6, "type": "tap"}], "lane@0"],
		["normal", [{"t": 2.0, "lane": 1.5, "type": "tap"}], "lane@0"],
		["normal", [{"t": 2.0, "lane": 1, "type": "slide"}], "type@0"],
		["normal", [{"t": 2.0, "lane": 1, "type": "hold", "dur": 0.2}], "holddur@0"],
		["normal", [{"t": 2.0, "lane": 1, "type": "hold", "dur": 4.5}], "holddur@0"],
		["normal", [{"t": 1.0, "lane": 1, "type": "tap"}], "leadin@0"],
		["normal", [{"t": 9.5, "lane": 1, "type": "hold", "dur": 1.0}], "pastend@0"],
		["normal", [{"t": 2.0, "lane": 1, "type": "hold", "dur": 1.0}, {"t": 2.5, "lane": 2, "type": "tap"}], "holdhand@2.5"],
		["normal", [{"t": 2.0, "lane": 1, "type": "hold", "dur": 1.0}, {"t": 2.5, "lane": 1, "type": "tap"}], "holdlane@2.5"],
		["normal", [{"t": 2.0, "lane": 1, "type": "hold", "dur": 1.0}, {"t": 2.5, "lane": 4, "type": "hold", "dur": 1.0}], "holdoverlap@2.5"],
	]
	for b: Array in bad:
		var ch: Dictionary = {"version": 1, "difficulty": b[0], "level": 5, "notes": b[1]}
		var res: Dictionary = PBChartGenCore.validate_chart(ch, 10.0)
		check(res["ok"] == false and (res["errors"] as Array).has(b[2]), "%s 검출 (%s)" % [b[2], str(res["errors"])])
		check(not independent_validate(ch, 10.0).is_empty(), "독립 검사기도 %s 경우 검출" % b[2])
	# 신뢰할 수 없는 입력에도 오류 없이 답함
	var junk: Dictionary = PBChartGenCore.validate_chart({"difficulty": "hard", "notes": "x"}, 10.0)
	check_eq(junk, {"ok": true, "errors": []}, "notes가 배열이 아니면 빈 채보로 봄")
	var junk2: Dictionary = PBChartGenCore.validate_chart({"difficulty": "hard", "notes": [5, {"t": "a"}]}, 10.0)
	check(junk2["ok"] == false, "노트가 사전이 아니거나 t가 수가 아니면 위반")


# ================================================================ 리터럴·V8 수학 함수
func test_literals_and_math() -> void:
	section("실수 리터럴·수학 함수")
	var txt: String = FileAccess.get_file_as_string(GOLDEN + "literals.json")
	if not check(not txt.is_empty(), "literals.json 있음"):
		return
	var lit: Dictionary = JSON.parse_string(txt)
	for f: String in ["chartgen_core.gd", "js_math.gd"]:
		var src: String = FileAccess.get_file_as_string("res://chartgen/" + f)
		var now: Array = literals_of(src)
		var want: Array = lit[f]["literals"]
		if not check_eq(now, want, f + ": 리터럴 목록이 literals.json과 같음(다르면 make-golden.js 다시 실행)"):
			continue
		var bits: PackedFloat64Array = Marshalls.base64_to_raw(lit[f]["bits"]).to_float64_array()
		var s: GDScript = GDScript.new()
		s.source_code = "extends RefCounted\nstatic func v() -> PackedFloat64Array:\n\treturn PackedFloat64Array([%s])\n" % ", ".join(PackedStringArray(now))
		if not check(s.reload() == OK, f + ": 리터럴 컴파일"):
			continue
		var got: PackedFloat64Array = s.call("v")
		var bad: Array[String] = []
		for i in got.size():
			if got[i] != bits[i]:
				bad.append(now[i])
		check(bad.is_empty(), "%s: 실수 리터럴 %d개가 정확한 float64로 읽힘 %s" % [f, now.size(), str(bad)])
	var m: Dictionary = lit["math"]
	for k: String in ["log", "exp", "sin", "cos", "pow"]:
		var xs: PackedFloat64Array = Marshalls.base64_to_raw(m[k]["x"]).to_float64_array()
		var ys: PackedFloat64Array = Marshalls.base64_to_raw(m[k]["y"]).to_float64_array()
		var es: PackedFloat64Array = Marshalls.base64_to_raw(m[k]["e"]).to_float64_array() if k == "pow" else PackedFloat64Array()
		var bad: int = 0
		for i in xs.size():
			var y: float
			match k:
				"log": y = JsMath.js_log(xs[i])
				"exp": y = JsMath.js_exp(xs[i])
				"sin": y = JsMath.js_sin(xs[i])
				"cos": y = JsMath.js_cos(xs[i])
				_: y = JsMath.js_pow(xs[i], es[i])
			if y != ys[i]:
				bad += 1
		check(bad == 0, "js_%s가 V8 Math.%s와 비트 일치 (%d개 중 %d개 다름)" % [k, k, xs.size(), bad])
	check_eq(PBChartGenCore.js_round(2.5), 3.0, "js_round(2.5) = 3")
	check_eq(PBChartGenCore.js_round(-2.5), -2.0, "js_round(-2.5) = -2 (+무한대 쪽)")
	check_eq(PBChartGenCore.js_round(-0.4), 0.0, "js_round(-0.4) = 0")


## make-golden.js literalsOf와 같은 규칙: 문자열을 지우고 '#' 뒤 주석을 뗀 뒤 소수점·지수 리터럴을 모아 정렬.
static func literals_of(src: String) -> Array:
	var re: RegEx = RegEx.create_from_string("(?<![\\w.])(\\d+\\.\\d+(?:e[-+]?\\d+)?|\\d+e[-+]?\\d+)(?![\\w.])")
	var strs: RegEx = RegEx.create_from_string("\"[^\"]*\"")
	var out: Array = []
	for line: String in src.split("\n"):
		var code: String = strs.sub(line, "\"\"", true)
		var h: int = code.find("#")
		if h >= 0:
			code = code.substr(0, h)
		for mm: RegExMatch in re.search_all(code):
			var s: String = mm.get_string(1)
			if not out.has(s):
				out.append(s)
	out.sort()
	return out


# ================================================================ PBChartGen (스레드 래퍼)
func test_wrapper_samples() -> void:
	if not _have_audio:
		return
	section("PBChartGen.generate_from_samples")
	var x: PackedFloat32Array = _samples("b30")
	var ref: Dictionary = PBChartGenCore.analyze(x, SR)
	var gen: PBChartGen = PBChartGen.new()
	var box: Dictionary = _watch(gen)
	gen.generate_from_samples(x, SR, {})
	check(gen.is_running(), "시작 직후 is_running")
	check(await wait_until(func() -> bool: return box["done"], 60.0), "끝남")
	check(box["finished"] != null and box["failed"] == null and not box["cancelled"], "finished만 나옴")
	check(deep_equal(box["finished"], ref), "결과가 PBChartGenCore.analyze와 같음")
	check(box["main"], "시그널이 모두 메인 스레드에서 나옴")
	_check_progress(box["progress"], "오디오 준비 중")
	check(not gen.is_running(), "끝난 뒤 is_running false")
	# 48 kHz 입력: 웹 prepare처럼 먼저 22050으로 리샘플, duration은 원본 길이
	var x48: PackedFloat32Array = _samples("a48k")
	var box2: Dictionary = _watch(gen)
	gen.generate_from_samples(x48, 48000.0, {"bpm": 120})
	check(await wait_until(func() -> bool: return box2["done"], 60.0), "48 kHz: 끝남")
	var an: Dictionary = box2["finished"] if box2["finished"] != null else {}
	var ref48: Dictionary = PBChartGenCore.analyze(PBChartGenCore.resample(x48, 48000.0, SR), SR, {"bpm": 120})
	ref48["duration"] = x48.size() / 48000.0
	check(deep_equal(an, ref48), "48 kHz: 리샘플 후 분석 결과와 같고 duration은 원본 길이(%s)" % an.get("duration"))


func test_wrapper_cancel_and_errors() -> void:
	if not _have_audio:
		return
	section("PBChartGen 취소·오류")
	var gen: PBChartGen = PBChartGen.new()
	var box: Dictionary = _watch(gen)
	gen.generate_from_samples(_samples("a240"), SR, {})
	check(await wait_until(func() -> bool: return (box["progress"] as Array).size() >= 3, 30.0), "진행률이 옴")
	var busy: Dictionary = {"msg": ""}
	gen.failed.connect(func(m: String) -> void: busy["msg"] = m, CONNECT_ONE_SHOT)
	gen.generate_from_samples(_samples("b30"), SR, {})
	await wait_frames(2)
	check_eq(busy["msg"], PBChartGen.ERR_BUSY, "작업 중 다시 부르면 failed(이미 생성 중)")
	box["failed"] = null
	box["done"] = false
	gen.cancel()
	check(await wait_until(func() -> bool: return box["done"], 30.0), "취소 뒤 멈춤")
	check(box["cancelled"] and box["finished"] == null and box["failed"] == null, "cancelled만 나오고 finished/failed 없음")
	var n_prog: int = (box["progress"] as Array).size()
	await wait_frames(5)
	check_eq((box["progress"] as Array).size(), n_prog, "취소 뒤 진행률 없음")
	check(not gen.is_running(), "취소 뒤 is_running false")
	# 같은 객체로 다시 생성
	var box2: Dictionary = _watch(gen)
	gen.generate_from_samples(_samples("b30"), SR, {})
	check(await wait_until(func() -> bool: return box2["done"], 60.0), "취소 뒤 다시 생성: 끝남")
	check(box2["finished"] != null, "취소 뒤 다시 생성: finished")
	# 빈 입력
	var box3: Dictionary = _watch(gen)
	gen.generate(null)
	check(await wait_until(func() -> bool: return box3["done"], 5.0), "음원 null: 끝남")
	check_eq(box3["failed"], "오디오 데이터가 비어 있습니다", "음원 null → 웹과 같은 오류 문구")
	var box4: Dictionary = _watch(gen)
	gen.generate_from_samples(PackedFloat32Array(), SR)
	check(await wait_until(func() -> bool: return box4["done"], 5.0), "빈 샘플: 끝남")
	check_eq(box4["failed"], "오디오 데이터가 비어 있습니다", "빈 샘플 → 같은 오류 문구")


func test_wrapper_decoder() -> void:
	if not _have_audio:
		return
	section("PBChartGen 디코더")
	var x: PackedFloat32Array = _samples("b30")
	var ref: Dictionary = PBChartGenCore.analyze(x, SR)
	var gen: PBChartGen = PBChartGen.new()
	# 주입한 가짜 디코더
	var calls: Dictionary = {"n": 0, "rate": 0}
	var fake: Callable = func(_s: AudioStream, rate: int, cb: Callable) -> Dictionary:
		calls["n"] = int(calls["n"]) + 1
		calls["rate"] = rate
		cb.call(0.5, "오디오 디코딩 중")
		return {"ok": true, "samples": x, "sampleRate": 22050, "duration": 30.0, "error": ""}
	var box: Dictionary = _watch(gen)
	gen.generate(AudioStreamWAV.new(), {"decoder": fake})
	check(await wait_until(func() -> bool: return box["done"], 60.0), "가짜 디코더: 끝남")
	check(int(calls["n"]) == 1 and int(calls["rate"]) == 22050, "디코더를 22050 Hz로 한 번 부름")
	check(deep_equal(box["finished"], ref), "가짜 디코더: 결과가 코어 분석과 같음")
	_check_progress(box["progress"], "오디오 디코딩 중")
	var dec_ok: bool = true
	for e: Array in box["progress"]:
		if e[1] == "오디오 디코딩 중" and float(e[0]) > PBChartGen.DECODE_SHARE + 1e-9:
			dec_ok = false
	check(dec_ok, "디코드 진행률은 0..%s 구간" % PBChartGen.DECODE_SHARE)
	# 디코드 실패 문구를 그대로 전달
	var box2: Dictionary = _watch(gen)
	gen.generate(AudioStreamWAV.new(), {"decoder": func(_s: AudioStream, _r: int, _cb: Callable) -> Dictionary:
		return {"ok": false, "samples": PackedFloat32Array(), "sampleRate": 22050, "duration": 0.0, "error": "지원하지 않는 형식이거나 손상된 파일이에요"}})
	check(await wait_until(func() -> bool: return box2["done"], 10.0), "디코드 실패: 끝남")
	check_eq(box2["failed"], "지원하지 않는 형식이거나 손상된 파일이에요", "디코드 실패 문구 전달")
	# 디코드 중 취소: on_progress가 true를 돌려줌
	var box3: Dictionary = _watch(gen)
	var slow: Callable = func(_s: AudioStream, _r: int, cb: Callable) -> Dictionary:
		for i in 2000:
			if bool(cb.call(minf(1.0, i / 2000.0), "오디오 디코딩 중")):
				return {"ok": false, "error": "취소했어요"}
			OS.delay_msec(5)
		return {"ok": true, "samples": x, "sampleRate": 22050, "duration": 30.0, "error": ""}
	gen.generate(AudioStreamWAV.new(), {"decoder": slow})
	check(await wait_until(func() -> bool: return (box3["progress"] as Array).size() >= 2, 10.0), "디코드 진행률이 옴")
	gen.cancel()
	check(await wait_until(func() -> bool: return box3["done"], 10.0), "디코드 중 취소: 멈춤")
	check(box3["cancelled"] and box3["finished"] == null and box3["failed"] == null, "디코드 중 취소: cancelled만")


func test_wrapper_real_decode() -> void:
	if not _have_audio:
		return
	section("PBChartGen 실제 디코드(WAV)")
	var dir: String = make_temp_dir("cg")
	var x: PackedFloat32Array = _samples("b30")
	var path: String = dir + "b30.wav"
	check(write_wav_mono16(path, x, 22050), "WAV 쓰기")
	var ld: Dictionary = PBAudioDecode.load_stream(path)
	if not check(bool(ld.get("ok", false)), "WAV 읽기 (%s)" % ld.get("error", "")):
		return
	var gen: PBChartGen = PBChartGen.new()
	var box: Dictionary = _watch(gen)
	gen.generate(ld["stream"], {})
	check(await wait_until(func() -> bool: return box["done"], 60.0), "끝남")
	var an: Dictionary = box["finished"] if box["finished"] != null else {}
	if not check(not an.is_empty(), "finished (%s)" % str(box["failed"])):
		return
	check(absf(float(an["bpm"]) - 174.0) / 174.0 < 0.02, "BPM %s ≈ 174" % an["bpm"])
	check(absf(float(an["duration"]) - 30.0) < 0.01, "duration %s ≈ 30" % an["duration"])
	for d: String in DIFFS:
		var e: Array = PBChartGenCore.validate_chart(an["charts"][d], float(an["duration"]))["errors"]
		check(e.is_empty(), "%s 채보 유효 %s" % [d, _first3(e)])
	_check_progress(box["progress"], "오디오 디코딩 중")
	# 4분 곡: 44.1 kHz WAV → 디코드 + 리샘플 + 분석 전체 시간
	var x44: PackedFloat32Array = PBChartGenCore.resample(_samples("a240"), SR, 44100.0)
	var p44: String = dir + "a240_44k.wav"
	check(write_wav_mono16(p44, x44, 44100), "4분 WAV 쓰기")
	var ld44: Dictionary = PBAudioDecode.load_stream(p44)
	if not check(bool(ld44.get("ok", false)), "4분 WAV 읽기"):
		return
	var box2: Dictionary = _watch(gen)
	var t0: int = Time.get_ticks_msec()
	gen.generate(ld44["stream"], {})
	check(await wait_until(func() -> bool: return box2["done"], 120.0), "4분 곡: 끝남")
	var ms: int = Time.get_ticks_msec() - t0
	log_line("4분 곡 PBChartGen.generate(44.1 kHz WAV, 디코드 포함): %d ms" % ms)
	var an2: Dictionary = box2["finished"] if box2["finished"] != null else {}
	check(not an2.is_empty() and absf(float(an2["bpm"]) - 120.0) / 120.0 < 0.02, "4분 곡: BPM %s" % an2.get("bpm"))
	check(ms <= 20000, "4분 곡 디코드+분석 %d ms <= 20000 ms" % ms)
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(p44)


func _watch(gen: PBChartGen) -> Dictionary:
	for s: String in ["progress", "finished", "failed", "cancelled"]:
		for c: Dictionary in gen.get_signal_connection_list(s):
			gen.disconnect(s, c["callable"])
	var box: Dictionary = {"progress": [], "finished": null, "failed": null, "cancelled": false, "done": false, "main": true}
	var main_id: int = OS.get_main_thread_id()
	gen.progress.connect(func(p: float, l: String) -> void:
		(box["progress"] as Array).append([p, l])
		if OS.get_thread_caller_id() != main_id:
			box["main"] = false)
	gen.finished.connect(func(a: Dictionary) -> void:
		box["finished"] = a
		box["done"] = true
		if OS.get_thread_caller_id() != main_id:
			box["main"] = false)
	gen.failed.connect(func(m: String) -> void:
		box["failed"] = m
		box["done"] = true)
	gen.cancelled.connect(func() -> void:
		box["cancelled"] = true
		box["done"] = true)
	return box


func _check_progress(prog: Array, first_label: String) -> void:
	var mono: bool = true
	var korean: bool = true
	for i in prog.size():
		if i > 0 and float(prog[i][0]) < float(prog[i - 1][0]):
			mono = false
		if not _has_hangul(String(prog[i][1])):
			korean = false
		if float(prog[i][0]) < 0.0 or float(prog[i][0]) > 1.0:
			mono = false
	check(prog.size() > 5 and mono, "진행률 %d번, 0..1에서 줄지 않음" % prog.size())
	check(korean, "진행률 문구가 한국어")
	check(not prog.is_empty() and prog[0][1] == first_label, "첫 단계 '%s'" % first_label)
	check(not prog.is_empty() and float(prog[-1][0]) == 1.0 and prog[-1][1] == "완료", "마지막은 (1, '완료')")
	var labels: Array = []
	for e: Array in prog:
		if not labels.has(e[1]):
			labels.append(e[1])
	for l: String in ["스펙트럼 분석 중", "온셋 검출 중", "템포 추정 중", "박자 정렬 중", "채보 생성 중 (EASY)", "채보 생성 중 (EXPERT)", "마무리 중"]:
		if not labels.has(l):
			fail("단계 '%s' 알림" % l, str(labels))
			return
	check(true, "웹과 같은 단계 이름이 모두 나옴")


# ================================================================ 도우미 (웹 테스트의 함수 포팅)
static func _hand(l: int) -> int:
	return 0 if l < 3 else 1


static func _has_hangul(s: String) -> bool:
	for i in s.length():
		var c: int = s.unicode_at(i)
		if c >= 0xAC00 and c <= 0xD7A3:
			return true
	return false


static func _first3(errs: Array) -> String:
	return "" if errs.is_empty() else "(%s)" % "; ".join(PackedStringArray(errs.slice(0, 3).map(func(e: Variant) -> String: return str(e))))


## SPEC 플레이 가능성 규칙의 독립 구현(웹 test/chartgen-test.js validate).
static func independent_validate(chart: Dictionary, duration: float) -> Array[String]:
	var errs: Array[String] = []
	var n: Array = chart.get("notes", [])
	var d: String = chart.get("difficulty", "")
	var EPS: float = 1e-4
	if not deep_equal(chart.get("version"), 1):
		errs.append("version")
	for i in n.size():
		var a: Dictionary = n[i]
		var t: Variant = a.get("t")
		if (typeof(t) != TYPE_FLOAT and typeof(t) != TYPE_INT) or not is_finite(float(t)):
			errs.append("t NaN")
			continue
		if i > 0 and float(a["t"]) < float(n[i - 1]["t"]):
			errs.append("unsorted at %d" % i)
		var lane: float = float(a.get("lane", -1))
		if not (lane >= 0.0 and lane <= 5.0 and floorf(lane) == lane):
			errs.append("bad lane %s" % lane)
		if not ["tap", "flick", "hold"].has(a.get("type")):
			errs.append("bad type %s" % a.get("type"))
		if a.get("type") == "hold" and not (float(a.get("dur", -1)) >= 0.4 - EPS and float(a.get("dur", -1)) <= 4.0 + EPS):
			errs.append("hold dur %s" % a.get("dur"))
		if a.get("type") != "hold" and a.has("dur"):
			errs.append("dur on non-hold")
		if float(a["t"]) < 1.5 - EPS:
			errs.append("note before 1.5s at %s" % a["t"])
		if float(a["t"]) + float(a.get("dur", 0.0)) > duration + EPS:
			errs.append("note past end")
	if not errs.is_empty():
		return errs
	var i: int = 0
	while i < n.size():
		var j: int = i
		while j < n.size() and absf(float(n[j]["t"]) - float(n[i]["t"])) < 0.001:
			j += 1
		var g: Array = n.slice(i, j)
		if d == "easy" and g.size() > 1:
			errs.append("easy chord at %s" % n[i]["t"])
		if g.size() > 2:
			errs.append(">2 simultaneous at %s" % n[i]["t"])
		if g.size() == 2 and _hand(int(g[0]["lane"])) == _hand(int(g[1]["lane"])):
			errs.append("chord same hand at %s" % n[i]["t"])
		if g.size() == 2 and int(g[0]["lane"]) == int(g[1]["lane"]):
			errs.append("chord same lane")
		i = j
	for L in 6:
		var ln: Array = n.filter(func(x: Dictionary) -> bool: return int(x["lane"]) == L)
		for k in range(1, ln.size()):
			var p: Dictionary = ln[k - 1]
			var q: Dictionary = ln[k]
			var end: float = float(p["t"]) + (float(p["dur"]) if p["type"] == "hold" else 0.0)
			if float(q["t"]) < end - EPS:
				errs.append("overlap lane %d at %s" % [L, q["t"]])
			elif float(q["t"]) - end < float(JACK.get(d, 0.0)) - EPS:
				errs.append("jack lane %d at %s gap %.3f" % [L, q["t"], float(q["t"]) - end])
			if p["type"] == "flick" and float(q["t"]) - float(p["t"]) < 0.25 - EPS:
				errs.append("note within 0.25s after flick at %s" % q["t"])
	for hi in n.size():
		var h: Dictionary = n[hi]
		if h["type"] != "hold":
			continue
		var ht: float = float(h["t"])
		var hd: float = float(h["dur"])
		for j in n.size():
			if j == hi:
				continue
			var x: Dictionary = n[j]
			var xt: float = float(x["t"])
			if xt < ht - EPS or xt > ht + hd + EPS:
				continue
			if _hand(int(x["lane"])) == _hand(int(h["lane"])):
				errs.append("same-hand note during hold at %s" % xt)
			if x["type"] == "hold":
				errs.append("overlapping holds at %s" % xt)
		var j2: int = hi + 1
		while j2 < n.size() and float(n[j2]["t"]) <= ht + hd:
			var cnt: int = 1
			var k: int = j2
			while k < n.size() and absf(float(n[k]["t"]) - float(n[j2]["t"])) < 0.001:
				cnt += 1
				k += 1
			if cnt > 2:
				errs.append(">2 simultaneous incl. hold at %s" % n[j2]["t"])
			j2 += 1
	return errs


static func nearest_err(times: PackedFloat64Array, t: float) -> float:
	var lo: int = 0
	var hi: int = times.size() - 1
	while lo < hi:
		var m: int = (lo + hi) >> 1
		if times[m] < t:
			lo = m + 1
		else:
			hi = m
	var best: float = absf(times[lo] - t)
	if lo > 0:
		best = minf(best, absf(times[lo - 1] - t))
	return best


static func median(a: Array) -> float:
	if a.is_empty():
		return NAN
	var b: Array = a.duplicate()
	b.sort()
	return float(b[b.size() >> 1])


## 손 분배, 같은 레인 연속, 빠른 같은 손 비율, 레인별 수, 한 손 단일 노트 최장 연속(웹 patternStats).
static func pattern_stats(notes: Array) -> Dictionary:
	var left: int = 0
	var rep: int = 0
	var fast: int = 0
	var fast_same: int = 0
	var cur_run: int = 1
	var max_run: int = 1
	var lanes: Array = [0, 0, 0, 0, 0, 0]
	var prev: Dictionary = {}
	for n: Dictionary in notes:
		var l: int = int(n["lane"])
		lanes[l] = int(lanes[l]) + 1
		if _hand(l) == 0:
			left += 1
		if not prev.is_empty() and float(n["t"]) > float(prev["t"]) + 0.001:
			if l == int(prev["lane"]):
				rep += 1
			if float(n["t"]) - float(prev["t"]) < 0.2:
				fast += 1
				if _hand(l) == _hand(int(prev["lane"])):
					fast_same += 1
					cur_run += 1
					max_run = maxi(max_run, cur_run)
				else:
					cur_run = 1
			else:
				cur_run = 1
		prev = n
	var nn: int = maxi(1, notes.size())
	return {"leftPct": 100.0 * left / nn, "repPct": 100.0 * rep / nn,
		"fastSamePct": (100.0 * fast_same / fast) if fast > 0 else 0.0, "maxFastRun": max_run,
		"lanes": lanes, "maxSingleRun": single_hand_run(notes)}


## 한 손 단일(코드 아닌) 노트의 최장 연속. 코드는 연속을 끊고, 다른 손 홀드가 걸린 동안(끝 + 0.08초까지)
## 그 반대 손으로 강제되는 노트는 예외(역시 연속을 끊음). (웹 singleHandRun)
static func single_hand_run(notes: Array) -> int:
	var cur_run: int = 0
	var max_run: int = 0
	var prev_hand: int = -1
	var hold_hand: int = -1
	var hold_end: float = -1.0
	var i: int = 0
	while i < notes.size():
		var j: int = i
		while j < notes.size() and absf(float(notes[j]["t"]) - float(notes[i]["t"])) < 0.001:
			j += 1
		var t: float = float(notes[i]["t"])
		if j - i > 1:
			cur_run = 0
			prev_hand = -1
		elif hold_hand >= 0 and t < hold_end + 0.08 and _hand(int(notes[i]["lane"])) != hold_hand:
			cur_run = 0
			prev_hand = -1
		else:
			var h: int = _hand(int(notes[i]["lane"]))
			if h == prev_hand:
				cur_run += 1
			else:
				cur_run = 1
				prev_hand = h
			max_run = maxi(max_run, cur_run)
		for k in range(i, j):
			if notes[k]["type"] == "hold":
				hold_hand = _hand(int(notes[k]["lane"]))
				hold_end = float(notes[k]["t"]) + float(notes[k]["dur"])
		i = j
	return max_run
