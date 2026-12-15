// Async context builder for DeepSeek Harness: injects Scratch workflow rules,
// `notes memory rules`, global memory index (with offline cache), expired memory
// reminders, and workspace project-wiki orientation.

import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

const MAX_PROJECT_WIKI_LINES = 20;
const MAX_PROJECT_WIKI_CHARS = 1500;
const DEFAULT_TIMEOUT_MS = 3000;
const DEFAULT_MAX_CHARS = 8000;

export const WORKFLOW_RULES = `# Project wiki & Notes vault (Scratch)
- Each project has two wikis: the internal wiki in the Scratch notes vault (under \`Projects/\`, for plans, discussions, decisions, and current focus) and the official repo docs (\`wiki/\` or \`docs/\`, for how it works now).
- For project work, load the \`project-wiki\` skill and read both indexes before starting; update them as work finishes.
- Whenever asked to note, plan, file, find, or change anything in notes, tasks, day notes, or databases, load the \`vault\` skill.
- Global agent memory lives in Scratch via \`memory_*\` tools (never local files) — load the \`memory\` skill when saving, updating, or recalling memories.
- When auditing stale plans, expired memories, or drifted repo docs, load the \`wiki-hygiene\` skill.`;

function resolveNotesConfigPath(env = process.env) {
  if (env.APPDATA) {
    return path.join(env.APPDATA, 'notes', 'config.toml');
  }
  const xdgConfig = env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config');
  return path.join(xdgConfig, 'notes', 'config.toml');
}

function resolveCacheDir(env = process.env) {
  if (env.LOCALAPPDATA) {
    return path.join(env.LOCALAPPDATA, 'notes', 'memory-index');
  }
  const xdgCache = env.XDG_CACHE_HOME || path.join(os.homedir(), '.cache');
  return path.join(xdgCache, 'notes', 'memory-index');
}

export function parseConfiguredHub(configPath) {
  try {
    if (!fs.existsSync(configPath)) return '';
    const content = fs.readFileSync(configPath, 'utf8');
    const doubleHub = /^\s*hub\s*=\s*"([^"\\]*)"\s*(#.*)?$/;
    const singleHub = /^\s*hub\s*=\s*'([^']*)'\s*(#.*)?$/;
    const doubleToken = /^\s*token\s*=\s*"[^"\\]*"\s*(#.*)?$/;
    const singleToken = /^\s*token\s*=\s*'[^']*'\s*(#.*)?$/;
    const ignored = /^\s*(#.*)?$/;

    let configuredHub = '';
    let hubSeen = false;
    for (const rawLine of content.split(/\r?\n/)) {
      if (/^\s*\[/.test(rawLine)) break;
      if (/^\s*hub\s*=/.test(rawLine)) {
        if (hubSeen) return '';
        hubSeen = true;
        const m = rawLine.match(doubleHub) || rawLine.match(singleHub);
        if (!m) return '';
        configuredHub = m[1];
      } else if (!ignored.test(rawLine) && !doubleToken.test(rawLine) && !singleToken.test(rawLine)) {
        return '';
      }
    }
    return configuredHub;
  } catch {
    return '';
  }
}

export function findExecutableOnPath(cmd, env = process.env) {
  const pathEnv = env.PATH || '';
  const dirs = pathEnv.split(path.delimiter).filter(Boolean);
  const isWin = process.platform === 'win32';
  const exts = isWin
    ? (env.PATHEXT || '.EXE;.CMD;.BAT;.COM')
        .split(';')
        .filter(Boolean)
    : [''];

  for (const dir of dirs) {
    if (isWin) {
      const hasExt = path.extname(cmd) !== '';
      const candidates = hasExt ? [path.join(dir, cmd)] : exts.map((ext) => path.join(dir, cmd + ext.toLowerCase()));
      const candidatesOrig = hasExt ? [] : exts.map((ext) => path.join(dir, cmd + ext));
      for (const full of [...candidatesOrig, ...candidates]) {
        try {
          if (fs.existsSync(full) && fs.statSync(full).isFile()) return full;
        } catch {
          // ignore
        }
      }
    } else {
      const full = path.join(dir, cmd);
      try {
        fs.accessSync(full, fs.constants.X_OK);
        if (fs.statSync(full).isFile()) return full;
      } catch {
        // ignore
      }
    }
  }
  return null;
}

async function runCommand(binPath, args, { cwd, env, timeoutMs = DEFAULT_TIMEOUT_MS, signal } = {}) {
  try {
    const isWinCmd = process.platform === 'win32' && /\.(cmd|bat)$/i.test(binPath);
    const execOpts = {
      cwd,
      env,
      timeout: timeoutMs,
      encoding: 'utf8',
      windowsHide: true,
      maxBuffer: 1024 * 1024,
      ...(signal ? { signal } : {}),
    };
    if (isWinCmd) {
      const comspec =
        env?.COMSPEC ||
        env?.ComSpec ||
        process.env.COMSPEC ||
        process.env.ComSpec ||
        path.join(env?.SystemRoot || process.env.SystemRoot || 'C:\\Windows', 'System32', 'cmd.exe');
      const { stdout } = await execFileAsync(comspec, ['/d', '/c', binPath, ...args], execOpts);
      return { ok: true, stdout };
    }
    const { stdout } = await execFileAsync(binPath, args, execOpts);
    return { ok: true, stdout };
  } catch {
    return { ok: false, stdout: '' };
  }
}

