---
name: tact
description: Windows、macOS 或 Linux 启动本地重任务前使用。按系统内存余量安排启动，运行中自动分配 CPU，协调批量读写和硬件编码。适用于合并大表、批量处理、构建、测试和转码。轻量查询、交互程序和常驻服务保持原调度。
---

# Tact · 分寸

在项目原工作目录把实际命令交给同一个调度器。每条命令只套一次，正常传递参数，无需用户预告前台活动，也不用预估 CPU 份额。查看表头、列目录、读几张缩略图直接做。

## Windows x64

在技能目录用系统自带的 Windows PowerShell 5.1 或更新的 PowerShell 运行 [安装脚本](scripts/Install-Tact.ps1)，从 [C# 源码](scripts/Tact.cs) 编译。需要 64 位 .NET Framework 的 `csc.exe`。首次安装或升级时使用下列命令。升级前先等原有任务结束。

```powershell
& .\scripts\Install-Tact.ps1 -Update
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$tact = Join-Path $codexDir 'scripts\Tact.exe'
& $tact --trace --io "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "Start-Sleep -Seconds 5"
```

验证时应看到名额已取得和至少一轮含 `pool`、`cap` 的 CPU 采样。日常直接用已安装的 `Tact.exe` 和同目录的 `Tact.pool`。不必更改系统执行策略。若脚本执行受限但允许本地编译，可在技能目录的命令提示符中直接用编译器首次安装，已存在的程序仍按正常升级流程处理。

```bat
if not defined CODEX_HOME set "CODEX_HOME=%USERPROFILE%\.codex"
if not exist "%CODEX_HOME%\scripts" mkdir "%CODEX_HOME%\scripts"
if not exist "%CODEX_HOME%\scripts\Tact.exe" "%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /optimize+ /platform:x64 /out:"%CODEX_HOME%\scripts\Tact.exe" scripts\Tact.cs
if not exist "%CODEX_HOME%\scripts\Tact.pool" type nul > "%CODEX_HOME%\scripts\Tact.pool"
```

```powershell
& $tact node.exe --test
& $tact npm.cmd run build
& $tact python.exe merge_tables.py sales.csv
& $tact --gpu blender.exe -b scene.blend -f 1
```

原生程序直接启动。`npm.cmd`、`npx.cmd` 和其他批处理由系统 `cmd.exe` 执行。需要传递内嵌双引号或换行时，直接调用底层可执行程序，例如用 `node.exe` 执行脚本。任务本身依赖的解释器仍须可用。

## macOS 和 Linux

在技能目录安装[启动脚本](scripts/tact.sh)和 [CPU 调节脚本](scripts/tact-cpu.pl)。安装和更新用同一组命令，无须管理员权限、编译或安装额外软件包。macOS 使用系统 zsh 的文件锁，Linux 的资源排队需要 `flock`（util-linux）。

```sh
bin="${CODEX_HOME:-$HOME/.codex}/scripts"
mkdir -p "$bin"
install -m 644 scripts/tact-cpu.pl "$bin/tact-cpu.pl"
install -m 755 scripts/tact.sh "$bin/tact"
"$bin/tact" --trace --io sleep 5 </dev/null
```

验证时查看标准错误里的 `cpu=adaptive`（动态调节）或 `cpu=nice`（只降低优先级）。动态模式还应能看到含 `pool`、`cap` 的采样。动态调节复用本机的 Perl 和标准模块。缺少运行条件时沿用低优先级模式，不自动安装依赖。

回到项目目录后以普通前台命令运行。任务不需要读取输入时可以用 `</dev/null`。需要读管道或文件时保留原输入。对暂停敏感的浏览器验收、带严格超时的测试或网络任务加 `--nice-only`，仍可使用资源排队。

```sh
tact="${CODEX_HOME:-$HOME/.codex}/scripts/tact"
"$tact" npm run build </dev/null
"$tact" python3 merge_tables.py sales.csv </dev/null
"$tact" --gpu blender -b scene.blend -f 1 </dev/null
"$tact" --nice-only npm test
```

## 调度规则

**启动前看内存。** 所有经分寸启动的命令都先检查系统余量。内存紧张时每 2 秒复查，不占资源名额。连续 60 秒仍未恢复就以退出码 `75` 返回，说明任务尚未启动，避免无休止地重试。已在运行的任务不会因此被终止。

- Windows 取可用物理内存和剩余提交额度中的较小值，Linux 读 `MemAvailable`。低于物理内存的 10% 时等待，预留量最多 2 GiB。
- macOS 读取系统内存压力，仅在严重（critical）时等待。Unix 系统无法读取该指标时跳过这项检查。

**运行中看 CPU。** 每 2 秒根据系统负载和受管任务的实际用量调节。等待中的任务让出闲置算力。Windows 用作业对象控制进程树，内存紧张时进一步收紧额度。macOS 和 Linux 用 `nice` 降低优先级，动态模式通过短暂停顿调节进程组的平均用量，短任务可能在首次采样前完成。

**确实冲突时才排队。** 相同 Codex 主目录下，每类名额同时放行一个任务。常见复制和归档工具（`robocopy`、`xcopy`、`rsync`、`cp`、`tar`、`7z`、`zip`、`unzip`）自动占读写名额。FFmpeg 常见硬件编码或加速选项自动占显卡名额。

启动检查无法预知两个任务同时出现的内存峰值。若明确会把大量数据一次载入内存，给这些任务都加 `--ram`。流式处理和普通表格无需加。其他工具若明确使用显卡或持续密集读写，可用 `--gpu` 或 `--io`。显式标记替代自动分类，可以组合，统一写在最外层的程序名前。

## 查看运行情况

加 `--trace` 查看等待、放行和 CPU 采样。`pool` 为总预算，`tasks` 为任务数，`cap` 为当前目标，`task` 为实测用量。Windows 另列内存余量 `headroom`，Unix 动态模式另列运行时间占比 `duty`。

只调度经分寸启动的任务。名额控制并发数，不限制单个任务的内存、显存或磁盘带宽。Windows 等待作业内子进程结束，强制结束调度器会终止整个作业。Unix 上用前台批处理，脱离进程组或主命令退出后仍运行的子进程不保证受控。低优先级模式还需要命令保留继承的锁文件描述符。
