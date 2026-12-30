import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, writeFileSync, unlinkSync, rmdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';

const script = fileURLToPath(new URL('../skills/tend/scripts/recall.mjs', import.meta.url));
function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), 'tend-'));
  const dir = join(home, 'tend');
  mkdirSync(dir);
  const files = new Set();
  t.after(() => {
    for (const file of files) unlinkSync(file);
    rmdirSync(dir);
    rmdirSync(home);
  });
  function save(kind, md) {
    const file = join(dir, kind + '.md');
    writeFileSync(file, md);
    files.add(file);
  }
  function invoke(...args) {
    return spawnSync(process.execPath, [script, ...args], {
      env: {...process.env, CODEX_HOME:home}, encoding:'utf8', windowsHide:true
    });
  }
  function run(...args) {
    const r = invoke(...args);
    assert.equal(r.status, 0, r.stderr);
    return r.stdout.trim();
  }
  return {save, run, invoke};
}

test('无资料时静默，待核实的内容不进入目录和会话', t => {
  const {save, run} = fixture(t);
  save('observations', '## 常用\n- 未确认');
  assert.equal(run('start'), '');
  assert.equal(run('catalog'), '');
});

test('常用偏好可以超过旧字节限制，重复内容和专项说明不进启动提示', t => {
  const {save, run} = fixture(t);
  const long = '- ' + '完整保留会影响判断的前提和例外。'.repeat(22);
  save('memory', '# 个人\r\n## 常用\r\n- 先看结论\r\n' + long + '\r\n- 先看结论\r\n- 引用原文\r\n### 旅行\r\n- 限本地');
  save('experience', '## 换表\n适用：复用表格\n比对旧数据\n## 相册\n适用：影集\n四面留白');
  const output = JSON.parse(run('start')).hookSpecificOutput;
  assert.equal(output.hookEventName, 'SessionStart');
  assert.ok(Buffer.byteLength(output.additionalContext) > 1000);
  assert.deepEqual(output.additionalContext.split('\n').slice(1), ['- 先看结论', long, '- 引用原文']);
});

test('目录隐藏正文，按唯一标题只读对应段', t => {
  const {save, run} = fixture(t);
  save('memory', '## 旅行\n适用：出行\n- 限本地');
  save('experience', '## 换表\n适用：复用表格\n比对旧数据\n## 相册\n适用：影集\n四面留白');
  assert.equal(run('catalog'), 'memory | 旅行 | 出行\nexperience | 换表 | 复用表格\nexperience | 相册 | 影集');
  assert.equal(run('catalog', 'memory'), 'memory | 旅行 | 出行');
  assert.equal(run('catalog', 'experience'), 'experience | 换表 | 复用表格\nexperience | 相册 | 影集');
  assert.equal(run('read','experience','相册'), '适用：影集\n四面留白');
});

test('只在有常用偏好时提醒按需查阅，当前要求优先', t => {
  const {save, run} = fixture(t);
  save('memory', '## 会议\n适用：会后\n- 发布纪要');
  assert.equal(run('start'), '');
  save('memory', '## 常用\n- 先给结论');
  const [intro, ...body] = JSON.parse(run('start')).hookSpecificOutput.additionalContext.split('\n');
  assert.match(intro, /当前要求优先.*取舍.*复用经验.*询问偏好.*只查会影响当前决定/);
  assert.deepEqual(body, ['- 先给结论']);
});

// Measure the fixed part including the startup reminder. Each " x" adds one token.
function samples(save, run) {
  const base = '## 常用\n- 起始\n- 末尾';
  save('memory', base);
  const fixed = Number(run('check').match(/(\d+)\/1000/)[1]);
  return n => base + ' x'.repeat(n - fixed);
}

test('800 Token 起仅在维护时提示整理，启动仍完整载入', t => {
  const {save, run} = fixture(t);
  const sample = samples(save, run);
  save('memory', sample(799));
  assert.match(run('check'), /799\/1000/);
  assert.doesNotMatch(run('check'), /整理/);
  save('memory', sample(800));
  assert.match(run('check'), /800\/1000.*整理/);
  const result = JSON.parse(run('start'));
  assert.equal(result.systemMessage, undefined);
  assert.ok(result.hookSpecificOutput.additionalContext.endsWith(sample(800).slice(5)));
});

test('1000 Token 完整保留，超出一个时明确提示未载入的整条', t => {
  const {save, run, invoke} = fixture(t);
  const sample = samples(save, run);
  save('memory', sample(1000));
  assert.match(run('check'), /1000\/1000/);
  const atLimit = JSON.parse(run('start'));
  assert.equal(atLimit.systemMessage, undefined);
  assert.ok(atLimit.hookSpecificOutput.additionalContext.endsWith(sample(1000).slice(5)));
  save('memory', sample(1001));
  const check = invoke('check');
  assert.equal(check.status, 1);
  const over = JSON.parse(run('start'));
  assert.equal(check.stderr.trim(), over.systemMessage);
  assert.match(over.systemMessage, /1001.*第 2 行/);
  assert.match(over.hookSpecificOutput.additionalContext, /起始/);
  assert.doesNotMatch(JSON.stringify(over), /末尾/);
});

test('唯一一条超限也能提示，精简后清除提示', t => {
  const {save, run, invoke} = fixture(t);
  save('memory', '## 常用\n\n- ' + '超长内容'.repeat(600));
  const skipped = JSON.parse(run('start'));
  assert.equal(skipped.hookSpecificOutput, undefined);
  assert.match(skipped.systemMessage, /第 2 行/);
  assert.doesNotMatch(skipped.systemMessage, /超长内容/);
  assert.equal(invoke('check').status, 1);
  save('memory', '## 常用\n- 简明要求\n## 评审\n适用：设计评审\n' + '具体要求'.repeat(40));
  assert.match(run('check'), /无遗漏/);
  const result = JSON.parse(run('start'));
  assert.equal(result.systemMessage, undefined);
  assert.match(result.hookSpecificOutput.additionalContext, /简明要求/);
  assert.doesNotMatch(result.hookSpecificOutput.additionalContext, /具体要求/);
});

test('更正和撤销后不沿用旧内容', t => {
  const {save, run} = fixture(t);
  save('memory', '## 常用\n- 先看结论');
  assert.match(run('start'), /先看结论/);
  save('memory', '## 常用\n- 改用图示');
  const out = run('start');
  assert.match(out, /改用图示/);
  assert.doesNotMatch(out, /先看结论/);
  save('memory', '# 个人记忆\n');
  assert.equal(run('start'), '');
});
