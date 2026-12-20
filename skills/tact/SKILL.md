---
name: tact
description: 在 Windows、macOS 或 Linux 上启动本地重任务前使用。给前台操作留出 CPU 余量，跨会话协调大内存、GPU 和磁盘密集任务。适用于测试、构建、批量处理、渲染、转码、浏览器验收和排查卡顿。轻量查询、交互程序和常驻服务保持原调度。
---

# Tact · 分寸

先确认运行任务的操作系统。用下方对应的入口，在项目原工作目录启动真实命令。每条命令只套一次调度器，同一会话里的重任务逐项执行。普通计算无需附加参数。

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

在技能目录安装[启动脚本](scripts/tact.sh)。无须管理员权限或编译。macOS 使用系统 zsh 的文件锁，Linux 的资源参数需要 `flock`（util-linux）。普通 CPU 任务只使用系统的 `nice`。安装和更新用同一组命令。

```sh
bin="${CODEX_HOME:-$HOME/.codex}/scripts"
mkdir -p "$bin"
install -m 755 scripts/tact.sh "$bin/tact"
"$bin/tact" --trace --io printf '%s\n' 'Tact OK'
```

回到项目目录后使用以下形式。尽量以前台命令启动，保留原工作目录、参数、输入输出和退出码。

```sh
tact="${CODEX_HOME:-$HOME/.codex}/scripts/tact"
"$tact" npm run build
"$tact" --ram --io python3 merge_tables.py
"$tact" --gpu blender -b scene.blend -f 1
```

## 怎样选参数

| 参数 | 什么时候用 |
| --- | --- |
| `--ram` | 合并大表、整批解码、加载大型模型等内存峰值高的阶段 |
| `--gpu` | GPU 推理、硬件转码、持续三维渲染。普通浏览器测试无需占用此名额 |
| `--io` | 大目录复制、批量解压、持续大文件读写。只读几个文件无需占用此名额 |

两个会话都用 `--gpu` 渲染时，后一个等前一个释放名额。只用 CPU 的单元测试可以同时运行。旅行后逐张生成上千张照片的缩略图，主要消耗 CPU 就直接启动，持续大量读写才加 `--io`。用户自己打开照片挑选、放大预览，保持交互程序原有的调度方式。

参数放在程序名前，可组合。只给确实需要的阶段加参数。相同 Codex 主目录下每类重负载同时放行一项。等待时释放已取得的部分名额。把资源需求合并在最外层。已有名额的任务嵌套申请时，macOS 和 Linux 会直接报错，Windows 在需要等待时才报错。并发名额不限制单个任务的内存、显存或读写带宽。

## 运行边界与排查

- **Windows** 用作业对象管理进程树。每 2 秒采样，按最近 3 次估计的中位数分配 CPU 预算。可用物理内存与剩余提交额度取较小值，低于 5 GiB 时收紧预算。主命令结束后等待同一作业的子孙进程，再返回主命令退出码。强制结束调度器会终止整个作业。
- **macOS 和 Linux** 用 `nice -n 10` 降低 CPU 调度优先级。系统忙时给其他任务让路，空闲时仍可用满 CPU。没有固定占用上限，也不按内存余量调整。名额靠命令继承的文件锁维持，适用于保留锁文件描述符的前台任务。自行关闭描述符、脱离终端或派生后台进程的程序不保证整棵进程树占用名额。
- **查看调度** 在程序名前加 `--trace`，从标准错误查看等待和放行信息。Windows 还会显示 `pool`、`tasks`、`cap`、`task` 和 `headroom`。macOS 和 Linux 显示优先级调整和所用名额。
