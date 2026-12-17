extends RefCounted
## 웹 버전(V8, Node 22)의 Math.log / exp / pow / sin / cos와 비트 단위까지 같은 결과를 내는 구현.
## V8 src/base/ieee754.cc(FreeBSD msun/fdlibm 계열)를 그대로 옮겼다. Godot의 log/exp/pow/sin/cos는
## 시스템 libm(glibc)을 불러 마지막 자리(ulp)가 자주 달라지므로, 채보 생성기가 웹과 같은 채보를
## 내려면 이 함수들을 써야 한다. (sqrt는 IEEE 754가 정확한 반올림을 요구하므로 내장 함수와 같다.)
##
## V8 pow는 fdlibm과 한 군데가 다르다: r = z*t1 / ((t1 - 2) - (w + z*w)). 그대로 따른다.
## 비트 조작은 PackedByteArray로 한다(느리므로 이 함수들은 내부 반복문이 아닌 곳에서만 쓴다).
## 순수 정적 함수만 있어 여러 스레드에서 동시에 불러도 안전하다.


# 상수는 전부 비트 패턴으로 만든다. Godot의 실수 리터럴·JSON 파서는 긴 소수를 정확히 반올림하지 못해
# 마지막 자리가 틀어질 수 있다(4.7에서 확인).
static var _LN2_HI: float = _words(0x3FE62E42, 0xFEE00000)  # 0.6931471803691238
static var _LN2_LO: float = _words(0x3DEA39EF, 0x35793C76)  # 1.9082149292705877e-10
static var _TWO54: float = _words(0x43500000, 0x00000000)  # 18014398509481984
static var _LG1: float = _words(0x3FE55555, 0x55555593)  # 0.6666666666666735
static var _LG2: float = _words(0x3FD99999, 0x9997FA04)  # 0.3999999999940942
static var _LG3: float = _words(0x3FD24924, 0x94229359)  # 0.2857142874366239
static var _LG4: float = _words(0x3FCC71C5, 0x1D8E78AF)  # 0.22222198432149784
static var _LG5: float = _words(0x3FC74664, 0x96CB03DE)  # 0.1818357216161805
static var _LG6: float = _words(0x3FC39A09, 0xD078C69F)  # 0.15313837699209373
static var _LG7: float = _words(0x3FC2F112, 0xDF3E5244)  # 0.14798198605116586
static var _THIRD_LOG: float = _words(0x3FD55555, 0x55555555)  # 0.3333333333333333
static var _O_THRESHOLD: float = _words(0x40862E42, 0xFEFA39EF)  # 709.782712893384
static var _U_THRESHOLD: float = _words(0xC0874910, 0xD52D3051)  # -745.1332191019411
static var _INVLN2: float = _words(0x3FF71547, 0x652B82FE)  # 1.4426950408889634
static var _P1: float = _words(0x3FC55555, 0x5555553E)  # 0.16666666666666602
static var _P2: float = _words(0xBF66C16C, 0x16BEBD93)  # -0.0027777777777015593
static var _P3: float = _words(0x3F11566A, 0xAF25DE2C)  # 0.00006613756321437934
static var _P4: float = _words(0xBEBBBD41, 0xC5D26BF1)  # -0.0000016533902205465252
static var _P5: float = _words(0x3E663769, 0x72BEA4D0)  # 4.1381367970572385e-8
static var _E: float = _words(0x4005BF0A, 0x8B145769)  # 2.718281828459045
static var _TWOM1000: float = _words(0x01700000, 0x00000000)  # 9.332636185032189e-302
static var _TWO1023: float = _words(0x7FE00000, 0x00000000)  # 8.98846567431158e+307
static var _DP_H1: float = _words(0x3FE2B803, 0x40000000)  # 0.5849624872207642
static var _DP_L1: float = _words(0x3E4CFDEB, 0x43CFD006)  # 1.350039202129749e-8
static var _TWO53: float = _words(0x43400000, 0x00000000)  # 9007199254740992
static var _HUGE: float = _words(0x7E37E43C, 0x8800759C)  # 1e+300
static var _TINY: float = _words(0x01A56E1F, 0xC2F8F359)  # 1e-300
static var _L1: float = _words(0x3FE33333, 0x33333303)  # 0.5999999999999946
static var _L2: float = _words(0x3FDB6DB6, 0xDB6FABFF)  # 0.4285714285785502
static var _L3: float = _words(0x3FD55555, 0x518F264D)  # 0.33333332981837743
static var _L4: float = _words(0x3FD17460, 0xA91D4101)  # 0.272728123808534
static var _L5: float = _words(0x3FCD864A, 0x93C9DB65)  # 0.23066074577556175
static var _L6: float = _words(0x3FCA7E28, 0x4A454EEF)  # 0.20697501780033842
static var _LG2X: float = _words(0x3FE62E42, 0xFEFA39EF)  # 0.6931471805599453
static var _LG2_H: float = _words(0x3FE62E43, 0x00000000)  # 0.6931471824645996
static var _LG2_L: float = _words(0xBE205C61, 0x0CA86C39)  # -1.904654299957768e-9
static var _OVT: float = _words(0x3C971547, 0x652B82FE)  # 8.008566259537294e-17
static var _CP: float = _words(0x3FEEC709, 0xDC3A03FD)  # 0.9617966939259756
static var _CP_H: float = _words(0x3FEEC709, 0xE0000000)  # 0.9617967009544373
static var _CP_L: float = _words(0xBE3E2FE0, 0x145B01F5)  # -7.028461650952758e-9
static var _IVLN2: float = _words(0x3FF71547, 0x652B82FE)  # 1.4426950408889634
static var _IVLN2_H: float = _words(0x3FF71547, 0x60000000)  # 1.4426950216293335
static var _IVLN2_L: float = _words(0x3E54AE0B, 0xF85DDF44)  # 1.9259629911266175e-8
static var _THIRD_POW: float = _words(0x3FD55555, 0x55555555)  # 0.3333333333333333
static var _S1: float = _words(0xBFC55555, 0x55555549)  # -0.16666666666666632
static var _S2: float = _words(0x3F811111, 0x1110F8A6)  # 0.00833333333332249
static var _S3: float = _words(0xBF2A01A0, 0x19C161D5)  # -0.0001984126982985795
static var _S4: float = _words(0x3EC71DE3, 0x57B1FE7D)  # 0.0000027557313707070068
static var _S5: float = _words(0xBE5AE5E6, 0x8A2B9CEB)  # -2.5050760253406863e-8
static var _S6: float = _words(0x3DE5D93A, 0x5ACFD57C)  # 1.58969099521155e-10
static var _C1: float = _words(0x3FA55555, 0x5555554C)  # 0.0416666666666666
static var _C2: float = _words(0xBF56C16C, 0x16C15177)  # -0.001388888888887411
static var _C3: float = _words(0x3EFA01A0, 0x19CB1590)  # 0.00002480158728947673
static var _C4: float = _words(0xBE927E4F, 0x809C52AD)  # -2.7557314351390663e-7
static var _C5: float = _words(0x3E21EE9E, 0xBDB4B1C4)  # 2.087572321298175e-9
static var _C6: float = _words(0xBDA8FAE9, 0xBE8838D4)  # -1.1359647557788195e-11
static var _INVPIO2: float = _words(0x3FE45F30, 0x6DC9C883)  # 0.6366197723675814
static var _PIO2_1: float = _words(0x3FF921FB, 0x54400000)  # 1.5707963267341256
static var _PIO2_1T: float = _words(0x3DD0B461, 0x1A626331)  # 6.077100506506192e-11
static var _PIO2_2: float = _words(0x3DD0B461, 0x1A600000)  # 6.077100506303966e-11
static var _PIO2_2T: float = _words(0x3BA3198A, 0x2E037073)  # 2.0222662487959506e-21
static var _PIO2_3: float = _words(0x3BA3198A, 0x2E000000)  # 2.0222662487111665e-21
static var _PIO2_3T: float = _words(0x397B839A, 0x252049C1)  # 8.4784276603689e-32
static var LN2: float = _words(0x3FE62E42, 0xFEFA39EF)  # 0.6931471805599453
static var LN10: float = _words(0x40026BB1, 0xBBB55516)  # 2.302585092994046


