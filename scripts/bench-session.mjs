import { strict as assert } from 'node:assert';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';

// Advance the game clock between visits to avoid simulating a bouncing board
// button. Use the real process clock to time the complete JSON round trip.
let now = Date.UTC(2026, 0, 1);
class GameClock extends Date {
  constructor(...args) {
    super(...(args.length ? args : [now]));
  }
  static now() {
    return now;
  }
}
// Repeat the same ID lengths on every run. Offsets affect which save blocks align.
let seed = 42;
const math = Object.create(Math);
math.random = () => {
  seed = (seed * 16807) % 2147483647;
  return seed / 2147483647;
};
const context = { Intl: undefined, Date: GameClock, Math: math };
runInNewContext(await readFile('dist/native/scoretrackrr.js', 'utf8'), context, { timeout: 10000 });
const compact = !process.argv.includes('--full');
let base = 0;
let saved = '';
function send(op, values = {}) {
  const json = context.scoretrackrr(
    JSON.stringify({
      op,
      lang: 'fr',
      base,
      compactMatches: compact,
      compactState: compact,
      ...values,
    }),
  );
  const reply = JSON.parse(json);
  assert.ok(reply.ok, op);
  if (reply.statePatch) {
    const { spans, tail, length } = reply.statePatch;
    saved = spans.map(({ text, start, end }) => text + saved.slice(start, end)).join('') + tail;
    assert.equal(saved.length, length);
  } else if (reply.state) saved = reply.state;
  base = reply.base;
  return { reply, json };
}

send('init');
const members = Array.from(
  { length: 16 },
  (_, i) => send('player', { name: 'Participant ' + (i + 1) }).reply.savedId,
);
for (let event = 0; event < 20; event++) {
  const gameId = 'qwixx';
  const competitionId = send('competition', {
    name: 'Swiss ' + event,
    format: 'swiss',
    members,
    gameId,
  }).reply.savedId;
  if (event >= 4) continue;
  for (let expected = 0; expected < 32; expected++) {
    now += 1000;
    const { id } = send('create', { competitionId, gameId, expected }).reply.view.match;
    send('score', { id, action: 'score', values: { [expected % 2 ? 'p1_blue' : 'p0_blue']: '4' } });
  }
}
now += 1000;
const { view } = send('create', {
  gameId: 'darts',
  members: members.slice(0, 2),
  values: { start: '701' },
}).reply;
assert.equal(view.matches.length, 129);
const { id } = view.match;
let total = view.match.history.total;

function measure(label, frame, darts = 0) {
  const times = [];
  let bytes = 0;
  for (let sample = -10; sample < 50; sample++) {
    now += 1000;
    const start = performance.now();
    const { reply, json } = send(frame ? 'board' : 'match', { id, frame });
    const elapsed = performance.now() - start;
    total += darts;
    assert.equal((reply.patch ?? reply.view).match.history.total, total);
    assert.equal(reply.state !== undefined || reply.statePatch !== undefined, darts > 0);
    if (sample >= 0) {
      times.push(elapsed);
      bytes += Buffer.byteLength(json);
    }
  }
  times.sort((a, b) => a - b);
  const median = (times[24] + times[25]) / 2;
  console.log(
    label,
    Math.round(bytes / times.length),
    'bytes/reply,',
    median.toFixed(3),
    'ms median,',
    times[47].toFixed(3),
    'ms p95',
  );
}

measure('Read scorecard');
measure('Connect board', 'READY');
measure('Record three misses and change player', 'OUT@OUT@OUT@BTN@', 3);

// A smaller reply must still restore the exact portable library.
const before = send('snapshot').reply.export;
send('init', { state: saved });
assert.equal(send('snapshot').reply.export, before);
