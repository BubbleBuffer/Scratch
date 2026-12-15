#!/usr/bin/env node
// SessionStart hook for Antigravity: injects Scratch memory rules, global memory index,
// expired-memory reminders, and active workspace project-wiki orientation.
// Always exits 0 with valid JSON on stdout and zero stderr.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const MAX_PROJECT_WIKI_LINES = 20;
const MAX_PROJECT_WIKI_CHARS = 1500;
const NOTES_TIMEOUT_MS = 3000;

function readStdinJson() {
  try {
    const raw = fs.readFileSync(0, 'utf8').trim();
    return raw ? JSON.parse(raw) : {};
  } catch {
    return {};
  }
}

function resolveWorkspaceDir(input) {
  const candidates = [
    input?.cwd,
    Array.isArray(input?.workspacePaths) ? input.workspacePaths[0] : null,
    process.cwd(),
  ];
  for (const dir of candidates) {
    if (typeof dir === 'string' && dir.trim()) {
      return dir.trim();
    }
  }
  return process.cwd();
}

function resolveNotesConfigPath() {
  if (process.env.APPDATA) {
    return path.join(process.env.APPDATA, 'notes', 'config.toml');
  }
  const xdgConfig = process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config');
  return path.join(xdgConfig, 'notes', 'config.toml');
}

function resolveCacheDir() {
  if (process.env.LOCALAPPDATA) {
    return path.join(process.env.LOCALAPPDATA, 'notes', 'memory-index');
  }
  const xdgCache = process.env.XDG_CACHE_HOME || path.join(os.homedir(), '.cache');
  return path.join(xdgCache, 'notes', 'memory-index');
}

function parseConfiguredHub(configPath) {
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

function findExecutableOnPath(cmd) {
  const pathEnv = process.env.PATH || '';
  const dirs = pathEnv.split(path.delimiter).filter(Boolean);
  const isWin = process.platform === 'win32';
  const exts = isWin
    ? (process.env.PATHEXT || '.EXE;.CMD;.BAT;.COM')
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

function runCommand(binPath, args, { cwd, env, timeoutMs = NOTES_TIMEOUT_MS } = {}) {
  try {
    const isWinCmd = process.platform === 'win32' && /\.(cmd|bat)$/i.test(binPath);
    if (isWinCmd) {
      const comspec =
        process.env.COMSPEC ||
        process.env.ComSpec ||
        path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'cmd.exe');
      const stdout = execFileSync(comspec, ['/d', '/c', binPath, ...args], {
        cwd,
        env,
        timeout: timeoutMs,
        encoding: 'utf8',
        stdio: ['ignore', 'pipe', 'ignore'],
        windowsHide: true,
      });
      return { ok: true, stdout };
    }
    const stdout = execFileSync(binPath, args, {
      cwd,
      env,
      timeout: timeoutMs,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
      windowsHide: true,
    });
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
  let clean = url.trim().replace(/\/+$/, '').replace(/\.git$/i, '');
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

function buildProjectWikiDigest(notesBin, workspaceDir, env) {
  if (!workspaceDir || !isProjectWorkspace(workspaceDir)) return '';

  const repoDocs = detectRepoDocs(workspaceDir);
  const dirName = path.basename(workspaceDir);
  let match = null;

  const gitBin = findExecutableOnPath('git');
  if (gitBin) {
    const gitRes = runCommand(gitBin, ['remote', 'get-url', 'origin'], { cwd: workspaceDir, env, timeoutMs: 1500 });
    if (gitRes.ok) {
      const slug = normalizeGitRemote(gitRes.stdout);
      if (slug) {
        const res = runCommand(notesBin, ['search', `in:Projects/* "Git remote":${slug}`], { env });
        if (res.ok) match = findFirstProjectRow(res.stdout);
      }
    }
  }

  if (!match && dirName) {
    const res = runCommand(notesBin, ['search', `in:Projects/* "Repo path":${dirName}`], { env });
    if (res.ok) match = findFirstProjectRow(res.stdout);
  }

  if (!match && dirName) {
    const res = runCommand(notesBin, ['search', `in:Projects/* title:${dirName}`], { env });
    if (res.ok) match = findFirstProjectRow(res.stdout);
  }

  if (!match) {
    return repoDocs
      ? `\n# Project wiki\nRepo docs: \`${repoDocs}\` (no matching Projects row in vault)`
      : '';
  }

  let focus = '';
  const readRes = runCommand(notesBin, ['read', match.id], { env });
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
  const plansRes = runCommand(
    notesBin,
    ['search', `in:[[${match.id}]] title:"Plan:" status:approved,building,none`],
    { env }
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
  return '\n' + block;
}

export function buildSessionContext(input = {}) {
  const workspaceDir = resolveWorkspaceDir(input);
  const notesBin = findExecutableOnPath('notes');

  if (!notesBin) {
    return 'Memory rules unavailable: `notes` CLI not found on PATH. Full rules: the `memory` skill.';
  }

  const configPath = resolveNotesConfigPath();
  const configuredHub = parseConfiguredHub(configPath);
  const effectiveHub = process.env.NOTES_HUB_URL || configuredHub;
  const cacheAllowed = Boolean(
    configuredHub &&
      effectiveHub &&
      effectiveHub.replace(/\/+$/, '') === configuredHub.replace(/\/+$/, '')
  );

  const env = { ...process.env };
  if (effectiveHub) {
    env.NOTES_HUB_URL = effectiveHub;
  } else {
    delete env.NOTES_HUB_URL;
  }

  const rulesRes = runCommand(notesBin, ['memory', 'rules'], { env });
  const rulesText = rulesRes.ok && rulesRes.stdout.trim()
    ? rulesRes.stdout.trimEnd()
    : 'Memory rules unavailable: update the notes CLI (`notes memory rules`). Full rules: the `memory` skill.';

  const indexRes = runCommand(notesBin, ['memory', 'index', '--project', 'global', '--max-chars', '8000'], { env });
  const cacheDir = resolveCacheDir();
  const cacheFile = path.join(cacheDir, 'global.txt');

  const sections = [rulesText];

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

    const projectDigest = buildProjectWikiDigest(notesBin, workspaceDir, env);
    if (projectDigest) sections.push(projectDigest.trimStart());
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

function main() {
  try {
    const input = readStdinJson();
    const message = buildSessionContext(input);
    const payload = {
      injectSteps: [
        {
          systemMessage: {
            systemMessage: message,
          },
        },
      ],
    };
    process.stdout.write(JSON.stringify(payload) + '\n');
  } catch {
    process.stdout.write('{}\n');
  }
}

const isEntrypoint =
  process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1'));

if (isEntrypoint) {
  main();
}
