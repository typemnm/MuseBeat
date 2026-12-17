extends Node
## autoload Storage — 곡 라이브러리(웹 js/storage.js의 IndexedDB 대신 파일). 동기 API, 작은 JSON.
##   PBPaths.root() + "library/<id>/meta.json"      메타(listSongs가 읽는 것)
##   PBPaths.root() + "library/<id>/analysis.json"  Analysis(SPEC 2절)
##   PBPaths.root() + "library/<id>/audio.<ext>"    사용자가 고른 원본 음원 파일의 복사본
## - JSON은 원자적으로 쓴다(임시 파일 → 이름 바꾸기). 경로는 캐시하지 않고 매번 PBPaths.root()를 부른다.
## - add_song은 작업 스레드에서 불러도 안전하다(씬 트리를 건드리지 않음). 새 곡은 "library/.staging-<id>/"에 다 만든 뒤
##   폴더 이름을 바꿔 한 번에 나타난다(중간에 꺼져도 반쯤 만든 곡이 목록에 보이지 않는다).
## - 깨진 곡 폴더(meta/analysis/음원이 없거나 읽을 수 없음)는 목록에서 건너뛴다. 메타는 읽을 때 타입을 바로잡는다.
## - 곡 id: 's' + 36진 밀리초 + 36진 난수(웹 newId와 같은 모양). 영문 소문자·숫자만.

const LIB_DIR := "library/"
const STAGING_PREFIX := ".staging-"
const META_FILE := "meta.json"
const ANALYSIS_FILE := "analysis.json"
const COPY_CHUNK := 1024 * 1024
const META_MAX_BYTES := 4 * 1024 * 1024
const ANALYSIS_MAX_BYTES := 64 * 1024 * 1024
## 폴더 이름으로 받아들이는 id(직접 옮겨 온 폴더도 허용하되 경로 조작은 막는다)
const ID_PATTERN := "^[A-Za-z0-9_-]{1,64}$"
const _NO_PATCH_KEYS: Array[String] = ["analysis", "audioBlob", "audioPath", "audioFile", "id"]

var _mutex: Mutex = Mutex.new()
var _last_added_at: int = 0


func _ready() -> void:
	_cleanup_staging()


# ================================================================ 공개 API
## 곡 추가. info {title, artist, sourcePath, fileName, analysis(Dictionary), bpmOverride?} → 새 id. 실패하면 "".
## 원본 음원(sourcePath)을 COPY_CHUNK 단위로 복사한다. 작업 스레드에서 불러도 된다.
func add_song(info: Dictionary) -> String:
	var src: String = str(info.get("sourcePath", ""))
	var analysis_v: Variant = info.get("analysis")
	if src.is_empty() or not FileAccess.file_exists(src) or not (analysis_v is Dictionary):
		return ""
	var analysis: Dictionary = analysis_v
	var lib: String = library_dir()
	if lib.is_empty():
		return ""
	_mutex.lock()
	var id: String = _new_id(lib)
	var added_at: int = maxi(int(Time.get_unix_time_from_system() * 1000.0), _last_added_at + 1)
	_last_added_at = added_at
	var staging: String = lib + STAGING_PREFIX + id + "/"
	var made: Error = DirAccess.make_dir_recursive_absolute(staging)
	_mutex.unlock()
	if made != OK:
		return ""
	var file_name: String = str(info.get("fileName", "")) if typeof(info.get("fileName")) == TYPE_STRING else ""
	if file_name.is_empty():
		file_name = src.get_file()
	var audio_file: String = "audio." + _audio_ext(file_name, src)
	var meta: Dictionary = _meta_from_analysis(analysis)
	meta["id"] = id
	meta["title"] = _str_or(info.get("title"), "제목 없음")
	meta["artist"] = PBUtil.js_str(info.get("artist"))
	meta["best"] = _empty_best()
	meta["offsetMs"] = 0.0
	meta["bpmOverride"] = _valid_bpm(info.get("bpmOverride"))
	meta["addedAt"] = added_at
	meta["fileName"] = file_name
	meta["audioFile"] = audio_file
	var ok: bool = _copy_file(src, staging + audio_file) \
			and PBUtil.write_json_atomic(staging + ANALYSIS_FILE, analysis) \
			and PBUtil.write_json_atomic(staging + META_FILE, meta) \
			and DirAccess.rename_absolute(staging.trim_suffix("/"), lib + id) == OK
	if not ok:
		PBUtil.remove_dir_recursive(staging)
		return ""
	return id


