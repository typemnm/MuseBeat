extends "res://tests/test_base.gd"
## CORE: Storage autoload — 곡 추가(음원 복사, 스레드), 목록(깨진 폴더 건너뛰기), 메타 정규화(예전 기록·손으로 고친 파일),
## update_song(웹 updateSong 의미), save_score(최고 점수만), delete_song, 다시 시작(디스크에서 다시 읽기).

const StorageScript := preload("res://core/storage.gd")

var _wav: String = ""


func before_all() -> void:
	var pcm: PackedFloat32Array = PackedFloat32Array()
	pcm.resize(22050)
	for i in pcm.size():
		pcm[i] = 0.3 * sin(TAU * 330.0 * float(i) / 22050.0)
	_wav = make_temp_dir("src") + "Some Artist - 테스트 곡.wav"
	write_wav_mono16(_wav, pcm, 22050)


func _fresh() -> Node:
	use_fresh_data_dir()
	return add_node(StorageScript.new())


func _analysis(bpm: float = 128.0, n_easy: int = 3, with_auto: bool = true) -> Dictionary:
	var charts: Dictionary = {}
	var lv: int = 6
	for d: String in PBUtil.DIFFS:
		var notes: Array = []
		var n: int = n_easy if d == "easy" else n_easy * 2
		for i in n:
			notes.append({"t": 2.0 + i * 0.5, "lane": i % 6, "type": "tap"})
		charts[d] = {"version": 1, "difficulty": d, "level": lv, "notes": notes}
		lv += 5
	var an: Dictionary = {"bpm": bpm, "offset": 0.1, "duration": 95.5, "previewStart": 30.25, "charts": charts}
	if with_auto:
		an["bpmAuto"] = bpm
	return an


func _info(title: Variant = "테스트 곡", extra: Dictionary = {}) -> Dictionary:
	var info: Dictionary = {"title": title, "artist": "Some Artist", "sourcePath": _wav, "fileName": _wav.get_file(), "analysis": _analysis()}
	info.merge(extra, true)
	return info


func _lib() -> String:
	return PBPaths.root() + "library/"


