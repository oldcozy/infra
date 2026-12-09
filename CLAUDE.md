# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

# infra (서버 노트북 운영)

루다(`oldcozy/import-auto`)·써봄(`oldcozy/blog-auto`)·My GPT(`oldcozy/my-gpt`)가 함께 도는 **집 서버 노트북**의 배포(CI/CD)와 감시(모니터링)를 맡는 저장소다. 앱 코드는 여기 두지 않는다. 사용자는 한 명(관리자)이고, 대화와 문서는 쉬운 한국어로 쓴다.

전체 그림과 정한 것은 `docs/PLAN.md`에 있다. 작업 전에 읽는다.

## 결정사항 (2026-12-01 사용자)
- 배포는 **GitHub Actions**로 한다. CI(테스트)는 GitHub 서버에서, CD(배포)는 서버 노트북 **WSL 안의 자체 러너**가 한다. 지금의 "원격 데스크톱으로 명령 복붙" 배포를 없앤다.
- CI/CD는 앱마다 따로 만들지 않는다. **배포 방식·러너·watchdog은 infra 한 곳**에서 관리하고, 앱 저장소에는 infra가 만든 틀로 워크플로 파일과 앱 전용 설정만 넣는다(각 앱 메인 세션이 넣는다).
- 감시는 **OCI 무료 등급(Always Free) ARM 서버**에 Grafana + Prometheus + Blackbox를 Docker로 직접 올린다. **크레딧이 드는 자원은 만들지 않는다.** ARM 자리가 안 나서 지금은 무료 E2.1.Micro(1GB, `161.33.153.205`, Tailscale `oci-monitor-micro`)에 `docker-compose.micro.yml`을 겹쳐 돌리고(2026-12-08), 노트북 타이머(`laptop/oci-retry/`)가 ARM을 계속 시도한다.
- 노트북 ↔ OCI는 **Tailscale**(노트북은 이미 가입: `desktop-fmb81i0`, 100.118.184.104). Prometheus가 노트북에서 가져온다(pull). 노트북 쪽은 인터넷에 문을 열지 않는다.
- 그라파나 화면은 `monitor.oldcozy.com`(감시 서버의 Cloudflare 터널 `monitor-oci` + Access "허용 2명", 세션 1개월)으로 본다(2026-12-08 사용자 결정, 루다·써봄·My GPT와 같은 방식). Tailscale은 감시 서버 ↔ 노트북 수집 길로만 쓴다. 알림 채널은 나중에 정한다.
- infra 저장소는 **비공개(private)** 다. 앱 저장소(`import-auto`)는 행사 신청 때문에 잠시 공개일 수 있다. 어느 쪽이든 자체 러너가 남의 코드를 돌리지 않게 한다: 배포 워크플로는 `push`(main)와 `workflow_dispatch`만, `pull_request`·`pull_request_target`에는 자체 러너를 쓰지 않는다. 비밀값은 워크플로 로그에 찍지 않는다.

## 앱과의 관계 (2026-12-09 사용자 결정: infra = 관제탑)
- infra 메인은 루다·써봄·My GPT 메인 **위에서** 공통 표준, 공용 시설(배포·러너·watchdog·감시·노트북 설정), 여러 앱에 걸친 위험 작업(WSL 재시작·큰 배포·노트북 정리)의 순서를 정한다. 앱 개발(무엇을·어떻게, 작업자, 자기 PR 합치기)은 각 앱 메인이 정한다.
- 앱 메인이 따를 규칙·보고 방법은 `docs/app-rules.md`. 개발 작업자를 클라우드에 맡기는 방식(등급별 모델·배정서·작업자 규칙)은 `docs/cloud-workers.md`. 표준을 바꾸면 그 파일을 고치고 세 앱 메인에 알린다.
- 앱 메인의 상태 보고는 `docs/HANDOFF.md`에 모으고, 감시에서 본 앱 이상은 그 앱 메인에 알린다(고치지는 않음).

## 지킬 것
- 비밀값(러너 등록 토큰, Tailscale 키, Grafana 관리자 비밀번호, OCI 키, Cloudflare 토큰)은 코드·커밋·채팅에 넣지 않는다. `.env`는 커밋하지 않는다(`.env.example`만).
- 로그인·결제·토큰 입력·OCI 가입·관리자 권한 승인은 사용자가 한다.
- 서버 노트북에서 지우거나 옮기는 것은 사용자가 승인한 정확한 경로만.
- `wsl --shutdown`은 써봄·루다를 함께 끊는다. 이 판단은 watchdog 한 곳에서만 하고, 진행 중 Aside 작업이 있으면 기다리는 규칙을 둔다.
- 앱 저장소(`D:\dev\import-auto`, `D:\dev\blog-auto`, `D:\dev\my-gpt`)는 여기서 고치지 않는다. 넣을 파일은 `ci-cd/templates/`에 만들고 각 앱 메인에 전달한다.
- push는 사용자에게 묻는다.
- 커밋 제목은 `종류(영역): 한 일`(예: `fix(cicd): ...`). 자세한 규칙은 `.claude/agent-rules.md`의 "커밋·브랜치 규칙".

