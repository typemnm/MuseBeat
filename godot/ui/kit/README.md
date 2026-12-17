# UI 키트 사용법 (UIKIT)

화면(SHELL)은 이 문서의 위젯과 함수만으로 만든다. 모두 코드로 그리며 이미지·글꼴 파일을 쓰지 않는다.
색·글자 크기·모양은 `SPEC.md` 4절(밤하늘 + 프리즘 빛, 글래스 패널, 기울어진 리본 헤더)을 따른다.
캔버스는 1600×900 기준(`stretch canvas_items + expand`)이라 창이 작아도 좌표는 1600×900 이상으로 생각하면 된다.

키트를 직접 눈으로 보려면 타이틀에서 **Ctrl+Shift+K**(숨은 "키트 갤러리" 화면, `ui/kit/gallery.gd`).
갤러리 코드가 거의 모든 위젯의 사용 예다.

---

## 1. 라우터와 화면 (`ui/router.gd`, `class_name PBRouter`)

메인 씬 루트이며 그룹 `"router"`에 들어 있다. 어디서든 `PBKit.router()`로 얻는다.

```gdscript
var r: Node = PBKit.router()
r.go("select")                          # 앞으로: 오른쪽에서 56px 미끄러지며 들어옴(250ms, 페이드)
r.go("settings", {"from": "title"})     # params는 그 화면의 enter(params)로 간다
r.go("title", {}, "back")               # 뒤로: 왼쪽에서 들어옴
r.go("play", {...}, "none")             # 애니메이션 없이 바로
```

| 멤버 | 설명 |
|---|---|
| `go(screen_name: String, params: Dictionary = {}, dir: String = "fwd") -> void` | 화면 전환. `dir`: `"fwd"` / `"back"` / `"none"`. 같은 화면이면 `enter(params)`만 다시 부른다 |
| `signal screen_changed(name: String)` | 새 화면의 `enter()` 직후 |
| `current: String`, `current_screen: Control`, `previous: String` | 지금/직전 화면 |
| `screen(screen_name) -> Control` | 만들어 둔 화면 노드(없으면 null) |
| `is_transitioning() -> bool` | 전환 애니메이션 중(이때 키·마우스 입력은 막힌다) |
| `toast(msg, kind := "", ms := 2600)` | `PBKit.toast`와 같음 |
| `set_background_mode(m: String)` / `background_mode() -> String` | 배경 모드(아래) |
| `get_background() -> PBBackground`, `get_modal_layer() -> Control`, `get_toast_layer() -> PBToastLayer` | 층 접근 |

### 화면 스크립트 규칙

- 경로: `res://ui/screens/<이름>.gd`, `extends Control`(class_name 없어도 됨). 이름: `title`, `select`, `settings`, `play`, `result`.
- 처음 `go()` 때 한 번 만들어 계속 재사용한다(전체 화면 크기로 붙는다). 떠난 화면은 숨기고 `PROCESS_MODE_DISABLED`.
- 선택 함수:

```gdscript
func enter(params: Dictionary) -> void      # 들어올 때마다(포커스 줄 때는 call_deferred 권장)
func leave() -> void                         # 떠날 때
func screen_input(event: InputEvent) -> bool # 라우터가 GUI보다 먼저 키·마우스 이벤트를 넘긴다. true = 소비
```

- 키 입력 순서: 모달이 열려 있으면 **맨 위 모달만** 키를 받는다(`screen_input`은 불리지 않음).
  아니면 `screen_input(event)` → (false면) 포커스된 컨트롤의 GUI 처리.
  `_input`을 직접 쓰는 노드(예: 게임 `PBGame`)는 라우터보다 먼저 이벤트를 받는다.
- 스크립트가 없거나 잘못되면 "아직 준비 중인 화면이에요" 자리표시 화면이 뜬다(Enter·Esc → 타이틀).
- 시작할 때 `Settings.apply_display()`를 부르고 타이틀로 간다.

