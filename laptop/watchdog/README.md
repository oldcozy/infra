# watchdog 하나로 (루다 + 써봄 + My GPT)

`wsl --shutdown`은 루다·써봄을 함께 끊는다. 그래서 **이 watchdog 한 곳에서만** 판단한다.
써봄 `scripts/server/watchdog.ps1`(작업 "WSL 시작", 5분마다)의 동작을 그대로 가져오고 루다(8100, "import-auto 연결기")를 더했다. 써봄 저장소는 고치지 않는다.

## 파일
| 파일 | 하는 일 | 주기 |
|---|---|---|
| `watchdog.cmd` | WSL 꺼짐·굳음, 앱 health → 컨테이너 다시 띄움 / WSL 켬·다시 켬, `watchdog.prom` | 1분 ("infra watchdog") |
| `host-check.cmd` | 디스크 남은 공간, 연결기 PID, Aside 프로세스 → `host.prom`, `watchdog.log` | watchdog이 끝에서 부름(1분) |
| `wsl-bg.cmd` | `wsl.exe`를 뒤에서 돌려, 굳어도 watchdog이 기다리다 포기할 수 있게 하는 도우미 | watchdog이 부름 |
| `app-up.sh` | 앱 컨테이너 다시 띄우기(`docker compose up -d --no-build` + `restart`). **빌드는 하지 않는다.** 이미지가 없으면 끝 코드 3으로 그만둠 | watchdog이 부름(WSL, root) |
| `busy-count.sh` | 진행 중 Aside·워커 작업 수(루다 `jobs.status='running'`, 써봄 `python -m app.ops busy` → 없으면 SQL) | watchdog·배포가 부름(WSL, root) |
| `outbound-check.sh` | WSL 안에서 바깥 주소 셋에 `curl -4`로 붙어 보고 HTTP 코드를 한 줄로(못 닿으면 000) | watchdog이 부름(WSL, 1분) |
| `heal.sh` | cloudflared·러너만 꼬였을 때 그것만 다시 켬(`docker compose restart cloudflared`, `systemctl restart <러너 서비스>`). 지표·로그 줄을 watchdog에 돌려줌 | watchdog이 부름(WSL, root, 1분) |
| `agents-memory.ps1` | `memory.log` 한 줄, 연결기 꺼져 있으면 켬, 연결기 python 수, `agents.prom` | 5분 ("infra 메모리·연결기") |
| `tests/` | 이 PC에서 돌리는 시험(가짜 `wsl`·`tasklist`, 로컬 HTTP, 가짜 `docker`·`nsenter`·`systemctl`) | 손으로 |

중요한 부분(WSL 살리기)은 cmd + `curl.exe`로 썼다(노트북 PowerShell이 잘 안 켜질 때도 돌게). 프로세스 명령줄·메모리를 읽는 부분만 PowerShell로 나눴다. 이쪽이 실패해도 WSL 살리기에는 영향이 없다.
`host-check.cmd`는 작업 스케줄러에 따로 등록하지 않는다(파일만 받으면 적용되게 watchdog이 부른다).
**받는 법**: `main`에 push되면 CI를 통과한 뒤 Deploy(`ci-cd/infra-sync.sh`, 노트북 러너)가 `D:\prod\infra`를 저절로 맞춘다(`ci-cd/RUNNER.md` 11번, 러너 등록 뒤). 손으로 받을 때만 `git pull`. 설치 스크립트(`install-*.cmd`)가 바뀌면 Deploy 요약에 "다시 실행해 주세요" 알림이 뜬다. watchdog이 저장·기록을 끝낸 뒤에 부르므로 여기서 실패해도 WSL 살리기는 이미 끝나 있다.

## 손볼 때는 먼저 멈춤 표시 (사용자)
WSL·디스크를 직접 손보는 동안(WSL 디스크 옮기기, `wsl --shutdown`, 디스크 정리 뒤 WSL 켜 보기) watchdog이 끼어들지 않게 한다. 보통 cmd:
```
echo 손보는 중> C:\ProgramData\infra-deploy\watchdog.pause
```
1~2분 뒤 멈췄는지 **꼭 확인**하고 시작한다(이미 돌던 회차가 끝나야 멈춘다):
```
findstr paused C:\ProgramData\infra-metrics\watchdog.prom
```
`laptop_watchdog_paused 1`이면 멈춘 것. 다 손봤으면 지운다:
```
del C:\ProgramData\infra-deploy\watchdog.pause
```
- 있는 동안 watchdog은 **아무것도 하지 않는다**: WSL을 켜지도 끄지도 묻지도 않고, 컨테이너·Aside도 건드리지 않고, 연결기도 켜지 않는다(`agents-memory.ps1`도 같은 파일을 본다). 디스크·연결기 PID·Aside 재기와 지표·로그는 계속한다.
- 저절로 풀리지 않는다(손보는 일이 몇 시간 걸릴 수 있어서). 잊지 않게 `watchdog.log`에 1시간마다 "멈춤 표시가 N분째 있음"을 남긴다.
- **Deploy(infra-sync)도 이 표시를 세운다**: 노트북의 파일을 바꾸는 동안 watchdog이 반쯤 바뀐 파일을 읽지 않게, 받기 전에 같은 파일을 만들고 끝나면 지운다(`ci-cd/infra-sync.sh`). 그래서 `main`에 push한 직후 1~2분은 `laptop_watchdog_paused 1`과 로그 "멈춤 표시 있음 → …없어짐"이 보일 수 있다(정상). 사람이 만든 표시와 겹치지 않게, 손보는 중에는 `main`에 push하지 않는다.
- 12-02에는 `schtasks /change /tn "infra watchdog" /disable`을 안내했지만 적용되지 않은 채 WSL 디스크를 옮겼고, 그사이 watchdog이 `wsl --shutdown`을 했다. 멈춤 표시는 파일 하나라 확인이 쉽다.

## 규칙 (1분마다)
0. **멈춤 표시**(위)가 있으면 아무것도 하지 않는다.
1. **WSL이 켜져 있는지 묻는다**(WSL을 켜지 않는 확인): `wsl -l -q`(등록된 배포판)와 `wsl -l --running -q`(지금 켜진 배포판)를 불러, 등록된 목록에 `Ubuntu`가 보이는데 켜진 목록에 없으면 **꺼짐**, 둘 다 있으면 **켜짐**, 등록된 목록에서도 못 읽으면 **모름**(이때는 예전 규칙대로). 근거:
   - `wsl -d Ubuntu --exec /bin/true`는 꺼진 WSL을 켜 버려서 "꺼짐"을 알 수 없다.
   - `wsl -l -v`의 상태 글자(Running/Stopped)를 읽는 대신 **배포판 이름이 켜진 목록에 있는지**만 본다(이름은 영문이라 언어·코드페이지와 상관없음). `wsl.exe`의 출력은 원래 UTF-16이라 cmd가 못 읽으므로 `WSL_UTF8=1`로 UTF-8로 받는다.
   - "못 읽음"을 "꺼짐"으로 착각하지 않게, 등록된 목록에서 이름이 읽힐 때만 꺼짐·켜짐을 정한다. 결과는 `laptop_watchdog_wsl_state`(1 켜짐, 0 꺼짐, -1 모름).
2. **배포 중이면 쉼**: `C:\ProgramData\infra-deploy\deploying` 파일이 있으면 다시 켜기를 하지 않는다(연속 실패 수도 0으로). 배포는 1분마다 이 파일 시각을 새로 고치므로, 배포가 오래 걸려도 살아 있으면 계속 쉰다. 표시를 무시하는 경우는 둘:
   - **WSL이 꺼져 있는 것이 확인됨**(1번에서 "꺼짐") → 배포는 WSL 안의 러너가 돌리므로 WSL이 꺼졌으면 배포도 죽은 것이다. 표시가 있어도 **바로** 무시하고 WSL을 켠다(12-02: 배포가 WSL과 함께 죽어 표시만 남았음). 살아 있는 배포를 잘못 건드릴 걱정: 이때 하는 일은 "켜기"뿐이라(끄기 없음) 혹시 잘못 봤더라도 켜져 있는 WSL에는 아무 일도 없고, 다음 회차에 표시 시각이 새로 고쳐져 있으면 다시 쉰다.
   - 파일 시각(LastWriteTime)이 **10분 넘게 그대로**(배포는 죽었고 WSL은 켜져 있음) → 무시하고 감시(로그에 남김). 12-03에 30분 → 10분으로 줄였다: 살아 있는 배포는 60초마다 새로 고치므로(`ci-cd/deploy.sh`의 `DEPLOY_FLAG_TOUCH_SEC`) 10분이면 열 번을 놓친 것이다. 5분까지 줄이지 않은 까닭은 빌드로 노트북이 버벅일 때 새로 고침이 몇 번 밀릴 수 있어서다. cmd는 날짜 계산이 어려워서, 1분마다 볼 때 시각 글자가 지난번과 같으면 1씩 세어 10이 되면 무시한다(언어·날짜 형식과 상관없음).
