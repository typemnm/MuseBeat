extends RefCounted
## 효과음 합성기 — 웹 js/audio.js의 RECIPES를 그대로 옮긴 순수 함수 모음(노드·autoload 무의존, 스레드에서 호출 가능).
## 오실레이터·노이즈·엔벨로프만으로 만든 맑고 짧은 글래스·벨 계열 톤. 샘플 파일은 쓰지 않는다.
## AudioEngine이 `preload("res://audio/sfx_synth.gd")`로 쓴다.

const NAMES: Array[String] = ["tap", "miss", "uiMove", "flick", "holdStart", "holdEnd", "uiSelect", "uiBack", "start", "rankUp", "result"]

## [길이(초), 최대 진폭] — 웹 RECIPES의 dur/peak
const SPECS: Dictionary = {
	"tap": [0.16, 0.62],
	"flick": [0.32, 0.6],
	"holdStart": [0.3, 0.5],
	"holdEnd": [0.42, 0.55],
	"miss": [0.2, 0.32],
	"uiMove": [0.1, 0.35],
	"uiSelect": [0.45, 0.5],
	"uiBack": [0.4, 0.45],
	"start": [1.4, 0.6],
	"result": [2.4, 0.6],
	"rankUp": [1.3, 0.6],
}

# partials: [배음 비율, 진폭, 감쇠 시간(초)]
const GLASS: Array = [[1.0, 1.0, 0.07], [2.0, 0.32, 0.05], [2.76, 0.22, 0.035], [5.4, 0.07, 0.018]]
const BELL: Array = [[1.0, 1.0, 0.35], [2.0, 0.25, 0.22], [3.0, 0.14, 0.12], [4.2, 0.08, 0.08], [5.43, 0.05, 0.05]]
const SOFT: Array = [[1.0, 1.0, 0.16], [3.0, 0.18, 0.08], [4.2, 0.08, 0.05]]
const LONG: Array = [[1.0, 1.0, 0.9], [2.0, 0.3, 0.6], [3.0, 0.12, 0.35], [4.2, 0.06, 0.2]]


## 이름 하나의 효과음을 sr Hz 모노 float(-peak..peak)로 만든다. 모르는 이름이면 빈 배열.
static func render(sfx_name: String, sr: int) -> PackedFloat32Array:
	if not SPECS.has(sfx_name):
		return PackedFloat32Array()
	var spec: Array = SPECS[sfx_name]
	var dur: float = spec[0]
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(int(ceil(dur * float(sr))))
	var rng: Array[int] = [_seed_for(sfx_name, sr)]   # 웹과 같은 결정적 노이즈 수열
	match sfx_name:
		"tap":
			_bell(out, sr, 0.0, 1318.5, 1.0, GLASS, 0.0012)
			_noise_burst(out, sr, 0.0, 0.25, 0.0018, true, rng)
		"flick":
			_chirp(out, sr, 0.0, 1050.0, 2900.0, 0.09, 0.8, 0.05, 0.25)
			_noise_burst(out, sr, 0.0, 0.18, 0.04, true, rng)
			_bell(out, sr, 0.05, 2637.0, 0.35, GLASS, 0.002)
			_shimmer(out, sr, [[0.031, 0.22], [0.057, 0.14]])
		"holdStart":
			_bell(out, sr, 0.0, 987.77, 1.0, SOFT, 0.003)
			_bell(out, sr, 0.0, 1975.5, 0.3, GLASS, 0.002)
		"holdEnd":
			_bell(out, sr, 0.0, 1318.5, 0.8, SOFT, 0.002)
			_bell(out, sr, 0.045, 1975.5, 0.8, SOFT, 0.002)
			_shimmer(out, sr, [[0.037, 0.2], [0.061, 0.12]])
		"miss":
			_chirp(out, sr, 0.0, 330.0, 170.0, 0.08, 1.0, 0.04, 0.0)
			_noise_burst(out, sr, 0.0, 0.3, 0.025, false, rng)
		"uiMove":
			_bell(out, sr, 0.0, 2093.0, 1.0, [[1.0, 1.0, 0.025], [2.76, 0.2, 0.012]], 0.001)
		"uiSelect":
			_bell(out, sr, 0.0, 1318.5, 0.9, SOFT, 0.002)
			_bell(out, sr, 0.06, 1975.5, 1.0, SOFT, 0.002)
			_shimmer(out, sr, [[0.043, 0.22], [0.071, 0.14]])
		"uiBack":
			_bell(out, sr, 0.0, 1567.98, 0.9, SOFT, 0.002)
			_bell(out, sr, 0.06, 1046.5, 1.0, SOFT, 0.002)
			_shimmer(out, sr, [[0.043, 0.18]])
		"start":
			var ns: Array[float] = [1046.5, 1318.5, 1567.98, 2093.0, 2637.0]
			for i in ns.size():
				_bell(out, sr, float(i) * 0.065, ns[i], 0.75 + float(i) * 0.05, BELL, 0.002)
			_noise_burst(out, sr, 0.3, 0.05, 0.25, true, rng)
			_shimmer(out, sr, [[0.047, 0.3], [0.083, 0.2], [0.131, 0.12]])
		"result":
			var ns2: Array[float] = [523.25, 659.25, 783.99, 1046.5, 1318.5]
			for i in ns2.size():
				_bell(out, sr, float(i) * 0.03, ns2[i], 0.6, LONG, 0.02)
			_shimmer(out, sr, [[0.053, 0.28], [0.097, 0.18], [0.151, 0.1]])
		"rankUp":
			var ns3: Array[float] = [1567.98, 1975.5, 2349.3, 2637.0, 3136.0, 3951.0]
			for i in ns3.size():
				_bell(out, sr, float(i) * 0.042, ns3[i], 0.7, BELL, 0.0015)
			for k in 6:
				_noise_burst(out, sr, 0.25 + float(k) * 0.07, 0.06, 0.01, true, rng)
			_shimmer(out, sr, [[0.041, 0.3], [0.077, 0.2], [0.113, 0.12]])
	_fade_tail(out, sr, minf(0.04, dur * 0.25))
	_normalize(out, float(spec[1]))
	return out