func test_add_and_get() -> void:
	section("add_song / list_songs / get_song")
	var st: Node = _fresh()
	var id: String = st.call("add_song", _info())
	check(not id.is_empty(), "id를 돌려준다")
	check(PBUtil.regex("^s[0-9a-z]+$").search(id) != null, "id는 영문 소문자·숫자만(파일 이름으로 안전) — " + id)
	var dir: String = _lib() + id + "/"
	check(FileAccess.file_exists(dir + "meta.json") and FileAccess.file_exists(dir + "analysis.json") and FileAccess.file_exists(dir + "audio.wav"), "meta.json, analysis.json, audio.wav")
	check_eq(FileAccess.get_md5(dir + "audio.wav"), FileAccess.get_md5(_wav), "음원 복사본이 원본과 같다")
	var list: Array = st.call("list_songs")
	check_eq(list.size(), 1, "목록에 1곡")
	var m: Dictionary = list[0]
	var levels: Dictionary = {"easy": 6, "normal": 11, "hard": 16, "expert": 21}
	check_eq([m["id"], m["title"], m["artist"], m["bpm"], m["bpmAuto"], m["bpmOverride"], m["duration"], m["previewStart"], m["levels"], m["noteCounts"], m["offsetMs"], m["fileName"]],
		[id, "테스트 곡", "Some Artist", 128.0, 128.0, null, 95.5, 30.25, levels, {"easy": 3, "normal": 6, "hard": 6, "expert": 6}, 0.0, "Some Artist - 테스트 곡.wav"],
		"메타 필드(웹 metaFromAnalysis + 곡 정보)")
	check_eq(m["best"], {"easy": null, "normal": null, "hard": null, "expert": null}, "빈 최고 기록")
	check(typeof(m["addedAt"]) == TYPE_INT and int(m["addedAt"]) > 1700000000000, "addedAt은 밀리초 int")
	check_eq(typeof(m["levels"]["easy"]), TYPE_INT, "레벨은 int")
	var song: Dictionary = st.call("get_song", id)
	check_eq(song["audioPath"], dir + "audio.wav", "audioPath")
	check(_approx_eq(song["analysis"], _analysis()), "analysis 그대로")
	check(AudioStreamWAV.load_from_file(song["audioPath"]) != null, "복사본을 음원으로 읽을 수 있다")
	check_eq(st.call("get_song", "nope"), {}, "없는 id → {}")
	check_eq(st.call("get_song", "../" + id), {}, "경로 조작 id → {}")
	check_eq(st.call("get_song", ""), {}, "빈 id → {}")
	section("add_song 입력")
	var id2: String = st.call("add_song", _info(null, {"artist": null, "bpmOverride": 150}))
	var m2: Dictionary = st.call("get_song_meta", id2)
	check_eq([m2["title"], m2["artist"], m2["bpmOverride"]], ["제목 없음", "", 150.0], "제목 없음 → '제목 없음', bpmOverride 저장")
	var id3: String = st.call("add_song", _info("x", {"bpmOverride": 500, "fileName": ""}))
	var m3: Dictionary = st.call("get_song_meta", id3)
	check_eq([m3["bpmOverride"], m3["fileName"]], [null, _wav.get_file()], "범위 밖 bpmOverride → null, fileName이 없으면 원본 파일 이름")
	var an_old: Dictionary = _analysis(120.0, 3, false)
	var id4: String = st.call("add_song", _info("old", {"analysis": an_old}))
	check_eq(st.call("get_song_meta", id4)["bpmAuto"], null, "bpmAuto 없는 분석 → null")
	check_eq(st.call("add_song", _info("x", {"sourcePath": "/no/such/file.mp3"})), "", "없는 음원 → \"\"")
	check_eq(st.call("add_song", _info("x", {"sourcePath": ""})), "", "빈 경로 → \"\"")
	check_eq(st.call("add_song", _info("x", {"analysis": null})), "", "analysis 없음 → \"\"")
	var ext_src: String = make_temp_dir("ext") + "noext"
	DirAccess.copy_absolute(_wav, ext_src)
	var id5: String = st.call("add_song", _info("noext", {"sourcePath": ext_src, "fileName": "My Song.OGG"}))
	check(FileAccess.file_exists(_lib() + id5 + "/audio.ogg"), "확장자는 fileName에서(소문자)")
	var id6: String = st.call("add_song", _info("noext2", {"sourcePath": ext_src, "fileName": "weird.<>"}))
	check(FileAccess.file_exists(_lib() + id6 + "/audio.bin"), "알 수 없는 확장자 → audio.bin")
	var ids: Array = (st.call("list_songs") as Array).map(func(x: Dictionary) -> String: return x["id"])
	check_eq(ids, [id, id2, id3, id4, id5, id6], "addedAt 오름차순(같은 밀리초여도 추가 순서)")
	var staging: Array = Array(DirAccess.get_directories_at(_lib())).filter(func(d: String) -> bool: return d.begins_with("."))
	check_eq(staging, [], "작업 폴더가 남지 않음")


func _approx_eq(a: Variant, b: Variant) -> bool:
	return deep_equal(a, b)


func test_big_file_and_threads() -> void:
	section("큰 파일(여러 조각) 복사")
	var st: Node = _fresh()
	var big: String = make_temp_dir("big") + "big.mp3"
	var f: FileAccess = FileAccess.open(big, FileAccess.WRITE)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 3
	for i in 5:
		var chunk: PackedByteArray = PackedByteArray()
		chunk.resize(1024 * 1024 - 7)
		for j in range(0, chunk.size(), 4096):
			chunk[j] = rng.randi() % 256
		f.store_buffer(chunk)
	f.close()
	var t0: int = Time.get_ticks_msec()
	var id: String = st.call("add_song", _info("big", {"sourcePath": big, "fileName": "big.mp3"}))
	log_line("5MB 복사 %d ms" % (Time.get_ticks_msec() - t0))
	check(not id.is_empty(), "추가 성공")
	check_eq(FileAccess.get_md5(_lib() + id + "/audio.mp3"), FileAccess.get_md5(big), "5MB 파일이 바이트 단위로 같다")
	section("작업 스레드에서 동시에 추가")
	var threads: Array[Thread] = []
	for i in 4:
		var th: Thread = Thread.new()
		th.start(func() -> String: return st.call("add_song", _info("스레드 %d" % i)))
		threads.append(th)
	var got: Array = []
	for th in threads:
		got.append(th.wait_to_finish())
	check(got.all(func(x: String) -> bool: return not x.is_empty()), "4개 모두 성공")
	var uniq: Dictionary = {}
	for x: String in got:
		uniq[x] = true
	check_eq(uniq.size(), 4, "id가 모두 다르다")
	var list: Array = st.call("list_songs")
	check_eq(list.size(), 5, "목록에 5곡")
	var added: Array = list.map(func(m: Dictionary) -> int: return m["addedAt"])
	var sorted_added: Array = added.duplicate()
	sorted_added.sort()
	check_eq(added, sorted_added, "addedAt 오름차순")
	var uniq_at: Dictionary = {}
	for a: int in added:
		uniq_at[a] = true
	check_eq(uniq_at.size(), 5, "addedAt이 서로 다르다(순서가 정해짐)")