### 배경 (`ui/background.gd`, `PBBackground`)

밤하늘 그라데이션 + 별 + 천천히 떠오르는 삼각 프리즘 파편(약 30fps, 마우스 시차).

| 모드 | 뜻 |
|---|---|
| `"normal"` | 움직임(기본) |
| `"static"` | 보이지만 멈춤 |
| `"dim"` | 멈추고 어둡게 덮음 |
| `"hidden"` | 숨김, 그리기 비용 0 (`play` 화면의 기본) |
| `""` | 기본으로 되돌림 |

화면을 바꾸면 기본(`play`=hidden, 나머지=normal)으로 돌아간다. 플레이 화면이 배경을 쓰려면 `enter()`에서
`PBKit.router().set_background_mode("dim")`.

---

## 2. 테마와 그리기 도우미

### `PBTheme` (`ui/theme.gd`)

라우터가 `PBTheme.theme()`를 자기와 루트 창에 걸어 두므로 일반 `Label`/`Button`/`LineEdit`/`ScrollContainer`/
`PanelContainer`(글래스)/`FileDialog`도 같은 모양이 된다.

- 색: `BG0 BG_MID BG1 CYAN MAGENTA LEMON VIOLET MINT TEXT TEXT_DIM TEXT_FAINT LINE LINE_STRONG INK SHADE RANK_D`,
  `DIFF_COLORS{easy,normal,hard,expert}`, `JUDGE_COLORS{perfect,great,good,miss}`
- 크기: `REM=16`, `RADIUS=16`, `FS_XS=11 FS_SM=13 FS_MD=16 FS_LG=20 FS_XL=28`, `SCREEN_PAD=38`, `TRANSITION_SEC=0.25`
- 글꼴: `font(weight := 400) -> Font`(SystemFont: Pretendard → Noto Sans KR → 맑은 고딕 → … → sans-serif),
  `font_var(weight, spacing := 0.0, slant := 0.0, embolden := 0.0) -> Font`(자간 px, 기울임 0.2≈11°)
- 스타일박스: `box(bg, radius := 12, border := 투명, border_w := 0)`, `glass_style(radius := 16, fill_alpha := 0.42, shadow := true)`,
  `modal_style()`, `shade_style(radius := 12)`, `glow_style(color, radius := 12, spread := 11, alpha := 0.45)`, `with_margins(sb, l, t, r, b)`
- 이징: `ease_out(t)`(웹 `--ease` .2,.8,.2,1), `ease_back(t)`(웹 `--ease-back`, 살짝 튐)
- BBCode 도우미: `esc(s)`(사용자 글자 안의 `[` 막기 — 곡 제목 등은 **꼭** 거친다), `strong(s, color := TEXT)`,
  `small(s, size := 11, color := TEXT_DIM)`, `colored(s, color)`
- `blur_enabled`(static, 기본 false): 모달 뒤 흐림은 아직 구현하지 않았다. 대신 배경을 더 어둡게 덮는다.

### `PBDraw` (`ui/kit/draw.gd`) — 직접 `_draw()`를 쓸 때

`rounded_rect_points(rect, radius, seg := 6)`, `linear_texture(colors, offsets := [], angle_deg := 90)`(CSS 각도),
`radial_texture(colors, offsets := [])`, `fill_poly_tex(ci, pts, rect, tex, modulate := WHITE)`,
`rounded_gradient(ci, rect, radius, tex, border := 투명, modulate := WHITE)`, `outline(ci, pts, color, width := 1)`,
`sweep(ci, rect, radius, t, alpha := 1)`(빛 스윕, t 0→1), `hex_points(rect)`, `hex_mark(ci, rect, colors := [CYAN, VIOLET])`,
`text(ci, s, rect, font, size, color, align := -1) -> float`(넘치면 …), `ellipsize(s, font, size, max_w)`, `text_width(s, font, size)`,
`icon(ci, kind, center, sz, color)` — kind: `play plus gear exit back chevron_left chevron_right check cross folder music menu refresh`.