3. **WSL 꺼짐·굳음**
   - **꺼져 있음**(1번에서 "꺼짐") → `wsl -d Ubuntu --exec /bin/true`로 **켜기만** 한다. `wsl --shutdown`은 하지 않는다(끌 것이 없다). 켜지면 로그 "WSL이 꺼져 있었음 → 켬".
   - **굳음**(켜져 있거나 모름인데 60초 안에 응답 없음) → `wsl --shutdown` → 10초 → 다시 켬. 굳은 WSL 안의 DB는 못 읽으므로 이때는 진행 중 작업을 기다리지 않는다(써봄 watchdog과 같음). 다시 켠 뒤 5분은 'WSL 응답 없음'으로 또 다시 켜지 않는다(켜지는 중일 수 있음).
   - **켜려 했는데 못 켬**(오류로 바로 끝나거나 2분 안에 응답 없음) → 같은 시도를 되풀이하지 않는다. 실패가 이어질수록 다음 시도까지 **1 → 2 → 5 → 10 → 30분** 쉬고(그 뒤로는 30분마다), 쉬는 동안은 켜기도 끄기도 하지 않는다. 로그에 몇 번째인지와 `wsl.exe`가 한 말(예: `Wsl/Service/CreateInstance/E_FAIL`)을 남긴다. 쉬는 중에 누가 WSL을 켜 두면(켜짐이 보이면) 바로 평소대로 본다. 12-02처럼 C 드라이브가 가득 차 못 켜지는 때에는 되풀이해도 소용없고, 사람이 손보는 것을 방해만 한다. 아예 그만두지는 않는다(디스크를 비우면 늦어도 30분 안에 저절로 켜지게).
4. **앱 health**(Windows에서, 연결기가 실제로 쓰는 길): 연속 실패를 분으로 센다.
   - 루다: `127.0.0.1:8100/api/health` 하나(루다 연결기가 쓰는 길. 12-01 장애가 이 길에서 났다).
   - 써봄: **Tailscale 주소 `100.118.184.104:8000/health`를 먼저, 안 되면 `127.0.0.1:8000/health`. 둘 중 하나라도 200이면 정상**(실패로 세지 않음). 써봄 연결기는 Tailscale 주소를 쓴다. 이 노트북은 Aside가 일하는 동안 `127.0.0.1:8000`이 거부·끊김된 기록이 있어서(11-19: 루프백 25번 중 0번, 같은 시각 Tailscale 주소 25번 성공), 127.0.0.1만 보면 멀쩡한 써봄 때문에 WSL을 끌 수 있다(12-02에 고침). 첫째가 실패하고 둘째만 응답하면 로그에 한 줄(바뀔 때만).
   - **My GPT**(세 번째 앱, 12-03 넣음. 노트북에는 아직 없음): `127.0.0.1:8200/health` 하나. 연결기·진행 중 작업 개념이 없다.
     - **운영 폴더(`D:\prod\my-gpt`, `MYGPT_WIN_DIR`)나 그 안의 `.env`가 없으면 아직 설치 전으로 보고 조용히 건너뛴다**(12-03 고침. 전에는 폴더만 봤다. 이미지까지는 매분 보지 않는다: WSL을 불러야 알 수 있어서, 다시 띄울 때만 본다 → 아래 "빌드는 하지 않는다"): health를 부르지 않고, 로그도 `mygpt` 지표도 남기지 않는다. `inside.prom`의 `laptop_app_installed{app="mygpt"} 0`만 남는다. 폴더가 생기면(cicd의 첫 배포) 따로 손대지 않아도 다음 회차부터 본다.
     - **My GPT가 안 될 때 WSL은 끄지 않는다**(`MYGPT_NO_WSL_RESTART=1`). `wsl --shutdown`은 루다·써봄을 함께 끊는데, My GPT 하나 때문에 멀쩡한 둘을 끊을 까닭이 없다. 3분 실패하면 WSL 안에서 불러 보고:
       - WSL 안에서도 실패 → `/mnt/d/prod/my-gpt`에서 `docker compose up -d --no-build` + `docker compose restart my-gpt`(`app-up.sh`). 그래도 안 되면 30분마다(`NOWSL_RETRY_EVERY`) 한 번 더 띄운다. 12분이 지나도 WSL 다시 켜기로 가지 않는다.
       - WSL 안에서는 200(Windows 쪽 중계 꼬임) → 로그만 남기고 아무것도 하지 않는다(30분마다 한 줄). 중계 꼬임이 루다·써봄에도 났다면 그쪽 규칙이 WSL을 다시 켜고, 그러면 My GPT도 같이 풀린다. My GPT 포트만 꼬인 경우는 사람이 본다(루다·써봄을 끊을 만큼 급하지 않음).
     - 배포 표시·멈춤 표시가 있으면 My GPT도 건드리지 않는다(다른 앱과 같음). WSL을 다시 켜기 전에 기다리는 "진행 중 작업"에는 My GPT가 없다(`busy-count.sh`는 그대로 "루다 써봄" 두 숫자).
     - **watchdog이 모르는 것**: 코덱스 로그인 풀림·한도 소진은 `/health`에 나타나지 않는다(다시 띄워도 낫지 않는 상태라 앱이 일부러 뺐다). 그래서 health가 200이어도 My GPT가 일을 못 하고 있을 수 있다. 이것을 알리려면 앱이 따로 알려 줘야 한다(연결 상태 주소 같은 숫자 줄).
   - 주소는 `config.cmd`의 `<앱>_HEALTH`(첫째), `<앱>_HEALTH_ALT`(둘째, 비면 하나만), `<앱>_HEALTH_WSL`(WSL 안 확인용).
   - **1분**(첫 실패): 조치 없이 **자료만** 남긴다. 로그 한 줄에 주소마다 HTTP 코드·curl 끝 코드·걸린 시간, 그리고 같은 때 WSL 안에서 부른 결과를 적는다(아래 "1분짜리 깜빡임").
   - **3분**(주소가 둘이면 둘 다 실패): WSL 안에서 그 앱의 `127.0.0.1` 포트(`_HEALTH_WSL`)를 불러 본다(Tailscale 주소는 WSL 안에서 닿는지 알 수 없어서 따로 둠).
     - WSL 안에서는 200 → 앱은 살아 있고 Windows 쪽 중계(virtioproxy)만 꼬인 것(2026-12-01 장애, 12-03 01:22에 실제로 풀림). 컨테이너를 다시 띄워도 안 풀리므로 **WSL 다시 켜기**로 간다.
     - WSL 안에서도 실패 → 그 앱만 `docker compose up -d --no-build` + `docker compose restart backend`(`app-up.sh`, WSL 호출 한 번).
     - **빌드는 하지 않는다(12-03 고침, 세 앱 모두).** 전에는 `docker compose up -d`를 그대로 불러서, 이미지가 없으면 watchdog이 이미지를 빌드했다(12-03 13:12 실제: My GPT 폴더만 받은 직후 watchdog이 빌드해서 띄움). 빌드는 무겁고(12-02 장애가 빌드 중 디스크 가득) 배포의 디스크 확인·노트북 잠금을 거치지 않으므로 **빌드는 배포만 한다.**
       - 다시 띄우기 전에 그 compose가 쓰는 이미지가 모두 있는지 본다(`docker compose config --images` + `docker image inspect`). 하나라도 없으면 띄우지 않고 로그 한 줄: `… 이미지 없음(<이름>) → 다시 띄우지 않음. 배포가 처음 빌드함`. 지표 `laptop_watchdog_image_missing{app} 1`.
       - 이미지가 없는 앱은 WSL을 다시 켜도 낫지 않으므로(다른 앱만 끊긴다) **12분이 지나도 WSL 다시 켜기를 청하지 않는다.** 30분마다(`NOWSL_RETRY_EVERY`) 다시 보고, 이미지가 생겼으면 띄운다. 로그는 처음 한 번만.
       - 띄우기에 실패하면 로그에 `컨테이너 다시 띄우기 실패(app-up.sh 코드 N)`: 5 `up` 실패, 6 `restart` 실패, 7 docker 응답 없음. 이때는 예전처럼 12분에 WSL 다시 켜기로 간다.
   - **12분**: 그래도 안 되면 **WSL 다시 켜기**.
