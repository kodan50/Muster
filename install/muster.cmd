@echo off
rem muster.cmd - use Muster from Windows. Muster itself is a bash script that needs ssh and flock on the machine it
rem runs on, so on a Windows PC it runs on a Linux node of the cluster (the "gateway") over ssh. This PC is only a caller:
rem it is never claimed or used as a worker.
rem
rem Setup, once: run setup-windows.cmd (same folder). It installs this file and muster_client.py for your Windows user only
rem (%LOCALAPPDATA%\Programs\Muster), puts them on your PATH and lists them in Settings > Apps. By hand instead:
rem   1. Windows' "OpenSSH Client" (Settings > Apps > Optional features) and a key: ssh-keygen -t ed25519
rem   2. Put the gateway in %USERPROFILE%\.muster\gateway as one line, user@host (any Linux node that is usually on), or set
rem      MUSTER_GATEWAY. Let your key in once:  ssh-copy-id user@host  (Git Bash).
rem   3. muster doctor   (run on the gateway: it lists every machine, whether it can be reached, and what to fix)
rem Muster must be installed on the gateway (~/muster/muster; MUSTER_GATEWAY_BIN if it is elsewhere).
rem
rem Arguments with spaces or quotes must be written for the Linux shell, e.g.  muster flag node1 --reason "'hung under load'"
rem From Python use muster_client.py with MUSTER_GATEWAY set; it quotes everything itself.
setlocal
if "%MUSTER_GATEWAY%"=="" if exist "%USERPROFILE%\.muster\gateway" set /p MUSTER_GATEWAY=<"%USERPROFILE%\.muster\gateway"
rem Native mode: this PC runs Muster itself under MSYS2 (setup-windows.ps1 -Native). The commands that copy the cluster's
rem code or keys around, or act on the machine they run on, still go to the gateway.
if not exist "%USERPROFILE%\.muster\native" goto :viagateway
for %%C in (sync update keys reap uninstall) do if /I "%1"=="%%C" goto :viagateway
set /p MUSTER_MSYS=<"%USERPROFILE%\.muster\native"
if not exist "%MUSTER_MSYS%\usr\bin\flock.exe" goto :nomsys
set MSYS=noglob
"%MUSTER_MSYS%\usr\bin\bash.exe" --noprofile --norc "%~dp0native\muster-native.sh" %*
exit /b %ERRORLEVEL%
:nomsys
echo muster: native mode needs MSYS2 with flock, not found in "%MUSTER_MSYS%". Run setup-windows again, with -NoNative to use the gateway. 1>&2
exit /b 2
:viagateway
if "%MUSTER_GATEWAY%"=="" (
  echo muster: no gateway. Put user@host of a Linux node in %USERPROFILE%\.muster\gateway, or set MUSTER_GATEWAY. 1>&2
  exit /b 2
)
if "%MUSTER_GATEWAY_BIN%"=="" set MUSTER_GATEWAY_BIN=~/muster/muster
rem "update": the gateway fetches the newest Muster from GitHub and updates the cluster, then this PC's files follow. The
rem one-line call ends this file in the same step, because the update replaces it while it is running.
if /I "%1"=="update" if exist "%~dp0muster-update.ps1" goto :update
if /I "%1"=="update" goto :nocode
rem "sync --code" installs the code of the machine that runs it. Run here it would run on the gateway and copy ITS version
rem to the others, not the one in this folder.
if /I "%1"=="sync" for %%A in (%*) do if /I "%%A"=="--code" goto :nocode
rem doctor also tests THIS PC's own key against each machine, which the gateway cannot do for it.
if /I "%1"=="doctor" if exist "%~dp0muster-doctor.ps1" goto :doctor
rem MUSTER_CALLER tells Muster which PC is really asking: claims and status then name this PC, not the gateway.
rem uninstall asks for a sudo password on the machine, which needs a terminal.
set "TTY="
if /I "%1"=="uninstall" set "TTY=-t"
ssh %TTY% -o BatchMode=yes -o ConnectTimeout=10 %MUSTER_GATEWAY% MUSTER_CALLER=%COMPUTERNAME% %MUSTER_GATEWAY_BIN% %*
exit /b %ERRORLEVEL%
:doctor
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0muster-doctor.ps1" %*
exit /b %ERRORLEVEL%
:update
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0muster-update.ps1" %* & call exit /b %%ERRORLEVEL%%
:nocode
echo muster: "sync --code" installs the code of the machine it runs on, and here that is the gateway, not this PC. 1>&2
echo To update the cluster and this PC:  muster update 1>&2
exit /b 2
