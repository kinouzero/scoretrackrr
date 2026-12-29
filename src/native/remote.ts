import type { MatchRecord } from '#lib/domain/records';
import type { JournalView } from '#lib/domain/journal';
import { validateRecord } from '#lib/storage/errors';
import { controls, commands } from './games';
import type { Action } from './types';

type Request = { points?: number; owner?: string };
type Display = { actions: Action[]; active?: string };
export function remoteRules(match: MatchRecord, panel: Display) {
  const darts = match.rulesSnapshot.gameId === 'darts';
  const action = panel.actions.find((a) => ['points', 'score', 'visit', 'dart'].includes(a.id));
  const points = action?.fields.find((f) => f.id === 'points' || f.id === 'total');
  const required = action?.id === 'points';
  const single = action?.id === 'dart';
  const score =
    single || (!!points && (required || action?.id === 'visit' || action?.fields.length === 1));
  return {
    score,
    owner: !score ? 'none' : required ? 'required' : 'active',
    next: darts && match.status === 'in_progress' && panel.actions.length > 0,
    min: points?.min ?? 0,
    max: single ? 60 : (points?.max ?? 0),
  };
}

// A numeric dart cannot choose between a double and a triple of the same value.
// Use the manual sector selector for ambiguous values or a double-out confirmation.
function hit(points: number) {
  if (points <= 20 || points === 25) return { sector: String(points), multiplier: '1' };
  if (points === 50) return { sector: '25', multiplier: '2' };
  const factors = [2, 3].filter((n) => points % n === 0 && points / n <= 20);
  validateRecord(factors.length === 1);
  return { sector: String(points / factors[0]!), multiplier: String(factors[0]) };
}
export function remoteScore(m: MatchRecord, view: JournalView, input: Request) {
  const panel = controls(m, view, 'en');
  const rules = remoteRules(m, panel);
  const { points, owner } = input;
  validateRecord(
    rules.score &&
      points !== undefined &&
      Number.isSafeInteger(points) &&
      points >= rules.min &&
      points <= rules.max,
  );
  if (rules.owner === 'required') {
    validateRecord(typeof owner === 'string' && owner.length > 0);
    return commands(m, view, 'points', { side: owner, points: String(points) });
  }
  validateRecord(panel.active !== undefined && (owner === undefined || owner === panel.active));
  const needsDouble =
    m.rulesSnapshot.definition.doubleOut === true && view.state.totals[panel.active] === points;
  if (panel.actions.some((a) => a.id === 'visit')) {
    // A total alone cannot confirm how the last dart landed.
    validateRecord(!needsDouble);
    return commands(m, view, 'visit', { total: String(points) });
  }
  if (panel.actions.some((a) => a.id === 'dart')) {
    const dart = hit(points);
    validateRecord(!needsDouble || dart.multiplier === '2');
    return commands(m, view, 'dart', dart);
  }
  return commands(m, view, 'score', { points: String(points) });
}
