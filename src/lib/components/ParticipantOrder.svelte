<script lang="ts" generics="T extends PlayerRecord | TeamRoster">
  import { tick } from 'svelte';
  import { moveParticipant, shuffleParticipants } from '#lib/application/participant-order';
  import type { PlayerRecord } from '#lib/domain/records';
  import type { TeamRoster } from '#lib/storage/teams';
  import { messages } from '#lib/i18n/index';
  import Icon from './Icon.svelte';
  import PlayerAvatar from './PlayerAvatar.svelte';
  import TeamAvatar from './TeamAvatar.svelte';

  let { items, onchange }: { items: T[]; onchange: (next: T[]) => void } = $props();
  const id = (item: T) => ('team' in item ? item.team.id : item.id);
  const name = (item: T) => ('team' in item ? item.team.name : item.displayName);
  let list = $state<HTMLOListElement>()!;
  let drag = $state<{ pointer: number; from: number; to: number; offset: number; gap: number }>();
  let origin = 0,
    pointerY = 0,
    frame = 0;
  let animations: Animation[] = [];

  function stopAnimations() {
    for (const animation of animations) animation.cancel();
    animations = [];
  }

  async function shuffle() {
    if (drag) return;
    stopAnimations();
    const before = new Map(
      items.map((item, i) => [id(item), list.children[i]!.getBoundingClientRect().top]),
    );
    onchange(shuffleParticipants(items));
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    await tick();
    animations = items.map((item, i) => {
      const row = list.children[i]!;
      const dy = before.get(id(item))! - row.getBoundingClientRect().top;
      return row.animate(
        [
          { transform: `translateY(${dy}px)` },
          { transform: `translate(${i % 2 ? 9 : -9}px, ${dy * 0.55}px) scale(.96)`, offset: 0.42 },
          { transform: 'none' },
        ],
        { duration: 420, easing: 'ease-in-out' },
      );
    });
  }

  function locate() {
    if (!drag) return;
    const rows = Array.from(list.children);
    const top = list.getBoundingClientRect().top;
    const row = rows[drag.from] as HTMLElement;
    drag.offset = Math.max(
      -row.offsetTop,
      Math.min(pointerY - top - origin, list.offsetHeight - row.offsetTop - row.offsetHeight),
    );
    const center = row.offsetTop + row.offsetHeight / 2 + drag.offset;
    const target = rows.findIndex((child) => {
      const el = child as HTMLElement;
      return center < el.offsetTop + el.offsetHeight;
    });
    drag.to = target < 0 ? rows.length - 1 : target;
  }

  function scroll() {
    if (!drag) return;
    const dialog = list.closest('dialog')!;
    const { top, bottom } = dialog.getBoundingClientRect();
    const speed =
      pointerY < top + 44 && drag.to > 0
        ? -9
        : pointerY > bottom - 44 && drag.to < items.length - 1
          ? 9
          : 0;
    if (speed) {
      dialog.scrollTop += speed;
      locate();
    }
    frame = requestAnimationFrame(scroll);
  }

  function begin(event: PointerEvent, index: number) {
    if (!event.isPrimary || event.button !== 0 || drag || list.closest('fieldset:disabled')) return;
    stopAnimations();
    const handle = event.currentTarget as HTMLElement;
    handle.setPointerCapture(event.pointerId);
    pointerY = event.clientY;
    origin = pointerY - list.getBoundingClientRect().top;
    drag = {
      pointer: event.pointerId,
      from: index,
      to: index,
      offset: 0,
      gap: handle.parentElement!.offsetHeight + parseFloat(getComputedStyle(list).rowGap),
    };
    frame = requestAnimationFrame(scroll);
  }

  function move(event: PointerEvent) {
    if (drag?.pointer !== event.pointerId) return;
    pointerY = event.clientY;
    locate();
  }

  function cancel() {
    cancelAnimationFrame(frame);
    drag = undefined;
  }
  function drop(event: PointerEvent) {
    if (!drag || drag.pointer !== event.pointerId) return;
    move(event);
    const { from, to } = drag;
    cancel();
    if (from !== to) onchange(moveParticipant(items, from, to - from));
  }

  function shift(index: number) {
    if (!drag) return 0;
    if (index === drag.from) return drag.offset;
    if (index > drag.from && index <= drag.to) return -drag.gap;
    if (index < drag.from && index >= drag.to) return drag.gap;
    return 0;
  }

  async function keydown(event: KeyboardEvent, index: number) {
    if (event.key === 'Escape' && drag) {
      event.preventDefault();
      cancel();
      return;
    }
    if (drag || list.closest('fieldset:disabled')) return;
    const offsets: Record<string, number> = {
      ArrowUp: -1,
      ArrowDown: 1,
      Home: -index,
      End: items.length - 1 - index,
    };
    const offset = offsets[event.key];
    if (offset === undefined) return;
    event.preventDefault();
    stopAnimations();
    const handle = event.currentTarget as HTMLElement;
    onchange(moveParticipant(items, index, offset));
    await tick();
    handle.focus();
    handle.scrollIntoView({ block: 'nearest' });
  }

  $effect(() => {
    // Abort a gesture if a preset or a selection change replaces the rows.
    void items;
    return () => {
      cancel();
      stopAnimations();
    };
  });
