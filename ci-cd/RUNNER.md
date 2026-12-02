# 서버 노트북 WSL에 GitHub 자체 러너 설치 (2026-12-01)

배포(CD)는 서버 노트북 **WSL Ubuntu 안의 GitHub 자체 러너**가 한다. 러너가 GitHub에 먼저 붙어서 일을 기다리므로
노트북에 인터넷 쪽 문을 열 필요가 없다. GitHub 개인 계정이라 러너는 **저장소마다 하나씩** 등록한다(같은 방식).

| 앱 | 저장소 | 러너 폴더(WSL) | 이름·라벨 | 운영 폴더 |
|---|---|---|---|---|
| 루다 | `oldcozy/import-auto` | `~/actions-runner/ruda` | `ruda-laptop` | `/mnt/d/prod/ruda` |
| 써봄(10번) | `oldcozy/blog-auto` | `~/actions-runner/sseobom` | `sseobom-laptop` | `/mnt/d/prod/app` |

- 명령은 노트북에서 **cmd** 또는 **WSL `sh`** 로 친다(PowerShell 안 씀). `$`로 시작하는 줄은 WSL 안에서 친다.
- 러너 등록 토큰은 GitHub 화면에서 받아 **노트북 창에 직접** 붙여 넣는다. 채팅·문서·커밋에 넣지 않는다(1시간 뒤 만료되는 일회용).
- 러너 하나가 쉴 때 메모리 약 50~100MB.

---

## 0. 먼저: 공개 저장소 안전 설정 (GitHub 화면, 저장소마다)

저장소가 공개라서, 남이 포크 PR로 워크플로를 바꿔 우리 노트북 러너에서 코드를 돌리려 할 수 있다. 막는다.

1. `https://github.com/oldcozy/import-auto/settings/actions` 열기 (Settings → Actions → General)
2. **Fork pull request workflows from outside collaborators** → **Require approval for all external contributors** 선택 → Save
3. **Workflow permissions** → **Read repository contents and packages permissions** 선택 → Save
4. (확인) 우리 워크플로는 `pull_request`에 자체 러너를 쓰지 않는다: `ci.yml`은 `ubuntu-latest`만, `deploy.yml`은 `workflow_run`(main push CI 성공)·`workflow_dispatch`만.
   남의 PR에서 "Approve and run" 단추가 보이면 **내용을 보기 전에는 누르지 않는다.**

## 1. WSL 준비 확인 (처음 한 번)

노트북 cmd에서 WSL 들어가기:

```
wsl -d Ubuntu
```

```sh
$ id -un                       # 러너를 돌릴 사용자(기본 사용자). root면 안 된다
$ grep -A2 '\[boot\]' /etc/wsl.conf   # systemd=true 가 보여야 한다
$ ps -p 1 -o comm=             # systemd 가 나와야 한다
$ docker ps --format '{{.Names}}' | head   # sudo 없이 되어야 한다
```

- `systemd`가 아니면: `/etc/wsl.conf`에 아래를 넣고, **써봄·루다가 쉬는 때** 관리자에게 WSL 재시작을 맡긴다
  (`wsl --shutdown`은 watchdog 규칙에 따라 한 곳에서만 판단한다. 여기서 임의로 하지 않는다).
  ```
  [boot]
  systemd=true
  ```
- `docker ps`가 권한 오류면:
  ```sh
  $ sudo usermod -aG docker "$(id -un)"
  ```
  그 뒤 WSL 창을 닫고 다시 `wsl -d Ubuntu`로 들어와 `docker ps` 확인.

운영 폴더를 WSL git으로 읽을 수 있는지 확인(배포가 WSL git으로 받는다):

```sh
$ cd /mnt/d/prod/ruda
$ git status --short | head      # 아무것도 안 나와야 한다(처음 한 번은 몇 초 걸릴 수 있음)
$ git fetch origin main && echo fetch-OK
```

