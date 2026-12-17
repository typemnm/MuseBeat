extends Control
## PBGame의 렌더러(웹 js/render.js를 옮김): 원근 하이웨이, 노트, 이펙트, HUD.
## PBGame이 매 프레임 상태 필드를 채우고 frame(dt)를 부른다. 그리기는 블렌드 방식별 자식 층(Node2D)의 _draw에서 한다.
##   층 순서: 배경(정적) → 배경 가산(펄스·프리즘 파편) → 하이웨이(정적, 키 가이드) → 레인 가산(빔·판정선 글로우·콤보 글로우·hold 글로우)
##           → 선(비트 라인·판정선·콤보 숫자) → 노트(미리 곱한 알파) → 이펙트 가산(링·빛기둥·파티클·HUD 글로우)
##           → HUD → 위 가산(배너 스윕·카운트다운 링) → 맨 위(카운트다운 숫자)
## 글로우·노트 모양은 스프라이트 아틀라스(game_sprites.gd, 화면 크기가 바뀔 때만 GPU로 한 번 그림)에서 찍는다.
## 이펙트는 고정 크기 풀(링 32, 파티클 700, 빛기둥 16)을 돌려 쓴다. 매 프레임 할당을 피한다.

const D := preload("res://game/draw_util.gd")
const Sprites := preload("res://game/game_sprites.gd")
const NL: int = 6

## 판정(J_*) → 색 번호, 글자
const JCOL: PackedInt32Array = [D.COL_LEMON, D.COL_CYAN, D.COL_MINT, D.COL_GRAY]
const JTEXT: PackedStringArray = ["PERFECT", "GREAT", "GOOD", "MISS"]
const DIFF: Dictionary = {
	"easy": ["EASY", D.COL_MINT], "normal": ["NORMAL", D.COL_CYAN],
	"hard": ["HARD", D.COL_MAGENTA], "expert": ["EXPERT", D.COL_VIOLET],
}
const MILESTONE_COLS: PackedInt32Array = [D.COL_CYAN, D.COL_MAGENTA, D.COL_LEMON, D.COL_VIOLET, D.COL_MINT]
const PRISM_STOPS: PackedFloat32Array = [0.0, 0.35, 0.65, 1.0]

const RINGS: int = 32
const PARTS: int = 700
const PILLARS: int = 16

const ADD_SHADER: String = """shader_type canvas_item;
render_mode blend_add;
varying vec4 vc;
void vertex() { vc = COLOR; }
void fragment() {
	vec4 t = texture(TEXTURE, UV);
	COLOR = vec4(t.rgb * vc.rgb, vc.a);
}
"""

static var _add_mat: ShaderMaterial = null
static var _pm_mat: CanvasItemMaterial = null


class _Layer extends Node2D:
	var painter: Callable

	func _draw() -> void:
		var t0: int = Time.get_ticks_usec()
		painter.call(self)
		var v: Object = painter.get_object()
		v.set(&"stat_draw_usec", int(v.get(&"stat_draw_usec")) + Time.get_ticks_usec() - t0)


# ---------------------------------------------------------------- 설정
var meta: Dictionary = {}
var bg_dim: float = 0.5
var tap_labels: PackedStringArray = PackedStringArray()
var flick_labels: PackedStringArray = PackedStringArray()
var autoplay: bool = false

# ---------------------------------------------------------------- PBGame이 매 프레임 채우는 상태
var judge: PBJudge = null
var song_time: float = -2.0
var approach: float = 1.15
var state: String = "ready"
var score: int = 0
var combo: int = 0
var accuracy: float = 100.0
var progress: float = 0.0
var lane_down_mask: int = 0
var holding_mask: int = 0
var countdown: float = -1.0
var beat_len: float = 0.0
var beat_phase: float = 0.0
var lead_in: float = 2.0

# ---------------------------------------------------------------- 레이아웃
var W: float = 0.0
var H: float = 0.0
var cx: float = 0.0
var judge_y: float = 0.0
var wn: float = 0.0
var lane_w: float = 0.0
var kp: float = 2.0
var top_y: float = 0.0
var vp_y: float = 0.0
var s_bottom: float = 0.0
var note_h: float = 0.0
var note_w: float = 0.0
var unit: float = 1.0
var key_y: float = 0.0

# ---------------------------------------------------------------- 내부 상태
var _layers: Array[_Layer] = []
var _l_bg: _Layer
var _l_bgadd: _Layer
var _l_hw: _Layer
var _l_laneadd: _Layer
var _l_lines: _Layer
var _l_notes: _Layer
var _l_fx: _Layer
var _l_hud: _Layer
var _l_topadd: _Layer
var _l_top: _Layer
var _atlas: Sprites
var _tex: Texture2D

var _now: float = 0.0          # 벽시계(초). 이펙트 애니메이션 기준
var _last_now: float = 0.0
var _dt: float = 0.016
var _paused: bool = false
var _pulse: float = 0.0
var _draw_start: int = 0
var _last_song: float = -1e9

var _beam: PackedFloat32Array = PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _beam_col: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _flash: PackedFloat32Array = PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _flash_col: PackedInt32Array = PackedInt32Array([2, 2, 2, 2, 2, 2])

var _popup_j: int = -1
var _popup_timing: int = 0
var _popup_t0: float = -10.0
var _combo_pulse_t: float = -10.0
var _combo_shown: int = 0
var _edge_t0: float = -10.0
var _edge_col: int = 0
var _banner_text: String = ""
var _banner_t0: float = 0.0
var _disp_score: float = 0.0
var _title_w: float = -1.0
var _title_s: String = ""
var _artist_s: String = ""

# 링 풀
var _r_on: PackedByteArray = PackedByteArray()
var _r_x: PackedFloat32Array = PackedFloat32Array()
var _r_y: PackedFloat32Array = PackedFloat32Array()
var _r_w: PackedFloat32Array = PackedFloat32Array()
var _r_col: PackedInt32Array = PackedInt32Array()
var _r_t0: PackedFloat64Array = PackedFloat64Array()
var _r_dur: PackedFloat32Array = PackedFloat32Array()
var _ring_idx: int = 0
# 파티클 풀
var _p_on: PackedByteArray = PackedByteArray()
var _p_x: PackedFloat32Array = PackedFloat32Array()
var _p_y: PackedFloat32Array = PackedFloat32Array()
var _p_vx: PackedFloat32Array = PackedFloat32Array()
var _p_vy: PackedFloat32Array = PackedFloat32Array()
var _p_life: PackedFloat32Array = PackedFloat32Array()
var _p_age: PackedFloat32Array = PackedFloat32Array()
var _p_size: PackedFloat32Array = PackedFloat32Array()
var _p_grav: PackedFloat32Array = PackedFloat32Array()
var _p_col: PackedInt32Array = PackedInt32Array()
var _part_idx: int = 0
var _p_active: int = 0
# 빛기둥 풀
var _pl_on: PackedByteArray = PackedByteArray()
var _pl_lane: PackedInt32Array = PackedInt32Array()
var _pl_t0: PackedFloat64Array = PackedFloat64Array()
var _pillar_idx: int = 0

# 프리즘 파편(정규화 좌표)
var _shards: Array[Dictionary] = []

var _glass: StyleBoxFlat
var _cap_box: StyleBoxFlat

