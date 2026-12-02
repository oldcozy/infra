# watchdog 하나로 (루다 + 써봄)

`wsl --shutdown`은 루다·써봄을 함께 끊는다. 그래서 **이 watchdog 한 곳에서만** 판단한다.
써봄 `scripts/server/watchdog.ps1`(작업 "WSL 시작", 5분마다)의 동작을 그대로 가져오고 루다(8100, "import-auto 연결기")를 더했다. 써봄 저장소는 고치지 않는다.

## 파일
| 파일 | 하는 일 | 주기 |
|---|---|---|
| `watchdog.cmd` | WSL 굳음·앱 health → 컨테이너 다시 띄움 / WSL 다시 켬, `watchdog.prom` | 1분 ("infra watchdog") |
| `wsl-bg.cmd` | `wsl.exe`를 뒤에서 돌려, 굳어도 watchdog이 기다리다 포기할 수 있게 하는 도우미 | watchdog이 부름 |
| `busy-count.sh` | 진행 중 Aside·워커 작업 수(루다 `jobs.status='running'`, 써봄 `python -m app.ops busy` → 없으면 SQL) | watchdog·배포가 부름(WSL, root) |
| `agents-memory.ps1` | `memory.log` 한 줄, 연결기 꺼져 있으면 켬, `agents.prom` | 5분 ("infra 메모리·연결기") |

중요한 부분(WSL 살리기)은 cmd + `curl.exe`로 썼다(노트북 PowerShell이 잘 안 켜질 때도 돌게). 프로세스 명령줄·메모리를 읽는 부분만 PowerShell로 나눴다. 이쪽이 실패해도 WSL 살리기에는 영향이 없다.

## 규칙 (1분마다)
1. **배포 중이면 쉼**: `C:\ProgramData\infra-deploy\deploying` 파일이 있으면 다시 켜기를 하지 않는다(연속 실패 수도 0으로). 배포는 1분마다 이 파일 시각을 새로 고치므로, 배포가 30분 넘게 걸려도 살아 있으면 계속 쉰다. 파일 시각(LastWriteTime)이 **30분 넘게 그대로**인 표시(배포가 죽고 남은 것)만 무시하고 감시한다(로그에 남김). cmd는 날짜 계산이 어려워서, 1분마다 볼 때 시각 글자가 지난번과 같으면 1씩 세어 30이 되면 무시한다(언어·날짜 형식과 상관없음).
2. **WSL 굳음**: `wsl -d Ubuntu --exec /bin/true`가 60초 안에 안 끝나면 → `wsl --shutdown` → 10초 → 다시 켬. 굳은 WSL 안의 DB는 못 읽으므로 이때는 진행 중 작업을 기다리지 않는다(써봄 watchdog과 같음). 다시 켠 뒤 5분은 'WSL 응답 없음'으로 또 다시 켜지 않는다(켜지는 중일 수 있음). WSL이 꺼져 있으면 이 확인이 WSL을 켠다(옛 "WSL 시작" 작업 몫).
3. **앱 health**(Windows에서, 연결기가 실제로 쓰는 길): 연속 실패를 분으로 센다.
   - 루다: `127.0.0.1:8100/api/health` 하나(루다 연결기가 쓰는 길. 12-01 장애가 이 길에서 났다).
   - 써봄: **Tailscale 주소 `100.118.184.104:8000/health`를 먼저, 안 되면 `127.0.0.1:8000/health`. 둘 중 하나라도 200이면 정상**(실패로 세지 않음). 써봄 연결기는 Tailscale 주소를 쓴다. 이 노트북은 Aside가 일하는 동안 `127.0.0.1:8000`이 거부·끊김된 기록이 있어서(11-19: 루프백 25번 중 0번, 같은 시각 Tailscale 주소 25번 성공), 127.0.0.1만 보면 멀쩡한 써봄 때문에 WSL을 끌 수 있다(12-02에 고침). 첫째가 실패하고 둘째만 응답하면 로그에 한 줄(바뀔 때만).
   - 주소는 `config.cmd`의 `<앱>_HEALTH`(첫째), `<앱>_HEALTH_ALT`(둘째, 비면 하나만), `<앱>_HEALTH_WSL`(WSL 안 확인용).
   - **3분**(주소가 둘이면 둘 다 실패): WSL 안에서 그 앱의 `127.0.0.1` 포트(`_HEALTH_WSL`)를 불러 본다(Tailscale 주소는 WSL 안에서 닿는지 알 수 없어서 따로 둠).
     - WSL 안에서는 200 → 앱은 살아 있고 Windows 쪽 중계(virtioproxy)만 꼬인 것(2026-12-01 장애). 컨테이너를 다시 띄워도 안 풀리므로 **WSL 다시 켜기**로 간다.
     - WSL 안에서도 실패 → 그 앱만 `docker compose up -d` + `docker compose restart backend`.
   - **12분**: 그래도 안 되면 **WSL 다시 켜기**.