## 시험·검사 (CI `.github/workflows/ci.yml`과 같은 것)
셸 시험은 POSIX `sh`라 WSL에서 돌린다(Windows Git Bash는 `repo_check.sh`만). 회사 PC에서 `wsl --cd`가 경로 오류를 내면 `wsl -d Ubuntu -- sh -c 'cd /mnt/d/dev/infra && ...'`로.
- `sh ci-cd/tests/deploy_test.sh` — deploy.sh(가짜 앱 저장소로). 끝 줄 `결과: 통과 N, 실패 0`
- `sh ci-cd/tests/infra_sync_test.sh` — infra-sync.sh(가짜 운영 폴더로)
- `sh ci-cd/tests/repo_check.sh` — 저장소 규칙 검사
- `sh laptop/watchdog/tests/busy_count_test.sh`, `sh laptop/watchdog/tests/app_up_test.sh`
- `python laptop/watchdog/tests/test_watchdog.py`(Windows), `python laptop/oci-retry/test_oci_retry.py`(`pip install oci==2.193.0`)
- 한 경우만 골라 돌리는 옵션은 없다. 시험 파일 안 번호 구역(예: deploy_test.sh "40번")을 보고 고친다.
- `git ls-files 'ci-cd/*.sh' | xargs shellcheck --severity=warning` → 0개여야 함(laptop·monitor 셸은 경고만)
- `actionlint -config-file ci-cd/actionlint.yaml .github/workflows/*.yml ci-cd/templates/*/*.yml`(1.7.12)
- 커밋 제목 검사 훅: 저장소를 새로 받으면 `git config core.hooksPath .githooks`

## 흐름 (여러 파일에 걸친 그림)
- **앱 배포**: 앱 저장소 `deploy.yml`(틀은 `ci-cd/templates/<앱>/`)이 노트북 WSL 자체 러너에서 infra를 `sparse-checkout: ci-cd`로 받아 `ci-cd/deploy.sh`를 `APP_NAME`(ruda·sseobom·mygpt)으로 돌린다. 운영 폴더는 `D:\prod\...`. 그래서 `ci-cd/`에 새 파일을 더하면 틀을 안 바꿔도 앱 배포에 같이 가고, `deploy.sh`를 바꾸면 세 앱 배포가 한꺼번에 바뀐다(합치기·push 전에 사용자에게 알림).
- **infra 자신**: main push → CI 통과 → `.github/workflows/deploy.yml`(workflow_run)이 노트북 러너에서 `ci-cd/infra-sync.sh`로 `D:\prod\infra`를 빨리 감기. 노트북의 watchdog·안쪽 확인은 그 폴더의 `laptop/` 파일을 Windows 예약 작업으로 돈다(`laptop/install-tasks.cmd`, 값은 `laptop/config.cmd`).
- **감시 데이터**: 노트북 스크립트들이 `C:\ProgramData\infra-metrics\*.prom`(textfile)을 쓴다 — `inside.prom`(inside-check), `watchdog.prom`·`host.prom`·`agents.prom`(watchdog), `deploy-<앱>.prom`(`ci-cd/deploy-metrics.sh`). 쓸 때는 임시 파일 → `mv`. 같은 지표는 앱별 파일·HELP 줄 없이(이유는 `ci-cd/RUNNER.md` 13번). windows_exporter(9182)가 읽고 OCI Prometheus가 Tailscale로 가져가며(`monitor/prometheus.yml`, job `laptop`), Blackbox가 바깥 주소(outside_302·outside_200)를 본다.
- **화면**: 대시보드 하나 `monitor/grafana/dashboards/laptop.json`(uid `laptop-overview`, 제목 "서버"). JSON을 직접 고친다(그라파나 화면에서 저장하지 않음). cloudflared 컨테이너가 `monitor.oldcozy.com`으로 내보낸다.
- **감시 서버 반영은 손으로**(자동 배포 없음): `scp -i ~/.ssh/oci-infra.key <파일> ubuntu@161.33.153.205:infra/monitor/...` → Prometheus 설정이면 서버에서 `curl -X POST http://127.0.0.1:9090/-/reload`, 대시보드는 1분 안에 저절로 다시 읽음. compose를 바꾸면 서버 `~/infra/monitor`에서 `docker compose up -d`(`.env`의 `COMPOSE_FILE`이 micro 파일을 겹침).
- 지금 상태·할 일은 `docs/HANDOFF.md`가 가장 새롭다. 작업 단위가 끝나면 HANDOFF를 고치고 커밋·push까지 한다(집 PC에서 이어 가게).

## 구조
- `ci-cd/`: 러너 설치 안내(`RUNNER.md`), 공통 배포 스크립트(`deploy.sh`·`deploy-metrics.sh`·`infra-sync.sh`), 앱 저장소용 워크플로 틀(`templates/`)
- `monitor/`: OCI 감시 서버 `docker-compose.yml`(Grafana·Prometheus·Blackbox·cloudflared)과 `docker-compose.micro.yml`, Prometheus·Blackbox 설정, Grafana 대시보드, 서버 만드는 순서 `SETUP.md`
- `laptop/`: 노트북 쪽 수집기(windows_exporter)·안쪽 확인(8100·8000)·watchdog·OCI ARM 재시도(`oci-retry/`)
- `docs/`: `PLAN.md`(그림·결정), `tasks/`(기능별 할 일), `HANDOFF.md`

## 에이전트 분담 (Orca)
- 메인(조정): `D:\dev\infra`의 infra 메인 세션(회사 PC·집 PC 어디서든 이 폴더 `main`에서 연 세션). 공통 문서·규칙, `main` 합치기. (12-01~02는 루다 메인 세션이 대신 했다.)
- `cicd`: `ci-cd/**`, `docs/tasks/cicd.md`
- `monitor`: `monitor/**`, `laptop/**`, `docs/tasks/monitor.md`
- 정의는 `.claude/agents/`(cicd·monitor·reviewer, 머리에 기본 모델), 규칙은 `.claude/agent-rules.md`. 코드 고치는 일은 클라우드 작업자에 맡기고(`docs/cloud-workers.md`), 로컬 Orca 작업자는 클라우드에 못 맡기는 일에 쓴다.
- `AGENTS.md`는 다른 도구(Codex 등)용 사본이다. `CLAUDE.md`를 고치면 `AGENTS.md`도 같이 맞춘다.
