extends "res://tests/test_base.gd"
## CORE: PBChartFile — 신뢰할 수 없는 입력에 대한 견고함(퍼징, 깊은 중첩, 큰 입력), 내보내기, 파일 읽기.
## 웹과 같은 결과인지는 core_web_parity_test.gd가 본다.

var _base: Dictionary = {}
var _base_text: String = ""


func before_all() -> void:
	_base = _make_export_obj(30)
	_base_text = JSON.stringify(_base)


func _make_export_obj(per_chart: int) -> Dictionary:
	var charts: Dictionary = {}
	var lv: int = 5
	for d: String in PBUtil.DIFFS:
		var notes: Array = []
		for i in per_chart:
			var t: float = 2.0 + i * 0.25
			match i % 5:
				3:
					notes.append({"t": t, "lane": i % 6, "type": "hold", "dur": 0.5})
				4:
					notes.append({"t": t, "lane": (i + 3) % 6, "type": "flick"})
				_:
					notes.append({"t": t, "lane": i % 6, "type": "tap"})
		charts[d] = {"version": 1, "difficulty": d, "level": lv, "notes": notes}
		lv += 6
	var an: Dictionary = {"bpm": 128.0, "bpmAuto": 128.0, "offset": 0.12, "duration": 60.0, "previewStart": 20.0, "charts": charts}
	return PBChartFile.make_export({"title": "제목", "artist": "가수", "duration": 60.0, "bpmOverride": null, "offsetMs": 0}, an)


func _valid_result_shape(r: Variant) -> bool:
	if not (r is Dictionary):
		return false
	var d: Dictionary = r
	if typeof(d.get("ok")) != TYPE_BOOL:
		return false
	if bool(d["ok"]):
		return d.get("analysis") is Dictionary and PBUtil.is_num(d.get("fileDuration"))
	return typeof(d.get("error")) == TYPE_STRING and not String(d["error"]).is_empty()


func test_basic() -> void:
	section("기본")
	var r: Dictionary = PBChartFile.parse(_base_text, 60.0)
	check(bool(r["ok"]), "정상 파일")
	if bool(r["ok"]):
		var an: Dictionary = r["analysis"]
		check_eq(an.keys(), ["bpm", "offset", "duration", "previewStart", "charts", "bpmAuto"], "다시 조립한 analysis 키")
		check_eq(an["charts"]["hard"].keys(), ["version", "difficulty", "level", "notes"], "차트 키")
		var hold: Dictionary = an["charts"]["easy"]["notes"][3]
		check_eq(hold, {"t": 2.75, "lane": 3, "type": "hold", "dur": 0.5}, "hold 노트")
		check_eq(typeof(hold["lane"]), TYPE_INT, "lane은 int")
		check_eq(typeof(an["charts"]["easy"]["level"]), TYPE_INT, "정수 레벨은 int")
		check_eq(r["fileDuration"], 60.0, "fileDuration")
	var r2: Dictionary = PBChartFile.parse(_base_text, NAN)
	check(bool(r2["ok"]) and r2["analysis"]["duration"] == 60.0, "곡 길이 NaN → 파일의 duration")
	var r3: Dictionary = PBChartFile.parse(_base_text, INF)
	check(bool(r3["ok"]) and r3["analysis"]["duration"] == 60.0, "곡 길이 Infinity → 파일의 duration")
	var r4: Dictionary = PBChartFile.parse(_base_text, 62.0)
	check(bool(r4["ok"]) and r4["analysis"]["duration"] == 62.0 and r4["fileDuration"] == 60.0, "곡 길이가 다르면 analysis.duration은 곡 길이, fileDuration은 파일 값")


