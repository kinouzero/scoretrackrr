import { matchOptions } from '#lib/application/match-options';
import { gameCatalog } from '#lib/domain/games/catalog';
import type { MatchRecord } from '#lib/domain/records';
import { translate } from '#lib/i18n/index';
import { tableRows } from './club';
import { competitionViews } from './competitions';
import { gameOptions } from './games';
import {
  dartsPracticeId,
  favoriteRecord,
  find,
  tables,
  teamMembers,
  type Library,
} from './library';
import { type createMatchList, detail, gameName, livePatch, sides } from './matches';
import { deckCatalog } from './party';
import type { Lang } from './types';

// A repeat uses today's names, the original rules and order, and a fresh cork.
function quickPreview(match: MatchRecord | undefined, lang: Lang) {
  if (!match) return;
  return {
    quickId: match.id,
    quickParticipants: sides(match)
      .map((side) => side.name)
      .join(' · '),
    quickSettings: matchOptions(match)
      .filter(({ key }) => key !== 'participants' && key !== 'dartsCork')
      .map(({ key, values }) => translate('matchOptions.' + key, values, lang))
      .join(' · '),
  };
}

// A patch always replaces the selected scorecard. It cannot change profiles,
// favorites, table assignments or historical stats. All other operations
// (including a finish or a correction that reopens play) get a full view.
const liveCommands = new Set(['partyCard', 'board', 'remote', 'undo', 'correct', 'score']);

export function renderView(
  lib: Library,
  lang: Lang,
  matchList: ReturnType<typeof createMatchList>,
  match: MatchRecord | undefined,
  op: string,
  checkoutPage?: number,
  original?: MatchRecord,
  compactMatches = false,
) {
  if (
    original &&
    match &&
    original !== match &&
    original.id === match.id &&
    liveCommands.has(op) &&
    original.status === 'in_progress' &&
    match.status === 'in_progress'
  ) {
    const linked = lib.data.competitions?.some((event) => event.matchIds.includes(match.id));
    if (compactMatches && !linked) return { patch: livePatch(lib, match, lang) };
    const { matches } = matchList(lib, lang);
    const position = compactMatches ? matches.findIndex((row) => row.id === match.id) : -1;
    return {
      patch: {
        match: detail(lib, match, lang),
        ...(position >= 0 ? { updatedMatch: matches[position], position } : { matches }),
        competitions: linked ? competitionViews(lib, matches) : undefined,
      },
    };
  }
  const card = match && detail(lib, match, lang, op === 'match' ? checkoutPage : undefined);
  if (original && match === original && (op === 'match' || liveCommands.has(op))) {
    return { patch: { match: card } };
  }
  const t = tables(lib);
  const { quick, ...list } = matchList(lib, lang);
  const games = gameCatalog.map(({ id }) => ({
    id,
    ...quickPreview(quick[id], lang),
    name: gameName(id, lang),
    kind: translate('games.kinds.' + (id === 'cricket' ? 'darts' : id), {}, lang),
    description: translate('games.descriptions.' + id, {}, lang),
    favorite: !!find(t.games, id).favorite,
    ...gameOptions(id, lang),
  }));
  const players = t.players
    .filter((p) => !p.deletedAt && !p.archivedAt)
    .map((p) => ({
      id: p.id,
      name: p.displayName,
      email: p.email,
      photo: p.avatarImage,
      avatar: p.avatar ?? 'initials',
      color: p.color,
    }));
  const teams = t.teams
    .filter((g) => !g.deletedAt && !g.archivedAt)
    .map((g) => ({ id: g.id, name: g.name, color: g.color, members: teamMembers(g) }));
  return {
    view: {
      games,
      dartsPractice: {
        id: dartsPracticeId,
        name: translate('games.names.darts-practice', {}, lang),
        kind: translate('games.kinds.darts', {}, lang),
        description: translate('games.descriptions.darts-practice', {}, lang),
        favorite: !!favoriteRecord(t.games, dartsPracticeId).favorite,
      },
      partyDecks: deckCatalog(lib),
      players,
      teams,
      ...list,
      playTables: tableRows(lib),
      friendGroups: lib.data.friendGroups ?? [],
      competitions: competitionViews(lib, list.matches),
      match: card,
    },
  };
}