func test_broken_folders() -> void:
	section("깨진 곡 폴더는 건너뛴다")
	var st: Node = _fresh()
	var good: String = st.call("add_song", _info("정상"))
	var lib: String = _lib()
	var make_copy: Callable = func(name: String) -> String:
		var d: String = lib + name + "/"
		DirAccess.make_dir_recursive_absolute(d)
		for fn: String in ["meta.json", "analysis.json", "audio.wav"]:
			DirAccess.copy_absolute(lib + good + "/" + fn, d + fn)
		return d
	DirAccess.make_dir_recursive_absolute(lib + "emptydir")
	var d1: String = make_copy.call("nometa")
	DirAccess.remove_absolute(d1 + "meta.json")
	var d2: String = make_copy.call("garbagemeta")
	_write(d2 + "meta.json", PackedByteArray([0xFF, 0x00, 0xC3, 0x28]))
	var d3: String = make_copy.call("arraymeta")
	_write(d3 + "meta.json", "[1,2,3]".to_utf8_buffer())
	var d4: String = make_copy.call("noanalysis")
	DirAccess.remove_absolute(d4 + "analysis.json")
	var d5: String = make_copy.call("noaudio")
	DirAccess.remove_absolute(d5 + "audio.wav")
	var d6: String = make_copy.call("truncmeta")
	_write(d6 + "meta.json", "{\"title\": \"x\", \"bpm\"".to_utf8_buffer())
	var d7: String = make_copy.call("deepmeta")
	_write(d7 + "meta.json", ("[".repeat(20000) + "]".repeat(20000)).to_utf8_buffer())
	make_copy.call("bad name")
	var stg: String = make_copy.call(".staging-sxyz")
	_write(stg + ".hidden", PackedByteArray([1]))
	var hid: String = make_copy.call("withhidden")
	_write(hid + ".DS_Store", PackedByteArray([1]))
	_write(lib + "stray-file.json", "{}".to_utf8_buffer())
	var d8: String = make_copy.call("badanalysis")
	_write(d8 + "analysis.json", "not json".to_utf8_buffer())
	var list: Array = st.call("list_songs")
	var ids: Array = list.map(func(m: Dictionary) -> String: return m["id"])
	ids.sort()
	var want: Array = [good, "badanalysis"]
	want.sort()
	check_eq(ids.filter(func(x: String) -> bool: return x != "withhidden"), want, "정상 곡만(analysis 내용은 목록에서 읽지 않으므로 badanalysis는 보임)")
	check_eq(st.call("get_song", "badanalysis"), {}, "analysis가 깨진 곡은 get_song → {}")
	check_eq(st.call("get_song", "noaudio"), {}, "음원이 없는 곡 → {}")
	check_eq(st.call("get_song", "garbagemeta"), {}, "meta가 깨진 곡 → {}")
	check(not (st.call("update_song", "garbagemeta", {"title": "x"}) as bool), "meta가 깨진 곡은 update 실패")
	check(not (st.call("save_score", "nometa", "easy", {"score": 1}) as bool), "meta 없는 곡은 save_score 실패")
	check(st.call("delete_song", "garbagemeta"), "깨진 곡도 delete_song으로 지울 수 있다")
	check(st.call("delete_song", "withhidden") and not DirAccess.dir_exists_absolute(hid), "숨김 파일이 든 곡 폴더도 지운다")
	check(not DirAccess.dir_exists_absolute(d2), "폴더가 사라짐")
	section("시작할 때 작업 폴더 정리")
	var st2: Node = add_node(StorageScript.new())
	check(not DirAccess.dir_exists_absolute(lib + ".staging-sxyz"), "새 Storage의 _ready가 남은 .staging-* 폴더를 지운다")
	check_eq((st2.call("list_songs") as Array).size(), 2, "다시 시작해도 같은 목록")


