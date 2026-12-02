# 써봄(blog-auto)에 넣을 워크플로 (infra가 만든 틀, 2026-12-02)

써봄 메인 세션이 이 두 파일을 **그대로** blog-auto 저장소에 넣는다. 고칠 일이 생기면 infra에서 고쳐 다시 전달한다.
실제 노트북에서는 아직 한 번도 돌리지 않았다(**실제 확인 안 함**). 이 PC에서는 가짜 저장소·가짜 Windows 명령으로만 시험했다.

| 이 폴더 | blog-auto에 넣을 곳 | 하는 일 |
|---|---|---|
| `ci.yml` | `.github/workflows/ci.yml` | push(main)·PR: GitHub 서버에서 백엔드 pytest 전체, 프런트 `npx tsc --noEmit` |
| `deploy.yml` | `.github/workflows/deploy.yml` | CI가 main push에서 성공하면 노트북 러너(`sseobom-laptop`)에서 `oldcozy/infra`의 `ci-cd/deploy.sh` 실행 |

지금까지 노트북에서 손으로 돌리던 `scripts/server/deploy.ps1`이 하던 일을 공통 스크립트가 한다(맨 아래 대조표).
`deploy.ps1`은 지우지 않는다(비상용 손 배포).

## 틀에 적은 써봄 쪽 사실 (바뀌면 infra에 알려 주세요)

- 테스트: `cd backend && python -m pytest -q -p no:cacheprovider`(Python 3.12, `requirements-dev.txt`, 글꼴 `fonts-nanum`), `cd frontend && npm ci && npx tsc --noEmit`(Node 24).
  - slow(카드 조합 11개)도 빼지 않고 전부 돌린다. 배포 문턱이라 빠진 것이 없어야 하고, 깨끗한 리눅스 컨테이너(python:3.12-slim)에서 전체 1170개가 **5분 33초**였다(2026-12-02, 회사 PC WSL Docker에서 잼. 회사 PC Windows의 11분보다 빠르다). 시간 제한 30분.
- 운영 폴더 `/mnt/d/prod/app`(= `D:\prod\app`), 서버 `.env`의 `COMPOSE_FILE`이 `docker-compose.server.yml`을 합친다.
- 다시 빌드하는 경로: `backend/`, `frontend/`, `docker-compose*.yml`, `.dockerignore` (deploy.ps1과 같은 규칙). 명령 `docker compose up -d --build`.
- DB 덤프를 남기는 경로: `backend/alembic/versions/`. 덤프는 `D:\prod\backups\before-<커밋>-<시각>.dump`(새 파일만 만들고 지우지 않는다).
- 진행 중 작업 수: `docker compose exec -T backend python -m app.ops busy`(안 되면 worker). 숫자 줄이 없으면 infra `laptop/watchdog/busy-count.sh`의 써봄 칸으로 다시 센다.
- 응답 확인: WSL 안 `8000/health`·`3000/`, Windows 쪽은 `.env`의 `TRIAL_AGENT_API_BASE` 주소 먼저 → `127.0.0.1`(하나만 응답해도 정상).
- 연결기: 작업 스케줄러 `blog-auto 체험단 연결기`, 연결기 코드로 보는 파일 `scripts/*.py`·`scripts/*.ps1`(`scripts/server/`는 아님), PID 파일 `C:\ProgramData\infra-deploy\sseobom-agent.pid`.

## 연결기 재시작 방법: 작업 끝내기 → 켜기, 확인은 PID 파일

고른 것: **(나) `schtasks /End` → `schtasks /Run`을 기본으로 하고, 확인과 만약의 뒷정리에만 PID 파일(가)을 쓴다.** (`deploy.yml`의 `AGENT_RESTART: task`)

1. `schtasks /End`: 작업을 끝내면 실행기(PowerShell)가 꺼지고, 실행기가 Job Object(KILL_ON_JOB_CLOSE)로 묶어 둔 연결기 python도 Windows가 같이 끈다. 프로세스 목록을 읽을 필요가 없다.
2. PID 파일에 적힌 연결기가 10초 뒤에도 살아 있으면(묶기 실패로 남은 경우) **그 PID 하나만** `taskkill`로 끈다. deploy.ps1이 WMI로 하던 "남은 연결기 끄기"를 대신한다.
3. `schtasks /Run`: 새 실행기가 뜬다(실행기 파일 `run_trial_agent.ps1`이 바뀐 것도 반영된다).
4. PID 파일에 **새 번호**가 적히고 그 프로세스가 살아 있으면 "다시 켬". 120초 안에 안 보이면 배포를 실패로 끝내 알린다(서버 반영은 이미 됨).

