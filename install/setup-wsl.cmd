@echo off
rem setup-wsl.cmd - double-click to make a WSL distro on this PC a Muster node. Keep it next to setup-wsl.sh.
rem It runs setup-wsl.sh inside WSL as root (wsl -u root), so no sudo password is needed.
setlocal EnableExtensions EnableDelayedExpansion
set "WSL_UTF8=1"
set "HERE=%~dp0."

wsl.exe -l -q >nul 2>&1
if errorlevel 1 (
  echo WSL is not installed, or has no Linux distribution yet.
  echo In an administrator PowerShell run:  wsl --install
  echo Then restart, create your Linux user, and run this again.
  goto :end
)

set N=0
for /f "usebackq delims=" %%D in (`wsl.exe -l -q`) do (
  echo %%D| findstr /b /i "docker-desktop" >nul || (
    set /a N+=1
    set "DIST!N!=%%D"
  )
)
if %N%==0 (
  echo No usable Linux distribution found. In PowerShell run:  wsl --install -d Ubuntu
  goto :end
)
set PICK=1
if %N% GTR 1 (
  echo Which WSL distribution should join Muster?
  for /l %%i in (1,1,%N%) do echo   %%i. !DIST%%i!
  set /p "PICK=Number [1]: "
)
set "DISTRO="
call set "DISTRO=%%DIST%PICK%%%"
if not defined DISTRO (
  echo That is not one of the numbers.
  goto :end
)

set "WSLUSER="
for /f "usebackq delims=" %%U in (`wsl.exe -d %DISTRO% -- whoami`) do set "WSLUSER=%%U"
if not defined WSLUSER (
  echo Could not start %DISTRO%. Open it once from the Start menu, then run this again.
  goto :end
)
if "%WSLUSER%"=="root" (
  echo %DISTRO% logs in as root. Create a normal user in it first, make it the default, then run this again.
  goto :end
)

echo.
echo Distribution: %DISTRO%    Linux user: %WSLUSER%
echo.
echo To let another machine log in, paste its public key (the line in ~/.ssh/id_ed25519.pub there).
set "KEY="
set /p "KEY=Public key, or just Enter to do it later: "
set "KEYARG="
if defined KEY set KEYARG=--authorize-key "!KEY!"

echo.
echo ===== Preview: nothing is changed yet =====
wsl.exe -d %DISTRO% -u root --cd "%HERE%" -- bash ./setup-wsl.sh --user %WSLUSER% !KEYARG!
if errorlevel 1 goto :end
echo.
set "GO="
set /p "GO=Make these changes now? (y/n): "
if /i not "%GO%"=="y" goto :end

set RESTARTED=0
:run
wsl.exe -d %DISTRO% -u root --cd "%HERE%" -- bash ./setup-wsl.sh --apply --user %WSLUSER% !KEYARG!
set RC=%ERRORLEVEL%
if "%RC%"=="3" if "%RESTARTED%"=="0" (
  echo.
  echo WSL has to restart to finish. This closes every running WSL window and program.
  pause
  wsl.exe --shutdown
  set RESTARTED=1
  goto :run
)
if not "%RC%"=="0" goto :end

echo.
set "GO="
set /p "GO=Restart WSL now so the new settings apply? Closes all WSL windows. (y/n): "
if /i "%GO%"=="y" (
  wsl.exe --shutdown
  schtasks /run /tn "Muster keep WSL running (%DISTRO%)"
)

:end
echo.
pause
