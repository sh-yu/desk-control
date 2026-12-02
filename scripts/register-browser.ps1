param(
    [ValidateSet('Chrome','Edge','Both')][string]$Browser = 'Both',
    [string]$HostExe,
    [switch]$Unregister
)
$ErrorActionPreference = 'Stop'
$native = 'local.deskcontrol.music'
$registry = @{
    Chrome = "HKCU:\Software\Google\Chrome\NativeMessagingHosts\$native"
    Edge = "HKCU:\Software\Microsoft\Edge\NativeMessagingHosts\$native"
}
$enabled = if ($Browser -eq 'Both') { @('Chrome','Edge') } else { @($Browser) }
if ($Unregister) {
    foreach ($name in $enabled) {
        if (Test-Path -LiteralPath $registry[$name]) { Remove-Item -LiteralPath $registry[$name] }
    }
    return
}
if (!$HostExe) { throw 'Specify -HostExe with the full path of the running Windows host.' }
$exe = (Resolve-Path -LiteralPath $HostExe).Path
if (![IO.File]::Exists($exe) -or [IO.Path]::GetFileName($exe) -ne 'DeskControl.exe') {
    throw 'Select DeskControl.exe from the Windows package.'
}
$folder = Join-Path $env:LOCALAPPDATA 'DeskControl'
New-Item -ItemType Directory -Path $folder -Force | Out-Null
$manifest = Join-Path $folder 'browser-host.json'
$data = @{
    name = $native
    description = 'DESK CONTROL YouTube Music bridge'
    path = $exe
    type = 'stdio'
    allowed_origins = @('chrome-extension://jdpkcfambegdhjbdmainoaeelceejkhl/')
}
[IO.File]::WriteAllText($manifest, ($data | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
foreach ($name in $enabled) {
    New-Item -Path $registry[$name] -Force | Out-Null
    Set-Item -LiteralPath $registry[$name] -Value $manifest
}
Write-Output ('Registered DESK CONTROL for ' + ($enabled -join ', '))
