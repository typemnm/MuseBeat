# 테스트 사용법 (PRISMA BEAT Godot 포트)

명령은 저장소 루트(`musebeat/`)에서 실행합니다. Godot 4.7은 `godot`로 부릅니다.

## 1. 명령

```bash
# 헤드리스 단위 테스트: tests/*_test.gd
godot --headless --path godot -s res://tests/run.gd
godot --headless --path godot -s res://tests/run.gd -- --suite core_        # 파일 이름에 core_가 든 것만
godot --headless --path godot -s res://tests/run.gd -- --suite core_,game_  # 여러 개는 쉼표로

# 화면(렌더) 테스트: tests/*_uitest.gd. xvfb + opengl3 필수(--headless로 부르면 바로 종료 코드 1)
xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd
xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd -- --suite ui_select

# 게임 자체를 잠깐 실행해 로그 확인(240프레임 뒤 종료)
xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy --quit-after 240
```

`--` 뒤에 쓰는 러너 옵션(두 러너 공통):

| 옵션 | 뜻 |
|---|---|
| `--suite <이름 일부>[,<…>]` | 파일 이름에 그 문자열이 든 스위트만 실행. 하나도 안 걸리면 종료 코드 1 |
| `--file <경로>` | 이 스크립트 하나만 실행(`res://…` 또는 프로젝트 밖의 절대 경로도 됨) |
| `--verbose` / `-v` | 통과한 검사와 구역 이름도 출력 |
| `--keep-data` | 끝난 뒤 임시 폴더(PB_DATA_DIR 포함)를 지우지 않고 경로를 출력 |
| `--timeout <초>` | 함수 하나(test_*, before_all 등)의 시간 제한. 기본 120초 |

출력: 스위트마다 `<스위트>: N/N checks passed (시간)`, 끝에 `== 합계`와 `TOTAL: N/N checks passed`.
실패는 바로 `  FAIL [구역] 검사 이름 — 기대 …, 실제 …`로 나옵니다. 검사 실패, 스크립트 오류, 엔진 오류(`push_error` 포함), 시간 초과, 스크립트 불러오기 실패가 하나라도 있으면 종료 코드 1입니다. 경고(`push_warning`, 엔진 WARNING)는 `경고 …`로 출력만 하고 실패로 세지 않습니다.

## 2. 테스트 작성

- 파일 이름: 헤드리스는 `tests/<담당>_<주제>_test.gd`, 화면은 `tests/<담당>_<주제>_uitest.gd`(PORT_SPEC 1절의 소유 접두사: `chartgen_`, `audio_`, `core_`, `game_`, `ui_kit_`, `ui_select_`, `ui_play_`, `ui_settings_`, `flow_`). 스위트 이름은 접미사를 뗀 파일 이름입니다.
- 첫 줄: 헤드리스는 `extends "res://tests/test_base.gd"`, 화면은 `extends "res://tests/ui_test_base.gd"`. (경로로 상속합니다. 바탕 클래스에는 class_name이 없습니다.)
- 러너가 부르는 순서: `before_all()` → `run()` → 각 `test_*()`마다 `before_each()` → `test_*()` → `after_each()` → `after_all()`. `test_*`는 선언 순서대로 실행됩니다. 전부 `await`로 불리므로 안에서 `await`를 자유롭게 씁니다. `before_all`에서 실패하면 나머지는 건너뜁니다.
- 검사 하나가 N/N의 1입니다. 테스트 함수 이름이 아니라 **검사 이름**이 출력되므로 구체적으로 씁니다.

```gdscript
extends "res://tests/test_base.gd"

func test_format_bpm() -> void:
	section("formatBpm")
	check_eq(PBUtil.format_bpm(128.0), "128", "정수 BPM")
	check_near(PBCalib.calibrate_offset(taps, clicks)["medianMs"], 30.0, 0.5, "중앙값")
	check(PBUtil.is_valid_bpm(40), "하한 포함")

func test_async() -> void:
	var game: PBGame = add_node(PBGame.new()) as PBGame   # 함수가 끝나면 러너가 지움
	await wait_seconds(0.5)
	check(await wait_until(func() -> bool: return game.debug_state()["state"] == "playing", 3.0), "시작함")
```

### test_base.gd (헤드리스·화면 공통)

