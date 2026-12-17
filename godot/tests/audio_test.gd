extends "res://tests/test_base.gd"
## AUDIO 담당 테스트: PBAudioDecode(읽기·디코드), 효과음 합성, AudioEngine(버스·음량·효과음·클릭 트랙·미리듣기·음악 시계).
## ffmpeg(/usr/bin/ffmpeg)가 있으면 합성 WAV로 MP3·OGG를 만들어 같은 검사를 하고, 없으면 그 검사만 건너뛴다.

const SfxSynth := preload("res://audio/sfx_synth.gd")
const FFMPEG: String = "/usr/bin/ffmpeg"
const SR: int = 44100
const CLICKS: Array[float] = [0.5, 0.9, 1.3, 1.7, 2.1, 2.5, 2.9, 3.3]

var _dir: String = ""
var _src: PackedFloat32Array        # 4초 모노 원본(사인 스윕 + 클릭)
var _src_wav: String = ""
var _has_ffmpeg: bool = false
var _eng: Node


func before_all() -> void:
	_eng = tree.root.get_node(^"/root/AudioEngine")
	_dir = make_temp_dir("files")
	_src = _make_source(SR, 4.0)
	_src_wav = _dir + "src.wav"
	write_wav_mono16(_src_wav, _src, SR)
	_has_ffmpeg = FileAccess.file_exists(FFMPEG)
	if not _has_ffmpeg:
		log_line("ffmpeg 없음: MP3·OGG 검사를 건너뜀")


func after_each() -> void:
	if _eng != null:
		_eng.music_stop()
		_eng.stop_preview()


# =====================================================================
#  효과음 합성(순수 함수)
# =====================================================================

func test_sfx_synth() -> void:
	section("효과음 합성")
	for n: String in SfxSynth.NAMES:
		var a: PackedFloat32Array = SfxSynth.render(n, SR)
		var spec: Array = SfxSynth.SPECS[n]
		check_eq(a.size(), int(ceil(float(spec[0]) * SR)), "%s 길이" % n)
		var peak: float = 0.0
		var finite: bool = true
		for v: float in a:
			peak = maxf(peak, absf(v))
			finite = finite and is_finite(v)
		check(finite, "%s 값이 유한" % n)
		check_near(peak, float(spec[1]), 1e-4, "%s 최대 진폭 = 웹 peak" % n)
		check_near(absf(a[a.size() - 1]), 0.0, 1e-6, "%s 끝은 0(페이드)" % n)
	check(SfxSynth.render("tap", SR) == SfxSynth.render("tap", SR), "결정적(같은 입력 → 같은 출력)")
	check(SfxSynth.render("없는이름", SR).is_empty(), "모르는 이름은 빈 배열")
	# 탭은 짧고 앞이 바로 크다(저지연): 처음 3 ms 안에 최대 진폭의 절반 이상
	var tap: PackedFloat32Array = SfxSynth.render("tap", SR)
	var early: float = 0.0
	for i in int(0.003 * SR):
		early = maxf(early, absf(tap[i]))
	check(early > 0.31, "탭은 3 ms 안에 크게 울린다 (%.3f)" % early)
	# 48 kHz로도 만들 수 있다(장치 표본율이 달라도)
	check_eq(SfxSynth.render("flick", 48000).size(), int(ceil(0.32 * 48000)), "48 kHz 길이")
	var w: AudioStreamWAV = SfxSynth.to_wav(tap, SR)
	check(w.format == AudioStreamWAV.FORMAT_16_BITS and w.mix_rate == SR and not w.stereo, "16비트 모노 WAV")
	check_near(w.get_length(), float(tap.size()) / SR, 1e-6, "WAV 길이")


func test_click_track() -> void:
	section("클릭 트랙")
	var bpm: float = 100.0
	var w: AudioStreamWAV = _eng.make_click_track(bpm, 8, 4)
	var rate: int = w.mix_rate
	check_eq(rate, int(AudioServer.get_mix_rate()), "엔진 표본율로 만든다")
	check_eq(StringName(w.get_meta(&"pb_bus", &"")), &"Master", "Master 버스로 낸다(음악 음량과 무관, 웹과 같음)")
	var pcm: PackedFloat32Array = _wav16_to_float(w)
	check(w.get_length() >= 7.0 * 0.6 + 0.09, "마지막 클릭까지 담김 (%.3f초)" % w.get_length())
	var exact: bool = true
	var detail: String = ""
	for k in 8:
		var i0: int = int(round(float(k) * 60.0 / bpm * float(rate)))
		var before: float = 0.0
		for j in range(maxi(0, i0 - 200), i0):
			before = maxf(before, absf(pcm[j]))
		var after: float = 0.0
		for j in range(i0 + 1, i0 + 20):
			after = maxf(after, absf(pcm[j]))
		if before > 0.0 or absf(pcm[i0]) > 1e-4 or after < 0.05:
			exact = false
			detail += " k=%d(before %.4f, at %.4f, after %.4f)" % [k, before, pcm[i0], after]
	check(exact, "k번째 클릭은 정확히 round(k·60/bpm·sr) 표본에서 시작" + detail)
	# 강박(4의 배수)은 1760 Hz, 나머지는 1318.5 Hz
	var f0: float = _zero_cross_freq(pcm, 0, int(0.04 * rate), rate)
	var f1: float = _zero_cross_freq(pcm, int(round(0.6 * rate)), int(0.04 * rate), rate)
	check_near(f0, 1760.0, 30.0, "강박 1760 Hz")
	check_near(f1, 1318.5, 30.0, "약박 1318.5 Hz")
	check(_eng.make_click_track(0.0, 4).get_length() == 0.0, "bpm 0이면 빈 트랙(오류 없음)")


# =====================================================================
#  AudioEngine: 버스·음량·효과음
# =====================================================================

