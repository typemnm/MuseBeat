extends RefCounted
## 곡 메뉴와 그 모달들(웹 openSongMenu, openEditInfo, openSongOffset, openBpmModal, regenerateChart,
## exportChart, pickChartFile/importChartFile, deleteSongFlow). 문구·순서·활성 규칙은 웹과 같다.
##   const SongMenu := preload("res://ui/select/song_menu.gd")
##   var menu := SongMenu.new()
##   menu.refresh = func(select_id: String) -> void: ...     # 라이브러리를 다시 읽고 그 곡을 고른다("" = 지금 선택 유지)
##   menu.stop_preview = func() -> void: ...
##   menu.schedule_preview = func(ms: int) -> void: ...
##   menu.open(song_meta)

const Bg := preload("res://ui/select/bg.gd")
const SongCache := preload("res://ui/select/song_cache.gd")
const AddSongs := preload("res://ui/select/add_songs.gd")

const OFFSET_MIN := -300
const OFFSET_MAX := 300
const BPM_INPUT_RE := "^\\d{1,3}(\\.\\d{0,3})?$"

var refresh: Callable = Callable()
var stop_preview: Callable = Callable()
var schedule_preview: Callable = Callable()

var _gen: PBChartGen = null
var _regen_jm: PBJobsModal = null
var _busy_regen: bool = false


# ================================================================ 메뉴
func open(song: Dictionary) -> PBModal:
	if song.is_empty():
		return null
	PBKit.sfx("uiSelect")
	var list: PBMenuList = PBMenuList.new()
	var off: int = int(round(float(song.get("offsetMs", 0.0))))
	list.add_item("edit", "정보 편집", "제목 · 아티스트")
	list.add_item("offset", "곡별 오프셋", ("+" if off > 0 else "") + str(off) + " ms")
	list.add_item("bpm", "BPM 조정", "BPM " + PBUtil.format_bpm(song.get("bpm")) + (" · 수동 지정" if PBUtil.is_valid_bpm(song.get("bpmOverride")) else " · 자동 감지"))
	list.add_item("regen", "채보 재생성", "음원을 다시 분석")
	list.add_item("export", "채보 내보내기", "JSON 파일로 저장")
	list.add_item("import", "채보 가져오기", "JSON 파일에서 불러오기")
	list.add_item("delete", "곡 삭제", "되돌릴 수 없음", "danger")
	var m: PBModal = PBKit.modal({
		"title": "곡 메뉴",
		"sub": str(song.get("title", "")),
		"body": list,
		"buttons": [{"label": "닫기", "value": null}],
		"focus": list.get_item("edit"),
	})
	list.item_activated.connect(func(act: String) -> void:
		if m.is_closing():
			return
		m.close("act")
		await _wait(0.06)
		run_action(act, song))
	return m


## 메뉴 항목 실행(테스트도 쓴다). act: edit | offset | bpm | regen | export | import | delete
func run_action(act: String, song: Dictionary) -> void:
	match act:
		"edit":
			edit_info(song)
		"offset":
			song_offset(song)
		"bpm":
			bpm_modal(song)
		"regen":
			regenerate(song)
		"export":
			export_chart(song)
		"import":
			pick_chart_file(song)
		"delete":
			delete_song(song)


static func _wait(sec: float) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	await tree.create_timer(sec, true).timeout


static func _storage() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Storage") if tree != null else null


static func _settings() -> Node:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Settings") if tree != null else null


func _refresh(select_id: String = "") -> void:
	if refresh.is_valid():
		refresh.call(select_id)


static func _signed(v: int) -> String:
	return ("+" if v > 0 else "") + str(v)


static func _empty_best() -> Dictionary:
	var best: Dictionary = {}
	for d: String in PBUtil.DIFFS:
		best[d] = null
	return best


