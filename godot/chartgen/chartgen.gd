class_name PBChartGen
extends RefCounted
## PRISMA BEAT — 채보 생성 작업(웹 js/chartgen.js의 PB.ChartGen.generate에 해당).
## 음원 디코드(PBAudioDecode.decode_mono)와 분석(PBChartGenCore.analyze)을 별도 Thread에서 돌리고,
## 진행률·결과는 메인 스레드에서 시그널로 알린다.
##
##   var gen := PBChartGen.new()
##   gen.progress.connect(func(p, label): ...)      # p: 0..1, 줄지 않음. label: 웹과 같은 한국어 단계 이름
##   gen.finished.connect(func(analysis): ...)      # Analysis(SPEC.md 2절). analysis.duration = 디코드된 음원 길이
##   gen.failed.connect(func(message): ...)         # 한국어 오류 문구
##   gen.generate(stream, {"bpm": 128})             # bpm: 수동 템포(40..300의 수만 쓰이고 나머지는 자동)
##   gen.cancel()                                   # 취소하면 finished/failed 대신 cancelled만 나온다
##
## 진행률: 디코드가 0..DECODE_SHARE("오디오 디코딩 중"), 나머지 구간에 웹 generate와 같은 진행
## ("오디오 준비 중" 0 → 0.05, 분석 0.05 + 0.95·p, 끝에 1 "완료")을 펼친다.
## 웹 워커처럼 같은 단계 안에서는 0.01 이상 늘었을 때만 알린다(단계 이름이 바뀌거나 1에 닿으면 항상).
##
## opts(선택):
##   bpm: 수동 템포. int/float가 아니면 넘기지 않는다(범위 검사는 코어가 한다. 웹과 같음).
##   decoder: Callable(stream: AudioStream, target_rate: int, on_progress: Callable) -> Dictionary
##            PBAudioDecode.decode_mono 대신 쓸 디코더(테스트용). 결과 형식은 decode_mono와 같다.
##            on_progress(p, label)가 true를 돌려주면 디코드를 멈춰야 한다(취소).
##   debug: bool — 코어의 debug 출력을 결과에 넣는다(개발용).

signal progress(p: float, label: String)        ## 메인 스레드에서 발생
signal finished(analysis: Dictionary)           ## 메인 스레드에서 발생
signal failed(message: String)                  ## 메인 스레드에서 발생
signal cancelled()                              ## cancel() 뒤 작업이 실제로 멈췄을 때(메인 스레드). PORT_SPEC에 더한 시그널

const DECODE_SHARE: float = 0.3
const ERR_EMPTY: String = "오디오 데이터가 비어 있습니다"            # 웹 chartgen.js와 같은 문구
const ERR_BAD_RESULT: String = "분석 결과가 올바르지 않습니다"       # 웹 ui.js와 같은 문구
const ERR_BUSY: String = "이미 채보를 생성하는 중이에요"
const ERR_THREAD: String = "분석 스레드를 시작하지 못했어요"

var _thread: Thread = null
var _cancel: bool = false
var _keep: PBChartGen = null      # 작업 중에는 스스로를 붙잡아 둔다(호출자가 참조를 버려도 스레드가 끝날 때까지 유지)
var _last_p: float = 0.0          # 메인 스레드에서 마지막으로 낸 값(줄지 않게)
var _sent_p: float = -1.0         # 작업 스레드에서 마지막으로 보낸 값(0.01 간격 솎기)
var _sent_label: String = ""
var _job: int = 0                 # 작업 번호. 이미 정리한 작업의 늦은 _done 호출을 버리는 데 쓴다


## 음원을 디코드하고 분석한다. 결과는 finished / failed 시그널로 온다(항상 호출 뒤 메인 스레드에서).
func generate(stream: AudioStream, opts: Dictionary = {}) -> void:
	if stream == null:
		_fail_later(ERR_EMPTY)
		return
	_start({"stream": stream, "opts": opts})


## 이미 디코드된 모노 샘플(-1..1)로 분석한다(테스트·도구용). sample_rate가 22050이 아니면 웹 prepare()처럼
## 먼저 PBChartGenCore.resample로 맞춘 뒤 분석하고, analysis.duration은 원본 길이(샘플 수 / sample_rate)로 둔다.
func generate_from_samples(samples: PackedFloat32Array, sample_rate: float, opts: Dictionary = {}) -> void:
	if samples.is_empty() or not (sample_rate > 0.0):
		_fail_later(ERR_EMPTY)
		return
	_start({"samples": samples, "sampleRate": sample_rate, "opts": opts})


## 진행 중인 작업을 멈춘다. 멈추면 cancelled 시그널이 나오고 finished/failed는 나오지 않는다.
func cancel() -> void:
	if _thread != null:
		_cancel = true


func is_running() -> bool:
	return _thread != null


## 취소하고 작업 스레드가 실제로 멈출 때까지 메인 스레드에서 최대 timeout_ms 기다린다(앱 종료용).
## 멈추면 스레드를 거두고 cancelled 시그널을 지금(동기로) 낸 뒤 true를 돌려준다. 이미 멈춰 있으면 true.
## 시간 안에 멈추지 않으면 false(스레드는 계속 돌다가 평소처럼 지연 호출로 정리된다).
func cancel_and_wait(timeout_ms: int) -> bool:
	if _thread == null:
		return true
	_cancel = true
	var until: int = Time.get_ticks_msec() + maxi(0, timeout_ms)
	while _thread.is_alive() and Time.get_ticks_msec() < until:
		OS.delay_msec(4)
	if _thread.is_alive():
		return false
	_done({"cancelled": true, "job": _job})
	return true


