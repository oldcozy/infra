# 서버 노트북 WSL에 GitHub 자체 러너 설치 (2026-12-01)

배포(CD)는 서버 노트북 **WSL Ubuntu 안의 GitHub 자체 러너**가 한다. 러너가 GitHub에 먼저 붙어서 일을 기다리므로
노트북에 인터넷 쪽 문을 열 필요가 없다. GitHub 개인 계정이라 러너는 **저장소마다 하나씩** 등록한다(같은 방식).

| 앱 | 저장소 | 러너 폴더(WSL) | 이름·라벨 | 운영 폴더 |
|---|---|---|---|---|
| 루다 | `oldcozy/import-auto` | `~/actions-runner/ruda` | `ruda-laptop` | `/mnt/d/prod/ruda` |
| 써봄(10번) | `oldcozy/blog-auto` | `~/actions-runner/sseobom` | `sseobom-laptop` | `/mnt/d/prod/app` |
| infra(11번) | `oldcozy/infra` | `~/actions-runner/infra` | `infra-laptop` | `/mnt/d/prod/infra` |
| My GPT(12번) | `oldcozy/my-gpt` | `~/actions-runner/mygpt` | `mygpt-laptop` | `/mnt/d/prod/my-gpt` |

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
   - 파일 이름이 나오면 그것을 푼다(러너는 스스로 새 버전으로 올린다). 노트북에 남아 있는 이름은 `runner.tar.gz`다
     (2026-12-02 확인. 예전에 적어 둔 `actions-runner-linux-x64-*.tar.gz`로는 못 찾았다). 다른 이름이 나오면 그 이름으로 바꿔 넣는다:
     ```
     wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/sseobom && tar xzf ~/actions-runner/ruda/runner.tar.gz && ls config.sh"
     ```
   - `No such file`이면 화면 **Download** 칸의 `curl -o ...` 줄을 그대로 넣어 받는다(`<화면의 curl 줄>` 자리에):
     ```
     wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/sseobom && <화면의 curl 줄> && tar xzf ./*.tar.gz && ls config.sh"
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

## 11. infra 러너 등록 (2026-12-03, 써봄에서 실제로 된 10번 명령을 infra 이름으로 바꾼 것)

infra 저장소 자신도 자동으로 받는다: main에 push → CI(GitHub 서버) → 통과하면 이 러너가 노트북의 `D:\prod\infra`를 그 커밋으로 맞춘다
(사용자가 `git pull` 안 해도 됨). **파일을 받아 오는 것까지만** 한다. 설치·작업 스케줄러·systemd는 건드리지 않고,
`install-tasks.cmd`·`install-exporter.cmd`·`oci-retry/install.sh`가 바뀌면 실행 요약에 "다시 돌려 주세요"라고 알리기만 한다.

러너 한 벌 더: 폴더 `~/actions-runner/infra`, 이름·라벨 `infra-laptop`, 운영 폴더 `/mnt/d/prod/infra`.
아래는 전부 **노트북 cmd에 한 줄씩** 붙여 넣는다(PowerShell 아님). **infra 것으로는 아직 실제로 안 돌려 봤다.** 다르게 나오면 그 출력을 보여 준다.

비밀값은 필요 없다(러너가 자기 저장소를 기본 토큰으로 받고, 운영 폴더는 러너가 받은 로컬 폴더에서 가져온다. `INFRA_READ_TOKEN`과 무관).

### 11-0. 순서 (처음 한 번)
1. 워크플로(`.github/workflows/ci.yml`·`deploy.yml`)가 든 커밋을 main에 push → Actions에서 **CI**가 초록인지 본다.
   이때 Deploy는 "건너뜀"으로 끝난다(변수 `INFRA_CD_ENABLED`가 아직 없어서. 러너를 기다리며 줄 서지 않는다).
2. 아래 11-1~11-5로 러너를 등록한다.
3. Actions → **Deploy** → **Run workflow** → `dry_run` 체크 → Run. 기록에 "지금: … 받을 것: …"과 "(dry-run)"이 나오고 초록이면 된다.
4. 같은 화면에서 `dry_run` 없이 Run → "빨리 감기" 또는 "새 커밋 없음"이 나오면 된다.
5. 자동 켜기: `https://github.com/oldcozy/infra/settings/variables/actions` → **New repository variable** → 이름 `INFRA_CD_ENABLED`, 값 `1`.
   이제부터 main에 push하면 CI 통과 뒤 자동으로 받는다.

