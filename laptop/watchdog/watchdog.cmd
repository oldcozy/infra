@echo off
if not "%~1"=="--utf8" (
    chcp 65001 >nul
    cmd.exe /d /c ""%~f0" --utf8"
    exit /b
)
setlocal EnableExtensions EnableDelayedExpansion
rem 위의 여섯 줄: 코드페이지를 65001(UTF-8)로 바꾼 뒤 이 파일을 새 cmd로 다시 부른다. 그 위에는 한글을 두지 않는다.
rem   한국어 Windows(949)에서 시작한 cmd는 중간에 chcp 65001을 해도 한글이 든 줄을 잘못 끊어 읽어, 주석 조각을 명령으로 돌린다
rem   (12-03 새 콘솔에서 확인. 작업 스케줄러는 매번 새 콘솔이다). 65001인 콘솔에서 새로 뜬 cmd는 제대로 읽는다.
rem 서버 노트북 watchdog(하나로 합친 것). 작업 스케줄러 "infra watchdog"이 1분마다 실행한다.
rem wsl --shutdown(루다·써봄을 함께 끊음)은 여기 한 곳에서만 판단한다. 자세한 규칙은 laptop\watchdog\README.md.
rem   0) 멈춤 표시(%PAUSE_FLAG%)가 있으면 아무것도 하지 않는다(WSL을 켜지도 끄지도 않음). 사람이 WSL·디스크를 손볼 때 쓴다
rem   1) WSL이 켜져 있는지 묻는다(wsl -l --running. WSL을 켜지 않는 확인) → 켜짐/꺼짐/모름
rem   2) 배포 중 표시(%DEPLOY_FLAG%)가 있으면 쉰다. deploy.sh가 1분마다 파일 시각을 새로 고친다.
rem      시각이 %DEPLOY_MAX_PAUSE%분 넘게 그대로인 표시(배포가 죽고 남은 것)는 무시한다. 배포가 오래 걸려도 살아 있으면 계속 쉰다
rem      WSL이 꺼져 있는 것이 확인되면 배포(WSL 안에서 돈다)도 죽은 것이므로 표시가 있어도 바로 무시하고 WSL을 켠다(12-02)
rem   3) WSL 꺼져 있음 → 켜기만 한다(끄기 없음). WSL 60초 안에 응답 없음(굳음) → wsl --shutdown 후 다시 켬(다시 켠 뒤 5분은 또 안 함)
rem      켜려 했는데 못 켰으면 같은 시도를 되풀이하지 않고 간격을 늘린다(%WSL_RETRY_WAITS%분)
rem   4) 앱마다 Windows에서 health 확인(연결기가 쓰는 길), 연속 실패를 분으로 센다
rem        루다: 127.0.0.1:8100 하나. 써봄: Tailscale 주소 먼저, 그다음 127.0.0.1:8000. 하나라도 200이면 정상
rem        (써봄 127.0.0.1:8000은 Aside가 일하는 동안 거부되는 일이 있어, 그것만 보면 멀쩡한데 WSL을 끄게 된다)
rem        My GPT: 127.0.0.1:8200 하나. 운영 폴더가 없으면(설치 전) 건너뛴다. 안 되면 그 컨테이너만 다시 띄우고 **WSL은 끄지 않는다**
rem        1분 → 기록만(curl 오류 코드·걸린 시간·WSL 안에서의 응답을 남겨 깜빡임의 원인을 가린다)
rem        3분 → WSL 안의 127.0.0.1 포트가 응답하면 Windows 중계 꼬임(12-01 장애) → WSL 다시 켜기로
rem              WSL 안에서도 응답 없으면 그 앱 컨테이너만 다시 띄움(app-up.sh: up -d --no-build, restart. **빌드는 하지 않는다**)
rem              이미지가 없으면 띄우지 않고 로그만("이미지 없음, 배포가 처음 빌드함"). 그 앱 때문에 WSL을 다시 켜지도 않는다
rem       12분 → WSL 다시 켜기로
rem   4-2) 바깥 연결: Windows(curl.exe -4)와 WSL 안(outbound-check.sh, curl -4)에서 같은 바깥 주소 셋(github·openai·cloudflare)에 붙어 본다
rem        Windows는 셋 다 닿는데 WSL은 둘 이상 못 닿음이 %OUTBOUND_WSL_AFTER%분 이어지면 WSL 바깥 통로(virtioproxy) 꼬임 → WSL 다시 켜기로(12-12 장애)
rem        Windows도 못 닿으면 노트북 인터넷 문제라 로그만. 이 까닭으로 다시 켠 뒤 %OUTBOUND_WSL_HOLD%분은 같은 까닭으로 또 켜지 않는다
rem        (다시 켤 때마다 60→120→240분으로 늘고 그 뒤 240분. 바깥 연결이 %OUTBOUND_WSL_HOLD_RESET%분 이어서 정상이면 60분으로 되돌림)
rem   4-3) WSL 바깥은 정상인데 cloudflared·러너만 못 붙어 있으면 그것만 다시 켠다(heal.sh, WSL root. 30분에 2번까지. WSL은 끄지 않음)
rem   5) WSL을 다시 켜야 하면 먼저 진행 중 Aside·워커 작업 수를 센다(busy-count.sh). 있으면 최대 30분 기다림
rem   6) 상태를 watchdog.prom(그라파나)과 watchdog.log에 남기고, host-check.cmd(디스크·연결기 PID·Aside)를 부른다
rem 연결기 켜기·memory.log는 agents-memory.ps1(5분마다)이 한다.
rem 이 스크립트는 %STATE_DIR%·%METRICS_DIR% 안의 자기 파일 말고는 지우거나 옮기지 않는다.
rem wsl.exe가 하는 말(배포판 목록·오류)을 UTF-16이 아니라 UTF-8로 받는다(cmd가 읽을 수 있게)
set "WSL_UTF8=1"
set "HERE=%~dp0"
set "HERE=%HERE:~0,-1%"
call "%HERE%\..\config.cmd"
if not exist "%STATE_DIR%" mkdir "%STATE_DIR%"
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"
set "LOG=%STATE_DIR%\watchdog.log"
rem 지난 회차에 굳은 wsl.exe가 늦게 남긴 표시 파일 정리(자기 파일만)
del /q "%STATE_DIR%\wsl-*.ok*" >nul 2>&1
for %%f in ("%LOG%") do if %%~zf GTR 1048576 move /y "%LOG%" "%STATE_DIR%\watchdog.prev.log" >nul

