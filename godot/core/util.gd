class_name PBUtil
extends RefCounted
## 작은 순수 도우미 모음. 웹 js/core.js의 같은 이름 함수(formatBpm, isValidBpm, parseFileName, formatTime …)와 같은 결과를 낸다.
## 노드·autoload 무의존이라 어느 스레드에서 불러도 된다.
## JSON 파일 읽기/쓰기(read_json / write_json_atomic)는 깨진 파일에도 오류를 찍지 않고 null / false를 돌려준다.

const BPM_MIN := 40.0
const BPM_MAX := 300.0

const DIFFS: Array[String] = ["easy", "normal", "hard", "expert"]
const DIFF_LABEL: Dictionary = {"easy": "EASY", "normal": "NORMAL", "hard": "HARD", "expert": "EXPERT"}

## 자바스크립트 정규식 \s(그리고 String.prototype.trim)가 공백으로 보는 문자들. PCRE의 \s는 ASCII만 보므로 직접 적는다.
const JS_WS := "\\t\\n\\x{0B}\\f\\r \\x{A0}\\x{1680}\\x{2000}-\\x{200A}\\x{2028}\\x{2029}\\x{202F}\\x{205F}\\x{3000}\\x{FEFF}"
## 자바스크립트 정규식의 '.'(줄 끝 문자를 뺀 모든 문자)
const JS_DOT := "[^\\n\\r\\x{2028}\\x{2029}]"

## 깨진 UTF-8 바이트를 찾는 정규식(바이트를 Latin-1 문자열로 옮긴 뒤 검사). 올바른 시퀀스는 건너뛰고 첫 잘못된 바이트에 걸린다.
const _UTF8_BAD := "(?:[\\x{01}-\\x{7F}]++|[\\x{C2}-\\x{DF}][\\x{80}-\\x{BF}]|\\x{E0}[\\x{A0}-\\x{BF}][\\x{80}-\\x{BF}]|[\\x{E1}-\\x{EC}\\x{EE}\\x{EF}][\\x{80}-\\x{BF}]{2}|\\x{ED}[\\x{80}-\\x{9F}][\\x{80}-\\x{BF}]|\\x{F0}[\\x{90}-\\x{BF}][\\x{80}-\\x{BF}]{2}|[\\x{F1}-\\x{F3}][\\x{80}-\\x{BF}]{3}|\\x{F4}[\\x{80}-\\x{8F}][\\x{80}-\\x{BF}]{2})(*SKIP)(*FAIL)|[\\x{00}-\\x{FF}]"

const JSON_DEFAULT_MAX := 64 * 1024 * 1024
## 원자적 쓰기의 임시 파일 접미사. "<파일>.<pid>-<번호>.part"
const PART_SUFFIX := ".part"

static var _re_cache: Dictionary = {}
static var _mutex: Mutex = Mutex.new()
static var _tmp_seq: int = 0


# ---------------------------------------------------------------- 수
## JS의 `typeof v === 'number' && isFinite(v)`. bool은 수가 아니다.
static func is_num(v: Variant) -> bool:
	var t: int = typeof(v)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		return is_finite(float(v))
	return false


## JS Math.round: 가장 가까운 정수, .5는 +∞ 쪽으로. (floor(x + 0.5)의 부동소수 오차 없이)
static func js_round(x: float) -> float:
	if not is_finite(x):
		return x
	var f: float = floorf(x)
	return f + 1.0 if x - f >= 0.5 else f


## JS의 참/거짓 판정(!!v): null, false, 0, NaN, 빈 문자열이 거짓.
static func truthy(v: Variant) -> bool:
	match typeof(v):
		TYPE_NIL:
			return false
		TYPE_BOOL:
			return bool(v)
		TYPE_INT:
			return int(v) != 0
		TYPE_FLOAT:
			return float(v) != 0.0 and not is_nan(float(v))
		TYPE_STRING, TYPE_STRING_NAME:
			return not String(v).is_empty()
	return true


## JS `String(v || '')`: 거짓 값은 "", 수는 JS 표기(5.0 → "5"), 문자열은 그대로.
static func js_str(v: Variant) -> String:
	if not truthy(v):
		return ""
	match typeof(v):
		TYPE_BOOL:
			return "true"
		TYPE_INT:
			return str(v)
		TYPE_FLOAT:
			var f: float = float(v)
			if is_inf(f):
				return "Infinity" if f > 0.0 else "-Infinity"
			if floorf(f) == f and absf(f) < 1e15:
				return str(int(f))
			return JSON.stringify(f, "", false, true)
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v)
		TYPE_ARRAY:
			var parts: PackedStringArray = PackedStringArray()
			for x: Variant in v:
				parts.append("" if x == null else (js_str(x) if truthy(x) else _js_falsy_str(x)))
			return ",".join(parts)
		TYPE_DICTIONARY:
			return "[object Object]"
	return str(v)