func test_normalise_old_records() -> void:
	section("예전 기록·손으로 고친 meta.json")
	var st: Node = _fresh()
	var id: String = st.call("add_song", _info("원래"))
	var path: String = _lib() + id + "/meta.json"
	var raw: Dictionary = PBUtil.read_json(path)
	raw.erase("bpmOverride")
	raw.erase("bpmAuto")
	raw.erase("audioFile")
	check(PBUtil.write_json_atomic(path, raw), "v1.0 모양 메타 쓰기")
	var m: Dictionary = st.call("get_song_meta", id)
	check_eq([m["bpmOverride"], m["bpmAuto"]], [null, null], "없는 bpmOverride/bpmAuto → null (웹 normMeta)")
	check(not (st.call("get_song", id) as Dictionary).is_empty(), "audioFile이 없어도 폴더에서 audio.*를 찾는다")
	raw = {"id": "다른id", "title": 5, "artist": ["x"], "bpm": "fast", "bpmAuto": "x", "bpmOverride": 999, "duration": null, "previewStart": -1,
		"levels": {"easy": "7", "normal": 11.5, "hard": null}, "noteCounts": {"easy": -3, "normal": "9", "hard": 1e300},
		"best": {"easy": {"score": "x"}, "normal": {"score": 900000.0, "rank": 5, "fullCombo": 1}, "hard": "S", "expert": {"score": 1, "rank": "D", "maxCombo": "lots"}},
		"offsetMs": "12", "addedAt": "yesterday", "fileName": 7, "extra": {"keep": true}}
	PBUtil.write_json_atomic(path, raw)
	m = st.call("get_song_meta", id)
	check_eq(m["id"], id, "id는 폴더 이름")
	check_eq([m["title"], m["artist"], m["bpm"], m["bpmAuto"], m["bpmOverride"], m["duration"], m["previewStart"]],
		["5", "x", 0.0, null, null, 0.0, -1.0], "잘못된 타입 → 안전한 값")
	check_eq(m["levels"], {"easy": null, "normal": 11.5, "hard": null, "expert": null}, "levels 4개, 수가 아니면 null")
	check_eq(m["noteCounts"], {"easy": 0, "normal": 0, "hard": 0, "expert": 0}, "noteCounts는 0 이상 int")
	check_eq(m["best"]["easy"], null, "점수가 수가 아닌 기록 → null")
	check_eq([m["best"]["normal"]["score"], m["best"]["normal"]["rank"], m["best"]["normal"]["fullCombo"]], [900000, "", true], "기록 필드 타입 보정")
	check_eq(typeof(m["best"]["normal"]["score"]), TYPE_INT, "score는 int")
	check_eq(m["best"]["hard"], null, "문자열 기록 → null")
	check_eq(m["best"]["expert"]["maxCombo"], 0, "maxCombo 보정")
	check_eq([m["offsetMs"], m["addedAt"], m["fileName"]], [0.0, 0, ""], "offsetMs·addedAt·fileName")
	check_eq(m["extra"], {"keep": true}, "모르는 키는 유지")
	check_eq((st.call("list_songs") as Array).size(), 1, "목록에도 나온다")
	check(st.call("save_score", id, "easy", {"score": 10, "rank": "D"}), "보정된 메타 위에 기록 저장")


