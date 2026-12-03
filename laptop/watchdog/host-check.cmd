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
rem 노트북 바탕 확인: 디스크 남은 공간, 연결기 PID, Aside 프로세스 → host.prom(그라파나)과 watchdog.log.
rem watchdog.cmd가 1분마다 끝에서 부른다(작업 스케줄러에 따로 등록하지 않는다). 혼자 돌려도 된다(재기만 함).
rem   디스크   : dir로 남은 바이트를 읽는다(권한·PowerShell·wmic 필요 없음). 안 되면 WSL이 응답할 때 df /mnt/<글자>.
rem              둘 다 안 되면 laptop_disk_measured 0(못 잼)으로 남긴다. 기준보다 적으면 watchdog.log에 한 줄(DISK_WARN_EVERY분에 한 번)
rem   연결기   : PID 파일의 번호가 python으로 살아 있는지(tasklist). 숫자만 낸다. 끄고 켜기는 하지 않는다
rem              (같은 연결기가 몇 개 떠 있는지는 명령줄을 읽어야 해서 agents-memory.ps1이 5분마다 센다)
rem   Aside    : Aside.exe·aside-daemon.exe 개수. ASIDE_AUTOSTART=1일 때만 꺼져 있으면 켠다(조건은 config.cmd)
rem wsl --shutdown·컨테이너 다시 띄우기는 여기서 하지 않는다(watchdog.cmd 한 곳에서만).
rem %STATE_DIR%·%METRICS_DIR% 안의 자기 파일 말고는 지우거나 옮기지 않는다.
if defined HERE if defined LOG goto ready
rem 혼자 돌릴 때: 설정을 읽고, WSL은 건드리지 않는다(멈춘 것처럼 재기만 한다)
set "HERE=%~dp0"
set "HERE=%HERE:~0,-1%"
call "%HERE%\..\config.cmd"
if not exist "%STATE_DIR%" mkdir "%STATE_DIR%"
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"
set "LOG=%STATE_DIR%\watchdog.log"
set "PAUSED=1"
set "WSL_OK=-1"
:ready
if not defined PAUSED set "PAUSED=0"
if not defined WSL_OK set "WSL_OK=-1"

for %%d in (%DISK_DRIVES%) do call :disk_one %%d
call :agent_one ruda RUDA
call :agent_one sseobom SSEOBOM
call :aside