# ---------------------------------------------------------------- 비트 도우미
static func _hi(x: float) -> int:          # signed int32 (C의 int hx)
	var b: PackedByteArray = PackedByteArray()
	b.resize(8)
	b.encode_double(0, x)
	return b.decode_s32(4)


static func _lo(x: float) -> int:          # unsigned 32
	var b: PackedByteArray = PackedByteArray()
	b.resize(8)
	b.encode_double(0, x)
	return b.decode_u32(0)


static func _words(hi: int, lo: int) -> float:
	var b: PackedByteArray = PackedByteArray()
	b.resize(8)
	b.encode_u32(0, lo & 0xFFFFFFFF)
	b.encode_u32(4, hi & 0xFFFFFFFF)
	return b.decode_double(0)


static func _set_hi(x: float, hi: int) -> float:
	var b: PackedByteArray = PackedByteArray()
	b.resize(8)
	b.encode_double(0, x)
	b.encode_u32(4, hi & 0xFFFFFFFF)
	return b.decode_double(0)


static func _set_lo(x: float, lo: int) -> float:
	var b: PackedByteArray = PackedByteArray()
	b.resize(8)
	b.encode_double(0, x)
	b.encode_u32(0, lo & 0xFFFFFFFF)
	return b.decode_double(0)


## JS Math.round: 가장 가까운 정수, 정확히 .5면 +무한대 쪽(GDScript round()는 0에서 먼 쪽).
static func js_round(x: float) -> float:
	var r: float = floorf(x)
	if x - r >= 0.5:
		r += 1.0
	return r


