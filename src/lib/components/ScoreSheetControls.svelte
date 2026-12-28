<script lang="ts">
  import {
    createScoreSheetGame,
    isScoreSheet,
    scoreSheetSpec,
    scrabbleScorer,
    skyjoPoints,
    tarotPoints,
    qwixxPoints,
    cleverPoints,
    wondersScience,
  } from '#lib/domain/games/score-sheets';
  import type { MatchRecord } from '#lib/domain/records';
  import type { JournalAction, JournalView } from '#lib/domain/journal';
  import type { LocalDatabase } from '#lib/storage/database';
  import type { MatchJournal } from '#lib/storage/journal';
  import { entryDraft, entryDraftScope } from '../application/entry-draft.svelte';
  import { scoreSlots } from '#lib/domain/score-slots';
  import { petanqueErrorMessage } from '#lib/application/petanque-errors';
  import { getLocale, messages } from '#lib/i18n/index';
  import { translate } from '#lib/i18n/catalog';
  import Icon from './Icon.svelte';
  import PlayerAvatar from './PlayerAvatar.svelte';
  import TeamAvatar from './TeamAvatar.svelte';
  import EntrySituation from './EntrySituation.svelte';
  import MatchActionLabel from './MatchActionLabel.svelte';
  import GameHeader, { type HeaderRenderer } from './GameHeader.svelte';

  let {
    match,
    view,
    database,
    journal,
    selfOnly = false,
    header,
  }: {
    match: MatchRecord;
    view: JournalView;
    database: LocalDatabase;
    journal: Pick<MatchJournal, 'submit'>;
    selfOnly?: boolean;
    header?: HeaderRenderer;
  } = $props();
  const id = $derived.by(() => {
    const value = match.rulesSnapshot.gameId;
    if (!isScoreSheet(value)) throw new Error('Unknown score sheet');
    return value;
  });
  const spec = $derived(scoreSheetSpec(id));
  const game = $derived(createScoreSheetGame(id, match.rulesSnapshot.definition));
  const config = $derived(game.validateConfig(match.settingsSnapshot.engineConfig));
  const round = $derived(view.state.eventCount + 1);
  const status = $derived(view.projection.status);
  const lineup = $derived(
    config.ownerIds.map((id) => ({
      id,
      profile: match.playersSnapshot.find((player) => player.id === id),
      team: match.teamsSnapshot.find((team) => team.id === id),
    })),
  );
  const owners = $derived(
    lineup.map(({ id, profile, team }) => team?.name ?? profile?.displayName ?? id),
  );
  const t = (key: string, values = {}) => translate(getLocale(), `scoreSheet.${key}`, values);
  const profiles = {
    'seven-wonders': [
      'wonders',
      'coins',
      'military',
      'civilian',
      'tablet',
      'compass',
      'gear',
      'commerce',
      'guilds',
    ],
    qwixx: ['red', 'yellow', 'green', 'blue', 'penalties'],
    clever: ['yellow', 'blue', 'green', 'orange', 'purple', 'foxes'],
  };
  const categoryColors: Record<string, string> = {
    yellow: '#edb111',
    orange: '#e57720',
    green: '#0f9f70',
    blue: '#4279de',
    red: '#d64556',
    purple: '#9853ce',
  };
  const categories = $derived(
    id === 'seven-wonders' || id === 'qwixx' || id === 'clever' ? profiles[id] : [],
  );
  let entries = $state<Record<string, number | undefined>>({});
  let selected = $state(-1);
  let partner = $state(-1);
  let bouts = $state(0);
  let multiplier = $state(1);
  let bonuses = $state<number | undefined>(0);
  let cardPoints = $state<number | undefined>();
  let flip = $state(false);
  let end = $state(false);
  let blocked = $state(false);
  let saving = $state(false);
  let error = $state('');
  let confirmation = $state<JournalAction>();
  let confirmationVersion = $state(0);
  let dialog = $state<HTMLDialogElement>();
  const last = $derived(
    scoreSlots(view.audit)
      .filter((slot) => slot.command?.type === 'record')
      .at(-1),
  );
  const handWinner = $derived(id === 'uno' || id === 'rummy' || id === 'dominoes');
  const perTurn = $derived(id === 'scrabble' && !end);
  const turnIndex = $derived(view.state.eventCount % owners.length);
  const finisher = $derived(
    id === 'scrabble' && end && !blocked && last?.command
      ? scrabbleScorer(config.ownerIds, last.command.values)
      : -1,
  );
  const data = $derived.by((): (number | undefined)[] => {
    if (id === 'tarot') {
      if (selected < 0 || partner === selected || cardPoints === undefined || bonuses === undefined)
        return [];
      return tarotPoints(owners.length, selected, partner, cardPoints, bouts, multiplier, bonuses);
    }
    if (categories.length)
      return owners.map((_, i) => {
        const row = categories.map((key) => entries[`${i}-${key}`]);
        if (row.some((n) => n === undefined)) return undefined;
        const points = row as number[];
        if (id === 'qwixx') return qwixxPoints(points.slice(0, 4), points[4]!);
        if (id === 'clever') return cleverPoints(points.slice(0, 5), points[5]!);
        {
          const [wonder, coins, military, civilian, tablet, compass, gear, commerce, guilds] =
            points as [number, number, number, number, number, number, number, number, number];
          return (
            wonder +
            Math.floor(coins / 3) +
            military +
            civilian +
            wondersScience([tablet, compass, gear]) +
            commerce +
            guilds
          );
        }
      });
    if (perTurn) return owners.map((_, i) => (i === turnIndex ? entries.turn : 0));
    const raw = owners.map((_, i) => entries[`${i}`]);
    if (id === 'uno') {
      if (selected < 0 || entries.numbers === undefined) return [];
      const points =
        entries.numbers +
        (entries.actions ?? 0) * 20 +
        (entries.wilds ?? 0) * 50 +
        (flip ? (entries.drawColor ?? 0) * 60 : 0);
      return owners.map((_, i) => (i === selected ? points : 0));
    }
    if (handWinner) {
      if (selected < 0 || raw.some((n, i) => i !== selected && n === undefined)) return [];
      return raw.map((_, i) =>
        i === selected
          ? raw.reduce<number>((a, b, j) => a + (j === selected ? 0 : (b ?? 0)), 0)
          : 0,
      );
    }
    if (id === 'skyjo') {
      if (selected < 0 || raw.some((n) => n === undefined)) return [];
      const lowest = Math.min(...(raw.filter((_, i) => i !== selected) as number[]));
      return raw.map((n, i) => skyjoPoints(n!, lowest, i === selected));
    }
    if (id === 'scrabble' && end) {
      if (raw.some((n, i) => i !== finisher && n === undefined)) return [];
      const bonus = raw.reduce<number>((sum, n, i) => (i === finisher ? sum : sum + n!), 0);
      return raw.map((n, i) => (i === finisher ? bonus : -n!));
    }
    return raw;
  });
  const ready = $derived(
    data.length === owners.length && data.every((n) => n !== undefined) && !saving,
  );
  const canEnd = $derived(!spec.target && !spec.final);
  $effect(() => {
    // A fresh entry follows a committed turn or a change of match.
    if (match.id && round) {
      entries = {};
      selected = -1;
      partner = -1;
      bouts = 0;
      multiplier = 1;
      bonuses = 0;
      cardPoints = undefined;
      end = false;
      blocked = false;
    }
  });
  const draft = entryDraft(
    () => `${match.id}:score-sheet`,
    () => entryDraftScope(view),
    () => ({
      entries,
      selected,
      partner,
      bouts,
      multiplier,
      bonuses,
      cardPoints,
      flip,
      end,
      ...(id === 'scrabble' ? { blocked } : {}),
    }),
    (value) => {
      entries = value.entries;
      selected = value.selected;
      partner = value.partner;
      bouts = value.bouts;
      multiplier = value.multiplier;
      bonuses = value.bonuses;
      cardPoints = value.cardPoints;
      flip = value.flip;
      end = value.end;
      blocked = value.blocked ?? false;
    },
  );
  function changeEnd(value: boolean) {
    end = value;
    blocked = false;
  }
  async function act(action: JournalAction, expectedVersion = view.projection.lastEventSequence) {
    if (saving) return false;
    saving = true;
    error = '';
    try {
      const deviceId = await database.readOrCreateDeviceId(crypto.randomUUID());
      await journal.submit({
        matchId: match.id,
        eventId: crypto.randomUUID(),
        commandId: crypto.randomUUID(),
        expectedVersion,
        actorPlayerId: view.authority.playerId,
        deviceId,
        timestamp: new Date().toISOString(),
        action,
      });
      return true;
    } catch (failure) {
      error = petanqueErrorMessage(failure);
      return false;
    } finally {
      saving = false;
    }
  }
  function record(event: SubmitEvent) {
    event.preventDefault();
    if (!ready || status !== 'in_progress' || selfOnly) return;
    void act({
      type: 'record',
      ownerId: config.ownerIds[0]!,
      values: {
        round,
        end: end ? 1 : 0,
        ...Object.fromEntries(data.map((points, i) => [`p${i}`, points!])),
      },
    });
  }
  function confirm(action: JournalAction) {
    confirmation = action;
    confirmationVersion = view.projection.lastEventSequence;
    error = '';
    dialog?.showModal();
  }
