<script lang="ts">
  import { participantName } from '#lib/domain/participants';
  import { onDestroy, untrack } from 'svelte';
  import {
    dartsFeedback,
    type DartsAward,
    type VisitProgress,
  } from '#lib/domain/games/darts-feedback';
  import { feedbackSettings } from '#lib/application/darts-preferences';
  import GranBoardControls from './GranBoardControls.svelte';
  import { granBoard } from '../application/granboard/session.svelte';
  import { playDartsSound, unlockDartsAudio, stopDartsSound } from '#lib/application/darts-audio';
  import type { BoardHit } from '#lib/application/granboard/protocol';
  import { awardDuration, checkoutLight, cricketLight } from '#lib/application/granboard/feedback';
  import EntrySituation from './EntrySituation.svelte';
  import DartsScoreboard from './DartsScoreboard.svelte';
  import ScorePreview from './ScorePreview.svelte';
  import { entryDraft, entryDraftScope } from '../application/entry-draft.svelte';
  import Icon from './Icon.svelte';
  import MatchActionLabel from './MatchActionLabel.svelte';
  import GameHeader, { type HeaderRenderer } from './GameHeader.svelte';
  import type { MatchRecord } from '#lib/domain/records';
  import { MAX_SCORING_EVENTS, type JournalAction, type JournalView } from '#lib/domain/journal';
  import type { LocalDatabase } from '#lib/storage/database';
  import type { MatchJournal } from '#lib/storage/journal';
  import { bestOfLength, createDartsMatchGame } from '#lib/domain/games/darts-match';
  import CricketGrid from './CricketGrid.svelte';
  import { createCricketGame } from '#lib/domain/games/cricket';
  import { x01CheckoutPage, type CheckoutDart } from '#lib/domain/games/checkouts';
  import { dartsScorecard } from '#lib/domain/games/darts-stats';
  import { createX01Game, dartScore } from '#lib/domain/games/darts';
  import { teamPlayerAt } from '#lib/domain/team-turn';
  import { scoreSlots } from '#lib/domain/score-slots';
  import { petanqueErrorMessage } from '#lib/application/petanque-errors';
  import { EngineError, type EngineState } from '#lib/domain/engine/types';
  import { getLocale, messages } from '#lib/i18n/index';
  let {
    match,
    view,
    database,
    journal,
    selfOnly = false,
    allowedOwnerIds,
    header,
  }: {
    match: MatchRecord;
    view: JournalView;
    database: LocalDatabase;
    journal: Pick<MatchJournal, 'submit'>;
    selfOnly?: boolean;
    allowedOwnerIds?: readonly string[];
    header?: HeaderRenderer;
  } = $props();
  const isCricket = $derived(match.rulesSnapshot.definition.engine === 'cricket');
  const game = $derived(
    isCricket
      ? createCricketGame(match.rulesSnapshot.definition)
      : createX01Game(match.rulesSnapshot.definition),
  );
  const series = $derived(
    match.settingsSnapshot.dartsMatch === undefined
      ? undefined
      : createDartsMatchGame(match.rulesSnapshot.definition, match.settingsSnapshot.dartsMatch),
  );
  const seriesConfig = $derived(game.validateConfig(match.settingsSnapshot.engineConfig));
  const config = $derived(series?.getLegConfig(view.state, seriesConfig) ?? seriesConfig);
  function inspectLeg(state: EngineState, legConfig = config) {
    return game.inspect(series ? series.inspect(state, seriesConfig).legState : state, legConfig);
  }
  const position = $derived(inspectLeg(view.state));
  const progress = $derived(series?.getProgress(view.state, seriesConfig));
  const seriesLabels = $derived.by(() => {
    if (!series) return;
    const { legsToWin, setsToWin, legsFormat, setsFormat } = series.options;
    return {
      legs: messages.dartsBoard.legsToWin(
        legsFormat ? bestOfLength(legsToWin) : legsToWin,
        legsFormat ?? 'firstTo',
      ),
      sets:
        setsToWin === undefined
          ? undefined
          : messages.dartsBoard.setsToWin(
              setsFormat ? bestOfLength(setsToWin) : setsToWin,
              setsFormat ?? 'firstTo',
            ),
    };
  });
  const current = $derived(config.ownerIds[position.turn]!);
  const checkoutPageSize = 6;
  let checkoutPage = $state(0);
  const checkouts = $derived(
    checkoutRoutes(position, current, checkoutPage * checkoutPageSize, checkoutPageSize),
  );
  const suggested = $derived(
    checkoutPage === 0 ? checkouts.routes[0] : checkoutRoutes(position, current).routes[0],
  );
  $effect(() => {
    void position.eventCount;
    checkoutPage = 0;
  });
  function checkoutLabel(dart: CheckoutDart) {
    if (dart.sector === 0) return messages.dartsBoard.miss;
    return dart.sector === 25
      ? dart.multiplier === 2
        ? messages.darts.innerBull
        : messages.darts.outerBull
      : `${messages.darts.shortMultipliers[dart.multiplier - 1]}${dart.sector}`;
  }
  const last = $derived(
    scoreSlots(view.audit)
      .filter((slot) => slot.command)
      .at(-1),
  );
  const status = $derived(view.projection.status);
  const scorecard = $derived(dartsScorecard(match, view.audit));
  const stats = $derived(status === 'finished' ? scorecard.stats : []);
  const cricketPoints = $derived(match.rulesSnapshot.definition.points === true);
  const statsWithPoints = $derived(!isCricket || cricketPoints);
  const statsNumber = $derived(new Intl.NumberFormat(getLocale(), { maximumFractionDigits: 1 }));
  let entryMode = $state<'dart' | 'visit'>('dart');
  let visitTotal = $state(0);
  let doubleFinish = $state(false);
  $effect(() => {
    void position.eventCount;
    visitTotal = 0;
    doubleFinish = false;
  });
  const needsDouble = $derived(
    !isCricket &&
      match.rulesSnapshot.definition.doubleOut === true &&
      visitTotal === position.totals[current],
  );
  let sector = $state(20);
  let multiplier = $state(1);
  let saving = $state(false);
  const connected = $derived(
    !selfOnly &&
      status === 'in_progress' &&
      granBoard.matchId === match.id &&
      granBoard.status === 'connected',
  );
  let armed = $state(false);
  let handoff = $state.raw<{ ownerId: string; result: JournalView }>();
  const displayedPlayer = $derived.by(() => {
    const ownerId = handoff?.ownerId ?? current;
    const visits = scorecard.stats.find((side) => side.id === ownerId)?.visits ?? 0;
    const completed =
      handoff && handoff.result.projection.lastEventSequence <= view.projection.lastEventSequence;
    return teamPlayerAt(match, ownerId, completed ? visits - 1 : visits)?.displayName;
  });
  let boardVersion = 0;
  let boardMatchId = '';
  let boardOwner = '';
  let boardPosition: ReturnType<typeof inspectLeg>;
  let endingVisit = false;
  let remaining = 0;
  let pending: BoardHit[] = [];
  let draining = $state(false);

  function disarm() {
    armed = false;
    pending = [];
    remaining = 0;
    endingVisit = false;
  }
  function checkoutRoutes(
    leg: ReturnType<typeof inspectLeg>,
    ownerId: string,
    offset = 0,
    limit = 1,
  ) {
    return !isCricket
      ? x01CheckoutPage(
          leg.totals[ownerId]!,
          3 - leg.dartsUsed,
          match.rulesSnapshot.definition.doubleOut === true,
          offset,
          limit,
        )
      : { total: 0, routes: [] };
  }
  function boardGuide(leg: ReturnType<typeof inspectLeg>, ownerId: string) {
    if ('marks' in leg) return cricketLight(leg.marks, ownerId, cricketPoints);
    const dart = checkoutRoutes(leg, ownerId).routes[0]?.[0];
    if (dart) return checkoutLight(dart.sector);
  }
  let boardVisit: VisitProgress;
  let celebration = $state<{ award: DartsAward; ownerId: string }>();
  let celebrationTimer: ReturnType<typeof setTimeout>;
  function dismissCelebration() {
    clearTimeout(celebrationTimer);
    if (celebration) stopDartsSound();
    celebration = undefined;
  }
  let disposed = false;
  function silence() {
    stopDartsSound();
    if (connected) granBoard.clearLights(match.id);
    dismissCelebration();
  }
  onDestroy(() => {
    disposed = true;
    disarm();
    silence();
  });

  function giveFeedback(
    before: ReturnType<typeof inspectLeg>,
    next: ReturnType<typeof inspectLeg>,
    ownerId: string,
    visit: VisitProgress,
    hit: BoardHit | undefined,
    result: JournalView,
    manual = false,
  ) {
    const feedback = dartsFeedback(
      before,
      next,
      ownerId,
      visit,
      hit,
      result.projection.status === 'finished',
      cricketPoints,
    );
    const award = feedbackSettings().celebrations ? feedback.award : undefined;
    if (award) {
      celebration = { award, ownerId };
      celebrationTimer = setTimeout(dismissCelebration, awardDuration(award));
    }
    const event = award ?? feedback.outcome;
    playDartsSound(hit, event, manual && !next.dartsUsed && next.status !== 'finished' && !award);
    return { feedback, event };
  }

  function selectBoardVisit(
    ownerId: string,
    version: number,
    leg: ReturnType<typeof inspectLeg>,
    audit = view.audit,
  ) {
    granBoard.pendingHandoff = undefined;
    boardMatchId = match.id;
    boardOwner = ownerId;
    boardPosition = leg;
    // Restoring an undone visit must use the committed audit, even before the view refreshes.
    const visit = leg.dartsUsed
      ? audit === view.audit
        ? scorecard
        : dartsScorecard(match, audit)
      : undefined;
    boardVisit = { darts: visit?.darts ?? [], visitMarks: visit?.visitMarks ?? 0 };
    boardVersion = version;
    remaining = 3 - leg.dartsUsed;
    armed = true;
    granBoard.signalReady(boardGuide(leg, ownerId));
  }
  const canArm = $derived(
    connected &&
      !saving &&
      !draining &&
      !progress?.nextStarterId &&
      view.projection.lastEventSequence < MAX_SCORING_EVENTS,
  );
  function activateBoard() {
    if (disposed || armed || handoff || !canArm || document.hidden) return;
    // A committed leg or visit can reach the board before the live query catches up.
    if (view.projection.lastEventSequence < boardVersion) return;
    const waiting = granBoard.pendingHandoff;
    if (waiting && waiting.scope === entryDraftScope(view)) {
      handoff = { ownerId: waiting.ownerId, result: view };
      return;
    }
    selectBoardVisit(current, view.projection.lastEventSequence, position);
  }
  $effect(() => {
    if (connected) activateBoard();
    else if (armed || handoff) {
      // Manual scoring shares the same celebrations. Only clear a board visit here.
      disarm();
      if (granBoard.matchId !== match.id) handoff = undefined;
      untrack(dismissCelebration);
    }
  });
  function nextPlayer() {
    if (!handoff || !canArm || document.hidden) return;
    unlockDartsAudio();
    dismissCelebration();
    const committed = handoff.result;
    playDartsSound(undefined, 'change');
    handoff = undefined;
    // The board button can arrive before Dexie has delivered the new position.
    if (committed.projection.lastEventSequence > view.projection.lastEventSequence)
      armCommittedVisit(committed, match.id);
    else selectBoardVisit(current, view.projection.lastEventSequence, position);
  }
  async function startNextLeg() {
    const starter = progress?.nextStarterId;
    if (
      !starter ||
      selfOnly ||
      saving ||
      draining ||
      status !== 'in_progress' ||
      view.projection.lastEventSequence >= MAX_SCORING_EVENTS
    )
      return;
    const matchId = match.id;
    const result = await act({ type: 'record', ownerId: starter, values: { nextLeg: 1 } });
    if (result) armCommittedVisit(result, matchId);
  }
  function armCommittedVisit(result: JournalView, matchId: string) {
    if (
      result.projection.status !== 'in_progress' ||
      result.projection.lastEventSequence >= MAX_SCORING_EVENTS ||
      match.id !== matchId ||
      granBoard.matchId !== matchId ||
      granBoard.status !== 'connected' ||
      document.hidden ||
      series?.getProgress(result.state, seriesConfig).nextStarterId
    )
      return;
    const legConfig = series?.getLegConfig(result.state, seriesConfig) ?? seriesConfig;
    const next = inspectLeg(result.state, legConfig);
    selectBoardVisit(
      legConfig.ownerIds[next.turn]!,
      result.projection.lastEventSequence,
      next,
      result.audit,
    );
  }
  function boardNext() {
    if (
      !connected ||
      document.hidden ||
      dialog?.open ||
      status !== 'in_progress' ||
      (saving && !draining)
    )
      return;
    if (progress?.nextStarterId) {
      void startNextLeg();
      return;
    }
    if (!armed) {
      nextPlayer();
      return;
    }
    endingVisit = true;
    void drainBoard();
  }
  function boardHit(hit: BoardHit) {
    // The relay can deliver its first hit in the same task as the ready event.
    if (!armed) activateBoard();
    if (
      !connected ||
      !armed ||
      endingVisit ||
      dialog?.open ||
      status !== 'in_progress' ||
      document.hidden ||
      boardMatchId !== match.id ||
      remaining <= 0
    )
      return;
    remaining--;
    pending.push(hit);
    void drainBoard();
  }
  async function drainBoard() {
    if (draining) return;
    draining = true;
    try {
      // Serialize scoring and the button behind hits already received for the same player.
      while (armed && (pending.length > 0 || endingVisit)) {
        const hit = pending.shift();
        const light = hit ? granBoard.captureLight() : undefined;
        const result = await act(
          { type: 'record', ownerId: boardOwner, values: hit ?? { sector: 0, multiplier: 1 } },
          boardVersion,
          true,
        );
        // A hit committed just as the page was hidden still ends the visit.
        if (!result || granBoard.matchId !== match.id) {
          disarm();
          break;
        }
        const legConfig = series?.getLegConfig(result.state, seriesConfig) ?? seriesConfig;
        const next = inspectLeg(result.state, legConfig);
        if (hit && !document.hidden && (armed || result.projection.status === 'finished')) {
          const { feedback, event } = giveFeedback(
            boardPosition,
            next,
            boardOwner,
            boardVisit,
            hit,
            result,
          );
          boardVisit = feedback;
          light?.(hit, event, next.dartsUsed > 0 ? boardGuide(next, boardOwner) : undefined);
        }
        boardPosition = next;
        const version = result.projection.lastEventSequence;
        if (
          result.projection.status !== 'in_progress' ||
          series?.getProgress(result.state, seriesConfig).nextStarterId ||
          version >= MAX_SCORING_EVENTS
        ) {
          disarm();
          break;
        }
        if (next.dartsUsed === 0) {
          const readyNext = endingVisit;
          disarm();
          if (readyNext) {
            dismissCelebration();
            playDartsSound(undefined, 'change');
            selectBoardVisit(legConfig.ownerIds[next.turn]!, version, next, result.audit);
          } else {
            granBoard.pendingHandoff = { ownerId: boardOwner, scope: entryDraftScope(result) };
            handoff = { ownerId: boardOwner, result };
          }
          break;
        }
      }
    } finally {
      draining = false;
    }
  }
  let error = $state('');
  let prompt = $state<JournalAction | null>(null);
  let promptVersion = $state(0);
  let dialog: HTMLDialogElement;
  const owner = (id: string) => participantName(match, id);
  async function act(
    action: JournalAction,
    version = view.projection.lastEventSequence,
    fromBoard = false,
  ) {
    if (saving) return;
    if (!fromBoard && action.type !== 'undo') {
      disarm();
      handoff = undefined;
    }
    saving = true;
    error = '';
    if (action.type === 'pause' || action.type === 'cancel' || action.type === 'undo') silence();
    else dismissCelebration();
    const matchId = match.id;
    const actorPlayerId = view.authority.playerId;
    try {
      const deviceId = await database.readOrCreateDeviceId(crypto.randomUUID());
      if (disposed || match.id !== matchId || (fromBoard && !armed)) return;
      const result = await journal.submit({
        matchId,
        eventId: crypto.randomUUID(),
        commandId: crypto.randomUUID(),
        expectedVersion: version,
        actorPlayerId,
        deviceId,
        timestamp: new Date().toISOString(),
        action,
      });
      if (disposed || match.id !== matchId) return;
      boardVersion = result.projection.lastEventSequence;
      if (dialog?.open) dialog.close();
      return result;
    } catch (failure) {
      error =
        failure instanceof EngineError ? messages.darts.invalid : petanqueErrorMessage(failure);
    } finally {
      saving = false;
    }
  }
  function confirm(action: JournalAction) {
    if (saving || draining) return;
    prompt = action;
    promptVersion = view.projection.lastEventSequence;
    dialog.showModal();
  }
  async function submitConfirmation() {
    const action = prompt;
    if (!action || saving) return;
    const matchId = match.id;
    const restoreBoard =
      action.type === 'undo' &&
      connected &&
      (armed || Boolean(handoff) || Boolean(progress?.nextStarterId));
    const result = await act(action, promptVersion);
    if (!result || action.type !== 'undo' || match.id !== matchId) return;
    disarm();
    handoff = undefined;
    if (restoreBoard) armCommittedVisit(result, matchId);
  }
  const manualEntry = $derived(
    status === 'in_progress' && !connected && !handoff && !progress?.nextStarterId,
  );
  const byVisit = $derived(!isCricket && entryMode === 'visit');
  async function record(event: SubmitEvent) {
    event.preventDefault();
    if (!manualEntry) return;
    unlockDartsAudio();
    const before = position;
    const ownerId = current;
    const visit = scorecard;
    const hit = { sector, multiplier };
    const soundHit = byVisit ? (visitTotal === 0 ? { sector: 0, multiplier: 1 } : undefined) : hit;
    const result = await act({
      type: 'record',
      ownerId: current,
      values: byVisit ? { total: visitTotal, checkout: needsDouble && doubleFinish ? 1 : 0 } : hit,
    });
    if (result) {
      const legConfig = series?.getLegConfig(result.state, seriesConfig) ?? seriesConfig;
      const next = inspectLeg(result.state, legConfig);
      giveFeedback(before, next, ownerId, visit, soundHit, result, true);
    }
  }
  const draft = entryDraft(
    () => `${match.id}:darts`,
    () => entryDraftScope(view),
    () => ({ entryMode, visitTotal, doubleFinish, sector, multiplier }),
    (data) => {
      entryMode = data.entryMode;
      visitTotal = data.visitTotal;
      doubleFinish = data.doubleFinish;
      sector = data.sector;
      multiplier = data.multiplier;
    },
  );
