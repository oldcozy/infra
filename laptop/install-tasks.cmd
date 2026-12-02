@echo off
rem 서버 노트북 작업 스케줄러에 감시 작업 세 개를 등록한다. 보통 cmd(관리자 아님)에서, Aside를 쓰는 그 계정으로 실행.
rem   1) infra 안쪽 확인      : 1분마다 inside-check.cmd (127.0.0.1:8100·8000 → inside.prom)
rem   2) infra watchdog       : 1분마다 watchdog\watchdog.cmd (WSL 굳음·health → 다시 띄움/다시 켬)
rem   3) infra 메모리·연결기  : 5분마다 watchdog\agents-memory.ps1 (memory.log, 연결기 켜기)
rem 창이 1분마다 떠서 Aside 화면을 가리지 않게 conhost --headless로 숨겨서 돌린다.
rem 같은 작업이 아직 돌고 있으면 새로 시작하지 않는다(schtasks 기본값).
rem 다시 실행해도 된다(/f로 덮어씀). 해제는 아래 "끄기".
rem   끄기: schtasks /change /tn "infra watchdog" /disable   (다시 켜기: /enable)
rem   지우기: schtasks /delete /tn "infra watchdog" /f  (나머지 둘도 같은 방법)
setlocal EnableExtensions
rem 한글(UTF-8)로 적힌 이 파일을 읽으려고 코드페이지를 65001로 바꾼다. 끝나면(성공·실패 모두) 원래대로 되돌린다.
rem 안 되돌리면 이 cmd 창의 Windows 메시지가 영어로 바뀌고 한글 findstr이 안 걸린다(12-02 노트북에서 봄).
set "OLDCP="
for /f "tokens=2 delims=:" %%a in ('chcp') do set "OLDCP=%%a"
if defined OLDCP set "OLDCP=%OLDCP: =%"
if defined OLDCP set "OLDCP=%OLDCP:.=%"
chcp 65001 >nul
call :main
set "RC=%errorlevel%"
if defined OLDCP chcp %OLDCP% >nul
exit /b %RC%

:main
set "HERE=%~dp0"
set "HERE=%HERE:~0,-1%"
if not "%HERE%"=="%HERE: =%" (
    echo 이 폴더 경로에 빈칸이 있어요: %HERE%
    echo 빈칸 없는 곳^(예: D:\prod\infra^)에 infra를 두고 다시 실행해 주세요.
    exit /b 1
)

schtasks /create /f /tn "infra 안쪽 확인" /sc minute /mo 1 /rl limited /tr "conhost.exe --headless cmd.exe /c %HERE%\inside-check.cmd"
if errorlevel 1 exit /b 1
schtasks /create /f /tn "infra watchdog" /sc minute /mo 1 /rl limited /tr "conhost.exe --headless cmd.exe /c %HERE%\watchdog\watchdog.cmd"
if errorlevel 1 exit /b 1
schtasks /create /f /tn "infra 메모리·연결기" /sc minute /mo 5 /rl limited /tr "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File %HERE%\watchdog\agents-memory.ps1"
if errorlevel 1 exit /b 1

echo.
echo 등록했어요. 바로 한 번씩 돌려 보기:
echo   schtasks /run /tn "infra 안쪽 확인"
echo   schtasks /run /tn "infra watchdog"
echo   schtasks /run /tn "infra 메모리·연결기"
echo 1~2분 뒤 확인:
echo   type C:\ProgramData\infra-metrics\inside.prom
echo   type C:\ProgramData\infra-metrics\watchdog.prom
echo   type "%%LOCALAPPDATA%%\infra-watchdog\watchdog.log"
exit /b 0