export function findExpiredMemories(indexText, todayUtc = new Date().toISOString().slice(0, 10)) {
  const expired = [];
  for (const line of indexText.split(/\r?\n/)) {
    const m = line.match(/until[-_\s](\d{4}-\d{2}-\d{2})/i);
    if (!m) continue;
    const expDate = m[1];
    if (expDate < todayUtc) {
      const trimmed = line.replace(/^-\s*/, '');
      const memPath = trimmed.split(/\s+—\s+|\s+/)[0];
      if (memPath) expired.push({ path: memPath, date: expDate });
    }
  }
  return expired;
}

export function normalizeGitRemote(url) {
  if (!url) return '';
  const clean = url.trim().replace(/\/+$/, '').replace(/\.git$/i, '');
  let m = clean.match(/^[A-Za-z0-9+.-]+:\/\/[^/]+\/(.+)$/);
  if (m) return m[1];
  m = clean.match(/^[^@\s]+@[^:\s]+:(.+)$/);
  if (m) return m[1];
  return '';
}

function findFirstProjectRow(searchOut) {
  for (const line of searchOut.split(/\r?\n/)) {
    const m = line.match(/^-\s+\*\*(.+?)\*\*\s+`([A-Za-z0-9]+)`\s+·\s+in\s+Projects(?:\s|\[|$)/);
    if (m) return { title: m[1], id: m[2] };
  }
  return null;
}

function detectRepoDocs(workspaceDir) {
  const checks = [
    ['wiki/index.md', path.join(workspaceDir, 'wiki', 'index.md'), false],
    ['wiki/', path.join(workspaceDir, 'wiki'), true],
    ['docs/index.md', path.join(workspaceDir, 'docs', 'index.md'), false],
    ['docs/', path.join(workspaceDir, 'docs'), true],
  ];
  for (const [label, full, isDir] of checks) {
    try {
      const st = fs.statSync(full);
      if (isDir ? st.isDirectory() : st.isFile()) return label;
    } catch {
      // ignore
    }
  }
  return '';
}

function isProjectWorkspace(workspaceDir) {
  const markers = ['.git', 'package.json', 'Cargo.toml', 'pubspec.yaml', 'pyproject.toml', 'wiki', 'docs'];
  return markers.some((m) => {
    try {
      return fs.existsSync(path.join(workspaceDir, m));
    } catch {
      return false;
    }
  });
}

export async function buildProjectWikiDigest(notesBin, workspaceDir, env, { timeoutMs = DEFAULT_TIMEOUT_MS, signal } = {}) {
  if (!workspaceDir || !isProjectWorkspace(workspaceDir)) return '';

  const repoDocs = detectRepoDocs(workspaceDir);
  const dirName = path.basename(workspaceDir);
  let match = null;

  const gitBin = findExecutableOnPath('git', env);
  if (gitBin) {
    const gitRes = await runCommand(gitBin, ['remote', 'get-url', 'origin'], {
      cwd: workspaceDir,
      env,
      timeoutMs: Math.min(timeoutMs, 1500),
      signal,
    });
    if (gitRes.ok) {
      const slug = normalizeGitRemote(gitRes.stdout);
      if (slug) {
        const res = await runCommand(notesBin, ['search', `in:Projects/* "Git remote":${slug}`], { env, timeoutMs, signal });
        if (res.ok) match = findFirstProjectRow(res.stdout);
      }
    }
  }

  if (!match && dirName) {
    const res = await runCommand(notesBin, ['search', `in:Projects/* "Repo path":${dirName}`], { env, timeoutMs, signal });
    if (res.ok) match = findFirstProjectRow(res.stdout);
  }

  if (!match && dirName) {
    const res = await runCommand(notesBin, ['search', `in:Projects/* title:${dirName}`], { env, timeoutMs, signal });
    if (res.ok) match = findFirstProjectRow(res.stdout);
  }

  if (!match) {
    return repoDocs
      ? `# Project wiki\nRepo docs: \`${repoDocs}\` (no matching Projects row in vault)`
      : '';
  }

  let focus = '';
  const readRes = await runCommand(notesBin, ['read', match.id], { env, timeoutMs, signal });
  if (readRes.ok) {
    let afterSep = false;
    for (const line of readRes.stdout.split(/\r?\n/)) {
      if (line.trim() === '---') {
        afterSep = true;
        continue;
      }
      if (!afterSep || !line.trim()) continue;
      if (line.startsWith('**Current focus')) {
        focus = line.trim();
        break;
      }
      if (!focus) focus = line.trim();
    }
    if (focus.length > 240) focus = focus.slice(0, 237) + '...';
  }

  const plans = [];
  const plansRes = await runCommand(
    notesBin,
    ['search', `in:[[${match.id}]] title:"Plan:" status:approved,building,none`],
    { env, timeoutMs, signal }
  );
  if (plansRes.ok) {
    for (const line of plansRes.stdout.split(/\r?\n/)) {
      const m = line.match(/^-\s+\*\*(Plan:[^*]+)\*\*/);
      if (!m) continue;
      const statusMatch = line.match(/Status:\s*([a-zA-Z0-9_-]+)/);
      plans.push(`- ${m[1]} (${statusMatch ? statusMatch[1] : 'none'})`);
      if (plans.length >= 8) break;
    }
  }

  const lines = [
    `# Project wiki (${match.title})`,
    `Vault index: \`${match.title}\` · id \`${match.id}\``,
  ];
  if (repoDocs) lines.push(`Repo docs: \`${repoDocs}\``);
  if (focus) lines.push(focus);
  if (plans.length > 0) {
    lines.push('Open/unstatused plans:');
    lines.push(...plans);
  }

  let block = lines.slice(0, MAX_PROJECT_WIKI_LINES).join('\n');
  if (block.length > MAX_PROJECT_WIKI_CHARS) {
    block = block.slice(0, MAX_PROJECT_WIKI_CHARS - 3) + '...';
  }
  return block;
}

export async function buildSessionContext(options = {}) {
  const {
    cwd = process.cwd(),
    maxChars = DEFAULT_MAX_CHARS,
    timeoutMs = DEFAULT_TIMEOUT_MS,
    includeProjectWiki = true,
    env: baseEnv = process.env,
    signal,
  } = options;

  const sections = [WORKFLOW_RULES];
  const notesBin = findExecutableOnPath('notes', baseEnv);
  if (!notesBin) {
    sections.push('Memory rules unavailable: `notes` CLI not found on PATH. Full rules: the `memory` skill.');
    return sections.join('\n\n');
  }

  const configPath = resolveNotesConfigPath(baseEnv);
  const configuredHub = parseConfiguredHub(configPath);
  const effectiveHub = baseEnv.NOTES_HUB_URL || configuredHub;
  const cacheAllowed = Boolean(
    configuredHub &&
      effectiveHub &&
      effectiveHub.replace(/\/+$/, '') === configuredHub.replace(/\/+$/, '')
  );

  const env = { ...baseEnv };
  if (effectiveHub) {
    env.NOTES_HUB_URL = effectiveHub;
  } else {
    delete env.NOTES_HUB_URL;
  }

  const [rulesRes, indexRes] = await Promise.all([
    runCommand(notesBin, ['memory', 'rules'], { env, timeoutMs, signal }),
    runCommand(notesBin, ['memory', 'index', '--project', 'global', '--max-chars', String(maxChars)], {
      env,
      timeoutMs,
      signal,
    }),
  ]);

  const rulesText =
    rulesRes.ok && rulesRes.stdout.trim()
      ? rulesRes.stdout.trimEnd()
      : 'Memory rules unavailable: update the notes CLI (`notes memory rules`). Full rules: the `memory` skill.';
  sections.push(rulesText);

  const cacheDir = resolveCacheDir(baseEnv);
  const cacheFile = path.join(cacheDir, 'global.txt');

  if (indexRes.ok) {
    const indexText = indexRes.stdout.trimEnd();
    sections.push(`# Memory index (notes vault)\n${indexText}`);

    if (cacheAllowed) {
      try {
        fs.mkdirSync(cacheDir, { recursive: true });
        const tmpFile = path.join(cacheDir, `.global.${process.pid}.tmp`);
        fs.writeFileSync(tmpFile, indexText + '\n', 'utf8');
        fs.renameSync(tmpFile, cacheFile);
      } catch {
        // Ignore cache write errors
      }
    }

    const expired = findExpiredMemories(indexText);
    if (expired.length > 0) {
      sections.push(
        '# Expired memories (review/prune)\n' +
          expired.map((e) => `- ${e.path} (expired ${e.date})`).join('\n')
      );
    }

    if (includeProjectWiki) {
      const projectDigest = await buildProjectWikiDigest(notesBin, cwd, env, { timeoutMs, signal });
      if (projectDigest) sections.push(projectDigest);
    }
  } else if (cacheAllowed && fs.existsSync(cacheFile)) {
    try {
      const cached = fs.readFileSync(cacheFile, 'utf8').trimEnd();
      const mtime = fs.statSync(cacheFile).mtime;
      const stamp = mtime.toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
      sections.push(
        `# Memory index (notes vault), cached from ${stamp}. The hub is unreachable, so memory writes will fail until it is back.\n${cached}`
      );
      const expired = findExpiredMemories(cached);
      if (expired.length > 0) {
        sections.push(
          '# Expired memories (review/prune)\n' +
            expired.map((e) => `- ${e.path} (expired ${e.date})`).join('\n')
        );
      }
    } catch {
      sections.push('Memory index unavailable: `notes memory index` failed (hub unreachable or token rejected).');
    }
  } else {
    sections.push('Memory index unavailable: `notes memory index` failed (hub unreachable or token rejected).');
  }

  return sections.join('\n\n');
}
