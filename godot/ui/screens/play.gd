extends Control
## 플레이 화면(웹 #screen-play, startGame/createGame/pause 메뉴/onGameFinish).
## params: {songId: String, difficulty: "easy"|"normal"|"hard"|"expert"}
## 1) "불러오는 중…"을 보이며 작업 스레드에서 Storage.get_song(채보)과 음원(PBAudioDecode.load_stream, 곡 선택과 같은 캐시)을 읽는다.
##    실패하면 "곡을 시작할 수 없어요: …" 토스트 후 곡 선택으로 돌아간다.
## 2) 화면 전환이 끝나면 PBGame을 화면 전체에 만들고 시작한다. 설정 스냅샷의 audioOffsetMs = 설정 + 곡별 오프셋.
## 3) Esc(게임이 처리)·창 포커스 잃음 → 일시정지 메뉴: 계속하기(3-2-1) / 다시 시작 / 곡 선택으로. ↑↓ 이동, Enter 선택, Esc 계속하기.
## 4) 곡이 끝나면 오토플레이가 아니면 Storage.save_score_ex로 기록하고 결과 화면으로 간다
##    (params {songId, difficulty, result, newBest, previous, autoplay}).
## 라우터 배경은 play 기본값(hidden)을 그대로 쓴다. 게임이 자기 배경(bgDim)을 그린다.

const SongCache := preload("res://ui/select/song_cache.gd")
const Bg := preload("res://ui/select/bg.gd")

const BG_COLOR := Color("#05071a")
const CREATE_DELAY := 0.12     ## 웹: 화면 전환이 끝난 뒤 캔버스를 재도록 120ms 뒤에 게임을 만든다
const DESTROY_DELAY := 0.32    ## 웹: 결과 화면으로 간 뒤 320ms에 게임을 없앤다

## idle | loading | playing | finished | error
var phase: String = "idle"
var song_id: String = ""
var difficulty: String = "normal"
var song: Dictionary = {}          ## Storage.get_song 결과(메타 + audioPath + analysis)
var stream: AudioStream = null
var game: PBGame = null
var autoplay: bool = false
var paused: bool = false

var stage: Control
var loading: VBoxContainer
var loading_label: Label
var pause_menu: Control
var pause_panel: PBGlassPanel
var pause_song: Label
var btn_resume: PBButton
var btn_restart: PBButton
var btn_quit: PBButton

var _token: int = 0
var _pause_tween: Tween = null


## 일시정지 메뉴 뒤를 덮는 어두운 막(웹 .pause-menu: 가운데가 조금 밝은 방사형)
class _Shade extends Control:
	func _draw() -> void:
		var c: Vector2 = size * 0.5
		var r: float = maxf(size.x, size.y) * 0.75
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.012, 0.016, 0.063, 0.82))
		var steps: int = 10
		for i in steps:
			var k: float = 1.0 - float(i) / float(steps)
			draw_circle(c, r * k, Color(0.043, 0.063, 0.149, 0.035), true, -1.0, true)


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg: ColorRect = ColorRect.new()
	bg.color = BG_COLOR
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	stage = Control.new()
	stage.name = "Stage"
	stage.set_anchors_preset(Control.PRESET_FULL_RECT)
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(stage)

	# 불러오는 중
	loading = PBKit.vbox(19)
	loading.name = "Loading"
	loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	loading.alignment = BoxContainer.ALIGNMENT_CENTER
	loading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gem: PBGem = PBGem.new("spinner")
	gem.custom_minimum_size = Vector2(48, 54)
	gem.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	loading.add_child(gem)
	loading_label = PBKit.label("불러오는 중…", 16, PBTheme.TEXT_DIM, 500)
	loading_label.add_theme_font_override("font", PBTheme.font_var(500, 1.6))
	loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	loading.add_child(loading_label)
	loading.visible = false
	add_child(loading)

	_build_pause()