static func _js_falsy_str(v: Variant) -> String:
	match typeof(v):
		TYPE_BOOL:
			return "false"
		TYPE_INT, TYPE_FLOAT:
			return "NaN" if is_nan(float(v)) else "0"
	return ""


static func is_valid_bpm(v: Variant) -> bool:
	return is_num(v) and float(v) >= BPM_MIN and float(v) <= BPM_MAX


## 120 → "120", 174.5 → "174.5", 123.456 → "123.46", 수가 아니거나 0 이하 → "-"  (웹 formatBpm)
@warning_ignore("integer_division")
static func format_bpm(v: Variant) -> String:
	if not is_num(v) or float(v) <= 0.0:
		return "-"
	var cents: float = js_round(float(v) * 100.0)
	if cents >= 9.0e15:
		return "%.0f" % (cents / 100.0)
	var c: int = int(cents)
	var whole: int = c / 100
	var frac: int = c % 100
	if frac == 0:
		return str(whole)
	if frac % 10 == 0:
		return "%d.%d" % [whole, frac / 10]
	return "%d.%02d" % [whole, frac]


# ---------------------------------------------------------------- 문자열
## 미리 컴파일한 정규식(스레드 안전 캐시).
static func regex(pattern: String) -> RegEx:
	_mutex.lock()
	var re: RegEx = _re_cache.get(pattern) as RegEx
	if re == null:
		re = RegEx.new()
		if re.compile(pattern) != OK:
			push_error("PBUtil: 정규식 컴파일 실패: " + pattern)
		_re_cache[pattern] = re
	_mutex.unlock()
	return re


## JS String.prototype.trim과 같은 공백 집합으로 양끝을 자른다.
static func js_trim(s: String) -> String:
	return regex("^[" + JS_WS + "]+|[" + JS_WS + "]+$").sub(s, "", true)


## "아티스트 - 제목.mp3" → {title, artist}. 웹 parseFileName과 같은 규칙.
## Godot에서는 전체 경로가 들어올 수 있어 마지막 '/' 또는 '\' 뒤의 파일 이름만 본다(웹의 File.name에는 경로가 없다).
static func parse_file_name(file_name: String) -> Dictionary:
	var name: String = file_name
	var cut: int = maxi(name.rfind("/"), name.rfind("\\"))
	if cut >= 0:
		name = name.substr(cut + 1)
	var base: String = js_trim(regex("\\.[^./\\\\]{1,6}$").sub(name, ""))
	if base.find(" ") < 0 and base.contains("_"):
		base = regex("_+").sub(base, " ", true)
	var m: RegExMatch = regex("^(" + JS_DOT + "+?)[" + JS_WS + "]+[-\\x{2013}\\x{2014}][" + JS_WS + "]+(" + JS_DOT + "+)$").search(base)
	if m != null:
		return {"title": js_trim(m.get_string(2)), "artist": js_trim(m.get_string(1))}
	return {"title": base if not base.is_empty() else "제목 없음", "artist": ""}


## 초 → "m:ss" (웹 formatTime). 수가 아니거나 음수면 "-:--".
@warning_ignore("integer_division")
static func format_time(sec: Variant) -> String:
	if not is_num(sec) or float(sec) < 0.0:
		return "-:--"
	var s: int = int(js_round(float(sec)))
	return "%d:%02d" % [s / 60, s % 60]


## 점수 → "0,123,456" (7자리 0 채움, 웹 formatScore)
static func format_score(n: Variant) -> String:
	var v: float = float(n) if is_num(n) else 0.0
	var s: String = str(int(maxf(0.0, js_round(v))))
	while s.length() < 7:
		s = "0" + s
	return _group_thousands(s)


## 정수 → "1,234" (웹 formatInt)
static func format_int(n: Variant) -> String:
	var v: float = float(n) if is_num(n) else 0.0
	var i: int = int(js_round(v))
	if i < 0:
		return "-" + _group_thousands(str(-i))
	return _group_thousands(str(i))


