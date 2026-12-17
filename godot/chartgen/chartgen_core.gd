class_name PBChartGenCore
extends RefCounted
## PRISMA BEAT — 채보 생성기 코어. 웹 js/chartgen-core.js(v1.0.0)의 충실한 포팅.
##
## 같은 알고리즘·상수·연산 순서·PRNG(mulberry32, 32비트 정수 의미)·안정 정렬·Float32/Float64 저장을 그대로 따라
## 웹 구현과 같은 채보를 낸다(tests/chartgen_golden_test.gd가 비트 단위로 비교).
## - Math.log/exp/pow/sin/cos는 V8과 같은 결과를 내는 js_math.gd를 쓴다(Godot 내장 함수는 libm이 달라 ulp가 틀어짐).
##   단 STFT 안의 log(1 + λ·mag)만은 속도 때문에 내장 log를 쓴다. 결과가 Float32로 저장되므로 ulp 차이가
##   값을 바꾸는 일은 사실상 없다(골든 비교로 확인).
## - JS Float32Array → PackedFloat32Array, Float64Array/일반 수 → PackedFloat64Array/float.
## - STFT는 WorkerThreadPool로 블록(512프레임) 단위 병렬 처리. 각 프레임의 계산은 순차 구현과 똑같다.
##
## 순수 정적 함수만 있다. 노드·autoload를 쓰지 않으므로 어느 스레드에서 불러도 된다.

const JsMath := preload("res://chartgen/js_math.gd")

const SAMPLE_RATE: int = 22050       # 분석 샘플레이트 (JS SR)
const SR: float = 22050.0
const FFT_N: int = 1024
const HOP: int = 256
const LAMBDA: float = 500.0
const ONSET_LAT: float = 0.0
const LEAD_IN: float = 1.5
const VERSION: String = "1.0.0"
const DIFFS: Array[String] = ["easy", "normal", "hard", "expert"]
const DIFF_LABEL: Dictionary = {"easy": "EASY", "normal": "NORMAL", "hard": "HARD", "expert": "EXPERT"}
const STFT_BLOCK: int = 512          # 진행률 보고 단위(JS: n & 511)이자 병렬 처리 단위

const _UINT32: int = 0xFFFFFFFF


# ====================================================================== 설정
class Cfg:
	extends RefCounted
	var div: int
	var dens_lo: float
	var dens_hi: float
	var jack: float
	var min_gap: float
	var cap2s: int
	var chord_frac: float
	var chord_max: float
	var chord_gap: float
	var hold_frac: float
	var flick_frac: float
	var hand_run: int                # 0 = 없음(easy)
	var level_lo: int
	var level_hi: int
	var lm_lo: float
	var lm_hi: float
	var metric: PackedFloat64Array


static func _mk_cfg(div: int, dens: Array, jack: float, min_gap: float, cap2s: int, chord_frac: float, chord_max: float,
		chord_gap: float, hold_frac: float, flick_frac: float, hand_run: int, level: Array, level_m: Array, metric: Array) -> Cfg:
	var c: Cfg = Cfg.new()
	c.div = div
	c.dens_lo = dens[0]
	c.dens_hi = dens[1]
	c.jack = jack
	c.min_gap = min_gap
	c.cap2s = cap2s
	c.chord_frac = chord_frac
	c.chord_max = chord_max
	c.chord_gap = chord_gap
	c.hold_frac = hold_frac
	c.flick_frac = flick_frac
	c.hand_run = hand_run
	c.level_lo = level[0]
	c.level_hi = level[1]
	c.lm_lo = level_m[0]
	c.lm_hi = level_m[1]
	c.metric = PackedFloat64Array(metric)
	return c


static func _make_cfg_table() -> Dictionary:
	# metric: weights for [beat, 8th, (16th), raw]
	return {
		"easy": _mk_cfg(2, [1.3, 1.8], 0.45, 0.30, 5, 0.0, 0.0, 99.0, 0.10, 0.015, 0, [5, 9], [1.1, 2.7], [1.0, 0.62, 0.36]),
		"normal": _mk_cfg(2, [2.2, 3.0], 0.30, 0.17, 8, 0.05, 0.16, 0.27, 0.11, 0.07, 4, [10, 15], [2.0, 4.3], [1.0, 0.8, 0.5]),
		"hard": _mk_cfg(4, [3.5, 4.5], 0.20, 0.11, 13, 0.08, 0.24, 0.16, 0.11, 0.07, 3, [16, 22], [3.3, 6.6], [1.0, 0.82, 0.62, 0.55]),
		"expert": _mk_cfg(4, [5.0, 6.5], 0.16, 0.075, 18, 0.12, 0.34, 0.11, 0.11, 0.07, 3, [23, 30], [4.8, 9.6], [1.0, 0.86, 0.68, 0.58]),
	}


static var _CFG: Dictionary = _make_cfg_table()


## JS CONFIG와 같은 모양의 사본(테스트·디버그용).
static func config() -> Dictionary:
	var out: Dictionary = {}
	for d: String in DIFFS:
		var c: Cfg = _CFG[d]
		var e: Dictionary = {
			"div": c.div, "density": [c.dens_lo, c.dens_hi], "jack": c.jack, "minGap": c.min_gap, "cap2s": c.cap2s,
			"chordFrac": c.chord_frac, "chordMax": c.chord_max, "chordGap": c.chord_gap, "holdFrac": c.hold_frac,
			"flickFrac": c.flick_frac, "level": [c.level_lo, c.level_hi], "levelM": [c.lm_lo, c.lm_hi],
			"metric": Array(c.metric),
		}
		if c.hand_run > 0:
			e["handRun"] = c.hand_run
		out[d] = e
	return out


# ====================================================================== 작은 도구
static func _clampf(x: float, a: float, b: float) -> float:
	return a if x < a else (b if x > b else x)


static func _clampi(x: int, a: int, b: int) -> int:
	return a if x < a else (b if x > b else x)


static func _hand(l: int) -> int:
	return 0 if l < 3 else 1


static func js_round(x: float) -> float:
	var r: float = floorf(x)
	if x - r >= 0.5:
		r += 1.0
	return r


static func _round4(x: float) -> float:
	return js_round(x * 10000.0) / 10000.0


## Math.imul(x, y) >>> 0, x·y는 0..2^32-1
static func _imul(x: int, y: int) -> int:
	return ((x * (y & 0xFFFF)) + (((x * (y >> 16)) & 0xFFFF) << 16)) & _UINT32


