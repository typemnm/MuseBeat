extends SceneTree
## core_settings_test.gd가 하위 프로세스로 실행하는 도우미(스위트가 아님: 이름이 _test.gd로 끝나지 않는다).
## PB_DATA_DIR 폴더에서 Settings autoload의 값을 바꾸고 곧바로 끝낸다 → 미뤄 둔 저장이 종료 때 디스크에 남는지 본다.
##   PB_PROBE_MODE=quit   : set_value 직후 quit()
##   PB_PROBE_MODE=close  : set_value 직후 창 닫기 요청 알림을 보내고, 그 자리에서 파일에 쓰였는지 출력한 뒤 quit()


func _initialize() -> void:
	var s: Node = root.get_node_or_null("Settings")
	if s == null:
		print("PROBE no-settings")
		quit(2)
		return
	await process_frame  # autoload가 트리 안에서 _ready까지 마친 뒤(그래야 저장이 미뤄진다)
	print("PROBE in-tree=", s.is_inside_tree())
	s.call("set_value", "noteSpeed", 3.5)
	s.call("set_value", "keysTap", [KEY_A, KEY_S, KEY_D, KEY_J, KEY_K, KEY_L])
	var ui: Dictionary = s.get("ui_state")
	ui["probe"] = OS.get_environment("PB_PROBE_MODE")
	s.call("save_ui_state")
	if OS.get_environment("PB_PROBE_MODE") == "close":
		root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
		var text: String = FileAccess.get_file_as_string(PBPaths.root() + "settings.json")
		print("PROBE close-written=", text.contains("3.5"))
	print("PROBE written-before-quit=", FileAccess.get_file_as_string(PBPaths.root() + "settings.json").contains("3.5"))
	print("PROBE quitting")
	quit(0)
