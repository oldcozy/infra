@echo off
rem watchdog.cmd가 뒤에서(start /b) 부르는 도우미. wsl.exe가 굳어 끝나지 않아도 watchdog은 기다리다 포기할 수 있게,
rem 끝나면 %2(표시 파일)를 만든다(성공했을 때만).
rem   %1 = ping(WSL 켜져 있는지 / 꺼져 있으면 켬) 또는 shutdown
if /i "%~1"=="shutdown" goto shutdown
call %WSL_EXE% -d %WSL_DISTRO% --exec /bin/true
goto done
:shutdown
call %WSL_EXE% --shutdown
:done
if errorlevel 1 exit /b 1
type nul > "%~2"
exit /b 0
