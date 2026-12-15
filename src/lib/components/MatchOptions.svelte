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
  @container content (width < 48rem) {
    .match-options:not(.compact) ul {
      gap: 0.3rem;
    }
    .match-options:not(.compact) .badge {
      padding: 0.15rem 0.5rem;
      min-height: 24px;
    }
  }
  ul {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-2);
    margin: 0;
    padding: 0;
    list-style: none;
  }
</style>