# ---------------------------------------------------------------- log


static func js_log(x_in: float) -> float:
	var x: float = x_in
	var hx: int = _hi(x)
	var lx: int = _lo(x)
	var k: int = 0
	if hx < 0x00100000:
		if ((hx & 0x7fffffff) | lx) == 0:
			return -INF
		if hx < 0:
			return NAN
		k -= 54
		x *= _TWO54
		hx = _hi(x)
	if hx >= 0x7ff00000:
		return x + x
	k += (hx >> 20) - 1023
	hx &= 0x000fffff
	var i: int = (hx + 0x95f64) & 0x100000
	x = _set_hi(x, hx | (i ^ 0x3ff00000))
	k += (i >> 20)
	var f: float = x - 1.0
	var dk: float
	var r: float
	if (0x000fffff & (2 + hx)) < 3:
		if f == 0.0:
			if k == 0:
				return 0.0
			dk = float(k)
			return dk * _LN2_HI + dk * _LN2_LO
		r = f * f * (0.5 - _THIRD_LOG * f)
		if k == 0:
			return f - r
		dk = float(k)
		return dk * _LN2_HI - ((r - dk * _LN2_LO) - f)
	var s: float = f / (2.0 + f)
	dk = float(k)
	var z: float = s * s
	i = hx - 0x6147a
	var w: float = z * z
	var j: int = 0x6b851 - hx
	var t1: float = w * (_LG2 + w * (_LG4 + w * _LG6))
	var t2: float = z * (_LG1 + w * (_LG3 + w * (_LG5 + w * _LG7)))
	i |= j
	r = t2 + t1
	if i > 0:
		var hfsq: float = 0.5 * f * f
		if k == 0:
			return f - (hfsq - s * (hfsq + r))
		return dk * _LN2_HI - ((hfsq - (s * (hfsq + r) + dk * _LN2_LO)) - f)
	if k == 0:
		return f - s * (f - r)
	return dk * _LN2_HI - ((s * (f - r) - dk * _LN2_LO) - f)