class Rng:
	extends RefCounted
	var a: int

	func _init(seed_val: int) -> void:
		a = seed_val & 0xFFFFFFFF

	## mulberry32 (JS와 같은 수열)
	func next() -> float:
		a = (a + 0x6D2B79F5) & 0xFFFFFFFF
		var t: int = PBChartGenCore._imul(a ^ (a >> 15), 1 | a)
		t = ((t + PBChartGenCore._imul(t ^ (t >> 7), 61 | t)) & 0xFFFFFFFF) ^ t
		return float((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0


static func _hash_ints(arr: Array[int]) -> int:
	var h: int = 2166136261
	for v: int in arr:
		h = (h ^ (v & _UINT32)) & _UINT32
		h = _imul(h, 16777619)
	return h


static func _percentile_of(list: PackedFloat64Array, p: float) -> float:
	if list.is_empty():
		return 0.0
	var a: PackedFloat64Array = list.duplicate()
	a.sort()
	var n: int = a.size()
	return a[_clampi(int(floorf(p * float(n - 1))), 0, n - 1)]


static func _f32_to_f64(a: PackedFloat32Array) -> PackedFloat64Array:
	var out: PackedFloat64Array = PackedFloat64Array()
	out.resize(a.size())
	for i in a.size():
		out[i] = a[i]
	return out


static func _interp32(arr: PackedFloat32Array, x: float) -> float:
	if x <= 0.0:
		return arr[0]
	var i: int = int(floorf(x))
	var last: int = arr.size() - 1
	if i >= last:
		return arr[last]
	var f: float = x - float(i)
	return arr[i] * (1.0 - f) + arr[i + 1] * f


static func _interp64(arr: PackedFloat64Array, x: float) -> float:
	if x <= 0.0:
		return arr[0]
	var i: int = int(floorf(x))
	var last: int = arr.size() - 1
	if i >= last:
		return arr[last]
	var f: float = x - float(i)
	return arr[i] * (1.0 - f) + arr[i + 1] * f


static func _lower_bound(arr: PackedFloat64Array, x: float) -> int:
	var lo: int = 0
	var hi: int = arr.size()
	while lo < hi:
		var mid: int = (lo + hi) >> 1
		if arr[mid] < x:
			lo = mid + 1
		else:
			hi = mid
	return lo


## JS Array.prototype.sort(comparator)와 같은 결과를 내는 안정 정렬(병합 정렬).
## cmp(a, b) -> float: 음수면 a가 앞, 양수면 b가 앞, 0이면 원래 순서 유지.
static func _stable_sort(arr: Array, cmp: Callable) -> Array:
	var n: int = arr.size()
	if n < 2:
		return arr.duplicate()
	var src: Array = arr.duplicate()
	var dst: Array = []
	dst.resize(n)
	var width: int = 1
	while width < n:
		var lo: int = 0
		while lo < n:
			var mid: int = mini(lo + width, n)
			var hi: int = mini(lo + 2 * width, n)
			var i: int = lo
			var j: int = mid
			var k: int = lo
			while i < mid and j < hi:
				if float(cmp.call(src[j], src[i])) < 0.0:   # 오른쪽이 엄격히 앞설 때만
					dst[k] = src[j]
					j += 1
				else:
					dst[k] = src[i]
					i += 1
				k += 1
			while i < mid:
				dst[k] = src[i]
				i += 1
				k += 1
			while j < hi:
				dst[k] = src[j]
				j += 1
				k += 1
			lo += 2 * width
		var tmp: Array = src
		src = dst
		dst = tmp
		width *= 2
	return src


# ====================================================================== FFT 표
static func _fft_tables(n: int) -> Array:
	var levels: int = 0
	while (1 << levels) < n:
		levels += 1
	var rev: PackedInt32Array = PackedInt32Array()
	rev.resize(n)
	for i in n:
		var r: int = 0
		var x: int = i
		for b in levels:
			r = (r << 1) | (x & 1)
			x >>= 1
		rev[i] = r
	var cs: PackedFloat64Array = PackedFloat64Array()
	var sn: PackedFloat64Array = PackedFloat64Array()
	cs.resize(n >> 1)
	sn.resize(n >> 1)
	for i in (n >> 1):
		cs[i] = JsMath.js_cos(2.0 * PI * i / n)
		sn[i] = JsMath.js_sin(2.0 * PI * i / n)
	return [rev, cs, sn]


## JS makeFFT(n)(re, im)와 같은 제자리 순방향 FFT(테스트용 공개 함수).
static func fft_inplace(re: PackedFloat64Array, im: PackedFloat64Array) -> Array:
	var n: int = re.size()
	var tb: Array = _fft_tables(n)
	var rev: PackedInt32Array = tb[0]
	var cs: PackedFloat64Array = tb[1]
	var sn: PackedFloat64Array = tb[2]
	for i in n:
		var j: int = rev[i]
		if j > i:
			var t: float = re[i]
			re[i] = re[j]
			re[j] = t
			t = im[i]
			im[i] = im[j]
			im[j] = t
	var size: int = 2
	while size <= n:
		var hs: int = size >> 1
		@warning_ignore("integer_division")
		var step: int = n / size
		var s: int = 0
		while s < n:
			var t2: int = 0
			for j in range(s, s + hs):
				var l: int = j + hs
				var c: float = cs[t2]
				var si: float = sn[t2]
				var tre: float = re[l] * c + im[l] * si
				var tim: float = im[l] * c - re[l] * si
				re[l] = re[j] - tre
				im[l] = im[j] - tim
				re[j] += tre
				im[j] += tim
				t2 += step
			s += size
		size <<= 1
	return [re, im]


# ====================================================================== 리샘플
static func _biquad_lp(x: PackedFloat32Array, fc: float, sr: float) -> PackedFloat32Array:
	var w0: float = 2.0 * PI * fc / sr
	var cw: float = JsMath.js_cos(w0)
	var sw: float = JsMath.js_sin(w0)
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(x.size())
	var qs: PackedFloat64Array = PackedFloat64Array([0.5411961, 1.3065630])
	var src: PackedFloat32Array = x
	for q in 2:
		var alpha: float = sw / (2.0 * qs[q])
		var a0: float = 1.0 + alpha
		var b0: float = (1.0 - cw) / 2.0 / a0
		var b1: float = (1.0 - cw) / a0
		var b2: float = b0
		var a1: float = -2.0 * cw / a0
		var a2: float = (1.0 - alpha) / a0
		var x1: float = 0.0
		var x2: float = 0.0
		var y1: float = 0.0
		var y2: float = 0.0
		var n: int = src.size()
		for i in n:
			var xi: float = src[i]
			var y: float = b0 * xi + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
			x2 = x1
			x1 = xi
			y2 = y1
			y1 = y
			out[i] = y
		src = out.duplicate()
	return out


## JS resample(x, srIn, srOut): 내려갈 때는 4차 버터워스 저역통과 후 선형 보간. 결과는 Float32.
static func resample(x: PackedFloat32Array, sr_in: float, sr_out: float = SR) -> PackedFloat32Array:
	if absf(sr_in - sr_out) < 0.5:
		return x
	var src: PackedFloat32Array = x
	if sr_out < sr_in:
		src = _biquad_lp(x, sr_out * 0.45, sr_in)
	var ratio: float = sr_in / sr_out
	var n_out: int = maxi(1, int(floorf(float(x.size()) / ratio)))
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n_out)
	var ns: int = src.size()
	for i in n_out:
		var p: float = i * ratio
		var k: int = int(floorf(p))
		var f: float = p - float(k)
		var a: float = src[k]
		var b: float = src[k + 1] if k + 1 < ns else a
		out[i] = a + (b - a) * f
	return out


# ====================================================================== 진행률·취소
class Ctx:
	extends RefCounted
	var on_progress: Callable
	var should_cancel: Callable
	var cancelled: bool = false

	func emit(p: float, label: String) -> bool:
		if cancelled:
			return false
		if on_progress.is_valid():
			on_progress.call(p, label)
		if should_cancel.is_valid() and bool(should_cancel.call()):
			cancelled = true
			return false
		return true


# ====================================================================== STFT 특징
class Feat:
	extends RefCounted
	var n: int
	var fps: float
	var sr: float
	var nb: int
	var band_e: PackedFloat32Array
	var band_hz: PackedFloat32Array
	var nfb: int
	var flux_b: PackedFloat32Array
	var level: PackedFloat32Array
	var cent: PackedFloat32Array


class StftOut:
	extends RefCounted
	var level: PackedFloat32Array
	var cent: PackedFloat32Array
	var band_e: PackedFloat32Array
	var flux_b: PackedFloat32Array


## 블록 하나(프레임 n0..n1-1)를 처리하는 작업. run()은 WorkerThreadPool 스레드에서 돈다.
## 주의(4.7에서 측정): 병렬 스레드에서 GDScript 함수 호출·객체 멤버/Dictionary 접근·정수 나눗셈(/ %)은
## 전역 경합으로 몇 배 느려진다. 그래서 반복문 안은 지역 변수와 Packed 배열만 쓰고 전부 한 함수에 펼쳐 둔다.
class StftJob:
	extends RefCounted
	var x: PackedFloat32Array
	var n_frames: int
	var block: int
	var win: PackedFloat64Array
	var rev: PackedInt32Array
	var cs: PackedFloat64Array
	var sn: PackedFloat64Array
	var mag_scale: float
	var bin_hz: float
	var b_lo0: int
	var b_hi1: int
	var fb_of: PackedInt32Array
	var fb_count: PackedInt32Array
	var nfb: int
	var edges: PackedInt32Array
	var nb: int
	var outs: Array = []
	var mutex: Mutex = Mutex.new()
	var done: int = 0
	var cancel: bool = false

	func run(bi: int) -> void:
		var o: StftOut = outs[bi]
		if cancel:
			_finish()
			return
		var xx: PackedFloat32Array = x
		var length: int = xx.size()
		var nF: int = n_frames
		var w: PackedFloat64Array = win
		var rv: PackedInt32Array = rev
		var cst: PackedFloat64Array = cs
		var snt: PackedFloat64Array = sn
		var mscale: float = mag_scale
		var bhz: float = bin_hz
		var bLo0: int = b_lo0
		var bHi1: int = b_hi1
		var fbo: PackedInt32Array = fb_of
		var fbc: PackedInt32Array = fb_count
		var NFB: int = nfb
		var edg: PackedInt32Array = edges
		var NB: int = nb
		const N: int = 1024
		const HALF: int = 512
		var LN10: float = JsMath.LN10   # Math.LN10 (긴 리터럴은 Godot 파서가 틀리게 읽을 수 있어 비트로 만든 값)
		var LN2: float = JsMath.LN2
		const H: int = 513
		var n0: int = bi * block
		var n1: int = mini(nF, n0 + block)
		var cnt: int = n1 - n0
		var level: PackedFloat32Array = PackedFloat32Array()
		level.resize(cnt)
		var cent: PackedFloat32Array = PackedFloat32Array()
		cent.resize(cnt)
		var band_e: PackedFloat32Array = PackedFloat32Array()
		band_e.resize(cnt * NB)
		var flux_b: PackedFloat32Array = PackedFloat32Array()
		flux_b.resize(cnt * NFB)
		flux_b.fill(0.0)
		var re: PackedFloat64Array = PackedFloat64Array()
		re.resize(N)
		var im: PackedFloat64Array = PackedFloat64Array()
		im.resize(N)
		var mag: PackedFloat64Array = PackedFloat64Array()
		mag.resize(H)
		var fsum: PackedFloat64Array = PackedFloat64Array()
		fsum.resize(NFB)
		# Lc, Lm1, Lm2를 한 배열의 세 구간으로 두고 오프셋만 돌린다(복사 없음). 처음엔 0.
		var L: PackedFloat32Array = PackedFloat32Array()
		L.resize(3 * H)
		L.fill(0.0)
		var oc: int = 0
		var o1: int = H
		var o2: int = 2 * H
		# 블록 앞의 두 프레임(같은 FFT 짝)으로 Lm1/Lm2를 채운다. 짝짓기는 원래와 같다(n0는 짝수).
		var n: int = n0 - 2 if n0 >= 2 else n0
		while n < n1:
			# fill(re, n)
			var start: int = n * 256 - HALF
			var i: int = 0
			if start >= 0 and start + N <= length:
				while i < N:
					re[i] = xx[start + i] * w[i]
					i += 1
			else:
				while i < N:
					var idx: int = start + i
					re[i] = xx[idx] * w[i] if (idx >= 0 and idx < length) else 0.0
					i += 1
			# fill(im, n + 1) 또는 0
			if n + 1 < nF:
				start = (n + 1) * 256 - HALF
				i = 0
				if start >= 0 and start + N <= length:
					while i < N:
						im[i] = xx[start + i] * w[i]
						i += 1
				else:
					while i < N:
						var idx2: int = start + i
						im[i] = xx[idx2] * w[i] if (idx2 >= 0 and idx2 < length) else 0.0
						i += 1
			else:
				im.fill(0.0)
			# fft(re, im)
			i = 0
			while i < N:
				var jr: int = rv[i]
				if jr > i:
					var tt: float = re[i]
					re[i] = re[jr]
					re[jr] = tt
					tt = im[i]
					im[i] = im[jr]
					im[jr] = tt
				i += 1
			var size: int = 2
			var step: int = 512
			while size <= N:
				var hs: int = size >> 1
				var s: int = 0
				while s < N:
					var j: int = s
					var tw: int = 0
					var jend: int = s + hs
					while j < jend:
						var l: int = j + hs
						var c: float = cst[tw]
						var si: float = snt[tw]
						var rl: float = re[l]
						var il: float = im[l]
						var tre: float = rl * c + il * si
						var tim: float = il * c - rl * si
						var rj: float = re[j]
						var ij: float = im[j]
						re[l] = rj - tre
						im[l] = ij - tim
						re[j] = rj + tre
						im[j] = ij + tim
						j += 1
						tw += step
					s += size
				size <<= 1
				step >>= 1
			for pss in 2:
				var fn: int = n + pss
				if fn >= nF:
					break
				var k: int = 0
				while k <= HALF:
					var nk: int = (N - k) & (N - 1)
					var ar: float
					var ai: float
					if pss == 0:
						ar = re[k] + re[nk]
						ai = im[k] - im[nk]
					else:
						ar = im[k] + im[nk]
						ai = re[nk] - re[k]
					mag[k] = 0.5 * sqrt(ar * ar + ai * ai) * mscale
					k += 1
				if fn >= n0:
					# processFrame(fn)
					var fi: int = fn - n0
					var e: float = 0.0
					var cwv: float = 0.0
					var csv: float = 0.0
					k = 1
					while k <= bHi1:
						var m: float = mag[k]
						e += m * m
						if k >= bLo0:
							cwv += k * m
							csv += m
						k += 1
					level[fi] = 10.0 * JsMath.js_log(e + 1e-12) / LN10
					cent[fi] = JsMath.js_log(cwv / csv * bhz) / LN2 if csv > 1e-9 else 0.0
					k = 0
					while k < H:
						L[oc + k] = log(1.0 + 500.0 * mag[k])
						k += 1
					if fn >= 2:
						var q: int = 0
						while q < NFB:
							fsum[q] = 0.0
							q += 1
						k = bLo0
						while k < bHi1:
							var ref: float = L[o2 + k]
							var rm: float = L[o2 + k - 1]
							if rm > ref:
								ref = rm
							var rp: float = L[o2 + k + 1]
							if rp > ref:
								ref = rp
							var d: float = L[oc + k] - ref
							if d > 0.0:
								var fq: int = fbo[k]
								fsum[fq] += d
							k += 1
						var fbase: int = fi * NFB
						q = 0
						while q < NFB:
							flux_b[fbase + q] = fsum[q] / fbc[q]
							q += 1
					var base: int = fi * NB
					var bb: int = 0
					while bb < NB:
						var sacc: float = 0.0
						k = edg[bb]
						var kend: int = edg[bb + 1]
						while k < kend:
							sacc += mag[k] * mag[k]
							k += 1
						band_e[base + bb] = sacc
						bb += 1
				else:
					k = 0
					while k < H:
						L[oc + k] = log(1.0 + 500.0 * mag[k])
						k += 1
				# rotate: Lm2 <- Lm1, Lm1 <- Lc, Lc <- old Lm2
				var tmpo: int = o2
				o2 = o1
				o1 = oc
				oc = tmpo
			n += 2
		o.level = level
		o.cent = cent
		o.band_e = band_e
		o.flux_b = flux_b
		_finish()

	func _finish() -> void:
		mutex.lock()
		done += 1
		mutex.unlock()

	func done_count() -> int:
		mutex.lock()
		var d: int = done
		mutex.unlock()
		return d


static func _stft_features(x: PackedFloat32Array, sr: float, prog0: float, prog1: float, ctx: Ctx) -> Feat:
	var N: int = FFT_N
	var HALF: int = N >> 1
	var length: int = x.size()
	var fps: float = sr / HOP
	var nF: int = int(floorf(float(length) / HOP)) + 1
	var tb: Array = _fft_tables(N)
	var win: PackedFloat64Array = PackedFloat64Array()
	win.resize(N)
	for i in N:
		win[i] = 0.5 - 0.5 * JsMath.js_cos(2.0 * PI * i / N)
	var mag_scale: float = 2.0 / (N * 0.5)
	var bin_hz: float = sr / N

	# onset sub-bands: low | 3x mid | 2x high
	var FB_HZ: Array[float] = [40.0, 200.0, 500.0, 1200.0, 2500.0, 5000.0, 10000.0]
	var NFB: int = FB_HZ.size() - 1
	var fb_edge: PackedInt32Array = PackedInt32Array()
	for q0 in FB_HZ.size():
		fb_edge.append(mini(HALF, maxi(1, int(js_round(FB_HZ[q0] / bin_hz)))))
	var b_lo0: int = fb_edge[0]
	var b_hi1: int = fb_edge[NFB]
	var fb_of: PackedInt32Array = PackedInt32Array()
	fb_of.resize(HALF + 1)
	fb_of.fill(-1)
	for q0 in NFB:
		for kk in range(fb_edge[q0], fb_edge[q0 + 1]):
			fb_of[kk] = q0
	var fb_count: PackedInt32Array = PackedInt32Array()
	for q0 in NFB:
		fb_count.append(fb_edge[q0 + 1] - fb_edge[q0])

	# log-spaced bands 50 Hz .. 10 kHz (deduplicated to >= 1 bin each)
	var edges: PackedInt32Array = PackedInt32Array()
	var NBT: int = 36
	for b in NBT + 1:
		var f: float = 50.0 * JsMath.js_pow(10000.0 / 50.0, float(b) / NBT)
		var bin: int = int(js_round(f / bin_hz))
		if edges.is_empty() or bin > edges[edges.size() - 1]:
			edges.append(bin)
	var NB: int = edges.size() - 1
	var band_hz: PackedFloat32Array = PackedFloat32Array()
	band_hz.resize(NB)
	for b in NB:
		band_hz[b] = sqrt(float(maxi(1, edges[b]) * edges[b + 1])) * bin_hz

	var job: StftJob = StftJob.new()
	job.x = x
	job.n_frames = nF
	job.block = STFT_BLOCK
	job.win = win
	job.rev = tb[0]
	job.cs = tb[1]
	job.sn = tb[2]
	job.mag_scale = mag_scale
	job.bin_hz = bin_hz
	job.b_lo0 = b_lo0
	job.b_hi1 = b_hi1
	job.fb_of = fb_of
	job.fb_count = fb_count
	job.nfb = NFB
	job.edges = edges
	job.nb = NB
	@warning_ignore("integer_division")
	var n_blocks: int = (nF + STFT_BLOCK - 1) / STFT_BLOCK
	for bi in n_blocks:
		job.outs.append(StftOut.new())

	# JS는 n이 512의 배수일 때마다 진행률을 낸다(블록 수와 같음). 값과 순서를 그대로 낸다.
	var emitted: int = 0
	if n_blocks <= 1 or OS.get_processor_count() <= 1:
		for bi in n_blocks:
			job.run(bi)
			if not ctx.emit(prog0 + (prog1 - prog0) * (float(bi * STFT_BLOCK) / nF), "스펙트럼 분석 중"):
				return null
		emitted = n_blocks
	else:
		var gid: int = WorkerThreadPool.add_group_task(job.run, n_blocks, -1, true, "PBChartGen STFT")
		while true:
			var d: int = job.done_count()
			while emitted < d and not ctx.cancelled:
				if not ctx.emit(prog0 + (prog1 - prog0) * (float(emitted * STFT_BLOCK) / nF), "스펙트럼 분석 중"):
					job.cancel = true
				emitted += 1
			if d >= n_blocks:
				break
			OS.delay_msec(4)
		WorkerThreadPool.wait_for_group_task_completion(gid)
		if ctx.cancelled:
			return null

	var F: Feat = Feat.new()
	F.n = nF
	F.fps = fps
	F.sr = sr
	F.nb = NB
	F.band_hz = band_hz
	F.nfb = NFB
	for bi in n_blocks:
		var o: StftOut = job.outs[bi]
		F.level.append_array(o.level)
		F.cent.append_array(o.cent)
		F.band_e.append_array(o.band_e)
		F.flux_b.append_array(o.flux_b)
	return F


# ====================================================================== 온셋 검출
class Onset:
	extends RefCounted
	var idx: int
	var t: float
	var o: float
	var strength: float
	var loud: float
	var low_f: float
	var mid_f: float
	var high_f: float
	var cent: float
	var nb0: int = 0
	var nb1: int = 0
	var nb_count: int = 0
	var pitch_val: float = 0.0
	var sus8: float = 0.0
	var sus12: float = 0.0
	var pitch: float = 0.0
	var bands: PackedInt32Array

	func to_dict() -> Dictionary:
		return {
			"idx": idx, "t": t, "o": o, "strength": strength, "loud": loud, "lowF": low_f, "midF": mid_f,
			"highF": high_f, "cent": cent, "nb0": nb0, "nb1": nb1, "nbCount": nb_count, "pitchVal": pitch_val,
			"sus8": sus8, "sus12": sus12, "pitch": pitch,
		}


class OnsetRes:
	extends RefCounted
	var onsets: Array = []           # Array[Onset]
	var odf: PackedFloat32Array
	var active: PackedByteArray
	var ref_db: float
	var first_active: float
	var last_active: float
	var low_flux: PackedFloat32Array


static func _detect_onsets(F: Feat) -> OnsetRes:
	var n: int = F.n
	var fps: float = F.fps
	var level: PackedFloat32Array = F.level
	var ref_db: float = _percentile_of(_f32_to_f64(level), 0.95)
	var sil_db: float = maxf(ref_db - 50.0, -100.0)
	var active: PackedByteArray = PackedByteArray()
	active.resize(n)
	active.fill(0)
	var first_active: int = -1
	var last_active: int = -1
	for i in n:
		if level[i] > sil_db:
			active[i] = 1
			if first_active < 0:
				first_active = i
			last_active = i
	# per-band normalisation (robust high percentile of active frames, clamped
	# so that near-empty bands do not amplify noise)
	var NFB: int = F.nfb
	var fb: PackedFloat32Array = F.flux_b
	var sc: PackedFloat64Array = PackedFloat64Array()
	sc.resize(NFB)
	var sc_max: float = 1e-9
	for b in NFB:
		var bv: PackedFloat64Array = PackedFloat64Array()
		for i in n:
			if active[i] != 0:
				bv.append(fb[i * NFB + b])
		sc[b] = _percentile_of(bv, 0.97)
		if sc[b] > sc_max:
			sc_max = sc[b]
	for b in NFB:
		sc[b] = maxf(sc[b], 0.2 * sc_max)
	# normalised band fluxes -> low / mid / high features + combined ODF
	var nL: PackedFloat32Array = PackedFloat32Array()
	var nM: PackedFloat32Array = PackedFloat32Array()
	var nH: PackedFloat32Array = PackedFloat32Array()
	var o: PackedFloat32Array = PackedFloat32Array()
	nL.resize(n)
	nM.resize(n)
	nH.resize(n)
	o.resize(n)
	nL.fill(0.0)
	nM.fill(0.0)
	nH.fill(0.0)
	o.fill(0.0)
	for i in n:
		if not (active[i] != 0 or (i > 0 and active[i - 1] != 0) or (i + 1 < n and active[i + 1] != 0)):
			continue
		var mx: float = 0.0
		var sm: float = 0.0
		for b in NFB:
			var v0: float = fb[i * NFB + b] / sc[b]
			sm += v0
			if v0 > mx:
				mx = v0
			if b == 0:
				nL[i] = v0
			elif b <= 3:
				if v0 > nM[i]:
					nM[i] = v0
			elif v0 > nH[i]:
				nH[i] = v0
		o[i] = 0.5 * mx + 0.5 * sm / NFB
	# normalise by a high percentile of active frames
	var vals: PackedFloat64Array = PackedFloat64Array()
	for i in n:
		if active[i] != 0:
			vals.append(o[i])
	var norm: float = _percentile_of(vals, 0.98)
	if not (norm != 0.0) or is_nan(norm):
		norm = 1e-9
	for i in n:
		o[i] = o[i] / norm

	# prefix sum for local mean
	var ps: PackedFloat64Array = PackedFloat64Array()
	ps.resize(n + 1)
	ps[0] = 0.0
	for i in n:
		ps[i + 1] = ps[i] + o[i]
	var PRE: int = int(js_round(0.14 * fps))
	var POST: int = int(js_round(0.07 * fps))
	var W: int = 3
	var DELTA: float = 0.07
	var FLOOR: float = 0.07
	var cent_a: PackedFloat32Array = F.cent
	var onsets: Array = []
	for i in range(2, n - 1):
		if active[i] == 0 and not (i + 1 < n and active[i + 1] != 0):
			continue
		var v: float = o[i]
		if v < FLOOR:
			continue
		var is_max: bool = true
		for j in range(maxi(0, i - W), mini(n - 1, i + W) + 1):
			if o[j] > v or (o[j] == v and j < i):
				is_max = false
				break
		if not is_max:
			continue
		var a0: int = maxi(0, i - PRE)
		var a1: int = mini(n, i + POST + 1)
		var mean: float = (ps[a1] - ps[a0]) / (a1 - a0)
		if v < mean + DELTA:
			continue
		# sub-frame refinement (parabolic)
		var ym: float = o[i - 1]
		var yp: float = o[i + 1]
		var den: float = ym - 2.0 * v + yp
		var dx: float = _clampf(0.5 * (ym - yp) / den, -0.5, 0.5) if den < 0.0 else 0.0
		var lv: float = -200.0
		for j in range(i, mini(n - 1, i + 3) + 1):
			if level[j] > lv:
				lv = level[j]
		var loud_w: float = _clampf(JsMath.js_pow(10.0, (lv - ref_db) / 40.0), 0.05, 1.3)
		var lf: float = 0.0
		var mf: float = 0.0
		var hf: float = 0.0
		for j in range(maxi(0, i - 1), mini(n - 1, i + 1) + 1):
			if nL[j] > lf:
				lf = nL[j]
			if nM[j] > mf:
				mf = nM[j]
			if nH[j] > hf:
				hf = nH[j]
		var cen: float = 0.0
		var cc: int = 0
		for j in range(i, mini(n - 1, i + 3) + 1):
			cen += cent_a[j]
			cc += 1
		var on: Onset = Onset.new()
		on.idx = i
		on.t = (i + dx) / fps + ONSET_LAT
		on.o = v
		on.strength = maxf(0.01, v - 0.5 * mean) * loud_w
		on.loud = lv - ref_db
		on.low_f = lf
		on.mid_f = mf
		on.high_f = hf
		on.cent = cen / cc
		onsets.append(on)
	# enforce minimum distance (keep stronger)
	var min_d: float = 0.045
	var out: Array = []
	for i in onsets.size():
		var on2: Onset = onsets[i]
		if not out.is_empty() and on2.t - (out[out.size() - 1] as Onset).t < min_d:
			if on2.strength > (out[out.size() - 1] as Onset).strength:
				out[out.size() - 1] = on2
		else:
			out.append(on2)
	var res: OnsetRes = OnsetRes.new()
	res.onsets = out
	res.odf = o
	res.active = active
	res.ref_db = ref_db
	res.first_active = 0.0 if first_active < 0 else first_active / fps
	res.last_active = 0.0 if last_active < 0 else last_active / fps
	res.low_flux = nL
	return res


# ====================================================================== 지속음·음높이 특징
static func _analyze_sustain(F: Feat, onsets: Array) -> void:
	var NB: int = F.nb
	var E: PackedFloat32Array = F.band_e
	var fps: float = F.fps
	var n: int = F.n
	var band_hz: PackedFloat32Array = F.band_hz
	var lo_b: int = 0
	var hi_b: int = NB - 1
	while lo_b < NB - 1 and band_hz[lo_b] < 60.0:
		lo_b += 1
	while hi_b > 0 and band_hz[hi_b] > 5000.0:
		hi_b -= 1
	var post: PackedFloat64Array = PackedFloat64Array()
	post.resize(NB)
	var no: int = onsets.size()
	for oi in no:
		var on: Onset = onsets[oi]
		var i0: int = on.idx
		var pre: int = maxi(0, i0 - 3)
		var max_post: float = 0.0
		var iend: int = mini(n - 1, i0 + 3)
		for b in NB:
			var m: float = 0.0
			for i in range(i0, iend + 1):
				if E[i * NB + b] > m:
					m = E[i * NB + b]
			post[b] = m
			if m > max_post:
				max_post = m
		var nb0: int = 0
		var nb1: int = 0
		var cnt: int = 0
		var wsum: float = 0.0
		var wb: float = 0.0
		var bands: PackedInt32Array = PackedInt32Array()
		for b in range(lo_b, hi_b + 1):
			if post[b] > 4.0 * (E[pre * NB + b] + 1e-10) and post[b] > max_post * 3e-4:
				bands.append(b)
				if b < 30:
					nb0 |= (1 << b)
				else:
					nb1 |= (1 << (b - 30))
				cnt += 1
				wsum += post[b]
				wb += post[b] * b
		on.nb0 = nb0
		on.nb1 = nb1
		on.nb_count = cnt
		on.bands = bands
		on.pitch_val = wb / wsum if cnt > 0 else -1.0
	# per-band list of re-attack frames (onsets that bring new energy into the band)
	var reattack: Array = []
	for b in NB:
		reattack.append([])
	for oi in no:
		var on: Onset = onsets[oi]
		for b in on.bands:
			(reattack[b] as Array).append(oi)
	var ptr: PackedInt32Array = PackedInt32Array()
	ptr.resize(NB)
	ptr.fill(0)
	var max_len: int = int(js_round(4.3 * fps))
	var post_a: int = int(js_round(0.08 * fps))
	# sustain tracking: each significant new band is followed until it decays
	# (-8 / -12 dB from its own peak) or is re-attacked by a later onset.
	for oi in no:
		var on: Onset = onsets[oi]
		on.sus8 = 0.0
		on.sus12 = 0.0
		if on.nb_count == 0:
			continue
		var bl: PackedInt32Array = on.bands
		var band_pk: float = 0.0
		var pk_end: int = mini(n - 1, on.idx + 4)
		for j in bl.size():
			var mm: float = 0.0
			for i in range(on.idx, pk_end + 1):
				if E[i * NB + bl[j]] > mm:
					mm = E[i * NB + bl[j]]
			if mm > band_pk:
				band_pk = mm
		var best8: float = 0.0
		var best12: float = 0.0
		for j in bl.size():
			var b: int = bl[j]
			var pk0: float = 0.0
			for i in range(on.idx, pk_end + 1):
				if E[i * NB + b] > pk0:
					pk0 = E[i * NB + b]
			if pk0 < 0.02 * band_pk:
				continue
			# reference level after the attack transient (~70-95 ms)
			var pk: int = mini(n - 1, on.idx + post_a)
			var ref: float = 0.0
			for i in range(on.idx + post_a - 1, mini(n - 1, on.idx + post_a + 1) + 1):
				if E[i * NB + b] > ref:
					ref = E[i * NB + b]
			if ref < 0.1 * pk0:
				continue
			# next re-attack of this band by a reasonably strong onset
			var ra: Array = reattack[b]
			var p: int = ptr[b]
			while p < ra.size() and int(ra[p]) <= oi:
				p += 1
			ptr[b] = p
			var stop_re: int = n
			for q in range(p, ra.size()):
				var oq: Onset = onsets[int(ra[q])]
				if oq.strength >= 0.25 * on.strength:
					stop_re = oq.idx
					break
			var thr8: float = ref * 0.158
			var thr12: float = ref * 0.063
			var end8: int = -1
			var end12: int = -1
			var stop: int = mini(mini(n - 1, on.idx + max_len), stop_re - 1)
			var i: int = pk + 1
			while i <= stop:
				var s: float = E[i * NB + b]
				if end8 < 0 and s < thr8:
					end8 = i
				if s < thr12:
					end12 = i
					break
				i += 1
			if end12 < 0:
				end12 = mini(i, stop + 1)
			if end8 < 0:
				end8 = end12
			var s8: float = (end8 - on.idx) / fps
			var s12: float = (end12 - on.idx) / fps
			if s8 > best8:
				best8 = s8
			if s12 > best12:
				best12 = s12
		on.sus8 = best8
		on.sus12 = best12
	# pitch value: new-band centre, or centroid mapped onto band index scale
	var cents: PackedFloat64Array = PackedFloat64Array()
	for oi in no:
		var on: Onset = onsets[oi]
		if on.pitch_val < 0.0:
			var hz: float = JsMath.js_pow(2.0, on.cent)
			var bi: int = 0
			while bi < NB - 1 and band_hz[bi] < hz:
				bi += 1
			on.pitch_val = bi
		cents.append(on.pitch_val)
	# percentile rank -> pitch in [0,1]
	var order: Array = range(no)
	order.sort_custom(func(a: int, c: int) -> bool: return cents[a] < cents[c] or (cents[a] == cents[c] and a < c))
	for i in order.size():
		(onsets[order[i]] as Onset).pitch = float(i) / float(order.size() - 1) if order.size() > 1 else 0.5
	# tie handling: equal values get equal pitch
	for i in range(1, order.size()):
		if cents[order[i]] == cents[order[i - 1]]:
			(onsets[order[i]] as Onset).pitch = (onsets[order[i - 1]] as Onset).pitch
	for oi in no:
		(onsets[oi] as Onset).bands = PackedInt32Array()


# ====================================================================== 템포·박 위상
class Tempo:
	extends RefCounted
	var bpm: float = 120.0
	var period: float = 0.5
	var phase: float = 0.0
	var candidates: Array = []       # [{bpm, s}]
	var r_test: Variant = null       # {lo, hi, r} | null
	var fit_count: int = 0
	var ds: PackedFloat32Array
	var has_ds: bool = false
	var manual: bool = false


static func _smooth_arr(a: PackedFloat32Array, sigma: float) -> PackedFloat32Array:
	var r: int = int(ceilf(sigma * 3.0))
	var ker: PackedFloat64Array = PackedFloat64Array()
	var s: float = 0.0
	for k in range(-r, r + 1):
		var v: float = JsMath.js_exp(-0.5 * k * k / (sigma * sigma))
		ker.append(v)
		s += v
	for k in ker.size():
		ker[k] = ker[k] / s
	var n: int = a.size()
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n)
	for i in n:
		var acc: float = 0.0
		for k in range(-r, r + 1):
			var j: int = i + k
			if j >= 0 and j < n:
				acc += a[j] * ker[k + r]
		out[i] = acc
	return out


