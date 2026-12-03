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
rem   루다: 127.0.0.1:8100 하나.  써봄: Tailscale 주소(첫째) + 127.0.0.1:8000(둘째)
rem   My GPT: 127.0.0.1:8200 하나. 운영 폴더(MYGPT_WIN_DIR)나 그 안의 .env가 없으면 부르지 않는다(laptop_app_installed{app="mygpt"} 0)
rem   laptop_inside_up             앱마다 하나. 주소 중 하나라도 200이면 1(watchdog이 정상으로 보는 기준)
rem   laptop_inside_path_duration_seconds·laptop_inside_path_curl_exit  주소마다 걸린 시간·curl 끝 코드(1분짜리 깜빡임의 원인을 가리려고)
rem   laptop_inside_path_up        주소마다 하나(path="main" 첫째 / "alt" 둘째, target=주소의 호스트:포트). 어느 길이 응답했는지 본다
rem 2026-12-01 장애(Windows→127.0.0.1:8100만 응답 없음)는 바깥에서 안 보여서 여기서 잰다. 고치지는 않는다(watchdog이 한다).
call "%~dp0config.cmd"
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"

call :probe_app RUDA
call :probe_app SSEOBOM
rem My GPT: 운영 폴더나 그 안의 .env가 없으면(아직 설치 전) 부르지 않고, laptop_app_installed 0만 남긴다
set "MYGPT_ON=1"
if defined MYGPT_WIN_DIR if not exist "%MYGPT_WIN_DIR%\" set "MYGPT_ON=0"
if defined MYGPT_WIN_DIR if not exist "%MYGPT_WIN_DIR%\.env" set "MYGPT_ON=0"
if "!MYGPT_ON!"=="1" call :probe_app MYGPT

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
>> "%TMPF%" echo # HELP laptop_app_installed 1 if the app's folder exists on this laptop (0 = not installed yet, so it is not checked).
>> "%TMPF%" echo # TYPE laptop_app_installed gauge
>> "%TMPF%" echo laptop_app_installed{app="mygpt"} !MYGPT_ON!
move /y "%TMPF%" "%METRICS_DIR%\inside.prom" >nul
exit /b 0

rem %1 = 설정 앞이름(RUDA/SSEOBOM). 첫째(_HEALTH)와 둘째(_HEALTH_ALT, 비면 안 봄)를 둘 다 부른다.
rem 결과: <앞이름>_UP/_CODE/_SECS(합친 것), <앞이름>_MAIN_*, <앞이름>_ALT_*(주소별), <앞이름>_MAIN_T/_ALT_T(호스트:포트)
:probe_app
call :probe %~1_MAIN "!%~1_HEALTH!"
set "%~1_UP=!%~1_MAIN_UP!"
set "%~1_CODE=!%~1_MAIN_CODE!"
set "%~1_SECS=!%~1_MAIN_SECS!"
set "%~1_ALT_T="
if not defined %~1_HEALTH_ALT exit /b 0
call :probe %~1_ALT "!%~1_HEALTH_ALT!"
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

rem %1 = 변수 앞이름, %2 = 주소. 결과: <앞이름>_UP(0/1), _CODE(0=응답 없음), _SECS, _RC(curl 끝 코드), _T(주소의 호스트:포트)
:probe
set "P_CODE=000"
set "P_SECS=10"
rem 임시 파일로 받는다: curl 끝 코드(0 정상, 7 연결 거부, 28 시간 초과, 52 빈 응답, 56 받다 끊김)도 같이 남기려고
set "PF=%METRICS_DIR%\inside-curl.tmp"
curl.exe -s -o nul -m 10 -w "%%{http_code} %%{time_total}" "%~2" > "%PF%" 2>nul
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
rem http://호스트:포트/길 → 호스트:포트
for /f "tokens=2 delims=/" %%t in ("%~2") do set "%~1_T=%%t"
exit /b 0
