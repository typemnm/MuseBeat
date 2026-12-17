# PRISMA BEAT — Godot 4 판

웹판 PRISMA BEAT(저장소 루트의 `index.html`)를 Godot 4.7로 옮긴 판입니다. 내 음원 파일을 넣으면 채보를 자동으로 만들어 주는 6레인 리듬게임이라는 점은 같습니다. 코드는 전부 GDScript이고, 이미지·소리·글꼴 파일 없이 코드로 그리고 합성합니다.

모듈 사이의 계약은 [PORT_SPEC.md](PORT_SPEC.md), 테스트 사용법은 [tests/README.md](tests/README.md), 공용 UI 위젯은 [ui/kit/README.md](ui/kit/README.md)에 있습니다.

## 실행

### 편집기에서 열기
1. Godot **4.7**(표준판, .NET 아님)을 실행합니다.
2. 프로젝트 관리자에서 **가져오기**를 누르고 이 폴더(`godot/`)의 `project.godot`를 고릅니다.
3. 처음 열 때 편집기가 `.godot/` 캐시를 만듭니다. 끝나면 `F5`(프로젝트 실행)로 시작합니다.

렌더러는 Compatibility(OpenGL 3)입니다. 기준 해상도는 1600×900이고, 창 크기를 바꾸면 비율에 맞춰 화면이 넓어지거나 길어집니다(1280×720까지 확인했습니다).

### 명령줄에서 실행
저장소 루트(`musebeat/`)에서:

```bash
godot --path godot --import   # 처음 한 번(클래스 캐시 생성)
godot --path godot            # 게임 실행
```

## 내보내기

`export_presets.cfg`에 프리셋 두 개가 들어 있습니다. 결과물은 `godot/build/`에 생기며 git에서 제외됩니다. 서명·자격 증명은 넣지 않았습니다.

| 프리셋 | 결과 파일 |
|---|---|
| `Windows Desktop` | `build/windows/PRISMA BEAT.exe` (pck 내장, x86_64) |
| `Linux` | `build/linux/prisma-beat.x86_64` (x86_64) |

1. 편집기의 **편집기 → 내보내기 템플릿 관리**에서 4.7 템플릿을 내려받습니다(저장소에는 들어 있지 않습니다).
2. **프로젝트 → 내보내기**에서 프리셋을 고르고 **프로젝트 내보내기**를 누르거나, 명령줄에서 실행합니다.

```bash
mkdir -p godot/build/windows godot/build/linux
godot --headless --path godot --export-release "Windows Desktop" "build/windows/PRISMA BEAT.exe"
godot --headless --path godot --export-release "Linux" build/linux/prisma-beat.x86_64
```

`tests/`, `tools/`, `*.md`는 내보내기에서 빠집니다. macOS 프리셋은 없습니다(서명·공증이 필요해 여기서 다루지 않았습니다).

## 지원하는 음원 형식

- **MP3, OGG Vorbis, WAV**(PCM 8·16·24·32비트, 부동소수점 32·64비트, 모노·스테레오)를 쓸 수 있습니다.
- 웹판에서 되던 **M4A(AAC)와 FLAC은 쓸 수 없습니다.** Opus도 안 됩니다. 넣으면 이유를 알려 주고 건너뜁니다. ffmpeg 등으로 MP3나 OGG로 바꿔서 넣어 주세요.
- 형식은 확장자가 아니라 파일 내용으로 판별합니다.

## 곡 추가

- 곡 선택 화면의 **곡 추가**(`A`)로 파일을 고르거나, 음원 파일을 창 **아무 곳에나 끌어다 놓으세요**. 여러 파일을 한 번에 넣을 수 있습니다. 타이틀 화면에 끌어다 놓으면 곡 선택 화면으로 넘어가 추가합니다(플레이 중에는 무시합니다).
- 파일 이름이 `아티스트 - 제목.mp3` 형식이면 제목/아티스트를 자동으로 채웁니다. 나중에 **곡 메뉴**(`M`) → 정보 편집으로 고칠 수 있습니다.
- 곡 메뉴에서 곡별 오프셋, BPM 조정, 채보 재생성, 채보 내보내기/가져오기(`.pbchart.json`, 웹판과 같은 형식), 삭제를 할 수 있습니다.
- 분석은 곡당 몇 초 걸리고, 그동안에도 화면은 계속 움직입니다. 분석은 별도 스레드에서 돌고, 진행 창에 파일마다 진행률이 나옵니다.

## 조작

| 동작 | 키 (기본값) |
|---|---|
| 탭 노트 (레인 1~6) | `S` `D` `F` `J` `K` `L` |
| 플릭 노트 ▲ (레인 1~6) | `W` `E` `R` `U` `I` `O` |
| 홀드 노트 | 탭 키를 끝까지 누르고 있기 |
| 일시정지 / 재개 | `Esc` |