### `PBKit` (`ui/kit/kit.gd`) — 공용 진입점

| 함수 | 설명 |
|---|---|
| `router() -> Node` | 라우터(없으면 null) |
| `sfx(sfx_name: String)` | `AudioEngine.sfx()`(없으면 조용히 무시). `uiMove` `uiSelect` `uiBack` |
| `toast(msg, kind := "", ms := 2600)` | 토스트 |
| `modal(opts: Dictionary) -> PBModal` | 모달 열기 |
| `confirm(title, body, ok_label := "확인", danger := false, focus_cancel := false) -> bool` | **await**로 확인/취소 |
| `jobs(title) -> PBJobsModal` | 작업 진행 모달 |
| `top_modal() -> PBModal`, `modal_open() -> bool`, `modal_count() -> int`, `close_all_modals(force := false)` | 모달 상태 |
| `modal_layer() -> Control`, `toast_layer() -> Node` | 층(라우터가 없으면 루트에 임시 층을 만든다) |
| `label(text, size := 16, color := TEXT, weight := 500) -> Label` | 글자 |
| `rich(bbcode, size := 16, color := TEXT_DIM) -> RichTextLabel` | 줄바꿈되는 BBCode 글(내용 높이에 맞춤, 굵게 `[b]`는 800) |
| `hbox(sep := 12)`, `vbox(sep := 12)`, `spacer()`, `margin(child, l, t, r, b)` | 배치 도우미 |

---

## 3. 키보드 탐색 (`PBNav`, `ui/kit/nav.gd`)

웹 `navKey`와 같은 규칙: 방향키는 화면 위치 기준으로 가장 가까운 항목으로, Tab/Shift+Tab 순서 이동,
Enter/Space = 누르기, 위아래 끝에서 돌기(옵션). 이동하면 `uiMove` 소리.
대상: 보이고 `focus_mode == FOCUS_ALL`이고 비활성이 아닌 Control(메타 `kit_nav = false`면 제외).

```gdscript
func screen_input(event: InputEvent) -> bool:
	var ev := event as InputEventKey
	if ev and ev.pressed and PBNav.is_back(ev):      # Esc 또는 Backspace
		PBKit.sfx("uiBack")
		PBKit.router().go("title", {}, "back")
		return true
	return PBNav.handle_key(event, $Panel, {"wrap": true, "on_enter": _start})
```

- `handle_key(event, root, opts := {}) -> bool` — opts: `wrap`(bool), `tab`(기본 true), `on_enter`(포커스 없을 때 Enter),
  `on_submit`(LineEdit에서 Enter). LineEdit 안에서 ←→·글자 입력은 건드리지 않는다(↑↓는 다음 항목).
  포커스된 컨트롤이 `kit_wants_key(ev: InputEventKey) -> bool`을 갖고 true를 돌려주면 그 키는 넘긴다(설정 줄의 ←→).
  Enter는 포커스된 항목의 `kit_activate()`가 있으면 그것을, 없으면 버튼의 `pressed`를 낸다.
- `move(root, dir: Vector2, wrap_around := false, sound := true) -> bool`, `focus(c, sound := false)`, `focusables(root) -> Array[Control]`,
  `is_navigable(c)`, `focus_owner(root)`, `contains(root, c)`, `ensure_visible(c)`(ScrollContainer 안이면 스크롤), `activate(c)`
- `key_of(ev) -> Key`(physical 우선), `is_enter(ev)`, `is_back(ev)`, `shift_held(ev := null) -> bool`

키트 버튼과 설정 줄은 마우스를 **움직여** 올리면 포커스를 가져간다(웹 `wireHoverFocus`).

---

## 4. 위젯

### 리본 헤더 / 상단 줄