# ---------------------------------------------------------------- exp


static func js_exp(x_in: float) -> float:
	var x: float = x_in
	var hx: int = _hi(x) & 0xFFFFFFFF
	var xsb: int = (hx >> 31) & 1
	hx &= 0x7fffffff
	var hi: float = 0.0
	var lo: float = 0.0
	var k: int = 0
	var t: float
	if hx >= 0x40862E42:
		if hx >= 0x7ff00000:
			if ((hx & 0xfffff) | _lo(x)) != 0:
				return x + x
			return x if xsb == 0 else 0.0
		if x > _O_THRESHOLD:
			return INF
		if x < _U_THRESHOLD:
			return 0.0
	if hx > 0x3fd62e42:
		if hx < 0x3FF0A2B2:
			if x == 1.0:
				return _E
			if xsb == 0:
				hi = x - _LN2_HI
				lo = _LN2_LO
			else:
				hi = x - (-_LN2_HI)
				lo = -_LN2_LO
			k = 1 - xsb - xsb
		else:
			k = int(_INVLN2 * x + (0.5 if xsb == 0 else -0.5))
			t = float(k)
			hi = x - t * _LN2_HI
			lo = t * _LN2_LO
		x = hi - lo
	elif hx < 0x3e300000:
		return 1.0 + x
	else:
		k = 0
	t = x * x
	var twopk: float
	if k >= -1021:
		twopk = _words(0x3ff00000 + (k << 20), 0)
	else:
		twopk = _words(0x3ff00000 + ((k + 1000) << 20), 0)
	var c: float = x - t * (_P1 + t * (_P2 + t * (_P3 + t * (_P4 + t * _P5))))
	if k == 0:
		return 1.0 - ((x * c) / (c - 2.0) - x)
	var y: float = 1.0 - ((lo - (x * c) / (2.0 - c)) - hi)
	if k >= -1021:
		if k == 1024:
			return y * 2.0 * _TWO1023
		return y * twopk
	return y * twopk * _TWOM1000


# ---------------------------------------------------------------- pow (V8 변형)


