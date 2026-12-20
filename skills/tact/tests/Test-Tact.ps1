#requires -Version 5.1
# Windows x64. Resource flags use an isolated pool. Workers only sleep or write markers.
[CmdletBinding()]
param([string]$Source)
$ErrorActionPreference = 'Stop'
if (!$Source) { $Source = Join-Path $PSScriptRoot '../scripts/Tact.cs' }
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$shell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$root = Join-Path ([IO.Path]::GetTempPath()) ('Tact test-' + [guid]::NewGuid().ToString('N'))
$exe = Join-Path $root 'Tact.exe'
$worker = Join-Path $root 'worker.ps1'
$workers = @($shell, '-NoProfile', '-NonInteractive', '-File', $worker)
$processes = [Collections.Generic.List[Diagnostics.Process]]::new()

function Start-ProbeProcess([string[]]$arguments) {
    $si = [Diagnostics.ProcessStartInfo]::new($exe)
    $si.UseShellExecute = $false
    $si.CreateNoWindow = $true
    $si.WorkingDirectory = $root
    $si.RedirectStandardError = $true
    # The test words contain no embedded quotes or trailing backslashes.
    $si.Arguments = ($arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $si.EnvironmentVariables['PATH'] = "$root;$env:WINDIR\System32"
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
    New-Item -ItemType File -Path (Join-Path $root 'Tact.pool') | Out-Null
    $cc = @('/nologo', '/optimize+', '/platform:x64', "/out:$exe", (Resolve-Path -LiteralPath $Source).Path)
    $homeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
    $installed = Join-Path $homeDir 'scripts/Tact.exe'
    if (Test-Path -LiteralPath $installed) { & $installed $compiler @cc } else { & $compiler @cc }
    if ($LASTEXITCODE) { throw 'Could not build Tact' }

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
$si = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'powershell.exe'))
$si.UseShellExecute = $false
$si.CreateNoWindow = $true
$si.WorkingDirectory = $PWD.Path
$action = if ($mode -eq 'normal') { 'finish' } else { 'leaf' }
$si.Arguments = '-NoProfile -NonInteractive -File "' + $PSCommandPath + '" ' + $action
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
    $reading = $b.StandardError.ReadLineAsync()
    if (!$reading.Wait(6000) -or $reading.Result -notmatch '^load.Gpu=(unknown|[0-9]+%)$') { throw 'Missing GPU reading' }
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

    $nested = Start-ProbeProcess @('--gpu', $exe, '--ram', '--gpu', $shell, '-NoProfile', '-Command', 'exit 0')
    Assert-Exit $nested 1
    if ($nested.StandardError.ReadToEnd() -notmatch 'Nested Tact') { throw 'Missing nested wait diagnostic' }
    'PASS nested resource wait'

    $flags = @('--ram', '--gpu', '--io')
    $missing = Start-ProbeProcess ($flags + (Join-Path $root 'missing.exe'))
    Assert-Exit $missing 1
    $normal = Start-ProbeProcess ($flags + $workers + 'normal')
    Assert-Exit $normal 7
    if (!(Test-Path -LiteralPath (Join-Path $root 'leaf.finished'))) { throw 'Did not wait for grandchild' }
    'PASS launch failure, combined slot reuse, grandchild completion and exit code'

    # Isolate command recognition from the availability of third-party tools.
    foreach ($tool in @('report.cmd','rsync.cmd','ffmpeg.cmd')) {
        Set-Content -LiteralPath (Join-Path $root $tool) -Encoding ascii -Value '@exit /b 0'
    }
    function Assert-AutoSlot([string]$expected, [string[]]$words) {
        $test = Start-ProbeProcess (@('--trace') + $words)
        Assert-Exit $test 0
        $log = $test.StandardError.ReadToEnd()
        if ($expected -and $log -notmatch "acquired=$expected") { throw "Expected $expected in $log" }
        if (!$expected -and $log -match 'acquired=') { throw "Unexpected slot: $log" }
    }
    Set-Content -LiteralPath (Join-Path $root 'sales detail.CSV') -Value 'item,amount'
    Assert-AutoSlot '' @('report.cmd','sales detail.CSV')
    Assert-AutoSlot '' @('report.cmd','future.xlsx')
    Assert-AutoSlot 'Ram' @('--ram','report.cmd','sales detail.CSV')
    Assert-AutoSlot 'IO' @('rsync.cmd','data.csv','out')
    Assert-AutoSlot 'Gpu' @('ffmpeg.cmd','-c:v','h264_nvenc')
    Assert-AutoSlot '' @('ffmpeg.cmd','-c:v','libx264')
    Assert-AutoSlot 'IO' @('--io','report.cmd','out.xlsx')
    'PASS automatic resource slots, CPU-only encoder and explicit override'

    $dest = New-Item -ItemType Directory -Path (Join-Path $root 'copy target')
    $copy = Start-ProbeProcess @('--trace', 'xcopy.exe', $worker, $dest.FullName, '/Y', '/Q')
    Assert-Exit $copy 0
    $saved = Join-Path $dest.FullName 'worker.ps1'
    if ([IO.File]::ReadAllText($saved) -cne [IO.File]::ReadAllText($worker)) { throw 'Copy differs' }
    'PASS xcopy with switches and paths containing spaces'

    $batch = Join-Path $root 'test command.cmd'
    $absent = Start-ProbeProcess @($batch)
    if (!$absent.WaitForExit(5000) -or $absent.ExitCode -eq 0) { throw 'Missing batch command did not fail' }
    Set-Content -LiteralPath $batch -Value '@exit /b %1' -Encoding ascii
    Assert-Exit (Start-ProbeProcess @($batch, '13')) 13
    $probe = Join-Path $root 'probe.bat'
    Set-Content -LiteralPath $probe -Encoding ascii -Value @(
        '@echo off',
        'if not "%~1"=="two words" exit /b 21',
        'if not "%~2"=="A&B" exit /b 22',
        'if not "%~3"=="%%PATH%%" exit /b 23',
        'if not "%~4"=="" exit /b 24',
        'if not "%~5"=="end!" exit /b 25',
        'exit /b 0'
    )
    Assert-Exit (Start-ProbeProcess @('probe.bat', 'two words', 'A&B', '%PATH%', '', 'end!')) 0
    'PASS batch lookup, arguments and exit codes without PowerShell 7'
} finally {
    foreach ($proc in $processes) {
        if (!$proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(5000) }
        $proc.Dispose()
    }
    if ((Resolve-Path -LiteralPath $root).Path -eq $root -and (Split-Path $root -Leaf) -match '^Tact test-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $root -Force -Recurse
    }
}