4-2. **바깥 연결**(12-12 넣음. 12-12 10:44 WSL 바깥 통로(virtioproxy)가 꼬여 cloudflared 502·1033, 러너 4개 오프라인, My GPT Codex가 끊겼는데 Windows 인터넷은 멀쩡했다. watchdog은 앱 health만 봐서 못 잡았다. HANDOFF 5-9):
   - 매 회차 **Windows**(`curl.exe -4`)와 **WSL 안**(`outbound-check.sh`, `curl -4`, 셋을 동시에)에서 같은 주소 셋에 붙어 본다: `https://api.github.com`, `https://api.openai.com`, `https://cloudflare.com/cdn-cgi/trace`(`config.cmd`의 `OUTBOUND_1~3_URL`). HTTP 코드가 나오면 닿은 것(401·421도), `000`이면 못 닿음. 시간 제한은 붙기 3초·전체 5초.
   - **Windows는 셋 다 닿는데 WSL은 둘 이상 못 닿음**이 **5분 연속**(`OUTBOUND_WSL_AFTER`)이면 WSL 바깥 통로 꼬임으로 보고 **기존 WSL 다시 켜기 길**(아래 5번)로 보낸다: 멈춤 표시·배포 표시면 하지 않고, 진행 중 작업을 기다리고, 다시 켠 뒤 5분(`WSL_COOLDOWN`)은 세지 않는다. 로그: 첫 회 `WSL 바깥 연결 안 됨(… github Windows 200·WSL 000, …) - 지켜봄`, 5분째 `WSL 바깥 통로 꼬임으로 봄(virtioproxy, 12-12와 같음) … → WSL 다시 켜기로`, 그리고 `WSL 다시 켬: WSL 바깥 통로 꼬임 5분, …`.
   - **이 까닭으로 다시 켠 뒤에는 한동안 같은 까닭으로 또 켜지 않는다**(로그 한 줄 "…동안은 또 켜지 않음. 직접 봐 주세요"). 다시 켜도 안 풀리는 꼬임이면 세 앱만 10분마다 끊기기 때문이다. 쉬는 시간은 **다시 켤 때마다 60→120→240분**으로 늘고 그 뒤는 240분 그대로(`OUTBOUND_WSL_HOLD`·`OUTBOUND_WSL_HOLD_MAX`), **WSL 바깥 연결이 1시간 이어서 정상**(못 닿는 곳 1곳 이하, `OUTBOUND_WSL_HOLD_RESET`)이면 다음 쉬는 시간을 60분으로 되돌린다(12-12 메인 결정). 다시 켤 때 로그 `바깥 꼬임으로 WSL을 다시 켜므로 N분 동안은 같은 까닭으로 또 켜지 않음(다음은 M분 …)`, 되돌릴 때 `… 처음 값(60분)으로 되돌림`. 잰 회차만 센다(멈춤·배포 표시·WSL이 안 답한 회차는 늘리지도 끊지도 않음). 바꾸려면 `config.local.cmd`.
   - **Windows도 못 닿는 곳이 있으면** 노트북·공유기 인터넷 문제다 → **아무것도 하지 않고** 로그 한 줄(`노트북 인터넷 문제로 보고 아무것도 하지 않음`, 돌아오면 `노트북 바깥 연결 돌아옴`). Windows가 하나라도 못 닿으면 꼬임으로 세지 않는다.
   - WSL 쪽 결과를 못 읽은 회차(출력 없음)는 판단하지 않고 처음부터 센다. 끄려면 `OUTBOUND_WSL_RESTART=0`(재기·로그만).
   - 지표: `laptop_outbound_ok{side="windows|wsl",target="github|openai|cloudflare"}`(1/0, WSL을 못 읽으면 -1), `laptop_watchdog_outbound_fail_streak`(분), `laptop_watchdog_outbound_wsl_restarts_total`, `laptop_watchdog_outbound_hold_minutes`(또 켜지 않는 남은 분).
   - WSL 쪽 `outbound-check.sh`가 **스스로 못 잰 경우**(임시 폴더를 못 만듦·`curl`이 없음·결과 파일 없음)는 `000`이 아니라 **아무것도 내지 않는다** → watchdog은 "못 읽음"으로 보고 세지 않는다(못 잰 것을 "못 닿음"으로 세어 WSL을 다시 켜지 않게).
4-3. **cloudflared·러너만 꼬임**(`heal.sh`, WSL root, 12-12 넣음): 4-2에서 WSL을 다시 켤 참이 아닐 때만 부른다(다시 켜면 같이 풀린다). 멈춤·배포 표시 동안은 부르지 않는다. **WSL은 끄지 않고, 빌드하지 않는다.**
   - **cloudflared**: WSL 바깥 연결이 정상(WSL→cloudflare 닿음, 못 닿는 곳 1곳 이하)인데 어느 앱의 cloudflared가 Cloudflare에 연결을 못 잡은 채 **3분 넘게** 이어지면 그 앱만 `docker compose restart cloudflared`(앱 폴더는 `RUDA_DIR`·`SSEOBOM_DIR`·`MYGPT_DIR`, My GPT 설치 전이면 안 봄).
     - 연결 판단(조사해 고름): **(가) 메트릭 먼저** — 앱 compose를 바꾸지 않고 읽는다. cloudflared는 `--metrics`가 없으면 컨테이너 안 `127.0.0.1:20241`(차 있으면 ~20245)에 메트릭을 연다. cloudflared 이미지에는 셸·curl이 없어서 `docker exec`로는 못 읽으므로, WSL root가 컨테이너 PID로 그 네트워크에 들어가(`nsenter -t <PID> -n`) WSL의 `curl`로 `/metrics`를 읽고 `cloudflared_tunnel_ha_connections`(보통 4)를 본다. 0이면 안 붙음. **(나) 못 읽으면 로그** — `docker compose logs --since 3m cloudflared`에서 마지막 `Registered tunnel connection` 뒤에 **edge·터널 연결 오류**(`Failed to dial to edge`·`Serve tunnel error`·`Unable to establish connection`·`Connection terminated`·`failed to serve`·`Retrying connection` 등, `CF_EDGE_ERR_RE`)가 있으면 안 붙음. **앱 쪽 오류**(`Unable to reach the origin service`·`Request failed` 등, `CF_ORIGIN_ERR_RE`)는 터널은 붙어 있다는 뜻이라 세지 않는다(앱이 죽은 것은 4번 health 몫). 로그가 조용하면 붙어 있는 것으로 봄. 앱 compose는 고치지 않았다.
     - WSL 바깥이 막힌 동안·배포 표시가 있으면 세지 않고, 풀린 뒤 3분을 다시 센다(12-12: 바깥이 돌아온 뒤에도 QUIC 연결이 스스로 안 살아났다).
   - **러너**: WSL→`api.github.com`이 정상인데 러너가 GitHub에 못 붙은 채 **5분 넘게** 이어지면 그 러너 서비스만 `systemctl restart actions.runner.<저장소>.<이름>.service`. 서비스 이름은 러너 폴더의 `.service`(`svc.sh install`이 만든 파일)에서 읽는다(없으면 로그만).
     - 판단: `RUNNER_ROOT`(기본 `/home/young/actions-runner`)/`<infra|ruda|sseobom|mygpt>`/`_diag/Runner_*.log`의 가장 새 파일에서 `ERR` 줄이 5분 안 간격으로 이어진 지 5분이 넘고, 마지막 ERR가 5분 안이며, 그 뒤로 다시 붙었다는 줄(`Runner reconnected`·`Listening for Jobs`·`Running job:`)이 없을 때. 12-12 실제 기록은 `RunnerServer` ERR `TimeoutException`만 이어졌다. 러너는 ERR 뒤에 "Sleeping … before retrying" 같은 INFO 줄을 쓰므로 "마지막 줄이 ERR인가"로는 못 가린다.
     - **작업을 돌리는 중인 러너는 건드리지 않는다**: 그 러너 폴더의 `bin/Runner.Worker`가 떠 있거나(못 찾으면 경로 없이 `Runner.Worker`로 한 번 더 찾음), `pgrep`이 없거나 실패해 모르거나, 배포 중 표시가 있으면(오래돼 watchdog이 무시한 표시라도) 건너뛰고 로그 한 줄.
   - 둘 다 **30분에 최대 2번**(넘으면 로그 한 줄 "…더 하지 않음. 직접 봐 주세요", 다시 붙으면 "다시 붙음"). 다시 켤 때마다 로그 한 줄(`ruda cloudflared가 Cloudflare에 3분 넘게 못 붙음(연결 0개, 메트릭, …) → cloudflared만 다시 켬`, `러너 ruda이 GitHub에 6분 넘게 못 붙음(…) → 러너 서비스만 다시 켬(…)`).
   - **시간**: watchdog이 `heal.sh` 전체를 `HEAL_MAX_SEC`(35초)로 끊는다(한 회차가 1분을 넘지 않게). 안의 명령 제한은 그보다 짧고(restart 25초, docker 조회 4~6초), **다시 켠 횟수는 restart 명령 전에 적는다** — 중간에 끊겨도 30분 2번 한도가 지켜진다.
   - 끄려면 `HEAL_CLOUDFLARED=0`·`HEAL_RUNNER=0`(재기·로그만). 상태 파일은 WSL `/var/lib/infra-watchdog/`(다시 켠 시각 등). 2분 넘게 안 불렸으면(멈춤 등) 이어지던 "안 됨" 시각을 버리고 새로 센다.
   - watchdog은 `heal.sh` 출력의 `LOG ` 줄을 `watchdog.log`에, 나머지(지표)를 `watchdog.prom`에 붙인다. 끝 줄 `END`가 없으면(중간에 끊김) 지표를 버리고 로그 한 줄(바뀔 때만). 부르지 않은 회차에는 지난 누적 횟수(`_total`)만 남긴다.
   - 지표: `laptop_cloudflared_ok{app}`(1/0/-1), `laptop_cloudflared_connections{app}`(모르면 -1), `laptop_watchdog_cloudflared_restarts_total{app}`, `laptop_runner_ok{runner}`(1/0/-1 로그 없음), `laptop_runner_error_seconds{runner}`, `laptop_runner_busy{runner}`, `laptop_watchdog_runner_restarts_total{runner}`.
