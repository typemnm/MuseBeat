class_name PBJudge
extends RefCounted
## 판정·점수·랭크·홀드·easyFlick·autoplay 규칙의 순수 로직(노드·시계 무의존). 웹 js/game.js를 그대로 옮겼다.
## 시각은 전부 호출하는 쪽이 넘긴다(곡 시각, 초). 그래서 헤드리스로 완전히 테스트할 수 있다.
##
##   var j := PBJudge.new(chart, easy_flick, autoplay)
##   j.press(lane, "tap"|"flick", t)   # 키·포인터 누름(그 레인의 판정 창 안 가장 이른 미판정 노트 하나)
##   j.release(lane, t)                 # 레인의 마지막 키를 뗌(진행 중 hold 꼬리 판정)
##   j.advance(now, down_mask)          # 매 프레임: 지나간 노트 MISS, hold 끝, autoplay 처리. down_mask = 눌린 레인 비트
##   j.take_events()                    # 그동안 생긴 판정·autoplay 누름 이벤트(렌더러·효과음용)
##   j.build_result()                   # 남은 노트를 정리하고 SPEC 2절 Result를 만든다
##
## 이벤트(Dictionary), 생긴 순서대로:
##   {"type":"judge", "lane", "note"(인덱스), "part":"head"|"tail", "note_type":"tap"|"flick"|"hold"|"holdEnd",
##    "judgement":"perfect"|"great"|"good"|"miss", "timing": -1(EARLY)|0|1(LATE), "combo", "sfx": "" | 효과음 이름}
##   {"type":"press", "lane", "kind":"tap"|"flick"}   # autoplay의 가상 누름(웹 renderer.press + 'tap' 효과음)
## sfx는 웹이 그 판정 순간에 내던 효과음(holdStart, flick, holdEnd, 콤보 10 이상에서 끊긴 miss)이다. hitSound 설정은 호출하는 쪽이 본다.

const LANES: int = 6
const W_PERFECT: float = 0.045
const W_GREAT: float = 0.090
const W_GOOD: float = 0.130
const MISS_SLACK: float = 0.02            ## 프레임/이벤트 순서 여유
const HOLD_TAIL_LENIENCY: float = 0.150   ## 끝 150ms 전부터는 떼도 인정
const WEIGHT: PackedFloat64Array = [1.0, 0.7, 0.4, 0.0]

const J_NONE: int = -1
const J_PERFECT: int = 0
const J_GREAT: int = 1
const J_GOOD: int = 2
const J_MISS: int = 3
const J_NAMES: PackedStringArray = ["perfect", "great", "good", "miss"]

const T_TAP: int = 0
const T_FLICK: int = 1
const T_HOLD: int = 2
const TYPE_NAMES: PackedStringArray = ["tap", "flick", "hold"]

var easy_flick: bool = false
var autoplay: bool = false
## 이 곡 시각까지는 키가 떼어져 있어도 진행 중 hold를 끊지 않는다(재개 직후 유예. 게임이 정한다)
var hold_grace_until: float = -1e9

# ---- 노트(t 오름차순, 같으면 lane 오름차순). 렌더러가 직접 읽는다 ----
var count: int = 0
var note_t: PackedFloat64Array = PackedFloat64Array()
var note_lane: PackedInt32Array = PackedInt32Array()
var note_type: PackedInt32Array = PackedInt32Array()
var note_dur: PackedFloat64Array = PackedFloat64Array()
var note_end: PackedFloat64Array = PackedFloat64Array()
var note_head: PackedInt32Array = PackedInt32Array()      ## J_NONE | J_*
var note_tail: PackedInt32Array = PackedInt32Array()      ## hold 꼬리 판정
var note_holding: PackedByteArray = PackedByteArray()     ## hold 진행 중
var note_done: PackedByteArray = PackedByteArray()        ## 모든 판정 완료
var note_hit_at: PackedFloat64Array = PackedFloat64Array()
var note_miss_at: PackedFloat64Array = PackedFloat64Array()
var note_released_at: PackedFloat64Array = PackedFloat64Array()

var lane_notes: Array[PackedInt32Array] = []
var lane_head: PackedInt32Array = PackedInt32Array()
var active_hold: PackedInt32Array = PackedInt32Array()   ## 레인별 진행 중 hold 노트 인덱스(-1: 없음)
var auto_down: PackedFloat64Array = PackedFloat64Array() ## autoplay 가상 누름 해제 시각

var total: int = 0          ## 판정 수(hold는 2)
var last_end: float = 0.0