### 11-1. 운영 폴더를 WSL git으로 읽을 수 있는지

```
wsl -d Ubuntu --exec git config --global --add safe.directory /mnt/d/prod/infra
```
```
wsl -d Ubuntu --cd /mnt/d/prod/infra --exec git status --short --branch
```

- 둘째 줄은 `## main...origin/main` **한 줄만** 나와야 한다(뒤에 `[behind N]`이 붙는 것은 괜찮다).
  - 파일 이름이 나오면(커밋 안 된 변경) 받기가 "아무것도 하지 않고 실패"한다. 아무것도 고치지 말고 그 출력을 보여 준다.
  - `??`로 시작하는 줄(추적 안 하는 파일, 예: `laptop/config.local.cmd`)은 괜찮다. 받기는 그런 파일을 건드리지 않는다.
  - `## main`이 아니면(다른 브랜치) 받기가 실패한다.
- 이 PC에서 해 본 것(12-03): Windows git으로 받은 폴더(`core.autocrlf=true`, `core.filemode=false`)를 WSL git으로 읽어도 깨끗했고,
  WSL git으로 받은 뒤 Windows git으로 봐도 깨끗했다(`.gitattributes`가 줄바꿈을 정해 줘서). 실제 노트북에서는 위 둘째 줄로 확인한다.

### 11-2. 러너 받기

1. `https://github.com/oldcozy/infra/settings/actions/runners/new` 열기 → **Linux**, **x64**. 이 화면은 토큰 때문에 계속 열어 둔다.
2. 폴더 만들기:
   ```
   wsl -d Ubuntu --exec sh -c "mkdir -p ~/actions-runner/infra"
   ```
3. 루다 때 받은 묶음 파일(`runner.tar.gz`)을 푼다:
   ```
   wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/infra && tar xzf ~/actions-runner/ruda/runner.tar.gz && ls config.sh"
   ```
   - `No such file`이면 이름을 본다: `wsl -d Ubuntu --exec sh -c "ls ~/actions-runner/ruda/*.tar.gz ~/actions-runner/sseobom/*.tar.gz"` → 나온 이름으로 바꿔 넣는다.
   - 아무것도 없으면 화면 **Download** 칸의 `curl -o ...` 줄을 그대로 넣어 받는다:
     ```
     wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/infra && <화면의 curl 줄> && tar xzf ./*.tar.gz && ls config.sh"
     ```
   끝에 `config.sh`가 나오면 된다.

### 11-3. 등록 (토큰은 화면 **Configure** 칸의 `--token` 뒤 값을 직접 붙여 넣는다. 채팅·문서에 넣지 않는다)

```
wsl -d Ubuntu --cd /home/young/actions-runner/infra --exec ./config.sh --unattended --url https://github.com/oldcozy/infra --token <토큰> --name infra-laptop --labels infra-laptop --work _work --replace
```

- `Runner successfully added`·`Settings Saved`가 나오면 된다. 토큰은 1시간 뒤 못 쓴다(다시 받으면 됨).

### 11-4. 서비스로 등록 (WSL이 다시 켜져도 러너가 뜨게)

```
wsl -d Ubuntu -u root --cd /home/young/actions-runner/infra -- sh -c "./svc.sh install young && ./svc.sh start"
```
```
wsl -d Ubuntu -u root --cd /home/young/actions-runner/infra --exec ./svc.sh status
```
```
wsl -d Ubuntu --exec systemctl is-enabled actions.runner.oldcozy-infra.infra-laptop.service
```

- 둘째 줄에 `active (running)`, 셋째 줄에 `enabled`가 나오면 된다.
- GitHub 화면 Settings → Actions → Runners에 `infra-laptop`이 **Idle**(초록)로 보이면 된다.

### 11-5. 서비스 조건에서 운영 폴더·표시 폴더를 쓸 수 있는지 (읽기만 하는 확인)

```
wsl -d Ubuntu -u root --exec systemd-run --uid=young --pipe --wait sh -c "cd /mnt/d/prod/infra && git status --short --branch | head -n 3; test -w .git && echo git-OK; test -w /mnt/c/ProgramData/infra-deploy && echo flag-OK; ls -l /mnt/c/ProgramData/infra-metrics/inside.prom /mnt/c/ProgramData/infra-metrics/watchdog.prom"
```