func test_buses_and_volumes() -> void:
	section("버스·음량")
	var mi: int = AudioServer.get_bus_index(&"Music")
	var si: int = AudioServer.get_bus_index(&"SFX")
	check(mi > 0 and si > 0, "Music·SFX 버스가 있다")
	check_eq(AudioServer.get_bus_send(mi), &"Master", "Music → Master")
	check_eq(AudioServer.get_bus_send(si), &"Master", "SFX → Master")
	var limiter: int = 0
	var master: int = AudioServer.get_bus_index(&"Master")
	for i in AudioServer.get_bus_effect_count(master):
		if AudioServer.get_bus_effect(master, i) is AudioEffectCompressor:
			limiter += 1
	check_eq(limiter, 1, "Master에 리미터 하나")
	var saved: Vector2 = _eng.get_volumes()
	check_near(saved.x, 0.8, 1e-6, "기본 음악 음량(Settings) 0.8")
	check_near(saved.y, 0.7, 1e-6, "기본 효과음 음량(Settings) 0.7")
	_eng.set_volumes(0.5, 0.0)
	check_near(AudioServer.get_bus_volume_db(mi), linear_to_db(0.5), 1e-4, "0.5 → -6.02 dB")
	check(not AudioServer.is_bus_mute(mi), "음악 음소거 아님")
	check(AudioServer.is_bus_mute(si), "효과음 0 → 음소거")
	_eng.set_volumes(1.7, -3.0)
	check_near(AudioServer.get_bus_volume_db(mi), 0.0, 1e-4, "1 넘으면 1(0 dB)")
	check(AudioServer.is_bus_mute(si), "음수는 0")
	_eng.set_volumes(NAN, 0.25)
	check_near(_eng.get_volumes().x, 1.0, 1e-6, "NaN이면 그 값은 그대로")
	check_near(AudioServer.get_bus_volume_db(si), linear_to_db(0.25), 1e-4, "효과음 0.25")
	_eng.set_volumes(saved.x, saved.y)
	check_near(AudioServer.get_bus_volume_db(mi), linear_to_db(0.8), 1e-4, "되돌림")


func test_sfx_engine() -> void:
	section("효과음 재생")
	var ok: bool = await wait_until(func() -> bool: return bool(_eng.sfx_ready()), 5.0)
	check(ok, "시작 뒤 5초 안에 전부 합성됨")
	for n: String in SfxSynth.NAMES:
		var s: AudioStreamWAV = _eng.sfx_stream(n)
		check(s != null and s.get_length() > 0.05, "%s 준비됨" % n)
	var tap: AudioStreamPlayer = _eng.get_node(^"Sfx_tap") as AudioStreamPlayer
	check(tap != null and tap.bus == &"SFX", "탭은 SFX 버스")
	check(tap != null and tap.max_polyphony >= 8, "탭은 겹쳐 울린다(목소리 8개 이상)")
	for i in 12:
		_eng.sfx("tap")
	_eng.sfx("flick")
	_eng.sfx("모르는소리")   # 조용히 무시
	check(tap != null and tap.playing, "연타해도 재생 중")
	var t_tap: int = Time.get_ticks_msec()
	var stopped: bool = await wait_until(func() -> bool: return not tap.playing, 1.0)
	check(stopped, "짧게 끝난다 (%d ms)" % (Time.get_ticks_msec() - t_tap))
	var saved: Vector2 = _eng.get_volumes()
	_eng.set_volumes(saved.x, 0.0)
	_eng.sfx("tap")
	check(tap != null and not tap.playing, "효과음 음량 0이면 내지 않음")
	_eng.set_volumes(saved.x, saved.y)


# =====================================================================
#  읽기·디코드
# =====================================================================

func test_load_wav() -> void:
	section("WAV 읽기")
	var r: Dictionary = PBAudioDecode.load_stream(_src_wav)
	check(r["ok"], "16비트 모노 WAV")
	if not r["ok"]:
		return
	var s: AudioStream = r["stream"]
	check(s is AudioStreamWAV, "AudioStreamWAV")
	check_near(float(r["duration"]), 4.0, 1e-6, "길이 4초")
	check_eq(r["error"], "", "오류 없음")
	check_eq(s.get_meta(&"pb_rate"), SR, "원본 표본율 메타")
	var d: Dictionary = PBAudioDecode.decode_mono(s, 0)
	check(d["ok"], "원본 표본율로 디코드")
	check_eq(d["sampleRate"], SR, "표본율 44100")
	var pcm: PackedFloat32Array = d["samples"]
	check(absi(pcm.size() - _src.size()) <= 8, "표본 수 ≈ 원본 (%d / %d)" % [pcm.size(), _src.size()])
	var maxerr: float = 0.0
	for i in range(0, mini(pcm.size(), _src.size())):
		maxerr = maxf(maxerr, absf(pcm[i] - _src[i]))
	check(maxerr < 1e-4, "표본 단위로 원본과 같다(최대 오차 %s, 16비트 양자화 이내)" % String.num_scientific(maxerr))
	var d22: Dictionary = PBAudioDecode.decode_mono(s)
	check_eq(d22["sampleRate"], 22050, "기본 목표 22050 Hz")
	check(absi((d22["samples"] as PackedFloat32Array).size() - 88200) <= 4, "22050 Hz 표본 수")
	_check_clicks(d22["samples"], 22050.0, 0.1, "22050 Hz 클릭 위치")
	# 웹 resample과 같은 처리인지: 원본을 직접 resample한 결과와 같아야 한다
	var ref: PackedFloat32Array = PBAudioDecode.resample(pcm, float(SR), 22050.0)
	check(ref == d22["samples"], "decode_mono = resample(원본 표본율 디코드)")
	check_near(float(d22["duration"]), 4.0, 0.001, "디코드 길이")