## 진단용: 마지막 프레임에서 그린 노트·파티클 수
var stat_notes_drawn: int = 0
var stat_particles: int = 0
var stat_draw_usec: int = 0        ## 이번 프레임 레이어 _draw 누적(마이크로초)
var stat_draw_usec_last: int = 0   ## 직전 프레임 값


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	if _add_mat == null:
		var sh: Shader = Shader.new()
		sh.code = ADD_SHADER
		_add_mat = ShaderMaterial.new()
		_add_mat.shader = sh
		_pm_mat = CanvasItemMaterial.new()
		_pm_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	_atlas = Sprites.new()
	add_child(_atlas)
	_tex = _atlas.get_texture()
	_l_bg = _add_layer(_paint_bg, null)
	_l_bgadd = _add_layer(_paint_bgadd, _add_mat)
	_l_hw = _add_layer(_paint_hw, null)
	_l_laneadd = _add_layer(_paint_laneadd, _add_mat)
	_l_lines = _add_layer(_paint_lines, null)
	_l_notes = _add_layer(_paint_notes, _pm_mat)
	_l_fx = _add_layer(_paint_fx, _add_mat)
	_l_hud = _add_layer(_paint_hud, null)
	_l_topadd = _add_layer(_paint_topadd, _add_mat)
	_l_top = _add_layer(_paint_top, null)
	_alloc_pools()
	_make_shards()
	_glass = StyleBoxFlat.new()
	_glass.bg_color = Color8(37, 40, 77, 145)
	_glass.border_color = Color8(238, 243, 255, 51)
	_glass.set_border_width_all(1)
	_glass.set_corner_radius_all(14)
	_glass.anti_aliasing = true
	_cap_box = StyleBoxFlat.new()
	_cap_box.bg_color = Color8(238, 243, 255, 15)
	_cap_box.border_color = Color8(238, 243, 255, 71)
	_cap_box.set_border_width_all(1)
	_cap_box.set_corner_radius_all(7)
	_cap_box.anti_aliasing = true


func _add_layer(painter: Callable, mat: Material) -> _Layer:
	var l: _Layer = _Layer.new()
	l.painter = painter
	if mat != null:
		l.material = mat
	l.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	add_child(l)
	_layers.append(l)
	return l


func _alloc_pools() -> void:
	_r_on.resize(RINGS)
	_r_x.resize(RINGS)
	_r_y.resize(RINGS)
	_r_w.resize(RINGS)
	_r_col.resize(RINGS)
	_r_t0.resize(RINGS)
	_r_dur.resize(RINGS)
	_p_on.resize(PARTS)
	_p_x.resize(PARTS)
	_p_y.resize(PARTS)
	_p_vx.resize(PARTS)
	_p_vy.resize(PARTS)
	_p_life.resize(PARTS)
	_p_age.resize(PARTS)
	_p_size.resize(PARTS)
	_p_grav.resize(PARTS)
	_p_col.resize(PARTS)
	_pl_on.resize(PILLARS)
	_pl_lane.resize(PILLARS)
	_pl_t0.resize(PILLARS)
	_r_on.fill(0)
	_p_on.fill(0)
	_pl_on.fill(0)


## 웹과 같은 시드의 프리즘 파편 10개(JS 배정밀도 곱셈 결과까지 같게)
func _make_shards() -> void:
	var seed_v: Array[int] = [12345]
	var rnd: Callable = func() -> float:
		var p: float = float(seed_v[0]) * 1103515245.0 + 12345.0
		var m: float = fmod(p, 4294967296.0)
		seed_v[0] = int(m) & 0x7fffffff
		return float(seed_v[0]) / 2147483647.0
	var cols: Array[int] = [D.COL_CYAN, D.COL_MAGENTA, D.COL_VIOLET, D.COL_LEMON, D.COL_MINT, D.COL_VIOLET, D.COL_CYAN, D.COL_MAGENTA, D.COL_VIOLET, D.COL_CYAN]
	_shards.clear()
	for k in cols.size():
		var side: float = float(rnd.call()) * 0.26 if k % 2 == 0 else 0.74 + float(rnd.call()) * 0.26
		var sh: Dictionary = {"x": side}
		sh["y"] = rnd.call()
		sh["size"] = 0.035 + float(rnd.call()) * 0.06
		sh["rot"] = float(rnd.call()) * 6.28
		sh["vr"] = (float(rnd.call()) - 0.5) * 0.25
		sh["vx"] = (float(rnd.call()) - 0.5) * 0.006
		sh["vy"] = -0.004 - float(rnd.call()) * 0.01
		sh["col"] = cols[k]
		sh["a"] = 0.35 + float(rnd.call()) * 0.45
		_shards.append(sh)


## 설정. opts: {meta, bg_dim, tap_labels, flick_labels, autoplay}
func configure(opts: Dictionary) -> void:
	meta = opts.get("meta", {})
	bg_dim = clampf(float(opts.get("bg_dim", 0.5)), 0.0, 1.0)
	tap_labels = PackedStringArray(opts.get("tap_labels", []))
	flick_labels = PackedStringArray(opts.get("flick_labels", []))
	autoplay = bool(opts.get("autoplay", false))
	_title_w = -1.0
	_relayout()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_relayout()


# ---------------------------------------------------------------- 레이아웃
func proj(s: float) -> float:
	return 1.0 / (1.0 + kp * s)


func y_at(s: float) -> float:
	return vp_y + (judge_y - vp_y) * proj(s)


func x_at(lane_pos: float, s: float) -> float:
	return cx + (lane_pos * lane_w - wn * 0.5) * proj(s)


func s_at_y(y: float) -> float:
	var f: float = (y - vp_y) / (judge_y - vp_y)
	return (1.0 / f - 1.0) / kp


func _relayout() -> void:
	var sz: Vector2 = size
	if sz.x < 2.0 or sz.y < 2.0:
		return
	W = sz.x
	H = sz.y
	cx = W * 0.5
	judge_y = round(H * 0.80)
	wn = minf(W * 0.92, H * 1.0)
	lane_w = wn / NL
	kp = 2.0
	top_y = H * 0.075
	var fs: float = 1.0 / (1.0 + kp)
	vp_y = (top_y - judge_y * fs) / (1.0 - fs)
	var fb: float = (H - vp_y) / (judge_y - vp_y)
	s_bottom = (1.0 / fb - 1.0) / kp
	note_h = clampf(lane_w * 0.16, 10.0, 26.0)
	note_w = lane_w * 0.88
	unit = minf(W, H * 16.0 / 9.0) / 1280.0
	key_y = judge_y + (H - judge_y) * 0.5
	_title_w = -1.0
	_atlas.build(int(round(clampf(lane_w * 1.1, 48.0, 160.0))), int(round(note_w)), int(round(note_h)), int(round(lane_w * 0.4)))
	for l in _layers:
		l.queue_redraw()


## 판정선 위 레인 중심(이 노드 기준 좌표). 포인터 테스트용
func lane_point(lane: int) -> Vector2:
	return Vector2(x_at(lane + 0.5, 0.0), judge_y - note_h)


## 이 노드 기준 좌표 → 레인(-1: 레인 밖)
func lane_at(p: Vector2) -> int:
	if W <= 0.0:
		return -1
	var f: float = (p.y - vp_y) / (judge_y - vp_y)
	if f <= 0.2 or p.y < H * 0.3:
		return -1
	var lpos: float = ((p.x - cx) / f + wn * 0.5) / lane_w
	if lpos < -0.3 or lpos > NL + 0.3:
		return -1
	return clampi(int(floor(lpos)), 0, NL - 1)


# ---------------------------------------------------------------- 외부 이벤트
func press(lane: int, kind: String) -> void:
	if lane < 0 or lane >= NL:
		return
	_beam_col[lane] = D.COL_MAGENTA if kind == "flick" else D.COL_CYAN
	_beam[lane] = maxf(_beam[lane], 0.9)


