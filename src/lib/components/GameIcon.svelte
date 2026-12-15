<script lang="ts">
  import Icon from './Icon.svelte';
  import { gameArtwork } from './game-icons';

  let { game }: { game: string } = $props();
  const art = $derived(gameArtwork(game));
</script>

{#if art}
  <span
    class="game-piece"
    class:wide={art.columns === 4}
    style:background-position={art.position}
    aria-hidden="true"
  ></span>
{:else}
  <Icon name="games" size="75%" />
{/if}

<style>
  .game-piece {
    display: block;
    width: 100%;
    height: 100%;
    background: url('../assets/game-pieces-3x3.webp') no-repeat;
    background-size: 300% 300%;
  }
  .wide {
    background-image: url('../assets/game-pieces-4x3.webp');
    background-size: 400% 300%;
  }
</style>