rem ---- 상태 읽기(파일 하나에 숫자 하나) ----
set "STATE_VARS=wsl_restarts wsl_starts wsl_up_fails wsl_wait cooldown pause_on pause_min deploy_pause deploy_stale busy_wait ruda_fails ruda_relay ruda_ctr ruda_alt ruda_failtotal sseobom_fails sseobom_relay sseobom_ctr sseobom_alt sseobom_failtotal mygpt_fails mygpt_relay mygpt_ctr mygpt_alt mygpt_failtotal ruda_noimg sseobom_noimg mygpt_noimg out_fails out_net out_hold out_restarts out_hold_next out_ok_min heal_bad"
for %%v in (%STATE_VARS%) do call :load %%v
rem 지난 회차에 본 표시 파일 시각(글자 그대로 비교만 하므로 날짜 형식·언어와 상관없음)
set "deploy_mtime="
if exist "%STATE_DIR%\deploy_mtime" set /p deploy_mtime=<"%STATE_DIR%\deploy_mtime"
rem cmd 변수는 대소문자를 가리지 않는다(paused와 PAUSED는 같은 변수) → 상태 파일 이름은 pause_on
set "PAUSED=0"
set "DEPLOY_PAUSED=0"
set "WAITING_BUSY=0"
rem WSL_OK: 1 응답함 / 0 응답 없음·못 켬 / -1 이번에는 안 봄(멈춤 표시)
set "WSL_OK=1"
rem WSL_STATE: 1 켜져 있음 / 0 꺼져 있음 / -1 모름(못 물어봄)
set "WSL_STATE=-1"
set "NEED_WSL="
rem 바깥 연결: OUT_MEASURED 이번 회차에 쟀는지, OUT_REQ 바깥 꼬임 때문에 WSL 다시 켜기를 청했는지, HEAL_RAN heal.sh 결과를 읽었는지
set "OUT_MEASURED=0"
set "OUT_WSL_READ=0"
set "OUT_REQ="
set "HEAL_RAN=0"
rem My GPT 운영 폴더나 그 안의 .env가 없으면(아직 설치 전) 그 앱은 없는 것으로 본다: 확인·로그·지표를 모두 건너뛴다
rem (폴더만 받은 직후에는 .env도 이미지도 없다. 이미지가 있는지는 WSL을 불러야 알 수 있어 매분 보지 않고, 다시 띄울 때만 본다)
set "mygpt_absent=0"
if defined MYGPT_WIN_DIR if not exist "%MYGPT_WIN_DIR%\" set "mygpt_absent=1"
if defined MYGPT_WIN_DIR if not exist "%MYGPT_WIN_DIR%\.env" set "mygpt_absent=1"
if "!mygpt_absent!"=="1" (
    set "mygpt_fails=0"
    set "mygpt_relay=0"
    set "mygpt_noimg=0"
)

rem ---- 0) 멈춤 표시가 있으면 아무것도 하지 않음 ----
if exist "%PAUSE_FLAG%" (
    set /a pause_min+=1
    set /a m=pause_min %% 60
    if !pause_on!==0 call :log "멈춤 표시 있음(%PAUSE_FLAG%) → 아무것도 하지 않음(WSL을 켜지도 끄지도 않음). 다 손보면 이 파일을 지워 주세요"
    if !pause_on!==1 if !m!==0 call :log "멈춤 표시가 !pause_min!분째 있음 - 다 손봤으면 %PAUSE_FLAG% 를 지워 주세요"
    set "pause_on=1"
    set "PAUSED=1"
    set "WSL_OK=-1"
    set "ruda_fails=0"
    set "ruda_relay=0"
    set "sseobom_fails=0"
    set "sseobom_relay=0"
    set "mygpt_fails=0"
    set "mygpt_relay=0"
    set "ruda_noimg=0"
    set "sseobom_noimg=0"
    set "mygpt_noimg=0"
    set "out_fails=0"
    set "busy_wait=0"
    goto finish
)
if !pause_on!==1 call :log "멈춤 표시 없어짐(!pause_min!분 멈춤) → 감시 다시 시작"
set "pause_on=0"
set "pause_min=0"

rem ---- 1) WSL이 켜져 있는지 묻기(WSL을 켜지 않는 확인) ----
call :wsl_state

