# 서버 노트북 쪽 감시

서버 노트북(Windows)에 세 가지를 둔다. OCI Prometheus가 Tailscale로 가져간다(노트북은 인터넷에 문을 열지 않음).

| 무엇 | 파일 | 언제 |
|---|---|---|
| windows_exporter(CPU·메모리·디스크 + textfile) | `install-exporter.cmd`가 설치 | 서비스, 늘 |
| 안쪽 확인: Windows → 루다 `127.0.0.1:8100/api/health`, 써봄 `100.118.184.104:8000/health`(Tailscale, 첫째)·`127.0.0.1:8000/health`(둘째) | `inside-check.cmd` → `inside.prom` | 1분마다 |
| My GPT(세 번째 앱, `127.0.0.1:8200/health`): 안쪽 확인과 watchdog에 들어 있다. 운영 폴더 `D:\prod\my-gpt`와 그 안의 `.env`가 생기기 전에는 건너뛴다. 안 될 때는 그 컨테이너만 다시 띄우고 WSL은 끄지 않는다 | 위·아래 두 파일 | 1분마다 |
| watchdog 하나: WSL 꺼짐·굳음·health 실패 → 켬/다시 띄움/다시 켬 | `watchdog\watchdog.cmd` → `watchdog.prom` | 1분마다 |
| 바탕 확인: 디스크 남은 공간(C·D), 연결기 PID, Aside 프로세스 | `watchdog\host-check.cmd` → `host.prom` | 1분마다(watchdog이 부름. 따로 등록 안 함) |
| 메모리 기록·연결기 켜 두기 | `watchdog\agents-memory.ps1` → `memory.log`, `agents.prom` | 5분마다 |

OCI 서버가 아직 없으면 먼저 `oci-retry\README.md`(무료 ARM 자리 잡기 재시도, WSL 타이머)를 본다.

설정(경로·주소·기준 분)은 `config.cmd` 한 곳. 노트북에서만 다르게 둘 값(예: `set "ASIDE_AUTOSTART=1"`)은 `config.cmd`를 고치지 말고 옆에 `config.local.cmd`를 만들어 적는다(고치면 다음에 받을 때 막힌다). watchdog 규칙과 써봄 watchdog에서 옮기는 순서는 `watchdog\README.md`.

**WSL·디스크를 직접 손볼 때는 먼저 watchdog을 멈춘다**(멈춤 표시 파일 하나. `watchdog\README.md`의 "손볼 때는 먼저 멈춤 표시"):
```
echo 손보는 중> C:\ProgramData\infra-deploy\watchdog.pause
findstr paused C:\ProgramData\infra-metrics\watchdog.prom
del C:\ProgramData\infra-deploy\watchdog.pause
```
(둘째 줄이 `laptop_watchdog_paused 1`이면 멈춘 것. 다 손본 뒤 셋째 줄로 지운다.)

> 명령은 **cmd**에 붙여 넣는다(PowerShell 아님). "관리자"라고 적힌 곳만 관리자 권한 cmd.

## 할 일(순서대로, 사용자)

### 1. infra 받기 (보통 cmd)
빈칸 없는 경로에 둔다(작업 스케줄러 명령이 짧고 단순해짐).
```
git clone https://github.com/oldcozy/infra.git D:\prod\infra
```
이미 있으면 따로 받을 필요가 없다: **`main`에 push하면 자동으로 받아진다**(CI 통과 뒤 Deploy가 `D:\prod\infra`를 그 커밋으로 맞춤. `ci-cd/RUNNER.md` 11번, 러너 등록 뒤). 손으로 받을 때만 `cd /d D:\prod\infra && git pull`.
설치 스크립트(`install-tasks.cmd`·`install-exporter.cmd`)가 바뀌면 Deploy 요약에 "다시 실행해 주세요" 알림이 뜬다(작업 등록·설치는 자동으로 다시 하지 않는다).

