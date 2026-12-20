#requires -Version 7.2
# Windows x64. Resource flags use an isolated pool. Workers only sleep or write markers.
[CmdletBinding()]
param([string]$Source = (Join-Path $PSScriptRoot '../scripts/LocalTask.cs'))
$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$pwsh = Join-Path $PSHOME 'pwsh.exe'
$root = Join-Path ([IO.Path]::GetTempPath()) ('LocalTask-test-' + [guid]::NewGuid().ToString('N'))
$exe = Join-Path $root 'LocalTask.exe'
$worker = Join-Path $root 'worker.ps1'
$workers = @($pwsh, '-NoProfile', '-NonInteractive', '-File', $worker)
$processes = [Collections.Generic.List[Diagnostics.Process]]::new()

function Start-ProbeProcess([string[]]$arguments) {
    $si = [Diagnostics.ProcessStartInfo]::new($exe)
    $si.UseShellExecute = $false
    $si.CreateNoWindow = $true
    $si.WorkingDirectory = $root
    $si.RedirectStandardError = $true
    foreach ($word in $arguments) { $si.ArgumentList.Add($word) }
    $proc = [Diagnostics.Process]::Start($si)
    $processes.Add($proc)
    return $proc
}

function Assert-Exit($proc, [int]$expected) {
    if (!$proc.WaitForExit(12000)) { throw "Launcher $($proc.Id) timed out" }
    if ($proc.ExitCode -ne $expected) {
        throw "Expected $expected, got $($proc.ExitCode). $($proc.StandardError.ReadToEnd())"
    }
}

function Wait-ProbeFile([string]$name, $proc) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (!(Test-Path -LiteralPath (Join-Path $root $name))) {
        if ($proc.HasExited) { throw "Launcher exited early: $($proc.StandardError.ReadToEnd())" }
        if ($timer.ElapsedMilliseconds -gt 10000) { throw "Timed out waiting for $name" }
        Start-Sleep -Milliseconds 50
    }
}

New-Item -ItemType Directory -Path $root | Out-Null
try {
    New-Item -ItemType File -Path (Join-Path $root 'LocalTask.pool') | Out-Null
    $cc = @('/nologo', '/optimize+', '/platform:x64', "/out:$exe", (Resolve-Path -LiteralPath $Source).Path)
    $homeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
    $installed = Join-Path $homeDir 'scripts/LocalTask.exe'
    if (Test-Path -LiteralPath $installed) { & $installed $compiler @cc } else { & $compiler @cc }
    if ($LASTEXITCODE) { throw 'Could not build LocalTask' }

    @'
param($mode)
$ErrorActionPreference = 'Stop'
if ($mode -eq 'second') { Set-Content second.started $PID; exit 0 }
if ($mode -eq 'leaf') {
    Set-Content leaf.pid $PID
    Set-Content ready 1
    Start-Sleep -Seconds 30
    exit 0
}
if ($mode -eq 'finish') { Start-Sleep -Milliseconds 1200; Set-Content leaf.finished 1; exit 0 }
Set-Content parent.pid $PID
$si = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
$si.UseShellExecute = $false
$si.CreateNoWindow = $true
$si.WorkingDirectory = $PWD.Path
$action = if ($mode -eq 'normal') { 'finish' } else { 'leaf' }
foreach ($word in @('-NoProfile','-NonInteractive','-File',$PSCommandPath,$action)) { $si.ArgumentList.Add($word) }
[void][Diagnostics.Process]::Start($si)
if ($mode -eq 'normal') { exit 7 }
Start-Sleep -Seconds 30
'@ | Set-Content -LiteralPath $worker -Encoding utf8

    $a = Start-ProbeProcess (@('--gpu') + $workers + 'parent')
    Wait-ProbeFile 'ready' $a
    $child = Get-Process -Id ([int](Get-Content -LiteralPath (Join-Path $root 'parent.pid')))
    $processes.Add($child)
    $leaf = Get-Process -Id ([int](Get-Content -LiteralPath (Join-Path $root 'leaf.pid')))
    $processes.Add($leaf)
    $b = Start-ProbeProcess (@('--trace', '--gpu') + $workers + 'second')
    $line = $b.StandardError.ReadLineAsync()
    if (!$line.Wait(6000) -or $line.Result -ne 'waiting=Gpu') { throw 'Second launcher did not wait for GPU' }
    if ($child.HasExited -or $leaf.HasExited) { throw 'Test workers exited too early' }

    # Kill only the scheduler. A tree kill here would hide orphaned workers.
    $a.Kill()
    if (!$a.WaitForExit(5000)) { throw 'First launcher failed to exit' }
    Wait-ProbeFile 'second.started' $b
    if (!$child.HasExited -or !$leaf.HasExited) { throw 'Descendant survived slot reuse' }
    Assert-Exit $b 0
    'PASS launcher termination, descendants and GPU slot reuse'

    $nested = Start-ProbeProcess @('--gpu', $exe, '--ram', '--gpu', $pwsh, '-NoProfile', '-Command', 'exit 0')
    Assert-Exit $nested 1
    if ($nested.StandardError.ReadToEnd() -notmatch 'Nested LocalTask') { throw 'Missing nested wait diagnostic' }
    'PASS nested resource wait'

    $flags = @('--ram', '--gpu', '--io')
    $missing = Start-ProbeProcess ($flags + (Join-Path $root 'missing.exe'))
    Assert-Exit $missing 1
    $normal = Start-ProbeProcess ($flags + $workers + 'normal')
    Assert-Exit $normal 7
    if (!(Test-Path -LiteralPath (Join-Path $root 'leaf.finished'))) { throw 'Did not wait for grandchild' }
    'PASS launch failure, combined slot reuse, grandchild completion and exit code'

    $batch = Join-Path $root 'test command.cmd'
    Assert-Exit (Start-ProbeProcess @($batch)) 1
    Set-Content -LiteralPath $batch -Value '@exit /b %1' -Encoding ascii
    Assert-Exit (Start-ProbeProcess @($batch, '13')) 13
    'PASS missing batch command and batch exit code'
} finally {
    foreach ($proc in $processes) {
        if (!$proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(5000) }
        $proc.Dispose()
    }
    if ((Resolve-Path -LiteralPath $root).Path -eq $root -and (Split-Path $root -Leaf) -match '^LocalTask-test-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $root -Force -Recurse
    }
}