- `dubious ownership` 오류면: `git config --global --add safe.directory /mnt/d/prod/ruda`
- `git status`에 파일이 잔뜩 바뀐 것으로 나오면(줄바꿈·권한 차이): **아무것도 고치지 말고** 그 출력을 보여 준다.
  임시로는 `deploy.yml`의 env에 `DEPLOY_GIT: git.exe`를 넣으면 Windows git으로 받는다(지금 손 배포와 같은 방식).

## 2. 러너 내려받기·등록 (루다)

1. GitHub에서 `https://github.com/oldcozy/import-auto/settings/actions/runners/new` 열기
   (Settings → Actions → Runners → **New self-hosted runner**) → **Linux**, **x64** 선택.
2. 화면의 **Download** 칸 명령을 **WSL 안에서**(cmd 아님, 프롬프트 `young@...:~$`) 한 줄씩 붙여 넣는다. `config.sh`가 `Libicu's dependencies is missing`이면 cmd에서 `wsl -d Ubuntu -u root --cd /home/young/actions-runner/ruda -- ./bin/installdependencies.sh` 뒤 다시. 폴더만 아래처럼 바꾼다(버전·해시는 화면 것을 그대로).
   ```sh
   $ mkdir -p ~/actions-runner/ruda && cd ~/actions-runner/ruda
   $ curl -o actions-runner-linux-x64-<버전>.tar.gz -L <화면의 주소>
   $ echo "<화면의 해시>  actions-runner-linux-x64-<버전>.tar.gz" | shasum -a 256 -c
   $ tar xzf ./actions-runner-linux-x64-<버전>.tar.gz
   ```
3. **Configure** 칸의 토큰으로 등록한다. `<토큰>`은 화면에 보이는 값을 직접 붙여 넣는다.
   ```sh
   $ ./config.sh --unattended --url https://github.com/oldcozy/import-auto --token <토큰> \
       --name ruda-laptop --labels ruda-laptop --work _work --replace
   ```
   - 라벨은 `self-hosted, Linux, X64, ruda-laptop`이 된다. `deploy.yml`은 `[self-hosted, ruda-laptop]`을 찾는다.
   - `./run.sh`는 치지 않는다(아래 서비스로 띄운다).

## 3. 서비스로 등록 (WSL이 다시 켜져도 러너가 뜨게)

```sh
$ cd ~/actions-runner/ruda
$ sudo ./svc.sh install "$(id -un)"
$ sudo ./svc.sh start
# WSL 비밀번호를 모르면 cmd에서: wsl -d Ubuntu -u root --cd /home/young/actions-runner/ruda -- sh -c "./svc.sh install young && ./svc.sh start"
$ sudo ./svc.sh status          # active (running) 이 보여야 한다
$ systemctl is-enabled "actions.runner.oldcozy-import-auto.ruda-laptop.service"   # enabled
```

- systemd 서비스라서 WSL이 다시 켜질 때(재부팅·`wsl --shutdown` 뒤) 자동으로 뜬다. WSL을 켜 두는 것은 지금 Docker를 켜 두는 방식 그대로다.
- GitHub 화면 Settings → Actions → Runners에 `ruda-laptop`이 **Idle**(초록)로 보이면 된다.

## 4. 서비스 안에서 Windows 명령이 되는지 (처음 한 번)

배포는 WSL에서 Windows 명령(`curl.exe`, `schtasks.exe`, `taskkill.exe`, `powershell.exe`)을 부른다.
systemd 서비스에서는 이게 안 될 때가 있어 `deploy.sh`가 `/run/WSL/*_interop`를 잡아 쓴다. 같은 조건으로 확인:

노트북 **cmd**에서(비밀번호 없이 root로, `--exec`라서 `$( )`가 안쪽에서 풀린다. 2026-12-01 실제로 된 명령):

```
wsl -d Ubuntu -u root --exec systemd-run --uid=young --pipe --wait sh -c "PATH=$(cat /home/young/actions-runner/ruda/.path); export PATH; WSL_INTEROP=$(ls -t /run/WSL/*_interop | head -n 1); export WSL_INTEROP; cmd.exe /c ver; curl.exe -s -m 5 http://127.0.0.1:8100/api/health"
```

