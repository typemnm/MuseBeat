class_name PBFilePicker
extends RefCounted
## 파일 열기/저장 대화상자. 운영체제 대화상자(DisplayServer.file_dialog_show)가 있으면 그것을, 없으면 FileDialog를 쓴다.
## 전부 await로 결과를 받는다. 취소하면 빈 값.
##   var paths: PackedStringArray = await PBFilePicker.open_files("곡 추가", PBFilePicker.AUDIO_FILTERS)
##   var path: String = await PBFilePicker.open_file("채보 가져오기", PBFilePicker.CHART_FILTERS)
##   var out: String = await PBFilePicker.save_file("채보 내보내기", PBFilePicker.CHART_FILTERS, "아티스트 - 제목.pbchart.json")
## 필터 형식: "*.mp3, *.ogg ; 음원 파일"(Godot FileDialog와 같음).
## 테스트: PBFilePicker.override = func(mode: String, filters: PackedStringArray, default_name: String) -> PackedStringArray
##   를 주면 대화상자 없이 그 결과를 돌려준다(mode: "open" | "open_multi" | "save"). 끝나면 Callable()로 되돌린다.

const AUDIO_FILTERS: PackedStringArray = ["*.mp3, *.ogg, *.oga, *.wav ; 음원 파일 (MP3 · OGG · WAV)"]
const CHART_FILTERS: PackedStringArray = ["*.json ; 채보 파일 (JSON)"]

## 테스트용 대체 함수(위 설명)
static var override: Callable = Callable()
## true면 운영체제 대화상자가 있어도 FileDialog를 쓴다
static var force_fallback: bool = false
## 마지막으로 연 폴더(다음 대화상자의 시작 위치)
static var last_dir: String = ""
## 지금 떠 있는 대체 대화상자(테스트·진단용). 없으면 null.
static var active_dialog: FileDialog = null


class _Waiter extends RefCounted:
	signal done(paths: PackedStringArray)
	var fired: bool = false

	func finish(paths: PackedStringArray) -> void:
		if fired:
			return
		fired = true
		done.emit(paths)

	func native_cb(status: bool, selected: PackedStringArray, _filter: int) -> void:
		finish(selected if status else PackedStringArray())


## 파일 하나 열기. 취소면 "".
static func open_file(title: String, filters: PackedStringArray = PackedStringArray()) -> String:
	var r: PackedStringArray = await _run("open", title, filters, "")
	return r[0] if not r.is_empty() else ""


## 여러 파일 열기. 취소면 빈 배열.
static func open_files(title: String, filters: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	return await _run("open_multi", title, filters, "")


## 저장할 경로 고르기(default_name: 처음 채워 둘 파일 이름). 취소면 "".
static func save_file(title: String, filters: PackedStringArray = PackedStringArray(), default_name: String = "") -> String:
	var r: PackedStringArray = await _run("save", title, filters, default_name)
	return r[0] if not r.is_empty() else ""


static func native_available() -> bool:
	return DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE)


static func _start_dir() -> String:
	if not last_dir.is_empty() and DirAccess.dir_exists_absolute(last_dir):
		return last_dir
	var docs: String = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if not docs.is_empty() and DirAccess.dir_exists_absolute(docs):
		return docs
	return OS.get_environment("HOME") if not OS.get_environment("HOME").is_empty() else "/"


static func _run(mode: String, title: String, filters: PackedStringArray, default_name: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if override.is_valid():
		var v: Variant = override.call(mode, filters, default_name)
		if v is PackedStringArray:
			result = v
		elif v is Array:
			result = PackedStringArray(v)
		elif v is String and not str(v).is_empty():
			result = PackedStringArray([str(v)])
		await (Engine.get_main_loop() as SceneTree).process_frame
		return result
	var w: _Waiter = _Waiter.new()
	if native_available() and not force_fallback:
		var dm: DisplayServer.FileDialogMode = DisplayServer.FILE_DIALOG_MODE_OPEN_FILE
		if mode == "open_multi":
			dm = DisplayServer.FILE_DIALOG_MODE_OPEN_FILES
		elif mode == "save":
			dm = DisplayServer.FILE_DIALOG_MODE_SAVE_FILE
		var err: Error = DisplayServer.file_dialog_show(title, _start_dir(), default_name, false, dm, filters, w.native_cb)
		if err == OK:
			result = await w.done
			_remember(result)
			return result
	_open_fallback(mode, title, filters, default_name, w)
	result = await w.done
	_remember(result)
	return result


static func _remember(paths: PackedStringArray) -> void:
	if not paths.is_empty():
		last_dir = paths[0].get_base_dir()


static func _open_fallback(mode: String, title: String, filters: PackedStringArray, default_name: String, w: _Waiter) -> void:
	var dlg: FileDialog = FileDialog.new()
	dlg.mode_overrides_title = false  # 켜 두면 file_mode가 제목을 "Open a File"로 덮는다
	dlg.title = title
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.use_native_dialog = false
	dlg.filters = filters
	dlg.exclusive = true
	dlg.unresizable = false
	match mode:
		"open_multi":
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILES
			dlg.ok_button_text = "열기"
		"save":
			dlg.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			dlg.ok_button_text = "저장"
		_:
			dlg.file_mode = FileDialog.FILE_MODE_OPEN_FILE
			dlg.ok_button_text = "열기"
	dlg.cancel_button_text = "취소"
	dlg.current_dir = _start_dir()
	if mode == "save" and not default_name.is_empty():
		dlg.current_file = default_name
	dlg.file_selected.connect(func(p: String) -> void: w.finish(PackedStringArray([p])))
	dlg.files_selected.connect(func(ps: PackedStringArray) -> void: w.finish(ps))
	dlg.canceled.connect(func() -> void: w.finish(PackedStringArray()))
	dlg.close_requested.connect(func() -> void: w.finish(PackedStringArray()))
	w.done.connect(func(_p: PackedStringArray) -> void:
		if active_dialog == dlg:
			active_dialog = null
		if is_instance_valid(dlg):
			dlg.hide()
			dlg.queue_free())
	var host: Node = PBKit.modal_layer()
	if host == null:
		host = (Engine.get_main_loop() as SceneTree).root
	host.add_child(dlg)
	active_dialog = dlg
	var vp: Vector2 = dlg.get_parent().get_viewport().get_visible_rect().size
	dlg.popup_centered(Vector2i(int(minf(980.0, vp.x * 0.9)), int(minf(640.0, vp.y * 0.85))))