## 메타 배열(addedAt 오름차순): {id,title,artist,bpm,bpmAuto,bpmOverride,duration,previewStart,levels,noteCounts,best,offsetMs,addedAt,fileName,audioFile}
## bpmAuto·bpmOverride는 float 또는 null, levels[d]는 수 또는 null, best[d]는 {score,rank,fullCombo,…} 또는 null.
func list_songs() -> Array:
	var lib: String = library_dir()
	var out: Array = []
	if lib.is_empty():
		return out
	for dir_name: String in DirAccess.get_directories_at(lib):
		if not _valid_id(dir_name):
			continue
		var meta: Dictionary = _read_meta(dir_name)
		if meta.is_empty():
			continue
		if not FileAccess.file_exists(_song_dir(dir_name) + ANALYSIS_FILE) or _audio_path(dir_name, meta).is_empty():
			continue
		out.append(meta)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["addedAt"]) != int(b["addedAt"]):
			return int(a["addedAt"]) < int(b["addedAt"])
		return String(a["id"]) < String(b["id"]))
	return out


## 메타 + {audioPath: 음원 복사본의 경로, analysis: Dictionary}. 없거나 깨졌으면 {}.
func get_song(id: String) -> Dictionary:
	if not _valid_id(id):
		return {}
	var meta: Dictionary = _read_meta(id)
	if meta.is_empty():
		return {}
	var audio: String = _audio_path(id, meta)
	var an: Variant = PBUtil.read_json(_song_dir(id) + ANALYSIS_FILE, ANALYSIS_MAX_BYTES)
	if audio.is_empty() or not (an is Dictionary):
		return {}
	meta["audioPath"] = audio
	meta["analysis"] = an
	return meta


## 메타만(analysis를 읽지 않음). 없거나 깨졌으면 {}.
func get_song_meta(id: String) -> Dictionary:
	if not _valid_id(id):
		return {}
	return _read_meta(id)


## patch: title, artist, offsetMs, bpmOverride(40..300이 아니면 null), best, analysis(→ bpm·duration·levels 등 파생 메타 갱신) 등.
## 웹 updateSong과 같이 그 밖의 키도 메타에 그대로 넣는다(analysis/audioPath/audioFile/id는 제외). 성공하면 true.
func update_song(id: String, patch: Dictionary) -> bool:
	if not _valid_id(id):
		return false
	_mutex.lock()
	var ok: bool = _update_locked(id, patch)
	_mutex.unlock()
	return ok


## 곡 폴더를 지운다. 지웠으면 true, 없거나 실패하면 false.
func delete_song(id: String) -> bool:
	if not _valid_id(id):
		return false
	_mutex.lock()
	var dir: String = _song_dir(id)
	var ok: bool = DirAccess.dir_exists_absolute(dir) and PBUtil.remove_dir_recursive(dir)
	_mutex.unlock()
	return ok


## 최고 점수만 남긴다. 신기록(그 난이도의 첫 기록 포함)이면 true. (웹 saveScore의 newBest)
func save_score(id: String, difficulty: String, result: Dictionary) -> bool:
	return bool(save_score_ex(id, difficulty, result)["newBest"])


## save_score와 같고 웹처럼 {newBest: bool, previous: 이전 최고 기록 Dictionary 또는 null}을 돌려준다(결과 화면용).
## 점수가 신기록이 아니어도 FULL COMBO/ALL PERFECT를 처음 얻었으면 그 표시만 기록에 더한다.
func save_score_ex(id: String, difficulty: String, result: Dictionary) -> Dictionary:
	var none: Dictionary = {"newBest": false, "previous": null}
	if not _valid_id(id) or not (difficulty in PBUtil.DIFFS) or result.is_empty():
		return none
	_mutex.lock()
	var r: Dictionary = _save_score_locked(id, difficulty, result)
	_mutex.unlock()
	return r


