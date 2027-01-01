import { statePatch } from './state-patch';
import { mergePlayers, MergeConflict } from './merge';
import { BackupLimitError } from '#lib/storage/backup';
import { dartsLab } from './darts-lab';
import { dartAudience, scorecard } from './board';
export { createCameraAnalyzer } from './optics';
import { remoteScore } from './remote';
import { dealCards, manageDeck, playCard, pruneDeals, reconcileCards } from './party';
import { insights } from './insights';
import { BracketConflict } from '#lib/storage/competitions';
import {
  CompetitionError,
  changeNight,
  voteNight,
  newCompetition,
  playFixture,
  removeCompetition,
  finishNight,
  detachMatch,
  validateRosterChange,
  validateCompetitionEdit,
} from './competitions';
import { setLocale, translate } from '#lib/i18n/index';
import { playerErrorMessage } from '#lib/application/player-errors';
import { teamErrorMessage } from '#lib/application/team-errors';
import { PlayerValidationError } from '#lib/domain/players';
import { TeamValidationError } from '#lib/domain/teams';
import { renderView } from './views';
import { StorageError, validateRecord } from '#lib/storage/errors';
import type { MatchRecord } from '#lib/domain/records';
import { commands } from './games';
import { corrections } from './corrections';
import {
  deletePlayers,
  deleteTeam,
  favoriteRecord,
  find,
  fork,
  replaceFromCloud,
  localFile,
  openLibrary,
  pendingFor,
  portable,
  readCloudLibrary,
  save,
  savePlayer,
  saveTeam,
  tables,
  type Library,
} from './library';
import {
  append,
  create,
  createMatchList,
  historyPage,
  journal,
  libraryOverview,
  preview,
  rematch,
  unlinkSeries,
  removeMatch,
  resume,
  revisions,
  undo,
} from './matches';
import {
  diagnose,
  receive,
  releaseVisit,
  resetVisit,
  revisedVisit,
  restoreVisits,
  rememberVisit,
} from './ble';
import { saveGroup, removeGroup, unlinkTable } from './club';
import type { Lang, Values } from './types';

interface Request {
  firstDay?: number;
  base?: number;
  compactMatches?: boolean;
  compactState?: boolean;
  tableName?: string;
  owner?: string;
  from?: number;
  to?: number;
  count?: number;
  minutes?: number;
  points?: number;
  format: string;
  competitionId?: string;
  repeatId?: string;
  expected?: number;
  op: string;
  lang: Lang;
  state?: string;
  id: string;
  name: string;
  email?: string;
  photo?: string;
  avatar?: import('#lib/domain/players').PlayerAvatar;
  color?: string;
  checkoutPage?: number;
  page?: number;
  sequence?: number;
  entryRevision?: string;
  cardRevision?: string;
  revision?: string;
  groups: { name: string; color?: string; members: string[] }[];
  members: string[];
  matchId?: string;
  gameId: string;
  values?: Values;
  teams?: boolean;
  action: string;
  frame: string;
  data: string;
}

