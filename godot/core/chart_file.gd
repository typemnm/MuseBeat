class_name PBChartFile
extends RefCounted
## 채보 파일(.pbchart.json) 내보내기·가져오기. 웹 PB.Core.makeChartExport / chartFileName / parseChartFile과
## 같은 규칙·같은 결과·같은 한국어 오류 문구. 웹 버전이 내보낸 파일을 그대로 읽고, 여기서 내보낸 파일은 웹 버전이 읽는다.
## 순수 함수(노드 무의존). parse는 신뢰할 수 없는 입력을 받으며 어떤 입력에도 멈추거나 오류를 찍지 않는다.

const FORMAT := "prisma-beat-chart"
const MAX_BYTES := 5 * 1024 * 1024
const MAX_NOTES := 20000

## 엄격한 JSON(웹 JSON.parse) 검사. Godot의 JSON 파서가 받아 주지만 JSON 표준(=브라우저)은 거부하는 것들을 찾는다:
## 잘못된 문자열(제어 문자, 잘못된 이스케이프), 끝 쉼표, 0으로 시작하는 수, '.'로 시작하거나 끝나는 수, \f·\v 같은 공백.
## 올바른 문자열은 통째로 건너뛰므로 문자열 안의 내용은 검사하지 않는다.
const _JSON_LENIENT := "\"(?:[^\"\\\\\\x{00}-\\x{1F}]++|\\\\(?:[\"\\\\/bfnrt]|u[0-9A-Fa-f]{4}))*+\"(*SKIP)(*FAIL)|\"|,[ \\t\\n\\r]*+[\\]}]|(?<![0-9.eE+\\-])-?0[0-9]|\\.(?![0-9])|(?<![0-9])\\.|[\\x{00}-\\x{08}\\x{0B}\\x{0C}\\x{0E}-\\x{1F}\\x{7F}]"

const _ERR_READ := "파일을 읽을 수 없어요"
const _ERR_SIZE := "파일이 너무 커요 (5MB 이하만 가져올 수 있어요)"
const _ERR_JSON := "JSON 형식이 아니에요"


## 채보 파일 객체(음원 없음): {format, version:1, title, artist, duration, bpmOverride, offsetMs, analysis}
## analysis는 JSON으로 쓸 수 있는 깊은 복사본(NaN·Infinity → null, JS JSON.stringify와 같은 파일 내용). 비어 있으면 null.
static func make_export(meta: Dictionary, analysis: Dictionary) -> Dictionary:
	var duration: float = 0.0
	if PBUtil.is_num(meta.get("duration")):
		duration = float(meta["duration"])
	elif PBUtil.is_num(analysis.get("duration")):
		duration = float(analysis["duration"])
	return {
		"format": FORMAT,
		"version": 1,
		"title": PBUtil.js_str(meta.get("title")),
		"artist": PBUtil.js_str(meta.get("artist")),
		"duration": duration,
		"bpmOverride": meta["bpmOverride"] if PBUtil.is_valid_bpm(meta.get("bpmOverride")) else null,
		"offsetMs": meta["offsetMs"] if PBUtil.is_num(meta.get("offsetMs")) else 0,
		"analysis": PBUtil.json_safe(analysis) if not analysis.is_empty() else null,
	}


## make_export 결과를 파일에 쓸 JSON 텍스트로(웹 JSON.stringify와 같은 모양: 공백 없음, 키는 넣은 순서, 수는 전체 정밀도)
static func to_text(export_data: Dictionary) -> String:
	return PBUtil.to_json(export_data)


## "아티스트 - 제목.pbchart.json". 파일 이름에 못 쓰는 문자는 '_'로 바꾼다(웹 chartFileName).
static func file_name(title: String, artist: String) -> String:
	var t: String = _clean_name(title)
	if t.is_empty():
		t = "제목 없음"
	var a: String = _clean_name(artist)
	var base: String = (a + " - " if not a.is_empty() else "") + t
	base = _utf16_prefix(base, 120)
	base = PBUtil.regex("^[." + PBUtil.JS_WS + "]+|[." + PBUtil.JS_WS + "]+$").sub(base, "", true)
	if base.is_empty():
		base = "chart"
	return base + ".pbchart.json"