```gdscript
var bar := PBTopBar.new("설정", "변경 사항은 바로 저장됩니다")   # MarginContainer, 위쪽 전체 폭
add_child(bar)
var back := PBButton.new("돌아가기", "normal", "sm", "back")
bar.actions.add_child(back)            # 오른쪽 버튼 자리(HBox)
bar.set_title("곡 선택"); bar.set_sub("라이브러리 12곡")
```
- `PBTopBar.new(title := "", sub := "")`: `ribbon: PBRibbon`, `sub_label: Label`, `actions: HBoxContainer`.
- `PBRibbon.new(text := "", centered := false)`: 14° 기울어진 시안→바이올렛→마젠타 띠, 어두운 굵은 글자. `bleed_left`(왼쪽 화면 밖으로 늘림), `font_size`(18).

### 글래스 패널 / 묶음 / 작은 머리

```gdscript
var p := PBGlassPanel.new()            # "glass"(기본) | "modal" | "shade"(패널 안 어두운 상자)
p.set_padding(24, 20, 24, 20)          # 자기 자신을 돌려준다
p.add_child(content)

var g := PBGroup.new("게임플레이")     # 글래스 패널 + 육각 표식 머리 + rows(VBox)
g.add_row(PBSliderRow.new(...))
var h := PBHexLabel.new("난이도", 13)  # 육각 표식 + 흐린 작은 제목
```
`PBGlassPanel`: `variant`, `radius`. `PBGroup`: `title_label: PBHexLabel`, `rows: VBoxContainer`, `add_row(c) -> Control`.

### 버튼 `PBButton` (extends BaseButton)

```gdscript
var b := PBButton.new("플레이", "primary", "big", "play", "Enter")
b.pressed.connect(_on_play)
```
- `PBButton.new(text := "", kind := "normal", size := "md", icon := "", key_hint := "")`
- `kind`: `normal`(글래스) | `primary`(시안→바이올렛→마젠타) | `danger`(마젠타) | `ghost`(테두리만)
- `size_class`: `sm` | `md` | `big`(타이틀 메뉴) | `row`(목록 줄: 왼쪽 정렬, 오른쪽에 `desc`)
- 속성: `text`, `icon_name`, `key_hint`(kbd 표시), `desc`(오른쪽 흐린 설명), `sub_text`(둘째 줄), `align`(-1 왼쪽, 0 가운데),
  `picked`(레몬색 "선택됨" 표시, 예: 난이도), `disabled`, `min_width`, `hover_focus`(기본 true), `press_sfx`(기본 `"uiSelect"`, 닫기류는 `"uiBack"`)
- 포커스: 시안 빛 테두리(위험 버튼은 마젠타). 올리기/포커스 때 빛 스윕, 누르면 0.97로 눌림, 비활성은 40%.

### 칩 · 배지 · 키 표시

```gdscript
PBChip.new("BPM [b]128[/b]")               # [b]…[/b]만 굵게(그 외 BBCode 없음)
PBChip.new("BPM [b]174[/b] · 수동", "warn") # kind: "" | warn(레몬) | ok(민트) | err(마젠타) | accent(시안)
PBBadge.new("FULL COMBO", "fc")            # kind: mint | fc | ap | dim | newrec | auto | warn, big=true면 결과 화면용
PBKbd.new("Esc")                           # 키 모양 글자
```
`PBChip.plain(s)`는 `[b]` 표시를 뺀 글자.

### 키 안내 줄 `PBKeyHints` (HFlowContainer, 가운데 정렬)

```gdscript
var hints := PBKeyHints.new([
	[["↑", "↓"], "곡"], [["←", "→"], "난이도"], ["Enter", "플레이"], ["Esc", "뒤로"],
])
hints.set_items([[["←", "→"], "값 조절 (", ["Shift"], "미세)"]])
```
항목 하나 = 배열. 문자열은 그냥 글자, 배열 안의 문자열은 키 모양(첫 칸이 문자열이면 그 하나가 키).

