import SwiftUI

struct SelectionRows: View {
  let choices: [Choice]
  let maximum: Int
  @Binding var selected: Set<String>

  var body: some View {
    HStack {
      Text("\(selected.count) / \(maximum)").monospacedDigit()
      Spacer()
      Button {
        selected.removeAll()
      } label: { Label(L("Clear selection"), systemImage: "xmark.circle") }
        .buttonStyle(.borderless).disabled(selected.isEmpty)
    }
    ForEach(choices) { choice in
      let picked = selected.contains(choice.id)
      Button {
        if picked { selected.remove(choice.id) } else { selected.insert(choice.id) }
      } label: {
        HStack {
          Image(systemName: picked ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(Color.ocean).accessibilityHidden(true)
          Text(choice.name)
          Spacer()
        }.frame(minHeight: 44).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .disabled(!picked && selected.count >= maximum)
    }
  }
}

private struct SelectionList: View {
  @Environment(\.dismiss) private var dismiss
  let title: String
  let choices: [Choice]
  let maximum: Int
  @State var selected: Set<String>
  @State private var search = ""
  var collection = false
  let apply: ([String]) -> Void

  var body: some View {
    NavigationStack {
      List {
        if collection {
          Text(L("Leave this list empty to suggest and vote on all games."))
            .font(.subheadline).foregroundStyle(.secondary)
        }
        let query = search.libraryQuery
        let matches = choices.filter { $0.name.matchesLibraryQuery(query) }
        if choices.count > 8 { SearchBox(text: $search, hint: L("Search")) }
        if matches.isEmpty { Text(L("No results")).foregroundStyle(.secondary) }
        SelectionRows(choices: matches, maximum: maximum, selected: $selected)
      }.scrollDismissesKeyboard(.interactively)
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L("Cancel")) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button(L("Apply")) {
            apply(choices.map(\.id).filter(selected.contains))
            dismiss()
          }.disabled(!collection && (selected.isEmpty || selected.count > maximum))
        }
      }
    }
  }
}

struct FriendPicker: View {
  @EnvironmentObject private var store: ScoreStore
  let options: [Choice]
  let maximum: Int
  @Binding var ordered: [String]
  @State private var choosing: FriendGroup?
  @State private var lastGroup: String?

  var body: some View {
    let byID = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0) })
    let groups = (store.library.friendGroups ?? []).filter { group in
      group.members.contains { byID[$0] != nil }
    }
    if !groups.isEmpty {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(groups) { group in
            let count = group.members.filter { byID[$0] != nil }.count
            let selected = ordered == group.members
            Button { choosing = group } label: {
              Label(group.name + " · \(count)",
                systemImage: selected ? "checkmark.circle.fill" : "person.3")
            }
            .buttonStyle(ActionStyle(primary: selected, expand: false))
            .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }.padding(.vertical, 2)
      }.accessibilityLabel(L("Choose a group"))
      .sheet(item: $choosing) { group in
        let people = group.members.compactMap { byID[$0] }
        let present = people.map(\.id)
        let initial = present.count <= maximum && lastGroup != group.id
          ? present : present.filter(ordered.contains)
        SelectionList(
          title: L("Who is here?") + " · " + group.name, choices: people,
          maximum: min(maximum, people.count), selected: Set(initial)
        ) {
          lastGroup = group.id
          ordered = $0
        }
      }
    }
  }
}

struct GameCollection: View {
  @EnvironmentObject private var store: ScoreStore
  @Binding var owned: Set<String>
  @State private var choosing = false

  static func read() -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: "ownedGames") ?? []) }

  var body: some View {
    Button { choosing = true } label: {
      Label(L("My games") + " · " + (owned.isEmpty ? L("All games") : String(owned.count)),
        systemImage: "books.vertical")
    }.buttonStyle(ActionStyle(outline: true))
      .sheet(isPresented: $choosing) {
        let options = store.library.games.map { Choice(id: $0.id, name: $0.name) }
          .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        SelectionList(title: L("My games"), choices: options, maximum: options.count,
          selected: owned.intersection(options.map(\.id)), collection: true
        ) { ids in
          owned = Set(ids)
          UserDefaults.standard.set(ids.sorted(), forKey: "ownedGames")
        }
      }
  }
}

struct GroupsPage: View {
  @EnvironmentObject private var store: ScoreStore
  @Binding var section: PeopleSection
  let wide: Bool
  @State private var editing: String?
  @State private var name = ""
  @State private var members = [String]()
  @State private var search = ""
  @State private var deleting: FriendGroup?
  @State private var deletionRevision: UUID?