func test_wav_variants() -> void:
	section("WAV 변형")
	# 48 kHz 스테레오 16비트: L=원본, R=0.5·원본 → 모노 = 0.75·원본(채널 평균)
	var src48: PackedFloat32Array = _make_source(48000, 4.0)
	var half: PackedFloat32Array = src48.duplicate()
	for i in half.size():
		half[i] *= 0.5
	var p: String = _dir + "st48.wav"
	check(_write_wav(p, [src48, half], 48000, 16, false, false), "쓰기")
	var r: Dictionary = PBAudioDecode.load_stream(p)
	check(r["ok"] and (r["stream"] as AudioStreamWAV).stereo, "스테레오 48 kHz")
	if r["ok"]:
		var d: Dictionary = PBAudioDecode.decode_mono(r["stream"], 0)
		check_eq(d["sampleRate"], 48000, "원본 표본율 그대로")
		var pcm: PackedFloat32Array = d["samples"]
		var maxerr: float = 0.0
		for i in range(0, mini(pcm.size(), src48.size()), 7):
			maxerr = maxf(maxerr, absf(pcm[i] - 0.75 * src48[i]))
		check(maxerr < 1e-4, "채널 평균 다운믹스 (최대 오차 %s)" % String.num_scientific(maxerr))
		var d22: Dictionary = PBAudioDecode.decode_mono(r["stream"])
		_check_clicks(d22["samples"], 22050.0, 0.1, "48k → 22050 클릭 위치")
	# 24비트·32비트 부동소수점 + WAVE_FORMAT_EXTENSIBLE(엔진 로더가 직접 못 읽는 머리말)
	for v: Array in [[24, false, true, "24비트 확장 머리말"], [32, true, true, "32비트 float 확장 머리말"], [32, true, false, "32비트 float"], [8, false, false, "8비트"]]:
		var path: String = _dir + "v%d%s%s.wav" % [v[0], "f" if v[1] else "", "x" if v[2] else ""]
		_write_wav(path, [_src], SR, int(v[0]), bool(v[1]), bool(v[2]))
		var rr: Dictionary = PBAudioDecode.load_stream(path)
		check(rr["ok"], "%s 읽기" % v[3])
		if rr["ok"]:
			var dd: Dictionary = PBAudioDecode.decode_mono(rr["stream"], 0)
			var pcm2: PackedFloat32Array = dd["samples"]
			var e: float = 0.0
			for i in range(0, mini(pcm2.size(), _src.size()), 5):
				e = maxf(e, absf(pcm2[i] - _src[i]))
			check(e < (0.02 if int(v[0]) == 8 else 2e-4), "%s 값 (최대 오차 %s)" % [v[3], String.num_scientific(e)])
	# 잘린 WAV(data 길이가 파일보다 김)와 덧붙은 청크: 있는 만큼 읽고 엔진 경고 없음
	var full: PackedByteArray = FileAccess.get_file_as_bytes(_src_wav)
	var cut: PackedByteArray = full.slice(0, 44 + 2 * SR)   # 1초
	var rc: Dictionary = PBAudioDecode.load_buffer(cut, "wav")
	check(rc["ok"], "잘린 WAV는 있는 만큼")
	if rc["ok"]:
		check_near(float(rc["duration"]), 1.0, 1e-3, "잘린 WAV 길이 1초")
	var odd: PackedByteArray = full.slice(0, 12)
	var junk: PackedByteArray = "LIST".to_ascii_buffer()
	junk.append_array(PackedByteArray([5, 0, 0, 0, 1, 2, 3, 4, 5, 0]))   # 홀수 길이 + 채움 바이트
	odd.append_array(junk)
	odd.append_array(full.slice(12))
	var rj: Dictionary = PBAudioDecode.load_buffer(odd, "wav")
	check(rj["ok"] and absf(float(rj["duration"]) - 4.0) < 1e-6, "앞에 다른 청크가 있는 WAV")
	# 내용이 우선: 확장자가 mp3여도 WAV면 WAV
	var mis: String = _dir + "really_wav.mp3"
	_copy(_src_wav, mis)
	var rm: Dictionary = PBAudioDecode.load_stream(mis)
	check(rm["ok"] and rm["stream"] is AudioStreamWAV, "확장자보다 내용(매직 바이트) 우선")


func test_bad_files() -> void:
	section("깨진·지원하지 않는 파일")
	var corrupt: String = PBAudioDecode.ERR_CORRUPT
	var unsupported: String = PBAudioDecode.ERR_FORMAT
	check_eq(corrupt, "지원하지 않는 형식이거나 손상된 파일이에요", "웹과 같은 손상 문구")
	var cases: Array = []
	cases.append(["없는 파일", _dir + "nope.mp3", null, PBAudioDecode.ERR_READ])
	cases.append(["빈 파일", _dir + "empty.wav", PackedByteArray(), corrupt])
	cases.append(["무작위 바이트 .mp3", _dir + "rnd.mp3", _random_bytes(5000, 1), corrupt])
	cases.append(["무작위 바이트 .bin", _dir + "rnd.bin", _random_bytes(5000, 2), unsupported])
	var og: PackedByteArray = "OggS".to_ascii_buffer()
	og.append_array(_random_bytes(4000, 3))
	cases.append(["OggS + 쓰레기", _dir + "g.ogg", og, corrupt])
	var id3: PackedByteArray = PackedByteArray([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 16])
	id3.resize(4000)
	cases.append(["ID3 꼬리표만", _dir + "id3.mp3", id3, corrupt])
	var fl: PackedByteArray = "fLaC".to_ascii_buffer()
	fl.append_array(_random_bytes(500, 4))
	cases.append(["FLAC", _dir + "a.flac", fl, unsupported])
	var m4a: PackedByteArray = PackedByteArray([0, 0, 0, 32])
	m4a.append_array("ftypM4A ".to_ascii_buffer())
	m4a.append_array(_random_bytes(500, 5))
	cases.append(["M4A", _dir + "a.m4a", m4a, unsupported])
	var adts: PackedByteArray = PackedByteArray([0xFF, 0xF1, 0x50, 0x80, 0x02, 0x1F, 0xFC])
	adts.append_array(_random_bytes(500, 6))
	cases.append(["ADTS AAC", _dir + "a.aac", adts, unsupported])
	var txt: PackedByteArray = "이건 음원이 아니에요. 그냥 글자예요. 1234567890".to_utf8_buffer()
	cases.append(["텍스트 .txt", _dir + "a.txt", txt, unsupported])
	cases.append(["텍스트 .wav", _dir + "t.wav", txt, corrupt])
	var hdr_only: PackedByteArray = FileAccess.get_file_as_bytes(_src_wav).slice(0, 44)
	cases.append(["머리말만 있는 WAV", _dir + "h.wav", hdr_only, corrupt])
	var no_data: PackedByteArray = FileAccess.get_file_as_bytes(_src_wav).slice(0, 36)
	cases.append(["data 청크 없는 WAV", _dir + "nd.wav", no_data, corrupt])
	cases.append(["IMA ADPCM WAV", _dir + "adpcm.wav", _wav_header(0x11, 1, SR, 4, 1024), PBAudioDecode.ERR_WAV_CODEC])
	cases.append(["μ-law WAV", _dir + "ulaw.wav", _wav_header(7, 1, SR, 8, 1024), PBAudioDecode.ERR_WAV_CODEC])
	cases.append(["6채널 WAV", _dir + "six.wav", _wav_header(1, 6, SR, 16, 1200), PBAudioDecode.ERR_WAV_CHANNELS])
	cases.append(["표본율 0 WAV", _dir + "sr0.wav", _wav_header(1, 1, 0, 16, 1200), corrupt])
	for c: Array in cases:
		if c[2] != null:
			var f: FileAccess = FileAccess.open(c[1], FileAccess.WRITE)
			f.store_buffer(c[2])
			f.close()
		var r: Dictionary = PBAudioDecode.load_stream(c[1])
		check(not r["ok"] and r["stream"] == null, "%s → 실패" % c[0])
		check_eq(r["error"], c[3], "%s 문구" % c[0])
	check_eq(PBAudioDecode.load_stream("")["error"], PBAudioDecode.ERR_READ, "빈 경로")
	var dn: Dictionary = PBAudioDecode.decode_mono(null)
	check(not dn["ok"] and dn["error"] == PBAudioDecode.ERR_NO_STREAM, "null 스트림 디코드")
	var empty_wav: AudioStreamWAV = AudioStreamWAV.new()
	var de: Dictionary = PBAudioDecode.decode_mono(empty_wav)
	check(not de["ok"] and not String(de["error"]).is_empty(), "빈 스트림 디코드는 실패(오류 문구 있음)")


