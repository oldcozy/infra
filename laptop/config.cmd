@echo off
rem 노트북 쪽 감시 스크립트가 같이 쓰는 설정. 비밀값은 넣지 않는다.
rem 경로·이름이 노트북과 다르면 여기만 고친다. 이미 환경변수로 정해져 있으면 그 값을 쓴다(시험용).
rem 노트북에서만 다르게 둘 값(예: ASIDE_AUTOSTART=1)은 이 파일을 고치지 말고 옆에 config.local.cmd를 만들어
rem   set "ASIDE_AUTOSTART=1"  처럼 적는다(이 파일을 고치면 다음 git pull이 막힌다). 거기 적은 값이 먼저다.
if exist "%~dp0config.local.cmd" call "%~dp0config.local.cmd"

rem windows_exporter textfile 폴더(install-exporter.cmd의 TEXTFILE_DIRS와 같아야 한다)
if not defined METRICS_DIR set "METRICS_DIR=C:\ProgramData\infra-metrics"
rem 기록(watchdog.log, memory.log, 상태 파일)
if not defined STATE_DIR set "STATE_DIR=%LOCALAPPDATA%\infra-watchdog"
rem 배포 중 표시 파일. 있으면 watchdog은 다시 켜기를 쉰다. 배포(deploy.sh)가 받기 직전에 만들고 1분마다 시각을 새로 고치며 끝·실패·취소 때 지운다.
rem 시각이 DEPLOY_MAX_PAUSE분 넘게 그대로면(배포가 죽고 남은 표시) 무시한다. WSL이 꺼져 있는 것이 확인되면 바로 무시한다.
rem WSL에서 보면 /mnt/c/ProgramData/infra-deploy/deploying
if not defined DEPLOY_FLAG set "DEPLOY_FLAG=C:\ProgramData\infra-deploy\deploying"
rem 멈춤 표시 파일. 있으면 watchdog은 아무것도 하지 않는다(WSL을 켜지도 끄지도 않음, 지표·로그만). 사람이 WSL·디스크를 손볼 때 만든다.
rem   만들기: echo 손보는 중> C:\ProgramData\infra-deploy\watchdog.pause     지우기: del C:\ProgramData\infra-deploy\watchdog.pause
if not defined PAUSE_FLAG set "PAUSE_FLAG=C:\ProgramData\infra-deploy\watchdog.pause"

if not defined WSL_DISTRO set "WSL_DISTRO=Ubuntu"
rem 시험할 때만 가짜로 바꾼다(빈칸 없는 경로)
if not defined WSL_EXE set "WSL_EXE=wsl.exe"
if not defined TASKLIST_EXE set "TASKLIST_EXE=tasklist.exe"

rem health 주소는 "연결기가 실제로 쓰는 길"로 본다(Windows에서 curl.exe).
rem   <앱>_HEALTH      첫째 주소
rem   <앱>_HEALTH_ALT  둘째 주소(비면 첫째만 본다). 둘 중 하나라도 200이면 정상
rem   <앱>_HEALTH_WSL  3분 실패했을 때 WSL 안에서 불러 볼 주소(WSL 안의 127.0.0.1 포트. Tailscale 주소는 WSL 안에서 닿는지 알 수 없다)

rem 루다(import-auto): 12-03부터 연결기가 써봄처럼 Tailscale 주소를 먼저, 안 되면 127.0.0.1:8100을 쓴다(run_agent.cmd의 AGENT_SERVER).
rem   12-03 13:54~ Windows 127.0.0.1 → WSL 중계(virtioproxy)가 10~20초씩 끊김(같은 순간 Tailscale 주소는 200). 12-01 장애도 127.0.0.1 길에서 났다.
rem   노트북 Tailscale 주소가 바뀌면 SSEOBOM_HEALTH와 함께 여기도 고친다
if not defined RUDA_HEALTH set "RUDA_HEALTH=http://100.118.184.104:8100/api/health"
if not defined RUDA_HEALTH_ALT set "RUDA_HEALTH_ALT=http://127.0.0.1:8100/api/health"
if not defined RUDA_HEALTH_WSL set "RUDA_HEALTH_WSL=http://127.0.0.1:8100/api/health"
if not defined RUDA_DIR set "RUDA_DIR=/mnt/d/prod/ruda"
if not defined RUDA_SERVICE set "RUDA_SERVICE=backend"