4. **WSL 다시 켜기 전 진행 중 작업 기다림**: `busy-count.sh`로 루다·써봄의 진행 중 작업 수를 센다. 써봄은 앱 명령 `docker compose exec -T backend python -m app.ops busy`(안 되면 `worker`)의 숫자 줄을 먼저 쓰고, 그 명령이 없는 옛 버전이면 SQL로 센다(`trial_executions`는 `starting`·`running`). 1개 이상이면 기다린다(1분마다 다시 셈, 최대 30분). 30분이 지나도 안 끝나면 다시 켜고 로그에 남긴다. 숫자를 못 읽은 앱(-1: 컨테이너 꺼짐·표 바뀜)은 0으로 본다(써봄 deploy.ps1과 같음).
5. 기록: `watchdog.prom`(그라파나 "watchdog" 줄), `%LOCALAPPDATA%\infra-watchdog\watchdog.log`(일이 있을 때만 한 줄).

5분마다(`agents-memory.ps1`):
- `memory.log`에 써봄 watchdog과 **같은 형식**의 메모리 한 줄(커밋 90% 넘으면 `watchdog.log`에도, 1시간에 한 번).
- 연결기: 써봄 "blog-auto 체험단 연결기"는 작업 상태가 Running이 아니면 켬(써봄 watchdog과 같음). 루다 "import-auto 연결기"는 작업이 창을 띄우고 바로 끝나서 상태로 알 수 없으므로, `run_agent.cmd` 루프나 `python scripts\agent.py serve` 프로세스가 없을 때만 켠다. 배포 중 표시가 있으면 건드리지 않는다.

기준 분·경로는 `..\config.cmd`.