rem ---- host.prom(같은 이름의 지표는 한데 모아 쓴다) ----
set "TMPF=%METRICS_DIR%\host.prom.tmp"
> "%TMPF%" echo # HELP laptop_disk_measured 1 if the free space of the volume could be read on the last run, 0 if not.
>> "%TMPF%" echo # TYPE laptop_disk_measured gauge
for %%d in (%DISK_DRIVES%) do >> "%TMPF%" echo laptop_disk_measured{volume="%%d:"} !D_OK_%%d!
>> "%TMPF%" echo # HELP laptop_disk_method How the free space was read: 1 dir, 2 df inside WSL, 0 not read.
>> "%TMPF%" echo # TYPE laptop_disk_method gauge
for %%d in (%DISK_DRIVES%) do >> "%TMPF%" echo laptop_disk_method{volume="%%d:"} !D_M_%%d!
>> "%TMPF%" echo # HELP laptop_disk_free_bytes Free bytes on the volume (no sample when it could not be read).
>> "%TMPF%" echo # TYPE laptop_disk_free_bytes gauge
for %%d in (%DISK_DRIVES%) do if defined D_FREE_%%d >> "%TMPF%" echo laptop_disk_free_bytes{volume="%%d:"} !D_FREE_%%d!
>> "%TMPF%" echo # HELP laptop_disk_min_free_gib Free space the watchdog wants at least, in GiB (config DISK_MIN_GB_x).
>> "%TMPF%" echo # TYPE laptop_disk_min_free_gib gauge
for %%d in (%DISK_DRIVES%) do >> "%TMPF%" echo laptop_disk_min_free_gib{volume="%%d:"} !D_MIN_%%d!
>> "%TMPF%" echo # HELP laptop_disk_low 1 if free space is under laptop_disk_min_free_gib, 0 if not, -1 if not read.
>> "%TMPF%" echo # TYPE laptop_disk_low gauge
for %%d in (%DISK_DRIVES%) do >> "%TMPF%" echo laptop_disk_low{volume="%%d:"} !D_LOW_%%d!
>> "%TMPF%" echo # HELP laptop_agent_pidfile_present 1 if the connector's PID file exists.
>> "%TMPF%" echo # TYPE laptop_agent_pidfile_present gauge
>> "%TMPF%" echo laptop_agent_pidfile_present{app="ruda"} !A_FILE_ruda!
>> "%TMPF%" echo laptop_agent_pidfile_present{app="sseobom"} !A_FILE_sseobom!
>> "%TMPF%" echo # HELP laptop_agent_pid_alive 1 if the PID in the connector's PID file is a live python process.
>> "%TMPF%" echo # TYPE laptop_agent_pid_alive gauge
>> "%TMPF%" echo laptop_agent_pid_alive{app="ruda"} !A_ALIVE_ruda!
>> "%TMPF%" echo laptop_agent_pid_alive{app="sseobom"} !A_ALIVE_sseobom!
>> "%TMPF%" echo # HELP laptop_agent_connected Connector state told by the app (status URL): 1 attached, 0 not, -1 could not ask. No sample if no URL is set.
>> "%TMPF%" echo # TYPE laptop_agent_connected gauge
if defined A_CONN_ruda >> "%TMPF%" echo laptop_agent_connected{app="ruda"} !A_CONN_ruda!
if defined A_CONN_sseobom >> "%TMPF%" echo laptop_agent_connected{app="sseobom"} !A_CONN_sseobom!
>> "%TMPF%" echo # HELP laptop_agent_last_seen_seconds Seconds since the app last heard from its connector (status URL). No sample if never heard.
>> "%TMPF%" echo # TYPE laptop_agent_last_seen_seconds gauge
if defined A_SEEN_ruda >> "%TMPF%" echo laptop_agent_last_seen_seconds{app="ruda"} !A_SEEN_ruda!
if defined A_SEEN_sseobom >> "%TMPF%" echo laptop_agent_last_seen_seconds{app="sseobom"} !A_SEEN_sseobom!
>> "%TMPF%" echo # HELP laptop_agent_busy_jobs Jobs the connector is working on, told by the app (status URL). While above 0, a growing last_seen is normal.
>> "%TMPF%" echo # TYPE laptop_agent_busy_jobs gauge
if defined A_BUSY_ruda >> "%TMPF%" echo laptop_agent_busy_jobs{app="ruda"} !A_BUSY_ruda!
if defined A_BUSY_sseobom >> "%TMPF%" echo laptop_agent_busy_jobs{app="sseobom"} !A_BUSY_sseobom!
>> "%TMPF%" echo # HELP laptop_agent_logged_out_services Services whose login is gone, told by the app (5th number of the status URL, if any).
>> "%TMPF%" echo # TYPE laptop_agent_logged_out_services gauge
if defined A_OUT_ruda >> "%TMPF%" echo laptop_agent_logged_out_services{app="ruda"} !A_OUT_ruda!
if defined A_OUT_sseobom >> "%TMPF%" echo laptop_agent_logged_out_services{app="sseobom"} !A_OUT_sseobom!
>> "%TMPF%" echo # HELP laptop_aside_processes Processes with this image name (Aside.exe 0 = Aside is closed). -1 if tasklist gave nothing.
>> "%TMPF%" echo # TYPE laptop_aside_processes gauge
if defined ASIDE_IMAGE >> "%TMPF%" echo laptop_aside_processes{image="%ASIDE_IMAGE%"} !ASIDE_N!
if defined ASIDE_DAEMON_IMAGE >> "%TMPF%" echo laptop_aside_processes{image="%ASIDE_DAEMON_IMAGE%"} !ASIDE_DN!
>> "%TMPF%" echo # HELP laptop_aside_autostart_enabled 1 if the watchdog may start Aside when it is closed (config ASIDE_AUTOSTART).
>> "%TMPF%" echo # TYPE laptop_aside_autostart_enabled gauge
>> "%TMPF%" echo laptop_aside_autostart_enabled !ASIDE_ON!
>> "%TMPF%" echo # HELP laptop_aside_starts_total Times the watchdog started Aside.
>> "%TMPF%" echo # TYPE laptop_aside_starts_total counter
>> "%TMPF%" echo laptop_aside_starts_total !aside_starts!
move /y "%TMPF%" "%METRICS_DIR%\host.prom" >nul
exit /b 0