### 메뉴 목록 `PBMenuList` (VBox, 웹 `.menu-list`)

```gdscript
var ml := PBMenuList.new()
ml.add_item("edit", "정보 편집", "제목 · 아티스트")
ml.add_item("export", "채보 내보내기", "준비 중", "normal", true)   # 비활성
ml.add_item("delete", "곡 삭제", "되돌릴 수 없음", "danger")
ml.item_activated.connect(func(id: String) -> void: ...)
ml.focus_item()       # 첫 활성 항목(또는 focus_item("edit"))
```
`get_item(id) -> PBButton`, `set_item_disabled(id, b)`, `set_item_desc(id, desc)`, `clear_items()`.

### 설정 줄 (웹 `.set-row`) — 줄 전체가 포커스를 받는다

공통(`PBSettingRow`): `key`(자유 식별자, 예: Settings 키), `name_label`, `desc_label`, `control_slot`, `value_label`(오른쪽 BBCode),
`set_label(t)`, `set_desc(t)`, `set_value_text(bbcode)`. ←→ = 조절(Shift = 미세), Enter/Space/클릭 = 실행.

```gdscript
# 슬라이더: (이름, 설명, 최소, 최대, 한 칸, 미세 한 칸, 값, 값 표시 함수)
var speed := PBSliderRow.new("노트 속도", "높을수록 노트가 빠르게 내려옵니다", 1.0, 12.0, 0.5, 0.1, 8.0,
	func(v: float) -> String: return "%.1f" % v + PBTheme.small(" · %.2f초" % (8.0 / v)))
speed.key = "speed"
speed.value_changed.connect(func(v: float) -> void: Settings.set_value("speed", v))
var off := PBSliderRow.new("오디오 오프셋", "양수 = 노트 판정을 늦게", -300, 300, 5, 1, 0,
	func(v: float) -> String: return "%d" % v + PBTheme.small(" ms"))
off.zero_mark = true                      # 0 눈금, 0에서 값 쪽으로 채움
speed.set_value(9.0)                      # emit 기본 false(시그널 없이 바꾸기)

# 켜기/끄기
var flick := PBToggleRow.new("간편 플릭", "탭 키로도 플릭 노트를 처리", false)
flick.toggled.connect(func(on: bool) -> void: ...)        # set_on(v, emit := false), flip()

# 선택지(값, 표시) 목록
var fps := PBStepperRow.new("최대 FPS", "0이면 제한 없음", [[0, "제한 없음"], [60, "60"], [120, "120"], [144, "144"]], 0)
fps.value_changed.connect(func(v: Variant) -> void: ...)  # set_value(v, emit := false), set_options(opts, selected), value_text()
# 숫자 스테퍼: (이름, 설명, 최소, 최대, 한 칸, 미세 한 칸, 값, 표시 함수)
# numeric()은 PBSettingRow 타입으로 돌려준다(as PBStepperRow로 받기). 이미 만든 줄은 set_numeric(최소, 최대, 한 칸, 미세, 값, 표시 함수)
var so := PBStepperRow.numeric("곡별 오프셋", "Shift = 1ms", -300, 300, 10, 1, 0,
	func(v: float) -> String: return "%+d ms" % v if v != 0 else "0 ms") as PBStepperRow

# 버튼 하나(오른쪽 "측정하기 ›")
var cal := PBActionRow.new("오프셋 측정", "박자 소리에 맞춰 눌러 추천 값을 찾아요", "측정하기")
cal.activated.connect(_open_calibration)
```
- 슬라이더는 마우스로 누르거나 끌어도 되고, 소리는 `adjust_sfx`(기본 `uiMove`, 60ms 간격 제한).
- 주의(Godot 4.7에서 확인): class_name 스크립트 안의 정적 함수가 자기 class_name을 반환 타입·지역 변수 타입으로 쓰면, 그 스크립트를 쓰는 화면을 한 번 연 뒤 종료할 때 키트 스크립트들이 해제되지 않아 테마·그리기 캐시가 누수(ObjectDB·GL 텍스처)로 남는 경우가 있었다. 그래서 `numeric()`은 자기 이름 대신 불러온 스크립트로 만든다.
- 스테퍼: `wrap_around`(끝에서 돌기), Enter는 다음 선택지(돌기). 양옆 ‹ › 버튼은 마우스용(포커스 없음).