func test_hostile_input() -> void:
	section("깊은 중첩·이상한 텍스트")
	var deep: String = "[".repeat(200000) + "]".repeat(200000)
	check_eq(PBChartFile.parse(deep, 60.0), {"ok": false, "error": "JSON 형식이 아니에요"}, "20만 단계 배열 중첩 → JSON 오류(멈추지 않음)")
	var deep_obj: String = "{\"a\":".repeat(100000) + "1" + "}".repeat(100000)
	check_eq(PBChartFile.parse(deep_obj, 60.0), {"ok": false, "error": "JSON 형식이 아니에요"}, "10만 단계 객체 중첩")
	var junk_deep: String = _base_text.replace("{\"format\"", "{\"junk\":" + "[".repeat(5000) + "]".repeat(5000) + ",\"format\"")
	check(_valid_result_shape(PBChartFile.parse(junk_deep, 60.0)), "모르는 키 안의 깊은 중첩도 결과 모양이 올바름")
	var unterminated: String = "{\"format\":\"" + "x".repeat(100000)
	check_eq(PBChartFile.parse(unterminated, 60.0)["error"], "JSON 형식이 아니에요", "끝나지 않는 긴 문자열")
	var backslashes: String = "\"" + "\\".repeat(99999) + "\""
	check_eq(PBChartFile.parse(backslashes, 60.0)["error"], "JSON 형식이 아니에요", "역슬래시 99999개")
	check_eq(PBChartFile.parse("\"" + "\\\\".repeat(50000) + "\"", 60.0)["error"], "PRISMA BEAT 채보 파일이 아니에요", "올바른 이스케이프 10만 자 문자열")
	var big_num: String = _base_text.replace("\"t\":2.0,", "\"t\":" + "9".repeat(400) + ",", )
	check_eq(PBChartFile.parse(big_num, 60.0)["error"], "EASY 채보 1번째 노트: 시각(t)이 올바르지 않아요", "400자리 수(→ Infinity)")
	var tiny: String = _base_text.replace("\"t\":2.0,", "\"t\":1e-400,")
	check(bool(PBChartFile.parse(tiny, 60.0)["ok"]), "1e-400(→ 0)은 올바른 시각")
	var lane_float: String = _base_text.replace("\"lane\":1,", "\"lane\":1.0000000000000002,")
	check_eq(PBChartFile.parse(lane_float, 60.0)["error"], "EASY 채보 2번째 노트: 레인 번호가 올바르지 않아요 (0~5)", "정수가 아닌 레인(1.0000000000000002)")
	var lane_exp: String = _base_text.replace("\"lane\":1,", "\"lane\":1e0,")
	check(bool(PBChartFile.parse(lane_exp, 60.0)["ok"]), "1e0은 정수 레인")
	check(_valid_result_shape(PBChartFile.parse("\uFFFF\uD7FF", 60.0)), "이상한 유니코드")
	check_eq(PBChartFile.parse("", 60.0)["error"], "JSON 형식이 아니에요", "빈 텍스트")


func test_fuzz_text() -> void:
	section("퍼징: 텍스트 변형")
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20261217
	var alphabet: String = "{}[],:\"0123456789.eE-+ ntrufalsex\\/\t\n가"
	var bad_shape: int = 0
	var ok_count: int = 0
	var n: int = 1500
	var short_text: String = JSON.stringify(_make_export_obj(3))
	for i in n:
		var s: String = short_text
		var edits: int = rng.randi_range(1, 4)
		for e in edits:
			var pos: int = rng.randi_range(0, s.length())
			match rng.randi_range(0, 3):
				0:
					s = s.substr(0, pos) + s.substr(pos + 1)
				1:
					s = s.substr(0, pos) + alphabet[rng.randi_range(0, alphabet.length() - 1)] + s.substr(pos)
				2:
					s = s.substr(0, pos) + s.substr(rng.randi_range(0, s.length()))
				3:
					var a: int = rng.randi_range(0, s.length() - 1)
					s = s.substr(0, pos) + s.substr(a, rng.randi_range(1, 20)) + s.substr(pos)
		var r: Variant = PBChartFile.parse(s, 1.0 + rng.randf() * 80.0)
		if not _valid_result_shape(r):
			bad_shape += 1
		elif bool(r["ok"]):
			ok_count += 1
			if not _check_rebuilt(r["analysis"]):
				bad_shape += 1
	check_eq(bad_shape, 0, "변형 %d개 모두 멈추지 않고 올바른 모양의 결과 (성공 %d개는 검증 규칙을 지킴)" % [n, ok_count])


