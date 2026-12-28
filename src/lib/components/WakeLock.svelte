<script lang="ts">
  import Icon from '#lib/components/Icon.svelte';
  import { onMount } from 'svelte';
  import { messages } from '#lib/i18n/index';
  let awake = $state(false),
    visible = $state(true),
    supported = $state(false),
    held = $state(false),
    refused = $state(false);
  onMount(() => {
    supported = 'wakeLock' in navigator;
    const update = () => {
      visible = document.visibilityState === 'visible';
    };
    update();
    document.addEventListener('visibilitychange', update);
    return () => document.removeEventListener('visibilitychange', update);
  });
  $effect(() => {
    if (!awake || !visible || !supported) {
      held = false;
      return;
    }
    let active = true;
    let sentinel: WakeLockSentinel | undefined;
    refused = false;
    void navigator.wakeLock
      .request('screen')
      .then(async (lock) => {
        if (!active) {
          await lock.release();
          return;
        }
        sentinel = lock;
        held = !lock.released;
        lock.addEventListener(
          'release',
          () => {
            if (active) held = false;
          },
          { once: true },
        );
      })
      .catch(() => {
        if (active) {
          held = false;
          refused = true;
        }
      });
    return () => {
      active = false;
      held = false;
      void sentinel?.release().catch(() => undefined);
    };
  });
</script>

<div class="wake-lock">
  <button
    class="button secondary"
    disabled={!supported}
    aria-pressed={awake}
    aria-label={messages.play.keepAwake}
    title={messages.play.keepAwake}
    onclick={() => (awake = !awake)}
    ><Icon name="screen" /><span>{messages.play.keepAwake}</span></button
  >
  <span class="field-hint" role="status"
    >{!supported
      ? messages.play.wakeUnsupported
      : refused
        ? messages.play.wakeRefused
        : held
          ? messages.play.wakeActive
          : awake
            ? messages.play.wakeReleased
            : ''}</span
  >
</div>

<style>
  .wake-lock {
    display: grid;
    gap: var(--space-2);
  }
  .field-hint:empty {
    display: none;
  }
  @container content (width < 48rem) {
    .wake-lock {
      display: contents;
    }
    button {
      inline-size: 44px;
      padding: 0;
      align-self: center;
    }
    button span {
      display: none;
    }
    .field-hint {
      grid-column: 1 / -1;
      margin: 0;
    }
  }
</style>
