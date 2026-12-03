@echo off
rem 시험용 가짜 tasklist. %FAKE_DIR%\tasklist.txt 의 줄("이름","PID",...)을 프로세스 목록으로 본다.
rem   부르는 꼴: /FI "PID eq 123" /NH /FO CSV   또는   /FI "IMAGENAME eq Aside.exe" /NH /FO CSV
rem   tasklist_broken 파일이 있으면 아무 말도 하지 않는다(tasklist가 안 되는 경우)
setlocal EnableExtensions EnableDelayedExpansion
if exist "%FAKE_DIR%\tasklist_broken" exit /b 1
for /f "tokens=1,3" %%a in ("%~2") do (
    set "KEY=%%a"
    set "VAL=%%b"
)
set "HIT=0"
if exist "%FAKE_DIR%\tasklist.txt" for /f "usebackq tokens=1,2* delims=," %%n in ("%FAKE_DIR%\tasklist.txt") do (
    set "OK=0"
    if /i "!KEY!"=="PID" if "%%~o"=="!VAL!" set "OK=1"
    if /i "!KEY!"=="IMAGENAME" if /i "%%~n"=="!VAL!" set "OK=1"
    if "!OK!"=="1" (
        echo %%n,%%o,%%p
        set "HIT=1"
    )
)
if "!HIT!"=="0" echo INFO: No tasks are running which match the specified criteria.
exit /b 0
