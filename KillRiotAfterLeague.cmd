@echo off
setlocal
set "TASK=KillRiotAfterLeague"
set "DIR=%~dp0"
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "SCRIPT=%DIR%KillRiotAfterLeague.ps1"

:menu
cls
echo KillRiotAfterLeague
echo.
echo 1) Install + Start now
echo 2) Stop now
echo 3) Uninstall
echo 4) Open log
echo 5) Exit
echo.
set /p choice=Choose: 

if "%choice%"=="1" goto install
if "%choice%"=="2" goto stop
if "%choice%"=="3" goto uninstall
if "%choice%"=="4" goto log
if "%choice%"=="5" exit /b
goto menu

:install
%PS% -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process -Verb RunAs -FilePath '%PS%' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -Command ""schtasks /delete /tn %TASK% /f 2>nul & schtasks /create /tn %TASK% /sc onlogon /rl highest /f /tr \"\"%PS%\"\" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"\"%SCRIPT%\"\" & schtasks /run /tn %TASK%""' "
pause
goto menu

:stop
%PS% -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process -Verb RunAs -FilePath '%PS%' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -Command ""schtasks /end /tn %TASK% 2>nul""' "
pause
goto menu

:uninstall
%PS% -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process -Verb RunAs -FilePath '%PS%' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -Command ""schtasks /end /tn %TASK% 2>nul & schtasks /delete /tn %TASK% /f 2>nul""' "
pause
goto menu

:log
notepad "%DIR%KillRiotAfterLeague.log"
pause
goto menu