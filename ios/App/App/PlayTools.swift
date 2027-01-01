import Charts
import SwiftUI

func playingTime(_ seconds: Int) -> String {
  Duration.seconds(seconds).formatted(
    .time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}

struct PlaySheet<Content: View>: View {
  @Environment(\.dismiss) private var dismiss
  let title: String
  @ViewBuilder let content: () -> Content

  var body: some View {
    NavigationStack {
      content()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button {
              dismiss()
            } label: {
              Label(L("Close"), systemImage: "xmark")
            }
          }
        }
    }
  }
}

struct PlayTools: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var suggest = false
  var includeGames = true
  @Environment(\.horizontalSizeClass) private var size
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let compact = includeGames && size == .compact && type <= .xLarge
    ShortcutGrid(compact: compact) {
      CompetitionButton(compact: compact)
      TablesButton(compact: compact)
      if includeGames {
        Shortcut(title: L("What shall we play?"), icon: "dice", caption: compact ? L("Ideas") : nil) { suggest = true }
      }
    }
    .sheet(isPresented: $suggest) { PlayPicker().editor(store) }
  }
}

struct PlayPicker: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  var event: Competition?
  @State var members: [String] = []
  @State var teams = false
  @State private var owned = GameCollection.read()
  @State private var minutes = "60"
  @State private var count = 2
  @State private var response: EngineReply?
  @State private var names: [String] = []
  @State private var game: Game?
  @State private var add = false

  private var maximum: Int { event == nil ? 64 : 16 }

  private func appendMember(_ id: String?) {
    guard let id, !id.isEmpty, members.count < maximum, !members.contains(id) else { return }
    members.append(id)
  }

  private var choices: [Choice] {
    if teams { return store.library.teams.map { Choice(id: $0.id, name: $0.name) } }
    return store.library.players.map { Choice(id: $0.id, name: $0.name) }
  }

  var body: some View {
    if let game {
      GameSetup(game: game, initial: members, grouped: teams) { self.game = nil }
    } else {
      PlaySheet(
        title: event == nil
          ? L(response?.groups == nil ? "What shall we play?" : "Balance teams")
          : L("Change participants")
      ) {
        List {
          if let groups = response?.groups {
            let people = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.name) })
            ForEach(groups.indices, id: \.self) { i in
              VStack(alignment: .leading) {
                TextField(L("Team"), text: $names[i]).fieldBox()
                Text(groups[i].compactMap { people[$0] }.joined(separator: " · "))
              }
            }
            Button {
              let data: [[String: Any]] = groups.indices.map {
                ["name": names[$0], "members": groups[$0]]
              }
              if store.run("createTeams", ["groups": data]) != nil { dismiss() }
            } label: {
              Label(L("Save teams"), systemImage: "checkmark")
            }
            .buttonStyle(ActionStyle(primary: true))
            .disabled(names.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
          } else if let suggestions = response?.suggestions {
            GameCollection(owned: $owned)
            let rows = suggestions.filter { owned.isEmpty || owned.contains($0.id) }
            if rows.isEmpty {
              Text(suggestions.isEmpty ? L("No games fit. Try more time or change the lineup.")
                : L("None of my games fit this lineup."))
            }
            ForEach(rows) { row in
              if let choice = store.library.games.first(where: { $0.id == row.id }) {
                Button {
                  game = choice
                } label: {
                  HStack {
                    Label(choice.name, systemImage: "play.fill")
                    Spacer()
                    Text((row.samples > 0 ? L("Average") : L("Estimate")) + " · \(row.minutes) min")
                      .font(.footnote).foregroundStyle(.secondary)
                  }.frame(minHeight: 44)
                }.buttonStyle(.borderless)
              }
            }
          } else {
            if event == nil {
              GameCollection(owned: $owned)
              PeopleTabs(teams: $teams).onChange(of: teams) { _ in members = [] }
              ChoiceMenu(
                title: L("Time available"),
                choices: [15, 30, 45, 60, 90, 120, 180, 240].map {
                  Choice(id: String($0), name: "\($0) min")
                }, selected: $minutes)
              if !teams && members.count >= 4 {
                Stepper(
                  L("Number of teams") + " · \(count)", value: $count,
                  in: 2...min(16, members.count / 2))
              }
            }
            Button {
              add = true
            } label: {
              Label(teams ? L("Add team") : L("Add player"), systemImage: "plus")
            }.buttonStyle(.borderless).disabled(members.count >= maximum)
            OrderedRoster(options: choices, ordered: $members, maximum: maximum, teams: teams)
          }
        }
        .environment(\.editMode, .constant(response == nil ? .active : .inactive))
        .listStyle(.plain).scrollDismissesKeyboard(.interactively)
        .onChange(of: members.count) { count = min(count, max(2, $0 / 2)) }
        .safeAreaInset(edge: .bottom) { buttons.padding().background(.regularMaterial) }
        .sheet(isPresented: $add) {
          if teams {
            TeamEditor(onSave: appendMember)
          } else {
            PlayerEditor(onSave: appendMember)
          }
        }
      }
    }
  }

  @ViewBuilder private var buttons: some View {
    if response != nil {
      Button {
        response = nil
      } label: {
        Label(L("Back"), systemImage: "arrow.left")
      }.buttonStyle(ActionStyle())
    } else if let event {
      Button {
        if store.run(
          "changeNight", ["id": event.id, "expected": event.played.count, "members": members])
          != nil
        {
          dismiss()
        }
      } label: {
        Label(L("Save"), systemImage: "checkmark")
      }.buttonStyle(ActionStyle(primary: true)).disabled(members.count < 2)
    } else {
      VStack {
        if !teams && members.count >= 4 {
          Button {
            search("balance")
          } label: {
            Label(L("Balance teams"), systemImage: "person.2")
          }.buttonStyle(ActionStyle())
        }
        Button {
          search("suggest")
        } label: {
          Label(L("Suggest games"), systemImage: "dice")
        }
        .buttonStyle(ActionStyle(primary: true)).disabled(members.isEmpty)
      }
    }
  }

  private func search(_ action: String) {
    do {
      let result = try store.insights([
        "action": action, "members": members, "teams": teams,
        "minutes": Int(minutes) ?? 60, "count": count,
      ])
      names = (result.groups ?? []).indices.map { L("Team") + " \($0+1)" }
      response = result
    } catch { store.problem = L("Could not load these results. Check the participants.") }
  }
}