# ================================================================ 정보 편집
func edit_info(song: Dictionary) -> PBModal:
	var form: VBoxContainer = PBKit.vbox(14)
	var f_title: PBTextField = PBTextField.new("제목", str(song.get("title", "")), "", 200)
	var f_artist: PBTextField = PBTextField.new("아티스트", str(song.get("artist", "")), "", 200)
	f_title.name = "EdTitle"
	f_artist.name = "EdArtist"
	form.add_child(f_title)
	form.add_child(f_artist)
	var mh: Array = [null]   # 람다는 지역 변수를 값으로 잡으므로 상자에 담는다
	var save: Callable = func() -> void:
		var dlg: PBModal = mh[0]
		if dlg == null or dlg.is_closing():
			return
		var title: String = PBUtil.js_trim(f_title.text)
		var artist: String = PBUtil.js_trim(f_artist.text)
		if title.is_empty():
			PBKit.toast("제목을 입력해 주세요", "err")
			f_title.grab_input_focus()
			return
		var st: Node = _storage()
		var ok: bool = st != null and bool(st.call("update_song", str(song.get("id", "")), {"title": title, "artist": artist}))
		if ok:
			dlg.close("saved")
			PBKit.toast("곡 정보를 저장했어요", "ok")
			_refresh(str(song.get("id", "")))
		else:
			PBKit.toast("저장하지 못했어요: 곡 파일을 쓰지 못했어요", "err")
	var m: PBModal = PBKit.modal({
		"title": "정보 편집",
		"body": form,
		"focus": f_title.line_edit,
		"buttons": [{"label": "취소", "value": null}, {"label": "저장", "value": "save", "kind": "primary"}],
		"on_button": func(v: Variant, _m: PBModal) -> bool:
			if typeof(v) == TYPE_STRING and v == "save":
				save.call()
				return false
			return true,
		"on_submit": save,
	})
	mh[0] = m
	return m


# ================================================================ 곡별 오프셋
func song_offset(song: Dictionary) -> PBModal:
	var val: Array[int] = [int(round(float(song.get("offsetMs", 0.0))))]
	var st: Node = _settings()
	var global_off: int = 0
	if st != null:
		global_off = int(round(float((st.get("data") as Dictionary).get("audioOffsetMs", 0))))
	var body: VBoxContainer = PBKit.vbox(10)
	body.add_child(PBKit.rich("이 곡에만 추가로 적용되는 오프셋입니다. 전체 오디오 오프셋(" + _signed(global_off) + "ms)에 더해집니다.\n양수일수록 노트 판정이 늦어집니다.", 16, PBTheme.TEXT_DIM))
	var row1: HBoxContainer = PBKit.hbox(13)
	var big: HBoxContainer = PBKit.hbox(4)
	big.alignment = BoxContainer.ALIGNMENT_CENTER
	big.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var big_num: Label = PBKit.label("", 38, PBTheme.TEXT, 800)
	big_num.name = "OffsetValue"
	var big_ms: Label = PBKit.label("ms", 16, PBTheme.TEXT_DIM, 600)
	big_ms.size_flags_vertical = Control.SIZE_SHRINK_END
	big_ms.add_theme_constant_override("line_spacing", 0)
	big.add_child(big_num)
	big.add_child(PBKit.margin(big_ms, 0, 0, 0, 8))
	var paint: Callable = func() -> void:
		big_num.text = _signed(val[0])
	var step: Callable = func(d: int) -> void:
		val[0] = 0 if d == 0 else clampi(val[0] + d, OFFSET_MIN, OFFSET_MAX)
		paint.call()
	var mk: Callable = func(label: String, d: int, kind: String, sz: String) -> PBButton:
		var b: PBButton = PBButton.new(label, kind, sz)
		b.press_sfx = "uiMove"
		b.name = "Off%s" % ("p%d" % d if d >= 0 else "m%d" % -d)
		b.pressed.connect(func() -> void: step.call(d))
		return b
	row1.add_child(mk.call("−10", -10, "normal", "md"))
	row1.add_child(big)
	row1.add_child(mk.call("+10", 10, "normal", "md"))
	body.add_child(PBKit.margin(row1, 0, 6, 0, 0))
	var row2: HBoxContainer = PBKit.hbox(13)
	row2.alignment = BoxContainer.ALIGNMENT_CENTER
	row2.add_child(mk.call("−1", -1, "normal", "sm"))
	row2.add_child(mk.call("0으로", 0, "ghost", "sm"))
	row2.add_child(mk.call("+1", 1, "normal", "sm"))
	body.add_child(row2)
	paint.call()
	var m: PBModal = PBKit.modal({
		"title": "곡별 오프셋",
		"sub": str(song.get("title", "")),
		"body": body,
		"buttons": [{"label": "취소", "value": null}, {"label": "저장", "value": "save", "kind": "primary"}],
		"on_key": func(ev: InputEventKey) -> bool:
			var k: Key = PBNav.key_of(ev)
			if k == KEY_LEFT or k == KEY_RIGHT:
				var d: int = (-1 if k == KEY_LEFT else 1) * (10 if PBNav.shift_held(ev) else 1)
				val[0] = clampi(val[0] + d, OFFSET_MIN, OFFSET_MAX)
				PBKit.sfx("uiMove")
				paint.call()
				return true
			return false,
		"on_button": func(v: Variant, _m: PBModal) -> bool:
			if typeof(v) == TYPE_STRING and v == "save":
				var s: Node = _storage()
				var ok: bool = s != null and bool(s.call("update_song", str(song.get("id", "")), {"offsetMs": float(val[0])}))
				if ok:
					PBKit.toast("곡별 오프셋을 " + _signed(val[0]) + "ms로 저장했어요", "ok")
					_refresh(str(song.get("id", "")))
				else:
					PBKit.toast("저장하지 못했어요: 곡 파일을 쓰지 못했어요", "err")
			return true,
	})
	return m


