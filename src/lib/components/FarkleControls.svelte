<script lang="ts">
  import { participantName } from '#lib/domain/participants';
  import { MAX_SCORING_EVENTS } from '#lib/domain/journal';
  import EntrySituation from './EntrySituation.svelte';
  import { entryDraft, entryDraftScope } from '../application/entry-draft.svelte';
  import Icon from '#lib/components/Icon.svelte';
  import MatchActionLabel from './MatchActionLabel.svelte';
  import GameHeader, { type HeaderRenderer } from './GameHeader.svelte';
  import type { MatchRecord } from '#lib/domain/records';
  import type { JournalAction, JournalView } from '#lib/domain/journal';
  import type { LocalDatabase } from '#lib/storage/database';
  import type { MatchJournal } from '#lib/storage/journal';
  import { createFarkleGame, farkleScore, farkleCanScore } from '#lib/domain/games/farkle';
  import { scoreSlots } from '#lib/domain/score-slots';
  import { petanqueErrorMessage } from '#lib/application/petanque-errors';
  import { EngineError } from '#lib/domain/engine/types';
  import { messages } from '#lib/i18n/index';
  import PlayerAvatar from './PlayerAvatar.svelte';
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
  const game = $derived(createFarkleGame(match.rulesSnapshot.definition));
  const config = $derived(game.validateConfig(match.settingsSnapshot.engineConfig));
  const position = $derived(game.inspect(view.state, config));
  const current = $derived(config.ownerIds[position.turn]!);
  let saving = $state(false);
  let dice = $state([1, 1, 1, 1, 1, 1]);
  const rolled = $derived(dice.slice(0, position.remaining));
  const subset = $derived(rolled.filter((_, i) => selected[i]));
  const preview = $derived(subset.length ? farkleScore(subset) : 0);
  const bust = $derived(!farkleCanScore(rolled));
  const last = $derived(
    scoreSlots(view.audit)
      .filter((slot) => slot.command)
      .at(-1),
  );
  const status = $derived(view.projection.status);
  const profile = $derived(match.playersSnapshot.find((player) => player.id === current));
  const entryNeeded = $derived(
    position.totals[current] === 0 ? Math.max(0, game.definition.entry - position.running) : 0,
  );
  const editable = $derived(
    !saving &&
      status === 'in_progress' &&
      view.projection.lastEventSequence < MAX_SCORING_EVENTS &&
      (!selfOnly || allowedOwnerIds?.includes(current)),
  );
  const canBank = $derived(editable && position.running > 0 && entryNeeded === 0);
  const pips = [[], [4], [0, 8], [0, 4, 8], [0, 2, 6, 8], [0, 2, 4, 6, 8], [0, 2, 3, 5, 6, 8]];
  let draftKey = $state('');
  let selected = $state([false, false, false, false, false, false]);
  let notice = $state('');
  let error = $state('');
  let prompt = $state<JournalAction | null>(null);
  let promptVersion = $state(0);
  let dialog: HTMLDialogElement;
  $effect(() => {
    const key = `${match.id}:${position.eventCount}`;
    if (draftKey !== key) {
      draftKey = key;
      dice = [1, 1, 1, 1, 1, 1];
      selected = [false, false, false, false, false, false];
    }
  });
  const owner = (id: string) => participantName(match, id);
  async function act(action: JournalAction, version = view.projection.lastEventSequence) {
    if (saving) return;
    const actorPlayerId = view.authority.playerId;
    saving = true;
    error = '';
    notice = '';
    try {
      const deviceId = await database.readOrCreateDeviceId(crypto.randomUUID());
      await journal.submit({
        matchId: match.id,
        eventId: crypto.randomUUID(),
        commandId: crypto.randomUUID(),
        expectedVersion: version,
        actorPlayerId,
        deviceId,
        timestamp: new Date().toISOString(),
        action,
      });
      notice = '';
      if (dialog?.open) dialog.close();
    } catch (failure) {
      error =
        failure instanceof EngineError ? messages.farkle.invalid : petanqueErrorMessage(failure);
    } finally {
      saving = false;
    }
  }
  function confirm(action: JournalAction) {
    prompt = action;
    promptVersion = view.projection.lastEventSequence;
    dialog.showModal();
  }
  function record(event: SubmitEvent) {
    event.preventDefault();
    void act({
      type: 'record',
      ownerId: current,
      values: {
        kind: 0,
        keep: bust
          ? 0
          : selected
              .slice(0, position.remaining)
              .reduce((mask, keep, i) => (keep ? mask | (1 << i) : mask), 0),
        ...Object.fromEntries(rolled.map((die, i) => [`d${i + 1}`, die])),
      },
    });
  }
  const draft = entryDraft(
    () => `${match.id}:farkle`,
    () => entryDraftScope(view),
    () => ({ dice, selected }),
    (data) => {
      if (!data.dice.every((value) => Number.isInteger(value) && value >= 1 && value <= 6))
        return false;
      dice = data.dice;
      selected = data.selected;
    },
  );
