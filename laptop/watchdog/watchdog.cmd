@echo off
rem 서버 노트북 watchdog(하나로 합친 것). 작업 스케줄러 "infra watchdog"이 1분마다 실행한다.
rem wsl --shutdown(루다·써봄을 함께 끊음)은 여기 한 곳에서만 판단한다. 자세한 규칙은 laptop\watchdog\README.md.
rem   1) 배포 중 표시(%DEPLOY_FLAG%)가 있으면 쉰다. deploy.sh가 1분마다 파일 시각을 새로 고친다.
rem      시각이 30분 넘게 그대로인 표시(배포가 죽고 남은 것)만 무시한다. 배포가 30분 넘게 걸려도 살아 있으면 계속 쉰다
rem   2) WSL이 60초 안에 응답 없으면(굳음) → wsl --shutdown 후 다시 켬 (다시 켠 뒤 5분은 또 안 함)
rem   3) 앱마다 Windows에서 health 확인(연결기가 쓰는 길), 연속 실패를 분으로 센다
rem        루다: 127.0.0.1:8100 하나. 써봄: Tailscale 주소 먼저, 그다음 127.0.0.1:8000. 하나라도 200이면 정상
rem        (써봄 127.0.0.1:8000은 Aside가 일하는 동안 거부되는 일이 있어, 그것만 보면 멀쩡한데 WSL을 끄게 된다)
rem        3분 → WSL 안의 127.0.0.1 포트가 응답하면 Windows 중계 꼬임(12-01 장애) → WSL 다시 켜기로
rem              WSL 안에서도 응답 없으면 그 앱 컨테이너만 다시 띄움(docker compose up -d, restart)
rem       12분 → WSL 다시 켜기로
rem   4) WSL을 다시 켜야 하면 먼저 진행 중 Aside·워커 작업 수를 센다(busy-count.sh). 있으면 최대 30분 기다림
rem   5) 상태를 watchdog.prom(그라파나)과 watchdog.log에 남긴다
rem 연결기 켜기·memory.log는 agents-memory.ps1(5분마다)이 한다.
rem 이 스크립트는 %STATE_DIR%·%METRICS_DIR% 안의 자기 파일 말고는 지우거나 옮기지 않는다.
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul
set "HERE=%~dp0"
set "HERE=%HERE:~0,-1%"
call "%HERE%\..\config.cmd"
if not exist "%STATE_DIR%" mkdir "%STATE_DIR%"
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"
set "LOG=%STATE_DIR%\watchdog.log"
rem 지난 회차에 굳은 wsl.exe가 늦게 남긴 표시 파일 정리(자기 파일만)
del /q "%STATE_DIR%\wsl-*.ok" >nul 2>&1
for %%f in ("%LOG%") do if %%~zf GTR 1048576 move /y "%LOG%" "%STATE_DIR%\watchdog.prev.log" >nul

rem ---- 상태 읽기(파일 하나에 숫자 하나) ----
for %%v in (wsl_restarts cooldown deploy_pause deploy_stale busy_wait ruda_fails ruda_relay ruda_ctr ruda_alt sseobom_fails sseobom_relay sseobom_ctr sseobom_alt) do call :load %%v
rem 지난 회차에 본 표시 파일 시각(글자 그대로 비교만 하므로 날짜 형식·언어와 상관없음)
set "deploy_mtime="
if exist "%STATE_DIR%\deploy_mtime" set /p deploy_mtime=<"%STATE_DIR%\deploy_mtime"
set "DEPLOY_PAUSED=0"
set "WAITING_BUSY=0"
set "WSL_OK=1"
set "NEED_WSL="

