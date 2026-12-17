extends RefCounted
## 최근에 쓴 곡 3개의 AudioStream 캐시(웹 ui.js의 bufCache/loadBuffer). 곡 선택(미리듣기), 채보 재생성, 곡 추가가 함께 쓴다.
## 플레이 화면도 쓸 수 있다: const SongCache := preload("res://ui/select/song_cache.gd")
##   var s: AudioStream = SongCache.get_cached(id)                  # 없으면 null(캐시에서 가장 최근으로 올림)
##   var r: Dictionary = await SongCache.load_async(id, audio_path)  # {ok, stream, duration, error}. 파일 읽기는 작업 스레드
## 같은 곡을 동시에 여러 번 요청하면 읽기는 한 번만 한다.

const Bg := preload("res://ui/select/bg.gd")
const MAX_ENTRIES := 3

static var _entries: Array = []        # [[id, stream]] 가장 최근이 앞
static var _pending: Dictionary = {}   # id → _Load


class _Load extends RefCounted:
	signal done(result: Dictionary)


## 캐시에서 꺼낸다(맞으면 가장 최근으로). 없으면 null.
static func get_cached(id: String) -> AudioStream:
	for i in _entries.size():
		var e: Array = _entries[i]
		if String(e[0]) == id:
			_entries.remove_at(i)
			_entries.push_front(e)
			return e[1] as AudioStream
	return null


static func put(id: String, stream: AudioStream) -> void:
	if id.is_empty() or stream == null:
		return
	drop(id)
	_entries.push_front([id, stream])
	while _entries.size() > MAX_ENTRIES:
		_entries.pop_back()


static func drop(id: String) -> void:
	for i in range(_entries.size() - 1, -1, -1):
		if String(_entries[i][0]) == id:
			_entries.remove_at(i)


static func clear() -> void:
	_entries.clear()


## 캐시에 든 곡 id(가장 최근이 앞). 테스트용.
static func ids() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	for e: Array in _entries:
		out.append(String(e[0]))
	return out


## 지금 읽는 중인 곡 수(테스트용)
static func loading_count() -> int:
	return _pending.size()


## 캐시에 있으면 바로, 없으면 작업 스레드에서 PBAudioDecode.load_stream으로 읽어 캐시에 넣는다.
## → {ok: bool, stream: AudioStream|null, duration: float, error: String}
static func load_async(id: String, path: String) -> Dictionary:
	var hit: AudioStream = get_cached(id)
	if hit != null:
		return {"ok": true, "stream": hit, "duration": hit.get_length(), "error": ""}
	if _pending.has(id):
		var waiting: _Load = _pending[id]
		return await waiting.done
	if path.is_empty():
		return {"ok": false, "stream": null, "duration": 0.0, "error": "음원 데이터를 찾을 수 없습니다"}
	var ld: _Load = _Load.new()
	_pending[id] = ld
	var r: Variant = await Bg.run(func() -> Variant: return PBAudioDecode.load_stream(path))
	_pending.erase(id)
	var res: Dictionary = r if r is Dictionary else {"ok": false, "stream": null, "duration": 0.0, "error": "음원 데이터를 찾을 수 없습니다"}
	if bool(res.get("ok", false)) and res.get("stream") is AudioStream:
		put(id, res["stream"])
	ld.done.emit(res)
	return res
