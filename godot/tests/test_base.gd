extends RefCounted
## 헤드리스 테스트의 바탕 클래스. 테스트 파일은 `extends "res://tests/test_base.gd"`로 시작한다.
## (class_name을 쓰지 않는다: 전역 클래스 캐시가 오래되어도 러너와 바탕 클래스는 항상 불러올 수 있게.)
##
## 러너가 부르는 순서: before_all() → run() → [before_each() → test_*() → after_each()]… → after_all()
## 전부 await로 불리므로 안에서 await(프레임·타이머·시그널)를 써도 된다.
## test_* 함수는 선언 순서대로 실행된다.

# ---- 러너가 채워 주는 값 ----
var tree: SceneTree
var suite_name: String = ""
var temp_root: String = ""       ## 이번 실행 전용 임시 폴더(끝에 '/' 포함). 러너가 끝날 때 지운다.
var verbose: bool = false
## 한 test_* 함수(또는 run/before_all 등)의 시간 제한(초). 테스트 파일에서 바꿔도 된다.
var timeout_sec: float = 120.0

# ---- 결과 ----
var passed: int = 0
var failed: int = 0
var failures: Array[String] = []

var _section: String = ""
var _nodes: Array[Node] = []
var _allowed_errors: Array[String] = []
var _temp_seq: int = 0


func _pb_is_test() -> bool:
	return true


# ---- 덮어쓸 수 있는 훅 ----
func before_all() -> void:
	pass


func run() -> void:
	pass


func before_each() -> void:
	pass


func after_each() -> void:
	pass


func after_all() -> void:
	pass


# ---- 단언 ----
## 결과 출력에서 뒤따르는 검사 이름 앞에 붙는 구역 이름.
func section(name: String) -> void:
	_section = name
	if verbose:
		print("  -- ", name)


func check(cond: bool, name: String) -> bool:
	if cond:
		_pass(name)
	else:
		_fail(name, "")
	return cond


## 깊은 비교. int와 float는 같은 수면 같다고 본다(JSON 왕복 뒤 int가 float가 되므로). 그 밖에는 타입도 같아야 한다.
func check_eq(actual: Variant, expected: Variant, name: String) -> bool:
	var ok: bool = deep_equal(actual, expected)
	if ok:
		_pass(name)
	else:
		_fail(name, "기대 %s, 실제 %s" % [_short(expected), _short(actual)])
	return ok


func check_near(actual: float, expected: float, tol: float, name: String) -> bool:
	var ok: bool = absf(actual - expected) <= tol
	if ok:
		_pass(name)
	else:
		_fail(name, "기대 %s ± %s, 실제 %s (차이 %s)" % [expected, tol, actual, absf(actual - expected)])
	return ok


## 무조건 실패로 기록한다.
func fail(name: String, detail: String = "") -> void:
	_fail(name, detail)


## 이 테스트 함수 안에서 나는 오류 중 문구에 substring이 들어 있는 것은 실패로 세지 않는다.
## (일부러 오류를 내는 경로를 검사할 때. 함수가 끝나면 초기화된다.)
func allow_error(substring: String) -> void:
	_allowed_errors.append(substring)


func log_line(msg: String) -> void:
	print("    ", msg)


# ---- 비동기 도우미 ----
func wait_frames(n: int = 1) -> void:
	for i in n:
		await tree.process_frame


func wait_seconds(sec: float) -> void:
	await tree.create_timer(sec, true, false, true).timeout


## cond가 true가 될 때까지 프레임마다 확인한다. 시간 안에 되면 true.
func wait_until(cond: Callable, timeout: float = 5.0) -> bool:
	var start: int = Time.get_ticks_msec()
	while not bool(cond.call()):
		if float(Time.get_ticks_msec() - start) / 1000.0 > timeout:
			return false
		await tree.process_frame
	return true


# ---- 씬 트리 ----
var root: Window:
	get:
		return tree.root