static func _comb_mean(d: PackedFloat32Array, P: float, ph: float) -> float:
	var s: float = 0.0
	var c: int = 0
	var x: float = ph
	var lim: int = d.size() - 1
	var last: int = d.size() - 1
	while x < lim:
		# interp(d, x) 펼침
		var v: float
		if x <= 0.0:
			v = d[0]
		else:
			var i: int = int(floorf(x))
			if i >= last:
				v = d[last]
			else:
				var f: float = x - float(i)
				v = d[i] * (1.0 - f) + d[i + 1] * f
		s += v
		c += 1
		x += P
	return s / c if c > 0 else 0.0


## {phase, val}
static func _best_phase(d: PackedFloat32Array, P: float, step: float) -> PackedFloat64Array:
	var best: float = -1.0
	var bp: float = 0.0
	var ph: float = 0.0
	while ph < P:
		var v: float = _comb_mean(d, P, ph)
		if v > best:
			best = v
			bp = ph
		ph += step
	return PackedFloat64Array([bp, best])


static func _octave_test(ds: PackedFloat32Array, fps: float, lo: float) -> float:
	var Pl: float = 60.0 * fps / lo
	var bp: PackedFloat64Array = _best_phase(ds, Pl, 0.5)
	var off: float = _comb_mean(ds, Pl, fmod(bp[0] + Pl / 2.0, Pl))
	return off / bp[1] if bp[1] > 1e-12 else 0.0