func test_ffmpeg_formats() -> void:
	section("MP3·OGG (ffmpeg)")
	if not _has_ffmpeg:
		log_line("건너뜀: ffmpeg 없음")
		return
	var cases: Array = [
		["mp3 44.1k", "a.mp3", ["-c:a", "libmp3lame", "-b:a", "192k"], AudioStreamMP3, 44100],
		["mp3 22.05k", "b.mp3", ["-ar", "22050", "-c:a", "libmp3lame", "-b:a", "96k"], AudioStreamMP3, 22050],
		["mp3 48k 스테레오", "c.mp3", ["-ar", "48000", "-ac", "2", "-c:a", "libmp3lame", "-b:a", "192k"], AudioStreamMP3, 48000],
		["ogg 44.1k", "a.ogg", ["-c:a", "libvorbis", "-q:a", "5"], AudioStreamOggVorbis, 44100],
		["ogg 48k 스테레오", "b.ogg", ["-ar", "48000", "-ac", "2", "-c:a", "libvorbis", "-q:a", "5"], AudioStreamOggVorbis, 48000],
	]
	for c: Array in cases:
		var out: String = _dir + String(c[1])
		if not _ffmpeg(_src_wav, out, c[2]):
			fail("%s 만들기" % c[0], "ffmpeg 실패")
			continue
		var r: Dictionary = PBAudioDecode.load_stream(out)
		check(r["ok"], "%s 읽기" % c[0])
		if not r["ok"]:
			continue
		check(is_instance_of(r["stream"], c[3]), "%s 스트림 종류" % c[0])
		check_eq(r["stream"].get_meta(&"pb_rate"), c[4], "%s 원본 표본율" % c[0])
		check_near(float(r["duration"]), 4.0, 0.03, "%s 길이" % c[0])
		var dn: Dictionary = PBAudioDecode.decode_mono(r["stream"], 0)
		check_eq(dn["sampleRate"], c[4], "%s 원본 표본율로 디코드" % c[0])
		check_near(float(dn["duration"]), 4.0, 0.03, "%s 디코드 길이" % c[0])
		_check_clicks(dn["samples"], float(dn["sampleRate"]), 2.0, "%s 클릭 위치(원본 표본율)" % c[0])
		var d22: Dictionary = PBAudioDecode.decode_mono(r["stream"], 22050)
		_check_clicks(d22["samples"], 22050.0, 2.0, "%s 클릭 위치(22050 Hz)" % c[0])
		check_eq(PBAudioDecode.native_rate(_strip_meta(r["stream"])), c[4], "%s 메타 없이도 머리말에서 표본율" % c[0])
	# 내용 우선: OGG를 .mp3 이름으로
	var mis: String = _dir + "ogg_named.mp3"
	_copy(_dir + "a.ogg", mis)
	var rm: Dictionary = PBAudioDecode.load_stream(mis)
	check(rm["ok"] and rm["stream"] is AudioStreamOggVorbis, "OGG 내용 + .mp3 이름 → OGG")
	# Opus는 지원하지 않음, MP2(Layer II)도 지원하지 않음, 잘린 OGG는 손상
	if _ffmpeg(_src_wav, _dir + "o.ogg", ["-c:a", "libopus"]):
		check_eq(PBAudioDecode.load_stream(_dir + "o.ogg")["error"], PBAudioDecode.ERR_FORMAT, "Ogg Opus → 지원하지 않는 형식")
	if _ffmpeg(_src_wav, _dir + "l2.mp3", ["-c:a", "mp2"]):
		check_eq(PBAudioDecode.load_stream(_dir + "l2.mp3")["error"], PBAudioDecode.ERR_FORMAT, "MPEG Layer II → 지원하지 않는 형식")
	var ogg: PackedByteArray = FileAccess.get_file_as_bytes(_dir + "a.ogg")
	check_eq(PBAudioDecode.load_buffer(ogg.slice(0, 3000), "ogg")["error"], PBAudioDecode.ERR_CORRUPT, "머리 패킷이 잘린 OGG → 손상")
	var mp3: PackedByteArray = FileAccess.get_file_as_bytes(_dir + "a.mp3")
	var garb: PackedByteArray = mp3.slice(0, 100)
	garb.append_array(_random_bytes(20000, 9))
	check_eq(PBAudioDecode.load_buffer(garb, "mp3")["error"], PBAudioDecode.ERR_CORRUPT, "MP3 머리 100바이트 + 쓰레기 → 손상")
	@warning_ignore("integer_division")
	var half_mp3: Dictionary = PBAudioDecode.load_buffer(mp3.slice(0, mp3.size() / 2), "mp3")
	check(half_mp3["ok"], "반만 남은 MP3도 읽는다(있는 만큼 재생)")


