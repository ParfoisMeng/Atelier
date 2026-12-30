# Method · 章法的来源与许可

[章法](method.md)按做事的阶段编排。根据实际使用编写的部分包括从例子查全同类问题、比较方案净收益、按反馈调整幅度、受阻时继续做完其余工作，以及按实际用法验收成品。下表列出采用的原文和译文。

| 来源 | 采用的内容 |
| --- | --- |
| [HERO Anti-OverDefense](https://github.com/wanshuiyin/HERO-Anti-OverDefense/blob/main/RULES.md#the-block) | 中文完整安装段，按主题重排。保留适用范围、九条规则、正反例和判断标准。 |
| [Ponytail](https://github.com/DietrichGebert/ponytail/blob/main/skills/ponytail/SKILL.md#the-smallest-complete-change) | 译自复用顺序、完整改动、移动代码时保留校验和不可省略的保障。 |
| [Karpathy Skills](https://github.com/multica-ai/andrej-karpathy-skills/blob/main/CLAUDE.md#3-surgical-changes) | 译自改动范围与无用代码的处理原则。 |
| [OpenAI Codex](https://github.com/openai/codex/blob/main/codex-rs/core/gpt_5_2_prompt.md#autonomy-and-persistence) | 节译自主执行与完整交付，补充“明确交办后”的适用条件。 |
| [OpenAI GPT-5.3-Codex 提示词](https://developers.openai.com/api/docs/guides/latest-model?model=gpt-5.3-codex#recommended-starter-prompt) | 将覆盖并打通相关环节的要求从应用扩展到各类交付物，限于交办范围。 |
| [Waza · Think](https://github.com/tw93/Waza/blob/main/skills/think/SKILL.md#research--proposal) 与 [Agent Skills · Assumption Audit](https://github.com/addyosmani/agent-skills/blob/main/skills/idea-refine/refinement-criteria.md#assumption-audit) | 合并翻译关键假设及其失效后果、三类假设的处理时机，限于关键前提未明时。 |
| [PUA](https://github.com/tanweai/pua/blob/main/skills/pua/SKILL.md#L18-L21) | 原句摘录。能做完就继续，守住交办范围。仅在有新失败信号、实际改动或要求尚未覆盖时追加检查。 |
| [OpenAI Codex Goals](https://github.com/openai/codex/blob/main/codex-rs/ext/goal/templates/goals/continuation.md#L18-L38) | 节译执行进展与完成判断。重述现状和计划不算执行进展，按原目标和对应证据判断是否完成。讨论或只交付方案时按用户要求执行。 |
| [gstack · Attack the Premise](https://github.com/garrytan/gstack/blob/main/ETHOS.md#5-attack-the-premise) 与 [Waza · Hunt](https://github.com/tw93/Waza/blob/main/skills/hunt/SKILL.md#L43) | 合并节译同一前提下两次修正仍未通过同一验收时的判断，以及如何用一次针对性检查推翻假设。本地限定为现有依据不足且结果会改变做法时才检查。已有反证时直接换思路。 |
| [OpenAI · Playwright Interactive](https://github.com/openai/skills/blob/main/skills/.curated/playwright-interactive/SKILL.md#L50) | 节译关键视觉要求的验收方法。将主观要求落实到可观察的成品特征。 |

交付时展示变化、提供前后证据和说明可逆性的做法参考 [Matt Pocock Skills](https://github.com/mattpocock/skills/tree/558baad362af1352fb24c7998d758ba15ed8d581/skills) 的 `pr`，其中用简图说明变化的做法源自 Dex Horthy 的 [show-me](https://github.com/humanlayer/skills/blob/main/plugins/show-me/skills/show-me/SKILL.md)。

复杂问题主动考虑其他解释、用户要求反思时重审前提和遗漏，以及通用需求先评估成熟方案、复用条件和维护成本，均为本地补充。

## 第三方许可

HERO、Ponytail、Waza、Agent Skills 和 gstack 的版权声明及 MIT 许可如下。[Karpathy Skills 的项目说明](https://github.com/multica-ai/andrej-karpathy-skills#license)和 [PUA 技能声明](https://github.com/tanweai/pua/blob/main/skills/pua/SKILL.md#L4)也标明采用 MIT 许可。

```text
MIT License

Copyright (c) 2026 Ruofeng Yang
Copyright (c) 2026 DietrichGebert
Copyright (c) 2026 Tw93
Copyright (c) 2025 Addy Osmani
Copyright (c) 2026 Garry Tan

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

OpenAI Codex © 2025 OpenAI · [Apache License 2.0](Apache-2.0.txt)。本项目选取了部分提示词，翻译为中文并调整了适用范围。

Playwright Interactive 的[许可文件](https://github.com/openai/skills/blob/main/skills/.curated/playwright-interactive/LICENSE.txt)载明 Copyright (c) Microsoft Corporation. · [Apache License 2.0](Apache-2.0.txt)。本项目节译了其中的视觉验收要求。