## 써봄 watchdog과 달라진 점
| | 써봄 watchdog.ps1 | 이 watchdog |
|---|---|---|
| 주기 | 5분 | 1분(health·WSL), 5분(메모리·연결기) |
| 앱 | 써봄 8000 | 루다 8100 + 써봄 8000 |
| health 주소 | `100.118.184.104:8000`(Tailscale IP) | 써봄: 같은 Tailscale 주소 먼저 + `127.0.0.1:8000`(하나라도 200이면 정상). 루다: `127.0.0.1:8100`(연결기가 쓰는 길. 12-01 장애가 이 길에서만 보였음) |
| 3분 실패 | 컨테이너 다시 띄움 | WSL 안에서(127.0.0.1 포트) 확인 → 중계 꼬임이면 WSL 다시 켬, 아니면 컨테이너 다시 띄움 |
| 진행 중 작업 수 | deploy.ps1 안의 SQL(옛) → `app.ops busy`(새) | `app.ops busy` 먼저, 없으면 SQL |
| WSL 다시 켜기 전 | 바로 | 진행 중 작업 기다림(최대 30분), 배포 중이면 쉼 |
| 기록 위치 | `%LOCALAPPDATA%\blog-auto\` | `%LOCALAPPDATA%\infra-watchdog\` |

## 옮기는 순서 (사용자, 보통 cmd)
써봄 저장소 파일은 고치지 않는다. 작업 스케줄러만 바꾼다.
1. 옛 작업이 무엇을 하는지 본다:
   ```
   schtasks /query /tn "WSL 시작" /v /fo list
   ```
   "실행할 작업(Task To Run)"에 `watchdog.ps1`이 있는지, 반복(5분)인지 확인한다. 다른 작업에서 `watchdog.ps1`을 부르는 게 있는지도 본다:
   ```
   schtasks /query /v /fo csv | findstr /i "watchdog.ps1"
   ```
2. 옛 watchdog을 끈다(지우지 않음, 되돌릴 수 있게):
   ```
   schtasks /change /tn "WSL 시작" /disable
   ```
   ("WSL 시작"이 로그인 때 WSL을 켜던 일은 새 watchdog이 1분 안에 대신한다.)
3. `laptop\README.md` 4단계(`install-tasks.cmd`)로 새 작업을 등록하고 한 번씩 돌린다.
4. 하루쯤 지켜본다: 그라파나 "watchdog" 줄, `%LOCALAPPDATA%\infra-watchdog\watchdog.log`, `memory.log`가 5분마다 늘어나는지.
5. 써봄 메인 세션에 알린다: "watchdog은 infra로 옮겼고 '`WSL 시작`' 작업은 꺼 둠. 써봄 문서(SERVER_SETUP)의 watchdog 설명을 infra `laptop/watchdog`로 바꿔 달라." (써봄 쪽 문서 수정은 써봄 메인이 한다.)

## 되돌리기
```
schtasks /change /tn "infra watchdog" /disable
schtasks /change /tn "WSL 시작" /enable
```
(`infra 메모리·연결기`도 끄려면 같은 방법. 옛 watchdog이 메모리·연결기를 다시 맡는다.)

## 배포(cicd)와의 약속
- 배포(`ci-cd/deploy.sh`)는 **받기(git) 직전부터** `/mnt/c/ProgramData/infra-deploy/deploying` 파일을 만들고, 배포 중 **1분마다 파일 시각을 새로 고치며**, 끝·실패·취소 때 지운다. 있는 동안 watchdog은 컨테이너·WSL을 다시 띄우지 않고, 연결기도 켜지 않는다(`agents-memory.ps1`도 같은 기준).
- 파일 시각이 30분 넘게 새로 고쳐지지 않은 표시만 watchdog이 무시한다(배포가 죽고 남은 것). 30분 넘게 걸리는 배포도 살아 있으면 계속 쉰다.
- 진행 중 작업 수는 `laptop/watchdog/busy-count.sh <루다 폴더> <써봄 폴더>`(출력 "루다 써봄", 못 읽으면 -1)를 같이 쓴다. 앱의 표 이름이 바뀌면 이 파일 하나만 고친다(써봄은 `app.ops busy`가 들어간 뒤로는 써봄 쪽에서 관리).
- `wsl --shutdown`은 deploy.sh가 하지 않는다(여기서만).

## 이 PC에서 해 본 시험 (실제 노트북 아님)
가짜 `wsl`(`WSL_EXE`를 시험용 cmd로 바꿈)과 로컬 HTTP 서버로 돌려 봄:
중계 꼬임 3분 → 진행 중 작업 1개라 기다림 → 0개 되자 WSL 다시 켬 / 배포 표시 있으면 쉼 / 긴 배포(40분 동안 1분마다 시각 새로 고침)는 40회 모두 쉼, 시각이 그대로인 표시는 30회째부터 무시, 다시 새로 고치면 다시 쉼 / WSL 안에서도 실패면 컨테이너 다시 띄움 / WSL이 60초 굳으면 다시 켬, 5분 안에 또 굳으면 지켜보기만.
2026-12-02 고친 뒤 다시 돌림(같은 방법, 주소 셋을 로컬 포트로 바꿈):
써봄 둘째(127.0.0.1 흉내)만 실패·첫째 200 → 5회 모두 실패 0, WSL 안 확인·다시 띄우기·`wsl --shutdown` 없음 / 첫째만 실패·둘째 200 → 같음(로그 한 줄만) / 써봄 둘 다 실패 + WSL 안 200 → 3분에 중계 꼬임, 작업 1개라 기다림, 0개 되자 WSL 다시 켬(WSL 안 확인 주소는 `127.0.0.1:8000`) / 둘 다 실패 + WSL 안도 실패 → 3분에 컨테이너, 12분에 WSL / 루다는 전과 같음(주소 하나, 3분 중계 꼬임 → WSL, 앱 죽음 → 컨테이너) / 배포 표시 있으면 쉼 / WSL 60초 굳음 → 다시 켬, 5분 안 또 굳으면 지켜봄.
`busy-count.sh`(가짜 docker): ops 숫자 줄 있음 → 그 숫자 / backend 실패 → worker 숫자 / ops 없음 → SQL 숫자 / 다 실패 → -1.
실제 노트북: 2026-12-02 사용자가 옮기는 순서 1~3을 했고 첫 결과가 정상이었다(안쪽 확인 200 둘, `laptop_watchdog_wsl_ok 1`, 연결기 둘 다 켜짐). 다시 띄우기·WSL 다시 켜기가 실제로 일어나는 경우는 아직 못 봤다. 12-02에 고친 것(써봄 주소 둘, `app.ops busy`)은 실제 노트북에서 아직 확인 안 함.
