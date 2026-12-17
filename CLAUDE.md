# PRISMA BEAT — 작업 인수인계

오리지널 6레인 리듬게임. 사용자가 자기 음원 파일을 넣으면 채보를 자동 생성해 플레이한다.
두 가지 판이 한 저장소에 있다.
- **웹판**(저장소 루트): 바닐라 JS + Canvas 2D + Web Audio. 빌드 도구·프레임워크·외부 리소스 없음. 동작 기준(레퍼런스).
- **Godot판**(`godot/`): Godot 4.7, GDScript만. 웹판을 그대로 옮긴 포트. 사용자가 Godot 전환을 요청했으므로 **앞으로의 새 기능은 Godot판 기준**으로 진행하고, 웹판은 채보 알고리즘 대조용으로 유지한다. 자세한 내용은 아래 "Godot판" 절.

## 반드시 지킬 것
- **오리지널 유지**: 기존 상용 게임이나 유명 아트워크의 이름·로고·캐릭터·아트·효과음·UI 레이아웃을 복제하지 않는다. 디자인은 `SPEC.md` 4절의 자체 디자인 언어만 따른다. (과거에 "프리즘+빛줄기+무지개" 로고가 유명 앨범 표지와 닮아 육각 보석 모티프로 교체한 이력이 있다. 되돌리지 말 것.)
- 음원 파일은 저장소에 넣지 않는다. 사용자가 런타임에 직접 추가한다.
- (웹판) **ES module 금지**, 클래식 `<script>`만. `file://` 더블클릭과 단일 HTML 인라인 빌드 양쪽에서 동작해야 한다.
- (웹판) 모든 JS는 `window.PB = window.PB || {};` + IIFE, 전역은 `PB` 하나. 모듈 간 참조는 호출 시점에만.
- UI 문구는 한국어.
- `SPEC.md`(웹판)와 `godot/PORT_SPEC.md`(Godot판)가 모듈 간 계약이다. API·데이터 형식을 바꾸면 해당 명세도 같이 고친다.
- 채보 생성 알고리즘을 바꾸면 **웹판 `js/chartgen-core.js`와 Godot판 `godot/chartgen/`을 함께** 고치고 골든을 다시 만든다(두 판의 결과가 같아야 한다).

## 사용자 작업 방식 선호
- 코딩은 Opus(effort high 이하) 서브에이전트에 맡기고, 설계·검토는 메인 세션이 한다.
- 토큰 사용량에 민감하다. 사용자가 멈추라고 하면 실행 중인 에이전트를 즉시 중단한다.

## 구조 (웹판)
| 영역 | 파일 | 내용 |
|---|---|---|
| ENGINE | `js/audio.js` `js/input.js` `js/render.js` `js/game.js` | 오디오 시계·합성 효과음, 입력, 원근 하이웨이 렌더, 판정·점수 |
| CHARTGEN | `js/chartgen-core.js` `js/chartgen.js` | 온셋 검출·BPM/위상 추정·노트 배치(순수 함수, Node에서 require 가능) / Worker 래퍼 |
| SHELL | `index.html` `css/style.css` `js/core.js` `js/storage.js` `js/ui.js` `build.js` | 화면 전체, 설정, IndexedDB 라이브러리, 단일 파일 빌드 |

## 명령 (웹판)
```bash
node build.js                      # dist/prisma-beat.html 생성 (사용자에게 전달하는 산출물, 커밋함)
node test/chartgen-test.js         # 채보 생성기 (Node, 합성 음원) 362 checks
node test/chartgen-browser-test.js # Worker/폴백 경로 (Playwright) 97 checks
node test/engine-test.js           # 엔진 (Playwright, 약 100초) 58 checks
node test/shell-test.js            # UI 흐름, 스텁 기준 146 checks
node test/shell-test.js --real     # 실제 모듈 전체 통합 134 checks (--engine 135)
```
Playwright는 전역 설치본을 `require('playwright')`로 쓴다(프로젝트에 설치하지 않음). 스크린샷은 `test/*-shots/`에 생기며 git에서 제외된다. UI를 바꾸면 스크린샷을 직접 열어 확인한다.

## 현재 상태 (웹판 v1.1)
위 테스트 전부 통과. 타이틀 → 곡 추가(자동 채보) → 곡 선택 → 플레이 → 결과 흐름 완성.
v1.1에서 추가: 곡 메뉴의 BPM 조정(÷2, ×2, 직접 입력, 자동 감지 → 재생성), 채보 내보내기/가져오기(JSON), 설정의 오프셋 측정 도구, 채보 생성기의 손 균형 보정(왼손 비율 44~56%, hard/expert 한 손 단일 노트 연속 최대 3).