### 글자 칸 `PBTextField` (웹 `.field`)

```gdscript
var f := PBTextField.new("직접 입력 (40–300, 소수점 가능)", "", "예: 174", 8)  # (이름, 글자, 자리표시, 최대 길이 0=제한 없음)
f.validator = func(t: String) -> String:
	return "" if t.is_valid_float() and float(t) >= 40.0 and float(t) <= 300.0 else "40~300 사이의 숫자를 입력해 주세요"
f.live_validate = true                    # 칠 때마다 검사(아니면 validate()를 부를 때만)
f.submitted.connect(func(t: String) -> void: if f.validate(): _apply(float(t)))
f.grab_input_focus()
f.set_message("저장했어요", "ok")         # kind: error(마젠타 테두리) | info | ok, "" = 지움
```
`text`(속성), `line_edit: LineEdit`, `label`, `message: RichTextLabel`, `get_message()`, 시그널 `text_changed(text)`, `submitted(text)`.
모달 안에서는 opts의 `on_submit`도 쓸 수 있다.

### 진행 막대 `PBProgressBar`

`value`(0~1, 200ms 부드럽게 따라감), `state`: `run`(흐르는 무지개) | `done`(민트) | `error`(마젠타), `bar_height`, `shown_value()`.

### 카드 목록 `PBCardList` + `PBCard` (웹 `#song-list`)

```gdscript
var list := PBCardList.new()            # 부모가 크기를 준다(예: SIZE_EXPAND_FILL)
for s in songs:
	var c := PBCard.make(PBTheme.esc(s.title), PBTheme.esc(s.artist), "Lv %d" % s.level, s.hue)
	list.add_card(c)                     # 직접 꾸미려면 PBCard.new(hue) 후 c.content(HBox)에 넣는다
list.selection_changed.connect(_on_pick)
list.activated.connect(_on_play)        # Enter·더블클릭
list.select(0, false)                    # (index, animate := true, emit := true)
```
- 선택 카드는 오른쪽으로 22px 나오고 목록 가운데로 부드럽게 스크롤, 위아래 6%는 흐려진다.
- 키: ↑↓ PageUp/PageDown Home End Enter(목록에 포커스가 있을 때). 휠 한 칸 = 한 카드. 클릭 = 선택.
- 포커스 없이 화면 키로 움직이려면 `screen_input`에서 `if list.handle_key(event): return true`.
- `count()`, `get_card(i)`, `get_cards()`, `clear()`, `move(delta) -> bool`, `index_at(local_pos)`, `is_settled()`, `wrap_around`(끝에서 돌기), `move_sfx`.
- `PBCard`: `HEIGHT = 77`, `hue`(왼쪽 색 띠), `selected`, `content: HBoxContainer`, `PBCard.text_block(title, sub := "") -> VBoxContainer`.

### 보석 그림 `PBGem`

`PBGem.new("logo" | "icon" | "spinner")`, 크기는 `custom_minimum_size`. `animate = false`면 멈춤.
빈 라이브러리·끌어다 놓기 안내에는 `"icon"`, 불러오는 중에는 `"spinner"`.

---

## 5. 모달 · 확인 · 작업 진행 · 토스트

### 모달 `PBModal`

