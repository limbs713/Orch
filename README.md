<div align="center">

<img src="Orch.png" width="120" alt="Orch 로고">

# Orch

**요구사항을 넣으면 AI 에이전트가 설계, 구현, 테스트를 차례로 진행하는 macOS 앱**

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-1f2937)
![Swift 6](https://img.shields.io/badge/Swift-6-c2410c)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-1d4ed8)
![Claude Code, Codex, Gemini](https://img.shields.io/badge/AI-Claude%20Code%20%7C%20Codex%20%7C%20Gemini-6d4bd8)

[진행 방식](#어떻게-진행되나요) · [주요 기능](#주요-기능) · [화면](#화면) · [시작하기](#시작하기) · [데이터와 개인정보](#데이터와-개인정보) · [개발자 안내](#개발자-안내)

<img src="docs/images/task.png" width="900" alt="Orch의 태스크 화면. 위에는 기능 4개의 진행 상황이, 아래에는 고른 기능의 V-모델 다이어그램이 있습니다.">

</div>

## 어떻게 진행되나요

Orch는 V-모델 순서로 일합니다. 왼쪽에서 설계하고, 맨 아래에서 구현하고, 오른쪽에서 테스트합니다. 가로로 이은 테스트는 같은 높이의 설계대로 만들었는지 확인합니다.

<p align="center"><img src="docs/images/v-model.svg" width="900" alt="V-모델 진행 순서. 요구사항, API·아키텍처, 상세 설계, 구현, 단위 테스트, 통합 테스트, 시스템 테스트 순서로 진행하고, 각 테스트는 같은 높이의 설계를 확인합니다."></p>

시스템 테스트까지 끝나면 마지막으로 코드 리뷰를 확인합니다. 그동안 사용자가 하는 일은 네 가지입니다.

1. **요구사항을 넣습니다.** 직접 쓰거나 티켓 주소로 가져옵니다.
2. **질문에 답합니다.** 원문만으로 정할 수 없는 것은 에이전트가 "결정할 사항"으로 묻습니다.
3. **설계를 확인하고 승인합니다.** 고칠 점이 있으면 수정을 요청합니다. 요구사항, API·아키텍처, 상세 설계는 단계마다 직접 승인할지 자동으로 승인할지 정할 수 있습니다.
4. **결과를 확인합니다.** 구현과 테스트 결과를 보고, 커밋하고 푸시한 뒤 리뷰를 확인합니다.

작업은 다음과 같이 나뉩니다.

| 단위     | 뜻                                                   |
| -------- | ---------------------------------------------------- |
| 프로젝트 | 소스 저장소와 설정을 묶은 것                         |
| 스토리   | 요구사항 원문 하나                                   |
| 태스크   | 스토리에서 저장소 하나가 맡은 일                     |
| 기능     | 태스크 안에서 함께 설계하고 구현하는 요구사항의 모음 |

## 주요 기능

<table>
<tr>
<td width="50%" valign="top">

**기능 단위 진행**<br>
설계부터 단위 테스트까지 기능마다 따로 진행하고, 통합 테스트부터 합칩니다.

</td>
<td width="50%" valign="top">

**여러 저장소**<br>
스토리 하나를 저장소별 태스크로 나눕니다.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**내 파일 보호**<br>
별도의 Git worktree와 브랜치에서 작업하므로 연결한 소스 폴더의 파일은 고치지 않습니다.

</td>
<td width="50%" valign="top">

**필요한 API만 기다리기**<br>
다른 태스크의 API를 쓰는 기능만 그 API의 설계가 승인될 때까지 기다립니다.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**쉬운 설명**<br>
결정할 사항이 어려우면 "쉽게 설명해 줘"를 누르고, 궁금한 점을 이어서 물어봅니다.

</td>
<td width="50%" valign="top">

**디자인 근거**<br>
PNG, JPG, PDF로 등록한 화면을 관련 있는 요구사항에 연결합니다.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**리뷰 연동**<br>
GitHub, GitLab, Gerrit의 리뷰를 조회하고 답글과 승인을 보냅니다.

</td>
<td width="50%" valign="top">

**Obsidian 연결**<br>
vault에서 관련 문서를 찾고, 완료한 스토리의 문서를 저장합니다.

</td>
</tr>
</table>

티켓은 Jira, Polarion, 일반 웹 문서에서 가져올 수 있습니다.

## 화면

### 지금 무엇을 하고 있는지 한눈에

내 확인을 기다리는 일이 맨 위에 모이고, 실행 중인 에이전트는 스토리별로 단계와 하는 일, 걸린 시간을 보여 줍니다.

<p align="center"><img src="docs/images/agents.png" width="860" alt="Agent 화면. 확인이 필요한 것 3개와 스토리별로 실행 중인 에이전트 목록을 보여 줍니다."></p>

### 설계를 그림으로 확인하고 승인

에이전트가 설계한 구성 요소와 연결을 다이어그램으로 보고, API 명세까지 확인한 뒤 승인하거나 수정을 요청합니다.

<p align="center"><img src="docs/images/architecture.png" width="860" alt="API·아키텍처 단계의 화면. 화면, API, 서비스, 저장소의 연결을 컴포넌트 다이어그램으로 보여 줍니다."></p>

## 시작하기

### 필요한 것

| 구분 | 프로그램                                                             | 쓰는 곳                   |
| ---- | -------------------------------------------------------------------- | ------------------------- |
| 필수 | macOS 15 이상                                                        | 앱 실행                   |
| 필수 | Swift 6 컴파일러(Command Line Tools의 Swift 6.0.3에서 확인)          | 앱 빌드                   |
| 필수 | Git                                                                  | 작업 폴더와 브랜치 만들기 |
| 필수 | tmux                                                                 | 에이전트 실행             |
| 필수 | Claude Code(`claude`), Codex(`codex`), Gemini(`gemini`) 중 하나 이상 | 단계별 작업               |
| 선택 | ego lite와 `ego-browser`                                             | 티켓 가져오기             |
| 선택 | Obsidian과 MCP Connector 플러그인                                    | 문서 찾기와 저장          |
| 선택 | Postman CLI 또는 Newman                                              | 통합 테스트               |
| 선택 | Playwright                                                           | 시스템 테스트             |

Claude Code는 구독 계정이나 API 키로 연결하고, Codex와 Gemini는 API 키로 연결합니다.

### 설치

저장소를 내려받아 설치합니다. 같은 폴더에 `Orch.app`이 만들어집니다.

```sh
git clone git@github.com:limbs713/Orch.git
cd Orch
zsh install.sh
open Orch.app
```

### 처음 할 일

1. 설정의 **계정 연결**에서 AI 계정을 추가합니다.
2. 설정의 **단계별 설정**에서 단계마다 사용할 모델을 고릅니다.
3. **프로젝트 추가**를 눌러 소스 폴더를 연결합니다. **빌드 및 테스트**에서 Orch가 찾은 명령이 맞는지 확인합니다.
4. **새 스토리**를 눌러 요구사항을 넣습니다.

## 데이터와 개인정보

| 데이터                              | 저장 위치                                            |
| ----------------------------------- | ---------------------------------------------------- |
| 스토리와 설정                       | `~/Library/Preferences/local.orch.vmodel.demo.plist` |
| 작업 폴더                           | `~/Library/Application Support/Orch/Worktrees`       |
| 디자인 자료                         | `~/Library/Application Support/Orch/Designs`         |
| API 키, 연동 토큰, 티켓 로그인 정보 | macOS 키체인                                         |

> [!IMPORTANT]
> 단계를 실행하면 아래 내용 가운데 관련 있는 것이 그 단계에 지정한 AI 서비스로 전송됩니다.
>
> - 요구사항 원문과 승인한 설계
> - 프로젝트의 소스 코드
> - 연결한 Obsidian 문서
> - 등록한 디자인 화면의 이름과 화면에서 읽은 글
>
> 비밀 값이 있을 만한 파일과 줄은 이름과 형식으로 찾아 제외합니다. 모든 비밀 값을 찾는다고 보장하지는 않으므로, 보내도 되는 자료만 연결해 주세요.

## 개발자 안내

<details>
<summary><b>빌드 옵션</b></summary>

<br>

실행 파일만 만들려면 `build.sh`에 출력 파일을 지정합니다.

```sh
zsh build.sh -o /tmp/orch
```

`install.sh`는 임시 서명을 사용합니다. 그래서 다시 빌드하면 키체인이 접근 권한을 다시 물을 수 있습니다. 자신의 인증서로 서명하려면 `ORCH_SIGN_IDENTITY`에 지정합니다.

```sh
security find-identity -v -p codesigning
ORCH_SIGN_IDENTITY="인증서 이름" zsh install.sh
```

</details>

<details>
<summary><b>자체 검사</b></summary>

<br>

검사는 임시 홈 폴더를 지정해서 실행합니다.

```sh
zsh build.sh -D CHECK -D STORY_CHECK -o /tmp/orch-check
CFFIXED_USER_HOME="$(mktemp -d)" /tmp/orch-check
```

`STORY_CHECK` 대신 쓸 수 있는 이름과 검사별로 필요한 프로그램은 [CLAUDE.md](CLAUDE.md)의 "빌드와 검사"에 있습니다.

</details>

<details>
<summary><b>소스 파일 안내</b></summary>

<br>

| 파일                 | 역할                                            |
| -------------------- | ----------------------------------------------- |
| `Orch.swift`         | 앱의 시작점, 기본 화면, 공통 컴포넌트           |
| `Flow.swift`         | 단계의 순서와 태스크의 상태                     |
| `Story.swift`        | 스토리를 태스크로 나누기, 태스크 사이의 API     |
| `Group.swift`        | 기능의 구성과 기능별 진행 상태                  |
| `Pipeline.swift`     | 단계 실행, 승인, 동시에 실행하는 수             |
| `Automation.swift`   | 구현과 테스트의 지시문, 테스트 실행과 결과 확인 |
| `Agents.swift`       | AI 계정과 단계별 모델 설정                      |
| `Panes.swift`        | tmux에서 에이전트 실행                          |
| `Command.swift`      | 에이전트가 실행하려는 명령의 판정과 승인        |
| `Worktree.swift`     | 프로젝트 설정, Git worktree와 브랜치            |
| `DesignSource.swift` | 디자인 화면 등록과 요구사항 연결                |
| `ReviewStage.swift`  | GitHub, GitLab, Gerrit의 리뷰 조회와 답글, 승인 |
| `Obsidian.swift`     | Obsidian 문서 찾기와 저장                       |

</details>
