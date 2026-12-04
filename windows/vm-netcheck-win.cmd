@echo off
rem VM Network Check per Windows - avvio con doppio clic (chiede i diritti di amministratore).
rem Con parametri si comporta come lo script PowerShell, es.:  vm-netcheck-win.cmd -Monitora 15
net session >nul 2>&1
if %errorlevel% neq 0 (
    if "%~1"=="" (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%*' -Verb RunAs"
    )
    exit /b
)
cd /d "%~dp0"
if "%~1"=="" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm-netcheck-win.ps1" -Apri
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0vm-netcheck-win.ps1" %*
)
echo.
pause
