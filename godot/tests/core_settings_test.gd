extends "res://tests/test_base.gd"
## CORE: Settings autoload — 기본값·보정(웹 sanitize + Godot 전용 키), 깨진/손으로 고친 파일, set_value·저장 시점,
## reset, ui_state, 다시 시작(디스크에서 다시 읽기), 종료 때 저장(하위 프로세스).

const SettingsScript := preload("res://core/settings.gd")
const DEF_TAP: Array[int] = [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L]
const DEF_FLICK: Array[int] = [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O]


func _fresh() -> Node:
	use_fresh_data_dir()
	return add_node(SettingsScript.new())


func _restart() -> Node:
	return add_node(SettingsScript.new())


func _write(name: String, bytes: PackedByteArray) -> void:
	var f: FileAccess = FileAccess.open(PBPaths.root() + name, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _disk() -> Variant:
	return PBUtil.read_json(PBPaths.root() + "settings.json")


func test_autoload() -> void:
	section("autoload")
	var s: Node = root.get_node("Settings")
	check_eq(s.get_script(), SettingsScript, "Settings는 core/settings.gd")
	check(s.get("data") is Dictionary and (s.get("data") as Dictionary).has("keysTap"), "data가 채워져 있다")
	check(s.has_signal("changed"), "changed 시그널")


func test_defaults() -> void:
	section("기본값")
	var s: Node = _fresh()
	var d: Dictionary = s.get("data")
	check_eq(d, {"noteSpeed": 8.0, "audioOffsetMs": 0.0, "musicVolume": 0.8, "sfxVolume": 0.7, "keysTap": DEF_TAP, "keysFlick": DEF_FLICK,
		"easyFlick": false, "autoplay": false, "bgDim": 0.5, "hitSound": true, "fullscreen": false, "vsync": true, "maxFps": 0}, "웹 기본값 + Godot 전용 키")
	check_eq(typeof(d["noteSpeed"]), TYPE_FLOAT, "noteSpeed는 float")
	check_eq(typeof(d["maxFps"]), TYPE_INT, "maxFps는 int")
	check((d["keysTap"] as Array).is_typed() and (d["keysTap"] as Array).get_typed_builtin() == TYPE_INT, "keysTap은 Array[int]")
	check_eq(s.get("ui_state"), {}, "ui_state는 빈 Dictionary")
	check(not FileAccess.file_exists(PBPaths.root() + "settings.json"), "바꾸기 전에는 파일을 만들지 않는다")


func test_sanitize() -> void:
	section("sanitize(웹 규칙)")
	var S: GDScript = SettingsScript
	var cases: Array = [
		[{"noteSpeed": 7.3}, "noteSpeed", 7.5, "0.5 단위 반올림"],
		[{"noteSpeed": 7.25}, "noteSpeed", 7.5, "7.25 → 7.5(.5는 올림)"],
		[{"noteSpeed": 0}, "noteSpeed", 1.0, "하한 1"],
		[{"noteSpeed": 99}, "noteSpeed", 12.0, "상한 12"],
		[{"noteSpeed": "8"}, "noteSpeed", 8.0, "문자열 → 기본값"],
		[{"noteSpeed": NAN}, "noteSpeed", 8.0, "NaN → 기본값"],
		[{"noteSpeed": INF}, "noteSpeed", 8.0, "Infinity → 기본값"],
		[{"audioOffsetMs": 12.6}, "audioOffsetMs", 13.0, "오프셋 반올림"],
		[{"audioOffsetMs": -12.5}, "audioOffsetMs", -12.0, "-12.5 → -12(JS Math.round)"],
		[{"audioOffsetMs": -999}, "audioOffsetMs", -300.0, "오프셋 하한"],
		[{"audioOffsetMs": 301}, "audioOffsetMs", 300.0, "오프셋 상한"],
		[{"musicVolume": 1.5}, "musicVolume", 1.0, "음량 상한"],
		[{"sfxVolume": -0.1}, "sfxVolume", 0.0, "음량 하한"],
		[{"bgDim": 0.25}, "bgDim", 0.25, "bgDim"],
		[{"bgDim": true}, "bgDim", 0.5, "bool → 기본값"],
		[{"easyFlick": true}, "easyFlick", true, "bool"],
		[{"easyFlick": "true"}, "easyFlick", false, "문자열 \"true\"는 bool이 아님"],
		[{"hitSound": 0}, "hitSound", true, "0은 bool이 아님"],
		[{"fullscreen": true}, "fullscreen", true, "fullscreen"],
		[{"vsync": false}, "vsync", false, "vsync"],
		[{"maxFps": 144}, "maxFps", 144, "maxFps"],
		[{"maxFps": 59.6}, "maxFps", 60, "maxFps 반올림"],
		[{"maxFps": 10}, "maxFps", 30, "0이 아니면 30 이상"],
		[{"maxFps": -5}, "maxFps", 0, "음수 → 0(제한 없음)"],
		[{"maxFps": 5000}, "maxFps", 1000, "상한 1000"],
		[{"maxFps": "60"}, "maxFps", 0, "문자열 → 기본값"],
	]
	for c: Array in cases:
		var out: Dictionary = S.call("sanitize", c[0])
		check_eq(out[c[1]], c[2], c[3])
	section("sanitize(키 목록)")
	var custom: Array = [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_SEMICOLON]
	check_eq(S.call("sanitize", {"keysTap": custom})["keysTap"], custom, "올바른 키 목록")
	check_eq(S.call("sanitize", {"keysTap": [65.0, 83.0, 68.0, 74.0, 75.0, 76.0]})["keysTap"], [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "정수 값의 float(JSON) → int")
	check_eq(typeof(S.call("sanitize", {"keysTap": [65.0, 83.0, 68.0, 74.0, 75.0, 76.0]})["keysTap"][0]), TYPE_INT, "int로 바뀜")
	var bad_lists: Array = [
		[[KEY_A, KEY_S, KEY_D, KEY_J, KEY_K], "길이 5"],
		[[KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L, KEY_M], "길이 7"],
		[[KEY_A, KEY_A, KEY_D, KEY_J, KEY_K, KEY_L], "목록 안 중복"],
		[[KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_W], "플릭 기본값(W)과 겹침"],
		[[65.5, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "정수가 아닌 값"],
		[[0, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "0"],
		[[-65, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "음수"],
		[[KEY_A | KEY_MASK_SHIFT, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "수정자 비트가 붙은 값"],
		[["KeyA", "KeyS", "KeyD", "KeyJ", "KeyK", "KeyL"], "웹 형식 문자열"],
		[[[65], KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "중첩 배열"],
		["ASDJKL", "문자열"],
		[null, "null"],
	]
	for c: Array in bad_lists:
		var out: Dictionary = S.call("sanitize", {"keysTap": c[0], "keysFlick": [KEY_Q, KEY_W, KEY_E, KEY_U, KEY_I, KEY_O]})
		var expect_flick: Array = DEF_FLICK if c[1] == "목록 안 중복" or c[1] == "플릭 기본값(W)과 겹침" else [KEY_Q, KEY_W, KEY_E, KEY_U, KEY_I, KEY_O]
		check_eq([out["keysTap"], out["keysFlick"]], [DEF_TAP, expect_flick], "keysTap %s → 기본값" % c[1])
	var cross: Dictionary = S.call("sanitize", {"keysTap": [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "keysFlick": [KEY_Q, KEY_W, KEY_E, KEY_U, KEY_I, KEY_A]})
	check_eq([cross["keysTap"], cross["keysFlick"]], [DEF_TAP, DEF_FLICK], "탭·플릭 사이 중복 → 둘 다 기본값(웹과 같음)")
	section("sanitize(그 밖)")
	check_eq(S.call("sanitize", null), S.call("defaults"), "null → 기본값")
	check_eq(S.call("sanitize", [1, 2]), S.call("defaults"), "배열 → 기본값")
	check_eq(S.call("sanitize", {"future": {"x": 1}})["future"], {"x": 1}, "모르는 키는 유지(앞으로의 버전 호환)")


func test_corrupt_files() -> void:
	section("깨진·손으로 고친 settings.json")
	var S: GDScript = SettingsScript
	var defaults: Dictionary = S.call("defaults")
	var bad: Array = [
		[PackedByteArray([0xFF, 0xFE, 0x00, 0x41]), "UTF-8이 아닌 바이트"],
		[PackedByteArray(), "빈 파일"],
		["{\"noteSpeed\": 5,".to_utf8_buffer(), "잘린 JSON"],
		["[1,2,3]".to_utf8_buffer(), "배열"],
		["\"settings\"".to_utf8_buffer(), "문자열"],
		[("[".repeat(50000) + "]".repeat(50000)).to_utf8_buffer(), "아주 깊은 중첩"],
		[("{\"pad\":\"" + "x".repeat(2 * 1024 * 1024) + "\"}").to_utf8_buffer(), "2MB 파일(1MB 상한 초과)"],
	]
	for c: Array in bad:
		use_fresh_data_dir()
		_write("settings.json", c[0])
		var s: Node = _restart()
		check_eq(s.get("data"), defaults, "%s → 기본값" % c[1])
	use_fresh_data_dir()
	_write("settings.json", "{\"noteSpeed\": \"fast\", \"musicVolume\": [1], \"keysTap\": \"SDF\", \"keysFlick\": {\"0\": 1}, \"autoplay\": \"yes\", \"bgDim\": 0.3, \"noteSpeed\": 6}".to_utf8_buffer())
	var s2: Node = _restart()
	var d2: Dictionary = s2.get("data")
	check_eq([d2["noteSpeed"], d2["musicVolume"], d2["keysTap"], d2["keysFlick"], d2["autoplay"], d2["bgDim"]], [6.0, 0.8, DEF_TAP, DEF_FLICK, false, 0.3],
		"잘못된 타입은 기본값, 올바른 값은 유지, 같은 키가 두 번이면 뒤의 값")
	use_fresh_data_dir()
	_write("settings.json", "{\"keysTap\": [65, 83, 68, 74, 75, 76], \"keysFlick\": [81, 87, 69, 85, 73, 65]}".to_utf8_buffer())
	var s3: Node = _restart()
	check_eq([s3.get("data")["keysTap"], s3.get("data")["keysFlick"]], [DEF_TAP, DEF_FLICK], "파일 안 탭·플릭 키 중복 → 둘 다 기본값")
	section("깨진 ui_state.json")
	for c: Array in [[PackedByteArray([0xC3]), "잘린 UTF-8"], ["[1]".to_utf8_buffer(), "배열"], ["{oops".to_utf8_buffer(), "JSON 오류"]]:
		use_fresh_data_dir()
		_write("ui_state.json", c[0])
		check_eq(_restart().get("ui_state"), {}, "%s → {}" % c[1])


func test_set_value_and_save() -> void:
	section("set_value")
	var s: Node = _fresh()
	var seen: Array = []
	s.connect("changed", func(k: String) -> void: seen.append(k))
	var ref: Dictionary = s.get("data")
	s.call("set_value", "noteSpeed", 20)
	check_eq(ref["noteSpeed"], 12.0, "보정된 값(12)이 같은 data 객체에 바로 반영")
	check_eq(seen, ["noteSpeed"], "changed(\"noteSpeed\")")
	s.call("set_value", "musicVolume", 0.25)
	s.call("set_value", "musicVolume", 0.3)
	check(not FileAccess.file_exists(PBPaths.root() + "settings.json"), "바로 쓰지 않는다(슬라이더 드래그 중 매번 쓰지 않음)")
	check(await wait_until(func() -> bool: return FileAccess.file_exists(PBPaths.root() + "settings.json"), 2.0), "잠시 뒤 디스크에 쓴다")
	var disk: Variant = _disk()
	check(disk is Dictionary and disk["noteSpeed"] == 12.0 and disk["musicVolume"] == 0.3, "디스크에 마지막 값")
	s.call("set_value", "audioOffsetMs", 42.4)
	s.call("save")
	check_eq(_disk()["audioOffsetMs"], 42.0, "save()는 즉시 쓴다")
	s.call("set_value", "keysFlick", [KEY_Q, KEY_W, KEY_E, KEY_U, KEY_I, KEY_S])
	check_eq([ref["keysTap"], ref["keysFlick"]], [DEF_TAP, DEF_FLICK], "탭 키와 겹치는 플릭 키 → 둘 다 기본값(웹과 같음)")
	s.call("set_value", "keysTap", [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L])
	check_eq(ref["keysTap"], [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], "키 바꾸기")
	s.call("set_value", "customThing", {"a": [1, 2]})
	check_eq(ref["customThing"], {"a": [1, 2]}, "모르는 키도 저장")
	s.call("flush")
	var files: Array = Array(DirAccess.get_files_at(PBPaths.root())).filter(func(f: String) -> bool: return f.ends_with(".part"))
	check_eq(files, [], "임시 파일이 남지 않음")
	section("다시 시작")
	var s2: Node = _restart()
	var d2: Dictionary = s2.get("data")
	check_eq([d2["noteSpeed"], d2["musicVolume"], d2["audioOffsetMs"], d2["keysTap"], d2["customThing"]],
		[12.0, 0.3, 42.0, [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L], {"a": [1, 2]}], "새 인스턴스가 디스크에서 같은 값을 읽는다")
	check((d2["keysTap"] as Array).is_typed(), "다시 읽어도 keysTap은 Array[int]")
	check_eq(typeof(d2["maxFps"]), TYPE_INT, "다시 읽어도 maxFps는 int")


func test_flush_on_exit_tree() -> void:
	section("트리에서 빠질 때 저장")
	var s: Node = _fresh()
	s.call("set_value", "bgDim", 0.9)
	check(not FileAccess.file_exists(PBPaths.root() + "settings.json"), "아직 안 썼다")
	root.remove_child(s)
	check(_disk() is Dictionary and _disk()["bgDim"] == 0.9, "remove_child(EXIT_TREE) 때 바로 저장")
	root.add_child(s)
	s.call("set_value", "bgDim", 0.1)
	s.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check_eq(_disk()["bgDim"], 0.1, "창 닫기 요청 때 바로 저장")
	s.call("set_value", "bgDim", 0.2)
	s.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	check_eq(_disk()["bgDim"], 0.2, "앱 일시정지 때 바로 저장")


func test_quit_subprocess() -> void:
	section("종료 직전 값이 디스크에 남는다(하위 프로세스)")
	for mode: String in ["quit", "close"]:
		var dir: String = use_fresh_data_dir()
		OS.set_environment("PB_PROBE_MODE", mode)
		var out: Array = []
		var args: PackedStringArray = ["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", "res://tests/core_quit_probe.gd"]
		var code: int = OS.execute(OS.get_executable_path(), args, out, true)
		OS.unset_environment("PB_PROBE_MODE")
		var text: String = "\n".join(out)
		check(code == 0 and text.contains("PROBE quitting"), "%s: 하위 프로세스가 정상 종료 (코드 %d)" % [mode, code])
		if code != 0:
			log_line(text.right(800))
		check(not text.contains("SCRIPT ERROR") and not text.contains("ERROR:"), "%s: 하위 프로세스 로그에 오류 없음" % mode)
		var disk: Variant = PBUtil.read_json(dir + "settings.json")
		check(disk is Dictionary and disk["noteSpeed"] == 3.5 and disk["keysTap"] == [65.0, 83.0, 68.0, 74.0, 75.0, 76.0], "%s: set_value 직후 끝내도 settings.json에 남음" % mode)
		check_eq(PBUtil.read_json(dir + "ui_state.json"), {"probe": mode}, "%s: ui_state.json" % mode)
		check(text.contains("PROBE in-tree=true"), "%s: 트리 안의 autoload에서 바꿈" % mode)
		if mode == "close":
			check(text.contains("PROBE close-written=true"), "close: 창 닫기 요청 알림 시점에 이미 쓰였다")
		else:
			check(text.contains("PROBE written-before-quit=false"), "quit: quit() 직전에는 아직 안 썼다(저장이 미뤄져 있었음 → 종료 처리에서 씀)")


func test_reset() -> void:
	section("reset")
	var s: Node = _fresh()
	s.call("set_value", "noteSpeed", 3.0)
	s.call("set_value", "easyFlick", true)
	s.call("set_value", "maxFps", 120)
	s.call("set_value", "future", 1)
	var seen: Array = []
	s.connect("changed", func(k: String) -> void: seen.append(k))
	s.call("reset")
	var d: Dictionary = s.get("data")
	check_eq([d["noteSpeed"], d["easyFlick"], d["maxFps"], d["future"]], [8.0, false, 0, 1], "기본값으로, 모르는 키는 유지(웹 resetSettings)")
	check_eq(seen, [""], "changed(\"\")")
	check_eq(_disk()["noteSpeed"], 8.0, "바로 디스크에")
	check_eq(Engine.max_fps, 0, "maxFps 기본값이 엔진에 적용")


func test_ui_state() -> void:
	section("ui_state")
	var s: Node = _fresh()
	var ui: Dictionary = s.get("ui_state")
	ui["sort"] = "title"
	ui["songId"] = "s123"
	ui["diff"] = "hard"
	ui["nested"] = {"a": [1, 2.5, null]}
	s.call("save_ui_state")
	check_eq(PBUtil.read_json(PBPaths.root() + "ui_state.json"), {"sort": "title", "songId": "s123", "diff": "hard", "nested": {"a": [1, 2.5, null]}}, "ui_state.json에 저장")
	var s2: Node = _restart()
	check_eq(s2.get("ui_state"), {"sort": "title", "songId": "s123", "diff": "hard", "nested": {"a": [1, 2.5, null]}}, "다시 시작하면 읽어 온다")
	ui["bad"] = NAN
	s.call("save_ui_state")
	check_eq(PBUtil.read_json(PBPaths.root() + "ui_state.json")["bad"], null, "NaN은 null로 저장(파일이 깨지지 않음)")
	ui["late"] = 1
	root.remove_child(s)
	check_eq(PBUtil.read_json(PBPaths.root() + "ui_state.json").get("late"), 1, "save_ui_state를 잊어도 트리에서 빠질 때 바뀐 ui_state를 쓴다")
	root.add_child(s)
	var dir2: String = use_fresh_data_dir()
	var s3: Node = _restart()
	root.remove_child(s3)
	check(not FileAccess.file_exists(dir2 + "ui_state.json"), "바뀐 것이 없으면 종료 때 쓰지 않는다")
	root.add_child(s3)


func test_apply_display() -> void:
	section("apply_display (헤드리스: maxFps만)")
	var s: Node = _fresh()
	s.call("set_value", "maxFps", 144)
	check_eq(Engine.max_fps, 144, "set_value(maxFps)가 바로 적용")
	s.call("set_value", "maxFps", 0)
	check_eq(Engine.max_fps, 0, "0 = 제한 없음")
	s.call("set_value", "fullscreen", true)
	s.call("apply_display")
	check(true, "헤드리스에서 fullscreen·vsync 적용은 오류 없이 지나간다")
	s.call("set_value", "fullscreen", false)
	s.call("save")