# ================================================================ BPM 조정
func bpm_modal(song: Dictionary) -> PBModal:
	var bpm_v: Variant = song.get("bpm")
	var cur: float = float(bpm_v) if PBUtil.is_num(bpm_v) and is_finite(float(bpm_v)) and float(bpm_v) > 0.0 else 0.0
	var manual: bool = PBUtil.is_valid_bpm(song.get("bpmOverride"))
	var half: float = PBUtil.js_round(cur / 2.0 * 100.0) / 100.0 if cur > 0.0 else 0.0
	var dbl: float = PBUtil.js_round(cur * 2.0 * 100.0) / 100.0 if cur > 0.0 else 0.0
	# state: [target, input_bad] — target: null(자동) | float | "none"(아직 안 고름)
	var state: Dictionary = {"target": "none", "bad": false}

	var body: VBoxContainer = PBKit.vbox(14)
	var now: HBoxContainer = PBKit.hbox(14)
	var now_label: Label = PBKit.label("현재 BPM", 13, PBTheme.TEXT_DIM, 500)
	now_label.add_theme_font_override("font", PBTheme.font_var(500, 0.8))
	now_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	now.add_child(now_label)
	var cur_box: HBoxContainer = PBKit.hbox(4)
	var cur_num: Label = PBKit.label(PBUtil.format_bpm(cur), 32, PBTheme.TEXT, 800)
	cur_num.name = "BpmCurrent"
	var cur_unit: Label = PBKit.label("BPM", 16, PBTheme.TEXT_DIM, 600)
	cur_unit.size_flags_vertical = Control.SIZE_SHRINK_END
	cur_box.add_child(cur_num)
	cur_box.add_child(PBKit.margin(cur_unit, 0, 0, 0, 7))
	now.add_child(cur_box)
	var chip_text: String = "자동 감지"
	if manual:
		chip_text = "수동 지정" + (" · 자동 감지 값 [b]" + PBUtil.format_bpm(song.get("bpmAuto")) + "[/b]" if PBUtil.is_num(song.get("bpmAuto")) and float(song["bpmAuto"]) > 0.0 else "")
	var chip: PBChip = PBChip.new(chip_text, "warn" if manual else "")
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	now.add_child(chip)
	body.add_child(now)

	var opts_row: HBoxContainer = PBKit.hbox(10)
	var b_half: PBButton = PBButton.new("÷2", "normal", "md")
	b_half.sub_text = PBUtil.format_bpm(half) if half > 0.0 else "-"
	b_half.disabled = not PBUtil.is_valid_bpm(half)
	b_half.name = "BpmHalf"
	var b_dbl: PBButton = PBButton.new("×2", "normal", "md")
	b_dbl.sub_text = PBUtil.format_bpm(dbl) if dbl > 0.0 else "-"
	b_dbl.disabled = not PBUtil.is_valid_bpm(dbl)
	b_dbl.name = "BpmDouble"
	var b_auto: PBButton = PBButton.new("자동 감지", "normal", "md")
	b_auto.sub_text = "수동 지정 해제" if manual else "다시 감지"
	b_auto.name = "BpmAuto"
	for b: PBButton in [b_half, b_dbl, b_auto]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.size_flags_stretch_ratio = 1.0
		b.press_sfx = "uiMove"
		opts_row.add_child(b)
	body.add_child(opts_row)

	var field: PBTextField = PBTextField.new("직접 입력 (40–300, 소수점 가능)", "", "예: 174", 8)
	field.name = "BpmInput"
	body.add_child(field)
	var target_label: RichTextLabel = PBKit.rich("", 15, PBTheme.TEXT_DIM)
	target_label.name = "BpmTarget"
	target_label.custom_minimum_size.y = 24
	body.add_child(target_label)
	var note: Label = PBKit.label("재생성하면 이 곡의 모든 난이도 기록이 초기화됩니다.", 13, PBTheme.TEXT_FAINT, 500)
	body.add_child(note)

	var mh: Array = [null]   # 람다는 지역 변수를 값으로 잡으므로 상자에 담는다
	var paint: Callable = func() -> void:
		var dlg: PBModal = mh[0]
		var empty_input: bool = PBUtil.js_trim(field.text).is_empty()
		var t: Variant = state["target"]
		var is_none: bool = typeof(t) == TYPE_STRING
		b_half.picked = empty_input and not is_none and t != null and is_equal_approx(float(t), half)
		b_dbl.picked = empty_input and not is_none and t != null and is_equal_approx(float(t), dbl)
		b_auto.picked = empty_input and not is_none and t == null
		if bool(state["bad"]):
			target_label.text = PBTheme.colored("40~300 사이의 숫자를 입력해 주세요", PBTheme.MAGENTA)
		elif is_none:
			target_label.text = "바꿀 BPM을 고르세요"
		elif t == null:
			target_label.text = "새 BPM " + _target_b("자동 감지")
		else:
			target_label.text = "새 BPM " + _target_b(PBUtil.format_bpm(t))
		if dlg != null:
			var ok: PBButton = dlg.get_button("bpm-ok")
			if ok != null:
				ok.disabled = bool(state["bad"]) or is_none
				ok.queue_redraw()
	var pick: Callable = func(v: Variant) -> void:
		field.line_edit.text = ""
		state["bad"] = false
		state["target"] = v
		paint.call()
	b_half.pressed.connect(func() -> void: pick.call(half))
	b_dbl.pressed.connect(func() -> void: pick.call(dbl))
	b_auto.pressed.connect(func() -> void: pick.call(null))
	field.text_changed.connect(func(_t: String) -> void:
		var raw: String = PBUtil.js_trim(field.text).replace(",", ".")
		if raw.is_empty():
			state["bad"] = false
			state["target"] = "none"
			paint.call()
			return
		var v: float = NAN
		if PBUtil.regex(BPM_INPUT_RE).search(raw) != null:
			v = raw.to_float()
		state["bad"] = not PBUtil.is_valid_bpm(v)
		state["target"] = "none" if bool(state["bad"]) else PBUtil.js_round(v * 1000.0) / 1000.0
		paint.call())
	var submit: Callable = func() -> void:
		var dlg: PBModal = mh[0]
		if dlg == null or dlg.is_closing():
			return
		var t: Variant = state["target"]
		if bool(state["bad"]) or typeof(t) == TYPE_STRING:
			PBKit.sfx("uiBack")
			return
		PBKit.sfx("uiSelect")
		dlg.close("ok")
		await _wait(0.06)
		regenerate(song, {"bpmOverride": t, "confirmed": true})
	var first: Control = b_half if not b_half.disabled else (b_dbl if not b_dbl.disabled else b_auto)
	var m: PBModal = PBKit.modal({
		"title": "BPM 조정",
		"sub": str(song.get("title", "")),
		"body": body,
		"focus": first,
		"buttons": [{"label": "취소", "value": null}, {"label": "재생성", "value": "ok", "kind": "primary", "id": "bpm-ok", "disabled": true}],
		"on_button": func(v: Variant, _m: PBModal) -> bool:
			if typeof(v) == TYPE_STRING and v == "ok":
				submit.call()
				return false
			return true,
		"on_submit": submit,
	})
	mh[0] = m
	paint.call()
	return m


