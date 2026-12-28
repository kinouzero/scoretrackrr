<script lang="ts">
  import { messages } from '#lib/i18n/index';
  import type { CloudSync } from '#lib/application/icloud';
  import SettingToggle from './SettingToggle.svelte';
  import Icon from './Icon.svelte';
  let { sync, disabled }: { sync: CloudSync; disabled: boolean } = $props();
  const busy = $derived(disabled || $sync.status === 'busy');
</script>

<section class="panel settings-panel" aria-labelledby="cloud-title">
  <h2 id="cloud-title"><Icon name="transfer" />iCloud</h2>
  <SettingToggle
    label={messages.cloud.enable}
    hint={messages.cloud.hint}
    checked={$sync.enabled}
    disabled={busy}
    onchange={(enabled) => void sync.run(enabled)}
  />
  {#if $sync.enabled}
    <button class="button secondary" type="button" disabled={busy} onclick={() => void sync.run()}>
      <Icon name="replay" />{messages.cloud.sync}
    </button>
  {/if}
  {#if $sync.status !== 'off'}
    <p role="status" class:error={$sync.status === 'error' || $sync.status === 'conflict'}>
      {messages.cloud[$sync.status]}
    </p>
  {/if}
</section>