### 2. windows_exporter 설치·방화벽 (관리자 cmd)
시작 → `cmd` 오른쪽 클릭 → 관리자 권한으로 실행:
```
D:\prod\infra\laptop\install-exporter.cmd
```
하는 일: `C:\ProgramData\infra-metrics` 폴더(일반 사용자 쓰기 권한) → windows_exporter 0.32.1 MSI 받기 → SHA256 확인 → 설치(포트 9182, textfile 켬) → 방화벽 규칙 "windows_exporter (Tailscale)"(9182, 원격 100.64.0.0/10만).

확인:
```
sc query windows_exporter
curl.exe -s http://127.0.0.1:9182/metrics | findstr /b windows_exporter_build_info
netsh advfirewall firewall show rule name="windows_exporter (Tailscale)"
```
`STATE : 4 RUNNING`, `windows_exporter_build_info{...} 1`, 규칙의 원격 IP `100.64.0.0/10`이면 된다.

### 3. 써봄 watchdog 끄기 (보통 cmd)
두 watchdog이 같이 돌면 둘 다 `wsl --shutdown`을 할 수 있다. 새 것을 켜기 **전에** 옛 것을 끈다. → `watchdog\README.md`의 "옮기는 순서" 1~2.

### 4. 작업 등록 (보통 cmd, Aside를 쓰는 그 계정)
```
D:\prod\infra\laptop\install-tasks.cmd
schtasks /run /tn "infra 안쪽 확인"
schtasks /run /tn "infra watchdog"
schtasks /run /tn "infra 메모리·연결기"
```
1~2분 뒤 확인:
```
type C:\ProgramData\infra-metrics\inside.prom
type C:\ProgramData\infra-metrics\watchdog.prom
type C:\ProgramData\infra-metrics\host.prom
type C:\ProgramData\infra-metrics\agents.prom
type "%LOCALAPPDATA%\infra-watchdog\memory.log"
curl.exe -s http://127.0.0.1:9182/metrics | findstr "laptop_inside_up windows_textfile_mtime"
```
`laptop_inside_up{...} 1`이 둘(앱마다 하나. 써봄은 두 주소 중 하나라도 200이면 1), `laptop_watchdog_wsl_ok 1`이면 된다. 주소별 결과는 `laptop_inside_path_up{app,path,target}`(path `main` = 첫째, `alt` = 둘째). 써봄 `alt`(127.0.0.1:8000)는 Aside가 일하는 동안 0일 수 있고, `main`이 1이면 정상이다. `host.prom`은 `laptop_disk_measured{volume="C:"} 1`·`{volume="D:"} 1`, `laptop_agent_pid_alive` 둘 다 1, `watchdog.prom`의 `laptop_watchdog_wsl_state 1`이면 된다(자세한 확인은 `watchdog\README.md` 끝). `watchdog.log`는 일이 있을 때만 줄이 생긴다(처음엔 없을 수 있음).

#### 안쪽 확인 지표(`inside.prom`)
| 지표 | 라벨 | 뜻 |
|---|---|---|
| `laptop_inside_up` | `app`, `port` | 앱마다. 주소 중 하나라도 200이면 1 |
| `laptop_inside_http_status`·`laptop_inside_duration_seconds` | `app`, `port` | 응답한 주소(없으면 첫째)의 HTTP 코드(0 = 응답 없음)·걸린 초 |
| `laptop_inside_path_up`·`_http_status`·`_duration_seconds` | `app`, `path`(`main`/`alt`), `target` | 주소마다. **마지막 시도** 값 |
| `laptop_inside_path_curl_exit` | 같음 | 주소마다 curl 끝 코드(0 정상, 7 거절, 28 시간 초과, 52 빈 응답, 56 연결 끊김). **마지막 시도** 값 |
| `laptop_inside_path_retried` | 같음 | 1 = 첫 시도가 1초 안에 56(연결 즉시 끊김)이라 1초 뒤 한 번 더 불렀다(결과와 상관없이) |
| `laptop_app_installed` | `app="mygpt"` | 0 = 아직 설치 전이라 안 봄 |