  private var groups: [FriendGroup] { store.library.friendGroups ?? [] }
  private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var duplicate: Bool {
    groups.contains { $0.id != editing && $0.name.lowercased() == clean.lowercased() }
  }

  private func edit(_ group: FriendGroup?) {
    name = group?.name ?? ""
    members = group?.members ?? []
    editing = group?.id ?? ""
  }

  private func requestDeletion(_ group: FriendGroup) {
    deletionRevision = store.editRevision
    deleting = group
  }

  private var list: some View {
    let names = Dictionary(uniqueKeysWithValues: store.library.players.map { ($0.id, $0.name) })
    let term = search.libraryQuery
    let visible = groups.filter { group in
      group.name.matchesLibraryQuery(term)
        || group.members.contains { names[$0]?.matchesLibraryQuery(term) == true }
    }
    return List {
      VStack(alignment: .leading, spacing: 16) {
        PageActionHeading(
          icon: "person.3", title: L("Friend groups"), actionTitle: L("New group"), wide: wide,
          enabled: groups.count < 128
        ) { edit(nil) }
        DirectoryTabs(section: $section)
        if groups.isEmpty {
          Text(L("Save a playing order to pick everyone at once. Deleting a group keeps its players."))
            .font(.subheadline).foregroundStyle(.secondary)
        } else {
          SearchBox(text: $search, hint: L("Group or player name"))
          if visible.isEmpty { Text(L("No results")).foregroundStyle(.secondary) }
        }
      }.directoryRow()
      ForEach(visible) { group in
        HStack {
          Button {
            edit(group)
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              Label(group.name, systemImage: "person.3").font(.headline)
              Text(group.members.compactMap { names[$0] }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading).frame(
              maxWidth: .infinity, minHeight: 44, alignment: .leading
            )
            .contentShape(Rectangle())
          }.accessibilityLabel(L("Edit group") + " · " + group.name)
          Button {
            requestDeletion(group)
          } label: {
            Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
          }.foregroundStyle(Color.negative).accessibilityLabel(
            L("Delete group") + " · " + group.name)
        }.buttonStyle(.plain).card(12).directoryRow()
          .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
              requestDeletion(group)
            } label: {
              Label(L("Delete group"), systemImage: "trash")
            }
          }
      }
    }.directoryList()
      .alert(
        L("Delete group"),
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { group in
        Button(L("Cancel"), role: .cancel) {}
        Button(L("Delete"), role: .destructive) {
          store.run("deleteGroup", ["id": group.id], at: deletionRevision)
        }
      } message: {
        Text($0.name)
      }
  }

  private func form(_ id: String) -> some View {
    List {
      TextField(L("Group name"), text: $name).fieldBox()
      if duplicate { Text(L("This name is taken.")).foregroundStyle(Color.negative) }
      OrderedRoster(
        options: store.library.players.map { Choice(id: $0.id, name: $0.name) },
        ordered: $members, maximum: 16, useGroups: false)
    }.listStyle(.plain).environment(\.editMode, .constant(.active))
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom) {
        Button {
          if store.run("friendGroup", ["id": id, "members": members, "name": clean]) != nil {
            editing = nil
          }
        } label: {
          Label(L("Save"), systemImage: "checkmark")
        }.buttonStyle(ActionStyle(primary: true))
          .disabled(members.isEmpty || clean.isEmpty || clean.utf16.count > 60 || duplicate)
          .padding().background(.regularMaterial)
      }
  }

  var body: some View {
    list.sheet(
      isPresented: Binding(
        get: { editing != nil }, set: { if !$0 { editing = nil } })
    ) {
      if let editing {
        NavigationStack {
          form(editing)
            .navigationTitle(editing.isEmpty ? L("New group") : L("Edit group"))
            .navigationBarTitleDisplayMode(.inline).toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button {
                  self.editing = nil
                } label: {
                  Label(L("Close"), systemImage: "xmark")
                }
              }
            }
        }.editor(store)
      }
    }
  }
}

struct TablesButton: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var visible = false
  var table: String?
  var compact = false

  var body: some View {
    let count = store.library.playTables?.count ?? 0
    Group {
      if let table {
        Button {
          visible = true
        } label: {
          Label(L("Game tables") + " · " + table, systemImage: "square.grid.2x2")
        }.buttonStyle(ActionStyle(outline: true))
      } else {
        Shortcut(
          title: L("Game tables") + (count > 0 ? " · \(count)" : ""),
          icon: "square.grid.2x2", caption: compact ? L("Tables") + (count > 0 ? " · \(count)" : "") : nil
        ) { visible = true }
      }
    }
    .sheet(isPresented: $visible) { TablesDashboard().editor(store) }
  }
}