static func _target_b(s: String) -> String:
	return "[color=#%s][font_size=18][b]%s[/b][/font_size][/color]" % [PBTheme.TEXT.to_html(true), s]


# ================================================================ 채보 재생성
## opts.bpmOverride: 수(수동 템포) | null(자동 감지). 없으면 곡에 저장된 값을 그대로 쓴다.
## opts.confirmed: 확인 대화상자를 건너뛴다. 수동 BPM은 재생성이 성공했을 때만 저장한다.
func regenerate(song: Dictionary, opts: Dictionary = {}) -> void:
	var bpm: Variant = opts["bpmOverride"] if opts.has("bpmOverride") else song.get("bpmOverride")
	if not PBUtil.is_valid_bpm(bpm):
		bpm = null
	var id: String = str(song.get("id", ""))
	var title: String = str(song.get("title", ""))
	if not bool(opts.get("confirmed", false)):
		var body: String = PBTheme.strong(PBTheme.esc(title)) + " 의 채보를 음원에서 다시 만듭니다."
		if bpm != null:
			body += "\n수동 지정한 BPM " + PBTheme.strong(PBUtil.format_bpm(bpm)) + " 을(를) 사용합니다."
		body += "\n모든 난이도의 기록이 초기화됩니다."
		var ok: bool = await PBKit.confirm("채보 재생성", body, "재생성")
		if not ok:
			return
	var jm: PBJobsModal = PBKit.jobs("채보 재생성")
	_regen_jm = jm
	_busy_regen = true
	var job: PBJobRow = jm.add_job(title)
	job.set_progress(0.02, "음원 불러오는 중")
	var err: String = ""
	var st: Node = _storage()
	var full: Dictionary = {}
	if st != null:
		var r: Variant = await Bg.run(func() -> Variant: return st.call("get_song", id))
		full = r if r is Dictionary else {}
	if full.is_empty():
		err = "곡을 찾을 수 없어요"
	var stream: AudioStream = null
	if err.is_empty():
		var lr: Dictionary = await SongCache.load_async(id, str(full.get("audioPath", "")))
		if bool(lr.get("ok", false)):
			stream = lr["stream"]
		else:
			err = str(lr.get("error", "음원 데이터를 찾을 수 없습니다"))
	var analysis: Dictionary = {}
	var cancelled: bool = not _busy_regen
	if err.is_empty() and not cancelled:
		var g: Dictionary = await AddSongs.run_chartgen(stream, job, bpm, func(gen: PBChartGen) -> void: _gen = gen)
		_gen = null
		cancelled = bool(g.get("cancelled", false)) or not _busy_regen
		if bool(g.get("ok", false)):
			analysis = g["analysis"]
		else:
			err = str(g.get("error", ""))
	if err.is_empty() and not cancelled:
		AddSongs._progress(job, 0.96, "저장 중")
		var patch: Dictionary = {"analysis": analysis, "best": _empty_best(), "bpmOverride": bpm}
		var saved: Variant = await Bg.run(func() -> Variant: return st.call("update_song", id, patch))
		if not bool(saved):
			err = "곡 파일을 쓰지 못했어요"
	_busy_regen = false
	if _regen_jm == jm:
		_regen_jm = null
	# 취소(화면 이탈·종료)로 모달이 이미 닫혔으면 줄·모달이 해제됐을 수 있다
	var row: PBJobRow = job if is_instance_valid(job) else null
	var live: bool = is_instance_valid(jm)
	if cancelled:
		if row != null:
			row.fail("실패", "채보를 만들지 못했어요: 취소했어요")
		if live:
			jm.finish()
		return
	if not err.is_empty():
		if row != null:
			row.fail("실패", "채보를 만들지 못했어요: " + err)
		if live:
			jm.finish()
		return
	if row != null:
		row.done("완료")
	if live:
		jm.finish()
	PBKit.toast("채보를 다시 만들었어요 · BPM " + PBUtil.format_bpm(bpm) if bpm != null else "채보를 다시 만들었어요", "ok")
	_refresh(id)