rem =====================================================================
rem %1 = 드라이브 글자. 결과: D_OK_x(1/0), D_M_x(방법), D_FREE_x(바이트, 못 재면 없음), D_MIN_x(기준 GB), D_LOW_x(1/0/-1)
:disk_one
set "DL=%~1"
set "FREE="
set "M=0"
rem 1) dir의 마지막 줄 셋째 낱말이 남은 바이트(/-c = 쉼표 없이). 한국어 "12개 디렉터리  50123456789 바이트 남음", 영어 "12 Dir(s)  50123456789 bytes free"
set "LAST="
for /f "delims=" %%l in ('dir /-c %DL%:\ 2^>nul') do set "LAST=%%l"
set "V="
if defined LAST for /f "tokens=3" %%b in ("!LAST!") do set "V=%%b"
call :digits V
if defined V (
    set "FREE=!V!"
    set "M=1"
)
rem 2) WSL이 이번 회차에 응답했을 때만 df(꺼진 WSL을 이것 때문에 켜지 않는다). /mnt/c 처럼 소문자
if not defined FREE if "%WSL_OK%"=="1" (
    set "LC=%DL%"
    for %%x in (a b c d e f g h i j k l m n o p q r s t u v w x y z) do if /i "%%x"=="%DL%" set "LC=%%x"
    set "V="
    for /f "skip=1 tokens=4" %%b in ('%WSL_EXE% -d %WSL_DISTRO% --exec df -P -B1 /mnt/!LC! 2^>nul') do set "V=%%b"
    call :digits V
    if defined V (
        set "FREE=!V!"
        set "M=2"
    )
)
set "MIN=!DISK_MIN_GB_%DL%!"
if not defined MIN set "MIN=0"
call :loadn disk_warn_%DL%
call :loadn disk_low_%DL%
set "WARN=!disk_warn_%DL%!"
set "WASLOW=!disk_low_%DL%!"
if !WARN! GTR 0 set /a WARN-=1
set "D_M_%DL%=!M!"
set "D_MIN_%DL%=!MIN!"
if not defined FREE (
    set "D_OK_%DL%=0"
    set "D_LOW_%DL%=-1"
    set "D_FREE_%DL%="
    if !WARN! LEQ 0 (
        call :log "디스크 남은 공간을 못 잼(%DL%: dir도 WSL df도 안 됨) - 직접 확인해 주세요"
        set "WARN=%DISK_WARN_EVERY%"
    )
    goto disk_save
)
set "D_OK_%DL%=1"
set "D_FREE_%DL%=!FREE!"
rem cmd는 21억 넘는 수를 못 다뤄서 뒤 6자리를 떼어 MB(10^6)로 견준다. 1GiB = 1074MB쯤
set "MB=!FREE:~0,-6!"
if not defined MB set "MB=0"
set /a LIM=MIN*1074
set /a G10=MB*10/1074
if !G10! LSS 10 set "G10=0!G10!"
set "GTXT=!G10:~0,-1!.!G10:~-1!GB"
set "LOW=0"
if !MB! LSS !LIM! set "LOW=1"
set "D_LOW_%DL%=!LOW!"
if "!LOW!"=="1" (
    if !WARN! LEQ 0 (
        call :log "디스크 여유 부족: %DL%: 남은 공간 !GTXT!(기준 !MIN!GB 아래) - 정리해 주세요. 가득 차면 WSL이 내려가고 다시 켜지지 않아요(12-02)"
        set "WARN=%DISK_WARN_EVERY%"
    )
) else (
    if "!WASLOW!"=="1" call :log "디스크 여유 돌아옴: %DL%: 남은 공간 !GTXT!(기준 !MIN!GB)"
    set "WARN=0"
)
set "disk_low_%DL%=!LOW!"
call :saven disk_low_%DL%
:disk_save
set "disk_warn_%DL%=!WARN!"
call :saven disk_warn_%DL%
exit /b 0