static func js_pow(x: float, y: float) -> float:
	# JS 쪽 특수값(NaN 지수, ±1 ** ±Infinity)
	if is_nan(y):
		return NAN
	if is_inf(y) and (x == 1.0 or x == -1.0):
		return NAN
	var hx: int = _hi(x)
	var lx: int = _lo(x)
	var hy: int = _hi(y)
	var ly: int = _lo(y)
	var ix: int = hx & 0x7fffffff
	var iy: int = hy & 0x7fffffff
	if (iy | ly) == 0:
		return 1.0
	if ix > 0x7ff00000 or (ix == 0x7ff00000 and lx != 0) or iy > 0x7ff00000 or (iy == 0x7ff00000 and ly != 0):
		return x + y
	var yisint: int = 0
	var k: int
	var j: int
	if hx < 0:
		if iy >= 0x43400000:
			yisint = 2
		elif iy >= 0x3ff00000:
			k = (iy >> 20) - 0x3ff
			if k > 20:
				j = ly >> (52 - k)
				if ((j << (52 - k)) & 0xFFFFFFFF) == ly:
					yisint = 2 - (j & 1)
			elif ly == 0:
				j = iy >> (20 - k)
				if (j << (20 - k)) == iy:
					yisint = 2 - (j & 1)
	if ly == 0:
		if iy == 0x7ff00000:
			if ((ix - 0x3ff00000) | lx) == 0:
				return y - y
			elif ix >= 0x3ff00000:
				return y if hy >= 0 else 0.0
			else:
				return -y if hy < 0 else 0.0
		if iy == 0x3ff00000:
			if hy < 0:
				return 1.0 / x
			return x
		if hy == 0x40000000:
			return x * x
		if hy == 0x3fe00000:
			if hx >= 0:
				return sqrt(x)
	var ax: float = absf(x)
	var z: float
	if lx == 0:
		if ix == 0x7ff00000 or ix == 0 or ix == 0x3ff00000:
			z = ax
			if hy < 0:
				z = 1.0 / z
			if hx < 0:
				if ((ix - 0x3ff00000) | yisint) == 0:
					z = NAN
				elif yisint == 1:
					z = -z
			return z
	var n: int = (hx >> 31) + 1
	if (n | yisint) == 0:
		return NAN
	var s: float = 1.0
	if (n | (yisint - 1)) == 0:
		s = -1.0
	var t1: float
	var t2: float
	var t: float
	var u: float
	var v: float
	var w: float
	var r: float
	if iy > 0x41e00000:
		if iy > 0x43f00000:
			if ix <= 0x3fefffff:
				return _HUGE * _HUGE if hy < 0 else _TINY * _TINY
			if ix >= 0x3ff00000:
				return _HUGE * _HUGE if hy > 0 else _TINY * _TINY
		if ix < 0x3fefffff:
			return s * _HUGE * _HUGE if hy < 0 else s * _TINY * _TINY
		if ix > 0x3ff00000:
			return s * _HUGE * _HUGE if hy > 0 else s * _TINY * _TINY
		t = ax - 1.0
		w = (t * t) * (0.5 - t * (_THIRD_POW - t * 0.25))
		u = _IVLN2_H * t
		v = t * _IVLN2_L - w * _IVLN2
		t1 = _set_lo(u + v, 0)
		t2 = v - (t1 - u)
	else:
		n = 0
		if ix < 0x00100000:
			ax *= _TWO53
			n -= 53
			ix = _hi(ax)
		n += (ix >> 20) - 0x3ff
		j = ix & 0x000fffff
		ix = j | 0x3ff00000
		if j <= 0x3988E:
			k = 0
		elif j < 0xBB67A:
			k = 1
		else:
			k = 0
			n += 1
			ix -= 0x00100000
		ax = _set_hi(ax, ix)
		var bpk: float = 1.5 if k == 1 else 1.0
		var dp_h: float = _DP_H1 if k == 1 else 0.0
		var dp_l: float = _DP_L1 if k == 1 else 0.0
		u = ax - bpk
		v = 1.0 / (ax + bpk)
		var ss: float = u * v
		var s_h: float = _set_lo(ss, 0)
		var t_h: float = _words(((ix >> 1) | 0x20000000) + 0x00080000 + (k << 18), 0)
		var t_l: float = ax - (t_h - bpk)
		var s_l: float = v * ((u - s_h * t_h) - s_h * t_l)
		var s2: float = ss * ss
		r = s2 * s2 * (_L1 + s2 * (_L2 + s2 * (_L3 + s2 * (_L4 + s2 * (_L5 + s2 * _L6)))))
		r += s_l * (s_h + ss)
		s2 = s_h * s_h
		t_h = _set_lo(3.0 + s2 + r, 0)
		t_l = r - ((t_h - 3.0) - s2)
		u = s_h * t_h
		v = s_l * t_h + t_l * ss
		var p_h0: float = _set_lo(u + v, 0)
		var p_l0: float = v - (p_h0 - u)
		var z_h: float = _CP_H * p_h0
		var z_l: float = _CP_L * p_h0 + p_l0 * _CP + dp_l
		t = float(n)
		t1 = _set_lo((((z_h + z_l) + dp_h) + t), 0)
		t2 = z_l - (((t1 - t) - dp_h) - z_h)
	var y1: float = _set_lo(y, 0)
	var p_l: float = (y - y1) * t1 + y * t2
	var p_h: float = y1 * t1
	z = p_l + p_h
	j = _hi(z)
	var i: int = _lo(z)
	if j >= 0x40900000:
		if ((j - 0x40900000) | i) != 0:
			return s * _HUGE * _HUGE
		if p_l + _OVT > z - p_h:
			return s * _HUGE * _HUGE
	elif (j & 0x7fffffff) >= 0x4090cc00:
		if (((j - 0xc090cc00) & 0xFFFFFFFF) | i) != 0:
			return s * _TINY * _TINY
		if p_l <= z - p_h:
			return s * _TINY * _TINY
	i = j & 0x7fffffff
	k = (i >> 20) - 0x3ff
	n = 0
	if i > 0x3fe00000:
		n = j + (0x00100000 >> (k + 1))
		k = ((n & 0x7fffffff) >> 20) - 0x3ff
		t = _words(n & ~(0x000fffff >> k), 0)
		n = ((n & 0x000fffff) | 0x00100000) >> (20 - k)
		if j < 0:
			n = -n
		p_h -= t
	t = _set_lo(p_l + p_h, 0)
	u = t * _LG2_H
	v = (p_l - (t - p_h)) * _LG2X + t * _LG2_L
	z = u + v
	w = v - (z - u)
	t = z * z
	t1 = z - t * (_P1 + t * (_P2 + t * (_P3 + t * (_P4 + t * _P5))))
	r = (z * t1) / ((t1 - 2.0) - (w + z * w))      # V8: fdlibm과 다른 괄호
	z = 1.0 - (r - z)
	j = _hi(z)
	j += n << 20
	if (j >> 20) <= 0:
		return s * _scalbn(z, n)
	z = _set_hi(z, _hi(z) + (n << 20))
	return s * z


