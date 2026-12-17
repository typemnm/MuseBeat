extends Node
## autoload Settings — 설정(SPEC 2절 Settings + Godot 전용 fullscreen/vsync/maxFps)과 작은 UI 상태.
## 웹 js/core.js의 settings/sanitize/saveSettings/resetSettings/uiState를 옮겼다.
##   PBPaths.root() + "settings.json"  : 설정(기본값 병합·범위 보정해서 읽고 쓴다. 손으로 고친 파일·깨진 파일도 안전)
##   PBPaths.root() + "ui_state.json"  : ui_state(자유 형식 Dictionary, SHELL이 정렬·마지막 곡/난이도 등에 사용)
## 저장 경로는 캐시하지 않고 쓸 때마다 PBPaths.root()를 부른다. 쓰기는 원자적(임시 파일 → 이름 바꾸기).
## set_value는 바로 data에 반영하고 changed를 낸 뒤 SAVE_DELAY초 안에 디스크에 쓴다(슬라이더 드래그 중 매번 쓰지 않도록).
## 창 닫기·트리에서 빠질 때(종료 포함)·앱 일시정지 때는 미뤄 둔 저장을 바로 한다. save()는 즉시 저장.

signal changed(key: String)   ## 바뀐 키. reset()이면 ""

const FILE_NAME := "settings.json"
const UI_FILE_NAME := "ui_state.json"
const SAVE_DELAY := 0.25
const MAX_FILE_BYTES := 1024 * 1024
const KEY_CODE_LIMIT := 1 << 23   ## 물리 키코드 범위(KEY_CODE_MASK 안, 수정자 비트 제외)
const MAX_FPS_LIMIT := 1000
const MAX_FPS_MIN := 30            ## 0(제한 없음)이 아니면 30 이상으로 올린다(실수로 게임이 멈춘 듯 느려지지 않게)

const DEFAULTS := {
	"noteSpeed": 8.0,
	"audioOffsetMs": 0.0,
	"musicVolume": 0.8,
	"sfxVolume": 0.7,
	"keysTap": [KEY_S, KEY_D, KEY_F, KEY_J, KEY_K, KEY_L],
	"keysFlick": [KEY_W, KEY_E, KEY_R, KEY_U, KEY_I, KEY_O],
	"easyFlick": false,
	"autoplay": false,
	"bgDim": 0.5,
	"hitSound": true,
	"fullscreen": false,
	"vsync": true,
	"maxFps": 0,
}
const _BOOL_KEYS: Array[String] = ["easyFlick", "autoplay", "hitSound", "fullscreen", "vsync"]
const _DISPLAY_KEYS: Array[String] = ["fullscreen", "vsync", "maxFps"]

## 기본값 병합·범위 보정된 설정. keysTap/keysFlick은 Array[int](물리 키코드 6개). 다른 곳에서 참조를 들고 있어도
## 값이 바뀌면 같은 Dictionary가 제자리에서 갱신된다.
var data: Dictionary = defaults()
## 자유 형식 UI 상태. 고친 뒤 save_ui_state()를 부르면 저장된다(잊어도 종료할 때 바뀐 것이 있으면 쓴다).
var ui_state: Dictionary = {}
## 마지막 저장 성공 여부(테스트·진단용)
var last_save_ok: bool = true

var _dirty: bool = false
var _due_msec: int = 0
## 마지막으로 읽거나 쓴 ui_state(종료 때 바뀐 것만 쓰려고)
var _ui_saved_json: String = "{}"
## 마지막으로 창에 적용한 vsync(드라이버가 vsync를 못 바꾸는 환경에서 매번 다시 요청해 경고가 쌓이지 않게 상태를 직접 기억한다)
var _applied_vsync: bool = int(ProjectSettings.get_setting("display/window/vsync/vsync_mode", 1)) != 0


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_from_disk()


func _ready() -> void:
	set_process(_dirty)
	# 창이 다 만들어진 뒤에 적용해야 전체 화면이 먹는다(autoload의 _ready 시점에는 무시됨)
	apply_display.call_deferred()


