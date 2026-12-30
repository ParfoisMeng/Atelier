---
name: tact
description: Windows、macOS 或 Linux 启动本地重任务前使用。启动前检查内存，运行中按进程实际用量分配 CPU，按系统可提供的读写和显卡数据动态让行。适用于合并大表、批量处理、构建、测试和转码。轻量查询、交互程序和常驻服务保持原调度。
---

# Tact · 分寸

在项目原工作目录把实际命令交给同一个调度器。每条命令只套一次，正常传递参数，无需用户预告前台活动，也不用预估 CPU 份额。查看表头、列目录、读几张缩略图直接做。

## Windows x64

在技能目录用系统自带的 Windows PowerShell 5.1 或更新的 PowerShell 运行 [安装脚本](scripts/Install-Tact.ps1)，从 [C# 源码](scripts/Tact.cs) 编译。需要 64 位 .NET Framework 的 `csc.exe`。首次安装或升级时使用下列命令。升级前先等原有任务结束。

```powershell
& .\scripts\Install-Tact.ps1 -Update
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$tact = Join-Path $codexDir 'scripts\Tact.exe'
& $tact --trace "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "Start-Sleep -Seconds 5"
```

验证时应看到进程的 `pid`、`io`、`gpu` 和含 `pool`、`cap` 的 CPU 采样。日常直接用已安装的 `Tact.exe` 和同目录的 `Tact.pool`。不必更改系统执行策略。若脚本执行受限但允许本地编译，可在技能目录的命令提示符中直接用编译器首次安装，已存在的程序仍按正常升级流程处理。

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
& $tact blender.exe -b scene.blend -f 1
```

原生程序直接启动。`npm.cmd`、`npx.cmd` 和其他批处理由系统 `cmd.exe` 执行。需要传递内嵌双引号或换行时，直接调用底层可执行程序，例如用 `node.exe` 执行脚本。任务本身依赖的解释器仍须可用。

## macOS 和 Linux

在技能目录安装[启动脚本](scripts/tact.sh)和 [CPU 调节脚本](scripts/tact-cpu.pl)。安装和更新用同一组命令，无须管理员权限、编译或安装额外软件包。macOS 使用系统 zsh 的文件锁，Linux 的显式资源预留需要 `flock`（util-linux）。

```sh
bin="${CODEX_HOME:-$HOME/.codex}/scripts"
mkdir -p "$bin"
install -m 644 scripts/tact-cpu.pl "$bin/tact-cpu.pl"
install -m 755 scripts/tact.sh "$bin/tact"
"$bin/tact" --trace sleep 5 </dev/null
```

验证时查看标准错误里的 `cpu=adaptive`（动态调节）或 `cpu=nice`（只降低优先级）。动态模式还应能看到 `pool`、`cap` 以及设备采样。动态调节复用本机的 Perl 和标准模块。缺少运行条件时沿用低优先级模式，不自动安装依赖。

回到项目目录后以普通前台命令运行。任务不需要读取输入时可以用 `</dev/null`。需要读管道或文件时保留原输入。对暂停敏感的浏览器验收、带严格超时的测试或网络任务加 `--nice-only`，仍可使用资源排队。

```sh
tact="${CODEX_HOME:-$HOME/.codex}/scripts/tact"
"$tact" npm run build </dev/null
"$tact" python3 merge_tables.py sales.csv </dev/null
"$tact" blender -b scene.blend -f 1 </dev/null
"$tact" --nice-only npm test
```

## 调度规则

内存或设备繁忙导致等待超时时，说明任务尚未启动，不绕过调度器强跑。调度能力降级时说明实际生效范围。按实际用量调节资源，不根据程序名或参数猜测。

**启动前看内存。** 所有经分寸启动的命令都先检查系统余量。内存紧张时每 2 秒复查，不占资源名额。连续 60 秒仍未恢复就以退出码 `75` 返回，说明任务尚未启动，避免无休止地重试。已在运行的任务不会因此被终止。

- Windows 取可用物理内存和剩余提交额度中的较小值，Linux 读 `MemAvailable`。低于物理内存的 10% 时等待，预留量最多 2 GiB。
- macOS 读取系统内存压力，仅在严重（critical）时等待。Unix 系统无法读取该指标时跳过这项检查。

**运行中看 CPU。** 每 2 秒根据系统负载和受管任务的实际用量调节。等待中的任务让出闲置算力。Windows 用作业对象控制进程树，内存紧张时进一步收紧额度。macOS 和 Linux 用 `nice` 降低优先级，动态模式通过短暂停顿调节进程组的平均用量，短任务可能在首次采样前完成。

**运行中按实际读写和显卡用量让行。** 直接运行脚本，无需分析程序名、参数或文件后缀。分寸在同一轮采样中观察任务的不同阶段。负载上升时让出相应资源，回落后释放临时占用的名额。读不到的指标显示为 `unknown`，不会拿整机负载代替单个任务的用量。

- Windows 按作业中的进程分别读 I/O 计数和最忙的 GPU 引擎。达到 4 MiB/s、每秒 512 次读写或单引擎使用率 10% 时，尝试调低对应的普通优先级。降到一半以下时只恢复分寸改过的优先级。I/O 计数可能包括网络和缓存读写。
- Linux 按进程组汇总 `/proc` 中的存储读写，驱动提供 DRM 客户端引擎时间时还能估算 GPU 占用。读写达到 4 MiB/s 或 GPU 达到 10% 时，检查同类任务是否占用名额。系统 I/O 压力达到 20% 时，密集读写任务也会让行。
- macOS 使用 `ps` 能提供的进程读写计数，每秒 128 次块读写以上参与协调。进程级 GPU 用量不可用时不做自动显卡调节。
- Unix 动态模式在发生竞争时，复用 CPU 调节循环，把后来任务的运行时间占比暂时限制在 75% 以内。竞争解除后恢复正常分配。`--nice-only`、交互输入或缺少 Perl 时只降低优先级，保留启动检查和显式预留。

**需要在启动前预留资源时。** 明确会一次载入大量数据的任务都加 `--ram`。只有明确要求提前排队时才用 `--io`、`--gpu`。这些选项可组合，统一写在最外层的程序名前。显式预留会等同一 Codex 主目录下的对应名额空出来，持有到任务结束。普通任务照常启动，按采样结果参与调度。

显式预留设备时先检查系统能提供的整体读数。Windows 检查物理磁盘或显卡引擎，Linux 检查 I/O 压力或驱动提供的 GPU 和显存数据，macOS 尝试读取显卡利用率。达到 90%（Linux I/O 压力达到 20%）时每 2 秒复查，持续约一分钟仍忙则返回 `75`。单纯等待预留名额不计入这个超时。

## 查看运行情况

加 `--trace` 查看读数和调节结果。`io` 和 `gpu` 是任务的读写速率和显卡使用率。Windows 的 `ioLow`、`gpuLow` 表示是否成功调低了优先级，Unix 的 `yield` 表示当前因哪类竞争让行。`pool` 为 CPU 总预算，`tasks` 为任务数，`cap` 为当前目标，`task` 为实测用量。

只调度经分寸启动的任务。采样无法提前拦截突发峰值，也不保证磁盘带宽或显存上限。Windows 等待作业内子进程结束，强制结束调度器会终止整个作业。Unix 上用前台批处理，脱离进程组或主命令退出后仍运行的子进程不保证受控。低优先级模式还需要命令保留继承的锁文件描述符。
