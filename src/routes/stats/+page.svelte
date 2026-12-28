<script lang="ts">
  import { tick } from 'svelte';
  import { messages, getLocale } from '#lib/i18n/index';
  import { gameName } from '#lib/i18n/presentation';
  import {
    dashboard,
    participantActivity,
    type Scope,
    type MatchResult,
  } from '#lib/domain/dashboard';
  import type { LocalDatabase } from '#lib/storage/database';
  import EmptyState from '#lib/components/EmptyState.svelte';
  import PageHeader from '#lib/components/PageHeader.svelte';
  import Icon from '#lib/components/Icon.svelte';
  import GameIcon from '#lib/components/GameIcon.svelte';
  import Standings from './Standings.svelte';

  let results = $state.raw<MatchResult[]>();
  let error = $state(false);
  let retry = $state(0);
  let scope = $state<Scope>('players');
  let game = $state('');
  let participant = $state('');
  let summary = $state<HTMLElement>();
  const labels = messages.stats;

  $effect(() => {
    void retry;
    error = false;
    results = undefined;
    let controller = new AbortController();
    let db: LocalDatabase | undefined;
    let subscription: { unsubscribe(): void } | undefined;
    function failed() {
      if (!controller.signal.aborted) error = true;
    }
    void (async () => {
      const [{ LocalDatabase }, { MatchJournal }, { dashboardResults }, { liveQuery }] =
        await Promise.all([
          import('#lib/storage/database'),
          import('#lib/storage/journal'),
          import('#lib/storage/statistics'),
          import('dexie'),
        ]);
      if (controller.signal.aborted) return;
      const database = new LocalDatabase();
      db = database;
      const journal = new MatchJournal(database);
      // Observe the finished index only. Replay each page in its own read transaction
      // outside Dexie's live query cache, including on cross-tab updates.
      subscription = liveQuery(() =>
        database.matches.where('status').equals('finished').count(),
      ).subscribe({
        next(count) {
          controller.abort();
          controller = new AbortController();
          const { signal } = controller;
          const load = count ? dashboardResults(journal, signal) : Promise.resolve([]);
          void load
            .then((data) => {
              if (signal.aborted) return;
              results = data;
              error = false;
            })
            .catch(() => {
              if (!signal.aborted) failed();
            });
        },
        error: failed,
      });
    })().catch(failed);
    return () => {
      controller.abort();
      subscription?.unsubscribe();
      db?.close();
    };
  });

  const overview = $derived(dashboard(results ?? [], scope));
  const gameOptions = $derived(
    overview.games
      .map((row) => ({ id: row.id, name: gameName(row.id, row.name) }))
      .sort((a, b) => a.name.localeCompare(b.name, getLocale())),
  );
  const activeGame = $derived(gameOptions.some((row) => row.id === game) ? game : '');
  const filtered = $derived(activeGame ? dashboard(results ?? [], scope, activeGame) : overview);
  const participants = $derived(
    [...filtered.ranking].sort((a, b) => a.name.localeCompare(b.name, getLocale())),
  );
  const selected = $derived(filtered.ranking.find((row) => row.id === participant));
  const view = $derived(
    selected ? participantActivity(results ?? [], scope, activeGame, selected.id) : filtered,
  );
  const monthFormat = $derived(new Intl.DateTimeFormat(getLocale(), { month: 'short' }));
  const monthTitle = $derived(
    new Intl.DateTimeFormat(getLocale(), { month: 'long', year: 'numeric' }),
  );
  const maxMonth = $derived(Math.max(1, ...view.months.map((row) => row.played)));
  const outcomes = ['wins', 'losses', 'draws'] as const;
  const counters = $derived([
    { icon: 'matches', label: labels.played, total: view.played },
    {
      icon: scope === 'players' ? 'player' : 'teams',
      label: messages.nav[scope],
      total: filtered.ranking.length,
    },
    { icon: 'games', label: messages.nav.games, total: view.games.length },
  ] as const);
  const individual = $derived(scope === 'players');
  const subject = $derived(individual ? labels.player : labels.team);
  const rate = $derived(new Intl.NumberFormat(getLocale(), { style: 'percent' }));

  async function show(id: string) {
    participant = id;
    await tick();
    summary?.focus({ preventScroll: true });
    summary?.scrollIntoView({ block: 'nearest' });
  }
</script>

