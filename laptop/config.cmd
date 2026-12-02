@echo off
rem 노트북 쪽 감시 스크립트가 같이 쓰는 설정. 비밀값은 넣지 않는다.
rem 경로·이름이 노트북과 다르면 여기만 고친다. 이미 환경변수로 정해져 있으면 그 값을 쓴다(시험용).

rem windows_exporter textfile 폴더(install-exporter.cmd의 TEXTFILE_DIRS와 같아야 한다)
if not defined METRICS_DIR set "METRICS_DIR=C:\ProgramData\infra-metrics"
rem 기록(watchdog.log, memory.log, 상태 파일)
if not defined STATE_DIR set "STATE_DIR=%LOCALAPPDATA%\infra-watchdog"
rem 배포 중 표시 파일. 있으면 watchdog은 다시 켜기를 쉰다. 배포(deploy.sh)가 받기 직전에 만들고 1분마다 시각을 새로 고치며 끝·실패·취소 때 지운다.
rem 시각이 DEPLOY_MAX_PAUSE분 넘게 그대로면(배포가 죽고 남은 표시) 무시한다.
rem WSL에서 보면 /mnt/c/ProgramData/infra-deploy/deploying
if not defined DEPLOY_FLAG set "DEPLOY_FLAG=C:\ProgramData\infra-deploy\deploying"

if not defined WSL_DISTRO set "WSL_DISTRO=Ubuntu"
rem 시험할 때만 가짜로 바꾼다(빈칸 없는 경로)
if not defined WSL_EXE set "WSL_EXE=wsl.exe"

rem health 주소는 "연결기가 실제로 쓰는 길"로 본다(Windows에서 curl.exe).
rem   <앱>_HEALTH      첫째 주소
rem   <앱>_HEALTH_ALT  둘째 주소(비면 첫째만 본다). 둘 중 하나라도 200이면 정상
rem   <앱>_HEALTH_WSL  3분 실패했을 때 WSL 안에서 불러 볼 주소(WSL 안의 127.0.0.1 포트. Tailscale 주소는 WSL 안에서 닿는지 알 수 없다)

rem 루다(import-auto): 연결기가 127.0.0.1:8100을 쓴다(12-01 장애가 이 길에서 났다). 둘째 주소 없음
if not defined RUDA_HEALTH set "RUDA_HEALTH=http://127.0.0.1:8100/api/health"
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

rem watchdog 기준(1분마다 돈다고 보고 '연속 실패 횟수 = 분')
rem   RESTART_AFTER분 실패(주소가 둘이면 둘 다 실패) → 그 앱 컨테이너 다시 띄움(WSL 안에서는 응답하면 Windows 중계 꼬임으로 보고 WSL 다시 켜기로)
rem   WSL_AFTER분 실패 → WSL 다시 켬. 진행 중 작업이 있으면 BUSY_MAX_WAIT분까지 기다림
if not defined RESTART_AFTER set "RESTART_AFTER=3"
if not defined WSL_AFTER set "WSL_AFTER=12"
if not defined BUSY_MAX_WAIT set "BUSY_MAX_WAIT=30"
if not defined DEPLOY_MAX_PAUSE set "DEPLOY_MAX_PAUSE=30"
rem WSL을 다시 켠 뒤 이 횟수(분) 동안은 'WSL 응답 없음'으로 또 다시 켜지 않는다(켜지는 중일 수 있음)
if not defined WSL_COOLDOWN set "WSL_COOLDOWN=5"
exit /b 0
