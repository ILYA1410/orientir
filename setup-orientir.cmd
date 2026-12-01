@echo off
setlocal
cd /d "%~dp0"
chcp 65001 >nul
set "PYTHONUTF8=1"

for %%V in (3.12 3.11 3.10) do (
    py -%%V -c "import sys; assert sys.maxsize > 2**32" >nul 2>&1
    if not errorlevel 1 (
        py -%%V -B infra\setup_station.py %*
        goto :done
    )
)
for %%V in (312 311 310) do (
    for %%D in ("%LOCALAPPDATA%\Programs\Python\Python%%V" "%ProgramFiles%\Python%%V") do (
        if exist "%%~D\python.exe" (
            "%%~D\python.exe" -c "import sys; assert sys.maxsize > 2**32" >nul 2>&1
            if not errorlevel 1 (
                "%%~D\python.exe" -B infra\setup_station.py %*
                goto :done
            )
        )
    )
)
python -c "import sys; assert (3,10) <= sys.version_info[:2] <= (3,12) and sys.maxsize > 2**32" >nul 2>&1
if not errorlevel 1 (
    python -B infra\setup_station.py %*
    goto :done
)

where winget.exe >nul 2>&1
if not errorlevel 1 (
    winget.exe install --id Python.Python.3.12 --exact --source winget --scope user --architecture x64
    if exist "%LOCALAPPDATA%\Programs\Python\Python312\python.exe" (
        "%LOCALAPPDATA%\Programs\Python\Python312\python.exe" -B infra\setup_station.py %*
        goto :done
    )
)
echo Install 64-bit Python 3.10-3.12 from https://www.python.org/downloads/windows/ and run this file again.
pause
exit /b 1

:done
set "result=%errorlevel%"
if not "%result%"=="0" pause
exit /b %result%