class AcfJob:
	extends RefCounted
	var d: PackedFloat32Array
	var n: int
	var lmax: int
	var chunk: int
	var outs: Array = []

	func run(ci: int) -> void:
		var dd: PackedFloat32Array = d
		var nn: int = n
		var l0: int = 1 + ci * chunk
		var l1: int = mini(lmax, l0 + chunk - 1)
		var res: PackedFloat64Array = PackedFloat64Array()
		var L: int = l0
		while L <= l1:
			var s: float = 0.0
			var i: int = 0
			var iend: int = nn - L
			while i < iend:
				s += dd[i] * dd[i + L]
				i += 1
			res.append(s / (nn - L))
			L += 1
		outs[ci] = res


static func _estimate_tempo(F: Feat, O: OnsetRes) -> Tempo:
	var o: PackedFloat32Array = O.odf
	var n: int = F.n
	var fps: float = F.fps
	var res: Tempo = Tempo.new()
	if n < fps * 3.0:
		return res
	# detrend + half-wave rectify
	var W: int = int(js_round(fps * 0.4))
	var ps: PackedFloat64Array = PackedFloat64Array()
	ps.resize(n + 1)
	ps[0] = 0.0
	for i in n:
		ps[i + 1] = ps[i] + o[i]
	var d: PackedFloat32Array = PackedFloat32Array()
	d.resize(n)
	for i in n:
		var a0: int = maxi(0, i - W)
		var a1: int = mini(n, i + W + 1)
		var v: float = o[i] - (ps[a1] - ps[a0]) / (a1 - a0)
		d[i] = v if v > 0.0 else 0.0
	# autocorrelation (지연 L마다 독립 → 병렬. 각 합의 순서는 원래와 같다)
	var Lmax: int = mini(n - 2, int(ceilf(fps * 4.0 * 60.0 / 68.0)) + 4)
	var acf: PackedFloat64Array = PackedFloat64Array()
	acf.resize(Lmax + 2)
	acf.fill(0.0)
	if Lmax >= 1:
		var job: AcfJob = AcfJob.new()
		job.d = d
		job.n = n
		job.lmax = Lmax
		var n_chunks: int = mini(16, Lmax)
		@warning_ignore("integer_division")
		job.chunk = (Lmax + n_chunks - 1) / n_chunks
		@warning_ignore("integer_division")
		n_chunks = (Lmax + job.chunk - 1) / job.chunk
		job.outs.resize(n_chunks)
		if n_chunks > 1 and OS.get_processor_count() > 1:
			var gid: int = WorkerThreadPool.add_group_task(job.run, n_chunks, -1, true, "PBChartGen ACF")
			WorkerThreadPool.wait_for_group_task_completion(gid)
		else:
			for ci in n_chunks:
				job.run(ci)
		var L: int = 1
		for ci in n_chunks:
			var part: PackedFloat64Array = job.outs[ci]
			for v in part:
				acf[L] = v
				L += 1
	var ds: PackedFloat32Array = _smooth_arr(d, 1.2)
	# harmonic-sum tempo salience over 70..200 BPM with mild log-gaussian prior
	var wts: PackedFloat64Array = PackedFloat64Array([1.0, 0.6, 0.4, 0.3])
	var best: float = -1.0
	var best_b: float = 120.0
	var scores: PackedFloat64Array = PackedFloat64Array()
	for bq in range(700, 2000):
		var bpm: float = float(bq) / 10.0
		var P: float = 60.0 * fps / bpm
		var sc: float = 0.0
		for k in range(1, 5):
			if k * P < Lmax:
				sc += wts[k - 1] * _interp64(acf, k * P)
		var lg: float = JsMath.js_log(bpm / 120.0) / JsMath.LN2
		sc *= JsMath.js_exp(-0.5 * lg * lg)
		scores.append(sc)
		if sc > best:
			best = sc
			best_b = bpm
	# candidate list (local maxima) for debugging
	var cands: Array = []
	for i in range(1, scores.size() - 1):
		if scores[i] >= scores[i - 1] and scores[i] > scores[i + 1]:
			cands.append({"bpm": 70.0 + float(i) / 10.0, "s": scores[i]})
	cands = _stable_sort(cands, func(a: Dictionary, b: Dictionary) -> float: return float(b["s"]) - float(a["s"]))
	res.candidates = cands.slice(0, 6)

	# octave check between b and 2b when both lie in range
	var chosen: float = best_b
	if best_b * 2.0 < 200.0:
		var r: float = _octave_test(ds, fps, best_b)
		res.r_test = {"lo": best_b, "hi": best_b * 2.0, "r": r}
		if r >= 0.5:
			chosen = best_b * 2.0
	elif best_b / 2.0 >= 70.0:
		var r2: float = _octave_test(ds, fps, best_b / 2.0)
		res.r_test = {"lo": best_b / 2.0, "hi": best_b, "r": r2}
		if r2 < 0.5:
			chosen = best_b / 2.0
	res.ds = ds
	res.has_ds = true
	_fit_beats(res, ds, fps, O.onsets, chosen, false, 0.0, 0.0)
	return res


## Phase estimate (comb filter) for a fixed tempo, then least-squares
## refinement of period and phase on strong on-beat onsets. band(lo, hi)가 있으면 주기를 그 안으로 제한.
static func _fit_beats(res: Tempo, ds: PackedFloat32Array, fps: float, ons: Array, bpm: float, has_band: bool, band_lo: float, band_hi: float) -> Tempo:
	var Pf: float = 60.0 * fps / bpm
	var ph: float = _best_phase(ds, Pf, 0.25)[0]
	var T: float = Pf / fps
	var a: float = ph / fps + ONSET_LAT
	var strengths: PackedFloat64Array = PackedFloat64Array()
	for q: Onset in ons:
		strengths.append(q.strength)
	var sth: float = _percentile_of(strengths, 0.4)
	var tols: PackedFloat64Array = PackedFloat64Array([0.2, 0.14, 0.1, 0.08])
	for it in tols.size():
		var Sw: float = 0.0
		var Sk: float = 0.0
		var St: float = 0.0
		var Skk: float = 0.0
		var Skt: float = 0.0
		var cnt: int = 0
		var kref: float = js_round(((ons[ons.size() >> 1] as Onset).t - a if not ons.is_empty() else 0.0) / T)
		for on: Onset in ons:
			if on.strength < sth:
				continue
			var kk: float = js_round((on.t - a) / T)
			var rr: float = on.t - a - kk * T
			if absf(rr) > tols[it] * T:
				continue
			var w: float = on.strength
			var kc: float = kk - kref
			Sw += w
			Sk += w * kc
			St += w * on.t
			Skk += w * kc * kc
			Skt += w * kc * on.t
			cnt += 1
		if cnt < 8:
			break
		var den: float = Sw * Skk - Sk * Sk
		if absf(den) < 1e-12:
			break
		var T2: float = (Sw * Skt - Sk * St) / den
		if not (absf(T2 / T - 1.0) < 0.03):
			break
		if has_band:
			T2 = _clampf(T2, band_lo, band_hi)
		var a2: float = (St - T2 * Sk) / Sw - kref * T2
		T = T2
		a = a2
		res.fit_count = cnt
	res.period = T
	res.bpm = 60.0 / T
	res.phase = a
	return res


