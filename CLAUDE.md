# Orch 작업 규칙

## 가장 중요한 규칙: macOS 기본 UI를 사용하지 않는다

Orch 앱의 화면에는 macOS가 기본으로 그려 주는 컨트롤 모양을 그대로 사용하지 않는다. 기본 UI는 앱의 디자인을 해친다. 새 화면을 만들 때와 기존 화면을 고칠 때 모두 적용한다.

- 사용 금지: 스타일을 지정하지 않은 `Button`, `.buttonStyle(.bordered)`, `.buttonStyle(.borderedProminent)`, 기본 모양의 `TextField`와 `TextEditor`, 기본 `Picker`(팝업 버튼, 분할 선택기), 기본 `Toggle`(체크박스, 스위치), 기본 `DisclosureGroup`, 기본 `ProgressView`, `Menu`의 기본 버튼 모양, `Stepper`, `Form`, 기본 스타일의 `List`, 시스템 `.alert`와 `confirmationDialog`, `NSOpenPanel` 같은 시스템 대화 상자.
- 대신 사용할 것: 앱의 자체 컴포넌트(`OrchButton`, `OrchInput` 등 `Orch`로 시작하는 컴포넌트와 `pill`, `badge`, `.panel()`)와 색 상수(`ink`, `mist`, `purple`, `green`, `amber`). 필요한 컴포넌트가 없으면 같은 모양 규칙(흰 배경, 모서리 반경 9, `ink.opacity(0.19~0.22)` 테두리, 강조색 `purple`)으로 자체 컴포넌트를 추가한다.
- 폴더 선택은 앱의 `FolderBrowser`를 사용한다.

### 자체 컴포넌트 목록

모두 `Orch.swift` 위쪽(색 상수와 `pill` 아래)에 있고, 모든 빌드(검사 빌드 포함)에서 보인다.

| 기본 API | 대체 방법 |
|---|---|
| `Button("저장") {}` (스타일 없음, `.bordered`) | `Button("저장") {}.buttonStyle(OrchButton())`. 화면 최상위에 `.buttonStyle(OrchButton())`을 한 번 붙여도 된다(안쪽의 `.plain`은 유지됨). 시트 안은 시트 루트에 따로 붙인다. |
| `.buttonStyle(.borderedProminent)` | `.buttonStyle(OrchButton(.primary))` |
| `Button("삭제",role:.destructive)` | `Button("삭제") {}.buttonStyle(OrchButton(.danger))` |
| `.controlSize(.small)` 버튼 | `.buttonStyle(OrchButton(small:true))` (`OrchButton(.primary,small:true)`도 가능) |
| `TextField("힌트",text:$x)` | `OrchInput(hint:"힌트",text:$x)` (`.onSubmit`, `.disabled` 그대로 사용) |
| `TextField("힌트",text:$x,axis:.vertical).lineLimit(3...6)` | `OrchInput(hint:"힌트",text:$x,axis:.vertical,lineLimit:3...6)` |
| `SecureField("힌트",text:$x)` | `OrchInput(hint:"힌트",text:$x,secure:true)` |
| `Toggle("이름",isOn:$x)` | `Toggle("이름",isOn:$x).toggleStyle(OrchToggle())` (라벨 왼쪽, 스위치 오른쪽 끝. 가로로 늘어놓을 때는 `.fixedSize()`) |
| `Picker("시간",selection:$x) { Text("a").tag(1) }` | `OrchSelect("시간",selection:$x,options:[(1,"a"),(2,"b")])` (첫 인자는 접근성 이름이자 일치하는 값이 없을 때의 표시) |
| `Picker(...).pickerStyle(.segmented)` | `OrchSegment(selection:$x,options:[(1,"a"),(2,"b")])` |
| `DisclosureGroup("제목") { ... }` | `DisclosureGroup("제목") { ... }.disclosureGroupStyle(OrchDisclosure())` (`label:` 형태와 `isExpanded:`도 그대로) |
| `ProgressView()`, `ProgressView("문구")` | `ProgressView().progressViewStyle(OrchSpinner())` (`.controlSize(...)`는 지운다) |
| `Menu("작업 기록") { Button(...) }` | `OrchMenu("작업 기록") { Button(...) }` (항목을 누르면 목록이 닫힘, `.disabled` 그대로) |
| `.alert(제목,isPresented:$x) { 취소, 삭제 } message: { Text(설명) }` | `.orchConfirm(제목,isPresented:$x,message:설명,confirm:"삭제",role:.danger) { 동작 }`. 확인 버튼만 있으면 `cancel:nil`. 작은 버튼이 아니라 화면(또는 시트) 루트에 붙인다(그 영역을 덮는다). |
| `NSOpenPanel` | `FolderBrowser(path:시작경로,git:false,cancel:{ ... }) { path in ... }` (`git` 기본값 `true`는 Git 저장소 최상위만 선택 가능) |

