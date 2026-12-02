# CI/CD (cicd 담당, 2026-12-01)

## 목표
push(main)만 하면 테스트 → 서버 노트북 자동 배포. 원격 데스크톱 복붙을 없앤다. 루다(import-auto) 먼저, 잘 되면 써봄(blog-auto).

## 알아 둘 사실
- 저장소: `oldcozy/import-auto`, `oldcozy/blog-auto`, 지금 **공개**(행사 뒤 비공개로 돌림). GitHub 개인 계정이라 러너는 저장소마다 등록한다(같은 노트북 WSL에 러너 두 벌, 같은 방식으로).
- 노트북: Windows, 램 12GB. WSL Ubuntu(virtioproxy, Docker Engine). PowerShell이 잘 안 켜져서 cmd와 WSL `sh`만 쓴다.
- 루다 노트북 경로 `D:\prod\ruda`(WSL `/mnt/d/prod/ruda`), compose 이름 `import-auto`. 지금 배포 명령:
  `cd /d D:\prod\ruda & git pull --ff-only & wsl -d Ubuntu --cd /mnt/d/prod/ruda -- sh scripts/server/setup.sh https://ruda.oldcozy.com`
  (`scripts/server/setup.sh`: .env 채움, `docker compose build`, `up -d`, health 확인. 끝에 `PUBLISH_HOST: 0.0.0.0`이 나와야 함)
- 루다 연결기: Windows 작업 스케줄러 "import-auto 연결기" → `scripts\server\run_agent.cmd`(꺼지면 30초 뒤 다시 켜는 반복, `python scripts\agent.py serve`). 기록 `%LOCALAPPDATA%\import-auto\agent.log`. `scripts/*.py`가 바뀌면 연결기를 다시 켜야 새 코드가 돈다(2026-11-30 이걸 빼먹어 물건별 도착이 옛 코드로 보였음). 써봄 연결기 파이썬도 같은 노트북에 있으니 **python을 통째로 죽이지 말 것**.
- 루다 작업 줄: 백엔드 `jobs` 표(status queued/running). 배포 전 running이 끝나길 기다린다(예: `docker compose exec -T backend python -c ...`로 running 수 세기). 60분 넘게 running이면 서버가 needs_check로 정리한다.
- 써봄: 노트북 `D:\prod\app`, 배포 `scripts/server/deploy.ps1`(진행 중 작업 대기·pull·바뀐 곳만 빌드·연결기 재시작). 읽기만 해서 참고한다.
- 루다 테스트: 백엔드 `cd backend && python -X utf8 -m pytest -q -p no:cacheprovider`(Python 3.12, `requirements-dev.txt`), 프런트 `cd frontend && npm ci && npm run typecheck`(Node 22). 백엔드 약 1분.

## 할 일
1. `ci-cd/templates/import-auto/ci.yml`: push(main)·PR에서 GitHub 서버(ubuntu-latest)로 백엔드 테스트·프런트 타입 검사.
2. `ci-cd/templates/import-auto/deploy.yml`: CI 통과 뒤(같은 워크플로의 needs 또는 workflow_run, 단 main push일 때만) `runs-on: [self-hosted, ruda-laptop]`에서 공통 `deploy.sh` 실행. `concurrency`로 배포 하나씩. `pull_request` 계열에서는 절대 자체 러너 안 씀.
3. `ci-cd/deploy.sh`(공통, WSL sh): 인자/설정으로 앱(경로, compose, health URL, 연결기 작업 이름, 진행 중 작업 세는 명령)을 받는다. 순서: 작업 대기(최대 N분) → `git fetch && git merge --ff-only` → 바뀐 파일 목록 → 앱 setup/compose → health 확인(실패면 실패로 끝냄) → `scripts/` 바뀌었으면 연결기만 골라 다시 켜기(Windows interop `schtasks.exe`/`taskkill.exe`, 해당 연결기 프로세스만) → 요약 출력.
   - 줄바꿈 함정: 노트북 저장소에서 `.cmd`는 CRLF(`.gitattributes`). 배포가 작업 트리를 더럽히지 않게.
4. `ci-cd/RUNNER.md`: 노트북 WSL에 러너 설치·서비스 등록 순서(사용자가 GitHub 화면에서 토큰을 받아 직접 입력), 라벨 `ruda-laptop`/`sseobom-laptop`, 러너 사용자 권한(docker 그룹), WSL이 다시 켜져도 러너가 뜨게(systemd), 공개 저장소 주의(Settings → Actions → fork PR 승인 필요).
5. 써봄용은 루다가 잘 돈 뒤 `ci-cd/templates/blog-auto/`에 만든다(써봄 deploy.ps1 동작을 deploy.sh 설정으로 옮김).