- `## main...`, `git-OK`, `flag-OK`, 그리고 `.prom` 두 파일(시각이 방금)이 나오면 된다.
- `dubious ownership`이 나오면 11-1 첫 줄이 안 먹은 것이다(그 출력을 보여 준다).
- `flag-OK`가 안 나오면 watchdog 멈춤 표시를 못 세운다(받기는 경고만 하고 계속한다).

### 11-6. 받기가 하는 일 (`ci-cd/infra-sync.sh`)

1. 운영 폴더가 `main`이고 커밋 안 된 변경이 없는지 본다. 있으면 **아무것도 하지 않고 실패**. 노트북에만 있는 커밋이 있어도 실패.
2. 바뀐 파일을 센다. 1분마다 도는 배치 파일(`laptop/**/*.cmd`)이 바뀌면:
   watchdog 멈춤 표시 `C:\ProgramData\infra-deploy\watchdog.pause`를 세우고 → 감시 스크립트의 이번 회차가 끝나길 기다렸다가
   (`inside.prom`·`watchdog.prom`이 방금 새로 쓰인 순간 + 10초, 최대 150초) → 받고 → 표시를 지운다(실패·취소여도).
   사용자가 먼저 세워 둔 멈춤 표시는 건드리지 않는다. 그 밖의 파일만 바뀌었으면 바로 받는다.
3. 러너가 받은 폴더에서 가져와 빨리 감기(`git merge --ff-only`). GitHub에 다시 접속하지 않는다.
4. 실행 요약(Actions → Deploy 실행 → Summary): 어느 커밋에서 어느 커밋으로, 바뀐 파일, **다시 돌려야 하는 파일과 그 명령**, 되돌리는 법.

- 루다·써봄 배포와 겹쳐도 된다(앱 배포는 자기 러너 폴더의 infra 사본을 쓰고 `D:\prod\infra`를 읽지 않는다). 그래서 앱 배포 잠금은 같이 쓰지 않는다.
- 커밋 제목에 `[skip ci]`가 있으면 CI가 안 돌고, 그러면 받기도 안 돈다(필요하면 Run workflow로).
- 러너가 꺼져 있으면(노트북·WSL 꺼짐) Deploy는 10분 기다리다 "취소됨"으로 끝난다. 켜진 뒤 Run workflow로 다시 돌리거나, 다음 push 때 같이 받아진다.

### 11-7. 되돌리기

받을 때마다 실행 요약 끝에 "되돌리기" 줄이 나온다(직전 커밋 번호 포함).

- **Actions에서(권장)**: Deploy → Run workflow → `rollback_to`에 그 커밋 번호 → Run. 먼저 `dry_run`을 같이 체크해 보면 무엇이 빠지는지 볼 수 있다.
- **노트북에서 급할 때(한 줄, 직전 커밋으로)**:
  ```
  wsl -d Ubuntu --cd /mnt/d/prod/infra --exec git reset --keep refs/infra-deploy/prev
  ```
  (받을 때마다 직전 커밋을 이 이름으로 적어 둔다. 이 한 줄은 watchdog이 도는 틈을 고르지 않으므로 `.cmd`가 바뀌는 되돌리기는 Actions 쪽이 안전하다.)
- 되돌린 뒤에도 main에는 그 커밋이 남아 있다. **다음 push가 CI를 통과하면 다시 main 끝으로 맞춰진다.** 계속 빼 두려면
  개발 PC에서 `git revert`로 되돌리는 커밋을 만들어 push하거나, 변수 `INFRA_CD_ENABLED`를 지워 자동 받기를 꺼 둔다.
- 되돌려도 이미 돌린 설치(작업 스케줄러·systemd 유닛)는 그대로다. 요약의 "다시 돌려야 하는 파일"을 보고 필요하면 다시 돌린다.

### 11-8. 멈추기

- 자동 받기만 끄기: 변수 `INFRA_CD_ENABLED` 지우기(또는 값을 `0`으로). 수동 Run workflow는 그대로 된다.
- 러너 멈추기·지우기: 8번과 같다(폴더만 `infra`). 손으로 받기는 예전처럼 `cd /d D:\prod\infra && git pull`.

## 12. My GPT 올리기: 운영 폴더·러너 등록 (2026-12-03, 써봄 10번·infra 11번에서 실제로 된 명령을 My GPT 이름으로 바꾼 것)

