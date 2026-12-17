class_name PBAudioDecode
extends RefCounted
## 사용자 음원 읽기와 오프라인 디코드. 지원: MP3(MPEG Layer III), OGG Vorbis, WAV(PCM 8/16/24/32비트, 부동소수점 32/64비트, 모노·스테레오).
## 전부 정적 함수이고 노드·autoload에 기대지 않는다. Thread/WorkerThreadPool에서 불러도 된다.
##
## 형식은 파일 내용(매직 바이트)으로 먼저 판단하고, 내용으로 알 수 없을 때만 확장자를 본다.
## 엔진 로더에 넘기기 전에 머리말을 직접 검사해 깨진 파일이 엔진 오류를 쏟아내지 않게 한다.
##
## decode_mono: 스트림의 AudioStreamPlayback을 따로 만들어 mix_audio()로 끝까지 뽑는다(재생 중인 플레이어와 무관, 스레드 안전).
##   원본 표본율을 알면(우리가 읽은 스트림, AudioStreamWAV, MP3/OGG 머리말) 엔진 리샘플러가 표본을 그대로 내도록
##   rate_scale을 맞춰 원본 표본율 그대로 받고, 그 뒤 웹 chartgen-core.js resample()과 같은 방법
##   (4차 버터워스 저역통과 + 선형 보간)으로 target_rate에 맞춘다. 다운믹스는 웹 prepare()처럼 채널 평균.

const MAX_FILE_BYTES: int = 1024 * 1024 * 1024

const ERR_READ: String = "파일을 읽지 못했어요"
const ERR_TOO_BIG: String = "파일이 너무 커요 (1GB 이하만 넣을 수 있어요)"
const ERR_FORMAT: String = "지원하지 않는 형식이에요 (MP3, OGG Vorbis, WAV만 넣을 수 있어요)"
const ERR_CORRUPT: String = "지원하지 않는 형식이거나 손상된 파일이에요"
const ERR_WAV_CODEC: String = "지원하지 않는 WAV 형식이에요 (압축하지 않은 PCM·부동소수점 WAV만 넣을 수 있어요)"
const ERR_WAV_CHANNELS: String = "모노·스테레오 WAV만 넣을 수 있어요"
const ERR_NO_STREAM: String = "디코드할 음원이 없어요"
const ERR_CANCELLED: String = "취소했어요"

## mix_audio 출력이 원본보다 늦는 표본 수(엔진 보간기의 이력 길이, 4.7에서 실측: MP3·OGG·WAV 모두 2).
const RESAMPLER_LAG: int = 2
const CHUNK_FRAMES: int = 8192
const TICK_MASK: int = 0x3FFFF   # 리샘플 중 진행률 알림 간격(표본 262144개)

