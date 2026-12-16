# PRISMA BEAT — 설계 명세 (모든 에이전트 공통 계약)

오리지널 6레인 리듬게임. 사용자가 자기 음원 파일을 넣으면 채보를 자동 생성해 플레이한다.
**기존 상용 게임의 이름/로고/캐릭터/아트/효과음/UI 레이아웃을 복제하지 않는다.** 아래 자체 디자인 언어만 따른다.

## 0. 기술 제약
- 빌드 도구/프레임워크/외부 네트워크 리소스 없음. 바닐라 JS + Canvas 2D + Web Audio.
- **ES module 금지.** 모든 JS는 클래식 `<script src>` 로 로드, `file://` 더블클릭으로 동작해야 함.
- 각 JS 파일 첫 줄: `window.PB = window.PB || {};` 후 IIFE 안에서 `PB.Xxx = ...` 로 노출. 다른 전역 금지.
- 다른 모듈은 **호출 시점**에만 참조(로드 순서 의존 금지).
- `node build.js` → 모든 CSS/JS를 인라인한 `dist/prisma-beat.html` 단일 파일 생성.
- UI 문구는 한국어. 대상: 데스크톱 Chrome/Edge 최신, 16:9 기준이나 창 크기에 반응.
- 폰트: `"Pretendard","Noto Sans KR","Segoe UI",system-ui,sans-serif` (웹폰트 다운로드 없음).

## 1. 파일 소유권 (자기 파일만 수정)
| 담당 | 파일 |
|---|---|
| ENGINE | `js/audio.js`, `js/input.js`, `js/game.js`, `js/render.js`, `test/engine-*.{html,js}` |
| CHARTGEN | `js/chartgen-core.js`, `js/chartgen.js`, `test/chartgen-*.js` |
| SHELL | `index.html`, `css/style.css`, `js/core.js`, `js/storage.js`, `js/ui.js`, `build.js`, `test/shell-*.js`, `README.md` |

index.html 스크립트 순서: core, storage, audio, input, render, game, chartgen-core, chartgen, ui.

## 2. 데이터 형식
```js
// Chart
{ version:1, difficulty:'easy'|'normal'|'hard'|'expert', level:Number(1..30),
  notes:[ { t:Number(초, 오디오 시작 기준), lane:0..5, type:'tap'|'flick'|'hold', dur:Number(초, hold만) } ] } // t 오름차순
// Analysis (ChartGen 결과)
{ bpm:Number, bpmAuto:Number(자동 감지가 고른 템포. 수동 지정 여부와 무관하게 채움. 예전 분석에는 없을 수 있음),
  offset:Number(첫 박 시각, 초), duration:Number(초), previewStart:Number(초, 가장 에너지 높은 구간 시작),
  charts:{ easy:Chart, normal:Chart, hard:Chart, expert:Chart } }
// Settings (core.js 소유, localStorage 'pb.settings')
{ noteSpeed:8 (1..12, 0.5 단위), audioOffsetMs:0 (-300..300; 양수 = 노트가 늦게 판정되도록), musicVolume:0.8, sfxVolume:0.7,
  keysTap:['KeyS','KeyD','KeyF','KeyJ','KeyK','KeyL'],   // KeyboardEvent.code
  keysFlick:['KeyW','KeyE','KeyR','KeyU','KeyI','KeyO'],
  easyFlick:false,      // true면 탭 키로도 플릭 처리
  autoplay:false, bgDim:0.5, hitSound:true }
// Result
{ score:0..1000000, maxCombo, totalNotes, counts:{perfect,great,good,miss}, accuracy:0..100,
  rank:'SS'|'S'|'A'|'B'|'C'|'D', fullCombo:Boolean, allPerfect:Boolean, early:Number, late:Number }
```

## 3. 모듈 API

### PB.Audio (ENGINE)
```js
PB.Audio.ensure()                 // 사용자 제스처 안에서 호출. AudioContext 생성/resume. Promise<AudioContext>
PB.Audio.ctx                      // AudioContext | null
PB.Audio.decode(arrayBuffer)      // Promise<AudioBuffer>
PB.Audio.setVolumes({music, sfx}) // 0..1
PB.Audio.sfx(name)                // 즉시 재생. name: 'tap','flick','holdStart','holdEnd','miss','uiMove','uiSelect','uiBack','start','result','rankUp'
PB.Audio.preview(audioBuffer, startSec) // 페이드인 루프 미리듣기(약 15초 구간, 끝에서 페이드아웃 후 반복)
PB.Audio.stopPreview()
PB.Audio.now()                    // 지금 귀에 들리는 소리의 AudioContext 시각(초). ctx.currentTime·start(when)과 같은 축.
                                  // getOutputTimestamp로 출력 지연을 반영(게임 시계와 같은 계산), 불가하면 currentTime - outputLatency. ctx 없으면 0
```
효과음은 전부 Web Audio 신시사이즈(오실레이터/노이즈/엔벨로프)로 자체 제작. 맑고 짧은 글래스·벨 계열 톤. 탭은 저지연이 최우선.

