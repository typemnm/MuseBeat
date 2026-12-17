extends "res://tests/test_base.gd"
## CORE: 웹 구현(js/core.js)과 같은 입력 → 같은 결과인지. 기준 데이터는 tests/core_fixtures/make-fixtures.js가
## 웹 코드를 Node로 직접 실행해 만든 web_cases.json(입력·웹 결과 쌍)과 web_export.pbchart.json(웹이 내보낸 채보 파일).
## node가 있으면 Godot이 내보낸 채보 파일을 웹 parseChartFile로 읽어 보는 역방향 확인도 한다.

const FIXTURES := "res://tests/core_fixtures/"

var cases: Dictionary = {}


func before_all() -> void:
	var text: String = FileAccess.get_file_as_string(FIXTURES + "web_cases.json")
	var j: JSON = JSON.new()
	if j.parse(text) != OK or not (j.data is Dictionary):
		fail("web_cases.json을 읽지 못함", j.get_error_message())
		return
	cases = j.data


## {"$num":"NaN"} 같은 표기를 실제 값으로
func _dec(v: Variant) -> Variant:
	if v is Dictionary:
		var d: Dictionary = v
		if d.has("$num"):
			match String(d["$num"]):
				"NaN":
					return NAN
				"Infinity":
					return INF
				"-Infinity":
					return -INF
		if d.has("$undef"):
			return null
		if d.has("$f64"):
			var arr: PackedFloat64Array = Marshalls.base64_to_raw(String(d["$f64"])).to_float64_array()
			if d.has("$one"):
				return arr[0]
			return Array(arr)
		var o: Dictionary = {}
		for k: Variant in d:
			o[k] = _dec(d[k])
		return o
	if v is Array:
		var a: Array = []
		for x: Variant in v:
			a.append(_dec(x))
		return a
	return v


## 수는 상대 1e-12 안이면 같다고 보는 깊은 비교(Godot의 JSON 수 읽기가 마지막 자리 1ulp쯤 다를 수 있어서)
func _approx(a: Variant, b: Variant) -> bool:
	var ta: int = typeof(a)
	var tb: int = typeof(b)
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT):
		var x: float = float(a)
		var y: float = float(b)
		if is_nan(x) or is_nan(y):
			return is_nan(x) and is_nan(y)
		return x == y or absf(x - y) <= 1e-12 * maxf(absf(x), absf(y))
	if ta == TYPE_DICTIONARY and tb == TYPE_DICTIONARY:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da:
			if not db.has(k) or not _approx(da[k], db[k]):
				return false
		return true
	if ta == TYPE_ARRAY and tb == TYPE_ARRAY:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return false
		for i in aa.size():
			if not _approx(aa[i], ab[i]):
				return false
		return true
	return deep_equal(a, b)


func _lanes_are_int(analysis: Dictionary) -> bool:
	for d: String in PBUtil.DIFFS:
		for n: Dictionary in analysis["charts"][d]["notes"]:
			if typeof(n["lane"]) != TYPE_INT:
				return false
	return true


func test_parse_chart_file() -> void:
	section("parseChartFile 동등성")
	var list: Array = cases.get("parseChartFile", [])
	check(list.size() >= 150, "케이스 %d개" % list.size())
	for c: Dictionary in list:
		var label: String = c["label"]
		var dur: float = float(_dec(c["songDuration"]))
		var exp: Dictionary = c["expected"]
		var got: Dictionary = PBChartFile.parse(String(c["text"]), dur)
		if bool(exp["ok"]):
			var ok: bool = bool(got.get("ok")) and _approx(got.get("analysis"), exp["analysis"]) and _approx(got.get("fileDuration"), exp["fileDuration"])
			if ok:
				ok = _lanes_are_int(got["analysis"])
			check(ok, "%s → ok, 같은 analysis" % label)
			if not ok:
				log_line("got " + PBUtil.to_json(got).left(400))
				log_line("exp " + PBUtil.to_json(exp).left(400))
		else:
			check_eq(got, exp, "%s → %s" % [label, exp["error"]])