## 판정 이펙트. j: PBJudge.J_*, type: "tap"|"flick"|"hold"|"holdEnd", timing: -1 EARLY / 1 LATE / 0
func judge_fx(lane: int, j: int, type: String, timing: int, p_combo: int) -> void:
	if W <= 0.0 or lane < 0 or lane >= NL:
		return
	var now: float = _clock()
	var x: float = x_at(lane + 0.5, 0.0)
	var y: float = judge_y
	var col: int = JCOL[j]
	_popup_j = j
	_popup_timing = timing
	_popup_t0 = now
	if j != PBJudge.J_MISS:
		var big: bool = j == PBJudge.J_PERFECT
		_spawn_ring(x, y, lane_w * (1.5 if big else 1.25), col, 0.42 if big else 0.34, now)
		_spawn_particles(x, y, col, 14 if j == PBJudge.J_PERFECT else (10 if j == PBJudge.J_GREAT else 6), 520.0, true)
		_flash[lane] = 0.9 if j == PBJudge.J_PERFECT else 0.65
		_flash_col[lane] = col
		if type == "flick":
			var pi: int = _pillar_idx
			_pillar_idx = (_pillar_idx + 1) % PILLARS
			_pl_on[pi] = 1
			_pl_lane[pi] = lane
			_pl_t0[pi] = now
			_spawn_particles(x, y - note_h, D.COL_MAGENTA, 8, 700.0, true)
		if type == "holdEnd":
			_spawn_ring(x, y, lane_w * 1.9, D.COL_MINT, 0.5, now)
		if p_combo > 0 and p_combo % 50 == 0:
			_edge_t0 = now
			_edge_col = MILESTONE_COLS[(p_combo / 50 - 1) % MILESTONE_COLS.size()]
	else:
		_flash[lane] = 0.35
		_flash_col[lane] = D.COL_GRAY


func banner(text: String) -> void:
	_banner_text = text
	_banner_t0 = _clock()


func set_paused(p: bool) -> void:
	_paused = p


func _clock() -> float:
	return _last_now if _last_now > 0.0 else float(Time.get_ticks_usec()) * 1e-6


func _spawn_particles(x: float, y: float, col: int, n: int, speed: float, up: bool) -> void:
	var u: float = unit
	for k in n:
		var i: int = _part_idx
		_part_idx = (_part_idx + 1) % PARTS
		var ang: float = (-PI * 0.5 + (randf() - 0.5) * 2.2) if up else randf() * TAU
		var sp: float = (0.35 + randf() * 0.65) * speed * u
		_p_on[i] = 1
		_p_x[i] = x + (randf() - 0.5) * lane_w * 0.5
		_p_y[i] = y
		_p_vx[i] = cos(ang) * sp
		_p_vy[i] = sin(ang) * sp
		_p_life[i] = 0.35 + randf() * 0.35
		_p_age[i] = 0.0
		_p_size[i] = (6.0 + randf() * 10.0) * u
		_p_col[i] = D.COL_WHITE if randf() < 0.3 else col
		_p_grav[i] = 700.0 * u


func _spawn_ring(x: float, y: float, w: float, col: int, dur: float, now: float) -> void:
	var i: int = _ring_idx
	_ring_idx = (_ring_idx + 1) % RINGS
	_r_on[i] = 1
	_r_x[i] = x
	_r_y[i] = y
	_r_w[i] = w
	_r_col[i] = col
	_r_t0[i] = now
	_r_dur[i] = dur


# ---------------------------------------------------------------- 프레임(상태 갱신)
func frame(_delta: float) -> void:
	stat_draw_usec_last = stat_draw_usec
	stat_draw_usec = 0
	if size.x != W or size.y != H:
		_relayout()
	if W <= 0.0:
		return
	var now: float = float(Time.get_ticks_usec()) * 1e-6
	_dt = minf(0.1, now - _last_now) if _last_now > 0.0 else 0.016
	_last_now = now
	_now = now
	var t: float = song_time
	if t < _last_song - 0.5:
		_draw_start = 0
	_last_song = t
	# 비트 펄스
	_pulse = 0.0
	if beat_len > 0.0 and t > -0.5:
		var bp: float = (t - beat_phase) / beat_len
		_pulse = exp(-(bp - floor(bp)) * 5.0)
		if state != "playing":
			_pulse *= 0.3
	# 프리즘 파편 이동
	for sh in _shards:
		sh["y"] = float(sh["y"]) + float(sh["vy"]) * _dt
		sh["x"] = float(sh["x"]) + float(sh["vx"]) * _dt
		sh["rot"] = float(sh["rot"]) + float(sh["vr"]) * _dt
		if float(sh["y"]) < -0.12:
			sh["y"] = 1.12
		if float(sh["x"]) < -0.1:
			sh["x"] = 1.1
		elif float(sh["x"]) > 1.1:
			sh["x"] = -0.1
	# 레인 빔·플래시
	for l in NL:
		if lane_down_mask & (1 << l):
			_beam[l] = 1.0
		else:
			_beam[l] *= exp(-_dt * 14.0)
		_flash[l] *= exp(-_dt * 9.0)
	# 콤보 펄스
	if combo != _combo_shown:
		if combo > _combo_shown:
			_combo_pulse_t = now
		_combo_shown = combo
	# 홀드 스파크
	for l in NL:
		if (holding_mask & (1 << l)) and state == "playing" and randf() < _dt * 45.0:
			_spawn_particles(x_at(l + 0.5, 0.0), judge_y, D.COL_MINT if randf() < 0.5 else D.COL_WHITE, 1, 380.0, true)
	# 파티클 물리
	var dt: float = _dt
	var active: int = 0
	for i in PARTS:
		if _p_on[i] == 0:
			continue
		var age: float = _p_age[i] + dt
		if age >= _p_life[i]:
			_p_on[i] = 0
			continue
		_p_age[i] = age
		var vy: float = _p_vy[i] + _p_grav[i] * dt
		var vx: float = _p_vx[i] * (1.0 - 2.2 * dt)
		vy *= 1.0 - 1.2 * dt
		_p_vx[i] = vx
		_p_vy[i] = vy
		_p_x[i] += vx * dt
		_p_y[i] += vy * dt
		active += 1
	_p_active = active
	stat_particles = active
	# 점수 표시
	_disp_score += (float(score) - _disp_score) * minf(1.0, dt * 14.0)
	if absf(float(score) - _disp_score) < 1.0:
		_disp_score = float(score)
	for i in range(1, _layers.size()):
		if _layers[i] != _l_hw:
			_layers[i].queue_redraw()


# ---------------------------------------------------------------- 그리기 도우미
func _spr(ci: CanvasItem, region: Rect2, center: Vector2, sz: Vector2, alpha: float) -> void:
	if alpha <= 0.003:
		return
	ci.draw_texture_rect_region(_tex, Rect2(center - sz * 0.5, sz), region, Color(1, 1, 1, minf(alpha, 1.0)))


## 미리 곱한 알파 층(노트)용
func _spr_pm(ci: CanvasItem, region: Rect2, center: Vector2, sz: Vector2, alpha: float) -> void:
	if alpha <= 0.003:
		return
	var a: float = minf(alpha, 1.0)
	ci.draw_texture_rect_region(_tex, Rect2(center - sz * 0.5, sz), region, Color(a, a, a, a))


func _note_spr(ci: CanvasItem, spec: Dictionary, lane_pos: float, s: float, alpha: float) -> void:
	var f: float = proj(s)
	var r: Rect2 = spec["rect"]
	_spr_pm(ci, r, Vector2(x_at(lane_pos, s), y_at(s)), r.size * f, alpha)


func _text(ci: CanvasItem, weight: int, fsize: float, x: float, y_mid: float, text: String, color: Color, align: int = 0, spacing: float = 0.0) -> float:
	var fs: int = int(round(fsize))
	if fs < 1 or text.is_empty():
		return 0.0
	var f: SystemFont = D.font(weight)
	var base: float = y_mid + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
	var w: float = _text_width(f, text, fs, spacing)
	var x0: float = x if align < 0 else (x - w * 0.5 if align == 0 else x - w)
	if spacing == 0.0:
		ci.draw_string(f, Vector2(x0, base), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)
	else:
		var xx: float = x0
		for i in text.length():
			var ch: String = text[i]
			ci.draw_char(f, Vector2(xx, base), ch, fs, color)
			xx += f.get_char_size(text.unicode_at(i), fs).x + spacing
	return w


