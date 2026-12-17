extends RefCounted
## 곡 추가(웹 addFiles/processQueue/processFile/onAddSessionClosed). 파일 대화상자·창에 끌어다 놓기·테스트가 모두
## add_files(paths)로 들어온다. 파일마다 작업 진행 모달에 한 줄: 읽기 → 디코드 → 채보 생성(PBChartGen 단계 이름) → 저장.
## 한 번에 한 파일씩 처리하고, 실패한 파일은 그 줄에만 한국어로 표시하고 다음 파일로 넘어간다.
## 곡 선택 화면이 비활성(다른 화면이 보이는 중)이어도 돌아가도록 노드가 아닌 RefCounted로 둔다.
##   const AddSongs := preload("res://ui/select/add_songs.gd")
##   var adder := AddSongs.new()
##   adder.on_refresh = func(select_id: String) -> void: ...      # 큐가 끝났을 때(모달은 아직 열림)
##   adder.on_session_closed = func(added: PackedStringArray, failed: int) -> void: ...
##   adder.add_files(paths)

const Bg := preload("res://ui/select/bg.gd")
const SongCache := preload("res://ui/select/song_cache.gd")

const MIN_DURATION := 3.0
const ERR_TOO_SHORT := "음원이 너무 짧아요 (3초 이상 필요)"
const ERR_SAVE := "라이브러리에 저장하지 못했어요"
const ERR_CANCELLED := "취소했어요"

var on_refresh: Callable = Callable()
var on_session_closed: Callable = Callable()

var _session: _Session = null
var _queue: Array = []          # [{path, job, session}]
var _running: bool = false
var _gen: PBChartGen = null


class _Session extends RefCounted:
	var jm: PBJobsModal
	var added: PackedStringArray = PackedStringArray()
	var failed: int = 0
	var closed: bool = false
	var cancelled: bool = false


class _Wait extends RefCounted:
	signal done(result: Dictionary)
	var fired: bool = false

	func finish(r: Dictionary) -> void:
		if fired:
			return
		fired = true
		done.emit(r)


## 처리 중인 세션이 있는지(모달이 열려 있거나 큐가 돌고 있음)
func is_active() -> bool:
	return _running or (_session != null and not _session.closed)


## 지금 세션의 작업 모달(없으면 null). 테스트용.
func jobs_modal() -> PBJobsModal:
	return _session.jm if _session != null and not _session.closed else null


## 파일 추가. 경로가 비었으면 아무것도 하지 않는다.
func add_files(paths: PackedStringArray) -> void:
	var files: PackedStringArray = PackedStringArray()
	for p in paths:
		if not p.strip_edges().is_empty():
			files.append(p)
	if files.is_empty():
		return
	var r: Node = PBKit.router()
	if r != null and str(r.get("current")) == "play":
		PBKit.toast("플레이 중에는 곡을 추가할 수 없어요", "err")
		return
	if _session == null or _session.closed or _session.jm.is_closing():
		var layer: Control = PBKit.modal_layer()
		if layer != null:
			for c in layer.get_children():
				var m: PBModal = c as PBModal
				if m != null and not m.is_closing() and not m.closable:
					PBKit.toast("다른 작업이 끝난 뒤에 다시 시도해 주세요", "err")
					return
		PBKit.close_all_modals()
		var s: _Session = _Session.new()
		s.jm = PBKit.jobs("곡 추가")
		s.jm.closed.connect(func(_v: Variant) -> void: _on_session_closed(s))
		_session = s
	for p in files:
		_queue.append({"path": p, "job": _session.jm.add_job(p.get_file()), "session": _session})
	if not _running:
		_process_queue()


func _process_queue() -> void:
	_running = true
	while not _queue.is_empty():
		var item: Dictionary = _queue.pop_front()
		await _process_file(item)
	_running = false
	var s: _Session = _session
	if s != null and not s.closed and is_instance_valid(s.jm) and s.jm.is_inside_tree():
		s.jm.finish()
		if not s.added.is_empty() and on_refresh.is_valid():
			on_refresh.call(s.added[0])