새 앱 My GPT(`oldcozy/my-gpt`, 비공개)를 루다·써봄과 같은 방식으로 자동 배포한다. 컨테이너 하나(`my-gpt`), `127.0.0.1:8200`.
러너 한 벌 더: 폴더 `~/actions-runner/mygpt`, 이름·라벨 `mygpt-laptop`, 운영 폴더 `D:\prod\my-gpt`(WSL `/mnt/d/prod/my-gpt`).
아래는 전부 **노트북 cmd에 한 줄씩** 붙여 넣는다(PowerShell 아님). **My GPT 것으로는 아직 실제로 안 돌려 봤다.** 다르게 나오면 그 출력을 보여 준다.

- **첫 빌드는 손으로 하지 않는다.** 12-8에서 Deploy 워크플로가 한다(디스크 여유를 보고, 다른 앱 배포와 겹치지 않게 노트북 잠금을 탄다).
- **바깥 공개(Cloudflare 터널·Access)는 여기서 하지 않는다.** `.env`의 `COMPOSE_PROFILES`·`CLOUDFLARE_TUNNEL_TOKEN` 줄은 그대로(주석) 둔다.

### 12-0. GitHub 화면 (먼저)
1. `https://github.com/oldcozy/my-gpt/settings/actions` → **Fork pull request workflows from outside collaborators** → **Require approval for all external contributors** → Save
   (비공개 저장소라 이 칸이 안 보일 수 있다. 안 보이면 넘어간다.)
2. 같은 화면 **Workflow permissions** → **Read repository contents and packages permissions** → Save
3. `https://github.com/oldcozy/my-gpt/settings/secrets/actions` → **New repository secret** → 이름 `INFRA_READ_TOKEN`.
   값은 `oldcozy/infra`만 읽는 토큰(Contents: Read-only, 9번). 써봄 때 만든 토큰 값을 갖고 있으면 같은 값을 넣어도 되고,
   없으면 새로 만든다(GitHub → Settings → Developer settings → Fine-grained tokens → 저장소 `oldcozy/infra`만, Contents: Read-only).
   값은 화면에 직접 넣는다. 채팅·문서에 넣지 않는다.

### 12-1. 운영 폴더 받기

```
git clone https://github.com/oldcozy/my-gpt.git D:\prod\my-gpt
```

- 비공개 저장소라 GitHub 로그인 창이 뜰 수 있다(브라우저로 로그인). 이미 로그인돼 있으면 그냥 받아진다.
- `D:\prod\my-gpt`가 이미 있으면 받지 말고 그 출력을 보여 준다(지우지 않는다).

```
wsl -d Ubuntu --exec git config --global --add safe.directory /mnt/d/prod/my-gpt
```
```
wsl -d Ubuntu --cd /mnt/d/prod/my-gpt --exec git status --short --branch
```

- 마지막 줄은 `## main...origin/main` **한 줄만** 나와야 한다. 파일 이름이 나오면 아무것도 고치지 말고 그 출력을 보여 준다.
- WSL에서 `git fetch`·`git pull`은 **안 되는 것이 정상**이다(비공개인데 WSL git에는 로그인이 없다). 배포는 러너가 받아 둔 폴더에서
  가져오므로 필요 없다. 손으로 받을 일이 있으면 cmd에서 `git -C D:\prod\my-gpt pull --ff-only`(Windows git).

### 12-2. `.env` 만들기

```
copy D:\prod\my-gpt\.env.server.example D:\prod\my-gpt\.env
```
```
findstr /B COMPOSE_FILE D:\prod\my-gpt\.env
```

- 둘째 줄에 `COMPOSE_FILE=compose.yml:compose.server.yml`이 나오면 된다(이 줄이 없으면 배포가 빌드 전에 멈춘다).
- 값 고치기는 `notepad D:\prod\my-gpt\.env`. 지금은 고칠 것이 없다. 단, 바깥 공개 전에 노트북에서 `http://127.0.0.1:8200`으로
  로그인해 보려면 `MYGPT_COOKIE_SECURE`를 어떻게 둘지 my-gpt 세션의 답을 따른다(`ci-cd/templates/my-gpt/README.md` "my-gpt에서 확인·고칠 것").
- `.env`는 저장소에 올라가지 않는 파일이다. 내용을 채팅에 붙여 넣지 않는다.

### 12-3. 첫 빌드 전 디스크·메모리 여유 확인

```
wsl -d Ubuntu --exec df -h / /mnt/c /mnt/d
```
```
wsl -d Ubuntu --exec free -m
```
```
wsl -d Ubuntu --exec docker system df
```