rem 써봄(blog-auto): 연결기가 이 PC의 Tailscale 주소를 쓴다(써봄 .env의 TRIAL_AGENT_API_BASE).
rem   Aside가 일하는 동안 127.0.0.1:8000은 거부·끊김이 난 기록이 있다(11-19: 루프백 25번 중 0번, 같은 시각 Tailscale 주소는 25번 성공).
rem   그래서 Tailscale 주소를 먼저, 127.0.0.1을 둘째로 본다. 노트북 Tailscale 주소가 바뀌면 여기를 고친다.
if not defined SSEOBOM_HEALTH set "SSEOBOM_HEALTH=http://100.118.184.104:8000/health"
if not defined SSEOBOM_HEALTH_ALT set "SSEOBOM_HEALTH_ALT=http://127.0.0.1:8000/health"
if not defined SSEOBOM_HEALTH_WSL set "SSEOBOM_HEALTH_WSL=http://127.0.0.1:8000/health"
if not defined SSEOBOM_DIR set "SSEOBOM_DIR=/mnt/d/prod/app"
if not defined SSEOBOM_SERVICE set "SSEOBOM_SERVICE=backend"

rem My GPT(my-gpt): 세 번째 앱(12-03 넣음. 노트북에는 아직 없음). 연결기·진행 중 작업 개념이 없다. 주소 하나
rem   MYGPT_WIN_DIR        운영 폴더(Windows에서 본 경로). **이 폴더나 그 안의 .env가 없으면 아직 설치 전으로 보고 조용히 건너뛴다**(확인·로그·지표 없음)
rem   MYGPT_NO_WSL_RESTART 1이면 이 앱이 안 될 때 그 컨테이너만 다시 띄운다. WSL 다시 켜기(중계 꼬임 3분·12분) 판단에는 넣지 않는다
rem                        (wsl --shutdown은 루다·써봄을 함께 끊는다. My GPT 하나 때문에 둘을 끊지 않는다)
rem   코덱스 로그인 풀림·한도 소진은 health에 안 나타난다(다시 띄워도 안 낫는 상태라 앱이 일부러 뺐다) → watchdog은 모른다
if not defined MYGPT_HEALTH set "MYGPT_HEALTH=http://127.0.0.1:8200/health"
if not defined MYGPT_HEALTH_WSL set "MYGPT_HEALTH_WSL=http://127.0.0.1:8200/health"
if not defined MYGPT_DIR set "MYGPT_DIR=/mnt/d/prod/my-gpt"
if not defined MYGPT_WIN_DIR set "MYGPT_WIN_DIR=D:\prod\my-gpt"
if not defined MYGPT_SERVICE set "MYGPT_SERVICE=my-gpt"
if not defined MYGPT_NO_WSL_RESTART set "MYGPT_NO_WSL_RESTART=1"

