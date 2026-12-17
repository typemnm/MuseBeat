class_name PBJobsModal
extends PBModal
## 작업 진행 모달(웹 openJobsModal). 작업 목록 + 머리의 요약("1 / 4 처리됨", "완료 3 · 실패 1") +
## 닫기 버튼("처리 중…" 비활성 → finish() 뒤 "확인"). 처리 중에는 Esc·배경 클릭으로 닫히지 않는다.
##   var jm: PBJobsModal = PBKit.jobs("곡 추가")
##   var job: PBJobRow = jm.add_job("Aurora Lane - 프리즘.wav")
##   job.set_progress(0.3, "온셋 검출")
##   job.done()
##   jm.finish()                         # 모든 작업이 끝났을 때(닫기 버튼 켜짐, 포커스)
##   await jm.closed                     # 사용자가 확인을 누르면 "close"
## auto_finish = true면 모든 작업이 끝나는 순간 finish()를 부른다(기본 false).

var list: VBoxContainer
var auto_finish: bool = false
var _jobs: Array[PBJobRow] = []
var _busy: bool = false


## PBKit.jobs(title)가 부른다.
func open_jobs(title: String) -> void:
	list = PBKit.vbox(11)
	open({
		"title": title,
		"body": list,
		"wide": true,
		"closable": false,
		"esc_value": "close",
		"body_max_height": 450.0,
		"buttons": [{"label": "처리 중…", "value": "close", "kind": "primary", "disabled": true, "id": "jobs-close"}],
	})
	_summary()


## 작업 줄 추가. 처리 중 상태가 된다.
func add_job(job_name: String) -> PBJobRow:
	var j: PBJobRow = PBJobRow.new(job_name)
	list.add_child(j)
	_jobs.append(j)
	j.state_changed.connect(func(_j: PBJobRow) -> void: _on_job_changed())
	set_busy(true)
	_summary()
	_scroll_to.call_deferred(j)
	return j


func _scroll_to(j: PBJobRow) -> void:
	if is_instance_valid(j) and _scroll != null:
		_scroll.ensure_control_visible(j)


func get_jobs() -> Array[PBJobRow]:
	return _jobs.duplicate()


func set_busy(busy: bool) -> void:
	_busy = busy
	closable = not busy
	var b: PBButton = get_button("jobs-close")
	if b != null:
		b.disabled = busy
		b.text = "처리 중…" if busy else "확인"
		b.queue_redraw()
		if not busy and is_inside_tree() and not is_closing():
			b.grab_focus()


func is_busy() -> bool:
	return _busy


## 모든 작업이 끝났을 때 부른다(닫기 버튼을 켠다).
func finish() -> void:
	set_busy(false)


func _on_job_changed() -> void:
	_summary()
	if auto_finish and _busy:
		for j in _jobs:
			if not j.is_finished():
				return
		finish()


## 머리 요약(웹 summary)
func _summary() -> void:
	var all: int = _jobs.size()
	var ok: int = 0
	var bad: int = 0
	for j in _jobs:
		if j.state == "done":
			ok += 1
		elif j.state == "error":
			bad += 1
	var busy: int = all - ok - bad
	if busy > 0:
		set_sub("%d / %d 처리됨" % [ok + bad, all])
	else:
		set_sub("완료 %d" % ok + (" · 실패 %d" % bad if bad > 0 else ""))