- 첫 줄의 **Avail**이 `/` 10G, `/mnt/c` 10G, `/mnt/d` 20G보다 많아야 한다. 모자라면 배포가 "디스크 여유가 모자라요"로 멈춘다
  (아무것도 안 바뀐다). My GPT 이미지는 약 650MB이고, 빌드 중에는 node 이미지·캐시로 더 쓴다(어림 1~2GB, 노트북에서 잰 값은 아직 없다).
- 둘째 줄 `available`이 1000(MB)보다 적으면 그 출력을 보여 준다(My GPT는 쉴 때 50~65MB, 한도 512MB).
- 셋째 줄은 참고용이다(Docker가 쓰는 공간). **아무것도 지우지 않는다**(`prune`은 사용자가 정한 뒤에만).

### 12-4. 러너 받기

1. `https://github.com/oldcozy/my-gpt/settings/actions/runners/new` 열기 → **Linux**, **x64**. 이 화면은 토큰 때문에 계속 열어 둔다.
2. 폴더 만들기:
   ```
   wsl -d Ubuntu --exec sh -c "mkdir -p ~/actions-runner/mygpt"
   ```
3. 루다 때 받은 묶음 파일(`runner.tar.gz`)을 푼다:
   ```
   wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/mygpt && tar xzf ~/actions-runner/ruda/runner.tar.gz && ls config.sh"
   ```
   - `No such file`이면 이름을 본다: `wsl -d Ubuntu --exec sh -c "ls ~/actions-runner/*/*.tar.gz"` → 나온 이름으로 바꿔 넣는다.
   - 아무것도 없으면 화면 **Download** 칸의 `curl -o ...` 줄을 그대로 넣어 받는다:
     ```
     wsl -d Ubuntu --exec sh -c "cd ~/actions-runner/mygpt && <화면의 curl 줄> && tar xzf ./*.tar.gz && ls config.sh"
     ```
   끝에 `config.sh`가 나오면 된다.

### 12-5. 등록 (토큰은 화면 **Configure** 칸의 `--token` 뒤 값을 직접 붙여 넣는다. 채팅·문서에 넣지 않는다)

```
wsl -d Ubuntu --cd /home/young/actions-runner/mygpt --exec ./config.sh --unattended --url https://github.com/oldcozy/my-gpt --token <토큰> --name mygpt-laptop --labels mygpt-laptop --work _work --replace
```

- `Runner successfully added`·`Settings Saved`가 나오면 된다. 토큰은 1시간 뒤 못 쓴다(다시 받으면 됨).

### 12-6. 서비스로 등록 (WSL이 다시 켜져도 러너가 뜨게)

```
wsl -d Ubuntu -u root --cd /home/young/actions-runner/mygpt -- sh -c "./svc.sh install young && ./svc.sh start"
```
```
wsl -d Ubuntu -u root --cd /home/young/actions-runner/mygpt --exec ./svc.sh status
```
```
wsl -d Ubuntu --exec systemctl is-enabled actions.runner.oldcozy-my-gpt.mygpt-laptop.service
```

- 둘째 줄에 `active (running)`, 셋째 줄에 `enabled`가 나오면 된다.
  셋째 줄이 `not-found`면 서비스 이름이 다른 것이다: `wsl -d Ubuntu --exec sh -c "systemctl list-unit-files | grep actions.runner"`로 본다.
- GitHub 화면 Settings → Actions → Runners에 `mygpt-laptop`이 **Idle**(초록)로 보이면 된다.

### 12-7. 서비스 조건에서 운영 폴더·docker·Windows 명령이 되는지 (읽기만 하는 확인)

```
wsl -d Ubuntu -u root --exec systemd-run --uid=young --pipe --wait sh -c "PATH=$(cat /home/young/actions-runner/mygpt/.path); export PATH; WSL_INTEROP=$(ls -t /run/WSL/*_interop | head -n 1); export WSL_INTEROP; cd /mnt/d/prod/my-gpt && git status --short --branch | head -n 3; test -w .git && echo git-OK; grep -c ^COMPOSE_FILE= .env; docker compose config --services; cmd.exe /c ver"
```

- `## main...origin/main`, `git-OK`, `1`, `my-gpt`(한 줄만. `cloudflared`가 같이 나오면 `.env`에 터널 프로필이 켜진 것이니 알려 준다),
  `Microsoft Windows [Version ...]`이 나오면 된다. 아무것도 켜거나 바꾸지 않는다.