rem watchdog 기준(1분마다 돈다고 보고 '연속 실패 횟수 = 분')
rem   RESTART_AFTER분 실패(주소가 둘이면 둘 다 실패) → 그 앱 컨테이너 다시 띄움(WSL 안에서는 응답하면 Windows 중계 꼬임으로 보고 WSL 다시 켜기로)
rem   WSL_AFTER분 실패 → WSL 다시 켬. 진행 중 작업이 있으면 BUSY_MAX_WAIT분까지 기다림
if not defined RESTART_AFTER set "RESTART_AFTER=3"
if not defined WSL_AFTER set "WSL_AFTER=12"
rem WSL을 다시 켜지 않는 앱(<앱>_NO_WSL_RESTART=1)은 RESTART_AFTER분에 컨테이너를 다시 띄운 뒤에도 안 되면 이 분마다 한 번 더 띄운다
if not defined NOWSL_RETRY_EVERY set "NOWSL_RETRY_EVERY=30"
if not defined BUSY_MAX_WAIT set "BUSY_MAX_WAIT=30"
rem 배포 표시 시각이 이 분 넘게 그대로면 무시. 살아 있는 배포는 60초마다 새로 고치므로(deploy.sh DEPLOY_FLAG_TOUCH_SEC) 10분이면 열 번 놓친 것
if not defined DEPLOY_MAX_PAUSE set "DEPLOY_MAX_PAUSE=10"
rem WSL을 다시 켠 뒤 이 횟수(분) 동안은 'WSL 응답 없음'으로 또 다시 켜지 않는다(켜지는 중일 수 있음)
if not defined WSL_COOLDOWN set "WSL_COOLDOWN=5"
rem WSL을 켜려 했는데 못 켰을 때 다음 시도까지 쉬는 분(1번째 실패 뒤, 2번째 실패 뒤, ...). 마지막 값이 되풀이된다.
rem   C 드라이브가 가득 차 못 켜지는 때(12-02)처럼 되풀이해도 소용없는 경우에 방해하지 않으려고 둔다
if not defined WSL_RETRY_WAITS set "WSL_RETRY_WAITS=1 2 5 10 30"
rem 기다리는 초: WSL 응답(굳음 판단), 다시 켠 뒤 응답, wsl --shutdown 뒤 쉼, 켜져 있는지 묻기(wsl -l)
if not defined WSL_PING_SEC set "WSL_PING_SEC=60"
if not defined WSL_START_SEC set "WSL_START_SEC=120"
if not defined WSL_SHUTDOWN_WAIT_SEC set "WSL_SHUTDOWN_WAIT_SEC=10"
if not defined WSL_STATE_SEC set "WSL_STATE_SEC=20"

rem ---- 바깥 연결(watchdog.cmd, 12-12 장애 뒤에 더함) ----
rem 매 회차 Windows(curl.exe -4)와 WSL 안(curl -4, outbound-check.sh)에서 같은 바깥 주소 셋에 붙어 본다. HTTP 코드가 나오면 닿은 것(000이면 못 닿음).
rem 12-12 10:44 WSL 바깥 통로(virtioproxy)가 꼬여 cloudflared·러너·My GPT가 끊겼는데 Windows 쪽은 멀쩡했다(HANDOFF 5-9).
rem   1번은 GitHub(러너 판단에 씀), 3번은 Cloudflare(cloudflared 판단에 씀). 주소에는 ? * , ; = 와 빈칸을 넣지 않는다(cmd for가 나눔)
if not defined OUTBOUND_1_NAME set "OUTBOUND_1_NAME=github"
if not defined OUTBOUND_1_URL set "OUTBOUND_1_URL=https://api.github.com"
if not defined OUTBOUND_2_NAME set "OUTBOUND_2_NAME=openai"
if not defined OUTBOUND_2_URL set "OUTBOUND_2_URL=https://api.openai.com"
if not defined OUTBOUND_3_NAME set "OUTBOUND_3_NAME=cloudflare"
if not defined OUTBOUND_3_URL set "OUTBOUND_3_URL=https://cloudflare.com/cdn-cgi/trace"
rem 붙기 제한 초, 전체 제한 초(주소 하나마다)
if not defined OUTBOUND_CONNECT_SEC set "OUTBOUND_CONNECT_SEC=3"
if not defined OUTBOUND_MAX_SEC set "OUTBOUND_MAX_SEC=5"
rem "Windows는 셋 다 닿는데 WSL은 둘 이상 못 닿음"이 이 분 동안 이어지면 WSL 바깥 통로 꼬임으로 보고 WSL 다시 켜기로 보낸다
rem   (진행 중 작업 기다림·배포 표시·멈춤 표시·다시 켠 뒤 쉼은 다른 WSL 다시 켜기와 같다). Windows도 못 닿으면 노트북 인터넷 문제라 아무것도 안 함
if not defined OUTBOUND_WSL_AFTER set "OUTBOUND_WSL_AFTER=5"
rem 이 까닭으로 WSL을 다시 켠 뒤 이 분 동안은 같은 까닭으로 또 켜지 않는다(다시 켜도 안 풀리는 꼬임이면 앱만 자꾸 끊기므로. 로그만).
rem   다시 켤 때마다 쉬는 시간을 두 배로 늘린다(60→120→240분, 그 뒤는 OUTBOUND_WSL_HOLD_MAX분 그대로. 12-12 메인 결정).
rem   바깥 연결이 OUTBOUND_WSL_HOLD_RESET분 이어서 정상이면 다음 쉬는 시간을 다시 OUTBOUND_WSL_HOLD분으로 되돌린다
if not defined OUTBOUND_WSL_HOLD set "OUTBOUND_WSL_HOLD=60"
if not defined OUTBOUND_WSL_HOLD_MAX set "OUTBOUND_WSL_HOLD_MAX=240"
if not defined OUTBOUND_WSL_HOLD_RESET set "OUTBOUND_WSL_HOLD_RESET=60"
rem 0이면 WSL 바깥 꼬임을 재고 로그만 남긴다(WSL 다시 켜기로 보내지 않음)
if not defined OUTBOUND_WSL_RESTART set "OUTBOUND_WSL_RESTART=1"