func test_generated_cases() -> void:
	section("parseChartFile 동등성(큰 입력)")
	var dur: float = float(cases.get("fileDuration", 0.0))
	for g: Dictionary in cases.get("generated", []):
		var n: int = int(g["n"])
		var text: String
		if g["gen"] == "manyNotes":
			var parts: PackedStringArray = PackedStringArray()
			for i in n:
				parts.append("{\"t\":2,\"lane\":%d,\"type\":\"tap\"}" % (i % 6))
			text = String(g["template"]).replace("@@NOTES@@", "[" + ",".join(parts) + "]")
		else:
			text = "{\"pad\":\"" + "x".repeat(n) + "\"}"
		check_eq(text.length(), int(g["length"]), "%s(%d) 텍스트 길이가 웹과 같음" % [g["gen"], n])
		var t0: int = Time.get_ticks_msec()
		var got: Dictionary = PBChartFile.parse(text, dur)
		var ms: int = Time.get_ticks_msec() - t0
		var exp: Dictionary = g["expected"]
		if bool(exp["ok"]):
			var counts: Array = []
			if bool(got.get("ok")):
				for d: String in PBUtil.DIFFS:
					counts.append(got["analysis"]["charts"][d]["notes"].size())
			check_eq(counts, exp["counts"], "%s(%d) → ok, 노트 수 같음 (%d ms)" % [g["gen"], n, ms])
		else:
			check_eq(got, exp, "%s(%d) → %s (%d ms)" % [g["gen"], n, exp["error"], ms])


func test_small_functions() -> void:
	section("formatBpm / isValidBpm")
	for c: Dictionary in cases.get("formatBpm", []):
		check_eq(PBUtil.format_bpm(_dec(c["input"])), c["expected"], "formatBpm(%s)" % JSON.stringify(c["input"]))
	for c: Dictionary in cases.get("isValidBpm", []):
		check_eq(PBUtil.is_valid_bpm(_dec(c["input"])), c["expected"], "isValidBpm(%s)" % JSON.stringify(c["input"]))
	section("parseFileName")
	for c: Dictionary in cases.get("parseFileName", []):
		var input: String = c["input"]
		if input.contains("/") or input.contains("\\"):
			continue  # 경로가 든 이름은 Godot에서 파일 이름만 본다(웹 File.name에는 경로가 없음) — core_util_test 참고
		check_eq(PBUtil.parse_file_name(input), c["expected"], "parseFileName(%s)" % JSON.stringify(input))
	section("chartFileName")
	for c: Dictionary in cases.get("chartFileName", []):
		check_eq(PBChartFile.file_name(c["title"], c["artist"]), c["expected"], "chartFileName(%s, %s)" % [JSON.stringify(c["title"]), JSON.stringify(c["artist"])])
	section("calibrateOffset")
	for c: Dictionary in cases.get("calibrateOffset", []):
		var taps: Variant = _dec(c["taps"])
		var clicks: Variant = _dec(c["clicks"])
		if not (taps is Array) or not (clicks is Array):
			continue  # Godot 시그니처는 Array만 받는다(웹에서는 배열이 아니면 null)
		var got: Variant = PBCalib.calibrate_offset(taps, clicks, _dec(c["opts"]))
		check_eq(got, c["expected"], "calibrateOffset: %s" % c["label"])
	section("makeChartExport")
	var i: int = 0
	for c: Dictionary in cases.get("makeChartExport", []):
		i += 1
		var got: Dictionary = PBChartFile.make_export(_dec(c["meta"]), _dec(c["analysis"]))
		# 파일에 쓰이는 모양으로 비교(웹 JSON.stringify는 NaN을 null로 쓴다)
		var exp: Variant = PBUtil.json_safe(_dec(c["expected"]))
		check(_approx(PBUtil.json_safe(got), exp), "makeChartExport 케이스 %d" % i)
		var back: Dictionary = JSON.parse_string(PBChartFile.to_text(got))
		check_eq(back.keys(), (exp as Dictionary).keys(), "makeChartExport 케이스 %d: 파일의 키 순서가 웹과 같음" % i)
		check(_approx(back, exp), "makeChartExport 케이스 %d: 파일 내용(JSON 왕복)이 웹과 같음" % i)