<svelte:head><title>{labels.title} · {messages.appName}</title></svelte:head>
<PageHeader icon="stats" title={labels.title} description={labels.intro} />
{#if error}
  <div class="notice error" role="alert">
    <p>{messages.matches.error}</p>
    <button class="button secondary" onclick={() => retry++}
      ><Icon name="replay" />{labels.retry}</button
    >
  </div>
{:else if !results}
  <p role="status">{messages.matches.loading}</p>
{:else if !results.length}
  <EmptyState icon="stats" title={labels.empty} detail={labels.emptyHint} />
{:else}
  <div class="dashboard">
    <div class="filters">
      <div class="switcher" role="group" aria-label={labels.scope}>
        {#each ['players', 'teams'] as mode (mode)}
          <button
            aria-pressed={scope === mode}
            onclick={() => {
              if (mode === scope) return;
              scope = mode === 'players' ? 'players' : 'teams';
              participant = '';
              game = '';
            }}
            ><Icon name={mode === 'players' ? 'player' : 'teams'} />{mode === 'players'
              ? messages.nav.players
              : messages.nav.teams}</button
          >
        {/each}
      </div>
      {#if overview.played}
        <div class="filter-field">
          <label for="stats-game">{labels.game}</label>
          <select
            id="stats-game"
            value={activeGame}
            onchange={(event) => {
              game = event.currentTarget.value;
              if (!selected) participant = '';
            }}
          >
            <option value="">{labels.allGames}</option>
            {#each gameOptions as option (option.id)}<option value={option.id}>{option.name}</option
              >{/each}
          </select>
        </div>
        <div class="filter-field">
          <label for="stats-player">{subject}</label>
          <select
            id="stats-player"
            value={selected?.id ?? ''}
            onchange={(event) => (participant = event.currentTarget.value)}
          >
            <option value="">{individual ? labels.allPlayers : labels.allTeams}</option>
            {#each participants as option (option.id)}<option value={option.id}
                >{option.name}</option
              >{/each}
          </select>
        </div>
      {/if}
    </div>
    {#if !overview.played}
      <EmptyState icon="teams" title={labels.noTeams} detail={labels.noTeamsHint} />
    {:else}
      <div class="data-layout">
        <div class="records">
          <section
            bind:this={summary}
            class="summary panel"
            aria-label={selected?.name ?? labels.ranking}
            tabindex="-1"
          >
            {#if selected}
              <div class="subject">
                <div>
                  <h2>{selected.name}</h2>
                  <small>{labels.played} · {selected.played}</small>
                </div>
                <button class="button secondary" onclick={() => show('')}
                  ><Icon name="arrow-left" />{labels.back}</button
                >
              </div>
              <div class="record">
                <div
                  class="win-ring"
                  style:--won={(selected.wins / selected.played) * 100 + '%'}
                  style:--decided={((selected.wins + selected.losses) / selected.played) * 100 +
                    '%'}
                >
                  <div>
                    <strong>{rate.format(selected.wins / selected.played)}</strong><small
                      >{labels.rate}</small
                    >
                  </div>
                </div>
                <div class="counts">
                  {#each outcomes as outcome (outcome)}
                    <div>
                      <strong>{selected[outcome]}</strong><span
                        ><i class={outcome}></i>{labels[outcome]}</span
                      >
                    </div>
                  {/each}
                </div>
              </div>
              <div class="form">
                <small>{labels.form}</small>
                <ol aria-label={labels.form}>
                  {#each view.recent as result, i (i)}
                    <li class={result} title={labels[result]}>
                      <span class="sr-only">{labels[result]}</span><span aria-hidden="true"
                        >{result === 'wins'
                          ? labels.shortWins
                          : result === 'losses'
                            ? labels.shortLosses
                            : labels.shortDraws}</span
                      >
                    </li>
                  {/each}
                </ol>
              </div>
            {:else}
              <div class="counts overview">
                {#each counters as item (item.icon)}
                  <div>
                    <span class="metric-icon"><Icon name={item.icon} size={20} /></span>
                    <strong>{item.total}</strong><span>{item.label}</span>
                  </div>
                {/each}
              </div>
            {/if}
          </section>
          {#key [scope, activeGame, selected?.id].join('/')}
            <Standings
              rows={selected ? view.opponents : filtered.ranking}
              {scope}
              {rate}
              onselect={selected ? undefined : show}
            />
          {/key}
          <p class="hint">{individual ? labels.membership : ''} {labels.rule}</p>
        </div>
        <div class="charts">
          <section class="panel activity">
            <h2><Icon name="clock" />{labels.months}</h2>
            <ol>
              {#each view.months as month (month.date.getTime())}
                <li title={monthTitle.format(month.date)}>
                  <div class="bar" style:--fill={(month.played / maxMonth) * 100 + '%'}>
                    <strong>{month.played}</strong>
                    <span aria-hidden="true" class:zero={!month.played}></span>
                  </div>
                  <small aria-hidden="true">{monthFormat.format(month.date)}</small>
                  <span class="sr-only">{monthTitle.format(month.date)}</span>
                </li>
              {/each}
            </ol>
          </section>
          <section class="panel frequency">
            <h2><Icon name="games" />{selected ? labels.winsByGame : labels.games}</h2>
            <ol>
              {#each view.games as item (item.id)}
                <li>
                  <span class="art"><GameIcon game={item.id} /></span>
                  <span>{gameName(item.id, item.name)}</span><strong
                    >{selected ? item.wins + ' / ' : ''}{item.played}</strong
                  >
                  <div aria-hidden="true">
                    <div
                      style:width={(selected
                        ? item.wins / item.played
                        : item.played / view.played) *
                        100 +
                        '%'}
                    ></div>
                  </div>
                </li>
              {/each}
            </ol>
          </section>
        </div>
      </div>
    {/if}
  </div>
{/if}

<style>
  .dashboard,
  .data-layout,
  .records,
  .charts {
    display: grid;
    gap: var(--section-gap);
    grid-template-columns: minmax(0, 1fr);
    align-content: start;
  }
  .dashboard {
    font-variant-numeric: tabular-nums;
    --win: var(--success);
    --loss: var(--danger);
    --draw: var(--muted-text);
  }
  .data-layout {
    align-items: start;
  }
  .records {
    container: records / inline-size;
  }
  .filters {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    align-items: end;
    gap: var(--space-3);
  }
  .switcher {
    max-width: none;
    grid-column: 1/-1;
    margin: 0;
  }
  .panel {
    min-width: 0;
    padding: var(--panel-padding);
  }
  .charts h2 {
    display: flex;
    align-items: center;
    gap: var(--space-2);
    font-size: 1.05rem;
  }
  .charts h2 :global(svg) {
    color: var(--accent);
  }
  .summary {
    display: grid;
    gap: var(--space-4);
    scroll-margin-block: 6rem;
  }
  .subject,
  .form,
  .record {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: var(--space-3);
    flex-wrap: wrap;
  }
  .subject > div {
    flex: 1 1 8rem;
    min-width: 0;
  }
  .subject h2 {
    font-size: clamp(1.2rem, 4cqi, 1.5rem);
    overflow-wrap: anywhere;
  }
  .counts {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    align-items: center;
    flex: 1;
  }
  .counts > div {
    display: grid;
    min-width: 0;
    overflow-wrap: anywhere;
    justify-items: center;
    align-content: center;
    gap: var(--space-1);
    text-align: center;
  }
  .counts > div + div {
    border-left: 1px solid var(--border);
  }
  .counts strong,
  .win-ring strong {
    font-size: clamp(1.35rem, 4cqi, 2rem);
    line-height: 1.2;
    font-weight: 750;
    color: var(--text);
    letter-spacing: -0.03em;
  }
  .counts span:not(.metric-icon),
  small,
  .hint {
    font-size: 0.84rem;
    color: var(--muted-text);
    font-weight: 550;
  }
  .metric-icon {
    display: grid;
    place-items: center;
    width: 2.3rem;
    aspect-ratio: 1;
    color: var(--accent);
    background-color: var(--selected);
    border-radius: 12px;
  }
  .overview strong {
    margin-top: var(--space-1);
  }
  .wins {
    --tone: var(--win);
  }
  .losses {
    --tone: var(--loss);
  }
  .draws {
    --tone: var(--draw);
  }
  i {
    display: inline-block;
    width: 0.55rem;
    height: 0.55rem;
    border-radius: 50%;
    background: var(--tone);
    margin-right: 0.3rem;
  }
  .win-ring {
    width: 8.5rem;
    height: 8.5rem;
    background: conic-gradient(
      var(--win) var(--won),
      var(--loss) var(--won) var(--decided),
      var(--draw) var(--decided)
    );
    padding: 0.65rem;
    border-radius: 50%;
  }
  .win-ring > div {
    height: 100%;
    display: grid;
    align-content: center;
    justify-items: center;
    background: var(--surface);
    border-radius: 50%;
  }
  .win-ring small {
    font-size: 0.75rem;
    text-align: center;
    line-height: 1.2;
    max-width: 90%;
  }
  .form {
    border-top: 1px solid var(--border);
    padding-top: var(--space-3);
  }
  .form ol {
    display: flex;
    gap: var(--space-1);
    flex-wrap: wrap;
  }
  .form li {
    display: grid;
    place-items: center;
    width: 1.55rem;
    height: 1.65rem;
    font-size: 0.8rem;
    font-weight: 700;
    border-radius: 0.45rem;
    background: color-mix(in srgb, var(--tone) 14%, var(--surface));
    color: color-mix(in srgb, var(--tone) 74%, var(--text));
  }
  .activity ol {
    display: grid;
    grid-template-columns: repeat(6, minmax(0, 1fr));
    margin-top: var(--space-4);
  }
  .activity li {
    display: grid;
    gap: var(--space-2);
    text-align: center;
  }
  .bar {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: flex-end;
    height: 9rem;
    gap: var(--space-1);
    color: var(--muted-text);
    font-size: 0.85rem;
    background: linear-gradient(transparent calc(100% - 1px), var(--border) 0) 0 100% / 100% 25%;
  }
  .bar span {
    display: block;
    height: calc(var(--fill) * 0.75);
    width: min(62%, 2.5rem);
    min-height: 3px;
    background-color: color-mix(in srgb, var(--accent) 64%, var(--selected));
    border-radius: 7px 7px 2px 2px;
  }
  .activity li:last-child .bar {
    color: var(--accent);
  }
  .activity li:last-child .bar span:not(.zero) {
    background-color: var(--accent);
  }
  .bar .zero {
    background-color: var(--border);
  }
  .activity li small {
    font-size: 0.76rem;
    overflow-wrap: anywhere;
  }
  .frequency ol {
    display: grid;
    gap: var(--space-3);
    margin-top: var(--space-4);
  }
  .frequency li {
    display: grid;
    grid-template-columns: 2.35rem minmax(0, 1fr) auto;
    font-size: 0.925rem;
    gap: var(--space-1) var(--space-3);
    font-weight: 600;
    align-items: center;
    overflow-wrap: anywhere;
  }
  .art {
    display: grid;
    place-items: center;
    grid-row: span 2;
    aspect-ratio: 1;
  }
  .frequency li > div {
    grid-column: 2/-1;
    background: var(--soft);
    border-radius: 10px;
    height: 0.4rem;
  }
  .frequency li > div > div {
    height: 100%;
    border-radius: 10px;
    background: var(--accent);
  }
  @container records (width < 32rem) {
    .record .counts {
      flex-basis: 7.5rem;
      grid-template-columns: minmax(0, 1fr);
      gap: var(--space-2);
    }
    .record .counts > div {
      display: flex;
      flex-direction: row-reverse;
      justify-content: space-between;
      align-items: center;
      border: 0;
    }
    .record .counts strong {
      font-size: 1.05rem;
    }
    .win-ring {
      width: 7rem;
      height: 7rem;
      padding: 0.5rem;
    }
    .win-ring small {
      font-size: 0.7rem;
    }
    .form li {
      width: 1.35rem;
    }
    .counts span:not(.metric-icon) {
      font-size: 0.79rem;
    }
  }
  @container records (width >= 32rem) {
    .overview > div {
      grid-template-columns: auto auto;
      grid-template-rows: auto auto;
      justify-content: center;
      justify-items: start;
      align-items: center;
      column-gap: var(--space-3);
      row-gap: 0;
      padding-inline: var(--space-1);
    }
    .overview strong {
      margin-top: 0;
    }
    .metric-icon {
      grid-row: span 2;
      width: 2.75rem;
    }
    .record {
      gap: var(--space-5);
    }
  }
  @container content (width >= 42rem) {
    .filters {
      grid-template-columns: minmax(16rem, 1.3fr) repeat(2, minmax(0, 1fr));
    }
    .switcher {
      grid-column: auto;
    }
  }
  @container content (42rem <= width < 62rem) {
    .charts {
      grid-template-columns: repeat(2, minmax(0, 1fr));
      align-items: start;
    }
  }
  @container content (width >= 62rem) {
    .data-layout {
      grid-template-columns: minmax(0, 1.75fr) minmax(21rem, 1fr);
    }
  }
</style>
