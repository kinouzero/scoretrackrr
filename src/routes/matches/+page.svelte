<script lang="ts">
  import PageHeader from '#lib/components/PageHeader.svelte';
  import SearchField from '#lib/components/SearchField.svelte';
  import { participantName, matchParticipants } from '#lib/domain/participants';
  import { journalEntryLabel } from '#lib/application/journal-labels';
  import Pagination from '#lib/components/Pagination.svelte';
  import WakeLock from '#lib/components/WakeLock.svelte';
  import Icon from '#lib/components/Icon.svelte';
  import { onMount, tick, untrack, type Snippet } from 'svelte';
  import { SvelteDate } from 'svelte/reactivity';
  import GameControls from '#lib/components/GameControls.svelte';
  import GameRules from '#lib/components/GameRules.svelte';
  import JournalTimeline from '#lib/components/JournalTimeline.svelte';
  import GameIcon from '#lib/components/GameIcon.svelte';
  import { catalogGameId } from '#lib/domain/games/catalog';
  import { browser } from '$app/env';
  import { page } from '$app/state';
  import { resolve } from '$app/paths';
  import { goto } from '$app/navigation';
  import type { MatchRecord } from '#lib/domain/records';
  import type { MatchJournal, JournalSubmission } from '#lib/storage/journal';
  import type { LocalDatabase } from '#lib/storage/database';
  import { journalErrorMessage } from '#lib/application/journal-errors';
  import { StorageError } from '#lib/storage/errors';
  import type { HistoryCursor } from '#lib/domain/history';
  import { historyGameName } from '#lib/i18n/presentation';
  import MatchOptions from '#lib/components/MatchOptions.svelte';
  import EmptyState from '#lib/components/EmptyState.svelte';
  import PetanqueSetup from '#lib/components/PetanqueSetup.svelte';
  import MatchScores from '#lib/components/MatchScores.svelte';
  import MatchActionLabel from '#lib/components/MatchActionLabel.svelte';
  import DeclarativeSetup from '#lib/components/DeclarativeSetup.svelte';
  import { messages, getLocale } from '#lib/i18n/index';
  import { resumePausedMatch } from '#lib/application/resume-match';
  import { getMatchNavigation } from '#lib/application/match-navigation';

  // Round entry and score sheets need room for multiple players at once.
  function matchLayout(match: MatchRecord) {
    const { gameId, definition } = match.rulesSnapshot;
    if (gameId === 'darts') return 'board';
    if (
      ['yams', 'skull-king', '6-qui-prend'].includes(gameId) ||
      (definition.engine === 'score-sheet' && gameId !== 'scrabble')
    )
      return 'sheet';
    return 'turn';
  }

  const navigation = getMatchNavigation();

  let journal = $state.raw<MatchJournal>();
  let database = $state.raw<LocalDatabase>();
  let currentDeviceId = $state('');
  let observe = $state<typeof import('dexie').liveQuery>();
  let matches = $state<MatchRecord[]>([]);
  let detail = $state<Awaited<ReturnType<MatchJournal['inspect']>>>();
  let loading = $state(true);
  let error = $state('');
  let retry = $state(0);
  let pageIndex = $state(0);
  const auditPageSize = 10;
  let auditPage = $state(0);
  let hasMore = $state(false);
  let historySearch = $state('');
  let historyStatus = $state('');
  let actionDialog = $state<HTMLDialogElement>();
  let pendingAction = $state<{ kind: 'cancel' | 'delete'; match: MatchRecord }>();
  let actionError = $state('');
  let savingAction = $state(false);
  let openingMatchId = $state('');
  let rematching = $state(false);
  let rematchError = $state('');
  async function revenge() {
    if (!database || !detail || rematching) return;
    rematching = true;
    rematchError = '';
    const current = detail;
    try {
      const { createRematch } = await import('#lib/storage/rematch');
      const created = await createRematch(database, {
        sourceId: current.match.id,
        id: crypto.randomUUID(),
        createdAt: new Date().toISOString(),
        expectedVersion: current.match.version,
        actorPlayerId: current.journal.authority.playerId,
        deviceId: currentDeviceId,
      });
      await openMatch(created.id);
    } catch (failure) {
      rematchError =
        failure instanceof StorageError
          ? failure.code === 'conflict'
            ? messages.matches.actionConflict
            : failure.code === 'quota_exceeded'
              ? messages.settings.quota
              : failure.code === 'unauthorized'
                ? messages.matches.actionDenied
                : failure.code === 'invalid_record' || failure.code === 'missing_reference'
                  ? messages.matches.rematchUnavailable
                  : journalErrorMessage(failure)
          : journalErrorMessage(failure);
    } finally {
      rematching = false;
    }
  }
  let listActionError = $state('');

  async function submitGameAction(input: JournalSubmission) {
    const result = await journal!.submit(input);
    if (result.projection.status === 'paused' || result.projection.status === 'cancelled') {
      if (selected === input.matchId) await navigation.returnToList(input.matchId);
    }
    return result;
  }

  async function resumeMatch(match: MatchRecord) {
    if (!journal || openingMatchId) return;
    openingMatchId = match.id;
    listActionError = '';
    try {
      await resumePausedMatch(journal, match, currentDeviceId);
      await goto(resolve(`/matches?match=${encodeURIComponent(match.id)}`));
    } catch (failure) {
      listActionError =
        failure instanceof StorageError
          ? failure.code === 'conflict' || failure.code === 'missing_reference'
            ? messages.matches.actionConflict
            : failure.code === 'quota_exceeded'
              ? messages.settings.quota
              : failure.code === 'unauthorized'
                ? messages.matches.actionDenied
                : journalErrorMessage(failure)
          : journalErrorMessage(failure);
    } finally {
      openingMatchId = '';
    }
  }
  let actionOpener: HTMLElement | null = null;

  async function confirmMatchAction(
    kind: 'cancel' | 'delete',
    match: MatchRecord,
    opener: HTMLElement,
  ) {
    actionOpener = opener;
    pendingAction = { kind, match };
    actionError = '';
    await tick();
    actionDialog?.showModal();
  }

  async function closeMatchAction() {
    pendingAction = undefined;
    await tick();
    if (actionOpener?.isConnected) actionOpener.focus();
    else document.getElementById('history-search')?.focus();
  }

  async function commitMatchAction() {
    if (!journal || !pendingAction || savingAction) return;
    savingAction = true;
    actionError = '';
    const { kind, match } = pendingAction;
    try {
      const view = await journal.read(match.id);
      const input = {
        matchId: match.id,
        expectedVersion: match.version,
        actorPlayerId: view.authority.playerId,
        deviceId: currentDeviceId,
      };
      if (kind === 'delete') await journal.deleteMatch(input);
      else
        await journal.submit({
          ...input,
          eventId: crypto.randomUUID(),
          commandId: crypto.randomUUID(),
          timestamp: new Date().toISOString(),
          action: { type: 'cancel' },
        });
      if (detail?.match.id === match.id) detail = undefined;
      resetHistory();
      retry++;
      actionDialog?.close();
    } catch (failure) {
      actionError =
        failure instanceof StorageError
          ? failure.code === 'conflict' || failure.code === 'missing_reference'
            ? messages.matches.actionConflict
            : failure.code === 'unauthorized'
              ? messages.matches.actionDenied
              : failure.code === 'quota_exceeded'
                ? messages.settings.quota
                : messages.matches.error
          : journalErrorMessage(failure);
    } finally {
      savingAction = false;
    }
  }
  const historyCursors: (HistoryCursor | undefined)[] = [];
  function resetHistory() {
    historyCursors.length = 0;
    pageIndex = 0;
  }
  const selected = $derived(browser ? page.url.searchParams.get('match') : null);
  const creating = $derived(browser && page.url.searchParams.get('new') === 'petanque');
  const creatingDeclarative = $derived(
    browser && page.url.searchParams.get('new') === 'declarative',
  );
  const auditEnd = $derived(
    Math.max(0, (detail?.journal.audit.length ?? 0) - auditPage * auditPageSize),
  );
  const entries = $derived(
    detail?.journal.audit.slice(Math.max(0, auditEnd - auditPageSize), auditEnd).reverse() ?? [],
  );
  const number = $derived(new Intl.NumberFormat(getLocale(), { maximumFractionDigits: 12 }));
  const date = $derived(
    new Intl.DateTimeFormat(getLocale(), { dateStyle: 'medium', timeStyle: 'short' }),
  );

  onMount(() => {
    let active = true;
    let connection: LocalDatabase | undefined;
    void (async () => {
      try {
        const [storage, adapter, dexie] = await Promise.all([
          import('#lib/storage/database'),
          import('#lib/storage/journal'),
          import('dexie'),
        ]);
        if (!active) return;
        connection = new storage.LocalDatabase();
        database = connection;
        currentDeviceId = await connection.readOrCreateDeviceId(crypto.randomUUID());
        observe = dexie.liveQuery;
        journal = new adapter.MatchJournal(database);
      } catch (failure) {
        if (active) {
          error = journalErrorMessage(failure);
          loading = false;
        }
      }
    })();
    return () => {
      active = false;
      connection?.close();
    };
  });

  $effect(() => {
    const adapter = journal;
    const watch = observe;
    const id = selected;
    const currentPage = pageIndex;
    const filters = {
      search: historySearch,
      status: historyStatus,
    };
    const cursor = historyCursors[currentPage];
    void retry;
    if (!adapter || !watch) return;
    loading = true;
    error = '';
    rematchError = '';
    untrack(() => {
      if (detail?.match.id !== id) detail = undefined;
    });
    auditPage = 0;
    const subscription = watch(async () =>
      id
        ? { detail: await adapter.inspect(id), items: [], hasMore: false, nextCursor: undefined }
        : { detail: undefined, ...(await adapter.history(filters, cursor)) },
    ).subscribe({
      next(result) {
        if (!id && currentPage && !result.items.length) {
          resetHistory();
          return;
        }
        matches = result.items;
        hasMore = result.hasMore;
        historyCursors[currentPage + 1] = result.nextCursor;
        if (result.detail) detail = result.detail;
        loading = false;
      },
      error(failure) {
        error = journalErrorMessage(failure);
        loading = false;
      },
    });
    return () => subscription.unsubscribe();
  });

  function owner(id: string) {
    return detail ? participantName(detail.match, id) : id;
  }
  function sequence(id: string): number {
    return detail?.journal.audit.find((entry) => entry.event.id === id)?.event.sequence ?? 0;
  }
  function openMatch(id: string) {
    return goto(resolve(`/matches?match=${encodeURIComponent(id)}`));
  }