rem ---- 2) 배포 중이면 쉼 ----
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
    rem 배포는 WSL 안에서 돈다. WSL이 꺼져 있으면 배포도 죽은 것 → 표시를 무시하고 살린다(MAX+1로 두어 아래 두 갈래를 다 지나감)
    if !deploy_stale! LSS %DEPLOY_MAX_PAUSE% if "!WSL_STATE!"=="0" (
        call :log "배포 중 표시가 있지만 WSL이 꺼져 있음 → 배포도 죽은 것으로 보고 표시를 무시하고 살림. 확인 뒤 %DEPLOY_FLAG% 를 지워 주세요"
        set /a deploy_stale=%DEPLOY_MAX_PAUSE%+1
    )
    if !deploy_stale! LSS %DEPLOY_MAX_PAUSE% (
        if !deploy_pause!==0 call :log "배포 중 표시 있음 → 다시 켜기 쉼"
        set "deploy_pause=1"
        set "DEPLOY_PAUSED=1"
        set "ruda_fails=0"
        set "sseobom_fails=0"
        set "mygpt_fails=0"
        set "out_fails=0"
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
if !out_hold! GTR 0 set /a out_hold-=1

rem ---- 3) WSL 켜짐·굳음 확인 ----
rem 지난번에 켜기를 실패했으면 wsl_wait분 쉰다. 그동안은 켜기(ping)도 하지 않는다(누가 손보는 중일 수 있고, 되풀이해도 소용없음).
rem 그사이 WSL이 켜진 것이 보이면(누가 켰음) 쉬지 않고 평소대로 본다.
set "WAITED=0"
if !wsl_wait! GTR 0 (
    set /a wsl_wait-=1
    set "WAITED=1"
    if not "!WSL_STATE!"=="1" (
        set "WSL_OK=0"
        goto finish
    )
)
if "!WSL_STATE!"=="0" goto wsl_stopped

call :wsl_bg ping %WSL_PING_SEC%
if "!BG_OK!"=="1" goto wsl_alive
set "WSL_OK=0"
if !cooldown! GTR 0 (
    call :log "WSL 응답 없음(!BG_WHY!) - 다시 켠 지 얼마 안 돼서 지켜봄"
    goto finish
)
if "!WAITED!"=="1" goto finish
rem 굳은 WSL 안의 DB는 읽을 수 없으므로 진행 중 작업을 기다리지 않는다(써봄 watchdog과 같음)
call :restart_wsl "WSL 응답 없음(!BG_WHY!)"
goto finish

rem 꺼져 있는 WSL은 켜기만 한다. 끌 것이 없으므로 wsl --shutdown은 하지 않는다
:wsl_stopped
call :wsl_bg ping %WSL_PING_SEC%
if "!BG_OK!"=="0" (
    set "WSL_OK=0"
    call :up_failed "꺼져 있는 WSL 켜기 실패"
    goto finish
)
call :log "WSL이 꺼져 있었음 → 켬"
set /a wsl_starts+=1
set "cooldown=%WSL_COOLDOWN%"

:wsl_alive
if !wsl_up_fails! GTR 0 call :log "WSL 응답함(켜기 실패 !wsl_up_fails!번 뒤)"
set "wsl_up_fails=0"
set "wsl_wait=0"

rem ---- 4) 앱 health ----
call :check_app ruda RUDA
call :check_app sseobom SSEOBOM
if "!mygpt_absent!"=="0" call :check_app mygpt MYGPT

rem ---- 4-2) 바깥 연결(Windows와 WSL 안에서 같은 주소) ----
call :outbound

rem ---- 4-3) cloudflared·러너만 꼬임 → 그것만 다시 켬(WSL을 다시 켤 참이면 안 함: 그것으로 같이 풀린다) ----
if not defined NEED_WSL call :heal

rem ---- 5) WSL 다시 켜기(진행 중 작업 기다림) ----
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
if defined OUT_REQ call :out_hold_start
call :restart_wsl "!WHY!"
goto finish

rem =====================================================================
rem %1 = 이름(ruda/sseobom/mygpt, 상태 변수 앞이름), %2 = 설정 앞이름(RUDA/SSEOBOM/MYGPT)
rem <설정 앞이름>_NO_WSL_RESTART=1인 앱(My GPT)은 컨테이너만 다시 띄우고 WSL 다시 켜기(NEED_WSL)를 청하지 않는다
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
set "NOWSL=!%~2_NO_WSL_RESTART!"
call :curl_code "%URL%"
if "!C_CODE!"=="200" (
    set "%A%_alt=0"
    goto app_ok
)
set "CODE=!C_CODE!"
set "TRIED=%URL% 코드 !C_CODE!·curl 오류 !C_RC!·!C_SECS!초"
if not defined URL2 goto app_fail
call :curl_code "%URL2%"
set "TRIED=!TRIED!, %URL2% 코드 !C_CODE!·curl 오류 !C_RC!·!C_SECS!초"
if not "!C_CODE!"=="200" goto app_fail
if not "!%A%_alt!"=="1" call :log "%A% 첫째 주소 응답 없음(%URL% 코드 !CODE!), 둘째 주소(%URL2%)는 200 → 정상으로 봄"
set "%A%_alt=1"

:app_ok
if !%A%_fails! GTR 0 call :log "%A% 응답 돌아옴(!%A%_fails!분 만에)"
set "%A%_fails=0"
set "%A%_relay=0"
set "%A%_noimg=0"
exit /b 0