</script>

{#if status === 'in_progress' && draft.recovered}<p class="draft-notice" role="status">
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
        disabled={saving}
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
  {/if}
{/snippet}

<GameHeader renderer={header} {actions} activeId={current} />

<section class="game-play-area stack" aria-labelledby="farkle-title">
  <h2 id="farkle-title">{header ? messages.matches.scoreEntry : messages.farkle.title}</h2>

  {#if position.finalTurns >= 0}<p role="status">
      {messages.farkle.lastTurns(position.finalTurns)}
    </p>{/if}

  <EntrySituation {status}>
    <div class="turn-card stack">
      <div class="turn-header situation-active">
        <div class="identity">
          {#if profile}<PlayerAvatar {profile} />{/if}
          <h3>{messages.four21.turn(owner(current))}</h3>
        </div>
        <span class="target">{messages.farkle.target(game.definition.target)}</span>
      </div>
      {#if !header}<progress
          value={position.totals[current]}
          max={game.definition.target}
          aria-label={messages.farkle.target(game.definition.target)}
        ></progress>{/if}
      <p class="turn-caption" aria-live="polite">
        {messages.farkle.running(position.running, position.remaining)}
      </p>
    </div>
  </EntrySituation>
  {#if status === 'in_progress' || status === 'paused'}
    {#if !selfOnly || allowedOwnerIds?.includes(current)}
      <form class="roll-form stack" aria-label={messages.farkle.rollTitle} onsubmit={record}>
        <div class="roll-heading">
          <h3>{messages.farkle.rollTitle}</h3>
          <span>{messages.farkle.selectedCount(bust ? 0 : subset.length, position.remaining)}</span>
        </div>

        <div class="dice-grid" style:--dice={position.remaining}>
          {#each Array.from({ length: position.remaining }, (_, i) => i) as index (index)}
            <div class="die-card stack" class:chosen={selected[index] && !bust}>
              <label for={`farkle-die-${index}`}>{messages.yams.die(index + 1)}</label>
              <button
                type="button"
                class="die-toggle"
                aria-label={messages.farkle.keep(index + 1)}
                aria-pressed={selected[index] && !bust}
                disabled={!editable || bust}
                onclick={() => {
                  selected[index] = !selected[index];
                }}
              >
                <span class="die-face" aria-hidden="true"
                  >{#each Array.from({ length: 9 }, (_, i) => i) as dot (dot)}<span
                      class:visible={pips[dice[index]!]!.includes(dot)}
                    ></span>{/each}</span
                >
                <span class="keep-state" aria-hidden="true">
                  <Icon name={selected[index] && !bust ? 'check' : 'plus'} size={14} />
                  <span
                    >{selected[index] && !bust
                      ? messages.farkle.kept
                      : messages.farkle.choose}</span
                  >
                </span>
              </button>
              <select id={`farkle-die-${index}`} bind:value={dice[index]} disabled={!editable}
                >{#each [1, 2, 3, 4, 5, 6] as value (value)}<option {value}>{value}</option
                  >{/each}</select
              >
            </div>
          {/each}
        </div>
        <div
          class="selection-summary"
          class:lost={bust}
          class:invalid={!bust && preview === null}
          aria-live="polite"
        >
          <span class="selection-symbol" aria-hidden="true"
            ><Icon name={bust || preview === null ? 'warning' : 'plus'} size={24} /></span
          >
          <div>
            <strong
              >{bust
                ? messages.farkle.bust
                : preview === null
                  ? messages.farkle.invalidSelection
                  : !subset.length
                    ? messages.farkle.chooseHint
                    : messages.farkle.preview(preview)}</strong
            >
            {#if !bust && preview !== null && subset.length}<p>
                {messages.farkle.afterRoll(position.running + preview)}
              </p>{/if}
          </div>
        </div>
        <div class="turn-actions">
          <button
            class="button continue-button"
            type="submit"
            disabled={!editable || (!bust && (!subset.length || preview === null))}
            ><Icon name={bust ? 'warning' : 'check'} />{bust
              ? messages.farkle.recordBust
              : messages.farkle.record}</button
          >
          <button
            class="button secondary"
            type="button"
            disabled={!canBank}
            onclick={() => act({ type: 'record', ownerId: current, values: { kind: 1 } })}
            ><Icon name="save" />{messages.farkle.bank}</button
          >
        </div>
        {#if entryNeeded > 0}<p class="threshold-hint">
            {messages.farkle.entryNeeded(entryNeeded)}
          </p>{:else if canBank}<p class="hint">{messages.farkle.bankHint}</p>{/if}
        {#if !bust && !subset.length && position.running === 0}<p class="hint">
            {messages.farkle.rollHint}
          </p>{/if}
      </form>
    {/if}
  {/if}
  {#if notice}<p role="status">{notice}</p>{/if}
  {#if error}<p role="alert" class="error">{error}</p>{/if}
</section>
<dialog
  bind:this={dialog}
  onclose={() => {
    prompt = null;
  }}
  aria-labelledby="farkle-confirm"
>
  <h2 id="farkle-confirm">{messages.four21.confirm}</h2>
  <p>{messages.four21.confirmHint}</p>
  <div class="button-row">
    <button class="button secondary" disabled={saving} onclick={() => dialog.close()}
      ><Icon name="close" />{messages.players.cancel}</button
    ><button class="button" disabled={saving} onclick={() => prompt && act(prompt, promptVersion)}
      ><Icon name="check" />{messages.petanque.confirm}</button
    >
  </div>
</dialog>

<style>
  dialog {
    padding: var(--panel-padding);
  }
  .stack {
    display: grid;
    gap: var(--space-3);
    min-width: 0;
  }
  .roll-form {
    margin: 0;
    container-type: inline-size;
  }
  .turn-card {
    width: 100%;
    gap: var(--space-2);
  }
  .turn-header,
  .identity,
  .roll-heading {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    flex-wrap: wrap;
    justify-content: space-between;
  }
  .identity {
    flex-wrap: nowrap;
    min-width: 0;
  }
  .identity h3 {
    overflow-wrap: anywhere;
  }
  .hint,
  .roll-heading > span,
  .threshold-hint,
  .selection-summary p {
    color: var(--muted-text);
    font-size: 0.84rem;
    line-height: 1.4;
  }
  .roll-heading h3 {
    font-weight: 700;
  }
  .target,
  .roll-heading > span {
    font-size: 0.82rem;
    font-weight: 700;
    font-variant-numeric: tabular-nums;
    color: var(--accent);
  }
  .turn-caption {
    font-variant-numeric: tabular-nums;
    font-weight: 650;
    color: var(--text);
  }
  progress {
    width: 100%;
    height: 6px;
    accent-color: var(--success);
  }
  .dice-grid {
    display: grid;
    grid-template-columns: repeat(3, minmax(44px, 1fr));
    justify-content: center;
    gap: var(--space-2);
  }
  .die-card {
    text-align: center;
    gap: var(--space-1);
    justify-items: stretch;
  }
  .die-card label {
    font-size: 0.75rem;
    color: var(--muted-text);
  }
  .die-toggle {
    display: grid;
    justify-items: center;
    gap: var(--space-1);
    min-height: 44px;
    min-width: 44px;
    border-radius: 12px;
    color: var(--text);
    background: var(--soft);
    padding-block: 0.4rem;
  }
  .die-toggle:disabled {
    opacity: 0.55;
    cursor: default;
  }
  .die-face {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    grid-template-rows: repeat(3, 1fr);
    gap: 12%;
    width: clamp(36px, 9cqi, 54px);
    aspect-ratio: 1;
    padding: 5px;
    background: var(--surface);
    border-radius: 22%;
    box-shadow: var(--shadow);
  }
  .die-face > span {
    border-radius: 50%;
  }
  .die-face > span.visible {
    background: currentColor;
  }
  .keep-state {
    font-size: 0.75rem;
    font-weight: 700;
    display: flex;
    align-items: center;
    gap: var(--space-1);
  }
  .chosen .die-toggle {
    color: var(--accent);
    background: var(--selected);
    box-shadow: inset 0 0 0 2px var(--accent);
  }
  .chosen .die-face {
    color: var(--on-accent);
    background: var(--accent);
  }
  .die-card select {
    padding: var(--space-1) 1rem var(--space-1) var(--space-1);
    text-align: center;
    text-align-last: center;
    background-position:
      right 11px center,
      right 5px center;
    height: 44px;
    min-height: 44px;
  }
  @container (width >= 19rem) {
    .dice-grid {
      grid-template-columns: repeat(var(--dice), minmax(44px, 7rem));
    }
  }
  @container (19rem <= width < 27rem) {
    .keep-state span {
      display: none;
    }
  }
  .selection-summary {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    color: var(--accent);
    font-variant-numeric: tabular-nums;
  }
  .selection-summary.lost,
  .selection-summary.invalid {
    color: var(--danger);
  }
  .turn-actions {
    display: grid;
    gap: var(--space-2);
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 9rem), 1fr));
  }
  .turn-actions .button {
    justify-self: stretch;
    padding-inline: var(--space-2);
  }
  .threshold-hint {
    color: var(--warning);
  }
</style>