## Manual tempo: keep the requested tempo (no octave normalisation / test),
## estimate only the phase and allow a small (<= 0.5 %) period refinement.
static func _override_tempo(auto: Tempo, F: Feat, O: OnsetRes, bpm: float) -> Tempo:
	var res: Tempo = Tempo.new()
	res.bpm = bpm
	res.period = 60.0 / bpm
	res.phase = 0.0
	res.candidates = auto.candidates
	res.r_test = null
	res.fit_count = 0
	res.manual = true
	if not auto.has_ds:
		return res
	res.ds = auto.ds
	res.has_ds = true
	# coarse period search within the allowed band (rounded user input):
	# comb-filter salience of the smoothed ODF; visiting offsets 0, -1, +1,
	# -2, ... with a strict '>' keeps ties closest to the request
	var fps: float = F.fps
	var best_v: float = -1.0
	var best_b: float = bpm
	for s in 21:
		var off: float = -float(s + 1) / 2.0 if (s & 1) == 1 else float(s) / 2.0
		var b: float = bpm * (1.0 + 0.00045 * off)
		var v: float = _best_phase(auto.ds, 60.0 * fps / b, 0.5)[1]
		if v > best_v:
			best_v = v
			best_b = b
	return _fit_beats(res, auto.ds, fps, O.onsets, best_b, true, 60.0 / (bpm * 1.005), 60.0 / (bpm * 0.995))


## 수동 BPM: 유한한 수이고 40..300이면 그 값, 아니면 null(자동). (JS manualBpm)
static func manual_bpm(v: Variant) -> Variant:
	var ty: int = typeof(v)
	if ty != TYPE_INT and ty != TYPE_FLOAT:
		return null
	var f: float = float(v)
	if is_finite(f) and f >= 40.0 and f <= 300.0:
		return f
	return null


# ====================================================================== 박 격자
class QRes:
	extends RefCounted
	var t: float
	var is_snapped: bool
	var m: int
	var sub: int
	var beat: int


class Grid:
	extends RefCounted
	var T: float
	var a: float
	var k0: int
	var k1: int
	var corr: PackedFloat64Array
	var corr_applied: bool = false
	var bar_phase: int = 0

	func beat_time(k: int) -> float:
		var kc: int = k0 if k < k0 else (k1 if k > k1 else k)
		return a + k * T + corr[kc - k0]

	func time_at(pos: float) -> float:   # pos in beats (fractional)
		var k: int = int(floorf(pos))
		var f: float = pos - float(k)
		var t0: float = beat_time(k)
		var t1: float = beat_time(k + 1)
		return t0 + (t1 - t0) * f

	func pos_at(t: float) -> float:
		var k: int = int(floorf((t - a) / T))
		# adjust using corrected times
		for g in 3:
			if t < beat_time(k):
				k -= 1
			elif t >= beat_time(k + 1):
				k += 1
			else:
				break
		var t0: float = beat_time(k)
		var t1: float = beat_time(k + 1)
		return k + (t - t0) / (t1 - t0)

	func quantize(t: float, div: int) -> QRes:
		var pos: float = pos_at(t)
		var mf: float = PBChartGenCore.js_round(pos * div)
		var dev: float = absf(pos * div - mf)
		var q: QRes = QRes.new()
		if dev <= 0.35:
			var m: int = int(mf)
			q.t = time_at(mf / div)
			q.is_snapped = true
			q.m = m
			q.sub = posmod(m, div)
			q.beat = int(floorf(mf / div))
			return q
		q.t = t
		q.is_snapped = false
		q.m = 0
		q.sub = -1
		q.beat = int(floorf(pos))
		return q


static func _make_grid(tempo: Tempo, onsets: Array, duration: float) -> Grid:
	var T: float = tempo.period
	var a: float = tempo.phase
	var k0: int = int(floorf((0.0 - a) / T)) - 2
	var k1: int = int(ceilf((duration - a) / T)) + 2
	var nb: int = k1 - k0 + 1
	var corr: PackedFloat64Array = PackedFloat64Array()
	corr.resize(nb)
	corr.fill(0.0)
	# local residuals of strong on-beat onsets
	var strengths: PackedFloat64Array = PackedFloat64Array()
	for q: Onset in onsets:
		strengths.append(q.strength)
	var sth: float = _percentile_of(strengths, 0.4)
	var rk: PackedInt64Array = PackedInt64Array()
	var rv: PackedFloat64Array = PackedFloat64Array()
	var rw: PackedFloat64Array = PackedFloat64Array()
	for on: Onset in onsets:
		if on.strength < sth:
			continue
		var kk: float = js_round((on.t - a) / T)
		var r: float = on.t - a - kk * T
		if absf(r) > 0.15 * T:
			continue
		rk.append(int(kk))
		rv.append(r)
		rw.append(on.strength)
	var applied: bool = false
	if rk.size() > 16:
		var j0: int = 0
		var sum_sq: float = 0.0
		for k in range(k0, k1 + 1):
			while j0 < rk.size() and rk[j0] < k - 8:
				j0 += 1
			var vals: PackedFloat64Array = PackedFloat64Array()
			var j: int = j0
			while j < rk.size() and rk[j] <= k + 8:
				vals.append(rv[j])
				j += 1
			var c: float = 0.0
			if vals.size() >= 5:
				vals.sort()
				c = vals[vals.size() >> 1]
			corr[k - k0] = c
		# smooth correction
		var sm: PackedFloat64Array = PackedFloat64Array()
		sm.resize(nb)
		for k in nb:
			var acc: float = 0.0
			var cc: int = 0
			for q in range(maxi(0, k - 4), mini(nb - 1, k + 4) + 1):
				acc += corr[q]
				cc += 1
			sm[k] = acc / cc
			sum_sq += sm[k] * sm[k]
		if sqrt(sum_sq / nb) > 0.008:
			corr = sm
			applied = true
		else:
			corr = PackedFloat64Array()
			corr.resize(nb)
			corr.fill(0.0)
	var g: Grid = Grid.new()
	g.T = T
	g.a = a
	g.k0 = k0
	g.k1 = k1
	g.corr = corr
	g.corr_applied = applied
	g.bar_phase = 0
	return g


static func _estimate_bar_phase(F: Feat, O: OnsetRes, grid: Grid) -> int:
	var fps: float = F.fps
	var best: float = -1.0
	var bm: int = 0
	var low: PackedFloat32Array = O.low_flux
	for m in 4:
		var s: float = 0.0
		for k in range(grid.k0, grid.k1 + 1):
			if posmod(k, 4) != m:
				continue
			var fr: float = grid.beat_time(k) * fps
			if fr < 0.0 or fr >= F.n - 1:
				continue
			s += _interp32(low, fr) + 0.5 * _interp32(O.odf, fr)
		if s > best:
			best = s
			bm = m
	return bm


# ====================================================================== 미리듣기 시작점
static func _find_preview_start(F: Feat, odf: PackedFloat32Array, grid: Grid, duration: float) -> float:
	var fps: float = F.fps
	var n: int = F.n
	var win: int = int(js_round(15.0 * fps))
	if duration <= 16.0 or n <= win:
		return 0.0
	var e: PackedFloat64Array = PackedFloat64Array()
	var od: PackedFloat64Array = PackedFloat64Array()
	e.resize(n + 1)
	od.resize(n + 1)
	e[0] = 0.0
	od[0] = 0.0
	var level: PackedFloat32Array = F.level
	for i in n:
		e[i + 1] = e[i] + JsMath.js_pow(10.0, level[i] / 10.0)
		od[i + 1] = od[i] + odf[i]
	var last_start: int = mini(n - win, int(floorf((duration - 15.0) * fps)))
	var e_max: float = 1e-12
	var o_max: float = 1e-12
	var i: int = 0
	while i <= last_start:
		e_max = maxf(e_max, e[i + win] - e[i])
		o_max = maxf(o_max, od[i + win] - od[i])
		i += 4
	var best: float = -1.0
	var bi: int = 0
	i = 0
	while i <= last_start:
		var rel: float = i / fps / duration
		var s: float = 0.65 * (e[i + win] - e[i]) / e_max + 0.35 * (od[i + win] - od[i]) / o_max
		if rel >= 0.2 and rel <= 0.75:
			s += 0.04
		if s > best:
			best = s
			bi = i
		i += 4
	var t: float = bi / fps
	# snap to nearest bar start not later than t + 1 beat
	var bar_len: float = grid.T * 4.0
	var pos: float = grid.pos_at(t)
	var bar_idx: float = floorf((pos - grid.bar_phase) / 4.0)
	var cand: float = grid.time_at(bar_idx * 4.0 + grid.bar_phase)
	var cand2: float = grid.time_at((bar_idx + 1.0) * 4.0 + grid.bar_phase)
	var tt: float = cand2 if (cand2 - t) < grid.T else cand
	if not (tt >= 0.0):
		tt = 0.0
	if tt > duration - 15.0:
		tt = maxf(0.0, duration - 15.0)
	if absf(tt - t) > bar_len:
		tt = t
	return js_round(tt * 100.0) / 100.0


# ====================================================================== 난이도별 채보
class Cand:
	extends RefCounted
	var t: float
	var is_snapped: bool
	var sub: int
	var beat: int
	var strength: float = 0.0
	var src: Onset
	var low_f: float = 0.0
	var mid_f: float = 0.0
	var high_f: float = 0.0
	var sus8: float = 0.0
	var sus12: float = 0.0
	var pitch: float
	var pv: float
	var raw_t: float
	var downbeat: bool = false
	var sal: float = 0.0
	var target: float = 0.0


class Ev:
	extends RefCounted
	var t: float
	var sal: float
	var pitch: float
	var target: float
	var low_f: float
	var mid_f: float
	var high_f: float
	var sus8: float
	var sus12: float
	var downbeat: bool
	var sub: int
	var is_snapped: bool
	var chord: bool = false
	var hold: bool = false
	var dur: float = 0.0
	var flick: bool = false


class Ana:
	extends RefCounted
	var onsets: Array
	var grid: Grid
	var duration: float
	var note_start: float
	var note_end: float
	var active_dur: float
	var busy: float
	var cand_cache: Dictionary = {}


static func _build_candidates(A: Ana, diff: String) -> Array:
	var cfg: Cfg = _CFG[diff]
	var div: int = cfg.div
	var grid: Grid = A.grid
	var gmap: Dictionary = {}
	var list: Array = []
	var ons: Array = A.onsets
	for i in ons.size():
		var on: Onset = ons[i]
		var q: QRes = grid.quantize(on.t, div)
		var c: Cand = null
		if q.is_snapped and gmap.has(q.m):
			c = gmap[q.m]
		if c == null:
			c = Cand.new()
			c.t = q.t
			c.is_snapped = q.is_snapped
			c.sub = q.sub
			c.beat = q.beat
			c.strength = 0.0
			c.src = on
			c.pitch = on.pitch
			c.pv = on.pitch_val
			c.raw_t = on.t
			if q.is_snapped:
				gmap[q.m] = c
			list.append(c)
		if on.strength > c.strength:
			c.strength = c.strength * 0.3 + on.strength
			c.src = on
			c.pitch = on.pitch
			c.pv = on.pitch_val
			c.raw_t = on.t
		else:
			c.strength += 0.3 * on.strength
		if on.low_f > c.low_f:
			c.low_f = on.low_f
		if on.mid_f > c.mid_f:
			c.mid_f = on.mid_f
		if on.high_f > c.high_f:
			c.high_f = on.high_f
		if on.strength > 0.3 * c.src.strength:
			if on.sus8 > c.sus8:
				c.sus8 = on.sus8
			if on.sus12 > c.sus12:
				c.sus12 = on.sus12
	list = _stable_sort(list, func(x: Cand, y: Cand) -> float: return x.t - y.t)
	# salience: global + local normalised strength, times metric weight
	var strengths: PackedFloat64Array = PackedFloat64Array()
	var times: PackedFloat64Array = PackedFloat64Array()
	for c: Cand in list:
		strengths.append(c.strength)
		times.append(c.t)
	var g_ref: float = _percentile_of(strengths, 0.9)
	if not (g_ref != 0.0) or is_nan(g_ref):
		g_ref = 1.0
	var j0: int = 0
	var j1: int = 0
	var win: float = 4.0
	var nl: int = list.size()
	var mlast: float = cfg.metric[cfg.metric.size() - 1]
	for i in nl:
		var c: Cand = list[i]
		while times[j0] < c.t - win:
			j0 += 1
		while j1 < nl and times[j1] <= c.t + win:
			j1 += 1
		var loc: PackedFloat64Array = strengths.slice(j0, j1)
		var l_ref: float = maxf(_percentile_of(loc, 0.9), 0.35 * g_ref)
		var sg: float = minf(c.strength / g_ref, 2.0)
		var sl: float = minf(c.strength / l_ref, 1.5)
		var mw: float
		if not c.is_snapped:
			mw = mlast
		elif c.sub == 0:
			mw = cfg.metric[0]
		elif div == 4:
			mw = cfg.metric[1] if c.sub == 2 else cfg.metric[2]
		else:
			mw = cfg.metric[1]
		var b_in_bar: int = posmod(c.beat - grid.bar_phase, 4)
		c.downbeat = c.is_snapped and c.sub == 0 and b_in_bar == 0
		if c.is_snapped and c.sub == 0:
			mw *= 1.1 if b_in_bar == 0 else (1.04 if b_in_bar == 2 else 1.0)
		c.sal = (0.6 * sg + 0.4 * sl) * mw
	return list


