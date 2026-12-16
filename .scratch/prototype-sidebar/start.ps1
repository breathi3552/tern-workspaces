# PROTOTYPE — 随时可删。仅在独立 Tern 窗口、临时配置和独立守护进程中运行。
# pwsh -NoProfile -File .scratch/prototype-sidebar/start.ps1
param([int]$Control = 0)
$ErrorActionPreference = 'Stop'
$lab = [System.IO.Directory]::CreateTempSubdirectory('projects-probe-').FullName
$env:TERN_CONFIG_DIR = Join-Path $lab 'config'
$env:TERN_DAEMON_SOCKET = '\\.\pipe\' + (Split-Path $lab -Leaf)
$env:STENCIL_LOG_DIR = Join-Path $lab 'logs'
foreach ($name in 'TERN_PANE','TERN_PANE_SOCKET','TERN_WINDOW_SOCKET','TERN_WINDOW_KEY','TERN_IDENTITY') {
    Remove-Item "Env:$name" -ErrorAction SilentlyContinue
}
$plugins = New-Item -ItemType Directory -Path (Join-Path $env:TERN_CONFIG_DIR 'plugins')
Set-Content -LiteralPath (Join-Path $plugins.FullName 'projects-probe.path') -Value $PSScriptRoot
Set-Content -LiteralPath (Join-Path $env:TERN_CONFIG_DIR 'settings.json') -Value '{"tabs":"Vertical"}'
Set-Location $lab
Write-Host "Sandbox: $lab"
try {
    $window = Start-Process tern.exe -ArgumentList '--control', $Control, "`"$lab`"" -PassThru
    $window.WaitForExit()
} finally {
    tern daemon stop --socket $env:TERN_DAEMON_SOCKET
}