struct SecretBids: View {
  let fields: [Field]
  @Binding var values: FormValues
  @State private var presented = false
  @State private var selections: FormValues = [:]
  @State private var ready = false
  @Environment(\.scenePhase) private var phase

  private func discard() {
    selections = [:]
    ready = false
  }

  var body: some View {
    Button {
      presented = true
    } label: {
      Label(L("Secret bids"), systemImage: "eye.slash")
    }
    .buttonStyle(ActionStyle(outline: true))
    .fullScreenCover(isPresented: $presented, onDismiss: discard) {
      PlaySheet(title: L("Secret bids")) {
        ScrollView {
          VStack(spacing: 24) {
            if selections.count < fields.count {
              let field = fields[selections.count]
              Text("\(selections.count + 1) / \(fields.count)").font(.headline)
              if !ready { Text(L("Pass the phone to")) }
              Text(field.label).font(.largeTitle.bold())
              if ready {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))]) {
                  ForEach((field.min ?? 0)...(field.max ?? 0), id: \.self) { number in
                    Button(String(number)) {
                      ready = false
                      selections[field.id] = String(number)
                    }.buttonStyle(ActionStyle(primary: true))
                  }
                }
              } else {
                Button {
                  ready = true
                } label: {
                  Label(L("Place my bid"), systemImage: "hand.tap")
                }
                .buttonStyle(ActionStyle(primary: true))
              }
            } else {
              Button {
                values = selections
                presented = false
              } label: {
                Label(L("Reveal bids"), systemImage: "eye")
              }.buttonStyle(ActionStyle(primary: true))
            }
          }.padding()
        }
      }.onChange(of: phase) { if $0 != .active { ready = false } }
    }
  }
}

