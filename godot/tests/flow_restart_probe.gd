extends SceneTree
## flow_uitest.gd가 하위 프로세스로 실행하는 도우미(스위트가 아님: 이름이 _uitest.gd로 끝나지 않는다).
## 같은 PB_DATA_DIR(부모가 물려줌)로 새로 뜬 Godot에서 autoload가 디스크에서 읽은 값과, 메인 씬을 열어
## 곡 선택 화면으로 갔을 때 복원된 곡·난이도를 PROBE 줄로 출력한다.


func _initialize() -> void:
	await process_frame
	var settings: Node = root.get_node("Settings")
	var storage: Node = root.get_node("Storage")
	var songs: Array = storage.call("list_songs")
	print("PROBE count=", songs.size())
	print("PROBE noteSpeed=", settings.get("data")["noteSpeed"])
	for m: Dictionary in songs:
		var best: Variant = (m.get("best", {}) as Dictionary).get("hard")
		if best is Dictionary:
			print("PROBE best_hard=", int((best as Dictionary).get("score", 0)))
	change_scene_to_file("res://main.tscn")
	for i in 5:
		await process_frame
	var router: Node = current_scene
	router.call("go", "select", {}, "none")
	await create_timer(1.0).timeout
	var st: Dictionary = (router.call("screen", "select") as Node).call("debug_state")
	print("PROBE select songId=", st["songId"], " diff=", st["diff"])
	router.call("go", "title", {}, "none")
	root.get_node("AudioEngine").call("stop_preview")
	await create_timer(0.6).timeout
	root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	unload_current_scene()
	await process_frame
	print("PROBE done")
	quit(0)
