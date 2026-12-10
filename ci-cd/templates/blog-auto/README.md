# 써봄(blog-auto)에 넣을 워크플로 (infra가 만든 틀, 2026-12-02)

써봄 메인 세션이 이 두 파일을 **그대로** blog-auto 저장소에 넣는다. 고칠 일이 생기면 infra에서 고쳐 다시 전달한다.
실제 노트북 첫 실행(2026-12-02 Deploy #1)은 **빌드 중 C 드라이브가 가득 차 WSL이 내려가는 장애**로 끝났다(infra `docs/HANDOFF.md` 장애 기록). 그 뒤 이 틀과 `deploy.sh`를 고쳤다(아래 "12-02 장애 뒤 바꾼 것"). 고친 것은 이 PC에서 가짜 저장소·가짜 docker·가짜 Windows 명령으로만 시험했다(**실제 노트북 확인 안 함**).

## 12-02 장애 뒤 바꾼 것 (deploy.yml을 써봄에 다시 넣어야 한다)

- **디스크 여유 확인**(`DISK_MIN_FREE_GB`): 받기·DB 덤프·빌드 전에 `/`(Docker 데이터) 10GB, `/mnt/c` 10GB, `/mnt/d` 20GB를 본다. 하나라도 모자라면 아무것도 바꾸지 않고 실패한다. 지금 여유는 기록에 찍힌다(`dry_run`에서도).
- **한 서비스씩 빌드**: `docker compose build backend` → `worker` → `frontend` → `docker compose up -d --no-build`. 한꺼번에 빌드하던 `up -d --build`는 쓰지 않는다.
  - 순서 근거(써봄 `docker-compose.yml` 기준): backend와 worker는 둘 다 `build: ./backend`(같은 Dockerfile)지만 `image:`가 없어 이미지 이름이 따로다(`blog-auto-backend`, `blog-auto-worker`). backend를 빌드해도 worker 이미지는 안 바뀐다. 그래서 worker도 빌드하되 backend 바로 뒤에 둔다 → 층(layer)을 전부 캐시에서 가져와 몇 초에 끝나고 디스크도 더 안 쓴다(실제 빌드 일은 한 번). 무거운 frontend(`npm ci` + `next build`)는 마지막에 혼자 돈다.
  - 병렬 제한을 설정(`COMPOSE_PARALLEL_LIMIT` 등)에 맡기지 않고 명령을 따로 부르는 이유: compose 버전마다 빌드 방식(bake)이 달라 설정이 안 먹을 수 있다. 명령을 하나씩 부르면 버전과 상관없이 한 번에 하나만 빌드된다.
  - 빌드가 하나라도 실패하면 `up`을 하지 않는다 → 떠 있던 컨테이너는 옛 이미지로 그대로 돈다. `up`에는 `--no-build`를 붙여 켜는 단계에서 몰래 빌드하지 않게 했다.
- **마지막으로 성공한 배포 기록**: 배포가 끝까지 성공하면 그 커밋을 운영 저장소의 git 참조 `refs/infra-deploy/last-ok`에 적는다(`.git` 안이라 작업 트리는 그대로). 바뀐 파일은 "그 기록 → 새 커밋"으로 센다. 받기 뒤 빌드가 죽으면 다음 실행에서 새 커밋이 없어도 다시 빌드한다.
- **`FIRST_FULL: "1"`**: 그 기록이 아직 없으면 한 번은 바뀐 파일과 상관없이 빌드·연결기 재시작을 한다. 지금 노트북(새 코드 + 옛 이미지, 기록 없음)을 다음 배포가 반드시 고치게 하는 장치다.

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
- 다시 빌드하는 경로: `backend/`, `frontend/`, `docker-compose*.yml`, `.dockerignore` (deploy.ps1과 같은 규칙). 명령은 `docker compose build backend` → `worker` → `frontend` → `docker compose up -d --no-build`(서비스 이름이 바뀌거나 늘면 infra에 알려 주세요).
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
4. push는 아래 "다시 배포하는 순서"를 사용자가 정한 대로.

### infra 메인
- 이 브랜치(`oldcozy/cicd`)를 `main`에 합친다. 써봄 `deploy.yml`은 `oldcozy/infra`의 `main`에서 `deploy.sh`를 받는다(합치기 전에 시험하려면 blog-auto 저장소 변수 `INFRA_REF`에 브랜치 이름).

## 다시 배포하는 순서 (2026-12-02 장애 뒤. 최종은 사용자가 정한다)

### 첫 배포에서 있었던 일
- 워크플로를 넣은 push 뒤 Deploy #1이 36커밋을 한 번에 반영했다. 받기(merge)는 됐고, `docker compose up -d --build`가 backend·worker·frontend를 한꺼번에 빌드하던 중 C 드라이브가 0바이트가 되어 WSL이 내려갔다(루다·써봄 약 35분 중단).
- 고쳐 쓴다: 이 문서의 예전 판은 "그 커밋들에 DB 변경(Alembic)이 들어 있다"고 적었는데 **틀린 말이었다**. 써봄 메인이 확인한 바로는 그 범위에 `backend/alembic/versions/` 변경이 없다. 그래서 그때도, 다음 배포에서도 DB 덤프는 돌지 않는다(돌 필요가 없다).

### 지금 상태
- 운영 폴더(`D:\prod\app`)는 새 커밋 `359eef2`까지 받아졌다. **이미지는 옛 것**(빌드를 못 끝냄)이고 컨테이너도 옛 이미지로 돈다. 연결기도 옛 코드다.
- 성공 기록(`refs/infra-deploy/last-ok`)은 없다(옛 `deploy.sh`는 기록을 남기지 않았다).
- WSL 디스크는 D 드라이브로 옮겼다(`D:\wsl\Ubuntu`). C는 약 31GB, D는 약 740GiB 여유(12-02 기준).
- 써봄에 들어 있는 `deploy.yml`은 **옛 틀**(한꺼번에 빌드)이다. **새 틀을 넣기 전에는 Deploy를 돌리지 않는다.**

### 순서
1. (infra 메인) 이 브랜치(`oldcozy/cicd`)를 `main`에 합치고 올린다. 써봄·루다 워크플로는 `oldcozy/infra`의 `main`에서 `deploy.sh`를 받는다.
2. (사용자, 노트북 cmd. 권하는 확인) 남은 공간을 한 번 본다. `/` 10GB, `/mnt/c` 10GB, `/mnt/d` 20GB보다 많아야 배포가 시작된다.
   ```
   wsl -d Ubuntu --exec df -h / /mnt/c /mnt/d
   wsl -d Ubuntu --exec docker system df
   ```
3. (써봄 메인) 새 `deploy.yml`을 `.github/workflows/deploy.yml`에 **그대로** 넣고, 커밋 메시지에 `[skip ci]`를 넣어 push한다(`ci.yml`은 그대로). 예: 제목 `ci(cicd): 배포 틀 갱신(디스크 확인, 한 서비스씩 빌드)`, 본문 `[skip ci] 배포는 손으로 돌린다`. push 뒤 Actions에 새 실행이 없는지 본다.
   - `[skip ci]`를 빠뜨려도 위험하지는 않다: CI가 통과하면 자동 배포가 새 방식(디스크 확인 → 한 서비스씩 빌드)으로 전부 한다. 시각을 고르지 못할 뿐이다.
4. (사용자) blog-auto → Actions → **Deploy** → Run workflow → **`dry_run` 체크**. 아무것도 바뀌지 않는다. 기록에서 볼 것:
   - `마지막 성공 배포 기록 없음` 과 `성공 기록이 없는 첫 배포(FIRST_FULL) → 바뀐 파일과 상관없이 빌드·연결기 재시작을 해요`
   - `디스크 여유: / …GB (기준 10GB)`, `/mnt/c …(기준 10GB)`, `/mnt/d …(기준 20GB)`. 모자라면 여기서 빨간색으로 끝난다(실제 실행도 똑같이 멈춘다). `/var/lib/docker`는 `/`와 같은 숫자가 나오는 것이 정상이다.
   - `(dry-run) sh -c "for s in backend worker frontend; do …"` (한 서비스씩 빌드), `(dry-run) schtasks.exe /End …`(연결기)
5. (사용자) 체험단 신청·글 생성이 없는 한가한 때에 Deploy를 **`dry_run` 없이** Run. `force`는 체크하지 않아도 된다(기록이 없어서 저절로 전부 한다. 체크해도 결과는 같다).
   - 차례: 진행 중 작업 기다림(최대 70분) → 받기(3번의 워크플로 커밋) → `== 빌드: backend` → `== 빌드: worker`(캐시라 금방) → `== 빌드: frontend` → `== 켜기` → 응답 확인 → 연결기 끝내기·켜기 → `성공 기록: <커밋>`.
   - 서버에 아직 `app.ops`가 없어 "앱의 진행 중 작업 명령이 숫자를 못 냄 → busy-count.sh로 다시 세요"가 나오는 것은 정상이다.
   - 떠 있던 옛 연결기는 PID 파일이 없다. 작업 끝내기로 꺼지고, 새로 뜬 연결기(새 코드)가 PID 파일을 써서 "새 연결기 PID …"가 나와야 한다.
   - 결과는 실행 요약(Summary)의 "sseobom 배포" 표. 써봄 메인이 화면과 연결기를 확인한다.
6. 그다음부터는 `[skip ci]` 없이 push하면 CI → Deploy가 자동으로 돈다.

중간에 실패하면: 원인을 고친 뒤 **Deploy를 다시 Run만 하면 된다**(`force` 필요 없음). 성공 기록이 없거나 옛 커밋에 머물러 있어서, 새 커밋이 없어도 빌드부터 다시 한다.

### 실패했을 때
- "디스크 여유가 모자라요": 아무것도 바뀌지 않았다. 노트북에서 공간을 비운 뒤 다시 Run. Docker가 쓰는 양은 `wsl -d Ubuntu --exec docker system df`. 무엇을 지울지는 infra 메인과 정한다(지금은 자동으로 지우지 않는다).
- "빌드 실패: <서비스>": 컨테이너는 옛 이미지로 그대로 돈다(서비스는 계속됨). 받기는 이미 됐으므로 운영 폴더는 새 커밋이다. 기록의 그 서비스 끝 15줄을 보고 고친 뒤 다시 Run.
- "연결기 재시작 실패": 서버 반영은 된 것이다. 노트북에서 작업 스케줄러 `blog-auto 체험단 연결기`가 실행 중인지 보고(5분 안에 infra watchdog이 꺼진 작업을 다시 켠다), 로그 `%LOCALAPPDATA%\blog-auto\trial-agent\connector.log`를 본다. 성공 기록은 안 바뀌므로 다음 Run이 연결기를 다시 켠다.
- "받기 전 준비 명령이 실패": DB 덤프를 못 남겨 아무것도 받지 않은 것이다. postgres 컨테이너 상태를 본다. 덤프 없이 가려면 `no_backup` 체크.
- "health 확인 실패": `docker compose logs backend`(노트북 cmd: `wsl -d Ubuntu --cd /mnt/d/prod/app --exec docker compose logs --tail 50 backend`). 성공 기록은 안 바뀐다.
- 배포가 죽어(WSL 꺼짐 등) `C:\ProgramData\infra-deploy\deploying`이 남았으면 watchdog이 30분 쉰다. Actions에 도는 Deploy가 없는 것을 확인하고 cmd에서 `del C:\ProgramData\infra-deploy\deploying`.

## 수동 실행
Actions → Deploy → Run workflow: `force`(새 커밋이 없어도 다시 빌드·연결기 재시작), `no_wait`(진행 중 작업 안 기다림), `no_backup`(DB 덤프 건너뜀), `dry_run`(시험. 디스크 여유는 실제로 재서 찍는다).

성공 기록 보기(노트북 cmd): `git -C D:\prod\app rev-parse --short refs/infra-deploy/last-ok` (없으면 오류가 나온다 = 아직 성공한 배포 없음).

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
| 앱 코드가 바뀌었을 때만 `docker compose up -d --build`(30분 제한), `-Force` | `SETUP_PATHS_REGEX` + `SETUP_CMD`, 수동 실행 `force` | 같은 경로 규칙. **달라진 점**: 한꺼번에가 아니라 backend → worker → frontend를 차례로 빌드한 뒤 `up -d --no-build`(서비스마다 20분 제한). 빌드가 실패하면 컨테이너는 그대로 두고 배포를 실패로 끝낸다(deploy.ps1은 종료 코드를 안 봤다). 바뀐 파일은 서버 HEAD가 아니라 **마지막으로 성공한 배포**부터 센다 |
| Windows 쪽 응답 확인: `.env`의 `TRIAL_AGENT_API_BASE` 주소 먼저 → 127.0.0.1, 8000 `/health`·3000 `/`, 하나라도 응답하면 정상 | `WIN_HEALTH_URLS` + `WIN_HEALTH_HOST_ENV` | 같음. 그 주소는 로그에 찍지 않는다. 주소마다 120초 |
| 60초 응답 없고 컨테이너는 정상이면 그 서비스만 재시작(1회), 컨테이너가 비정상이면 재시작 안 함 | `WIN_HEALTH_RESTART: backend frontend` | "컨테이너 정상"은 `docker inspect` 대신 **WSL 안에서 같은 포트가 응답하는지**(`HEALTH_URLS`)로 본다. WSL 안도 실패면 재시작하지 않는다 |
| (없음) | `HEALTH_URLS`: WSL 안 8000·3000 확인 | 더해짐 |
| 컨테이너 목록 출력 | `docker compose ps` | 같음 |
| 연결기 코드(`scripts/*.py`·`*.ps1`)가 바뀌었거나 `-Force`면 연결기 다시 켜기: 작업 Stop → 남은 python 끄기(WMI) → Run → 떴는지 확인(WMI) | `AGENT_RESTART: task` + PID 파일 | 위 "연결기 재시작 방법". WMI 대신 PID 파일. **써봄 쪽 PID 파일 수정이 있어야 확인이 된다** |
| 작업이 등록 안 됐거나 '사용 안 함'이면 건너뜀 | (없음) | **빠짐**: 작업을 못 켜면 "연결기 재시작 실패"로 끝난다(서버 노트북에는 작업이 늘 있어서 알림이 되는 쪽을 골랐다) |
| 단계마다 시간 제한 | 진행 중 작업 세기 90초, 덤프 10분, 빌드 서비스마다 20분·켜기 10분, 응답 확인 주소마다 120초, 연결기 120초, 워크플로 전체 270분 | `git merge`·`docker compose restart`에는 따로 없다(워크플로 전체 제한만) |
| 응답 확인 실패면 끝 코드 1(연결기 재시작은 한 뒤) | 같음(Actions가 빨간색) | |
| 결과 요약 | 기록 끝 "요약" + 실행 요약(Summary) 표 | |
| (없음) | 루다 배포와 겹치지 않게 노트북 잠금, 배포 중 표시 파일(1분마다 시각 새로 고침, 끝·실패·취소 때 지움) | 더해짐 |
| (없음) | 받기 전 디스크 여유 확인(`DISK_MIN_FREE_GB`), 성공 기록(`refs/infra-deploy/last-ok`)과 `FIRST_FULL` | 더해짐(12-02 장애 뒤) |

## 실행 목록 이름 (2026-12-10)
`ci.yml`·`deploy.yml`에 `run-name`이 생겨 Actions 목록에서 "CI · PR #번호 · 제목", push는 커밋 제목, 배포는 "배포 · <커밋 제목>"처럼 보인다(자세한 것은 infra `ci-cd/RUNNER.md` 14번).
앱 저장소는 앱 메인이 이 틀의 두 파일을 다시 가져가 넣어야 반영된다. `name: CI`·`name: Deploy`는 바꾸지 않는다.
