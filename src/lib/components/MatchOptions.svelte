<script lang="ts">
  import type { MatchRecord } from '#lib/domain/records';
  import { matchOptions } from '#lib/application/match-options';
  import { translate } from '#lib/i18n/catalog';
  import { messages, getLocale } from '#lib/i18n/index';
  let { match, compact = false }: { match: MatchRecord; compact?: boolean } = $props();
  const options = $derived(matchOptions(match));
</script>

<div class="match-options" class:compact>
  {#if !compact}<h3 class="sr-only">{messages.parameters.title}</h3>{/if}
  <ul aria-label={messages.parameters.title}>
    {#each options as option (option.key)}
      <li class="badge">
        {translate(getLocale(), `matchOptions.${option.key}`, option.values)}
      </li>
    {/each}
  </ul>
</div>

<style>
  .match-options {
    display: grid;
    gap: var(--space-2);
  }
  .compact {
    margin-block-start: var(--space-3);
  }
  ul {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
    margin: 0;
    padding: 0;
    list-style: none;
  }
  .match-options:not(.compact) ul {
    align-items: baseline;
    gap: 0.1rem 0.5rem;
  }
  .match-options:not(.compact) .badge {
    display: inline;
    padding: 0;
    min-height: 0;
    background: transparent;
    border: 0;
    text-align: start;
    color: var(--muted-text);
    font-size: 0.79rem;
    line-height: 1.4;
    font-weight: 550;
  }
  .match-options:not(.compact) li:not(:last-child)::after {
    content: '';
    display: inline-block;
    margin-inline-start: 0.5rem;
    vertical-align: middle;
    width: 3px;
    height: 3px;
    border-radius: 50%;
    background: var(--input-border);
  }
</style>