### PB.Game (ENGINE)
```js
const game = PB.Game.create({
  canvas,                 // HTMLCanvasElement (게임이 크기/DPR 관리, 부모 크기에 맞춤)
  audioBuffer, chart,
  meta:{ title, artist, bpm, difficulty, level },
  settings,               // 위 Settings 스냅샷
  onFinish(result),       // 곡 종료 후 1회
  onPauseChange(paused),  // Esc로 일시정지 토글 시. 일시정지 메뉴 DOM은 SHELL이 그림
});
game.start();     // 약 2초 리드인 후 음악 시작
game.pause(); game.resume();   // resume은 3-2-1 카운트다운 후 재개 (카운트다운은 캔버스에 그림)
game.destroy();   // 오디오 정지, 리스너/RAF 해제
```
- 시계: `AudioContext.currentTime` 기반. 곡 시각 = ctx 시각 - 시작 시각 - audioOffsetMs/1000.
- 판정 창(±ms): PERFECT 45 / GREAT 90 / GOOD 130. 그 밖으로 지나가면 MISS.
- 한 키 입력은 해당 레인에서 판정 창 내 가장 이른 미판정 노트 하나에만 적용.
- tap: keysTap. flick: keysFlick(easyFlick이면 keysTap도 허용). 탭 키로 flick을 치면 무시(노트 소비 안 함).
- hold: 머리는 tap과 동일 판정. 끝까지 누르면 꼬리 PERFECT(끝 150ms 전부터는 떼도 인정), 일찍 떼면 꼬리 MISS. 머리 MISS면 꼬리도 MISS. totalNotes에 hold는 2로 계산.
- 점수: 가중치 perfect 1 / great 0.7 / good 0.4. `score = round(1e6 * (0.9*가중합/total + 0.1*maxCombo/total))`. GOOD은 콤보 유지, MISS는 콤보 끊김.
- 랭크: SS ≥ 990000, S ≥ 950000, A ≥ 900000, B ≥ 800000, C ≥ 700000, 그 외 D.
- 접근 시간(노트가 보이기 시작~판정선): `0.35 + (12 - noteSpeed) * 0.2` 초.
- autoplay: 모든 노트를 정확히 PERFECT 처리(효과 포함), 화면에 AUTO 표시.
- 마우스/터치(선택 구현): 레인 영역 pointerdown=탭, 위로 스와이프=플릭.
- HUD(캔버스 내부): 점수, 콤보(히트 시 펄스), 판정 텍스트 팝업(+EARLY/LATE 작은 표시), 진행 바, 곡 제목/난이도, 레인별 키 가이드.
- 테스트 훅: `game._debug()` → `{songTime, score, combo, counts, state}`.

