<script lang="ts">
  import type { Snippet } from 'svelte';
  import Icon from './Icon.svelte';
  import type { IconName } from './icons';

  let {
    icon,
    title,
    description,
    children,
  }: {
    icon: IconName;
    title: string;
    description: string;
    children?: Snippet;
  } = $props();
</script>

<header class="page-heading">
  <span class="page-symbol" aria-hidden="true"><Icon name={icon} size={26} /></span>
  <h1>{title}</h1>
  <p>{description}</p>
  {#if children}<div class="page-action">{@render children()}</div>{/if}
</header>

<style>
  .page-heading {
    display: grid;
    grid-template-columns: auto minmax(0, 1fr) auto;
    align-items: center;
    gap: var(--space-1) var(--space-4);
    margin-block: 0 var(--section-gap);
  }
  .page-symbol {
    grid-row: 1 / 3;
    display: grid;
    place-items: center;
    width: 3.5rem;
    aspect-ratio: 1;
    color: var(--accent);
    background: var(--selected);
    border-radius: 1.05rem;
  }
  h1 {
    align-self: end;
    font-size: clamp(1.45rem, 3cqi, 2rem);
    font-weight: 750;
    letter-spacing: -0.035em;
    line-height: 1.15;
  }
  p {
    grid-column: 2;
    align-self: start;
    font-size: 0.94rem;
    line-height: 1.45;
    text-wrap: pretty;
  }
  .page-action {
    grid-area: 1 / 3 / 3 / 4;
    display: grid;
  }
  @container content (width < 44rem) {
    .page-heading {
      grid-template-columns: auto minmax(0, 1fr);
      gap: var(--space-2) var(--space-3);
    }
    .page-symbol {
      grid-row: 1;
      width: 2.5rem;
      border-radius: 0.8rem;
    }
    .page-symbol :global(.icon) {
      width: 1.35rem;
      height: 1.35rem;
    }
    h1 {
      align-self: center;
    }
    p {
      grid-column: 1 / -1;
      font-size: 0.875rem;
    }
    .page-action {
      grid-area: auto / 1 / auto / -1;
      margin-top: var(--space-1);
    }
  }
</style>