:app_fail
set "%A%_alt=0"
set /a %A%_fails+=1
set /a %A%_failtotal+=1
set "F=!%A%_fails!"
rem 첫 실패: 조치는 없고 자료만 남긴다(curl 오류 코드·걸린 시간, 같은 때 WSL 안에서는 응답했는지)
if !F!==1 (
    call :in_code 5
    call :log "%A% 응답 없음(Windows→!TRIED! / 같은 때 WSL 안 코드 !IN!) - 지켜봄"
)
rem 조치하는 회차: RESTART_AFTER분째. WSL을 다시 켜지 않는 앱·이미지가 없던 앱은 그 뒤에도 NOWSL_RETRY_EVERY분마다 한 번 더
set "DO=0"
set "SLOW=!NOWSL!"
if "!%A%_noimg!"=="1" set "SLOW=1"
if !F!==%RESTART_AFTER% set "DO=1"
if "!SLOW!"=="1" if !F! GTR %RESTART_AFTER% (
    set /a R=^(F-%RESTART_AFTER%^) %% %NOWSL_RETRY_EVERY%
    if !R!==0 set "DO=1"
)
if "!DO!"=="1" (
    rem WSL 안에서 그 앱의 127.0.0.1 포트를 불러 본다. 응답하면 앱은 살아 있고 Windows 쪽 중계만 꼬인 것
    call :in_code 10
    if "!IN!"=="200" (
        if "!NOWSL!"=="1" (
            call :log "%A% !F!분 응답 없음, WSL 안에서는 응답함 → Windows 중계 꼬임으로 보이지만 이 앱 때문에 WSL을 끄지는 않음(루다·써봄을 함께 끊으므로). 직접 확인해 주세요"
        ) else (
            set "%A%_relay=1"
            call :log "%A% %RESTART_AFTER%분 응답 없음, WSL 안에서는 응답함 → Windows 중계 꼬임으로 봄(12-01과 같음)"
        )
    ) else (
        call :app_up
    )
)
if "!NOWSL!"=="1" exit /b 0
rem 이미지가 없는 앱은 WSL을 다시 켜도 낫지 않는다(다른 앱만 끊긴다) → WSL 다시 켜기를 청하지 않는다
if "!%A%_noimg!"=="1" exit /b 0
if "!%A%_relay!"=="1" if !F! GEQ %RESTART_AFTER% (
    set "NEED_WSL=%A% Windows 쪽 중계 꼬임 !F!분"
    exit /b 0
)
if !F! GEQ %WSL_AFTER% set "NEED_WSL=%A% !F!분 넘게 응답 없음"
exit /b 0

rem 그 앱 컨테이너를 다시 띄운다(app-up.sh, WSL 호출 한 번). **빌드는 하지 않는다**: 빌드는 배포만 한다(디스크 확인·노트북 잠금을 거침)
rem app-up.sh 끝 코드: 0 띄움 / 3 이미지 없음(안 띄움, 표준 출력에 이미지 이름) / 그 밖 실패(5 up, 6 restart, 7 docker 응답 없음)
:app_up
set "UPF=%STATE_DIR%\appup.tmp"
call %WSL_EXE% -d %WSL_DISTRO% -u root --cd "%HERE%" --exec sh app-up.sh "%ADIR%" "%ASVC%" > "%UPF%" 2>nul
set "UP_RC=!errorlevel!"
set "UP_IMG="
if exist "%UPF%" set /p UP_IMG=<"%UPF%"
del "%UPF%" >nul 2>&1
if "!UP_RC!"=="3" (
    if not "!%A%_noimg!"=="1" call :log "%A% !F!분 응답 없음(WSL 안에서도 코드 !IN!), 이미지 없음(!UP_IMG!) → 다시 띄우지 않음. 배포가 처음 빌드함(watchdog은 빌드하지 않는다)"
    set "%A%_noimg=1"
    exit /b 0
)
set "%A%_noimg=0"
set /a %A%_ctr+=1
if "!UP_RC!"=="0" (
    call :log "%A% !F!분 응답 없음(WSL 안에서도 코드 !IN!) → 컨테이너 다시 띄움"
) else (
    call :log "%A% !F!분 응답 없음(WSL 안에서도 코드 !IN!) → 컨테이너 다시 띄우기 실패(app-up.sh 코드 !UP_RC!)"
)
exit /b 0

rem %1 = 주소. 결과: C_CODE(HTTP 코드, 응답 없으면 000), C_SECS(걸린 초), C_RC(curl 끝 코드: 0 정상, 7 연결 거부, 28 시간 초과, 52 빈 응답, 56 받다 끊김)
:curl_code
set "C_CODE=000"
set "C_SECS=?"
set "CF=%STATE_DIR%\curl.tmp"
curl.exe -s -o nul -m 10 -w "%%{http_code} %%{time_total}" "%~1" > "%CF%" 2>nul
set "C_RC=!errorlevel!"
for /f "usebackq tokens=1,2" %%a in ("%CF%") do (
    set "C_CODE=%%a"
    set "C_SECS=%%b"
)
del "%CF%" >nul 2>&1
exit /b 0

rem %1 = 기다릴 초. WSL 안에서 !INURL!을 불러 본다. 결과: IN(HTTP 코드, 응답 없으면 000)
:in_code
set "IN=000"
for /f %%c in ('%WSL_EXE% -d %WSL_DISTRO% --exec curl -s -o /dev/null -m %~1 -w "%%{http_code}" "%INURL%" 2^>nul') do set "IN=%%c"
exit /b 0

