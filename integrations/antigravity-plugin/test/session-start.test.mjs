import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const HOOK_PATH = path.resolve(__dirname, '..', 'scripts', 'session-start.mjs');

function makeTempEnv() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ag-scratch-test-'));
  const binDir = path.join(root, 'bin');
  const appData = path.join(root, 'appdata');
  const localAppData = path.join(root, 'localappdata');
  const xdgConfig = path.join(root, 'xdg-config');
  const xdgCache = path.join(root, 'xdg-cache');
  const projectDir = path.join(root, 'sample-repo');

  fs.mkdirSync(binDir, { recursive: true });
  fs.mkdirSync(path.join(appData, 'notes'), { recursive: true });
  fs.mkdirSync(localAppData, { recursive: true });
  fs.mkdirSync(path.join(xdgConfig, 'notes'), { recursive: true });
  fs.mkdirSync(xdgCache, { recursive: true });
  fs.mkdirSync(projectDir, { recursive: true });

  const fakeScript = path.join(root, 'fake-notes.mjs');
  fs.writeFileSync(
    fakeScript,
    `
const args = process.argv.slice(2);
const key = args.slice(0, 2).join(' ');
if (key === 'memory rules') {
  if (process.env.TEST_RULES_FAIL === '1') process.exit(1);
  process.stdout.write(process.env.TEST_RULES || 'fake-memory-rules\\n');
  process.exit(0);
}
if (key === 'memory index') {
  if (process.env.TEST_INDEX_FAIL === '1') process.exit(1);
  process.stdout.write(process.env.TEST_INDEX || 'production-index\\n');
  process.exit(0);
}
if (args[0] === 'search') {
  const q = args[1] || '';
  if (q.includes('in:Projects/*') && q.includes('sample-repo')) {
    process.stdout.write('- **SampleRepo** \`01SAMPLEPROJECTID0000000001\` · in Projects [title: SampleRepo]\\n');
  } else if (q.includes('in:[[01SAMPLEPROJECTID0000000001]]')) {
    process.stdout.write(
      '- **Plan: Ship widget** \`01PLAN00000000000000000001\` · in Projects / SampleRepo [in: SampleRepo, title: Plan: Ship widget, Status: approved]\\n' +
      '- **Plan: Unstatused item** \`01PLAN00000000000000000002\` · in Projects / SampleRepo [in: SampleRepo, title: Plan: Unstatused item]\\n'
    );
  }
  process.exit(0);
}
if (args[0] === 'read' && args[1] === '01SAMPLEPROJECTID0000000001') {
  process.stdout.write(
    '# SampleRepo\\n' +
    'id \`01SAMPLEPROJECTID0000000001\`\\n\\n' +
    '---\\n' +
    'Internal wiki for SampleRepo.\\n\\n' +
    '**Current focus (2026-12-14):** Finish widget tests.\\n'
  );
  process.exit(0);
}
process.exit(1);
`,
    'utf8'
  );

  if (process.platform === 'win32') {
    fs.writeFileSync(
      path.join(binDir, 'notes.cmd'),
      `@echo off\r\n"${process.execPath}" "${fakeScript}" %*\r\n`,
      'utf8'
    );
  } else {
    const sh = path.join(binDir, 'notes');
    fs.writeFileSync(sh, `#!/bin/sh\nexec "${process.execPath}" "${fakeScript}" "$@"\n`, 'utf8');
    fs.chmodSync(sh, 0o755);
  }

  return {
    root,
    binDir,
    appData,
    localAppData,
    xdgConfig,
    xdgCache,
    projectDir,
    cleanup: () => fs.rmSync(root, { recursive: true, force: true }),
  };
}

function runHook(envOverrides, stdinObj = {}) {
  const stdout = execFileSync(process.execPath, [HOOK_PATH], {
    input: JSON.stringify(stdinObj),
    env: envOverrides,
    encoding: 'utf8',
    stdio: ['pipe', 'pipe', 'pipe'],
    windowsHide: true,
  });
  return JSON.parse(stdout);
}

