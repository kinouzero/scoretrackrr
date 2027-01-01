import SwiftUI

struct Statistics: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var type
  @Binding var filters: StatsFilters
  private enum Screen { case general, opponents, progress }
  @State private var screen = Screen.general
  @State private var period = 6
  @State private var focus: Date?
  @State private var gamePage = 0
  @State private var darts = false

  var body: some View {
    let data = StatsData(
      library: store.library, filters: filters, primaryPlayerID: store.primaryPlayerID)
    GeometryReader { geo in
      let wide = PageLayout.wide(geo.size.width, type)
      let horizontal =
        wide
        ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        : AnyLayout(VStackLayout(spacing: 16))
      ScrollViewReader { scroll in
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            PageHeading(icon: Area.stats.symbol, title: L("Statistics"))
            tabs.id("screens")
            if screen == .general && !data.rows.isEmpty
              && (data.selected != nil || data.profile == nil)
            {
              horizontal {
                if let selected = data.selected {
                  resultCard(selected)
                } else {
                  totals(data, StatsActivity(store.library.results, filters: data.filters))
                }
                VStack(alignment: .leading, spacing: 12) {
                  controls(data, wide: false)
                  reports
                }.frame(maxWidth: .infinity)
              }
            } else {
              controls(data, wide: wide)
            }
            if let profile = data.profile, data.selected == nil {
              EmptyCard(
                icon: Area.stats.symbol,
                title: String(format: L("No finished matches for %@ yet."), profile.name))
              if !data.rows.isEmpty { standingsButton }
            } else if data.rows.isEmpty {
              EmptyCard(
                icon: Area.stats.symbol,
                title: filters.teams
                  ? L("No finished team matches yet.") : L("Finish a match to see your stats."))
            } else if screen == .progress {
              let activity = StatsActivity(
                store.library.results, filters: data.filters, period: period, focus: focus)
              horizontal {
                ActivityChart(
                  activity: activity, detail: data.selected != nil, period: $period, focus: $focus)
                if data.filters.game.isEmpty && !activity.games.isEmpty {
                  gamesChart(activity, detail: data.selected != nil)
                }
              }
            } else if screen == .opponents || data.selected == nil {
              if screen == .opponents && data.selected == nil {
                Text(L("Choose a profile to see its opponents.")).font(.subheadline)
                  .foregroundStyle(Color.muted)
              }
              Standings(data: data) { filters.person = $0 }
                .id(data.filters)
            }
            if screen == .general {
              if let person = data.profile, !filters.teams, data.filters.game.isEmpty,
                person.id == store.primaryPlayerID
              {
                PersonalDashboard(player: person).id(person.id)
              }
              if data.rows.isEmpty || (data.profile != nil && data.selected == nil) { reports }
              if !data.rows.isEmpty {
                Text(
                  filters.teams
                    ? L("Tied leaders get a tie. Other participants get a loss.")
                    : L(
                      "Players also receive their team’s result. Tied leaders get a tie. Other participants get a loss."
                    )
                )
                .font(.footnote).foregroundStyle(Color.muted)
              }
            }
          }.page()
        }
        .onChange(of: data.filters) { _ in
          gamePage = 0
          scroll.scrollTo("screens", anchor: .top)
        }
        .onChange(of: screen) { _ in scroll.scrollTo("screens", anchor: .top) }
        .onChange(of: period) { _ in
          focus = nil
          gamePage = 0
        }
        .onChange(of: focus) { _ in gamePage = 0 }
      }
    }
    .sheet(isPresented: $darts) {
      PlaySheet(title: L("Darts statistics")) {
        DartsStatistics(selectedPlayer: filters.teams ? nil : data.profile)
      }.editor(store)
    }
    .onAppear { if filters != data.filters { filters = data.filters } }
    .onChange(of: filters != data.filters) { stale in if stale { filters = data.filters } }
  }

  private var tabs: some View {
    ViewThatFits(in: .horizontal) {
      Picker(L("Statistics"), selection: $screen) {
        Text(L("General")).tag(Screen.general)
        Text(L("Head-to-head matches")).tag(Screen.opponents)
        Text(L("Progress")).tag(Screen.progress)
      }.pickerStyle(.segmented).controlSize(.large).fixedSize()
      Menu {
        Picker(L("Statistics"), selection: $screen) {
          Text(L("General")).tag(Screen.general)
          Text(L("Head-to-head matches")).tag(Screen.opponents)
          Text(L("Progress")).tag(Screen.progress)
        }
      } label: {
        Label(
          screen == .general
            ? L("General") : screen == .opponents ? L("Head-to-head matches") : L("Progress"),
          systemImage: "chevron.down")
      }.buttonStyle(ActionStyle(outline: true))
    }
  }

  private var reports: some View {
    ShortcutGrid {
      SeasonsButton(filters: filters)
      Shortcut(title: L("Darts"), icon: "scope") { darts = true }
    }
  }

  private func totals(_ data: StatsData, _ activity: StatsActivity) -> some View {
    let metrics =
      type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
    return metrics {
      metric(L("Matches"), activity.played, Area.matches.symbol)
      Divider()
      metric(
        filters.teams ? L("Teams") : L("Players"), data.rows.count,
        filters.teams ? "person.3" : Area.players.symbol)
      Divider()
      metric(L("Games"), activity.games.count, Area.games.symbol)
    }.fixedSize(horizontal: false, vertical: true).card()
  }

  private func controls(_ data: StatsData, wide: Bool) -> some View {
    let group =
      wide
      ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
      : AnyLayout(VStackLayout(spacing: 12))
    let inputs =
      type > .xLarge
      ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    return VStack(alignment: .leading, spacing: 6) {
      group {
        PeopleTabs(
          teams: Binding(
            get: { filters.teams },
            set: { teams in
              guard teams != filters.teams else { return }
              filters = StatsFilters(
                teams: teams, game: data.filters.game,
                person: teams ? "" : store.primaryPlayerID ?? "")
            }))
        if !data.people.isEmpty {
          inputs {
            if !data.games.isEmpty {
              ChoiceMenu(
                title: L("Game"), choices: [Choice(id: "", name: L("All games"))] + data.games,
                selected: Binding(get: { data.filters.game }, set: { filters.game = $0 }))
            }
            ChoiceMenu(
              title: filters.teams ? L("Team") : L("Player"),
              choices: [Choice(id: "", name: filters.teams ? L("All teams") : L("All players"))]
                + data.people,
              selected: Binding(get: { data.filters.person }, set: { filters.person = $0 }))
          }
        }
      }
      if !data.filters.game.isEmpty {
        Button {
          filters.game = ""
        } label: {
          Label(L("All games"), systemImage: "xmark.circle").frame(minHeight: 44)
        }.font(.subheadline.bold())
      }
    }
  }

  private func metric(_ text: String, _ count: Int, _ symbol: String) -> some View {
    let layout =
      type.isAccessibilitySize ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(spacing: 4))
    return layout {
      Image(systemName: symbol).foregroundStyle(Color.ocean)
      Text(String(count)).font(.system(.title, design: .rounded, weight: .bold).monospacedDigit())
      Text(text).font(.caption.bold()).foregroundStyle(Color.muted).multilineTextAlignment(.center)
    }.frame(maxWidth: .infinity, alignment: type.isAccessibilitySize ? .leading : .center)
      .accessibilityElement(children: .combine)
  }

  private var standingsButton: some View {
    Button {
      filters.person = ""
    } label: {
      Label(L("Standings"), systemImage: "arrow.left")
    }
    .buttonStyle(ActionStyle(expand: false, outline: true))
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
        standingsButton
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
        DisclosureGroup {
          VStack(spacing: 10) {
            detail(L("Longest winning streak"), form.best, .ocean)
            if let points = form.bestPoints {
              LabeledContent(L("Personal best"), value: points.formatted())
            }
            if let trend = form.trend {
              LabeledContent(
                L("Win rate · last 5 vs previous 5"),
                value: (trend > 0 ? "+" : "") + "\(trend) " + L("pts"))
            }
          }.font(.subheadline).padding(.top, 8)
        } label: {
          detail(L("Current winning streak"), form.current, .positive)
        }
        if let rival = form.rival {
          LabeledContent(L("Toughest rival"), value: "\(rival.name) · \(L("Losses")) \(rival.count)/\(rival.played)")
        }
        if let partner = form.partner {
          LabeledContent(L("Best teammate"), value: "\(partner.name) · \(L("Wins")) \(partner.count)/\(partner.played)")
        }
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
      SectionHeading(title: detail ? L("Wins by game") : L("Matches by game"), icon: "dice")
      let pages = (activity.games.count + 4) / 5
      let index = min(gamePage, max(0, pages - 1))
      ForEach(activity.games.dropFirst(index * 5).prefix(5)) { game in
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
      if pages > 1 { Pages(index: index, count: pages) { gamePage = $0 } }
    }.card()
  }
}