# ---- 점수 상태 ----
var counts: PackedInt32Array = PackedInt32Array([0, 0, 0, 0])
var combo: int = 0
var max_combo: int = 0
var weighted: float = 0.0
var judged: int = 0
var early: int = 0
var late: int = 0

var _events: Array[Dictionary] = []


func _init(chart: Variant = null, p_easy_flick: bool = false, p_autoplay: bool = false) -> void:
	easy_flick = p_easy_flick
	autoplay = p_autoplay
	_load(normalize_chart(chart))


# =====================================================================
#  채보 정규화 (웹 normalizeChart)
# =====================================================================

## 채보의 notes를 판정용으로 정리한다: 잘못된 노트는 버리고, 알 수 없는 type은 tap, 0.1초 미만 hold는 tap.
## 돌려주는 배열: [{t, lane, type(T_*), dur}] (t 오름차순, 같으면 lane 오름차순, 그다음 원래 순서)
static func normalize_chart(chart: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (chart is Dictionary):
		return out
	var src_v: Variant = (chart as Dictionary).get("notes")
	if not (src_v is Array):
		return out
	var src: Array = src_v
	var order: int = 0
	for nv: Variant in src:
		if not (nv is Dictionary):
			continue
		var n: Dictionary = nv
		var t: float = js_num(n.get("t"), NAN)
		var lane: int = _js_int32(n.get("lane"))
		if not is_finite(t) or lane < 0 or lane >= LANES:
			continue
		var tv: Variant = n.get("type")
		var type: int = T_TAP
		if typeof(tv) == TYPE_STRING or typeof(tv) == TYPE_STRING_NAME:
			if str(tv) == "flick":
				type = T_FLICK
			elif str(tv) == "hold":
				type = T_HOLD
		var dur: float = js_num(n.get("dur"), 0.0) if type == T_HOLD else 0.0
		if type == T_HOLD and dur < 0.1:
			type = T_TAP
			dur = 0.0
		out.append({"t": t, "lane": lane, "type": type, "dur": dur, "_i": order})
		order += 1
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ta: float = a["t"]
		var tb: float = b["t"]
		if ta != tb:
			return ta < tb
		if int(a["lane"]) != int(b["lane"]):
			return int(a["lane"]) < int(b["lane"])
		return int(a["_i"]) < int(b["_i"]))
	for d in out:
		d.erase("_i")
	return out


## JS의 +v(숫자 변환) 근사: 숫자·bool·null(→0)·숫자 문자열. 변환 결과가 유한하지 않으면 fallback.
static func js_num(v: Variant, fallback: float) -> float:
	var x: float = NAN
	match typeof(v):
		TYPE_INT, TYPE_FLOAT:
			x = float(v)
		TYPE_BOOL:
			x = 1.0 if v else 0.0
		TYPE_NIL:
			x = 0.0
		TYPE_STRING, TYPE_STRING_NAME:
			var s: String = str(v).strip_edges()
			if s.is_empty():
				x = 0.0
			elif s.is_valid_float():
				x = s.to_float()
	return x if is_finite(x) else fallback


## JS의 v | 0 (ToInt32)
static func _js_int32(v: Variant) -> int:
	var x: float = js_num(v, NAN)
	if not is_finite(x):
		return 0
	x = float(int(x))   # 0 쪽으로 자르기
	var m: float = fmod(x, 4294967296.0)
	if m < 0.0:
		m += 4294967296.0
	if m >= 2147483648.0:
		m -= 4294967296.0
	return int(m)


func _load(list: Array[Dictionary]) -> void:
	count = list.size()
	note_t.resize(count)
	note_lane.resize(count)
	note_type.resize(count)
	note_dur.resize(count)
	note_end.resize(count)
	note_head.resize(count)
	note_tail.resize(count)
	note_holding.resize(count)
	note_done.resize(count)
	note_hit_at.resize(count)
	note_miss_at.resize(count)
	note_released_at.resize(count)
	lane_notes.clear()
	for l in LANES:
		lane_notes.append(PackedInt32Array())
	lane_head = PackedInt32Array([0, 0, 0, 0, 0, 0])
	active_hold = PackedInt32Array([-1, -1, -1, -1, -1, -1])
	auto_down = PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	total = 0
	last_end = 0.0
	for i in count:
		var d: Dictionary = list[i]
		var t: float = d["t"]
		var dur: float = d["dur"]
		note_t[i] = t
		note_lane[i] = int(d["lane"])
		note_type[i] = int(d["type"])
		note_dur[i] = dur
		note_end[i] = t + dur
		note_head[i] = J_NONE
		note_tail[i] = J_NONE
		note_holding[i] = 0
		note_done[i] = 0
		note_hit_at[i] = 0.0
		note_miss_at[i] = 0.0
		note_released_at[i] = 0.0
		lane_notes[note_lane[i]].append(i)
		total += 2 if note_type[i] == T_HOLD else 1
		if note_end[i] > last_end:
			last_end = note_end[i]