5. **WSL 다시 켜기 전 진행 중 작업 기다림**: `busy-count.sh`로 루다·써봄의 진행 중 작업 수를 센다. 써봄은 앱 명령 `docker compose exec -T backend python -m app.ops busy`(안 되면 `worker`)의 숫자 줄을 먼저 쓰고, 그 명령이 없는 옛 버전이면 SQL로 센다(`trial_executions`는 `starting`·`running`). 1개 이상이면 기다린다(1분마다 다시 셈, 최대 30분). 30분이 지나도 안 끝나면 다시 켜고 로그에 남긴다. 숫자를 못 읽은 앱(-1: 컨테이너 꺼짐·표 바뀜)은 0으로 본다(써봄 deploy.ps1과 같음).
6. 기록: `watchdog.prom`(그라파나 "watchdog" 줄), `%LOCALAPPDATA%\infra-watchdog\watchdog.log`(일이 있을 때만 한 줄). 그다음 `host-check.cmd`를 부른다.

### 디스크·연결기·Aside (`host-check.cmd`, 1분마다)
- **디스크 남은 공간**(12-02 장애 원인: C 드라이브 0바이트): C·D를 잰다.
  - 재는 법: `dir /-c C:\`의 마지막 줄 셋째 낱말(남은 바이트). 권한·PowerShell·wmic이 필요 없다. `fsutil volume diskfree`는 쓰지 않는다(관리자가 아니면 "Access is denied", 이 PC에서 확인). `dir`이 안 되면 **WSL이 그 회차에 응답했을 때만** `df -P -B1 /mnt/c`(이것 때문에 꺼진 WSL을 켜지는 않는다).
  - 둘 다 안 되면 지표를 비우지 않고 `laptop_disk_measured 0`·`laptop_disk_low -1`로 "못 잼"을 남기고 로그에도 1시간에 한 번 적는다.
  - 기준: **C 15GB, D 30GB**(`config.cmd`의 `DISK_MIN_GB_C`·`DISK_MIN_GB_D`). 배포 전 확인 기준(C 10·D 20, `ci-cd/deploy.sh`)보다 먼저 알리려고 1.5배로 뒀다. 기준보다 적으면 `watchdog.log`에 "디스크 여유 부족"을 **1시간에 한 번**(`DISK_WARN_EVERY` 60회) 남기고, 다시 넉넉해지면 "디스크 여유 돌아옴" 한 줄. 조치(지우기)는 하지 않는다.
- **연결기가 서버에 붙어 있는지**(앱이 알려 주는 연결 상태. 아래 "앱이 알려 주는 연결 상태"): 붙음이 0인 채로 3분 이어지면 로그 "연결기가 서버에 붙어 있지 않음", 다시 1이 되면 "다시 붙음". 배포 표시가 있는 동안은 세지 않는다. **숫자와 로그만 낸다.**
- **연결기 PID**: 연결기가 시작할 때 적는 PID 파일(루다 `C:\ProgramData\infra-deploy\ruda-agent.pid`, 써봄 `...\sseobom-agent.pid`)의 번호가 python으로 살아 있는지 `tasklist /FI "PID eq N"`으로 본다(배포와 같은 기준). 3분 내리 죽어 있으면 로그 한 줄, 다시 살아나면 한 줄. **숫자만 낸다**(끄고 켜지 않음).
- **같은 연결기 겹침**(`agents-memory.ps1`, 5분마다): 명령줄에 `scripts\agent.py serve`(루다)·`trial_agent.py serve`(써봄)가 있는 python을 센다. venv·py 실행기가 진짜 python을 자식으로 하나 더 띄우는 것은 한 개로 친다(부모도 같은 연결기면 안 셈). 2개 이상이면 로그 "연결기 겹침"(1시간에 한 번). **자동 정리는 하지 않는다.** 명령줄은 cmd로 읽을 수 없어서 PowerShell 쪽에 뒀다.
- **Aside**: `tasklist`로 `Aside.exe`(브라우저 본체. 켜져 있으면 여러 개, 12-03 노트북 19개)와 `aside-daemon.exe`의 수를 센다. 이름은 **대소문자 그대로** 견준다(명령줄 도구 `aside.exe`를 본체로 세지 않게). `Aside.exe`가 0개로 5분 이어지면 로그 "Aside가 꺼져 있음", 다시 보이면 "Aside 다시 켜져 있음". `tasklist`가 아무 말도 안 하면 -1(못 읽음)로 두고 꺼진 것으로 치지 않는다.
  - **자동으로 다시 켜기는 기본으로 꺼 둠**(`ASIDE_AUTOSTART=0`). 켜도 핀둬둬·에이셉 로그인이 풀려 있으면 일을 못 하므로, 며칠 "꺼짐" 기록을 본 뒤 사용자가 켠다. 켜는 법: `D:\prod\infra\laptop\config.local.cmd` 파일을 만들어 `set "ASIDE_AUTOSTART=1"` 한 줄(`config.cmd`를 직접 고치면 다음 `git pull`이 막힌다).
  - 켜져 있을 때의 조건(모두 맞아야 켬): `Aside.exe` 0개가 5분 이어짐 + 멈춤 표시 없음 + 배포 표시 없음 + 그 회차에 WSL 응답 + 진행 중 작업 0(`busy-count.sh`) + 실행 파일(`ASIDE_EXE`, 기본 `C:\Program Files\Aside\Application\Aside.exe`)이 있음. 켠 뒤 10분은 다시 안 켜고, 3번 켜도 안 뜨면 그만둔다(Aside가 한 번 보이면 다시 셈).
  - **실제 확인 필요**: 작업 스케줄러가 `conhost --headless`로 숨겨 돌리는 cmd에서 `start "" "...\Aside.exe"`로 켠 Aside가 **화면에 보이는 창으로**(사용자 로그인 세션에) 뜨는지는 노트북에서 아직 못 봤다. 켜기 전에 한 번 시험할 것(아래 "실제 노트북에서 확인").

5분마다(`agents-memory.ps1`):
- `memory.log`에 써봄 watchdog과 **같은 형식**의 메모리 한 줄(커밋 90% 넘으면 `watchdog.log`에도, 1시간에 한 번).
- 연결기: 써봄 "blog-auto 체험단 연결기"는 작업 상태가 Running이 아니면 켬(써봄 watchdog과 같음). 루다 "import-auto 연결기"는 작업이 창을 띄우고 바로 끝나서 상태로 알 수 없으므로, `run_agent.cmd` 루프나 `python scripts\agent.py serve` 프로세스가 없을 때만 켠다. 배포 중 표시(10분 안)나 멈춤 표시가 있으면 건드리지 않는다.
- 연결기 python 수(위 "겹침").

기준 분·경로는 `..\config.cmd`. 노트북에서만 다르게 둘 값은 `..\config.local.cmd`(없으면 안 읽음, 저장소에 넣지 않음).

### 1분짜리 깜빡임 (원인 가리기)
12-02 밤~12-03 아침에 "응답 없음 → 1분 만에 돌아옴"이 서른 번쯤 있었다(루다·써봄 양쪽, 원인 모름). 기준(3분)은 그대로 두고 자료만 더했다.
- 첫 실패 로그: `ruda 응답 없음(Windows→<주소> 코드 000·curl 오류 28·10.0초 / 같은 때 WSL 안 코드 200) - 지켜봄`
  - curl 끝 코드: `0` 응답은 왔는데 200이 아님, `7` 연결 거부(포트가 안 열림), `28` 10초 안에 응답 없음(붙긴 했는데 느리거나 굳음), `52` 빈 응답, `56` 받다가 끊김.
  - WSL 안 코드가 `200`이면 앱은 멀쩡하고 Windows→WSL 중계가 잠깐 막힌 것, `000`이면 앱(컨테이너)이 그때 응답을 못 한 것.
  - 두 앱이 같은 초에 같이 실패했으면 노트북·WSL 전체가 잠깐 멈춘 것(메모리·디스크 바쁨)일 가능성이 크다. `memory.log`의 같은 시각 줄과 견준다.
- 지표: `laptop_watchdog_health_fails_total{app}`(실패한 회차 수, 깜빡임 포함), `laptop_inside_path_curl_exit`·`laptop_inside_path_duration_seconds`(`inside-check.cmd`, 주소별).
- 12-09 원인 확인(세 앱 같은 분에 두 길 모두 curl 56·약 0.002초): 12-10부터 `inside-check.cmd`는 1초 안에 받은 56만 1초 뒤 한 번 더 부르고 `laptop_inside_path_retried`로 남긴다(`..\README.md` "안쪽 확인 지표"). watchdog의 health 확인(3분 실패 기준)은 따로 curl을 부르므로 바뀌지 않았다. 56 한 번은 3분 연속이 될 일이 거의 없어 watchdog에는 다시 부르기를 넣지 않았다.

## 자동 조치 규칙 초안 (아직 안 켬 — 사용자 승인 뒤)
지금은 숫자와 로그만 낸다. 며칠 본 뒤 아래를 넣을지 정한다.
1. **연결기 PID 죽음**: `laptop_agent_pidfile_present 1` + `laptop_agent_pid_alive 0`이 5분 이어짐 + 진행 중 작업 0 + 배포 표시 없음 + 멈춤 표시 없음 → 그 앱 연결기 작업을 끝내고 다시 켬(`schtasks /end` → `schtasks /run`. 루다는 반복 창이 살아 있으면 30초 안에 스스로 다시 켜지므로 반복 창도 없을 때만). 하루 3번까지, 넘으면 로그만.
2. **연결기가 서버에 안 붙음**(PID는 살아 있음. 12-02 써봄이 이 경우): 루다는 주소가 생겨 지금 숫자·로그를 낸다(써봄은 주소가 생긴 뒤). `laptop_agent_connected 0`이 5분 이어짐 + 앱 health는 200(서버는 살아 있음) + 진행 중 작업 0 + 배포·멈춤 표시 없음 → 1번과 같은 방법으로 다시 켬. 서버가 내려가 있는 동안에는 하지 않는다(연결기 탓이 아님).
3. **연결기 겹침**: `laptop_agent_processes`가 2 이상으로 10분 이어짐 + 진행 중 작업 0 + 배포·멈춤 표시 없음 → PID 파일에 적힌 번호가 **아닌** 연결기 python만 끔(`taskkill /PID`). 루다·써봄 연결기는 PID 파일이 바뀌면 스스로 물러나게 돼 있으므로(끝 코드 3), 10분이 지나도 남은 것만 대상.
4. **Aside 꺼짐**: 이미 들어 있다(`ASIDE_AUTOSTART=1`로 켬). 위 조건 참고.
모두 `wsl --shutdown`과는 상관없는 조치다(그 판단은 watchdog.cmd의 3·4·4-2·5번 규칙뿐).

### 앱이 알려 주는 연결 상태
"PID는 살아 있는데 서버에 안 붙음"과 "Aside 로그인 풀림"은 바깥에서 알 수 없어서 앱이 알려 준다. 주소는 `config.cmd`의 `RUDA_AGENT_STATUS`·`SSEOBOM_AGENT_STATUS`(비어 있으면 안 봄).
- **루다(있음, import-auto `5b09bfd`, 12-03. 다섯째 숫자는 12-12에 확인)**: `GET http://127.0.0.1:8100/api/agent/status.txt`. 로그인 없이 200, `text/plain`, 한 줄에 숫자 다섯: `붙음(1/0) 연결기수 마지막응답뒤초 진행중작업수 로그인풀린서비스수` 예) `1 1 1 0 1`(12-12 실제 값). 옛 앱은 넷만 냈고, 넷이어도 watchdog은 그대로 읽는다(다섯째 지표만 안 냄). `config.cmd` 기본값으로 들어 있다.
  - 붙음은 60초 안에 연결기 소식이 있거나 작업 중이면 1.
  - 마지막 응답 뒤 초는 서버가 켜진 뒤 한 번도 못 들었으면 `999999` → watchdog은 "모름"으로 보고 `laptop_agent_last_seen_seconds`를 내지 않는다.
  - 연결기는 작업하는 동안 서버에 묻지 않는다. 그래서 진행 중 작업(넷째)이 0보다 크면 셋째가 커져도 정상이다. **문제로 보는 것은 붙음(첫째)이 0인 상태가 이어질 때뿐**이다(3분, `AGENT_OFF_LOG`).
  - 백엔드를 다시 켠 직후 6초쯤은 `0 0 999999 0 …`(다섯째는 그때그때)이다. 배포 표시가 있는 동안은 세지 않고, 3분 이어져야 적으므로 한두 번의 0은 지나간다.
  - 서버가 내려가 있으면 주소가 응답하지 않는다 → `laptop_agent_connected -1`(못 물어봄). 이것은 붙음 0으로 세지 않는다(서버가 내려간 것은 health 규칙 몫).
