extends RefCounted
## run.gd(헤드리스)와 ui_run.gd(렌더)가 함께 쓰는 테스트 러너 본체. 사용법은 tests/README.md.
## class_name을 쓰지 않는다(전역 클래스 캐시가 오래되어도 러너는 항상 불러올 수 있게).

const TESTS_DIR := "res://tests"
const REEXEC_ENV := "PB_TEST_REEXEC"


class ErrorLog extends Logger:
	var mutex: Mutex = Mutex.new()
	var entries: Array[Dictionary] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		var msg: String = rationale if not rationale.is_empty() else code
		if not rationale.is_empty() and not code.is_empty() and code != rationale:
			msg = "%s (%s)" % [rationale, code]
		mutex.lock()
		entries.append({
			"type": error_type,
			"message": msg,
			"where": "%s:%d %s()" % [file, line, function],
		})
		mutex.unlock()

	func count() -> int:
		mutex.lock()
		var n: int = entries.size()
		mutex.unlock()
		return n

	func slice_from(start: int) -> Array[Dictionary]:
		mutex.lock()
		var out: Array[Dictionary] = entries.slice(start)
		mutex.unlock()
		return out


var tree: SceneTree
var suffix: String            # "_test.gd" 또는 "_uitest.gd"
var title: String
var logger: ErrorLog

var suites_filter: PackedStringArray = []
var file_arg: String = ""
var keep_data: bool = false
var verbose: bool = false
var timeout_override: float = -1.0
var temp_root: String = ""

## prepare()가 하위 프로세스로 다시 실행했으면 그 종료 코드(그 밖에는 -1).
var reexec_exit_code: int = -1

var _total_pass: int = 0
var _total_fail: int = 0
var _suite_lines: Array[String] = []


func _init(p_tree: SceneTree, p_suffix: String, p_title: String) -> void:
	tree = p_tree
	suffix = p_suffix
	title = p_title


## SceneTree 스크립트의 _init()에서 부른다(autoload보다 먼저 실행되는 시점).
func prepare() -> void:
	_parse_args()
	if _class_cache_stale() and OS.get_environment(REEXEC_ENV) != "1":
		_reexec_after_import()
		return
	logger = ErrorLog.new()
	OS.add_logger(logger)
	_make_data_dir()


## SceneTree 스크립트의 _initialize()에서 await로 부른다. 종료 코드를 돌려준다.
func run_all() -> int:
	# autoload의 _ready가 끝나도록 한 프레임 기다린다.
	await tree.process_frame
	var files: PackedStringArray = _discover()
	print("[%s] PB_DATA_DIR=%s" % [title, OS.get_environment("PB_DATA_DIR")])
	var startup_errors: Array[Dictionary] = logger.slice_from(0)
	var errors_seen: int = logger.count()
	if not startup_errors.is_empty():
		print("== (시작) autoload·프로젝트 로드")
		for e in startup_errors:
			if int(e["type"]) == Logger.ERROR_TYPE_WARNING:
				print("  경고 %s — %s" % [e["message"], e["where"]])
			else:
				_total_fail += 1
				print("  FAIL 시작 중 오류: %s — %s" % [e["message"], e["where"]])
	if files.is_empty():
		print("[%s] 실행할 테스트가 없습니다 (필터: %s)" % [title, ",".join(suites_filter) if not suites_filter.is_empty() else "-"])
		_cleanup()
		return 1
	for path in files:
		errors_seen = await _run_suite(path, errors_seen)
	var total: int = _total_pass + _total_fail
	print("")
	print("== 합계")
	for line in _suite_lines:
		print("  ", line)
	print("TOTAL: %d/%d checks passed" % [_total_pass, total])
	_cleanup()
	OS.remove_logger(logger)
	return 0 if _total_fail == 0 else 1