```gdscript
var list := PBMenuList.new()
list.add_item("edit", "정보 편집")
var m := PBKit.modal({
	"title": "곡 메뉴", "sub": PBTheme.esc(song.title),
	"body": list,                                    # Control 또는 BBCode 문자열
	"buttons": [{"label": "닫기", "value": null}],
})
list.item_activated.connect(func(id: String) -> void: m.close(id))
var picked: Variant = await m.closed               # 닫힌 값(Esc·배경 클릭이면 esc_value, 기본 null)
```
opts:

| 키 | 뜻 |
|---|---|
| `title`, `sub` | 머리(육각 표식 + 제목 + 흐린 부제) |
| `body` | Control 하나 또는 BBCode 문자열. 화면 높이의 88%를 넘으면 스크롤 |
| `buttons` | `[{label, value, kind("normal"/"primary"/"danger"/"ghost") 또는 primary:true/danger:true, close(기본 true), disabled, id, key_hint}]` 오른쪽 정렬 |
| `wide` / `width` | 704px(기본 544px) / 직접 지정 |
| `closable`(기본 true), `esc_value` | false면 Esc·배경 클릭으로 닫히지 않음 |
| `focus` / `focus_button` | 처음 포커스할 Control / 그 값(또는 id)의 버튼. 없으면 첫 primary 버튼, 없으면 패널 안 첫 항목 |
| `on_button` | `func(value, modal) -> bool` false를 돌려주면 닫지 않음(입력 검증 등) |
| `on_key` | `func(ev: InputEventKey) -> bool` 기본 키 처리보다 먼저(예: 키 바인딩 대기) |
| `on_submit` | `func() -> void` 글자 칸에서 Enter |
| `body_max_height` | 본문 최대 높이(px) |

- 열리면 배경을 어둡게 덮고 패널이 살짝 튀며 나타난다(180ms 페이드 + 260ms 팝). 닫히면 160ms 페이드.
- 포커스는 패널 안에 갇힌다(↑↓←→ Tab 둘레 돌기, 마우스로 밖을 눌러도 되돌아옴). 쌓을 수 있고 맨 위만 키를 받는다.
  닫히면 그 아래 모달(또는 모달을 열기 전 컨트롤)로 포커스가 돌아간다.
- 메서드: `close(value := null)`(시그널 `closed`는 즉시), `set_title(t)`, `set_sub(t)`, `set_body(body)`, `set_buttons(arr)`,
  `get_button(value_or_id) -> PBButton`, `get_buttons()`, `is_top()`, `is_closing()`. 시그널 `button_pressed(value)`, `closed(value)`.
  멤버 `panel`, `title_label`, `sub_label`, `body_box`, `actions`, `closable`, `esc_value`.
- `null`/`false` 값 버튼은 누를 때 `uiBack` 소리.

### 확인 대화상자

```gdscript
var ok: bool = await PBKit.confirm("곡 삭제",
	PBTheme.strong(PBTheme.esc(title)) + " 을(를) 삭제할까요?\n음원, 채보, 기록이 모두 사라지며 되돌릴 수 없습니다.",
	"삭제", true)          # danger = true → 처음 포커스가 "취소"
```
`confirm(title, body, ok_label := "확인", danger := false, focus_cancel := false) -> bool` — 취소·Esc·배경 클릭은 false.

### 작업 진행 모달 `PBJobsModal` (웹 "곡 추가" 진행 창)

