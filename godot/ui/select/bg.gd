extends RefCounted
## 메인 스레드를 막지 않고 함수를 WorkerThreadPool에서 돌린 뒤 결과를 메인 스레드에서 받는다(곡 선택 화면 전용 도우미).
##   const Bg := preload("res://ui/select/bg.gd")
##   var r: Variant = await Bg.run(func() -> Variant: return PBAudioDecode.load_stream(path))
## fn은 작업 스레드에서 돈다: 씬 트리·노드를 건드리지 말 것(Storage의 파일 API, PBAudioDecode, PBChartFile은 안전).
## 결과는 항상 다음 유휴 시점(call_deferred) 이후 메인 스레드로 돌아온다.

## 아직 끝나지 않은 작업 수(테스트·종료 확인용)
static var pending: int = 0


class _Job extends RefCounted:
	signal done(result: Variant)
	var task_id: int = -1

	func finish(r: Variant) -> void:
		if task_id >= 0:
			WorkerThreadPool.wait_for_task_completion(task_id)
			task_id = -1
		done.emit(r)


static func run(fn: Callable) -> Variant:
	var job: _Job = _Job.new()
	pending += 1
	job.task_id = WorkerThreadPool.add_task(func() -> void:
		var r: Variant = fn.call()
		job.finish.call_deferred(r))
	var result: Variant = await job.done
	pending -= 1
	return result
