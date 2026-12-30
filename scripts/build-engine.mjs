import { build } from 'vite';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';

// Both clients load the same bundled, offline rules. No HTML, DOM, or remote code.
await build({
  configFile: false,
  publicDir: false,
  build: {
    outDir: 'dist/native',
    target: 'es2022',
    sourcemap: false,
    lib: {
      entry: 'src/native/index.ts',
      name: 'ScoretrackrrEngine',
      formats: ['iife'],
      fileName: () => 'scoretrackrr.js',
    },
  },
});
const context = { Intl: undefined };
runInNewContext(await readFile('dist/native/scoretrackrr.js', 'utf8'), context, { timeout: 10000 });
// QuickJS does not provide the browser globals available to the test runner.
function call(op, payload = {}) {
  const result = JSON.parse(context.scoretrackrr(JSON.stringify({ op, lang: 'fr', ...payload })));
  if (!result.ok) throw new Error('Offline engine operation failed: ' + op);
  return result;
}
if (call('init').view.games.length !== 32) throw new Error('Invalid offline catalog');
call('player', { name: 'Alice' });
const members = call('player', { name: 'Zoé' }).view.players.map((player) => player.id);
const { id } = call('create', { gameId: 'darts', members }).view.match;
const { state } = call('board', { id, frame: '3.4@' });
call('init', { state });
if (call('match', { id }).view.match.players[0].score !== '241')
  throw new Error('Offline score was not restored');
