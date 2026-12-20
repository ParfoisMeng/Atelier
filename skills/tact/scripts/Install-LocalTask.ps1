# Install a single scheduler for all projects under this Codex home.
param([switch]$Update)
$ErrorActionPreference = 'Stop'
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$bin = Join-Path $codexDir 'scripts'
$exe = Join-Path $bin 'LocalTask.exe'
$pool = Join-Path $bin 'LocalTask.pool'

if (!(Test-Path -LiteralPath $bin)) {
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
}
if ($Update -or !(Test-Path -LiteralPath $exe)) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $next = Join-Path $bin 'LocalTask.next.exe'
    $build = @('/nologo', '/optimize+', '/platform:x64', "/out:$next", (Join-Path $PSScriptRoot 'LocalTask.cs'))
    if ((Test-Path -LiteralPath $exe) -and (Test-Path -LiteralPath $pool)) {
        & $exe $compiler @build
    } else {
        & $compiler @build
    }
    if ($LASTEXITCODE) { throw "LocalTask build failed ($LASTEXITCODE)" }
    [IO.File]::Move($next, $exe, $true)
}
if (!(Test-Path -LiteralPath $pool)) {
    New-Item -ItemType File -Path $pool | Out-Null
}
Write-Output $exe