## 진행 (2026-12-01 cicd)
- [x] 1 `ci-cd/templates/import-auto/ci.yml`
- [x] 2 `ci-cd/templates/import-auto/deploy.yml`: `workflow_run`(CI, main push 성공만) + `workflow_dispatch`(force·no_wait·dry_run). 공통 스크립트는 `oldcozy/infra`를 checkout해서 받는다(infra 비공개 뒤엔 `INFRA_READ_TOKEN`).
- [x] 3 `ci-cd/deploy.sh`: 환경 변수(또는 설정 파일) + `DRY_RUN`. 받을 커밋은 CI가 통과한 `head_sha`. 두 앱 배포는 노트북 잠금(flock)으로 하나씩. 연결기는 `schtasks /End` → 명령줄로 고른 python만 `taskkill` → `schtasks /Run` → 떴는지 확인.
- [x] 4 `ci-cd/RUNNER.md`
- [x] 5 써봄 틀(2026-12-02 사용자 승인, **실제 노트북 확인은 아직**): `ci-cd/templates/blog-auto/`(`ci.yml`·`deploy.yml`·`README.md`), `RUNNER.md` 10번(써봄 러너 등록, cmd 한 줄씩).
  - `deploy.sh`에 더한 설정(루다 틀은 그대로 돈다): `SETUP_PATHS_REGEX`(앱 코드가 바뀔 때만 빌드), `PRE_CMD`·`PRE_PATHS_REGEX`·`NO_PRE`(받기 전 DB 덤프), `BUSY_CMD`+`BUSY_APP` 같이 쓰기(앱 명령 먼저, 못 읽으면 busy-count.sh), `WIN_HEALTH_HOST_ENV`(`.env`의 연결기 주소 먼저), `WIN_HEALTH_RESTART` 여러 개, `AGENT_RESTART=task`(작업 끝내기 → 남은 PID 끄기 → 켜기 → 새 PID 확인).
  - 루다에도 적용되는 작은 변화: `FORCE`면 문서만 바뀐 커밋이어도 빌드, WSL 안 확인이 실패했으면 Windows 쪽 재시작을 안 함, `git fetch`가 30초 멈추면 실패로 끝남.
  - 남은 것: 써봄 쪽 PID 파일 수정(`scripts/trial_agent.py`, 써봄 메인), 사용자의 러너 등록·비밀값, 첫 배포(순서는 틀 README의 제안 중 사용자가 고름). 러너에서 `schtasks`가 되는지는 `RUNNER.md` 10-5로 먼저 본다.
- [x] watchdog 약속(12-01, main b3fa9d0 합친 뒤): 받기 직전~끝까지 `/mnt/c/ProgramData/infra-deploy/deploying`(app·started·pid), trap으로 실패·취소에도 지움, 1분마다 시각 새로 고침(watchdog 30분 규칙). 진행 중 작업 수는 `BUSY_APP` → `laptop/watchdog/busy-count.sh` 하나로.
- 시험: `sh ci-cd/tests/deploy_test.sh`(WSL, 가짜 앱·가짜 Windows 명령 32경우. 24~32가 써봄, 32는 써봄 틀의 env를 그대로 읽어 돌림). 템플릿 검사: `actionlint -config-file ci-cd/actionlint.yaml ci-cd/templates/*/*.yml`.
- 노트북 러너 ruda-laptop 등록·서비스·Windows 명령 확인 끝(2026-12-01). import-auto에 워크플로 넣음(52a3d4e). 첫 실제 배포 결과는 HANDOFF에.
- 실제 배포(12-02까지 Deploy #1~#7): #2~#4는 연결기 재시작 실패(서버 배포는 됨) → PID 파일 방식으로 고침 → #7에서 연결기 재시작까지 성공(경고 0개).

## 끝났다고 볼 증거
- 템플릿 YAML·deploy.sh 문법 확인 결과, deploy.sh를 가짜 앱 폴더로 시험(가능한 만큼, docker 없이 dry-run 옵션).
- RUNNER.md에 사용자가 붙여 넣을 명령이 순서대로 있음.
- 실제 노트북 확인은 안 됨을 보고에 적는다.
