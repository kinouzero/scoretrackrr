<script lang="ts">
  import { messages } from '#lib/i18n/index';
  import type { Scope, RecordRow } from '#lib/domain/dashboard';
  import Icon from '#lib/components/Icon.svelte';
  let {
    rows,
    scope,
    rate,
    onselect,
  }: { rows: RecordRow[]; scope: Scope; rate: Intl.NumberFormat; onselect?: (id: string) => void } =
    $props();
  const labels = messages.stats;
  const title = $derived(onselect ? labels.ranking : labels.duels);
  let limit = $state(10);
</script>

<section class="panel">
  <h2><Icon name={onselect ? 'matches' : 'teams'} />{title}</h2>
  {#if !onselect}<p>{scope === 'players' ? labels.duelHint : labels.teamHint}</p>{/if}
  {#if rows.length}
    <p class="legend">
      <span>{labels.shortWins} · {labels.wins}</span>
      <span>{labels.shortLosses} · {labels.losses}</span>
      <span>{labels.shortDraws} · {labels.draws}</span>
    </p>
    <div class="table-wrap">
      <table aria-label={title}>
        <thead>
          <tr>
            <th scope="col"
              >{!onselect ? labels.opponent : scope === 'players' ? labels.player : labels.team}</th
            >
            <th scope="col" aria-label={labels.played}>{labels.played}</th>
            <th scope="col" aria-label={labels.wins}
              ><span>{labels.wins}</span><abbr title={labels.wins}>{labels.shortWins}</abbr></th
            >
            <th scope="col" aria-label={labels.losses}
              ><span>{labels.losses}</span><abbr title={labels.losses}>{labels.shortLosses}</abbr
              ></th
            >
            <th scope="col" aria-label={labels.draws}
              ><span>{labels.draws}</span><abbr title={labels.draws}>{labels.shortDraws}</abbr></th
            >
            <th scope="col" aria-label={labels.rate}
              ><span>{labels.rate}</span><abbr title={labels.rate}>%</abbr></th
            >
          </tr>
        </thead>
        <tbody>
          {#each rows.slice(0, limit) as row (row.id)}
            <tr>
              <th scope="row">
                {#if onselect}
                  <button onclick={() => onselect?.(row.id)}
                    ><span>{row.name}</span><Icon name="arrow-right" size={15} /><span
                      class="sr-only">{labels.details}</span
                    ></button
                  >
                {:else}{row.name}{/if}
              </th>
              <td>{row.played}</td>
              <td class="won">{row.wins}</td>
              <td>{row.losses}</td>
              <td>{row.draws}</td>
              <td
                >{rate.format(row.wins / row.played)}
                <div aria-hidden="true">
                  <div style:width={(row.wins / row.played) * 100 + '%'}></div>
                </div></td
              >
            </tr>
          {/each}
        </tbody>
      </table>
    </div>
    {#if limit < rows.length}
      <button class="button secondary" onclick={() => (limit += 10)}
        ><Icon name="chevron-down" />{labels.more}</button
      >
    {/if}
  {:else}
    <p>{labels.noDuels}</p>
  {/if}
</section>

<style>
  section {
    min-width: 0;
    padding: var(--panel-padding);
  }
  h2 {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    font-size: 1.05rem;
  }
  h2 :global(svg) {
    color: var(--accent);
  }
  p {
    color: var(--muted-text);
    font-size: 0.9rem;
    margin-top: var(--space-2);
  }
  .table-wrap {
    margin-top: var(--space-3);
    overflow-x: auto;
  }
  table {
    width: 100%;
    border-collapse: separate;
    border-spacing: 0;
    font-size: 0.94rem;
  }
  th,
  td {
    padding: 0.6rem 0.45rem;
    text-align: center;
  }
  thead th {
    color: var(--muted-text);
    background-color: var(--soft);
    font-weight: 650;
    font-size: 0.82rem;
    line-height: 1.3;
  }
  thead th:first-child {
    border-radius: 10px 0 0 10px;
  }
  thead th:last-child {
    border-radius: 0 10px 10px 0;
  }
  th:first-child {
    text-align: left;
    padding-left: var(--space-3);
    width: 34%;
    overflow-wrap: anywhere;
  }
  th:last-child,
  td:last-child {
    padding-right: var(--space-3);
    text-align: right;
    white-space: nowrap;
    width: 18%;
    font-weight: 650;
  }
  td > div {
    margin-top: 4px;
    height: 5px;
    background: var(--soft);
    border-radius: 4px;
  }
  td > div > div {
    background: var(--accent);
    height: 100%;
    border-radius: 4px;
  }
  tbody tr + tr > * {
    border-top: 1px solid var(--border);
  }
  tbody tr:has(button:is(:hover, :focus-visible)) {
    background: color-mix(in srgb, var(--selected) 48%, transparent);
  }
  tbody th {
    font-weight: 650;
    padding-block: 0.3rem;
  }
  th button {
    min-height: 44px;
    display: flex;
    width: 100%;
    align-items: center;
    text-align: left;
    gap: var(--space-2);
    color: var(--accent);
    max-width: 100%;
  }
  th button:focus-visible {
    outline-offset: -2px;
    border-radius: 6px;
  }
  th button:hover span {
    text-decoration: underline;
  }
  th button :global(svg) {
    margin-left: auto;
  }
  .won {
    font-weight: 700;
    color: var(--success);
  }
  .button {
    margin-top: var(--space-2);
    width: 100%;
  }
  .legend,
  abbr {
    display: none;
  }
  @container records (width < 42rem) {
    .legend {
      display: flex;
      flex-wrap: wrap;
      gap: var(--space-1) var(--space-3);
      font-size: 0.78rem;
    }
    thead th span {
      display: none;
    }
    abbr {
      display: inline;
      text-decoration: none;
    }
  }
  @container records (width < 32rem) {
    section {
      padding-inline: var(--space-3);
    }
    table,
    thead th {
      font-size: 0.8rem;
    }
    th,
    td {
      padding-inline: 0.25rem;
    }
    th:first-child {
      width: auto;
      min-width: 5rem;
      padding-left: var(--space-1);
    }
    th:last-child,
    td:last-child {
      padding-right: var(--space-1);
      white-space: nowrap;
    }
    th button {
      gap: var(--space-1);
    }
  }
</style>
