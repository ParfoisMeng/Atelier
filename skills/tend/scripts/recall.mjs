import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

const home = process.env.CODEX_HOME || join(homedir(), '.codex');
const [action, kind, title] = process.argv.slice(2);
const sources = ['memory', 'experience'];

function sections(name) {
  let text;
  try {
    text = readFileSync(join(home, 'tend', name + '.md'), 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT') return [];
    throw error;
  }
  return text.split(/^## /m).slice(1).map(part => {
    const [heading, ...lines] = part.trim().split(/\r?\n/);
    return { heading: heading.trim(), lines };
  });
}

const reviewAt = 800;
const limit = 1000;

async function startup(check) {
  const core = sections('memory').find(s => s.heading === '常用');
  const prefix = '井然个人偏好，仅供参考，当前要求优先。遇到设计取舍、复用经验或准备询问偏好时，先判断井然是否已有相关记录，只查会影响当前决定的内容。';
  const entries = new Map();
  for (const [i, line] of (core?.lines ?? []).entries()) {
    if (/^#/.test(line)) break;
    const item = line.trimEnd();
    if (/^- \S/.test(item) && !entries.has(item)) entries.set(item, i + 1);
  }
  if (!entries.size) {
    if (check) console.log('常用提示占 0 Token，无需载入。');
    return;
  }
  let context = [prefix, ...entries.keys()].join('\n');
  const skipped = [];
  let required;
  // UTF-8 bytes are an upper bound for byte-pair tokens. Short prompts need no tokenizer at startup.
  if (check || Buffer.byteLength(context) > limit) {
    const {encode} = await import('gpt-tokenizer/encoding/o200k_base');
    const count = text => encode(text, {disallowedSpecial: new Set()}).length;
    required = count(context);
    if (required > limit) {
      context = prefix;
      for (const [item, line] of entries) {
        const next = context + '\n' + item;
        if (count(next) <= limit) context = next;
        else skipped.push(line);
      }
    }
  }
  const warning = skipped.length
    ? `井然“常用”共需 ${required} Token，上限 ${limit}。标题下第 ${skipped.join('、')} 行未载入。请合并重复内容或把专项偏好移到对应场景。`
    : '';
  if (check) {
    if (warning) {
      console.error(warning);
      process.exitCode = 1;
    } else {
      const note = required >= reviewAt ? '已达整理阈值，请复核常驻范围。' : '';
      console.log(`常用提示占 ${required}/${limit} Token（o200k_base），无遗漏。${note}`);
    }
    return;
  }
  const result = {};
  if (warning) result.systemMessage = warning;
  if (context !== prefix) {
    result.hookSpecificOutput = {hookEventName: 'SessionStart', additionalContext: context};
  }
  if (warning || result.hookSpecificOutput) console.log(JSON.stringify(result));
}

if (action === 'start' || action === 'check') {
  await startup(action === 'check');
} else if (action === 'catalog' && (!kind || sources.includes(kind))) {
  for (const source of kind ? [kind] : sources) {
    for (const {heading, lines} of sections(source)) {
      if (source === 'memory' && heading === '常用') continue;
      const when = lines.find(line => line.startsWith('适用：'));
      console.log([source, heading, when?.slice(3)].filter(Boolean).join(' | '));
    }
  }
} else if (action === 'read' && sources.includes(kind) && title) {
  const found = sections(kind).filter(s => s.heading === title);
  if (found.length === 1) console.log(found[0].lines.join('\n').trim());
  else {
    console.error('请核对目录中的唯一标题。');
    process.exitCode = 1;
  }
} else {
  console.error('node recall.mjs start | check | catalog [memory|experience] | read <memory|experience> "<标题>"');
  process.exitCode = 1;
}
