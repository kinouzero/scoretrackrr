import { isScoreSheet, scoreSheetSpec } from './score-sheets';
import { SIX_NIMMT_MAX_PLAYERS } from './six-nimmt';

export interface GameLineup {
  min: number;
  max: number;
  teams: 'none' | 'optional' | 'only';
}

// The catalog, match setup and validation of synced fixtures use the same participant limits.
export function gameLineup(gameId: string): GameLineup {
  if (isScoreSheet(gameId)) {
    const { min, max, teams } = scoreSheetSpec(gameId);
    return { min, max, teams: teams ? 'only' : 'none' };
  }
  switch (gameId) {
    case 'petanque':
    case 'darts':
    case 'cricket':
    case 'molkky':
      return { min: 2, max: 16, teams: 'optional' };
    case 'times-up':
      return { min: 2, max: 6, teams: 'only' };
    case '6-qui-prend':
      return { min: 2, max: SIX_NIMMT_MAX_PLAYERS, teams: 'none' };
    case 'skull-king':
      return { min: 2, max: 8, teams: 'none' };
    case 'flip-7':
      return { min: 3, max: 16, teams: 'none' };
    case 'yams':
      return { min: 1, max: 16, teams: 'none' };
    default:
      return { min: 2, max: 16, teams: 'none' };
  }
}