static func _scalbn(x: float, n: int) -> float:
	# 결과가 비정규수일 때만 쓰인다(채보 생성기에서는 닿지 않음). 2의 거듭제곱 곱으로 처리.
	var r: float = x
	var m: int = n
	while m > 1000:
		r *= _words(0x3ff00000 + (1000 << 20), 0)
		m -= 1000
	while m < -1000:
		r *= _words(0x3ff00000 - 1000 * 1048576, 0)
		m += 1000
	if m >= -1022:
		return r * _words(0x3ff00000 + (m << 20), 0)
	return r * _words(0x3ff00000 + ((m + 60) << 20), 0) * _words(0x3ff00000 - 60 * 1048576, 0)


# ---------------------------------------------------------------- sin / cos
const _NPIO2_HW: Array[int] = [
	0x3FF921FB, 0x400921FB, 0x4012D97C, 0x401921FB, 0x401F6A7A, 0x4022D97C,
	0x4025FDBB, 0x402921FB, 0x402C463A, 0x402F6A7A, 0x4031475C, 0x4032D97C,
	0x40346B9C, 0x4035FDBB, 0x40378FDB, 0x403921FB, 0x403AB41B, 0x403C463A,
	0x403DD85A, 0x403F6A7A, 0x40407E4C, 0x4041475C, 0x4042106C, 0x4042D97C,
	0x4043A28C, 0x40446B9C, 0x404534AC, 0x4045FDBB, 0x4046C6CB, 0x40478FDB,
	0x404858EB, 0x404921FB,
]


static func _k_sin(x: float, y: float, iy: int) -> float:
	var ix: int = _hi(x) & 0x7fffffff
	if ix < 0x3e400000:
		if int(x) == 0:
			return x
	var z: float = x * x
	var v: float = z * x
	var r: float = _S2 + z * (_S3 + z * (_S4 + z * (_S5 + z * _S6)))
	if iy == 0:
		return x + v * (_S1 + z * r)
	return x - ((z * (0.5 * y - v * r) - y) - v * _S1)


static func _k_cos(x: float, y: float) -> float:
	var ix: int = _hi(x) & 0x7fffffff
	if ix < 0x3e400000:
		if int(x) == 0:
			return 1.0
	var z: float = x * x
	var r: float = z * (_C1 + z * (_C2 + z * (_C3 + z * (_C4 + z * (_C5 + z * _C6)))))
	if ix < 0x3FD33333:
		return 1.0 - (0.5 * z - (z * r - x * y))
	var qx: float
	if ix > 0x3FE90000:
		qx = 0.28125
	else:
		qx = _words(ix - 0x00200000, 0)
	var iz: float = 0.5 * z - qx
	var a: float = 1.0 - qx
	return a - (iz - (z * r - x * y))