rem ---- 바깥 연결 ----
rem Windows(curl.exe -4)와 WSL 안(outbound-check.sh)에서 OUTBOUND_1~3_URL에 붙어 본다. 결과: OW1~3·OL1~3(HTTP 코드, 못 닿으면 000),
rem OUT_WIN_OK(Windows에서 닿은 수), OUT_WSL_FAIL(WSL에서 못 닿은 수), OUT_WSL_READ(WSL 쪽 결과를 읽었는지)
rem 12-12 10:44: Windows는 멀쩡한데 WSL 바깥 통로(virtioproxy)만 목적지별로 막혀 cloudflared·러너·My GPT가 끊겼다(HANDOFF 5-9)
:outbound
set "OUT_MEASURED=1"
set "OUT_WIN_OK=0"
call :out_win 1
call :out_win 2
call :out_win 3
set "OL1="
set "OL2="
set "OL3="
for /f "tokens=1-3" %%a in ('%WSL_EXE% -d %WSL_DISTRO% --cd "%HERE%" --exec sh outbound-check.sh %OUTBOUND_CONNECT_SEC% %OUTBOUND_MAX_SEC% "%OUTBOUND_1_URL%" "%OUTBOUND_2_URL%" "%OUTBOUND_3_URL%" 2^>nul') do (
    set "OL1=%%a"
    set "OL2=%%b"
    set "OL3=%%c"
)
set "OUT_WSL_READ=1"
if not defined OL3 set "OUT_WSL_READ=0"
set "OUT_WSL_FAIL=0"
for %%i in (1 2 3) do if "!OL%%i!"=="000" set /a OUT_WSL_FAIL+=1
set "OUT_DESC=!OUTBOUND_1_NAME! Windows !OW1!·WSL !OL1!, !OUTBOUND_2_NAME! Windows !OW2!·WSL !OL2!, !OUTBOUND_3_NAME! Windows !OW3!·WSL !OL3!"
rem WSL 쪽을 못 읽었으면(WSL이 이번에 답을 안 함) 판단하지 않는다. 처음부터 다시 센다
if "!OUT_WSL_READ!"=="0" (
    set "out_fails=0"
    exit /b 0
)
set "TANGLE=0"
if !OUT_WIN_OK!==3 if !OUT_WSL_FAIL! GEQ 2 set "TANGLE=1"
if "!TANGLE!"=="0" goto out_not_tangle
rem WSL을 (다시) 켠 지 얼마 안 됐으면 세지 않는다(다시 켠 뒤 쉼 규칙. 켜지는 중일 수 있음)
set "out_ok_min=0"
if !cooldown! GTR 0 (
    set "out_fails=0"
    exit /b 0
)
if !out_net!==1 call :log "노트북 바깥 연결 돌아옴(Windows는 3곳 다 닿음)"
set "out_net=0"
set /a out_fails+=1
if !out_fails!==1 call :log "WSL 바깥 연결 안 됨(Windows는 3곳 다 닿고 WSL은 !OUT_WSL_FAIL!곳 못 닿음: !OUT_DESC!) - 지켜봄"
if !out_fails! LSS %OUTBOUND_WSL_AFTER% exit /b 0
if not "%OUTBOUND_WSL_RESTART%"=="1" (
    if !out_fails!==%OUTBOUND_WSL_AFTER% call :log "WSL 바깥 연결 !out_fails!분째 안 됨 - WSL 다시 켜기는 설정으로 꺼 둠(OUTBOUND_WSL_RESTART). 직접 봐 주세요"
    exit /b 0
)
if !out_hold! GTR 0 (
    if !out_fails!==%OUTBOUND_WSL_AFTER% call :log "WSL 바깥 연결 !out_fails!분째 안 됨 - 이 까닭으로 WSL을 다시 켠 지 얼마 안 돼서 !out_hold!분 동안은 또 켜지 않음. 직접 봐 주세요"
    exit /b 0
)
if !out_fails!==%OUTBOUND_WSL_AFTER% call :log "WSL 바깥 통로 꼬임으로 봄(virtioproxy, 12-12와 같음): Windows는 3곳 다 닿는데 WSL은 !OUT_WSL_FAIL!곳 못 닿음이 !out_fails!분 → WSL 다시 켜기로"
if not defined NEED_WSL (
    set "NEED_WSL=WSL 바깥 통로 꼬임 !out_fails!분, Windows는 닿고 WSL은 !OUT_WSL_FAIL!곳 못 닿음"
    set "OUT_REQ=1"
)
exit /b 0
:out_not_tangle
if !out_fails! GTR 0 call :log "WSL 바깥 연결 돌아옴(!out_fails!분 만에: !OUT_DESC!)"
set "out_fails=0"
rem WSL 바깥이 정상(못 닿는 곳 1곳 이하)인 분을 센다. OUTBOUND_WSL_HOLD_RESET분 이어지면 다음 쉬는 시간을 처음 값으로 되돌린다
if !OUT_WSL_FAIL! LSS 2 (
    set /a out_ok_min+=1
    if !out_hold_next! GTR 0 if !out_ok_min! GEQ %OUTBOUND_WSL_HOLD_RESET% (
        call :log "WSL 바깥 연결이 !out_ok_min!분 이어서 정상 → 바깥 꼬임으로 다시 켠 뒤 쉬는 시간을 처음 값(%OUTBOUND_WSL_HOLD%분)으로 되돌림"
        set "out_hold_next=0"
    )
) else (
    set "out_ok_min=0"
)
rem Windows도 못 닿는 곳이 있으면 노트북·공유기 인터넷 문제다. WSL을 다시 켜도 낫지 않으므로 아무것도 하지 않고 로그만(바뀔 때만)
set "NET=0"
if !OUT_WSL_FAIL! GEQ 2 if !OUT_WIN_OK! LSS 3 set "NET=1"
if "!NET!"=="1" if !out_net!==0 call :log "Windows도 바깥에 못 닿는 곳이 있음(!OUT_DESC!) → 노트북 인터넷 문제로 보고 아무것도 하지 않음"
if "!NET!"=="0" if !out_net!==1 call :log "노트북 바깥 연결 돌아옴(!OUT_DESC!)"
set "out_net=!NET!"
exit /b 0

rem 바깥 꼬임으로 WSL을 다시 켤 때: 이번에 쉴 시간(out_hold)을 정하고 다음 쉴 시간(out_hold_next)을 두 배로(최대 OUTBOUND_WSL_HOLD_MAX)
rem out_hold_next가 0이면 처음(OUTBOUND_WSL_HOLD). 12-12 메인 결정: 60→120→240분, 그 뒤 240분 유지
:out_hold_start
set /a out_restarts+=1
set "H=!out_hold_next!"
if !H! LEQ 0 set "H=%OUTBOUND_WSL_HOLD%"
if !H! GTR %OUTBOUND_WSL_HOLD_MAX% set "H=%OUTBOUND_WSL_HOLD_MAX%"
set "out_hold=!H!"
set /a out_hold_next=H*2
if !out_hold_next! GTR %OUTBOUND_WSL_HOLD_MAX% set "out_hold_next=%OUTBOUND_WSL_HOLD_MAX%"
set "out_ok_min=0"
call :log "바깥 꼬임으로 WSL을 다시 켜므로 !out_hold!분 동안은 같은 까닭으로 또 켜지 않음(다음은 !out_hold_next!분. 바깥 연결이 %OUTBOUND_WSL_HOLD_RESET%분 이어서 정상이면 %OUTBOUND_WSL_HOLD%분으로 되돌림)"
exit /b 0

