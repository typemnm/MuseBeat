extends SceneTree
## 화면(렌더) 테스트 러너. tests/*_uitest.gd를 모아 실행한다.
##   xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd -- [--suite <이름 일부>] [--verbose] [--keep-data]
## 스크린샷: tests/shots/<이름>.png. 자세한 사용법: tests/README.md

const RunnerCore := preload("res://tests/runner_core.gd")

var _core: RunnerCore
var _headless: bool = false


func _init() -> void:
	_headless = DisplayServer.get_name() == "headless"
	if _headless:
		return
	_core = RunnerCore.new(self, "_uitest.gd", "ui_run")
	_core.prepare()


func _initialize() -> void:
	if _headless:
		printerr("[ui_run] 화면 테스트는 렌더가 필요합니다. --headless 없이 xvfb-run으로 실행하세요 (tests/README.md).")
		quit(1)
		return
	if _core.reexec_exit_code >= 0:
		quit(_core.reexec_exit_code)
		return
	var code: int = await _core.run_all()
	quit(code)
