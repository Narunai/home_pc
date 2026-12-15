@echo off
cd /d "%~dp0"
if not exist ".env" (
    copy ".env.example" ".env" >nul
    echo Created server\.env from .env.example
)
if not exist ".venv\Scripts\python.exe" (
    echo Creating virtual environment...
    python -m venv .venv
    .venv\Scripts\python.exe -m pip install -r requirements.txt
)
echo Starting Home PC Bridge on http://0.0.0.0:8787 ...
.venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8787
pause