func test_decode_progress_thread() -> void:
	section("디코드 진행률·스레드")
	var s: AudioStream = PBAudioDecode.load_stream(_src_wav)["stream"]
	var seen: Array = []
	var labels: Array = []
	var one: Callable = func(p: float) -> void: seen.append(p)
	PBAudioDecode.decode_mono(s, 22050, one)
	check(seen.size() >= 2, "진행률을 여러 번 알림 (%d번)" % seen.size())
	var mono_ok: bool = true
	for i in range(1, seen.size()):
		mono_ok = mono_ok and float(seen[i]) >= float(seen[i - 1])
	check(mono_ok, "진행률은 줄지 않는다")
	check(not seen.is_empty() and float(seen[seen.size() - 1]) == 1.0, "마지막은 1.0")
	var two: Callable = func(_p: float, label: String) -> void: labels.append(label)
	PBAudioDecode.decode_mono(s, 22050, two)
	check(not labels.is_empty() and labels[0] == "오디오 디코딩 중", "인자 2개 콜백에는 라벨도")
	var stopper: Callable = func(p: float) -> bool: return p > 0.0
	var dc: Dictionary = PBAudioDecode.decode_mono(s, 22050, stopper)
	check(not dc["ok"] and dc["error"] == PBAudioDecode.ERR_CANCELLED, "콜백이 true면 취소")

	# 같은 스트림을 미리듣기로 재생하는 동안 다른 스레드에서 디코드 → 메인 스레드 결과와 같다
	var main_res: Dictionary = PBAudioDecode.decode_mono(s, 22050)
	_eng.preview(s, 0.0)
	var th: Thread = Thread.new()
	th.start(PBAudioDecode.decode_mono.bind(s, 22050, Callable()))
	var th2_task: int = WorkerThreadPool.add_task(func() -> void: PBAudioDecode.decode_mono(s, 11025))
	var done: bool = await wait_until(func() -> bool: return not th.is_alive(), 20.0)
	check(done, "스레드 디코드가 끝남")
	var th_res: Dictionary = th.wait_to_finish()
	WorkerThreadPool.wait_for_task_completion(th2_task)
	check(th_res["ok"] and th_res["samples"] == main_res["samples"], "스레드 결과 = 메인 스레드 결과(재생 중인 미리듣기와 무관)")
	check(_eng.preview_playing(), "디코드하는 동안 미리듣기 계속")
	_eng.stop_preview()

	# 4분짜리 곡 디코드 시간(ffmpeg가 있으면 스테레오 MP3, 없으면 WAV를 직접 써서)
	var long_path: String = _dir + "long.mp3"
	var made: bool = false
	if _has_ffmpeg:
		var out: Array = []
		var code: int = OS.execute(FFMPEG, ["-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=330:duration=240:sample_rate=44100",
			"-ac", "2", "-c:a", "libmp3lame", "-b:a", "192k", long_path], out, true)
		made = code == 0
	if not made:
		long_path = _dir + "long.wav"
		var pcm: PackedFloat32Array = PackedFloat32Array()
		pcm.resize(SR * 240)
		for i in pcm.size():
			pcm[i] = 0.3 * sin(TAU * 330.0 * float(i) / SR)
		write_wav_mono16(long_path, pcm, SR)
	var t0: int = Time.get_ticks_msec()
	var lr: Dictionary = PBAudioDecode.load_stream(long_path)
	var t1: int = Time.get_ticks_msec()
	var holder: Array = [{}]
	var worker: Thread = Thread.new()
	worker.start(func() -> void: holder[0] = PBAudioDecode.decode_mono(lr["stream"], 22050))
	var frames_during: int = 0
	while worker.is_alive():
		frames_during += 1
		await tree.process_frame
	worker.wait_to_finish()
	var t2: int = Time.get_ticks_msec()
	var ld: Dictionary = holder[0]
	log_line("4분 %s: 읽기 %d ms, 스레드 디코드 %d ms (메인 스레드는 그동안 %d 프레임 진행)" % [long_path.get_extension(), t1 - t0, t2 - t1, frames_during])
	check(ld["ok"] and absi((ld["samples"] as PackedFloat32Array).size() - 22050 * 240) < 100, "4분 곡 22050 Hz 표본 수")
	check(t2 - t1 < 10000, "4분 곡 디코드 10초 이내 (%d ms)" % (t2 - t1))
	check(frames_during > 10, "디코드 중에도 메인 스레드가 돈다")


# =====================================================================
#  음악 시계
# =====================================================================

func test_clock_leadin_and_rate() -> void:
	section("시계: 리드인·속도·매끄러움")
	var s: AudioStream = PBAudioDecode.load_stream(_src_wav)["stream"]
	_eng.music_load(s)
	check_eq(_eng.music_time(), 0.0, "불러온 뒤 시작 전 0")
	check(not _eng.music_playing() and not _eng.music_finished(), "시작 전 상태")
	_eng.music_start(2.0)
	var first: float = _eng.music_time()
	check(first >= -2.0 and first <= -1.85, "리드인 시작값 ≈ -2 (%.4f)" % first)
	check(_eng.music_playing(), "재생 중")
	var t0_us: int = Time.get_ticks_usec()
	var c0: float = first
	var prev: float = first
	var prev_us: int = t0_us
	var backwards: int = 0
	var max_jitter: float = 0.0
	var crossed_zero_at: float = -1.0
	var max_leadin_value: float = -INF
	while Time.get_ticks_usec() - t0_us < 4_500_000:
		await tree.process_frame
		var now_us: int = Time.get_ticks_usec()
		var c: float = _eng.music_time()
		if c < prev:
			backwards += 1
		var dw: float = float(now_us - prev_us) * 1e-6
		max_jitter = maxf(max_jitter, absf((c - prev) - dw))
		if c < 0.0:
			max_leadin_value = maxf(max_leadin_value, c)
		if crossed_zero_at < 0.0 and c >= 0.0:
			crossed_zero_at = float(now_us - t0_us) * 1e-6
		prev = c
		prev_us = now_us
	var elapsed: float = float(prev_us - t0_us) * 1e-6
	var rate: float = (prev - c0) / elapsed
	var dbg: Dictionary = _eng.debug_clock()
	log_line("시계 속도 %.5f (벽시계 대비), 프레임 간 최대 흔들림 %.2f ms, 0 통과 %.3f초, 원시값과 차이 %.2f ms" % [rate, max_jitter * 1000.0, crossed_zero_at, float(dbg["err"]) * 1000.0])
	check_eq(backwards, 0, "단조 증가(뒤로 가지 않음)")
	check_near(rate, 1.0, 0.02, "벽시계 대비 속도 ≈ 1 (%.4f; Dummy 드라이버는 부하가 크면 조금 느리게 믹스한다)" % rate)
	check(max_jitter < 0.004, "매끄러움: 프레임 사이 시계 증가 - 벽시계 증가 < 4 ms (%.2f ms)" % (max_jitter * 1000.0))
	check_near(crossed_zero_at, -first, 0.05, "시작값에서 벽시계로 흘러 0을 지난다 (%.3f초)" % crossed_zero_at)
	check(max_leadin_value < 0.0, "리드인 동안 음수")
	check(absf(float(dbg["err"])) < 0.01, "재생 위치 기반 원시 시계와 10 ms 안 (%.2f ms)" % (float(dbg["err"]) * 1000.0))


