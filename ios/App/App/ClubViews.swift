import SwiftUI

struct FriendPicker: View {
  @EnvironmentObject private var store: ScoreStore
  let options: [Choice]
  let maximum: Int
  @Binding var ordered: [String]

  var body: some View {
    let ids = Set(options.map(\.id))
    let groups = (store.library.friendGroups ?? []).filter {
      $0.members.count <= maximum && $0.members.allSatisfy(ids.contains)
    }
    if !groups.isEmpty {
      Menu {
        ForEach(groups) { group in
          Button(group.name + " · \(group.members.count)") { ordered = group.members }
        }
      } label: {
        Label(L("Choose a group"), systemImage: "person.3").frame(minHeight: 44)
      }.buttonStyle(.borderless)
    }
  }
}

struct FriendGroupsButton: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var visible = false

  var body: some View {
    Button {
      visible = true
    } label: {
      Label(L("Friend groups"), systemImage: "person.3")
    }.buttonStyle(ActionStyle(outline: true))
      .sheet(isPresented: $visible) { GroupsPage().editor(store) }
  }
}

private struct GroupsPage: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @State private var editing: String?
  @State private var name = ""
  @State private var members = [String]()
  @State private var deleting: FriendGroup?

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

  private var list: some View {
    let names = Dictionary(uniqueKeysWithValues: store.library.players.map { ($0.id, $0.name) })
    return List {
      Text(L("Save a playing order to pick everyone at once. Deleting a group keeps its players."))
        .font(.subheadline).foregroundStyle(.secondary)
      Button {
        edit(nil)
      } label: {
        Label(L("New group"), systemImage: "plus")
      }.buttonStyle(ActionStyle(primary: true)).disabled(groups.count >= 128)
      ForEach(groups) { group in
        HStack {
          Button {
            edit(group)
          } label: {
            VStack(alignment: .leading, spacing: 5) {
              Label(group.name, systemImage: "pencil").font(.headline)
              Text(group.members.compactMap { names[$0] }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          }.buttonStyle(.plain)
          Button(role: .destructive) {
            deleting = group
          } label: {
            Label(L("Delete group"), systemImage: "trash").labelStyle(.iconOnly)
              .frame(width: 44, height: 44)
          }.buttonStyle(.borderless)
        }
      }
    }.listStyle(.plain)
      .alert(
        L("Delete group"),
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { group in
        Button(L("Cancel"), role: .cancel) {}
        Button(L("Delete"), role: .destructive) { store.run("deleteGroup", ["id": group.id]) }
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
    NavigationStack {
      Group {
        if let editing { form(editing) } else { list }
      }.navigationTitle(
        editing == nil ? L("Friend groups") : editing == "" ? L("New group") : L("Edit group")
      )
      .navigationBarTitleDisplayMode(.inline).toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            if editing != nil { editing = nil } else { dismiss() }
          } label: {
            Label(L("Close"), systemImage: "xmark")
          }
        }
      }
    }
  }
}

struct TablesButton: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var visible = false
  var table: String?

  var body: some View {
    let count = store.library.playTables?.count ?? 0
    Button {
      visible = true
    } label: {
      Label(
        L("Game tables") + (table.map { " · " + $0 } ?? (count > 0 ? " · \(count)" : "")),
        systemImage: "square.grid.2x2")
    }.buttonStyle(ActionStyle(outline: true))
      .sheet(isPresented: $visible) { TablesDashboard().editor(store) }
  }
}

private struct TablesDashboard: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var creating = false
  @State private var game: Game?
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
      Button(L("Free up table")) { store.run("closeTable", ["id": row.id]) }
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
                ForEach(
                  store.library.games.sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                  }
                ) { item in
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
