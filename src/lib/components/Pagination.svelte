<script lang="ts">
  import { messages } from '#lib/i18n/index';
  import Icon from './Icon.svelte';
  let {
    pageIndex = $bindable(),
    hasMore,
    loading = false,
    label,
  }: {
    pageIndex: number;
    hasMore: boolean;
    loading?: boolean;
    label: string;
  } = $props();
</script>

{#if pageIndex > 0 || hasMore}
  <div class="profile-pagination" role="group" aria-label={label}>
    <button
      type="button"
      class="button secondary"
      disabled={loading || pageIndex === 0}
      onclick={() => pageIndex--}
    >
      <Icon name="arrow-left" />{messages.players.previous}
    </button>
    <span aria-live="polite">{messages.players.page(pageIndex + 1)}</span>
    <button
      type="button"
      class="button secondary"
      disabled={loading || !hasMore}
      onclick={() => pageIndex++}
    >
      <Icon name="arrow-right" />{messages.players.next}
    </button>
  </div>
{/if}
