# Orch 작업 규칙

## 가장 중요한 규칙: macOS 기본 UI를 사용하지 않는다

Orch 앱의 화면에는 macOS가 기본으로 그려 주는 컨트롤 모양을 그대로 사용하지 않는다. 기본 UI는 앱의 디자인을 해친다. 새 화면을 만들 때와 기존 화면을 고칠 때 모두 적용한다.

- 사용 금지: 스타일을 지정하지 않은 `Button`, `.buttonStyle(.bordered)`, `.buttonStyle(.borderedProminent)`, 기본 모양의 `TextField`와 `TextEditor`, 기본 `Picker`(팝업 버튼, 분할 선택기), 기본 `Toggle`(체크박스, 스위치), 기본 `DisclosureGroup`, 기본 `ProgressView`, `Menu`의 기본 버튼 모양, `Stepper`, `Form`, 기본 스타일의 `List`, 시스템 `.alert`와 `confirmationDialog`, `NSOpenPanel` 같은 시스템 대화 상자.
- 대신 사용할 것: 앱의 자체 컴포넌트(`OrchButton`, `OrchInput` 등 `Orch`로 시작하는 컴포넌트와 `pill`, `badge`, `.panel()`)와 색 상수(`ink`, `mist`, `purple`, `green`, `amber`). 필요한 컴포넌트가 없으면 같은 모양 규칙(흰 배경, 모서리 반경 9, `ink.opacity(0.19~0.22)` 테두리, 강조색 `purple`)으로 자체 컴포넌트를 추가한다.
- 폴더 선택은 앱의 `FolderBrowser`를 사용한다.

## 글꼴

- 고정폭 글꼴(`.monospaced()`, `design:.monospaced`)을 사용하지 않는다. 코드와 JSON도 앱의 기본 글꼴로 표시한다. 숫자 폭을 맞추는 `monospacedDigit()`만 허용한다.

## 설정의 범위

- 위쪽 막대의 "설정" 버튼은 앱 전체 범위의 설정이다.
- 프로젝트 범위의 설정은 사이드바에서 프로젝트 옆의 설정 버튼(프로젝트 설정 화면)이 담당한다.

## 데이터 안전

- `Feature`와 그 안에 저장되는 타입, `AnalysisJob`에는 옵셔널이 아닌 저장 프로퍼티를 추가하지 않는다(기존 사용자 데이터를 읽지 못하게 된다).
- 실제 사용자의 UserDefaults를 읽거나 수정하는 셸 명령(`defaults read/write/delete`)을 실행하지 않는다. 검사에서는 값을 인자로 받는 순수 함수나 임시 저장소를 사용한다.

## 빌드와 검사