## 글자마다 가로 그라디언트 색(웹 prism 그라디언트 채우기 근사)
func _text_prism(ci: CanvasItem, weight: int, fsize: float, x: float, y_mid: float, text: String, alpha: float, spacing: float) -> void:
	var fs: int = int(round(fsize))
	if fs < 1 or alpha <= 0.003:
		return
	var f: SystemFont = D.font(weight)
	var base: float = y_mid + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
	var w: float = _text_width(f, text, fs, spacing)
	var xx: float = x - w * 0.5
	var stops: PackedFloat32Array = PRISM_STOPS
	var cols: PackedColorArray = PackedColorArray([D.C_CYAN, D.C_VIOLET, D.C_MAGENTA, D.C_LEMON])
	for i in text.length():
		var cw: float = f.get_char_size(text.unicode_at(i), fs).x
		var u: float = clampf((xx + cw * 0.5 - W * 0.25) / (W * 0.5), 0.0, 1.0)
		ci.draw_char(f, Vector2(xx, base), text[i], fs, D.with_a(D.grad_at(stops, cols, u), alpha))
		xx += cw + spacing


func _text_width(f: Font, text: String, fs: int, spacing: float) -> float:
	if spacing == 0.0:
		return f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var w: float = 0.0
	for i in text.length():
		w += f.get_char_size(text.unicode_at(i), fs).x
	return w + spacing * maxf(0.0, float(text.length() - 1))


