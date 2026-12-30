import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdirSync, readdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, relative, sep } from 'node:path';
import { createInterface } from 'node:readline';

async function listSkills(checkConfig) {
  const server = spawn('codex', ['app-server'], {
    windowsHide: true, stdio: ['pipe', 'pipe', 'ignore']
  });
  const lines = createInterface({ input: server.stdout });
  const send = message => server.stdin.write(JSON.stringify(message) + '\n');
  let failure, entry;
  const stop = error => { failure = error; lines.close(); };
  server.on('error', stop);
  server.stdin.on('error', stop);
  const timer = setTimeout(() => stop(new Error('Codex 查询超时')), 15000);
  try {
    send({ method: 'initialize', id: 1, params: {
      clientInfo: { name: 'tend', title: 'Tend', version: '1' }
    }});
    for await (const line of lines) {
      const { id, error, result } = JSON.parse(line);
      if (error) throw new Error(error.message);
      if (id === 1) {
        send({ method: 'initialized' });
        send({ method: 'skills/list', id: 2, params: { cwds: [process.cwd()] } });
      }
      if (id === 2) {
        entry = result.data[0];
        if (!checkConfig) return entry;
        // skills/list can still mark a project-disabled skill as enabled.
        send({ method: 'config/read', id: 3, params: { cwd, includeLayers: false } });
      }
      if (id === 3) {
        const disabled = (result.config?.skills?.config ?? []).filter(s => s.enabled === false && s.path);
        entry.skills = entry.skills.filter(s =>
          !s.path || !disabled.some(d => relative(d.path, s.path) === ''));
        return entry;
      }
    }
    throw failure ?? new Error('Codex 未返回技能目录');
  } finally {
    clearTimeout(timer);
    lines.close();
    server.stdin.end();
    server.kill();
  }
}

// skills/list exposes enabled, not the implicit invocation policy.
function manualOnly(skill) {
  if (skill.policy?.allowImplicitInvocation === false) return true;
  if (!skill.path) return false;
  try {
    const yaml = readFileSync(join(dirname(skill.path), 'agents', 'openai.yaml'), 'utf8');
    return /^\s*allow_implicit_invocation\s*:\s*false\b/im.test(yaml);
  } catch (error) {
    if (error.code === 'ENOENT') return false;
    throw error;
  }
}

const home = process.env.CODEX_HOME || join(homedir(), '.codex');
const cwd = process.cwd();
function hasLocalSkills(path) {
  return statSync(path, { throwIfNoEntry: false })?.isDirectory() &&
    readdirSync(path).some(name => !name.startsWith('.'));
}

// Check local inputs before every lookup, including when the global cache is warm.
// A nested repository must not inherit a parent repository's cached skills.
function projectScope() {
  let repo, root, checkConfig = false;
  for (let p = cwd; ; p = dirname(p)) {
    const codex = join(p, '.codex');
    const config = codex !== home && modified(join(codex, 'config.toml'));
    if (config) checkConfig = true;
    if (!root) {
      if (!repo && modified(join(p, '.git'))) repo = p;
      if (config || (codex !== home && hasLocalSkills(join(codex, 'skills'))) ||
          (p !== homedir() && hasLocalSkills(join(p, '.agents', 'skills')))) {
        root = repo || p;
      }
    }
    if (p === dirname(p)) break;
  }
  return { root, checkConfig };
}

// Watch catalog inputs only. No skill bodies or configuration contents in the cache.
function sources(skills, root) {
  const plugins = join(home, 'plugins', 'cache');
  const roots = new Set([join(home, 'skills'), join(home, 'skills', '.system'),
    join(homedir(), '.agents', 'skills')]);
  const paths = new Set([join(home, 'config.toml'), plugins]);
  for (let p = root; p; p = dirname(p)) {
    paths.add(join(p, '.codex', 'config.toml'));
    roots.add(join(p, '.agents', 'skills'));
    roots.add(join(p, '.codex', 'skills'));
    if (dirname(p) === p) break;
  }
  for (const { path } of skills) {
    if (!path) continue;
    const dir = dirname(path);
    paths.add(dirname(dir));
    paths.add(path);
    paths.add(join(dir, 'agents', 'openai.yaml'));
    if (path.startsWith(plugins + sep)) {
      const [market, plugin, version] = relative(plugins, path).split(sep);
      paths.add(join(plugins, market, plugin));
      const base = join(plugins, market, plugin, version);
      paths.add(join(base, '.codex-plugin', 'plugin.json'));
      roots.add(join(base, 'skills'));
    }
  }
  // A package may be added by restoring SKILL.md inside an existing folder.
  // Visit grouping directories only on refresh and stop at each package.
  for (const root of roots) {
    paths.add(root);
    if (!statSync(root, { throwIfNoEntry: false })?.isDirectory()) continue;
    for (const item of readdirSync(root, { withFileTypes: true })) {
      if (!item.isDirectory() || item.name.startsWith('.') || item.name === 'node_modules') continue;
      const dir = join(root, item.name);
      const file = join(dir, 'SKILL.md');
      if (paths.has(file)) continue;
      paths.add(file);
      if (!statSync(file, { throwIfNoEntry: false })) roots.add(dir);
    }
  }
  return [...paths].map(path => [path, modified(path)]);
}

