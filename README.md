# Atelier · 琢磨

**把 AI 琢磨得更顺手。**

我平时用 AI，遇到不顺手的地方，就琢磨一下能不能换个做法。试过觉得好用的工具、提示词、工作流，还有些零散的心得，都陆续放在这里。

## Codex 技能

**言能达意，行有分寸，事皆井然。**

挑一个，把对应的两行话发给 Codex。第一行负责安装，第二行把主动使用的偏好写进全局指令。

### [Articulate · 达意](skills/articulate/SKILL.md)

**把心中所想，说到点上。**

你用自己的话描述问题，达意会主动点出贴切的专业说法，顺带解释它在这里有什么用。要和别人沟通时，还能把原意整理成能直接发出去的文字。

> **你说**　新版本先给 5% 的用户用，看看有没有问题，再慢慢放开。帮我写进上线方案。
>
> **写进方案**　本次采用**灰度发布**。先向 5% 的用户开放新版本，确认运行正常后，再分批扩大开放范围。

```text
请帮我安装个人技能 https://github.com/ParfoisMeng/Atelier/tree/main/skills/articulate
请在全局 AGENTS.md 中合并这条偏好，保留其他内容。当我的描述有贴切的专业说法时，主动使用 articulate，用一句白话解释它和当前问题的关系，然后继续原任务。
```

### [Tact · 分寸](skills/tact/SKILL.md)

**让 AI 干活，也懂点分寸。**

分寸让多个 Codex 会话共用一个本机调度器。它根据电脑当前的负载调整各项任务能用的 CPU 份额，让同类重任务排队，给你手头的操作留出余量。

> **你在做的事**　一个会话正在用显卡渲染视频，另一个会话又要渲染一批动画，同时还有一组代码测试要跑。
>
> **分寸怎么安排**　两个渲染任务都标记为 `--gpu`，第二个等第一个释放显卡名额。只用 CPU 的测试可以先跑，和正在渲染的任务共享 CPU 预算。

大内存和磁盘读写密集的任务也能分别排队。调度范围限于通过 Tact 启动的任务，单个任务的内存、显存和读写带宽仍由相应工具控制。

```text
请安装 Windows 个人技能 https://github.com/ParfoisMeng/Atelier/tree/main/skills/tact 并按技能说明安装 Tact.exe，用一条轻量命令验证。
请在全局 AGENTS.md 中合并这条偏好，保留其他内容。在 Windows 上启动本地重任务前，主动使用 tact。
```

**适用环境**　Windows x64。[安装脚本](skills/tact/scripts/Install-Tact.ps1) 用 PowerShell 7 和 64 位 .NET Framework 编译器构建 [Tact.exe](skills/tact/scripts/Tact.cs)。直接调度普通 `.exe` 无需 PowerShell。运行 `npm.cmd` 等批处理时，启动环境需要能找到支持 [`-CommandWithArgs`](https://learn.microsoft.com/zh-cn/powershell/module/microsoft.powershell.core/about/about_pwsh?view=powershell-7.6) 的 `pwsh.exe`，推荐 7.5 或更高版本。

### [Tend · 井然](skills/tend/SKILL.md)

**让日常积累，自有条理。**

井然帮你在换对话后接着做事，也帮你把做过的事用到下一次。它随工作更新进度、资料入口和长期偏好，分清哪些做法可以沿用、哪些要求只管这一次。

> **周四**　“以后周报都按项目分组。这周先写延期风险。开发进度用刚发的修订表，测试数据明天补。”
>
> **周五，换个对话**　“测试数据来了，接着写吧。”井然从项目记录找到开发进度的修订表，补上测试结果，先写延期风险，再按项目分组。
>
> **下周**　“写这周的周报。”仍按项目分组，用本周的进度和测试数据。上周的数字和临时排序留在上周。

跨对话接续需要一个能保存、下次也能读到的记录入口。井然优先沿用现有项目文档和个人偏好，无需另外维护一套台账。

```text
请帮我安装个人技能 https://github.com/ParfoisMeng/Atelier/tree/main/skills/tend
请把已安装的 tend 目录里 instructions.md 的内容合并到实际生效的全局 AGENTS.md，已有同义规则就地更新，保留其他内容和工作区约定。
```

---

[MIT 许可证](LICENSE)