# ---------------------------------------------------------------- 내부
func _fail_later(msg: String) -> void:
	failed.emit.call_deferred(msg)


func _start(job: Dictionary) -> void:
	if _thread != null:
		_fail_later(ERR_BUSY)
		return
	_cancel = false
	_last_p = 0.0
	_sent_p = -1.0
	_sent_label = ""
	_job += 1
	job["job"] = _job
	_thread = Thread.new()
	_keep = self
	if _thread.start(_work.bind(job)) != OK:
		_thread = null
		_keep = null
		_fail_later(ERR_THREAD)


## 작업 스레드에서 실행된다.
func _work(job: Dictionary) -> void:
	var jid: int = int(job["job"])
	var opts: Dictionary = job["opts"]
	var core_opts: Dictionary = {}
	var bpm: Variant = opts.get("bpm")
	if typeof(bpm) == TYPE_INT or typeof(bpm) == TYPE_FLOAT:
		core_opts["bpm"] = bpm
	if bool(opts.get("debug", false)):
		core_opts["debug"] = true
	var base: float = 0.0
	var samples: PackedFloat32Array
	var sr: float
	var duration: float
	if job.has("stream"):
		_send(0.0, "오디오 디코딩 중")
		var dec_progress: Callable = func(p: float, _label: String) -> bool:
			_send(DECODE_SHARE * clampf(p, 0.0, 1.0), "오디오 디코딩 중")
			return _cancel
		var decoder: Variant = opts.get("decoder")
		var dec: Dictionary
		if decoder is Callable and (decoder as Callable).is_valid():
			dec = (decoder as Callable).call(job["stream"], PBChartGenCore.SAMPLE_RATE, dec_progress)
		else:
			dec = PBAudioDecode.decode_mono(job["stream"], PBChartGenCore.SAMPLE_RATE, dec_progress)
		if _cancel:
			_done.call_deferred({"cancelled": true, "job": jid})
			return
		if not bool(dec.get("ok", false)):
			var msg: String = str(dec.get("error", ""))
			_done.call_deferred({"error": msg if not msg.is_empty() else ERR_EMPTY, "job": jid})
			return
		samples = dec.get("samples", PackedFloat32Array())
		sr = float(dec.get("sampleRate", PBChartGenCore.SAMPLE_RATE))
		duration = float(dec.get("duration", 0.0))
		if samples.is_empty() or not (sr > 0.0):
			_done.call_deferred({"error": ERR_EMPTY, "job": jid})
			return
		if not (duration > 0.0) or not is_finite(duration):
			duration = samples.size() / sr
		base = DECODE_SHARE
	else:
		samples = job["samples"]
		sr = float(job["sampleRate"])
		duration = samples.size() / sr
	var span: float = 1.0 - base
	# 웹 generate: report(0, '오디오 준비 중') → prepare(22050 Hz로 리샘플) → report(0.05, '오디오 준비 중')
	_send(base, "오디오 준비 중")
	if absf(sr - PBChartGenCore.SR) > 0.5:
		samples = PBChartGenCore.resample(samples, sr, PBChartGenCore.SR)
		sr = PBChartGenCore.SR
	if _cancel:
		_done.call_deferred({"cancelled": true, "job": jid})
		return
	_send(base + span * 0.05, "오디오 준비 중")
	core_opts["on_progress"] = func(p: float, label: String) -> void:
		_send(base + span * (0.05 + 0.95 * p), label)
	core_opts["should_cancel"] = func() -> bool:
		return _cancel
	var analysis: Dictionary = PBChartGenCore.analyze(samples, sr, core_opts)
	if _cancel:
		_done.call_deferred({"cancelled": true, "job": jid})
		return
	if analysis.is_empty() or typeof(analysis.get("charts")) != TYPE_DICTIONARY:
		_done.call_deferred({"error": ERR_BAD_RESULT, "job": jid})
		return
	if is_finite(duration):
		analysis["duration"] = duration    # 웹 finish(): analysis.duration = audioBuffer.duration
	_done.call_deferred({"analysis": analysis, "job": jid})


## 작업 스레드 → 메인 스레드 진행률. 같은 단계 안에서는 0.01 간격으로 솎고, 단계 이름이 바뀌거나 1에 닿으면 항상 보낸다.
func _send(p: float, label: String) -> void:
	if p - _sent_p >= 0.01 or p >= 1.0 or label != _sent_label:
		_sent_p = p
		_sent_label = label
		_report.call_deferred(p, label)


## 메인 스레드. 웹 report(): 줄지 않게, 1을 넘지 않게.
func _report(p: float, label: String) -> void:
	if _thread == null or _cancel:
		return
	p = maxf(_last_p, minf(1.0, p))
	_last_p = p
	progress.emit(p, label)


## 메인 스레드. 스레드를 정리하고 결과 시그널을 낸다.
func _done(r: Dictionary) -> void:
	if _thread == null or int(r.get("job", -1)) != _job:
		return    # 이미 정리한 작업(cancel_and_wait 뒤의 늦은 지연 호출 등)
	if _thread != null:
		_thread.wait_to_finish()
	_thread = null
	# 시그널을 다 낼 때까지 지역 변수로 살려 둔다(함수가 끝나면 놓음)
	var me: PBChartGen = _keep if _keep != null else self
	_keep = null
	if me._cancel or r.has("cancelled"):
		me._cancel = false
		me.cancelled.emit()
	elif r.has("error"):
		me.failed.emit(str(r["error"]))
	else:
		# 웹 finish(): report(1, '완료') 뒤 resolve
		me._last_p = 1.0
		me.progress.emit(1.0, "완료")
		me.finished.emit(r["analysis"])
