<script lang="ts">
  import type { Snippet } from 'svelte';
  import type { MatchStatus } from '#lib/domain/records';
  import { messages } from '#lib/i18n/index';
  import Icon from './Icon.svelte';
  let { status, children }: { status: MatchStatus; children?: Snippet } = $props();
</script>

{#if status !== 'finished' && status !== 'cancelled'}
  <div class="entry-situation" class:quiet={status !== 'in_progress'}>
    <div class="situation-label">
      <span
        ><Icon name={status === 'paused' ? 'pause' : 'play'} size={16} />{messages.play
          .situation}</span
      >
      <span class="situation-state">{messages.play.entryStates[status]}</span>
    </div>
    {#if children}<div class="situation-content">{@render children()}</div>{/if}
  </div>
{/if}