func test_clock_60fps() -> void:
	section("시계: 60 fps")
	var s: AudioStream = PBAudioDecode.load_stream(_src_wav)["stream"]
	var saved_fps: int = Engine.max_fps
	Engine.max_fps = 60
	_eng.music_load(s)
	_eng.music_start(0.5)
	await wait_seconds(0.5)
	var prev: float = _eng.music_time()
	var prev_us: int = Time.get_ticks_usec()
	var worst: float = 0.0
	var steps: Array[float] = []
	for i in 120:
		await tree.process_frame
		var now_us: int = Time.get_ticks_usec()
		var c: float = _eng.music_time()
		var dw: float = float(now_us - prev_us) * 1e-6
		# 보정은 시계 속도를 최대 ±8% 바꾼다(CLOCK_MAX_SLEW). 부하로 프레임이 길어지면 그만큼 차이가 커지므로 그 몫은 뺀다.
		worst = maxf(worst, absf((c - prev) - dw) - 0.08 * dw)
		steps.append(c - prev)
		prev = c
		prev_us = now_us
	Engine.max_fps = saved_fps
	steps.sort()
	log_line("60 fps: 프레임당 시계 증가 중앙값 %.2f ms, 최소 %.2f ms, 최대 %.2f ms, 벽시계와 최대 차이 %.2f ms" % [steps[60] * 1000.0, steps[0] * 1000.0, steps[119] * 1000.0, worst * 1000.0])
	check(worst < 0.002, "프레임마다 벽시계만큼 고르게 증가(속도 보정 몫을 빼고 차이 < 2 ms, 실제 %.2f ms)" % (worst * 1000.0))
	check(steps[0] > 0.0, "매 프레임 앞으로 간다(계단 없음)")


func test_clock_pause_resume() -> void:
	section("시계: 일시정지·재개")
	var s: AudioStream = PBAudioDecode.load_stream(_src_wav)["stream"]
	_eng.music_load(s)
	_eng.music_start(0.5)
	await wait_seconds(1.5)
	var player: AudioStreamPlayer = _eng.get_node(^"Music") as AudioStreamPlayer
	_eng.music_pause()
	var frozen: float = _eng.music_time()
	check(not _eng.music_playing(), "일시정지 중 music_playing false")
	check(player.stream_paused, "스트림 일시정지(stream_paused)")
	var pos_paused: float = player.get_playback_position()
	await wait_seconds(0.3)
	var pos_a: float = player.get_playback_position()
	await wait_seconds(0.3)
	check_eq(_eng.music_time(), frozen, "일시정지 동안 고정")
	# 엔진은 일시정지 때 믹스 버퍼 하나(약 12 ms)를 페이드아웃해 내보낸 뒤 멈춘다(딸깍 소리 방지). 그 뒤로는 그대로.
	check(pos_a - pos_paused >= 0.0 and pos_a - pos_paused < 0.03, "일시정지 때 진행은 페이드아웃 한 덩어리뿐 (%.1f ms)" % ((pos_a - pos_paused) * 1000.0))
	check_eq(player.get_playback_position(), pos_a, "일시정지 동안 재생 위치 고정(재개하면 그 자리부터: 잃거나 겹치는 소리 없음)")
	_eng.music_resume()
	var after: float = _eng.music_time()
	check_near(after, frozen, 0.002, "재개 직후 멈춘 값에서 이어진다 (%.4f → %.4f)" % [frozen, after])
	var prev: float = after
	var back: int = 0
	var t0: int = Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < 1_500_000:
		await tree.process_frame
		var c: float = _eng.music_time()
		if c < prev:
			back += 1
		prev = c
	check_eq(back, 0, "재개 뒤에도 단조 증가")
	check_near(prev - after, float(Time.get_ticks_usec() - t0) * 1e-6, 0.12, "재개 뒤 벽시계만큼 흐름")
	var err: float = float(_eng.debug_clock()["err"])
	log_line("재개 1.5초 뒤 원시 시계와 차이 %.2f ms" % (err * 1000.0))
	check(absf(err) < 0.03, "재개 뒤 원시 시계로 수렴 (%.2f ms)" % (err * 1000.0))
	# 리드인 중 일시정지
	_eng.music_start(2.0)
	await wait_seconds(0.5)
	_eng.music_pause()
	var fz: float = _eng.music_time()
	check(fz > -1.7 and fz < -1.3, "리드인 중에도 일시정지 (%.3f)" % fz)
	await wait_seconds(0.3)
	_eng.music_resume()
	await wait_seconds(0.3)
	check_near(_eng.music_time(), fz + 0.3, 0.06, "리드인 중 재개 뒤 계속 흐름")
	_eng.music_stop()
	check_eq(_eng.music_time(), 0.0, "멈추면 0")
	check(not _eng.music_playing() and not _eng.music_finished(), "멈춘 상태")


func test_clock_finish() -> void:
	section("시계: 곡 끝")
	var pcm: PackedFloat32Array = _src.slice(0, SR)   # 1초
	var p: String = _dir + "one.wav"
	write_wav_mono16(p, pcm, SR)
	var s: AudioStream = PBAudioDecode.load_stream(p)["stream"]
	_eng.music_load(s)
	_eng.music_start(0.3)
	var ended: bool = await wait_until(func() -> bool: return bool(_eng.music_finished()), 3.0)
	check(ended, "끝까지 재생하면 music_finished")
	var t_end: float = _eng.music_time()
	check(t_end > 0.85 and t_end < 1.3, "끝난 시각 ≈ 곡 길이 (%.3f)" % t_end)
	check(not _eng.music_playing(), "끝나면 music_playing false")
	await wait_seconds(0.3)
	check(_eng.music_time() > t_end + 0.2, "끝난 뒤에도 시계는 흐른다(게임이 마무리 시간을 잴 수 있게)")
	_eng.music_pause()
	check(_eng.music_finished(), "끝난 뒤 일시정지해도 finished")
	_eng.music_resume()
	check(_eng.music_finished() and not _eng.music_playing(), "재개해도 끝난 상태")
	# 리드인 0
	_eng.music_start(0.0)
	check(_eng.music_time() >= 0.0, "리드인 0이면 0부터")
	_eng.music_stop()
	_eng.music_load(null)
	_eng.music_start(1.0)
	check(not _eng.music_playing() and _eng.music_time() == 0.0, "곡 없이 시작하면 아무 일 없음")