## 내보낸 채보 파일을 엄격히 검사한다. song_duration = 가져올 곡의 길이(노트는 song_duration + 1초 안에 있어야 한다.
## 0 이하·NaN이면 파일의 analysis.duration을 쓴다).
## → {ok: true, analysis(검증한 필드만 다시 조립, lane은 int), fileDuration} | {ok: false, error(한국어)}
static func parse(text: String, song_duration: float) -> Dictionary:
	if text.length() > MAX_BYTES or (text.length() * 2 > MAX_BYTES and _utf16_length(text) > MAX_BYTES):
		return _fail(_ERR_SIZE)  # 웹의 text.length(UTF-16 단위)와 같은 기준
	if PBUtil.regex(_JSON_LENIENT).search(text) != null:
		return _fail(_ERR_JSON)
	var j: JSON = JSON.new()
	if j.parse(text) != OK:
		return _fail(_ERR_JSON)
	var obj: Variant = j.data
	if not (obj is Dictionary) or not _is_str(obj.get("format"), FORMAT):
		return _fail("PRISMA BEAT 채보 파일이 아니에요")
	var version: Variant = obj.get("version")
	if not PBUtil.is_num(version) or float(version) != 1.0:
		return _fail("지원하지 않는 채보 파일 버전이에요")
	var an_v: Variant = obj.get("analysis")
	if not (an_v is Dictionary):
		return _fail("분석 데이터(analysis)가 없어요")
	var an: Dictionary = an_v
	for k: String in ["bpm", "offset", "duration", "previewStart"]:
		if not PBUtil.is_num(an.get(k)):
			return _fail("analysis.%s 값이 올바르지 않아요" % k)
	var bpm: float = float(an["bpm"])
	var an_duration: float = float(an["duration"])
	if bpm <= 0.0 or bpm > 1000.0:
		return _fail("BPM 값이 올바르지 않아요")
	if an_duration <= 0.0:
		return _fail("곡 길이(duration) 값이 올바르지 않아요")
	var dur: float = song_duration if is_finite(song_duration) and song_duration > 0.0 else an_duration
	var limit: float = dur + 1.0
	var charts_v: Variant = an.get("charts")
	if not (charts_v is Dictionary):
		return _fail("채보 데이터(charts)가 없어요")
	var charts_in: Dictionary = charts_v
	var charts: Dictionary = {}
	for d: String in PBUtil.DIFFS:
		var label: String = PBUtil.DIFF_LABEL[d]
		var c_v: Variant = charts_in.get(d)
		if not (c_v is Dictionary):
			return _fail(label + " 채보가 없어요")
		var c: Dictionary = c_v
		var level_v: Variant = c.get("level")
		if not PBUtil.is_num(level_v) or float(level_v) < 0.0 or float(level_v) > 100.0:
			return _fail(label + " 채보의 레벨 값이 올바르지 않아요")
		var notes_v: Variant = c.get("notes")
		if not (notes_v is Array):
			return _fail(label + " 채보에 노트 목록이 없어요")
		var notes_in: Array = notes_v
		if notes_in.size() > MAX_NOTES:
			return _fail(label + " 채보의 노트가 너무 많아요 (최대 20,000개)")
		var notes: Array = []
		notes.resize(notes_in.size())
		var prev: float = -INF
		for i in notes_in.size():
			var n_v: Variant = notes_in[i]
			var where: String = "%s 채보 %d번째 노트: " % [label, i + 1]
			if not (n_v is Dictionary):
				return _fail(where + "형식이 올바르지 않아요")
			var n: Dictionary = n_v
			var t_v: Variant = n.get("t")
			if not PBUtil.is_num(t_v) or float(t_v) < 0.0:
				return _fail(where + "시각(t)이 올바르지 않아요")
			var t: float = float(t_v)
			if t > limit:
				return _fail(where + "시각이 곡 길이를 벗어나요")
			if t < prev:
				return _fail(label + " 채보의 노트가 시간순으로 정렬되어 있지 않아요")
			prev = t
			var lane_v: Variant = n.get("lane")
			if not PBUtil.is_num(lane_v) or floorf(float(lane_v)) != float(lane_v) or float(lane_v) < 0.0 or float(lane_v) > 5.0:
				return _fail(where + "레인 번호가 올바르지 않아요 (0~5)")
			var type_v: Variant = n.get("type")
			if not (_is_str(type_v, "tap") or _is_str(type_v, "flick") or _is_str(type_v, "hold")):
				return _fail(where + "노트 종류가 올바르지 않아요")
			var type: String = String(type_v)
			var out: Dictionary = {"t": t, "lane": int(lane_v), "type": type}
			if type == "hold":
				var dur_v: Variant = n.get("dur")
				if not PBUtil.is_num(dur_v) or float(dur_v) <= 0.0:
					return _fail(where + "홀드 길이(dur)가 올바르지 않아요")
				if t + float(dur_v) > limit:
					return _fail(where + "홀드가 곡 길이를 벗어나요")
				out["dur"] = float(dur_v)
			notes[i] = out
		var level: float = float(level_v)
		charts[d] = {"version": 1, "difficulty": d, "level": int(level) if floorf(level) == level else level, "notes": notes}
	var analysis: Dictionary = {
		"bpm": bpm,
		"offset": float(an["offset"]),
		"duration": dur,
		"previewStart": clampf(float(an["previewStart"]), 0.0, dur),
		"charts": charts,
	}
	var bpm_auto: Variant = an.get("bpmAuto")
	if PBUtil.is_num(bpm_auto) and float(bpm_auto) > 0.0:
		analysis["bpmAuto"] = float(bpm_auto)
	return {"ok": true, "analysis": analysis, "fileDuration": an_duration}


