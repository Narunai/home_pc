@echo off
title Home PC Studio Launcher
cd /d "%~dp0server"

if not exist ".env" (
    copy ".env.example" ".env" >nul
)

if not exist ".venv\Scripts\python.exe" (
    echo Setting up Python environment...
    python -m venv .venv
    .venv\Scripts\python.exe -m pip install -r requirements.txt
)

powershell -NoProfile -Command "try { Invoke-RestMethod http://127.0.0.1:8787/health -TimeoutSec 1 | Out-Null; exit 0 } catch { exit 1 }"
if %errorlevel% neq 0 (
    echo Starting Home PC Bridge Server in background...
    start "Home PC Bridge Server" /min cmd /c ".venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8787"
    timeout /t 3 /nobreak >nul
)

findstr /R "^AWS_HOST=..*" ".env" >nul 2>&1
if %errorlevel% equ 0 (
    powershell -NoProfile -Command "if (Get-CimInstance Win32_Process -Filter \"Name='python.exe'\" | Where-Object { $_.CommandLine -match 'app\.tunnel_client' }) { exit 0 } else { exit 1 }"
    if %errorlevel% neq 0 (
        echo Starting AWS Gateway Tunnel in background...
        start "Home PC AWS Tunnel" /min cmd /c ".venv\Scripts\python.exe -m app.tunnel_client"
    )
)

set "EDGE=%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe"
if not exist "%EDGE%" set "EDGE=%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"

if exist "%EDGE%" (
    start "" "%EDGE%" --app=http://127.0.0.1:8787/ --window-size=1180,760
) else (
    start "" http://127.0.0.1:8787/
)