rem %1 = 번호(1~3). Windows에서 OUTBOUND_<번호>_URL에 IPv4로 붙어 본다. 결과: OW<번호>(HTTP 코드, 못 닿으면 000)
:out_win
set "OW%~1=000"
set "CF=%STATE_DIR%\curl.tmp"
curl.exe -4 -s -o nul --connect-timeout %OUTBOUND_CONNECT_SEC% -m %OUTBOUND_MAX_SEC% -w "%%{http_code}" "!OUTBOUND_%~1_URL!" > "%CF%" 2>nul
for /f "usebackq tokens=1" %%a in ("%CF%") do set "OW%~1=%%a"
del "%CF%" >nul 2>&1
if not "!OW%~1!"=="000" set /a OUT_WIN_OK+=1
exit /b 0

rem ---- cloudflared·러너만 꼬임(heal.sh, WSL root) ----
rem heal.sh가 재고 조건이 맞으면 그것만 다시 켠다. 출력의 "LOG " 줄은 watchdog.log로, 나머지는 watchdog.prom에 붙인다.
rem 끝 표시(END)가 없으면(중간에 끊김) 지표를 버린다(.prom 형식이 깨지면 windows_exporter가 파일 전체를 못 읽는다)
:heal
if not "!OUT_WSL_READ!"=="1" exit /b 0
set "H_GH=0"
if not "!OL1!"=="000" set "H_GH=1"
set "H_CF=0"
if !OUT_WSL_FAIL! LSS 2 if not "!OL3!"=="000" set "H_CF=1"
set "H_DEP=0"
if exist "%DEPLOY_FLAG%" set "H_DEP=1"
set "H_MYGPT=-"
if "!mygpt_absent!"=="0" set "H_MYGPT=%MYGPT_DIR%"
set "HF=%STATE_DIR%\heal.out"
del "%HF%" >nul 2>&1
call %WSL_EXE% -d %WSL_DISTRO% -u root --cd "%HERE%" --exec timeout %HEAL_MAX_SEC% sh heal.sh %H_GH% %H_CF% %H_DEP% %HEAL_CLOUDFLARED% %HEAL_RUNNER% "%RUNNER_ROOT%" "%RUNNER_NAMES%" "%RUDA_DIR%" "%SSEOBOM_DIR%" "%H_MYGPT%" > "%HF%" 2>nul
rem 끝 표시 줄이 있는지: findstr /x는 LF 줄끝(heal.sh 출력)에서 맞지 않아 for /f로 본다(12-12 Windows CI에서 확인)
set "HEAL_END=0"
for /f "usebackq delims=" %%l in ("%HF%") do if "%%l"=="END" set "HEAL_END=1"
if "!HEAL_END!"=="0" (
    if !heal_bad!==0 call :log "heal.sh 결과를 못 읽음(끝 표시 없음) - cloudflared·러너 확인을 이번에는 건너뜀"
    set "heal_bad=1"
    exit /b 0
)
set "heal_bad=0"
set "HEAL_RAN=1"
set "LOGT=%time: =0%"
for /f "usebackq tokens=1* delims= " %%a in ("%HF%") do if "%%a"=="LOG" >> "%LOG%" echo %date% !LOGT:~0,8! %%b
findstr /v /b /i /c:"LOG " /c:"END" "%HF%" > "%STATE_DIR%\heal.prom" 2>nul
findstr /c:"_total" "%STATE_DIR%\heal.prom" > "%STATE_DIR%\heal_total.prom" 2>nul
exit /b 0

rem %1 = 이유
:restart_wsl
call :log "WSL 다시 켬: %~1"
call :wsl_bg shutdown %WSL_START_SEC%
if "!BG_OK!"=="0" call :log "wsl --shutdown이 안 끝남(!BG_WHY!, 계속 진행)"
set /a SLEEP_N=%WSL_SHUTDOWN_WAIT_SEC%+1
ping -n !SLEEP_N! 127.0.0.1 >nul
call :wsl_bg ping %WSL_START_SEC%
set /a wsl_restarts+=1
set "cooldown=%WSL_COOLDOWN%"
set "busy_wait=0"
set "ruda_fails=0"
set "ruda_relay=0"
set "sseobom_fails=0"
set "sseobom_relay=0"
set "mygpt_fails=0"
set "mygpt_relay=0"
set "ruda_noimg=0"
set "sseobom_noimg=0"
set "mygpt_noimg=0"
set "out_fails=0"
if "!BG_OK!"=="0" (
    call :up_failed "다시 켠 WSL이 응답 없음"
    exit /b 0
)
call :log "WSL 다시 켜짐"
set "wsl_up_fails=0"
set "wsl_wait=0"
exit /b 0

rem WSL을 켜려 했는데 못 켬. %1 = 무엇을 하다가. 실패가 이어질수록 다음 시도까지 더 오래 쉰다(WSL_RETRY_WAITS)
:up_failed
set /a wsl_up_fails+=1
set "W=1"
set "I=0"
for %%w in (%WSL_RETRY_WAITS%) do (
    set /a I+=1
    if !I! LEQ !wsl_up_fails! set "W=%%w"
)
set "wsl_wait=!W!"
call :log "%~1(!wsl_up_fails!번째 · !BG_WHY!) → !W!분 쉬고 다시 해 봄. 디스크 여유를 확인해 주세요. 손보는 동안은 멈춤 표시(%PAUSE_FLAG%)를 만들어 두세요"
exit /b 0