## [n, y0, y1]. |x| <= 2^19*(pi/2)까지만(더 큰 인수는 채보 생성기에서 쓰지 않는다).
static func _rem_pio2(x: float) -> PackedFloat64Array:
	var hx: int = _hi(x)
	var ix: int = hx & 0x7fffffff
	var z: float
	var y0: float
	var y1: float
	if ix <= 0x3FE921FB:
		return PackedFloat64Array([0.0, x, 0.0])
	if ix < 0x4002D97C:
		if hx > 0:
			z = x - _PIO2_1
			if ix != 0x3FF921FB:
				y0 = z - _PIO2_1T
				y1 = (z - y0) - _PIO2_1T
			else:
				z -= _PIO2_2
				y0 = z - _PIO2_2T
				y1 = (z - y0) - _PIO2_2T
			return PackedFloat64Array([1.0, y0, y1])
		z = x + _PIO2_1
		if ix != 0x3FF921FB:
			y0 = z + _PIO2_1T
			y1 = (z - y0) + _PIO2_1T
		else:
			z += _PIO2_2
			y0 = z + _PIO2_2T
			y1 = (z - y0) + _PIO2_2T
		return PackedFloat64Array([-1.0, y0, y1])
	if ix <= 0x413921FB:
		var t: float = absf(x)
		var n: int = int(t * _INVPIO2 + 0.5)
		var fn: float = float(n)
		var r: float = t - fn * _PIO2_1
		var w: float = fn * _PIO2_1T
		if n < 32 and ix != _NPIO2_HW[n - 1]:
			y0 = r - w
		else:
			var j: int = ix >> 20
			y0 = r - w
			var i: int = j - ((_hi(y0) >> 20) & 0x7ff)
			if i > 16:
				t = r
				w = fn * _PIO2_2
				r = t - w
				w = fn * _PIO2_2T - ((t - r) - w)
				y0 = r - w
				i = j - ((_hi(y0) >> 20) & 0x7ff)
				if i > 49:
					t = r
					w = fn * _PIO2_3
					r = t - w
					w = fn * _PIO2_3T - ((t - r) - w)
					y0 = r - w
		y1 = (r - y0) - w
		if hx < 0:
			return PackedFloat64Array([float(-n), -y0, -y1])
		return PackedFloat64Array([float(n), y0, y1])
	push_error("js_math: 인수가 너무 큽니다 (%s)" % x)
	return PackedFloat64Array([0.0, NAN, NAN])


static func js_sin(x: float) -> float:
	var ix: int = _hi(x) & 0x7fffffff
	if ix <= 0x3FE921FB:
		return _k_sin(x, 0.0, 0)
	if ix >= 0x7FF00000:
		return x - x
	var r: PackedFloat64Array = _rem_pio2(x)
	match int(r[0]) & 3:
		0:
			return _k_sin(r[1], r[2], 1)
		1:
			return _k_cos(r[1], r[2])
		2:
			return -_k_sin(r[1], r[2], 1)
		_:
			return -_k_cos(r[1], r[2])


static func js_cos(x: float) -> float:
	var ix: int = _hi(x) & 0x7fffffff
	if ix <= 0x3FE921FB:
		return _k_cos(x, 0.0)
	if ix >= 0x7FF00000:
		return x - x
	var r: PackedFloat64Array = _rem_pio2(x)
	match int(r[0]) & 3:
		0:
			return _k_cos(r[1], r[2])
		1:
			return -_k_sin(r[1], r[2], 1)
		2:
			return -_k_cos(r[1], r[2])
		_:
			return _k_sin(r[1], r[2], 1)