메뉴: `↑` `↓` 이동 · `←` `→` 난이도/값 조절 · `Enter` 결정 · `Esc` 뒤로 · 곡 선택에서 `Tab` 정렬, `M` 곡 메뉴, `A` 곡 추가. 마우스로도 모두 조작할 수 있습니다.
키는 **설정 → 키 설정**에서 바꿀 수 있고, 이미 쓰는 키를 고르면 두 칸의 키가 서로 바뀝니다. 키는 자판 배열과 상관없이 물리적 위치로 인식합니다. 플릭이 어렵다면 **간편 플릭**을 켜세요. 창이 포커스를 잃으면 자동으로 일시정지합니다.

오프셋 맞추기는 웹판과 같습니다. **설정 → 오프셋 측정**에서 틱 소리에 맞춰 `Space`를 누르고 **적용**하세요. 양수일수록 노트 판정이 늦어집니다.

## 데이터 저장 위치

곡과 기록, 설정은 Godot의 사용자 데이터 폴더 아래 `prisma-beat/`에 파일로 저장됩니다.

| OS | 폴더 |
|---|---|
| Windows | `%APPDATA%\prisma-beat\` |
| Linux | `~/.local/share/prisma-beat/` |
| macOS | `~/Library/Application Support/prisma-beat/` |

- `settings.json`: 설정. 손으로 고친 값이나 깨진 파일도 기본값과 범위로 바로잡아 읽습니다.
- `ui_state.json`: 정렬, 마지막으로 고른 곡과 난이도.
- `library/<곡 id>/`: `meta.json`(제목·기록 등), `analysis.json`(채보), `audio.<확장자>`(넣은 음원의 복사본). 원본 파일을 지워도 게임에는 남습니다.

환경 변수 `PB_DATA_DIR`에 절대 경로를 주면 그 폴더를 대신 씁니다(테스트가 이렇게 실제 데이터를 건드리지 않습니다). 웹판(브라우저 IndexedDB)의 라이브러리는 옮겨지지 않습니다. 채보는 채보 내보내기/가져오기로 옮길 수 있습니다.

## 테스트

저장소 루트에서 실행합니다. 처음이거나 `class_name`이 바뀌었으면 먼저 `godot --headless --path godot --import`를 한 번 실행합니다.

```bash
# 헤드리스 단위 테스트 (tests/*_test.gd)
godot --headless --path godot -s res://tests/run.gd
# 화면 테스트 (tests/*_uitest.gd). xvfb와 OpenGL 3 필요
xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd
# 스위트 하나만
xvfb-run -a godot --path godot --rendering-driver opengl3 --audio-driver Dummy -s res://tests/ui_run.gd -- --suite flow
```

- 각 스위트가 `N/N checks passed`를 출력하고, 실패·스크립트 오류·엔진 오류가 하나라도 있으면 종료 코드 1입니다.
- 화면 테스트의 스크린샷은 `tests/shots/`에 저장됩니다(git 제외).
- `flow` 스위트는 빈 데이터 폴더에서 곡 추가부터 직접 연주, 설정, 재시작 후 복원, MP3·OGG 끌어다 놓기, 1280×720 배치, 4분짜리 곡 추가까지 한 번에 확인합니다. MP3·OGG 부분은 `ffmpeg`가 있을 때만 돕니다. 약 3분 걸립니다.
- 테스트는 임시 폴더를 `PB_DATA_DIR`로 써서 실제 데이터를 건드리지 않습니다.

## 웹판과 다른 점

- **음원 형식**: M4A, FLAC을 쓸 수 없습니다(위 참고).
- **저장소**: 브라우저 IndexedDB 대신 사용자 데이터 폴더의 JSON과 음원 파일입니다.
- **Godot 전용 설정**: 설정의 화면 항목에 전체 화면, 수직 동기화, 최대 FPS가 더 있습니다.
- **타이틀 메뉴**에 종료가 있습니다. 창을 닫아도 소리를 먼저 멈추고 깨끗이 끝냅니다.
- **모달 뒤 흐림 없음**: 대화상자가 열리면 뒤를 흐리게 하지 않고 어둡게만 덮습니다.
- **글꼴**: 글꼴 파일을 넣지 않고 시스템 글꼴(Pretendard, Noto Sans KR, 맑은 고딕, Apple SD Gothic Neo 순)을 씁니다. 컴퓨터에 있는 글꼴에 따라 모양과 굵기가 조금 다를 수 있습니다.
- **오프셋 측정 클릭음**은 음악 음량과 관계없이 마스터 버스로 나옵니다(웹판과 같은 동작을 Godot 버스로 맞춘 것입니다).
- **오디오 시계**: 게임 시계는 Godot의 재생 위치와 출력 지연으로 계산합니다. 출력 장치에 따라 웹판과 같은 곡에서도 알맞은 오디오 오프셋이 다를 수 있으니 오프셋 측정을 한 번 해 주세요.
- 채보 생성 알고리즘과 판정, 점수, 랭크 계산은 웹판과 같은 결과를 내도록 맞췄습니다(`tests/core_web_parity_test.gd`, `tests/chartgen_golden_test.gd`).