rem WSL이 켜져 있는지 묻는다. wsl -l --running은 WSL을 켜지 않는다(wsl --exec는 꺼진 WSL을 켜 버린다).
rem 등록된 목록(-l -q)에 배포판 이름이 보여야 "읽을 수 있다"고 보고, 그때만 켜짐(1)/꺼짐(0)을 정한다. 아니면 모름(-1) → 예전 규칙대로
:wsl_state
set "WSL_STATE=-1"
call :wsl_bg state %WSL_STATE_SEC%
if "!BG_OK!"=="0" exit /b 0
findstr /x /i /c:"%WSL_DISTRO%" "%OKF%.all" >nul 2>&1
if errorlevel 1 exit /b 0
set "WSL_STATE=0"
findstr /x /i /c:"%WSL_DISTRO%" "%OKF%.run" >nul 2>&1
if not errorlevel 1 set "WSL_STATE=1"
exit /b 0

rem %1 = ping/shutdown/state, %2 = 최대 기다릴 초.
rem 결과: BG_OK=1/0, BG_WHY(실패한 까닭: "N초 안에 응답 없음" 또는 "끝 코드 N: wsl이 한 말"), OKF(표시 파일 이름)
:wsl_bg
rem 회차마다 다른 표시 파일: 지난 회차에 굳었던 wsl.exe가 늦게 끝나도 이번 결과로 착각하지 않게
set "OKF=%STATE_DIR%\wsl-%~1-%RANDOM%%RANDOM%.ok"
start "" /b cmd /c call "%HERE%\wsl-bg.cmd" %~1 "%OKF%"
set "BG_OK=0"
set "BG_WHY=%~2초 안에 응답 없음"
rem 보통은 1초 안에 끝나므로 처음에는 짧게 여러 번 본다
for /l %%i in (1,1,20) do (
    if exist "%OKF%" goto wsl_bg_ok
    if exist "%OKF%.fail" goto wsl_bg_fail
    ping -n 1 127.0.0.1 >nul
)
for /l %%i in (1,1,%~2) do (
    if exist "%OKF%" goto wsl_bg_ok
    if exist "%OKF%.fail" goto wsl_bg_fail
    ping -n 2 127.0.0.1 >nul
)
exit /b 0
:wsl_bg_ok
set "BG_OK=1"
set "BG_WHY="
exit /b 0
:wsl_bg_fail
rem wsl.exe가 오류로 바로 끝남(굳은 것이 아님). 끝 코드와 wsl이 한 말(오류 코드 줄 먼저)을 남긴다
set "BG_RC=?"
set /p BG_RC=<"%OKF%.fail"
set "BG_ERR="
for /f "usebackq delims=" %%l in ("%OKF%.out") do if not defined BG_ERR set "BG_ERR=%%l"
for /f "delims=" %%l in ('findstr /c:"Wsl/" "%OKF%.out" 2^>nul') do set "BG_ERR=%%l"
if defined BG_ERR set "BG_ERR=!BG_ERR:"='!"
if defined BG_ERR set "BG_ERR=!BG_ERR:~0,150!"
set "BG_WHY=끝 코드 !BG_RC!: !BG_ERR!"
exit /b 0

:load
set "%~1=0"
if exist "%STATE_DIR%\%~1" set /p %~1=<"%STATE_DIR%\%~1"
set /a %~1=%~1+0 >nul 2>&1 || set "%~1=0"
exit /b 0

:save
> "%STATE_DIR%\%~1" echo !%~1!
exit /b 0

rem %1 = 적을 말. 변수에 담아 늦게 풀어 쓴다(말 안에 & < > 가 있어도 깨지지 않게)
:log
set "LOGMSG=%~1"
set "LOGT=%time: =0%"
>> "%LOG%" echo %date% !LOGT:~0,8! !LOGMSG!
exit /b 0