func test_update_song() -> void:
	section("update_song")
	var st: Node = _fresh()
	var id: String = st.call("add_song", _info())
	check(st.call("update_song", id, {"title": "새 제목", "artist": "새 가수", "offsetMs": -25}), "제목·가수·오프셋")
	var m: Dictionary = st.call("get_song_meta", id)
	check_eq([m["title"], m["artist"], m["offsetMs"]], ["새 제목", "새 가수", -25.0], "반영됨")
	for c: Array in [[150, 150.0, "150"], [174.5, 174.5, "174.5"], [40, 40.0, "하한 40"], [500, null, "범위 밖 500"], ["120", null, "문자열"], [null, null, "null(자동 감지)"], [NAN, null, "NaN"]]:
		st.call("update_song", id, {"bpmOverride": c[0]})
		check_eq(st.call("get_song_meta", id)["bpmOverride"], c[1], "bpmOverride %s → %s" % [c[2], c[1]])
	st.call("save_score", id, "normal", {"score": 900000, "rank": "A"})
	check(st.call("get_song_meta", id)["best"]["normal"] != null, "기록이 있다")
	var empty_best: Dictionary = {"easy": null, "normal": null, "hard": null, "expert": null}
	var an2: Dictionary = _analysis(87.0, 5)
	an2.erase("bpmAuto")
	an2["duration"] = 61.0
	an2["charts"]["hard"]["level"] = 19
	check(st.call("update_song", id, {"analysis": an2, "best": empty_best, "bpmOverride": 87}), "채보 재생성(analysis + 기록 초기화 + bpmOverride)")
	m = st.call("get_song_meta", id)
	check_eq([m["bpm"], m["bpmAuto"], m["duration"], m["levels"]["hard"], m["noteCounts"]["easy"], m["noteCounts"]["hard"], m["bpmOverride"]],
		[87.0, null, 61.0, 19, 5, 10, 87.0], "파생 메타 갱신(bpmAuto 없으면 null)")
	check_eq(m["best"], empty_best, "기록 초기화")
	check(deep_equal(PBUtil.read_json(_lib() + id + "/analysis.json"), an2), "analysis.json 교체")
	check(not m.has("analysis"), "analysis는 메타에 들어가지 않는다")
	st.call("update_song", id, {"id": "hacked", "audioPath": "/etc/passwd", "audioFile": "../x", "custom": [1, NAN]})
	m = st.call("get_song_meta", id)
	check_eq([m["id"], m.has("audioPath"), m["audioFile"], m["custom"]], [id, false, "audio.wav", [1, null]], "id·audioPath·audioFile은 바꾸지 않고, 그 밖의 키는 저장(NaN → null)")
	check(st.call("update_song", id, {"analysis": {}}), "빈 analysis는 무시")
	check_eq(st.call("get_song_meta", id)["bpm"], 87.0, "빈 analysis로 메타가 지워지지 않음")
	check(not (st.call("update_song", "nope", {"title": "x"}) as bool), "없는 곡 → false")
	check(not (st.call("update_song", "../x", {"title": "x"}) as bool), "잘못된 id → false")
	section("다시 시작")
	var st2: Node = add_node(StorageScript.new())
	var m2: Dictionary = st2.call("get_song_meta", id)
	check_eq([m2["title"], m2["bpm"], m2["bpmOverride"], m2["offsetMs"]], ["새 제목", 87.0, 87.0, -25.0], "새 인스턴스가 같은 값을 읽는다")