struct NightActions: View {
  let event: Competition
  @EnvironmentObject private var store: ScoreStore
  @State private var changing = false
  @State private var sharing = false
  @State private var report: NightRecap?

  var body: some View {
    if let next = event.next {
      Button {
        changing = true
      } label: {
        Label(L("Change participants"), systemImage: "person.2")
      }
      .buttonStyle(ActionStyle(outline: true))
      .sheet(isPresented: $changing) {
        PlayPicker(event: event, members: next.ids, teams: event.teams).overlay(alignment: .top) {
          ProblemBanner()
        }
      }
    }
    if event.table.contains(where: { $0.played > 0 }) {
      Button {
        do {
          report = try store.insights(["action": "recap", "id": event.id]).recap
          sharing = true
        } catch { store.problem = L("Could not load these results. Check the participants.") }
      } label: {
        Label(L("Night recap"), systemImage: "medal")
      }
      .buttonStyle(ActionStyle(outline: true))
      .sheet(isPresented: $sharing) {
        PlaySheet(title: L("Night recap")) {
          if let report {
            ScrollView {
              recap(report).card().padding()
              if let image = render(report) {
                ShareLink(item: image, preview: SharePreview(event.name, image: image)) {
                  Label(L("Share recap"), systemImage: "square.and.arrow.up")
                }.buttonStyle(ActionStyle(primary: true)).padding(.horizontal)
              } else {
                Text(L("Could not create the results card."))
              }
            }
          }
        }
      }
    }
  }

  private func recap(_ report: NightRecap) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("Scoretrackrr", systemImage: "trophy.fill").font(.headline)
      Text(event.name).font(.title.bold())
      Text(
        L("Matches") + " · \(report.count)   " + L("Playing time") + " · "
          + playingTime(report.seconds))
      Divider()
      ForEach(event.table.filter { $0.rank <= 3 && $0.played > 0 }) { row in
        HStack {
          Text("#\(row.rank)").foregroundStyle(.secondary)
          Text(row.name).bold()
          Spacer()
          Text(String(format: L("%d points"), row.points))
        }
      }
      if !report.top.isEmpty { Text(L("Most wins") + " · " + report.top.joined(separator: ", ")) }
      if report.comeback > 0 {
        Text(L("Biggest comeback") + " · \(report.player) (+\(report.comeback))")
      }
    }.monospacedDigit()
  }

  private func render(_ report: NightRecap) -> Image? {
    let renderer = ImageRenderer(
      content: recap(report).foregroundStyle(.white).padding(28)
        .frame(width: 440).background(Color(hex: "#192E55"))
        .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, .large))
    renderer.scale = 2
    return renderer.uiImage.map { Image(uiImage: $0) }
  }
}

struct SeasonsButton: View {
  let filters: StatsFilters
  @EnvironmentObject private var store: ScoreStore
  @State private var open = false
  var body: some View {
    Shortcut(title: L("Seasons and awards"), icon: "medal") { open = true }
      .sheet(isPresented: $open) {
        let start =
          filters.game.isEmpty
          ? store.library.results.first?.gameId ?? store.library.games.first?.id ?? ""
          : filters.game
        Seasons(game: start, teams: filters.teams).editor(store)
      }
  }
}

private struct Seasons: View {
  @EnvironmentObject private var store: ScoreStore
  @State var game: String
  @State var teams: Bool
  @State private var period = "All time"
  @State private var start = Date()
  @State private var end = Date()
  @State private var report: SeasonReport?

  private var interval: DateInterval? {
    let calendar = Calendar.current
    switch period {
    case "Month": return calendar.dateInterval(of: .month, for: start)
    case "Year": return calendar.dateInterval(of: .year, for: start)
    case "Custom dates":
      let first = calendar.startOfDay(for: start)
      let last = calendar.startOfDay(for: max(start, end))
      return DateInterval(
        start: first, end: calendar.date(byAdding: .day, value: 1, to: last) ?? last)
    default: return nil
    }
  }