- `dubious ownership`이 나오면 12-1의 `safe.directory` 줄이 안 먹은 것이다(그 출력을 보여 준다).

### 12-8. 첫 배포 (첫 빌드)

1. infra 메인에게: 이 문서가 든 infra 브랜치가 `main`에 합쳐져 push됐는지 확인한다(`deploy.sh`의 `DEPLOY_SRC_DIR`이 있어야 받는다).
2. my-gpt 세션에 "워크플로를 push해도 된다"고 알린다. push하면 Actions에서 **CI**(시험 + 이미지 빌드 확인, 3~5분) →
   통과하면 **Deploy**가 자동으로 돈다(시간은 어림). 루다·써봄 배포가 돌고 있으면 끝날 때까지 기다렸다가 시작한다.
3. Deploy 기록의 "배포" 단계에서 볼 것: `성공 기록이 없는 첫 배포(FIRST_FULL)`, `디스크 여유: ...`, `== 빌드: my-gpt`,
   `OK  http://127.0.0.1:8200/health`. 실행 요약(Summary)에 "mygpt 배포" 표가 나온다. 첫 빌드는 어림 5~10분(코덱스·이미지 받기. 노트북에서 잰 값은 아직 없다).
4. 노트북에서 확인:
   ```
   curl.exe -s http://127.0.0.1:8200/health
   ```
   `{"ok":true}`가 나오면 된다.
5. 계정 만들기·코덱스 로그인은 my-gpt `docs/SERVER.md` "처음 한 번"(비밀번호는 물어볼 때 직접 친다).

- 위 순서대로면 첫 자동 Deploy가 곧 첫 빌드다(시험 실행 없이). 먼저 시험(dry-run)을 보고 싶으면 순서를 바꾼다:
  러너 등록(12-5) **전에** my-gpt 세션이 push → Deploy가 러너를 기다리며 줄 서 있으면 Actions에서 그 실행을 **Cancel**
  → 12-4~12-7 러너 등록 → Actions → Deploy → Run workflow에서 `dry_run` 체크 → 초록이면 `dry_run` 없이 다시 Run.
- 실패했을 때·손 배포·백업 의견: `ci-cd/templates/my-gpt/README.md`.
- 멈추기·지우기는 8번과 같다(폴더만 `mygpt`).

## 13. 배포 기록이 그라파나로 간다 (2026-12-08, **실제 노트북·그라파나 확인은 아직**)

`deploy.sh`(루다·써봄·My GPT)와 `infra-sync.sh`(infra)는 끝날 때마다(성공·건너뜀·실패·취소 모두) 결과를 노트북
textfile 폴더 `C:\ProgramData\infra-metrics`(WSL `/mnt/c/ProgramData/infra-metrics`)에 앱마다 파일 하나로 남긴다.
windows_exporter(9182)가 읽고 → OCI Prometheus가 Tailscale로 가져가 → 그라파나에 보인다. 공통 코드는 `ci-cd/deploy-metrics.sh`.
사용자가 따로 할 일은 없다(infra가 `main`에 합쳐지면 다음 배포부터 생긴다. 앱 저장소 워크플로는 그대로).

| 파일 | 쓰는 것 | app 라벨 |
|---|---|---|
| `deploy-ruda.prom` | 루다 Deploy(`deploy.sh`) | `ruda` |
| `deploy-sseobom.prom` | 써봄 Deploy | `sseobom` |
| `deploy-mygpt.prom` | My GPT Deploy | `mygpt` |
| `deploy-infra.prom` | infra Deploy(`infra-sync.sh`) | `infra` |

app 라벨은 워크플로의 `APP_NAME`이고 `inside.prom`의 `laptop_inside_up{app=...}`과 같은 이름이다.