## 노드를 루트에 붙인다. 테스트 함수가 끝나면 러너가 지운다.
func add_node(n: Node) -> Node:
	tree.root.add_child(n)
	_nodes.append(n)
	return n


# ---- 파일 ----
## 이번 실행 전용 임시 폴더 아래에 새 빈 폴더를 만들어 절대 경로(끝에 '/')를 돌려준다.
func make_temp_dir(tag: String = "tmp") -> String:
	_temp_seq += 1
	var dir: String = "%s%s/%s-%d/" % [temp_root, suite_name, tag, _temp_seq]
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


## 새 빈 폴더를 PB_DATA_DIR로 지정하고 그 경로를 돌려준다. PBPaths.root()는 즉시 이 폴더를 가리킨다.
## 주의: autoload Settings/Storage가 시작할 때 이미 읽은 값은 바뀌지 않는다(README 참고).
func use_fresh_data_dir() -> String:
	var dir: String = make_temp_dir("data")
	OS.set_environment("PB_DATA_DIR", dir)
	return dir


## 모노 PCM(-1..1)을 16비트 WAV 파일로 쓴다. 음원이 필요한 테스트용.
static func write_wav_mono16(path: String, samples: PackedFloat32Array, rate: int = 44100) -> bool:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var n: int = samples.size()
	f.store_buffer("RIFF".to_ascii_buffer())
	f.store_32(36 + n * 2)
	f.store_buffer("WAVEfmt ".to_ascii_buffer())
	f.store_32(16)
	f.store_16(1)
	f.store_16(1)
	f.store_32(rate)
	f.store_32(rate * 2)
	f.store_16(2)
	f.store_16(16)
	f.store_buffer("data".to_ascii_buffer())
	f.store_32(n * 2)
	var buf: PackedByteArray = PackedByteArray()
	buf.resize(n * 2)
	for i in n:
		buf.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	f.store_buffer(buf)
	f.close()
	return true


# ---- 비교 ----
static func deep_equal(a: Variant, b: Variant) -> bool:
	var ta: int = typeof(a)
	var tb: int = typeof(b)
	var a_num: bool = ta == TYPE_INT or ta == TYPE_FLOAT
	var b_num: bool = tb == TYPE_INT or tb == TYPE_FLOAT
	if a_num and b_num:
		return float(a) == float(b)
	if (ta == TYPE_STRING or ta == TYPE_STRING_NAME) and (tb == TYPE_STRING or tb == TYPE_STRING_NAME):
		return str(a) == str(b)
	if ta != tb:
		return false
	if ta == TYPE_DICTIONARY:
		var da: Dictionary = a
		var db: Dictionary = b
		if da.size() != db.size():
			return false
		for k: Variant in da:
			if not db.has(k) or not deep_equal(da[k], db[k]):
				return false
		return true
	if ta == TYPE_ARRAY or (ta >= TYPE_PACKED_BYTE_ARRAY and ta <= TYPE_PACKED_VECTOR4_ARRAY):
		if a.size() != b.size():
			return false
		for i in a.size():
			if not deep_equal(a[i], b[i]):
				return false
		return true
	return a == b


# ---- 러너 내부용 ----
func _pass(name: String) -> void:
	passed += 1
	if verbose:
		print("    ok  ", _label(name))


func _fail(name: String, detail: String) -> void:
	failed += 1
	var line: String = _label(name)
	if not detail.is_empty():
		line += " — " + detail
	failures.append(line)
	print("  FAIL ", line)


func _label(name: String) -> String:
	if _section.is_empty():
		return name
	return "[%s] %s" % [_section, name]


func _short(v: Variant) -> String:
	var s: String = var_to_str(v) if typeof(v) != TYPE_STRING else "\"%s\"" % v
	s = s.replace("\n", " ")
	if s.length() > 300:
		s = s.substr(0, 300) + "…"
	return s


func _pb_error_allowed(message: String) -> bool:
	for sub in _allowed_errors:
		if message.contains(sub):
			return true
	return false


func _pb_end_method() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.queue_free()
	_nodes.clear()
	_allowed_errors.clear()