  private func refresh() {
    var request: [String: Any] = ["gameId": game, "action": "season", "teams": teams]
    if let interval {
      request["from"] = Int(interval.start.timeIntervalSince1970 * 1000)
      request["to"] = Int(interval.end.timeIntervalSince1970 * 1000)
    }
    do { report = try store.insights(request).season } catch {
      report = nil
      store.problem = L("Could not load these results. Check the participants.")
    }
  }

  var body: some View {
    PlaySheet(title: L("Seasons and awards")) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          VStack(spacing: 10) {
            PeopleTabs(teams: $teams)
            ChoiceMenu(
              title: L("Game"),
              choices: store.library.games.map { Choice(id: $0.id, name: $0.name) }, selected: $game
            )
            ChoiceMenu(
              title: L("Period"),
              choices: ["All time", "Month", "Year", "Custom dates"].map {
                Choice(id: $0, name: L($0))
              }, selected: $period)
            if period != "All time" {
              DatePicker(
                period == "Custom dates" ? L("Start") : L("Reference date"), selection: $start,
                displayedComponents: .date
              )
              .onChange(of: start) { if end < $0 { end = $0 } }
              if period == "Custom dates" {
                DatePicker(
                  L("End"), selection: $end, in: Calendar.current.startOfDay(for: start)...,
                  displayedComponents: .date)
              }
            }
          }.card()
          if let report {
            EloHeader(hasResults: report.count > 0)
            if report.count == 0 {
              Text(L("No finished matches for this selection."))
            } else {
              ForEach(report.rows) { row in EloRow(row: row) }
              VStack(spacing: 6) {
                LabeledContent(L("Matches"), value: String(report.count))
                LabeledContent(L("Playing time"), value: playingTime(report.seconds))
                LabeledContent(L("Average"), value: playingTime(report.average))
              }.font(.subheadline).monospacedDigit().card()
            }
          }
        }.padding()
      }.background(Color.canvas)
        .task(id: [
          game, String(teams), period, String(start.timeIntervalSince1970),
          String(end.timeIntervalSince1970),
        ]) { refresh() }
    }
  }
}

private struct EloHeader: View {
  let hasResults: Bool
  @State private var showHelp = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(L("Elo standings")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
        Spacer()
        Button { showHelp.toggle() } label: {
          Image(systemName: showHelp ? "info.circle.fill" : "info.circle")
            .font(.title3).frame(width: 44, height: 44)
        }.accessibilityLabel(L("How does Elo work?"))
      }
      if showHelp {
        VStack(alignment: .leading, spacing: 8) {
          Text(L("How does Elo work?")).font(.headline)
          Text(L("Elo estimates your level relative to your opponents. Players and teams have separate standings. Everyone starts at 1,500 for the selected game and period."))
          Text(L("If both sides start at 1,500, the winner moves to 1,516 (+16) and the loser to 1,484 (−16). Beating a stronger opponent earns more. Losing to a weaker one costs more."))
          Text(L("Only the final places count, regardless of the score margin. A tie counts as half a win. With more than two sides, changes are averaged across opponents."))
          Text(L("Finished matches are counted in order of start date. Equal displayed ratings share a rank."))
        }.font(.subheadline).card()
      }
      if hasResults {
        Text(L("Elo change in the last match")).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}

private struct EloChange: View {
  let points: Int