# =====================================================================
#  입력
# =====================================================================

## 레인 누름. kind는 "tap" 또는 "flick". 노트를 판정했으면 true.
## autoplay면 아무것도 하지 않는다(웹과 같음: 누름 효과는 호출하는 쪽이 낸다).
func press(lane: int, kind: String, t: float) -> bool:
	if autoplay or lane < 0 or lane >= LANES:
		return false
	var list: PackedInt32Array = lane_notes[lane]
	var is_flick_key: bool = kind == "flick"
	for k in range(lane_head[lane], list.size()):
		var i: int = list[k]
		if note_head[i] != J_NONE:
			continue
		var d: float = t - note_t[i]
		if d < -W_GOOD:
			return false              # 아직 판정 창 밖(이른 입력) — 소비 안 함
		if d > W_GOOD:
			continue                  # 이미 지나감(곧 MISS 처리)
		# 판정 창 안 가장 이른 미판정 노트
		if note_type[i] == T_FLICK:
			if not is_flick_key and not (easy_flick and kind == "tap"):
				return false          # 탭 키로 플릭 → 무시
		elif kind != "tap":
			return false              # 플릭 키로 탭/홀드 → 무시
		_judge_head(i, d)
		return true
	return false


## 레인의 마지막 키를 뗐다(웹 onRelease). 진행 중 hold의 꼬리를 판정한다.
func release(lane: int, t: float) -> void:
	if autoplay or lane < 0 or lane >= LANES:
		return
	var h: int = active_hold[lane]
	if h < 0:
		return
	_end_hold(h, t >= note_end[h] - HOLD_TAIL_LENIENCY, t)


## 곡 시각 now까지 진행: 판정 창을 지난 노트 MISS, 끝까지 누른 hold 완료, 키가 떼어진 hold 끊기, autoplay.
## down_mask: 지금 눌려 있는 레인 비트(1 << lane). autoplay면 무시.
func advance(now: float, down_mask: int = 0) -> void:
	var auto: bool = autoplay
	for lane in LANES:
		var list: PackedInt32Array = lane_notes[lane]
		var n_list: int = list.size()
		var hi: int = lane_head[lane]
		while hi < n_list and note_head[list[hi]] != J_NONE:
			hi += 1
		lane_head[lane] = hi
		for k in range(hi, n_list):
			var i: int = list[k]
			if note_head[i] != J_NONE:
				continue
			if auto:
				if note_t[i] <= now:
					_judge_head(i, 0.0)
					var flick: bool = note_type[i] == T_FLICK
					_events.append({"type": "press", "lane": lane, "kind": "flick" if flick else "tap"})
					auto_down[lane] = note_end[i] if note_type[i] == T_HOLD else note_t[i] + 0.08
					continue
				break
			if now - note_t[i] > W_GOOD + MISS_SLACK:
				_miss_head(i, now)
				continue
			break
		var h: int = active_hold[lane]
		if h >= 0:
			if now >= note_end[h]:
				_end_hold(h, true, note_end[h])
			elif not auto and (down_mask & (1 << lane)) == 0 and now > hold_grace_until:
				_end_hold(h, now >= note_end[h] - HOLD_TAIL_LENIENCY, now)


## autoplay의 가상 누름이 지금 눌린 상태인지(렌더러의 레인 빛)
func auto_lane_down(lane: int, now: float) -> bool:
	return now <= auto_down[lane] and now >= 0.0


# =====================================================================
#  판정 기록
# =====================================================================

func _record(j: int, i: int, tail_part: bool, delta: float, has_delta: bool) -> Dictionary:
	counts[j] += 1
	judged += 1
	weighted += WEIGHT[j]
	var sfx: String = ""
	if j == J_MISS:
		if combo >= 10:
			sfx = "miss"
		combo = 0
	else:
		combo += 1
		if combo > max_combo:
			max_combo = combo
		if j != J_PERFECT and has_delta:
			if delta < 0.0:
				early += 1
			else:
				late += 1
	var timing: int = 0
	if (j == J_GREAT or j == J_GOOD) and has_delta:
		timing = -1 if delta < 0.0 else 1
	var ev: Dictionary = {
		"type": "judge",
		"lane": note_lane[i],
		"note": i,
		"part": "tail" if tail_part else "head",
		"note_type": "holdEnd" if tail_part else TYPE_NAMES[note_type[i]],
		"judgement": J_NAMES[j],
		"timing": timing,
		"combo": combo,
		"sfx": sfx,
	}
	_events.append(ev)
	return ev