rem ---- 6) 저장·기록 ----
:finish
for %%v in (%STATE_VARS%) do call :save %%v
> "%STATE_DIR%\deploy_mtime" echo(!deploy_mtime!
set "TMPF=%METRICS_DIR%\watchdog.prom.tmp"
> "%TMPF%" echo # HELP laptop_watchdog_wsl_restarts_total Times the watchdog ran wsl --shutdown and started WSL again.
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_restarts_total counter
>> "%TMPF%" echo laptop_watchdog_wsl_restarts_total !wsl_restarts!
>> "%TMPF%" echo # HELP laptop_watchdog_wsl_starts_total Times the watchdog found WSL stopped and started it (no shutdown).
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_starts_total counter
>> "%TMPF%" echo laptop_watchdog_wsl_starts_total !wsl_starts!
>> "%TMPF%" echo # HELP laptop_watchdog_container_restarts_total Times the watchdog restarted one app's containers.
>> "%TMPF%" echo # TYPE laptop_watchdog_container_restarts_total counter
>> "%TMPF%" echo laptop_watchdog_container_restarts_total{app="ruda"} !ruda_ctr!
>> "%TMPF%" echo laptop_watchdog_container_restarts_total{app="sseobom"} !sseobom_ctr!
if "!mygpt_absent!"=="0" >> "%TMPF%" echo laptop_watchdog_container_restarts_total{app="mygpt"} !mygpt_ctr!
>> "%TMPF%" echo # HELP laptop_watchdog_image_missing 1 if the app was down and its image was missing, so the watchdog did not start it (it never builds).
>> "%TMPF%" echo # TYPE laptop_watchdog_image_missing gauge
>> "%TMPF%" echo laptop_watchdog_image_missing{app="ruda"} !ruda_noimg!
>> "%TMPF%" echo laptop_watchdog_image_missing{app="sseobom"} !sseobom_noimg!
if "!mygpt_absent!"=="0" >> "%TMPF%" echo laptop_watchdog_image_missing{app="mygpt"} !mygpt_noimg!
>> "%TMPF%" echo # HELP laptop_watchdog_fail_streak Consecutive failed health checks from Windows (minutes).
>> "%TMPF%" echo # TYPE laptop_watchdog_fail_streak gauge
>> "%TMPF%" echo laptop_watchdog_fail_streak{app="ruda"} !ruda_fails!
>> "%TMPF%" echo laptop_watchdog_fail_streak{app="sseobom"} !sseobom_fails!
if "!mygpt_absent!"=="0" >> "%TMPF%" echo laptop_watchdog_fail_streak{app="mygpt"} !mygpt_fails!
>> "%TMPF%" echo # HELP laptop_watchdog_health_fails_total Failed health checks from Windows, all runs added up (short blips included).
>> "%TMPF%" echo # TYPE laptop_watchdog_health_fails_total counter
>> "%TMPF%" echo laptop_watchdog_health_fails_total{app="ruda"} !ruda_failtotal!
>> "%TMPF%" echo laptop_watchdog_health_fails_total{app="sseobom"} !sseobom_failtotal!
if "!mygpt_absent!"=="0" >> "%TMPF%" echo laptop_watchdog_health_fails_total{app="mygpt"} !mygpt_failtotal!
>> "%TMPF%" echo # HELP laptop_watchdog_wsl_ok 1 if WSL answered on the last run, 0 if not, -1 if not checked (paused).
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_ok gauge
>> "%TMPF%" echo laptop_watchdog_wsl_ok !WSL_OK!
>> "%TMPF%" echo # HELP laptop_watchdog_wsl_state WSL distro state asked without starting it: 1 running, 0 stopped, -1 unknown.
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_state gauge
>> "%TMPF%" echo laptop_watchdog_wsl_state !WSL_STATE!
>> "%TMPF%" echo # HELP laptop_watchdog_wsl_up_fail_streak Consecutive failed tries to get WSL up (0 = fine). Retries are spaced out as this grows.
>> "%TMPF%" echo # TYPE laptop_watchdog_wsl_up_fail_streak gauge
>> "%TMPF%" echo laptop_watchdog_wsl_up_fail_streak !wsl_up_fails!
>> "%TMPF%" echo # HELP laptop_watchdog_waiting_busy Running jobs the watchdog is waiting for before restarting WSL (0 = not waiting).
>> "%TMPF%" echo # TYPE laptop_watchdog_waiting_busy gauge
>> "%TMPF%" echo laptop_watchdog_waiting_busy !WAITING_BUSY!
>> "%TMPF%" echo # HELP laptop_watchdog_deploy_paused 1 while the deploy flag file makes the watchdog pause.
>> "%TMPF%" echo # TYPE laptop_watchdog_deploy_paused gauge
>> "%TMPF%" echo laptop_watchdog_deploy_paused !DEPLOY_PAUSED!
>> "%TMPF%" echo # HELP laptop_watchdog_paused 1 while the pause flag file (made by a person) stops the watchdog from doing anything.
>> "%TMPF%" echo # TYPE laptop_watchdog_paused gauge
>> "%TMPF%" echo laptop_watchdog_paused !PAUSED!
>> "%TMPF%" echo # HELP laptop_watchdog_outbound_fail_streak Minutes in a row Windows reached all outside targets but WSL missed 2 or more.
>> "%TMPF%" echo # TYPE laptop_watchdog_outbound_fail_streak gauge
>> "%TMPF%" echo laptop_watchdog_outbound_fail_streak !out_fails!
>> "%TMPF%" echo # HELP laptop_watchdog_outbound_wsl_restarts_total Times the watchdog restarted WSL because only the WSL outside path was stuck.
>> "%TMPF%" echo # TYPE laptop_watchdog_outbound_wsl_restarts_total counter
>> "%TMPF%" echo laptop_watchdog_outbound_wsl_restarts_total !out_restarts!
>> "%TMPF%" echo # HELP laptop_watchdog_outbound_hold_minutes Minutes left before the watchdog may restart WSL again for the WSL outside path (0 = may).
>> "%TMPF%" echo # TYPE laptop_watchdog_outbound_hold_minutes gauge
>> "%TMPF%" echo laptop_watchdog_outbound_hold_minutes !out_hold!
if "!OUT_MEASURED!"=="1" call :outbound_prom
if "!HEAL_RAN!"=="1" (
    type "%STATE_DIR%\heal.prom" >> "%TMPF%"
) else (
    if exist "%STATE_DIR%\heal_total.prom" type "%STATE_DIR%\heal_total.prom" >> "%TMPF%"
)
move /y "%TMPF%" "%METRICS_DIR%\watchdog.prom" >nul
rem 디스크·연결기 PID·Aside(재는 것이 주된 일). 여기서 실패해도 위의 WSL 살리기는 이미 끝났다
call "%HERE%\host-check.cmd" --utf8
exit /b 0

rem 바깥 연결 지표: 1 닿음(HTTP 코드가 나옴), 0 못 닿음, -1 WSL 쪽 결과를 못 읽음
:outbound_prom
>> "%TMPF%" echo # HELP laptop_outbound_ok 1 if curl -4 got any HTTP code from the outside target this run, 0 if not, -1 unknown.
>> "%TMPF%" echo # TYPE laptop_outbound_ok gauge
for %%i in (1 2 3) do call :outbound_prom_one %%i
exit /b 0
:outbound_prom_one
set "V=1"
if "!OW%~1!"=="000" set "V=0"
>> "%TMPF%" echo laptop_outbound_ok{side="windows",target="!OUTBOUND_%~1_NAME!"} !V!
set "V=1"
if "!OL%~1!"=="000" set "V=0"
if not "!OUT_WSL_READ!"=="1" set "V=-1"
>> "%TMPF%" echo laptop_outbound_ok{side="wsl",target="!OUTBOUND_%~1_NAME!"} !V!
exit /b 0
