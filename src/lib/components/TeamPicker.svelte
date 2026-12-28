<script lang="ts">
  import Pagination from '#lib/components/Pagination.svelte';
  import { liveQuery } from 'dexie';
  import type { TeamRepository, TeamRoster } from '#lib/storage/teams';
  import { messages } from '#lib/i18n/index';
  import ParticipantOrder from './ParticipantOrder.svelte';
  import TeamAvatar from './TeamAvatar.svelte';
  let {
    repository,
    onselectionchange,
    selected = $bindable<TeamRoster[]>([]),
  }: {
    onselectionchange?: () => void;
    repository: TeamRepository;
    selected?: TeamRoster[];
  } = $props();
  function update(next: TeamRoster[]) {
    if (next.length !== selected.length) onselectionchange?.();
    selected = next;
  }
  let loading = $state(true);
  let search = $state('');
  let pageIndex = $state(0);
  let items = $state<TeamRoster[]>([]);
  let hasMore = $state(false);
  let error = $state('');
  const chosenMembers = $derived(
    new Set(selected.flatMap((roster) => roster.members.map((member) => member.id))),
  );
  const available = $derived(
    items.filter((roster) => !selected.some((item) => item.team.id === roster.team.id)),
  );
  $effect(() => {
    const options = { search, page: pageIndex };
    loading = true;
    error = '';
    const subscription = liveQuery(() => repository.listTeams(options)).subscribe({
      next(result) {
        if (options.page && !result.items.length) {
          pageIndex = 0;
          return;
        }
        loading = false;
        items = result.items;
        hasMore = result.hasMore;
      },
      error() {
        loading = false;
        error = messages.teams.error;
      },
    });
    return () => subscription.unsubscribe();
  });
</script>

<fieldset class="player-picker match-picker">
  <legend>{messages.generic.teams}</legend>
  <label
    ><input
      aria-label={messages.petanque.search}
      placeholder={messages.petanque.search}
      type="search"
      bind:value={search}
      oninput={() => (pageIndex = 0)}
    /></label
  >
  {#if selected.length && available.some( (roster) => roster.members.some( (member) => chosenMembers.has(member.id) ) )}<p
      class="field-hint"
    >
      {messages.petanque.rosterHint}
    </p>{/if}
  {#if loading}<p role="status">{messages.teams.loading}</p>
  {:else if error}<p role="alert" class="error">{error}</p>
  {:else if items.length === 0}<p>{messages.petanque.noTeams}</p>
  {:else}
    <div class="picker-options">
      {#each available as roster (roster.team.id)}
        <button
          type="button"
          class="picker-option team-choice"
          disabled={selected.length >= 16 ||
            !roster.members.length ||
            roster.members.some(
              (member) => member.deletedAt || member.archivedAt || chosenMembers.has(member.id),
            )}
          onclick={() => update([...selected, roster])}
          aria-label={messages.petanque.choose(roster.team.name)}
          ><TeamAvatar team={roster.team} /><span
            >{roster.team.name}<small
              >{roster.members.map((member) => member.displayName).join(' · ')}</small
            ></span
          ></button
        >
      {/each}
    </div>
  {/if}
  <Pagination bind:pageIndex {loading} {hasMore} label={messages.teams.title} />
  <ParticipantOrder items={selected} onchange={update} />
</fieldset>

<style>
  .team-choice {
    text-align: left;
    color: var(--text);
    background: var(--surface);
  }
  .team-choice:disabled {
    opacity: 0.55;
    cursor: not-allowed;
  }
</style>
