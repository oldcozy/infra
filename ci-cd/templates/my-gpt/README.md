# My GPT(my-gpt)에 넣을 워크플로 (infra가 만든 틀, 2026-12-03)

my-gpt 메인 세션이 이 두 파일을 **그대로** my-gpt 저장소에 넣는다. 고칠 일이 생기면 infra에서 고쳐 다시 전달한다.
**실제 GitHub Actions·실제 노트북에서는 아직 한 번도 안 돌려 봤다**(이 PC의 WSL·컨테이너에서만 시험).

| 이 폴더 | my-gpt에 넣을 곳 | 하는 일 |
|---|---|---|
| `ci.yml` | `.github/workflows/ci.yml` | push(main)·PR: GitHub 서버에서 `python -m pytest -q`(44개), 이미지 빌드 후 켜서 `/health` 확인 |
| `deploy.yml` | `.github/workflows/deploy.yml` | CI가 main push에서 성공하면 노트북 러너(`mygpt-laptop`)에서 `oldcozy/infra`의 `ci-cd/deploy.sh` 실행 |

## 배포가 하는 일
1. 다른 앱(루다·써봄) 배포가 돌고 있으면 끝날 때까지 기다린다(노트북 잠금 `/tmp/oldcozy-laptop-deploy.lock`, 최대 120분). 빌드가 겹치지 않는다.
2. 운영 폴더 `/mnt/d/prod/my-gpt`에 커밋 안 된 변경이 있으면 아무것도 하지 않고 실패한다.
3. 디스크 여유를 본다(`deploy.sh` 기본값: `/` 10GB, Docker 10GB, C 10GB, D 20GB). 모자라면 아무것도 바꾸지 않고 실패한다.
4. CI가 통과한 바로 그 커밋을 받는다(빨리 감기만).
5. 이미지에 들어가는 파일(`app/`, `requirements.txt`, `Dockerfile`, `compose*.yml`, `.dockerignore`)이 바뀌었으면
   `docker compose build my-gpt` → 성공하면 `docker compose up -d --no-build`. 문서·시험·예시 파일만 바뀌면 받기만 한다.
   **첫 배포는 바뀐 파일과 상관없이 빌드한다**(`FIRST_FULL`). 노트북에서 손으로 빌드하지 않는다.
6. `http://127.0.0.1:8200/health`가 200이고 본문에 `true`가 있는지 본다(WSL 안, 그리고 Windows 쪽). Windows에서만 안 닿으면 `my-gpt`를 한 번 재시작한다.
7. 끝까지 성공하면 그 커밋을 운영 저장소 `refs/infra-deploy/last-ok`에 적는다. 빌드나 확인이 실패한 배포는 다음 실행에서(새 커밋이 없어도) 다시 한다.

루다·써봄과 다른 점:
- **연결기(Windows 쪽)·진행 중 작업 기다리기가 없다.** 대화 중에 배포되면 그 답은 끊긴다(컨테이너를 새로 만든다).
- **저장소가 비공개라 받는 길이 다르다.** 노트북 WSL git에는 로그인이 없어 github.com에서 못 받는다. 러너가 자기 저장소를
  기본 토큰으로 받아 두고(`.src`), 운영 폴더는 그 로컬 폴더에서 가져온다(`DEPLOY_SRC_DIR`, infra 저장소 자동 받기와 같은 방식).
  노트북에 토큰을 따로 두지 않는다. 가져온 커밋은 운영 폴더의 `origin/main` 자리에도 적혀 `git status`가 맞게 보인다.
- **바깥 공개는 하지 않는다.** 배포는 `127.0.0.1:8200`만 본다. Cloudflare 터널·Access는 사용자가 나중에 `.env`에 넣는다
  (그때도 이 틀은 그대로: 켜기 명령이 `COMPOSE_PROFILES`를 따라 `cloudflared`까지 띄운다).
- 빌드 전에 운영 폴더 `.env`에 `COMPOSE_FILE=...compose.server.yml` 줄이 있는지 본다. 없으면 메모리 한도(512m) 없이 뜨므로 멈춘다.