### PB.ChartGen (CHARTGEN)
```js
PB.ChartGen.generate(audioBuffer, { bpm, onProgress(p /*0..1*/, stageLabel /*한국어*/) }) // Promise<Analysis>
PB.ChartGenCore.analyze(monoFloat32, sampleRate, { bpm, onProgress }) // 순수 함수(동기 또는 제너레이터), DOM 무의존. Node에서 require 가능 (module.exports 병행)
```
- `bpm`(선택): 수동 템포. 유한한 number이고 40~300일 때만 적용하고, 그 밖의 값(문자열, NaN, 범위 밖)은 무시해 자동 감지와 같은 결과를 낸다. 적용 시 70~200 옥타브 정규화와 옥타브 검사를 하지 않고 박 위상만 추정하며, 주기는 요청값의 ±0.5% 안에서만 보정한다(사용자가 128처럼 반올림한 값을 넣는 경우 대비). 결과의 `bpm`은 보정된 값, `bpmAuto`는 자동 감지 값.
- generate: 모노 다운믹스(필요시 22050Hz로 리샘플) → Blob 인라인 Web Worker에서 Core 실행. Worker 생성 실패 시 메인 스레드에서 청크 단위 비동기로 폴백. Worker 소스는 `PB.ChartGenCore` 함수들의 `toString()` 으로 구성하여 단일 파일 빌드에서도 동작해야 함.
- 알고리즘 요구:
  1. STFT(자체 FFT) → 다중 대역(저/중/고) 스펙트럴 플럭스 온셋 강도 함수, 적응형 임계 피크 검출.
  2. BPM: 온셋 강도 자기상관/콤 필터, 70~200 범위로 옥타브 정규화. 박 위상(offset) 추정.
  3. 온셋을 박 격자에 양자화(easy/normal: 1/2박, hard/expert: 1/4박). 격자에서 너무 멀면(> 격자의 35%) 원시 시각 유지.
  4. 난이도별 밀도(평균 노트/초 목표, 온셋 강도 상위부터 채택): easy 1.3~1.8, normal 2.2~3.0, hard 3.5~4.5, expert 5~6.5. 조용한 구간은 자연스럽게 성기게. 곡 처음 1.5초 이내 노트 금지.
  5. 레인 배치: 스펙트럴 센트로이드/대역 우세에 따른 좌↔우 흐름 + 패턴 규칙. 동시타 최대 2(easy는 동시타 없음, 양손이 나뉘도록 좌 0-2/우 3-5 각 1개). 같은 레인 연타 최소 간격: expert 0.16s, hard 0.2s, normal 0.3s, easy 0.45s. 계단/트릴 등 자연스러운 손배치 선호, 시드 고정 PRNG(결정적 결과). 손 균형: 왼손(레인 0-2) 노트 비율 44~56%, hard/expert는 한 손 단일 노트 연속 최대 3(normal 4. 동시타는 연속을 끊고, 반대 손 hold 때문에 강제된 노트는 세지 않음). hold를 놓는 손은 곡 전체 균형이 맞는 쪽으로 고른다.
  6. hold: 지속음(온셋 뒤 에너지 유지 & 다음 온셋까지 간격 ≥ 1박)에서 생성, 길이 0.4~4초, 비율 약 8~15%. hold 중 같은 레인에 다른 노트 금지. hold 진행 중에는 반대 손 쪽에만 노트 배치.
  7. flick: 강한 악센트/프레이즈 끝에 5~10%(easy는 0~3%). flick 직후 같은 레인 0.25s 내 노트 금지.
  8. level: 밀도 기반 산정(easy 5~9, normal 10~15, hard 16~22, expert 23~30).
- 3~5분 곡을 수 초 내 분석.

### PB.Core / PB.Storage / PB.UI (SHELL)
```js
PB.Core.settings            // 로드된 Settings (기본값 병합), PB.Core.saveSettings()
PB.Core.isValidBpm(v) / formatBpm(v) / BPM_MIN(40) / BPM_MAX(300)
PB.Core.calibrateOffset(taps, clicks, {outlierMs=200, minValid=10}) // 순수 함수. 같은 시계의 초 단위 시각 배열.
                            // 각 탭을 가장 가까운 클릭에 맞추고 outlierMs 넘는 것은 버림. 남은 탭이 minValid 미만이면 null,
                            // 아니면 {medianMs, spreadMs(표준편차), suggestedMs(반올림 중앙값, -300..300), used, dropped}. 늦게 누르면 양수
PB.Core.makeChartExport(meta, analysis) / chartFileName(title, artist) // 채보 파일 객체, "아티스트 - 제목.pbchart.json"
PB.Core.parseChartFile(text, songDuration) // 순수 함수, 예외 없음. {ok:true, analysis, fileDuration} | {ok:false, error(한국어)}
PB.Storage.addSong({title, artist, audioBlob, analysis}) // Promise<id>   (IndexedDB 'prisma-beat')
PB.Storage.listSongs()      // Promise<[{id,title,artist,bpm,bpmAuto(Number|null),bpmOverride(Number 40..300|null),duration,levels:{easy..},best:{easy:{score,rank,fullCombo}|null,..},addedAt}]> (Blob 제외)
PB.Storage.getSong(id)      // Promise<{...메타, audioBlob, analysis}>
PB.Storage.updateSong(id, patch) / deleteSong(id) / saveScore(id, difficulty, result) // 최고 점수만 갱신
```
화면 흐름: 타이틀 → 곡 선택(라이브러리) → [곡 추가: 파일 선택/드래그앤드롭 → 디코드 → 분석 진행바 → 저장] → 난이도 선택 → 플레이 → 결과 → 곡 선택.
- 곡 추가: 여러 파일 동시 드롭 지원. 제목/아티스트는 파일명 `아티스트 - 제목.mp3` 패턴에서 추정, 이후 편집 가능.
- 곡 선택: 카드 리스트(↑↓/휠/클릭), 선택 시 `PB.Audio.preview`, 난이도 탭(←→), 최고 기록/랭크 표시, Enter로 시작. 곡별 메뉴: 정보 편집, 채보 재생성, 곡별 오프셋(ms, song.offsetMs — settings.audioOffsetMs에 더해 게임에 전달), 삭제(확인).
  - BPM 조정: ÷2, ×2, 직접 입력(40~300), 자동 감지. 확인하면 `generate(buf, {bpm})`으로 재생성하고(기록 초기화) 성공 시 `song.bpmOverride`에 저장. 일반 채보 재생성도 저장된 bpmOverride를 그대로 쓴다.
  - 채보 내보내기/가져오기: 파일 형식 `{ format:'prisma-beat-chart', version:1, title, artist, duration, bpmOverride, offsetMs, analysis }`(음원 없음). 가져오기는 신뢰할 수 없는 입력으로 보고 `parseChartFile`로 엄격히 검증한다(5MB 이하, 난이도 4개 모두, 노트는 t 오름차순·0 ≤ t ≤ 곡 길이+1·lane 정수 0..5·type 3종·hold는 dur > 0이고 곡 길이+1 안에서 끝남, 난이도당 최대 20000개). 검증한 필드만 다시 조립해 저장하고, 제목·아티스트·bpmOverride·offsetMs는 가져오지 않는다. 곡 길이가 1초 넘게 다르면 확인을 받는다. 가져오면 기록 초기화.
