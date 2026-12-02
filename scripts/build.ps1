param([string]$Dotnet = 'dotnet', [switch]$SkipReleaseApk)
$ErrorActionPreference = 'Stop'
function Step([scriptblock]$Run) {
    & $Run
    if ($LASTEXITCODE -ne 0) { throw "Build step exited with code $LASTEXITCODE" }
}
$root = Split-Path $PSScriptRoot
$dist = Join-Path $root 'dist'
$hostOutput = Join-Path $dist 'windows-x64'
New-Item -ItemType Directory -Path $hostOutput -Force | Out-Null
Push-Location $root
try {
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    Step { & $Dotnet run -c Release --project tests/windows_smoke/DeskControl.Smoke.csproj }
    Step { & $Dotnet publish windows_host/DeskControl.csproj -c Release -r win-x64 --self-contained -o $hostOutput }
    Copy-Item -LiteralPath 'LICENSE','THIRD_PARTY_NOTICES.md' -Destination $hostOutput
    Compress-Archive -Path (Join-Path $hostOutput '*') -DestinationPath (Join-Path $dist 'DeskControl-Windows-x64.zip') -Force
    Push-Location android_client
    try {
        Step { flutter pub get --enforce-lockfile }
        Step { flutter analyze }
        Step { flutter test }
    }
    finally { Pop-Location }
    & (Join-Path $PSScriptRoot 'build-android.ps1') -DebugOnly:$SkipReleaseApk
    Push-Location browser_extension
    try {
        Step { npm ci --ignore-scripts }
        Step { npm run build }
        Compress-Archive -Path 'dist/*' -DestinationPath (Join-Path $dist 'DeskControl-Chromium.zip') -Force
    }
    finally { Pop-Location }
    Copy-Item -LiteralPath 'scripts/register-browser.ps1','scripts/install-windows.ps1' -Destination $dist
}
finally { Pop-Location }
