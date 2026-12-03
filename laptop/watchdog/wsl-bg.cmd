@echo off
rem watchdog.cmd가 뒤에서(start /b) 부르는 도우미. wsl.exe가 굳어 끝나지 않아도 watchdog은 기다리다 포기할 수 있게,
rem 끝나면 표시 파일을 만든다.
rem   %1 = ping(WSL이 응답하는지. 꺼져 있으면 켠다) / shutdown / state(켜져 있는지 묻기만. WSL을 켜지 않는다)
rem   %2 = 표시 파일. 성공하면 %2, 오류로 끝나면 %2.fail(끝 코드)을 만든다. wsl.exe가 한 말은 %2.out
rem   state는 %2.all(등록된 배포판 이름)과 %2.run(지금 켜져 있는 배포판 이름)을 남기고 %2를 만든다
rem wsl.exe는 실패할 때 음수(-1)로 끝나기도 해서 "if errorlevel 1"이 아니라 0과 비교한다.
if /i "%~1"=="shutdown" goto shutdown
if /i "%~1"=="state" goto state
call %WSL_EXE% -d %WSL_DISTRO% --exec /bin/true > "%~2.out" 2>&1
goto done
:shutdown
call %WSL_EXE% --shutdown > "%~2.out" 2>&1
goto done
:state
call %WSL_EXE% -l -q > "%~2.all" 2>nul
call %WSL_EXE% -l --running -q > "%~2.run" 2>nul
type nul > "%~2"
exit /b 0
:done
if not "%errorlevel%"=="0" goto failed
type nul > "%~2"
exit /b 0
:failed
> "%~2.fail" echo %errorlevel%
exit /b 1