- **써봄(있음, blog-auto `f6f803c`, 12-03 10:37 배포)**: `GET /health/agent.txt`. 로그인 없이 200, `text/plain`(바깥 Cloudflare 주소로는 404). 첫 줄에 숫자 다섯: `붙음(1/0) 연결기수 마지막응답뒤초 진행중작업수 로그인풀린서비스수`. 둘째 줄은 한글 칸 설명이라 **첫 줄만 읽는다**. `config.cmd` 기본값으로 들어 있다.
  - 주소 둘(health와 같은 순서): `SSEOBOM_AGENT_STATUS` = Tailscale 주소 `http://100.118.184.104:8000/health/agent.txt`를 먼저, 응답하지 않거나 200이 아니면 `SSEOBOM_AGENT_STATUS_ALT` = `http://127.0.0.1:8000/health/agent.txt`. 이 노트북은 Aside가 일하는 동안 `127.0.0.1:8000`이 거부되는 일이 있어서 한 주소만 보면 멀쩡한데 "못 물어봄"이 된다. 둘 다 안 되면 -1(못 물어봄)이고, 이것은 "안 붙음"으로 세지 않는다.
  - 붙음은 heartbeat가 45초 안이면 1. 값의 예: 연결 기록 없음 `0 0 -1 0 0`, heartbeat 직후 `1 1 0 0 0`, 무신사 로그인 풀림 `1 1 0 0 1`. 셋째 `-1`은 "모름"으로 보고 `laptop_agent_last_seen_seconds`를 내지 않는다.
  - DB를 못 읽으면 503과 `-1 -1 -1 -1 -1` → 200이 아니므로 "못 물어봄"(-1). 숫자 지표는 내지 않는다.
  - 써봄 배포가 연결기를 다시 켠 직후에는 잠깐 0일 수 있다. 배포 표시가 있는 동안은 세지 않고 3분 이어져야 적으므로 지나간다.
  - 다섯째(로그인이 풀린 서비스 수)는 `laptop_agent_logged_out_services{app="sseobom"}`로 낸다(루다는 `{app="ruda"}`). 지금은 숫자만(로그·조치 없음). Aside 자동 켜기를 켤지 정할 때 이 숫자를 같이 본다.