func test_leadin_sample_accuracy() -> void:
	section("리드인 이음새(오프라인)")
	# 엔진이 리드인에 쓰는 구조(무음 + 곡 AudioStreamPlaylist)를 오프라인으로 믹스해 첫 클릭 위치를 본다
	var s: AudioStream = PBAudioDecode.load_stream(_src_wav)["stream"]
	var rate: int = int(AudioServer.get_mix_rate())
	var lead_frames: int = int(round(1.25 * rate))
	var sil: AudioStreamWAV = AudioStreamWAV.new()
	sil.format = AudioStreamWAV.FORMAT_16_BITS
	sil.mix_rate = rate
	var z: PackedByteArray = PackedByteArray()
	z.resize(lead_frames * 2)
	sil.data = z
	var pl: AudioStreamPlaylist = AudioStreamPlaylist.new()
	pl.loop = false
	pl.fade_time = 0.0
	pl.stream_count = 2
	pl.set_list_stream(0, sil)
	pl.set_list_stream(1, s)
	var pb: AudioStreamPlayback = pl.instantiate_playback()
	pb.start(0.0)
	var mono: PackedFloat32Array = PackedFloat32Array()
	while pb.is_playing() and mono.size() < rate * 7:
		var b: PackedVector2Array = pb.mix_audio(1.0, 4096)
		if b.is_empty():
			break
		for v: Vector2 in b:
			mono.append(v.x)
	var shifted: PackedFloat32Array = mono.slice(lead_frames)
	_check_clicks(shifted, float(rate), 0.1, "리드인 뒤 곡의 클릭이 정확한 자리")
	var first_nz: int = -1
	for i in mono.size():
		if absf(mono[i]) > 1e-6:
			first_nz = i
			break
	check(first_nz >= lead_frames and first_nz <= lead_frames + 4, "무음 뒤 곧바로 곡 시작 (첫 소리 %d, 리드인 %d 표본)" % [first_nz, lead_frames])


# =====================================================================
#  미리듣기
# =====================================================================

func test_preview() -> void:
	section("미리듣기")
	var s: AudioStream = PBAudioDecode.load_stream(_src_wav)["stream"]
	_eng.preview(s, 1.0)
	var d: Dictionary = _eng.debug_preview()
	check(d["active"] and d["playing"], "재생 시작")
	check_near(float(d["start"]), 0.0, 1e-6, "곡이 15초보다 짧으면 처음부터(구간 = 곡 전체)")
	check_near(float(d["length"]), 4.0, 1e-3, "구간 길이 = min(15, 곡 길이)")
	await wait_seconds(0.05)
	check(float(_eng.debug_preview()["gain"]) < 0.2, "페이드인 시작은 작게")
	await wait_seconds(0.6)
	var g_mid: float = float(_eng.debug_preview()["gain"])
	check(g_mid > 0.35 and g_mid < 0.95, "페이드인 중간 (%.2f)" % g_mid)
	await wait_seconds(0.6)
	check_near(float(_eng.debug_preview()["gain"]), 1.0, 1e-6, "페이드인 뒤 1")
	# 4초 구간: 2.4초부터 페이드아웃, 4초에 멈춤, 4.35초에 다시 시작
	await wait_seconds(1.6)
	var g_out: float = float(_eng.debug_preview()["gain"])
	check(g_out < 0.9, "끝 무렵 페이드아웃 (%.2f)" % g_out)
	await wait_until(func() -> bool: return not bool(_eng.debug_preview()["playing"]), 2.0)
	check(not _eng.debug_preview()["playing"] and _eng.preview_playing(), "구간 끝에서 쉬는 중")
	var again: bool = await wait_until(func() -> bool: return bool(_eng.debug_preview()["playing"]), 1.0)
	check(again, "쉼 뒤 다시 반복")
	_eng.stop_preview()
	check(not _eng.preview_playing(), "stop_preview")
	check(_eng.debug_preview()["playing"], "멈출 때 바로 끊지 않고 줄인다")
	var faded: bool = await wait_until(func() -> bool: return not bool(_eng.debug_preview()["playing"]), 0.6)
	check(faded, "0.25초 페이드 뒤 멈춤")
	# 긴 곡: 시작 위치 반영, 끝을 넘으면 끝에서 15초 앞
	var long_pcm: PackedFloat32Array = PackedFloat32Array()
	long_pcm.resize(SR * 20)
	var lp: String = _dir + "twenty.wav"
	write_wav_mono16(lp, long_pcm, SR)
	var ls: AudioStream = PBAudioDecode.load_stream(lp)["stream"]
	_eng.preview(ls, 3.0)
	check_near(float(_eng.debug_preview()["start"]), 3.0, 1e-6, "시작 위치 3초")
	await wait_seconds(0.3)
	var pos: float = float(_eng.debug_preview()["position"])
	check(pos > 3.0 and pos < 3.6, "3초부터 재생 (%.2f)" % pos)
	_eng.preview(ls, 99.0)
	check_near(float(_eng.debug_preview()["start"]), 5.0, 1e-6, "곡 끝을 넘으면 20-15=5초")
	# 다른 곡으로 바로 바꿔도 이전 것은 페이드아웃, 새 것은 시작
	_eng.preview(s, 0.0)
	check(_eng.preview_playing(), "곧바로 다른 곡 미리듣기")
	# 게임 시작은 미리듣기를 멈춘다
	_eng.music_load(s)
	_eng.music_start(0.5)
	check(not _eng.preview_playing(), "music_start가 미리듣기를 멈춘다")
	_eng.music_stop()
	_eng.preview(null, 0.0)
	check(not _eng.preview_playing(), "null이면 아무 일 없음")
	await wait_seconds(0.4)


# =====================================================================
#  도우미
# =====================================================================

## 4초 사인 스윕(200→1000 Hz, 0.3) + 0.4초 간격 클릭 8개(20표본 0.6→0 경사)
func _make_source(rate: int, sec: float) -> PackedFloat32Array:
	var n: int = int(sec * rate)
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t: float = float(i) / rate
		out[i] = 0.3 * sin(TAU * (200.0 * t + 100.0 * t * t))
	for c: float in CLICKS:
		var p: int = int(round(c * rate))
		for j in 20:
			out[p + j] += 0.6 * (1.0 - float(j) / 20.0)
	return out