  var body: some View {
    let tint: Color = points > 0 ? .positive : points < 0 ? .negative : .secondary
    Text(points > 0 ? "+\(points)" : points < 0 ? "−\(abs(points))" : "0")
      .font(.caption.bold()).monospacedDigit().foregroundStyle(tint)
      .padding(.horizontal, 10).padding(.vertical, 4)
      .background(tint.opacity(0.12), in: Capsule())
  }
}

private struct EloRow: View {
  let row: SeasonReport.Row
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    DisclosureGroup {
      VStack(alignment: .leading, spacing: 8) {
        Divider()
        Text(L("Recent changes · newest on the right")).foregroundStyle(.secondary)
        TagFlow {
          ForEach(row.recentChanges.indices, id: \.self) { i in
            EloChange(points: row.recentChanges[i])
          }
        }
        LabeledContent(L("Current streak"), value: String(row.run))
        LabeledContent(L("Playing time"), value: playingTime(row.seconds))
        let labels = [
          "first": "First win", "streak": "10 wins in a row", "veteran": "25 matches",
          "maximum": "180 points", "yams": "Yams", "complete": "Perfect Yams",
        ]
        let badges = row.badges.compactMap { labels[$0] }.map(L)
        if !badges.isEmpty {
          Label(badges.joined(separator: " · "), systemImage: "medal.fill").foregroundStyle(
            Color.ocean)
        }
      }.padding(.top, 4)
    } label: {
      HStack(spacing: 10) {
        Text("#\(row.rank)").font(.headline).foregroundStyle(Color.ocean)
          .padding(8).background(Color.ocean.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
          .accessibilityLabel(L("Rank") + " \(row.rank)")
        let layout = typeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading))
          : AnyLayout(HStackLayout(spacing: 8))
        layout {
          VStack(alignment: .leading, spacing: 4) {
            Text(row.name).font(.headline)
            Text(L("Wins") + " · \(row.wins)/\(row.played)").font(.caption).foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity, alignment: .leading)
          VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
            Text("\(row.rating) Elo").font(.headline).monospacedDigit()
            if let last = row.recentChanges.last { EloChange(points: last) }
          }.fixedSize()
        }
      }.accessibilityElement(children: .combine)
    }.font(.subheadline).card()
  }
}

struct TimelineButton: View {
  let match: Match
  @EnvironmentObject private var store: ScoreStore
  @State private var open = false
  @State private var data: ScoreTimeline?
  var body: some View {
    Button {
      open = true
    } label: {
      Label(L("Score progression"), systemImage: "chart.xyaxis.line")
    }
    .buttonStyle(ActionStyle(outline: true))
    .sheet(isPresented: $open) {
      PlaySheet(title: L("Score progression")) {
        ScrollView {
          if let data { timeline(data).padding() } else { ProgressView() }
        }.background(Color.canvas)
          .task(id: match.revision) {
            do { data = try store.insights(["action": "chart", "id": match.id]).chart } catch {
              open = false
              store.problem = L("Could not load these results. Check the participants.")
            }
          }
      }
    }
  }

  private func timeline(_ chart: ScoreTimeline) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(match.name).font(.title2.bold())
      if chart.turns.count > 1 {
        if chart.marks { Text(L("Cricket marks")).font(.headline) }
        Chart {
          ForEach(chart.lines) { line in
            ForEach(chart.turns.indices, id: \.self) { i in
              LineMark(
                x: .value(L("Action"), chart.turns[i]),
                y: .value(chart.marks ? L("Cricket marks") : L("Score"), line.values[i]),
                series: .value("ID", line.id)
              )
              .foregroundStyle(by: .value(L("Players"), line.name))
              .symbol(by: .value(L("Players"), line.name))
            }
          }
        }.chartXAxisLabel(L("Action")).frame(minHeight: 240).card()
      }
      VStack(alignment: .leading, spacing: 10) {
        Label(L("Playing time") + " · " + playingTime(chart.seconds), systemImage: "clock")
        if chart.samples > 0 {
          Text(L("Average") + " · " + playingTime(chart.average))
        }
        if let left = chart.remaining {
          if left > 0 { Text(L("Estimated time left") + " · " + playingTime(left)) }
        }
      }.monospacedDigit().card()
      Text(L("Lead changes") + " · \(chart.changeCount)").font(.headline)
      ForEach(chart.changes, id: \.turn) { change in
        Label(L("Action") + " \(change.turn) · " + change.name, systemImage: "flag.fill")
      }
    }
  }
}