</script>

<svelte:document
  onvisibilitychange={() => {
    if (document.hidden) {
      disarm();
      silence();
    } else activateBoard();
  }}
/>

{#if manualEntry && draft.recovered}<p class="draft-notice" role="status">
    {messages.play.draftRecovered}
  </p>{/if}

{#snippet actions()}
  {#if !selfOnly}
    {#if status === 'draft'}<button
        class="button"
        disabled={saving}
        onclick={() => act({ type: 'start' })}><Icon name="play" />{messages.matches.start}</button
      >{/if}
    {#if status === 'paused'}<button
        class="button"
        disabled={saving}
        onclick={() => act({ type: 'resume' })}
        ><Icon name="play" />{messages.matches.resume}</button
      >{/if}
    {#if last && status !== 'cancelled'}<button
        class="button secondary"
        disabled={saving || draining}
        onclick={() => confirm({ type: 'undo', targetEventId: last!.revisionId })}
        ><MatchActionLabel icon="undo" label={messages.four21.undo} /></button
      >{/if}
    {#if status === 'in_progress'}<button
        class="button secondary"
        disabled={saving}
        onclick={() => act({ type: 'pause' })}
        ><MatchActionLabel icon="pause" label={messages.matches.pause} /></button
      >{/if}
    {#if status !== 'cancelled' && status !== 'finished'}<button
        class="button secondary"
        disabled={saving}
        onclick={() => confirm({ type: 'cancel' })}
        ><MatchActionLabel icon="cancel" label={messages.matches.cancel} /></button
      >{/if}
    {#if status === 'in_progress'}
      {#key match.id}
        <GranBoardControls matchId={match.id} onhit={boardHit} onnext={boardNext} {armed} />
      {/key}
    {/if}
  {/if}
{/snippet}

{#snippet sideDetail(id: string)}
  {#if progress}
    {@const wins = progress.wins[id] ?? 0}
    <span
      class="side-wins"
      role="group"
      aria-label={progress.sets
        ? messages.dartsMatch.setScore(owner(id), progress.sets[id] ?? 0, wins)
        : messages.dartsMatch.score(owner(id), wins)}
    >
      {#if progress.sets}<span>{messages.dartsBoard.setsWon(progress.sets[id] ?? 0)}</span>{/if}
      <span>{messages.dartsBoard.legsWon(wins)}</span>
    </span>
  {/if}
{/snippet}

{#snippet seriesSummary()}
  {#if progress && series && seriesLabels}<section
      class="legs-summary"
      aria-labelledby="legs-title"
    >
      <h3 id="legs-title">{messages.dartsMatch.title}</h3>
      <p>
        {seriesLabels.sets === undefined
          ? messages.dartsMatch.format(seriesLabels.legs, progress.number)
          : messages.dartsMatch.setFormat(seriesLabels.sets, progress.setNumber, progress.number)}
      </p>
      <p>
        {series.options.startingRule === 'alternate'
          ? messages.dartsMatch.alternate
          : messages.dartsMatch.loser}
      </p>
      {#if progress.setWinnerId}<p role="status">
          {messages.dartsMatch.setWinner(owner(progress.setWinnerId))}
        </p>
      {:else if progress.legWinnerId}<p role="status">
          {messages.dartsMatch.legWinner(owner(progress.legWinnerId))}
        </p>{/if}
      {#if progress.nextStarterId}<p>
          {messages.dartsMatch.nextStarter(owner(progress.nextStarterId))}
        </p>
        {#if status === 'in_progress' && !selfOnly}<button
            class="button"
            disabled={saving || view.projection.lastEventSequence >= MAX_SCORING_EVENTS}
            onclick={startNextLeg}
            ><Icon name="arrow-right" />{progress.setWinnerId
              ? messages.dartsMatch.nextSet(progress.setNumber + 1)
              : messages.dartsMatch.nextLeg(progress.number + 1)}</button
          >{/if}{/if}
    </section>{/if}
{/snippet}

{#snippet handoffButton()}
  <button class="button secondary handoff-action" disabled={!canArm} onclick={nextPlayer}>
    <Icon name="arrow-right" />{messages.granboard.nextPlayer}
  </button>
{/snippet}

{#snippet scoreboard()}
  {@const moving = handoff?.ownerId ?? current}
  {@const completed = handoff ? scorecard.sides.get(moving)?.recent.at(-1) : undefined}
  {#if celebration}
    <p class="darts-award" role="status">
      <Icon name="darts" />{owner(celebration.ownerId)} · {messages.dartsAwards[celebration.award]}
    </p>
  {/if}
  <DartsScoreboard
    {match}
    ownerIds={config.ownerIds}
    totals={position.totals}
    active={moving}
    next={progress?.nextStarterId ??
      (handoff ? current : config.ownerIds[(position.turn + 1) % config.ownerIds.length])}
    name={owner}
    headline={handoff
      ? messages.granboard.visitComplete(owner(moving))
      : messages.four21.turn(owner(current))}
    detail={handoff
      ? messages.granboard.waitForButton
      : 'visitStart' in position
        ? messages.darts.visit(position.dartsUsed + 1, position.visitStart)
        : messages.cricket.visit(position.dartsUsed + 1)}
    teamPlayer={displayedPlayer}
    {scorecard}
    checkout={!handoff && !progress?.nextStarterId ? suggested : undefined}
    darts={completed?.darts ?? scorecard.darts}
    aggregate={completed?.total}
    points={statsWithPoints}
    marks={'marks' in position ? position.marks : undefined}
    {seriesLabels}
    {sideDetail}
    leg={progress?.number}
    set={progress?.sets ? progress.setNumber : undefined}
    {connected}
    awaiting={Boolean(handoff || progress?.nextStarterId)}
    label={checkoutLabel}
    continuation={handoff ? handoffButton : undefined}
  />
  {#if !isCricket && !handoff && !progress?.nextStarterId}<aside
      class="checkout-panel"
      aria-labelledby="checkouts-title"
      aria-live="polite"
    >
      <h4 id="checkouts-title">
        <Icon name="darts" />{messages.darts.checkouts(3 - position.dartsUsed)}
      </h4>
      {#if checkouts.total}
        <ul class="checkout-routes" role="list">
          {#each checkouts.routes as route (route
            .map((dart) => `${dart.sector}-${dart.multiplier}`)
            .join(','))}
            <li>
              {#each route as dart, index (index)}
                {#if index > 0}<span class="checkout-arrow"><Icon name="arrow-right" /></span>{/if}
                <span class="checkout-dart" class:checkout-finish={index === route.length - 1}
                  >{#if dart.sector === 25}<span class="sr-only">{checkoutLabel(dart)}</span><span
                      aria-hidden="true"
                      >{dart.multiplier === 2
                        ? messages.darts.shortInnerBull
                        : messages.darts.shortOuterBull}</span
                    >{:else}{checkoutLabel(dart)}{/if}</span
                >
              {/each}
            </li>
          {/each}
        </ul>
        {#if checkouts.total > checkoutPageSize}
          <div class="checkout-pagination">
            <button
              type="button"
              class="button secondary"
              aria-label={messages.darts.previousCheckouts}
              disabled={checkoutPage === 0}
              onclick={() => checkoutPage--}><Icon name="arrow-left" /></button
            >
            <p>
              {messages.darts.checkoutCount(
                checkoutPage + 1,
                Math.ceil(checkouts.total / checkoutPageSize),
                checkouts.total,
              )}
            </p>
            <button
              type="button"
              class="button secondary"
              aria-label={messages.darts.nextCheckouts}
              disabled={(checkoutPage + 1) * checkoutPageSize >= checkouts.total}
              onclick={() => checkoutPage++}><Icon name="arrow-right" /></button
            >
          </div>
        {/if}
      {:else}
        <p>{messages.darts.noCheckout}</p>
      {/if}
    </aside>{/if}
{/snippet}

<GameHeader
  renderer={header}
  {actions}
  scoreboard={status === 'in_progress' ? scoreboard : undefined}
  {sideDetail}
/>

{#snippet gameInfo()}
  {#if status === 'finished' || status === 'cancelled' || progress?.nextStarterId}
    {@render seriesSummary()}
  {:else if status !== 'in_progress'}<EntrySituation {status}>
      <div class="situation-player situation-active">
        <h3>
          {handoff
            ? messages.granboard.visitComplete(owner(handoff.ownerId))
            : messages.four21.turn(owner(current))}
        </h3>
        {#if displayedPlayer}<p role="status">
            <strong>{messages.generic.activeTeamPlayer(displayedPlayer)}</strong>
          </p>{/if}
        <p aria-live="polite">
          {handoff
            ? messages.granboard.waitForButton
            : 'visitStart' in position
              ? messages.darts.visit(position.dartsUsed + 1, position.visitStart)
              : messages.cricket.visit(position.dartsUsed + 1)}
        </p>
      </div>
      <div class="situation-phase">
        {@render seriesSummary()}
      </div>
    </EntrySituation>{/if}
  {#if stats.length}
    <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
    <div class="grid-scroll" role="region" aria-label={messages.dartsStats.title} tabindex="0">
      <table>
        <caption>{messages.dartsStats.title}</caption>
        <thead>
          <tr>
            <th scope="col">{messages.dartsStats.side}</th>
            <th scope="col">{messages.dartsStats.visits}</th>
            {#if statsWithPoints}
              <th scope="col">{messages.dartsStats.points}</th>
              <th scope="col">{messages.dartsStats.best}</th>
              <th scope="col">{messages.dartsStats.average}</th>
            {/if}
            {#if isCricket}
              <th scope="col">{messages.dartsStats.marks}</th>
            {:else}
              <th scope="col">{messages.dartsStats.busts}</th>
            {/if}
          </tr>
        </thead>
        <tbody>
          {#each stats as row (row.id)}
            <tr>
              <th scope="row">{owner(row.id)}</th>
              <td>{statsNumber.format(row.visits)}</td>
              {#if statsWithPoints}
                <td>{statsNumber.format(row.points)}</td>
                <td>{statsNumber.format(row.best)}</td>
                <td>{row.visits ? statsNumber.format(row.points / row.visits) : '—'}</td>
              {/if}
              {#if isCricket}
                <td>{statsNumber.format(row.marks)}</td>
              {:else}
                <td>{statsNumber.format(row.busts)}</td>
              {/if}
            </tr>
          {/each}
        </tbody>
      </table>
    </div>
  {/if}
  {#if status !== 'in_progress' && 'marks' in position}
    <CricketGrid ownerIds={config.ownerIds} name={owner} marks={position.marks} />
  {/if}
  {#if 'bust' in position && position.bust}<p role="status">{messages.darts.bust}</p>{/if}
{/snippet}

{#if connected}
  {@render gameInfo()}
{:else}
  <section
    class="game-play-area stack"
    class:darts-entry={manualEntry}
    aria-labelledby="darts-title"
  >
    <h2 id="darts-title">
      {header
        ? messages.matches.scoreEntry
        : isCricket
          ? messages.cricket.title
          : messages.darts.title}
    </h2>

    {@render gameInfo()}
    {#if manualEntry}
      {#if !isCricket}<div class="game-field entry-mode">
          <label for="dart-entry-mode">{messages.darts.entryMode}</label><select
            id="dart-entry-mode"
            bind:value={entryMode}
            ><option value="dart">{messages.darts.perDart}</option><option value="visit"
              >{messages.darts.perVisit}</option
            ></select
          >
        </div>{/if}
      {#if !selfOnly || allowedOwnerIds?.includes(current)}
        <form class="stack dart-form" class:per-dart={!byVisit} onsubmit={record}>
          {#if byVisit}
            <div class="game-field">
              <label for="visit-total">{messages.darts.visitTotal(3 - position.dartsUsed)}</label
              ><input
                id="visit-total"
                type="number"
                inputmode="numeric"
                min="0"
                max={(3 - position.dartsUsed) * 60}
                step="1"
                bind:value={visitTotal}
                required
              />
            </div>
            <p>{messages.darts.visitHelp}</p>
            {#if needsDouble}<label class="double-finish"
                ><input type="checkbox" bind:checked={doubleFinish} />{messages.darts
                  .doubleFinish}</label
              >
              <p>{messages.darts.doubleFinishHint}</p>{/if}
          {:else}
            <div class="game-field">
              <label for="dart-sector">{messages.darts.sector}</label><select
                id="dart-sector"
                bind:value={sector}
                onchange={() => {
                  if (sector === 0) multiplier = 1;
                  else if (sector === 25 && multiplier === 3) multiplier = 2;
                }}
                >{#each [0, ...Array.from({ length: 20 }, (_, i) => i + 1), 25] as value (value)}<option
                    {value}
                    >{value === 0
                      ? messages.darts.miss
                      : value === 25
                        ? messages.darts.bull
                        : value}</option
                  >{/each}</select
              >
            </div>
            <div class="game-field">
              <label for="dart-multiplier">{messages.darts.multiplier}</label><select
                id="dart-multiplier"
                bind:value={multiplier}
                >{#each [1, 2, 3].filter( (n) => (sector === 0 ? n === 1 : sector === 25 ? n <= 2 : true) ) as value (value)}<option
                    {value}>{messages.darts.multipliers[value - 1]}</option
                  >{/each}</select
              >
            </div>
            <p>{messages.darts.preview(dartScore(sector, multiplier))}</p>
          {/if}
          <ScorePreview
            {match}
            state={view.state}
            command={() => ({
              type: 'record',
              ownerId: current,
              values: (byVisit
                ? { total: visitTotal, checkout: needsDouble && doubleFinish ? 1 : 0 }
                : { sector, multiplier }) as Record<string, number>,
            })}
          />
          <button
            class="button"
            disabled={saving || view.projection.lastEventSequence >= MAX_SCORING_EVENTS}
            ><Icon name="check" />{byVisit
              ? messages.darts.recordVisit
              : messages.darts.record}</button
          >
        </form>{/if}
    {/if}
  </section>
{/if}
{#if error}<p class="error" role="alert">{error}</p>{/if}

<dialog
  bind:this={dialog}
  oncancel={(event) => {
    if (saving) event.preventDefault();
  }}
  onclose={() => {
    prompt = null;
  }}
  aria-labelledby="dart-confirm"
>
  <h2 id="dart-confirm">{messages.four21.confirm}</h2>
  <p>{messages.four21.confirmHint}</p>
  <div class="button-row">
    <button class="button secondary" disabled={saving} onclick={() => dialog.close()}
      ><Icon name="close" />{messages.players.cancel}</button
    ><button class="button" disabled={saving} onclick={submitConfirmation}
      ><Icon name="check" />{messages.petanque.confirm}</button
    >
  </div>
</dialog>

<style>
  .darts-award {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 0.5rem;
    padding: 0.65rem;
    margin: 0;
    border-radius: 0.85rem;
    color: var(--accent);
    background: color-mix(in srgb, currentColor 12%, transparent);
    font-weight: 800;
    overflow-wrap: anywhere;
  }
  @media (prefers-reduced-motion: no-preference) {
    .darts-award {
      animation: reveal-award 320ms ease-out;
    }
    @keyframes reveal-award {
      from {
        opacity: 0;
        transform: scale(0.94);
      }
    }
  }
  dialog {
    padding: var(--panel-padding);
  }
  .stack {
    display: grid;
    gap: var(--space-4);
  }
  .double-finish {
    display: flex;
    align-items: center;
    gap: var(--space-3);
    min-height: 44px;
  }
  .handoff-action {
    justify-self: start;
  }
  .side-wins {
    display: flex;
    width: fit-content;
    align-items: center;
    flex-wrap: wrap;
    gap: 0.25rem;
    font-size: 0.78rem;
    font-weight: 700;
    font-variant-numeric: tabular-nums;
  }
  .side-wins span {
    white-space: nowrap;
    background: color-mix(in srgb, currentColor 12%, transparent);
    padding: 0.17rem 0.4rem;
    border-radius: 0.4rem;
  }
  .entry-mode {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    justify-content: space-between;
  }
  .entry-mode select {
    width: auto;
    max-width: 64%;
  }
  .dart-form,
  .darts-entry {
    gap: var(--space-2);
  }
  .dart-form.per-dart {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .dart-form.per-dart > :not(.game-field) {
    grid-column: 1 / -1;
  }
  .dart-form > .button {
    justify-self: stretch;
  }
  .dart-form p {
    margin: 0;
    font-size: 0.875rem;
    color: var(--muted-text);
  }
  .checkout-panel {
    display: grid;
    gap: var(--space-2);
    padding: var(--space-2);
    font-size: 0.85rem;
    line-height: 1.35;
    border-radius: 0.75rem;
    background: color-mix(in srgb, var(--accent) 7%, var(--surface));
  }
  .checkout-panel h4 {
    font-weight: 650;
    display: flex;
    align-items: center;
    gap: var(--space-2);
    margin: 0;
  }
  .checkout-panel p {
    margin: 0;
    color: var(--muted-text);
  }
  .checkout-routes {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(min(100%, max(8.7rem, 31%)), 1fr));
    gap: var(--space-2);
    margin: 0;
    padding: 0;
    list-style: none;
  }
  .checkout-routes li {
    display: flex;
    align-items: center;
    justify-content: center;
    flex-wrap: wrap;
    gap: 0.14rem;
    padding: 0.2rem;
    border-radius: 0.55rem;
    font-variant-numeric: tabular-nums;
    background: var(--surface);
  }
  .checkout-dart {
    padding: 0.18rem;
    border-radius: 0.4rem;
    white-space: nowrap;
    font-weight: 700;
  }
  .checkout-finish {
    color: var(--accent);
    background: color-mix(in srgb, var(--accent) 14%, var(--surface));
  }
  .checkout-arrow {
    display: flex;
    color: var(--muted-text);
  }
  .checkout-arrow :global(.icon) {
    width: 0.82rem;
    height: 0.82rem;
  }
  .checkout-pagination {
    display: grid;
    grid-template-columns: auto 1fr auto;
    align-items: center;
    gap: var(--space-2);
    text-align: center;
  }
  .checkout-pagination > button {
    inline-size: 44px;
    padding-inline: 0;
  }
  .grid-scroll {
    overflow-x: auto;
  }
  table {
    border-collapse: collapse;
    width: 100%;
  }
  th,
  td {
    padding: 0.75rem;
    text-align: center;
    border-bottom: 1px solid var(--border);
  }
  select {
    min-height: 44px;
  }
</style>
