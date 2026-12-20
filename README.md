# Atelier · 琢磨

**把 AI 琢磨得更顺手。**

我平时用 AI，遇到不顺手的地方，就琢磨一下能不能换个做法。试过觉得好用的工具、提示词、工作流，还有些零散的心得，都陆续放在这里。

## Codex 技能

**言能达意，行有分寸，事皆井然。**

挑一个，把对应的两行话发给 Codex。第一行安装技能，第二行让它在合适的时候主动使用。只想按需调用，发第一行就行。

### [Articulate · 达意](skills/articulate/SKILL.md)

**把心中所想，说到点上。**

有时知道自己想做什么，却不知道专业上叫什么。Articulate 会点出这个概念，用一句白话解释它和眼前这件事的关系。也可以让它把口头需求整理成能直接发给同事的话。

> **你问**　需求改了一句，怎么知道哪些测试用例也得改？  
> **Codex**　这叫**变更影响分析**。先找出关联用例，再看哪些用例的操作步骤或预期结果会跟着变。

```text
请帮我安装个人技能 https://github.com/ParfoisMeng/Atelier/tree/main/skills/articulate
请在全局 AGENTS.md 中补充以下偏好并保留原有内容。当我的描述有贴切的专业说法时，请主动使用 articulate，用一句白话解释它和当前问题的关系，然后继续原任务。
```

### [Tact · 分寸](skills/tact/SKILL.md)

**让 AI 干活，也懂点分寸。**

在 Windows 上开几个 Codex 会话同时跑构建、测试或渲染，电脑容易卡。Tact 会用本机调度器 LocalTask 启动任务，按机器负载分配 CPU，让标记为同一类重负载的任务排队。

比如，两个会话都要用 GPU 渲染，后一个会等前一个释放 GPU 名额。大内存和磁盘读写密集型任务也可以这样安排。单个任务能用多少内存、显存和读写带宽，仍由各自的工具控制。

```text
请安装这个 Windows 个人技能，并按技能说明用 PowerShell 7 安装 LocalTask，运行一条轻量命令验证。技能地址 https://github.com/ParfoisMeng/Atelier/tree/main/skills/tact
请在全局 AGENTS.md 中补充以下偏好并保留原有内容。在 Windows 上启动本地重任务前，请主动使用 tact。
```

**适用环境**　Windows x64、PowerShell 7 和 64 位 .NET Framework 编译器。[安装脚本](skills/tact/scripts/Install-LocalTask.ps1) 在本机编译 [LocalTask 源码](skills/tact/scripts/LocalTask.cs)，将调度器放到 Codex 主目录的 `scripts` 下。

### [Tend · 井然](skills/tend/SKILL.md)

**让日常积累，自有条理。**

> “照上次的样子给乙做一份，这次只要合计。以后给客户的明细都按月份分组。”

Tend 沿用上次的算法和版式，用乙的数据算合计。下次给丙做明细，它会记得按月分组。乙的数字和“只要合计”都留在乙那一单。

中途换了底表，井然会在可写的事项记录里更新进度和材料入口。换个对话，只要还能读到这条记录，就知道该从哪份表接着做。

```text
请帮我安装个人技能 https://github.com/ParfoisMeng/Atelier/tree/main/skills/tend
请把已安装的 tend 目录里 instructions.md 的内容合并到实际生效的全局 AGENTS.md，已有同义规则就地更新，保留其他内容和工作区约定。
```

---

[MIT 许可证](LICENSE)
