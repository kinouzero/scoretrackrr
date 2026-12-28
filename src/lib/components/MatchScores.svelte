<script lang="ts">
  import type { Snippet } from 'svelte';
  import { matchOptions } from '#lib/application/match-options';
  import { participantName } from '#lib/domain/participants';
  import type { MatchRecord, MatchProjectionRecord } from '#lib/domain/records';
  import { getLocale, messages } from '#lib/i18n/index';
  import Icon from './Icon.svelte';
  import PlayerAvatar from './PlayerAvatar.svelte';
  import TeamAvatar from './TeamAvatar.svelte';

  let {
    match,
    projection,
    activeId,
    sideDetail,
    children,
  }: {
    match: MatchRecord;
    projection: MatchProjectionRecord;
    activeId?: string | null;
    sideDetail?: Snippet<[string]>;
    children?: Snippet;
  } = $props();
  const number = $derived(new Intl.NumberFormat(getLocale(), { maximumFractionDigits: 12 }));
  const winners = $derived(projection.winnerIds ?? []);
  const target = $derived(
    matchOptions(match).find((option) => option.key === 'target')?.values.value,
  );
</script>

<section class="journal-summary" aria-label={messages.matches.scores}>
  {@render children?.()}
  {#if winners.length}
    <p class="winner" role="status">
      <Icon name="flag" />{messages.matches.winner(
        winners.map((id) => participantName(match, id)).join(', '),
      )}
    </p>
  {/if}
  <ul class="journal-scores" aria-label={messages.matches.scores}>
    {#each Object.entries(projection.totals) as [id, total] (id)}
      {@const team = match.teamsSnapshot.find((item) => item.id === id)}
      {@const player = match.playersSnapshot.find((item) => item.id === id)}
      {@const active = projection.status === 'in_progress' && activeId === id}
      <li class:active class:won={winners.includes(id)} aria-current={active ? 'true' : undefined}>
        <span class="score-owner">
          {#if team}<TeamAvatar {team} />{:else if player}<PlayerAvatar profile={player} />{/if}
          <span>{participantName(match, id)}</span>
        </span><strong>{number.format(total)}</strong>
        {@render sideDetail?.(id)}
        {#if typeof target === 'number' && target > 0}
          <span class="progress" aria-hidden="true"
            ><span style:width={Math.min(100, Math.max(0, (100 * total) / target)) + '%'}
            ></span></span
          >
        {/if}
      </li>
    {/each}
  </ul>
</section>

<style>
  .journal-summary {
    display: grid;
    gap: var(--space-3);
    min-width: 0;
    container: scores / inline-size;
    overflow-wrap: anywhere;
  }
  .winner {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    font-size: clamp(1.05rem, 2cqi, 1.35rem);
    font-weight: 750;
    color: var(--success);
  }
  .journal-scores {
    list-style: none;
    padding: 0;
    margin: 0;
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(min(100%, max(8.5rem, 15%)), 1fr));
    gap: var(--space-2);
  }
  li {
    position: relative;
    min-width: 0;
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    align-items: center;
    gap: var(--space-1) var(--space-2);
    border-radius: 14px;
    background: var(--surface);
    padding: var(--space-3);
    box-shadow: var(--shadow);
  }
  .active,
  .won {
    background: var(--highlight, var(--selected));
    box-shadow: inset 0 0 0 1.5px currentColor;
    color: var(--accent);
  }
  .won {
    --highlight: color-mix(in srgb, var(--success) 10%, var(--surface));
    color: var(--success);
  }
  .score-owner {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    min-width: 0;
    font-size: 0.9rem;
    font-weight: 650;
    line-height: 1.25;
  }
  .score-owner :global(.player-avatar) {
    width: 2rem;
    height: 2rem;
    flex-basis: 2rem;
    font-size: 0.95rem;
    border-radius: 10px;
  }
  strong {
    font-size: clamp(1.4rem, 3cqi, 2rem);
    font-variant-numeric: tabular-nums;
    letter-spacing: -0.035em;
    line-height: 1.06;
    max-width: 7ch;
  }
  li > :global(.side-wins),
  .progress {
    grid-column: 1 / -1;
  }
  .progress {
    display: block;
    margin-top: var(--space-1);
    height: 4px;
    border-radius: 4px;
    background: var(--border);
  }
  .progress > span {
    display: block;
    height: 100%;
    border-radius: inherit;
    background: var(--accent);
  }
  .won .progress > span {
    background: var(--success);
  }
  @container scores (width < 36rem) {
    li {
      padding: 0.6rem;
      gap: var(--space-1);
    }
    .score-owner {
      font-size: 0.8rem;
      gap: 0.375rem;
    }
    .score-owner :global(.player-avatar) {
      width: 1.55rem;
      height: 1.55rem;
      flex-basis: 1.55rem;
      font-size: 0.8rem;
      border-radius: 8px;
    }
    strong {
      font-size: 1.28rem;
    }
  }
  @container content (width >= 55rem) {
    :global(.match-detail[data-layout='turn']:not(.ended)) .journal-scores {
      grid-template-columns: minmax(0, 1fr);
    }
    :global(.match-detail[data-layout='turn']:not(.ended)) li {
      padding: var(--space-4);
    }
    :global(.match-detail[data-layout='turn']:not(.ended)) strong {
      font-size: clamp(1.65rem, 9cqi, 2.25rem);
    }
    :global(.match-detail[data-layout='turn']:not(.ended)) .score-owner {
      font-size: 1rem;
    }
    :global(.match-detail[data-layout='turn']:not(.ended)) .score-owner :global(.player-avatar) {
      width: 2.25rem;
      height: 2.25rem;
      flex-basis: 2.25rem;
    }
  }
</style>