- `wsl -- ...`(셸 거침)로 치면 `$( )`가 바깥에서 먼저 풀려 PATH가 공백(`Program Files`)에서 끊긴다.
- 러너 서비스의 PATH는 등록 때 저장된 `.path`다(Windows 경로 포함). UNC 경로 안내(깨진 글자)는 무시해도 된다.

`Microsoft Windows [Version ...]`와 health 응답(`...true...`)이 나오면 된다. 안 나오면 그 출력을 보여 준다.

## 5. 앱 저장소에 워크플로 넣기 (루다 메인 세션이 한다)

`ci-cd/templates/import-auto/README.md` 참고. `ci.yml`, `deploy.yml`을 `.github/workflows/`에 넣고 push.
**처음 push 전**에 위 0~4가 끝나 있어야 한다(아니면 배포 작업이 러너를 기다리며 줄 서 있다).

## 6. 시험 배포

1. GitHub → import-auto → **Actions** → **Deploy** → **Run workflow** → `dry_run` 체크 → Run.
   - 기록에 "받을 커밋", "(dry-run) sh -c ...", "(dry-run) curl ..."이 나오고 초록이면 러너·권한·git이 맞다.
2. 같은 화면에서 `dry_run` 없이 Run(새 커밋이 없으면 "새 커밋 없음" + health 확인만 한다).
3. 그다음부터는 main에 push하면 CI(테스트) → 통과 시 Deploy가 자동으로 돈다.
   - 진행 중 Aside 작업(`jobs.status = running`, watchdog과 같은 `laptop/watchdog/busy-count.sh`로 셈)이 있으면 최대 70분 기다린다. 그래도 안 끝나면 배포하지 않고 실패로 끝난다.
   - 받기부터 끝날 때까지 `C:\ProgramData\infra-deploy\deploying` 표시 파일이 있다(앱 이름·시각). 그동안 watchdog은 WSL·컨테이너를 다시 켜지 않는다.
     배포가 끝나면(실패·취소여도) 지워진다. 남아 있는데 Actions에 도는 Deploy가 없으면 지워도 된다(30분 지나면 watchdog도 무시).
   - `scripts/*.py`나 `scripts/server/run_agent.cmd`가 바뀌면 루다 연결기만 다시 켠다(써봄 연결기는 안 건드림). 연결기 번호 파일 `C:\ProgramData\infra-deploy\ruda-agent.pid`의 python만 끄고, cmd 반복 창이 30초 뒤 다시 켠 새 번호를 확인한다. 반복 창이 없을 때만 작업을 켠다(작업은 `start`로 창만 띄우고 끝나서 켤 때마다 창이 늘어남, 2026-12-02).

배포 기록: Actions의 Deploy 실행 → "배포" 단계, 그리고 실행 요약(Summary)의 "ruda 배포" 표.

## 7. 비상: 손 배포 (지금까지 하던 방법, 그대로 된다)

```
cd /d D:\prod\ruda & git pull --ff-only & wsl -d Ubuntu --cd /mnt/d/prod/ruda -- sh scripts/server/setup.sh https://ruda.oldcozy.com
```

러너가 같은 때 배포 중이면 겹치지 않게, Actions에 진행 중인 Deploy가 없는지 먼저 본다.
손 배포 중에는 watchdog이 WSL을 다시 켜지 않게 먼저 `type nul > C:\ProgramData\infra-deploy\deploying`, 끝나면 `del C:\ProgramData\infra-deploy\deploying`.
(폴더가 없으면 먼저 `mkdir C:\ProgramData\infra-deploy`)

## 8. 러너 멈추기·지우기

```sh
$ cd ~/actions-runner/ruda
$ sudo ./svc.sh stop                 # 잠깐 멈춤 (다시: sudo ./svc.sh start)
$ sudo ./svc.sh uninstall            # 서비스 지우기
$ ./config.sh remove --token <토큰>   # GitHub에서 지우기: Runners 화면 → ruda-laptop → Remove 에 나오는 토큰
```

## 9. 저장소를 비공개로 돌릴 때 (행사 뒤)

