import type { gameCatalog } from '#lib/domain/games/catalog';

type GameId = (typeof gameCatalog)[number]['id'];
type Cell = readonly [columns: 3 | 4, column: number, row: number];

// Both sheets have three rows. Coordinates are zero-based, starting at the top left.
const cells: Record<GameId, Cell> = {
  '421': [4, 0, 0],
  '5000-10000': [4, 1, 0],
  '6-qui-prend': [4, 2, 0],
  'seven-wonders': [4, 3, 0],
  belote: [4, 0, 1],
  cricket: [4, 1, 1],
  dominoes: [4, 2, 1],
  'flip-7': [4, 3, 1],
  molkky: [4, 0, 2],
  petanque: [4, 1, 2],
  qwixx: [4, 2, 2],
  rummy: [4, 3, 2],

  scrabble: [3, 0, 0],
  'skull-king': [3, 1, 0],
  skyjo: [3, 2, 0],
  tarot: [3, 0, 1],
  'times-up': [3, 1, 1],
  clever: [3, 2, 1],
  uno: [3, 0, 2],
  darts: [3, 1, 2],
  yams: [3, 2, 2],
};

export function gameArtwork(game: string) {
  if (!Object.hasOwn(cells, game)) return;
  const [columns, column, row] = cells[game as GameId];
  return { columns, position: `${(column * 100) / (columns - 1)}% ${row * 50}%` };
}