- 설정 화면: 노트 속도, 오디오 오프셋(+ 오프셋 측정: 100 BPM 클릭에 맞춰 연습 4번 뒤 16번 탭 → `calibrateOffset` 추천 값을 적용. 탭 시각은 `PB.Audio.now()` 축으로 잰다), 음량, 키 바인딩 재설정, easyFlick, autoplay, 배경 어둡기.
- 일시정지 메뉴(onPauseChange): 계속하기 / 다시 시작 / 곡 선택으로.
- 결과 화면: 랭크 등장 애니메이션, 점수 카운트업, 판정 분포 바, FULL COMBO / ALL PERFECT 배지, EARLY/LATE, 신기록 표시, 다시하기/곡 선택.
- 디코드한 AudioBuffer는 메모리 캐시(최근 3곡).

## 4. 디자인 언어 (자체)
- 컨셉: "밤하늘에 떠 있는 프리즘". 깊은 남색 배경 위 빛의 굴절.
- 팔레트: bg `#0b1026`→`#1a1446` 그라디언트, 시안 `#4de8ff`, 마젠타 `#ff5fa8`, 레몬 `#ffe45c`, 바이올렛 `#8a7dff`, 민트 `#7dffb8`, 텍스트 `#eef3ff`.
- 메뉴: 반투명 글래스 패널(blur, 1px 밝은 테두리), 둥근 모서리 16px, 살짝 기울어진(skew) 헤더 리본, 배경에 천천히 떠다니는 삼각 프리즘 파편(CSS/캔버스 애니메이션). 화면 전환은 250ms 슬라이드+페이드. 버튼 hover 시 빛 스윕.
- 게임 화면: 소실점을 향하는 원근 하이웨이(6레인, 얇은 레인 구분선, 박자마다 흐르는 가로 비트 라인), 하단 20% 지점에 빛나는 판정선.
  - tap: 시안 둥근 바 + 흰 하이라이트. flick: 마젠타 바 + 위쪽 셰브론(▲) 애니메이션. hold: 민트 머리/꼬리 + 반투명 몸통(누르는 동안 밝아지고 판정선에서 스파크).
  - 히트 이펙트: 판정별 색(PERFECT 레몬, GREAT 시안, GOOD 민트, MISS 회색)의 링 확산 + 파티클 + 레인 플래시. flick은 위로 솟는 빛줄기.
  - 콤보 마일스톤(50/100/…)마다 화면 가장자리 글로우. 배경은 bgDim 반영, 비트에 맞춰 은은하게 펄스.
- 60fps 유지(오브젝트 풀링, 과도한 shadowBlur 지양).