</script>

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
        disabled={saving}
        onclick={() => confirm({ type: 'undo', targetEventId: last!.revisionId })}
        ><MatchActionLabel icon="undo" label={messages.sixNimmt.undo} /></button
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
  {/if}
{/snippet}

{#snippet identity(i: number)}
  {@const { profile, team } = lineup[i]!}
  <span class="sheet-identity">
    {#if profile}<PlayerAvatar {profile} />{:else if team}<TeamAvatar {team} />{/if}
    <span>{owners[i]}</span>
  </span>
{/snippet}

<GameHeader
  renderer={header}
  {actions}
  activeId={perTurn ? config.ownerIds[turnIndex] : undefined}
/>

<section class="game-play-area stack" aria-labelledby="score-sheet-title">
  <h2 id="score-sheet-title">{messages.matches.scoreEntry}</h2>
  {#if status === 'in_progress' && !selfOnly}
    {#if draft.recovered}<p class="draft-notice" role="status">
        {messages.play.draftRecovered}
      </p>{/if}
    <EntrySituation {status}>
      {#if perTurn}
        <h3 class="situation-active" aria-live="polite">
          {t('turn', { round, name: owners[turnIndex] })}
        </h3>
      {:else}
        <h3>{spec.final || (id === 'scrabble' && end) ? t('final') : t('round', { round })}</h3>
      {/if}
      {#if id === 'scrabble' && end}
        <p aria-live="polite">
          {finisher < 0 ? t('blockedHint') : t('wentOut', { name: owners[finisher] })}
        </p>
      {:else}
        <p>{t(`${id}.hint`)}</p>
      {/if}
    </EntrySituation>
    <form class="stack sheet-form" onsubmit={record}>
      <fieldset class="stack sheet-entry" disabled={saving}>
        <legend class="sr-only">{t('entry')}</legend>
        {#if id === 'scrabble' && end && view.state.eventCount > 0}
          <label class="check-label">
            <input type="checkbox" bind:checked={blocked} />{t('blocked')}
          </label>
        {/if}
        {#if id === 'skyjo' || id === 'tarot' || handWinner}
          <div class="sheet-choices" class:contracts={id === 'tarot'} class:uno={id === 'uno'}>
            <div
              class="game-field"
              class:wide={id !== 'uno' && (id !== 'tarot' || owners.length !== 5)}
            >
              <label for="sheet-player"
                >{t(id === 'skyjo' ? 'closer' : id === 'tarot' ? 'taker' : 'winner')}</label
              >
              <select
                id="sheet-player"
                bind:value={selected}
                required
                onchange={(event) => {
                  if (partner === Number(event.currentTarget.value)) partner = -1;
                }}
              >
                <option value={-1}>{t('choose')}</option>
                {#each owners as name, i (config.ownerIds[i])}<option value={i}>{name}</option
                  >{/each}
              </select>
            </div>
            {#if id === 'tarot'}
              {#if owners.length === 5}
                <div class="game-field">
                  <label for="sheet-partner">{t('partner')}</label>
                  <select id="sheet-partner" bind:value={partner}>
                    <option value={-1}>{t('none')}</option>
                    {#each owners as name, i (config.ownerIds[i])}
                      {#if i !== selected}<option value={i}>{name}</option>{/if}
                    {/each}
                  </select>
                </div>
              {/if}
              <div class="game-field">
                <label for="sheet-bouts">{t('bouts')}</label>
                <select id="sheet-bouts" bind:value={bouts}>
                  {#each [0, 1, 2, 3] as count (count)}<option value={count}>{count}</option>{/each}
                </select>
              </div>
              <div class="game-field">
                <label for="sheet-contract">{t('contract')}</label>
                <select id="sheet-contract" bind:value={multiplier}>
                  {#each [1, 2, 4, 6] as value (value)}<option {value}
                      >{t(`contract${value}`)}</option
                    >{/each}
                </select>
              </div>
              <div class="game-field">
                <label for="sheet-card-points">{t('cardPoints')}</label>
                <input
                  id="sheet-card-points"
                  type="number"
                  inputmode="decimal"
                  min="0"
                  max="91"
                  step="0.5"
                  bind:value={cardPoints}
                  required
                />
              </div>
              <div class="game-field">
                <label for="sheet-bonuses">{t('bonuses')}</label>
                <input
                  id="sheet-bonuses"
                  type="number"
                  min="-1000"
                  max="1000"
                  bind:value={bonuses}
                  required
                />
              </div>
            {:else if id === 'uno'}
              <label class="check-label"
                ><input type="checkbox" bind:checked={flip} />UNO Flip</label
              >
            {/if}
          </div>
        {/if}
        {#if id === 'uno'}
          <div class="sheet-choices cards">
            {#each ['numbers', 'actions', 'wilds', ...(flip ? ['drawColor'] : [])] as key (key)}
              <div class="game-field">
                <label for={`sheet-${key}`}>{t(key)}</label>
                <input
                  id={`sheet-${key}`}
                  type="number"
                  inputmode="numeric"
                  min="0"
                  max={key === 'numbers' ? 900 : 108}
                  bind:value={entries[key]}
                  required={key === 'numbers'}
                />
              </div>
            {/each}
          </div>
        {:else if perTurn}
          <div class="sheet-line word-score">
            <label for="sheet-turn-points">{t('points')}</label>
            <input
              id="sheet-turn-points"
              type="number"
              inputmode="numeric"
              min="0"
              max="9999"
              bind:value={entries.turn}
              required
            />
          </div>
        {:else if categories.length}
          <div class="category-sheets">
            {#each owners as name, i (config.ownerIds[i])}
              <fieldset class="category-sheet" aria-label={name}>
                <legend>
                  <span class="sheet-heading">
                    {@render identity(i)}
                    {#if data[i] !== undefined}
                      <strong><span class="sr-only">{messages.play.preview}</span>{data[i]}</strong>
                    {/if}
                  </span>
                </legend>
                <div class="category-values">
                  {#each categories as key (key)}
                    <div class="game-field">
                      <label for={`sheet-${i}-${key}`}>
                        {#if categoryColors[key]}<i
                            aria-hidden="true"
                            style:background={categoryColors[key]}
                          ></i>{/if}{t(key)}
                      </label>
                      <input
                        id={`sheet-${i}-${key}`}
                        type="number"
                        inputmode={key === 'military' ? undefined : 'numeric'}
                        min={key === 'military' ? -6 : 0}
                        max={id === 'qwixx'
                          ? key === 'penalties'
                            ? 4
                            : 12
                          : key === 'foxes'
                            ? 5
                            : 9999}
                        bind:value={entries[`${i}-${key}`]}
                        required
                      />
                    </div>
                  {/each}
                </div>
              </fieldset>
            {/each}
          </div>
        {:else if id !== 'tarot'}
          {@const label = t(handWinner || id === 'scrabble' ? 'remaining' : 'points')}
          <div class="participant-values">
            <span class="entry-caption">{label}</span>
            {#each owners as name, i (config.ownerIds[i])}
              {#if i !== (handWinner ? selected : finisher)}
                <fieldset class="sheet-line" aria-label={name}>
                  <label for={`sheet-${i}`}>
                    {@render identity(i)}
                  </label>
                  <input
                    id={`sheet-${i}`}
                    type="number"
                    aria-label={label}
                    inputmode={id === 'skyjo' ? undefined : 'numeric'}
                    min={id === 'skyjo' ? -24 : 0}
                    max={id === 'skyjo' ? 144 : 9999}
                    bind:value={entries[`${i}`]}
                    required
                  />
                </fieldset>
              {/if}
            {/each}
          </div>
        {/if}
      </fieldset>
      {#if ready && !categories.length}
        <aside class="score-preview" aria-label={messages.play.preview}>
          <span class="preview-caption">{messages.play.preview}</span>
          {#each owners as name, i (config.ownerIds[i])}
            {#if (!perTurn || i === turnIndex) && (!handWinner || i === selected)}
              <p>
                <span>{name}</span>
                <small>{data[i]! > 0 ? '+' : ''}{data[i]}</small>
                <strong>{view.state.totals[config.ownerIds[i]!]! + data[i]!}</strong>
              </p>
            {/if}
          {/each}
        </aside>
      {/if}
      <div class="sheet-footer">
        {#if canEnd}
          <label class="check-label">
            <input
              type="checkbox"
              disabled={saving}
              checked={end}
              onchange={(event) => changeEnd(event.currentTarget.checked)}
            />{t('last')}
          </label>
        {/if}
        <button class="button" disabled={!ready}>
          <Icon name="check" />{t(spec.final || end ? 'saveFinal' : 'save')}
        </button>
      </div>
    </form>
  {/if}
  {#if error && !dialog?.open}<p class="error" role="alert">{error}</p>{/if}
</section>

<dialog bind:this={dialog} aria-labelledby="sheet-confirm">
  <h2 id="sheet-confirm">{messages.generic.confirm}</h2>
  {#if error}<p class="error" role="alert">{error}</p>{/if}
  <div class="form-actions">
    <button class="button secondary" disabled={saving} onclick={() => dialog?.close()}
      ><Icon name="close" />{messages.players.cancel}</button
    >
    <button
      class="button"
      disabled={saving}
      onclick={async () => {
        if (confirmation && (await act(confirmation, confirmationVersion))) dialog?.close();
      }}><Icon name="check" />{messages.petanque.confirm}</button
    >
  </div>
</dialog>

<style>
  .sheet-form {
    container: sheet / inline-size;
    font-variant-numeric: tabular-nums;
  }
  fieldset,
  legend {
    min-width: 0;
    margin: 0;
    padding: 0;
    border: 0;
  }
  .sheet-entry,
  .category-sheets,
  .participant-values,
  .sheet-choices,
  .category-values {
    display: grid;
    gap: var(--space-3);
  }
  .sheet-choices,
  .category-values {
    grid-template-columns: repeat(2, minmax(0, 1fr));
    align-items: end;
  }
  .sheet-choices.uno {
    grid-template-columns: minmax(0, 1fr) auto;
  }
  .sheet-choices .check-label {
    min-height: 48px;
    justify-self: end;
  }
  .wide,
  .preview-caption,
  .entry-caption {
    grid-column: 1 / -1;
  }
  .game-field {
    gap: var(--space-1);
  }
  .game-field label,
  .sheet-identity,
  .score-preview p {
    overflow-wrap: anywhere;
  }
  input[type='number'] {
    min-width: 0;
    padding-inline: var(--space-2);
    text-align: center;
    font-weight: 700;
    font-size: 1.05rem;
  }
  .participant-values,
  .score-preview {
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 16rem), 1fr));
    gap: var(--space-2) var(--space-5);
  }
  .entry-caption {
    font-size: 0.875rem;
    color: var(--muted-text);
    font-weight: 650;
  }
  .sheet-line {
    display: grid;
    grid-template-columns: minmax(0, 1fr) 6rem;
    align-items: center;
    gap: var(--space-2);
    padding-block-start: var(--space-2);
    border-top: 1px solid var(--border);
  }
  .word-score {
    grid-template-columns: auto minmax(0, 1fr);
    gap: var(--space-4);
    border: 0;
    padding: 0;
  }
  .word-score input {
    font-size: 1.35rem;
  }
  .sheet-identity {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    min-height: 44px;
    font-size: 0.95rem;
    font-weight: 650;
  }
  .sheet-identity :global(.player-avatar) {
    flex-basis: 2rem;
    width: 2rem;
    height: 2rem;
    font-size: 0.8rem;
  }
  .category-sheets {
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 20rem), 1fr));
    gap: var(--space-4) var(--space-5);
  }
  .category-sheet legend {
    width: 100%;
    margin-bottom: var(--space-2);
    border-bottom: 1px solid var(--border);
  }
  .sheet-heading {
    display: flex;
    gap: var(--space-3);
    justify-content: space-between;
    align-items: center;
  }
  .sheet-heading strong {
    color: var(--accent);
    font-size: 1.125rem;
  }
  .category-values {
    grid-template-columns: repeat(3, minmax(0, 1fr));
    gap: var(--space-2);
  }
  .category-values label {
    line-height: 1.25;
    font-size: 0.8rem;
  }
  .category-values i {
    display: inline-block;
    width: 0.6rem;
    height: 0.6rem;
    margin-inline-end: var(--space-1);
    border-radius: 50%;
  }
  .score-preview p {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto minmax(3rem, auto);
    gap: var(--space-2);
    font-size: 0.9rem;
  }
  .score-preview strong {
    text-align: end;
    font-size: 1.05rem;
  }
  .sheet-footer {
    display: flex;
    flex-wrap: wrap;
    justify-content: flex-end;
    align-items: center;
    gap: var(--space-3);
  }
  .sheet-footer label {
    margin-inline-end: auto;
  }
  @container sheet (width < 36rem) {
    .sheet-footer .button {
      width: 100%;
    }
  }
  @container sheet (width >= 42rem) {
    .sheet-choices.cards {
      grid-template-columns: repeat(auto-fit, minmax(9rem, 1fr));
    }
    .sheet-choices.contracts {
      grid-template-columns: repeat(3, minmax(0, 1fr));
    }
    .contracts .wide {
      grid-column: span 2;
    }
    .category-sheet:only-child .category-values {
      grid-template-columns: repeat(6, minmax(0, 1fr));
    }
  }
</style>
