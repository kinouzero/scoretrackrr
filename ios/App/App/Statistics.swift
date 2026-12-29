import Charts
import SwiftUI

struct Statistics: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var type
  @Binding var filters: StatsFilters

  var body: some View {
    let data = StatsData(library: store.library, filters: filters)
    let activity = StatsActivity(store.library.results, filters: data.filters)
    GeometryReader { geo in
      let wide = geo.size.width >= 680 && type <= .xLarge
      let horizontal =
        wide
        ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        : AnyLayout(VStackLayout(spacing: 16))
      ScrollViewReader { scroll in
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            PageHeading(icon: Area.stats.symbol, title: L("Statistics"))
            SeasonsButton(filters: filters)
            controls(data, wide: wide).id("filters")
            if data.rows.isEmpty {
              EmptyCard(
                icon: Area.stats.symbol,
                title: filters.teams
                  ? L("No finished team matches yet.") : L("Finish a match to see your stats."))
            } else {
              horizontal {
                VStack(alignment: .leading, spacing: 16) {
                  if let selected = data.selected {
                    resultCard(selected)
                  } else {
                    let metrics =
                      type.isAccessibilitySize
                      ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    metrics {
                      metric(L("Matches"), activity.played, Area.matches.symbol)
                      Divider()
                      metric(
                        filters.teams ? L("Teams") : L("Players"), data.rows.count,
                        filters.teams ? "person.3" : Area.players.symbol)
                      Divider()
                      metric(L("Games"), activity.games.count, Area.games.symbol)
                    }.fixedSize(horizontal: false, vertical: true).card()
                  }
                  Standings(data: data) { filters.person = $0 }
                    .id(data.filters)
                }.frame(maxWidth: .infinity)
                VStack(spacing: 16) {
                  ActivityChart(months: activity.months)
                  if data.filters.game.isEmpty {
                    gamesChart(activity, detail: data.selected != nil)
                  }
                }.frame(width: wide ? min(380, geo.size.width * 0.385) : nil)
              }
              Text(
                filters.teams
                  ? L("Tied leaders get a tie. Other participants get a loss.")
                  : L(
                    "Players also receive their team’s result. Tied leaders get a tie. Other participants get a loss."
                  )
              )
              .font(.footnote).foregroundStyle(Color.muted)
            }
          }.page()
        }
        .onChange(of: data.filters) { _ in scroll.scrollTo("filters", anchor: .top) }
      }
    }
    .onAppear { if filters != data.filters { filters = data.filters } }
    .onChange(of: filters != data.filters) { stale in if stale { filters = data.filters } }
  }

  private func controls(_ data: StatsData, wide: Bool) -> some View {
    let group =
      wide
      ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
      : AnyLayout(VStackLayout(spacing: 12))
    let inputs =
      type > .xLarge
      ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    return group {
      PeopleTabs(
        teams: Binding(
          get: { filters.teams },
          set: {
            filters = StatsFilters(teams: $0, game: data.filters.game)
          }))
      if !data.rows.isEmpty {
        inputs {
          ChoiceMenu(
            title: L("Game"), choices: [Choice(id: "", name: L("All games"))] + data.games,
            selected: Binding(get: { data.filters.game }, set: { filters.game = $0 }))
          ChoiceMenu(
            title: filters.teams ? L("Team") : L("Player"),
            choices: [Choice(id: "", name: filters.teams ? L("All teams") : L("All players"))]
              + data.rows.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
              .map { Choice(id: $0.id, name: $0.name) },
            selected: Binding(get: { data.filters.person }, set: { filters.person = $0 }))
        }
      }
    }
  }

  private func metric(_ text: String, _ count: Int, _ symbol: String) -> some View {
    let layout =
      type.isAccessibilitySize ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(spacing: 4))
    return layout {
      Image(systemName: symbol).foregroundStyle(Color.ocean)
      Text(String(count)).font(.title3.bold())
      Text(text).font(.caption.bold()).foregroundStyle(Color.muted).multilineTextAlignment(.center)
    }.frame(maxWidth: .infinity, alignment: type.isAccessibilitySize ? .leading : .center)
      .accessibilityElement(children: .combine)
  }

  private func resultCard(_ row: Statistic) -> some View {
    let pct = Double(row.wins) / Double(max(row.played, 1))
    let layout =
      type > .xLarge
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
      : AnyLayout(HStackLayout(spacing: 16))
    return VStack(alignment: .leading, spacing: 16) {
      layout {
        VStack(alignment: .leading, spacing: 4) {
          Text(row.name).font(.headline)
          Text(L("Matches") + " · \(row.played)").font(.caption).foregroundStyle(Color.muted)
        }
        if type <= .xLarge { Spacer() }
        Button {
          filters.person = ""
        } label: {
          Label(L("Standings"), systemImage: "arrow.left")
        }
        .buttonStyle(ActionStyle(expand: false, outline: true))
      }
      layout {
        ZStack {
          Circle().stroke(Color.mist, lineWidth: 9)
          Circle().trim(from: 0, to: pct).stroke(Color.positive, lineWidth: 9).rotationEffect(
            .degrees(-90))
          Circle().trim(from: pct, to: Double(row.wins + row.losses) / Double(max(row.played, 1)))
            .stroke(Color.negative, lineWidth: 9).rotationEffect(.degrees(-90))
          VStack(spacing: 3) {
            Text(pct, format: .percent.precision(.fractionLength(0))).font(.title2.bold())
            Text(L("Win rate")).font(.caption).multilineTextAlignment(.center)
          }
          .padding(9).minimumScaleFactor(0.7).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }.frame(width: type > .xLarge ? 166 : 114, height: type > .xLarge ? 166 : 114)
          .padding(5).accessibilityElement(children: .combine)
        VStack(spacing: 12) {
          detail(L("Wins"), row.wins, .positive)
          detail(L("Losses"), row.losses, .negative)
          detail(L("Draws"), row.draws, .muted)
        }
      }
      Divider()
      if let form = row.form {
        VStack(spacing: 10) {
          detail(L("Current winning streak"), form.current, .positive)
          detail(L("Longest winning streak"), form.best, .ocean)
          if let points = form.bestPoints {
            LabeledContent(L("Personal best"), value: points.formatted())
          }
          if let trend = form.trend {
            LabeledContent(
              L("Win rate · last 5 vs previous 5"),
              value: (trend > 0 ? "+" : "") + "\(trend) " + L("pts"))
          }
        }.font(.subheadline)
      }
      Text(L("Recent results")).font(.footnote.bold())
      TagFlow(gap: 4) {
        ForEach(Array((row.recent ?? []).reversed().enumerated()), id: \.offset) { _, outcome in
          let color: Color =
            outcome == "wins" ? .positive : outcome == "losses" ? .negative : .muted
          Text(outcome == "wins" ? L("W") : outcome == "losses" ? L("L") : L("T")).font(
            .caption.bold()
          )
          .frame(minWidth: 24, minHeight: 28).foregroundStyle(color).background(
            color.opacity(0.13), in: RoundedRectangle(cornerRadius: 6)
          )
          .accessibilityLabel(
            outcome == "wins" ? L("Wins") : outcome == "losses" ? L("Losses") : L("Draws"))
        }
      }
    }.card()
  }
  private func detail(_ name: String, _ count: Int, _ color: Color) -> some View {
    HStack {
      Circle().fill(color).frame(width: 8, height: 8)
      Text(name)
      Spacer()
      Text(String(count)).bold()
    }.font(.subheadline)
  }

  private func gamesChart(_ activity: StatsActivity, detail: Bool) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(detail ? L("Wins by game") : L("Matches by game"), systemImage: "dice").font(.headline)
      ForEach(activity.games) { game in
        Button {
          filters.game = game.id
        } label: {
          HStack {
            GameIcon(id: game.id, size: 32)
            VStack(spacing: 6) {
              HStack {
                Text(game.name).multilineTextAlignment(.leading)
                Spacer()
                Text(detail ? "\(game.wins) / \(game.played)" : "\(game.played)").monospacedDigit()
              }.font(.subheadline.bold())
              ProgressView(
                value: Double(detail ? game.wins : game.played),
                total: Double(detail ? game.played : activity.played)
              ).accessibilityHidden(true)
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.muted)
          }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }.card()
  }
}

