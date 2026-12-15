$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$Py = Join-Path $PSScriptRoot ".venv\Scripts\python.exe"
if (-not (Test-Path $Py)) {
    Write-Host "Creating Python virtual environment..." -ForegroundColor Cyan
    python -m venv .venv
    & $Py -m pip install -r requirements.txt -q
}

Write-Host "Starting pure-Python AWS Gateway Tunnel..." -ForegroundColor Green
& $Py -m app.tunnel_client
