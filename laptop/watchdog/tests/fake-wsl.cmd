@echo off
rem 시험용 가짜 wsl. 실제 WSL은 건드리지 않는다. %FAKE_DIR% 안의 파일로 행동을 정하고, 받은 명령은 calls.log에 적는다.
rem   running      있으면 배포판이 켜져 있는 것(-l --running -q에 이름이 나옴). --shutdown이 지우고, 켜기에 성공하면 생긴다
rem   list_broken  있으면 배포판 목록을 못 읽는 것처럼(이름 대신 딴 글)
rem   start_mode   /bin/true(응답 확인·켜기)의 결과: ok(기본) / fail(오류로 바로 끝남, E_FAIL) / hang(30초 굳음)
rem   hang_once    있으면 /bin/true가 한 번만 굳는다(파일을 지우고 30초 기다림)
rem   busy         busy-count.sh 출력(기본 "0 0")
rem   in_ruda, in_sseobom, in_mygpt   WSL 안 health 코드(주소에 in/ruda·in/sseobom·in/mygpt가 들어 있을 때. 기본 200)
rem   df_free      df가 내는 남은 바이트(없으면 df 실패)
rem   up_rc        app-up.sh(컨테이너 다시 띄우기)의 끝 코드(기본 0. 3이면 이미지 없음: 이미지 이름을 한 줄 낸다)
rem   wsl_out      outbound-check.sh(WSL 안 바깥 연결)의 출력(기본 "200 200 200". 000이면 못 닿음)
rem   heal_out     heal.sh(cloudflared·러너만 다시 켜기)의 출력(기본 "END" 한 줄. LOG 줄·지표 줄을 넣어 본다)
setlocal EnableExtensions
>> "%FAKE_DIR%\calls.log" echo %*
if "%~1"=="-l" goto list
if "%~1"=="--shutdown" goto shutdown
echo %* | findstr /c:"outbound-check.sh" >nul && goto outbound
echo %* | findstr /c:"heal.sh" >nul && goto heal
echo %* | findstr /c:"/bin/true" >nul && goto ping
echo %* | findstr /c:"busy-count.sh" >nul && goto busy
echo %* | findstr /c:"app-up.sh" >nul && goto appup
echo %* | findstr /c:"--exec curl" >nul && goto incurl
echo %* | findstr /c:"--exec df" >nul && goto df
exit /b 0

:list
if exist "%FAKE_DIR%\list_broken" (
    echo ????
    exit /b 0
)
if not "%~2"=="--running" (
    echo Ubuntu
    exit /b 0
)
if exist "%FAKE_DIR%\running" echo Ubuntu
if not exist "%FAKE_DIR%\running" echo 실행 중인 배포가 없습니다.
exit /b 0

:shutdown
del "%FAKE_DIR%\running" >nul 2>&1
exit /b 0

:ping
if exist "%FAKE_DIR%\hang_once" (
    del "%FAKE_DIR%\hang_once"
    ping -n 30 127.0.0.1 >nul
    exit /b 1
)
set "MODE=ok"
if exist "%FAKE_DIR%\start_mode" set /p MODE=<"%FAKE_DIR%\start_mode"
if "%MODE%"=="fail" (
    echo 치명적인 오류입니다.
    echo Error code: Wsl/Service/CreateInstance/E_FAIL
    exit /b -1
)
if "%MODE%"=="hang" (
    ping -n 30 127.0.0.1 >nul
    exit /b 1
)
type nul > "%FAKE_DIR%\running"
exit /b 0

:outbound
if exist "%FAKE_DIR%\wsl_out" (type "%FAKE_DIR%\wsl_out") else (echo 200 200 200)
exit /b 0

:heal
if exist "%FAKE_DIR%\heal_out" (type "%FAKE_DIR%\heal_out") else (echo END)
exit /b 0

:busy
if exist "%FAKE_DIR%\busy" (type "%FAKE_DIR%\busy") else (echo 0 0)
exit /b 0

:appup
if not exist "%FAKE_DIR%\up_rc" exit /b 0
set /p RC=<"%FAKE_DIR%\up_rc"
if "%RC%"=="3" echo fake-app:latest
exit /b %RC%

:incurl
set "F=in_other"
echo %* | findstr /c:"in/ruda" >nul && set "F=in_ruda"
echo %* | findstr /c:"in/sseobom" >nul && set "F=in_sseobom"
echo %* | findstr /c:"in/mygpt" >nul && set "F=in_mygpt"
if exist "%FAKE_DIR%\%F%" (type "%FAKE_DIR%\%F%") else (echo 200)
exit /b 0

:df
if not exist "%FAKE_DIR%\df_free" exit /b 1
set /p FREE=<"%FAKE_DIR%\df_free"
echo Filesystem 1-blocks Used Available Capacity Mounted on
echo drvfs 999999999999 1 %FREE% 50%% /mnt/x
exit /b 0
