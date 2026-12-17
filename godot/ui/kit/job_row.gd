class_name PBJobRow
extends PBGlassPanel
## 작업 진행 모달의 한 줄(웹 .job): 이름 · 상태(오른쪽) / 진행 막대 / 단계 설명.
## PBJobsModal.add_job(name)이 만든다.
##   job.set_progress(0.4, "온셋 검출")          # 상태 칸은 "40%"
##   job.set_progress(0.1, "디코드 중", "읽는 중") # 상태 칸 직접 지정
##   job.done()            # 또는 job.done("완료 · 4개 난이도")
##   job.fail("실패", "지원하지 않는 형식이에요")

signal state_changed(job: PBJobRow)

## "wait" | "run" | "done" | "error"
var state: String = "wait"
var progress: float = 0.0
var name_label: Label
var status_label: Label
var stage_label: Label
var bar: PBProgressBar


func _init(p_name: String = "") -> void:
	super._init("shade")
	set_padding(16, 12, 16, 11)
	var v: VBoxContainer = PBKit.vbox(6)
	add_child(v)
	var top: HBoxContainer = PBKit.hbox(16)
	v.add_child(top)
	name_label = PBKit.label(p_name, 16, PBTheme.TEXT, 700)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.clip_text = true
	top.add_child(name_label)
	status_label = PBKit.label("대기 중", 13, PBTheme.TEXT_DIM, 500)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(status_label)
	bar = PBProgressBar.new()
	v.add_child(bar)
	stage_label = PBKit.label(" ", 12, PBTheme.TEXT_FAINT, 500)
	stage_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	stage_label.clip_text = true
	v.add_child(stage_label)


## 진행(0..1)과 단계 설명. stage/status를 null로 두면 단계는 그대로, 상태는 "NN%".
func set_progress(p: float, stage: Variant = null, status: Variant = null) -> void:
	if state == "done" or state == "error":
		return
	progress = clampf(p, 0.0, 1.0)
	state = "run"
	bar.value = progress
	if stage != null:
		stage_label.text = str(stage) if not str(stage).is_empty() else " "
	status_label.text = str(status) if status != null else "%d%%" % int(round(progress * 100.0))
	state_changed.emit(self)


func done(msg: String = "완료") -> void:
	state = "done"
	progress = 1.0
	bar.value = 1.0
	bar.state = "done"
	status_label.text = msg
	status_label.add_theme_color_override("font_color", PBTheme.MINT)
	state_changed.emit(self)


func fail(status: String = "실패", stage: String = "") -> void:
	state = "error"
	bar.value = 1.0
	bar.state = "error"
	status_label.text = status
	stage_label.text = stage if not stage.is_empty() else " "
	status_label.add_theme_color_override("font_color", PBTheme.MAGENTA)
	stage_label.add_theme_color_override("font_color", PBTheme.MAGENTA)
	var sb: StyleBoxFlat = PBTheme.shade_style(12)
	sb.border_color = Color(PBTheme.MAGENTA, 0.4)
	PBTheme.with_margins(sb, 16, 12, 16, 11)
	add_theme_stylebox_override("panel", sb)
	state_changed.emit(self)


func is_finished() -> bool:
	return state == "done" or state == "error"