static func _group_thousands(digits: String) -> String:
	var out: String = ""
	var n: int = digits.length()
	for i in n:
		if i > 0 and (n - i) % 3 == 0:
			out += ","
		out += digits[i]
	return out


## 물리 키코드 → 화면 표시용 짧은 이름 (웹 keyLabel과 같은 표기: 글자 키 "S", 방향키 화살표 등). 0 이하 → "-"
static func key_label(keycode: int) -> String:
	if keycode <= 0:
		return "-"
	match keycode:
		KEY_SPACE: return "Space"
		KEY_SEMICOLON: return ";"
		KEY_APOSTROPHE: return "'"
		KEY_COMMA: return ","
		KEY_PERIOD: return "."
		KEY_SLASH: return "/"
		KEY_BACKSLASH: return "\\"
		KEY_BRACKETLEFT: return "["
		KEY_BRACKETRIGHT: return "]"
		KEY_MINUS: return "-"
		KEY_EQUAL: return "="
		KEY_QUOTELEFT: return "`"
		KEY_LEFT: return "←"
		KEY_RIGHT: return "→"
		KEY_UP: return "↑"
		KEY_DOWN: return "↓"
		KEY_SHIFT: return "Shift"
		KEY_CTRL: return "Ctrl"
		KEY_ALT: return "Alt"
		KEY_META: return "Meta"
		KEY_ENTER: return "Enter"
		KEY_TAB: return "Tab"
		KEY_BACKSPACE: return "BS"
		KEY_CAPSLOCK: return "Caps"
		KEY_KP_ADD: return "Num +"
		KEY_KP_SUBTRACT: return "Num -"
		KEY_KP_MULTIPLY: return "Num *"
		KEY_KP_DIVIDE: return "Num /"
		KEY_KP_PERIOD: return "Num ."
		KEY_KP_ENTER: return "Num ↵"
		KEY_MENU: return "Menu"
	if keycode >= KEY_KP_0 and keycode <= KEY_KP_9:
		return "Num %d" % (keycode - KEY_KP_0)
	var s: String = OS.get_keycode_string(keycode)
	return s if not s.is_empty() else "-"


## FNV-1a 32비트, UTF-16 코드 단위 기준 (웹 hashString과 같은 값)
static func hash_string(s: String) -> int:
	var h: int = 2166136261
	var units: PackedByteArray = s.to_utf16_buffer()
	for i in range(0, units.size(), 2):
		h = h ^ units.decode_u16(i)
		h = (h * 16777619) & 0xFFFFFFFF
	return h


## 접근 시간(노트가 보이기 시작~판정선, 초) — SPEC 3절
static func approach_time(note_speed: float) -> float:
	return 0.35 + (12.0 - note_speed) * 0.2


# ---------------------------------------------------------------- JSON
## JSON으로 쓸 수 있는 값으로 깊은 복사한다(JS JSON.stringify와 같은 결과가 나오도록):
## NaN·±Infinity → null, Packed 배열 → Array, StringName → String, 키는 문자열로, 그 밖의 표현 불가 값(Object, Vector 등) → null.
static func json_safe(v: Variant, depth: int = 0) -> Variant:
	if depth > 256:
		return null
	match typeof(v):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return v
		TYPE_FLOAT:
			return v if is_finite(float(v)) else null
		TYPE_STRING_NAME:
			return String(v)
		TYPE_DICTIONARY:
			var d: Dictionary = v
			var out: Dictionary = {}
			for k: Variant in d:
				out[str(k)] = json_safe(d[k], depth + 1)
			return out
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
				TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY:
			var arr: Array = []
			for item: Variant in v:
				arr.append(json_safe(item, depth + 1))
			return arr
	return null


## 값을 JSON 문자열로. 수는 전체 정밀도(JS와 같은 최단 왕복 표기), 키 순서는 넣은 순서 그대로. NaN/Infinity는 null.
static func to_json(v: Variant, indent: String = "") -> String:
	return JSON.stringify(json_safe(v), indent, false, true)


## 바이트가 올바른 UTF-8이면 문자열, 아니면 null (엔진 오류를 찍지 않는다). 맨 앞 BOM은 버린다.
static func utf8_or_null(bytes: PackedByteArray) -> Variant:
	if bytes.is_empty():
		return ""
	var latin: String = bytes.get_string_from_ascii()
	if latin.length() != bytes.size():
		return null  # NUL 바이트에서 Latin-1 변환이 끊겼다
	if regex(_UTF8_BAD).search(latin) != null:
		return null
	return bytes.get_string_from_utf8()