## 오프셋 측정용 클릭 트랙(웹 설정 화면의 scheduleClick과 같은 소리: 사인 1318.5 Hz, 강박 1760 Hz,
## 2 ms 상승 뒤 70 ms에 -60 dB까지 지수 감쇠, 90 ms에서 끝). k번째 클릭은 정확히 round(k·60/bpm·sr) 샘플에서 시작.
static func render_clicks(bpm: float, count: int, accent_every: int, sr: int) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	if not (bpm > 0.0) or count <= 0:
		return out
	var beat: float = 60.0 / bpm
	var tail: float = 0.25
	out.resize(int(ceil((float(count - 1) * beat + tail) * float(sr))))
	var n_click: int = int(0.09 * float(sr))
	var att: float = 0.002
	var k_dec: float = log(0.001 / 0.5) / (0.07 - att)   # 지수 감쇠 계수(70 ms에 0.001)
	for k in count:
		var i0: int = int(round(float(k) * beat * float(sr)))
		var accent: bool = accent_every > 0 and k % accent_every == 0
		var f: float = 1760.0 if accent else 1318.5
		var w: float = TAU * f / float(sr)
		for i in n_click:
			var j: int = i0 + i
			if j >= out.size():
				break
			var t: float = float(i) / float(sr)
			var g: float
			if t < att:
				g = 0.5 * t / att
			else:
				g = 0.5 * exp(k_dec * (t - att))
			if t > 0.085:
				g *= maxf(0.0, (0.09 - t) / 0.005)   # 마지막 5 ms는 0으로(끊김 잡음 방지)
			out[j] += sin(w * float(i)) * g
	return out


## 모노 float(-1..1)를 16비트 PCM AudioStreamWAV로 만든다.
static func to_wav(samples: PackedFloat32Array, sr: int) -> AudioStreamWAV:
	var n: int = samples.size()
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(n * 2)
	for i in n:
		bytes.encode_s16(i * 2, int(round(clampf(samples[i], -1.0, 1.0) * 32767.0)))
	var w: AudioStreamWAV = AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = sr
	w.stereo = false
	w.data = bytes
	return w


# ---------------------------------------------------------------- 합성 부품(웹 audio.js와 같은 수식)

## 웹은 노이즈 난수열 하나를 RECIPES 순서대로 이어 쓴다. 어떤 순서로 만들어도 웹과 같은 소리가 나도록
## 앞선 효과음들이 쓴 난수 개수만큼 건너뛴 씨앗을 돌려준다.
const _WEB_ORDER: Array[String] = ["tap", "flick", "holdStart", "holdEnd", "miss", "uiMove", "uiSelect", "uiBack", "start", "result", "rankUp"]
const _NOISE: Dictionary = {   # 이름 → [[시작 초, 감쇠 초], …]
	"tap": [[0.0, 0.0018]],
	"flick": [[0.0, 0.04]],
	"miss": [[0.0, 0.025]],
	"start": [[0.3, 0.25]],
	"rankUp": [[0.25, 0.01], [0.32, 0.01], [0.39, 0.01], [0.46, 0.01], [0.53, 0.01], [0.6, 0.01]],
}