func is_busy() -> bool:
	return _busy_regen


## 진행 중인 재생성을 멈춘다(화면을 떠날 때·종료할 때). 곡은 바뀌지 않는다.
## wait_ms > 0이면(앱 종료) 채보 생성 스레드가 멈출 때까지 최대 그만큼 기다린다.
func cancel_all(wait_ms: int = 0) -> void:
	if not _busy_regen:
		return
	_busy_regen = false
	var gen: PBChartGen = _gen
	if _gen != null and _gen.is_running():
		_gen.cancel()
	if is_instance_valid(_regen_jm) and _regen_jm.is_inside_tree() and not _regen_jm.is_closing():
		_regen_jm.finish()
		_regen_jm.close("close")
	if wait_ms > 0:
		AddSongs.wait_gen_stopped(gen, wait_ms)


# ================================================================ 채보 내보내기
func export_chart(song: Dictionary) -> void:
	var id: String = str(song.get("id", ""))
	var st: Node = _storage()
	var full: Dictionary = {}
	if st != null:
		var r: Variant = await Bg.run(func() -> Variant: return st.call("get_song", id))
		full = r if r is Dictionary else {}
	var an_v: Variant = full.get("analysis")
	if full.is_empty() or not (an_v is Dictionary) or not ((an_v as Dictionary).get("charts") is Dictionary):
		PBKit.toast("채보를 내보내지 못했어요: 채보 데이터를 찾을 수 없어요", "err", 4000)
		return
	var data: Dictionary = PBChartFile.make_export(full, an_v)
	var fname: String = PBChartFile.file_name(str(full.get("title", "")), str(full.get("artist", "")))
	var path: String = await PBFilePicker.save_file("채보 내보내기", PBFilePicker.CHART_FILTERS, fname)
	if path.is_empty():
		return
	var text: String = PBChartFile.to_text(data)
	var ok: Variant = await Bg.run(func() -> Variant: return PBUtil.write_text_atomic(path, text))
	if bool(ok):
		PBKit.toast("‘" + path.get_file() + "’ 파일로 내보냈어요", "ok")
	else:
		PBKit.toast("채보를 내보내지 못했어요: 파일을 쓰지 못했어요", "err", 4000)