## 파일을 UTF-8 텍스트로 읽는다. 없거나, max_bytes보다 크거나, UTF-8이 깨졌으면 null.
static func read_text(path: String, max_bytes: int = JSON_DEFAULT_MAX) -> Variant:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var size: int = f.get_length()
	if size > max_bytes:
		f.close()
		return null
	var bytes: PackedByteArray = f.get_buffer(size)
	f.close()
	if bytes.size() != size:
		return null
	return utf8_or_null(bytes)


## JSON 파일을 읽어 값(Dictionary/Array/…)을 돌려준다. 없거나, 너무 크거나, UTF-8/JSON이 깨졌으면 null.
## 원자적 쓰기의 교체 순간(Windows는 지우고 옮김)에 본 파일이 없으면 남아 있는 가장 새 임시 파일을 대신 읽어 본다.
static func read_json(path: String, max_bytes: int = JSON_DEFAULT_MAX) -> Variant:
	var candidates: Array[String] = []
	if FileAccess.file_exists(path):
		candidates.append(path)
	else:
		candidates.append_array(_part_files(path))
	for p: String in candidates:
		var text: Variant = read_text(p, max_bytes)
		if text == null:
			continue
		var j: JSON = JSON.new()
		if j.parse(text as String) == OK:
			return j.data
	return null


## path의 남은 임시 파일들(새것부터)
static func _part_files(path: String) -> Array[String]:
	var dir: String = path.get_base_dir()
	var prefix: String = path.get_file() + "."
	var found: Array[String] = []
	if not DirAccess.dir_exists_absolute(dir):
		return found
	for f: String in DirAccess.get_files_at(dir):
		if f.begins_with(prefix) and f.ends_with(PART_SUFFIX):
			found.append(dir.path_join(f))
	found.sort_custom(func(a: String, b: String) -> bool:
		return FileAccess.get_modified_time(a) > FileAccess.get_modified_time(b))
	return found


## 원자적 JSON 쓰기: 같은 폴더의 임시 파일에 다 쓴 뒤 이름을 바꾼다. 성공하면 true.
static func write_json_atomic(path: String, data: Variant, indent: String = "") -> bool:
	return write_text_atomic(path, to_json(data, indent))


static func write_text_atomic(path: String, text: String) -> bool:
	_mutex.lock()
	_tmp_seq += 1
	var seq: int = _tmp_seq
	_mutex.unlock()
	# 스레드·프로세스마다 다른 임시 이름(같은 파일을 여러 곳에서 동시에 써도 서로의 임시 파일을 덮지 않게)
	var tmp: String = "%s.%d-%d%s" % [path, OS.get_process_id(), seq, PART_SUFFIX]
	var f: FileAccess = FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	var ok: bool = f.store_string(text)
	f.flush()
	var err: Error = f.get_error()
	f.close()
	if not ok or (err != OK and err != ERR_FILE_EOF):
		DirAccess.remove_absolute(tmp)
		return false
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	return true


## 폴더를 통째로 지운다(하위 폴더·숨김 파일 포함). 성공하면 true. 없는 폴더도 true.
static func remove_dir_recursive(dir_path: String) -> bool:
	var base: String = dir_path if dir_path.ends_with("/") else dir_path + "/"
	if not DirAccess.dir_exists_absolute(base):
		return true
	var ok: bool = true
	for sub: String in list_dirs(base):
		if not remove_dir_recursive(base + sub):
			ok = false
	for file: String in list_files(base):
		if DirAccess.remove_absolute(base + file) != OK:
			ok = false
	if DirAccess.remove_absolute(base) != OK:
		ok = false
	return ok


## 폴더 안의 하위 폴더 이름들(숨김 포함). 열 수 없으면 빈 배열.
static func list_dirs(dir_path: String) -> PackedStringArray:
	var d: DirAccess = DirAccess.open(dir_path)
	if d == null:
		return PackedStringArray()
	d.include_hidden = true
	return d.get_directories()


## 폴더 안의 파일 이름들(숨김 포함). 열 수 없으면 빈 배열.
static func list_files(dir_path: String) -> PackedStringArray:
	var d: DirAccess = DirAccess.open(dir_path)
	if d == null:
		return PackedStringArray()
	d.include_hidden = true
	return d.get_files()