| 이름 | 설명 |
|---|---|
| `check(cond, name) -> bool` | |
| `check_eq(actual, expected, name) -> bool` | 깊은 비교. **int와 float는 같은 수면 같음**(JSON 왕복 대비). String과 StringName도 같음. 그 밖에는 타입까지 같아야 함 |
| `check_near(actual, expected, tol, name) -> bool` | `abs(actual - expected) <= tol` |
| `fail(name, detail = "")`, `section(name)`, `log_line(msg)` | |
| `allow_error(substring)` | 이 함수 안에서 나는 오류 중 문구에 substring이 든 것은 실패로 세지 않음(일부러 오류를 내는 경로용). 로그에는 그대로 찍힘 |
| `await wait_frames(n)`, `await wait_seconds(s)`, `await wait_until(cond: Callable, timeout = 5.0) -> bool` | |
| `tree: SceneTree`, `root: Window`, `add_node(n) -> Node` | add_node한 노드는 그 함수가 끝나면 `queue_free` |
| `make_temp_dir(tag) -> String` | 이번 실행 전용 임시 폴더 아래 새 빈 폴더(절대 경로, 끝에 `/`) |
| `use_fresh_data_dir() -> String` | 새 빈 폴더를 `PB_DATA_DIR`로 지정하고 돌려줌 |
| `write_wav_mono16(path, samples: PackedFloat32Array, rate = 44100) -> bool` | 합성 음원을 16비트 모노 WAV로 저장(곡 추가·디코드 테스트용) |
| `deep_equal(a, b) -> bool` | check_eq가 쓰는 비교 |
| `timeout_sec` | 함수 하나의 시간 제한(기본 120). `before_all`에서 바꾸면 그다음 함수부터 적용 |
| `temp_root`, `suite_name`, `verbose` | 러너가 채움 |

### ui_test_base.gd (화면 테스트 전용 도우미)

좌표는 전부 **뷰포트(캔버스) 좌표**입니다. 기준 해상도 1600×900, stretch `canvas_items` + `expand`라서 창 비율이 16:9가 아니면 캔버스가 넓어지거나 길어집니다(`viewport_size()`). 도우미가 창 좌표로 바꿔 실제 OS 입력처럼 `Input.parse_input_event`로 넣고 바로 flush합니다. 노드가 `_input`/`_gui_input`에서 받는 위치는 다시 캔버스 좌표입니다.

| 이름 | 설명 |
|---|---|
| `await set_window_size(Vector2i)`, `viewport_size() -> Vector2` | |
| `await open_main() -> Control` | 진짜 `main.tscn`을 현재 씬으로 열고 루트(router)를 돌려줌. 스위트가 끝나면 닫음 |
| `await screenshot(name) -> String` | 그린 프레임을 `tests/shots/<name>.png`로 저장, 절대 경로 반환. `last_shot: Image`에도 남음 |
| `key_down(KEY_S, echo = false)`, `key_up(KEY_S)`, `await key_tap(KEY_S, hold = 0.0)` | **물리 키코드**(physical_keycode = keycode = 인자). `Input.is_physical_key_pressed`도 맞게 바뀜 |
| `await type_text("제목 01")` | 글자마다 unicode 키 이벤트(LineEdit 입력, 한글 가능) |
| `mouse_move(pos)`, `mouse_down(pos, button)`, `mouse_up(pos, button)` | |
| `await click(pos)`, `await drag(from, to, steps = 6)`, `await wheel(pos, amount)` | drag는 플릭(위로 쓸기)용 |
| `find_text(substring) -> Control`, `await click_text(substring) -> bool`, `await click_node(control)` | 보이는 Control의 `text`로 찾기 |
| `to_window(pos) -> Vector2` | 캔버스 → 창 좌표 |
| `count_pixels_unlike(img, ref_color, tol, rect) -> int`, `is_blank(img) -> bool` | 스크린샷 검사 |

**UI를 만들거나 바꾸면 스크린샷을 직접 열어 봅니다**(Read 도구로 PNG 보기). 픽셀 검사가 통과해도 겹침·잘림은 눈으로만 보입니다.

## 3. PB_DATA_DIR 격리

- 러너(`run.gd`, `ui_run.gd`)는 SceneTree 스크립트의 `_init()`에서, **autoload(Settings, Storage, AudioEngine)가 만들어지기 전에** 새 임시 폴더 `<OS 임시 폴더>/pb-test-<pid>-<시각>/data/`를 만들어 `PB_DATA_DIR`로 지정합니다(4.7에서 순서 확인: 러너 `_init` → autoload `_init` → 러너 `_initialize` → autoload `_ready`). 그래서 테스트는 사용자의 실제 저장 폴더(`user://`)를 절대 건드리지 않습니다. 호출하는 셸에 `PB_DATA_DIR`가 있어도 러너가 덮어씁니다.
- 끝나면 임시 폴더 전체를 지웁니다(`--keep-data`로 남길 수 있음).
- `PBPaths.root()`는 호출할 때마다 환경변수를 다시 읽습니다. `use_fresh_data_dir()`(또는 `OS.set_environment("PB_DATA_DIR", 경로)`) 직후부터 새 폴더를 가리킵니다. 폴더가 없으면 만들고, 끝에 `/`를 붙입니다. 환경변수가 비어 있으면 `user://`(`project.godot`의 사용자 폴더 이름 `prisma-beat`).
- 이미 떠 있는 autoload가 시작할 때 읽어 둔 값(예: `Settings.data`)은 폴더를 바꿔도 그대로입니다. 깨끗한 상태가 필요하면 `use_fresh_data_dir()` 뒤에 그 스크립트의 새 인스턴스를 만들어 씁니다: `var s: Node = add_node(load("res://core/settings.gd").new())`. (그래서 CORE는 Settings/Storage가 저장 경로를 캐시하지 않고 매번 `PBPaths.root()`를 부르도록 구현하는 것을 권장합니다.)
- 스위트가 `PB_DATA_DIR`를 바꿨어도 러너가 스위트가 끝날 때 기본 폴더(`temp_root + "data/"`)로 되돌립니다. 같은 스위트 안의 다음 test_* 함수에는 바뀐 값이 그대로 이어집니다.
- 게임을 손으로 실행할 때 격리하려면: `PB_DATA_DIR=$(mktemp -d) xvfb-run -a godot --path godot ...`.

