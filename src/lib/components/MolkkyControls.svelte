<script lang="ts">
  import { participantName } from '#lib/domain/participants';
  import EntrySituation from './EntrySituation.svelte';
  import ScorePreview from './ScorePreview.svelte';
  import { entryDraft, entryDraftScope } from '../application/entry-draft.svelte';
  import Icon from './Icon.svelte';
  import MatchActionLabel from './MatchActionLabel.svelte';
  import GameHeader, { type HeaderRenderer } from './GameHeader.svelte';
  import type { MatchRecord } from '#lib/domain/records';
  import type { JournalAction, JournalView } from '#lib/domain/journal';
  import type { LocalDatabase } from '#lib/storage/database';
  import type { MatchJournal } from '#lib/storage/journal';
  import { createMolkkyGame } from '#lib/domain/games/molkky';
  import { activeTeamPlayer } from '#lib/domain/team-turn';
  import { scoreSlots } from '#lib/domain/score-slots';
  import { petanqueErrorMessage } from '#lib/application/petanque-errors';
  import { EngineError } from '#lib/domain/engine/types';
  import { messages } from '#lib/i18n/index';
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
  const game = $derived(createMolkkyGame(match.rulesSnapshot.definition));
  const config = $derived(game.validateConfig(match.settingsSnapshot.engineConfig));
  const position = $derived(game.inspect(view.state, config));
  const current = $derived(config.ownerIds[position.turn]!);
  const missed = $derived(config.ownerIds.filter((id) => position.misses[id]));
  const throws = Array.from({ length: 13 }, (_, points) => points);
  const shotLabel = (value: number) =>
    value === 0 ? messages.molkky.miss : messages.molkky.score(value);
  const activePlayer = $derived(activeTeamPlayer(match, view.audit, current));
  const status = $derived(view.projection.status);
  const last = $derived(
    scoreSlots(view.audit)
      .filter((slot) => slot.command)
      .at(-1),
  );
  let points = $state(0),
    correction = $state(0),
    saving = $state(false),
    error = $state(''),
    notice = $state('');
  let prompt = $state<JournalAction | 'correct' | null>(null),
    promptVersion = $state(0);
  let dialog: HTMLDialogElement;
  $effect(() => {
    void position.eventCount;
    points = 0;
  });
  const owner = (id: string) => participantName(match, id);
  async function act(action: JournalAction, expectedVersion = view.projection.lastEventSequence) {
    if (saving) return;
    saving = true;
    error = '';
    notice = '';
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
      notice = '';
      if (dialog?.open) dialog.close();
    } catch (failure) {
      error =
        failure instanceof EngineError ? messages.molkky.invalid : petanqueErrorMessage(failure);
    } finally {
      saving = false;
    }
  }
  function confirm(action: JournalAction | 'correct') {
    prompt = action;
    promptVersion = view.projection.lastEventSequence;
    correction = last?.command?.values.points ?? 0;
    error = '';
    dialog.showModal();
  }
  function confirmAction() {
    if (prompt === 'correct' && last?.command)
      void act(
        {
          type: 'correct',
          targetEventId: last.revisionId,
          replacement: {
            type: 'record',
            ownerId: last.command.ownerId,
            values: { turn: last.command.values.turn!, points: correction },
          },
        },
        promptVersion,
      );
    else if (prompt && prompt !== 'correct') void act(prompt, promptVersion);
  }
  const draft = entryDraft(
    () => `${match.id}:molkky`,
    () => entryDraftScope(view),
    () => ({ points }),
    (data) => {
      points = data.points;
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
    {#if last && status !== 'cancelled'}
      <button class="button secondary" disabled={saving} onclick={() => confirm('correct')}
        ><MatchActionLabel icon="edit" label={messages.molkky.correct} /></button
      >
      <button
        class="button secondary"
        disabled={saving}
        onclick={() => confirm({ type: 'undo', targetEventId: last!.revisionId })}
        ><MatchActionLabel icon="undo" label={messages.molkky.undo} /></button
      >
    {/if}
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

<section class="game-play-area molkky-controls" aria-labelledby="molkky-title">
  <h2 id="molkky-title">{header ? messages.matches.scoreEntry : messages.molkky.title}</h2>

  <EntrySituation {status}
    ><div class="situation-active">
      <h3>{messages.molkky.turn(owner(current))}</h3>
      {#if activePlayer}<p role="status">
          <strong>{messages.generic.activeTeamPlayer(activePlayer.displayName)}</strong>
        </p>{/if}
    </div>
    <div class="situation-metric situation-active">
      <span>{messages.farkle.banked}</span><strong
        >{position.totals[current]}<small> / 50</small></strong
      >
    </div></EntrySituation
  >
  {#if status === 'in_progress' && (!selfOnly || allowedOwnerIds?.includes(current))}
    <form
      class="throw-form"
      onsubmit={(event) => {
        event.preventDefault();
        void act({
          type: 'record',
          ownerId: current,
          values: { points, turn: position.eventCount },
        });
      }}
    >
      <div class="throw-label">
        <label for="molkky-points">{messages.molkky.points}</label>
        <select id="molkky-points" bind:value={points} disabled={saving}>
          {#each throws as value (value)}<option {value}>{shotLabel(value)}</option>{/each}
        </select>
      </div>
      <div class="pins">
        {#each throws as value (value)}
          <button
            type="button"
            class="button secondary pin"
            class:miss={value === 0}
            aria-label={shotLabel(value)}
            aria-pressed={points === value}
            disabled={saving}
            onclick={() => (points = value)}
          >
            <Icon
              name={points === value ? 'check' : value === 0 ? 'close' : 'plus'}
              size={14}
            />{value}
          </button>
        {/each}
      </div>
      {#if position.totals[current]! + points > 50}<p class="overshoot">
          <Icon name="warning" size={18} />{messages.molkky.overshoot}
        </p>{/if}
      <div class="confirm-throw">
        <ScorePreview
          {match}
          state={view.state}
          command={() => ({
            type: 'record',
            ownerId: current,
            values: { points, turn: position.eventCount },
          })}
        />
        <button class="button" disabled={saving}
          ><Icon name="check" />{messages.molkky.record}</button
        >
      </div>
    </form>
  {/if}
  {#if missed.length}
    <ul class="misses" aria-label={messages.molkky.missList}>
      {#each missed as id (id)}<li class:eliminated={position.misses[id] === 3}>
          <Icon name={position.misses[id] === 3 ? 'cancel' : 'warning'} size={16} />
          {position.misses[id] === 3
            ? messages.molkky.eliminated(owner(id))
            : messages.molkky.misses(owner(id), position.misses[id]!)}
        </li>{/each}
    </ul>
  {/if}
  {#if notice}<p role="status">{notice}</p>{/if}
  <p class="error" role="alert">{error}</p>
</section>
<dialog
  bind:this={dialog}
  aria-labelledby="molkky-confirm"
  oncancel={(event) => {
    if (saving) event.preventDefault();
  }}
>
  <h2 id="molkky-confirm">{messages.generic.confirm}</h2>
  {#if prompt === 'correct'}<div class="game-field">
      <label for="molkky-correction">{messages.molkky.points}</label><input
        id="molkky-correction"
        type="number"
        min="0"
        max="12"
        step="1"
        bind:value={correction}
        disabled={saving}
      />
    </div>{/if}
  <p>{messages.molkky.confirmHint}</p>
  <p class="error" role="alert">{error}</p>
  <div class="button-row">
    <button class="button secondary" disabled={saving} onclick={() => dialog.close()}
      ><Icon name="close" />{messages.players.cancel}</button
    ><button class="button" disabled={saving} onclick={confirmAction}
      ><Icon name="check" />{messages.petanque.confirm}</button
    >
  </div>
</dialog>

<style>
  .molkky-controls {
    display: grid;
    gap: var(--space-4);
  }
  dialog {
    padding: var(--panel-padding);
  }
  .throw-form {
    margin: 0;
    container: molkky / inline-size;
    display: grid;
    gap: var(--space-3);
    grid-template-columns: minmax(0, 1fr);
  }
  .throw-label {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: var(--space-2);
    font-weight: 650;
  }
  .throw-label select {
    width: auto;
    max-width: 100%;
    min-height: 44px;
    font-variant-numeric: tabular-nums;
  }
  .pins {
    display: grid;
    grid-template-columns: repeat(5, minmax(0, 1fr));
    gap: var(--space-2);
  }
  .pins .pin {
    justify-self: stretch;
    min-height: 48px;
    padding: var(--space-1);
    gap: 2px;
    background: var(--soft);
    color: var(--text);
    font-size: 1.1rem;
    font-weight: 750;
    font-variant-numeric: tabular-nums;
  }
  .pins .miss {
    grid-row: span 3;
    color: var(--warning);
    flex-direction: column;
  }
  .pins [aria-pressed='true'] {
    background: var(--accent);
    color: var(--on-accent);
  }
  .confirm-throw {
    display: grid;
    gap: var(--space-3);
    align-items: center;
    overflow-wrap: anywhere;
  }
  .confirm-throw .button {
    justify-self: stretch;
  }
  .misses {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2) var(--space-4);
    padding: 0;
    margin: 0;
  }
  .misses li,
  .overshoot {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--warning);
    overflow-wrap: anywhere;
  }
  .misses .eliminated {
    color: var(--danger);
  }
  @container molkky (width < 16rem) {
    .pins {
      grid-template-columns: repeat(4, minmax(0, 1fr));
    }
    .pins .miss {
      grid-row: span 4;
    }
  }
  @container molkky (width >= 25rem) {
    .pins {
      grid-template-columns: repeat(7, minmax(0, 1fr));
    }
    .pins .miss {
      grid-row: span 2;
    }
  }
  @container molkky (width >= 32rem) {
    .confirm-throw {
      grid-template-columns: minmax(0, 1fr) auto;
    }
  }
</style>
