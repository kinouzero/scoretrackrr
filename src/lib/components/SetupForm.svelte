<script lang="ts">
  import Icon from '#lib/components/Icon.svelte';
  import { onMount, tick, type Snippet } from 'svelte';
  import { messages } from '#lib/i18n/index';
  import { readPresets, savePresets, type SetupPreset } from '#lib/application/setup-presets';
  let {
    children,
    oncreate,
    oncancel,
    canCreate,
    gameId,
    capture,
    apply,
    disabled = false,
    busy = $bindable(false),
  }: {
    disabled?: boolean;
    busy?: boolean;
    children: Snippet;
    oncreate: (event: SubmitEvent) => void;
    oncancel: () => void;
    canCreate: boolean;
    gameId?: string;
    capture: () => Record<string, unknown>;
    apply: (options: Record<string, unknown>) => Promise<void>;
  } = $props();
  let items = $state<SetupPreset[]>([]),
    name = $state(''),
    selected = $state(''),
    notice = $state('');
  const choices = $derived(items.filter((item) => item.gameId === gameId));
  onMount(() => {
    if (gameId) items = readPresets();
  });
  let naming = $state(false);
  let nameInput = $state<HTMLInputElement>();
  let saveNotice = $state('');
  async function save() {
    if (!gameId || disabled || busy) return;
    saveNotice = '';
    if (!naming) {
      naming = true;
      await tick();
      nameInput?.focus();
      return;
    }
    notice = '';
    const title = name.trim();
    if (!title || items.length >= 40) {
      saveNotice = messages.play.presetLimit;
      return;
    }
    const preset = { id: crypto.randomUUID(), name: title, gameId, options: capture() };
    const next = [...items, preset];
    if (!savePresets(next)) {
      saveNotice = messages.play.storageError;
      return;
    }
    items = next;
    selected = preset.id;
    name = '';
    naming = false;
    saveNotice = messages.play.presetSaved;
  }
  async function load() {
    const preset = choices.find((item) => item.id === selected);
    if (!preset || busy || disabled) return;
    busy = true;
    saveNotice = '';
    notice = '';
    try {
      await apply(preset.options);
      notice = messages.play.presetApplied;
    } catch {
      notice = messages.play.presetUnavailable;
    } finally {
      busy = false;
    }
  }
  function remove() {
    if (disabled || busy) return;
    const next = items.filter((item) => item.id !== selected);
    if (!savePresets(next, selected)) {
      notice = messages.play.storageError;
      return;
    }
    items = next;
    selected = '';
    saveNotice = '';
    notice = '';
  }
</script>

<form onsubmit={oncreate}>
  {#if gameId && choices.length}
    <details class="setup-presets">
      <summary class="button secondary"
        ><Icon name="star" size={18} />{messages.play.presets}</summary
      >
      <div class="stack">
        <p class="field-hint">{messages.play.presetHint}</p>
        <label for={`preset-choice-${gameId}`}>{messages.play.presetChoose}</label>
        <select id={`preset-choice-${gameId}`} bind:value={selected} disabled={disabled || busy}
          ><option value="">—</option>{#each choices as preset (preset.id)}<option value={preset.id}
              >{preset.name}</option
            >{/each}</select
        >
        <div class="form-actions">
          <button
            type="button"
            class="button secondary"
            disabled={disabled || !selected || busy}
            onclick={load}><Icon name="check" />{messages.play.apply}</button
          ><button
            type="button"
            class="button secondary"
            disabled={disabled || !selected || busy}
            onclick={remove}><Icon name="trash" />{messages.matches.delete}</button
          >
        </div>
        {#if notice}<p role="status">{notice}</p>{/if}
      </div>
    </details>
  {/if}
  {@render children()}
  {#if gameId && naming}
    <label class="setup-name"
      >{messages.play.presetName}
      <input
        bind:this={nameInput}
        bind:value={name}
        maxlength="60"
        disabled={disabled || busy}
        onkeydown={(e) => {
          if (e.key === 'Enter' && !e.isComposing) {
            e.preventDefault();
            void save();
          }
          if (e.key === 'Escape') {
            e.preventDefault();
            naming = false;
            saveNotice = '';
          }
        }}
      />
    </label>
  {/if}
  {#if saveNotice}<p role="status">{saveNotice}</p>{/if}
  <div class="form-actions setup-actions">
    <button class="button" disabled={disabled || busy || !canCreate}>
      <Icon name="plus" />{disabled ? messages.petanque.saving : messages.petanque.createDraft}
    </button>
    {#if gameId}
      <button
        class="button secondary"
        type="button"
        disabled={disabled || busy || (naming && !name.trim())}
        onclick={save}><Icon name="save" />{messages.play.savePreset}</button
      >
    {/if}
    <button class="button secondary" type="button" disabled={disabled || busy} onclick={oncancel}>
      <Icon name="close" />{messages.players.cancel}
    </button>
  </div>
</form>

<style>
  .setup-name {
    display: grid;
    gap: var(--space-2);
  }
  .setup-actions {
    display: grid;
    grid-template-columns: 1fr 1fr;
  }
  .setup-actions .button {
    justify-self: stretch;
    min-width: 0;
    padding-inline: 0.65rem;
  }
  .setup-actions .button:first-child:nth-last-child(3) {
    grid-column: 1/-1;
  }
  @media (max-width: 540px) {
    .setup-actions {
      grid-template-columns: 1fr;
    }
  }
</style>