# ---------------------------------------------------------------- 스위트 실행
func _run_suite(path: String, errors_seen: int) -> int:
	var name: String = path.get_file().trim_suffix(suffix)
	print("")
	print("== %s (%s)" % [name, path])
	var t0: int = Time.get_ticks_msec()
	var script: Script = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE) as Script
	var inst: Object = null
	if script != null and script.can_instantiate():
		inst = script.new()
	if inst == null or not inst.has_method("_pb_is_test"):
		var errs: Array[Dictionary] = logger.slice_from(errors_seen)
		for e in errs:
			print("  FAIL 스크립트 오류: %s — %s" % [e["message"], e["where"]])
		print("  FAIL 테스트 스크립트를 불러오지 못했습니다 (test_base.gd를 상속해야 합니다)")
		var nfail: int = maxi(1, errs.size())
		_total_fail += nfail
		_suite_lines.append("%s: 0/%d checks passed (불러오기 실패)" % [name, nfail])
		print("%s: 0/%d checks passed" % [name, nfail])
		return logger.count()
	inst.set("tree", tree)
	inst.set("suite_name", name)
	inst.set("temp_root", temp_root)
	inst.set("verbose", verbose)
	if timeout_override > 0.0:
		inst.set("timeout_sec", timeout_override)

	var methods: Array[String] = ["before_all", "run"]
	var tests: Array[String] = _test_methods(script)
	for m in tests:
		methods.append(m)
	methods.append("after_all")

	var aborted: bool = false
	for m in methods:
		if aborted and m != "after_all":
			continue
		var is_test: bool = m.begins_with("test_")
		if is_test:
			errors_seen = await _call_step(inst, "before_each", errors_seen)
			if verbose:
				print("  > ", m)
		var before_fail: int = int(inst.get("failed"))
		errors_seen = await _call_step(inst, m, errors_seen)
		if is_test:
			errors_seen = await _call_step(inst, "after_each", errors_seen)
		if m == "before_all" and int(inst.get("failed")) > before_fail:
			print("  before_all이 실패해 나머지를 건너뜁니다")
			aborted = true
	if inst.has_method("_pb_end_suite"):
		await inst.call("_pb_end_suite")
		await tree.process_frame
	errors_seen = _collect_errors(inst, errors_seen, "정리")
	# 스위트가 PB_DATA_DIR를 바꿨어도 다음 스위트는 러너의 기본 폴더에서 시작한다.
	OS.set_environment("PB_DATA_DIR", temp_root + "data/")

	var p: int = int(inst.get("passed"))
	var f: int = int(inst.get("failed"))
	_total_pass += p
	_total_fail += f
	var secs: float = float(Time.get_ticks_msec() - t0) / 1000.0
	var line: String = "%s: %d/%d checks passed (%.1fs)" % [name, p, p + f, secs]
	if p + f == 0:
		line += " — 검사가 하나도 없습니다"
	_suite_lines.append(line)
	print(line)
	return errors_seen


func _call_step(inst: Object, method: String, errors_seen: int) -> int:
	var state: Dictionary = {"done": false}
	var timeout: float = float(inst.get("timeout_sec"))
	var runner: Callable = func() -> void:
		await inst.call(method)
		state["done"] = true
	runner.call()
	var start: int = Time.get_ticks_msec()
	while not bool(state["done"]):
		if float(Time.get_ticks_msec() - start) / 1000.0 > timeout:
			inst.call("fail", "%s 시간 초과" % method, "%.1f초 안에 끝나지 않았습니다" % timeout)
			break
		await tree.process_frame
	errors_seen = _collect_errors(inst, errors_seen, method)
	inst.call("_pb_end_method")
	return errors_seen


## 마지막으로 본 뒤에 기록된 엔진 오류를 실패로 센다(allow_error로 허용한 것 제외). 경고는 출력만 한다.
func _collect_errors(inst: Object, errors_seen: int, method: String) -> int:
	var errs: Array[Dictionary] = logger.slice_from(errors_seen)
	for e in errs:
		var msg: String = str(e["message"])
		if int(e["type"]) == Logger.ERROR_TYPE_WARNING:
			print("  경고 (%s) %s — %s" % [method, msg, e["where"]])
		elif bool(inst.call("_pb_error_allowed", msg)):
			if verbose:
				print("    (허용된 오류) ", msg)
		else:
			inst.call("fail", "%s 중 오류" % method, "%s — %s" % [msg, e["where"]])
	return errors_seen + errs.size()


func _test_methods(script: Script) -> Array[String]:
	var out: Array[String] = []
	for m: Dictionary in script.get_script_method_list():
		var n: String = str(m["name"])
		if n.begins_with("test_") and not out.has(n):
			out.append(n)
	return out


# ---------------------------------------------------------------- 탐색·인자
func _discover() -> PackedStringArray:
	var out: PackedStringArray = []
	if not file_arg.is_empty():
		out.append(file_arg)
		return out
	var files: PackedStringArray = DirAccess.get_files_at(TESTS_DIR)
	files.sort()
	for f in files:
		if not f.ends_with(suffix):
			continue
		if not suites_filter.is_empty():
			var hit: bool = false
			for s in suites_filter:
				if f.contains(s):
					hit = true
			if not hit:
				continue
		out.append(TESTS_DIR + "/" + f)
	return out