function modified(path) {
  const s = statSync(path, { throwIfNoEntry: false });
  return s ? s.mtimeMs + '/' + s.ctimeMs + '/' + s.size : null;
}

async function catalog(refresh) {
  const { root, checkConfig } = projectScope();
  const key = root ? createHash('sha256').update(root).digest('hex') : 'global';
  const cacheFile = join(home, 'cache', 'tend', key + '.json');
  if (!refresh) {
    try {
      const cached = JSON.parse(readFileSync(cacheFile, 'utf8'));
      if (cached.scope === (root || key) && Array.isArray(cached.skills) &&
          cached.sources?.length && cached.sources.every(([path, stamp]) => modified(path) === stamp)) {
        return cached.skills;
      }
    } catch {
      // A missing or unreadable cache is never authoritative.
    }
  }

  const entry = await listSkills(checkConfig);
  const skills = entry.skills.filter(s => s.enabled && s.name !== 'tend')
    .map(s => ({
      name: s.name, path: s.path, description: s.description, manual: manualOnly(s),
      interface: { displayName: s.interface?.displayName, shortDescription: s.interface?.shortDescription }
    }));
  if (entry.errors?.length) {
    console.error('部分技能未能加载，结果可能不完整，未缓存。');
    return skills;
  }
  try {
    if (!root && entry.skills.some(s => s.scope === 'repo')) return skills;
    const data = JSON.stringify({ scope: root || key, skills, sources: sources(skills, root) });
    mkdirSync(dirname(cacheFile), { recursive: true });
    const tmp = cacheFile + '.' + process.pid + '.tmp';
    writeFileSync(tmp, data, { mode: 0o600 });
    renameSync(tmp, cacheFile);
  } catch (error) {
    console.error('本次使用实时目录，缓存未写入。' + error.message);
  }
  return skills;
}

// Translate common task concepts locally. No skill names or installed inventory.
const concepts = [
  [/流程|自动化|automation|workflow/, 'workflow'],
  [/拆分|分解|任务清单|breakdown|decompos|subtask/, 'tickets'],
  [/重构|架构|模块边界|refactor/, 'architecture'],
  [/复盘|回顾|postmortem/, 'retrospective'],
  [/排障|排查|故障|调试|debug/, 'diagnos'],
  [/问卷|调研表/, 'questionnaire'],
  [/原型|概念验证/, 'prototype'],
  [/评审|审查|审阅/, 'review'],
];
const limit = 4;
const args = process.argv.slice(2);
const terms = args.filter(arg => arg !== '--refresh').map(s => s.trim().toLowerCase()).filter(Boolean);
const synonyms = concepts.filter(([pattern]) => terms.some(term => pattern.test(term)))
  .map(([, term]) => term);
if (!terms.length) {
  console.error('node skills.mjs [--refresh] <任务关键词> [同义词…]');
  process.exitCode = 1;
} else {
  try {
    const skills = await catalog(args.includes('--refresh'));
    const groups = [...new Set([...terms, ...synonyms])].map(term => {
      const hits = [];
      for (const skill of skills) {
        const name = skill.name.toLowerCase();
        const label = [skill.interface?.displayName, skill.interface?.shortDescription].join(' ').toLowerCase();
        const description = (skill.description || '').toLowerCase();
        const rank = name === term ? 4 : label.includes(term) ? 3 :
          name.includes(term) ? 2 : description.includes(term) ? 1 : 0;
        if (rank) hits.push({ skill, rank });
      }
      return hits.sort((a, b) => b.rank - a.rank);
    });
    // Prefer exact and short-label matches when the first round exceeds the cap.
    groups.sort((a, b) => (b[0]?.rank ?? 0) - (a[0]?.rank ?? 0));
    // Interleave terms so one broad match cannot crowd out more specific ones.
    const matches = new Set();
    for (let i = 0; groups.some(group => i < group.length) && matches.size < limit; i++) {
      for (const group of groups) {
        if (group[i]) matches.add(group[i].skill);
        if (matches.size === limit) break;
      }
    }
    for (const skill of matches) {
      const mode = skill.manual ? '需点名' : '核对会话清单';
      const summary = skill.interface?.shortDescription || skill.description || '';
      console.log([skill.name, mode, summary.replace(/\s+/g, ' ').slice(0, 88)].join(' | '));
    }
    if (!matches.size) console.log('未匹配到已启用的技能。');
  } catch (error) {
    console.error('未能查询 Codex 技能目录。' + error.message);
    process.exitCode = 1;
  }
}