### 검증되지 않은 것
- **실제 음악으로 채보 품질을 확인한 적이 없다.** 모든 수치는 `test/chartgen-synth.js`의 합성 음원 기준. 사용자가 실제 곡을 넣어 보고 피드백을 주기로 했다 → 다음 작업의 최우선 입력.
- 헤드리스 Chromium에서만 테스트. 실기기 오디오 지연, Firefox/Safari 미확인.

### 알려진 한계 / 다음 작업 후보
1. 사용자 피드백 기반 채보 생성기 튜닝(박자 밀림, 밀도, 손 배치).
2. 템포가 급변하는 곡 미지원(고정 템포 격자 가정). BPM 반/배 오인은 곡 메뉴의 BPM 조정으로 고칠 수 있다.
3. 스윙·셋잇단이 격자에 뭉개짐.
4. 긴 hold가 있는 빠른 곡에서는 hold 동안 반대 손에 노트가 몰린다(명세 규칙 6 때문, 174 BPM에서 약 7노트).
5. 오프셋 측정 도구는 실제 스피커·이어폰으로 확인하지 못했다(헤드리스 시뮬레이션만).
6. 채보 편집기 없음.
7. Worker 폴백 경로에서 긴 곡은 메인 스레드가 잠깐 멈춤.
8. 채보를 가져와도 곡의 bpmOverride 표시는 그대로 남는다(파일의 bpmOverride·offsetMs는 적용하지 않음).

### 명세에 없지만 구현된 것(주의)
- 엔진 시계는 `getOutputTimestamp` 기반(출력 지연 반영). 렌더러 박자선은 `meta.offset`(= `analysis.offset`)을 쓴다.
- 오토플레이 결과는 기록 저장 안 함. 채보 재생성 시 해당 곡 기록 초기화.
- 저장소는 `songs`/`audio`/`analysis` 3개 스토어, UI 상태는 `pb.ui` 키.
- 셸 테스트는 브라우저를 `LANG=C.UTF-8`로 띄운다(C 로캘의 헤드리스 Chromium은 한글 다운로드 파일명을 "download"로 바꾼다).
- 플릭 키로 탭/홀드 노트를 치면 무시. 재개 후 홀드 0.3초 유예. 탭 숨김 시 자동 일시정지.

## Godot판 (`godot/`)
웹판 v1.1의 전 기능(채보 생성, 오디오, 판정, 전체 UI, BPM 조정, 채보 내보내기/가져오기, 오프셋 측정)을 옮겼다. 계약은 `godot/PORT_SPEC.md`, 실행·내보내기·데이터 위치는 `godot/README.md`, 테스트는 `godot/tests/README.md`.

| 폴더 | 내용 |
|---|---|
| `godot/chartgen/` | 채보 생성기(웹판과 같은 결과) |
| `godot/audio/` `godot/game/` | 오디오 디코드·합성 효과음·시계 / 판정·렌더 |
| `godot/core/` | 설정, 라이브러리 저장(JSON+음원 복사본), 채보 파일 |
| `godot/ui/` | 화면(title, select, play, result, settings), 공용 위젯 `ui/kit/` |
| `godot/tests/` `godot/tools/` | 테스트, 골든 생성 스크립트 |

```bash
# Godot 4.7 표준판 필요(컨테이너에 없으면 github.com/godotengine/godot 릴리스에서 리눅스 zip을 받는다)
godot --headless --path godot --import                    # 처음 한 번
node godot/tools/make-golden.js                           # 골든 원본 샘플(.f32, git 제외) 생성. 안 하면 chartgen_golden이 0건으로 건너뛴다
godot --headless --path godot -s res://tests/run.gd       # 단위 테스트
xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd   # 화면 테스트(10분 이상, 백그라운드로)
```
- `make-golden.js`는 `tests/golden/*.json`의 소요 시간(ms) 필드만 바꾼다. 알고리즘을 바꾸지 않았다면 그 변경은 커밋하지 말고 되돌린다.
- 확인된 결과(2026-12-17, Godot 4.7-stable 리눅스): 단위 1229/1229, chartgen_golden 716/716, 화면 757/757 통과.
- 화면을 바꾸면 `godot/tests/shots/`의 스크린샷을 직접 열어 확인한다.

### Godot판에서 검증되지 않은 것 / 다음 작업 후보
- 실제 음악, 실제 오디오 장치, Windows 실행은 확인하지 못했다(리눅스 xvfb + Dummy 오디오만). 사용자의 실사용 피드백이 최우선.
- Windows exe는 리눅스 컨테이너에서 내보내 사용자에게 전달했지만(내보내기 템플릿은 같은 릴리스의 export_templates.tpz), Windows에서 실제로 실행해 보지는 못했다. 같은 프로젝트의 리눅스 내보내기 빌드가 뜨는 것만 확인했다.
- M4A·FLAC·Opus 미지원(웹판은 지원). 글꼴은 시스템 글꼴에 의존.
- 화면의 게임 이름은 PRISMA BEAT, 저장소 이름은 MuseBeat. 이름 통일 여부는 사용자 결정 대기.
