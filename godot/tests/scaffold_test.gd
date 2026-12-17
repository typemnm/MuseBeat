extends "res://tests/test_base.gd"
## 러너·바탕 클래스·PBPaths·autoload 자리 자체를 확인하는 테스트.

var _order: Array[String] = []


func before_all() -> void:
	_order.append("before_all")


func test_autoloads_present() -> void:
	section("autoload")
	var names: Array[String] = ["Settings", "Storage", "AudioEngine"]
	for i in names.size():
		var n: Node = root.get_node_or_null(names[i])
		check(n != null, "%s autoload가 있다" % names[i])
		if n != null:
			check_eq(n.get_index(), i, "%s 순서" % names[i])
	check(root.get_node("Settings").get("data") is Dictionary, "Settings.data는 Dictionary")


func test_data_dir_isolated() -> void:
	section("PB_DATA_DIR")
	var env: String = OS.get_environment("PB_DATA_DIR")
	check(not env.is_empty(), "러너가 PB_DATA_DIR를 지정했다")
	check(env.begins_with(temp_root), "임시 폴더 아래다")
	check_eq(PBPaths.root(), env if env.ends_with("/") else env + "/", "PBPaths.root()가 PB_DATA_DIR를 따른다")
	check(PBPaths.root().ends_with("/"), "끝에 '/'")
	var fresh: String = use_fresh_data_dir()
	check_eq(PBPaths.root(), fresh, "use_fresh_data_dir 뒤 즉시 반영")
	check(DirAccess.dir_exists_absolute(fresh), "폴더가 만들어져 있다")
	var missing: String = make_temp_dir("x") + "nested/deeper"
	OS.set_environment("PB_DATA_DIR", missing)
	check_eq(PBPaths.root(), missing + "/", "'/'를 붙인다")
	check(DirAccess.dir_exists_absolute(missing), "없는 폴더는 만든다")
	OS.set_environment("PB_DATA_DIR", env)


func test_paths_user_fallback() -> void:
	section("PBPaths 기본값")
	var env: String = OS.get_environment("PB_DATA_DIR")
	OS.unset_environment("PB_DATA_DIR")
	check_eq(PBPaths.root(), "user://", "환경변수가 없으면 user://")
	OS.set_environment("PB_DATA_DIR", env)


func test_async_and_helpers() -> void:
	section("비동기")
	var f0: int = Engine.get_process_frames()
	await wait_frames(3)
	check(Engine.get_process_frames() - f0 >= 3, "wait_frames(3)")
	var t0: int = Time.get_ticks_msec()
	await wait_seconds(0.2)
	check(Time.get_ticks_msec() - t0 >= 180, "wait_seconds(0.2)")
	var box: Dictionary = {"v": false}
	tree.create_timer(0.1).timeout.connect(func() -> void: box["v"] = true)
	check(await wait_until(func() -> bool: return bool(box["v"]), 2.0), "wait_until")
	var n: Node = add_node(Node.new())
	check(n.is_inside_tree(), "add_node는 트리에 붙인다")
	section("비교")
	check(deep_equal({"a": [1, 2.0, {"b": "x"}]}, {"a": [1.0, 2, {"b": "x"}]}), "int/float 같은 수는 같다")
	check(not deep_equal([1, 2], [1, 2, 3]), "길이가 다르면 다르다")
	check(not deep_equal({"a": 1}, {"a": "1"}), "수와 문자열은 다르다")
	check(not deep_equal(null, 0), "null과 0은 다르다")
	check_near(0.1 + 0.2, 0.3, 1e-9, "check_near")


func test_allow_error() -> void:
	section("allow_error")
	allow_error("의도한 오류")
	push_error("의도한 오류 — 러너가 세지 않아야 함")
	check(true, "허용된 오류는 실패가 아니다")


func test_wav_helper() -> void:
	section("WAV")
	var path: String = make_temp_dir("wav") + "tone.wav"
	var pcm: PackedFloat32Array = PackedFloat32Array()
	pcm.resize(4410)
	for i in pcm.size():
		pcm[i] = 0.5 * sin(TAU * 440.0 * float(i) / 44100.0)
	check(write_wav_mono16(path, pcm, 44100), "write_wav_mono16")
	var stream: AudioStreamWAV = AudioStreamWAV.load_from_file(path)
	check(stream != null, "Godot가 읽을 수 있다")
	if stream != null:
		check_near(stream.get_length(), 0.1, 0.001, "길이 0.1초")


func test_order() -> void:
	section("순서")
	check_eq(_order, ["before_all"], "before_all이 먼저")