이유
- 노트북 러너(WSL 서비스)에서는 PowerShell·wmic으로 프로세스 목록을 못 읽는다(루다 Deploy #2~#4에서 확인). `tasklist`·`taskkill`은 된다(루다 Deploy #7).
- 루다와 다른 점: 루다 작업 "import-auto 연결기"는 `start`로 cmd 반복 창만 띄우고 바로 끝난다(상태가 늘 '준비'). 그래서 작업 끝내기는 소용없고 켜기는 창을 하나 더 만든다 → 루다는 PID의 python만 끄고 반복 창이 다시 켜길 기다린다. 써봄 작업은 실행기를 계속 붙들고 있어(상태 '실행 중', 겹쳐 켜기는 무시) 끝내기·켜기가 제대로 된다.
- 확인을 `schtasks /Query`의 상태로 하지 않는 이유: 상태 글자가 Windows 언어(한글)·코드페이지에 따라 달라 읽기 불안하고, '실행 중'은 실행기가 떴다는 것만 알려 준다. 연결기가 줄 잠금 때문에 바로 끝나도(코드 1) 실행기는 계속 '실행 중'이다. PID 파일은 **연결기 python이 줄 잠금까지 잡고 떴다**는 증거다.
- 다른 python은 건드리지 않는다. 끄는 것은 PID 파일의 번호 하나뿐이고, 그것도 작업을 끝낸 뒤에도 남았을 때만이다. 루다 연결기 python은 다른 PID 파일(`ruda-agent.pid`)을 쓴다.
- `schtasks`가 러너에서 안 될 때(**러너에서 schtasks는 아직 실제로 확인 안 함**): PID의 python만 끄면 살아 있는 실행기가 10초쯤 뒤 다시 켠다. 그때는 성공으로 보되 경고를 남긴다(실행기 파일은 새로 안 읽힘).

### 써봄 메인 세션에 요청: 연결기가 PID 파일을 쓰게 (infra는 써봄 저장소를 고치지 않는다)

- **무엇을**: 연결기가 시작해 줄 잠금을 잡은 직후, 자기 PID를 `%ProgramData%\infra-deploy\sseobom-agent.pid`에 쓴다.
- **어느 파일에**: `scripts/trial_agent.py`의 `serve()`, `lock_lane`을 모두 잡은 바로 뒤(`"PC 실행기 연결 시작"`을 알리는 줄 근처). `run_trial_agent.ps1`은 고치지 않아도 된다.
- **약속(배포가 기대하는 것)**
  - 내용은 `os.getpid()` 숫자만(ASCII). 시작할 때마다 덮어쓴다. 임시 파일에 쓰고 `os.replace`로 바꾸면 반쯤 쓴 파일을 읽을 일이 없다.
  - `%ProgramData%\infra-deploy` 폴더가 **이미 있을 때만** 쓴다(서버 노트북에는 있다. 개발 PC에는 없으니 아무것도 안 한다). 폴더를 새로 만들지 않는다.
  - 쓰기에 실패해도 연결기는 계속 돈다(`OSError`는 넘어간다).
  - 꺼질 때 지우지 않아도 된다(배포는 "옛 번호와 다른 번호가 적혔고 살아 있는가"만 본다).
  - 그 PID의 프로세스 이름이 `python.exe`/`py.exe`여야 한다(`os.getpid()`면 맞다). 그 프로세스가 꺼지면 실행기가 다시 켜는 지금 동작은 그대로 둔다.
- **왜**: 러너에서 PowerShell·wmic이 안 돼서 "새 연결기가 정말 떴는지"를 볼 다른 방법이 없다. 이 파일이 없으면 배포가 연결기를 껐다 켜도 확인을 못 해 **"연결기 재시작 실패"로 끝난다**(연결기 코드가 바뀐 배포마다).
- 같이 해 주면 좋은 것: `docs/SERVER_SETUP.md` 10절(반영 방법)을 "push하면 자동 배포, `deploy.ps1`은 비상용"으로, 손 배포 때는 아래 "비상: 손 배포"의 표시 파일을 만들라고 적기.

## 할 일 순서

### 사용자 (노트북·GitHub 화면)
1. GitHub `oldcozy/blog-auto` → Settings → Actions → General: 포크 PR은 **Require approval for all external contributors**, Workflow permissions는 **Read repository contents and packages permissions** (infra `ci-cd/RUNNER.md` 0번, 주소만 blog-auto로).
2. 저장소 비밀값 `INFRA_READ_TOKEN`: blog-auto → Settings → Secrets and variables → Actions → New repository secret. 값은 `oldcozy/infra`만 읽는 토큰(Contents: Read-only). 루다에 넣은 토큰 값을 갖고 있지 않으면 새로 만든다(`RUNNER.md` 9번). 채팅·문서에 넣지 않는다.
3. 노트북에 써봄 러너 등록: `RUNNER.md` 10번(cmd에 한 줄씩).

### 써봄 메인 세션
1. 위 "PID 파일" 수정(`scripts/trial_agent.py`)과 테스트. 커밋 예: `feat(trials): 연결기가 시작할 때 PID 파일 쓰기`.
2. `ci.yml`, `deploy.yml`을 `.github/workflows/`에 그대로 넣기. 커밋 예: `ci(cicd): 자동 시험·배포 워크플로 넣기`. (배포 스크립트 쪽을 고치면 `fix(server): ...`)
3. 문서(`docs/SERVER_SETUP.md` 10절) 갱신.
4. push는 아래 "첫 배포 순서"를 사용자가 정한 대로.

### infra 메인
- 이 브랜치(`oldcozy/cicd`)를 `main`에 합친다. 써봄 `deploy.yml`은 `oldcozy/infra`의 `main`에서 `deploy.sh`를 받는다(합치기 전에 시험하려면 blog-auto 저장소 변수 `INFRA_REF`에 브랜치 이름).

## 첫 배포 순서 (제안. 최종은 사용자가 정한다)

지금 상태(2026-12-02): 써봄 `main`은 31커밋이 올라가 있고(워크플로 없음), 서버 노트북은 그 전 버전이다. 서버의 백엔드에는 아직 `python -m app.ops busy`가 없고, 떠 있는 연결기는 PID 파일을 쓰지 않는다. 31커밋에는 DB 변경(Alembic)과 연결기 코드 변경이 들어 있다.

워크플로를 넣는 커밋을 그냥 push하면: CI가 돌고 → 성공하면 Deploy가 **31커밋+워크플로를 한 번에** 서버에 반영한다(러너가 아직 없으면 등록될 때까지 줄 서 있다가 등록되는 순간 돈다).

| 안 | 순서 | 좋은 점 | 나쁜 점 |
|---|---|---|---|
| **A (추천)** | 워크플로·PID 커밋을 **메시지에 `[skip ci]`** 를 넣어 push(자동으로 아무것도 안 돎) → Actions에서 **CI**를 손으로 Run → **Deploy**를 `dry_run`으로 Run → 한가한 때 Deploy를 `dry_run` 없이 Run | 첫 실행을 사람이 고른 때에, 미리 본 뒤에 한다. 러너·토큰·git·진행 중 작업 세기를 dry_run으로 먼저 확인. DB 덤프·연결기 재시작까지 새 방식으로 한 번에 검증 | 손으로 세 번 누른다. 손으로 돌린 Deploy는 CI 결과를 기다리지 않으므로 CI 초록을 직접 보고 누른다 |
| B | 워크플로 커밋을 그냥 push → CI 성공 뒤 자동 배포 | 손이 안 간다 | 처음 도는 배포가 곧 31커밋 반영이다. 시각을 못 고르고 dry_run을 먼저 못 본다 |
| C | 먼저 노트북에서 옛 `deploy.ps1`로 31커밋을 손 반영 → 그 뒤 워크플로 push | 큰 반영을 익숙한 방법으로 | 원격 데스크톱·PowerShell(불안정)이 필요하다. 서버의 옛 deploy.ps1은 DB 덤프를 안 남긴다. 새 방식 검증은 따로 해야 한다 |

A안 자세히
1. (사용자) 위 "사용자" 1~3번을 먼저 끝낸다. (infra 메인) 이 브랜치를 `main`에 합친다.
2. (써봄 메인) PID 커밋 + 워크플로 커밋을 만들고, **push하는 마지막 커밋의 메시지에 `[skip ci]`** 를 넣어 push(제목이 길어지면 본문에 한 줄로 넣어도 된다). 예: 제목 `ci(cicd): 자동 시험·배포 워크플로 넣기`, 본문 `[skip ci] 첫 배포는 손으로 돌린다`. GitHub은 push의 마지막 커밋 메시지에 `[skip ci]`가 있으면 push로 도는 워크플로를 건너뛴다 → CI가 안 돌고 Deploy도 안 돈다. (push 뒤 Actions에 새 실행이 없는지 본다. 혹시 CI가 돌았다면 Deploy가 따라 돌기 전에 그 CI를 취소한다.)
3. (사용자) blog-auto → Actions → **CI** → Run workflow(main). 둘 다 초록인지 본다(백엔드 약 6~10분).
4. (사용자) Actions → **Deploy** → Run workflow → `dry_run` 체크. 기록에 "받을 커밋"(31개+), "진행 중 작업", "(dry-run) 받기 전 준비"(DB 덤프), "(dry-run) sh -c ...(빌드)", "(dry-run) schtasks.exe /End ..."가 나오고 초록이면 러너·토큰·git이 맞다. **아무것도 바뀌지 않는다.**
5. (사용자) 체험단 신청·글 생성이 없는 한가한 때에 Deploy를 `dry_run` 없이 Run. 진행 중 작업이 있으면 끝나길 기다렸다가(최대 70분) → DB 덤프 → 받기 → 빌드 → 응답 확인 → 연결기 끝내기·켜기.
   - 이 첫 번에는 서버에 `app.ops`가 없어 "앱의 진행 중 작업 명령이 숫자를 못 냄 → busy-count.sh로 다시 세요"가 나오는 것이 정상이다.
   - 떠 있던 옛 연결기는 PID 파일이 없다. 작업 끝내기로 꺼지고, 새로 뜬 연결기(새 코드)가 PID 파일을 써서 "새 연결기 PID ..."가 나와야 한다.
   - 결과는 실행 요약(Summary)의 "sseobom 배포" 표. `D:\prod\backups`에 `before-....dump`가 생겼는지 본다.
6. 그다음부터는 `[skip ci]` 없이 push하면 CI → Deploy가 자동으로 돈다.

실패했을 때
- "연결기 재시작 실패": 서버 반영은 된 것이다. 노트북에서 작업 스케줄러 `blog-auto 체험단 연결기`가 실행 중인지 보고(5분 안에 infra watchdog이 꺼진 작업을 다시 켠다), 로그 `%LOCALAPPDATA%\blog-auto\trial-agent\connector.log`를 본다.
- "받기 전 준비 명령이 실패": DB 덤프를 못 남겨 아무것도 받지 않은 것이다. postgres 컨테이너 상태를 본다. 덤프 없이 가려면 `no_backup` 체크.
- "health 확인 실패": `docker compose logs backend`(노트북 cmd: `wsl -d Ubuntu --cd /mnt/d/prod/app --exec docker compose logs --tail 50 backend`).

## 수동 실행
Actions → Deploy → Run workflow: `force`(새 커밋이 없어도 다시 빌드·연결기 재시작), `no_wait`(진행 중 작업 안 기다림), `no_backup`(DB 덤프 건너뜀), `dry_run`(시험).

## 비상: 손 배포 (지금까지 하던 방법)
노트북에서 `powershell -ExecutionPolicy Bypass -File scripts\server\deploy.ps1`(D:\prod\app). 먼저 Actions에 도는 Deploy가 없는지 보고,
watchdog이 그동안 WSL을 다시 켜지 않게 cmd에서 `type nul > C:\ProgramData\infra-deploy\deploying`, 끝나면 `del C:\ProgramData\infra-deploy\deploying`.

## deploy.ps1 대조표 (하던 일 → 새 배포에서 어디서)

| deploy.ps1이 하던 일 | 새 배포 | 비고 |
|---|---|---|
| 서버 저장소에 커밋 안 된 변경이 있으면 멈춤 | `deploy.sh` 1단계 | 같음 |
| `git fetch`(30초 멈추면 그만둠), 새 커밋 없으면 끝 | `deploy.sh` 1단계 | 새 커밋이 없어도 응답 확인은 한다. 받는 것은 `origin/main` 끝이 아니라 **CI가 통과한 그 커밋** |
| 진행 중 작업 기다림(`app.ops busy`, backend→worker, 30초마다, 최대 60분, 못 읽으면 진행) | `BUSY_CMD` + `BUSY_APP: sseobom` | 최대 70분. 넘으면 배포하지 않고 실패. 빌드·연결기·DB 덤프 중 할 것이 있을 때만 기다린다(문서만 바뀌면 안 기다림) |
| `-NoWait` | 수동 실행 `no_wait` | |
| DB 변경이 들어오면 받기 전 `pg_dump`(실패·1KB 미만이면 안 받음), `-NoBackup` | `PRE_PATHS_REGEX` + `PRE_CMD`, 수동 실행 `no_backup` | 같은 폴더·같은 파일 이름 규칙. 시간 제한 10분 |
| 받기(ff만) | `deploy.sh` 4단계 | 같음. 이때부터 `C:\ProgramData\infra-deploy\deploying` 표시(watchdog이 쉼) |
| 앱 코드가 바뀌었을 때만 `docker compose up -d --build`(30분 제한), `-Force` | `SETUP_PATHS_REGEX` + `SETUP_CMD`, 수동 실행 `force` | 같은 경로 규칙. **달라진 점: 빌드 명령이 실패하면 배포를 실패로 끝낸다**(deploy.ps1은 종료 코드를 안 봤다) |
| Windows 쪽 응답 확인: `.env`의 `TRIAL_AGENT_API_BASE` 주소 먼저 → 127.0.0.1, 8000 `/health`·3000 `/`, 하나라도 응답하면 정상 | `WIN_HEALTH_URLS` + `WIN_HEALTH_HOST_ENV` | 같음. 그 주소는 로그에 찍지 않는다. 주소마다 120초 |
| 60초 응답 없고 컨테이너는 정상이면 그 서비스만 재시작(1회), 컨테이너가 비정상이면 재시작 안 함 | `WIN_HEALTH_RESTART: backend frontend` | "컨테이너 정상"은 `docker inspect` 대신 **WSL 안에서 같은 포트가 응답하는지**(`HEALTH_URLS`)로 본다. WSL 안도 실패면 재시작하지 않는다 |
| (없음) | `HEALTH_URLS`: WSL 안 8000·3000 확인 | 더해짐 |
| 컨테이너 목록 출력 | `docker compose ps` | 같음 |
| 연결기 코드(`scripts/*.py`·`*.ps1`)가 바뀌었거나 `-Force`면 연결기 다시 켜기: 작업 Stop → 남은 python 끄기(WMI) → Run → 떴는지 확인(WMI) | `AGENT_RESTART: task` + PID 파일 | 위 "연결기 재시작 방법". WMI 대신 PID 파일. **써봄 쪽 PID 파일 수정이 있어야 확인이 된다** |
| 작업이 등록 안 됐거나 '사용 안 함'이면 건너뜀 | (없음) | **빠짐**: 작업을 못 켜면 "연결기 재시작 실패"로 끝난다(서버 노트북에는 작업이 늘 있어서 알림이 되는 쪽을 골랐다) |
| 단계마다 시간 제한 | 진행 중 작업 세기 90초, 덤프 10분, 빌드 30분, 응답 확인 주소마다 120초, 연결기 120초, 워크플로 전체 240분 | `git merge`·`docker compose restart`에는 따로 없다(워크플로 전체 제한만) |
| 응답 확인 실패면 끝 코드 1(연결기 재시작은 한 뒤) | 같음(Actions가 빨간색) | |
| 결과 요약 | 기록 끝 "요약" + 실행 요약(Summary) 표 | |
| (없음) | 루다 배포와 겹치지 않게 노트북 잠금, 배포 중 표시 파일(1분마다 시각 새로 고침, 끝·실패·취소 때 지움) | 더해짐 |