func _build_pause() -> void:
	pause_menu = _Shade.new()
	pause_menu.name = "PauseMenu"
	pause_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	pause_menu.mouse_filter = Control.MOUSE_FILTER_STOP
	pause_menu.visible = false
	add_child(pause_menu)
	var center: CenterContainer = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pause_menu.add_child(center)
	pause_panel = PBGlassPanel.new()
	pause_panel.set_padding(42, 32, 42, 26)
	pause_panel.custom_minimum_size = Vector2(384, 0)
	center.add_child(pause_panel)
	var col: VBoxContainer = PBKit.vbox(19)
	pause_panel.add_child(col)
	var ribbon: PBRibbon = PBRibbon.new("일시정지", true)
	ribbon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	col.add_child(ribbon)
	pause_song = PBKit.label("", 15, PBTheme.TEXT_DIM, 500)
	pause_song.name = "PauseSong"
	pause_song.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pause_song.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	pause_song.clip_text = true
	pause_song.custom_minimum_size = Vector2(300, 0)
	col.add_child(pause_song)
	var buttons: VBoxContainer = PBKit.vbox(11)
	col.add_child(buttons)
	btn_resume = _pause_button("계속하기", "primary", "resume")
	btn_restart = _pause_button("다시 시작", "normal", "restart")
	btn_quit = _pause_button("곡 선택으로", "normal", "quit")
	for b: PBButton in [btn_resume, btn_restart, btn_quit]:
		buttons.add_child(b)
	var hints: PBKeyHints = PBKeyHints.new([[["↑", "↓"], "이동"], ["Enter", "선택"], ["Esc", "계속하기"]])
	col.add_child(hints)


func _pause_button(text: String, kind: String, act: String) -> PBButton:
	var b: PBButton = PBButton.new(text, kind, "big")
	b.name = "Pause_" + act
	b.press_sfx = ""     # 효과음은 pause_action이 낸다(웹과 같이)
	b.align = 0
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void: pause_action(act))
	return b


# ---------------------------------------------------------------- 화면
func enter(params: Dictionary) -> void:
	_token += 1
	var tok: int = _token
	_destroy_game()
	_close_pause()
	song_id = str(params.get("songId", ""))
	var d: String = str(params.get("difficulty", "normal"))
	difficulty = d if d in PBUtil.DIFFS else "normal"
	song = {}
	stream = null
	if song_id.is_empty():
		# 곡 없이 들어옴(프로그램 오류·키트 테스트): 아무것도 하지 않고 Esc로 곡 선택에 돌아갈 수 있게만 둔다
		phase = "idle"
		loading.visible = false
		return
	phase = "loading"
	loading_label.text = "불러오는 중…"
	loading.visible = true
	var ae: Node = _audio()
	if ae != null:
		ae.call(&"stop_preview")
	var f: Control = get_viewport().gui_get_focus_owner()
	if f != null:
		f.release_focus()
	_load.call_deferred(tok)


func leave() -> void:
	_close_pause()
	loading.visible = false
	if phase == "finished" and game != null:
		# 결과 화면으로 미끄러지는 동안 마지막 장면을 남겨 두었다가 없앤다(웹 320ms)
		var g: PBGame = game
		game = null
		get_tree().create_timer(DESTROY_DELAY).timeout.connect(func() -> void: _free_game(g))
	else:
		_token += 1
		_destroy_game()
	if phase != "finished" and phase != "error":
		phase = "idle"
	# 곡을 음악 시계에서 내린다(멈춘 곡을 붙잡고 있지 않게)
	var ae: Node = _audio()
	if ae != null:
		ae.call(&"music_load", null)


func _audio() -> Node:
	return get_node_or_null(^"/root/AudioEngine")


func _router() -> Node:
	return PBKit.router()


# ---------------------------------------------------------------- 불러오기
## 작업 스레드에서: 곡 정보(+채보)를 읽고 문제가 있으면 {error}
static func _read_song(storage: Object, id: String, diff: String) -> Dictionary:
	if storage == null:
		return {"error": "채보 데이터를 찾을 수 없어요"}
	var s: Dictionary = storage.call(&"get_song", id)
	if s.is_empty():
		var meta: Dictionary = storage.call(&"get_song_meta", id)
		if not meta.is_empty() and not _has_audio_file(storage, id):
			return {"error": "음원 데이터를 찾을 수 없습니다"}
		return {"error": "채보 데이터를 찾을 수 없어요"}
	var an: Variant = s.get("analysis")
	var charts: Variant = (an as Dictionary).get("charts") if an is Dictionary else null
	if not (charts is Dictionary) or not ((charts as Dictionary).get(diff) is Dictionary):
		return {"error": "채보 데이터를 찾을 수 없어요"}
	return {"song": s}


