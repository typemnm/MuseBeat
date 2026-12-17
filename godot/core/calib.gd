class_name PBCalib
extends RefCounted
## 오디오 오프셋 측정 계산(순수 함수). 웹 PB.Core.calibrateOffset과 같은 규칙·같은 결과.


## taps, clicks: 같은 시계(AudioEngine.music_time())의 초 단위 시각 배열.
## 각 탭을 가장 가까운 클릭에 맞추고(같은 거리면 앞의 클릭), 편차가 outlierMs(기본 200)를 넘는 탭과 수가 아닌 탭은 버린다.
## 남은 탭이 max(1, minValid)(기본 10)보다 적으면 null,
## 아니면 {medianMs: float(0.1ms 반올림), spreadMs: int(표준편차), suggestedMs: int(반올림 중앙값, -300..300), used: int, dropped: int}.
## 늦게 누르면 양수(→ 양수 audioOffsetMs). opts의 값이 유한한 수가 아니면 기본값을 쓴다.
static func calibrate_offset(taps: Array, clicks: Array, opts: Dictionary = {}) -> Variant:
	var outlier: float = float(opts["outlierMs"]) if PBUtil.is_num(opts.get("outlierMs")) else 200.0
	var min_valid: float = float(opts["minValid"]) if PBUtil.is_num(opts.get("minValid")) else 10.0
	var cl: PackedFloat64Array = PackedFloat64Array()
	for c: Variant in clicks:
		if PBUtil.is_num(c):
			cl.append(float(c))
	if cl.is_empty():
		return null
	var devs: PackedFloat64Array = PackedFloat64Array()
	var dropped: int = 0
	for t: Variant in taps:
		if not PBUtil.is_num(t):
			dropped += 1
			continue
		var tf: float = float(t)
		var best: float = tf - cl[0]
		for i in range(1, cl.size()):
			var d: float = tf - cl[i]
			if absf(d) < absf(best):
				best = d
		var ms: float = best * 1000.0
		if absf(ms) > outlier:
			dropped += 1
			continue
		devs.append(ms)
	if float(devs.size()) < maxf(1.0, min_valid):
		return null
	var s: PackedFloat64Array = devs.duplicate()
	s.sort()
	var mid: int = s.size() >> 1
	var median: float = s[mid] if s.size() % 2 == 1 else (s[mid - 1] + s[mid]) / 2.0
	var sum: float = 0.0
	for v: float in devs:
		sum += v
	var mean: float = sum / float(devs.size())
	var varc: float = 0.0
	for v: float in devs:
		varc += (v - mean) * (v - mean)
	varc /= float(devs.size())
	return {
		"medianMs": PBUtil.js_round(median * 10.0) / 10.0,
		"spreadMs": int(PBUtil.js_round(sqrt(varc))),
		"suggestedMs": int(clampf(PBUtil.js_round(median), -300.0, 300.0)),
		"used": devs.size(),
		"dropped": dropped,
	}