## 각 클릭 예상 시각 ±50 ms 안에서 표본 차분이 가장 큰 곳을 찾아 예상 시각과 비교
func _check_clicks(x: PackedFloat32Array, rate: float, tol_ms: float, name: String) -> void:
	var worst: float = 0.0
	var detail: Array = []
	for c: float in CLICKS:
		var a: int = maxi(1, int((c - 0.05) * rate))
		var b: int = mini(x.size(), int((c + 0.05) * rate))
		var best: int = a
		var bv: float = -1.0
		for i in range(a, b):
			var dd: float = absf(x[i] - x[i - 1])
			if dd > bv:
				bv = dd
				best = i
		var off_ms: float = (float(best) / rate - c) * 1000.0
		detail.append(snappedf(off_ms, 0.01))
		worst = maxf(worst, absf(off_ms))
	check(worst <= tol_ms, "%s ±%.1f ms (어긋남 ms %s)" % [name, tol_ms, str(detail)])


func _zero_cross_freq(x: PackedFloat32Array, start: int, n: int, rate: int) -> float:
	var crossings: int = 0
	for i in range(start + 1, start + n):
		if (x[i - 1] < 0.0) != (x[i] < 0.0):
			crossings += 1
	return float(crossings) / 2.0 / (float(n) / rate)


func _wav16_to_float(w: AudioStreamWAV) -> PackedFloat32Array:
	var d: PackedByteArray = w.data
	var out: PackedFloat32Array = PackedFloat32Array()
	@warning_ignore("integer_division")
	out.resize(d.size() / 2)
	for i in out.size():
		out[i] = float(d.decode_s16(i * 2)) / 32767.0
	return out


## 채널 배열을 bits(8/16/24/32)·정수/부동소수점·확장 머리말 여부에 맞춰 WAV로 쓴다
func _write_wav(path: String, chans: Array, rate: int, bits: int, is_float: bool, extensible: bool) -> bool:
	var ch: int = chans.size()
	var n: int = (chans[0] as PackedFloat32Array).size()
	@warning_ignore("integer_division")
	var bps: int = bits / 8
	var data: PackedByteArray = PackedByteArray()
	data.resize(n * ch * bps)
	var o: int = 0
	for i in n:
		for c in ch:
			var v: float = clampf((chans[c] as PackedFloat32Array)[i], -1.0, 1.0)
			if is_float:
				data.encode_float(o, v)
			elif bits == 8:
				data.encode_u8(o, clampi(int(round(v * 127.0)) + 128, 0, 255))
			elif bits == 16:
				data.encode_s16(o, int(round(v * 32767.0)))
			elif bits == 24:
				var iv: int = int(round(v * 8388607.0))
				data.encode_u8(o, iv & 0xFF)
				data.encode_u8(o + 1, (iv >> 8) & 0xFF)
				data.encode_u8(o + 2, (iv >> 16) & 0xFF)
			else:
				data.encode_s32(o, int(round(v * 2147483647.0)))
			o += bps
	var tag: int = 3 if is_float else 1
	var fmt: PackedByteArray = PackedByteArray()
	fmt.resize(40 if extensible else 16)
	fmt.encode_u16(0, 0xFFFE if extensible else tag)
	fmt.encode_u16(2, ch)
	fmt.encode_u32(4, rate)
	fmt.encode_u32(8, rate * ch * bps)
	fmt.encode_u16(12, ch * bps)
	fmt.encode_u16(14, bits)
	if extensible:
		fmt.encode_u16(16, 22)
		fmt.encode_u16(18, bits)
		fmt.encode_u32(20, 3 if ch == 2 else 4)
		fmt.encode_u16(24, tag)
		var guid_tail: PackedByteArray = PackedByteArray([0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])
		for i in guid_tail.size():
			fmt[26 + i] = guid_tail[i]
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer("RIFF".to_ascii_buffer())
	f.store_32(4 + 8 + fmt.size() + 8 + data.size())
	f.store_buffer("WAVEfmt ".to_ascii_buffer())
	f.store_32(fmt.size())
	f.store_buffer(fmt)
	f.store_buffer("data".to_ascii_buffer())
	f.store_32(data.size())
	f.store_buffer(data)
	f.close()
	return true


func _wav_header(tag: int, ch: int, rate: int, bits: int, data_bytes: int) -> PackedByteArray:
	var b: PackedByteArray = PackedByteArray()
	b.resize(44 + data_bytes)
	b.encode_u32(0, 0x46464952)
	b.encode_u32(4, 36 + data_bytes)
	b.encode_u32(8, 0x45564157)
	b.encode_u32(12, 0x20746d66)
	b.encode_u32(16, 16)
	b.encode_u16(20, tag)
	b.encode_u16(22, ch)
	b.encode_u32(24, rate)
	@warning_ignore("integer_division")
	b.encode_u32(28, rate * ch * maxi(1, bits / 8))
	@warning_ignore("integer_division")
	b.encode_u16(32, ch * maxi(1, bits / 8))
	b.encode_u16(34, bits)
	b.encode_u32(36, 0x61746164)
	b.encode_u32(40, data_bytes)
	return b


func _random_bytes(n: int, seed_value: int) -> PackedByteArray:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var b: PackedByteArray = PackedByteArray()
	b.resize(n)
	for i in n:
		b[i] = rng.randi() & 0xFF
	return b


func _copy(from: String, to: String) -> void:
	var f: FileAccess = FileAccess.open(to, FileAccess.WRITE)
	f.store_buffer(FileAccess.get_file_as_bytes(from))
	f.close()


func _ffmpeg(src: String, dst: String, args: Array) -> bool:
	var full: PackedStringArray = PackedStringArray(["-loglevel", "error", "-y", "-i", src])
	for a: String in args:
		full.append(a)
	full.append(dst)
	var out: Array = []
	return OS.execute(FFMPEG, full, out, true) == 0 and FileAccess.file_exists(dst)


## 메타를 지운 같은 스트림(머리말에서 표본율을 읽는 경로 검사용)
func _strip_meta(s: AudioStream) -> AudioStream:
	var c: AudioStream = s.duplicate() as AudioStream
	c.remove_meta(&"pb_rate")
	c.remove_meta(&"pb_format")
	return c