test('emits strict Antigravity protojson and handles missing notes CLI gracefully', () => {
  const ctx = makeTempEnv();
  try {
    const out = runHook({ PATH: path.dirname(process.execPath), SystemRoot: process.env.SystemRoot || '' }, { cwd: ctx.projectDir });
    assert.deepEqual(Object.keys(out), ['injectSteps']);
    assert.equal(out.injectSteps.length, 1);
    const msg = out.injectSteps[0].systemMessage.systemMessage;
    assert.match(msg, /notes` CLI not found/);
  } finally {
    ctx.cleanup();
  }
});

test('caches configured hub index, guards staging override, and serves offline cache', () => {
  const ctx = makeTempEnv();
  try {
    const configDir = process.platform === 'win32' ? ctx.appData : ctx.xdgConfig;
    const cacheFile = path.join(
      process.platform === 'win32' ? ctx.localAppData : ctx.xdgCache,
      'notes',
      'memory-index',
      'global.txt'
    );
    fs.writeFileSync(path.join(configDir, 'notes', 'config.toml'), 'hub = "https://custom.invalid"\n', 'utf8');

    const baseEnv = {
      PATH: `${ctx.binDir}${path.delimiter}${path.dirname(process.execPath)}`,
      APPDATA: ctx.appData,
      LOCALAPPDATA: ctx.localAppData,
      XDG_CONFIG_HOME: ctx.xdgConfig,
      XDG_CACHE_HOME: ctx.xdgCache,
      SystemRoot: process.env.SystemRoot || '',
      TEST_INDEX: 'custom-live-index',
    };

    const liveOut = runHook(baseEnv, { cwd: ctx.root });
    const liveMsg = liveOut.injectSteps[0].systemMessage.systemMessage;
    assert.match(liveMsg, /custom-live-index/);
    assert.equal(fs.readFileSync(cacheFile, 'utf8').trim(), 'custom-live-index');

    // Staging override must not overwrite or expose production cache on failure.
    const stagingFailOut = runHook(
      { ...baseEnv, NOTES_HUB_URL: 'http://staging.invalid', TEST_INDEX_FAIL: '1' },
      { cwd: ctx.root }
    );
    const stagingFailMsg = stagingFailOut.injectSteps[0].systemMessage.systemMessage;
    assert.match(stagingFailMsg, /Memory index unavailable/);
    assert.doesNotMatch(stagingFailMsg, /custom-live-index/);

    // Configured hub offline falls back to cached index.
    const offlineOut = runHook({ ...baseEnv, TEST_INDEX_FAIL: '1' }, { cwd: ctx.root });
    const offlineMsg = offlineOut.injectSteps[0].systemMessage.systemMessage;
    assert.match(offlineMsg, /cached from .* UTC/);
    assert.match(offlineMsg, /custom-live-index/);
  } finally {
    ctx.cleanup();
  }
});

test('flags expired until-YYYY-MM-DD memories and ignores future dates', () => {
  const ctx = makeTempEnv();
  try {
    const env = {
      PATH: `${ctx.binDir}${path.delimiter}${path.dirname(process.execPath)}`,
      APPDATA: ctx.appData,
      LOCALAPPDATA: ctx.localAppData,
      XDG_CONFIG_HOME: ctx.xdgConfig,
      XDG_CACHE_HOME: ctx.xdgCache,
      SystemRoot: process.env.SystemRoot || '',
      TEST_INDEX: [
        '## global',
        '- global/infra/old-rule-until-2020-01-01 — Old rule (feedback)',
        '- global/infra/future-rule-until-2099-12-31 — Future rule (feedback)',
      ].join('\n'),
    };
    const out = runHook(env, { cwd: ctx.root });
    const msg = out.injectSteps[0].systemMessage.systemMessage;
    assert.match(msg, /# Expired memories \(review\/prune\)/);
    assert.match(msg, /global\/infra\/old-rule-until-2020-01-01 \(expired 2020-01-01\)/);
    assert.doesNotMatch(msg, /future-rule-until-2099-12-31 \(expired/);
  } finally {
    ctx.cleanup();
  }
});

test('injects compact project wiki digest with Current focus, open plans, and local docs', () => {
  const ctx = makeTempEnv();
  try {
    fs.mkdirSync(path.join(ctx.projectDir, 'wiki'), { recursive: true });
    fs.writeFileSync(path.join(ctx.projectDir, 'wiki', 'index.md'), '# Index\n', 'utf8');

    const env = {
      PATH: `${ctx.binDir}${path.delimiter}${path.dirname(process.execPath)}`,
      APPDATA: ctx.appData,
      LOCALAPPDATA: ctx.localAppData,
      XDG_CONFIG_HOME: ctx.xdgConfig,
      XDG_CACHE_HOME: ctx.xdgCache,
      SystemRoot: process.env.SystemRoot || '',
    };
    const out = runHook(env, { workspacePaths: [ctx.projectDir] });
    const msg = out.injectSteps[0].systemMessage.systemMessage;
    assert.match(msg, /# Project wiki \(SampleRepo\)/);
    assert.match(msg, /Repo docs: `wiki\/index\.md`/);
    assert.match(msg, /\*\*Current focus \(2026-12-14\):\*\* Finish widget tests\./);
    assert.match(msg, /- Plan: Ship widget \(approved\)/);
    assert.match(msg, /- Plan: Unstatused item \(none\)/);
  } finally {
    ctx.cleanup();
  }
});