private struct TablesDashboard: View {
  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var creating = false
  @State private var game: Game?
  @State private var gameSearch = ""
  @State private var closing: PlayTable?
  private var tables: [PlayTable] { store.library.playTables ?? [] }
  private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var duplicate: Bool { tables.contains { $0.name.lowercased() == clean.lowercased() } }

  private func card(_ table: PlayTable, _ record: MatchRecord) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(table.name).font(.headline)
        Spacer()
        StatusBadge(status: record.status)
      }
      Label(record.name, systemImage: "gamecontroller").font(.subheadline.bold())
      Text(record.participants).font(.subheadline).foregroundStyle(.secondary)
      Text(record.summary).font(.headline).monospacedDigit()
      if let deadline = record.liveDeadline {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let seconds = Int(ceil(Double(deadline) / 1000 - context.date.timeIntervalSince1970))
          Label(seconds > 0 ? "\(seconds) s" : L("Time is up"), systemImage: "timer")
            .monospacedDigit().foregroundStyle(Color.ocean)
        }
      }
      HStack {
        Button {
          store.show(record)
          if store.openMatch == record.id { dismiss() }
        } label: {
          Label(L("Open match"), systemImage: "arrow.right.circle")
        }.buttonStyle(ActionStyle(primary: true))
        Button {
          closing = table
        } label: {
          Label(L("Free up table"), systemImage: "rectangle.portrait.and.arrow.right")
            .labelStyle(.iconOnly).frame(width: 44, height: 44)
        }.buttonStyle(.borderless)
      }
    }.card()
  }

  private var dashboard: some View {
    let busy = Set(tables.flatMap(\.members))
    let available = store.library.players.filter { !busy.contains($0.id) }
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Button {
          name = ""
          creating = true
        } label: {
          Label(L("Open a table"), systemImage: "plus")
        }
        .buttonStyle(ActionStyle(primary: true)).disabled(tables.count >= 16)
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 290), spacing: 12, alignment: .top)], spacing: 12
        ) {
          ForEach(tables) { table in
            if let record = store.library.matches.first(where: { $0.id == table.id }) {
              card(table, record)
            }
          }
        }
        Text(L("Available players") + " · \(available.count)").font(.headline)
        Text(available.map(\.name).joined(separator: " · ")).font(.subheadline)
        Text(
          L(
            "Players at another table are already seated. Freeing a table pauses its match and keeps the scores."
          )
        )
        .font(.footnote).foregroundStyle(.secondary)
      }.page()
    }
    .alert(
      L("Free up table"),
      isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
      presenting: closing
    ) { row in
      Button(L("Cancel"), role: .cancel) {}
      Button(L("Free up table")) { store.closeTable(row.id, board: board) }
    } message: { row in
      Text(row.name + " · " + L("Matches will stay in your history."))
    }
  }

  var body: some View {
    if let game {
      GameSetup(game: game, tableName: clean) { self.game = nil }
    } else {
      NavigationStack {
        Group {
          if creating {
            List {
              TextField(L("Table name"), text: $name).fieldBox()
              if duplicate { Text(L("This name is taken.")).foregroundStyle(Color.negative) }
              Section(L("Choose a game")) {
                SearchBox(text: $gameSearch, hint: L("Search"))
                let term = gameSearch.libraryQuery
                let games = store.library.games.filter { $0.name.matchesLibraryQuery(term) }.sorted {
                  $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                if games.isEmpty { Text(L("No games found")).foregroundStyle(.secondary) }
                ForEach(games) { item in
                  Button {
                    game = item
                  } label: {
                    HStack {
                      GameIcon(id: item.id, size: 34)
                      Text(item.name)
                    }.frame(minHeight: 44)
                  }.disabled(duplicate || clean.isEmpty || clean.utf16.count > 60)
                }
              }
            }.listStyle(.plain).scrollDismissesKeyboard(.interactively)
          } else {
            dashboard
          }
        }.navigationTitle(creating ? L("Open a table") : L("Game tables"))
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button {
                if creating { creating = false } else { dismiss() }
              } label: {
                Label(L("Close"), systemImage: creating ? "chevron.left" : "xmark")
              }
            }
          }
      }
    }
  }
}
