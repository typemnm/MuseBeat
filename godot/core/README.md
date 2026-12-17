# core/ — 설정·라이브러리·순수 도우미 (CORE 담당)

계약은 `PORT_SPEC.md` 3절 CORE. 여기에는 계약에 더해 쓸 수 있는 것과 주의할 점만 적는다.

## 계약 밖의 추가 API (써도 되는 것)
| 이름 | 설명 |
|---|---|
| `PBUtil.DIFFS`, `PBUtil.DIFF_LABEL` | `["easy","normal","hard","expert"]`, `{"easy":"EASY", …}` |
| `PBUtil.format_time(sec)`, `format_score(n)`, `format_int(n)` | 웹 `formatTime`("1:02"), `formatScore`("0,987,654"), `formatInt`("1,234") |
| `PBUtil.key_label(physical_keycode)` | 키 표시 이름("S", ";", "←", "Space", "Num 3") |
| `PBUtil.approach_time(note_speed)`, `PBUtil.hash_string(s)` | 웹 `approachTime`, `hashString` |
| `PBUtil.is_num(v)`, `js_round(x)`, `js_str(v)`, `truthy(v)` | JS의 `isFinite` 수 판정, `Math.round`, `String(v‖'')`, `!!v` |
| `PBUtil.read_json(path)`, `write_json_atomic(path, data)`, `to_json(v)` | 깨진 파일에 오류를 찍지 않는 JSON 읽기(null), 원자적 쓰기, NaN 안전 직렬화 |
| `PBChartFile.to_text(export)` | `make_export` 결과 → 파일에 쓸 JSON 텍스트(웹과 같은 키 순서, 전체 정밀도) |
| `PBChartFile.parse_file(path, song_duration)`, `read_file(path)` | 크기를 먼저 확인하고 UTF-8로 읽어(BOM 제거) `parse`. 읽지 못하면 "파일을 읽을 수 없어요" |
| `Settings.DEFAULTS`, `Settings.sanitize(raw)`, `Settings.defaults()` | 기본값, 보정 규칙(정적 함수) |
| `Settings.snapshot()` | 게임에 넘길 설정 깊은 복사 |
| `Settings.flush()`, `Settings.load_from_disk()` | 미룬 저장 즉시 실행, 디스크에서 다시 읽기 |
| `Storage.get_song_meta(id)` | analysis를 읽지 않는 메타만 |
| `Storage.save_score_ex(id, diff, result)` | 웹처럼 `{newBest, previous}`(결과 화면의 "NEW RECORD +…", "이전 최고 …"용) |
| `Storage.library_dir()`, `Storage.meta_from_analysis(an)` | |

## 주의
- `Settings.data`는 같은 Dictionary 객체가 제자리에서 갱신된다. `keysTap`/`keysFlick`은 `Array[int]`(물리 키코드). `noteSpeed`·`audioOffsetMs`·음량·`bgDim`은 float, `maxFps`는 int.
- `set_value`는 웹처럼 전체를 다시 보정한다. 탭·플릭 키가 하나라도 겹치면 **둘 다 기본값**으로 돌아가므로, 키 설정 화면은 겹치는 키를 먼저 맞바꾼 뒤 넣어야 한다.
- `set_value`는 0.25초 뒤 저장(창 닫기·종료·트리에서 빠질 때는 즉시). `ui_state`는 `save_ui_state()`로 바로 저장되고, 잊어도 종료 때 바뀐 것이 있으면 쓴다.
- `Storage.get_song(id).analysis`는 JSON에서 읽은 그대로라 수가 전부 float다(`lane`은 `int()`로). `PBChartFile.parse` 결과의 `lane`은 int.
- `list_songs`/`get_song`은 메타의 타입을 바로잡아 돌려준다(`bpmAuto`/`bpmOverride`는 float 또는 null, `levels[d]`는 수 또는 null, `noteCounts[d]`는 int, `best[d]`는 `{score:int, rank:String, fullCombo:bool, allPerfect:bool, …}` 또는 null). meta·analysis·음원 중 하나라도 없거나 meta를 읽을 수 없는 폴더는 목록에서 빠진다.
- `add_song`은 작업 스레드에서 불러도 된다(파일만 다룬다). 메타 갱신은 뮤텍스로 보호한다.
- `PBChartFile.parse`는 최대 크기(4 × 20,000 노트, 약 2.9MB)에서 이 컨테이너 기준 약 0.4~0.5초 걸린다. 화면이 멈추면 안 되는 곳에서는 스레드에서 부른다(순수 함수라 안전).

## 테스트
`godot --headless --path godot -s res://tests/run.gd -- --suite core`
- `tests/core_web_parity_test.gd`는 `tests/core_fixtures/web_cases.json`(웹 `js/core.js`를 Node로 실행해 만든 입력·결과 쌍)과 비교한다. 웹 코드를 바꾸면 `node godot/tests/core_fixtures/make-fixtures.js`로 다시 만든다. node가 있으면 Godot이 내보낸 채보 파일을 웹 `parseChartFile`로 읽는 확인도 한다.
- `tests/core_quit_probe.gd`는 설정 테스트가 하위 Godot 프로세스로 실행하는 도우미다(스위트 아님).
