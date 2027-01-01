import SwiftUI

struct CompetitionButton: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var visible = false
  var event: Competition?
  var compact = false

  var body: some View {
    Group {
      if let event {
        Button {
          visible = true
        } label: {
          Label(L("Standings") + " · " + event.name, systemImage: "trophy")
        }.buttonStyle(ActionStyle(primary: true))
      } else {
        Shortcut(title: L("Game nights & tournaments"), icon: "trophy", caption: compact ? L("Events") : nil) { visible = true }
      }
    }
    .sheet(isPresented: $visible) { CompetitionBrowser(selected: event?.id ?? "").editor(store) }
  }
}

private func stageTitle(_ stage: String) -> String {
  switch stage {
  case "night": return L("Game night")
  case "league": return L("League")
  case "championship": return L("Friends championship")
  case "melee": return L("Rotating pairs")
  case "swiss": return L("Swiss tournament")
  case "groups": return L("Group stage + playoffs")
  case "A": return L("Group A")
  case "B": return L("Group B")
  case "semi": return L("Semi-final")
  case "final": return L("Final")
  default: return L("Knockout")
  }
}

private func formatHint(_ format: String) -> String {
  switch format {
  case "night":
    return L("Points equal the number of participants minus your rank. Ties share a rank.")
  case "league": return L("Each pair plays once. Win 3 points, draw 1.")
  case "championship":
    return L(
      "Weekly match days repeat until you end the championship. A win earns 3 points and a draw earns 1."
    )
  case "swiss":
    return L(
      "Play 3 rounds, or 4 from 9 entrants. Similar scores meet first. A win or a bye earns 3 points, a draw earns 1."
    )
  case "melee":
    return L(
      "Everyone partners once. Pairs are saved as teams. Each partner earns 3 points for a win or 1 for a draw. With an odd number, everyone sits out once."
    )
  case "groups":
    return L(
      "Two groups, 3 points per win and 1 per draw. The top two in each group reach the semi-finals."
    )
  default: return L("Winners advance. A draw means a replay.")
  }
}

