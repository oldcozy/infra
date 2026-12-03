@echo off
setlocal EnableExtensions
if "%~1"=="--utf8" goto main
set "OLDCP="
for /f "tokens=2 delims=:" %%a in ('chcp') do set "OLDCP=%%a"
if defined OLDCP set "OLDCP=%OLDCP: =%"
if defined OLDCP set "OLDCP=%OLDCP:.=%"
chcp 65001 >nul
cmd.exe /d /c ""%~f0" --utf8"
set "RC=%errorlevel%"
if defined OLDCP chcp %OLDCP% >nul
exit /b %RC%

rem 위의 줄들: 코드페이지를 65001(UTF-8)로 바꾼 뒤 이 파일을 새 cmd로 다시 부르고(:main부터), 끝나면 코드페이지를 되돌린다.
rem   그 위에는 한글을 두지 않는다. 한국어 Windows(949)에서 시작한 cmd는 중간에 chcp 65001을 해도 한글이 든 줄을 잘못 끊어 읽는다(12-03 확인).
rem 서버 노트북에 windows_exporter를 설치하고 방화벽을 연다. "관리자 권한으로 실행"한 cmd에서 한 번 실행한다.
rem   1) textfile 폴더 C:\ProgramData\infra-metrics 만들고 일반 사용자(Users)에게 쓰기 권한
rem   2) windows_exporter 0.32.1 MSI 받기 → SHA256 확인 → 설치(서비스, 포트 9182, textfile 켬)
rem   3) 방화벽: 9182는 Tailscale 대역 100.64.0.0/10에서만 들어오게(MSI의 방화벽 규칙은 쓰지 않음)
rem 다시 실행해도 된다(같은 버전 재설치, 방화벽 규칙은 지우고 다시 만듦).
rem 지우기: 설정 → 앱에서 windows_exporter 제거, netsh advfirewall firewall delete rule name="windows_exporter (Tailscale)"
rem 한글(UTF-8)로 적힌 이 파일을 읽으려고 코드페이지를 65001로 바꾼다. 끝나면(성공·실패 모두) 원래대로 되돌린다.
rem 안 되돌리면 이 cmd 창의 Windows 메시지가 영어로 바뀌고 한글 findstr이 안 걸린다(12-02 노트북에서 봄).

:main
net session >nul 2>&1
if errorlevel 1 (
    echo 관리자 권한 cmd에서 실행해 주세요. 시작 → cmd 오른쪽 클릭 → 관리자 권한으로 실행
    exit /b 1
)
call "%~dp0config.cmd"

set "VER=0.32.1"
set "SHA=8e1ade6a2fbcdeb4774c300b598667cd7888246be8fcc4b586d11b3680433981"
set "MSI=%TEMP%\windows_exporter-%VER%-amd64.msi"
set "URL=https://github.com/prometheus-community/windows_exporter/releases/download/v%VER%/windows_exporter-%VER%-amd64.msi"

echo [1/3] textfile 폴더: %METRICS_DIR%
if not exist "%METRICS_DIR%" mkdir "%METRICS_DIR%"
rem *S-1-5-32-545 = Users(언어 설정과 상관없이). 하위 파일까지 수정 권한
icacls "%METRICS_DIR%" /grant *S-1-5-32-545:(OI)(CI)M >nul
if errorlevel 1 ( echo 권한 주기 실패 & exit /b 1 )

echo [2/3] windows_exporter %VER% 받기
curl.exe -fsSL -o "%MSI%" "%URL%"
if errorlevel 1 ( echo 받기 실패: %URL% & exit /b 1 )
certutil -hashfile "%MSI%" SHA256 | findstr /i /x "%SHA%" >nul
if errorlevel 1 (
    echo SHA256이 맞지 않아요. 설치하지 않습니다. 파일: %MSI%
    certutil -hashfile "%MSI%" SHA256
    exit /b 1
)
echo      SHA256 확인됨. 설치 중...
rem 수집기: 기본(cpu·logical_disk·memory·net·os·physical_disk·service·system) + textfile(0.32부터 기본이 아님)
msiexec /i "%MSI%" /qn /norestart /l*v "%TEMP%\windows_exporter-install.log" ENABLED_COLLECTORS="cpu,logical_disk,memory,net,os,physical_disk,service,system,textfile" TEXTFILE_DIRS="%METRICS_DIR%" LISTEN_PORT=9182
set "RC=%errorlevel%"
rem 3010 = 설치는 됐고 재부팅 권장(재부팅 안 해도 서비스는 돈다)
if not "%RC%"=="0" if not "%RC%"=="3010" ( echo 설치 실패^(코드 %RC%^). 기록: %TEMP%\windows_exporter-install.log & exit /b 1 )

echo [3/3] 방화벽: 9182를 Tailscale(100.64.0.0/10)에서만 허용
netsh advfirewall firewall delete rule name="windows_exporter (Tailscale)" >nul 2>&1
netsh advfirewall firewall add rule name="windows_exporter (Tailscale)" dir=in action=allow protocol=TCP localport=9182 remoteip=100.64.0.0/10 profile=any
if errorlevel 1 ( echo 방화벽 규칙 실패 & exit /b 1 )

echo.
echo 확인(몇 초 뒤):
echo   sc query windows_exporter            → STATE: RUNNING
echo   curl.exe -s http://127.0.0.1:9182/metrics ^| findstr /b windows_exporter_build_info
echo 다음: install-tasks.cmd (관리자 아님, 보통 cmd)
exit /b 0
