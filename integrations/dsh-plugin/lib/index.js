// No imports from @deepseek-ai/*: host packages are not resolvable from a
// profile plugin, so this stays dependency-free and reads everything from ctx.
import { WORKFLOW_RULES, buildSessionContext } from './context.js';

export const name = 'scratch-workflow';
export const inject = ['systemPrompt'];

const SECTION = 'scratch:workflow';
const DEFAULT_ORDER = 550;

const DEFAULTS = {
  order: DEFAULT_ORDER,
  maxChars: 8000,
  timeoutMs: 3000,
  includeProjectWiki: true,
  cwd: '',
};

export function apply(ctx, rawConfig, deps = {}) {
  const config = { ...DEFAULTS, ...(rawConfig || {}) };
  const buildContext = deps.buildContext || buildSessionContext;
  const sessionCache = new WeakMap();
  const pending = new WeakMap();
  const fallbackSession = {};

  function resolveSessionKey(context) {
    return context?.session ?? context?.agent?.session ?? fallbackSession;
  }

  function resolveCwd(targetSession) {
    if (config.cwd) return config.cwd;
    try {
      const wd = ctx.get?.('workingDirectory');
      if (wd && typeof wd.get === 'function' && targetSession !== fallbackSession) {
        const dir = wd.get(targetSession);
        if (typeof dir === 'string' && dir.trim()) return dir.trim();
      }
    } catch {
      // workingDirectory service may be absent in minimal/headless contexts
    }
    return process.cwd();
  }

  async function ensureContext(targetSession, signal) {
    if (sessionCache.has(targetSession)) {
      return sessionCache.get(targetSession);
    }
    if (pending.has(targetSession)) {
      return pending.get(targetSession);
    }

    const job = (async () => {
      try {
        const text = await buildContext({
          cwd: resolveCwd(targetSession),
          maxChars: config.maxChars,
          timeoutMs: config.timeoutMs,
          includeProjectWiki: config.includeProjectWiki,
          signal,
        });
        const finalText = typeof text === 'string' && text.trim() ? text.trim() : WORKFLOW_RULES;
        sessionCache.set(targetSession, finalText);
        return finalText;
      } catch (err) {
        try {
          ctx.logger?.warn?.('[scratch-workflow] failed to build session context: %s', err?.message || String(err));
        } catch {
          // ignore logger errors
        }
        sessionCache.set(targetSession, WORKFLOW_RULES);
        return WORKFLOW_RULES;
      } finally {
        pending.delete(targetSession);
      }
    })();

    pending.set(targetSession, job);
    return job;
  }

  const sectionOrder = Number.isFinite(config.order) ? config.order : DEFAULT_ORDER;

  const disposeSection = ctx.systemPrompt.section({
    name: SECTION,
    order: sectionOrder,
    interpolate: false,
    text: (context) => {
      const key = resolveSessionKey(context);
      return sessionCache.get(key) || '';
    },
  });

  const disposeAssemble = ctx.on(
    'system-prompt/assemble',
    async (_assembly, context, next) => {
      const key = resolveSessionKey(context);
      const signal = context?.signal;
      if (signal?.aborted) return next();

      const text = await ensureContext(key, signal);
      signal?.throwIfAborted?.();

      const assembly = await next();
      const entry = assembly.sections.find((candidate) => candidate.name === SECTION);
      if (entry === undefined) {
        assembly.sections.push({
          name: SECTION,
          order: sectionOrder,
          text,
          interpolate: false,
        });
      } else {
        entry.order = sectionOrder;
        entry.text = text;
        entry.interpolate = false;
      }
      return assembly;
    },
    { prepend: true }
  );

  ctx.effect?.(() => () => {
    try {
      if (typeof disposeAssemble === 'function') disposeAssemble();
    } catch {
      // ignore
    }
    try {
      if (typeof disposeSection === 'function') disposeSection();
    } catch {
      // ignore
    }
  });
}