</script>

{#if items.length}
  <div class="participant-order">
    <div class="order-heading">
      <h3>{messages.play.order} <small>({items.length})</small></h3>
      {#if items.length > 1}
        <button type="button" class="button secondary" disabled={!!drag} onclick={shuffle}>
          <Icon name="shuffle" size={18} />{messages.play.shuffle}
        </button>
      {/if}
    </div>
    {#if items.length > 1}<p class="field-hint">{messages.play.orderHint}</p>{/if}
    <ol bind:this={list} class:moving={!!drag} aria-label={messages.play.order} aria-live="polite">
      {#each items as item, index (id(item))}
        <li class:dragging={drag?.from === index} style:translate={`0 ${shift(index)}px`}>
          {#if items.length > 1}
            <span
              class="grip"
              role="slider"
              tabindex="0"
              aria-orientation="vertical"
              aria-valuenow={index + 1}
              aria-valuemin={1}
              aria-valuemax={items.length}
              aria-label={messages.play.position(name(item))}
              onpointerdown={(e) => begin(e, index)}
              onpointermove={move}
              onpointerup={drop}
              onpointercancel={cancel}
              onlostpointercapture={cancel}
              onkeydown={(e) => keydown(e, index)}
            >
              <Icon name="grip" size={18} />
            </span>
          {/if}
          <span class="rank">{index + 1}</span>
          {#if 'team' in item}<TeamAvatar team={item.team} />{:else}<PlayerAvatar
              profile={item}
            />{/if}
          <span class="participant-name"
            >{name(item)}
            {#if 'team' in item}<small>{item.members.map((m) => m.displayName).join(' · ')}</small>
            {:else if item.deletedAt || item.archivedAt}<small class="error"
                >{messages.teams.unavailableMember}</small
              >{/if}
          </span>
          <button
            type="button"
            class="text-button icon-button"
            disabled={!!drag}
            aria-label={'team' in item
              ? messages.petanque.remove(name(item))
              : messages.teams.removePlayer(name(item))}
            onclick={() => onchange(items.filter((_, i) => i !== index))}
          >
            <Icon name="close" size={18} />
          </button>
        </li>
      {/each}
    </ol>
  </div>
{/if}

<style>
  .order-heading,
  li {
    display: flex;
    align-items: center;
    gap: var(--space-2);
  }
  .order-heading {
    justify-content: space-between;
    flex-wrap: wrap;
  }
  .order-heading .button {
    padding: 0.45rem 0.8rem;
    font-size: 0.85rem;
  }
  h3,
  .field-hint {
    margin: 0;
  }
  .field-hint {
    margin-block: var(--space-1);
  }
  ol {
    position: relative;
    display: grid;
    list-style: none;
    padding: 0;
    gap: var(--space-2);
    margin: var(--space-2) 0 0;
  }
  li {
    border-radius: 14px;
    background: var(--selected);
    min-height: 54px;
    padding-inline: 0 0.2rem;
    min-width: 0;
  }
  li.dragging {
    position: relative;
    z-index: 2;
    box-shadow:
      0 6px 20px #0002,
      inset 0 0 0 2px var(--accent);
    background: var(--surface);
    cursor: grabbing;
  }
  .grip {
    width: 44px;
    min-height: 44px;
    align-self: stretch;
    display: grid;
    place-items: center;
    touch-action: none;
    user-select: none;
    cursor: grab;
    color: var(--muted-text);
    border-radius: 12px;
    flex-shrink: 0;
    margin-inline-end: -0.55rem;
  }
  .grip:focus-visible {
    outline: 2px solid var(--accent);
  }
  .dragging .grip {
    cursor: grabbing;
  }
  .rank {
    min-width: 1.2em;
    text-align: center;
    color: var(--accent);
    font-weight: 750;
    font-variant-numeric: tabular-nums;
  }
  .rank:first-child {
    margin-inline-start: 0.6rem;
  }
  li :global(.player-avatar) {
    width: 32px;
    height: 32px;
    flex: 0 0 32px;
    font-size: 0.85rem;
  }
  .participant-name {
    flex: 1;
    min-width: 0;
    overflow-wrap: anywhere;
    font-weight: 600;
  }
  small {
    font-weight: 400;
    color: var(--muted-text);
  }
  .participant-name small {
    display: block;
  }
  button.icon-button {
    text-decoration: none;
    min-height: 44px;
    justify-content: center;
  }
  @media (prefers-reduced-motion: no-preference) {
    ol.moving li:not(.dragging) {
      transition: translate 150ms ease;
    }
  }
</style>