private struct Standings: View {
  let data: StatsData
  let select: (String) -> Void
  @State private var page = 0
  private let pageSize = 5

  var body: some View {
    let opponents = data.selected != nil
    let list = opponents ? data.selected?.opponents ?? [] : data.rows
    let pages = (list.count + pageSize - 1) / pageSize
    let index = min(page, max(0, pages - 1))
    let visible = list.dropFirst(index * pageSize).prefix(pageSize)
    VStack(alignment: .leading, spacing: 10) {
      SectionHeading(
        title: opponents ? L("Head-to-head") : L("Standings"),
        icon: opponents ? "person.2" : "list.number"
      )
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
    let duels = selectable ? [] : Array((row.recent ?? []).reversed())
    let spoken = duels.map {
      $0 == "wins" ? L("Wins") : $0 == "losses" ? L("Losses") : L("Draws")
    }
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
      if !duels.isEmpty {
        Text(
          L("Recent duels") + " · "
            + duels.map {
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
        + (spoken.isEmpty ? "" : ", " + L("Recent duels") + ", " + spoken.joined(separator: ", "))
    )
  }
}

private struct ActivityChart: View {
  let activity: StatsActivity
  let detail: Bool
  @Binding var period: Int
  @Binding var focus: Date?
  @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 46

  private var selected: Date? { activity.months.first { $0.id == focus }?.id }

  var body: some View {
    let locale = Locale(identifier: appLanguage)
    let label = Date.FormatStyle(locale: locale).month(.abbreviated)
    let full = Date.FormatStyle(locale: locale).month(.wide).year()
    let peak = max(1, activity.months.map(\.count).max() ?? 1)
    return VStack(alignment: .leading, spacing: 12) {
      SectionHeading(title: L("Activity"), icon: "chart.bar")
      Picker(L("Months shown"), selection: $period) {
        ForEach([3, 6, 12], id: \.self) { count in
          Text(String(format: L("%d months"), count)).tag(count)
        }
      }.pickerStyle(.segmented).controlSize(.large)
      GeometryReader { geo in
        ScrollViewReader { reader in
          ScrollView(.horizontal) {
            HStack(alignment: .bottom, spacing: 0) {
              ForEach(activity.months) { month in
                let active = month.id == selected
                Button {
                  focus = active ? nil : month.id
                } label: {
                  VStack(spacing: 5) {
                    Text(String(month.count)).font(.caption.bold()).monospacedDigit()
                    RoundedRectangle(cornerRadius: 4)
                      .fill(
                        active ? Color.positive : Color.ocean.opacity(selected == nil ? 1 : 0.45)
                      )
                      .frame(width: 22, height: max(2, 78 * CGFloat(month.count) / CGFloat(peak)))
                    Text(month.id.formatted(label)).font(.caption)
                  }
                  .frame(
                    width: max(columnWidth, geo.size.width / CGFloat(period)),
                    height: geo.size.height, alignment: .bottom
                  ).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(month.id.formatted(full))
                .accessibilityValue(L("Matches") + " · " + String(month.count))
                .accessibilityAddTraits(active ? .isSelected : [])
              }
            }
          }
          .onAppear {
            if let target = selected ?? activity.months.last?.id {
              reader.scrollTo(target, anchor: .trailing)
            }
          }
          .onChange(of: period) { _ in
            if let target = activity.months.last?.id { reader.scrollTo(target, anchor: .trailing) }
          }
        }
      }.frame(height: 88 + columnWidth)
      HStack {
        Text(selected?.formatted(full) ?? L("All months")).font(.headline)
        Spacer()
        if selected != nil {
          Button {
            focus = nil
          } label: {
            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
          }.accessibilityLabel(L("All months"))
        }
      }
      LabeledContent(L("Matches"), value: String(activity.played))
      if detail {
        LabeledContent(L("Wins"), value: String(activity.games.reduce(0) { $0 + $1.wins }))
      }
    }.card()
  }
}
