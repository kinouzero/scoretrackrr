<script lang="ts">
  import Icon from '#lib/components/Icon.svelte';
  import { onDestroy } from 'svelte';
  import type { LocalDatabase } from '#lib/storage/database';
  import { BackupLimitError, BackupRepository, MAX_BACKUP_SIZE } from '#lib/storage/backup';
  import { StorageError } from '#lib/storage/errors';
  import { messages } from '#lib/i18n/index';
  let { database, busy = $bindable(false) }: { database: LocalDatabase; busy?: boolean } = $props();
  let error = $state(''),
    notice = $state(''),
    url = $state('');
  let offerWithoutPhotos = $state(false);
  let fileInput: HTMLInputElement;
  onDestroy(() => {
    if (url) URL.revokeObjectURL(url);
  });
  async function exportJson(includePhotos = true) {
    if (busy) return;
    busy = true;
    offerWithoutPhotos = false;
    error = '';
    notice = '';
    try {
      const text = await new BackupRepository(database).export(new Date().toISOString(), {
        includePhotos,
      });
      if (import.meta.env.MODE === 'mobile') {
        const { shareBackup } = await import('#lib/application/mobile-backup');
        await shareBackup(text);
        return;
      }
      if (url) URL.revokeObjectURL(url);
      url = URL.createObjectURL(new Blob([text], { type: 'application/json' }));
      const link = document.createElement('a');
      link.href = url;
      link.download = 'scoretrackrr-backup.json';
      link.hidden = true;
      document.body.append(link);
      link.click();
      link.remove();
      notice = includePhotos ? messages.backup.exported : messages.backup.exportedWithoutPhotos;
    } catch (failure) {
      offerWithoutPhotos =
        includePhotos && failure instanceof BackupLimitError && failure.canOmitPhotos;
      error =
        failure instanceof BackupLimitError
          ? messages.backup.limit
          : failure instanceof StorageError && failure.code === 'unavailable'
            ? messages.settings.error
            : messages.backup.exportError;
    } finally {
      busy = false;
    }
  }
  async function restore(event: Event) {
    const element = event.currentTarget as HTMLInputElement;
    const file = element.files?.[0];
    if (!file) return;
    busy = true;
    offerWithoutPhotos = false;
    error = '';
    notice = '';
    try {
      if (file.size > MAX_BACKUP_SIZE) throw new Error('FILE_LIMIT');
      const result = await new BackupRepository(database).restore(await file.text());
      notice = messages.backup.restored(result.added, result.duplicates);
    } catch (failure) {
      error =
        failure instanceof StorageError && failure.code === 'conflict'
          ? messages.backup.conflict
          : failure instanceof StorageError && failure.code === 'quota_exceeded'
            ? messages.settings.quota
            : failure instanceof StorageError && failure.code === 'unavailable'
              ? messages.settings.error
              : messages.backup.invalid;
    } finally {
      element.value = '';
      busy = false;
    }
  }
</script>

<section class="panel settings-panel backup" aria-labelledby="backup-title">
  <h2 id="backup-title"><Icon name="save" />{messages.backup.title}</h2>
  <p>{messages.backup.help}</p>
  <p class="privacy"><Icon name="warning" size={18} />{messages.backup.privacy}</p>
  <div class="form-actions">
    <button class="button" type="button" disabled={busy} onclick={() => exportJson()}>
      <Icon name="download" />
      {messages.backup.export}
    </button>
    {#if offerWithoutPhotos}
      <button
        class="button secondary"
        type="button"
        disabled={busy}
        onclick={() => exportJson(false)}
      >
        <Icon name="download" />{messages.backup.withoutPhotos}
      </button>
    {/if}
    <button
      class="button secondary"
      type="button"
      disabled={busy}
      onclick={() => fileInput.click()}
    >
      <Icon name="upload" />
      {messages.backup.import}
    </button>
  </div>
  <input
    bind:this={fileInput}
    id="backup-file"
    type="file"
    hidden
    aria-label={messages.backup.file}
    accept=".json,application/json"
    onchange={restore}
    disabled={busy}
  />
  <p role="status">{busy ? messages.backup.working : notice}</p>
  {#if error}<p class="error" role="alert">{error}</p>{/if}
</section>

<style>
  .privacy {
    display: flex;
    gap: var(--space-2);
    align-items: flex-start;
    padding: var(--space-3);
    background: var(--soft);
    border-radius: 12px;
  }
  .privacy :global(.icon) {
    margin-top: 0.125rem;
  }
</style>