static func _greedy_select(cands: Array, count: int, cfg: Cfg, t_min: float, t_max: float) -> Array:
	var order: Array = _stable_sort(cands, func(x: Cand, y: Cand) -> float:
		var d: float = y.sal - x.sal
		return d if d != 0.0 else x.t - y.t)
	var ts: PackedFloat64Array = PackedFloat64Array()
	var sel: Array = []
	var i: int = 0
	while i < order.size() and sel.size() < count:
		var c: Cand = order[i]
		i += 1
		if c.t < t_min or c.t > t_max:
			continue
		var p: int = _lower_bound(ts, c.t)
		if p > 0 and c.t - ts[p - 1] < cfg.min_gap - 1e-6:
			continue
		if p < ts.size() and ts[p] - c.t < cfg.min_gap - 1e-6:
			continue
		var a: int = _lower_bound(ts, c.t - 1.0)
		var b: int = _lower_bound(ts, c.t + 1.0)
		if b - a >= cfg.cap2s:
			continue
		ts.insert(p, c.t)
		sel.append(c)
	return _stable_sort(sel, func(x: Cand, y: Cand) -> float: return x.t - y.t)


static func _make_events(sel: Array) -> Array:
	# pitch rank among the selected events -> left/right lane target
	var ns: int = sel.size()
	var order: Array = range(ns)
	order.sort_custom(func(a: int, b: int) -> bool:
		var pa: float = (sel[a] as Cand).pv
		var pb: float = (sel[b] as Cand).pv
		return pa < pb or (pa == pb and a < b))
	var rank: PackedFloat64Array = PackedFloat64Array()
	rank.resize(ns)
	rank.fill(0.0)
	for i in order.size():
		rank[order[i]] = float(i) / float(order.size() - 1) if order.size() > 1 else 0.5
		if i > 0 and (sel[order[i]] as Cand).pv == (sel[order[i - 1]] as Cand).pv:
			rank[order[i]] = rank[order[i - 1]]
	var out: Array = []
	for k in ns:
		var c: Cand = sel[k]
		var tot: float = c.low_f + c.mid_f + c.high_f + 1e-9
		var pos: float = 0.6 * rank[k] + 0.4 * (0.5 + 0.5 * (c.high_f - c.low_f) / tot)
		pos = _clampf((pos - 0.5) * 1.35 + 0.5, 0.0, 1.0)
		c.pitch = rank[k]
		c.target = pos * 5.0
		var e: Ev = Ev.new()
		e.t = c.t
		e.sal = c.sal
		e.pitch = c.pitch
		e.target = c.target
		e.low_f = c.low_f
		e.mid_f = c.mid_f
		e.high_f = c.high_f
		e.sus8 = c.sus8
		e.sus12 = c.sus12
		e.downbeat = c.downbeat
		e.sub = c.sub
		e.is_snapped = c.is_snapped
		out.append(e)
	return out


## [count, limited]
static func _choose_holds(ev: Array, A: Ana, diff: String, total_target: int, expected_notes: int) -> Array:
	var cfg: Cfg = _CFG[diff]
	var grid: Grid = A.grid
	var beat: float = grid.T
	var div: int = cfg.div
	var base: int = maxi(ev.size(), mini(total_target, expected_notes))
	var want: int = int(js_round(cfg.hold_frac * base))
	var max_holds: int = int(floorf(0.145 * base))
	var t_end: float = A.note_end
	var chosen: Array = []
	_holds_pass(ev, grid, div, t_end, chosen, want, false, maxf(0.4, beat))
	if chosen.size() < 0.085 * base:
		_holds_pass(ev, grid, div, t_end, chosen, want, true, maxf(0.4, beat * 0.75))
	if chosen.size() > max_holds:
		chosen = _stable_sort(chosen, func(x: Ev, y: Ev) -> float: return x.sal - y.sal)
		for r in chosen.size() - max_holds:
			(chosen[r] as Ev).hold = false
			(chosen[r] as Ev).dur = 0.0
	var count: int = 0
	for e: Ev in ev:
		if e.hold:
			count += 1
	return [count, chosen.size() < 0.085 * base]


static func _holds_pass(ev: Array, grid: Grid, div: int, t_end: float, chosen: Array, want: int, use12: bool, min_len: float) -> void:
	var cands: Array = []   # [i, dur, score]
	for i in ev.size():
		var e: Ev = ev[i]
		if e.hold:
			continue
		var sus: float = minf(e.sus12 if use12 else e.sus8, 4.2)
		if sus < min_len:
			continue
		if sus < 0.4:
			continue
		# quantise end down to the grid
		var end_pos: float = grid.pos_at(e.t + sus)
		var end_t: float = grid.time_at(floorf(end_pos * div + 0.15) / div)
		var dur: float = end_t - e.t
		if dur > 4.0:
			end_t = grid.time_at(floorf(grid.pos_at(e.t + 4.0) * div) / div)
			dur = end_t - e.t
		if dur < 0.4 or dur > 4.0 or end_t > t_end:
			continue
		cands.append(PackedFloat64Array([i, dur, sqrt(dur) * e.sal]))
	cands.sort_custom(func(x: PackedFloat64Array, y: PackedFloat64Array) -> bool:
		return x[2] > y[2] or (x[2] == y[2] and x[0] < y[0]))
	var c: int = 0
	while c < cands.size() and chosen.size() < want:
		var cd: PackedFloat64Array = cands[c]
		c += 1
		var e2: Ev = ev[int(cd[0])]
		var s0: float = e2.t
		var s1: float = e2.t + cd[1]
		var ok: bool = true
		for hh: Ev in chosen:
			if s0 < hh.t + hh.dur + 0.25 and hh.t < s1 + 0.25:
				ok = false
				break
		if not ok:
			continue
		e2.hold = true
		e2.dur = cd[1]
		chosen.append(e2)


static func _in_hold_span(ev: Array, i: int) -> bool:
	# true if event i starts while a hold (starting before it) is active
	var ti: float = (ev[i] as Ev).t
	var j: int = i - 1
	while j >= 0 and ti - (ev[j] as Ev).t < 4.5:
		var ej: Ev = ev[j]
		if ej.hold and ej.t + ej.dur + 0.08 > ti:
			return true
		j -= 1
	return false


static func _choose_chords(ev: Array, cfg: Cfg, want: int) -> int:
	if want <= 0:
		return 0
	var cands: Array = []   # [i, sc]
	var ne: int = ev.size()
	for i in ne:
		var e: Ev = ev[i]
		if e.hold:
			continue
		if i > 0 and e.t - (ev[i - 1] as Ev).t < cfg.chord_gap:
			continue
		if i + 1 < ne and (ev[i + 1] as Ev).t - e.t < cfg.chord_gap:
			continue
		if _in_hold_span(ev, i):
			continue
		var multi: float = minf(e.low_f, maxf(e.high_f, e.mid_f))
		var sc: float = e.sal * (1.0 + 0.8 * minf(1.0, multi)) * (1.25 if e.downbeat else (1.08 if e.sub == 0 else 1.0))
		cands.append(PackedFloat64Array([i, sc]))
	cands.sort_custom(func(x: PackedFloat64Array, y: PackedFloat64Array) -> bool:
		return x[1] > y[1] or (x[1] == y[1] and x[0] < y[0]))
	var n: int = 0
	var c: int = 0
	while c < cands.size() and n < want:
		var idx: int = int((cands[c] as PackedFloat64Array)[0])
		c += 1
		var e2: Ev = ev[idx]
		# avoid long runs of chords
		if idx > 1 and (ev[idx - 1] as Ev).chord and (ev[idx - 2] as Ev).chord:
			continue
		e2.chord = true
		n += 1
	return n


static func _choose_flicks(ev: Array, cfg: Cfg, total_notes: int, beat: float) -> int:
	var want: int = int(js_round(cfg.flick_frac * total_notes))
	if want <= 0:
		return 0
	var cands: Array = []
	var sals: PackedFloat64Array = PackedFloat64Array()
	for e: Ev in ev:
		sals.append(e.sal)
	var rank_ref: float = _percentile_of(sals, 0.85)
	if not (rank_ref != 0.0) or is_nan(rank_ref):
		rank_ref = 1.0
	var ne: int = ev.size()
	for i in ne:
		var e: Ev = ev[i]
		if e.hold or e.chord:
			continue
		if i > 0 and (ev[i - 1] as Ev).hold and (ev[i - 1] as Ev).t == e.t:
			continue
		var gap_n: float = (ev[i + 1] as Ev).t - e.t if i + 1 < ne else 4.0
		var gap_p: float = e.t - (ev[i - 1] as Ev).t if i > 0 else 4.0
		var sc: float = minf(1.5, e.sal / rank_ref)
		if gap_n >= beat * 0.99:
			sc += 0.35
		if gap_n >= beat * 1.99:
			sc += 0.3
		if e.downbeat:
			sc += 0.15
		if e.high_f > 0.6 and e.low_f > 0.4:
			sc += 0.2
		if gap_p < 0.1:
			sc -= 0.3
		cands.append(PackedFloat64Array([i, sc]))
	cands.sort_custom(func(x: PackedFloat64Array, y: PackedFloat64Array) -> bool:
		return x[1] > y[1] or (x[1] == y[1] and x[0] < y[0]))
	var placed: PackedFloat64Array = PackedFloat64Array()
	var n: int = 0
	var c: int = 0
	while c < cands.size() and n < want:
		var idx: int = int((cands[c] as PackedFloat64Array)[0])
		c += 1
		var t: float = (ev[idx] as Ev).t
		var ok: bool = true
		for p in placed:
			if absf(p - t) < 0.45:
				ok = false
				break
		if not ok:
			continue
		(ev[idx] as Ev).flick = true
		placed.append(t)
		n += 1
	return n


class Hist:
	extends RefCounted
	var t: float
	var lanes: PackedInt32Array
	var pitch: float


class LaneState:
	extends RefCounted
	var hist: Array = []             # Array[Hist]
	var usage: PackedFloat64Array = PackedFloat64Array([1.0, 1.0, 1.0, 1.0, 1.0, 1.0])
	var usage_sum: float = 6.0
	var last_hold_hand: int = -1     # JS: undefined


static func _lane_cost(L: int, ev: Ev, st: LaneState, rng: Rng, tw: float) -> float:
	var c: float = tw * absf(L - ev.target)
	var h: Array = st.hist
	var n: int = h.size()
	if n > 0:
		var p: Hist = h[n - 1]
		var dt: float = ev.t - p.t
		var fast: float = 1.0 if dt < 0.16 else ((0.3 - dt) / 0.14 if dt < 0.3 else 0.0)
		var pl: int = p.lanes[0]
		if p.lanes.size() > 1 and absi(p.lanes[1] - L) < absi(pl - L):
			pl = p.lanes[1]
		var mv: int = L - pl
		if mv == 0:
			c += 0.7 + 1.6 * fast
		var dp: float = ev.pitch - p.pitch
		if absf(dp) > 0.06:
			if mv != 0:
				c += -0.25 if ((mv > 0) == (dp > 0.0)) else 0.55
			else:
				c += 0.3
		if p.lanes.size() == 1 and _hand(L) == _hand(pl):
			c += 0.45 * fast
			if n > 1:
				var p2h: Hist = h[n - 2]
				if p2h.lanes.size() == 1 and _hand(p2h.lanes[0]) == _hand(L) and ev.t - p2h.t < 0.4:
					c += 0.5 * fast
			if absi(mv) == 2:
				c += 0.25 * fast
		if n > 1 and p.lanes.size() == 1 and (h[n - 2] as Hist).lanes.size() == 1:
			var hp2: Hist = h[n - 2]
			var p2: int = hp2.lanes[0]
			var m1: int = pl - p2
			var dt1: float = p.t - hp2.t
			var even: bool = absf(dt - dt1) < 0.03
			if absi(m1) == 1 and mv == m1 and even:
				c -= 0.35          # staircase
			if L == p2 and mv != 0 and even and dt < 0.35:
				c -= 0.3           # trill
	c += 2.6 * (st.usage[L] / st.usage_sum - 1.0 / 6.0)
	var hb: int = _hand(L) * 3
	var hu: float = st.usage[hb] + st.usage[hb + 1] + st.usage[hb + 2]
	c += 1.6 * (hu / st.usage_sum - 0.5)
	c += rng.next() * 0.22
	return c