private struct Standings: View {
  let data: StatsData
  let select: (String) -> Void
  @State private var page = 0
  private let pageSize = 10

  var body: some View {
    let opponents = data.selected != nil
    let list = opponents ? data.selected?.opponents ?? [] : data.rows
    let pages = (list.count + pageSize - 1) / pageSize
    let index = min(page, max(0, pages - 1))
    let visible = list.dropFirst(index * pageSize).prefix(pageSize)
    VStack(alignment: .leading, spacing: 10) {
      Label(
        opponents ? L("Head-to-head") : L("Standings"),
        systemImage: opponents ? "person.2" : "list.number"
      ).font(.headline)
      if opponents {
        Text(
          data.filters.teams
            ? L("Only matches between two teams count here.")
            : L("Only one-on-one matches count here.")
        )
        .font(.footnote).foregroundStyle(Color.muted)
      }
      if list.isEmpty {
        Text(L("No head-to-head matches for this selection.")).font(.subheadline)
      } else {
        Text(L("W · Wins   L · Losses   T · Ties")).font(.caption).foregroundStyle(Color.muted)
        ForEach(visible) { row in
          if row.id != visible.first?.id { Divider() }
          if opponents {
            summary(row, selectable: false)
          } else {
            Button {
              select(row.id)
            } label: {
              summary(row, selectable: true)
            }.buttonStyle(.plain)
          }
        }
        if pages > 1 { Pages(index: index, count: pages) { page = $0 } }
      }
    }.card()
  }

