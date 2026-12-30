import { validateRecord } from '#lib/storage/errors';

interface Result {
  id: string;
  date: number;
  status: string;
  darts: number;
  hits: number;
  score: number;
  level: number;
  progressive: boolean;
}

// One small device-local archive per exercise. Store neither names nor throws.
export function historyRows(history = ''): Result[] {
  validateRecord(typeof history === 'string' && history.length <= 8192);
  const rows: Result[] = JSON.parse(history || '[]');
  validateRecord(
    Array.isArray(rows) &&
      rows.length <= 30 &&
      rows.every(
        (r) =>
          r &&
          typeof r.id === 'string' &&
          /^\d{1,16}-\d{1,6}$/.test(r.id) &&
          Number.isSafeInteger(r.date) &&
          r.date >= 0 &&
          r.date <= 8.64e15 &&
          ['won', 'lost', 'draw', 'limit', 'expired'].includes(r.status) &&
          Number.isInteger(r.darts) &&
          r.darts > 0 &&
          r.darts <= 300 &&
          Number.isInteger(r.hits) &&
          r.hits >= 0 &&
          r.hits <= r.darts &&
          Number.isInteger(r.score) &&
          Math.abs(r.score) <= 18000 &&
          [1, 2, 3].includes(r.level) &&
          typeof r.progressive === 'boolean',
      ),
  );
  return rows;
}

export function nextLevel(rows: Result[]) {
  const prior = [...rows].reverse().find((r) => r.progressive);
  if (!prior) return 1;
  const delta = prior.status === 'won' ? 1 : prior.status === 'lost' ? -1 : 0;
  return Math.min(3, Math.max(1, prior.level + delta));
}

export function chart(mode: string, rows: Result[]) {
  const metric = ['x01', 'cricket', 'ghost'].includes(mode)
    ? 'wins'
    : mode === 'checkout'
      ? 'darts'
      : ['sprint', 'shanghai', 'halveIt', 'baseball', 'bobs27', 'lights'].includes(mode)
        ? 'score'
        : 'accuracy';
  const points = rows.map((row, i) => {
    const window = rows.slice(Math.max(0, i - 4), i + 1);
    const value =
      metric === 'wins'
        ? Math.round((100 * window.filter((r) => r.status === 'won').length) / window.length)
        : metric === 'darts'
          ? row.darts
          : metric === 'score'
            ? row.score
            : Math.round((100 * row.hits) / row.darts);
    return { ...row, value };
  });
  return { records: JSON.stringify(rows), metric, points, nextLevel: nextLevel(rows) };
}
