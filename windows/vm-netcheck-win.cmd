@echo off
setlocal EnableExtensions
rem VM Network Check per Windows - avvio con doppio clic (chiede i diritti di amministratore).
rem Con parametri si comporta come lo script PowerShell, es.:  vm-netcheck-win.cmd -Monitora 15
set "SCRIPT=%~dp0vm-netcheck-win.ps1"
if not exist "%SCRIPT%" (
    echo Script non trovato: "%SCRIPT%" 1>&2
    echo Scaricare vm-netcheck-win.ps1 e vm-netcheck-win.cmd nella stessa cartella. 1>&2
    if "%~1"=="" pause
    exit /b 3
)
net session >nul 2>&1
if %errorlevel% neq 0 (
    set "SELF=%~f0"
    set "SELF=%SELF:'=''%"
    set "ARGS=%*"
    set "ARGS=%ARGS:'=''%"
    if "%~1"=="" (
        powershell -NoProfile -Command "Start-Process -FilePath '%SELF%' -Verb RunAs"
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath '%SELF%' -ArgumentList '%ARGS%' -Verb RunAs"
    )
    exit /b %errorlevel%
)
cd /d "%~dp0"
if "%~1"=="" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -Apri
    set "CODE=%errorlevel%"
    echo.
    pause
    exit /b %CODE%
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
    exit /b %errorlevel%
)