class Placer:
	extends RefCounted
	var cfg: Cfg
	var st: LaneState
	var hand_cnt: PackedInt32Array = PackedInt32Array([0, 0])
	var next_ok: PackedFloat64Array = PackedFloat64Array([-1e9, -1e9, -1e9, -1e9, -1e9, -1e9])
	var notes: Array = []

	func free_at(L: int, t: float) -> bool:
		return t >= next_ok[L] - 1e-6

	func place(L: int, e: Ev, is_hold: bool, is_flick: bool) -> void:
		var end: float = e.t + e.dur if is_hold else e.t
		next_ok[L] = end + (maxf(cfg.jack, 0.25) if is_flick else cfg.jack) + 0.002
		for q in 6:
			st.usage[q] = st.usage[q] * 0.92
		st.usage[L] = st.usage[L] + 1.0
		var s: float = 0.0
		for q in 6:
			s += st.usage[q]
		st.usage_sum = s
		hand_cnt[PBChartGenCore._hand(L)] += 1
		var note: Dictionary = {"t": e.t, "lane": L, "type": "hold" if is_hold else ("flick" if is_flick else "tap")}
		if is_hold:
			note["dur"] = e.dur
		notes.append(note)


static func _assign_lanes(ev: Array, cfg: Cfg, rng: Rng) -> Array:
	var st: LaneState = LaneState.new()
	var pl: Placer = Placer.new()
	pl.cfg = cfg
	pl.st = st
	var run_hand: int = -1           # current run of free single notes on one hand
	var run_len: int = 0
	var bal_k: float = 3.5           # weight of the whole-chart hand-balance term
	var hold_hand: int = -1
	var hold_end: float = -1e9
	var ne: int = ev.size()
	for i in ne:
		var e: Ev = ev[i]
		var block: int = hold_hand if (hold_hand >= 0 and e.t < hold_end + 0.08) else -1
		if block < 0:
			hold_hand = -1
		var best_c: float = INF
		var bl: int = -1
		var br: int = -1
		if e.chord and block < 0:
			for l in 3:
				if not pl.free_at(l, e.t):
					continue
				var cl: float = _lane_cost(l, e, st, rng, 0.1)
				for r in range(3, 6):
					if not pl.free_at(r, e.t):
						continue
					var cc: float = cl + _lane_cost(r, e, st, rng, 0.1) + (-0.15 if l + r == 5 else 0.0)
					if cc < best_c:
						best_c = cc
						bl = l
						br = r
			if bl >= 0:
				pl.place(bl, e, false, false)
				pl.place(br, e, false, false)
				var hc: Hist = Hist.new()
				hc.t = e.t
				hc.lanes = PackedInt32Array([bl, br])
				hc.pitch = e.pitch
				st.hist.append(hc)
				run_hand = 2               # a chord continues a run on either hand
				run_len = 1
				continue
		best_c = INF
		bl = -1
		# a hold pushes every note inside its span to the other hand: choose the
		# hold hand so that the whole-chart hand balance stays even
		var has_hold_bal: bool = false
		var hold_bal0: float = 0.0
		var hold_bal1: float = 0.0
		var hc0: int = pl.hand_cnt[0]
		var hc1: int = pl.hand_cnt[1]
		var imb: float = float(hc0 - hc1) / float(maxi(24, hc0 + hc1))
		if e.hold and block < 0:
			var m: int = 0
			var j: int = i + 1
			while j < ne and (ev[j] as Ev).t < e.t + e.dur + 0.08:
				m += 1
				j += 1
			var D: int = hc0 - hc1
			has_hold_bal = true
			hold_bal0 = absi(D + 1 - m)
			hold_bal1 = absi(D - 1 + m)
		for L in 6:
			if block >= 0 and _hand(L) == block:
				continue
			if not pl.free_at(L, e.t):
				continue
			var c: float = _lane_cost(L, e, st, rng, 0.27)
			if e.hold and st.last_hold_hand >= 0 and _hand(L) == st.last_hold_hand:
				c += 0.2
			if has_hold_bal:
				c += 0.12 * (hold_bal0 if _hand(L) == 0 else hold_bal1)
			else:
				c += bal_k * (imb if _hand(L) == 0 else -imb)
			# cap runs of free single notes on one hand (hard/expert 3, normal 4)
			if cfg.hand_run > 0 and block < 0 and run_len >= cfg.hand_run and (_hand(L) == run_hand or run_hand == 2):
				c += 2.0
			if c < best_c:
				best_c = c
				bl = L
		if bl < 0:
			continue   # unplayable -> drop
		var is_hold: bool = e.hold and block < 0
		pl.place(bl, e, is_hold, e.flick and not is_hold)
		if is_hold:
			hold_hand = _hand(bl)
			hold_end = e.t + e.dur
			st.last_hold_hand = hold_hand
		if block >= 0:
			run_hand = -1             # forced by a hold on the other hand
			run_len = 0
		elif _hand(bl) == run_hand or run_hand == 2:
			run_hand = _hand(bl)
			run_len += 1
		else:
			run_hand = _hand(bl)
			run_len = 1
		var hs: Hist = Hist.new()
		hs.t = e.t
		hs.lanes = PackedInt32Array([bl])
		hs.pitch = e.pitch
		st.hist.append(hs)
		if st.hist.size() > 8:
			st.hist.pop_front()
	return pl.notes


static func _num(v: Variant) -> float:
	var ty: int = typeof(v)
	if ty == TYPE_INT or ty == TYPE_FLOAT:
		return float(v)
	return NAN


const _TYPE_PRI: Dictionary = {"hold": 0, "flick": 1, "tap": 2}


static func _ok_lane(L: int, need_hand: int, ban_hand: int, t: float, next_ok: PackedFloat64Array, kept: Array) -> bool:
	if need_hand >= 0 and _hand(L) != need_hand:
		return false
	if ban_hand >= 0 and _hand(L) == ban_hand:
		return false
	if t < next_ok[L] - 1e-6:
		return false
	for q: Dictionary in kept:
		if int(q["lane"]) == L:
			return false
	return true


## Final validation/repair: returns a new, constraint-satisfying note list. {notes, removed, moved}
static func repair_notes(notes: Array, diff: String, duration: float) -> Dictionary:
	var cfg: Cfg = _CFG[diff]
	var EPS: float = 1e-6
	var src: Array = []
	for nv: Variant in notes:
		if typeof(nv) != TYPE_DICTIONARY:
			continue
		var n: Dictionary = nv
		var nt: float = _num(n.get("t"))
		var nl: float = _num(n.get("lane"))
		if not (is_finite(nt) and nt >= LEAD_IN - EPS and nt <= duration - 0.02 and nl >= 0.0 and nl <= 5.0):
			continue
		var o: Dictionary = {"t": _round4(nt), "lane": int(nl), "type": n.get("type")}
		if n.get("type") == "hold":
			var d: float = _round4(_num(n.get("dur")))
			if not (d >= 0.4) or nt + d > duration - 0.01:
				o["type"] = "tap"
			else:
				o["dur"] = minf(4.0, d)
		src.append(o)
	src = _stable_sort(src, func(a: Dictionary, b: Dictionary) -> float:
		var d: float = float(a["t"]) - float(b["t"])
		if d != 0.0:
			return d
		var dp: int = int(_TYPE_PRI.get(a["type"], 99)) - int(_TYPE_PRI.get(b["type"], 99))
		if dp != 0:
			return float(dp)
		return float(int(a["lane"]) - int(b["lane"])))
	var out: Array = []
	var next_ok: PackedFloat64Array = PackedFloat64Array([-1e9, -1e9, -1e9, -1e9, -1e9, -1e9])
	var has_hold: bool = false
	var hold_hand: int = -1
	var hold_end: float = 0.0
	var removed: int = 0
	var moved: int = 0
	var i: int = 0
	while i < src.size():
		var t: float = float((src[i] as Dictionary)["t"])
		var g: Array = []
		while i < src.size() and float((src[i] as Dictionary)["t"]) - t < 0.0005:
			g.append(src[i])
			i += 1
		if has_hold and t >= hold_end + 0.08 - EPS:
			has_hold = false
		var max_n: int = 1 if diff == "easy" else 2
		if has_hold:
			max_n = 1
		var kept: Array = []
		for n: Dictionary in g:
			if kept.size() >= max_n:
				removed += 1
				continue
			if n["type"] == "hold":
				var kept_hold: bool = false
				for q: Dictionary in kept:
					if q["type"] == "hold":
						kept_hold = true
						break
				if has_hold or kept_hold:
					n["type"] = "tap"
					n.erase("dur")
			var need_hand: int = -1
			var ban_hand: int = -1
			if has_hold:
				ban_hand = hold_hand
			if not kept.is_empty():
				need_hand = 1 - _hand(int((kept[0] as Dictionary)["lane"]))
			var lane: int = int(n["lane"])
			if not _ok_lane(lane, need_hand, ban_hand, t, next_ok, kept):
				var best_l: int = -1
				var bd: float = 99.0
				for L in 6:
					if not _ok_lane(L, need_hand, ban_hand, t, next_ok, kept):
						continue
					var dd: float = absi(L - lane) + (0.5 if _hand(L) != _hand(lane) else 0.0)
					if dd < bd:
						bd = dd
						best_l = L
				if best_l < 0:
					removed += 1
					continue
				n["lane"] = best_l
				moved += 1
			kept.append(n)
		for m: Dictionary in kept:
			var mt: float = float(m["t"])
			var end: float = mt + float(m["dur"]) if m["type"] == "hold" else mt
			next_ok[int(m["lane"])] = end + (maxf(cfg.jack, 0.25) if m["type"] == "flick" else cfg.jack)
			if m["type"] == "hold":
				has_hold = true
				hold_hand = _hand(int(m["lane"]))
				hold_end = mt + float(m["dur"])
			out.append(m)
	return {"notes": out, "removed": removed, "moved": moved}


static func _num_str(x: float) -> String:
	if x == floorf(x) and absf(x) < 1e15:
		return str(int(x))
	return String.num(x, 6)


## 독립 제약 검사기(JS validateChart). {ok: bool, errors: Array[String]}
## 신뢰할 수 없는 입력(JSON에서 온 채보)도 받는다: lane이 float여도 정수 값이면 허용.
static func validate_chart(chart: Dictionary, duration: float) -> Dictionary:
	var errs: Array[String] = []
	var diff: Variant = chart.get("difficulty")
	if typeof(diff) != TYPE_STRING or not _CFG.has(diff):
		errs.append("unknown difficulty")
		return {"ok": false, "errors": errs}
	var cfg: Cfg = _CFG[diff]
	var raw: Variant = chart.get("notes", [])
	var notes: Array = raw if typeof(raw) == TYPE_ARRAY else []
	var EPS: float = 1e-4
	var nn: int = notes.size()
	var ts: PackedFloat64Array = PackedFloat64Array()
	var lanes: PackedFloat64Array = PackedFloat64Array()
	var durs: PackedFloat64Array = PackedFloat64Array()
	var types: Array[String] = []
	ts.resize(nn)
	lanes.resize(nn)
	durs.resize(nn)
	for i in nn:
		var nv: Variant = notes[i]
		var n: Dictionary = nv if typeof(nv) == TYPE_DICTIONARY else {}
		ts[i] = _num(n.get("t"))
		lanes[i] = _num(n.get("lane"))
		durs[i] = _num(n.get("dur"))
		var ty: Variant = n.get("type")
		types.append(String(ty) if typeof(ty) == TYPE_STRING else "")
	for i in nn:
		var t: float = ts[i]
		var ln: float = lanes[i]
		if i > 0 and t < ts[i - 1]:
			errs.append("unsorted@%d" % i)
		if not (ln >= 0.0 and ln <= 5.0 and floorf(ln) == ln):
			errs.append("lane@%d" % i)
		if types[i] != "tap" and types[i] != "flick" and types[i] != "hold":
			errs.append("type@%d" % i)
		if types[i] == "hold" and not (durs[i] >= 0.4 - EPS and durs[i] <= 4.0 + EPS):
			errs.append("holddur@%d" % i)
		if t < LEAD_IN - EPS:
			errs.append("leadin@%d" % i)
		var d0: float = durs[i] if (is_finite(durs[i]) and durs[i] != 0.0) else 0.0
		if t + d0 > duration + EPS:
			errs.append("pastend@%d" % i)
	# simultaneous groups
	var i2: int = 0
	while i2 < nn:
		var cnt: int = 1
		var j: int = i2 + 1
		while j < nn and absf(ts[j] - ts[i2]) < 0.001:
			cnt += 1
			j += 1
		if cnt > (1 if diff == "easy" else 2):
			errs.append("chordsize@" + _num_str(ts[i2]))
		if cnt == 2 and _hand(int(lanes[i2])) == _hand(int(lanes[i2 + 1])):
			errs.append("chordhand@" + _num_str(ts[i2]))
		i2 = j
	# per-lane gaps
	var last: PackedInt32Array = PackedInt32Array([-1, -1, -1, -1, -1, -1])
	for i in nn:
		var ln: float = lanes[i]
		if not (ln >= 0.0 and ln <= 5.0 and floorf(ln) == ln):
			continue
		var li: int = int(ln)
		var p: int = last[li]
		if p >= 0:
			var gap: float = ts[i] - (ts[p] + (durs[p] if types[p] == "hold" else 0.0))
			if gap < cfg.jack - EPS:
				errs.append("jack@%s lane%d gap%.3f" % [_num_str(ts[i]), li, gap])
			if types[p] == "flick" and ts[i] - ts[p] < 0.25 - EPS:
				errs.append("flickgap@" + _num_str(ts[i]))
		last[li] = i
	# holds: exclusivity, other-hand-only, no overlapping holds
	for i in nn:
		if types[i] != "hold":
			continue
		var end: float = ts[i] + durs[i]
		for j in nn:
			if j == i:
				continue
			if ts[j] < ts[i] - EPS or ts[j] > end + EPS:
				continue
			if lanes[j] == lanes[i]:
				errs.append("holdlane@" + _num_str(ts[j]))
			elif _hand(int(lanes[j])) == _hand(int(lanes[i])):
				errs.append("holdhand@" + _num_str(ts[j]))
			if types[j] == "hold" and ts[j] >= ts[i]:
				errs.append("holdoverlap@" + _num_str(ts[j]))
	return {"ok": errs.is_empty(), "errors": errs}