rem ---- 1) 배포 중이면 쉼 ----
rem deploy_stale = 표시 파일 시각(LastWriteTime)이 바뀌지 않은 채 연속으로 본 횟수(1분마다 도니 = 분)
rem deploy_pause = 지금 배포 때문에 쉬는 중(1/0)
if exist "%DEPLOY_FLAG%" (
    for %%f in ("%DEPLOY_FLAG%") do set "MT=%%~tf"
    if "!MT!"=="!deploy_mtime!" (
        set /a deploy_stale+=1
    ) else (
        set "deploy_stale=0"
        set "deploy_mtime=!MT!"
    )
    if !deploy_stale! LSS %DEPLOY_MAX_PAUSE% (
        if !deploy_pause!==0 call :log "배포 중 표시 있음 → 다시 켜기 쉼"
        set "deploy_pause=1"
        set "DEPLOY_PAUSED=1"
        set "ruda_fails=0"
        set "sseobom_fails=0"
        set "busy_wait=0"
        goto finish
    )
    if !deploy_stale!==%DEPLOY_MAX_PAUSE% call :log "배포 중 표시 시각이 %DEPLOY_MAX_PAUSE%분 넘게 새로 고쳐지지 않음(배포가 죽고 남은 것) → 무시하고 감시. 확인 뒤 %DEPLOY_FLAG% 를 지워 주세요"
    set "deploy_pause=0"
) else (
    if !deploy_pause! GTR 0 call :log "배포 끝(표시 없어짐) → 감시 다시 시작"
    set "deploy_pause=0"
    set "deploy_stale=0"
    set "deploy_mtime="
)
if !cooldown! GTR 0 set /a cooldown-=1

rem ---- 2) WSL 굳음 확인(최대 60초) ----
call :wsl_bg ping 60
if "!BG_OK!"=="0" (
    set "WSL_OK=0"
    if !cooldown! GTR 0 (
        call :log "WSL 응답 없음(60초) - 다시 켠 지 얼마 안 돼서 지켜봄"
        goto finish
    )
    rem 굳은 WSL 안의 DB는 읽을 수 없으므로 진행 중 작업을 기다리지 않는다(써봄 watchdog과 같음)
    call :restart_wsl "WSL 응답 없음(60초)"
    goto finish
)

rem ---- 3) 앱 health ----
call :check_app ruda RUDA
call :check_app sseobom SSEOBOM

rem ---- 4) WSL 다시 켜기(진행 중 작업 기다림) ----
if not defined NEED_WSL (
    set "busy_wait=0"
    goto finish
)
set "B_RUDA=-1"
set "B_SSEOBOM=-1"
for /f "tokens=1,2" %%a in ('%WSL_EXE% -d %WSL_DISTRO% -u root --cd "%HERE%" --exec sh busy-count.sh "%RUDA_DIR%" "%SSEOBOM_DIR%" 2^>nul') do (
    set "B_RUDA=%%a"
    set "B_SSEOBOM=%%b"
)
set /a busy=0
if !B_RUDA! GTR 0 set /a busy+=B_RUDA
if !B_SSEOBOM! GTR 0 set /a busy+=B_SSEOBOM
if !busy! GTR 0 if !busy_wait! LSS %BUSY_MAX_WAIT% (
    set /a busy_wait+=1
    set "WAITING_BUSY=!busy!"
    set /a m=busy_wait %% 5
    if !busy_wait!==1 call :log "WSL을 다시 켜야 함(!NEED_WSL!) - 진행 중 작업 루다 !B_RUDA!·써봄 !B_SSEOBOM!개 → 끝나길 기다림(최대 %BUSY_MAX_WAIT%분)"
    if !m!==0 call :log "아직 진행 중 작업 !busy!개 - 기다린 지 !busy_wait!분"
    goto finish
)
set "WHY=!NEED_WSL!"
if !busy! GTR 0 set "WHY=!WHY! · 진행 중 작업 !busy!개를 %BUSY_MAX_WAIT%분 기다렸지만 안 끝남"
if "!B_RUDA!"=="-1" set "WHY=!WHY! · 루다 작업 수 못 읽음"
if "!B_SSEOBOM!"=="-1" set "WHY=!WHY! · 써봄 작업 수 못 읽음"
call :restart_wsl "!WHY!"
goto finish

