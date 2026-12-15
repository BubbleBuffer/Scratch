import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

import {
  WORKFLOW_RULES,
  buildSessionContext,
  findExpiredMemories,
  normalizeGitRemote,
  parseConfiguredHub,
} from '../lib/context.js';
import { apply } from '../lib/index.js';

function createTempDir(prefix) {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

function writeMockNotesCli(binDir, { rulesOut, indexOut, searchOut, readOut, failIndex = false }) {
  const isWin = process.platform === 'win32';
  const jsPath = path.join(binDir, 'notes-mock.mjs');
  const script = `
const args = process.argv.slice(2);
const key = args.join(' ');
if (args[0] === 'memory' && args[1] === 'rules') {
  process.stdout.write(${JSON.stringify(rulesOut)});
  process.exit(0);
}
if (args[0] === 'memory' && args[1] === 'index') {
  if (${failIndex ? 'true' : 'false'}) process.exit(1);
  process.stdout.write(${JSON.stringify(indexOut)});
  process.exit(0);
}
if (args[0] === 'search') {
  process.stdout.write(${JSON.stringify(searchOut)});
  process.exit(0);
}
if (args[0] === 'read') {
  process.stdout.write(${JSON.stringify(readOut)});
  process.exit(0);
}
process.exit(0);
`;
  fs.writeFileSync(jsPath, script, 'utf8');

  if (isWin) {
    const cmdPath = path.join(binDir, 'notes.cmd');
    fs.writeFileSync(cmdPath, `@echo off\r\n"${process.execPath}" "${jsPath}" %*\r\n`, 'utf8');
  } else {
    const shPath = path.join(binDir, 'notes');
    fs.writeFileSync(shPath, `#!/usr/bin/env sh\nexec "${process.execPath}" "${jsPath}" "$@"\n`, 'utf8');
    fs.chmodSync(shPath, 0o755);
  }
}

test('helper parsers handle remotes, hub config, and expired dates', () => {
  assert.equal(normalizeGitRemote('https://github.com/ExampleOrg/Repo.git'), 'ExampleOrg/Repo');
  assert.equal(normalizeGitRemote('git@github.com:ExampleOrg/Repo.git'), 'ExampleOrg/Repo');

  const tmp = createTempDir('dsh-cfg-');
  const cfgPath = path.join(tmp, 'config.toml');
  fs.writeFileSync(cfgPath, 'hub = "https://hub.example.com"\ntoken = "secret"\n', 'utf8');
  assert.equal(parseConfiguredHub(cfgPath), 'https://hub.example.com');

  const expired = findExpiredMemories(
    '- global/infra/temp-until-2026-12-01 — Temp rule\n- global/infra/future-until-2099-01-01 — Future rule\n',
    '2026-12-15'
  );
  assert.deepEqual(expired, [{ path: 'global/infra/temp-until-2026-12-01', date: '2026-12-01' }]);
  fs.rmSync(tmp, { recursive: true, force: true });
});

test('buildSessionContext injects workflow rules, memory index, expired alert, project wiki, and writes cache', async () => {
  const root = createTempDir('dsh-ctx-');
  const binDir = path.join(root, 'bin');
  const appData = path.join(root, 'appdata');
  const localAppData = path.join(root, 'localappdata');
  const repoDir = path.join(root, 'sample-repo');
  fs.mkdirSync(binDir, { recursive: true });
  fs.mkdirSync(path.join(appData, 'notes'), { recursive: true });
  fs.mkdirSync(path.join(repoDir, 'wiki'), { recursive: true });
  fs.writeFileSync(path.join(repoDir, 'wiki', 'index.md'), '# Sample\n', 'utf8');
  fs.writeFileSync(path.join(appData, 'notes', 'config.toml'), 'hub = "https://hub.example.com"\n', 'utf8');

  writeMockNotesCli(binDir, {
    rulesOut: '# Memory rules (notes vault)\nUse memory_read.\n',
    indexOut: '## global\n- global/infra/temp-until-2026-12-01 — Temp rule (feedback)\n',
    searchOut: '- **Sample** `01ABC123` · in Projects [Status: building]\n- **Plan: Sample Plan** `01DEF456` · in Projects / Sample [Status: approved]\n',
    readOut: '# Sample\n---\n**Current focus (2026-12-15):** Shipping tests.\n',
  });

  const env = {
    ...process.env,
    PATH: `${binDir}${path.delimiter}${process.env.PATH || ''}`,
    APPDATA: appData,
    LOCALAPPDATA: localAppData,
    XDG_CONFIG_HOME: appData,
    XDG_CACHE_HOME: localAppData,
    NOTES_HUB_URL: '',
  };

  try {
    const text = await buildSessionContext({ cwd: repoDir, env, timeoutMs: 5000 });
    assert.ok(text.includes('# Project wiki & Notes vault (Scratch)'));
    assert.ok(text.includes('# Memory rules (notes vault)'));
    assert.ok(text.includes('# Memory index (notes vault)'));
    assert.ok(text.includes('# Expired memories (review/prune)'));
    assert.ok(text.includes('global/infra/temp-until-2026-12-01 (expired 2026-12-01)'));
    assert.ok(text.includes('# Project wiki (Sample)'));
    assert.ok(text.includes('Repo docs: `wiki/index.md`'));
    assert.ok(text.includes('Plan: Sample Plan (approved)'));

    const cacheFile = path.join(localAppData, 'notes', 'memory-index', 'global.txt');
    assert.equal(fs.existsSync(cacheFile), true);

    // Offline fallback test using the cache written above
    const binFail = path.join(root, 'bin-fail');
    fs.mkdirSync(binFail, { recursive: true });
    writeMockNotesCli(binFail, {
      rulesOut: '# Memory rules (notes vault)\nUse memory_read.\n',
      indexOut: '',
      searchOut: '',
      readOut: '',
      failIndex: true,
    });
    const offlineText = await buildSessionContext({
      cwd: repoDir,
      env: { ...env, PATH: `${binFail}${path.delimiter}${process.env.PATH || ''}` },
      timeoutMs: 5000,
    });
    assert.ok(offlineText.includes('cached from '));
    assert.ok(offlineText.includes('global/infra/temp-until-2026-12-01'));
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

test('Cordis plugin caches per session, disables interpolation, and isolates sessions', async () => {
  const calls = [];
  const listeners = new Map();
  let registeredSection = null;
  const sessionA = { id: 'sess-a' };
  const sessionB = { id: 'sess-b' };

  const mockCtx = {
    logger: { warn: () => {} },
    systemPrompt: {
      section(def) {
        registeredSection = def;
        return () => {};
      },
    },
    get(serviceName) {
      if (serviceName === 'workingDirectory') {
        return {
          get(session) {
            return session === sessionA ? '/repo/alpha' : '/repo/beta';
          },
        };
      }
      return undefined;
    },
    on(event, fn) {
      const list = listeners.get(event) || [];
      list.push(fn);
      listeners.set(event, list);
      return () => {};
    },
    effect() {},
  };

  apply(
    mockCtx,
    {},
    {
      buildContext: async ({ cwd }) => {
        calls.push(cwd);
        return `Context for ${cwd} with {{literal_braces}}`;
      },
    }
  );

  assert.equal(registeredSection.name, 'scratch:workflow');
  assert.equal(registeredSection.interpolate, false);

  const runAssemble = async (session) => {
    const handler = listeners.get('system-prompt/assemble')[0];
    const assembly = { sections: [{ name: registeredSection.name, order: 550, text: registeredSection.text({ session }) }], contexts: [], variables: {} };
    return handler(assembly, { session }, async () => ({
      ...assembly,
      sections: [{ name: registeredSection.name, order: 550, text: registeredSection.text({ session }) }],
    }));
  };

  // Step 1 for session A builds context once
  const resA1 = await runAssemble(sessionA);
  assert.deepEqual(calls, ['/repo/alpha']);
  assert.equal(resA1.sections[0].interpolate, false);
  assert.ok(resA1.sections[0].text.includes('Context for /repo/alpha'));

  // Step 2 for session A reuses cached context without calling buildContext again
  const resA2 = await runAssemble(sessionA);
  assert.deepEqual(calls, ['/repo/alpha']);
  assert.equal(resA2.sections[0].text, resA1.sections[0].text);

  // Session B gets its own working directory and context
  const resB1 = await runAssemble(sessionB);
  assert.deepEqual(calls, ['/repo/alpha', '/repo/beta']);
  assert.ok(resB1.sections[0].text.includes('Context for /repo/beta'));
});

test('Cordis plugin falls back to WORKFLOW_RULES if buildContext rejects', async () => {
  const listeners = new Map();
  const session = { id: 'sess-err' };
  const mockCtx = {
    logger: { warn: () => {} },
    systemPrompt: { section: () => () => {} },
    on(event, fn) {
      listeners.set(event, fn);
      return () => {};
    },
    effect() {},
  };

  apply(mockCtx, {}, { buildContext: async () => { throw new Error('boom'); } });
  const handler = listeners.get('system-prompt/assemble');
  const res = await handler({ sections: [] }, { session }, async () => ({ sections: [] }));
  assert.equal(res.sections.length, 1);
  assert.equal(res.sections[0].text, WORKFLOW_RULES);
  assert.equal(res.sections[0].interpolate, false);
});