- `deploy.yml`은 `oldcozy/infra`의 `ci-cd/deploy.sh`를 받아 쓴다. **infra는 지금 비공개**라 기본 토큰으로 못 받는다(앱 저장소마다 비밀값이 있어야 한다):
  GitHub → Settings → Developer settings → Fine-grained token → 저장소 `oldcozy/infra`만, **Contents: Read-only** →
  import-auto(와 blog-auto)의 Settings → Secrets and variables → Actions → **New repository secret** 이름 `INFRA_READ_TOKEN`.
- 노트북 WSL git이 비공개 저장소를 받으려면 인증이 필요하다. 가장 쉬운 길: `deploy.yml` env에 `DEPLOY_GIT: git.exe`
  (Windows git이 이미 로그인돼 있음).
- 0번의 포크 PR 승인 설정은 비공개면 의미가 없지만 그대로 둬도 된다.

## 10. 써봄 러너 등록 (2026-12-02, 루다에서 실제로 된 명령을 써봄 이름으로 바꾼 것)

루다 러너와 같은 방식으로 한 벌 더 둔다: 폴더 `~/actions-runner/sseobom`, 이름·라벨 `sseobom-laptop`, 운영 폴더 `/mnt/d/prod/app`.
아래는 전부 **노트북 cmd에 한 줄씩** 붙여 넣는다(여러 줄을 한꺼번에 붙이면 깨진다. PowerShell 아님).
루다에서 된 명령에서 이름만 바꿨지만 **써봄 것으로는 아직 실제로 안 돌려 봤다**. 다르게 나오면 그 출력을 보여 준다.

### 10-0. GitHub 화면 (먼저)
1. `https://github.com/oldcozy/blog-auto/settings/actions` → **Fork pull request workflows from outside collaborators** → **Require approval for all external contributors** → Save
2. 같은 화면 **Workflow permissions** → **Read repository contents and packages permissions** → Save
3. `https://github.com/oldcozy/blog-auto/settings/secrets/actions` → **New repository secret** → 이름 `INFRA_READ_TOKEN`, 값은 `oldcozy/infra`만 읽는 토큰(Contents: Read-only, 9번). 루다에 넣은 값을 갖고 있지 않으면 새로 만든다.

### 10-1. 운영 폴더를 WSL git으로 읽을 수 있는지

```
wsl -d Ubuntu --exec git config --global --add safe.directory /mnt/d/prod/app
```
```
wsl -d Ubuntu --cd /mnt/d/prod/app --exec git status --short
```
```
wsl -d Ubuntu --cd /mnt/d/prod/app --exec git fetch origin main
```

- 둘째 줄은 **아무것도 안 나와야** 한다(처음에는 몇 초 걸린다). 파일이 잔뜩 나오면 아무것도 고치지 말고 그 출력을 보여 준다(임시로는 써봄 `deploy.yml` env에 `DEPLOY_GIT: git.exe`).
- 셋째 줄은 오류 없이 끝나면 된다.

### 10-2. 러너 받기

1. `https://github.com/oldcozy/blog-auto/settings/actions/runners/new` 열기 → **Linux**, **x64**. 이 화면은 토큰 때문에 계속 열어 둔다.
2. 폴더 만들기:
   ```
   wsl -d Ubuntu --exec sh -c "mkdir -p ~/actions-runner/sseobom"
   ```
3. 루다 때 받은 묶음 파일이 남아 있는지 본다:
   ```
   wsl -d Ubuntu --exec sh -c "ls ~/actions-runner/ruda/*.tar.gz"
   ```
   - 파일 이름이 나오면 그것을 푼다(러너는 스스로 새 버전으로 올린다):
     ```
     wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/sseobom && tar xzf ~/actions-runner/ruda/actions-runner-linux-x64-*.tar.gz && ls config.sh"
     ```
   - `No such file`이면 화면 **Download** 칸의 `curl -o ...` 줄을 그대로 넣어 받는다(`<화면의 curl 줄>` 자리에):
     ```
     wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/sseobom && <화면의 curl 줄> && tar xzf ./actions-runner-linux-x64-*.tar.gz && ls config.sh"
     ```
   끝에 `config.sh`가 나오면 된다.