## 기본값(새 복사본)
static func defaults() -> Dictionary:
	var d: Dictionary = DEFAULTS.duplicate(true)
	d["keysTap"] = _int_keys(DEFAULTS["keysTap"])
	d["keysFlick"] = _int_keys(DEFAULTS["keysFlick"])
	return d


## 아무 값 → 기본값을 병합하고 범위를 보정한 설정(웹 sanitize와 같은 규칙 + Godot 전용 키).
## 잘못된 타입은 기본값, keysTap/keysFlick은 길이 6의 양의 정수 키코드가 아니거나 두 목록을 합쳐 겹치는 키가 있으면 둘 다 기본값.
## 모르는 키는 그대로 둔다(앞으로의 버전과 호환).
static func sanitize(raw: Variant) -> Dictionary:
	var out: Dictionary = defaults()
	if not (raw is Dictionary):
		return out
	var r: Dictionary = raw
	if PBUtil.is_num(r.get("noteSpeed")):
		out["noteSpeed"] = clampf(PBUtil.js_round(float(r["noteSpeed"]) / 0.5) * 0.5, 1.0, 12.0)
	if PBUtil.is_num(r.get("audioOffsetMs")):
		out["audioOffsetMs"] = clampf(PBUtil.js_round(float(r["audioOffsetMs"])), -300.0, 300.0)
	for k: String in ["musicVolume", "sfxVolume", "bgDim"]:
		if PBUtil.is_num(r.get(k)):
			out[k] = clampf(float(r[k]), 0.0, 1.0)
	for k: String in _BOOL_KEYS:
		if typeof(r.get(k)) == TYPE_BOOL:
			out[k] = bool(r[k])
	if PBUtil.is_num(r.get("maxFps")):
		var fps: int = int(clampf(PBUtil.js_round(float(r["maxFps"])), 0.0, float(MAX_FPS_LIMIT)))
		out["maxFps"] = maxi(fps, MAX_FPS_MIN) if fps > 0 else 0
	for k: String in ["keysTap", "keysFlick"]:
		var keys: Variant = _valid_keys(r.get(k))
		if keys != null:
			out[k] = keys
	var all: Array[int] = []
	all.append_array(out["keysTap"])
	all.append_array(out["keysFlick"])
	var dup: bool = false
	for i in all.size():
		if all.find(all[i]) != i:
			dup = true
			break
	if dup:
		out["keysTap"] = _int_keys(DEFAULTS["keysTap"])
		out["keysFlick"] = _int_keys(DEFAULTS["keysFlick"])
	for k: Variant in r:
		if not out.has(k):
			out[k] = r[k]
	return out


## 길이 6, 모두 1..KEY_CODE_LIMIT-1의 정수(정수 값의 float 포함)면 Array[int], 아니면 null
static func _valid_keys(v: Variant) -> Variant:
	if typeof(v) != TYPE_ARRAY and typeof(v) != TYPE_PACKED_INT32_ARRAY and typeof(v) != TYPE_PACKED_INT64_ARRAY:
		return null
	if v.size() != 6:
		return null
	var out: Array[int] = []
	for c: Variant in v:
		if not PBUtil.is_num(c):
			return null
		var f: float = float(c)
		if floorf(f) != f or f < 1.0 or f >= float(KEY_CODE_LIMIT):
			return null
		out.append(int(f))
	return out


static func _int_keys(v: Array) -> Array[int]:
	var out: Array[int] = []
	for c: Variant in v:
		out.append(int(c))
	return out


## 설정 하나를 바꾼다: 보정 → data 갱신(제자리) → changed(key) → 곧 저장. 화면 관련 키면 apply_display()도 한다.
## 웹과 같이 키 목록에 겹치는 키가 생기면 탭·플릭 둘 다 기본값으로 돌아간다(호출하는 쪽이 먼저 맞바꿔야 한다).
func set_value(key: String, value: Variant) -> void:
	var raw: Dictionary = data.duplicate(true)
	raw[key] = value
	_assign(sanitize(raw))
	_schedule_save()
	changed.emit(key)
	if key in _DISPLAY_KEYS:
		apply_display()