static func _compute_level(notes: Array, diff: String, active_dur: float) -> int:
	var cfg: Cfg = _CFG[diff]
	if notes.is_empty() or active_dur <= 0.0:
		return cfg.level_lo
	var nn: int = notes.size()
	var avg: float = nn / active_dur
	var nts: PackedFloat64Array = PackedFloat64Array()
	nts.resize(nn)
	for i in nn:
		nts[i] = float((notes[i] as Dictionary)["t"])
	var t0: float = nts[0]
	var t1: float = nts[nn - 1]
	var wins: PackedFloat64Array = PackedFloat64Array()
	var j0: int = 0
	var j1: int = 0
	var t: float = t0
	while t <= t1:
		while j0 < nn and nts[j0] < t:
			j0 += 1
		while j1 < nn and nts[j1] < t + 4.0:
			j1 += 1
		wins.append(float(j1 - j0) / 4.0)
		t += 1.0
	var peak: float = _percentile_of(wins, 0.9) if not wins.is_empty() else avg
	var chords: int = 0
	for i in range(1, nn):
		if nts[i] == nts[i - 1]:
			chords += 1
	var m: float = 0.55 * avg + 0.45 * peak + 1.5 * chords / nn
	var f: float = _clampf((m - cfg.lm_lo) / (cfg.lm_hi - cfg.lm_lo), 0.0, 1.0)
	return int(js_round(cfg.level_lo + (cfg.level_hi - cfg.level_lo) * f))


static func _make_chart_once(diff: String, A: Ana, density: float, seed_val: int) -> Dictionary:
	var cfg: Cfg = _CFG[diff]
	var rng: Rng = Rng.new(seed_val)
	var dur: float = A.active_dur
	var total_target: int = int(maxf(0.0, js_round(density * dur)))
	if not A.cand_cache.has(diff):
		A.cand_cache[diff] = _build_candidates(A, diff)
	var cands: Array = A.cand_cache[diff]
	var E: int = int(js_round(total_target / (1.0 + cfg.chord_frac)))
	var sel: Array = _greedy_select(cands, E, cfg, A.note_start, A.note_end)
	var ev: Array = _make_events(sel)
	var chord_want: int = 0
	if diff != "easy":
		chord_want = maxi(0, total_target - ev.size())
		chord_want = mini(chord_want, int(floorf(cfg.chord_max * ev.size())))
		chord_want = maxi(chord_want, int(js_round(0.5 * cfg.chord_frac * ev.size())))
	var hres: Array = _choose_holds(ev, A, diff, total_target, ev.size() + chord_want)
	var n_hold: int = hres[0]
	var n_chord: int = _choose_chords(ev, cfg, chord_want)
	_choose_flicks(ev, cfg, ev.size() + n_chord, A.grid.T)
	var raw: Array = _assign_lanes(ev, cfg, rng)
	var rep: Dictionary = repair_notes(raw, diff, A.duration)
	var notes: Array = rep["notes"]
	var chart: Dictionary = {"version": 1, "difficulty": diff, "level": _compute_level(notes, diff, dur), "notes": notes}
	var exhausted: bool = sel.size() < E
	return {
		"chart": chart, "density": notes.size() / dur,
		"limited": exhausted, "holdLimited": hres[1], "events": ev.size(), "chords": n_chord, "holds": n_hold,
		"repaired": int(rep["removed"]) + int(rep["moved"]), "candidates": cands.size(),
	}


static func _make_chart(diff: String, A: Ana, seed_val: int) -> Dictionary:
	var cfg: Cfg = _CFG[diff]
	var lo: float = cfg.dens_lo
	var hi: float = cfg.dens_hi
	var target: float = lo + (hi - lo) * (0.2 + 0.6 * A.busy)
	var res: Dictionary = {}
	for attempt in 4:
		res = _make_chart_once(diff, A, target, seed_val)
		var dn: float = res["density"]
		if dn >= lo + 0.03 * (hi - lo) and dn <= hi:
			break
		if dn > hi:
			target *= (hi - 0.05) / dn
			continue
		if res["limited"]:
			break
		var nt: float = target * (lo + 0.12 * (hi - lo)) / maxf(dn, 0.05)
		if nt <= target + 1e-3:
			break
		target = minf(nt, hi * 1.3)
	res["target"] = target
	return res


# ====================================================================== 분석 파이프라인
static func _empty_analysis(duration: float) -> Dictionary:
	var charts: Dictionary = {}
	for d: String in DIFFS:
		charts[d] = {"version": 1, "difficulty": d, "level": (_CFG[d] as Cfg).level_lo, "notes": []}
	return {"bpm": 120.0, "bpmAuto": 120.0, "offset": 0.0, "duration": duration, "previewStart": 0.0, "charts": charts}


## 오디오(모노, -1..1) → Analysis(SPEC.md 2절). 웹 PB.ChartGenCore.analyze와 같은 결과.
## opts: bpm(수동 템포, 40..300의 수만), on_progress: Callable(p: float, label: String),
##       debug: bool(결과에 debug 키 추가), should_cancel: Callable() -> bool (진행률 보고 때마다 확인).
## 취소되면 {}를 돌려준다.
static func analyze(samples: PackedFloat32Array, sample_rate: float, opts: Dictionary = {}) -> Dictionary:
	var ctx: Ctx = Ctx.new()
	var op: Variant = opts.get("on_progress", opts.get("onProgress"))
	if op is Callable:
		ctx.on_progress = op
	var sc: Variant = opts.get("should_cancel")
	if sc is Callable:
		ctx.should_cancel = sc
	var manual: Variant = manual_bpm(opts.get("bpm"))
	if not ctx.emit(0.0, "오디오 준비 중"):
		return {}
	var sr: float = sample_rate if sample_rate != 0.0 and not is_nan(sample_rate) else SR
	var duration: float = samples.size() / sr
	var x: PackedFloat32Array = samples
	if absf(sr - SR) > 0.5:
		x = resample(samples, sr, SR)
		sr = SR
	# normalise level (robust peak)
	var xn: int = x.size()
	var step: int = maxi(1, int(floorf(float(xn) / 400000.0)))
	var abs_vals: PackedFloat64Array = PackedFloat64Array()
	var i: int = 0
	while i < xn:
		abs_vals.append(absf(x[i]))
		i += step
	var peak: float = _percentile_of(abs_vals, 0.9995)
	if not (peak > 1e-6) or duration < 2.0:
		if not ctx.emit(1.0, "완료"):
			return {}
		var empty: Dictionary = _empty_analysis(duration)
		if manual != null:
			empty["bpm"] = js_round(float(manual) * 1000.0) / 1000.0
		return empty
	if absf(peak - 1.0) > 1e-3:
		var g: float = 1.0 / peak
		var y: PackedFloat32Array = PackedFloat32Array()
		y.resize(xn)
		for k in xn:
			y[k] = x[k] * g
		x = y
	if not ctx.emit(0.03, "스펙트럼 분석 중"):
		return {}
	var F: Feat = _stft_features(x, sr, 0.03, 0.55, ctx)
	if F == null or ctx.cancelled:
		return {}
	if not ctx.emit(0.56, "온셋 검출 중"):
		return {}
	var O: OnsetRes = _detect_onsets(F)
	_analyze_sustain(F, O.onsets)
	if not ctx.emit(0.64, "템포 추정 중"):
		return {}
	var auto_tempo: Tempo = _estimate_tempo(F, O)
	var tempo: Tempo = _override_tempo(auto_tempo, F, O, float(manual)) if manual != null else auto_tempo
	if not ctx.emit(0.7, "박자 정렬 중"):
		return {}
	var grid: Grid = _make_grid(tempo, O.onsets, duration)
	grid.bar_phase = _estimate_bar_phase(F, O, grid)

	var note_start: float = maxf(LEAD_IN + 0.001, O.first_active - 0.05)
	var note_end: float = minf(duration - 0.05, O.last_active + 0.1)
	var active_dur: float = maxf(1.0, note_end - note_start)
	# busyness: number of 16th-grid onset slots per second
	var slots: Dictionary = {}
	var ns: int = 0
	var onsets: Array = O.onsets
	for k in onsets.size():
		var on: Onset = onsets[k]
		var q: QRes = grid.quantize(on.t, 4)
		var key: Variant
		if q.is_snapped:
			key = q.m
		else:
			key = "r%d" % k
		if not slots.has(key) and on.t >= note_start:
			slots[key] = 1
			ns += 1
	var rate: float = ns / active_dur
	var busy: float = _clampf((rate - 2.5) / 4.5, 0.0, 1.0)
	var A: Ana = Ana.new()
	A.onsets = onsets
	A.grid = grid
	A.duration = duration
	A.note_start = note_start
	A.note_end = note_end
	A.active_dur = active_dur
	A.busy = busy
	var seed_ints: Array[int] = [onsets.size(), int(js_round(tempo.bpm * 1000.0)), int(js_round(duration * 1000.0))]
	var seed_base: int = _hash_ints(seed_ints)
	var charts: Dictionary = {}
	var info: Dictionary = {}
	for d in DIFFS.size():
		var diff: String = DIFFS[d]
		if not ctx.emit(0.74 + 0.06 * d, "채보 생성 중 (" + String(DIFF_LABEL[diff]) + ")"):
			return {}
		var res: Dictionary = _make_chart(diff, A, (seed_base + (d + 1) * 0x9E3779B1) & _UINT32)
		charts[diff] = res["chart"]
		info[diff] = {
			"density": res["density"], "target": res["target"], "limited": res["limited"], "events": res["events"],
			"chords": res["chords"], "holds": res["holds"], "holdLimited": res["holdLimited"], "repaired": res["repaired"],
			"candidates": res["candidates"],
		}
	if not ctx.emit(0.98, "마무리 중"):
		return {}
	var preview: float = _find_preview_start(F, O.odf, grid, duration)
	var bpm: float = js_round(tempo.bpm * 1000.0) / 1000.0
	var offset: float = grid.beat_time(int(ceilf((0.0 - grid.a) / grid.T - 1e-9)))
	if offset < 0.0:
		offset += grid.T
	var out: Dictionary = {
		"bpm": bpm,
		"bpmAuto": js_round(auto_tempo.bpm * 1000.0) / 1000.0,
		"offset": js_round(offset * 10000.0) / 10000.0,
		"duration": duration,
		"previewStart": preview,
		"charts": charts,
	}
	if bool(opts.get("debug", false)):
		var times: Array = []
		var oinfo: Array = []
		for on: Onset in onsets:
			times.append(on.t)
			oinfo.append(on.to_dict())
		out["debug"] = {
			"onsets": times,
			"onsetInfo": oinfo,
			"tempo": {"bpm": tempo.bpm, "period": tempo.period, "phase": tempo.phase, "candidates": tempo.candidates,
				"rTest": tempo.r_test, "fitCount": tempo.fit_count, "manual": tempo.manual, "autoBpm": auto_tempo.bpm},
			"grid": {"T": grid.T, "a": grid.a, "barPhase": grid.bar_phase, "corrApplied": grid.corr_applied},
			"noteStart": note_start, "noteEnd": note_end, "activeDur": active_dur, "busy": busy, "rate": rate,
			"firstActive": O.first_active, "lastActive": O.last_active, "info": info,
		}
		if bool(opts.get("debug_internal", false)):
			out["debug"]["F"] = {"level": F.level, "cent": F.cent, "fluxB": F.flux_b, "bandE": F.band_e, "bandHz": F.band_hz}
			out["debug"]["odf"] = O.odf
	if not ctx.emit(1.0, "완료"):
		return {}
	return out