```gdscript
var jm := PBKit.jobs("곡 추가")
var rows: Array[PBJobRow] = []
for p in paths:
	rows.append(jm.add_job(p.get_file()))      # "대기 중"
rows[0].set_progress(0.4, "온셋 검출")         # (0~1, 단계 글자, 상태 글자 기본 "40%")
rows[0].done()                                 # 민트 "완료"   (done(msg := "완료"))
rows[1].fail("실패", "지원하지 않는 형식이에요") # 마젠타       (fail(status := "실패", stage := ""))
jm.finish()                                    # 닫기 버튼 "처리 중…"(꺼짐) → "확인"(켜지고 포커스)
await jm.closed                                # 값 "close"
```
- 부제는 자동: `"N / M 처리됨"` → 모두 끝나면 `"완료 N · 실패 M"`. 처리 중에는 Esc로 닫히지 않는다.
- `auto_finish = true`면 모든 줄이 끝날 때 `finish()`를 저절로 부른다. `set_busy(b)`, `is_busy()`, `get_jobs()`, `list`.
- `PBJobRow`: `state`(`wait`/`run`/`done`/`error`), `progress`, `name_label`, `status_label`, `stage_label`, `bar`, `is_finished()`, 시그널 `state_changed(job)`.

### 토스트

```gdscript
PBKit.toast("저장했어요")
PBKit.toast("채보를 가져오지 못했어요 · 파일이 너무 커요", "err")   # kind: "" | ok | err(=error)
PBKit.toast("곡 3개를 추가했어요", "ok", 4000)                       # ms 뒤 사라짐(기본 2600)
```
화면 아래 가운데 알약 모양. 한 번에 3개까지 보이고 나머지는 차례를 기다린다(기다리는 게 있으면 가장 오래된 것을 빨리 내림).
`PBToastLayer`: `visible_messages() -> Array[String]`, `queued_count()`, `clear()`.

---

## 6. 파일 대화상자 `PBFilePicker`

```gdscript
var paths: PackedStringArray = await PBFilePicker.open_files("곡 추가", PBFilePicker.AUDIO_FILTERS)
var path: String = await PBFilePicker.open_file("채보 가져오기", PBFilePicker.CHART_FILTERS)
var out: String = await PBFilePicker.save_file("채보 내보내기", PBFilePicker.CHART_FILTERS, "아티스트 - 제목.pbchart.json")
if out.is_empty(): return   # 취소
```
- 운영체제 대화상자(`DisplayServer.file_dialog_show`)가 있으면 그것을, 없으면(이 컨테이너가 그렇다) 모달 층에 `FileDialog`를 띄운다.
  마지막으로 고른 폴더(`last_dir`)에서 시작한다. `native_available() -> bool`.
- 필터 형식은 Godot와 같음: `"*.mp3, *.ogg ; 음원 파일"`. 상수 `AUDIO_FILTERS`, `CHART_FILTERS`.
- 테스트: `PBFilePicker.override = func(mode: String, filters: PackedStringArray, default_name: String) -> PackedStringArray: ...`
  (mode `"open"` / `"open_multi"` / `"save"`)를 주면 대화상자 없이 그 값을 돌려준다. 끝나면 `Callable()`로 되돌린다.
  `force_fallback = true`면 FileDialog 경로를 강제하고, 떠 있는 대화상자는 `active_dialog`.
- 창에 파일 끌어다 놓기는 화면이 직접: `get_window().files_dropped.connect(_on_drop)`(떠날 때 끊기).

---

## 7. 화면을 만들 때 지킬 것

- 화면 루트는 전체 화면. 위쪽 `PBTopBar`, 아래 가운데 `PBKeyHints`(아래 여백 약 24px), 좌우 여백 `PBTheme.SCREEN_PAD`.
- 사용자 글자(곡 제목·아티스트)를 BBCode에 넣을 때는 `PBTheme.esc()`.
- 모든 조작은 키보드와 마우스 둘 다 되게: 키트 위젯을 쓰고 `screen_input`에서 `PBNav.handle_key`로 이동을 맡긴다.
- Esc 처리 순서: 모달이 열려 있으면 모달이 먼저 받는다(화면은 신경 쓰지 않아도 됨).
- 1280×720 창에서도 넘치지 않게(캔버스는 최소 1600×900). 확인은 `tests/ui_kit_uitest.gd`의 `_overflow_problems()` 방식 참고.
- 문구는 웹(`js/ui.js`)과 같은 말투(해요체), 진행 중 문구는 "…".
