# Orch

요구사항 하나를 분석, 설계, 구현, 테스트까지 V-모델 순서로 진행하는 macOS 앱입니다. 단계마다 AI 에이전트가 작업하고, 사용자가 결과를 확인하고 승인합니다.

## 하는 일

- 요구사항, API·아키텍처, 상세 설계, 구현, 단위 테스트, 통합 테스트, 시스템 테스트 순서로 스토리를 진행합니다. 단계마다 직접 승인할지 자동으로 승인할지 정할 수 있습니다.
- 저장소가 여러 개인 프로젝트에서는 스토리를 저장소별 태스크로 나눕니다.
- 스토리마다 Git worktree와 브랜치를 따로 만들어 작업하므로, 연결한 소스 폴더의 파일은 고치지 않습니다.
- Jira와 Polarion의 티켓, 일반 웹 문서에서 요구사항을 가져옵니다.
- GitHub, GitLab, Gerrit의 리뷰를 조회하고 답글과 승인을 보냅니다.
- Obsidian vault에서 관련 문서를 찾고, 완료한 스토리의 문서를 저장합니다.

## 필요한 환경

- macOS 15 이상, Swift 6 컴파일러(Command Line Tools의 Swift 6.0.3에서 확인), Git
- AI 도구 중 하나 이상: Claude Code(`claude`), Codex(`codex`), Gemini(`gemini`). Claude Code는 구독 계정이나 API 키로, 나머지는 API 키로 연결합니다.
- 선택: 티켓을 가져올 때 ego lite와 `ego-browser`, Obsidian을 연결할 때 MCP 서버를 제공하는 Obsidian 플러그인, 통합 테스트에 Postman CLI나 Newman, 시스템 테스트에 Playwright

## 빌드와 설치

```sh
zsh install.sh
open Orch.app
```

`install.sh`는 저장소 폴더에 `Orch.app`을 만들고 서명합니다. 기본값은 임시 서명이며, 자신의 인증서로 서명하려면 `ORCH_SIGN_IDENTITY`에 인증서를 지정합니다. 실행 파일만 만들려면 `zsh build.sh -o <출력 파일>`을 실행합니다.

처음 실행하면 목록이 비어 있습니다. 설정의 "계정 연결"에서 AI 계정을 추가하고 "단계별 설정"에서 단계마다 사용할 모델을 고른 뒤, 프로젝트를 만들고 소스 폴더를 연결합니다.

## 자체 검사

검사는 임시 홈 폴더를 지정해서 실행합니다.

```sh
zsh build.sh -D CHECK -D STORY_CHECK -o /tmp/orch-check
CFFIXED_USER_HOME="$(mktemp -d)" /tmp/orch-check
```

`STORY_CHECK` 대신 쓸 수 있는 이름과 검사별로 필요한 프로그램은 [CLAUDE.md](CLAUDE.md)의 "빌드와 검사"에 있습니다.

## 데이터가 저장되는 위치

- 스토리와 설정: `~/Library/Preferences/local.orch.vmodel.demo.plist`
- 작업 폴더와 디자인 자료: `~/Library/Application Support/Orch`의 `Worktrees`와 `Designs`
- API 키, 연동 토큰, 티켓 로그인 정보: macOS 키체인

## AI 서비스로 전송되는 것

단계를 실행하면 요구사항 원문, 승인한 설계, 프로젝트의 소스 코드, 연결한 Obsidian 문서 가운데 관련 있는 내용이 그 단계에 지정한 AI 서비스로 전송됩니다. 비밀 값이 있을 만한 파일과 줄은 이름과 형식으로 찾아 제외하지만, 모든 비밀 값을 찾는다고 보장하지는 않습니다.
