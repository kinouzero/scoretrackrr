<script module lang="ts">
  import type { Snippet } from 'svelte';
  export type HeaderRenderer = Snippet<[Snippet, Snippet?, Snippet<[string]>?, (string | null)?]>;
</script>

<script lang="ts">
  let {
    renderer,
    actions,
    scoreboard,
    sideDetail,
    activeId,
  }: {
    renderer?: HeaderRenderer;
    actions: Snippet;
    scoreboard?: Snippet;
    sideDetail?: Snippet<[string]>;
    activeId?: string | null;
  } = $props();
</script>

{#if renderer}
  {@render renderer(actions, scoreboard, sideDetail, activeId)}
{:else}
  <div class="button-row">
    {@render actions()}
  </div>
  {@render scoreboard?.()}
{/if}

<style>
  .button-row {
    display: flex;
    flex-wrap: wrap;
    gap: var(--space-3);
  }
</style>
