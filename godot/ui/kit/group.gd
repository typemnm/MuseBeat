class_name PBGroup
extends PBGlassPanel
## 설정 묶음(웹 .set-group): 글래스 패널 + 육각 제목 + 행 목록.
##   var g := PBGroup.new("오디오")
##   g.add_row(PBSliderRow.new(...))      # 아무 Control이나 된다
## rows: 행이 들어가는 VBoxContainer

var title_label: PBHexLabel
var rows: VBoxContainer


func _init(p_title: String = "") -> void:
	super._init("glass")
	# 행은 좌우로 패널 여백 안까지 넓게(포커스 배경이 글자 밖으로 13px 나오게), 제목은 행 글자와 줄을 맞춘다
	set_padding(9, 18, 9, 14)
	var v: VBoxContainer = PBKit.vbox(8)
	add_child(v)
	title_label = PBHexLabel.new(p_title, 13)
	v.add_child(PBKit.margin(title_label, 13, 0, 13, 0))
	rows = PBKit.vbox(2)
	v.add_child(rows)


func add_row(c: Control) -> Control:
	rows.add_child(c)
	return c
