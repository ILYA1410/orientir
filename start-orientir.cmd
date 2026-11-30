@echo off
cd /d "%~dp0"
set PYTHONUTF8=1
".venv\Scripts\python.exe" -u -B server.py --host 192.168.1.4 --vlm auto
pause