func _parse_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var a: String = args[i]
		var nxt: String = args[i + 1] if i + 1 < args.size() else ""
		match a:
			"--suite":
				for s in nxt.split(",", false):
					suites_filter.append(s.strip_edges())
				i += 1
			"--file":
				file_arg = nxt
				i += 1
			"--timeout":
				timeout_override = nxt.to_float()
				i += 1
			"--keep-data":
				keep_data = true
			"--verbose", "-v":
				verbose = true
			_:
				printerr("[%s] 알 수 없는 인자: %s" % [title, a])
		i += 1


# ---------------------------------------------------------------- 임시 폴더
func _make_data_dir() -> void:
	var base: String = OS.get_temp_dir().replace("\\", "/")
	if not base.ends_with("/"):
		base += "/"
	temp_root = "%spb-test-%d-%d/" % [base, OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(temp_root + "data")
	# autoload(Settings/Storage)보다 먼저 지정된다 → 사용자의 실제 저장 폴더를 건드리지 않는다.
	OS.set_environment("PB_DATA_DIR", temp_root + "data/")


func _cleanup() -> void:
	if keep_data:
		print("[%s] 임시 폴더를 남겼습니다: %s" % [title, temp_root])
		return
	_remove_tree(temp_root)


static func _remove_tree(dir: String) -> void:
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_remove_tree(dir.path_join(d))
	DirAccess.remove_absolute(dir)


# ---------------------------------------------------------------- 전역 클래스 캐시
## res:// 아래 .gd 파일의 class_name 선언과 .godot/global_script_class_cache.cfg가 어긋나는지 본다.
## (헤드리스 실행은 이 캐시를 갱신하지 않으므로, 새 class_name 파일이 생기면 "Identifier not declared"가 난다.)
func _class_cache_stale() -> bool:
	var declared: Dictionary = {}
	_scan_class_names("res://", declared)
	var cached: Dictionary = {}
	for d: Dictionary in ProjectSettings.get_global_class_list():
		cached[str(d["class"])] = str(d["path"])
	for cls: String in declared:
		if not cached.has(cls) or cached[cls] != declared[cls]:
			return true
	for cls: String in cached:
		if str(cached[cls]).begins_with("res://") and not declared.has(cls):
			return true
	return false


func _scan_class_names(dir: String, out: Dictionary) -> void:
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".gd"):
			continue
		var path: String = dir.path_join(f)
		var text: String = FileAccess.get_file_as_string(path)
		for line in text.split("\n", false, 64):
			var l: String = line.strip_edges()
			if l.begins_with("class_name "):
				var cls: String = l.substr(11).strip_edges().get_slice(" ", 0).get_slice("\t", 0)
				out[cls] = path
				break
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(".") or d == "shots" or d == "golden":
			continue
		_scan_class_names(dir.path_join(d), out)


func _reexec_after_import() -> void:
	var exe: String = OS.get_executable_path()
	var project: String = ProjectSettings.globalize_path("res://")
	print("[%s] 전역 클래스 캐시가 오래되어 갱신합니다 (godot --headless --import)…" % title)
	var out: Array = []
	OS.execute(exe, PackedStringArray(["--headless", "--path", project, "--import"]), out, true)
	# 이 프로세스는 오래된 캐시로 autoload를 불러오면 오류를 내므로 autoload를 끄고 바로 끝낸다.
	for p: Dictionary in ProjectSettings.get_property_list():
		var n: String = str(p["name"])
		if n.begins_with("autoload/"):
			ProjectSettings.set_setting(n, null)
	var args: PackedStringArray = []
	if DisplayServer.get_name() == "headless":
		args.append("--headless")
	else:
		args.append_array(PackedStringArray(["--rendering-driver", RenderingServer.get_current_rendering_driver_name()]))
	args.append_array(PackedStringArray(["--audio-driver", AudioServer.get_driver_name(), "--path", project]))
	args.append_array(OS.get_cmdline_args())
	args.append("--")
	args.append_array(OS.get_cmdline_user_args())
	OS.set_environment(REEXEC_ENV, "1")
	print("[%s] 다시 실행합니다 (출력은 끝난 뒤 한꺼번에 나옵니다)…" % title)
	out.clear()
	reexec_exit_code = OS.execute(exe, args, out, true)
	for chunk: Variant in out:
		printraw(str(chunk))
	if reexec_exit_code < 0:
		reexec_exit_code = 1
