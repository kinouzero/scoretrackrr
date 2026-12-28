<script lang="ts">
  import { untrack } from 'svelte';
  import SkullCounter from './SkullCounter.svelte';
  import type { SkullResultDraft } from '#lib/application/skull-counters';
  import {
    skullResultScore,
    skullCaptures,
    type SkullKingOptions,
    type SkullCapture,
  } from '#lib/domain/games/skull-king';
  import { entryDraft } from '../application/entry-draft.svelte';
  import Icon from '#lib/components/Icon.svelte';
  import { type SkullEntry } from '#lib/domain/games/skull-king';
  import type { PlayerProfileInput } from '#lib/domain/players';
  import { messages } from '#lib/i18n/index';
  import PlayerAvatar from './PlayerAvatar.svelte';

  let {
    id,
    options,
    limits,
    onupdate,
    draftScope,
    draftId,
    name,
    profile,
    entry,
    cards,
    bidding,
    bid = $bindable(),
    disabled,
    open,
    ontoggle,
    onrecord,
    focusRequested = false,
    onfocused,
  }: {
    id: string;
    options: SkullKingOptions;
    limits: SkullResultDraft;
    onupdate: (id: string, draft: SkullResultDraft) => void;
    draftScope: string;
    draftId: string;
    name: string;
    profile?: PlayerProfileInput;
    entry: SkullEntry;
    cards: number;
    bidding: boolean;
    bid?: number | '';
    disabled: boolean;
    open: boolean;
    ontoggle: () => void;
    onrecord: (values: Record<string, number>) => void;
    focusRequested?: boolean;
    onfocused: () => void;
  } = $props();
  const caps = $derived(skullCaptures(options));
  const fields = $derived(Object.keys(caps) as SkullCapture[]);
  const requiresTrick = (field: SkullCapture) => field !== 'monsters' && field !== 'loot';
  const captureIcons = { mermaids: 'mermaid', pirates: 'pirate', king: 'skull' } as const;
  let won = $state<number | undefined>(0);
  let bonuses = $state<Record<string, number>>({
    c14: 0,
    b14: 0,
    mermaids: 0,
    pirates: 0,
    king: 0,
  });
  let wonControl = $state.raw<HTMLDivElement>();
  let toggleButton = $state.raw<HTMLButtonElement>();
  const saved = $derived(entry.won !== null);
  const actualWon = $derived(entry.won ?? won ?? 0);
  const captures = $derived(saved ? entry : bonuses);
  const score = $derived(
    entry.bid === null ? null : skullResultScore(cards, entry.bid, actualWon, captures, options),
  );
  $effect(() => {
    if (focusRequested && wonControl && !bidding && !saved && !disabled) {
      wonControl.focus();
      onfocused();
    }
  });
  $effect(() => {
    const active = fields;
    untrack(() => {
      bonuses = Object.fromEntries(active.map((field) => [field, bonuses[field] ?? 0]));
    });
  });
  const valid = $derived(
    Number.isInteger(won) &&
      (won ?? 0) >= 0 &&
      (won ?? 0) <= limits.won &&
      fields.every(
        (field) =>
          Number.isInteger(bonuses[field]) &&
          bonuses[field]! >= 0 &&
          bonuses[field]! <= (limits[field] ?? 0),
      ),
  );
  $effect(() => {
    const snapshot: SkullResultDraft = {
      won: won ?? 0,
      c14: bonuses.c14!,
      b14: bonuses.b14!,
      mermaids: bonuses.mermaids!,
      pirates: bonuses.pirates!,
      king: bonuses.king!,
      ...Object.fromEntries(fields.map((field) => [field, bonuses[field] ?? 0])),
    };
    untrack(() => onupdate(id, snapshot));
  });
  function changeWon(value: number) {
    won = value;
    if (value === 0)
      bonuses = Object.fromEntries(
        fields.map((field) => [field, requiresTrick(field) ? 0 : (bonuses[field] ?? 0)]),
      );
  }
  function submit(event: SubmitEvent) {
    event.preventDefault();
    if (disabled || saved || !valid) return;
    onrecord({
      won: won!,
      ...Object.fromEntries(fields.map((field) => [field, bonuses[field] ?? 0])),
    });
  }
  entryDraft(
    () => `${draftId}:skull-bonus:${id}`,
    () => draftScope,
    () => ({ won, bonuses }),
    (data) => {
      if (
        !Number.isInteger(data.won) ||
        data.won! < 0 ||
        data.won! > cards ||
        (data.won === 0 &&
          fields.some((field) => requiresTrick(field) && data.bonuses[field] !== 0)) ||
        fields.some(
          (field) =>
            !Number.isInteger(data.bonuses[field]) ||
            data.bonuses[field]! < 0 ||
            data.bonuses[field]! > (caps[field] ?? 0),
        )
      )
        return false;
      won = data.won;
      bonuses = data.bonuses;
    },
  );