rem ---- cloudflared·러너만 꼬임(heal.sh, WSL root) ----
rem WSL 바깥 연결은 정상인데 앱 cloudflared가 3분 넘게 Cloudflare에 못 붙으면 그 앱만 docker compose restart cloudflared,
rem WSL→GitHub은 정상인데 러너가 5분 넘게 GitHub에 못 붙으면(작업 중이 아닐 때) 그 러너 서비스만 systemctl restart. 둘 다 30분에 2번까지.
rem 0이면 재기·로그만 한다(다시 켜지 않음)
if not defined HEAL_CLOUDFLARED set "HEAL_CLOUDFLARED=1"
if not defined HEAL_RUNNER set "HEAL_RUNNER=1"
rem 러너 폴더(WSL 경로)와 이름(쉼표로). 이름마다 <폴더>/<이름>/_diag/Runner_*.log와 .service(svc.sh install이 만든 서비스 이름)를 본다
if not defined RUNNER_ROOT set "RUNNER_ROOT=/home/young/actions-runner"
if not defined RUNNER_NAMES set "RUNNER_NAMES=infra,ruda,sseobom,mygpt"
rem heal.sh 전체를 기다리는 최대 초(docker가 안 답해도 watchdog 한 회차가 1분을 넘지 않게. heal.sh 안쪽 제한은 이보다 짧다)
if not defined HEAL_MAX_SEC set "HEAL_MAX_SEC=35"

rem ---- 디스크 남은 공간(host-check.cmd) ----
rem 볼 드라이브 글자(빈칸으로 나눔)와 드라이브마다 기준(GB). 이보다 적으면 watchdog.log에 한 줄(DISK_WARN_EVERY분에 한 번).
rem 배포 전 확인 기준(ci-cd/deploy.sh)이 C 10GB·D 20GB라서 그보다 먼저 알리게 C 15·D 30으로 둔다
if not defined DISK_DRIVES set "DISK_DRIVES=C D"
if not defined DISK_MIN_GB_C set "DISK_MIN_GB_C=15"
if not defined DISK_MIN_GB_D set "DISK_MIN_GB_D=30"
if not defined DISK_WARN_EVERY set "DISK_WARN_EVERY=60"