한 번 더 확인(2026-12-10): 12-09 감시 기록에서 세 앱이 같은 분에 함께 0(두 길 모두 curl 56·약 0.002초, 다음 분엔 정상)이 자주 나왔다. Windows→WSL 포트 중계가 가끔 연결을 바로 끊는 것으로 보고, **1초 안에 받은 56만** 모아 1초 한 번 쉬고 주소마다 딱 한 번(시간 제한 3초, `RETRY_MAX_SEC`) 다시 부른다. 다른 코드(7·28·52, 200 아닌 응답)와 1초 넘게 걸린 56은 다시 부르지 않는다(진짜 장애를 늦게 알리지 않게). 걸리는 시간은 최악(주소 다섯 다 10초 시간 초과) 약 50초로 전과 같고, 다섯 다 빠른 56이면 약 21초다. "다시 불러서 살아난 깜빡임"이 얼마나 자주 있는지는 `laptop_inside_path_retried == 1 and laptop_inside_path_curl_exit == 0`으로 본다.

watchdog은 `inside.prom`을 읽지 않고 스스로 curl을 부르므로(3분 실패 기준·WSL 다시 켜기 판단) 이 변경과 상관없다.

창이 1분마다 번쩍이면(`conhost --headless`가 안 먹는 Windows): `schtasks /query /tn "infra watchdog" /v /fo list`로 동작을 보고 알려 주세요.

### 4-1. WSL 안쪽 지표 걸기 (보통 cmd, 12-10 추가, 한 번)
WSL 안 메모리·컨테이너별 메모리·WSL DNS를 `wsl.prom`으로 쓰는 WSL 타이머(1분). watchdog과 따로 돌아서 실패해도 watchdog에는 영향이 없다. 설명은 `wsl-metrics\README.md`.
```
wsl -d Ubuntu -u root --cd /mnt/d/prod/infra --exec sh laptop/wsl-metrics/install.sh
type C:\ProgramData\infra-metrics\wsl.prom
```
Windows 쪽 VmmemWSL 메모리는 기존 `infra 메모리·연결기`(5분)가 `agents.prom`에 `laptop_wsl_vmmem_bytes`로 쓴다(작업을 새로 만들지 않음, 파일이 갱신되면 저절로).

### 5. OCI에서 확인
`monitor/SETUP.md` 7절. 그라파나 **서버 노트북** 대시보드의 "노트북", "안쪽 확인"이 초록이면 끝.

## 되돌리기
```
schtasks /change /tn "infra watchdog" /disable
schtasks /change /tn "infra 안쪽 확인" /disable
schtasks /change /tn "infra 메모리·연결기" /disable
```
그다음 `watchdog\README.md`의 "되돌리기"로 써봄 watchdog을 다시 켠다. windows_exporter는 설정 → 앱에서 제거, 방화벽 규칙은 `netsh advfirewall firewall delete rule name="windows_exporter (Tailscale)"`(관리자).

## 남기는 파일
- `C:\ProgramData\infra-metrics\*.prom` — windows_exporter가 읽음(매번 덮어씀)
- `%LOCALAPPDATA%\infra-watchdog\` — `watchdog.log`(1MB 넘으면 `watchdog.prev.log`로), `memory.log`(1MB 넘으면 `memory.prev.log`로), 숫자 하나짜리 상태 파일들
- `C:\ProgramData\infra-deploy\watchdog.pause` — 사람이 만드는 멈춤 표시(watchdog은 읽기만 한다)
- `D:\prod\infra\laptop\config.local.cmd` — 노트북에서만 쓰는 설정(사람이 만든다. 없어도 된다)
이 밖의 파일은 지우거나 옮기지 않는다.