## 틀에 적은 my-gpt 쪽 사실 (바뀌면 infra에 알려 주세요)
- 운영 폴더 `/mnt/d/prod/my-gpt`(Windows `D:\prod\my-gpt`), 브랜치 `main`, CI 워크플로 이름 `CI`
- compose 서비스 이름 `my-gpt`, 포트 `127.0.0.1:8200`, `GET /health` → 200 `{"ok":true}`(로그인 없이)
- 서버 `.env`의 `COMPOSE_FILE=compose.yml:compose.server.yml`
- 이미지에 들어가는 것: `app/`, `requirements.txt`, `Dockerfile`(코덱스 버전), `.dockerignore`. 새 폴더를 이미지에 넣게 되면 `SETUP_PATHS_REGEX`에 더해야 한다
- 시험 명령 `python -m pytest -q`(`requirements-dev.txt`), 파이썬 3.12

## 할 일 순서

### 사용자 (노트북·GitHub 화면) — 자세한 명령은 infra `ci-cd/RUNNER.md` 12번
1. GitHub `oldcozy/my-gpt` 설정: 포크 PR 승인, 워크플로 권한 읽기 전용, 비밀값 `INFRA_READ_TOKEN`(12-0).
2. 노트북에 운영 폴더 받기(`git clone`)와 `.env` 만들기(12-1, 12-2).
3. 디스크·메모리 여유 확인(12-3).
4. 러너 `mygpt-laptop` 등록(12-4 ~ 12-7).
5. my-gpt 세션에 "워크플로 push해도 된다"고 알린다 → push → CI → 통과하면 **첫 배포(첫 빌드)가 자동으로 돈다**(12-8).
6. 첫 배포가 초록이면: 계정 만들기·코덱스 로그인(my-gpt `docs/SERVER.md` "처음 한 번").

### my-gpt 메인 세션
1. `ci.yml`, `deploy.yml`을 `.github/workflows/`에 그대로 넣기. 커밋 예: `ci(cicd): 자동 시험·배포 워크플로 넣기`.
2. `docs/SERVER.md` "처음 한 번"을 고치기: `docker compose up -d --build`를 손으로 치지 않고 **첫 빌드는 Deploy 워크플로가 한다**고.
   (손으로 빌드하면 다른 앱 배포와 겹칠 수 있고 디스크 확인도 건너뛴다.)
3. 아래 "my-gpt에서 확인·고칠 것".
4. push는 사용자가 러너 등록을 끝냈다고 한 뒤에(러너가 없으면 Deploy가 줄만 서 있다. GitHub은 24시간 기다린다).

### infra 메인
- 이 브랜치(`oldcozy/cicd`)를 `main`에 합쳐 push한다. my-gpt `deploy.yml`은 `oldcozy/infra`의 `main`에서 `deploy.sh`를 받는다.
  **`DEPLOY_SRC_DIR`이 든 `deploy.sh`가 infra main에 있어야 한다**(없으면 비공개 저장소라 "git fetch에 실패"로 끝난다).
  합치기 전에 시험하려면 my-gpt 저장소 변수 `INFRA_REF`에 브랜치 이름.
- monitor 담당에게: 안쪽 확인·watchdog·감시 서버에 `8200/health`와 컨테이너 `my-gpt`를 넣을지.

## my-gpt에서 확인·고칠 것 (infra는 my-gpt 저장소를 고치지 않는다)
- **`MYGPT_COOKIE_SECURE=1`**(`.env.server.example`): 바깥 공개(https) 전에는 노트북에서 `http://127.0.0.1:8200`으로만 열 수 있다.
  이 값이 1이면 http에서 로그인 쿠키가 안 가서 로그인이 안 될 것으로 보인다(`app/config.py` `cookie_secure`). 터널을 켜기 전까지
  서버 `.env`를 0으로 둘지, 예시 파일에 그 안내를 적을지 정해 주세요. `/health`는 로그인 없이 되므로 배포 확인에는 영향이 없다.
- `docs/SERVER.md` 자료 칸에 `uploads/`가 빠져 있다(전달받은 내용에는 있음).
- 볼륨 이름: compose 프로젝트 이름이 폴더 이름(`my-gpt`)이라 실제 볼륨은 `my-gpt_mygpt_data`로 만들어진다. 운영 폴더 이름을 바꾸면
  새 빈 볼륨이 생기니 폴더 이름을 바꾸지 않는다(또는 `compose.yml`에 `name: my-gpt`를 적어 고정).