- 읽는 법(`host-check.cmd`): 첫 줄의 낱말 다섯까지. 첫째가 숫자가 아니면(로그인 화면 등) 못 읽은 것(-1). 셋째가 `999999`이거나 숫자가 아니면(`-1`) "모름". 넷째·다섯째는 있으면 낸다(루다·써봄 같은 코드: `S5`→`A_OUT_<앱>`).
- 지표: `laptop_agent_connected`(1 붙음, 0 안 붙음, -1 못 물어봄), `laptop_agent_last_seen_seconds`, `laptop_agent_busy_jobs`(넷째), `laptop_agent_logged_out_services`(다섯째, 있을 때만. 루다·써봄 모두).
- cmd가 JSON을 못 읽어서 숫자 줄이다. 비밀값·사람 이름 없이 숫자만.

## 지표 이름 (알림 규칙에 쓸 것)
| 지표 | 라벨 | 뜻 |
|---|---|---|
| `laptop_disk_free_bytes` | `volume="C:"` | 남은 바이트(못 재면 없음). windows_exporter의 `windows_logical_disk_free_bytes`와 같은 `volume` 라벨 |
| `laptop_disk_min_free_gib` | `volume` | 기준(GB) |
| `laptop_disk_low` | `volume` | 1 기준 아래, 0 충분, -1 못 잼 |
| `laptop_disk_measured`, `laptop_disk_method` | `volume` | 쟀는지(1/0), 방법(1 dir, 2 WSL df, 0 못 잼) |
| `laptop_agent_pidfile_present`, `laptop_agent_pid_alive` | `app` | PID 파일 있음, 그 PID가 python으로 살아 있음 |
| `laptop_agent_processes` | `app` | 연결기 python 수(5분마다. 1 정상, 2 이상 겹침) |
| `laptop_agent_connected`, `laptop_agent_last_seen_seconds` | `app` | 앱이 알려 주는 연결 상태(주소가 정해졌을 때만). 1 붙음·0 안 붙음·-1 못 물어봄, 마지막 소식 뒤 초(모르면 없음) |
| `laptop_agent_busy_jobs`, `laptop_agent_logged_out_services` | `app` | 앱이 알려 주는 진행 중 작업 수, 로그인이 풀린 서비스 수(앱이 줄 때만) |
| `laptop_aside_processes` | `image` | `Aside.exe`·`aside-daemon.exe` 수(-1 못 읽음) |
| `laptop_aside_autostart_enabled`, `laptop_aside_starts_total` | | 자동 켜기 설정, 켠 횟수 |
| `laptop_app_installed` | `app="mygpt"` | 그 앱의 운영 폴더가 노트북에 있음(0이면 확인하지 않음. `inside.prom`) |
| `laptop_watchdog_fail_streak`, `laptop_watchdog_container_restarts_total`, `laptop_inside_up` 등 | `app="ruda"`/`"sseobom"`/`"mygpt"` | 앱마다 한 줄. `mygpt` 줄은 설치된 뒤에만 생긴다 |
| `laptop_watchdog_image_missing` | `app` | 앱이 안 되는데 이미지가 없어서 watchdog이 띄우지 않음(빌드는 배포만 한다). 앱이 응답하면 0 |
| `laptop_watchdog_paused` | | 멈춤 표시가 있음 |
| `laptop_watchdog_wsl_state`, `laptop_watchdog_wsl_ok` | | WSL 켜짐(1)/꺼짐(0)/모름(-1), 응답함(1)/없음(0)/안 봄(-1) |
| `laptop_watchdog_wsl_up_fail_streak`, `laptop_watchdog_wsl_starts_total` | | WSL 켜기 연속 실패, 꺼진 WSL을 켠 횟수 |
| `laptop_watchdog_health_fails_total` | `app` | 실패한 health 회차 수(깜빡임 포함) |
| `laptop_outbound_ok` | `side="windows"`/`"wsl"`, `target` | 바깥 주소에 닿음(1)/못 닿음(0)/WSL 쪽 못 읽음(-1) |
| `laptop_watchdog_outbound_fail_streak`, `laptop_watchdog_outbound_wsl_restarts_total`, `laptop_watchdog_outbound_hold_minutes` | | WSL 바깥 꼬임 연속 분, 그 까닭으로 WSL을 다시 켠 횟수, 같은 까닭으로 또 켜지 않는 남은 분 |
| `laptop_cloudflared_ok`, `laptop_cloudflared_connections` | `app` | cloudflared가 붙어 있음(1/0/-1), 연결 수(모르면 -1) |
| `laptop_runner_ok`, `laptop_runner_error_seconds`, `laptop_runner_busy` | `runner` | 러너가 GitHub에 붙어 있음(1/0/-1), ERR만 이어진 초, 작업 중(또는 pgrep으로 못 봄) |
| `laptop_watchdog_cloudflared_restarts_total`, `laptop_watchdog_runner_restarts_total` | `app` / `runner` | 그것만 다시 켠 횟수 |

알림 규칙으로 쓸 식(알림 채널이 정해지면 `monitor/`에 넣는다):
```
laptop_disk_low == 1                                              # 디스크 여유 부족 (for: 5m)
laptop_disk_measured == 0                                         # 디스크를 못 잼 (for: 15m)
laptop_agent_pidfile_present == 1 and laptop_agent_pid_alive == 0 # 연결기 python 죽음 (for: 5m)
laptop_agent_connected == 0                                       # 연결기가 서버에 안 붙음 (for: 5m)
laptop_agent_logged_out_services > 0                              # 로그인 풀림 (루다·써봄이 주면)
laptop_agent_processes >= 2                                       # 연결기 겹침 (for: 10m)
laptop_aside_processes{image="Aside.exe"} == 0                    # Aside 꺼짐 (for: 5m)
laptop_watchdog_image_missing == 1                                # 이미지 없음: Deploy를 돌려야 함 (for: 15m)
laptop_watchdog_fail_streak{app="mygpt"} >= 5                     # My GPT가 안 됨(WSL은 안 끄므로 사람이 봐야 함)
laptop_watchdog_paused == 1                                       # 멈춤 표시를 잊음 (for: 3h)
laptop_watchdog_wsl_up_fail_streak >= 2                           # WSL을 못 켜는 중
laptop_outbound_ok{side="wsl"} == 0                               # WSL에서 바깥에 못 닿음 (for: 5m)
laptop_cloudflared_ok == 0                                        # cloudflared가 안 붙음(자동으로 못 풀었음) (for: 10m)
laptop_runner_ok == 0                                             # 러너가 GitHub에 안 붙음 (for: 15m)
increase(laptop_watchdog_cloudflared_restarts_total[30m]) >= 2    # cloudflared를 30분에 두 번 다시 켬(한도)
```

## 써봄 watchdog과 달라진 점
| | 써봄 watchdog.ps1 | 이 watchdog |
|---|---|---|
| 주기 | 5분 | 1분(health·WSL·디스크·PID·Aside), 5분(메모리·연결기) |
| 앱 | 써봄 8000 | 루다 8100 + 써봄 8000 + My GPT 8200(설치되면. WSL 다시 켜기 판단에는 안 넣음) |
| health 주소 | `100.118.184.104:8000`(Tailscale IP) | 써봄: 같은 Tailscale 주소 먼저 + `127.0.0.1:8000`(하나라도 200이면 정상). 루다: `127.0.0.1:8100`(연결기가 쓰는 길. 12-01 장애가 이 길에서만 보였음) |
| 3분 실패 | 컨테이너 다시 띄움 | WSL 안에서(127.0.0.1 포트) 확인 → 중계 꼬임이면 WSL 다시 켬, 아니면 컨테이너 다시 띄움 |
| 진행 중 작업 수 | deploy.ps1 안의 SQL(옛) → `app.ops busy`(새) | `app.ops busy` 먼저, 없으면 SQL |
| WSL 다시 켜기 전 | 바로 | 진행 중 작업 기다림(최대 30분), 배포 중이면 쉼 |
| WSL을 못 켤 때 | 5분마다 되풀이 | 간격을 늘림(1·2·5·10·30분), 멈춤 표시로 멈출 수 있음 |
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
- 배포(`ci-cd/deploy.sh`)는 **받기(git) 직전부터** `/mnt/c/ProgramData/infra-deploy/deploying` 파일을 만들고, 배포 중 **1분마다 파일 시각을 새로 고치며**, 끝·실패·취소 때 지운다. 있는 동안 watchdog은 컨테이너·WSL을 다시 띄우지 않고, 연결기·Aside도 켜지 않는다(`agents-memory.ps1`도 같은 기준).
- 파일 시각이 **10분** 넘게 새로 고쳐지지 않은 표시는 watchdog이 무시한다(배포가 죽고 남은 것). WSL이 꺼져 있으면 바로 무시한다. 오래 걸리는 배포도 살아 있으면 계속 쉰다. → 배포 쪽은 새로 고침 간격(`DEPLOY_FLAG_TOUCH_SEC`)을 5분 넘게 늘리지 말 것.
- 진행 중 작업 수는 `laptop/watchdog/busy-count.sh <루다 폴더> <써봄 폴더>`(출력 "루다 써봄", 못 읽으면 -1)를 같이 쓴다. 앱의 표 이름이 바뀌면 이 파일 하나만 고친다(써봄은 `app.ops busy`가 들어간 뒤로는 써봄 쪽에서 관리).
- `wsl --shutdown`은 deploy.sh가 하지 않는다(여기서만).

