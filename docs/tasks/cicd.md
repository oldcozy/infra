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
- [x] 12-02 장애(써봄 Deploy #1, C 드라이브 가득 → WSL 내려감) 뒤 고친 것(**실제 노트북 확인은 아직**):
  - `DISK_MIN_FREE_GB`(기본 `/:10 /var/lib/docker:10 /mnt/c:10 /mnt/d:20`): 받기·PRE_CMD·빌드 전에 확인, 모자라면 아무것도 안 바꾸고 실패. 진행 중 작업을 기다렸으면 바꾸기 직전에 한 번 더. dry-run에서도 재서 찍고 모자라면 실패. 받을 것·빌드할 것이 없으면 경고만. 여유를 못 읽으면(df 실패) 경고하고 진행.
    - 근거: 회사 PC에서 잰 써봄 이미지 backend 1.54GB(worker는 같은 층)·frontend 0.92GB + 빌드 캐시 3.99GB ≈ 6.5GB. 새로 다 만들어도 넘치지 않게 Docker 데이터가 있는 `/`는 10GB. C는 0이 되면 WSL이 못 켜지므로 10GB(WSL 스왑·페이지 파일·임시 파일), WSL 디스크·운영 폴더·DB 덤프가 있는 D는 20GB. 노트북에서 잰 값이 아니므로 첫 배포 기록의 "빌드: … 여유"를 보고 다시 맞춘다.
  - 성공 기록 `refs/infra-deploy/last-ok`(운영 저장소 `.git` 안): 끝까지 성공(health·연결기 포함)한 커밋. 바뀐 파일을 "기록 → 새 커밋"으로 센다. 기록이 없으면 서버 HEAD부터(예전 동작), 첫 기록은 빌드를 실제로 한 성공 배포에서만 만든다. `FIRST_FULL=1`(써봄 틀)이면 기록이 없을 때 한 번 전부 한다.
  - 써봄 틀: `build backend` → `worker` → `frontend` → `up -d --no-build`. 워크플로 시간 제한 240 → 270분.
  - 루다에 적용되는 변화: 디스크 확인(기본값), 성공 기록(실패한 배포를 다음 실행에서 다시 함). 루다 틀 파일은 그대로.
- 의견(정해지면 할 일로 옮김, 2026-12-02 cicd):
  - 빌드 캐시·옛 이미지 정리: 배포 안에서 자동으로 지우지 않는 쪽을 권한다(배포 중 지우기는 실패하면 되돌릴 이미지가 없어지고 빌드가 느려진다). 대신 (1) 성공한 배포 끝에 `docker image prune -f`(이름 없는 옛 이미지만. 떠 있는 컨테이너·이름 있는 이미지는 안 지움)를 설정으로 켤 수 있게 하고, (2) 빌드 캐시는 `docker builder prune -f --filter until=168h`(일주일 넘은 것)를 주 1회 또는 디스크 기준의 2배 아래로 내려갈 때만. 두 앱이 같은 Docker를 쓰므로 정리는 노트북 잠금(flock) 안에서 해야 한다. 먼저 노트북에서 `docker system df`로 실제 크기를 본 뒤 정한다.
  - `deploying` 표시가 남는 문제: cicd에서 줄일 수 있는 것은 (1) 표시 파일에 이미 적는 `pid`·`started` 말고 러너가 살아 있는지 알 수 있는 값이 없으므로, watchdog이 "WSL이 꺼져 있으면 표시가 있어도 살린다"로 바꾸는 것이 가장 효과가 크다(monitor 담당. WSL이 꺼졌으면 배포도 죽은 것이라 겹칠 일이 없다). (2) cicd 쪽: 다음 배포가 시작할 때 남은 표시를 덮어쓰고 끝에 지우므로 표시는 저절로 사라진다. 시각 새로 고침 간격(1분)을 그대로 두고 watchdog의 30분을 5~10분으로 줄여도 안전하다(살아 있는 배포는 1분마다 새로 고친다). (3) 이번 수정으로 디스크 때문에 WSL이 죽을 가능성 자체를 줄였다.
  - 메모리 여유: 지금은 넣지 않았다. 노트북 WSL은 메모리 4GB·스왑 2GB(써봄 인계 기록)이고 컨테이너 제한 합이 약 3GB라 `next build`(1~2GB)가 빠듯하다. 다만 리눅스의 "남은 메모리"는 캐시 때문에 기준을 잡기 어렵고, 모자라면 디스크와 달리 그 빌드만 죽는다(컨테이너는 그대로, 다음 실행에서 다시 빌드). 한 서비스씩 빌드로 한 번에 몰리는 양을 줄였으니, 첫 배포 뒤 빌드가 메모리로 죽는 일이 실제로 생기면 `MemAvailable`+스왑 기준을 더하는 것을 권한다.
- 시험: `sh ci-cd/tests/deploy_test.sh`(WSL, 가짜 앱·가짜 Windows 명령 37경우. 24~32가 써봄, 32는 써봄 틀의 env를 그대로 읽어 돌림, 33~37이 디스크 확인·성공 기록). 템플릿 검사: `actionlint -config-file ci-cd/actionlint.yaml ci-cd/templates/*/*.yml`.
- 노트북 러너 ruda-laptop 등록·서비스·Windows 명령 확인 끝(2026-12-01). import-auto에 워크플로 넣음(52a3d4e). 첫 실제 배포 결과는 HANDOFF에.
- 실제 배포(12-02까지 Deploy #1~#7): #2~#4는 연결기 재시작 실패(서버 배포는 됨) → PID 파일 방식으로 고침 → #7에서 연결기 재시작까지 성공(경고 0개).

## infra 저장소 자신의 CI/CD (2026-12-03 cicd, **실제 GitHub Actions·노트북 확인은 아직**)
사용자와 정한 방향: 테스트는 자동, 노트북 반영(`D:\prod\infra`)도 자동. 단 **파일을 받아 오는 것까지만**(설치·작업 스케줄러·systemd는 알리기만).
- [x] `.github/workflows/ci.yml`: push(main)·PR·수동, GitHub 서버 러너만.
  - `tests`(ubuntu): `ci-cd/tests/repo_check.sh`(모든 `.sh`의 `sh -n`, JSON, 줄바꿈) → `deploy_test.sh` → `infra_sync_test.sh` → `laptop/watchdog/tests/busy_count_test.sh`(있으면).
  - `oci-retry`(ubuntu, 파이썬 3.12, `oci==2.193.0`): `laptop/oci-retry/test_oci_retry.py`.
  - `lint`(ubuntu): shellcheck(`ci-cd/**`는 경고 이상이면 실패, `laptop/**`는 경고로만), actionlint 1.7.12(해시 고정, 이 저장소 워크플로 + 앱 틀).
  - `watchdog`(windows, `test_watchdog.py`가 있을 때만): 처음에는 실패해도 막지 않고 경고만(`continue-on-error`). 몇 번 통과하면 뺀다.
- [x] `.github/workflows/deploy.yml`: `workflow_run`(CI, main push 성공) + `workflow_dispatch`(`dry_run`, `rollback_to`), `[self-hosted, infra-laptop]`.
  - 자동은 저장소 변수 `INFRA_CD_ENABLED=1`일 때만(러너 등록 전에는 건너뜀). 러너가 꺼져 있으면 `guard` 작업(GitHub 서버)이 10분 뒤 실행을 취소.
- [x] `ci-cd/infra-sync.sh`(받기): 러너가 `actions/checkout`(main 끝, 전체 기록)으로 받은 **로컬 폴더에서** 운영 폴더가 fetch → `merge --ff-only`. 비밀값 없음.
  - 더러운 작업 트리·main 아님·노트북에만 있는 커밋·main에 없는 커밋·디스크 모자람(`/mnt/c:2 /mnt/d:2`) → 아무것도 안 바꾸고 실패. 추적 안 하는 파일(`laptop/config.local.cmd`)은 그대로 둔다.
  - 옛 커밋이 늦게 오면 아무것도 안 함. `rollback_to`를 적었을 때만 `git reset --keep`으로 되돌림. 직전 커밋은 `refs/infra-deploy/prev`.
  - 실행 중 스크립트: `laptop/**/*.cmd`가 바뀔 때만 멈춤 표시(`/mnt/c/ProgramData/infra-deploy/watchdog.pause`)를 세우고, `inside.prom`·`watchdog.prom`이 방금(20초 안) 쓰인 순간(회차가 막 끝남)을 최대 150초 기다리고, 뒤따르는 `host-check.cmd`가 끝나게 10초 더 쉰 뒤 받고, 표시를 지운다. 이미 있던 표시는 안 건드림.
  - 앱 배포 잠금(`/tmp/oldcozy-laptop-deploy.lock`)은 안 쓴다(앱 배포는 자기 러너 폴더의 infra 사본을 써서 겹쳐도 탈이 없고, 같이 쓰면 써봄 빌드 뒤에 줄을 선다). 자기 잠금만.
  - 요약: 커밋 → 커밋, 바뀐 파일, 다시 돌려야 하는 파일(`install-tasks.cmd`·`install-exporter.cmd`·`oci-retry/install.sh`)과 명령, 되돌리는 법.
- [x] `ci-cd/RUNNER.md` 11번(infra 러너 등록·첫 적용 순서·되돌리기), 10-2 묶음 파일 이름(`runner.tar.gz`) 고침.
- [x] 처음 돌린 shellcheck 0.9.0·actionlint 1.7.12(이 PC WSL의 ubuntu:24.04 컨테이너): `ci-cd/**` 경고 이상을 고침(시험 파일의 `cd` 실패 처리, 안 쓰는 변수, 주석이 지시문으로 읽힌 것). actionlint 지적 없음.
  - `deploy.sh`: `cd /mnt/c 2>/dev/null;` 여섯 곳을 `|| true`로(컨테이너처럼 `/mnt/c`가 없으면 `set -e`로 연결기 재시작 단계에서 죽었다. 노트북에는 `/mnt/c`가 있어 동작은 같다).
- 시험: `sh ci-cd/tests/infra_sync_test.sh`(21경우), `sh ci-cd/tests/repo_check.sh`(Windows 작업 폴더면 Git Bash에서). `deploy_test.sh`는 101(32번 써봄 틀·39번 My GPT 틀 시험은 PyYAML이 없으면 건너뛴다 → CI는 PyYAML을 깔고, 건너뛰면 실패로 친다).
- 이 PC에서 해 본 것: Windows git으로 받은 폴더(C 드라이브, `autocrlf=true`·`filemode=false`)를 WSL에서 `infra-sync.sh`로 받음 → 받기 전후 WSL git·Windows git 모두 깨끗, `.cmd`는 CRLF. `SYNC_GIT=git.exe`도 됨.
- 남은 것: main에 합친 뒤 첫 CI 결과, 러너 등록(RUNNER 11번), dry_run → 실제, `INFRA_CD_ENABLED` 켜기. Windows 러너에서 watchdog 시험이 도는지.

## My GPT 자동 배포 틀 (2026-12-03 cicd, **실제 GitHub Actions·노트북 확인은 아직**)
새 앱 My GPT(`oldcozy/my-gpt`, 비공개, 컨테이너 `my-gpt` 하나, `127.0.0.1:8200`, `/health`)를 루다·써봄과 같은 공통 스크립트로 배포한다.
- [x] `ci-cd/templates/my-gpt/ci.yml`: `python -m pytest -q`(44개, 가짜 두뇌) + 이미지 빌드 후 켜서 `/health` 확인. GitHub 서버 러너만.
- [x] `ci-cd/templates/my-gpt/deploy.yml`: `runs-on: [self-hosted, mygpt-laptop]`, `workflow_run`+`workflow_dispatch`(force·dry_run)만. 운영 폴더 `/mnt/d/prod/my-gpt`.
  연결기·진행 중 작업 기다리기·준비 명령 없음, 디스크 기준은 `deploy.sh` 기본값, `FIRST_FULL: 1`(첫 빌드도 배포가 함 → 노트북 잠금으로 다른 앱 배포와 안 겹침).
  빌드 `docker compose build my-gpt` → `up -d --no-build`. 빌드 전에 `.env`의 `COMPOSE_FILE`(메모리 한도 512m)이 있는지 본다.
- [x] `ci-cd/deploy.sh`에 `DEPLOY_SRC_DIR`(+`DEPLOY_SRC_REF`): 비공개 앱 저장소는 노트북 WSL git이 github.com에서 못 받는다(로그인 없음) →
  러너가 자기 저장소를 기본 토큰으로 받아 둔 폴더에서 가져온다(infra 자동 받기와 같은 방식, 노트북에 토큰 없음). 안 주면 지금까지와 같다(루다·써봄 그대로).
- [x] `ci-cd/templates/my-gpt/README.md`(my-gpt 세션·사용자가 할 것, my-gpt에서 확인·고칠 것, 백업 의견), `ci-cd/RUNNER.md` 12번(운영 폴더 받기·`.env`·디스크 확인·러너 등록·첫 배포).
- [x] 시험: `deploy_test.sh` 38번(`DEPLOY_SRC_DIR`), 39번(My GPT 틀의 env를 그대로 읽음) → 전체 101.
- [ ] 실제: GitHub 설정·`INFRA_READ_TOKEN`·운영 폴더·러너 등록(사용자, RUNNER 12번) → my-gpt 세션이 워크플로 push → 첫 배포.
- 바깥 공개(Cloudflare 터널·Access)는 하지 않는다(사용자가 나중에). 백업은 틀에 넣지 않았다(의견은 틀 README).

## 손질 (2026-12-06 cicd, **실제 GitHub Actions 확인은 아직**)
- [x] Node 20 경고: `checkout@v4`·`setup-python@v5`·`setup-node@v4` → 모두 `@v7`(node24, 자체 러너는 v2.327.1 이상 필요)로, infra 워크플로·세 앱 틀 모두. CI `tests`에 `app_up_test.sh` 시험(있으면 돌림, 17개).

## 배포 결과를 그라파나에 (2026-12-08 cicd, 사용자 결정 "A안", **실제 노트북·그라파나 확인은 아직**)
앱별 "마지막 배포 시각·성공/실패·걸린 시간·커밋"을 노트북 textfile(windows_exporter) → OCI Prometheus → 그라파나로 본다.
- [x] `ci-cd/deploy-metrics.sh`(공통): 끝날 때 `C:\ProgramData\infra-metrics\deploy-<앱>.prom`(ruda·sseobom·mygpt·infra)에
  `infra_deploy_last_timestamp_seconds`·`_last_success`·`_last_changed`·`_last_duration_seconds`·`_last_success_timestamp_seconds`·
  `infra_deploy_info{commit}`·`infra_deploy_total{result=success|skipped|failure}`. 지표 표와 이유는 `ci-cd/RUNNER.md` 13번.
- [x] `deploy.sh`·`infra-sync.sh`: 끝(trap)에서 기록(성공·건너뜀·실패·취소). 기록 실패는 경고만. DRY_RUN·설정 오류(exit 2)는 안 남김.
- [x] 앱별 파일로 정한 근거: windows_exporter 0.32.1 textfile은 같은 이름은 여러 파일에서 모으고, 같은 시계열(이름+라벨 값)만 겹치면 버림.
  HELP는 파일마다 다르면 지표가 버려지므로 쓰지 않는다.
- [x] 시험: `deploy_test.sh` 40번(9개) → 전체 110, `infra_sync_test.sh` 21번(6개) → 전체 60. 앱 워크플로 틀은 안 바꿈(이미 `ci-cd` 폴더째 받음).
- [ ] 메인: 대시보드에 "마지막 배포" 칸·세로선, "기록이 몇 분 전 것인지" 칸에서 `deploy-*.prom` 빼기.
- [ ] 실제: infra `main` 반영 뒤 첫 배포에서 노트북 `type C:\ProgramData\infra-metrics\deploy-ruda.prom`, 그라파나에서 보이는지.

## 끝났다고 볼 증거
- 템플릿 YAML·deploy.sh 문법 확인 결과, deploy.sh를 가짜 앱 폴더로 시험(가능한 만큼, docker 없이 dry-run 옵션).
- RUNNER.md에 사용자가 붙여 넣을 명령이 순서대로 있음.
- 실제 노트북 확인은 안 됨을 보고에 적는다.

## 실행 목록 이름 run-name (2026-12-10 배정 infra-20261210-runname, **실제 GitHub 화면 확인은 아직**)
- [x] infra ci·deploy와 세 앱 틀(ci·deploy) 8개에 `run-name` 한 줄과 주석만 더함(트리거·if·권한·러너·name 그대로). 이름 규칙은 `ci-cd/RUNNER.md` 14번.
- [x] (12-10 runname-push) 실제로 PR #3 합친 뒤 실행 #44에 커밋 메시지 전체(본문·Co-Authored-By)가 한 줄로 붙음 → push는 `run-name` 값을 `' '`(공백 한 칸)으로 바꿔 GitHub 기본 이름(커밋 제목)을 쓴다. 근거: GitHub workflow-syntax run-name(생략·공백이면 push는 커밋 메시지, PR은 PR 제목). 빈 문자열은 `||`에서 거짓이라 공백. 배포 이름은 `배포 · <커밋 제목>` 꼴. 합친 뒤 메인이 Actions 목록에서 확인.
- [x] head_sha 앞 7자: 자르는 표현식 함수가 없어 생략.
- [ ] 메인: PR CI 목록에서 "CI · PR #…" 확인, 합친 뒤 push CI 이름·배포 이름 확인. 앱 메인은 틀을 다시 가져가 넣기.

## CI 시간 아끼기 (2026-12-10 배정 infra-20261210-ci-minutes, **실제 GitHub 확인은 PR CI·합친 뒤 첫 push**)
- [x] `ci.yml`: Windows watchdog 시험은 `laptop/**`·`monitor/grafana/dashboards/**`·`.gitattributes`·`ci.yml`이 바뀔 때만(모르면 돌림), 같은 PR 새 push 때 이전 PR CI 취소. 설명은 `ci-cd/RUNNER.md` 15번.
- [ ] 메인: 합친 뒤 docs만 바꾼 push에서 watchdog 작업이 skipped·CI 성공·Deploy가 도는지 확인.
