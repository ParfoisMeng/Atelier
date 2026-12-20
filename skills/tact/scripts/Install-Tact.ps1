#requires -Version 5.1
# Install a single scheduler for all projects under this Codex home.
param([switch]$Update)
$ErrorActionPreference = 'Stop'
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$bin = Join-Path $codexDir 'scripts'
$exe = Join-Path $bin 'Tact.exe'
$pool = Join-Path $bin 'Tact.pool'

if (!(Test-Path -LiteralPath $bin)) {
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
}
if ($Update -or !(Test-Path -LiteralPath $exe)) {
    $compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (!(Test-Path -LiteralPath $compiler)) { throw "Missing 64-bit .NET Framework compiler: $compiler" }
    $next = Join-Path $bin 'Tact.next.exe'
    $build = @('/nologo', '/optimize+', '/platform:x64', "/out:$next", (Join-Path $PSScriptRoot 'Tact.cs'))
    if ((Test-Path -LiteralPath $exe) -and (Test-Path -LiteralPath $pool)) {
        & $exe $compiler @build
    } else {
        & $compiler @build
    }
    if ($LASTEXITCODE) { throw "Tact build failed ($LASTEXITCODE)" }
    if (Test-Path -LiteralPath $exe) {
        # A recently started executable can still have an open image handle.
        for ($retry = 0; ; $retry++) {
            try {
                [IO.File]::Replace($next, $exe, [System.Management.Automation.Language.NullString]::Value)
                break
            } catch {
                if ($retry -ge 10 -or ($_.Exception.GetBaseException().HResult -band 0xffff) -ne 32) { throw }
                Start-Sleep -Milliseconds 300
            }
        }
    } else {
        [IO.File]::Move($next, $exe)
    }
}
if (!(Test-Path -LiteralPath $pool)) {
    New-Item -ItemType File -Path $pool | Out-Null
}
Write-Output $exe