## cmd 파일을 고칠 때 (12-03에 알게 된 것)
- **진입 스크립트(`watchdog.cmd`·`host-check.cmd`·`..\inside-check.cmd`·`..\install-*.cmd`)의 첫머리는 그대로 둔다**: 코드페이지를 65001로 바꾼 뒤 자기 자신을 새 cmd로 다시 부른다(`cmd.exe /d /c ""%~f0" --utf8"`). 그 위에는 한글을 두지 않는다.
  - 까닭: 한국어 Windows(코드페이지 949)에서 새로 뜬 cmd는 한글(UTF-8)이 든 줄을 잘못 끊어 읽어 **주석 조각을 명령으로 돌린다**. 파일 중간에서 `chcp 65001`을 해도 그 cmd는 계속 잘못 읽는다. 65001인 콘솔에서 새로 뜬 cmd는 제대로 읽는다. 이 PC의 새 콘솔에서 12-03 이전 `watchdog.cmd`를 돌리면 `'?busy-count.sh).'은(는) 내부 또는 외부 명령...` 같은 오류가 매번 4줄 났다(화면이 숨겨져 있어 그동안 안 보였다. 엉뚱한 조각이 실제 명령과 겹치지 않아 탈이 없었을 뿐이다).
  - `config.cmd`·`wsl-bg.cmd`는 다시 불린 스크립트가 부르는 파일이라 그대로 둔다(혼자 돌리지 않는다).
- cmd 변수 이름은 대소문자를 가리지 않는다(`paused`와 `PAUSED`는 같은 변수).
- `wsl.exe`는 실패할 때 `-1`로 끝나기도 한다. `if errorlevel 1`은 음수를 실패로 못 본다 → `if not "%errorlevel%"=="0"`.
- `.cmd`·`.ps1`은 CRLF(`.gitattributes`). Git Bash의 `sed`로 고치면 LF가 되어 cmd가 엉뚱하게 돈다.

## 로그의 한글이 깨져 보일 때
`1분 만���`처럼 보인 적이 있다. 이 PC에서 12-03 이전·이후 `watchdog.cmd`를 새 콘솔에서 여러 번 돌려 로그 파일의 바이트를 확인했는데 **파일에는 깨진 글자가 없었다**(시험이 매번 UTF-8로 엄격하게 읽어 확인한다). 그래서 파일이 아니라 **보는 쪽**에서 깨진 것으로 본다: 한글 한 자(3바이트)가 화면에 내보내는 덩어리 경계에 걸리면 `���`가 된다(`type`이나 터미널을 거쳐 읽을 때). 노트북에서 가리는 법(WSL이 켜져 있을 때, cmd):
```
wsl -d Ubuntu --exec sh -c "iconv -f utf-8 -t utf-8 /mnt/c/Users/young/AppData/Local/infra-watchdog/watchdog.log >/dev/null && echo 파일은 멀쩡함"
```
"파일은 멀쩡함"이 나오면 보는 쪽 문제다(이때는 `wsl -d Ubuntu --exec tail -n 30 /mnt/c/Users/young/AppData/Local/infra-watchdog/watchdog.log`로 보면 안 깨진다). `iconv`가 오류를 내면 파일 자체가 깨진 것이니 monitor 담당에게 알린다. **실제 노트북에서는 확인 안 함.**

## 시험 (이 PC에서, 실제 노트북 아님)
시험 도구는 `tests/`에 있다. 실제 WSL·작업 스케줄러·앱은 건드리지 않는다.
```
python laptop\watchdog\tests\test_watchdog.py
sh laptop/watchdog/tests/busy_count_test.sh
```
- **CI에서도 돈다**(`.github/workflows/ci.yml`): `busy_count_test.sh`는 ubuntu 러너에서, `test_watchdog.py`는 "watchdog 시험(Windows)"(windows-latest)에서. Windows 쪽은 실패해도 전체를 막지 않고 경고만 낸다(영어 Windows라 이 PC·노트북과 날짜 꼴·코드페이지가 달라서). 12-03 CI #1에서 실패했고, 영어 Windows에서 틀리는 것으로 확인된 한 곳(로그의 날짜 꼴을 한국어 꼴로 견주던 시험)과 느린 러너에서 걸릴 수 있는 기다림 시간(3초 → 8초)을 고쳤다. **실패 기록을 직접 보지는 못했으므로** 다음 CI에서도 실패하면 그 작업의 "시험 돌리기" 단계 기록(FAIL·ERROR 덩어리)이 필요하다.
- `test_watchdog.py`(Windows, 파이썬 3.9 이상, 10분쯤. CI에서는 12-10에 7~8분이었고 12-12에 바깥 연결 시험을 더함): `WSL_EXE`를 `tests\fake-wsl.cmd`로, `TASKLIST_EXE`를 `tests\fake-tasklist.cmd`로 바꾸고 로컬 HTTP 서버를 health 주소로 써서 `watchdog.cmd`를 회차마다 실제로 돌린다. **작업 스케줄러처럼 매번 새 콘솔(숨김)**에서 돌리므로 코드페이지 문제도 걸린다. 스크립트가 화면에 한 글자라도 내면 실패로 본다. 하나만 돌리기: `python laptop\watchdog\tests\test_watchdog.py WatchdogTest.test_pause_flag`
- `busy_count_test.sh`(Git Bash나 WSL): 가짜 `docker`로 `busy-count.sh`를 돌린다.
- `heal_test.sh`(WSL·Linux, CI ubuntu. `test_watchdog.py`는 이것을 부르지 않는다: Windows Git Bash에서 2분을 넘김): 가짜 `docker`·`nsenter`·`curl`·`systemctl`·`pgrep`으로 `heal.sh`·`outbound-check.sh`를 돌린다. 시각은 `HEAL_NOW`로 1분씩 넘긴다.
- 가짜 `wsl`의 행동은 임시 폴더의 파일로 정한다(`running` = 켜져 있음, `start_mode` = ok/fail/hang, `busy` 등. `fake-wsl.cmd` 머리말 참고).

시험하는 경우:
- 예전부터: 중계 꼬임 3분 → 진행 중 작업 기다림 → 0개 되면 WSL 다시 켬 / 30분(시험은 2분) 기다려도 안 끝나면 다시 켬 / WSL 안에서도 실패 → 3분에 컨테이너, 12분에 WSL / 배포 표시 있으면 쉼, 긴 배포는 계속 쉼, 시각이 그대로인 표시는 기준 뒤 무시, 다시 새로 고쳐지면 다시 쉼 / 써봄 주소 둘 중 하나만 200이어도 정상 / 둘 다 실패 + WSL 안 200 → 중계 꼬임 / WSL 굳음 → 다시 켬, 5분 안에 또 굳으면 지켜봄 / `busy-count.sh` 8가지.
- 12-03에 더한 것: WSL 꺼짐 + 배포 표시 → 끄기 없이 켜고 표시 무시 / 켜져 있는지 모르면 예전처럼 쉼 / WSL을 못 켬 → 10회차에 4번만 시도(1·3·6·10회차), `--shutdown` 0번, 로그에 `E_FAIL` / 그사이 누가 켜면 바로 평소대로 / 굳어서 껐는데 안 켜짐 → 끄기를 되풀이하지 않음 / 멈춤 표시 → `wsl`을 한 번도 안 부름, 지우면 다시 감시 / 디스크: `dir`로 잰 값이 이 PC 실제 값과 같음, 기준 아래 → 로그 1시간 1번·돌아옴, `dir` 실패 → WSL `df`, 둘 다 실패 → "못 잼", 재려고 WSL을 켜지 않음 / 연결기 PID 살아 있음·죽음(3분째 로그)·python이 아닌 번호·파일 없음 / 연결 상태 주소(숫자 넷·다섯, 999999·-1은 모름, 숫자가 아니면 못 읽음, 붙음 0이 3분 이어지면 로그·배포 중에는 안 셈) / Aside 수(명령줄 도구는 안 셈), 자동 켜기 꺼짐(기본) → 안 켬, 켜짐 → 조건이 맞을 때만 켬·다시 안 켬·횟수 제한, 실행 파일 없음, `tasklist` 실패 / 첫 실패 로그에 curl 코드·시간·WSL 안 응답 / 로그가 올바른 UTF-8 / `inside.prom`의 길별 curl 코드 / `agents-memory.ps1`이 겹친 연결기 둘을 셈 / 줄바꿈·대시보드 JSON·진입 스크립트 머리.
- My GPT(12-03): 운영 폴더 없음 → 4회차 동안 로그·`docker`·WSL 안 확인·`mygpt` 지표 모두 없음(`laptop_app_installed 0`만) / 설치됨·정상 → 지표 생김 / 안 됨(WSL 안에서도) → 3분에 `my-gpt` 컨테이너만, 14분까지 `--shutdown` 0번·`busy-count.sh` 0번, 정한 간격마다 컨테이너만 한 번씩 더 / My GPT만 중계 꼬임 → 13분 동안 아무것도 안 함(로그 한 줄) / 루다 중계 꼬임은 My GPT가 있어도 예전처럼 WSL 다시 켬 / 배포 표시·멈춤 표시 중에는 My GPT도 안 건드림.

