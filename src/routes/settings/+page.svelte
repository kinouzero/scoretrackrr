<script lang="ts">
  import { onMount } from 'svelte';
  import { messages } from '#lib/i18n/index';
  import type { LocalDatabase } from '#lib/storage/database';
  import PageHeader from '#lib/components/PageHeader.svelte';
  import Icon from '#lib/components/Icon.svelte';
  import PwaUpdateSettings from '#lib/components/PwaUpdateSettings.svelte';
  import { pwaUpdates } from '#lib/application/pwa-updates';
  import AboutSettings from '#lib/components/AboutSettings.svelte';
  import { cloudSync } from '#lib/application/mobile-status';
  import CloudSettings from '#lib/components/CloudSettings.svelte';
  import BackupSettings from '#lib/components/BackupSettings.svelte';
  import LanguageSettings from '#lib/components/LanguageSettings.svelte';
  import ThemeSettings from '#lib/components/ThemeSettings.svelte';
  import DartsSettings from '#lib/components/DartsSettings.svelte';

  let database = $state.raw<LocalDatabase>();
  let loading = $state(true);
  let transferBusy = $state(false);
  let error = $state('');

  onMount(() => {
    let active = true;
    void (async () => {
      try {
        const { LocalDatabase } = await import('#lib/storage/database');
        if (!active) return;
        database = new LocalDatabase();
        await database.open();
      } catch {
        if (active) {
          error = messages.settings.error;
        }
      } finally {
        if (active) loading = false;
      }
    })();
    return () => {
      active = false;
      database?.close();
    };
  });
</script>

<svelte:head><title>{messages.nav.settings} · {messages.appName}</title></svelte:head>
<PageHeader icon="settings" title={messages.settings.title} description={messages.settings.intro} />
<fieldset
  class="settings-stack settings-content"
  disabled={$pwaUpdates.applying}
  aria-label={messages.settings.title}
>
  {#if loading}<p role="status">{messages.settings.loading}</p>{/if}
  {#if error}<p class="notice error" role="alert">{error}</p>{/if}
  {#if database && !loading}<LanguageSettings {database} /><ThemeSettings {database} />{/if}
  <div class="settings-column">
    <DartsSettings />
    {#if import.meta.env.MODE !== 'mobile'}
      <PwaUpdateSettings {database} {transferBusy} />
    {/if}
  </div>
  <div class="settings-column">
    {#if $cloudSync}<CloudSettings sync={$cloudSync} bind:busy={transferBusy} />{/if}
    {#if database && !loading}<BackupSettings {database} bind:busy={transferBusy} />{/if}
    {#if import.meta.env.MODE !== 'mobile'}
      <section class="panel settings-panel" aria-labelledby="install-title">
        <h2 id="install-title"><Icon name="download" />{messages.settings.installTitle}</h2>
        <p>{messages.settings.install}</p>
        <p>{messages.settings.installDetail}</p>
        <p>{messages.settings.updates}</p>
      </section>
    {/if}
  </div>
  <AboutSettings />
</fieldset>

<style>
  .settings-content {
    min-width: 0;
    border: 0;
    padding: 0;
    margin: 0;
  }
  .settings-column {
    display: grid;
    align-content: start;
    gap: var(--section-gap);
    min-width: 0;
  }
  .settings-column:empty {
    display: none;
  }
  .settings-content :global(.settings-panel) {
    align-content: start;
    min-width: 0;
    overflow-wrap: anywhere;
    gap: var(--space-3);
  }
  .settings-content :global(h2) {
    display: flex;
    align-items: center;
    gap: var(--space-3);
    line-height: 1.25;
  }
  .settings-content :global(h2 .icon) {
    box-sizing: content-box;
    padding: var(--space-2);
    border-radius: 11px;
    color: var(--accent);
    background: var(--selected);
  }
  .settings-content :global(.setting-toggle) {
    background: transparent;
    padding: 0;
    min-height: 44px;
  }
  .settings-content :global(.setting-toggle:has(.field-hint)) {
    align-items: flex-start;
  }
  .settings-content :global([aria-live]:empty),
  .settings-content :global([role='status']:empty) {
    position: absolute;
  }
  /* Nested size containers can collapse settings panels on an offline Chromium reload. */
  @container content (width >= 22rem) {
    .settings-content :global(.preference-field) {
      grid-template-columns: minmax(0, 1fr) minmax(11rem, 45%);
      gap: var(--space-3);
      align-items: center;
    }
  }
  .settings-content :global(.form-actions .button) {
    flex: 1 1 auto;
  }
</style>
