class_name PBMenuList
extends VBoxContainer
## 고를 수 있는 줄 목록(웹 .menu-list): 줄마다 왼쪽 이름 + 오른쪽 흐린 설명. 위험 줄(마젠타), 비활성 줄.
##   var list := PBMenuList.new()
##   list.add_item("edit", "정보 편집", "제목 · 아티스트")
##   list.add_item("delete", "곡 삭제", "되돌릴 수 없음", "danger")
##   list.item_activated.connect(func(id: String) -> void: ...)
## 키보드: ↑↓ 이동(모달 안에서는 모달이, 화면에서는 PBNav.handle_key가 처리), Enter/Space/클릭 = item_activated.

signal item_activated(id: String)

var _items: Dictionary = {}   # id → PBButton


func _init() -> void:
	add_theme_constant_override("separation", 9)


## 줄 추가. kind: "normal" | "danger" | "primary". 만든 버튼을 돌려준다.
func add_item(id: String, label: String, desc: String = "", kind: String = "normal", disabled: bool = false) -> PBButton:
	var b: PBButton = PBButton.new(label, kind, "row")
	b.desc = desc
	b.disabled = disabled
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.set_meta("kit_id", id)
	b.pressed.connect(func() -> void: item_activated.emit(id))
	add_child(b)
	_items[id] = b
	return b


func get_item(id: String) -> PBButton:
	return _items.get(id) as PBButton


func set_item_disabled(id: String, disabled: bool) -> void:
	var b: PBButton = get_item(id)
	if b != null:
		b.disabled = disabled
		b.queue_redraw()


func set_item_desc(id: String, desc: String) -> void:
	var b: PBButton = get_item(id)
	if b != null:
		b.desc = desc


## 첫 번째(또는 id) 줄에 포커스
func focus_item(id: String = "") -> void:
	if not id.is_empty() and _items.has(id):
		(_items[id] as PBButton).grab_focus()
		return
	for c in get_children():
		var b: PBButton = c as PBButton
		if b != null and not b.disabled and b.visible:
			b.grab_focus()
			return


func clear_items() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_items.clear()