func _process_file(item: Dictionary) -> void:
	var path: String = item["path"]
	var job: Variant = item["job"]     # 모달이 닫히면 줄이 먼저 사라질 수 있어 타입 없이 받고 쓸 때마다 확인한다
	var s: _Session = item["session"]
	if s.cancelled:
		_fail(s, job, "실패", ERR_CANCELLED)
		return
	var guess: Dictionary = PBUtil.parse_file_name(path.get_file())
	_progress(job, 0.02, "파일 읽는 중")
	var r: Variant = await Bg.run(func() -> Variant:
		var res: Dictionary = PBAudioDecode.load_stream(path)
		return res)
	if s.cancelled:
		_fail(s, job, "실패", ERR_CANCELLED)
		return
	_progress(job, 0.05, "오디오 디코딩 중")
	var dec: Dictionary = r if r is Dictionary else {}
	if not bool(dec.get("ok", false)) or not (dec.get("stream") is AudioStream):
		var msg: String = str(dec.get("error", PBAudioDecode.ERR_CORRUPT))
		_fail(s, job, "실패" if msg == PBAudioDecode.ERR_READ else "디코드 실패", msg)
		return
	var stream: AudioStream = dec["stream"]
	var dur: float = float(dec.get("duration", stream.get_length()))
	if not (dur >= MIN_DURATION):
		_fail(s, job, "디코드 실패", ERR_TOO_SHORT)
		return
	var g: Dictionary = await run_chartgen(stream, job as PBJobRow if is_instance_valid(job) else null, null, func(gen: PBChartGen) -> void: _gen = gen)
	_gen = null
	if s.cancelled or bool(g.get("cancelled", false)):
		_fail(s, job, "실패", ERR_CANCELLED)
		return
	if not bool(g.get("ok", false)):
		_fail(s, job, "실패", str(g.get("error", "")))
		return
	_progress(job, 0.96, "라이브러리에 저장 중")
	var info: Dictionary = {
		"title": str(guess.get("title", "")),
		"artist": str(guess.get("artist", "")),
		"sourcePath": path,
		"fileName": path.get_file(),
		"analysis": g["analysis"],
	}
	var st: Node = _storage()
	var id_v: Variant = ""
	if st != null:
		id_v = await Bg.run(func() -> Variant: return st.call("add_song", info))
	var id: String = str(id_v) if id_v != null else ""
	if id.is_empty():
		_fail(s, job, "실패", ERR_SAVE)
		return
	SongCache.put(id, stream)
	s.added.append(id)
	if is_instance_valid(job):
		var row: PBJobRow = job as PBJobRow
		row.done("완료")
		var artist: String = str(guess.get("artist", ""))
		row.stage_label.text = (artist + " — " if not artist.is_empty() else "") + str(guess.get("title", ""))


## Storage autoload(메인 스레드에서 찾는다)
static func _storage() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Storage") if tree != null else null


func _fail(s: _Session, job: Variant, status: String, msg: String) -> void:
	s.failed += 1
	if is_instance_valid(job):
		(job as PBJobRow).fail(status, msg)


static func _progress(job: Variant, p: float, label: String) -> void:
	if is_instance_valid(job):
		(job as PBJobRow).set_progress(p, label)


func _on_session_closed(s: _Session) -> void:
	s.closed = true
	if _session == s:
		_session = null
	if on_session_closed.is_valid():
		on_session_closed.call(s.added, s.failed)


## 진행 중인 작업을 모두 멈춘다(화면을 떠날 때·종료할 때). 남은 파일은 "취소했어요"로 표시하고 모달을 닫는다.
## 이미 저장된 곡은 그대로 남는다. wait_ms > 0이면(앱 종료) 채보 생성 스레드가 멈출 때까지 최대 그만큼 기다린다.
func cancel_all(wait_ms: int = 0) -> void:
	var gen: PBChartGen = _gen
	var s: _Session = _session
	if s != null:
		s.cancelled = true
	for item: Dictionary in _queue:
		var it_s: _Session = item["session"]
		_fail(it_s, item["job"], "실패", ERR_CANCELLED)
	_queue.clear()
	if _gen != null and _gen.is_running():
		_gen.cancel()
	if s != null and not s.closed and is_instance_valid(s.jm) and s.jm.is_inside_tree():
		s.jm.finish()
		s.jm.close("close")
	if wait_ms > 0:
		wait_gen_stopped(gen, wait_ms)


## 앱 종료용: 취소한 생성기의 작업 스레드가 실제로 끝날 때까지 메인 스레드에서 기다린다(최대 timeout_ms).
## 스레드가 돌고 있는 채로 엔진이 내려가면 스크립트가 먼저 해제되어 프로세스가 죽는다.
## 종료 중에는 지연 호출이 다시 돌지 않을 수 있어서 PBChartGen.cancel_and_wait가 스레드를 지금 거두고 cancelled를 동기로 낸다.
static func wait_gen_stopped(gen: PBChartGen, timeout_ms: int) -> void:
	if gen == null or not is_instance_valid(gen):
		return
	gen.cancel_and_wait(timeout_ms)


## 채보 생성(웹 runChartGen): 진행을 0.08 + p·0.86으로 job에 표시한다. bpm이 40..300의 수면 수동 템포.
## on_start(gen)으로 생성기를 받아 두면 취소할 수 있다. → {ok, analysis, error, cancelled}
static func run_chartgen(stream: AudioStream, job: PBJobRow, bpm: Variant, on_start: Callable = Callable()) -> Dictionary:
	if is_instance_valid(job):
		job.set_progress(0.08, "분석 준비 중")
	var gen: PBChartGen = PBChartGen.new()
	if on_start.is_valid():
		on_start.call(gen)
	var w: _Wait = _Wait.new()
	gen.progress.connect(func(p: float, label: String) -> void:
		if is_instance_valid(job):
			job.set_progress(0.08 + clampf(p, 0.0, 1.0) * 0.86, label if not label.is_empty() else "분석 중"))
	gen.finished.connect(func(an: Dictionary) -> void:
		if an.get("charts") is Dictionary:
			w.finish({"ok": true, "analysis": an})
		else:
			w.finish({"ok": false, "error": "분석 결과가 올바르지 않습니다"}))
	gen.failed.connect(func(msg: String) -> void: w.finish({"ok": false, "error": msg}))
	gen.cancelled.connect(func() -> void: w.finish({"ok": false, "cancelled": true, "error": ERR_CANCELLED}))
	var opts: Dictionary = {}
	if PBUtil.is_valid_bpm(bpm):
		opts["bpm"] = float(bpm)
	gen.generate(stream, opts)
	var res: Dictionary = await w.done
	return res