export function createSession() {
  const matchList = createMatchList();
  let current: Library | undefined;
  let revision = 0;
  let savedState: string | undefined;
  let language: Lang | undefined;
  let lastVisit = resetVisit();
  return function scoretrackrr(input: string): string {
    let lang: Lang = 'en';
    try {
      const req: Request = JSON.parse(input);
      lang = req.lang === 'fr' ? 'fr' : 'en';
      setLocale(lang);
      const { op, id, values = {} } = req;
      if (op === 'diagnose') return JSON.stringify({ ok: true, ...diagnose(req.frame) });
      // An isolated worker can inspect a cloud copy without initializing or replacing a session.
      if (op === 'inspect') {
        const source = req.data === undefined ? current : readCloudLibrary(req.data);
        validateRecord(source !== undefined);
        return JSON.stringify({ ok: true, overview: libraryOverview(source, lang) });
      }
      if (!current && op !== 'init') throw new Error('init required');
      if (op === 'insights') return JSON.stringify({ ok: true, ...insights(current!, req) });
      if (op === 'dartsLab')
        return JSON.stringify({
          ok: true,
          lab: dartsLab(current!, req.action, values, lang, req.data),
        });
      // Periodic sync needs only the portable bytes. Rendering would duplicate avatars and scores.
      if (op === 'snapshot') return JSON.stringify({ ok: true, export: portable(current!) });
      const read =
        ['view', 'match', 'history', 'export', 'preview'].includes(op) ||
        (op === 'board' && req.frame === 'READY');
      let lib = op === 'init' ? openLibrary(req.state) : read ? current! : fork(current!);
      let changed = !read;
      const marker = pendingFor(lib, id);
      const visit =
        marker && lastVisit.id !== id ? { ...marker, locked: true, physical: true } : lastVisit;
      let nextVisit = visit;
      let boardWrites: number[][] | undefined;
      let sound: string | undefined;
      let turnChanged = false;
      let match: MatchRecord | undefined;
      let original: MatchRecord | undefined;
      let savedId: string | undefined;
      const at = lib.data.exportedAt;
      const t = tables(lib);
      switch (op) {
        case 'init':
          restoreVisits(lib);
          nextVisit = resetVisit();
          break;
        case 'export':
        case 'view':
          break;
        case 'replace':
          lib = replaceFromCloud(lib, req.data);
          restoreVisits(lib, current);
          nextVisit = resetVisit();
          break;
        case 'partyDeck':
          savedId = manageDeck(lib, req);
          lib.data.exportedAt = current!.data.exportedAt;
          break;
        case 'player':
          ({ savedId, changed } = savePlayer(lib, req, at));
          break;
        case 'team':
          ({ savedId, changed } = saveTeam(lib, req, at));
          if (changed) validateRosterChange(lib);
          break;
        case 'createTeams': {
          const groups = req.groups;
          validateRecord(Array.isArray(groups) && groups.length >= 2);
          const members = groups.flatMap((group) => group.members);
          validateRecord(new Set(members).size === members.length);
          for (const { name, members, color } of groups)
            saveTeam(lib, { name, members, color }, at);
          break;
        }
        case 'mergePlayers':
          lib = mergePlayers(lib, id, req.owner ?? '');
          savedId = id;
          restoreVisits(lib);
          nextVisit = resetVisit();
          break;
        case 'deletePlayers':
        case 'deletePlayer':
          changed = deletePlayers(lib, op === 'deletePlayer' ? [id] : req.members, at);
          if (changed) validateRosterChange(lib);
          break;
        case 'deleteTeam':
          changed = deleteTeam(lib, id, at);
          if (changed) validateRosterChange(lib);
          break;
        case 'favorite': {
          const game = favoriteRecord(t.games, id);
          save(t.games, {
            ...game,
            favorite: !game.favorite,
            favoriteAt: game.favorite ? undefined : at,
          });
          break;
        }
        case 'friendGroup':
          savedId = saveGroup(lib, req);
          break;
        case 'deleteGroup':
          removeGroup(lib, id);
          break;
        case 'closeTable': {
          const row = find(t.matches, id);
          validateRecord(!!lib.data.playTables?.some((t) => t.matchId === id));
          if (row.status === 'in_progress') append(lib, row, [{ type: 'pause' }]);
          unlinkTable(lib, id);
          if (nextVisit.id === id) nextVisit = resetVisit();
          break;
        }
        case 'competition':
          savedId = newCompetition(
            lib,
            req.name,
            req.format,
            req.teams === true,
            req.members,
            req.gameId,
            req.firstDay,
            req.repeatId,
          );
          break;
        case 'voteNight':
          voteNight(lib, id, req.gameId, req.owner, req.count, req.expected);
          break;
        case 'finishChampionship':
          finishNight(lib, id, 'championship');
          break;
        case 'finishNight':
          finishNight(lib, id);
          break;
        case 'changeNight':
          changed = changeNight(lib, id, req.members, req.expected);
          break;
        case 'deleteCompetition':
          removeCompetition(lib, id);
          break;
        case 'create':
          match =
            req.competitionId !== undefined
              ? playFixture(lib, req.competitionId, req.gameId, values, req.expected)
              : req.repeatId !== undefined
                ? rematch(lib, find(t.matches, req.repeatId), true)
                : create(lib, req.gameId, req.teams === true, req.members, values, req.tableName);
          dealCards(lib, match, values.partyDeck, req.repeatId);
          nextVisit = resetVisit();
          break;
        default: {
          const m = find(t.matches, id);
          original = m;
          const waiting = m.status === 'in_progress' && !!marker;
          if (req.entryRevision !== undefined || req.revision !== undefined) {
            const expected = revisions(m, journal(lib, m), waiting);
            if (
              (req.entryRevision !== undefined && req.entryRevision !== expected.entryRevision) ||
              (req.revision !== undefined && req.revision !== expected.revision)
            )
              return JSON.stringify({ ok: false, error: translate('native.staleEntry', {}, lang) });
          }
          switch (op) {
            case 'partyCard':
              validateRecord(req.revision !== undefined);
              playCard(lib, m, journal(lib, m), req.action, req.cardRevision);
              lib.data.exportedAt = current!.data.exportedAt;
              match = m;
              break;
            case 'history':
              validateRecord(req.revision !== undefined && req.page !== undefined);
              return JSON.stringify({
                ok: true,
                history: historyPage(m, journal(lib, m), req.page),
              });
            case 'match':
              match = m;
              break;
            case 'pause':
            case 'cancel':
              if (op === 'cancel') {
                detachMatch(lib, id);
                unlinkSeries(lib, id);
              }
              match = append(lib, m, [{ type: op }]);
              if (visit.id === id && op === 'cancel') nextVisit = resetVisit();
              break;
            case 'resume':
              match = resume(lib, m);
              nextVisit = visit.id === id && visit.locked ? visit : resetVisit(m.id);
              break;
            case 'undo':
            case 'remote': {
              if (op === 'remote') {
                validateRecord(m.status === 'in_progress' && typeof req.entryRevision === 'string');
                if (req.action === 'next') {
                  validateRecord(m.rulesSnapshot.gameId === 'darts');
                  const result = receive(lib, m, 'BTN@', visit);
                  match = result.match;
                  nextVisit = result.visit;
                  boardWrites = result.boardWrites;
                  sound = result.sound;
                  turnChanged = result.turnChanged;
                  if (match === m) lib.data.exportedAt = current!.data.exportedAt;
                  break;
                }
                validateRecord(req.action === 'undo' || (req.action === 'score' && !waiting));
              }
              if (op === 'undo' || req.action === 'undo') {
                match = undo(lib, m);
                nextVisit = revisedVisit(lib, match, visit, 'undo');
              } else {
                match = append(lib, m, remoteScore(m, journal(lib, m), req));
                nextVisit = resetVisit(m.id);
              }
              if (m.rulesSnapshot.gameId === 'darts' && match.status === 'in_progress')
                boardWrites = receive(lib, match, 'READY', nextVisit).boardWrites;
              break;
            }
            case 'rematch':
              match = rematch(lib, m);
              dealCards(lib, match, undefined, m.id);
              nextVisit = resetVisit();
              break;
            case 'deleteMatch':
              detachMatch(lib, id);
              removeMatch(lib, m);
              lib.handoffs.delete(id);
              if (visit.id === id) nextVisit = resetVisit();
              break;
            case 'preview': {
              const show = (line: string) =>
                m.settingsSnapshot.suspense === true
                  ? translate('native.hiddenTotals', {}, lang)
                  : line;
              if (req.action === 'correct') {
                const { revision, sequence, ...input } = values;
                const view = journal(lib, m);
                validateRecord(revision === revisions(m, view, waiting).revision);
                const actions = corrections(m, view, Number(sequence), input);
                const { next, line } = preview(lib, m, actions);
                validateCompetitionEdit(lib, next);
                return JSON.stringify({ ok: true, preview: show(line) });
              }
              validateRecord(!waiting || req.action === 'nextLeg');
              const actions = commands(m, journal(lib, m), req.action, values);
              return JSON.stringify({ ok: true, preview: show(preview(lib, m, actions).line) });
            }
            case 'correct': {
              validateRecord(req.revision !== undefined && req.sequence !== undefined);
              const changes = corrections(m, journal(lib, m), req.sequence, values);
              match = append(lib, m, changes);
              validateCompetitionEdit(lib, match, true);
              if (m.rulesSnapshot.gameId === 'darts') {
                nextVisit = revisedVisit(lib, match, visit, 'correct');
                if (match.status === 'in_progress')
                  boardWrites = receive(lib, match, 'READY', nextVisit).boardWrites;
              }
              break;
            }
            case 'score':
              validateRecord(m.status === 'in_progress');
              if (req.action === 'handoff') {
                nextVisit = releaseVisit(lib, m);
                turnChanged = true;
                lib.data.exportedAt = current!.data.exportedAt;
                match = m;
                break;
              }
              validateRecord(!waiting || req.action === 'nextLeg');
              match = append(lib, m, commands(m, journal(lib, m), req.action, values));
              nextVisit = resetVisit(m.id);
              if (req.action === 'nextLeg')
                boardWrites = receive(lib, match, 'READY', nextVisit).boardWrites;
              break;
            case 'board': {
              const response = receive(lib, m, req.frame, visit);
              match = response.match;
              // Only board input establishes a physical session. Voice commands
              // also use BTN and READY for scoring and light feedback.
              nextVisit = { ...response.visit, physical: true };
              // Compare the lock on this table, even when the previous frame came from another.
              changed = match !== m || waiting !== nextVisit.locked;
              // Releasing the board lock is local and must not trigger an iCloud diff.
              if (match === m && changed) lib.data.exportedAt = current!.data.exportedAt;
              boardWrites = response.boardWrites;
              sound = response.sound;
              turnChanged = response.turnChanged;
              break;
            }
            default:
              throw new StorageError('invalid_record');
          }
          if (m.rulesSnapshot.gameId === 'times-up' && match?.id === m.id && match !== m) {
            const action = op === 'score' || op === 'remote' ? req.action : op;
            reconcileCards(lib, m, journal(lib, m), journal(lib, match), action, req.cardRevision);
          }
        }
      }
      if (changed) {
        if (op === 'cancel' || op === 'deleteMatch' || op === 'replace')
          pruneDeals(lib, op === 'replace' ? current : undefined);
        if (match?.id === nextVisit.id && match.status === 'finished') nextVisit = resetVisit();
        if (match) rememberVisit(lib, nextVisit, match);
      } else lib = current!;
      if (!match && req.matchId) match = tables(lib).matches.find((m) => m.id === req.matchId);
      const state = changed ? localFile(lib) : undefined;
      const delta =
        state && savedState && req.compactState && req.base === revision && original
          ? statePatch(savedState, state)
          : undefined;
      // The board button may record synthetic misses. Only react to an actual score.
      const throwRecorded =
        (op === 'board' && sound && sound !== 'next') ||
        (op === 'remote' && req.action === 'score') ||
        (op === 'score' && req.action !== 'handoff');
      let audienceSound: string | undefined;
      if (throwRecorded && match?.rulesSnapshot.gameId === 'darts') {
        const view = journal(lib, match);
        audienceSound = dartAudience(match, view);
        // Manual and spoken scores pass play immediately. Board hits wait for a handoff.
        if (op !== 'board') {
          const completed = scorecard(match, view).completedVisit;
          turnChanged = !!completed && !completed.finish;
        }
      }
      const output = JSON.stringify({
        ok: true,
        state: delta ? undefined : state,
        statePatch: delta,
        savedId,
        migration: op === 'init' ? lib.migration : undefined,
        export: op === 'export' ? portable(lib) : undefined,
        base: req.base === undefined ? undefined : revision + 1,
        ...renderView(
          lib,
          lang,
          matchList,
          match,
          op,
          req.checkoutPage,
          req.base === revision && language === lang ? original : undefined,
          req.compactMatches === true,
        ),
        boardWrites,
        sound,
        audienceSound,
        turnChanged: turnChanged || undefined,
      });
      // Commit only after the entire transaction, including all score rows, validates.
      if (state) savedState = req.compactState ? state : undefined;
      revision++;
      language = lang;
      current = lib;
      lastVisit = nextVisit;
      return output;
    } catch (error) {
      const reason =
        error instanceof PlayerValidationError
          ? playerErrorMessage(error)
          : error instanceof TeamValidationError
            ? teamErrorMessage(error)
            : translate(
                error instanceof MergeConflict
                  ? 'native.mergeConflict'
                  : error instanceof CompetitionError
                    ? error.key
                    : error instanceof BracketConflict
                      ? 'native.bracketConflict'
                      : error instanceof BackupLimitError
                        ? 'native.libraryLimit'
                        : error instanceof StorageError && error.code === 'conflict'
                          ? 'native.conflict'
                          : 'native.invalid',
                {},
                lang,
              );
      return JSON.stringify({ ok: false, error: reason });
    }
  };
}
Object.assign(globalThis, { scoretrackrr: createSession() });
