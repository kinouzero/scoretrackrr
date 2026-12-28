<script lang="ts">
  import { onDestroy, tick } from 'svelte';
  import { getLocale, messages } from '#lib/i18n/index';
  import type { CloudSync, ConfirmTransfer, Direction } from '#lib/application/icloud';
  import type { CloudSummary } from '#lib/storage/cloud-sync';
  import SettingToggle from './SettingToggle.svelte';
  import Icon from './Icon.svelte';
  let { sync, busy = $bindable(false) }: { sync: CloudSync; busy?: boolean } = $props();
  const disabled = $derived(busy || $sync.status === 'busy');
  let dialog: HTMLDialogElement;
  let direction = $state<Direction>('push');
  let copies = $state.raw<CloudSummary[]>([]);
  let index = $state(0);
  const copy = $derived(copies[index]);
  let resolve: ((choice: number | undefined) => void) | undefined;
  let mounted = true;
  let requested = $state<boolean>();

  async function configure(enabled: boolean) {
    requested = enabled;
    try {
      await sync.configure(enabled);
    } finally {
      requested = undefined;
    }
  }

  function finish(choice?: number) {
    resolve?.(choice);
    resolve = undefined;
    copies = [];
  }
  onDestroy(() => {
    mounted = false;
    finish();
  });

  const confirm: ConfirmTransfer = async (previews) => {
    copies = previews;
    index = copies.length === 1 ? 0 : -1;
    await tick();
    if (!mounted) return;
    dialog.showModal();
    return new Promise((done) => {
      resolve = done;
    });
  };

  async function transfer(action: Direction) {
    if (disabled) return;
    busy = true;
    direction = action;
    try {
      await sync.transfer(action, confirm);
    } finally {
      busy = false;
    }
  }

  function date(value: string) {
    return new Date(value).toLocaleString(getLocale(), {
      dateStyle: 'short',
      timeStyle: 'medium',
    });
  }
</script>

<section class="panel settings-panel" aria-labelledby="cloud-title">
  <h2 id="cloud-title"><Icon name="transfer" />iCloud</h2>
  <SettingToggle
    label={messages.cloud.enable}
    hint={$sync.automatic ? messages.cloud.automatic : messages.cloud.hint}
    checked={requested ?? $sync.enabled}
    {disabled}
    onchange={configure}
  />
  {#if $sync.enabled && !$sync.automatic}
    <p>{messages.cloud.firstTransfer}</p>
  {/if}
  {#if $sync.status !== 'idle'}
    <p
      role="status"
      class:error={['error', 'invalid', 'conflict', 'unresolved'].includes($sync.status)}
    >
      {$sync.status === 'active' && $sync.automatic
        ? messages.cloud.afterMatch
        : messages.cloud[$sync.status]}
    </p>
  {/if}
  {#if $sync.enabled}
    <div class="form-actions">
      <button class="button secondary" type="button" {disabled} onclick={() => transfer('pull')}>
        <Icon name="download" />{messages.cloud.pull}
      </button>
      <button class="button secondary" type="button" {disabled} onclick={() => transfer('push')}>
        <Icon name="upload" />{messages.cloud.push}
      </button>
    </div>
  {/if}
</section>

<dialog
  bind:this={dialog}
  onclose={() => finish()}
  aria-labelledby="cloud-confirm"
  aria-describedby="cloud-warning"
>
  <div class="editor-fields">
    <h2 id="cloud-confirm">{messages.cloud[direction]}</h2>
    <p id="cloud-warning">
      {direction === 'push' ? messages.cloud.replaceCloud : messages.cloud.replaceDevice}
      {#if !$sync.automatic}{messages.cloud.automatic}{/if}
    </p>
    {#if copies.length > 1}
      <label
        >{messages.cloud.choose}
        <select bind:value={index}>
          <option value={-1} disabled>{messages.cloud.choose}</option>
          {#each copies as file, i (i)}
            <option value={i}>#{i + 1} · {date(file.modifiedAt)}</option>
          {/each}
        </select>
      </label>
    {:else if copy}
      <time datetime={copy.modifiedAt}>{date(copy.modifiedAt)}</time>
    {/if}
    {#if copy}
      <dl>
        <div>
          <dt>{messages.nav.players}</dt>
          <dd>{copy.players}</dd>
        </div>
        <div>
          <dt>{messages.nav.teams}</dt>
          <dd>{copy.teams}</dd>
        </div>
        <div>
          <dt>{messages.nav.matches}</dt>
          <dd>{copy.matches}</dd>
        </div>
        <div>
          <dt>{messages.games.favorites}</dt>
          <dd>{copy.favorites}</dd>
        </div>
        <div>
          <dt>{messages.play.presets}</dt>
          <dd>{copy.presets}</dd>
        </div>
      </dl>
    {/if}
    <div class="form-actions">
      <button class="button secondary" type="button" onclick={() => dialog.close()}>
        <Icon name="close" />{messages.players.cancel}
      </button>
      <button
        class="button"
        type="button"
        disabled={!copy}
        onclick={() => {
          dialog.close();
          finish(index);
        }}
      >
        <Icon name={direction === 'push' ? 'upload' : 'download'} />{messages.cloud[direction]}
      </button>
    </div>
  </div>
</dialog>

<style>
  dl {
    display: grid;
    gap: var(--space-2);
    background: var(--soft);
    margin: 0;
    padding: var(--space-3);
    border-radius: 12px;
  }
  dl div {
    display: flex;
    justify-content: space-between;
    gap: var(--space-2);
  }
  dd {
    margin: 0;
    font-weight: 700;
    font-variant-numeric: tabular-nums;
  }
</style>