func _truncate(f: Font, fs: int, s: String, max_w: float) -> String:
	if s.is_empty():
		return ""
	if f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= max_w:
		return s
	var lo: int = 0
	var hi: int = s.length()
	while lo < hi:
		var mid: int = (lo + hi + 1) >> 1
		if f.get_string_size(s.substr(0, mid) + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= max_w:
			lo = mid
		else:
			hi = mid - 1
	return s.substr(0, lo) + "…"


## 레인 위치 l0..l1, 깊이 s0(아래)..s1(위) 사다리꼴을 y 방향 그라디언트(stops는 y_top→y_bot 기준 0..1)로 채운다
func _trap_vgrad(rid: RID, l0: float, l1: float, y_top: float, y_bot: float, stops: PackedFloat32Array, cols: PackedColorArray, alpha: float = 1.0, premult: bool = false) -> void:
	var left: PackedVector2Array = PackedVector2Array()
	var right: PackedVector2Array = PackedVector2Array()
	var lc: PackedColorArray = PackedColorArray()
	for i in stops.size():
		var y: float = y_top + (y_bot - y_top) * stops[i]
		var s: float = s_at_y(y)
		left.append(Vector2(x_at(l0, s), y))
		right.append(Vector2(x_at(l1, s), y))
		var c: Color = cols[i]
		c.a *= alpha
		lc.append(D.pm(c) if premult else c)
	D.strip(rid, left, right, lc, lc)


# ================================================================ 층별 그리기
## 배경(정적): 그라디언트, 소실점 안개, 별, 비네트, bgDim
func _paint_bg(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	D.grid(rid, PackedFloat32Array([0.0, W]), PackedFloat32Array([0.0, H]), PackedColorArray([D.C_BG0, D.C_BG0, D.C_BG1, D.C_BG1]))
	var fr: float = maxf(W, H) * 0.6
	D.radial(rid, Vector2(W * 0.5, top_y), Vector2.ONE, PackedFloat32Array([0.0, fr * 0.5, fr]),
		PackedColorArray([Color8(138, 125, 255, 71), Color8(138, 125, 255, 18), Color8(138, 125, 255, 0)]), 48)
	# 별(웹과 같은 시드)
	var seed_v: int = 777
	var n: int = int(round(W * H / 9000.0))
	for i in n:
		seed_v = (seed_v * 16807) % 2147483647
		var x: float = float(seed_v) / 2147483647.0 * W
		seed_v = (seed_v * 16807) % 2147483647
		var y: float = float(seed_v) / 2147483647.0 * H * 0.9
		seed_v = (seed_v * 16807) % 2147483647
		var a: float = 0.15 + float(seed_v) / 2147483647.0 * 0.55
		seed_v = (seed_v * 16807) % 2147483647
		var sz: float = 1.0 if float(seed_v) / 2147483647.0 < 0.9 else 1.8
		ci.draw_rect(Rect2(x, y, sz, sz), Color(230.0 / 255.0, 235.0 / 255.0, 1.0, snappedf(a, 0.01)))
	# 비네트
	var vc: Vector2 = Vector2(W * 0.5, H * 0.55)
	var r0: float = minf(W, H) * 0.35
	var r1: float = maxf(W, H) * 0.8
	var far: float = maxf(r1 * 1.01, Vector2(W, H).length() * 1.2)
	D.radial(rid, vc, Vector2.ONE, PackedFloat32Array([r0, r1, far]),
		PackedColorArray([Color(3.0 / 255, 4.0 / 255, 14.0 / 255, 0.0), Color(3.0 / 255, 4.0 / 255, 14.0 / 255, 0.6), Color(3.0 / 255, 4.0 / 255, 14.0 / 255, 0.6)]), 48)
	if bg_dim > 0.0:
		ci.draw_rect(Rect2(0, 0, W, H), Color(2.0 / 255, 3.0 / 255, 10.0 / 255, bg_dim * 0.55))


## 배경 가산: 소실점 펄스 글로우, 프리즘 파편
func _paint_bgadd(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var bg_vis: float = 1.0 - bg_dim * 0.7
	var p: float = _pulse
	_spr(ci, _atlas.soft_rects[D.COL_VIOLET], Vector2(cx, top_y + H * 0.02), Vector2(W * 0.95, H * 0.42), (0.22 + 0.22 * p) * bg_vis)
	var m: float = maxf(W, H)
	for sh in _shards:
		var s: float = float(sh["size"]) * m * (1.0 + p * 0.04)
		var a: float = float(sh["a"]) * bg_vis * (0.75 + 0.25 * p)
		if a <= 0.003:
			continue
		var col: Color = D.COLS[int(sh["col"])]
		ci.draw_set_transform(Vector2(float(sh["x"]) * W, float(sh["y"]) * H), float(sh["rot"]), Vector2.ONE)
		var o: Vector2 = Vector2(-s * 0.5, -s * 0.5)
		var p0: Vector2 = o + Vector2(s * 0.5, s * 0.06)
		var p1: Vector2 = o + Vector2(s * 0.94, s * 0.82)
		var p2: Vector2 = o + Vector2(s * 0.1, s * 0.9)
		# 대각 그라디언트(col .32 → 흰 .10 → col .04)를 꼭짓점 색으로
		var stops: PackedFloat32Array = PackedFloat32Array([0.0, 0.5, 1.0])
		var gc: PackedColorArray = PackedColorArray([D.with_a(col, 0.32 * a), Color(1, 1, 1, 0.10 * a), D.with_a(col, 0.04 * a)])
		ci.draw_polygon(PackedVector2Array([p0, p1, p2]), PackedColorArray([D.grad_at(stops, gc, 0.28), D.grad_at(stops, gc, 0.88), D.grad_at(stops, gc, 0.5)]))
		ci.draw_polyline(PackedVector2Array([p0, p1, p2, p0]), D.with_a(col, 0.55 * a), 1.0, true)
		ci.draw_line(p0, o + Vector2(s * 0.51, s * 0.86), Color(1, 1, 1, 0.18 * a), 1.0, true)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## 하이웨이(정적): 바닥, 레인 음영, 구분선, 가장자리 빛, 키 가이드
func _paint_hw(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	var s_b: float = s_bottom - 0.01
	var y_t: float = y_at(1.0)
	var yb: float = y_at(s_b)
	var jf: float = (judge_y - y_t) / (H - y_t)
	# 바닥면
	var floor_stops: PackedFloat32Array = PackedFloat32Array([0.0, 0.55, jf, 1.0])
	var floor_cols: PackedColorArray = PackedColorArray([Color8(14, 16, 48, 89), Color8(14, 16, 46, 199), Color8(18, 20, 56, 230), Color8(8, 9, 26, 245)])
	var fstops: PackedFloat32Array = floor_stops.duplicate()
	var fcols: PackedColorArray = floor_cols.duplicate()
	fstops.append((yb - y_t) / (H - y_t))
	fcols.append(floor_cols[3])
	_trap_vgrad(rid, 0.0, NL, y_t, H, fstops, fcols)
	# 교차 레인 음영
	for l in range(0, NL, 2):
		_trap_vgrad(rid, l, l + 1, y_t, judge_y, PackedFloat32Array([0.0, 1.0]), PackedColorArray([Color8(120, 130, 255, 9), Color8(120, 130, 255, 9)]))
	# 레인 구분선
	for l in range(1, NL):
		var center: bool = l == NL / 2
		var c1: Color = Color8(200, 210, 255, 87) if center else Color8(180, 195, 255, 46)
		ci.draw_polyline_colors(PackedVector2Array([Vector2(x_at(l, 1.0), y_t), Vector2(x_at(l, 0.0), judge_y)]),
			PackedColorArray([Color8(180, 195, 255, 0), c1]), 1.5 if center else 1.0, true)
		ci.draw_line(Vector2(x_at(l, 0.0), judge_y), Vector2(x_at(l, s_b), yb), Color8(180, 195, 255, 18), 1.0, true)
	# 가장자리: 프리즘 그라디언트 선 + 글로우
	for side in 2:
		var lp: float = 0.0 if side == 0 else float(NL)
		var col: Color = D.C_CYAN if side == 0 else D.C_MAGENTA
		var a0: Vector2 = Vector2(x_at(lp, 1.0), y_t)
		var a1: Vector2 = Vector2(x_at(lp, s_b), yb)
		var us: PackedFloat32Array = PackedFloat32Array([0.0, 0.35, jf, 1.0])
		var ucs: PackedColorArray = PackedColorArray([D.with_a(D.C_VIOLET, 0.0), D.with_a(D.C_VIOLET, 0.55), col, D.with_a(col, 0.25)])
		for p in range(3, -1, -1):
			var ga: float = 1.0 if p == 0 else 0.12 / p
			var pts: PackedVector2Array = PackedVector2Array()
			var cs: PackedColorArray = PackedColorArray()
			for i in us.size():
				var y: float = y_t + (H - y_t) * us[i]
				pts.append(a0.lerp(a1, (y - y_t) / (yb - y_t)))
				var c: Color = ucs[i]
				c.a *= ga
				cs.append(c)
			ci.draw_polyline_colors(pts, cs, 1.6 if p == 0 else 2.0 + p * 4.0, true)
	# 판정선 아래 키 가이드 영역
	_trap_vgrad(rid, 0.0, NL, judge_y, yb, PackedFloat32Array([0.0, (H - judge_y) / (yb - judge_y), 1.0]),
		PackedColorArray([Color8(77, 232, 255, 15), Color8(77, 232, 255, 0), Color8(77, 232, 255, 0)]))
	# 키 캡
	var s_k: float = s_at_y(key_y)
	var f_k: float = proj(s_k)
	var cap_w: float = clampf(lane_w * 0.36 * f_k, 26.0, 54.0)
	var cap_h: float = clampf(cap_w * 0.78, 22.0, 40.0)
	var fsz: float = round(cap_h * 0.5)
	for l in NL:
		var x: float = x_at(l + 0.5, s_k)
		var y: float = key_y - cap_h * 0.15
		ci.draw_style_box(_cap_box, Rect2(x - cap_w * 0.5, y - cap_h * 0.5, cap_w, cap_h))
		_text(ci, 700, fsz, x, y + 1.0, tap_labels[l] if l < tap_labels.size() else "", Color8(238, 243, 255, 235))
		if l < flick_labels.size() and not flick_labels[l].is_empty():
			_text(ci, 700, round(fsz * 0.72), x, y + cap_h * 0.5 + fsz * 0.85, "▲ " + flick_labels[l], D.with_a(D.C_MAGENTA, 0.85))


## 레인 가산: 누름 빔·판정 플래시, 판정선 글로우, 콤보 글로우, hold 머리 글로우
func _paint_laneadd(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	var y_top: float = y_at(0.55)
	var beam_stops: PackedFloat32Array = PackedFloat32Array([0.0, 0.35, 1.0])
	for l in NL:
		var a: float = maxf(_beam[l] * 0.85, _flash[l])
		if a < 0.01:
			continue
		var c: int = _flash_col[l] if _flash[l] > _beam[l] * 0.85 else _beam_col[l]
		var col: Color = D.COLS[c]
		_trap_vgrad(rid, l + 0.02, l + 0.98, judge_y, y_top, beam_stops,
			PackedColorArray([D.with_a(col, 0.42), D.with_a(col, 0.14), D.with_a(col, 0.0)]), a)
	# 판정선 글로우 띠
	var jx0: float = x_at(0.0, 0.0)
	var jx1: float = x_at(NL, 0.0)
	var bw: float = (jx1 - jx0) + 120.0
	var bh: float = 60.0 + _pulse * 14.0
	var ga: float = 0.55 + 0.35 * _pulse
	var bx0: float = cx - bw * 0.5
	var by0: float = judge_y - bh * 0.5
	var mid: Color = Color(160.0 / 255, 240.0 / 255, 1.0, 0.55 * ga)
	var z: Color = Color(77.0 / 255, 232.0 / 255, 1.0, 0.0)
	D.grid(rid, PackedFloat32Array([bx0, bx0 + bw * 0.12, bx0 + bw * 0.88, bx0 + bw]), PackedFloat32Array([by0, by0 + bh * 0.5, by0 + bh]),
		PackedColorArray([z, z, z, z, z, mid, mid, z, z, z, z, z]))
	# 콤보 글로우
	if _combo_visible():
		var pe: float = _now - _combo_pulse_t
		var csz: float = H * 0.085
		_spr(ci, _atlas.soft_rects[_combo_col()], Vector2(cx, H * 0.31), Vector2(csz * 4.2, csz * 1.9), 0.35 + 0.25 * exp(-pe * 8.0))
	# 누르고 있는 hold 머리 글로우
	if judge != null:
		var hp: float = 0.75 + 0.25 * sin(_now * 30.0)
		for l in NL:
			if judge.active_hold[l] >= 0:
				_spr(ci, _atlas.glow_rects[D.COL_MINT], Vector2(x_at(l + 0.5, 0.0), judge_y), Vector2(lane_w * 1.4, lane_w * 0.6), 0.8 * hp)


func _combo_visible() -> bool:
	return combo >= 3 and state != "finished" and _banner_text.is_empty() and countdown <= 0.0 and not _paused


func _combo_col() -> int:
	return D.COL_LEMON if combo >= 100 else (D.COL_CYAN if combo >= 50 else D.COL_VIOLET)


## 선: 비트 라인, 판정선, 콤보 숫자
func _paint_lines(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	var t: float = song_time
	var ap: float = approach
	if beat_len > 0.0:
		var b0: int = int(ceil((t - beat_phase) / beat_len))
		var b1: int = int(floor((t + ap - beat_phase) / beat_len))
		if b1 - b0 < 64:
			for b in range(b0, b1 + 1):
				var bt: float = beat_phase + b * beat_len
				var s: float = (bt - t) / ap
				if s < 0.0 or s > 1.0:
					continue
				var down: bool = posmod(b, 4) == 0
				var ba: float = (0.3 if down else 0.13) * (1.0 - s * 0.7) * minf(1.0, (1.0 - s) * 8.0)
				var c: Color = Color(200.0 / 255, 190.0 / 255, 1.0, ba) if down else Color(170.0 / 255, 185.0 / 255, 1.0, ba)
				var yy: float = y_at(s)
				ci.draw_line(Vector2(x_at(0.0, s), yy), Vector2(x_at(NL, s), yy), c, (1.6 * proj(s) + 0.5) if down else 1.0, true)
	# 판정선
	var jx0: float = x_at(0.0, 0.0)
	var jx1: float = x_at(NL, 0.0)
	var jm: float = (jx0 + jx1) * 0.5
	D.grid(rid, PackedFloat32Array([jx0, jm, jx1]), PackedFloat32Array([judge_y - 1.5, judge_y + 1.5]),
		PackedColorArray([D.C_CYAN, D.C_WHITE, D.C_MAGENTA, D.C_CYAN, D.C_WHITE, D.C_MAGENTA]))
	# 콤보
	if _combo_visible():
		var pe: float = _now - _combo_pulse_t
		var sc: float = 1.0 + 0.2 * exp(-pe * 14.0)
		var cy: float = H * 0.31
		var csz: float = H * 0.085
		ci.draw_set_transform(Vector2(cx, cy), 0.0, Vector2(sc, sc))
		_text(ci, 800, csz, 0.0, 0.0, str(combo), Color(D.C_TEXT, 0.92))
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		_text(ci, 700, csz * 0.24, cx, cy + csz * 0.68, "COMBO", D.rgba(_combo_col(), 0.85), 0, csz * 0.1)


## 노트(미리 곱한 알파 블렌드): hold 몸통, 꼬리, 머리, tap, flick(+셰브론), 지나간 MISS 노트
func _paint_notes(ci: CanvasItem) -> void:
	stat_notes_drawn = 0
	if W <= 0.0 or judge == null or not _atlas.notes.has("tap"):
		return
	var rid: RID = ci.get_canvas_item()
	var j: PBJudge = judge
	var t: float = song_time
	var ap: float = approach
	var count: int = j.count
	while _draw_start < count:
		if j.note_done[_draw_start] != 0 and j.note_end[_draw_start] < t - 0.8:
			_draw_start += 1
		else:
			break
	var limit: float = t + ap * 1.02
	var end_idx: int = _draw_start
	while end_idx < count and j.note_t[end_idx] <= limit:
		end_idx += 1
	var spr_tap: Dictionary = _atlas.notes["tap"]
	var spr_flick: Dictionary = _atlas.notes["flick"]
	var spr_hold: Dictionary = _atlas.notes["hold"]
	var spr_miss: Dictionary = _atlas.notes["miss"]
	var spr_tail: Dictionary = _atlas.notes["tail"]
	var spr_miss_tail: Dictionary = _atlas.notes["miss_tail"]
	var chev_rect: Rect2 = _atlas.chev["rect"]
	var chev_phase: float = fmod(_now * 1.8, 1.0)
	var y0: float = y_at(0.0)
	var y1: float = y_at(1.0)
	var drawn: int = 0
	for k in range(end_idx - 1, _draw_start - 1, -1):
		var s: float = (j.note_t[k] - t) / ap
		var lane: int = j.note_lane[k]
		var lp: float = lane + 0.5
		var head: int = j.note_head[k]
		if j.note_type[k] == PBJudge.T_HOLD:
			var missed: bool = head == PBJudge.J_MISS or j.note_tail[k] == PBJudge.J_MISS
			var holding: bool = j.note_holding[k] != 0
			if j.note_done[k] != 0 and not missed:
				continue
			var s_end: float = (j.note_end[k] - t) / ap
			var s_head: float = 0.0 if holding else s
			if missed and s_end < s_bottom:
				continue
			var sa: float = maxf(s_head, s_bottom)
			var sb: float = minf(s_end, 1.0)
			if sb > sa:
				var ga: float = 0.5 if missed else (1.0 if holding else _fade_far(sb))
				var ya: float = y_at(sa)
				var yb: float = y_at(sb)
				var ca: Color
				var cb: Color
				if missed:
					ca = Color8(140, 147, 173, 56)
					cb = ca
				elif holding:
					ca = Color8(200, 255, 228, 158).lerp(Color8(125, 255, 184, 77), (ya - y0) / (y1 - y0))
					cb = Color8(200, 255, 228, 158).lerp(Color8(125, 255, 184, 77), (yb - y0) / (y1 - y0))
				else:
					ca = Color8(125, 255, 184, 87).lerp(Color8(125, 255, 184, 41), (ya - y0) / (y1 - y0))
					cb = Color8(125, 255, 184, 87).lerp(Color8(125, 255, 184, 41), (yb - y0) / (y1 - y0))
				ca.a *= ga
				cb.a *= ga
				ca = D.pm(ca)
				cb = D.pm(cb)
				var pa0: Vector2 = Vector2(x_at(lane + 0.14, sa), ya)
				var pa1: Vector2 = Vector2(x_at(lane + 0.86, sa), ya)
				var pb0: Vector2 = Vector2(x_at(lane + 0.14, sb), yb)
				var pb1: Vector2 = Vector2(x_at(lane + 0.86, sb), yb)
				D.strip(rid, PackedVector2Array([pb0, pa0]), PackedVector2Array([pb1, pa1]), PackedColorArray([cb, ca]), PackedColorArray([cb, ca]))
				var ec: Color = Color8(170, 175, 200, 89) if missed else (Color8(220, 255, 236, 242) if holding else Color8(125, 255, 184, 191))
				ec.a *= ga
				ec = D.pm(ec)
				ci.draw_line(pb0, pa0, ec, 1.2, true)
				ci.draw_line(pb1, pa1, ec, 1.2, true)
				if not missed:
					var mc: Color = Color(1, 1, 1, 0.9) if holding else Color8(200, 255, 225, 115)
					mc.a *= ga
					ci.draw_line(Vector2(x_at(lp, sb), yb), Vector2(x_at(lp, sa), ya), D.pm(mc), 2.2 if holding else 1.2, true)
			if s_end <= 1.02 and s_end >= s_bottom:
				_note_spr(ci, spr_miss_tail if missed else spr_tail, lp, s_end, (0.5 if missed else 1.0) * _fade_far(s_end))
			if holding:
				_note_spr(ci, spr_hold, lp, 0.0, 1.0)
			elif head == PBJudge.J_NONE and s <= 1.02:
				_note_spr(ci, spr_hold, lp, s, _fade_far(s))
			elif missed and head == PBJudge.J_MISS and s >= s_bottom:
				_note_spr(ci, spr_miss, lp, s, 0.5)
			drawn += 1
			continue
		if head == PBJudge.J_NONE:
			if s > 1.02 or s < s_bottom:
				continue
			var al: float = _fade_far(s)
			if j.note_type[k] == PBJudge.T_FLICK:
				_note_spr(ci, spr_flick, lp, s, al)
				var f: float = proj(s)
				var csz: Vector2 = chev_rect.size * f
				for q in 2:
					var ph: float = fmod(chev_phase + q * 0.5, 1.0)
					var cyy: float = y_at(s) - (note_h * 0.9 + ph * note_h * 1.6) * f
					_spr_pm(ci, chev_rect, Vector2(x_at(lp, s), cyy), csz, al * sin(ph * PI))
			else:
				_note_spr(ci, spr_tap, lp, s, al)
			drawn += 1
		elif head == PBJudge.J_MISS and s >= s_bottom:
			_note_spr(ci, spr_miss, lp, s, 0.5 * clampf(1.0 + s / 0.15, 0.0, 1.0))
			drawn += 1
	stat_notes_drawn = drawn


func _fade_far(s: float) -> float:
	return clampf((1.02 - s) / 0.12, 0.0, 1.0)


## 이펙트 가산: 링, 플릭 빛기둥, 파티클, 그리고 HUD 아래에 깔리는 글로우(진행 바 끝, 판정 글자, 마일스톤 가장자리)
func _paint_fx(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	var now: float = _now
	# 링
	for i in RINGS:
		if _r_on[i] == 0:
			continue
		var e: float = (now - _r_t0[i]) / _r_dur[i]
		if e >= 1.0:
			_r_on[i] = 0
			continue
		var gr: float = 0.45 + D.ease_out(e) * 1.0
		var w: float = _r_w[i]
		var c: int = _r_col[i]
		var p: Vector2 = Vector2(_r_x[i], _r_y[i])
		_spr(ci, _atlas.ring_rects[c], p, Vector2(w * gr, w * gr * 0.42), (1.0 - e) * (1.0 - e))
		if e < 0.5:
			_spr(ci, _atlas.glow_rects[c], p, Vector2(w * 1.3, w * 0.55), (1.0 - e * 2.0) * 0.9)
	# 플릭 빛기둥
	for i in PILLARS:
		if _pl_on[i] == 0:
			continue
		var pe: float = (now - _pl_t0[i]) / 0.5
		if pe >= 1.0:
			_pl_on[i] = 0
			continue
		var ph: float = H * (0.18 + 0.42 * D.ease_out(pe))
		var pw: float = lane_w * (0.9 - pe * 0.5)
		var a: float = (1.0 - pe) * 0.95
		var x0: float = x_at(_pl_lane[i] + 0.5, 0.0) - pw * 0.5
		var y0: float = judge_y - ph - pe * H * 0.08
		_pillar(rid, x0, y0, pw, ph, a)
	# 파티클
	var glow: Array[Rect2] = _atlas.glow_rects
	for i in PARTS:
		if _p_on[i] == 0:
			continue
		var k: float = 1.0 - _p_age[i] / _p_life[i]
		var sz: float = _p_size[i] * (0.4 + 0.6 * k)
		ci.draw_texture_rect_region(_tex, Rect2(_p_x[i] - sz * 0.5, _p_y[i] - sz * 0.5, sz, sz), glow[_p_col[i]], Color(1, 1, 1, k))
	# 진행 바 끝 글로우
	_spr(ci, glow[D.COL_WHITE], Vector2(W * progress, 1.5), Vector2(22, 14), 0.8)
	# 판정 글자 글로우
	var pa: float = _popup_alpha()
	if pa > 0.0:
		var jsz: float = H * 0.05
		_spr(ci, _atlas.soft_rects[JCOL[_popup_j]], Vector2(cx, H * 0.52), Vector2(jsz * 6.0, jsz * 1.6), 0.4 * pa)
	# 콤보 마일스톤 가장자리 글로우
	var ee: float = (now - _edge_t0) / 1.2
	if ee < 1.0:
		var ea: float = (1.0 - ee) * (1.0 - ee) * 0.9
		var col: Color = D.COLS[_edge_col]
		D.radial(rid, Vector2(W * 0.5, H * 0.5), Vector2(W / 320.0, H / 180.0), PackedFloat32Array([63.0, 63.0 + 135.4 * 0.7, 198.4]),
			PackedColorArray([D.with_a(col, 0.0), D.with_a(col, 0.25 * ea), D.with_a(col, 0.75 * ea)]), 48)


## 웹 pillarSprite: 가로(col 0 → .55 → 흰 .95 → .55 → 0) × 세로(위 0 → .85 → 아래 1)
func _pillar(rid: RID, x0: float, y0: float, pw: float, ph: float, a: float) -> void:
	var xs: PackedFloat32Array = PackedFloat32Array([x0, x0 + pw * 0.35, x0 + pw * 0.5, x0 + pw * 0.65, x0 + pw])
	var ys: PackedFloat32Array = PackedFloat32Array([y0, y0 + ph * 0.55, y0 + ph])
	var hc: Array[Color] = [D.with_a(D.C_MAGENTA, 0.0), D.with_a(D.C_MAGENTA, 0.55), Color(1, 1, 1, 0.95), D.with_a(D.C_MAGENTA, 0.55), D.with_a(D.C_MAGENTA, 0.0)]
	var va: PackedFloat32Array = PackedFloat32Array([0.0, 0.85, 1.0])
	var cols: PackedColorArray = PackedColorArray()
	for r in 3:
		for c in 5:
			cols.append(D.with_a(hc[c], hc[c].a * va[r] * a))
	D.grid(rid, xs, ys, cols)


func _popup_alpha() -> float:
	if _popup_j < 0 or not _banner_text.is_empty() or countdown > 0.0 or _paused:
		return 0.0
	var age: float = _now - _popup_t0
	if age >= 0.6:
		return 0.0
	return 1.0 if age < 0.42 else 1.0 - (age - 0.42) / 0.18


## HUD: 진행 바, 곡 정보, 점수, AUTO, 판정 글자, READY, 클리어 배너, 일시정지·카운트다운 어둡게
func _paint_hud(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	var u: float = unit
	var t: float = song_time
	# 진행 바(최상단)
	ci.draw_rect(Rect2(0, 0, W, 3), Color8(238, 243, 255, 20))
	var pw_: float = W * progress
	if pw_ > 0.5:
		var pg_stops: PackedFloat32Array = PackedFloat32Array([0.0, 0.5, 1.0])
		var pg_cols: PackedColorArray = PackedColorArray([D.C_CYAN, D.C_VIOLET, D.C_MAGENTA])
		var xs: PackedFloat32Array = PackedFloat32Array([0.0])
		if pw_ > W * 0.5:
			xs.append(W * 0.5)
		xs.append(pw_)
		var cols: PackedColorArray = PackedColorArray()
		for r in 2:
			for x in xs:
				cols.append(D.grad_at(pg_stops, pg_cols, x / W))
		D.grid(rid, xs, PackedFloat32Array([0.0, 3.0]), cols)
	# 좌상단: 곡 정보
	var px: float = 18.0 * u + 4.0
	var py: float = 18.0 * u + 6.0
	var pw: float = clampf(W * 0.27, 190.0, 360.0)
	var ph: float = 68.0 * u + 10.0
	var title_fs: int = int(round(17.0 * u + 3.0))
	var artist_fs: int = int(round(12.0 * u + 2.0))
	if _title_w != pw:
		_title_w = pw
		_title_s = _truncate(D.font(700), title_fs, str(meta.get("title", "")) if meta.get("title") else "제목 없음", pw - 28.0)
		_artist_s = _truncate(D.font(500), artist_fs, str(meta.get("artist", "")) if meta.get("artist") else "", pw - 28.0)
	ci.draw_style_box(_glass, Rect2(px, py, pw, ph))
	var diff_key: String = str(meta.get("difficulty", ""))
	var dinfo: Array = DIFF.get(diff_key, [diff_key.to_upper(), D.COL_CYAN])
	var rh: float = 16.0 * u + 5.0
	var rx: float = px + 14.0
	var ry: float = py - rh * 0.45
	var lv_txt: String = str(dinfo[0])
	if meta.get("level") != null:
		var lv: Variant = meta.get("level")
		lv_txt += "  Lv." + (str(int(lv)) if typeof(lv) == TYPE_FLOAT and float(lv) == floorf(float(lv)) else str(lv))
	var rf: SystemFont = D.font(800)
	var rfs: int = int(round(rh * 0.58))
	var rw: float = _text_width(rf, lv_txt, rfs, 1.5) + rh * 1.3
	var sk: float = -0.32
	var bx: float = rx + rh * 0.3
	ci.draw_colored_polygon(PackedVector2Array([Vector2(bx, ry), Vector2(bx + rw, ry), Vector2(bx + rw + sk * rh, ry + rh), Vector2(bx + sk * rh, ry + rh)]), D.COLS[int(dinfo[1])])
	var hh: float = rh * 0.32
	ci.draw_colored_polygon(PackedVector2Array([Vector2(bx, ry), Vector2(bx + rw, ry), Vector2(bx + rw + sk * hh, ry + hh), Vector2(bx + sk * hh, ry + hh)]), Color(1, 1, 1, 0.35))
	_text(ci, 800, rfs, rx + rh * 0.5, ry + rh * 0.5 + 1.0, lv_txt, D.C_BG0, -1, 1.5)
	_text(ci, 700, title_fs, px + 14.0, py + ph * 0.5, _title_s, D.C_TEXT, -1)
	_text(ci, 500, artist_fs, px + 14.0, py + ph * 0.78, _artist_s, Color8(238, 243, 255, 153), -1)
	# 우상단: 점수
	var sw: float = clampf(W * 0.22, 190.0, 300.0)
	var sx: float = W - px - sw
	ci.draw_style_box(_glass, Rect2(sx, py, sw, ph))
	_text(ci, 700, 10.0 * u + 2.0, sx + 14.0, py + ph * 0.24, "SCORE", D.with_a(D.C_CYAN, 0.85), -1, 3.0)
	_text(ci, 600, 11.0 * u + 2.0, sx + sw - 14.0, py + ph * 0.24, "%.2f%%" % accuracy, Color8(238, 243, 255, 140), 1)
	var digits: String = str(int(round(_disp_score))).lpad(7, "0")
	var dsz: int = int(round(30.0 * u + 6.0))
	var cell: float = float(dsz) * 0.62
	var lead: int = 0
	while lead < 6 and digits[lead] == "0":
		lead += 1
	var df: SystemFont = D.font(800)
	var dbase: float = py + ph * 0.64 + (df.get_ascent(dsz) - df.get_descent(dsz)) * 0.5
	var xd: float = sx + sw - 14.0 - cell * 0.5
	for di in range(6, -1, -1):
		var ch: String = digits[di]
		var cw: float = df.get_char_size(digits.unicode_at(di), dsz).x
		ci.draw_char(df, Vector2(xd - cw * 0.5, dbase), ch, dsz, Color8(238, 243, 255, 56) if di < lead else D.C_TEXT)
		xd -= cell
	# AUTO 표시
	if autoplay:
		var aw: float = 112.0 * u + 10.0
		var ah: float = 24.0 * u + 4.0
		var ax: float = cx - aw * 0.5
		var ay: float = py + 2.0
		var pill: PackedVector2Array = D.stadium_points(Rect2(ax, ay, aw, ah), 10)
		ci.draw_colored_polygon(pill, Color8(138, 125, 255, 56))
		pill.append(pill[0])
		ci.draw_polyline(pill, D.with_a(D.C_VIOLET, 0.6 + 0.4 * sin(_now * 3.0)), 1.2, true)
		_text(ci, 800, 11.0 * u + 2.0, cx, ay + ah * 0.5 + 1.0, "AUTO PLAY", D.C_TEXT, 0, 3.0)
	# 판정 글자
	var pa: float = _popup_alpha()
	if pa > 0.0:
		var age: float = _now - _popup_t0
		var jc: Color = D.COLS[JCOL[_popup_j]]
		var jsz: float = H * 0.05
		var jy: float = H * 0.52
		var js: float = 1.0 + 0.35 * exp(-age * 22.0)
		var txt: String = JTEXT[_popup_j]
		ci.draw_set_transform(Vector2(cx, jy), 0.0, Vector2(js, js))
		_text(ci, 800, jsz, 0.0, 0.0, txt, D.with_a(jc, pa), 0, jsz * 0.12)
		_text(ci, 800, jsz, 0.0, -jsz * 0.06, txt, Color(1, 1, 1, pa * 0.45), 0, jsz * 0.12)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if _popup_timing != 0:
			_text(ci, 800, jsz * 0.34, cx, jy + jsz * 0.78, "EARLY" if _popup_timing < 0 else "LATE",
				Color(Color8(143, 208, 255) if _popup_timing < 0 else Color8(255, 156, 204), pa), 0, jsz * 0.06)
	# 리드인 READY
	if state == "playing" and t < 0.0 and t > -lead_in:
		var ra: float = clampf((t + lead_in) / 0.3, 0.0, 1.0) * clampf(-t / 0.4, 0.0, 1.0)
		_text_prism(ci, 800, H * 0.06, cx, H * 0.45, "READY", ra * 0.95, H * 0.02)
	# 클리어 배너
	if not _banner_text.is_empty():
		var bt: float = _now - _banner_t0
		var bk: float = D.ease_out(bt / 0.35)
		var bh: float = H * 0.13
		var by: float = H * 0.43
		var ba: float = bk * 0.85
		var c0: Color = Color(11.0 / 255, 16.0 / 255, 38.0 / 255, 0.0)
		var c1: Color = Color(20.0 / 255, 20.0 / 255, 70.0 / 255, 0.75 * ba)
		D.grid(rid, PackedFloat32Array([0.0, W * 0.2, W * 0.8, W]), PackedFloat32Array([by - bh * 0.5 * bk, by + bh * 0.5 * bk]),
			PackedColorArray([c0, c1, c1, c0, c0, c1, c1, c0]))
		ci.draw_rect(Rect2(W * 0.1, by - bh * 0.5 * bk, W * 0.8, 1.0), Color8(238, 243, 255, int(89 * bk)))
		ci.draw_rect(Rect2(W * 0.1, by + bh * 0.5 * bk - 1.0, W * 0.8, 1.0), Color8(238, 243, 255, int(89 * bk)))
		var bsz: float = H * 0.07
		var sp: float = bsz * 0.18 * (2.0 - bk)
		if _banner_text == "ALL PERFECT":
			_text_prism(ci, 900, bsz, cx, by + 2.0, _banner_text, bk, sp)
		else:
			_text(ci, 900, bsz, cx, by + 2.0, _banner_text, Color(D.C_CYAN if _banner_text == "FULL COMBO" else D.C_TEXT, bk), 0, sp)
	# 일시정지 / 카운트다운
	if _paused or state == "paused":
		ci.draw_rect(Rect2(0, 0, W, H), Color(5.0 / 255, 7.0 / 255, 20.0 / 255, 0.6))
	elif countdown > 0.0:
		ci.draw_rect(Rect2(0, 0, W, H), Color(5.0 / 255, 7.0 / 255, 20.0 / 255, 0.45 * clampf(countdown / 3.0, 0.0, 1.0)))


## 위 가산: 배너 빛 스윕, 카운트다운 링
func _paint_topadd(ci: CanvasItem) -> void:
	if W <= 0.0:
		return
	var rid: RID = ci.get_canvas_item()
	if not _banner_text.is_empty():
		var bt: float = _now - _banner_t0
		var bk: float = D.ease_out(bt / 0.35)
		var sweep: float = fmod(bt * 0.8, 1.6) / 1.2
		if sweep < 1.0:
			_spr(ci, _atlas.soft_rects[D.COL_WHITE], Vector2(W * (0.15 + 0.7 * sweep), H * 0.43), Vector2(W * 0.12, H * 0.13 * 0.9), 0.5 * bk)
	if not (_paused or state == "paused") and countdown > 0.0:
		var num: int = int(ceil(countdown))
		var fr: float = float(num) - countdown
		var col: Color = D.C_CYAN if num == 3 else (D.C_MAGENTA if num == 2 else D.C_LEMON)
		var nsz: float = H * 0.2
		var rr: float = H * (0.42 - 0.2 * D.ease_out(fr))
		var radii: PackedFloat32Array = PackedFloat32Array()
		var cols: PackedColorArray = PackedColorArray()
		D.ring_profile(col, radii, cols)
		var ra: float = 0.75 * (1.0 - fr)
		for i in radii.size():
			radii[i] *= rr
			cols[i] = D.with_a(cols[i], cols[i].a * ra)
		D.radial(rid, Vector2(cx, H * 0.45), Vector2.ONE, radii, cols, 72)
		var ci_col: int = D.COL_CYAN if num == 3 else (D.COL_MAGENTA if num == 2 else D.COL_LEMON)
		_spr(ci, _atlas.soft_rects[ci_col], Vector2(cx, H * 0.45), Vector2(nsz * 2.4, nsz * 2.4), 0.5 * (1.0 - fr))


## 맨 위: 카운트다운 숫자
func _paint_top(ci: CanvasItem) -> void:
	if W <= 0.0 or _paused or state == "paused" or countdown <= 0.0:
		return
	var num: int = int(ceil(countdown))
	var fr: float = float(num) - countdown
	var nsz: float = H * 0.2
	var ns: float = 1.25 - 0.25 * D.ease_out(fr * 3.0)
	ci.draw_set_transform(Vector2(cx, H * 0.45), 0.0, Vector2(ns, ns))
	var a: float = 1.0 if fr < 0.8 else (1.0 - fr) / 0.2
	_text(ci, 900, nsz, 0.0, nsz * 0.04, str(num), Color(D.C_TEXT, a))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
