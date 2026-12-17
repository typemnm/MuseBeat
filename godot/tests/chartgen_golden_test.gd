extends "res://tests/test_base.gd"
## 채보 생성기 골든 비교: 같은 합성 음원(.f32)을 PBChartGenCore.analyze로 분석해 웹 구현(js/chartgen-core.js)의
## 결과(tests/golden/<이름>.json, tools/make-golden.js가 만듦)와 단계별로 비교한다.
##
## - 진행률(값·문구·순서), 온셋 수와 시각·세기·음높이·지속도, 템포·격자 내부값, 결과 bpm/bpmAuto/offset/
##   duration/previewStart는 float64 비트까지 같아야 한다(JSON의 base64 exact 필드와 비교).
## - 노트 t·dur는 웹이 소수 넷째 자리로 반올림한 값이라 round(x·1e4) 정수로 비교한다(정확히 같음을 뜻함).
##   lane·type·노트 수·level·difficulty·version도 정확히 같아야 한다.
## - JSON에만 있는 값(템포 후보 점수, 난이도별 info의 실수)은 Godot JSON 파서의 반올림 오차(수 ulp)만 허용:
##   상대 1e-12.
## .f32 원본 샘플은 git에 없다. 없으면 이 스위트를 건너뛰고 만드는 방법을 출력한다.

const GOLDEN: String = "res://tests/golden/"
const REL_JSON: float = 1e-12
const PERF_LIMIT_MS: int = 20000   # 4분 곡(a240) 분석 시간 목표

var _skip: bool = false


func before_all() -> void:
	timeout_sec = 900.0
	var missing: Array[String] = []
	for nm: String in ["a", "b", "c", "d", "b30", "a60", "b45", "silence20", "silence10", "tiny", "noise", "a48k", "a240"]:
		if not FileAccess.file_exists(GOLDEN + nm + ".f32"):
			missing.append(nm)
	if not missing.is_empty():
		_skip = true
		log_line("건너뜀: 골든 원본 샘플(tests/golden/*.f32)이 없습니다(%s). 저장소 루트에서 `node godot/tools/make-golden.js`를 실행해 만든 뒤 다시 실행하세요." % ", ".join(missing))


func test_track_a() -> void:
	_run_track("a")

func test_track_b() -> void:
	_run_track("b")

func test_track_c() -> void:
	_run_track("c")

func test_track_d() -> void:
	_run_track("d")

func test_track_b30() -> void:
	_run_track("b30")

func test_track_a60() -> void:
	_run_track("a60")

func test_track_b45() -> void:
	_run_track("b45")

func test_track_silence20() -> void:
	_run_track("silence20")

func test_track_silence10() -> void:
	_run_track("silence10")

func test_track_tiny() -> void:
	_run_track("tiny")

func test_track_noise() -> void:
	_run_track("noise")

func test_track_a48k() -> void:
	_run_track("a48k")

func test_track_a240() -> void:
	_run_track("a240")


# ---------------------------------------------------------------- 공통
static func load_golden(nm: String) -> Dictionary:
	var txt: String = FileAccess.get_file_as_string(GOLDEN + nm + ".json")
	if txt.is_empty():
		return {}
	var v: Variant = JSON.parse_string(txt)
	return v if typeof(v) == TYPE_DICTIONARY else {}


static func load_samples(nm: String) -> PackedFloat32Array:
	return FileAccess.get_file_as_bytes(GOLDEN + nm + ".f32").to_float32_array()


static func b64f64(s: String) -> PackedFloat64Array:
	return Marshalls.base64_to_raw(s).to_float64_array()