rem %1 = 이름(ruda/sseobom), %2 = 설정 앞이름. 결과: A_FILE_x, A_ALIVE_x, (주소가 있을 때) A_CONN_x, A_SEEN_x
:agent_one
set "AN=%~1"
set "PF=!%~2_AGENT_PIDFILE!"
set "PID="
set "A_FILE_%AN%=0"
set "A_ALIVE_%AN%=0"
if defined PF if exist "!PF!" (
    set "A_FILE_%AN%=1"
    set /p PID=<"!PF!"
)
if defined PID set "PID=!PID: =!"
call :digits PID
rem 그 번호의 프로세스 이름이 py로 시작하면(python.exe·pythonw.exe·py.exe) 살아 있는 것. 배포(deploy.sh)와 같은 기준
if defined PID for /f "tokens=1 delims=," %%n in ('%TASKLIST_EXE% /FI "PID eq !PID!" /NH /FO CSV 2^>nul') do (
    set "NM=%%~n"
    if /i "!NM:~0,2!"=="py" set "A_ALIVE_%AN%=1"
)
call :loadn agent_dead_%AN%
set "DEAD=!agent_dead_%AN%!"
if "!A_FILE_%AN%!"=="1" if "!A_ALIVE_%AN%!"=="0" (
    set /a DEAD+=1
    if !DEAD!==%AGENT_PID_DEAD_LOG% call :log "%AN% 연결기 PID !PID!이 살아 있지 않음(%AGENT_PID_DEAD_LOG%분째. 작업은 '실행 중'으로 보여도 안쪽 python은 꺼진 것) - 지금은 기록만 함"
    goto agent_save
)
if !DEAD! GEQ %AGENT_PID_DEAD_LOG% call :log "%AN% 연결기 PID 다시 살아 있음(PID !PID!, !DEAD!분 만에)"
set "DEAD=0"
:agent_save
set "agent_dead_%AN%=!DEAD!"
call :saven agent_dead_%AN%
rem 앱이 알려 주는 연결 상태(주소가 정해졌을 때만). 본문 첫 줄 "붙음 연결기수 마지막응답뒤초 진행중작업수 [로그인풀린서비스수]"
rem 숫자가 넷(루다)이든 다섯(써봄 제안)이든 읽는다. 첫째가 숫자가 아니면 못 읽은 것(-1)
set "A_CONN_%AN%="
set "A_SEEN_%AN%="
set "A_BUSY_%AN%="
set "A_OUT_%AN%="
set "SU=!%~2_AGENT_STATUS!"
if not defined SU exit /b 0
set "A_CONN_%AN%=-1"
set "S1="
set "S3="
set "S4="
set "S5="
set "GOT="
set "SF=%STATE_DIR%\status.tmp"
rem 첫째 주소가 응답하지 않거나 200이 아니면(-f) 둘째 주소(_AGENT_STATUS_ALT, 비면 안 봄)를 본다
set "SU2=!%~2_AGENT_STATUS_ALT!"
curl.exe -s -f -m 5 "!SU!" > "%SF%" 2>nul
set "SRC=!errorlevel!"
if not "!SRC!"=="0" if defined SU2 (
    curl.exe -s -f -m 5 "!SU2!" > "%SF%" 2>nul
    set "SRC=!errorlevel!"
)
rem 첫 줄만 읽는다(써봄은 둘째 줄이 한글 칸 설명)
if "!SRC!"=="0" for /f "usebackq tokens=1-5" %%a in ("%SF%") do if not defined GOT (
    set "GOT=1"
    set "S1=%%a"
    set "S3=%%c"
    set "S4=%%d"
    set "S5=%%e"
)
del "%SF%" >nul 2>&1
call :digits S1
call :digits S3
call :digits S4
call :digits S5
rem 마지막 응답 뒤 초: 999999(루다: 한 번도 못 들음)와 -1(써봄: 기록 없음. 숫자가 아니라 위에서 비워짐)은 지표를 내지 않는다
if "!S3!"=="999999" set "S3="
call :loadn agent_off_%AN%
set "OFF=!agent_off_%AN%!"
if not defined S1 goto status_save
set "A_CONN_%AN%=!S1!"
if defined S3 set "A_SEEN_%AN%=!S3!"
if defined S4 set "A_BUSY_%AN%=!S4!"
if defined S5 set "A_OUT_%AN%=!S5!"
rem 붙음 0이 이어지는 것만 문제로 본다. 배포 표시가 있는 동안은 세지 않는다(백엔드를 다시 켠 직후 잠깐은 0이 정상).
rem 주소가 응답하지 않는 것(-1)은 서버가 내려간 것이라 여기서 세지 않는다(health 쪽 몫). 숫자만 낸다(끄고 켜지 않음)
set "SEENTXT=모름"
if defined S3 set "SEENTXT=!S3!초 전"
if not "!S1!"=="0" goto status_on
if exist "%DEPLOY_FLAG%" goto status_save
set /a OFF+=1
if !OFF!==%AGENT_OFF_LOG% call :log "%AN% 연결기가 서버에 붙어 있지 않음(%AGENT_OFF_LOG%분째. 서버는 응답함, 마지막 소식 !SEENTXT!) - 지금은 기록만 함"
goto status_save
:status_on
if !OFF! GEQ %AGENT_OFF_LOG% call :log "%AN% 연결기가 서버에 다시 붙음(!OFF!분 만에)"
set "OFF=0"
:status_save
set "agent_off_%AN%=!OFF!"
call :saven agent_off_%AN%
exit /b 0

