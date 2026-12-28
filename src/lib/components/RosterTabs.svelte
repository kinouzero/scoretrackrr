<script lang="ts">
  import { resolve } from '$app/paths';
  import { messages } from '#lib/i18n/index';
  import Icon from './Icon.svelte';
  let { active }: { active: 'players' | 'teams' } = $props();
</script>

<div class="switcher" role="group" aria-label={messages.stats.roster}>
  {#each ['players', 'teams'] as section (section)}
    <a
      href={resolve(section === 'players' ? '/players' : '/teams')}
      aria-current={active === section ? 'page' : undefined}
    >
      <Icon name={section === 'players' ? 'player' : 'teams'} />
      {section === 'players' ? messages.nav.players : messages.nav.teams}
    </a>
  {/each}
</div>
