import { EngineError, type EngineConfig } from '#lib/domain/engine/types';
import type { JournalAction, JournalView } from '#lib/domain/journal';
import type { MatchRecord } from '#lib/domain/records';
import { translate } from '#lib/i18n/index';
import type english from '../lib/i18n/locales/en.json';
import type { Action, Field, Lang, Values } from './types';

export type Message = keyof typeof english;
export function labels(lang: Lang) {
  return (key: Message, values?: Record<string, string | number>) => translate(key, values, lang);
}

export function numeric(id: string, label: string, min: number, max: number, initial = min): Field {
  return { id, label, type: 'number', min, max, value: String(initial) };
}

export function toggle(id: string, label: string, enabled = false): Field {
  return { id, label, type: 'toggle', value: String(enabled) };
}

export function select(
  id: string,
  label: string,
  choices: readonly (readonly [string | number, string])[],
  initial?: string | number,
): Field {
  if (!choices.length) throw new EngineError('invalid_config');
  return {
    id,
    label,
    type: 'select',
    choices: choices.map(([value, name]) => ({ id: String(value), name })),
    value: String(initial ?? choices[0]![0]),
  };
}

export const range = (n: number, start = 0) => Array.from({ length: n }, (_, i) => i + start);
export function numbers(id: string, label: string, choices: readonly number[], initial?: number) {
  return select(
    id,
    label,
    choices.map((n) => [n, String(n)]),
    initial,
  );
}

// The same declarations drive both platform forms and the boundary checks before replay.
export function readFields(fields: Field[], input: Values): Values {
  const values: Values = {};
  for (const { id, type, value, min, max, choices } of fields) {
    const raw = Object.hasOwn(input, id) ? input[id] : value;
    if (
      typeof raw !== 'string' ||
      (type === 'toggle' && raw !== 'true' && raw !== 'false') ||
      (type === 'select' && !choices?.some((c) => c.id === raw)) ||
      (type === 'number' &&
        (!/^-?\d+$/.test(raw) ||
          !Number.isSafeInteger(Number(raw)) ||
          Number(raw) < min! ||
          Number(raw) > max!))
    )
      throw new EngineError('invalid_command');
    values[id] = raw;
  }
  return values;
}

export interface Context {
  match: MatchRecord;
  view: JournalView;
  config: EngineConfig;
  t: ReturnType<typeof labels>;
  lang: Lang;
  name: (id: string) => string;
}
export interface InputAction extends Action {
  run: (values: Values) => JournalAction[];
  hidden?: boolean;
}
export interface Panel {
  actions: InputAction[];
  hint: string;
  round: string;
  active?: string;
  details?: Record<string, string>;
  timer?: number;
  seconds?: number;
  duration?: number;
  grid?: Readonly<Record<string, readonly (number | null)[]>>;
  categories?: string[];
  bestCheckout?: string[];
  checkouts?: string[][];
  dartsThrown?: string[];
  dartRevisions?: string[];
  lastThrower?: string;
  visit?: number;
  checkoutPage?: number;
  checkoutTotal?: number;
  metadata?: Record<
    string,
    {
      marks?: readonly number[];
      visits?: string[];
      visitCount?: number;
      average?: string;
      legs?: number;
      sets?: number;
      member?: string;
    }
  >;
}
export function record(ownerId: string, values: Record<string, number>): JournalAction {
  return { type: 'record', ownerId, values };
}

export function button(
  id: string,
  label: string,
  fields: Field[],
  run: InputAction['run'],
): InputAction {
  return { id, label, fields, run };
}

export function nextRound({ config, t }: Context, round: number) {
  return button('nextRound', t('sixNimmt.nextRound'), [], () => [
    record(config.ownerIds[0]!, { round, nextRound: 1 }),
  ]);
}

export const roundLabel = (lang: Lang, n: number) =>
  translate('scoreSheet.round', { round: n }, lang);