## 라이브러리 폴더(끝에 '/'). 없으면 만든다. 만들 수 없으면 "".
func library_dir() -> String:
	var lib: String = PBPaths.root() + LIB_DIR
	if not DirAccess.dir_exists_absolute(lib) and DirAccess.make_dir_recursive_absolute(lib) != OK:
		return ""
	return lib


## 웹 metaFromAnalysis: {bpm, bpmAuto, duration, previewStart, levels, noteCounts}
static func meta_from_analysis(an: Dictionary) -> Dictionary:
	return _meta_from_analysis(an)


# ================================================================ 내부
func _update_locked(id: String, patch: Dictionary) -> bool:
	var meta: Dictionary = _read_meta(id)
	if meta.is_empty():
		return false
	for k: Variant in patch:
		var key: String = str(k)
		if key in _NO_PATCH_KEYS:
			continue
		meta[key] = _valid_bpm(patch[k]) if key == "bpmOverride" else PBUtil.json_safe(patch[k])
	var an: Variant = patch.get("analysis")
	if an is Dictionary and not (an as Dictionary).is_empty():
		var derived: Dictionary = _meta_from_analysis(an)
		for k: String in derived:
			meta[k] = derived[k]
		if not PBUtil.write_json_atomic(_song_dir(id) + ANALYSIS_FILE, an):
			return false
	return PBUtil.write_json_atomic(_song_dir(id) + META_FILE, _norm_meta(meta, id))


func _save_score_locked(id: String, difficulty: String, result: Dictionary) -> Dictionary:
	var meta: Dictionary = _read_meta(id)
	if meta.is_empty():
		return {"newBest": false, "previous": null}
	var best: Dictionary = meta["best"]
	var prev: Variant = best.get(difficulty)
	var previous: Variant = (prev as Dictionary).duplicate(true) if prev is Dictionary else null
	var score: int = int(PBUtil.js_round(float(result["score"]))) if PBUtil.is_num(result.get("score")) else 0
	var rec: Dictionary = {
		"score": score,
		"rank": String(result["rank"]) if typeof(result.get("rank")) == TYPE_STRING else "",
		"fullCombo": PBUtil.truthy(result.get("fullCombo")),
		"allPerfect": PBUtil.truthy(result.get("allPerfect")),
	}
	if PBUtil.is_num(result.get("accuracy")):
		rec["accuracy"] = float(result["accuracy"])
	if PBUtil.is_num(result.get("maxCombo")):
		rec["maxCombo"] = int(result["maxCombo"])
	rec["playedAt"] = int(Time.get_unix_time_from_system() * 1000.0)
	var new_best: bool = prev == null or score > int((prev as Dictionary)["score"])
	if new_best:
		if prev != null:
			rec["fullCombo"] = bool(rec["fullCombo"]) or bool(prev["fullCombo"])
			rec["allPerfect"] = bool(rec["allPerfect"]) or bool(prev["allPerfect"])
		best[difficulty] = rec
	elif (bool(rec["fullCombo"]) and not bool(prev["fullCombo"])) or (bool(rec["allPerfect"]) and not bool(prev["allPerfect"])):
		prev["fullCombo"] = bool(prev["fullCombo"]) or bool(rec["fullCombo"])
		prev["allPerfect"] = bool(prev["allPerfect"]) or bool(rec["allPerfect"])
	else:
		return {"newBest": false, "previous": previous}
	var ok: bool = PBUtil.write_json_atomic(_song_dir(id) + META_FILE, meta)
	return {"newBest": new_best and ok, "previous": previous}


func _song_dir(id: String) -> String:
	return PBPaths.root() + LIB_DIR + id + "/"


func _valid_id(id: String) -> bool:
	return PBUtil.regex(ID_PATTERN).search(id) != null


## 메타 읽기 + 정규화. 읽을 수 없으면 {}.
func _read_meta(id: String) -> Dictionary:
	var raw: Variant = PBUtil.read_json(_song_dir(id) + META_FILE, META_MAX_BYTES)
	if not (raw is Dictionary):
		return {}
	return _norm_meta(raw, id)