| 지표 | 뜻 |
|---|---|
| `infra_deploy_last_timestamp_seconds{app}` | 마지막 실행이 끝난 시각(유닉스 초). 결과와 상관없이 |
| `infra_deploy_last_success{app}` | 1 = 끝까지 성공(success·skipped), 0 = 실패·취소 |
| `infra_deploy_last_changed{app}` | 1 = 이번 실행이 서버를 바꾸기 시작함(받기·빌드·연결기 재시작), 0 = 안 바꿈. 실패인데 0이면 서버는 그대로 |
| `infra_deploy_last_duration_seconds{app}` | 마지막 실행에 걸린 초(다른 앱 배포·진행 중 작업을 기다린 시간 포함 = Actions에서 보이는 시간) |
| `infra_deploy_last_success_timestamp_seconds{app}` | 마지막으로 **실제로 바꾸고** 성공(result=success)한 시각. 한 번도 없으면 줄 없음 |
| `infra_deploy_info{app,commit}` | 늘 1. `commit` = 끝났을 때 운영 폴더 HEAD 앞 7자리(커밋 번호만, 브랜치·메시지는 넣지 않음) |
| `infra_deploy_total{app,result}` | 누적 횟수(counter). `result` = `success` · `skipped` · `failure` |

- **success**: 받기·빌드·연결기 재시작 중 하나라도 했고 끝까지 성공. **skipped**: 새 커밋도, 지난번에 못 끝낸 일도 없어서
  확인(health)만 하고 성공(다시 돌리기·같은 커밋 두 번 등. infra는 이미 반영됨·더 옛 커밋이 늦게 온 경우).
  **failure**: 실패·취소. 건너뜀을 성공(1)으로 세는 이유: 서버가 받을 커밋 그대로이고 health도 OK라 빨간불을 켤 일이 아니다.
- **DRY_RUN은 남기지 않는다**(미리 보기가 배포로 보이지 않게). 설정이 비어 시작도 못 한 실행(exit 2)도 남기지 않는다(Actions 실패 메일로 본다).
- 누적 횟수는 따로 저장하지 않고 직전 파일의 값을 읽어 1 더한다. 파일을 지우면 0부터 다시 센다(Prometheus `increase()`가 처리).
- **기록을 못 남겨도 배포는 실패하지 않는다**: 폴더가 없거나 못 쓰면 `::warning::배포 기록 폴더가 없거나 못 써요` 한 줄만.
  폴더는 스크립트가 만들지 않는다(`laptop/install-exporter.cmd`가 Users 쓰기 권한과 함께 만든다).
- 쓰는 법: 같은 폴더에 `deploy-<앱>.prom.tmp`로 다 쓴 뒤 `mv`로 바꿔 끼운다(수집기는 `*.prom`만 읽어 반쯤 쓴 파일을 안 읽는다).
  UTF-8(내용은 영문·숫자뿐), BOM 없음, LF. 그 순간 수집기가 파일을 열고 있어 실패하면 1초 간격으로 3번까지 다시.
- 경로 바꾸기: `DEPLOY_METRICS_DIR`(빈 값이면 끔). 시험은 임시 폴더를 쓴다.

**왜 앱마다 파일을 따로 두는가** (windows_exporter 0.32.1 소스 `internal/collector/textfile/textfile.go`의 `Collect`):
여러 `.prom`에 같은 지표 **이름**이 있으면 그대로 모아서 내보낸다. 같은 이름에 **라벨 값까지 같은** 줄(같은 시계열)이 두 파일에
있을 때만 뒤 파일의 그 줄을 버리고 오류를 낸다. 앱별 파일은 app 라벨이 달라 겹칠 일이 없고, 배포끼리 잠금 없이 자기 파일만 바꾼다.
그리고 **HELP 줄을 쓰지 않는다**: 같은 이름인데 HELP 글자가 파일마다 다르면 Prometheus 클라이언트(client_golang 1.25
`registry.go` "has help ... but should have")가 그 지표를 버린다(windows_exporter는 `ContinueOnError`라 나머지는 나옴).
스크립트를 고쳐 HELP를 바꾸면 다른 앱 파일은 다음 배포까지 옛 글자라 어긋나므로, 아예 안 쓰면 수집기가 같은 기본 글자를 붙여 늘 맞는다.
같은 까닭에 TYPE(`gauge`·`counter`)과 라벨 이름도 바꾸지 않는다.

