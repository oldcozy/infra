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
rem 노트북 안쪽 확인: Windows에서 앱 health를 불러 windows_exporter textfile(inside.prom)로 남긴다.
rem 작업 스케줄러 "infra 안쪽 확인"이 1분마다 실행. 주소는 config.cmd(연결기가 쓰는 길, watchdog과 같은 기준).
rem   루다·써봄: Tailscale 주소(첫째) + 127.0.0.1(둘째, 루다 8100·써봄 8000)
rem   My GPT: 127.0.0.1:8200 하나. 운영 폴더(MYGPT_WIN_DIR)나 그 안의 .env가 없으면 부르지 않는다(laptop_app_installed{app="mygpt"} 0)
rem   laptop_inside_up             앱마다 하나. 주소 중 하나라도 200이면 1(watchdog이 정상으로 보는 기준)
rem   laptop_inside_path_duration_seconds·laptop_inside_path_curl_exit  주소마다 걸린 시간·curl 끝 코드(1분짜리 깜빡임의 원인을 가리려고)
rem   laptop_inside_path_up        주소마다 하나(path="main" 첫째 / "alt" 둘째, target=주소의 호스트:포트). 어느 길이 응답했는지 본다
rem   laptop_inside_path_retried   주소마다 하나. 1 = 이번 확인에서 "연결 즉시 끊김(56)"을 받아 한 번 더 불렀다(다시 부른 결과와 상관없이)
rem 2026-12-01 장애(Windows→127.0.0.1:8100만 응답 없음)는 바깥에서 안 보여서 여기서 잰다. 고치지는 않는다(watchdog이 한다).
rem 한 번 더 확인(2026-12-10): 세 앱이 같은 분에 함께 0이 되고, 그때 두 길 모두 curl 56·약 0.002초, 다음 분엔 정상인 일이 잦았다
rem   (12-09 감시 기록. 바깥 주소·메모리 정상, WSL 재시작 없음 → Windows→WSL 포트 중계가 가끔 연결을 바로 끊는 것. 앱 고장 아님).
rem   그래서 첫 바퀴에서 "1초 안에 56"을 받은 주소만 모아 1초 한 번 쉬고, 그 주소들을 한 번씩만 다시 부른다(최대 RETRY_MAX_SEC초).
rem   7(거절)·28(시간 초과)·52(빈 응답) 등 다른 코드와, 1초 넘게 걸린 56은 다시 부르지 않는다(진짜 장애를 늦게 알리지 않고, 1분 안에 끝나게).
rem   curl_exit·http_status·duration·up은 마지막 시도 값이다(대시보드가 보는 값 = 실제 판단). 첫 시도가 56이었다는 것은 retried 1로 안다.
rem   걸리는 시간(주소 5개: 루다 2·써봄 2·My GPT 1): 다시 부르는 주소는 첫 시도가 1초 안이었으므로 주소마다 1+RETRY_MAX_SEC초 안.
rem   최악은 다섯 다 10초 시간 초과(다시 안 부름) = 약 50초로 전과 같고, 다섯 다 빠른 56이면 약 5×1 + 1 + 5×3 = 21초.
call "%~dp0config.cmd"
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"
if not defined RETRY_MAX_SEC set "RETRY_MAX_SEC=3"

call :probe_paths RUDA
call :probe_paths SSEOBOM
rem My GPT: 운영 폴더나 그 안의 .env가 없으면(아직 설치 전) 부르지 않고, laptop_app_installed 0만 남긴다
set "MYGPT_ON=1"
if defined MYGPT_WIN_DIR if not exist "%MYGPT_WIN_DIR%\" set "MYGPT_ON=0"
if defined MYGPT_WIN_DIR if not exist "%MYGPT_WIN_DIR%\.env" set "MYGPT_ON=0"
if "!MYGPT_ON!"=="1" call :probe_paths MYGPT

rem 첫 바퀴에서 빠른 56을 받은 주소만 모아, 1초 한 번 쉬고 한 번씩 다시 부른다
rem   쉬기는 ping -n 2 = 약 1초. timeout 명령은 입력이 없는 예약 작업에서 오류를 낸다
set "RETRY_LIST="
for %%p in (RUDA_MAIN RUDA_ALT SSEOBOM_MAIN SSEOBOM_ALT MYGPT_MAIN MYGPT_ALT) do if "!%%p_FAST56!"=="1" set "RETRY_LIST=!RETRY_LIST! %%p"
if defined RETRY_LIST (
    ping -n 2 127.0.0.1 >nul
    for %%p in (!RETRY_LIST!) do (
        call :probe %%p "!%%p_URL!" %RETRY_MAX_SEC%
        set "%%p_RETRIED=1"
    )
)

