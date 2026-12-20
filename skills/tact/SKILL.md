---
name: tact
description: 在 Windows 上启动重任务前使用 Tact.exe，跨会话动态分配 CPU，按需让大内存、GPU 或磁盘密集任务排队。适用于测试、模拟、编译、批量处理、渲染、转码、浏览器验收及排查卡顿或等待。轻量查询、交互程序和常驻服务保持原调度。
---

# Tact · 分寸

在项目原工作目录运行。每条独立命令只套一次调度器，子进程共用份额。多阶段任务只给占用资源的阶段加对应参数。同一会话重任务逐项执行。

```powershell
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$tact = Join-Path $codexDir 'scripts\Tact.exe'
```

## 按任务选择资源

普通自测和计算直接用 `& $tact` 启动。根据实际工作量选择重负载参数，放在程序名前，可以组合。

| 参数 | 适用情形 |
| --- | --- |
| `--ram` | 大表合并、整批解码、加载大型模型等内存峰值高的阶段 |
| `--gpu` | GPU 推理、硬件转码、持续三维渲染。普通浏览器测试无需占用此名额 |
| `--io` | 大目录复制、批量解压、持续大文件读写。只读几个文件无需占用此名额 |

```powershell
& $tact node --test 'tests/*.test.mjs'
& $tact npm.cmd run build
& $tact --ram --io python.exe merge_tables.py
& $tact --gpu pwsh -NoProfile -File .\render.ps1
```

两个会话都用 `--gpu` 渲染时，后一个等前一个释放名额。只用 CPU 的单元测试不加 `--gpu`，可以同时运行。

旅行后批量生成上千张照片的缩略图，若逐张处理且主要消耗 CPU，直接用调度器运行即可。只有持续大量读写才加 `--io`。用户自己打开照片挑选、放大预览，保持交互程序原有的调度方式。

使用真实可执行文件，npm、npx 分别写作 `npm.cmd`、`npx.cmd`。保留参数、输入输出和退出码。把所需资源参数合并在最外层命令上。外层已占用重负载名额时，如果嵌套调用同一调度器还需等待名额，内层会报错退出，避免互相等待。

- 跨会话每类重负载同时放行一个任务。组合任务等所需名额同时可用才启动。等待期间释放已拿到的名额，不占 CPU 预算。占用期间以进程树为单位，退出自动释放。
- 主命令正常结束后，调度器等同一 Windows 作业中的子孙进程全部退出，再返回主命令的退出码。强制结束调度器或运行中发生调度异常会终止整个作业，未保存的进度可能丢失。
- 每 2 秒采样，按最近 3 次预算和需求估计的中位数分享 CPU。可用物理内存与剩余提交额度取较小值，低于 5 GiB 时收紧 CPU 预算。轻任务保留少量余量，重任务按需分享剩余配额。
- 大内存、GPU 和磁盘通过限制同类并发调度。单个任务的内存、显存和读写带宽仍需由工具的批量、并发或限速参数控制。不要把外部程序占用当成空闲资源。

## 查看调度

在 `$tact` 后、程序名前加 `--trace` 查看标准错误。等待和放行分别显示 `waiting` 和 `acquired`。运行中关注总预算 `pool`、任务数 `tasks`、本任务上限 `cap`、实际占用 `task` 和内存余量 `headroom`。仅在排查外部负载时按需查看 Argus。

## 安装和升级

共享运行目录为当前 Codex 主目录下的 `scripts`。在技能目录用 PowerShell 7 运行 [安装脚本](scripts/Install-Tact.ps1)。脚本用 Windows 自带的 64 位 .NET Framework 编译器构建 [源码](scripts/Tact.cs)。

- 直接调度普通 `.exe` 无需启动 PowerShell。`.cmd` 和 `.bat`（包括 `npm.cmd`）会调用 `pwsh.exe -CommandWithArgs`。确保当前环境能找到支持该参数的 `pwsh.exe`，推荐 7.5 及以上。只有 Windows PowerShell 5.1 时无法运行本安装脚本。
- 从旧版升级时，先等旧调度器的任务结束，再将各会话切换到 `Tact.exe`，避免同时使用两套独立资源池。
- 首次使用缺少 `Tact.exe` 或 `Tact.pool` 时运行 `& .\scripts\Install-Tact.ps1`。
- 更新技能中的调度器源码后，在没有本版本任务运行时执行 `& .\scripts\Install-Tact.ps1 -Update`。普通任务复用已安装的调度器。
