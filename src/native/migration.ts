import { gameSettings } from '#lib/application/game-settings';
import { isRecord } from '#lib/application/local-preferences';
import { isSetupPreset, MAX_SETUP_PRESETS } from '#lib/application/setup-presets';
import { catalogGameId, gameCatalog } from '#lib/domain/games/catalog';
import type { Tables } from './library';
import { readFields } from './fields';
import { configuredRules, gameOptions } from './options';
import type { Values } from './types';

export interface Migration {
  theme?: string;
  setups: Record<string, Values>;
  orders: Record<string, string[]>;
}

// 0.2 kept a list of named setups. Recover the last usable options and their
// matching lineup together. A broken entry must not discard the other games.
export function priorSetups(
  raw: unknown,
  records: Pick<Tables, 'players' | 'teams' | 'gameVersions'>,
): Migration {
  const result: Migration = { setups: {}, orders: {} };
  if (typeof raw !== 'string' || raw.length > 100000) return result;
  let presets: unknown;
  try {
    presets = JSON.parse(raw);
  } catch {
    return result;
  }
  if (!Array.isArray(presets) || presets.length > MAX_SETUP_PRESETS) return result;
  const versions = new Map(records.gameVersions.map((v) => [v.id, v]));
  const players = new Set(records.players.filter((p) => !p.deletedAt).map((p) => p.id));
  const groups = new Set(records.teams.filter((t) => !t.deletedAt).map((t) => t.id));
  for (const preset of presets) {
    if (!isSetupPreset(preset)) continue;
    const { gameId, options: old } = preset;
    const version = typeof old.versionId === 'string' ? versions.get(old.versionId) : undefined;
    const id =
      gameId === 'darts' && version && catalogGameId(version) === 'cricket' ? 'cricket' : gameId;
    if (!gameCatalog.some((g) => g.id === id) || (version && catalogGameId(version) !== id))
      continue;
    const { options, teams, max, surprisesMax = max } = gameOptions(id, 'en');
    if (!options.length && teams !== 'optional') continue;
    const asTeams = teams === 'only' || (teams === 'optional' && old.mode === 'teams');
    if (old.mode !== undefined && old.mode !== (asTeams ? 'teams' : 'individual')) continue;
    const data = { ...old };
    if (version) for (const { key, enabled } of gameSettings(version)) data[key] = enabled;
    if (id === 'darts' || id === 'cricket') {
      data.start = old.x01Start ?? version?.definition.start;
      if (old.matchMode !== undefined && typeof old.matchMode !== 'boolean') continue;
      if (old.matchMode) {
        if (
          typeof old.legsToWin !== 'number' ||
          old.legsToWin < 2 ||
          (old.legsFormat !== undefined && old.legsFormat !== 'bestOf') ||
          (old.setsToWin !== undefined &&
            (typeof old.setsToWin !== 'number' || old.setsToWin < 2)) ||
          (old.setsFormat !== undefined &&
            (old.setsFormat !== 'bestOf' || old.setsToWin === undefined))
        )
          continue;
        data.legs = (old.legsFormat ?? '') + old.legsToWin;
        if (old.setsToWin !== undefined) data.sets = (old.setsFormat ?? '') + old.setsToWin;
      }
    }
    if (id === 'yams') {
      data.fixedFourKind = old.fourKindFixed;
      if (old.straightPreset === '25/30' || old.straightPreset === '30/40') {
        [data.smallStraight, data.largeStraight] = old.straightPreset.split('/');
      }
    }
    if (id === '6-qui-prend' && isRecord(old.sixOptions)) Object.assign(data, old.sixOptions);
    if (id === 'skull-king' && isRecord(old.skullOptions)) {
      Object.assign(data, old.skullOptions);
      data.rascal = old.skullOptions.scoring === 'rascal';
    }
    const input: Values = {};
    const fields = options.filter((field) => field.id !== 'cork');
    for (const field of fields) {
      const value = data[field.id];
      if (typeof value === 'number' || typeof value === 'boolean' || typeof value === 'string')
        input[field.id] = String(value);
    }
    try {
      const values = readFields(fields, input);
      const { settings } = configuredRules(id, asTeams, values, '');
      const available = asTeams ? groups : players;
      const ids = asTeams ? old.teamIds : old.playerIds;
      const limit = settings.dartsMatch ? 2 : values.expansion === 'surprises' ? surprisesMax : max;
      const selected = Array.isArray(ids)
        ? ids.filter((item): item is string => typeof item === 'string' && available.has(item))
        : [];
      result.setups[id] = { ...values, teams: String(asTeams) };
      result.orders[id] = [...new Set(selected)].slice(0, limit);
    } catch {
      // Invalid optional settings must never block recovery of an otherwise valid match.
    }
  }
  return result;
}