rem =====================================================================
rem %1 = 이름(ruda/sseobom, 상태 변수 앞이름), %2 = 설정 앞이름(RUDA/SSEOBOM)
rem 첫째 주소(_HEALTH), 안 되면 둘째 주소(_HEALTH_ALT, 비면 안 봄). 하나라도 200이면 정상(실패로 세지 않음).
rem <이름>_alt = 지난 회차에 첫째는 실패하고 둘째만 응답했는지(1/0). 로그를 바뀔 때만 남기려고 둔다
:check_app
set "A=%~1"
set "URL=!%~2_HEALTH!"
set "URL2=!%~2_HEALTH_ALT!"
set "INURL=!%~2_HEALTH_WSL!"
if not defined INURL set "INURL=!URL!"
set "ADIR=!%~2_DIR!"
set "ASVC=!%~2_SERVICE!"
set "CODE=000"
for /f %%c in ('curl.exe -s -o nul -m 10 -w "%%{http_code}" "%URL%" 2^>nul') do set "CODE=%%c"
if "!CODE!"=="200" (
    set "%A%_alt=0"
    goto app_ok
)
set "TRIED=%URL% 코드 !CODE!"
if not defined URL2 goto app_fail
set "CODE2=000"
for /f %%c in ('curl.exe -s -o nul -m 10 -w "%%{http_code}" "%URL2%" 2^>nul') do set "CODE2=%%c"
set "TRIED=!TRIED!, %URL2% 코드 !CODE2!"
if not "!CODE2!"=="200" goto app_fail
if not "!%A%_alt!"=="1" call :log "%A% 첫째 주소 응답 없음(%URL% 코드 !CODE!), 둘째 주소(%URL2%)는 200 → 정상으로 봄"
set "%A%_alt=1"

:app_ok
if !%A%_fails! GTR 0 call :log "%A% 응답 돌아옴(!%A%_fails!분 만에)"
set "%A%_fails=0"
set "%A%_relay=0"
exit /b 0

:app_fail
set "%A%_alt=0"
set /a %A%_fails+=1
set "F=!%A%_fails!"
if !F!==1 call :log "%A% 응답 없음(Windows→!TRIED!) - 지켜봄"
if !F!==%RESTART_AFTER% (
    rem WSL 안에서 그 앱의 127.0.0.1 포트를 불러 본다. 응답하면 앱은 살아 있고 Windows 쪽 중계만 꼬인 것
    set "IN=000"
    for /f %%c in ('%WSL_EXE% -d %WSL_DISTRO% --exec curl -s -o /dev/null -m 10 -w "%%{http_code}" "%INURL%" 2^>nul') do set "IN=%%c"
    if "!IN!"=="200" (
        set "%A%_relay=1"
        call :log "%A% %RESTART_AFTER%분 응답 없음, WSL 안에서는 응답함 → Windows 중계 꼬임으로 봄(12-01과 같음)"
    ) else (
        call :log "%A% %RESTART_AFTER%분 응답 없음(WSL 안에서도 코드 !IN!) → 컨테이너 다시 띄움"
        call %WSL_EXE% -d %WSL_DISTRO% -u root --cd "%ADIR%" --exec timeout 180 docker compose up -d >nul 2>&1
        call %WSL_EXE% -d %WSL_DISTRO% -u root --cd "%ADIR%" --exec timeout 180 docker compose restart %ASVC% >nul 2>&1
        set /a %A%_ctr+=1
    )
)
if "!%A%_relay!"=="1" if !F! GEQ %RESTART_AFTER% (
    set "NEED_WSL=%A% Windows 쪽 중계 꼬임 !F!분"
    exit /b 0
)
if !F! GEQ %WSL_AFTER% set "NEED_WSL=%A% !F!분 넘게 응답 없음"
exit /b 0

rem %1 = 이유
:restart_wsl
call :log "WSL 다시 켬: %~1"
call :wsl_bg shutdown 120
if "!BG_OK!"=="0" call :log "wsl --shutdown이 2분 안에 안 끝남(계속 진행)"
ping -n 11 127.0.0.1 >nul
call :wsl_bg ping 120
if "!BG_OK!"=="0" (call :log "다시 켠 WSL이 2분 안에 응답 없음") else (call :log "WSL 다시 켜짐")
set /a wsl_restarts+=1
set "cooldown=%WSL_COOLDOWN%"
set "busy_wait=0"
set "ruda_fails=0"
set "ruda_relay=0"
set "sseobom_fails=0"
set "sseobom_relay=0"
exit /b 0