## 4. 함정 (직접 확인한 것)

- **전역 클래스 캐시**: `-s`나 게임 실행은 `.godot/global_script_class_cache.cfg`를 갱신하지 않습니다. 새 `class_name` 파일이 생기면 그것을 쓰는 스크립트가 `Identifier "PBXxx" not declared`로 실패합니다. 러너는 시작할 때 `res://` 아래 `class_name` 선언과 캐시를 비교해, 어긋나면 `godot --headless --import`로 캐시를 갱신한 뒤 **자기 자신을 하위 프로세스로 다시 실행**합니다(약 5초 추가, 이때 출력은 끝난 뒤 한꺼번에 나옴, 종료 코드는 그대로 전달). 게임을 직접 실행하기 전에는 `godot --headless --path godot --import`를 한 번 실행하세요. 러너와 바탕 클래스는 class_name을 쓰지 않으므로 캐시 상태와 무관하게 항상 뜹니다.
- `--import`는 스크립트마다 `.gd.uid` 파일을 만듭니다. Godot 권장대로 커밋 대상입니다(.gitignore에 넣지 않음).
- autoload는 `-s` 모드에서도 만들어집니다(4.7 확인). 단 `_ready`는 첫 프레임에 돌기 때문에 러너가 한 프레임 기다린 뒤 테스트를 시작합니다.
- 엔진·스크립트 오류는 `Logger`(`OS.add_logger`)로 잡습니다. GDScript 런타임 오류는 그 함수만 중단되고 실행은 계속되므로, 러너가 그 오류를 "<함수> 중 오류" 실패로 셉니다. 스레드에서 늦게 난 오류는 그다음 단계의 실패로 잡힐 수 있습니다.
- GDScript의 정적 경고(안 쓰는 변수 등)는 명령줄 실행(`-s`, `--check-only`, 게임 실행) 로그에 나오지 않습니다(4.7 확인, 실행 중에 `treat_warnings_as_errors`를 켜도 효과 없음). 타입을 명시하고 에디터에서 열었을 때 경고가 없도록 씁니다.
- `scaffold_test.gd`의 `allow_error` 검사는 일부러 `ERROR: 의도한 오류 …`를 로그에 찍습니다. 실패가 아닙니다.
- 람다는 지역 변수를 **값으로** 캡처합니다. 콜백에서 바꾼 값을 밖에서 보려면 `var box := {"v": 0}` 같은 Dictionary/Array에 담습니다.
- `await`는 코루틴이 아닌 함수 호출에도 써도 됩니다(그냥 값이 나옴).
- `TextLine.add_string(text, SystemFont.new(), size)`처럼 임시 폰트를 넘기면 모양 잡기 전에 폰트가 해제되어 `Parameter "fd" is null` 오류가 납니다. 폰트를 변수에 들고 있어야 합니다.
- 이 컨테이너에는 Pretendard/Noto Sans KR이 없습니다. `SystemFont`(PORT_SPEC 0절의 이름 순서)는 라틴 글자를 DejaVu Sans로, 한글을 시스템 대체 폰트 **WenQuanYi Zen Hei**로 그립니다(스크린샷 `tests/shots/scaffold_korean.png`). 사용자 PC에서는 글꼴 모양이 다릅니다.
- xvfb + llvmpipe에서는 시작할 때마다 엔진이 `WARNING: Could not set V-Sync mode, as changing V-Sync mode is not supported by the graphics driver.`를 냅니다. 드라이버 한계(`--disable-vsync`로도 사라지지 않음)이고 우리 코드와 무관합니다. 러너의 Logger가 붙기 전에 나므로 실패로 세지 않습니다.
- 오디오: 실제 장치가 없습니다. `--audio-driver Dummy`에서도 믹싱은 타이머로 돌아갑니다. 헤드리스 러너도 오디오 드라이버는 Dummy입니다.
- 스크린샷 폴더에는 `.gdignore`를 만들어 에디터·`--import`가 PNG를 리소스로 가져오지 않게 합니다.
- 여러 에이전트가 같은 폴더에서 동시에 Godot를 돌립니다. `.godot/` 캐시 충돌로 보이는 일시적 오류는 한 번 다시 실행해 봅니다.
- 창 크기를 바꾼 테스트는 끝에 `await set_window_size(Vector2i(1600, 900))`로 되돌립니다(같은 스위트의 다음 함수가 영향을 받음).