## 음원 복사본 경로. meta.audioFile이 있으면 그것, 없으면 폴더에서 "audio.*"를 찾는다. 없으면 "".
func _audio_path(id: String, meta: Dictionary) -> String:
	var dir: String = _song_dir(id)
	var af: String = str(meta.get("audioFile", ""))
	if af.begins_with("audio.") and af.get_file() == af and FileAccess.file_exists(dir + af):
		return dir + af
	if not DirAccess.dir_exists_absolute(dir):
		return ""
	for f: String in PBUtil.list_files(dir):
		if f.begins_with("audio.") and not f.ends_with(PBUtil.PART_SUFFIX):
			return dir + f
	return ""


## 웹 newId와 같은 모양. 라이브러리와 작업 폴더 어디에도 없는 id(뮤텍스 안에서 부른다).
func _new_id(lib: String) -> String:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	var id: String = ""
	for attempt in 1000:
		id = "s" + _base36(int(Time.get_unix_time_from_system() * 1000.0)) + _base36(rng.randi_range(0, 999999999))
		if attempt > 0:
			id += _base36(attempt)
		if not DirAccess.dir_exists_absolute(lib + id) and not DirAccess.dir_exists_absolute(lib + STAGING_PREFIX + id):
			break
	return id


@warning_ignore("integer_division")
static func _base36(n: int) -> String:
	const DIGITS := "0123456789abcdefghijklmnopqrstuvwxyz"
	if n <= 0:
		return "0"
	var s: String = ""
	while n > 0:
		s = DIGITS[n % 36] + s
		n /= 36
	return s


## 시작할 때 지난 실행이 남긴 반쯤 만든 곡 폴더를 지운다.
func _cleanup_staging() -> void:
	var lib: String = PBPaths.root() + LIB_DIR
	if not DirAccess.dir_exists_absolute(lib):
		return
	for d: String in PBUtil.list_dirs(lib):
		if d.begins_with(STAGING_PREFIX):
			PBUtil.remove_dir_recursive(lib + d)


## 원본 확장자(소문자, 영문·숫자 1~8자). 알 수 없으면 "bin".
static func _audio_ext(file_name: String, src: String) -> String:
	for cand: String in [file_name.get_extension(), src.get_extension()]:
		var e: String = cand.to_lower()
		if PBUtil.regex("^[a-z0-9]{1,8}$").search(e) != null:
			return e
	return "bin"


## 큰 파일도 COPY_CHUNK씩 복사한다. 성공하면 true.
static func _copy_file(src: String, dst: String) -> bool:
	var fin: FileAccess = FileAccess.open(src, FileAccess.READ)
	if fin == null:
		return false
	var fout: FileAccess = FileAccess.open(dst, FileAccess.WRITE)
	if fout == null:
		fin.close()
		return false
	var total: int = fin.get_length()
	var done: int = 0
	var ok: bool = true
	while done < total:
		var chunk: PackedByteArray = fin.get_buffer(mini(COPY_CHUNK, total - done))
		if chunk.is_empty() or not fout.store_buffer(chunk):
			ok = false
			break
		done += chunk.size()
	fout.flush()
	if fout.get_error() != OK and fout.get_error() != ERR_FILE_EOF:
		ok = false
	fout.close()
	fin.close()
	return ok and done == total


static func _empty_best() -> Dictionary:
	var b: Dictionary = {}
	for d: String in PBUtil.DIFFS:
		b[d] = null
	return b


static func _valid_bpm(v: Variant) -> Variant:
	return float(v) if PBUtil.is_valid_bpm(v) else null


static func _num_or(v: Variant, fallback: float) -> float:
	return float(v) if PBUtil.is_num(v) else fallback


static func _str_or(v: Variant, fallback: String) -> String:
	var s: String = PBUtil.js_str(v)
	return s if not s.is_empty() else fallback


## 정수 값이면 int, 아니면 float
static func _num_value(f: float) -> Variant:
	return int(f) if floorf(f) == f and absf(f) < 9.0e15 else f


static func _meta_from_analysis(an: Dictionary) -> Dictionary:
	var levels: Dictionary = {}
	var counts: Dictionary = {}
	var charts: Variant = an.get("charts")
	for d: String in PBUtil.DIFFS:
		var c: Variant = charts.get(d) if charts is Dictionary else null
		levels[d] = null
		counts[d] = 0
		if c is Dictionary:
			var lv: Variant = (c as Dictionary).get("level")
			levels[d] = _num_value(float(lv)) if PBUtil.is_num(lv) else null
			var notes: Variant = (c as Dictionary).get("notes")
			counts[d] = (notes as Array).size() if notes is Array else 0
	var bpm_auto: Variant = an.get("bpmAuto")
	return {
		"bpm": _num_or(an.get("bpm"), 0.0),
		"bpmAuto": float(bpm_auto) if PBUtil.is_num(bpm_auto) else null,
		"duration": _num_or(an.get("duration"), 0.0),
		"previewStart": _num_or(an.get("previewStart"), 0.0),
		"levels": levels,
		"noteCounts": counts,
	}