:aside
call :loadn aside_down
call :loadn aside_wait
call :loadn aside_tries
call :loadn aside_starts
set "ASIDE_ON=0"
if "%ASIDE_AUTOSTART%"=="1" set "ASIDE_ON=1"
set "ASIDE_N=-1"
set "ASIDE_DN=-1"
if defined ASIDE_DAEMON_IMAGE (
    call :count_image "%ASIDE_DAEMON_IMAGE%"
    set "ASIDE_DN=!CNT!"
)
if not defined ASIDE_IMAGE exit /b 0
call :count_image "%ASIDE_IMAGE%"
set "ASIDE_N=!CNT!"
if !aside_wait! GTR 0 set /a aside_wait-=1
rem 못 읽었으면(-1) 꺼진 것으로 치지 않는다
if !ASIDE_N! LSS 0 goto aside_save
if !ASIDE_N! GTR 0 (
    if !aside_down! GEQ %ASIDE_START_AFTER% call :log "Aside 다시 켜져 있음(%ASIDE_IMAGE% !ASIDE_N!개, !aside_down!분 만에)"
    set "aside_down=0"
    set "aside_tries=0"
    goto aside_save
)
set /a aside_down+=1
if !aside_down!==%ASIDE_START_AFTER% call :log "Aside가 꺼져 있음(%ASIDE_IMAGE% 0개, %ASIDE_START_AFTER%분째)"
if !aside_down! LSS %ASIDE_START_AFTER% goto aside_save
rem ---- 다시 켜기: 설정이 켜져 있고 실행 파일이 정해졌을 때만 ----
if not "%ASIDE_AUTOSTART%"=="1" goto aside_save
if not defined ASIDE_EXE goto aside_save
if !aside_wait! GTR 0 goto aside_save
if !aside_tries! GEQ %ASIDE_MAX_TRIES% goto aside_save
if "%PAUSED%"=="1" goto aside_save
if exist "%DEPLOY_FLAG%" goto aside_save
if not "%WSL_OK%"=="1" goto aside_save
if not exist "%ASIDE_EXE%" (
    call :log "Aside를 켜려 했지만 실행 파일이 없음(%ASIDE_EXE%) - config의 ASIDE_EXE를 확인해 주세요"
    set "aside_wait=%DISK_WARN_EVERY%"
    goto aside_save
)
rem 진행 중 작업이 있으면 건드리지 않는다(못 읽은 앱 -1은 watchdog과 같이 0으로 본다)
set "B_RUDA=-1"
set "B_SSEOBOM=-1"
for /f "tokens=1,2" %%a in ('%WSL_EXE% -d %WSL_DISTRO% -u root --cd "%HERE%" --exec sh busy-count.sh "%RUDA_DIR%" "%SSEOBOM_DIR%" 2^>nul') do (
    set "B_RUDA=%%a"
    set "B_SSEOBOM=%%b"
)
set /a busy=0
if !B_RUDA! GTR 0 set /a busy+=B_RUDA
if !B_SSEOBOM! GTR 0 set /a busy+=B_SSEOBOM
if !busy! GTR 0 goto aside_save
set /a aside_tries+=1
set /a aside_starts+=1
set "aside_wait=%ASIDE_RETRY_WAIT%"
call :log "Aside가 !aside_down!분째 꺼져 있음 → 켬(!aside_tries!번째, %ASIDE_EXE%). 로그인이 풀렸으면 Aside에서 다시 로그인해야 해요"
if !aside_tries! GEQ %ASIDE_MAX_TRIES% call :log "Aside를 %ASIDE_MAX_TRIES%번 켰음 - 이번에도 안 뜨면 더 켜지 않음(직접 확인해 주세요)"
start "" "%ASIDE_EXE%"
:aside_save
for %%v in (aside_down aside_wait aside_tries aside_starts) do call :saven %%v
exit /b 0

