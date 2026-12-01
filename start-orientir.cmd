@echo off
setlocal
cd /d "%~dp0"
set "PYTHONUTF8=1"
chcp 65001 >nul
if not exist ".venv\Scripts\pythonw.exe" goto setup
if not exist "infra\worker.local.json" goto setup
if "%~1"=="" (
    start "" ".venv\Scripts\pythonw.exe" -B infra\station_app.pyw
    exit /b 0
)
".venv\Scripts\python.exe" -u -B infra\start_station.py %*
if errorlevel 1 (
    pause
    exit /b 1
)
exit /b 0

:setup
call "%~dp0setup-orientir.cmd"
exit /b %errorlevel%
