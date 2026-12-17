extends "res://tests/ui_test_base.gd"
## ui_test_base 도우미 자체를 확인하는 화면 테스트.

const FONT_NAMES: PackedStringArray = ["Pretendard", "Noto Sans KR", "Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans CJK KR", "sans-serif"]
const BG := Color("#0b1026")
const TEXT := Color("#eef3ff")


class InputSpy extends Control:
	var keys: Array[String] = []
	var motions: int = 0
	var last_motion_mask: int = 0
	var last_motion_pos: Vector2 = Vector2.ZERO

	func _input(event: InputEvent) -> void:
		if event is InputEventKey:
			var k: InputEventKey = event
			keys.append("%s:%s%s" % [OS.get_keycode_string(k.physical_keycode), "down" if k.pressed else "up", ":echo" if k.echo else ""])
		elif event is InputEventMouseMotion:
			var m: InputEventMouseMotion = event
			motions += 1
			last_motion_mask = m.button_mask
			last_motion_pos = m.position


func _font() -> SystemFont:
	var f: SystemFont = SystemFont.new()
	f.font_names = FONT_NAMES
	return f


func test_window_and_stretch() -> void:
	section("창·stretch")
	await set_window_size(Vector2i(1600, 900))
	check_eq(DisplayServer.window_get_size(), Vector2i(1600, 900), "창 1600×900")
	check_eq(viewport_size(), Vector2(1600, 900), "캔버스 1600×900")
	await set_window_size(Vector2i(1280, 720))
	check_eq(viewport_size(), Vector2(1600, 900), "1280×720 창에서도 캔버스는 1600×900")
	check_near(root.get_final_transform().x.x, 0.8, 0.001, "축소 비율 0.8")
	await set_window_size(Vector2i(1600, 1000))
	check_eq(viewport_size(), Vector2(1600, 1000), "세로가 긴 창은 expand로 캔버스가 늘어난다")
	await set_window_size(Vector2i(1600, 900))


func test_korean_text_screenshot() -> void:
	section("한글 렌더")
	await set_window_size(Vector2i(1600, 900))
	var bg: ColorRect = add_node(ColorRect.new()) as ColorRect
	bg.color = BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	var label: Label = Label.new()
	label.text = "프리즘 비트 · 한글 렌더 확인 0123"
	label.add_theme_font_override("font", _font())
	label.add_theme_font_size_override("font_size", 56)
	label.add_theme_color_override("font_color", TEXT)
	label.position = Vector2(200, 380)
	bg.add_child(label)
	await wait_frames(3)

	# 글리프가 실제 폰트에서 나오는지(빈 상자 대체가 아닌지) 확인
	var font: SystemFont = _font()
	var line: TextLine = TextLine.new()
	line.add_string("프리즘비트한글", font, 56)
	var ts: TextServer = TextServerManager.get_primary_interface()
	var glyphs: Array[Dictionary] = ts.shaped_text_get_glyphs(line.get_rid())
	var missing: int = 0
	for g in glyphs:
		if not (g["font_rid"] as RID).is_valid() or int(g["index"]) == 0:
			missing += 1
	check(glyphs.size() > 0, "글리프가 있다")
	check_eq(missing, 0, "한글 글리프가 모두 폰트에 있다")

	var path: String = await screenshot("scaffold_korean")
	check(FileAccess.file_exists(path), "PNG가 저장되었다")
	var img: Image = Image.load_from_file(path)
	check(img != null and img.get_size() == Vector2i(1600, 900), "PNG 크기 1600×900")
	if img == null:
		return
	check(not is_blank(img), "빈 화면이 아니다")
	var r: Rect2i = Rect2i(label.get_global_rect())
	var ink: int = count_pixels_unlike(img, BG, 0.25, r)
	check(ink > 3000, "글자 영역에 밝은 픽셀이 충분하다 (%d)" % ink)
	var outside: int = count_pixels_unlike(img, BG, 0.05, Rect2i(0, 0, 1600, 300))
	check_eq(outside, 0, "글자 밖은 배경색")


func test_keyboard() -> void:
	section("키보드")
	var spy: InputSpy = add_node(InputSpy.new()) as InputSpy
	key_down(KEY_S)
	check(Input.is_physical_key_pressed(KEY_S), "Input 싱글턴도 눌림을 안다")
	key_down(KEY_S, true)
	key_up(KEY_S)
	check(not Input.is_physical_key_pressed(KEY_S), "뗌")
	await key_tap(KEY_J, 0.05)
	check_eq(spy.keys, ["S:down", "S:down:echo", "S:up", "J:down", "J:up"], "physical_keycode 순서대로 _input에 들어온다")


func test_mouse_and_text() -> void:
	section("마우스·글자 입력 (1280×720 창)")
	await set_window_size(Vector2i(1280, 720))
	var holder: Control = add_node(Control.new()) as Control
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	var btn: Button = Button.new()
	btn.text = "눌러 보기"
	btn.position = Vector2(1200, 700)
	btn.size = Vector2(200, 80)
	holder.add_child(btn)
	var edit: LineEdit = LineEdit.new()
	edit.position = Vector2(200, 200)
	edit.size = Vector2(500, 60)
	holder.add_child(edit)
	var box: Dictionary = {"pressed": 0}
	btn.pressed.connect(func() -> void: box["pressed"] = int(box["pressed"]) + 1)
	await wait_frames(2)

	await click(Vector2(1300, 740))
	check_eq(box["pressed"], 1, "캔버스 좌표 클릭이 버튼을 누른다")
	await click(Vector2(1100, 740))
	check_eq(box["pressed"], 1, "버튼 밖 클릭은 누르지 않는다")
	check(await click_text("눌러 보기"), "click_text")
	check_eq(box["pressed"], 2, "click_text로 눌렀다")

	await click_node(edit)
	check(edit.has_focus(), "LineEdit에 포커스")
	await type_text("Beat 01 한글")
	check_eq(edit.text, "Beat 01 한글", "type_text")

	var spy: InputSpy = add_node(InputSpy.new()) as InputSpy
	await drag(Vector2(800, 700), Vector2(800, 500), 5)
	check(spy.motions >= 5, "끌기 동안 이동 이벤트")
	check_near(spy.last_motion_pos.y, 500.0, 0.5, "노드가 받는 이벤트 위치는 다시 캔버스 좌표")
	await set_window_size(Vector2i(1600, 900))


func test_main_scene() -> void:
	section("메인 씬")
	await set_window_size(Vector2i(1600, 900))
	var main: Control = await open_main()
	check(main != null, "main.tscn이 열린다")
	if main == null:
		return
	check(main.is_in_group("router"), "루트가 router 그룹")
	check(main.has_method("go"), "router.go가 있다")
	check_eq(main.get_global_rect().size, viewport_size(), "루트 Control이 화면을 채운다")
	await screenshot("scaffold_main")
	check(last_shot != null and last_shot.get_size() == Vector2i(1600, 900), "메인 씬 화면을 찍었다")
