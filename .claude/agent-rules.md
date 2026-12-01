# 에이전트 규칙 (infra)

## 모두 지킬 것
- 작업 전에 `CLAUDE.md`, `docs/PLAN.md`, 자기 `docs/tasks/*.md`를 읽는다. 보고는 쉬운 한국어로 한다.
- **자기 작업 폴더에서만** 일한다. `D:\dev\infra`(메인 폴더), `D:\dev\import-auto`, `D:\dev\blog-auto`의 파일을 고치지 않는다. 앱 저장소에 넣을 것은 `ci-cd/templates/`에 만들고 메인에 알린다.
- 자기 브랜치에 커밋한다. push·merge는 하지 않는다(메인이 한다).
- 비밀값(러너 토큰, Tailscale 키, Grafana 비밀번호, OCI 키, Cloudflare 토큰)을 코드·커밋·로그·보고에 넣지 않는다. 설정은 `.env`(커밋 안 함)와 `.env.example`(빈 값)으로.
- 서버 노트북·OCI 서버에 직접 접속하지 않는다(이 PC에서 닿지 않음). 사용자가 붙여 넣을 명령과 확인 방법을 문서로 만든다. 명령은 노트북 cmd(PowerShell 불안정) 또는 WSL `sh` 기준으로 쓴다.
- 저장소가 공개라서 자체 러너는 `push`(main)·`workflow_dispatch`에만 쓴다. `pull_request`·`pull_request_target`에는 자체 러너를 쓰지 않는다.
- `wsl --shutdown`(써봄·루다 동시 중단)은 watchdog 한 곳에서만 판단한다.
- 크레딧이 드는 OCI 자원은 만들지 않는다. Always Free 표시가 있는 것만.
- 이미지 버전은 고정한다(`latest` 금지). OCI는 ARM(arm64)이므로 arm64 이미지가 있는지 확인한다.

## 담당 나누기
| 담당 | 파일 |
|---|---|
| 메인 | `CLAUDE.md`, `AGENTS.md`, `docs/PLAN.md`, `docs/HANDOFF.md`, `.claude/**`, `.gitignore`, `.env.example` |
| cicd | `ci-cd/**`, `docs/tasks/cicd.md` |
| monitor | `monitor/**`, `laptop/**`, `docs/tasks/monitor.md` |

## 확인
- 셸 스크립트: `sh -n`으로 문법 확인(가능하면 shellcheck). 워크플로 YAML: 문법 확인(파이썬 yaml 등). docker compose: `docker compose config`가 가능하면.
- 실제 노트북·OCI에서 돌린 확인이 아니면 "실제 확인 안 함"이라고 보고한다.

## 보고 형식
1. 바꾼 것(파일)
2. 실행한 확인과 결과(실패가 있으면 그대로)
3. 사용자가 할 일(명령, 순서)
4. 남은 것·막힌 것