# ================================================================ 채보 가져오기
func pick_chart_file(song: Dictionary) -> void:
	var id: String = str(song.get("id", ""))
	var path: String = await PBFilePicker.open_file("채보 가져오기", PBFilePicker.CHART_FILTERS)
	if path.is_empty():
		return
	await import_chart_file(id, path)


static func _import_fail(msg: String) -> void:
	PBKit.toast("채보를 가져오지 못했어요 · " + msg, "err", 5000)


## 채보 파일을 곡에 가져온다(웹 importChartFile). 실패하면 곡은 그대로.
func import_chart_file(id: String, path: String) -> void:
	if id.is_empty() or path.is_empty():
		return
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		_import_fail("파일을 읽을 수 없어요")
		return
	var size: int = f.get_length()
	f.close()
	if size > PBChartFile.MAX_BYTES:
		_import_fail("파일이 너무 커요 (5MB 이하만 가져올 수 있어요)")
		return
	var st: Node = _storage()
	var meta: Dictionary = st.call("get_song_meta", id) if st != null else {}
	if meta.is_empty():
		_import_fail("곡을 찾을 수 없어요")
		return
	var dur: float = float(meta.get("duration", 0.0)) if PBUtil.is_num(meta.get("duration")) else 0.0
	var r: Variant = await Bg.run(func() -> Variant: return PBChartFile.parse_file(path, dur))
	var res: Dictionary = r if r is Dictionary else {"ok": false, "error": "파일을 읽을 수 없어요"}
	if not bool(res.get("ok", false)):
		_import_fail(str(res.get("error", "")))
		return
	var file_dur: float = float(res.get("fileDuration", 0.0))
	var diff: float = absf(file_dur - dur)
	var mismatch: bool = diff > 1.0
	var title: String = str(meta.get("title", ""))
	var body: VBoxContainer = PBKit.vbox(12)
	if mismatch:
		var warn: PanelContainer = PanelContainer.new()
		warn.name = "ImportWarn"
		var sb: StyleBoxFlat = PBTheme.box(Color(PBTheme.LEMON, 0.07), 10, Color(PBTheme.LEMON, 0.45), 1)
		PBTheme.with_margins(sb, 14, 10, 14, 10)
		warn.add_theme_stylebox_override("panel", sb)
		var diff_txt: String = str(PBUtil.js_round(diff * 10.0) / 10.0)
		if diff_txt.ends_with(".0"):
			diff_txt = diff_txt.trim_suffix(".0")
		var wt: RichTextLabel = PBKit.rich("파일의 곡 길이(" + PBTheme.strong(PBUtil.format_time(file_dur), PBTheme.LEMON) + ")가 이 곡(" +
			PBTheme.strong(PBUtil.format_time(dur), PBTheme.LEMON) + ")과 " + diff_txt + "초 달라요. 다른 음원용 채보일 수 있어요.", 14, PBTheme.LEMON)
		warn.add_child(wt)
		body.add_child(warn)
	var msg: String = PBTheme.strong(PBTheme.esc(title)) + " 의 채보를 파일의 채보로 바꿉니다.\n모든 난이도의 기록이 초기화됩니다." + ("\n그래도 가져올까요?" if mismatch else "")
	var txt: RichTextLabel = PBKit.rich(msg, 16, PBTheme.TEXT_DIM)
	txt.add_theme_constant_override("line_separation", 8)
	body.add_child(txt)
	var ok: bool = await PBKit.confirm("채보 가져오기", body, "가져오기", false, mismatch)
	if not ok:
		return
	var patch: Dictionary = {"analysis": res["analysis"], "best": _empty_best()}
	var saved: Variant = await Bg.run(func() -> Variant: return st.call("update_song", id, patch))
	if not bool(saved):
		_import_fail("곡 파일을 쓰지 못했어요")
		return
	PBKit.toast("채보를 가져왔어요", "ok")
	_refresh(id)


# ================================================================ 곡 삭제
func delete_song(song: Dictionary) -> void:
	var id: String = str(song.get("id", ""))
	var title: String = str(song.get("title", ""))
	var ok: bool = await PBKit.confirm("곡 삭제", PBTheme.strong(PBTheme.esc(title)) + " 을(를) 삭제할까요?\n음원, 채보, 기록이 모두 사라지며 되돌릴 수 없습니다.", "삭제", true)
	if not ok:
		return
	if stop_preview.is_valid():
		stop_preview.call()
	SongCache.drop(id)
	var st: Node = _storage()
	var done: Variant = false
	if st != null:
		done = await Bg.run(func() -> Variant: return st.call("delete_song", id))
	if not bool(done):
		PBKit.toast("삭제하지 못했어요: 곡 폴더를 지우지 못했어요", "err")
		return
	PBKit.toast("‘" + title + "’ 을(를) 삭제했어요")
	_refresh("")
	if schedule_preview.is_valid():
		schedule_preview.call(200)