rem %1 = 이미지 이름(대소문자 그대로 견준다: Aside.exe와 명령줄 도구 aside.exe를 가르려고). 결과 CNT(tasklist가 아무 말도 없으면 -1)
:count_image
set "CNT=-1"
for /f "tokens=1 delims=," %%n in ('%TASKLIST_EXE% /FI "IMAGENAME eq %~1" /NH /FO CSV 2^>nul') do (
    if !CNT! LSS 0 set "CNT=0"
    if "%%~n"=="%~1" set /a CNT+=1
)
exit /b 0

rem %1 = 변수 이름. 숫자만으로 된 값이 아니면 비운다
:digits
if not defined %~1 exit /b 0
for /f "delims=0123456789" %%x in ("!%~1!") do set "%~1="
exit /b 0

:loadn
set "%~1=0"
if exist "%STATE_DIR%\%~1" set /p %~1=<"%STATE_DIR%\%~1"
set /a %~1=%~1+0 >nul 2>&1 || set "%~1=0"
exit /b 0

:saven
> "%STATE_DIR%\%~1" echo !%~1!
exit /b 0

:log
set "LOGMSG=%~1"
set "LOGT=%time: =0%"
>> "%LOG%" echo %date% !LOGT:~0,8! !LOGMSG!
exit /b 0