static func _has_audio_file(storage: Object, id: String) -> bool:
	var lib: String = str(storage.call(&"library_dir"))
	if lib.is_empty():
		return false
	var dir: String = lib + id + "/"
	if not DirAccess.dir_exists_absolute(dir):
		return false
	for f: String in DirAccess.get_files_at(dir):
		if f.begins_with("audio.") and not f.ends_with(".part"):
			return true
	return false


func _load(tok: int) -> void:
	if tok != _token:
		return
	var storage: Object = get_node_or_null(^"/root/Storage")
	var id: String = song_id
	var diff: String = difficulty
	var r: Variant = await Bg.run(func() -> Variant: return _read_song(storage, id, diff))
	if tok != _token:
		return
	var rd: Dictionary = r if r is Dictionary else {"error": "채보 데이터를 찾을 수 없어요"}
	if rd.has("error"):
		_abort(str(rd["error"]))
		return
	song = rd["song"]
	var sr: Dictionary = await SongCache.load_async(song_id, str(song.get("audioPath", "")))
	if tok != _token:
		return
	if not bool(sr.get("ok", false)) or not (sr.get("stream") is AudioStream):
		var msg: String = str(sr.get("error", ""))
		_abort(msg if not msg.is_empty() else "음원 데이터를 찾을 수 없습니다")
		return
	stream = sr["stream"]
	# 화면 전환이 끝난 뒤(웹 120ms) 게임을 만든다
	await get_tree().create_timer(CREATE_DELAY).timeout
	var router: Node = _router()
	while tok == _token and router != null and bool(router.call(&"is_transitioning")):
		await get_tree().process_frame
	if tok != _token or not is_visible_in_tree():
		return
	create_game()


func _abort(msg: String) -> void:
	_token += 1
	phase = "error"
	loading.visible = false
	PBKit.toast("곡을 시작할 수 없어요: " + msg, "err", 4000)
	var router: Node = _router()
	if router != null and str(router.get("current")) == "play":
		router.call(&"go", "select", {}, "back")


# ---------------------------------------------------------------- 게임
## 게임을 (다시) 만들고 시작한다(웹 createGame). 다시 시작도 이것.
func create_game() -> void:
	if song.is_empty() or stream == null:
		return
	_destroy_game()
	_token += 1
	var tok: int = _token
	_close_pause()
	var an: Dictionary = song.get("analysis", {})
	var chart: Dictionary = (an.get("charts") as Dictionary)[difficulty]
	var s: Dictionary = Settings.snapshot()
	s["audioOffsetMs"] = float(Settings.data.get("audioOffsetMs", 0.0)) + _num(song.get("offsetMs"))
	autoplay = bool(s.get("autoplay", false))
	var bpm: float = _num(an.get("bpm"))
	if bpm <= 0.0:
		bpm = _num(song.get("bpm"))
	game = PBGame.new()
	game.name = "Game"
	stage.add_child(game)
	game.setup({
		"stream": stream,
		"chart": chart,
		"meta": {"title": str(song.get("title", "")), "artist": str(song.get("artist", "")), "bpm": bpm,
			"offset": _num(an.get("offset")), "difficulty": difficulty, "level": chart.get("level")},
		"settings": s,
	})
	game.finished.connect(_on_finished.bind(tok))
	game.pause_changed.connect(_on_pause_changed.bind(tok))
	loading.visible = false
	paused = false
	phase = "playing"
	var f: Control = get_viewport().gui_get_focus_owner()
	if f != null:
		f.release_focus()
	game.start()


static func _num(v: Variant) -> float:
	return float(v) if PBUtil.is_num(v) else 0.0


func _destroy_game() -> void:
	if game == null:
		return
	var g: PBGame = game
	game = null
	_free_game(g)