func _run_track(nm: String) -> void:
	if _skip:
		return
	section("골든 " + nm)
	var doc: Dictionary = load_golden(nm)
	if doc.is_empty():
		fail("골든 JSON 읽기", GOLDEN + nm + ".json")
		return
	var samples: PackedFloat32Array = load_samples(nm)
	if not check_eq(samples.size(), int(doc["samples"]), "샘플 수"):
		return
	var sr: float = float(doc["sampleRate"])
	var cases: Array = doc["cases"]
	for ci in cases.size():
		var cs: Dictionary = cases[ci]
		var want_opts: Dictionary = cs["opts"]
		var tag: String = "bpm %s" % _num(want_opts["bpm"]) if want_opts.has("bpm") else "자동"
		section("골든 %s (%s)" % [nm, tag])
		var box: Dictionary = {"p": [], "l": []}   # Packed 배열은 값 복사라 Array에 모은다
		var opts: Dictionary = {"on_progress": func(p: float, l: String) -> void:
			(box["p"] as Array).append(p)
			(box["l"] as Array).append(l)}
		if want_opts.has("bpm"):
			opts["bpm"] = want_opts["bpm"]
		var has_dbg: bool = cs.has("debug")
		if has_dbg:
			opts["debug"] = true
		var t0: int = Time.get_ticks_msec()
		var res: Dictionary = PBChartGenCore.analyze(samples, sr, opts)
		var ms: int = Time.get_ticks_msec() - t0
		log_line("%s (%s): %.1f초 음원, Godot %d ms (웹 Node %d ms)" % [nm, tag, samples.size() / sr, ms, int(cs["ms"])])
		var exact: Dictionary = cs["exact"]
		# 진행률
		var want_prog: Array = cs["progress"]
		var want_p: PackedFloat64Array = b64f64(exact["progress"])
		var labels: PackedStringArray = PackedStringArray()
		for e: Array in want_prog:
			labels.append(String(e[1]))
		_cmp_f64(PackedFloat64Array(box["p"]), want_p, "진행률 값 %d개" % want_p.size())
		check_eq(PackedStringArray(box["l"]), labels, "진행률 문구·순서")
		# 결과 스칼라
		var got_r: PackedFloat64Array = PackedFloat64Array([float(res.get("bpm", NAN)), float(res.get("bpmAuto", NAN)),
			float(res.get("offset", NAN)), float(res.get("duration", NAN)), float(res.get("previewStart", NAN))])
		_cmp_f64(got_r, b64f64(exact["result"]), "bpm·bpmAuto·offset·duration·previewStart (비트 일치)")
		check_eq(res.keys().filter(func(k: Variant) -> bool: return k != "debug"),
			["bpm", "bpmAuto", "offset", "duration", "previewStart", "charts"], "결과 키")
		if has_dbg:
			_cmp_debug(res.get("debug", {}), cs["debug"], exact)
		var want_an: Dictionary = cs["analysis"]
		for d: String in PBChartGenCore.DIFFS:
			_cmp_chart((res.get("charts", {}) as Dictionary).get(d, {}), want_an["charts"][d], d)
		if nm == "a240":
			log_line("성능: 4분(240초) 곡 분석 %d ms (목표 %d ms 이하)" % [ms, PERF_LIMIT_MS])
			check(ms <= PERF_LIMIT_MS, "4분 곡 분석 %d ms <= %d ms" % [ms, PERF_LIMIT_MS])


func _cmp_debug(got: Dictionary, want: Dictionary, exact: Dictionary) -> void:
	if not check(not got.is_empty(), "debug 결과 있음"):
		return
	var info: Array = got["onsetInfo"]
	var onsets: PackedFloat64Array = PackedFloat64Array(got["onsets"])
	var strength: PackedFloat64Array = PackedFloat64Array()
	var pitch: PackedFloat64Array = PackedFloat64Array()
	var sus8: PackedFloat64Array = PackedFloat64Array()
	for o: Dictionary in info:
		strength.append(float(o["strength"]))
		pitch.append(float(o["pitch"]))
		sus8.append(float(o["sus8"]))
	var want_on: PackedFloat64Array = b64f64(exact["onsets"])
	check_eq(onsets.size(), want_on.size(), "온셋 수")
	_cmp_f64(onsets, want_on, "온셋 시각")
	_cmp_f64(strength, b64f64(exact["strength"]), "온셋 세기")
	_cmp_f64(pitch, b64f64(exact["pitch"]), "온셋 음높이")
	_cmp_f64(sus8, b64f64(exact["sus8"]), "온셋 지속도(sus8)")
	var tp: Dictionary = got["tempo"]
	var gr: Dictionary = got["grid"]
	var sc: PackedFloat64Array = PackedFloat64Array([float(tp["bpm"]), float(tp["period"]), float(tp["phase"]),
		float(gr["T"]), float(gr["a"]), float(got["noteStart"]), float(got["noteEnd"]), float(got["activeDur"]),
		float(got["busy"]), float(got["rate"]), float(got["firstActive"]), float(got["lastActive"]), float(tp["autoBpm"])])
	_cmp_f64(sc, b64f64(exact["scalars"]), "템포(bpm·주기·위상)·격자(T·a)·노트 구간·busy·rate (비트 일치)")
	var wt: Dictionary = want["tempo"]
	check_eq(tp["rTest"], wt.get("rTest"), "템포 rTest")
	check_eq(tp["fitCount"], wt.get("fitCount"), "템포 fitCount")
	check_eq(tp["manual"], wt.get("manual"), "템포 manual")
	_cmp_json_num(tp["candidates"], wt["candidates"], "템포 후보(bpm·점수)")
	var wg: Dictionary = want["grid"]
	check_eq(gr["barPhase"], wg["barPhase"], "마디 위상(barPhase)")
	check_eq(gr["corrApplied"], wg["corrApplied"], "격자 보정(corrApplied)")
	_cmp_json_num(got["info"], want["info"], "난이도별 info(density·target·events·chords·holds·repaired·candidates)")


