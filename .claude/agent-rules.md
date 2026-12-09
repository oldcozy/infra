# 에이전트 규칙 (infra)

## 모두 지킬 것
- 작업 전에 `CLAUDE.md`, `docs/PLAN.md`, 자기 `docs/tasks/*.md`를 읽는다. 보고는 쉬운 한국어로 한다.
- **자기 작업 폴더에서만** 일한다. `D:\dev\infra`(메인 폴더), `D:\dev\import-auto`, `D:\dev\blog-auto`, `D:\dev\my-gpt`의 파일을 고치지 않는다. 앱 저장소에 넣을 것은 `ci-cd/templates/`에 만들고 메인에 알린다.
- 자기 브랜치에 커밋한다. push·merge는 하지 않는다(메인이 한다).
- 클라우드 작업자는 `docs/cloud-workers.md` "작업자 규칙"을 따른다: 전용 브랜치 push와 PR까지만, 합치기는 메인.
- 비밀값(러너 토큰, Tailscale 키, Grafana 비밀번호, OCI 키, Cloudflare 토큰)을 코드·커밋·로그·보고에 넣지 않는다. 설정은 `.env`(커밋 안 함)와 `.env.example`(빈 값)으로.
- 서버 노트북·OCI 서버에 직접 접속하지 않는다(이 PC에서 닿지 않음). 사용자가 붙여 넣을 명령과 확인 방법을 문서로 만든다. 명령은 노트북 cmd(PowerShell 불안정) 또는 WSL `sh` 기준으로 쓴다.
- 저장소가 공개라서 자체 러너는 `push`(main)·`workflow_dispatch`에만 쓴다. `pull_request`·`pull_request_target`에는 자체 러너를 쓰지 않는다.
- `wsl --shutdown`(써봄·루다 동시 중단)은 watchdog 한 곳에서만 판단한다.
- 크레딧이 드는 OCI 자원은 만들지 않는다. Always Free 표시가 있는 것만.
- 이미지 버전은 고정한다(`latest` 금지). OCI는 ARM(arm64)이므로 arm64 이미지가 있는지 확인한다.

## 커밋·브랜치 규칙 (2026-12-02부터)
- 제목: `종류(영역): 한 일` 한 줄, 72자 안쪽, 쉬운 한국어, 끝에 마침표 없음. 예) `fix(cicd): 연결기는 PID의 python만 끄기`
- 종류: `feat`(새 기능) `fix`(고침) `docs`(문서만) `test`(시험만) `refactor`(동작 그대로 정리) `ci`(워크플로 틀) `chore`(설정·그 밖)
- 영역: `cicd`(`ci-cd/**`) `monitor`(`monitor/**`) `laptop`(`laptop/**`) `docs`(`docs/**`) `repo`(규칙·설정 파일). 여러 영역이면 가장 큰 것 하나.
- 본문(필요할 때만): 한 줄 띄우고 **왜** 바꿨는지, 실제 노트북·OCI에서 확인했는지. 긴 설명은 제목이 아니라 본문에 쓴다.
- 한 커밋에는 한 가지 일만. 비밀값·`.env`는 넣지 않는다.
- 브랜치: 담당은 `oldcozy/cicd`, `oldcozy/monitor`. 메인이 `main`에 합친다(합치는 커밋 제목은 git 기본 그대로).
- 제목 형식은 `.githooks/commit-msg`가 확인한다. 저장소를 새로 받으면 한 번: `git config core.hooksPath .githooks`
- 지난 커밋(12-02 이전)은 고치지 않는다.

## 담당 나누기
| 담당 | 파일 |
|---|---|
| 메인 | `CLAUDE.md`, `AGENTS.md`, `docs/PLAN.md`, `docs/HANDOFF.md`, `docs/app-rules.md`, `docs/cloud-workers.md`, `.claude/**`, `.gitignore`, `.env.example` |
| cicd | `ci-cd/**`, `docs/tasks/cicd.md` |
| monitor | `monitor/**`, `laptop/**`, `docs/tasks/monitor.md` |

## 모델 등급
- 담당 기본: cicd = 핵심(Opus 5.5), monitor = 일반(Sonnet 5.5), reviewer = 핵심(읽기 전용). 일마다 등급은 배정서가 정한다(`docs/cloud-workers.md` "등급과 모델"). watchdog의 WSL 다시 켜기를 바꾸는 일은 monitor 담당이라도 핵심 등급.

## 확인
- 셸 스크립트: `sh -n`으로 문법 확인(가능하면 shellcheck). 워크플로 YAML: 문법 확인(파이썬 yaml 등). docker compose: `docker compose config`가 가능하면.
- 실제 노트북·OCI에서 돌린 확인이 아니면 "실제 확인 안 함"이라고 보고한다.

## 보고 형식
1. 바꾼 것(파일)
2. 실행한 확인과 결과(실패가 있으면 그대로)
3. 사용자가 할 일(명령, 순서)
4. 남은 것·막힌 것
