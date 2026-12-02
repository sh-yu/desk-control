param(
    [string]$Package = (Join-Path $PSScriptRoot 'DeskControl-Windows-x64.zip'),
    [switch]$StartAtLogin,
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$parent = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Programs'))
$folder = Join-Path $parent 'DeskControl'
$executable = Join-Path $folder 'DeskControl.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if (Get-Process -Name DeskControl -ErrorAction SilentlyContinue | Where-Object Path -eq $executable) {
    throw 'Exit DESK CONTROL from the system tray first.'
}
if (Test-Path -LiteralPath $folder) {
    $installed = Get-Item -LiteralPath $folder
    if (!$installed.PSIsContainer -or ($installed.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        [IO.Path]::GetDirectoryName($installed.FullName) -ne $parent -or $installed.Name -ne 'DeskControl') {
        throw 'Installation folder is invalid.'
    }
}
if ($Uninstall) {
    if (Test-Path -LiteralPath $folder) {
        if (!(Test-Path -LiteralPath (Join-Path $folder '.desk-control-install'))) {
            throw 'This directory was not created by the DESK CONTROL installer.'
        }
        Remove-Item -LiteralPath $installed.FullName -Recurse -Force
    }
    $value = if (Test-Path -LiteralPath $runKey) { (Get-ItemProperty -LiteralPath $runKey).DeskControl }
    if ($value -eq ('"' + $executable + '"')) {
        Remove-ItemProperty -LiteralPath $runKey -Name 'DeskControl'
    }
    Write-Output 'DESK CONTROL program files were removed. User settings were kept.'
    return
}
$source = (Resolve-Path -LiteralPath $Package).ProviderPath
if ((Test-Path -LiteralPath $folder) -and !(Test-Path -LiteralPath (Join-Path $folder '.desk-control-install'))) {
    throw 'The installation folder already contains files from another installation method.'
}
New-Item -ItemType Directory -Path $folder -Force | Out-Null
New-Item -ItemType File -Path (Join-Path $folder '.desk-control-install') -Force | Out-Null
Expand-Archive -LiteralPath $source -DestinationPath $folder -Force
if (!(Test-Path -LiteralPath $executable -PathType Leaf)) { throw 'DeskControl.exe is missing from the archive.' }
if ($StartAtLogin) {
    New-Item -Path $runKey -Force | Out-Null
    Set-ItemProperty -LiteralPath $runKey -Name 'DeskControl' -Value ('"' + $executable + '"')
}
Write-Output $executable