  private func summary(_ row: Statistic, selectable: Bool) -> some View {
    let rate = Double(row.wins) / Double(max(1, row.played))
    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(row.name).font(.subheadline.bold()).multilineTextAlignment(.leading)
        Spacer(minLength: 4)
        Text(rate, format: .percent.precision(.fractionLength(0))).font(.subheadline.bold())
          .monospacedDigit()
        if selectable {
          Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.ocean)
        }
      }
      TagFlow(gap: 12) {
        Text("\(L("Matches")) · \(row.played)").foregroundStyle(Color.muted)
        Text("\(row.wins) \(L("W"))").foregroundStyle(Color.positive)
        Text("\(row.losses) \(L("L"))").foregroundStyle(Color.negative)
        Text("\(row.draws) \(L("T"))").foregroundStyle(Color.muted)
      }.font(.caption.bold()).monospacedDigit()
      ProgressView(value: rate).accessibilityHidden(true)
      if !selectable, let outcomes = row.recent, !outcomes.isEmpty {
        Text(
          L("Recent duels") + " · "
            + outcomes.reversed().map {
              $0 == "wins" ? L("W") : $0 == "losses" ? L("L") : L("T")
            }.joined(separator: "  ")
        ).font(.caption.bold())
      }
    }
    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    .contentShape(Rectangle()).accessibilityElement(children: .ignore)
    .accessibilityLabel(row.name)
    .accessibilityValue(
      "\(L("Matches")) \(row.played), \(L("Wins")) \(row.wins), \(L("Losses")) \(row.losses), \(L("Draws")) \(row.draws), \(L("Win rate")) \(rate.formatted(.percent.precision(.fractionLength(0))))"
    )
  }
}

private struct ActivityChart: View {
  let months: [StatsActivity.Month]
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label(L("Last six months"), systemImage: "chart.bar").font(.headline)
      let label = Date.FormatStyle(locale: Locale(identifier: appLanguage)).month(.abbreviated)
      Chart(months) { month in
        BarMark(
          x: .value(L("Month"), month.id.formatted(label)), y: .value(L("Matches"), month.count)
        )
        .foregroundStyle(Color.ocean).cornerRadius(4)
        .annotation(position: .top) { Text("\(month.count)").font(.caption2.bold()) }
      }
      .chartYAxis(.hidden).frame(height: 146)
    }.card()
  }
}
