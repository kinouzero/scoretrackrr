import { resolve } from 'node:path';
import { build } from 'vite';
import type { JSHandle, Page } from '@playwright/test';

const entries = {
  engine: 'src/lib/domain/engine/declarative.ts',
  journal: 'tests/fixtures/journal.ts',
  history: 'tests/fixtures/history-search.ts',
  rules: 'tests/fixtures/rule-guides.ts',
};
interface Modules {
  engine: typeof import('../../src/lib/domain/engine/declarative');
  journal: typeof import('./journal');
  history: typeof import('./history-search');
  rules: typeof import('./rule-guides');
}

// Keep test code in Playwright. No test route, blob script permission or network
// request is needed to exercise a local module in an offline browser.
export async function browserModule<K extends keyof Modules>(key: K) {
  const result = await build({
    configFile: false,
    logLevel: 'silent',
    build: {
      write: false,
      minify: true,
      lib: { entry: resolve(entries[key]), name: 'fixture', formats: ['iife'] },
    },
  });
  const entry = (Array.isArray(result) ? result : [result])
    .flatMap((output) => ('output' in output ? output.output : []))
    .find((chunk) => chunk.type === 'chunk' && chunk.isEntry);
  if (!entry || entry.type !== 'chunk') throw new Error('Missing fixture bundle');
  return {
    code: entry.code,
    async factory(page: Page) {
      return (await page.evaluateHandle(`(() => { ${entry.code}\nreturn fixture; })`)) as JSHandle<
        () => Modules[K]
      >;
    },
  };
}