func _judge_head(i: int, delta: float) -> void:
	var a: float = absf(delta)
	var j: int = J_PERFECT if a <= W_PERFECT else (J_GREAT if a <= W_GREAT else J_GOOD)
	note_head[i] = j
	note_hit_at[i] = note_t[i] + delta
	var ev: Dictionary = _record(j, i, false, delta, true)
	if note_type[i] == T_HOLD:
		var lane: int = note_lane[i]
		var prev: int = active_hold[lane]
		if prev >= 0:
			_end_hold(prev, note_hit_at[i] >= note_end[prev] - HOLD_TAIL_LENIENCY, note_hit_at[i])
		note_holding[i] = 1
		active_hold[lane] = i
		ev["sfx"] = "holdStart"
	else:
		note_done[i] = 1
		if note_type[i] == T_FLICK:
			ev["sfx"] = "flick"


func _miss_head(i: int, t: float) -> void:
	note_head[i] = J_MISS
	note_miss_at[i] = t
	_record(J_MISS, i, false, 0.0, false)
	if note_type[i] == T_HOLD:
		note_tail[i] = J_MISS
		_record(J_MISS, i, true, 0.0, false)
	note_done[i] = 1


func _end_hold(i: int, ok: bool, t: float) -> void:
	note_holding[i] = 0
	note_done[i] = 1
	note_released_at[i] = t
	note_tail[i] = J_PERFECT if ok else J_MISS
	var lane: int = note_lane[i]
	if active_hold[lane] == i:
		active_hold[lane] = -1
	var ev: Dictionary = _record(note_tail[i], i, true, 0.0, false)
	if ok:
		ev["sfx"] = "holdEnd"


# =====================================================================
#  점수·결과
# =====================================================================

## 지금까지의 점수: round(1e6 * (0.9*가중합/total + 0.1*maxCombo/total))
func score() -> int:
	if total == 0:
		return 0
	return int(_js_round(1e6 * (0.9 * weighted / float(total) + 0.1 * float(max_combo) / float(total))))


## 화면 표시용 정확도(판정한 것 기준, 0..100)
func live_accuracy() -> float:
	if judged == 0:
		return 100.0
	return 100.0 * weighted / float(judged)


## 모든 판정을 마쳤는지
func all_judged() -> bool:
	return total > 0 and judged >= total


static func rank_of(s: int) -> String:
	if s >= 990000:
		return "SS"
	if s >= 950000:
		return "S"
	if s >= 900000:
		return "A"
	if s >= 800000:
		return "B"
	if s >= 700000:
		return "C"
	return "D"


## JS Math.round(.5는 +∞ 쪽)
static func _js_round(x: float) -> float:
	return floorf(x + 0.5)


## 남은 미판정 노트는 MISS, 진행 중 hold는 완료로 정리하고 Result(SPEC 2절)를 만든다.
func build_result() -> Dictionary:
	for i in count:
		if note_head[i] == J_NONE:
			_miss_head(i, note_t[i])
		elif note_holding[i] != 0:
			_end_hold(i, true, note_end[i])
	var s: int = score()
	return {
		"score": s,
		"maxCombo": max_combo,
		"totalNotes": total,
		"counts": counts_dict(),
		"accuracy": _js_round(10000.0 * weighted / float(total)) / 100.0 if total > 0 else 100.0,
		"rank": rank_of(s),
		"fullCombo": total > 0 and counts[J_MISS] == 0,
		"allPerfect": total > 0 and counts[J_PERFECT] == total,
		"early": early,
		"late": late,
	}


func counts_dict() -> Dictionary:
	return {"perfect": counts[J_PERFECT], "great": counts[J_GREAT], "good": counts[J_GOOD], "miss": counts[J_MISS]}


## 쌓인 이벤트를 꺼낸다(꺼낸 뒤 비움).
func take_events() -> Array[Dictionary]:
	var out: Array[Dictionary] = _events
	_events = []
	return out


func has_events() -> bool:
	return not _events.is_empty()


## 노트별 상태(테스트·디버그용): [{t, lane, type, head, tail}] (head/tail: null 또는 판정 이름)
func debug_notes() -> Array:
	var out: Array = []
	for i in count:
		out.append({
			"t": note_t[i],
			"lane": note_lane[i],
			"type": TYPE_NAMES[note_type[i]],
			"head": null if note_head[i] == J_NONE else J_NAMES[note_head[i]],
			"tail": null if note_tail[i] == J_NONE else J_NAMES[note_tail[i]],
		})
	return out
