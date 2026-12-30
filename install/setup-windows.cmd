@echo off
rem setup-windows.cmd - double-click to install Muster for THIS Windows user only (no administrator rights).
rem It asks which Linux machine is the gateway, shows what it will do, and asks before doing it.
rem Keep it next to setup-windows.ps1, muster.cmd and ..\muster_client.py. Options are passed on, e.g.  -Preview
rem Remove it again: Settings > Apps > Muster, or  setup-windows.cmd -Uninstall
setlocal
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%HERE%setup-windows.ps1" %*
echo.
pause