func _cmp_chart(got: Dictionary, want: Dictionary, d: String) -> void:
	check_eq(got.get("version"), want["version"], d + " version")
	check_eq(got.get("difficulty"), want["difficulty"], d + " difficulty")
	check_eq(got.get("level"), want["level"], d + " level")
	var gn: Array = got.get("notes", [])
	var wn: Array = want["notes"]
	check_eq(gn.size(), wn.size(), d + " 노트 수")
	var bad: int = 0
	var first: String = ""
	for i in maxi(gn.size(), wn.size()):
		var a: Array = _note_key(gn[i]) if i < gn.size() else []
		var b: Array = _note_key(wn[i]) if i < wn.size() else []
		if a != b:
			if bad == 0:
				first = "#%d: Godot %s, 웹 %s" % [i, str(a), str(b)]
			bad += 1
	if bad == 0:
		check(true, d + " 노트 전부 일치(t·lane·type·dur)")
	else:
		fail(d + " 노트 전부 일치(t·lane·type·dur)", "%d개 다름, 첫 차이 %s" % [bad, first])


## [t·1e4 정수, lane, type, dur·1e4 정수(없으면 -1), 키 목록]
static func _note_key(n: Dictionary) -> Array:
	var keys: Array = n.keys()
	keys.sort()
	return [int(roundf(float(n["t"]) * 1e4)), int(n["lane"]), String(n["type"]),
		int(roundf(float(n["dur"]) * 1e4)) if n.has("dur") else -1, keys]


func _cmp_f64(got: PackedFloat64Array, want: PackedFloat64Array, name: String) -> void:
	if got.size() != want.size():
		fail(name, "개수 Godot %d, 웹 %d" % [got.size(), want.size()])
		return
	var bad: int = 0
	var first: int = -1
	for i in got.size():
		if got[i] != want[i] and not (is_nan(got[i]) and is_nan(want[i])):
			if first < 0:
				first = i
			bad += 1
	if bad == 0:
		check(true, name)
	else:
		fail(name, "%d/%d개 다름, 첫 차이 #%d: Godot %s, 웹 %s (차 %s)" % [bad, got.size(), first,
			String.num(got[first], 17), String.num(want[first], 17), String.num_scientific(got[first] - want[first])])


## JSON에서 읽은 값과의 비교: 수는 상대 REL_JSON, 그 밖은 정확히.
func _cmp_json_num(got: Variant, want: Variant, name: String) -> void:
	var why: Array[String] = []
	_json_walk(got, want, "", why)
	if why.is_empty():
		check(true, name)
	else:
		fail(name, "%d곳 다름, 첫 차이 %s" % [why.size(), why[0]])


static func _json_walk(a: Variant, b: Variant, path: String, why: Array[String]) -> void:
	var ta: int = typeof(a)
	var tb: int = typeof(b)
	var an: bool = ta == TYPE_INT or ta == TYPE_FLOAT
	var bn: bool = tb == TYPE_INT or tb == TYPE_FLOAT
	if an and bn:
		var x: float = float(a)
		var y: float = float(b)
		if absf(x - y) > REL_JSON * maxf(1.0, absf(y)):
			why.append("%s: Godot %s, 웹 %s" % [path, String.num(x, 17), String.num(y, 17)])
		return
	if ta == TYPE_DICTIONARY and tb == TYPE_DICTIONARY:
		var da: Dictionary = a
		var db: Dictionary = b
		for k: Variant in db.keys():
			if not da.has(k):
				why.append("%s.%s 없음" % [path, str(k)])
			else:
				_json_walk(da[k], db[k], "%s.%s" % [path, str(k)], why)
		for k: Variant in da.keys():
			if not db.has(k):
				why.append("%s.%s 남음" % [path, str(k)])
		return
	if ta == TYPE_ARRAY and tb == TYPE_ARRAY:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			why.append("%s 길이 Godot %d, 웹 %d" % [path, aa.size(), ab.size()])
			return
		for i in aa.size():
			_json_walk(aa[i], ab[i], "%s[%d]" % [path, i], why)
		return
	if not deep_equal(a, b):
		why.append("%s: Godot %s, 웹 %s" % [path, str(a), str(b)])


static func _num(v: Variant) -> String:
	var f: float = float(v)
	return str(int(f)) if f == floorf(f) else String.num(f, 6)
