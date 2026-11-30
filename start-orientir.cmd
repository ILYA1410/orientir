@echo off
setlocal
cd /d "%~dp0"
set "PYTHONUTF8=1"
chcp 65001 >nul
if not exist ".venv\Scripts\python.exe" (
    echo Install Orientir Python dependencies in .venv first.
    pause
    exit /b 1
)
".venv\Scripts\python.exe" -u -B infra\start_station.py %*
if errorlevel 1 (
    pause
    exit /b 1
)
