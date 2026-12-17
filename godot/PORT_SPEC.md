# PRISMA BEAT — Godot 4 포팅 명세 (모든 에이전트 공통 계약)

웹 버전(저장소 루트의 `index.html`, `js/`, `css/`)을 Godot 4.7로 옮긴다. 웹 버전은 지우지 않고 **동작 기준(reference)** 으로 둔다.
게임 규칙·데이터 형식·디자인 언어는 루트 `SPEC.md`가 그대로 계약이다. 이 문서는 Godot 쪽 구조와 모듈 간 API만 정한다.
둘이 어긋나면: 게임 규칙·수치·문구는 `SPEC.md`와 웹 코드, Godot 구조·API는 이 문서.

## 0. 제약
- Godot **4.7 stable**, 렌더러 `gl_compatibility`, **GDScript만**(C#·GDExtension·애드온·외부 에셋 없음). 정적 타입을 쓴다(`var x: int`, 반환 타입 명시).
- 프로젝트 루트는 `godot/`. 사용자는 Godot 에디터로 이 폴더를 열거나 내보낸 실행 파일로 실행한다.
- 이미지·음원·폰트 파일을 저장소에 넣지 않는다. 그래픽은 전부 코드(`_draw`, StyleBox, 셰이더)로 그리고, 효과음은 PCM을 코드로 합성한다. 폰트는 `SystemFont`(이름 순서: Pretendard, Noto Sans KR, Malgun Gothic, Apple SD Gothic Neo, Noto Sans CJK KR, sans-serif).
- **오리지널 유지**: 기존 상용 게임이나 유명 아트워크의 이름·로고·캐릭터·아트·효과음·UI 레이아웃을 복제하지 않는다. `SPEC.md` 4절의 자체 디자인 언어만 따른다. 로고는 육각 보석 모티프(프리즘+빛줄기+무지개 금지).
- UI 문구는 한국어. 웹 버전의 문구와 어조를 그대로 옮긴다.
- 화면(UI)은 `.tscn`을 손으로 쓰지 말고 **코드로 노드를 만든다**. `.tscn`은 `main.tscn` 하나만.
- 메인 스레드에서 긴 작업 금지(디코드·분석·파일 복사는 `Thread`/`WorkerThreadPool`).
- 실행 로그에 스크립트 오류·경고가 없어야 한다.
- 모듈 사이 참조는 autoload 이름이나 `preload("res://...")` 상수로 한다. 다른 담당의 파일은 고치지 않는다. 계약을 바꿔야 하면 바꾸지 말고 보고서의 "계약 변경 요청"에 적는다.

## 1. 파일 소유권
| 담당 | 파일 (`godot/` 기준) |
|---|---|
| SCAFFOLD | `project.godot`, `main.tscn`, `.gitignore`, `tests/run.gd`, `tests/ui_run.gd`, `tests/README.md`, 아래 autoload·클래스의 자리표시 스텁 |
| CHARTGEN | `chartgen/**`, `tests/chartgen_*`, `tests/golden/**`, `tools/make-golden.js` |
| AUDIO | `audio/**`, `tests/audio_*` |
| CORE | `core/**`, `tests/core_*` |
| GAME | `game/**`, `tests/game_*` |
| UIKIT | `ui/theme.gd`, `ui/kit/**`, `ui/router.gd`, `ui/background.gd`, `ui/screens/title.gd`, `tests/ui_kit_*` |
| SHELL-A | `ui/screens/select.gd`, `ui/select/**`(곡 추가, 곡 메뉴와 그 모달들), `tests/ui_select_*` |
| SHELL-B | `ui/screens/settings.gd`, `ui/screens/play.gd`, `ui/screens/result.gd`, `ui/settings/**`(키 설정, 오프셋 측정), `tests/ui_play_*`, `tests/ui_settings_*` |
| INTEGRATE | 전체(통합 수정), `README.md`, `export_presets.cfg`, `tests/flow_*` |

Autoload(이 순서): `Settings`=`core/settings.gd`, `Storage`=`core/storage.gd`, `AudioEngine`=`audio/audio_engine.gd`. 메인 씬 `main.tscn`의 루트 스크립트는 `ui/router.gd`.

## 2. 데이터 형식
`SPEC.md` 2절의 Chart / Analysis / Settings / Result를 **키 이름까지 그대로** Dictionary로 쓴다(JSON으로 저장·교환, 웹 버전의 `.pbchart.json`과 호환).
- 숫자는 JSON 왕복 뒤 float가 되므로 `lane` 등은 읽을 때 `int()`로 변환한다.
- Settings의 `keysTap`/`keysFlick`은 Godot **물리 키코드(int, `InputEventKey.physical_keycode`)** 배열. 기본값 탭 `S D F J K L`, 플릭 `W E R U I O`.
- Settings에 Godot 전용 키 추가: `fullscreen:false`, `vsync:true`, `maxFps:0`(0=제한 없음).
- 저장 위치는 전부 `PBPaths.root()`(`core/paths.gd`) 아래: 환경변수 `PB_DATA_DIR`가 있으면 그 폴더, 없으면 `user://`. 테스트는 반드시 임시 폴더를 `PB_DATA_DIR`로 준다.
  - `settings.json`, `ui_state.json`, `library/<id>/meta.json`, `library/<id>/analysis.json`, `library/<id>/audio.<ext>`(원본 파일 복사본).

## 3. 모듈 API

### CORE
```gdscript
# core/paths.gd  (class_name PBPaths)
static func root() -> String            # 끝에 '/' 포함
# core/util.gd   (class_name PBUtil)
const BPM_MIN := 40.0; const BPM_MAX := 300.0
static func is_valid_bpm(v: Variant) -> bool
static func format_bpm(v: Variant) -> String            # 웹 PB.Core.formatBpm과 같은 결과
static func parse_file_name(file_name: String) -> Dictionary   # {title, artist}  "아티스트 - 제목.mp3"
# core/calib.gd  (class_name PBCalib)
static func calibrate_offset(taps: Array, clicks: Array, opts: Dictionary = {}) -> Variant  # null | {medianMs, spreadMs, suggestedMs, used, dropped}
# core/chart_file.gd (class_name PBChartFile)  — 신뢰할 수 없는 입력. 웹 parseChartFile과 같은 규칙·같은 한국어 오류 문구
const MAX_BYTES := 5 * 1024 * 1024
static func parse(text: String, song_duration: float) -> Dictionary   # {ok:true, analysis, fileDuration} | {ok:false, error}
static func make_export(meta: Dictionary, analysis: Dictionary) -> Dictionary
static func file_name(title: String, artist: String) -> String
# core/settings.gd (autoload Settings)
signal changed(key: String)
var data: Dictionary                    # 기본값 병합·범위 보정된 Settings
var ui_state: Dictionary                # 정렬, 마지막 곡/난이도 등 (SHELL이 자유롭게 사용)
func set_value(key: String, value: Variant) -> void     # 보정 후 저장, changed 발생
func save() -> void; func reset() -> void; func save_ui_state() -> void
func apply_display() -> void            # fullscreen/vsync/maxFps를 창에 적용
# core/storage.gd (autoload Storage) — 동기 API(작은 JSON). 음원 복사만 add_song 안에서 수행(호출자가 스레드에서 불러도 안전해야 함)
func add_song(info: Dictionary) -> String      # info {title, artist, sourcePath, fileName, analysis, bpmOverride?} → id. 실패 시 ""
func list_songs() -> Array                      # meta 배열(addedAt 오름차순): {id,title,artist,bpm,bpmAuto,bpmOverride,duration,previewStart,levels,noteCounts,best,offsetMs,addedAt,fileName}
func get_song(id: String) -> Dictionary         # meta + {audioPath, analysis}. 없으면 {}
func update_song(id: String, patch: Dictionary) -> bool   # title, artist, offsetMs, bpmOverride, best, analysis(→ 파생 meta 갱신)
func delete_song(id: String) -> bool
func save_score(id: String, difficulty: String, result: Dictionary) -> bool   # 최고 점수만 갱신. 신기록이면 true
# 계약에 더한 것(구현됨)
func save_score_ex(id: String, difficulty: String, result: Dictionary) -> Dictionary   # {newBest: bool, previous: 기록|null} (결과 화면의 NEW RECORD +차이, 이전 최고)
func get_song_meta(id: String) -> Dictionary    # analysis 없이 meta만(Object.get_meta와 이름이 겹쳐 이 이름). 없으면 {}
# list_songs/get_song의 meta에는 audioFile(라이브러리 안 음원 파일 이름) 키가 더 들어 있다.
# Storage.get_song().analysis는 JSON에서 읽은 그대로라 lane 등이 float다(2절대로 쓰는 쪽에서 int()).
```
PBChartFile에는 `to_text(export_data) -> String`(정밀도를 잃지 않는 JSON), `parse_file(path, song_duration) -> Dictionary`(크기를 먼저 보는 파일 읽기 + parse)가 더 있다. PBUtil의 추가 도우미(`format_score`, `format_int`, `format_time`, `key_label`, `approach_time`, JSON·원자적 쓰기 등)는 `core/README.md`.

### AUDIO
```gdscript
# audio/audio_decode.gd (class_name PBAudioDecode) — 지원: MP3, OGG Vorbis, WAV. 그 밖은 한국어 오류.
static func load_stream(path: String) -> Dictionary      # {ok, stream: AudioStream, duration: float, error: String}
static func decode_mono(stream: AudioStream, target_rate: int = 22050, on_progress: Callable = Callable()) -> Dictionary
                                                         # {ok, samples: PackedFloat32Array, sampleRate: int, duration: float, error}
                                                         # on_progress(p: float) 또는 (p: float, label: String), p는 0..1, label "오디오 디코딩 중".
                                                         # 호출한 스레드에서 불린다. true를 돌려주면 디코드를 멈추고 {ok:false, error:"취소했어요"}.
                                                         # target_rate <= 0이면 원래 표본율 그대로. 스레드에서 불러도 안전.
# audio/audio_engine.gd (autoload AudioEngine) — 버스 "Music", "SFX"를 코드로 만든다
func set_volumes(music: float, sfx: float) -> void
func sfx(name: String) -> void          # 'tap','flick','holdStart','holdEnd','miss','uiMove','uiSelect','uiBack','start','result','rankUp' — 전부 합성. 탭은 저지연 최우선
func preview(stream: AudioStream, start_sec: float) -> void   # 페이드인, 약 15초 구간 반복
func stop_preview() -> void
func music_load(stream: AudioStream) -> void
func music_start(lead_in: float = 2.0) -> void   # lead_in초 뒤 처음부터 재생
func music_pause() -> void; func music_resume() -> void
func music_stop(fade_sec: float = 0.0) -> void   # fade_sec > 0이면 그 시간 동안 줄이며 멈춘다(게임이 곡 끝에 0.8초, 웹 _stopSource(0.8)). 시계·상태는 바로 멈춤
func music_time() -> float              # 지금 "귀에 들리는" 곡 위치(초). 리드인 동안 -lead_in..0, 일시정지 중 고정, 재생 중 단조 증가.
                                        # get_playback_position() + AudioServer.get_time_since_last_mix() - AudioServer.get_output_latency() 기반
func music_playing() -> bool; func music_finished() -> bool
func make_click_track(bpm: float, count: int, accent_every: int = 4) -> AudioStreamWAV   # 오프셋 측정용. k번째 클릭 시각 = k * 60/bpm (music_time 축)
# 계약에 더한 것: get_volumes() -> Vector2, music_paused() -> bool, preview_playing() -> bool, sfx_ready(name := "") -> bool,
# sfx_stream(name) -> AudioStreamWAV, debug_clock() / debug_preview() -> Dictionary.
# make_click_track의 스트림은 Master 버스로 재생된다(웹처럼 음악 음량과 무관). 종료할 때(_exit_tree) 모든 플레이어의 스트림을 놓는다.
func request_quit(from_window: bool = false) -> void   # 앱 종료는 이것으로. 플레이어를 멈추고 스트림을 놓은 뒤 0.2초+1프레임 기다려 quit(재생 중인 스트림이 종료 때 누수로 남지 않게).
                                        # _ready에서 auto_accept_quit = false로 두고 창 닫기(close_requested)도 이리로 보낸다. from_window가 false면 먼저 NOTIFICATION_WM_CLOSE_REQUEST를 전파한다.
```
PBAudioDecode에는 `load_buffer(bytes, ext)`, `sniff(bytes)`, `native_rate(stream)`, `resample(...)` 등 도우미가 더 있다(파일 머리말 참고).
게임과 오프셋 측정은 **둘 다 `music_time()` 하나만** 시계로 쓴다(측정값이 곧 게임에 필요한 `audioOffsetMs`가 되도록).

### CHARTGEN
```gdscript
# chartgen/chartgen_core.gd (class_name PBChartGenCore) — 웹 js/chartgen-core.js의 충실한 포팅. 순수 함수, 노드·autoload 무의존, 스레드에서 실행 가능
static func analyze(samples: PackedFloat32Array, sample_rate: float, opts: Dictionary = {}) -> Dictionary   # Analysis
        # opts: bpm(수동 템포, 40..300의 number만), on_progress: Callable(p: float, label: String), debug: bool, should_cancel: Callable() -> bool
static func validate_chart(chart: Dictionary, duration: float) -> Dictionary   # {ok: bool, errors: Array[String]}
static func resample(x: PackedFloat32Array, sr_in: float, sr_out: float = SR) -> PackedFloat32Array   # 웹 resample과 비트 단위로 같음
        # analyze는 should_cancel이 true를 돌려주면 {}를 돌려준다
# chartgen/chartgen.gd (class_name PBChartGen extends RefCounted) — 디코드 + 분석을 스레드에서
signal progress(p: float, label: String)        # 메인 스레드에서 발생
signal finished(analysis: Dictionary)
signal failed(message: String)
signal cancelled()                              # cancel() 뒤 작업이 실제로 멈췄을 때(이때는 finished/failed가 나오지 않음)
func generate(stream: AudioStream, opts: Dictionary = {}) -> void   # opts.bpm, opts.decoder(테스트용 디코더 Callable), opts.debug
func generate_from_samples(samples: PackedFloat32Array, sample_rate: float, opts: Dictionary = {}) -> void
func cancel() -> void
func cancel_and_wait(timeout_ms: int) -> bool   # 앱 종료용: 취소하고 작업 스레드가 멈출 때까지 메인 스레드에서 기다린 뒤 스레드를 거두고
                                                # cancelled를 동기로 낸다. 시간 안에 멈추지 않으면 false
func is_running() -> bool
```
- 디코드는 `PBAudioDecode.decode_mono(stream, 22050, cb)`로 하고, 취소하면 cb가 true를 돌려준다. 진행률: 디코드 0..0.3("오디오 디코딩 중"), 나머지는 웹 generate와 같은 단계 이름·값. 줄지 않는다.
- 오류 문구: "오디오 데이터가 비어 있습니다", "분석 결과가 올바르지 않습니다"(웹과 같음), "이미 채보를 생성하는 중이에요", "분석 스레드를 시작하지 못했어요", 디코드 오류는 AUDIO 문구 그대로.
- 결과는 결정적이어야 하고, 웹 구현과 **같은 채보**를 목표로 한다. `tools/make-golden.js`(Node, 저장소의 `js/chartgen-core.js`와 `test/chartgen-synth.js` 사용)가 합성 음원 원본(`tests/golden/*.f32`, git 제외)과 웹 구현의 결과(`tests/golden/*.json`, 커밋)를 만든다. Godot 테스트는 같은 `.f32`를 분석해 비교한다.
- 성능 목표: 4분 곡 분석 20초 이내(이 컨테이너 기준). 실제 수치를 보고한다.

### GAME
```gdscript
# game/judge.gd (class_name PBJudge) — 순수 로직(노드 무의존). 판정·점수·랭크·홀드·easyFlick·autoplay 규칙은 SPEC.md 3절 PB.Game과 웹 js/game.js 그대로
# game/game.gd  (class_name PBGame extends Control) — 부모 크기에 맞춰 그린다
signal finished(result: Dictionary)
signal pause_changed(paused: bool)
func setup(cfg: Dictionary) -> void     # {stream, chart, meta:{title,artist,bpm,offset,difficulty,level}, settings(스냅샷), clock(선택: music_time() 등을 가진 객체, 기본 AudioEngine)}
func start() -> void                    # 약 2초 리드인
func pause() -> void; func resume() -> void   # resume은 3-2-1 카운트다운(게임 화면에 표시)
func debug_state(with_notes: bool = false) -> Dictionary   # {songTime, score, combo, maxCombo, counts, state('leadin' = 리드인 중), total, early, late, result}
# 계약에 더한 것: is_paused() -> bool, state() -> String, song_time() -> float, lane_point(lane) -> Vector2, debug_render() -> Dictionary
```
- 곡이 끝나면(`finished`) 시계 객체가 `music_stop(fade_sec)`를 지원할 때 0.8초 페이드아웃으로 멈춘다(웹 `_stopSource(0.8)`).
- `PBJudge`(순수 로직)의 공개 함수와 `PBLaneInput.key_label(code)`는 파일 머리말 참고.
- 입력: `_input`에서 `InputEventKey.physical_keycode`(echo 무시), 입력 시각은 그 순간의 `clock.music_time()`. `Input.use_accumulated_input = false`. 마우스/터치: 레인 영역 누르기=탭, 위로 쓸기=플릭.
- Esc는 게임이 처리해 `pause_changed`를 낸다. 창 포커스를 잃으면 자동 일시정지. 일시정지 메뉴는 SHELL-B가 그린다.
- 렌더(원근 하이웨이, 노트, 이펙트, HUD)는 `SPEC.md` 4절. 60fps 유지(오브젝트 풀링, 매 프레임 할당 지양).

### UI
- `ui/router.gd`(`class_name PBRouter`, 메인 씬 루트, 그룹 `"router"`): `go(screen: String, params: Dictionary = {}, dir: String = "fwd")`(dir: "fwd"/"back"/"none"), 화면 이름 `title`/`select`/`settings`/`play`/`result`, 250ms 슬라이드+페이드(전환 중 입력 막음). 각 화면 스크립트는 `Control`을 상속하고 `func enter(params: Dictionary) -> void`, `func leave() -> void`를 가진다. 선택: `func screen_input(event: InputEvent) -> bool`(라우터가 GUI보다 먼저 부르고 true면 소비, 모달이 열려 있으면 맨 위 모달만 키를 받음).
  - 그 밖의 라우터 API: `signal screen_changed(name)`, `current`, `current_screen`, `previous`, `screen(name) -> Control`, `is_transitioning()`, `toast(msg, kind := "", ms := 2600)`, `set_background_mode(m)`/`background_mode()`.
  - 화면 params: `select` `{songId?, action: "add"?(파일 대화상자 열기), files?: PackedStringArray(끌어다 놓은 파일)}`, `settings` `{from: "title"|"select"}`, `play` `{songId, difficulty}`, `result` `{songId, difficulty, result, newBest, previous, autoplay}`.
  - 창에 파일을 끌어다 놓으면: 곡 선택 화면이 이미 만들어졌으면 그 화면이 `files_dropped`를 직접 받고, 아직 없으면 라우터가 `go("select", {files})`로 넘긴다. 플레이 중에는 무시.
  - 타이틀 메뉴: 플레이 / 곡 추가 / 설정 / 종료(Godot 전용).
- 모달 뒤 흐림(blur)은 만들지 않고 배경을 rgba(4,6,20,.74)로 어둡게 덮는다. `PBModal.get_button(value_or_id)`는 값이 null인 버튼도 찾는다.
- UIKIT이 테마·공용 위젯(글래스 패널, 리본 헤더, 버튼, 모달, 확인 대화상자, 작업 진행 모달, 토스트, 목록, 슬라이더 행, 키 힌트 바)과 배경(떠다니는 프리즘 파편)을 만들고 `ui/kit/README.md`에 사용법을 적는다. SHELL은 이 위젯만 쓴다.
- 화면 흐름·기능은 `SPEC.md` 3절 SHELL과 웹 `js/ui.js`가 기준(v1.1의 BPM 조정, 채보 내보내기/가져오기, 오프셋 측정 포함). 키보드와 마우스 둘 다로 모든 조작이 가능해야 한다.
- 곡 추가: 네이티브 파일 대화상자(`DisplayServer.file_dialog_show`, 없으면 `FileDialog`)와 창에 파일 끌어다 놓기(`files_dropped`). 여러 파일 동시 지원.
- 채보 내보내기/가져오기도 네이티브 파일 대화상자.

## 4. 테스트
- 헤드리스 단위 테스트: `godot --headless --path godot -s res://tests/run.gd -- [--suite <이름>]`. `tests/*_test.gd`를 모아 실행하고 `N/N checks passed`를 출력, 실패가 있으면 종료 코드 1.
- 화면 테스트(렌더 필요): `xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd -- [--suite <이름>]`. 스크린샷은 `tests/shots/`(git 제외). UI를 만들거나 바꾸면 스크린샷을 직접 열어 확인한다.
- 사용법과 테스트 작성 규칙은 SCAFFOLD가 `tests/README.md`에 적는다.
- 실제 음원 파일이 필요한 테스트는 코드로 합성한 WAV를 임시 폴더에 써서 쓴다.
- 통합 흐름 테스트 `tests/flow_uitest.gd`(INTEGRATE): 빈 데이터 폴더에서 곡 추가 → 직접 연주 ALL PERFECT → 설정·오토플레이 → 재시작 후 복원(하위 프로세스 `tests/flow_restart_probe.gd` 포함) → MP3·OGG 끌어다 놓기(ffmpeg가 있을 때) → 1280×720 배치 검사 → 4분 WAV 추가 성능. 스크린샷 `tests/shots/flow_*.png`.
- 여러 에이전트가 같은 프로젝트 폴더에서 동시에 Godot를 돌린다. `.godot/` 캐시 충돌로 보이는 일시적 오류는 한 번 다시 실행해 본다. 다른 담당의 파일이 아직 없거나 스텁이어서 생기는 오류는 자기 범위 밖이므로 고치지 말고 보고한다.