## 글꼴

- 고정폭 글꼴(`.monospaced()`, `design:.monospaced`)을 사용하지 않는다. 코드와 JSON도 앱의 기본 글꼴로 표시한다. 숫자 폭을 맞추는 `monospacedDigit()`만 허용한다.

## 설정의 범위

- 위쪽 막대의 "설정" 버튼은 앱 전체 범위의 설정이다.
- 프로젝트 범위의 설정은 사이드바에서 프로젝트 옆의 설정 버튼(프로젝트 설정 화면)이 담당한다.

## 데이터 안전

- `Feature`와 그 안에 저장되는 타입, `AnalysisJob`에는 옵셔널이 아닌 저장 프로퍼티를 추가하지 않는다(기존 사용자 데이터를 읽지 못하게 된다).
- 실제 사용자의 UserDefaults를 읽거나 수정하는 셸 명령(`defaults read/write/delete`)을 실행하지 않는다. 검사에서는 값을 인자로 받는 순수 함수나 임시 저장소를 사용한다.

## 빌드와 검사

- 자체 검사: `zsh build.sh -D CHECK -D <FLAG> -o <출력 파일> && <출력 파일>` (`AGENT_CHECK`, `AGENT_API_CHECK`, `AGENT_COMMAND_CHECK`, `ANALYSIS_CHECK`, `AUTOMATION_CHECK`, `DESIGN_CHECK`, `DESIGN_SOURCE_CHECK`, `EXPORT_CHECK`, `OBSIDIAN_CHECK`, `PROJECT_CHECK`, `REPOSITORY_CHECK`, `REVIEW_CHECK`, `STORY_CHECK`, `TICKET_CHECK`, `WORKTREE_CHECK`). 기본 검사는 `zsh build.sh -D CHECK Check.swift -o <출력 파일>`로 빌드한다. 검사를 실행할 때는 `CFFIXED_USER_HOME`을 임시 폴더로 지정한다. 지정하지 않으면 `AUTOMATION_CHECK`가 실제 앱 폴더에 작업 공간을 만든다. `PANE_CHECK`, `LOGIN_CHECK`, `CLAUDE_SESSION_CHECK`는 tmux, 키체인, 로그인이 필요하다. `TICKET_CHECK`는 ego lite가 켜져 있어야 하며, 꺼져 있으면 브라우저 검사를 하지 못하고 종료 코드 2로 끝난다.
- 앱 반영: `zsh install.sh` 후 Orch를 다시 실행한다. 사용자의 작업을 방해하지 않도록 반드시 백그라운드로 연다: `open -g Orch.app`.
- 화면 확인용 임시 프로그램도 창을 앞에 띄우지 않는다(활성화 정책 `.prohibited`, 창을 화면에 올리지 않고 비트맵으로만 저장). `CFFIXED_USER_HOME`을 임시 폴더로 지정해서 앱이 만드는 파일을 실제 사용자 폴더와 분리한다. UserDefaults는 분리되지 않고 실제 홈의 `~/Library/Preferences/<실행 파일 이름>.plist`에 저장된다. 따라서 실행 파일 이름을 앱의 번들 ID(`local.orch.vmodel.demo`)와 같게 짓지 않고, 끝나면 자신이 만든 설정 파일을 지운다.
