param([switch]$DebugOnly, [switch]$ReleaseOnly)
$ErrorActionPreference = 'Stop'
if ($DebugOnly -and $ReleaseOnly) { throw 'Choose either -DebugOnly or -ReleaseOnly.' }
$root = Split-Path $PSScriptRoot
$android = [IO.Path]::GetFullPath((Join-Path $root 'android_client'))
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Path $dist -Force | Out-Null
$stage = $null
$previousSigning = $env:DESKCONTROL_SIGNING_PROPERTIES
$previousGradleOptions = $env:GRADLE_OPTS
$signing = Join-Path $android 'android/key.properties'
if (!$previousSigning -and (Test-Path -LiteralPath $signing)) { $env:DESKCONTROL_SIGNING_PROPERTIES = $signing }
try {
    if ($android -match '[^\x00-\x7F]') {
        $base = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'DeskControlBuild'))
        if ($base -match '[^\x00-\x7F]') { throw 'An ASCII staging location is required for Android NDK on Windows.' }
        $stage = Join-Path $base ('build-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $stage -Force | Out-Null
        & robocopy $android $stage /E /XD .dart_tool .gradle .cxx build /XF local.properties key.properties /NJH /NJS /NDL /NFL /NP
        if ($LASTEXITCODE -ge 8) { throw "Staging failed with code $LASTEXITCODE" }
        $android = $stage
        $env:GRADLE_OPTS = ($previousGradleOptions + ' -Dorg.gradle.daemon=false').Trim()
    }
    Push-Location $android
    try {
        & flutter pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0) { throw 'Flutter dependencies could not be restored.' }
        if (!$ReleaseOnly) {
            & flutter build apk --debug
            if ($LASTEXITCODE -ne 0) { throw 'Debug APK build failed.' }
            Copy-Item -LiteralPath 'build/app/outputs/flutter-apk/app-debug.apk' -Destination (Join-Path $dist 'DeskControl-Android-debug.apk')
        }
        if (!$DebugOnly) {
            & flutter build apk --release
            if ($LASTEXITCODE -ne 0) { throw 'Release APK build failed.' }
            $signed = $env:DESKCONTROL_SIGNING_PROPERTIES -and (Test-Path -LiteralPath $env:DESKCONTROL_SIGNING_PROPERTIES)
            $variant = if ($signed) { 'signed' } else { 'unsigned' }
            $apk = Get-ChildItem 'build/app/outputs/flutter-apk' -Filter 'app-release*.apk' -File | Select-Object -First 1
            if (!$apk) { throw 'Release APK missing.' }
            Copy-Item -LiteralPath $apk.FullName -Destination (Join-Path $dist "DeskControl-Android-release-$variant.apk")
        }
    }
    finally { Pop-Location }
}
finally {
    $env:DESKCONTROL_SIGNING_PROPERTIES = $previousSigning
    $env:GRADLE_OPTS = $previousGradleOptions
    if ($stage -and (Test-Path -LiteralPath $stage)) {
        $resolved = (Resolve-Path -LiteralPath $stage).ProviderPath
        if ([IO.Path]::GetDirectoryName($resolved) -eq $base -and (Split-Path $resolved -Leaf) -match '^build-[a-f0-9]{32}$') {
            for ($attempt = 0; $attempt -lt 5; $attempt++) {
                try {
                    Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
                    break
                } catch {
                    if (!(Test-Path -LiteralPath $resolved)) { break }
                    if ($attempt -eq 4) { Write-Output "Temporary Android build files are still in use at $resolved" }
                    else { Start-Sleep -Milliseconds 500 }
                }
            }
        }
    }
}
