$ErrorActionPreference = "Stop"
$ServerRoot = $PSScriptRoot
$EnvFile = Join-Path $ServerRoot ".env"

if (Test-Path $EnvFile) {
    Get-Content $EnvFile | ForEach-Object {
        $line = $_.Trim()
        if ($line -and -not $line.StartsWith("#") -and $line.Contains("=")) {
            $parts = $line.Split("=", 2)
            $k = $parts[0].Trim()
            $v = $parts[1].Trim()
            [Environment]::SetEnvironmentVariable($k, $v, "Process")
        }
    }
}

$AwsHost = $env:AWS_HOST
$FrpPort = if ($env:FRP_PORT) { $env:FRP_PORT } else { "7000" }
$FrpToken = if ($env:FRP_TOKEN) { $env:FRP_TOKEN } else { "homepc-frp-2026" }
$LocalPort = if ($env:PORT) { $env:PORT } else { "8787" }

if ([string]::IsNullOrWhiteSpace($AwsHost)) {
    Write-Host "AWS_HOST is not set in server/.env. Skipping tunnel." -ForegroundColor Yellow
    exit 0
}

$BinDir = Join-Path $ServerRoot "bin"
$FrpcExe = Join-Path $BinDir "frpc.exe"
$FrpcToml = Join-Path $BinDir "frpc.toml"
$FrpVersion = "0.72.1"

if (-not (Test-Path $BinDir)) {
    New-Item -ItemType Directory -Path $BinDir | Out-Null
}

if (-not (Test-Path $FrpcExe)) {
    $ZipName = "frp_${FrpVersion}_windows_amd64.zip"
    $Url = "https://github.com/fatedier/frp/releases/download/v${FrpVersion}/${ZipName}"
    $ZipPath = Join-Path $BinDir $ZipName
    $ExtractDir = Join-Path $BinDir "extract"

    Write-Host "Downloading frpc v${FrpVersion}..." -ForegroundColor Cyan
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $Url -OutFile $ZipPath
    if (Test-Path $ExtractDir) { Remove-Item $ExtractDir -Recurse -Force }
    Expand-Archive -Path $ZipPath -DestinationPath $ExtractDir -Force
    $FoundExe = Get-ChildItem -Path $ExtractDir -Filter "frpc.exe" -Recurse | Select-Object -First 1
    Copy-Item $FoundExe.FullName -Destination $FrpcExe -Force
    Remove-Item $ZipPath -Force
    Remove-Item $ExtractDir -Recurse -Force
}

$TomlContent = @"
serverAddr = "$AwsHost"
serverPort = $FrpPort
auth.method = "token"
auth.token = "$FrpToken"

[[proxies]]
name = "homepc_bridge"
type = "tcp"
localIP = "127.0.0.1"
localPort = $LocalPort
remotePort = $LocalPort
"@

Set-Content -Path $FrpcToml -Value $TomlContent -Encoding Ascii
Write-Host "Starting frpc tunnel -> ${AwsHost}:${LocalPort} (via port ${FrpPort})..." -ForegroundColor Green
& $FrpcExe -c $FrpcToml