## 저장된 메타(예전 기록·손으로 고친 파일 포함)를 계약한 모양과 타입으로 맞춘다. 모르는 키는 그대로 둔다.
static func _norm_meta(m: Dictionary, id: String) -> Dictionary:
	var out: Dictionary = m.duplicate(true)
	out["id"] = id
	out["title"] = String(m["title"]) if typeof(m.get("title")) == TYPE_STRING else _str_or(m.get("title"), "제목 없음")
	out["artist"] = String(m["artist"]) if typeof(m.get("artist")) == TYPE_STRING else PBUtil.js_str(m.get("artist"))
	out["bpm"] = _num_or(m.get("bpm"), 0.0)
	out["bpmAuto"] = float(m["bpmAuto"]) if PBUtil.is_num(m.get("bpmAuto")) else null
	out["bpmOverride"] = _valid_bpm(m.get("bpmOverride"))
	out["duration"] = _num_or(m.get("duration"), 0.0)
	out["previewStart"] = _num_or(m.get("previewStart"), 0.0)
	var lv_in: Variant = m.get("levels")
	var nc_in: Variant = m.get("noteCounts")
	var best_in: Variant = m.get("best")
	var levels: Dictionary = {}
	var counts: Dictionary = {}
	var best: Dictionary = {}
	for d: String in PBUtil.DIFFS:
		var lv: Variant = lv_in.get(d) if lv_in is Dictionary else null
		levels[d] = _num_value(float(lv)) if PBUtil.is_num(lv) else null
		var nc: Variant = nc_in.get(d) if nc_in is Dictionary else null
		counts[d] = maxi(0, int(nc)) if PBUtil.is_num(nc) and absf(float(nc)) < 1e12 else 0
		var b: Variant = best_in.get(d) if best_in is Dictionary else null
		best[d] = _norm_best(b)
	out["levels"] = levels
	out["noteCounts"] = counts
	out["best"] = best
	out["offsetMs"] = _num_or(m.get("offsetMs"), 0.0)
	var added: Variant = m.get("addedAt")
	out["addedAt"] = int(added) if PBUtil.is_num(added) and absf(float(added)) < 9.0e15 else 0
	out["fileName"] = String(m["fileName"]) if typeof(m.get("fileName")) == TYPE_STRING else ""
	out["audioFile"] = String(m["audioFile"]) if typeof(m.get("audioFile")) == TYPE_STRING else ""
	return out


## 최고 기록 하나: {score:int, rank:String, fullCombo:bool, allPerfect:bool, accuracy?, maxCombo?, playedAt?} 또는 null
static func _norm_best(b: Variant) -> Variant:
	if not (b is Dictionary) or not PBUtil.is_num((b as Dictionary).get("score")):
		return null
	var src: Dictionary = b
	var out: Dictionary = src.duplicate(true)
	out["score"] = int(clampf(float(src["score"]), -1.0e12, 1.0e12))
	out["rank"] = String(src["rank"]) if typeof(src.get("rank")) == TYPE_STRING else ""
	out["fullCombo"] = PBUtil.truthy(src.get("fullCombo"))
	out["allPerfect"] = PBUtil.truthy(src.get("allPerfect"))
	if out.has("accuracy"):
		out["accuracy"] = _num_or(src.get("accuracy"), 0.0)
	if out.has("maxCombo"):
		out["maxCombo"] = int(_num_or(src.get("maxCombo"), 0.0)) if absf(_num_or(src.get("maxCombo"), 0.0)) < 1e12 else 0
	if out.has("playedAt"):
		out["playedAt"] = int(_num_or(src.get("playedAt"), 0.0)) if absf(_num_or(src.get("playedAt"), 0.0)) < 9.0e15 else 0
	return out
