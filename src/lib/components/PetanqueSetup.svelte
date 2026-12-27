<script lang="ts">
  import Icon from '#lib/components/Icon.svelte';
  import SetupForm from './SetupForm.svelte';
  import TeamPicker from './TeamPicker.svelte';
  import { presetParticipants } from '#lib/storage/preset-participants';
  import { onMount } from 'svelte';
  import { resolve } from '$app/paths';
  import type { PlayerRecord } from '#lib/domain/records';
  import { LocalRepository } from '#lib/storage/repository';
  import PlayerPicker from './PlayerPicker.svelte';
  import type { LocalDatabase } from '#lib/storage/database';
  import { TeamRepository, type TeamRoster } from '#lib/storage/teams';
  import { PetanqueRepository } from '#lib/storage/petanque';
  import { petanqueErrorMessage } from '#lib/application/petanque-errors';
  import { messages } from '#lib/i18n/index';
  import SettingToggle from './SettingToggle.svelte';

  let {
    database,
    initialMode,
    initialTarget,
    ondismiss,
    oncreated,
  }: {
    database: LocalDatabase;
    initialMode?: 'individual' | 'teams';
    initialTarget?: 11 | 13;
    ondismiss: () => void;
    oncreated: (id: string) => void;
  } = $props();
  const teams = $derived(new TeamRepository(database));
  const matches = $derived(new PetanqueRepository(database));
  let dialog: HTMLDialogElement;
  let chosen = $state<TeamRoster[]>([]);
  let error = $state('');
  let saving = $state(false);
  let presetBusy = $state(false);
  let target = $state<11 | 13>(13);
  let mode = $state<'individual' | 'teams'>('individual');
  let boulesPerPlayer = $state<2 | 3>(3);
  let selectedPlayers = $state<PlayerRecord[]>([]);
  const profiles = $derived(new LocalRepository(database));
  let firstThrowOwnerId = $state('');
  const players = $derived(
    mode === 'individual' ? selectedPlayers : chosen.flatMap((roster) => roster.members),
  );
  const organizerPlayerId = $derived(players[0]?.id ?? '');
  const sides = $derived(
    mode === 'individual'
      ? selectedPlayers.map((player) => ({ id: player.id, name: player.displayName }))
      : chosen.map((roster) => roster.team),
  );
  onMount(() => {
    mode = initialMode ?? 'individual';
    target = initialTarget ?? 13;
    dialog.showModal();
  });
  function capturePreset() {
    return {
      mode,
      target,
      boulesPerPlayer,
      playerIds: mode === 'individual' ? selectedPlayers.map((player) => player.id) : [],
      teamIds: mode === 'teams' ? chosen.map((roster) => roster.team.id) : [],
    };
  }
  async function applyPreset(options: Record<string, unknown>) {
    if (
      !['individual', 'teams'].includes(String(options.mode)) ||
      ![11, 13].includes(Number(options.target)) ||
      ![2, 3].includes(Number(options.boulesPerPlayer))
    )
      throw new Error('Invalid preset');
    const restored = await presetParticipants(database, options.playerIds, options.teamIds);
    mode = options.mode as typeof mode;
    target = options.target as 11 | 13;
    boulesPerPlayer = options.boulesPerPlayer as 2 | 3;
    selectedPlayers = restored.players;
    chosen = restored.rosters;
    firstThrowOwnerId = '';
  }
  async function create(event: SubmitEvent) {
    event.preventDefault();
    if (saving || presetBusy) return;
    error = '';
    if (
      sides.length < 2 ||
      sides.length > 16 ||
      !players.some((player) => player.id === organizerPlayerId) ||
      !sides.some((side) => side.id === firstThrowOwnerId)
    ) {
      error = messages.petanque.invalidSetup;
      return;
    }
    saving = true;
    try {
      const match = await matches.create({
        id: crypto.randomUUID(),
        target,
        organizerPlayerId,
        firstThrowOwnerId,
        mode,
        boulesPerPlayer,
        playerIds: mode === 'individual' ? players.map((player) => player.id) : [],
        teams: (mode === 'teams' ? chosen : []).map((roster) => ({
          id: roster.team.id,
          revision: roster.team.revision ?? 0,
        })),
        createdAt: new Date().toISOString(),
      });
      oncreated(match.id);
    } catch (failure) {
      error = petanqueErrorMessage(failure, true);
    } finally {
      saving = false;
    }
  }
</script>

<dialog
  bind:this={dialog}
  aria-labelledby="petanque-setup-title"
  onclose={ondismiss}
  oncancel={(event) => {
    if (saving) event.preventDefault();
  }}
>
  <h2 id="petanque-setup-title">{messages.petanque.setup}</h2>
  <a class="text-button" href={resolve('/teams')}
    ><Icon name="teams" />{messages.petanque.manageTeams}</a
  >
  <SetupForm
    oncreate={create}
    oncancel={() => dialog.close()}
    disabled={saving}
    bind:busy={presetBusy}
    gameId="petanque"
    capture={capturePreset}
    apply={applyPreset}
    canCreate={sides.length >= 2 && sides.length <= 16}
  >
    <fieldset class="editor-fields" disabled={saving || presetBusy}>
      <fieldset class="setup-parameters">
        <legend>{messages.parameters.title}</legend>
        <SettingToggle
          label={messages.parameters.petanqueShort}
          hint={messages.parameters.petanqueHint}
          checked={target === 11}
          onchange={(enabled) => (target = enabled ? 11 : 13)}
        />
      </fieldset>
      <SettingToggle
        label={messages.parameters.teamPlay}
        checked={mode === 'teams'}
        onchange={(enabled) => {
          mode = enabled ? 'teams' : 'individual';
          firstThrowOwnerId = '';
        }}
      />
      {#if mode === 'individual'}
        <PlayerPicker match repository={profiles} bind:selected={selectedPlayers} />
      {:else}
        <TeamPicker
          repository={teams}
          bind:selected={chosen}
          onselectionchange={() => (firstThrowOwnerId = '')}
        />
      {/if}
      {#if sides.length > 2}<p class="field-hint">{messages.petanque.freePlay}</p>{/if}
      <label for="petanque-boules">{messages.petanque.boules}</label><select
        id="petanque-boules"
        bind:value={boulesPerPlayer}
      >
        <option value={3}>3</option><option value={2}>2</option>
      </select>
      <label for="petanque-first">{messages.petanque.firstThrow}</label><select
        id="petanque-first"
        bind:value={firstThrowOwnerId}
        required
      >
        <option value="">{messages.petanque.chooseOption}</option
        >{#each sides as side (side.id)}<option value={side.id}>{side.name}</option>{/each}
      </select>
    </fieldset>
    <p class="error" role="alert">{error}</p>
  </SetupForm>
</dialog>