</script>

<svelte:head
  ><title
    >{selected && detail ? historyGameName(detail.match) : messages.nav.matches} · {messages.appName}</title
  ></svelte:head
>
{#if !selected && !creating && !creatingDeclarative && (!navigation.ready || navigation.activeMatch)}
  <p role="status">{messages.matches.loading}</p>
{:else}
  {#if !selected}
    <PageHeader icon="matches" title={messages.matches.title} description={messages.matches.intro}>
      <a class="button" href={resolve('/games')}><Icon name="plus" />{messages.matches.create}</a>
    </PageHeader>
  {:else}
    <header class="match-page-heading">
      {#if !loading && (error || detail?.journal.projection.status !== 'in_progress')}
        <a class="button secondary match-back" href={resolve('/matches')}
          ><Icon name="arrow-left" />{messages.matches.back}</a
        >
      {/if}
      {#if detail && !error}
        <div class="match-identity" data-game={catalogGameId(detail.match.rulesSnapshot)}>
          <span class="game-art"><GameIcon game={catalogGameId(detail.match.rulesSnapshot)} /></span
          >
          <div class="match-identity-copy">
            <h1>{historyGameName(detail.match)}</h1>
            <span class="badge match-status" data-status={detail.journal.projection.status}
              >{messages.matches.statuses[detail.journal.projection.status]}</span
            >
          </div>
        </div>
        {#if detail.journal.projection.status === 'in_progress'}<WakeLock />{/if}
      {/if}
    </header>
  {/if}
  {#if !selected}<div class="collection-filters history-search-controls">
      <SearchField
        id="history-search"
        label={messages.history.search}
        bind:value={historySearch}
        placeholder={messages.history.searchPlaceholder}
        oninput={resetHistory}
        maxlength={120}
      />
      <div class="filter-field">
        <label for="history-status">{messages.history.status}</label><select
          id="history-status"
          bind:value={historyStatus}
          onchange={resetHistory}
          ><option value="">{messages.history.all}</option
          >{#each ['draft', 'in_progress', 'paused', 'finished', 'cancelled'] as status (status)}<option
              value={status}
              >{messages.matches.statuses[status as keyof typeof messages.matches.statuses]}</option
            >{/each}</select
        >
      </div>
    </div>{/if}
  {#if error}<div class="notice error" role="alert">
      <p>{error}</p>
      <button class="button secondary" onclick={() => retry++}
        ><Icon name="replay" />{messages.players.retry}</button
      >
    </div>{/if}
  {#if listActionError}<p class="notice error" role="alert">{listActionError}</p>{/if}
  {#if loading}<p role="status">{messages.matches.loading}</p>
  {:else if !selected && !error && matches.length === 0}
    {#if historySearch.trim() || historyStatus}
      <EmptyState
        icon="matches"
        title={messages.matches.noResults}
        detail={messages.matches.changeFilters}
      />
    {:else}
      <EmptyState icon="matches" title={messages.matches.empty} detail={messages.matches.detail} />
    {/if}
  {:else if !selected && !error}
    <ul class="match-list collection-list" aria-label={messages.matches.list}>
      {#each matches as match (match.id)}
        <li>
          <article class="panel match-card" data-game={catalogGameId(match.rulesSnapshot)}>
            <span class="game-art"><GameIcon game={catalogGameId(match.rulesSnapshot)} /></span>
            <div class="match-card-body">
              <div class="match-card-title">
                <h2>{historyGameName(match)}</h2>
                <span class="badge match-status" data-status={match.status}
                  >{messages.matches.statuses[match.status]}</span
                >
              </div>
              <p>{matchParticipants(match)}</p>
              <MatchOptions {match} compact />
              <div class="match-card-meta">
                <time datetime={match.updatedAt}
                  ><Icon name="clock" size={15} />{date.format(
                    new SvelteDate(match.updatedAt),
                  )}</time
                >
              </div>
            </div>
            <div class="match-card-actions">
              {#if match.status === 'paused'}
                <button
                  class="button secondary"
                  disabled={!!openingMatchId}
                  onclick={() => resumeMatch(match)}
                >
                  <Icon name="play" />{messages.matches.open}
                </button>
              {:else}
                <a
                  class="button secondary"
                  href={resolve(`/matches?match=${encodeURIComponent(match.id)}`)}
                  >{#if match.status === 'cancelled' || match.status === 'finished'}
                    <Icon name="eye" />{messages.matches.view}
                  {:else}
                    <Icon name="play" />{messages.matches.open}
                  {/if}</a
                >
              {/if}
              {#if match.status !== 'finished' && match.status !== 'cancelled'}
                <button
                  class="button secondary"
                  aria-label={messages.players.cancel}
                  title={messages.players.cancel}
                  onclick={(event) => confirmMatchAction('cancel', match, event.currentTarget)}
                  ><Icon name="cancel" /></button
                >
              {/if}
              <button
                class="button secondary delete-player-action"
                aria-label={messages.matches.delete}
                title={messages.matches.delete}
                onclick={(event) => confirmMatchAction('delete', match, event.currentTarget)}
                ><Icon name="trash" /></button
              >
            </div>
          </article>
        </li>
      {/each}
    </ul>
  {/if}
  <dialog
    bind:this={actionDialog}
    aria-labelledby="match-action-title"
    onclose={() => void closeMatchAction()}
    oncancel={(event) => {
      if (savingAction) event.preventDefault();
    }}
  >
    <h2 id="match-action-title">
      {pendingAction?.kind === 'delete'
        ? messages.matches.deleteTitle
        : messages.petanque.confirmCancel}
    </h2>
    {#if pendingAction}
      <p>
        <strong>{historyGameName(pendingAction.match)}</strong> · {matchParticipants(
          pendingAction.match,
        )}
      </p>
      <p>
        {pendingAction.kind === 'delete'
          ? messages.matches.deleteHelp
          : messages.matches.cancelHelp}
      </p>
    {/if}
    <p class="error" role="alert">{actionError}</p>
    <div class="form-actions">
      <button class="button delete-confirm" disabled={savingAction} onclick={commitMatchAction}
        ><Icon name={pendingAction?.kind === 'delete' ? 'trash' : 'cancel'} />{savingAction
          ? messages.teams.saving
          : pendingAction?.kind === 'delete'
            ? messages.matches.delete
            : messages.petanque.confirm}</button
      >
      <button class="button secondary" disabled={savingAction} onclick={() => actionDialog?.close()}
        ><Icon name="close" />{messages.players.cancel}</button
      >
    </div>
  </dialog>
  {#if !selected && !loading && !error}
    <Pagination bind:pageIndex {hasMore} label={messages.matches.title} />
  {/if}
  {#if creating && database}<PetanqueSetup
      {database}
      initialMode={page.url.searchParams.get('mode') === 'teams' ? 'teams' : 'individual'}
      initialTarget={page.url.searchParams.get('target') === '11' ? 11 : 13}
      ondismiss={() => {
        void goto(resolve('/matches'), { replaceState: true });
      }}
      oncreated={openMatch}
    />{/if}
  {#if creatingDeclarative && database}<DeclarativeSetup
      {database}
      versionId={page.url.searchParams.get('version') ?? ''}
      ondismiss={() => {
        void goto(resolve('/matches'), { replaceState: true });
      }}
      oncreated={openMatch}
    />{/if}
{/if}

{#if !error && detail && detail.match.id === selected}
  {@const currentDetail = detail}
  {#key currentDetail.match.id}
    <div
      class="match-detail"
      data-layout={matchLayout(currentDetail.match)}
      class:ended={currentDetail.journal.projection.status === 'finished' ||
        currentDetail.journal.projection.status === 'cancelled'}
    >
      {#snippet matchHeader(
        actions?: Snippet,
        scoreboard?: Snippet,
        sideDetail?: Snippet<[string]>,
        activeId?: string | null,
      )}
        <div class="match-header">
          <MatchOptions match={currentDetail.match} />
          <div class="match-toolbar" role="group" aria-label={messages.matches.actions}>
            {#if currentDetail.journal.projection.status === 'finished'}
              <button
                class="button"
                disabled={rematching ||
                  !currentDeviceId ||
                  (currentDetail.authorityLock !== undefined &&
                    currentDetail.authorityLock.state !== 'active') ||
                  (currentDetail.journal.authority.deviceId !== undefined &&
                    currentDetail.journal.authority.deviceId !== currentDeviceId)}
                onclick={revenge}><Icon name="replay" />{messages.matches.rematch}</button
              >
            {:else if currentDetail.match.rulesSnapshot.gameId !== 'petanque'}<a
                class="button secondary"
                href={resolve(
                  `/matches?new=declarative&version=${encodeURIComponent(currentDetail.match.gameVersionId)}`,
                )}><MatchActionLabel icon="replay" label={messages.history.replayRules} /></a
              >{/if}
            {@render actions?.()}
            {#if rematchError}<p class="error" role="alert">{rematchError}</p>{/if}
          </div>
          {#if scoreboard}
            <div class="live-board">{@render scoreboard()}</div>
          {:else}<MatchScores
              match={currentDetail.match}
              projection={currentDetail.journal.projection}
              {activeId}
              {sideDetail}
            >
              {#if currentDetail.authorityLock?.state === 'prepared'}<p role="status">
                  {messages.sharing.authorityPrepared}
                </p>
              {:else if currentDetail.journal.authority.deviceId && currentDetail.journal.authority.deviceId !== currentDeviceId}<p
                  role="status"
                >
                  {messages.sharing.authorityTransferred}
                </p>{/if}
            </MatchScores>{/if}
        </div>
      {/snippet}
      {#if detail.authorityLock?.state !== 'prepared' && (!detail.journal.authority.deviceId || detail.journal.authority.deviceId === currentDeviceId) && journal && database}<GameControls
          match={detail.match}
          view={detail.journal}
          journal={{ submit: submitGameAction }}
          {database}
          onrematch={detail.journal.projection.status === 'cancelled' ? openMatch : undefined}
          header={matchHeader}
        />{:else}{@render matchHeader()}{/if}
      <section class="journal-history" aria-labelledby="journal-title">
        <h2 id="journal-title">{messages.matches.journal}</h2>
        {#if detail.journal.audit.length === 0}<p>{messages.matches.noActions}</p>{/if}
        <JournalTimeline
          {entries}
          label={(entry) => journalEntryLabel(currentDetail.match, entry, sequence, number)}
          {owner}
          {sequence}
          {date}
        />
        <Pagination
          bind:pageIndex={auditPage}
          hasMore={auditEnd > auditPageSize}
          label={messages.matches.journal}
        />
      </section>
      <section class="game-rules" aria-label={messages.four21.ruleSummary}>
        <GameRules match={currentDetail.match} />
      </section>
    </div>
  {/key}
{/if}

<style>
  .match-page-heading {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    align-items: center;
    gap: var(--space-3);
    margin-bottom: var(--space-3);
  }
  .match-back {
    grid-column: 1 / -1;
    justify-self: start;
  }
  .match-identity {
    display: flex;
    align-items: center;
    gap: var(--space-3);
    min-width: 0;
  }
  .match-identity .game-art {
    flex-shrink: 0;
    width: clamp(2.5rem, 5cqi, 3.5rem);
    height: clamp(2.5rem, 5cqi, 3.5rem);
  }
  .match-identity-copy {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    min-width: 0;
    gap: var(--space-2);
  }
  .match-identity h1 {
    font-size: clamp(1.35rem, 3.4cqi, 2.25rem);
  }
  .match-header,
  .live-board,
  .match-detail {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    gap: var(--space-3);
    min-width: 0;
  }
  .match-detail {
    gap: var(--section-gap);
  }
  .match-toolbar {
    display: flex;
    align-items: stretch;
    flex-wrap: wrap;
    gap: var(--space-2);
  }
  .match-toolbar > :global(.button) {
    padding-inline: clamp(0.5rem, 1.3cqi, 1rem);
  }
  .match-toolbar > :global(.button.secondary) {
    color: var(--action-color, var(--text));
  }
  .match-toolbar > :global(.button.secondary .icon) {
    color: var(--action-color, var(--accent));
  }
  .match-toolbar > p {
    flex-basis: 100%;
  }
  .match-detail :global(.game-play-area) {
    align-content: start;
    min-width: 0;
  }
  .match-detail.ended :global(.game-play-area > h2:first-child),
  .match-detail.ended :global(.game-play-area:has(> h2:only-child)) {
    display: none;
  }
  .match-detail :global(.game-play-area .end-picker) {
    margin: 0;
  }
  .match-detail :global(.game-play-area > ul),
  .match-detail :global(.game-play-area > ol) {
    margin-block: 0;
  }
  .match-detail :global(.game-play-area > ul:empty),
  .match-detail :global(.game-play-area > ol:empty) {
    display: none;
  }
  .match-detail :global(.game-play-area .form-actions) {
    margin-block: 0;
  }
  .match-detail :global(.game-play-area .end-history > li),
  .match-detail :global(.game-play-area .generic-history > li) {
    display: grid;
    gap: var(--space-3);
    margin: 0;
    padding-block-start: var(--space-3);
  }
  @container content (width < 64rem) {
    .match-toolbar > :global(.button) {
      flex: 1 1 auto;
      font-size: 0.875rem;
      padding: 0.375rem 0.625rem;
      line-height: 1.2;
      gap: var(--space-1);
    }
  }
  @container content (width < 44rem) {
    .match-page-heading {
      gap: var(--space-2);
      margin-bottom: var(--space-2);
    }
    .match-detail {
      gap: var(--space-3);
    }
    .match-header {
      gap: var(--space-2);
    }
    .match-toolbar {
      gap: 0.375rem;
    }
  }
  @container content (width < 32rem) {
    .match-toolbar > :global(.button.secondary) {
      flex: 1 1 0;
      min-width: min-content;
      flex-direction: column;
      justify-content: center;
      padding: 0.375rem 0.125rem;
      gap: 0.22rem;
      font-size: clamp(0.69rem, 3.3cqi, 0.78rem);
      line-height: 1.1;
      border-radius: 12px;
      white-space: nowrap;
    }
  }
  @container content (width >= 55rem) {
    .match-detail[data-layout='turn']:not(.ended):has(> :global(.game-play-area)),
    .match-detail:has(> :global(.darts-entry)) {
      grid-template-columns: var(--play-columns, minmax(16rem, 30%) minmax(0, 1fr));
      align-items: start;
      row-gap: var(--space-4);
      & .match-header {
        display: contents;
      }
      & .match-header > :global(*),
      & > :global(*) {
        grid-column: 1 / -1;
      }
      & .match-header > :global(.journal-summary),
      & .live-board {
        grid-column: 1;
      }
      & > :global(.game-play-area) {
        grid-column: 2;
      }
    }
    .match-detail[data-layout='board'] {
      --play-columns: minmax(0, 1.7fr) minmax(19rem, 1fr);
    }
  }
</style>