call :combine RUDA
call :combine SSEOBOM
if "!MYGPT_ON!"=="1" call :combine MYGPT

rem 다 쓴 뒤 한 번에 바꿔 끼운다(windows_exporter가 반쯤 쓴 파일을 읽지 않게). *.prom만 읽으므로 .tmp는 무시된다.
set "TMPF=%METRICS_DIR%\inside.prom.tmp"
> "%TMPF%" echo # HELP laptop_inside_up 1 if Windows got HTTP 200 from any of the app's health URLs (main or alt).
>> "%TMPF%" echo # TYPE laptop_inside_up gauge
>> "%TMPF%" echo laptop_inside_up{app="ruda",port="8100"} !RUDA_UP!
>> "%TMPF%" echo laptop_inside_up{app="sseobom",port="8000"} !SSEOBOM_UP!
if "!MYGPT_ON!"=="1" >> "%TMPF%" echo laptop_inside_up{app="mygpt",port="8200"} !MYGPT_UP!
>> "%TMPF%" echo # HELP laptop_inside_http_status HTTP status code of the URL that answered, else of the main URL (0 = no response).
>> "%TMPF%" echo # TYPE laptop_inside_http_status gauge
>> "%TMPF%" echo laptop_inside_http_status{app="ruda",port="8100"} !RUDA_CODE!
>> "%TMPF%" echo laptop_inside_http_status{app="sseobom",port="8000"} !SSEOBOM_CODE!
if "!MYGPT_ON!"=="1" >> "%TMPF%" echo laptop_inside_http_status{app="mygpt",port="8200"} !MYGPT_CODE!
>> "%TMPF%" echo # HELP laptop_inside_duration_seconds Time the health request took (timeout 10s), same URL as laptop_inside_http_status.
>> "%TMPF%" echo # TYPE laptop_inside_duration_seconds gauge
>> "%TMPF%" echo laptop_inside_duration_seconds{app="ruda",port="8100"} !RUDA_SECS!
>> "%TMPF%" echo laptop_inside_duration_seconds{app="sseobom",port="8000"} !SSEOBOM_SECS!
if "!MYGPT_ON!"=="1" >> "%TMPF%" echo laptop_inside_duration_seconds{app="mygpt",port="8200"} !MYGPT_SECS!
>> "%TMPF%" echo # HELP laptop_inside_path_up 1 if Windows got HTTP 200 from this one health URL (path main = first, alt = second).
>> "%TMPF%" echo # TYPE laptop_inside_path_up gauge
call :emit_path up ruda RUDA UP
call :emit_path up sseobom SSEOBOM UP
if "!MYGPT_ON!"=="1" call :emit_path up mygpt MYGPT UP
>> "%TMPF%" echo # HELP laptop_inside_path_http_status HTTP status code from this one health URL (0 = no response).
>> "%TMPF%" echo # TYPE laptop_inside_path_http_status gauge
call :emit_path http_status ruda RUDA CODE
call :emit_path http_status sseobom SSEOBOM CODE
if "!MYGPT_ON!"=="1" call :emit_path http_status mygpt MYGPT CODE
>> "%TMPF%" echo # HELP laptop_inside_path_duration_seconds Time this one health request took (timeout 10s).
>> "%TMPF%" echo # TYPE laptop_inside_path_duration_seconds gauge
call :emit_path duration_seconds ruda RUDA SECS
call :emit_path duration_seconds sseobom SSEOBOM SECS
if "!MYGPT_ON!"=="1" call :emit_path duration_seconds mygpt MYGPT SECS
>> "%TMPF%" echo # HELP laptop_inside_path_curl_exit curl exit code of this one health request (0 ok, 7 refused, 28 timeout, 52 empty reply, 56 reset).
>> "%TMPF%" echo # TYPE laptop_inside_path_curl_exit gauge
call :emit_path curl_exit ruda RUDA RC
call :emit_path curl_exit sseobom SSEOBOM RC
if "!MYGPT_ON!"=="1" call :emit_path curl_exit mygpt MYGPT RC
>> "%TMPF%" echo # HELP laptop_inside_path_retried 1 if this URL first gave curl 56 (reset) within 1s and was asked once more after 1s; the other path metrics are from the last try.
>> "%TMPF%" echo # TYPE laptop_inside_path_retried gauge
call :emit_path retried ruda RUDA RETRIED
call :emit_path retried sseobom SSEOBOM RETRIED
if "!MYGPT_ON!"=="1" call :emit_path retried mygpt MYGPT RETRIED
>> "%TMPF%" echo # HELP laptop_app_installed 1 if the app's folder exists on this laptop (0 = not installed yet, so it is not checked).
>> "%TMPF%" echo # TYPE laptop_app_installed gauge
>> "%TMPF%" echo laptop_app_installed{app="mygpt"} !MYGPT_ON!
move /y "%TMPF%" "%METRICS_DIR%\inside.prom" >nul
exit /b 0

