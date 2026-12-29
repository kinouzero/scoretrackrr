import SwiftUI

struct CompetitionButton: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var visible = false
  var event: Competition?

  var body: some View {
    Button {
      visible = true
    } label: {
      Label(
        event.map { L("Standings") + " · " + $0.name } ?? L("Game nights & tournaments"),
        systemImage: "trophy")
    }.buttonStyle(ActionStyle(primary: event != nil, outline: event == nil))
      .sheet(isPresented: $visible) { CompetitionBrowser(selected: event?.id ?? "").editor(store) }
  }
}

private func stageTitle(_ stage: String) -> String {
  switch stage {
  case "night": return L("Game night")
  case "league": return L("League")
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

private struct CompetitionBrowser: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @State var selected = ""
  @State private var creating = false
  @State private var setup: Game?
  private var events: [Competition] { store.library.competitions ?? [] }
  private var event: Competition? { events.first { $0.id == selected } }

  var body: some View {
    if let setup, let event {
      GameSetup(game: setup, event: event) { self.setup = nil }
    } else {
      NavigationStack {
        Group {
          if creating {
            NewCompetition { id in
              selected = id
              creating = false
            }
          } else if let event {
            CompetitionDetail(
              event: event, launch: { setup = $0 },
              show: { record in
                store.show(record)
                if store.openMatch == record.id { dismiss() }
              }, removed: { selected = "" }
            ).id(event.id)
          } else {
            List {
              Button {
                creating = true
              } label: {
                Label(L("New event"), systemImage: "plus")
              }.buttonStyle(ActionStyle(primary: true))
              ForEach(events) { entry in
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
            }.listStyle(.plain)
          }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(creating ? L("New event") : event?.name ?? L("Game nights & tournaments"))
        .toolbar {
          if creating || event != nil {
            ToolbarItem(placement: .cancellationAction) {
              Button {
                selected = ""
                creating = false
              } label: {
                Label(L("Back"), systemImage: "chevron.left")
              }
            }
          }
          ToolbarItem(placement: .confirmationAction) {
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

private struct NewCompetition: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var format = "night"
  @State private var name = ""
  @State private var teams = false
  @State private var members: [String] = []
  @State private var game = ""
  let created: (String) -> Void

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
    let melee = format == "melee"
    let count = melee ? max(2, members.count / 2) : 2
    let games = store.library.games.filter {
      $0.min <= count && $0.max >= count
        && (teams || melee ? $0.teams != "none" : $0.teams != "only")
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    let choice = games.first { $0.id == game } ?? games.first
    let teamIssue = teamIssue(for: choice)
    let minimum = ["groups", "swiss", "melee"].contains(format) ? 4 : 2
    List {
      VStack(alignment: .leading, spacing: 12) {
        TextField(
          L("Name"), text: Binding(get: { name }, set: { if $0.utf16.count <= 60 { name = $0 } })
        ).fieldBox()
        ChoiceMenu(
          title: L("Event format"),
          choices: ["night", "league", "groups", "knockout", "swiss", "melee"].map {
            Choice(id: $0, name: stageTitle($0))
          }, selected: $format
        ).onChange(of: format) { value in
          if value == "melee" && teams {
            teams = false
            members = []
            game = ""
          }
        }
        Text(formatHint(format)).font(.footnote).foregroundStyle(.secondary)
        if !melee {
          PeopleTabs(teams: $teams).onChange(of: teams) { _ in
            members = []
            game = ""
          }
        }
        if format != "night" {
          ChoiceMenu(
            title: L("Game"), choices: games.map { Choice(id: $0.id, name: $0.name) },
            selected: Binding(get: { choice?.id ?? "" }, set: { game = $0 }))
        }
        if members.count < minimum {
          Text(minimum == 4 ? L("At least four participants") : L("At least two participants"))
            .font(.footnote).foregroundStyle(.secondary)
        }
      }.listRowSeparator(.hidden)
      OrderedRoster(options: options, ordered: $members, maximum: 16, teams: teams)
    }
    .environment(\.editMode, .constant(.active))
    .listStyle(.plain).scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom) {
      VStack {
        if let teamIssue { Text(teamIssue).font(.footnote).foregroundStyle(Color.negative) }
        Button {
          let reply = store.run(
            "competition",
            [
              "name": name, "format": format,
              "gameId": format == "night" ? "" : choice?.id ?? "", "teams": teams,
              "members": members,
            ])
          if let id = reply?.savedId { created(id) }
        } label: {
          Label(L("Save"), systemImage: "checkmark")
        }
        .buttonStyle(ActionStyle(primary: true))
        .disabled(
          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || members.count < minimum
            || teamIssue != nil || (format != "night" && choice == nil))
      }.padding().background(.regularMaterial)
    }
  }
}

private struct CompetitionDetail: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var selected = ""
  @State private var confirmDelete = false
  @State private var confirmFinish = false
  @State private var page = 0
  let event: Competition
  let launch: (Game) -> Void
  let show: (MatchRecord) -> Void
  let removed: () -> Void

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
      let game = games.first { $0.id == selected } ?? games.first
      let available = Set(
        event.teams && next.pairs == nil
          ? store.library.teams.map(\.id) : store.library.players.map(\.id))
      VStack(alignment: .leading, spacing: 12) {
        Text(L("Next match") + " · " + stageTitle(next.stage)).font(.headline)
        if let round = next.round {
          Text(L("Round") + " \(round)").font(.subheadline.bold())
        }
        if let bye = next.bye { Label(L("Sitting out") + " · " + bye, systemImage: "pause.circle") }
        Text(next.names.joined(separator: " · ")).font(.subheadline)
        if let game, next.ids.allSatisfy(available.contains) {
          if games.count > 1 {
            ChoiceMenu(
              title: L("Game"), choices: games.map { Choice(id: $0.id, name: $0.name) },
              selected: Binding(get: { game.id }, set: { selected = $0 }))
          }
          Button {
            launch(game)
          } label: {
            Label(L("Play") + " · " + game.name, systemImage: "play.fill")
          }.buttonStyle(ActionStyle(primary: true))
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
        if !event.played.isEmpty { history }
        if event.format == "night" && !event.finished && event.pending == nil
          && !event.played.isEmpty
        {
          Button {
            confirmFinish = true
          } label: {
            Label(L("Finish game night"), systemImage: "flag.checkered")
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
    .alert(L("End this game night and keep the standings?"), isPresented: $confirmFinish) {
      Button(L("Cancel"), role: .cancel) {}
      Button(L("Finish game night")) { store.run("finishNight", ["id": event.id]) }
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
                stageTitle(item.stage) + (item.round.map { " " + String($0) } ?? "") + " · "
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
