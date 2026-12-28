<script lang="ts">
  import { onMount } from 'svelte';
  import { messages } from '#lib/i18n/index';
  import { unlockDartsAudio } from '#lib/application/darts-audio';
  import { bluetooth, bluetoothConnector } from '#lib/application/granboard/bluetooth';
  import { nativeConnector } from '#lib/application/granboard/native';
  import { connectRelay, relayStatus } from '#lib/application/granboard/relay';
  import type { BoardHit } from '#lib/application/granboard/protocol';
  import { granBoard } from '../application/granboard/session.svelte';
  import Icon from './Icon.svelte';

  let {
    matchId,
    onhit,
    onnext,
    armed,
  }: {
    matchId: string;
    onhit: (hit: BoardHit) => void;
    onnext: () => void;
    armed: boolean;
  } = $props();

  let direct = $state(false);
  let secureContext = $state<boolean>();
  let relayProbe = $state.raw<AbortController>();
  let relayProblem = $state<'blocked' | 'unavailable' | 'incompatible'>();
  const statusId = $props.id();
  const connection = $derived(granBoard.matchId === matchId ? granBoard.status : undefined);
  const connected = $derived(connection === 'connected');
  const pending = $derived(
    !!relayProbe || connection === 'connecting' || connection === 'reconnecting',
  );
  const error = $derived.by(() => {
    if (secureContext === false) return messages.granboard.httpsRequired;
    if (relayProblem === 'blocked') return messages.granboard.relayBlocked;
    if (relayProblem === 'incompatible') return messages.granboard.relayIncompatible;
    if (relayProblem === 'unavailable') return messages.granboard.unavailable;
    if (connection === 'failed') return messages.granboard.failed;
    return '';
  });
  const status = $derived.by(() => {
    if (relayProbe) return messages.granboard.checkingRelay;
    if (connection === 'connecting') return messages.granboard.connecting;
    if (connection === 'reconnecting') return messages.granboard.reconnecting;
    if (connected) return armed ? messages.granboard.armed : messages.granboard.connected;
    return '';
  });
  const action = $derived.by(() => {
    if (connected) return messages.granboard.disconnect;
    if (pending) return messages.players.cancel;
    return direct ? messages.granboard.bluetooth : messages.granboard.relay;
  });
  const icon = $derived.by(() => {
    if (error) return 'warning';
    if (pending) return 'replay';
    if (connected) return 'check';
    return direct ? 'bluetooth' : 'link';
  });

  function toggleConnection() {
    if (connected || pending) {
      relayProbe?.abort();
      relayProbe = undefined;
      granBoard.stop(matchId);
      return;
    }
    // Both Web Audio and the Bluetooth picker need the original user gesture.
    void unlockDartsAudio();
    if (direct) {
      const connector =
        import.meta.env.MODE === 'mobile' ? nativeConnector() : bluetoothConnector();
      granBoard.start(matchId, connector, 60000);
    } else {
      void startRelay();
    }
  }

  async function startRelay() {
    granBoard.stop(matchId);
    const probe = new AbortController();
    relayProbe = probe;
    relayProblem = undefined;
    try {
      const result = await relayStatus(AbortSignal.any([probe.signal, AbortSignal.timeout(7000)]));
      if (probe.signal.aborted) return;
      if (result === 'available') granBoard.start(matchId, connectRelay, 20000);
      else relayProblem = result;
    } catch {
      if (!probe.signal.aborted) relayProblem = 'unavailable';
    } finally {
      if (relayProbe === probe) relayProbe = undefined;
    }
  }

  onMount(() => {
    const detach = granBoard.listen(matchId, onhit, onnext);
    secureContext = import.meta.env.MODE === 'mobile' || window.isSecureContext;
    direct =
      import.meta.env.MODE === 'mobile' ||
      (secureContext && typeof bluetooth()?.requestDevice === 'function');
    return () => {
      relayProbe?.abort();
      detach();
    };
  });
</script>

<button
  type="button"
  class="button secondary granboard"
  class:connected
  class:pending
  class:failed={!!error}
  disabled={!secureContext}
  aria-pressed={connected}
  aria-describedby={error ? `${statusId} ${statusId}-error` : statusId}
  title={status ? `${status} · ${action}` : error || action}
  onclick={toggleConnection}
>
  <Icon name={icon} />
  {messages.granboard.title}
</button>
<span id={statusId} class="sr-only">
  <span role="status">{status}</span>
  {#if secureContext}<span>{action}</span>{/if}
  {#if connected}<span>{messages.granboard.help}</span>{/if}
</span>
{#if error}<p class="board-error" id={`${statusId}-error`} role="alert">{error}</p>{/if}

<style>
  .granboard {
    --action-color: var(--accent);
    background: color-mix(in srgb, var(--action-color) 12%, var(--surface));
    box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--action-color) 35%, transparent);
  }
  .granboard.pending {
    --action-color: var(--warning);
  }
  @media (prefers-reduced-motion: no-preference) {
    .granboard.pending :global(.icon) {
      animation: search 1.4s linear infinite;
    }
  }
  @keyframes search {
    to {
      transform: rotate(-1turn);
    }
  }
  .granboard.connected {
    --action-color: var(--success);
  }
  .granboard.failed {
    --action-color: var(--danger);
  }
  .board-error {
    flex-basis: 100%;
    color: var(--danger);
    font-size: 0.875rem;
  }
</style>