## 파일을 읽어 parse한다. 크기를 먼저 확인하므로 아주 큰 파일도 읽어 들이지 않는다.
## 웹의 File.text()처럼 UTF-8로 읽고 맨 앞 BOM은 버린다. 읽지 못하면 {ok:false, error:"파일을 읽을 수 없어요"}.
static func parse_file(path: String, song_duration: float) -> Dictionary:
	var r: Dictionary = read_file(path)
	if not bool(r["ok"]):
		return _fail(String(r["error"]))
	return parse(String(r["text"]), song_duration)


## 채보 파일 텍스트 읽기 → {ok:true, text} | {ok:false, error}
static func read_file(path: String) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _fail(_ERR_READ)
	var size: int = f.get_length()
	f.close()
	# UTF-8 바이트 수 ≥ UTF-16 단위 수의 절반 이상이므로, 이보다 크면 문자로도 5MB를 넘는다
	if size > MAX_BYTES * 3:
		return _fail(_ERR_SIZE)
	var text: Variant = PBUtil.read_text(path, MAX_BYTES * 3)
	if text == null:
		return _fail(_ERR_READ)
	return {"ok": true, "text": text}


# ---------------------------------------------------------------- 내부
static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


static func _is_str(v: Variant, s: String) -> bool:
	var t: int = typeof(v)
	return (t == TYPE_STRING or t == TYPE_STRING_NAME) and String(v) == s


static func _clean_name(s: String) -> String:
	var out: String = PBUtil.regex("[\\x{00}-\\x{1F}\\x{7F}\\\\/:*?\"<>|]+").sub(s, "_", true)
	out = PBUtil.regex("[" + PBUtil.JS_WS + "]+").sub(out, " ", true)
	return PBUtil.js_trim(out)


@warning_ignore("integer_division")
static func _utf16_length(s: String) -> int:
	return s.to_utf16_buffer().size() / 2


## JS s.slice(0, n)(UTF-16 단위). 서로게이트 쌍을 가르게 되면 그 글자 앞에서 자른다.
static func _utf16_prefix(s: String, n: int) -> String:
	if s.length() * 2 <= n:
		return s
	var units: int = 0
	for i in s.length():
		var w: int = 2 if s.unicode_at(i) > 0xFFFF else 1
		if units + w > n:
			return s.substr(0, i)
		units += w
	return s