## 지금 바로 settings.json에 쓴다(미뤄 둔 저장 취소).
func save() -> void:
	_assign(sanitize(data))
	_dirty = false
	if is_inside_tree():
		set_process(false)
	last_save_ok = PBUtil.write_json_atomic(_path(FILE_NAME), data, "\t")
	if not last_save_ok:
		push_warning("설정을 저장하지 못했어요: " + _path(FILE_NAME))


## 기본값으로 되돌리고 바로 저장한다(모르는 추가 키는 남긴다, 웹 resetSettings). changed("")를 낸다.
func reset() -> void:
	var raw: Dictionary = data.duplicate(true)
	var d: Dictionary = defaults()
	for k: Variant in d:
		raw[k] = d[k]
	_assign(sanitize(raw))
	save()
	changed.emit("")
	apply_display()


## ui_state를 ui_state.json에 바로 쓴다.
func save_ui_state() -> void:
	_ui_saved_json = PBUtil.to_json(ui_state)
	var ok: bool = PBUtil.write_json_atomic(_path(UI_FILE_NAME), ui_state, "\t")
	if not ok:
		push_warning("UI 상태를 저장하지 못했어요: " + _path(UI_FILE_NAME))


## fullscreen / vsync / maxFps를 창과 엔진에 적용한다. 이미 같은 상태면 건드리지 않는다. 시작할 때 첫 프레임 뒤 자동으로 한 번 부른다.
## (헤드리스 실행에서는 창이 없으므로 maxFps만 적용)
func apply_display() -> void:
	Engine.max_fps = int(data.get("maxFps", 0))
	if DisplayServer.get_name() == "headless":
		return
	var mode: DisplayServer.WindowMode = DisplayServer.window_get_mode()
	var is_full: bool = mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	var want_full: bool = bool(data.get("fullscreen", false))
	if want_full and not is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not want_full and is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var want_vsync: bool = bool(data.get("vsync", true))
	if want_vsync != _applied_vsync:
		_applied_vsync = want_vsync
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if want_vsync else DisplayServer.VSYNC_DISABLED)


## 디스크에서 다시 읽는다(시작할 때 자동). 파일이 없거나 깨졌으면 기본값. changed는 내지 않는다.
func load_from_disk() -> void:
	_assign(sanitize(PBUtil.read_json(_path(FILE_NAME), MAX_FILE_BYTES)))
	var st: Variant = PBUtil.read_json(_path(UI_FILE_NAME), MAX_FILE_BYTES)
	var ui: Dictionary = st if st is Dictionary else {}
	ui_state.clear()
	ui_state.merge(ui)
	_ui_saved_json = PBUtil.to_json(ui_state)
	_dirty = false


## 게임에 넘길 설정 스냅샷(깊은 복사)
func snapshot() -> Dictionary:
	return data.duplicate(true)


## 미뤄 둔 저장이 있으면 지금 한다. ui_state도 save_ui_state() 뒤에 바뀌었으면 쓴다.
func flush() -> void:
	if _dirty:
		save()
	if PBUtil.to_json(ui_state) != _ui_saved_json:
		save_ui_state()


func _process(_delta: float) -> void:
	if _dirty and Time.get_ticks_msec() >= _due_msec:
		save()
	elif not _dirty:
		set_process(false)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_EXIT_TREE, NOTIFICATION_PREDELETE, \
				NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_GO_BACK_REQUEST, NOTIFICATION_CRASH:
			flush()


func _schedule_save() -> void:
	_dirty = true
	_due_msec = Time.get_ticks_msec() + int(SAVE_DELAY * 1000.0)
	if is_inside_tree():
		set_process(true)
	else:
		save()  # 트리 밖(드문 경우)에서는 미룰 수단이 없으니 바로 쓴다


## data를 같은 Dictionary 객체로 유지한 채 내용만 바꾼다.
func _assign(clean: Dictionary) -> void:
	for k: Variant in data.keys():
		if not clean.has(k):
			data.erase(k)
	for k: Variant in clean:
		data[k] = clean[k]


static func _path(file: String) -> String:
	return PBPaths.root() + file
