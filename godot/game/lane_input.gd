class_name PBLaneInput
extends RefCounted
## 키·포인터 입력을 레인 누름/뗌으로 바꾸는 순수 로직(웹 js/input.js). 노드·Input 싱글턴 무의존이라 헤드리스로 테스트한다.
## 이벤트를 받는 쪽(PBGame._input)이 물리 키코드와 그 순간의 곡 시각을 넘긴다.
##   on_press: Callable(lane: int, kind: String, t: float)   — "tap" | "flick"
##   on_release: Callable(lane: int, t: float)               — 그 레인을 누르던 마지막 키·손가락을 뗐을 때
## 한 레인에 탭 키·플릭 키·포인터가 겹쳐 눌릴 수 있으므로 레인별 누름 수를 센다.

const LANES: int = 6
const FLICK_DIST: float = 28.0    ## 위로 쓸기 최소 거리(게임 캔버스 좌표 px)
const FLICK_TIME_MS: int = 350

var on_press: Callable = Callable()
var on_release: Callable = Callable()

var tap_keys: PackedInt32Array = PackedInt32Array()
var flick_keys: PackedInt32Array = PackedInt32Array()

var _code_map: Dictionary = {}          # 물리 키코드 → Vector2i(lane, kind 0=tap 1=flick)
var _down_codes: Dictionary = {}        # 물리 키코드 → lane
var _lane_count: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _pointers: Dictionary = {}          # 포인터 id → {lane, y0, t0_ms, flicked}


func _init(keys_tap: Variant = [], keys_flick: Variant = []) -> void:
	tap_keys = _keys(keys_tap)
	flick_keys = _keys(keys_flick)
	for i in flick_keys.size():
		if flick_keys[i] != 0:
			_code_map[flick_keys[i]] = Vector2i(i, 1)
	for i in tap_keys.size():
		if tap_keys[i] != 0:
			_code_map[tap_keys[i]] = Vector2i(i, 0)   # 탭 우선


static func _keys(v: Variant) -> PackedInt32Array:
	var out: PackedInt32Array = PackedInt32Array()
	if v is Array or v is PackedInt32Array or v is PackedInt64Array or v is PackedFloat32Array or v is PackedFloat64Array:
		for x: Variant in v:
			if out.size() >= LANES:
				break
			var t: int = typeof(x)
			out.append(int(x) if (t == TYPE_INT or t == TYPE_FLOAT) and is_finite(float(x)) else 0)
	return out


## 이 키가 레인 키인가
func is_lane_key(code: int) -> bool:
	return _code_map.has(code)


## 키 누름. 레인 키면 true(이벤트를 소비해야 함). 이미 눌려 있는 키(반복)는 무시하지만 true.
func key_down(code: int, t: float) -> bool:
	if not _code_map.has(code):
		return false
	if _down_codes.has(code):
		return true
	var m: Vector2i = _code_map[code]
	_down_codes[code] = m.x
	_lane_down(m.x, "flick" if m.y == 1 else "tap", t)
	return true


func key_up(code: int, t: float) -> bool:
	if not _down_codes.has(code):
		return false
	var lane: int = _down_codes[code]
	_down_codes.erase(code)
	_lane_up(lane, t)
	return true


## 포인터(마우스·터치) 누름. lane < 0이면 무시하고 false.
func pointer_down(id: int, lane: int, y: float, t: float, now_ms: int) -> bool:
	if lane < 0 or lane >= LANES:
		return false
	if _pointers.has(id):
		pointer_up(id, t)
	_pointers[id] = {"lane": lane, "y0": y, "t0": now_ms, "flicked": false}
	_lane_down(lane, "tap", t)
	return true


## 포인터 이동: 누른 뒤 FLICK_TIME_MS 안에 FLICK_DIST 이상 위로 쓸면 그 레인에 플릭 누름 한 번.
func pointer_move(id: int, y: float, t: float, now_ms: int) -> void:
	if not _pointers.has(id):
		return
	var p: Dictionary = _pointers[id]
	if p["flicked"]:
		return
	if float(p["y0"]) - y >= FLICK_DIST and now_ms - int(p["t0"]) <= FLICK_TIME_MS:
		p["flicked"] = true
		if on_press.is_valid():
			on_press.call(int(p["lane"]), "flick", t)


func pointer_up(id: int, t: float) -> bool:
	if not _pointers.has(id):
		return false
	var lane: int = _pointers[id]["lane"]
	_pointers.erase(id)
	_lane_up(lane, t)
	return true


func has_pointer(id: int) -> bool:
	return _pointers.has(id)


## 눌린 키·포인터를 전부 뗀다(창 포커스를 잃었을 때 등).
func release_all(t: float) -> void:
	for code: Variant in _down_codes.keys():
		var lane: int = _down_codes[code]
		_down_codes.erase(code)
		_lane_up(lane, t)
	for id: Variant in _pointers.keys():
		var pl: int = _pointers[id]["lane"]
		_pointers.erase(id)
		_lane_up(pl, t)


func is_down(lane: int) -> bool:
	return lane >= 0 and lane < LANES and _lane_count[lane] > 0


## 눌린 레인 비트(1 << lane)
func down_mask() -> int:
	var m: int = 0
	for l in LANES:
		if _lane_count[l] > 0:
			m |= 1 << l
	return m


func _lane_down(lane: int, kind: String, t: float) -> void:
	_lane_count[lane] += 1
	if on_press.is_valid():
		on_press.call(lane, kind, t)


func _lane_up(lane: int, t: float) -> void:
	if _lane_count[lane] <= 0:
		return
	_lane_count[lane] -= 1
	if _lane_count[lane] == 0 and on_release.is_valid():
		on_release.call(lane, t)


## 키 가이드에 쓰는 짧은 이름(웹 PB.Input.keyLabel과 같은 모양). 물리 키코드(미국 배열 위치 기준).
static func key_label(code: int) -> String:
	if code <= 0:
		return ""
	if code >= KEY_A and code <= KEY_Z:
		return String.chr(code)
	if code >= KEY_0 and code <= KEY_9:
		return String.chr(code)
	if code >= KEY_KP_0 and code <= KEY_KP_9:
		return "N" + str(code - KEY_KP_0)
	match code:
		KEY_SEMICOLON: return ";"
		KEY_APOSTROPHE: return "'"
		KEY_COMMA: return ","
		KEY_PERIOD: return "."
		KEY_SLASH: return "/"
		KEY_BACKSLASH: return "\\"
		KEY_BRACKETLEFT: return "["
		KEY_BRACKETRIGHT: return "]"
		KEY_MINUS: return "-"
		KEY_EQUAL: return "="
		KEY_QUOTELEFT: return "`"
		KEY_SPACE: return "␣"
		KEY_SHIFT: return "Sh"
		KEY_CTRL: return "Ctrl"
		KEY_ALT: return "Alt"
		KEY_LEFT: return "←"
		KEY_RIGHT: return "→"
		KEY_UP: return "↑"
		KEY_DOWN: return "↓"
		KEY_ENTER: return "↵"
		KEY_TAB: return "⇥"
		KEY_CAPSLOCK: return "Caps"
		KEY_BACKSPACE: return "⌫"
		KEY_KP_ADD: return "N+"
		KEY_KP_SUBTRACT: return "N-"
		KEY_KP_MULTIPLY: return "N*"
		KEY_KP_DIVIDE: return "N/"
		KEY_KP_PERIOD: return "N."
		KEY_KP_ENTER: return "N↵"
	var s: String = OS.get_keycode_string(code)
	return s.substr(0, 4) if s.length() > 4 else s