</script>

<article
  class="player-card stack"
  class:bidding
  class:expanded={open}
  class:saved
  aria-labelledby={`skull-player-${id}`}
>
  <header>
    <div class="identity">
      {#if profile}<PlayerAvatar {profile} />{/if}
      <h4 id={`skull-player-${id}`}>{name}</h4>
    </div>
    {#if !bidding && score !== null}<span
        class="score"
        class:negative={score < 0}
        aria-label={messages.skull.preview(score)}>{score > 0 ? '+' : ''}{score}</span
      >{/if}
  </header>
  {#if !bidding || entry.bid !== null}
    <div class="round-summary">
      <span>{messages.skull.bid} <strong>{entry.bid}</strong></span>
      {#if saved}<span>{messages.skull.won} <strong>{entry.won}</strong></span>
        <span class="saved-label"><Icon name="check" size={16} />{messages.skull.saved}</span>
      {/if}
    </div>
  {/if}
  {#if bidding}
    {#if entry.bid === null}
      <label class="sr-only" for={`skull-bid-${id}`}>{messages.skull.bid}</label>
      <select
        id={`skull-bid-${id}`}
        form="skull-bids"
        class="bid-choice"
        aria-label={messages.skull.bidFor(name)}
        bind:value={bid}
        required
        {disabled}
      >
        <option value="" disabled>—</option>
        {#each Array.from({ length: cards + 1 }, (_, i) => i) as value (value)}<option {value}
            >{value}</option
          >{/each}
      </select>
    {/if}
  {:else}
    <form class="stack player-result" aria-labelledby={`skull-player-${id}`} onsubmit={submit}>
      {#if !saved}
        <div
          class="tricks-heading"
          role="group"
          aria-label={messages.skull.won}
          tabindex="-1"
          bind:this={wonControl}
        >
          <span>{messages.skull.won}</span>
          <SkullCounter
            id={`skull-won-${id}`}
            label={messages.skull.won}
            value={actualWon}
            maximum={limits.won}
            {disabled}
            onchange={changeWon}
          />
        </div>
      {/if}
      <button
        type="button"
        class="bonus-toggle"
        bind:this={toggleButton}
        aria-expanded={open}
        aria-controls={`skull-bonuses-${id}`}
        onclick={ontoggle}
      >
        <Icon name="sparkle" size={18} /><span>{messages.skull.bonusesFor(name)}</span><span
          aria-hidden="true"><Icon name={open ? 'chevron-up' : 'chevron-down'} size={18} /></span
        >
      </button>
      {#if open}
        <section
          id={`skull-bonuses-${id}`}
          class="bonus-panel stack"
          aria-label={messages.skull.bonusesFor(name)}
        >
          <p>
            {options.scoring === 'rascal' ? messages.skull.rascalHint : messages.skull.bonusHint}
          </p>
          {#if options.loot}<p>{messages.skull.lootHint}</p>{/if}
          {#if !saved && actualWon === 0}<p>
              {options.expansion || options.loot
                ? messages.skull.noTrickHint
                : messages.skull.needTrick}
            </p>{/if}
          <p>{messages.skull.inventoryHint}</p>
          <div class="bonus-grid">
            {#each fields as field (field)}
              <div class="capture">
                <label for={`skull-${id}-${field}`}
                  ><span
                    class="capture-symbol"
                    class:black-card={field === 'b14'}
                    aria-hidden="true"
                    >{#if field === 'c14' || field === 'b14'}14{:else}<Icon
                        name={field in captureIcons
                          ? captureIcons[field as keyof typeof captureIcons]
                          : 'sparkle'}
                        size={22}
                      />{/if}</span
                  >{messages.skull.bonusFields[field]}</label
                >
                <SkullCounter
                  id={`skull-${id}-${field}`}
                  label={messages.skull.bonusFields[field]}
                  value={captures[field] ?? 0}
                  maximum={limits[field] ?? 0}
                  disabled={disabled || saved || (actualWon === 0 && requiresTrick(field))}
                  onchange={(value) => {
                    bonuses[field] = value;
                  }}
                />
              </div>
            {/each}
          </div>
          <div class="bonus-footer">
            <p>{messages.skull.preview(score ?? 0)}</p>
            <button
              type="button"
              class="button secondary"
              onclick={() => {
                toggleButton?.focus();
                ontoggle();
              }}><Icon name="close" />{messages.skull.closeBonuses}</button
            >
          </div>
        </section>
      {/if}
      {#if !saved}<button class="button" disabled={disabled || !valid}
          ><Icon name="check" />{messages.skull.recordResult}</button
        >{/if}
    </form>
  {/if}
</article>

<style>
  .stack {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    gap: var(--space-3);
  }
  .player-result {
    margin: 0;
  }
  .player-result > .button {
    justify-self: stretch;
  }
  .player-card {
    min-width: 0;
    padding: var(--space-3);
    border-radius: 16px;
    background: var(--surface);
    border: 1px solid var(--border);
    overflow-wrap: anywhere;
  }
  .player-card.expanded {
    border-color: var(--success);
  }
  .player-card.bidding {
    grid-template-columns: minmax(0, 1fr) auto;
    align-items: center;
  }
  .bid-choice {
    width: 5.25rem;
    min-height: 44px;
    font-weight: 750;
    font-variant-numeric: tabular-nums;
  }
  header,
  .identity,
  .round-summary,
  .tricks-heading,
  .bonus-footer {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    flex-wrap: wrap;
  }
  header,
  .tricks-heading,
  .bonus-footer {
    justify-content: space-between;
  }
  .identity {
    min-width: 0;
    flex: 1;
    flex-wrap: nowrap;
  }
  .identity :global(.player-avatar) {
    flex-basis: 36px;
    width: 36px;
    height: 36px;
    border-radius: 12px;
    border-width: 2px;
    font-size: 1rem;
  }
  h4 {
    font-size: 1.075rem;
    font-weight: 750;
    line-height: 1.3;
    overflow-wrap: anywhere;
  }
  .score {
    font-size: 1.375rem;
    font-weight: 800;
    color: var(--success);
    font-variant-numeric: tabular-nums;
  }
  .score.negative {
    color: var(--danger);
  }
  .round-summary {
    color: var(--muted-text);
    font-size: 0.875rem;
    gap: var(--space-1) var(--space-3);
  }
  .round-summary strong {
    color: var(--text);
    margin-inline-start: var(--space-1);
    font-variant-numeric: tabular-nums;
  }
  .saved-label {
    display: inline-flex;
    align-items: center;
    gap: var(--space-1);
    color: var(--success);
    font-weight: 700;
  }
  .tricks-heading {
    font-size: 0.875rem;
    font-weight: 650;
  }
  .bonus-toggle {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-2);
    min-height: 44px;
    padding: var(--space-2) var(--space-3);
    border: 1px solid color-mix(in srgb, var(--success) 32%, transparent);
    border-radius: 12px;
    background: color-mix(in srgb, var(--success) 8%, var(--surface));
    color: var(--success);
    font-weight: 700;
    font-size: 0.9rem;
    text-align: start;
  }
  .bonus-toggle > span:nth-child(2) {
    flex: 1;
    min-width: 0;
  }
  .bonus-toggle[aria-expanded='true'] {
    background: var(--success);
    color: light-dark(#fff, #142719);
  }
  .bonus-panel {
    padding-top: var(--space-3);
    border-top: 1px solid var(--border);
    gap: var(--space-2);
  }
  .bonus-panel p {
    font-size: 0.875rem;
    color: var(--muted-text);
  }
  .bonus-grid {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(min(100%, 12rem), 1fr));
    gap: var(--space-2);
  }
  .capture {
    display: grid;
    gap: var(--space-2);
    align-content: space-between;
    padding: var(--space-2);
    border-radius: 12px;
    background: var(--soft);
  }
  .capture label {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    font-size: 0.875rem;
  }
  .bonus-footer p {
    font-weight: 700;
    color: var(--text);
  }
  @container skull (width >= 29rem) {
    .player-card:not(.bidding) {
      grid-template-columns: minmax(0, 1fr) auto;
      align-items: center;
    }
    .player-result {
      grid-column: 1/-1;
      grid-template-columns: repeat(2, minmax(0, 1fr));
    }
    .tricks-heading,
    .bonus-panel,
    .saved .bonus-toggle {
      grid-column: 1/-1;
    }
    .expanded .player-result > .button {
      grid-column: 1/-1;
    }
    .expanded .bonus-toggle {
      grid-column: 1/-1;
    }
  }
  @container skull (width >= 50rem) {
    .player-card:not(.bidding) {
      padding: var(--space-4);
    }
    .player-result {
      grid-template-columns: minmax(18rem, 1fr) minmax(0, 1fr) minmax(0, 1fr);
      align-items: stretch;
    }
    .tricks-heading {
      grid-column: auto;
    }
    .expanded:not(.saved) .bonus-toggle {
      grid-column: 2/-1;
    }
    .saved:not(.expanded) {
      grid-template-columns: minmax(0, 1fr) auto minmax(13rem, 0.75fr);
    }
    .saved:not(.expanded) .player-result {
      grid-column: auto;
      display: flex;
    }
    .saved .bonus-toggle {
      width: 100%;
    }
  }
  .capture-symbol {
    display: grid;
    place-items: center;
    flex: 0 0 32px;
    min-height: 36px;
    border-radius: 8px;
    background: var(--surface);
    color: var(--success);
    font-weight: 800;
    font-size: 1.25rem;
  }
  .capture-symbol.black-card {
    color: var(--text);
  }
  button:disabled {
    opacity: 0.5;
    cursor: default;
  }
</style>