rem %1 = ping/shutdown, %2 = 최대 기다릴 초. 결과 BG_OK=1/0
:wsl_bg
rem 회차마다 다른 표시 파일: 지난 회차에 굳었던 wsl.exe가 늦게 끝나도 이번 결과로 착각하지 않게
set "OKF=%STATE_DIR%\wsl-%~1-%RANDOM%%RANDOM%.ok"
start "" /b cmd /c call "%HERE%\wsl-bg.cmd" %~1 "%OKF%"
set "BG_OK=0"
for /l %%i in (1,1,%~2) do (
    if exist "%OKF%" (
        set "BG_OK=1"
        goto wsl_bg_done
    )
    ping -n 2 127.0.0.1 >nul
)
:wsl_bg_done
del "%OKF%" >nul 2>&1
exit /b 0

:load
set "%~1=0"
if exist "%STATE_DIR%\%~1" set /p %~1=<"%STATE_DIR%\%~1"
set /a %~1=%~1+0 >nul 2>&1 || set "%~1=0"
exit /b 0

:save
> "%STATE_DIR%\%~1" echo !%~1!
exit /b 0

:log
>> "%LOG%" echo %date% %time:~0,8% %~1
exit /b 0

rem ---- 5) 저장·기록 ----
:finish
for %%v in (wsl_restarts cooldown deploy_pause deploy_stale busy_wait ruda_fails ruda_relay ruda_ctr ruda_alt sseobom_fails sseobom_relay sseobom_ctr sseobom_alt) do call :save %%v
> "%STATE_DIR%\deploy_mtime" echo(!deploy_mtime!
set "TMPF=%METRICS_DIR%\watchdog.prom.tmp"
> "%TMPF%" echo # HELP laptop_watchdog_wsl_restarts_total Times the watchdog ran wsl --shutdown and started WSL again.
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_restarts_total counter
>> "%TMPF%" echo laptop_watchdog_wsl_restarts_total !wsl_restarts!
>> "%TMPF%" echo # HELP laptop_watchdog_container_restarts_total Times the watchdog restarted one app's containers.
>> "%TMPF%" echo # TYPE laptop_watchdog_container_restarts_total counter
>> "%TMPF%" echo laptop_watchdog_container_restarts_total{app="ruda"} !ruda_ctr!
>> "%TMPF%" echo laptop_watchdog_container_restarts_total{app="sseobom"} !sseobom_ctr!
>> "%TMPF%" echo # HELP laptop_watchdog_fail_streak Consecutive failed health checks from Windows (minutes).
>> "%TMPF%" echo # TYPE laptop_watchdog_fail_streak gauge
>> "%TMPF%" echo laptop_watchdog_fail_streak{app="ruda"} !ruda_fails!
>> "%TMPF%" echo laptop_watchdog_fail_streak{app="sseobom"} !sseobom_fails!
>> "%TMPF%" echo # HELP laptop_watchdog_wsl_ok 1 if WSL answered within 60s on the last run.
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_ok gauge
>> "%TMPF%" echo laptop_watchdog_wsl_ok !WSL_OK!
>> "%TMPF%" echo # HELP laptop_watchdog_waiting_busy Running jobs the watchdog is waiting for before restarting WSL (0 = not waiting).
>> "%TMPF%" echo # TYPE laptop_watchdog_waiting_busy gauge
>> "%TMPF%" echo laptop_watchdog_waiting_busy !WAITING_BUSY!
>> "%TMPF%" echo # HELP laptop_watchdog_deploy_paused 1 while the deploy flag file makes the watchdog pause.
>> "%TMPF%" echo # TYPE laptop_watchdog_deploy_paused gauge
>> "%TMPF%" echo laptop_watchdog_deploy_paused !DEPLOY_PAUSED!
move /y "%TMPF%" "%METRICS_DIR%\watchdog.prom" >nul
exit /b 0
