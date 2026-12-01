@echo off
rem 노트북 안쪽 확인: Windows에서 127.0.0.1:8100(루다)·127.0.0.1:8000(써봄) health를 불러
rem windows_exporter textfile(inside.prom)로 남긴다. 작업 스케줄러 "infra 안쪽 확인"이 1분마다 실행.
rem 2026-12-01 장애(Windows→127.0.0.1:8100만 응답 없음)는 바깥에서 안 보여서 여기서 잰다. 고치지는 않는다(watchdog이 한다).
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul
call "%~dp0config.cmd"
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"

call :probe RUDA "%RUDA_HEALTH%"
call :probe SSEOBOM "%SSEOBOM_HEALTH%"

rem 다 쓴 뒤 한 번에 바꿔 끼운다(windows_exporter가 반쯤 쓴 파일을 읽지 않게). *.prom만 읽으므로 .tmp는 무시된다.
set "TMPF=%METRICS_DIR%\inside.prom.tmp"
> "%TMPF%" echo # HELP laptop_inside_up 1 if Windows got HTTP 200 from the app health URL on 127.0.0.1.
>> "%TMPF%" echo # TYPE laptop_inside_up gauge
>> "%TMPF%" echo laptop_inside_up{app="ruda",port="8100"} !RUDA_UP!
>> "%TMPF%" echo laptop_inside_up{app="sseobom",port="8000"} !SSEOBOM_UP!
>> "%TMPF%" echo # HELP laptop_inside_http_status HTTP status code (0 = no response).
>> "%TMPF%" echo # TYPE laptop_inside_http_status gauge
>> "%TMPF%" echo laptop_inside_http_status{app="ruda",port="8100"} !RUDA_CODE!
>> "%TMPF%" echo laptop_inside_http_status{app="sseobom",port="8000"} !SSEOBOM_CODE!
>> "%TMPF%" echo # HELP laptop_inside_duration_seconds Time the health request took (timeout 10s).
>> "%TMPF%" echo # TYPE laptop_inside_duration_seconds gauge
>> "%TMPF%" echo laptop_inside_duration_seconds{app="ruda",port="8100"} !RUDA_SECS!
>> "%TMPF%" echo laptop_inside_duration_seconds{app="sseobom",port="8000"} !SSEOBOM_SECS!
move /y "%TMPF%" "%METRICS_DIR%\inside.prom" >nul
exit /b 0

rem %1 = 변수 앞이름, %2 = 주소. 결과: <앞이름>_UP(0/1), _CODE(0=응답 없음), _SECS
:probe
set "P_CODE=000"
set "P_SECS=10"
for /f "tokens=1,2" %%a in ('curl.exe -s -o nul -m 10 -w "%%{http_code} %%{time_total}" "%~2" 2^>nul') do (
    set "P_CODE=%%a"
    set "P_SECS=%%b"
)
rem "000" → 0 으로(앞의 0 때문에 8진수로 읽히지 않게 문자열로 비교)
if "!P_CODE!"=="000" set "P_CODE=0"
set "P_UP=0"
if "!P_CODE!"=="200" set "P_UP=1"
set "%~1_UP=!P_UP!"
set "%~1_CODE=!P_CODE!"
set "%~1_SECS=!P_SECS!"
exit /b 0