struct CompetitionBrowser: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @State var selected = ""
  @State private var creating = false
  @State private var setup: Game?
  @State private var search = ""
  private var events: [Competition] { store.library.competitions ?? [] }
  private var event: Competition? { events.first { $0.id == selected } }
  private var showsForm: Bool { creating || events.isEmpty }

  var body: some View {
    if let setup, let event {
      GameSetup(game: setup, event: event) { self.setup = nil }
    } else {
      NavigationStack {
        Group {
          if showsForm {
            NewCompetition(template: event, library: store.library) { id in
              selected = id
              creating = false
            }
          } else if let event {
            CompetitionDetail(
              event: event, launch: { setup = $0 }, replay: { creating = true },
              show: { record in
                store.show(record)
                if store.openMatch == record.id { dismiss() }
              },
              removed: {
                selected = ""
                if events.isEmpty { dismiss() }
              }
            ).id(event.id)
          } else {
            List {
              Button {
                creating = true
              } label: {
                Label(L("New event"), systemImage: "plus")
              }.buttonStyle(ActionStyle(primary: true)).listRowSeparator(.hidden)
              if events.count > 5 || !search.isEmpty {
                SearchBox(text: $search, hint: L("Search"))
              }
              let term = search.libraryQuery
              let visible = events.filter {
                $0.name.matchesLibraryQuery(term) || stageTitle($0.format).matchesLibraryQuery(term)
              }
              if visible.isEmpty { Text(L("No results")).foregroundStyle(.secondary) }
              ForEach(visible) { entry in
                Button {
                  selected = entry.id
                } label: {
                  HStack {
                    Image(systemName: entry.finished ? "trophy.fill" : "flag")
                      .foregroundStyle(Color.ocean)
                    VStack(alignment: .leading, spacing: 4) {
                      Text(entry.name).font(.headline)
                      Text(
                        stageTitle(entry.format) + " · "
                          + (entry.finished
                            ? L("Finished") : "\(entry.played.count) " + L("Matches"))
                      )
                      .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                  }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }.listStyle(.plain).scrollDismissesKeyboard(.interactively)
          }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(showsForm ? L("New event") : event?.name ?? L("Game nights & tournaments"))
        .toolbar {
          if creating || event != nil {
            ToolbarItem(placement: .cancellationAction) {
              Button {
                if !creating { selected = "" }
                creating = false
              } label: {
                Label(L("Back"), systemImage: "chevron.left")
              }
            }
          }
          if !creating {
            ToolbarItem(placement: showsForm ? .cancellationAction : .confirmationAction) {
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
  }
}

private struct NewCompetition: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var type
  @State private var format = "night"
  @State private var name = ""
  @State private var teams = false
  @State private var members: [String] = []
  @State private var firstDay = Date()
  @State private var game = ""
  let created: (String) -> Void
  private let repeatID: String?
  private let missingMembers: Bool

  init(template: Competition?, library: Library, created: @escaping (String) -> Void) {
    self.created = created
    repeatID = template?.id
    let grouped = template?.teams == true && template?.format != "melee"
    let available = Set(grouped ? library.teams.map(\.id) : library.players.map(\.id))
    let previous = template?.members ?? []
    let present = previous.filter(available.contains)
    missingMembers = previous.count != present.count
    _members = State(initialValue: present)
    _teams = State(initialValue: grouped)
    _format = State(initialValue: template?.format ?? "night")
    _game = State(initialValue: template?.gameId ?? "")
    _name = State(initialValue: template?.name ?? "")
  }

  private var options: [Choice] {
    if teams { return store.library.teams.map { Choice(id: $0.id, name: $0.name) } }
    return store.library.players.map { Choice(id: $0.id, name: $0.name) }
  }
  private func teamIssue(for choice: Game?) -> String? {
    guard teams else { return nil }
    let groups = store.library.teams.filter { members.contains($0.id) }.map(\.members)
    let all = groups.flatMap { $0 }
    if Set(all).count != all.count {
      return L("Each player can belong to only one team in this match.")
    }
    let count =
      format == "night" ? all.count : groups.map(\.count).sorted(by: >).prefix(2).reduce(0, +)
    if count > 256 { return L("Select teams with at most 256 players in total.") }
    if format != "night", choice?.id == "belote", groups.contains(where: { $0.count != 2 }) {
      return L("Each team needs two players.")
    }
    if format != "night", choice?.id == "times-up",
      count > 12 || groups.contains(where: { $0.count < 2 })
    {
      return L("Each team needs at least two players. Each match can have up to 12 players.")
    }
    return nil
  }

  var body: some View {
    GeometryReader { area in
      form(wide: area.size.width >= 500 && type <= .xLarge)
    }
  }

  private func form(wide: Bool) -> some View {
    let menuLayout =
      wide
      ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
    let melee = format == "melee"
    let count = melee ? max(2, members.count / 2) : 2
    let games = store.library.games.filter {
      $0.min <= count && $0.max >= count
        && (teams || melee ? $0.teams != "none" : $0.teams != "only")
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    let choice = games.first { $0.id == game } ?? games.first
    let teamIssue = teamIssue(for: choice)
    let minimum = ["groups", "swiss", "melee"].contains(format) ? 4 : 2
    return List {
      TextField(
        L("Name"), text: Binding(get: { name }, set: { if $0.utf16.count <= 60 { name = $0 } })
      ).submitLabel(.done).fieldBox().setupRow()
      VStack(alignment: .leading, spacing: 10) {
        menuLayout {
          ChoiceMenu(
            title: L("Event format"),
            choices: ["night", "league", "championship", "groups", "knockout", "swiss", "melee"].map
            {
              Choice(id: $0, name: stageTitle($0))
            }, selected: $format
          ).onChange(of: format) { value in
            if value == "melee" { teams = false }
          }
          if format != "night" {
            ChoiceMenu(
              title: L("Game"), choices: games.map { Choice(id: $0.id, name: $0.name) },
              selected: Binding(get: { choice?.id ?? "" }, set: { game = $0 }))
          }
        }
        Text(formatHint(format)).font(.footnote).foregroundStyle(.secondary)
        if format == "championship" {
          DatePicker(
            L("First match day"), selection: $firstDay, in: championshipDates,
            displayedComponents: .date)
        }
      }.setupRow()
      if missingMembers {
        Text(L("Some saved participants could not be added. Check the playing order."))
          .font(.footnote).foregroundStyle(Color.negative).setupRow()
      }
      if !melee { PeopleTabs(teams: $teams).setupRow() }
      if let teamIssue {
        Text(teamIssue).font(.footnote).foregroundStyle(Color.negative).setupRow()
      } else if members.count < minimum {
        Text(minimum == 4 ? L("At least four participants") : L("At least two participants"))
          .font(.footnote).foregroundStyle(.secondary).setupRow()
      }
      OrderedRoster(options: options, ordered: $members, maximum: 16, teams: teams)
    }
    .onChange(of: teams) { _ in
      members = []
      game = ""
    }
    .environment(\.editMode, .constant(.active))
    .environment(\.defaultMinListRowHeight, 0)
    .listStyle(.plain).scrollDismissesKeyboard(.immediately)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button {
          var request: [String: Any] = [
            "name": name, "format": format,
            "gameId": format == "night" ? "" : choice?.id ?? "", "teams": teams,
            "members": members, "firstDay": calendarDay(firstDay),
          ]
          request["repeatId"] = repeatID
          let reply = store.run("competition", request)
          if let id = reply?.savedId { created(id) }
        } label: {
          Label(L("Save"), systemImage: "checkmark")
        }
        .disabled(
          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || members.count < minimum
            || teamIssue != nil || (format != "night" && choice == nil))
      }
    }
  }
}

private struct CompetitionDetail: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var confirmDelete = false
  @State private var confirmFinish = false
  @State private var page = 0
  let event: Competition
  let launch: (Game) -> Void
  let replay: () -> Void
  let show: (MatchRecord) -> Void
  let removed: () -> Void
  private var championship: Bool { event.format == "championship" }
  private var finishTitle: String {
    championship ? L("Finish championship") : L("Finish game night")
  }

  @ViewBuilder private var fixture: some View {
    if let record = store.library.matches.first(where: { $0.id == event.pending }) {
      Button {
        show(record)
      } label: {
        Label(L("Resume") + " · " + record.name, systemImage: "play.fill")
      }.buttonStyle(ActionStyle(primary: true))
    } else if let next = event.next {
      let games = store.library.games.filter { next.games.contains($0.id) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
      let available = Set(
        event.teams && next.pairs == nil
          ? store.library.teams.map(\.id) : store.library.players.map(\.id))
      VStack(alignment: .leading, spacing: 12) {
        Text(L("Next match") + " · " + stageTitle(next.stage)).font(.headline)
        if let round = next.round {
          Text((championship ? L("Match day") : L("Round")) + " \(round)").font(.subheadline.bold())
        }
        if let bye = next.bye { Label(L("Sitting out") + " · " + bye, systemImage: "pause.circle") }
        Text(next.names.joined(separator: " · ")).font(.subheadline)
        if !games.isEmpty && next.ids.allSatisfy(available.contains) {
          FixtureControls(event: event, next: next, games: games, launch: launch)
            .id(next.ids)
        } else {
          Text(L("Missing participants")).foregroundStyle(Color.negative)
        }
      }.card()
    }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        fixture
        if let days = event.schedule, !event.finished && !days.isEmpty {
          ChampionshipSchedule(days: days)
        }
        if event.format == "night" { NightActions(event: event) }
        if let winner = event.table.first(where: { $0.id == event.champion }) {
          Label(L("Champion") + " · " + winner.name, systemImage: "trophy.fill")
            .font(.title3.bold()).foregroundStyle(Color.ocean)
        }
        VStack(alignment: .leading, spacing: 12) {
          Text(L("Standings") + " · " + stageTitle(event.format)).font(.headline)
          ForEach(event.table) { row in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text("\(row.rank)").bold().foregroundStyle(Color.ocean)
              VStack(alignment: .leading, spacing: 3) {
                Text((row.group.isEmpty ? "" : row.group + " · ") + row.name).font(
                  .subheadline.bold())
                Text(L("Matches") + " \(row.played) · " + L("Wins") + " \(row.wins)").font(.caption)
                  .foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
              Text("\(row.points) " + (row.points == 1 ? L("pt") : L("pts"))).monospacedDigit()
                .bold()
            }.accessibilityElement(children: .combine)
          }
          Text(formatHint(event.format)).font(.footnote).foregroundStyle(.secondary)
        }.card()
        Button(action: replay) {
          Label(L("Replay event"), systemImage: "arrow.counterclockwise")
        }.buttonStyle(ActionStyle(outline: true))
        if !event.played.isEmpty { history }
        if (event.format == "night" || championship) && !event.finished && event.pending == nil
          && !event.played.isEmpty
        {
          Button {
            confirmFinish = true
          } label: {
            Label(finishTitle, systemImage: "flag.checkered")
          }.buttonStyle(ActionStyle())
        }
        Button(role: .destructive) {
          confirmDelete = true
        } label: {
          Label(L("Delete event"), systemImage: "trash").frame(minHeight: 44)
        }.frame(maxWidth: .infinity)
      }.page()
    }
    .alert(L("Delete event"), isPresented: $confirmDelete) {
      Button(L("Cancel"), role: .cancel) {}
      Button(L("Delete"), role: .destructive) {
        if store.run("deleteCompetition", ["id": event.id]) != nil { removed() }
      }
    } message: {
      Text(L("Matches will stay in your history."))
    }
    .alert(
      championship
        ? L("End this championship and keep the standings?")
        : L("End this game night and keep the standings?"), isPresented: $confirmFinish
    ) {
      Button(L("Cancel"), role: .cancel) {}
      Button(finishTitle) {
        store.run(championship ? "finishChampionship" : "finishNight", ["id": event.id])
      }
    }
  }

  private var history: some View {
    let pages = (event.played.count + 9) / 10
    let index = min(page, pages - 1)
    return VStack(alignment: .leading, spacing: 8) {
      Text(L("Matches")).font(.headline)
      ForEach(event.played.reversed().dropFirst(index * 10).prefix(10)) { item in
        if let match = store.library.matches.first(where: { $0.id == item.id }) {
          Button {
            show(match)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(
                (championship ? L("Match day") : stageTitle(item.stage))
                  + (item.round.map { " " + String($0) } ?? "") + " · "
                  + item.name
              ).font(.subheadline.bold())
              Text(item.summary).font(.footnote).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(
              Rectangle())
          }.buttonStyle(.plain)
        }
      }
      if pages > 1 { Pages(index: index, count: pages) { page = $0 } }
    }.card()
  }
}

// Match the engine's calendar-day limits in the device's time zone.
private var championshipDates: ClosedRange<Date> {
  let calendar = Calendar(identifier: .gregorian)
  let first = calendar.date(from: DateComponents(year: 1970, month: 1, day: 1))!
  let end = calendar.date(from: DateComponents(year: 2200, month: 1, day: 1))!
  return first...end.addingTimeInterval(-1)
}

private func calendarDay(_ date: Date) -> Int {
  let offset = Double(TimeZone.current.secondsFromGMT(for: date))
  return Int(floor((date.timeIntervalSince1970 + offset) / 86_400))
}

private struct ChampionshipSchedule: View {
  let days: [Competition.MatchDay]
  @State private var page: Int?

  var body: some View {
    let current = days.firstIndex { $0.fixtures.contains(where: \.active) } ?? 0
    let index = min(page ?? current, days.count - 1)
    let day = days[index]
    VStack(alignment: .leading, spacing: 10) {
      Label(L("Schedule") + " · " + L("Match day") + " \(day.round)", systemImage: "calendar")
        .font(.headline)
      Text(Date(timeIntervalSince1970: Double(day.day) * 86_400), style: .date)
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .font(.subheadline)
      ForEach(day.fixtures.indices, id: \.self) { position in
        let pair = day.fixtures[position]
        let label = pair.summary ?? pair.names.joined(separator: " · ")
        Label(
          label,
          systemImage: pair.active
            ? "play.fill" : pair.summary == nil ? "circle" : "checkmark.circle.fill"
        )
        .font(.subheadline.weight(pair.active ? .bold : .regular))
        .foregroundStyle(pair.active ? Color.ocean : Color.primary)
      }
      if let bye = day.bye {
        Label(L("Sitting out") + " · " + bye, systemImage: "pause.circle")
          .font(.footnote).foregroundStyle(.secondary)
      }
      if days.count > 1 {
        Pages(index: index, count: days.count) { page = $0 }
      }
    }.card()
  }
}

private struct FixtureControls: View {
  @EnvironmentObject private var store: ScoreStore
  let event: Competition
  let next: Competition.Fixture
  let games: [Game]
  let launch: (Game) -> Void
  @State private var owned = GameCollection.read()
  @State private var voting = false
  @State private var selected = ""
  private var count: Int { next.vote?.count ?? 0 }
  private var results: [Competition.Vote.Tally] { next.vote?.results ?? [] }

  var body: some View {
    let ballot = games.filter { owned.isEmpty || owned.contains($0.id) }
    if event.format == "night" && next.vote == nil && !voting {
      GameCollection(owned: $owned)
      if ballot.isEmpty { Text(L("None of my games fit this lineup.")) }
    }
    if (voting || next.vote != nil) && count < next.ids.count {
      if ballot.isEmpty {
        Text(L("None of my games fit this lineup."))
        GameCollection(owned: $owned)
      }
      Label(L("Pass to") + " · " + next.names[count], systemImage: "person.fill")
        .font(.headline).foregroundStyle(Color.ocean)
      ChoiceMenu(
        title: L("Vote") + " \(count + 1) / \(next.ids.count)",
        choices: [Choice(id: "", name: L("Choose a game"))]
          + ballot.map { Choice(id: $0.id, name: $0.name) },
        selected: $selected)
      Button {
        submit(selected)
      } label: {
        Label(L("Confirm vote"), systemImage: "checkmark.circle.fill")
      }.buttonStyle(ActionStyle(primary: true)).disabled(!ballot.contains { $0.id == selected })
    } else {
      let leaders = results.filter { $0.count == results.first?.count }.map(\.id)
      let options = leaders.isEmpty
        ? (event.format == "night" ? ballot : games)
        : games.filter { leaders.contains($0.id) }
      if !results.isEmpty {
        Text(L("Votes")).font(.headline)
        ForEach(results) { item in
          HStack {
            Text(games.first { $0.id == item.id }?.name ?? item.id)
            Spacer()
            Text(String(item.count)).monospacedDigit().bold()
          }
        }
        if leaders.count > 1 { Text(L("Choose a tied game or start a new vote.")).font(.footnote) }
      }
      if let game = next.preferredGame(in: options, selected: selected, played: event.played.count) {
        if options.count > 1 {
          ChoiceMenu(
            title: L("Game"), choices: options.map { Choice(id: $0.id, name: $0.name) },
            selected: Binding(get: { game.id }, set: { selected = $0 }))
        }
        Button {
          launch(game)
        } label: {
          Label(L("Play") + " · " + game.name, systemImage: "play.fill")
        }.buttonStyle(ActionStyle(primary: true))
      }
    }
    if next.vote != nil || voting {
      Button {
        if count > 0 { submit("") } else { voting = false }
      } label: {
        Label(L("Clear vote"), systemImage: "arrow.counterclockwise")
      }.buttonStyle(ActionStyle(outline: true))
    } else if event.format == "night" && ballot.count > 1 {
      Button {
        voting = true
        selected = ""
      } label: {
        Label(L("Vote for the next game"), systemImage: "checklist")
      }.buttonStyle(ActionStyle(outline: true))
    }
  }

  private func submit(_ game: String) {
    var payload: [String: Any] = [
      "id": event.id, "expected": event.played.count, "count": count, "gameId": game,
    ]
    if !game.isEmpty { payload["owner"] = next.ids[count] }
    if store.run("voteNight", payload) != nil {
      voting = false
      selected = ""
    }
  }
}