rem ---- 연결기(host-check.cmd) ----
rem 연결기가 시작할 때 자기 PID를 적는 파일(배포와 같은 파일). 이 PID가 python으로 살아 있는지 tasklist로 본다
if not defined RUDA_AGENT_PIDFILE set "RUDA_AGENT_PIDFILE=C:\ProgramData\infra-deploy\ruda-agent.pid"
if not defined SSEOBOM_AGENT_PIDFILE set "SSEOBOM_AGENT_PIDFILE=C:\ProgramData\infra-deploy\sseobom-agent.pid"
rem PID가 이 분 동안 계속 죽어 있으면 watchdog.log에 한 줄(배포가 연결기를 바꿔 켜는 1분쯤은 정상이라 바로 적지 않음)
if not defined AGENT_PID_DEAD_LOG set "AGENT_PID_DEAD_LOG=3"
rem 연결 상태 주소(앱이 알려 준다. 비어 있으면 안 봄). 로그인 없이 200, 본문 첫 줄에 숫자 넷이나 다섯:
rem   "붙음(1/0) 연결기수 마지막응답뒤초 진행중작업수 [로그인풀린서비스수]"   예: 1 1 12 0
rem   마지막응답뒤초가 999999(루다: 서버가 켜진 뒤 한 번도 못 들음)나 -1(써봄 제안: 기록 없음)이면 "모름"으로 본다
rem   200이 아니면(써봄은 DB를 못 읽으면 503과 "-1 -1 -1 -1 -1") "못 물어봄"으로 본다. 둘째 줄부터는 읽지 않는다(써봄은 둘째 줄이 한글 칸 설명)
rem   <앱>_AGENT_STATUS      첫째 주소
rem   <앱>_AGENT_STATUS_ALT  둘째 주소(비면 첫째만). 첫째가 응답하지 않거나 200이 아닐 때만 본다. health와 같은 생각(둘 중 하나)
rem 루다: import-auto 5b09bfd(12-03)부터 있음. 숫자 넷. health와 같은 순서(Tailscale 먼저, 안 되면 127.0.0.1)
if not defined RUDA_AGENT_STATUS set "RUDA_AGENT_STATUS=http://100.118.184.104:8100/api/agent/status.txt"
if not defined RUDA_AGENT_STATUS_ALT set "RUDA_AGENT_STATUS_ALT=http://127.0.0.1:8100/api/agent/status.txt"
rem 써봄: blog-auto f6f803c(12-03)부터 있음. 숫자 다섯(다섯째 = 로그인이 풀린 서비스 수).
rem   health와 같은 순서: Tailscale 주소 먼저(Aside가 일하는 동안 127.0.0.1:8000이 거부되는 일이 있음), 안 되면 127.0.0.1
rem   노트북 Tailscale 주소가 바뀌면 SSEOBOM_HEALTH와 함께 여기도 고친다
if not defined SSEOBOM_AGENT_STATUS set "SSEOBOM_AGENT_STATUS=http://100.118.184.104:8000/health/agent.txt"
if not defined SSEOBOM_AGENT_STATUS_ALT set "SSEOBOM_AGENT_STATUS_ALT=http://127.0.0.1:8000/health/agent.txt"
rem 붙음이 0인 채로 이 분 동안 이어지면 watchdog.log에 한 줄(배포 표시가 있는 동안은 세지 않음: 백엔드를 다시 켠 직후 잠깐은 0이 정상)
if not defined AGENT_OFF_LOG set "AGENT_OFF_LOG=3"

rem ---- Aside(host-check.cmd) ----
rem 프로세스 이름(tasklist의 이미지 이름, 대소문자 그대로). 브라우저 본체 Aside.exe는 켜져 있으면 여러 개(12-03 노트북: 19개), 0개면 꺼진 것.
rem 명령줄 도구 aside.exe(소문자)는 세지 않는다. 안 보려면 config.local.cmd에서 set "ASIDE_IMAGE=" 로 비운다.
if not defined ASIDE_IMAGE set "ASIDE_IMAGE=Aside.exe"
if not defined ASIDE_DAEMON_IMAGE set "ASIDE_DAEMON_IMAGE=aside-daemon.exe"
rem 자동으로 다시 켜기. 기본은 끔(0): 켜도 로그인이 풀려 있으면 일을 못 하므로 며칠 지켜본 뒤 사용자가 1로 바꾼다(config.local.cmd)
rem   켜는 조건: Aside.exe 0개가 ASIDE_START_AFTER분 이어짐 + 멈춤 표시 없음 + 배포 표시 없음 + WSL 응답 + 진행 중 작업 0
rem   켠 뒤 ASIDE_RETRY_WAIT분은 다시 안 켠다. ASIDE_MAX_TRIES번 켜도 안 뜨면 그만둔다(Aside가 한 번 보이면 다시 셈)
if not defined ASIDE_AUTOSTART set "ASIDE_AUTOSTART=0"
if not defined ASIDE_EXE set "ASIDE_EXE=C:\Program Files\Aside\Application\Aside.exe"
if not defined ASIDE_START_AFTER set "ASIDE_START_AFTER=5"
if not defined ASIDE_RETRY_WAIT set "ASIDE_RETRY_WAIT=10"
if not defined ASIDE_MAX_TRIES set "ASIDE_MAX_TRIES=3"
exit /b 0
