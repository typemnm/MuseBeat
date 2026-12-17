class_name PBKeyHints
extends HFlowContainer
## 화면 아래 키 안내 줄(웹 .keyhints). 가운데 정렬, 좁으면 다음 줄로 넘어간다.
##   var hints := PBKeyHints.new([[["↑", "↓"], "곡"], [["Enter"], "시작"], ["Esc", "뒤로"]])
## 항목: [키 문자열 또는 키 배열, 설명]. 설명 안에 키를 섞으려면 [["←", "→"], "값 조절 (", ["Shift"], "미세)"]처럼
## 배열 안에서 문자열(설명)과 배열(키)을 번갈아 쓴다.

const ITEM_GAP := 26
const FONT_SIZE := 13


func _init(items: Array = []) -> void:
	alignment = FlowContainer.ALIGNMENT_CENTER
	add_theme_constant_override("h_separation", ITEM_GAP)
	add_theme_constant_override("v_separation", 6)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_items(items)


func set_items(items: Array) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	for it: Variant in items:
		if not (it is Array):
			continue
		var row: HBoxContainer = HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var parts: Array = it
		for i in parts.size():
			var p: Variant = parts[i]
			if p is Array:
				for k: Variant in p:
					row.add_child(PBKbd.new(str(k), 11))
			elif i == 0:
				row.add_child(PBKbd.new(str(p), 11))
			else:
				var l: Label = PBKit.label(str(p), FONT_SIZE, PBTheme.TEXT_DIM, 500)
				row.add_child(l)
		add_child(row)