func test_save_score() -> void:
	section("save_score")
	var st: Node = _fresh()
	var id: String = st.call("add_song", _info())
	var best: Callable = func(d: String) -> Variant: return st.call("get_song_meta", id)["best"][d]
	check(st.call("save_score", id, "hard", {"score": 900000.4, "rank": "A", "fullCombo": false, "allPerfect": false, "accuracy": 93.5, "maxCombo": 120}), "첫 기록 → true")
	var b: Dictionary = best.call("hard")
	check_eq([b["score"], b["rank"], b["fullCombo"], b["allPerfect"], b["accuracy"], b["maxCombo"]], [900000, "A", false, false, 93.5, 120], "{score(반올림), rank, fullCombo, …}")
	check(typeof(b["playedAt"]) == TYPE_INT, "playedAt")
	check(not (st.call("save_score", id, "hard", {"score": 800000, "rank": "B"}) as bool), "낮은 점수 → false")
	check_eq(best.call("hard")["score"], 900000, "기록 유지")
	check(not (st.call("save_score", id, "hard", {"score": 900000, "rank": "A"}) as bool), "같은 점수 → false")
	var r: Dictionary = st.call("save_score_ex", id, "hard", {"score": 950000, "rank": "S"})
	check_eq([r["newBest"], r["previous"]["score"], r["previous"]["rank"]], [true, 900000, "A"], "높은 점수 → true, 이전 기록을 함께 돌려준다")
	check(not (st.call("save_score", id, "hard", {"score": 700000, "rank": "C", "fullCombo": true}) as bool), "낮은 점수의 FULL COMBO → false")
	check_eq([best.call("hard")["score"], best.call("hard")["fullCombo"]], [950000, true], "점수는 그대로, FULL COMBO 표시만 더한다(웹과 같음)")
	check(st.call("save_score", id, "hard", {"score": 960000, "rank": "S", "fullCombo": false}), "FC 없는 신기록 → true")
	check_eq(best.call("hard")["fullCombo"], true, "한 번 얻은 FULL COMBO는 유지")
	check_eq([best.call("easy"), best.call("normal"), best.call("expert")], [null, null, null], "다른 난이도는 그대로")
	check(st.call("save_score", id, "easy", {"rank": "D"}), "점수 없음 → 0점 첫 기록")
	check_eq(best.call("easy")["score"], 0, "0점")
	check(st.call("save_score", id, "normal", {"score": NAN}), "NaN 점수 → 0점 첫 기록")
	check(not (st.call("save_score", id, "insane", {"score": 1}) as bool), "없는 난이도 → false")
	check(not (st.call("save_score", "nope", "easy", {"score": 1}) as bool), "없는 곡 → false")
	check(not (st.call("save_score", id, "easy", {}) as bool), "빈 결과 → false")
	var st2: Node = add_node(StorageScript.new())
	check_eq(st2.call("get_song_meta", id)["best"]["hard"]["score"], 960000, "다시 시작해도 기록 유지")


func test_delete() -> void:
	section("delete_song")
	var st: Node = _fresh()
	var a: String = st.call("add_song", _info("A"))
	var b: String = st.call("add_song", _info("B"))
	check(st.call("delete_song", a), "지우기 → true")
	check(not DirAccess.dir_exists_absolute(_lib() + a), "폴더가 사라짐")
	check_eq((st.call("list_songs") as Array).map(func(m: Dictionary) -> String: return m["id"]), [b], "목록에서 빠짐")
	check(not (st.call("delete_song", a) as bool), "이미 없는 곡 → false")
	check(not (st.call("delete_song", "..") as bool), "'..' → false")
	check(not (st.call("delete_song", "") as bool), "빈 id → false")
	check(DirAccess.dir_exists_absolute(_lib() + b), "다른 곡은 그대로")
	var st2: Node = add_node(StorageScript.new())
	check_eq((st2.call("list_songs") as Array).size(), 1, "다시 시작해도 지운 곡은 없다")


func test_atomic_writes() -> void:
	section("원자적 쓰기")
	var st: Node = _fresh()
	var id: String = st.call("add_song", _info())
	for i in 30:
		st.call("update_song", id, {"offsetMs": i})
	var parts: Array = Array(DirAccess.get_files_at(_lib() + id)).filter(func(f: String) -> bool: return f.ends_with(".part"))
	check_eq(parts, [], "임시 파일이 남지 않음")
	var meta_path: String = _lib() + id + "/meta.json"
	var text: String = FileAccess.get_file_as_string(meta_path)
	DirAccess.remove_absolute(meta_path)
	_write(meta_path + ".4242-1.part", text.to_utf8_buffer())
	check_eq(st.call("get_song_meta", id)["offsetMs"], 29.0, "교체 순간(본 파일 없음)이면 임시 파일에서 읽는다")
	check(st.call("update_song", id, {"offsetMs": 5}), "그 상태에서도 갱신된다")
	check_eq(st.call("get_song_meta", id)["offsetMs"], 5.0, "갱신 후 값")


func test_autoload() -> void:
	section("autoload")
	var st: Node = root.get_node("Storage")
	check_eq(st.get_script(), StorageScript, "Storage는 core/storage.gd")
	use_fresh_data_dir()
	check_eq(st.call("list_songs"), [], "경로를 캐시하지 않는다(새 PB_DATA_DIR → 빈 목록)")
	var id: String = st.call("add_song", _info())
	check_eq((st.call("list_songs") as Array).size(), 1, "autoload로 추가·목록")
	check(DirAccess.dir_exists_absolute(PBPaths.root() + "library/" + id), "새 PB_DATA_DIR 아래에 저장")


func _write(path: String, bytes: PackedByteArray) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