- DB 구조를 바꾸는 방식(시작할 때 자동? 어느 파일?)을 알려 주면 아래 백업 의견을 틀에 넣을 수 있다.

## 백업 의견 (지금은 틀에 넣지 않았다)
- 지금 `mygpt_data` 볼륨은 어떤 자동 백업 대상도 아니다(infra에 이 볼륨을 다루는 것이 없다).
- **배포 때마다 볼륨 전체를 묶는 것(`PRE_CMD`)은 권하지 않는다**: `codex-home`(코덱스 로그인 = 비밀값)이 D 드라이브에 평문 묶음으로 쌓이고,
  `uploads`가 커지면 배포마다 디스크를 먹는다(`deploy.sh`는 덤프를 지우지 않는다. 12-02 장애가 디스크였다).
- 권하는 것 둘:
  1. 배포 쪽: 써봄처럼 **DB 구조가 바뀌는 커밋이 들어올 때만**, **`mygpt.db`만**(SQLite 온라인 백업, `codex-home`·`uploads` 제외)
     `D:\prod\backups`에 남기기. my-gpt가 "구조 변경은 어느 파일"인지 알려 주면 `PRE_PATHS_REGEX`·`PRE_CMD` 몇 줄로 넣는다.
  2. 평소 백업(매일 등)은 배포가 아니라 따로 도는 작업으로(어디에·며칠치·`codex-home`을 넣을지는 사용자·메인이 정한다).
     `codex-home`은 잃어도 다시 로그인하면 되므로 빼는 쪽을 권한다.

## 수동 실행
Actions → Deploy → Run workflow: `force`(새 커밋이 없어도 다시 빌드·켜기), `dry_run`(시험: 바꾸지 않고 할 일만 찍기).

## 실패했을 때
- **"디스크 여유가 모자라요"**: 아무것도 안 바뀌었다. 공간을 만든 뒤 Run workflow.
- **"Repository not found"(첫 단계)**: 비밀값 `INFRA_READ_TOKEN`이 없거나 만료됐다.
- **"git fetch에 실패"**: infra main의 `deploy.sh`가 옛 것이다(`DEPLOY_SRC_DIR`을 모름). infra를 main에 합쳤는지 본다.
- **"커밋 안 된 변경이 있어요"**: 운영 폴더에서 추적되는 파일을 누가 고쳤다. `.env`는 추적 안 하는 파일이라 괜찮다.
- **빌드 실패**: 떠 있던 컨테이너는 그대로다. 원인을 고쳐 push하거나, 일시적이면(네트워크) Run workflow(`force` 없이도 못 끝낸 빌드를 다시 한다).
- **health 확인 실패**: 새 컨테이너가 떴지만 답이 없다. 노트북에서 `wsl -d Ubuntu --cd /mnt/d/prod/my-gpt --exec docker compose logs --tail 50 my-gpt`.
- **되돌리기**: 개발 PC에서 `git revert <커밋>` → push(같은 길로 다시 배포된다).

## 비상: 손 배포 (러너가 안 될 때. 다른 앱 배포가 돌고 있지 않은지 Actions에서 먼저 본다)
노트북 cmd에서 Windows git으로 받고(로그인돼 있음), WSL에서 빌드한다:
```
git -C D:\prod\my-gpt pull --ff-only
```
```
wsl -d Ubuntu --cd /mnt/d/prod/my-gpt --exec sh -c "df -h / /mnt/c /mnt/d && docker compose build my-gpt && docker compose up -d --no-build && curl -s http://127.0.0.1:8200/health"
```

## 실행 목록 이름 (2026-12-10)
`ci.yml`·`deploy.yml`에 `run-name`이 생겨 Actions 목록에서 "CI · PR #번호 · 제목", push는 커밋 제목, 배포는 "배포 · <커밋 제목>"처럼 보인다(자세한 것은 infra `ci-cd/RUNNER.md` 14번).
앱 저장소는 앱 메인이 이 틀의 두 파일을 다시 가져가 넣어야 반영된다. `name: CI`·`name: Deploy`는 바꾸지 않는다.