func test_fuzz_types() -> void:
	section("퍼징: 값 타입 바꾸기")
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7
	var weird: Array = [null, true, false, 0, -1, 1.5, 6, 1e308, -1e308, "", "tap", "1", [], {}, [1, 2], {"t": 1}, 20000, 100.0001]
	var bad_shape: int = 0
	var n: int = 600
	for i in n:
		var obj: Dictionary = _make_export_obj(3)
		for k in rng.randi_range(1, 3):
			var paths: Array = []
			_collect_paths(obj, [], paths)
			var p: Array = paths[rng.randi_range(0, paths.size() - 1)]
			_set_path(obj, p, weird[rng.randi_range(0, weird.size() - 1)])
		var text: String = JSON.stringify(obj).replace("1e+308", "1e999") if rng.randf() < 0.2 else JSON.stringify(obj)
		var r: Variant = PBChartFile.parse(text, 60.0)
		if not _valid_result_shape(r) or (bool(r["ok"]) and not _check_rebuilt(r["analysis"])):
			bad_shape += 1
	check_eq(bad_shape, 0, "타입을 무작위로 바꾼 %d개 모두 올바른 모양의 결과" % n)


## 성공한 결과가 검증 규칙을 지키는지(다시 조립된 필드만, 타입·범위)
func _check_rebuilt(an: Dictionary) -> bool:
	if an.keys().any(func(k: Variant) -> bool: return not (k in ["bpm", "offset", "duration", "previewStart", "charts", "bpmAuto"])):
		return false
	for k: String in ["bpm", "offset", "duration", "previewStart"]:
		if not PBUtil.is_num(an[k]):
			return false
	var limit: float = float(an["duration"]) + 1.0
	for d: String in PBUtil.DIFFS:
		var c: Dictionary = an["charts"][d]
		var prev: float = -INF
		for note: Dictionary in c["notes"]:
			var t: float = note["t"]
			if typeof(note["lane"]) != TYPE_INT or int(note["lane"]) < 0 or int(note["lane"]) > 5 or t < prev or t < 0.0 or t > limit:
				return false
			prev = t
			if note["type"] == "hold":
				if note.size() != 4 or float(note["dur"]) <= 0.0 or t + float(note["dur"]) > limit:
					return false
			elif note.size() != 3 or not (note["type"] in ["tap", "flick"]):
				return false
	return true


func _collect_paths(v: Variant, path: Array, out: Array) -> void:
	if v is Dictionary:
		for k: Variant in v:
			var p: Array = path + [k]
			out.append(p)
			_collect_paths(v[k], p, out)
	elif v is Array:
		for i in (v as Array).size():
			var p: Array = path + [i]
			out.append(p)
			_collect_paths(v[i], p, out)


func _set_path(root_v: Variant, path: Array, value: Variant) -> void:
	var cur: Variant = root_v
	for i in path.size() - 1:
		cur = cur[path[i]]
	cur[path[path.size() - 1]] = value


func test_full_size_performance() -> void:
	section("최대 크기(4 × 20,000 노트)")
	var obj: Dictionary = _make_export_obj(20000)
	obj["analysis"]["duration"] = 6000.0
	var text: String = PBChartFile.to_text(obj)
	log_line("텍스트 %.2f MB" % (text.length() / 1048576.0))
	check(text.length() <= PBChartFile.MAX_BYTES, "5MB 안")
	var t0: int = Time.get_ticks_usec()
	var r: Dictionary = PBChartFile.parse(text, 6000.0)
	var ms: float = (Time.get_ticks_usec() - t0) / 1000.0
	log_line("parse 시간 %.0f ms" % ms)
	check(bool(r["ok"]), "8만 노트 파일을 가져온다 (%.0f ms)" % ms)
	check(ms < 3000.0, "3초 안 (%.0f ms)" % ms)