func test_web_export_round_trip() -> void:
	section("웹 → Godot")
	var text: String = FileAccess.get_file_as_string(FIXTURES + "web_export.pbchart.json")
	var file_dur: float = float(cases.get("fileDuration", 0.0))
	var r: Dictionary = PBChartFile.parse(text, file_dur)
	check(bool(r.get("ok")), "웹이 내보낸 파일을 가져올 수 있다")
	if not bool(r.get("ok")):
		return
	var web: Dictionary = JSON.parse_string(text)
	var an: Dictionary = r["analysis"]
	for d: String in PBUtil.DIFFS:
		check_eq(an["charts"][d]["notes"].size(), web["analysis"]["charts"][d]["notes"].size(), "%s 노트 수 유지" % d)
	check_near(float(an["bpm"]), float(web["analysis"]["bpm"]), 1e-9, "bpm 유지")
	section("Godot → 다시 Godot")
	var meta: Dictionary = {"title": web["title"], "artist": web["artist"], "duration": an["duration"], "bpmOverride": 150.0, "offsetMs": 12.0}
	var exp_text: String = PBChartFile.to_text(PBChartFile.make_export(meta, an))
	var again: Dictionary = PBChartFile.parse(exp_text, file_dur)
	check(bool(again.get("ok")) and _approx(again["analysis"], an), "내보내고 다시 가져오면 같은 analysis")
	var exp_obj: Dictionary = JSON.parse_string(exp_text)
	check_eq(exp_obj.keys(), ["format", "version", "title", "artist", "duration", "bpmOverride", "offsetMs", "analysis"], "웹과 같은 키 순서")
	check_eq(PBChartFile.file_name(meta["title"], meta["artist"]), "Synth Unit - 합성 트랙 B.pbchart.json", "파일 이름")
	section("Godot → 웹(node)")
	var out_path: String = make_temp_dir("export") + "godot_export.pbchart.json"
	var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(exp_text)
	f.close()
	var core_js: String = ProjectSettings.globalize_path("res://").path_join("../js/core.js").simplify_path()
	var out: Array = []
	if not FileAccess.file_exists(core_js) or OS.execute("node", ["--version"], out) != 0:
		log_line("node 또는 js/core.js 없음 — 웹 쪽 확인 건너뜀")
		return
	var script: String = "const fs=require('fs'),vm=require('vm');const c={console};c.window=c;vm.createContext(c);" \
		+ "vm.runInContext(fs.readFileSync(process.argv[1],'utf8'),c);const t=fs.readFileSync(process.argv[2],'utf8');" \
		+ "const r=c.PB.Core.parseChartFile(t," + str(file_dur) + ");" \
		+ "process.stdout.write(JSON.stringify(r.ok?{ok:true,counts:['easy','normal','hard','expert'].map(d=>r.analysis.charts[d].notes.length),bpm:r.analysis.bpm,ov:JSON.parse(t).bpmOverride}:r));"
	out.clear()
	var code: int = OS.execute("node", ["-e", script, core_js, out_path], out, true)
	var res: Variant = JSON.parse_string(out[0] if out.size() > 0 else "")
	check(code == 0 and res is Dictionary and bool(res.get("ok")), "웹 parseChartFile이 Godot이 내보낸 파일을 받아들인다")
	if res is Dictionary and bool(res.get("ok")):
		var counts: Array = []
		for d: String in PBUtil.DIFFS:
			counts.append(an["charts"][d]["notes"].size())
		check_eq(res["counts"], counts, "웹이 읽은 노트 수가 같다")
		check_near(float(res["bpm"]), float(an["bpm"]), 1e-9, "웹이 읽은 bpm이 같다")
		check_eq(res["ov"], 150, "bpmOverride가 파일에 그대로")