func _free_game(g: PBGame) -> void:
	if g == null or not is_instance_valid(g):
		return
	if g.finished.is_connected(_on_finished):
		g.finished.disconnect(_on_finished)
	if g.pause_changed.is_connected(_on_pause_changed):
		g.pause_changed.disconnect(_on_pause_changed)
	if g.get_parent() != null:
		g.get_parent().remove_child(g)   # 트리에서 빠질 때 자기가 시작한 음악을 멈춘다
	g.queue_free()


func _on_pause_changed(is_paused: bool, tok: int) -> void:
	if tok != _token:
		return
	paused = is_paused
	if is_paused:
		_open_pause()
	else:
		_close_pause()


func _on_finished(result: Dictionary, tok: int) -> void:
	if tok != _token:
		return
	_close_pause()
	phase = "finished"
	var rec: Dictionary
	if autoplay:
		var best: Variant = song.get("best")
		var prev: Variant = (best as Dictionary).get(difficulty) if best is Dictionary else null
		rec = {"newBest": false, "previous": prev, "skipped": true}
	else:
		rec = Storage.save_score_ex(song_id, difficulty, result)
	var router: Node = _router()
	if router != null:
		router.call(&"go", "result", {
			"songId": song_id, "difficulty": difficulty, "result": result,
			"newBest": bool(rec.get("newBest", false)), "previous": rec.get("previous"), "autoplay": autoplay,
		})


# ---------------------------------------------------------------- 일시정지 메뉴
func is_pause_open() -> bool:
	return pause_menu.visible


func _open_pause() -> void:
	if pause_menu.visible:
		return
	pause_song.text = str(song.get("title", "")) + " · " + str(PBUtil.DIFF_LABEL.get(difficulty, difficulty))
	pause_menu.visible = true
	PBKit.sfx("uiBack")
	if _pause_tween != null:
		_pause_tween.kill()
	pause_menu.modulate.a = 0.0
	pause_panel.pivot_offset = pause_panel.size * 0.5
	pause_panel.scale = Vector2(0.92, 0.92)
	_pause_tween = create_tween().set_parallel(true)
	_pause_tween.tween_property(pause_menu, "modulate:a", 1.0, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_pause_tween.tween_property(pause_panel, "scale", Vector2.ONE, 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	get_tree().create_timer(0.02).timeout.connect(_focus_resume)


func _focus_resume() -> void:
	if pause_menu.visible and is_visible_in_tree():
		btn_resume.grab_focus()


func _close_pause() -> void:
	if pause_menu == null or not pause_menu.visible:
		return
	if _pause_tween != null:
		_pause_tween.kill()
		_pause_tween = null
	pause_menu.visible = false
	pause_panel.scale = Vector2.ONE
	var f: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f != null and pause_menu.is_ancestor_of(f):
		f.release_focus()


## "resume" | "restart" | "quit"
func pause_action(act: String) -> void:
	if phase != "playing":
		return
	match act:
		"resume":
			PBKit.sfx("uiSelect")
			_close_pause()
			paused = false
			if game != null:
				game.resume()
		"restart":
			PBKit.sfx("uiSelect")
			_close_pause()
			create_game()
		"quit":
			PBKit.sfx("uiBack")
			_close_pause()
			_token += 1
			_destroy_game()
			phase = "idle"
			var router: Node = _router()
			if router != null:
				router.call(&"go", "select", {}, "back")


## 라우터가 게임이 처리하지 않은 키를 넘긴다(Esc는 게임이 일시정지 토글로 처리). 메뉴가 열려 있을 때만 쓴다.
func screen_input(event: InputEvent) -> bool:
	if phase == "idle" or phase == "error":
		var ek: InputEventKey = event as InputEventKey
		if ek != null and ek.pressed and not ek.echo and PBNav.is_back(ek):
			PBKit.sfx("uiBack")
			var router: Node = _router()
			if router != null:
				router.call(&"go", "select", {}, "back")
			return true
		return false
	if not pause_menu.visible:
		return false
	return PBNav.handle_key(event, pause_panel, {"wrap": true, "on_enter": func() -> void: pause_action("resume")})


## 테스트·진단용
func debug_state() -> Dictionary:
	return {"phase": phase, "paused": paused, "pauseOpen": pause_menu.visible, "loading": loading.visible,
		"game": game != null, "songId": song_id, "difficulty": difficulty}