rem %1 = 설정 앞이름(RUDA/SSEOBOM/MYGPT). 첫째(_HEALTH)와 둘째(_HEALTH_ALT, 비면 안 봄)를 둘 다 부른다(첫 바퀴).
rem 결과: <앞이름>_MAIN_*, <앞이름>_ALT_*(주소별, :probe 결과), _RETRIED 0. 둘째가 없으면 <앞이름>_ALT_T·_ALT_FAST56은 빈 값
:probe_paths
set "%~1_ALT_T="
set "%~1_ALT_FAST56="
call :probe %~1_MAIN "!%~1_HEALTH!" 10
set "%~1_MAIN_RETRIED=0"
if not defined %~1_HEALTH_ALT exit /b 0
call :probe %~1_ALT "!%~1_HEALTH_ALT!" 10
set "%~1_ALT_RETRIED=0"
exit /b 0

rem %1 = 설정 앞이름. 다시 부른 것까지 끝난 주소별 값을 앱 하나로 합친다: <앞이름>_UP/_CODE/_SECS
:combine
set "%~1_UP=!%~1_MAIN_UP!"
set "%~1_CODE=!%~1_MAIN_CODE!"
set "%~1_SECS=!%~1_MAIN_SECS!"
if not defined %~1_ALT_T exit /b 0
rem 첫째가 실패하고 둘째가 응답했으면 합친 값은 둘째 것
if "!%~1_MAIN_UP!"=="0" if "!%~1_ALT_UP!"=="1" (
    set "%~1_UP=1"
    set "%~1_CODE=!%~1_ALT_CODE!"
    set "%~1_SECS=!%~1_ALT_SECS!"
)
exit /b 0

rem %1 = 지표 이름 끝(up/http_status/duration_seconds/curl_exit), %2 = app 라벨, %3 = 설정 앞이름, %4 = 값 종류(UP/CODE/SECS/RC)
:emit_path
>> "%TMPF%" echo laptop_inside_path_%~1{app="%~2",path="main",target="!%~3_MAIN_T!"} !%~3_MAIN_%~4!
if defined %~3_ALT_T >> "%TMPF%" echo laptop_inside_path_%~1{app="%~2",path="alt",target="!%~3_ALT_T!"} !%~3_ALT_%~4!
exit /b 0

rem %1 = 변수 앞이름, %2 = 주소, %3 = 시간 제한(초). 결과: <앞이름>_UP(0/1), _CODE(0=응답 없음), _SECS, _RC(curl 끝 코드),
rem   _T(주소의 호스트:포트), _URL(주소, 다시 부를 때 씀), _FAST56(1 = curl 56을 1초 안에 받음 → 다시 부를 대상)
:probe
set "P_CODE=000"
set "P_SECS=%~3"
rem 임시 파일로 받는다: curl 끝 코드(0 정상, 7 연결 거부, 28 시간 초과, 52 빈 응답, 56 받다 끊김)도 같이 남기려고
set "PF=%METRICS_DIR%\inside-curl.tmp"
curl.exe -s -o nul -m %~3 -w "%%{http_code} %%{time_total}" "%~2" > "%PF%" 2>nul
set "P_RC=!errorlevel!"
for /f "usebackq tokens=1,2" %%a in ("%PF%") do (
    set "P_CODE=%%a"
    set "P_SECS=%%b"
)
del "%PF%" >nul 2>&1
rem "000" → 0 으로(앞의 0 때문에 8진수로 읽히지 않게 문자열로 비교)
if "!P_CODE!"=="000" set "P_CODE=0"
set "P_UP=0"
if "!P_CODE!"=="200" set "P_UP=1"
set "%~1_UP=!P_UP!"
set "%~1_CODE=!P_CODE!"
set "%~1_SECS=!P_SECS!"
set "%~1_RC=!P_RC!"
set "%~1_URL=%~2"
rem 걸린 초의 정수 부분이 0이면(1초 안) 빠른 끊김. 소수를 비교하지 않으려고 점 앞만 본다
set "%~1_FAST56=0"
for /f "tokens=1 delims=." %%s in ("!P_SECS!") do if "!P_RC!"=="56" if "%%s"=="0" set "%~1_FAST56=1"
rem http://호스트:포트/길 → 호스트:포트
for /f "tokens=2 delims=/" %%t in ("%~2") do set "%~1_T=%%t"
exit /b 0
