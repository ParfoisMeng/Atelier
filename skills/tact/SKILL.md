---
name: tact
description: 在 Windows、macOS 或 Linux 上启动本地重任务前使用。给前台操作留出 CPU 余量，跨会话协调大内存、GPU 和磁盘密集任务。适用于合并大表、批量识别扫描件、整理照片、压缩视频、测试、构建和排查卡顿。轻量查询、交互程序和常驻服务保持原调度。
---

# Tact · 分寸

根据实际命令、数据量和处理方式主动判断哪一步是重任务、需要哪些名额。由调度器检测整机负载和已占用的名额，无需用户先报告其他任务或前台活动。先确认运行任务的操作系统。用下方对应的入口，在项目原工作目录启动真实命令。每条命令只套一次调度器，同一会话里的重任务逐项执行。普通计算无需附加参数。

## Windows x64

在技能目录用系统自带的 Windows PowerShell 5.1 或更新的 PowerShell 运行 [安装脚本](scripts/Install-Tact.ps1)，从 [C# 源码](scripts/Tact.cs) 编译。需要 64 位 .NET Framework 的 `csc.exe`。首次安装或升级时使用下列命令。升级前先等原有任务结束。

```powershell
& .\scripts\Install-Tact.ps1 -Update
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$tact = Join-Path $codexDir 'scripts\Tact.exe'
& $tact --trace --io "$env:WINDIR\System32\hostname.exe"
```

日常直接用已安装的 `Tact.exe` 和同目录的 `Tact.pool`。不必更改系统执行策略。若脚本执行受限但允许本地编译，可在技能目录的命令提示符中直接用编译器首次安装，已存在的程序仍按正常升级流程处理。

```bat
if not defined CODEX_HOME set "CODEX_HOME=%USERPROFILE%\.codex"
if not exist "%CODEX_HOME%\scripts" mkdir "%CODEX_HOME%\scripts"
if not exist "%CODEX_HOME%\scripts\Tact.exe" "%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /optimize+ /platform:x64 /out:"%CODEX_HOME%\scripts\Tact.exe" scripts\Tact.cs
if not exist "%CODEX_HOME%\scripts\Tact.pool" type nul > "%CODEX_HOME%\scripts\Tact.pool"
```

```powershell
& $tact node.exe --test
& $tact npm.cmd run build
& $tact --ram --io python.exe merge_tables.py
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
"$bin/tact" --trace --io printf '%s\n' 'Tact OK' </dev/null
```

验证时查看标准错误里的 `cpu=adaptive`（动态调节）或 `cpu=nice`（只降低优先级）。动态调节复用本机的 Perl 和标准模块。缺少运行条件时沿用低优先级模式，不自动安装依赖。

回到项目目录后以普通前台命令运行。任务不需要读取输入时可以用 `</dev/null`。需要读管道或文件时保留原输入。对暂停敏感的浏览器验收、带严格超时的测试或网络任务加 `--nice-only`，仍可使用资源排队。

```sh
tact="${CODEX_HOME:-$HOME/.codex}/scripts/tact"
"$tact" npm run build </dev/null
"$tact" --ram --io python3 merge_tables.py </dev/null
"$tact" --gpu blender -b scene.blend -f 1 </dev/null
"$tact" --nice-only npm test
```

## 怎样选参数

| 参数 | 什么时候用 |
| --- | --- |
| `--ram` | 合并大表、整批解码、加载大型模型等内存峰值高的阶段 |
| `--gpu` | GPU 推理、硬件转码、持续三维渲染。普通浏览器测试无需占用此名额 |
| `--io` | 大目录复制、批量解压、持续大文件读写。只读几个文件无需占用此名额 |

- **“把这批扫描合同做成能搜索的 PDF。”** 本地逐页识别通常只需调节 CPU。用户中途开会共享屏幕，调度器根据整机负载变化自动调整额度，无需知道用户打开了什么应用。整批加载大图才加 `--ram`。
- **“查一下退款表里有没有重复退款。”** 先轻量检查表头、规模和处理方式。若要把几百万行明细一次读进内存，给这一步加 `--ram`。另一个对话的销售汇总已占用该名额时，由调度器等待和放行。
- **“把去年拍的照片按月份整理好。”** 列目录和抽看日期无需排队。批量复制到移动硬盘时加 `--io`，与其他会话经分寸启动的大批量读写错开。
- **“把运动会的视频压小点。”** 根据实际编码方式判断。硬件编码加 `--gpu`，纯 CPU 编码由调度器按负载分配额度。

参数放在程序名前，可组合。只给确实需要的阶段加参数。相同 Codex 主目录下每类重负载同时放行一项。等待时释放已取得的部分名额。把资源需求合并在最外层。已有名额的任务嵌套申请时，macOS 和 Linux 会直接报错，Windows 在需要等待时才报错。并发名额不限制单个任务的内存、显存或读写带宽。

## 运行边界与排查

- **Windows** 用作业对象管理进程树。每 2 秒采样，按最近 3 次估计的中位数分配 CPU 预算。可用物理内存与剩余提交额度取较小值，低于 5 GiB 时收紧预算。主命令结束后等待同一作业的子孙进程，再返回主命令退出码。强制结束调度器会终止整个作业。
- **macOS 和 Linux** 用 `nice -n 10` 降低优先级。非交互任务默认每 2 秒估算一次其他进程占用，从整机 CPU 的 85% 中扣除，给所有受管任务合计保留至少 10% 的目标额度，再由同一 Codex 主目录下的动态任务均分。比如其他程序用掉 25%，两个任务各以 30% 为目标，一个结束后另一个可用约 60%。
- **调节精度**。超过目标时，在约 200 毫秒的周期内短暂停顿再恢复任务进程组。这里控制的是一段时间内的平均用量，无法保证瞬时上限。短任务可能在第一次采样前结束。终端直接输入、缺少 Perl 或无法采样时使用低优先级模式。两种模式都不按剩余内存调整 CPU。
- **任务范围**。macOS 和 Linux 适合运行到结束的前台批处理。脱离原进程组的任务、命令返回后继续运行的后台进程不保证受控。低优先级模式依靠继承的文件锁保留名额，主动关闭锁文件描述符的命令可能提前释放名额。
- **查看调度**。程序名前加 `--trace`，从标准错误查看等待和放行信息。`pool` 是整体 CPU 预算，`tasks` 是任务数，`cap` 是当前任务目标，`task` 是实测用量。Windows 另列可用内存 `headroom`，macOS 和 Linux 的 `duty` 是每个周期里放行的时间比例。