노트북에서 확인(cmd):
```
type C:\ProgramData\infra-metrics\deploy-ruda.prom
curl.exe -s http://127.0.0.1:9182/metrics | findstr "infra_deploy_last_success infra_deploy_info"
```
예시(`deploy-ruda.prom`, 성공 한 번 뒤):
```
# TYPE infra_deploy_last_timestamp_seconds gauge
infra_deploy_last_timestamp_seconds{app="ruda"} 1796712634
# TYPE infra_deploy_last_success gauge
infra_deploy_last_success{app="ruda"} 1
# TYPE infra_deploy_last_changed gauge
infra_deploy_last_changed{app="ruda"} 1
# TYPE infra_deploy_last_duration_seconds gauge
infra_deploy_last_duration_seconds{app="ruda"} 212
# TYPE infra_deploy_last_success_timestamp_seconds gauge
infra_deploy_last_success_timestamp_seconds{app="ruda"} 1796712634
# TYPE infra_deploy_info gauge
infra_deploy_info{app="ruda",commit="dfc122a"} 1
# TYPE infra_deploy_total counter
infra_deploy_total{app="ruda",result="success"} 1
infra_deploy_total{app="ruda",result="skipped"} 0
infra_deploy_total{app="ruda",result="failure"} 0
```
- 이 파일들은 배포 때만 새로 쓰인다. 그라파나 "기록이 몇 분 전 것인지"(`windows_textfile_mtime_seconds`)에는 오래된 것처럼
  보이므로 그 칸은 `file!~"deploy-.*"`로 빼야 한다(대시보드는 메인이 고친다).

## 14. 실행 목록 이름(run-name) (2026-12-10, **실제 GitHub 화면 확인은 아직**)
Actions 목록에서 CI와 배포를 구분하려고 워크플로마다 `run-name`을 넣었다(`name: CI`·`name: Deploy`는 그대로: deploy.yml이 `workflows: ["CI"]`로 본다).
- CI: PR `CI · PR #번호 · 제목`, push는 `run-name`을 공백 한 칸(' ')으로 두어 GitHub 기본 이름(커밋 제목 첫 줄)을 쓴다(커밋 메시지 전체가 한 줄로 붙고 표현식에 첫 줄만 자르는 함수가 없어서; 빈 문자열 ''은 `||`에서 거짓이라 반드시 공백), 그 밖 `CI · 수동 · 브랜치`.
- 배포: CI 뒤 자동은 `배포 · <그 CI 실행 이름>`(push면 `배포 · <커밋 제목>`)(`workflow_run.display_title`), 수동은 `배포 · 수동 · 브랜치`. infra는 `배포(infra-sync)`.
- head_sha 앞 7자는 표현식에 자르는 함수가 없어 넣지 않았다(CI 이름에 이미 커밋 제목이 있음).
- 앱 저장소는 각 앱 메인이 틀(`ci.yml`·`deploy.yml`)을 다시 가져가야 반영된다.

## 15. CI 시간 아끼기 (2026-12-10, **실제 GitHub 확인은 이 PR CI와 합친 뒤 첫 push부터**)
계정이 GitHub Free라 비공개 저장소 Actions는 한 달 2,000분이고, Windows 러너는 2배로 센다. watchdog 시험(Windows, 약 5분 = 10분어치)이
PR CI와 합친 뒤 main push CI에서 두 번 돌던 것을, **바뀐 파일이 그 시험과 관련 있을 때만** 돌린다(`ci.yml` lint 작업의 "watchdog 시험이 있는지").
- 관련 있는 것(= `laptop/watchdog/tests/test_watchdog.py`가 읽거나 돌리는 것): `laptop/**`, `monitor/grafana/dashboards/**`(대시보드 JSON 검사),
  `.gitattributes`(Windows checkout 줄바꿈 → 줄바꿈 검사), `.github/workflows/ci.yml` 자신. 그 밖(`docs/**`·`ci-cd/**`·`monitor/prometheus.yml` 등)만 바뀌면 건너뛴다.
- 비교: PR은 GitHub이 만든 합친 커밋과 첫 부모(base 끝, checkout `fetch-depth: 2`), push는 `github.event.before`와 그 커밋(없으면 그 커밋만 받아 옴).
  **비교 기준을 못 구하면 돌린다**(새 브랜치 첫 push `0000…`, 강제 push로 before가 사라짐, 수동 실행 등). 시험 파일이 경로를 더 읽게 되면 이 목록도 같이 고친다.
- 건너뛴 작업은 "skipped"(GitHub 문서: 건너뛴 작업은 상태를 "Success"로 보고). 다른 작업이 통과하면 CI는 성공이고 Deploy도 그대로 돈다.
- 같은 PR에 새로 push하면 그 PR의 이전 CI는 취소된다(`concurrency`, PR일 때만). main push·수동 실행은 실행마다 다른 그룹이라 취소·대기가 없다
  (같은 그룹이면 `cancel-in-progress: false`여도 기다리던 실행이 새 것에 밀려 취소되므로 브랜치로 묶지 않았다).