func test_make_export() -> void:
	section("make_export")
	var an: Dictionary = {"bpm": 120.0, "duration": NAN, "offset": INF, "previewStart": 1.0, "charts": {"easy": {"notes": [{"t": NAN}]}}}
	var ex: Dictionary = PBChartFile.make_export({"title": "T", "artist": "A", "duration": NAN, "bpmOverride": 120.0, "offsetMs": -5}, an)
	check_eq(ex["duration"], 0.0, "duration: meta·analysis 둘 다 NaN → 0")
	check_eq(ex["analysis"]["duration"], null, "analysis 안의 NaN → null (웹 JSON.stringify와 같은 파일 내용)")
	check_eq(ex["analysis"]["offset"], null, "Infinity → null")
	check_eq(ex["analysis"]["charts"]["easy"]["notes"][0]["t"], null, "깊은 곳의 NaN도 null")
	check_eq(ex["bpmOverride"], 120.0, "bpmOverride 유지")
	check_eq(ex["offsetMs"], -5, "offsetMs 유지")
	check(is_nan(float(an["duration"])), "넘겨준 analysis는 바꾸지 않는다")
	var text: String = PBChartFile.to_text(ex)
	check(not text.contains("nan") and not text.contains("inf"), "텍스트에 nan/inf가 없다")
	check(JSON.parse_string(text) is Dictionary, "올바른 JSON")
	check_eq(PBChartFile.make_export({}, {})["analysis"], null, "빈 analysis → null")
	check_eq(PBChartFile.make_export({"title": StringName("sn")}, {})["title"], "sn", "StringName 제목")


func test_file_name() -> void:
	section("file_name")
	check_eq(PBChartFile.file_name("Title", "Artist"), "Artist - Title.pbchart.json", "기본")
	check_eq(PBChartFile.file_name("", ""), "제목 없음.pbchart.json", "빈 제목")
	var emoji: String = "a".repeat(119) + "🎵"
	check_eq(PBChartFile.file_name(emoji, ""), "a".repeat(119) + ".pbchart.json", "120 UTF-16 단위에서 자를 때 서로게이트 쌍을 가르지 않는다")
	check_eq(PBChartFile.file_name("con:tent", "a/b"), "a_b - con_tent.pbchart.json", "금지 문자")
	var fname: String = PBChartFile.file_name("a/b:c*?\"<x>|", " Art\\ist\n ")
	check(PBUtil.regex("[\\\\/:*?\"<>|\\n]").search(fname.trim_suffix(".pbchart.json")) == null, "웹 테스트와 같은 금지 문자 검사")


func test_read_file() -> void:
	section("read_file / parse_file")
	var dir: String = make_temp_dir("files")
	var bom_path: String = dir + "bom.pbchart.json"
	var f: FileAccess = FileAccess.open(bom_path, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0xEF, 0xBB, 0xBF]) + _base_text.to_utf8_buffer())
	f.close()
	check(bool(PBChartFile.parse_file(bom_path, 60.0)["ok"]), "BOM이 있는 UTF-8 파일(웹 File.text()처럼 BOM을 버림)")
	check_eq(PBChartFile.parse_file(dir + "none.json", 60.0), {"ok": false, "error": "파일을 읽을 수 없어요"}, "없는 파일")
	var bin_path: String = dir + "bin.pbchart.json"
	f = FileAccess.open(bin_path, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0x7B, 0xFF, 0xFE, 0x00, 0x7D]))
	f.close()
	check_eq(PBChartFile.parse_file(bin_path, 60.0), {"ok": false, "error": "파일을 읽을 수 없어요"}, "UTF-8이 아닌 파일(오류 출력 없음)")
	var huge_path: String = dir + "huge.pbchart.json"
	f = FileAccess.open(huge_path, FileAccess.WRITE)
	var chunk: PackedByteArray = PackedByteArray()
	chunk.resize(1024 * 1024)
	chunk.fill(0x20)
	for i in 16:
		f.store_buffer(chunk)
	f.close()
	check_eq(PBChartFile.parse_file(huge_path, 60.0), {"ok": false, "error": "파일이 너무 커요 (5MB 이하만 가져올 수 있어요)"}, "16MB 파일은 읽기 전에 거절")
	var mid_path: String = dir + "mid.pbchart.json"
	f = FileAccess.open(mid_path, FileAccess.WRITE)
	f.store_string("{\"pad\":\"" + "가".repeat(2 * 1024 * 1024) + "\"}")
	f.close()
	check_eq(PBChartFile.parse_file(mid_path, 60.0)["error"], "PRISMA BEAT 채보 파일이 아니에요", "6MB 바이트지만 2M 글자(웹 기준 5MB 이하)는 크기 오류가 아님")