### 10-3. 등록 (토큰은 화면 **Configure** 칸의 `--token` 뒤 값을 직접 붙여 넣는다. 채팅·문서에 넣지 않는다)

```
wsl -d Ubuntu --cd /home/young/actions-runner/sseobom --exec ./config.sh --unattended --url https://github.com/oldcozy/blog-auto --token <토큰> --name sseobom-laptop --labels sseobom-laptop --work _work --replace
```

- `Runner successfully added`·`Settings Saved`가 나오면 된다. 토큰은 1시간 뒤 못 쓴다(다시 받으면 됨).
- `Libicu's dependencies is missing`이 나오면(루다 때 이미 깔아서 안 나올 것) 아래를 한 번 돌리고 다시:
  ```
  wsl -d Ubuntu -u root --cd /home/young/actions-runner/sseobom -- ./bin/installdependencies.sh
  ```

### 10-4. 서비스로 등록 (WSL이 다시 켜져도 러너가 뜨게)

```
wsl -d Ubuntu -u root --cd /home/young/actions-runner/sseobom -- sh -c "./svc.sh install young && ./svc.sh start"
```
```
wsl -d Ubuntu -u root --cd /home/young/actions-runner/sseobom --exec ./svc.sh status
```
```
wsl -d Ubuntu --exec systemctl is-enabled actions.runner.oldcozy-blog-auto.sseobom-laptop.service
```

- 둘째 줄에 `active (running)`, 셋째 줄에 `enabled`가 나오면 된다.
- GitHub 화면 Settings → Actions → Runners에 `sseobom-laptop`이 **Idle**(초록)로 보이면 된다.

### 10-5. 서비스 안에서 Windows 명령이 되는지 (4번과 같은 방식, 써봄 것)

```
wsl -d Ubuntu -u root --exec systemd-run --uid=young --pipe --wait sh -c "PATH=$(cat /home/young/actions-runner/sseobom/.path); export PATH; WSL_INTEROP=$(ls -t /run/WSL/*_interop | head -n 1); export WSL_INTEROP; cmd.exe /c ver; curl.exe -s -m 5 -o /dev/null -w '%{http_code} ' http://127.0.0.1:8000/health; schtasks.exe /Query /TN 'blog-auto 체험단 연결기' /FO LIST"
```

- `Microsoft Windows [Version ...]`, `200`, 그리고 작업 정보(작업 이름·상태)가 나오면 된다. 읽기만 하는 명령이다(작업을 켜거나 끄지 않는다).
- `200` 대신 `000`이면: Aside가 일하는 동안 이 노트북의 `127.0.0.1:8000`이 거부되는 일이 있다(배포는 `.env`의 연결기 주소를 먼저 본다). 잠시 뒤 다시 해 본다.
- **작업 정보가 안 나오고 오류가 나오면 그 출력을 꼭 보여 준다.** 써봄 연결기 재시작은 `schtasks`로 작업을 끝내고 켜는데, 러너에서 `schtasks`가 되는지는 아직 실제로 본 적이 없다(루다는 `taskkill`만 썼다).

### 10-6. 그다음

- 워크플로 넣기·첫 배포 순서: `ci-cd/templates/blog-auto/README.md`(써봄 메인 세션, "첫 배포 순서").
- 배포 기록: blog-auto → Actions → Deploy 실행 → "배포" 단계, 실행 요약(Summary)의 "sseobom 배포" 표.
- 써봄 배포가 하는 일: 진행 중 Aside·워커 작업을 최대 70분 기다림 → DB 변경이 들어오면 `D:\prod\backups`에 덤프 → 받기 → 앱 코드가 바뀌었으면 빌드 → 응답 확인 → 연결기 코드가 바뀌었으면 작업 `blog-auto 체험단 연결기`를 끝내고 켬(루다 연결기는 안 건드림).
- 두 앱 배포가 같은 때 겹치면 `deploy.sh`가 노트북 잠금(`/tmp/oldcozy-laptop-deploy.lock`)으로 하나씩 돌린다.
- 멈추기·지우기는 8번과 같다(폴더만 `sseobom`).
