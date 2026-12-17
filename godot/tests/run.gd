extends SceneTree
## 헤드리스 단위 테스트 러너. tests/*_test.gd를 모아 실행한다.
##   godot --headless --path godot -s res://tests/run.gd -- [--suite <이름 일부>[,<…>]] [--file <경로>] [--verbose] [--keep-data] [--timeout <초>]
## 자세한 사용법: tests/README.md

const RunnerCore := preload("res://tests/runner_core.gd")

var _core: RunnerCore


func _init() -> void:
	_core = RunnerCore.new(self, "_test.gd", "run")
	_core.prepare()


func _initialize() -> void:
	if _core.reexec_exit_code >= 0:
		quit(_core.reexec_exit_code)
		return
	var code: int = await _core.run_all()
	quit(code)