- 빌드 안 함(12-03): 이미지 없음 → `app-up.sh` 끝 코드 3 → 로그 한 줄·`image_missing 1`·컨테이너 다시 띄운 횟수 0, 14분까지 `--shutdown` 0번, 이미지가 생기면 다음 차례에 띄움 / 띄우기 실패(코드 5) → 로그 / My GPT 폴더만 있고 `.env` 없음 → 조용히 건너뜀 / `.env`는 있고 이미지 없음 → 로그 한 줄뿐 / watchdog 쪽 스크립트에 `--no-build` 없는 `up`이나 빌드 명령이 없는지(글자 검사).
- 바깥 연결·heal(12-12, `OutboundTest`): 정상 → 로그 없음·지표 여섯 줄·`heal.sh 1 1 0 1 1 …`(root, `timeout 35`) / Windows OK·WSL 둘 실패 → 4분까지 안 켬, 5분에 WSL 다시 켬(그 회차엔 heal.sh 안 부름), 다시 켠 뒤 5분 안 셈, 1시간 안에는 또 안 켬(로그 한 줄) / 쉬는 시간이 3→6→6분(줄인 값)으로 늘고, 정상이 4분 이어지면 3분으로 되돌림(중간에 꼬임 1분이 끼면 다시 셈, 1곳만 못 닿음은 정상) / 4분에 돌아오면 처음부터 / Windows도 실패 → 아무것도 안 함(로그 한 줄·돌아옴 한 줄) / Windows 하나만 실패 → 안 켬 / 진행 중 작업 기다림 / 배포 표시·멈춤 표시 → `outbound-check.sh`·`heal.sh` 안 부름, 없어진 뒤 5분 다시 셈 / `OUTBOUND_WSL_RESTART=0` → 로그만 / WSL 쪽 못 읽음 → 안 셈·heal 안 부름 / heal 인자(gh·cf·오래된 배포 표시·설정·My GPT 폴더) / WSL 다시 켜기를 기다리는 동안 heal 안 부름 / heal 출력 → 로그·지표, 멈춤 중에는 누적 횟수만, END 없는 출력은 버림(로그 한 번).
- `heal_test.sh`: cloudflared 연결 0 → 3회차까지 안 켬·4회차(3분)에 그 앱만 restart, 30분에 2번까지(그만둔다는 로그 한 번), 30분 지나면 다시 / WSL 바깥 막힘·배포 표시·`HEAL_CLOUDFLARED=0` → 안 켬, 풀린 뒤 3분 다시 셈 / 오래 안 불림 → 처음부터 / 메트릭 못 읽음 → 로그(마지막 등록 뒤 연결 오류 → 안 붙음, ERR 뒤 등록 → 붙음, 조용함 → 붙음, origin·`Request failed`·다른 ERR만 → 붙음) / 컨테이너·폴더 없음 / 러너 ERR 6분째 → 그 러너만 `systemctl restart`, 4분째·끝난 ERR·다시 붙은 줄 뒤 → 안 켬, `Runner.Worker` 있음(경로가 달라도)·`pgrep` 실패·없음·WSL→GitHub 실패·배포 표시·`HEAL_RUNNER=0`·`.service` 없음 → 안 켬, 30분 2번 / 출력 형식(지표 줄·`!`·`%` 없음) / `outbound-check.sh`(`-4`, 시간 제한, 000, 스스로 못 잼(mktemp 실패·curl 없음) → 빈 출력) / 안 timeout이 모두 35초보다 짧음.
- `app_up_test.sh`(Git Bash나 WSL, 가짜 `docker`): 이미지 다 있음 → `up -d --no-build` + `restart` / 하나 없음 → 3, `up` 안 부름 / docker 응답 없음 → 7 / 이미지 목록 못 읽음(옛 compose) → `--no-build`로 그냥 띄움 / `up` 실패 5 / `restart` 실패 6 / 폴더 없음 4. `test_watchdog.py`가 `sh`가 있으면 이 시험과 `busy_count_test.sh`도 같이 돌린다(CI의 Windows 러너 포함).

2026-12-03 결과(이 PC): `test_watchdog.py` 52개 통과, `app_up_test.sh` 17개 통과, `busy_count_test.sh` 8개 통과. 실제 `tasklist`·`dir`·`wsl -l -q`(읽기만)로도 이 PC에서 값이 맞게 나왔다.

## 실제 노트북에서 확인 (사용자, 파일을 받은 뒤)
실제 노트북: 2026-12-02 사용자가 옮기는 순서 1~3을 했고 첫 결과가 정상이었다. 12-03 01:22에 중계 꼬임을 스스로 풀었다(첫 실제 자동 복구). **12-03에 더한 것은 실제 노트북에서 아직 확인 안 함.** `main`에 합쳐져 Deploy가 받은 뒤(또는 손으로 `git pull`한 뒤) 2분쯤 지나 보통 cmd에서:
```
type C:\ProgramData\infra-metrics\host.prom
findstr "wsl_state wsl_ok paused" C:\ProgramData\infra-metrics\watchdog.prom
D:\prod\infra\laptop\inside-check.cmd
```
- `host.prom`: `laptop_disk_measured{volume="C:"} 1`·`{volume="D:"} 1`, `laptop_disk_free_bytes`가 실제 남은 공간과 비슷, `laptop_agent_pid_alive` 둘 다 1, `laptop_agent_connected{app="ruda"} 1`·`{app="sseobom"} 1`(-1이면 주소가 응답하지 않는 것: 서버가 내려갔거나 주소가 바뀜), `laptop_agent_logged_out_services{app="sseobom"} 0`(1 이상이면 Aside에서 그 서비스에 다시 로그인), `laptop_aside_processes{image="Aside.exe"}`가 Aside를 켜 둔 동안 1 이상(19쯤).
- `watchdog.prom`: `laptop_watchdog_wsl_state 1`(**-1이면 "켜져 있는지 묻기"가 이 노트북에서 안 되는 것** → monitor 담당에게 알림. 그때도 예전 규칙대로는 돈다), `laptop_watchdog_wsl_ok 1`, `laptop_watchdog_paused 0`.
- 바깥 연결·heal(12-12 넣음, **실제 노트북에서 아직 확인 안 함**): `findstr "outbound cloudflared runner" C:\ProgramData\infra-metrics\watchdog.prom`에서 `laptop_outbound_ok` 여섯 줄이 모두 1, `laptop_cloudflared_ok` 앱마다 1·`laptop_cloudflared_connections` 4쯤(**-1이면 메트릭을 못 읽어 로그로 보는 것** → `wsl -d Ubuntu -u root --exec sh -c "command -v nsenter"`로 nsenter가 있는지 보고 monitor 담당에게 알림), `laptop_runner_ok` 넷 다 1(-1이면 `_diag` 로그를 못 찾은 것: `RUNNER_ROOT` 확인). `.service` 파일이 있는지: `wsl -d Ubuntu --exec sh -c "cat /home/young/actions-runner/*/.service"`.
- `inside-check.cmd`를 손으로 돌렸을 때 **화면에 아무 글자도 안 나오면** 정상(주석이 명령으로 읽히던 문제가 없는 것). `watchdog.cmd`는 손으로 돌리지 않는다(스케줄러 것과 겹침).
- Aside 자동 켜기를 켜기 전에(사용자가 정한 뒤): Aside를 닫고 `conhost.exe --headless cmd.exe /c start "" "C:\Program Files\Aside\Application\Aside.exe"`를 실행해 **보이는 창으로 뜨는지** 본다.
