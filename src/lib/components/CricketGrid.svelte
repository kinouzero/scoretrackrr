<script lang="ts">
  import { cricketTargets } from '#lib/domain/games/cricket';
  import { messages } from '#lib/i18n/index';

  let {
    ownerIds,
    name,
    marks,
    active,
  }: {
    ownerIds: readonly string[];
    name: (id: string) => string;
    marks: Record<string, number[]>;
    active?: string;
  } = $props();
</script>

<table aria-label={messages.cricket.grid}>
  <thead>
    <tr>
      <th scope="col">{messages.cricket.target}</th>
      {#each cricketTargets as target (target)}
        <th scope="col">{target === 25 ? messages.darts.bull : target}</th>
      {/each}
    </tr>
  </thead>
  <tbody>
    {#each ownerIds as id (id)}
      <tr class:active={active === id} aria-current={active === id ? true : undefined}>
        <th scope="row">{name(id)}</th>
        {#each cricketTargets as target, index (target)}
          {@const value = marks[id]![index]!}
          <td
            class:closed={value === 3}
            aria-label={messages.cricket.cell(name(id), target, value)}
          >
            {messages.cricket.marks[value]}
          </td>
        {/each}
      </tr>
    {/each}
  </tbody>
</table>

<style>
  table {
    width: 100%;
    table-layout: fixed;
    border-collapse: collapse;
    text-align: center;
    font-variant-numeric: tabular-nums;
    line-height: 1.25;
  }
  th,
  td {
    padding: 0.3rem 0;
    border-top: 1px solid color-mix(in srgb, currentColor 16%, transparent);
  }
  th {
    font-size: clamp(0.7rem, 2.6cqi, 0.875rem);
    font-weight: 650;
    overflow-wrap: anywhere;
  }
  th:first-child {
    width: 31%;
    padding-inline: 0.25rem;
    text-align: left;
  }
  th:last-child {
    width: 13%;
  }
  .active {
    background: color-mix(in srgb, currentColor 9%, transparent);
  }
  .closed {
    color: var(--closed-target, var(--accent));
    font-weight: 800;
  }
</style>