const _MP3_BITRATES_V1: Array = [
	[0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],   # Layer I
	[0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],      # Layer II
	[0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],       # Layer III
]
const _MP3_BITRATES_V2: Array = [
	[0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
	[0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
	[0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
]
const _MP3_RATES: Array = [[11025, 12000, 8000], [], [22050, 24000, 16000], [44100, 48000, 32000]]


# =====================================================================
#  읽기
# =====================================================================

## 파일을 읽어 재생 가능한 AudioStream을 만든다. 실패해도 예외·엔진 오류 없이 {ok:false, error:한국어}.
## 결과: {ok: bool, stream: AudioStream|null, duration: float(초), error: String}
## 성공한 스트림에는 메타 "pb_format"("mp3"|"ogg"|"wav")과 "pb_rate"(원본 표본율 Hz)를 붙인다.
static func load_stream(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return _fail(ERR_READ)
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _fail(ERR_READ)
	var size: int = f.get_length()
	if size > MAX_FILE_BYTES:
		f.close()
		return _fail(ERR_TOO_BIG)
	var bytes: PackedByteArray = f.get_buffer(size)
	f.close()
	if bytes.size() != size:
		return _fail(ERR_READ)
	return load_buffer(bytes, path.get_extension())


## 메모리의 파일 내용으로 load_stream과 같은 일을 한다. ext는 내용으로 형식을 알 수 없을 때만 참고한다.
static func load_buffer(bytes: PackedByteArray, ext: String = "") -> Dictionary:
	if bytes.size() < 12:
		return _fail(ERR_CORRUPT)
	var kind: String = sniff(bytes)
	match kind:
		"wav":
			return _load_wav(bytes)
		"ogg":
			return _load_ogg(bytes)
		"mp3":
			return _load_mp3(bytes)
		"unsupported":
			return _fail(ERR_FORMAT)
	# 내용으로 알 수 없음: 우리가 받는 확장자면 깨진 파일, 아니면 지원하지 않는 형식
	var e: String = ext.to_lower()
	if e in ["mp3", "ogg", "oga", "wav", "wave"]:
		return _fail(ERR_CORRUPT)
	return _fail(ERR_FORMAT)


## 파일 내용으로 형식을 고른다: "wav" | "ogg" | "mp3" | "unsupported"(알아본 다른 형식) | ""(알 수 없음)
static func sniff(bytes: PackedByteArray) -> String:
	var n: int = bytes.size()
	if n < 12:
		return ""
	var head4: String = _ascii(bytes, 0, 4)
	if head4 == "RIFF" and _tag(bytes, 8, "WAVE"):
		return "wav"
	if head4 in ["RF64", "FORM", "fLaC", "MThd", "wvpk", "MAC "]:
		return "unsupported"
	if _tag(bytes, 4, "ftyp") or (bytes[0] == 0x1A and bytes[1] == 0x45 and bytes[2] == 0xDF and bytes[3] == 0xA3):
		return "unsupported"   # MP4/M4A/AAC, WebM/Matroska
	if head4 == "OggS":
		var body: PackedByteArray = bytes.slice(0, mini(n, 512))
		if _find(body, PackedByteArray([1, 118, 111, 114, 98, 105, 115])) >= 0:   # "\x01vorbis"
			return "ogg"
		if _find(body, "OpusHead".to_ascii_buffer()) >= 0 or _find(body, "FLAC".to_ascii_buffer()) >= 0 or _find(body, "Speex".to_ascii_buffer()) >= 0:
			return "unsupported"
		return ""
	var start: int = _id3_end(bytes)
	if start > 0 and _tag(bytes, start, "fLaC"):
		return "unsupported"
	var m: Dictionary = mp3_scan(bytes)
	if not m.is_empty():
		return "mp3" if int(m["layer"]) == 3 else "unsupported"
	if start + 2 <= n and bytes[start] == 0xFF and (bytes[start + 1] & 0xF6) == 0xF0:
		return "unsupported"   # ADTS AAC
	return ""


# =====================================================================
#  디코드
# =====================================================================

## 스트림 전체를 모노 PCM으로 디코드한다(채널 평균). target_rate <= 0이면 원본 표본율 그대로.
## on_progress(p: float[, label: String]) — p는 0..1. 인자를 2개 받는 Callable이면 라벨("오디오 디코딩 중")도 준다.
##   on_progress가 true를 돌려주면 중단하고 {ok:false, error:"취소했어요"}.
##   콜백은 decode_mono를 부른 스레드에서 불린다.
## 결과: {ok, samples: PackedFloat32Array, sampleRate: int, duration: float(디코드된 길이, 초), error}
## 메인 스레드가 아닌 곳에서 불러도 된다(독립된 playback 객체만 쓴다).
## 내려서 리샘플할 때는 다운믹스와 저역통과를 한 번에 돌린다(결과는 resample(원본 표본율 디코드)와 같다).
static func decode_mono(stream: AudioStream, target_rate: int = 22050, on_progress: Callable = Callable()) -> Dictionary:
	var res: Dictionary = {"ok": false, "samples": PackedFloat32Array(), "sampleRate": target_rate, "duration": 0.0, "error": ""}
	if stream == null:
		res["error"] = ERR_NO_STREAM
		return res
	var length: float = stream.get_length()
	if not (length > 0.0):
		res["error"] = ERR_CORRUPT
		return res
	var pb: AudioStreamPlayback = stream.instantiate_playback()
	if pb == null:
		res["error"] = ERR_CORRUPT
		return res
	var mix_rate: float = AudioServer.get_mix_rate()
	var native: int = native_rate(stream)
	var out_rate: float = mix_rate
	var rate_scale: float = 1.0
	if native > 0:
		# 엔진 리샘플러의 증분이 정확히 1(고정소수점)이 되도록 아주 조금 크게 준다. 증분은 내림으로 정해지므로
		# float32 반올림 오차가 있어도 1 아래로 떨어지지 않는다(1+4e-6 → 65536.26 → 65536).
		out_rate = float(native)
		rate_scale = mix_rate / float(native) * (1.0 + 4e-6)
	var speed: float = AudioServer.playback_speed_scale
	if speed > 0.0:
		rate_scale /= speed
	var argc: int = on_progress.get_argument_count() if on_progress.is_valid() else 0

	var resampling: bool = target_rate > 0 and absf(out_rate - float(target_rate)) > 0.5
	var use_lp: bool = resampling and float(target_rate) < out_rate
	var mix_share: float = 0.85 if resampling else 0.98   # 진행률에서 mix_audio 단계가 차지하는 몫(나머지는 보간)
	var k: PackedFloat64Array = lp_coefs(float(target_rate) * 0.45, out_rate) if use_lp else PackedFloat64Array([0, 0, 0, 0, 0, 0, 0, 0])
	var b0: float = k[0]
	var b1: float = k[1]
	var a1: float = k[2]
	var a2: float = k[3]
	var c0: float = k[4]
	var c1: float = k[5]
	var d1: float = k[6]
	var d2: float = k[7]
	var x1: float = 0.0
	var x2: float = 0.0
	var y1: float = 0.0
	var y2: float = 0.0
	var v1: float = 0.0
	var v2: float = 0.0

	var expected: int = int(ceil(length * out_rate))
	var max_frames: int = expected + int(out_rate * 5.0) + CHUNK_FRAMES   # 반복(loop) 스트림 대비 상한
	var mono: PackedFloat32Array = PackedFloat32Array()
	mono.resize(expected + CHUNK_FRAMES)
	var count: int = 0
	var skip: int = RESAMPLER_LAG
	@warning_ignore("integer_division")
	var report_step: int = maxi(CHUNK_FRAMES, expected / 50)
	var next_report: int = report_step
	pb.start(0.0)
	while pb.is_playing() and count < max_frames:
		var buf: PackedVector2Array = pb.mix_audio(rate_scale, CHUNK_FRAMES)
		var nf: int = buf.size()
		if nf == 0:
			break
		var fl: PackedFloat32Array = buf.to_byte_array().to_float32_array()   # L,R,L,R…
		if count + nf > mono.size():
			@warning_ignore("integer_division")
			mono.resize(maxi(mono.size() * 3 / 2, count + nf + CHUNK_FRAMES))
		var i0: int = 0
		if skip > 0:
			i0 = mini(skip, nf)
			skip -= i0
		if use_lp:
			# 채널 평균 → 2차 구간 1 → 2차 구간 2 (biquad_lp와 같은 계산)
			for i in range(i0, nf):
				var xi: float = (fl[2 * i] + fl[2 * i + 1]) * 0.5
				var y: float = b0 * xi + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2
				x2 = x1
				x1 = xi
				var z: float = c0 * y + c1 * y1 + c0 * y2 - d1 * v1 - d2 * v2
				y2 = y1
				y1 = y
				v2 = v1
				v1 = z
				mono[count] = z
				count += 1
		else:
			for i in range(i0, nf):
				mono[count] = (fl[2 * i] + fl[2 * i + 1]) * 0.5
				count += 1
		if argc > 0 and count >= next_report:
			next_report = count + report_step
			if _report(on_progress, argc, mix_share * minf(1.0, float(count) / float(maxi(1, expected)))):
				pb.stop()
				res["error"] = ERR_CANCELLED
				return res
	pb.stop()
	mono.resize(count)
	if count == 0:
		res["error"] = ERR_CORRUPT
		return res
	var sr_out: int = int(round(out_rate))
	var samples: PackedFloat32Array = mono
	if resampling:
		var cancelled: Array[bool] = [false]
		var tick: Callable = Callable()
		if argc > 0:
			tick = func(f: float) -> bool:
				cancelled[0] = _report(on_progress, argc, mix_share + (1.0 - mix_share) * f)
				return cancelled[0]
		samples = _interp(mono, out_rate, float(target_rate), tick)
		if cancelled[0]:
			res["error"] = ERR_CANCELLED
			return res
		sr_out = target_rate
	if argc > 0 and _report(on_progress, argc, 1.0):
		res["error"] = ERR_CANCELLED
		return res
	res["ok"] = true
	res["samples"] = samples
	res["sampleRate"] = sr_out
	res["duration"] = float(count) / out_rate
	return res


## 스트림의 원본 표본율(Hz). 모르면 0.
static func native_rate(stream: AudioStream) -> int:
	if stream == null:
		return 0
	if stream.has_meta("pb_rate"):
		return int(stream.get_meta("pb_rate"))
	if stream is AudioStreamWAV:
		return (stream as AudioStreamWAV).mix_rate
	if stream is AudioStreamMP3:
		var m: Dictionary = mp3_scan((stream as AudioStreamMP3).data)
		return int(m.get("rate", 0))
	if stream is AudioStreamOggVorbis:
		var seq: OggPacketSequence = (stream as AudioStreamOggVorbis).packet_sequence
		if seq != null and seq.packet_data.size() > 0:
			var page: Array = seq.packet_data[0]
			if page.size() > 0:
				var p: PackedByteArray = page[0]
				if p.size() >= 16 and p[0] == 1 and _tag(p, 1, "vorbis"):
					return p.decode_u32(12)
	return 0


## 웹 chartgen-core.js resample()과 같은 방법: 내릴 때는 srOut·0.45에서 4차 버터워스 저역통과 뒤 선형 보간.
## tick(f: float) -> bool: 진행률(0..1)을 가끔 알린다. true를 돌려주면 중단하고 빈 배열을 돌려준다.
static func resample(x: PackedFloat32Array, sr_in: float, sr_out: float, tick: Callable = Callable()) -> PackedFloat32Array:
	if absf(sr_in - sr_out) < 0.5:
		return x
	var src: PackedFloat32Array = x
	var lp_share: float = 0.0
	if sr_out < sr_in:
		lp_share = 0.75
		var sub: Callable = Callable()
		if tick.is_valid():
			sub = func(f: float) -> bool: return tick.call(f * lp_share)
		src = biquad_lp(x, sr_out * 0.45, sr_in, sub)
		if src.is_empty() and not x.is_empty():
			return PackedFloat32Array()
	var sub2: Callable = Callable()
	if tick.is_valid():
		sub2 = func(f: float) -> bool: return tick.call(lp_share + (1.0 - lp_share) * f)
	return _interp(src, sr_in, sr_out, sub2)


## 선형 보간만(웹 resample의 뒷부분). src는 이미 저역통과한 신호.
static func _interp(src: PackedFloat32Array, sr_in: float, sr_out: float, tick: Callable) -> PackedFloat32Array:
	var ratio: float = sr_in / sr_out
	var n_out: int = maxi(1, int(floor(float(src.size()) / ratio)))
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n_out)
	var last: int = src.size() - 1
	var block: int = TICK_MASK + 1
	var i: int = 0
	while i < n_out:
		if i > 0 and tick.is_valid() and bool(tick.call(float(i) / float(n_out))):
			return PackedFloat32Array()
		var e: int = mini(n_out, i + block)
		for j in range(i, e):
			var p: float = float(j) * ratio
			var kk: int = int(p)
			var fr: float = p - float(kk)
			var a: float = src[kk]
			var b: float = src[kk + 1] if kk < last else a
			out[j] = a + (b - a) * fr
		i = e
	return out


## 4차 버터워스 저역통과 계수(웹 biquadLP와 같은 2차 구간 2개, Q 0.5411961·1.3065630): [b0, b1, a1, a2] × 2 (b2 = b0)
static func lp_coefs(fc: float, sr: float) -> PackedFloat64Array:
	var w0: float = TAU * fc / sr
	var cw: float = cos(w0)
	var sw: float = sin(w0)
	var out: PackedFloat64Array = PackedFloat64Array()
	for q: float in [0.5411961, 1.3065630]:
		var alpha: float = sw / (2.0 * q)
		var a0: float = 1.0 + alpha
		out.append((1.0 - cw) / 2.0 / a0)
		out.append((1.0 - cw) / a0)
		out.append(-2.0 * cw / a0)
		out.append((1.0 - alpha) / a0)
	return out


## 4차 버터워스 저역통과, 웹 biquadLP와 같은 계수·같은 순서(두 구간을 표본마다 이어서 계산; 웹은 구간 사이 값을
## float32로 저장하므로 마지막 자리에서 아주 조금 다를 수 있다). tick은 resample과 같다.
static func biquad_lp(x: PackedFloat32Array, fc: float, sr: float, tick: Callable = Callable()) -> PackedFloat32Array:
	var k: PackedFloat64Array = lp_coefs(fc, sr)
	var b0: float = k[0]
	var b1: float = k[1]
	var a1: float = k[2]
	var a2: float = k[3]
	var c0: float = k[4]
	var c1: float = k[5]
	var d1: float = k[6]
	var d2: float = k[7]
	var x1: float = 0.0
	var x2: float = 0.0
	var y1: float = 0.0
	var y2: float = 0.0
	var v1: float = 0.0
	var v2: float = 0.0
	var n: int = x.size()
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n)
	var block: int = TICK_MASK + 1
	var i: int = 0
	while i < n:
		if i > 0 and tick.is_valid() and bool(tick.call(float(i) / float(n))):
			return PackedFloat32Array()
		var e: int = mini(n, i + block)
		for j in range(i, e):
			var xi: float = x[j]
			var y: float = b0 * xi + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2
			x2 = x1
			x1 = xi
			var z: float = c0 * y + c1 * y1 + c0 * y2 - d1 * v1 - d2 * v2
			y2 = y1
			y1 = y
			v2 = v1
			v1 = z
			out[j] = z
		i = e
	return out


# =====================================================================
#  형식별 읽기
# =====================================================================

static func _load_wav(bytes: PackedByteArray) -> Dictionary:
	var n: int = bytes.size()
	var pos: int = 12
	var fmt_tag: int = -1
	var channels: int = 0
	var rate: int = 0
	var bits: int = 0
	var block: int = 0
	var data_off: int = -1
	var data_len: int = 0
	while pos + 8 <= n:
		var cid: String = _ascii(bytes, pos, 4)
		var csize: int = bytes.decode_u32(pos + 4)
		var body: int = pos + 8
		if cid == "fmt ":
			if csize < 16 or body + 16 > n:
				return _fail(ERR_CORRUPT)
			fmt_tag = bytes.decode_u16(body)
			channels = bytes.decode_u16(body + 2)
			rate = bytes.decode_u32(body + 4)
			block = bytes.decode_u16(body + 12)
			bits = bytes.decode_u16(body + 14)
			if fmt_tag == 0xFFFE:   # WAVE_FORMAT_EXTENSIBLE: 실제 형식은 SubFormat GUID의 앞 2바이트
				if csize < 40 or body + 26 > n:
					return _fail(ERR_CORRUPT)
				fmt_tag = bytes.decode_u16(body + 24)
		elif cid == "data":
			data_off = body
			data_len = csize
			if csize == 0xFFFFFFFF or body + csize > n:
				data_len = n - body   # 잘렸거나 길이를 모르는 data: 있는 만큼만
			break
		if body + csize > n:
			break
		pos = body + csize + (csize & 1)
	if fmt_tag < 0 or data_off < 0:
		return _fail(ERR_CORRUPT)
	if fmt_tag == 1:
		if not (bits in [8, 16, 24, 32]):
			return _fail(ERR_WAV_CODEC)
	elif fmt_tag == 3:
		if not (bits in [32, 64]):
			return _fail(ERR_WAV_CODEC)
	else:
		return _fail(ERR_WAV_CODEC)
	if channels < 1:
		return _fail(ERR_CORRUPT)
	if channels > 2:
		return _fail(ERR_WAV_CHANNELS)
	@warning_ignore("integer_division")
	if rate < 1000 or rate > 384000 or block != channels * bits / 8:
		return _fail(ERR_CORRUPT)
	data_len -= data_len % block
	if data_len < block:
		return _fail(ERR_CORRUPT)
	if fmt_tag == 1 and bits == 16:
		# 가장 흔한 16비트 PCM은 엔진 로더(표본마다 변환, 4분 곡에 약 0.45초)를 거치지 않고 그대로 담는다(약 0.04초)
		var w: AudioStreamWAV = AudioStreamWAV.new()
		w.format = AudioStreamWAV.FORMAT_16_BITS
		w.stereo = channels == 2
		w.mix_rate = rate
		w.data = bytes.slice(data_off, data_off + data_len)
		return _ok(w, "wav", rate)
	# 그 밖의 PCM·부동소수점은 엔진 로더가 16비트로 바꾼다. 엔진이 그대로 받아들이는 표준 머리말(44바이트)로
	# 다시 짜서 넘긴다(확장 머리말·잘린 파일·덧붙은 청크 대응)
	var buf: PackedByteArray = PackedByteArray()
	buf.resize(44)
	buf.encode_u32(0, 0x46464952)   # "RIFF"
	buf.encode_u32(4, 36 + data_len)
	buf.encode_u32(8, 0x45564157)   # "WAVE"
	buf.encode_u32(12, 0x20746d66)  # "fmt "
	buf.encode_u32(16, 16)
	buf.encode_u16(20, fmt_tag)
	buf.encode_u16(22, channels)
	buf.encode_u32(24, rate)
	buf.encode_u32(28, rate * block)
	buf.encode_u16(32, block)
	buf.encode_u16(34, bits)
	buf.encode_u32(36, 0x61746164)  # "data"
	buf.encode_u32(40, data_len)
	buf.append_array(bytes.slice(data_off, data_off + data_len))
	var s: AudioStreamWAV = AudioStreamWAV.load_from_buffer(buf)
	if s == null or not (s.get_length() > 0.0):
		return _fail(ERR_CORRUPT)
	return _ok(s, "wav", rate)


static func _load_ogg(bytes: PackedByteArray) -> Dictionary:
	var info: Dictionary = ogg_scan(bytes)
	if info.is_empty():
		return _fail(ERR_CORRUPT)
	var s: AudioStreamOggVorbis = AudioStreamOggVorbis.load_from_buffer(bytes)
	if s == null or not (s.get_length() > 0.0):
		return _fail(ERR_CORRUPT)
	return _ok(s, "ogg", int(info["rate"]))


static func _load_mp3(bytes: PackedByteArray) -> Dictionary:
	var info: Dictionary = mp3_scan(bytes)
	if info.is_empty() or int(info["layer"]) != 3:
		return _fail(ERR_CORRUPT)
	var s: AudioStreamMP3 = AudioStreamMP3.load_from_buffer(bytes)
	if s == null or not (s.get_length() > 0.0):
		return _fail(ERR_CORRUPT)
	return _ok(s, "mp3", int(info["rate"]))


## Ogg Vorbis 머리말 검사. 첫 논리 스트림의 머리 패킷 3개가 온전하고 그 뒤 오디오 페이지가 하나 이상 있으면
## {rate, channels, granule}, 아니면 {}.
static func ogg_scan(bytes: PackedByteArray) -> Dictionary:
	var n: int = bytes.size()
	var pos: int = 0
	var serial: int = -1
	var packets: int = 0
	var rate: int = 0
	var channels: int = 0
	var max_granule: int = 0
	var first_body: bool = true
	while pos + 27 <= n:
		if not _tag(bytes, pos, "OggS"):
			break   # 페이지가 깨짐: 앞 페이지까지만 본다
		var nseg: int = bytes[pos + 26]
		if pos + 27 + nseg > n:
			break
		var page_serial: int = bytes.decode_u32(pos + 14)
		var body_len: int = 0
		for i in nseg:
			body_len += bytes[pos + 27 + i]
		var body: int = pos + 27 + nseg
		if body + body_len > n:
			break   # 마지막 페이지가 잘림
		if serial < 0:
			serial = page_serial
		if page_serial == serial:
			if first_body:
				first_body = false
				if body_len < 30 or bytes[body] != 1 or not _tag(bytes, body + 1, "vorbis"):
					return {}
				channels = bytes[body + 11]
				rate = bytes.decode_u32(body + 12)
				if channels < 1 or rate < 1000 or rate > 384000:
					return {}
			if packets < 3:
				for i in nseg:
					if bytes[pos + 27 + i] < 255:
						packets += 1
			elif bytes.decode_s64(pos + 6) > max_granule:
				max_granule = bytes.decode_s64(pos + 6)
		pos = body + body_len
	if packets < 3 or max_granule <= 0:
		return {}
	return {"rate": rate, "channels": channels, "granule": max_granule}


## MPEG 오디오 프레임 찾기. ID3v2 꼬리표 뒤 처음 64KB 안에서 머리말이 3개 연달아 맞물리는 첫 프레임을 찾으면
## {offset, version(3=MPEG1, 2=MPEG2, 0=MPEG2.5), layer(1..3), rate}, 못 찾으면 {}.
static func mp3_scan(bytes: PackedByteArray) -> Dictionary:
	var n: int = bytes.size()
	var start: int = _id3_end(bytes)
	var limit: int = mini(n - 4, start + 65536)
	var pos: int = start
	while pos < limit:
		if bytes[pos] == 0xFF and (bytes[pos + 1] & 0xE0) == 0xE0:
			var h: Dictionary = _mp3_header(bytes, pos)
			if not h.is_empty():
				var ok: bool = true
				var p2: int = pos
				for k in 2:
					p2 += int(h["size"])
					if p2 + 4 > n:
						ok = k > 0 and p2 <= n   # 파일 끝에서 정확히 끝나는 짧은 파일은 받아들인다
						break
					var h2: Dictionary = _mp3_header(bytes, p2)
					if h2.is_empty() or h2["version"] != h["version"] or h2["layer"] != h["layer"] or h2["rate"] != h["rate"]:
						ok = false
						break
				if ok:
					return {"offset": pos, "version": h["version"], "layer": h["layer"], "rate": h["rate"]}
		pos += 1
	return {}


static func _mp3_header(b: PackedByteArray, p: int) -> Dictionary:
	if p + 4 > b.size() or b[p] != 0xFF or (b[p + 1] & 0xE0) != 0xE0:
		return {}
	var version: int = (b[p + 1] >> 3) & 3
	var layer_bits: int = (b[p + 1] >> 1) & 3
	var br_idx: int = b[p + 2] >> 4
	var sr_idx: int = (b[p + 2] >> 2) & 3
	var pad: int = (b[p + 2] >> 1) & 1
	if version == 1 or layer_bits == 0 or br_idx == 0 or br_idx == 15 or sr_idx == 3:
		return {}
	var layer: int = 4 - layer_bits
	var rate: int = _MP3_RATES[version][sr_idx]
	var table: Array = _MP3_BITRATES_V1 if version == 3 else _MP3_BITRATES_V2
	var kbps: int = table[layer - 1][br_idx]
	var size: int
	if layer == 1:
		@warning_ignore("integer_division")
		size = (12 * kbps * 1000 / rate + pad) * 4
	elif layer == 3 and version != 3:
		@warning_ignore("integer_division")
		size = 72 * kbps * 1000 / rate + pad
	else:
		@warning_ignore("integer_division")
		size = 144 * kbps * 1000 / rate + pad
	if size < 24:
		return {}
	return {"version": version, "layer": layer, "rate": rate, "size": size}


## ID3v2 꼬리표가 있으면 그 끝 위치, 없으면 0.
static func _id3_end(b: PackedByteArray) -> int:
	if b.size() < 10 or not _tag(b, 0, "ID3"):
		return 0
	var sz: int = ((b[6] & 0x7F) << 21) | ((b[7] & 0x7F) << 14) | ((b[8] & 0x7F) << 7) | (b[9] & 0x7F)
	var end: int = 10 + sz + (10 if (b[5] & 0x10) != 0 else 0)
	return mini(end, b.size())


# =====================================================================
#  도우미
# =====================================================================

static func _report(cb: Callable, argc: int, p: float) -> bool:
	var r: Variant = cb.call(p, "오디오 디코딩 중") if argc >= 2 else cb.call(p)
	return typeof(r) == TYPE_BOOL and bool(r)


static func _ok(s: AudioStream, fmt: String, rate: int) -> Dictionary:
	s.set_meta("pb_format", fmt)
	s.set_meta("pb_rate", rate)
	return {"ok": true, "stream": s, "duration": s.get_length(), "error": ""}


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "stream": null, "duration": 0.0, "error": msg}


## off부터 n바이트를 글자로(출력 가능한 ASCII가 아니면 '?'). 청크 이름 비교용.
static func _ascii(b: PackedByteArray, off: int, n: int) -> String:
	if off < 0 or off + n > b.size():
		return ""
	var s: String = ""
	for i in n:
		var c: int = b[off + i]
		s += char(c) if c >= 32 and c < 127 else "?"
	return s


## off 위치의 바이트가 ASCII 문자열 tag와 같은가
static func _tag(b: PackedByteArray, off: int, tag: String) -> bool:
	var n: int = tag.length()
	if off < 0 or off + n > b.size():
		return false
	for i in n:
		if b[off + i] != tag.unicode_at(i):
			return false
	return true


static func _find(hay: PackedByteArray, needle: PackedByteArray) -> int:
	var n: int = hay.size() - needle.size()
	for i in range(0, n + 1):
		var ok: bool = true
		for j in needle.size():
			if hay[i + j] != needle[j]:
				ok = false
				break
		if ok:
			return i
	return -1