static func _seed_for(sfx_name: String, sr: int) -> int:
	var st: int = 0x2f6b1a3d
	for nm: String in _WEB_ORDER:
		if nm == sfx_name:
			break
		if not _NOISE.has(nm):
			continue
		var length: int = int(ceil(float(SPECS[nm][0]) * float(sr)))
		for b: Array in _NOISE[nm]:
			var n: int = mini(length - int(floor(float(b[0]) * float(sr))), int(ceil(float(b[1]) * 8.0 * float(sr))))
			for i in n:
				st ^= (st << 13) & 0xFFFFFFFF
				st ^= st >> 17
				st ^= (st << 5) & 0xFFFFFFFF
	return st


static func _bell(out: PackedFloat32Array, sr: int, at: float, f: float, amp: float, partials: Array, attack: float) -> void:
	var n: int = out.size()
	var i0: int = int(floor(at * float(sr)))
	var fsr: float = float(sr)
	for pr: Array in partials:
		var fr: float = f * float(pr[0])
		var a: float = amp * float(pr[1])
		var dec: float = pr[2]
		if fr > fsr * 0.45:
			continue
		var w: float = TAU * fr / fsr
		var kd: float = exp(-1.0 / (dec * fsr))
		var env: float = 1.0
		var max_len: int = mini(n - i0, int(ceil(dec * 9.0 * fsr)))
		var att_len: int = int(ceil(attack * fsr))
		# sin(w·i)를 점화식 s[i] = 2cos(w)·s[i-1] − s[i-2]로 계산(샘플마다 삼각함수를 부르지 않는다)
		var c2: float = 2.0 * cos(w)
		var prev1: float = -sin(w)          # sin(w·(-1))
		var prev2: float = -sin(2.0 * w)    # sin(w·(-2))
		for i in max_len:
			var s: float = c2 * prev1 - prev2
			prev2 = prev1
			prev1 = s
			var att: float = float(i) / (attack * fsr) if i < att_len else 1.0
			out[i0 + i] += s * a * env * att
			env *= kd


static func _noise_burst(out: PackedFloat32Array, sr: int, at: float, amp: float, decay: float, hp: bool, rng: Array[int]) -> void:
	var fsr: float = float(sr)
	var i0: int = int(floor(at * fsr))
	var n: int = mini(out.size() - i0, int(ceil(decay * 8.0 * fsr)))
	var kd: float = exp(-1.0 / (decay * fsr))
	var env: float = 1.0
	var prev: float = 0.0
	var lp: float = 0.0
	var st: int = rng[0]
	for i in n:
		# xorshift32 — 웹 rnd()와 같은 수열
		st ^= (st << 13) & 0xFFFFFFFF
		st ^= st >> 17
		st ^= (st << 5) & 0xFFFFFFFF
		var x: float = float(st) / 4294967296.0 * 2.0 - 1.0
		var y: float
		if hp:
			y = x - prev
			prev = x
		else:
			lp += (x - lp) * 0.08
			y = lp * 3.0
		out[i0 + i] += y * amp * env
		env *= kd
	rng[0] = st


static func _chirp(out: PackedFloat32Array, sr: int, at: float, f0: float, f1: float, sweep: float, amp: float, decay: float, harm: float) -> void:
	var fsr: float = float(sr)
	var i0: int = int(floor(at * fsr))
	var n: int = mini(out.size() - i0, int(ceil((sweep + decay * 6.0) * fsr)))
	var ph: float = 0.0
	var ph2: float = 0.0
	for i in n:
		var t: float = float(i) / fsr
		var k: float = minf(1.0, t / sweep)
		var f: float = f0 * pow(f1 / f0, k)
		ph += TAU * f / fsr
		ph2 += TAU * f * 2.01 / fsr
		var env: float = (t / 0.003 if t < 0.003 else 1.0) * exp(-maxf(0.0, t - sweep * 0.5) / decay)
		out[i0 + i] += (sin(ph) + sin(ph2) * harm) * amp * env


## 짧은 다중 탭 에코 — "유리방" 질감
static func _shimmer(out: PackedFloat32Array, sr: int, taps: Array) -> void:
	var src: PackedFloat32Array = out.duplicate()
	var n: int = out.size()
	for tap: Array in taps:
		var d: int = int(floor(float(tap[0]) * float(sr)))
		var g: float = tap[1]
		for i in range(d, n):
			out[i] += src[i - d] * g


static func _fade_tail(out: PackedFloat32Array, sr: int, sec: float) -> void:
	var n: int = mini(out.size(), int(floor(sec * float(sr))))
	var last: int = out.size() - 1
	for i in n:
		out[last - i] *= float(i) / float(n)


static func _normalize(out: PackedFloat32Array, peak: float) -> void:
	var m: float = 0.0
	for v: float in out:
		m = maxf(m, absf(v))
	if m > 0.0:
		var g: float = peak / m
		for j in out.size():
			out[j] *= g
