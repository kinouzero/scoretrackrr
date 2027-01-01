import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct Avatar: View {
  let name: String
  let photo: String?
  var size: CGFloat = 42
  var avatar: String?
  var color: String?
  @State private var displayed: (payload: String, image: CGImage)?

  var body: some View {
    Group {
      if let displayed, displayed.payload == photo {
        Image(decorative: displayed.image, scale: 1).resizable().scaledToFill()
      } else if let icon = badges[avatar ?? ""] {
        Image(systemName: icon).font(.system(size: size * 0.45)).foregroundStyle(Color.ink)
      } else {
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first)
        Text(initials.isEmpty ? "?" : String(initials).uppercased())
          .font(.system(size: size * 0.35, weight: .bold, design: .rounded))
          .foregroundStyle(Color.ink)
      }
    }
    .frame(width: size, height: size)
    .background(Color.mist).clipShape(Circle())
    .overlay(Circle().stroke(color.map { Color(hex: $0) } ?? .ocean, lineWidth: 2))
    .accessibilityHidden(true)
    .task(id: photo) {
      guard let photo, !photo.isEmpty else {
        displayed = nil
        return
      }
      guard displayed?.payload != photo else { return }
      let image = await ProfilePhoto.displayed(photo)
      if !Task.isCancelled { displayed = image.map { (photo, $0) } }
    }
  }
}

private enum Editing: Identifiable {
  case person(Player?)
  case team(Team?, [String])
  var id: String {
    switch self {
    case .person(let person): return person?.id ?? "newPlayer"
    case .team(let team, _): return team?.id ?? "newTeam"
    }
  }
}

private let swatches: [(hex: String, name: String)] = [
  ("#2563eb", "Blue"), ("#ea580c", "Orange"), ("#059669", "Green"),
  ("#7c3aed", "Purple"), ("#db2777", "Pink"), ("#0891b2", "Cyan"),
  ("#e52525", "Red"),
]
private let badges = [
  "sun": "sun.max", "moon": "moon", "star": "star", "leaf": "leaf", "dice": "die.face.5",
  "flag": "flag",
]

private struct Palette: View {
  @Binding var selected: String
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(L("Color")).font(.footnote.bold())
      TagFlow(gap: 2) {
        ForEach(swatches.indices, id: \.self) { i in
          let (hex, name) = swatches[i]
          Button {
            selected = hex
          } label: {
            Circle().fill(Color(hex: hex)).frame(width: 32, height: 32)
              .overlay {
                if selected == hex {
                  Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(.white)
                }
              }
              .frame(width: 44, height: 44)
          }.buttonStyle(.plain)
            .accessibilityLabel(L(name))
            .accessibilityAddTraits(selected == hex ? .isSelected : [])
        }
      }
      CustomColorPicker(hex: selected) { selected = $0 }
    }
  }
}

extension View {
  func directoryRow() -> some View {
    listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
      .listRowBackground(Color.clear).listRowSeparator(.hidden)
  }

  func directoryList() -> some View {
    listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.interactively)
  }
}

enum PeopleSection {
  case players, teams, groups
}

struct DirectoryTabs: View {
  @Binding var section: PeopleSection

  var body: some View {
    Picker(L("Players") + " / " + L("Teams") + " / " + L("Friend groups"), selection: $section) {
      Text(L("Players")).tag(PeopleSection.players)
      Text(L("Teams")).tag(PeopleSection.teams)
      Text(L("Groups")).accessibilityLabel(L("Friend groups")).tag(PeopleSection.groups)
    }
    .pickerStyle(.segmented).controlSize(.large).frame(maxWidth: 520)
  }
}

private func matchingPlayers(_ players: [Player], query: String) -> [Player] {
  players.filter {
    $0.name.matchesLibraryQuery(query) || ($0.email?.matchesLibraryQuery(query) ?? false)
  }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}

struct PeopleScreen: View {
  private struct Deletion {
    let ids: [String]
    let team: Bool
    let revision: UUID
    let summary: String
  }

  @EnvironmentObject private var store: ScoreStore
  @State private var section = PeopleSection.players
  private var teams: Bool { section == .teams }
  @State private var editing: Editing?
  @State private var selection = [String]()
  @State private var selectionRevision: UUID?
  private var selecting: Bool { selectionRevision != nil }
  @State private var merging = false
  @State private var deleting: Deletion?
  @State private var playerSearch = ""
  @FocusState private var searching: Bool
  @State private var teamSearch = ""
  @State private var draw = false
  @Environment(\.dynamicTypeSize) private var textSize

  private func confirmDeletion(_ deletion: Deletion) {
    searching = false
    deleting = deletion
  }

  private func header(_ wide: Bool) -> some View {
    let searchLayout =
      textSize.isAccessibilitySize || (teams && !wide)
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 8))
    return VStack(alignment: .leading, spacing: 16) {
      if !selecting && (wide || !searching) {
        PageActionHeading(
          icon: teams ? "person.3" : Area.players.symbol, title: teams ? L("Teams") : L("Players"),
          actionTitle: teams ? L("Create team") : L("Add player"), wide: wide,
          enabled: !teams || !store.library.players.isEmpty
        ) {
          editing = teams ? .team(nil, []) : .person(nil)
        }
      }
      DirectoryTabs(section: $section)
      VStack(alignment: .leading, spacing: 7) {
        Text(teams ? L("Search teams") : L("Search players")).font(.footnote.bold())
        searchLayout {
          SearchBox(
            text: teams ? $teamSearch : $playerSearch,
            hint: teams ? L("Team or player name") : L("Name or email")
          )
          .focused($searching).onSubmit { searching = false }
          if teams {
            if (wide || !searching) && store.library.players.count >= 2 {
              drawButton
            }
          } else if !store.library.players.isEmpty {
            Button {
              if selecting { finishSelection() } else { selectionRevision = store.editRevision }
            } label: {
              Image(systemName: selecting ? "checkmark" : "checklist")
                .font(.body.bold()).frame(width: 46, height: 46)
                .foregroundStyle(selecting ? Color.onOcean : Color.ocean)
                .contentShape(Circle())
                .controlSurface(in: Circle(), tint: selecting ? Color.ocean : nil,
                  fill: selecting ? Color.ocean : .paper, interactive: true)
            }.buttonStyle(.plain)
              .accessibilityLabel(selecting ? L("Done") : L("Select"))
          }
        }
      }
      if let selectionRevision {
        HStack {
          Text(String(format: L("Selection · %d"), selection.count)).font(.subheadline.bold())
          Spacer()
          if !selection.isEmpty {
            Button { selection.removeAll() } label: {
              Label(L("Clear selection"), systemImage: "xmark.circle").frame(minHeight: 44)
            }.font(.subheadline.bold()).buttonStyle(.borderless)
          }
        }
        TagFlow {
          Button {
            editing = .team(nil, selection)
          } label: {
            Label(L("Create team"), systemImage: "person.2.badge.plus")
          }.disabled(!(1...32).contains(selection.count))
          if selection.count == 2 {
            Button {
              merging = true
            } label: {
              Label(L("Merge"), systemImage: "arrow.triangle.merge")
            }
          }
          if (2...256).contains(selection.count) { drawButton }
          Button {
            confirmDeletion(
              Deletion(
                ids: selection, team: false, revision: selectionRevision,
                summary: L("Players") + " · " + String(selection.count)))
          } label: {
            Label(L("Delete selection"), systemImage: "trash").foregroundStyle(Color.negative)
          }.disabled(selection.isEmpty)
        }.buttonStyle(ActionStyle(expand: false, outline: true))
      }
    }
  }

  private var drawButton: some View {
    Button {
      draw = true
    } label: {
      Label(L("Draw random teams"), systemImage: "shuffle")
    }.buttonStyle(ActionStyle(expand: false, outline: true))
  }

  private func row(
    id: String, name: String, detail: String?, avatar: Avatar, stats: Statistic?,
    members: [String] = [], edit: @escaping () -> Void
  ) -> some View {
    let deletion = Deletion(ids: [id], team: teams, revision: store.editRevision, summary: name)
    let editLabel = (teams ? L("Edit team") : L("Edit player")) + " · " + name
    let deleteLabel = L("Delete") + " · " + name
    let owner = !teams && store.primaryPlayerID == id
    let record =
      L("Matches") + " · " + String(stats?.played ?? 0)
      + "   " + L("Wins") + " · " + String(stats?.wins ?? 0)
    return HStack(spacing: 4) {
      Button {
        if !selecting {
          edit()
        } else if selection.contains(id) {
          selection.removeAll { $0 == id }
        } else {
          selection.append(id)
        }
      } label: {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 10) {
            if selecting {
              Image(systemName: selection.contains(id) ? "checkmark.square.fill" : "square")
                .foregroundStyle(Color.ocean)
            }
            avatar
            VStack(alignment: .leading, spacing: 4) {
              TagFlow {
                Text(name).font(.subheadline.bold()).lineLimit(3)
                if owner {
                  Text(L("Me")).font(.caption.bold()).foregroundStyle(Color.ocean)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.ocean.opacity(0.13), in: Capsule())
                }
              }
              if let detail { Text(detail).font(.caption).foregroundStyle(Color.muted) }
              Text(record).font(.caption).monospacedDigit().foregroundStyle(Color.muted)
            }
          }
          if !members.isEmpty { TagList(tags: members) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
      }
      .accessibilityLabel(selecting ? name : editLabel)
      .accessibilityValue(
        [owner ? L("Primary profile") : nil, detail, record, members.joined(separator: ", ")]
          .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
      )
      .accessibilityAddTraits(selection.contains(id) ? .isSelected : [])
      if !selecting {
        Button {
          confirmDeletion(deletion)
        } label: {
          Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Color.negative).accessibilityLabel(deleteLabel)
      }
    }
    .buttonStyle(.plain).card(12)
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      if !selecting {
        Button(role: .destructive) {
          confirmDeletion(deletion)
        } label: {
          Label(L("Delete"), systemImage: "trash")
        }.accessibilityLabel(deleteLabel)
      }
    }
  }

  @ViewBuilder
  private var directory: some View {
    let query = (teams ? teamSearch : playerSearch).libraryQuery
    let members = teams ? [] : matchingPlayers(store.library.players, query: query)
    let names =
      teams
      ? Dictionary(
        store.library.players.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
      : [:]
    let teamList =
      !teams
      ? []
      : store.library.teams.filter { team in
        team.name.matchesLibraryQuery(query)
          || team.members.contains { names[$0]?.matchesLibraryQuery(query) == true }
      }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    let count = teams ? teamList.count : members.count
    let stats = Dictionary(
      (teams ? store.library.teamStats : store.library.stats).map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first })
    if !query.isEmpty && count > 0 {
      Text(String(format: L("%d shown"), count)).font(.caption).foregroundStyle(Color.muted)
    }
    if count == 0 {
      if teams {
        EmptyCard(
          icon: "person.3",
          title: store.library.teams.isEmpty
            ? L("Add a team to get started.") : L("No teams found"))
      } else {
        EmptyCard(
          icon: "person",
          title: store.library.players.isEmpty
            ? L("Add a player to get started.") : L("No players found"))
      }
      if !query.isEmpty {
        resetFiltersButton {
          searching = false
          if teams { teamSearch = "" } else { playerSearch = "" }
        }
      }
    }
    if teams {
      ForEach(teamList) { team in
        row(
          id: team.id, name: team.name,
          detail: String(format: L(team.members.count == 1 ? "%d member" : "%d members"), team.members.count),
          avatar: Avatar(name: team.name, photo: nil, avatar: "flag", color: team.color),
          stats: stats[team.id], members: team.members.compactMap { names[$0] }
        ) {
          editing = .team(team, team.members)
        }
      }
    } else {
      ForEach(members) { player in
        row(
          id: player.id, name: player.name, detail: nil,
          avatar: Avatar(
            name: player.name, photo: player.photo, avatar: player.avatar, color: player.color),
          stats: stats[player.id]
        ) {
          editing = .person(player)
        }
      }
    }
  }

  private func finishSelection() {
    selectionRevision = nil
    selection.removeAll()
  }

  var body: some View {
    GeometryReader { geo in
      let wide = PageLayout.wide(geo.size.width, textSize)
      Group {
        if section == .groups {
          GroupsPage(section: $section, wide: wide)
        } else {
          List {
            Group {
              header(wide)
              directory
            }.directoryRow()
          }.directoryList()
        }
      }
      .frame(maxWidth: 900).frame(maxWidth: .infinity)
    }
    .onChange(of: section) { _ in
      searching = false
      deleting = nil
      finishSelection()
    }
    .onChange(of: store.editRevision) { _ in
      if let revision = deleting?.revision ?? selectionRevision, !store.validateSelection(revision)
      {
        deleting = nil
        finishSelection()
      }
    }
    .alert(
      L("Delete permanently?"),
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      presenting: deleting
    ) { deletion in
      Button(L("Cancel"), role: .cancel) {}
      Button(L("Delete"), role: .destructive) {
        deleting = nil
        if deletion.team, let id = deletion.ids.first {
          store.run("deleteTeam", ["id": id], at: deletion.revision)
        } else if store.run("deletePlayers", ["members": deletion.ids], at: deletion.revision)
          != nil
        {
          finishSelection()
        }
      }
    } message: { deletion in
      Text(deletion.summary)
    }
    .sheet(isPresented: $merging) {
      MergePlayers(ids: selection) { finishSelection() }.editor(store)
    }
    .sheet(item: $editing) { target in
      Group {
        switch target {
        case .person(let person):
          PlayerEditor(player: person) { _ in
            if person == nil { playerSearch = "" }
          }
        case .team(let team, let members):
          TeamEditor(team: team, members: members) { _ in
            finishSelection()
            section = .teams
            if team == nil { teamSearch = "" }
          }
        }
      }.editor(store)
    }
    .sheet(isPresented: $draw) {
      TeamDraw(selected: teams ? [] : Set(selection)) {
        finishSelection()
        section = .teams
        teamSearch = ""
      }.editor(store)
    }
  }
}

private struct TeamDraw: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State var selected: Set<String>
  let saved: () -> Void
  @State private var search = ""
  @State private var ordered: [Player] = []
  @State private var requestedTeams = 2
  @State private var initialHue = Double.random(in: 0..<1)
  @State private var names: [String] = []
  @State private var contentSize = CGSize(width: 350, height: 270)
  @FocusState private var editingTeam: Int?

  private var choosing: Bool { ordered.isEmpty }
  private var maximumPlayers: Int { min(256, store.library.players.count) }
  private var teamRange: ClosedRange<Int> {
    max(2, (selected.count + 31) / 32)...max(2, min(selected.count, 32))
  }
  private var count: Int {
    min(teamRange.upperBound, max(teamRange.lowerBound, requestedTeams))
  }
  private var columns: [GridItem] {
    let capacity = textSize > .large ? 1 : max(1, Int((contentSize.width + 10) / (156 + 10)))
    let total = choosing ? maximumPlayers : count
    return Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
                 count: max(1, min(capacity, total)))
  }
  private var detents: Set<PresentationDetent> {
    // Keep room for navigation, page padding and the fixed actions on each step.
    let height = contentSize.height + (choosing ? 220 : 178)
    guard textSize <= .large, height < 670 else { return [.large] }
    return [.height(max(330, height)), .large]
  }

  private func members(_ index: Int) -> [Player] {
    stride(from: index, to: ordered.count, by: count).map { ordered[$0] }
  }

  private func draw() {
    let participants = store.library.players.filter { selected.contains($0.id) }
    guard participants.count == selected.count, (2...256).contains(participants.count) else { return }
    if names.count < count {
      names += (names.count..<count).map { L("Team") + " \($0 + 1 + store.library.teams.count)" }
    }
    search = ""
    ordered = participants.shuffled()
  }

  private func save() {
    let groups: [[String: Any]] = (0..<count).map { i in
      [
        "name": names[i], "members": members(i).map(\.id),
        "color": RGBColor.profile(hue: initialHue, index: i),
      ]
    }
    if store.run("createTeams", ["groups": groups]) != nil {
      saved()
      dismiss()
    }
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if choosing { picker } else { preview }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
          // Filtering should not move the search field while the user is typing.
          contentSize = CGSize(width: size.width, height: search.isEmpty ? size.height : contentSize.height)
        }
        .page()
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Color.canvas)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        actions.padding(.horizontal, 14).padding(.vertical, 10).background(.regularMaterial)
      }
      .navigationTitle(choosing ? L("Who is here?") : L("Teams"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if !choosing {
          ToolbarItem(placement: .navigationBarLeading) {
            Button { ordered.removeAll() } label: {
              Label(L("Change participants"), systemImage: "chevron.backward")
            }.labelStyle(.iconOnly)
          }
        }
        ToolbarItem(placement: .navigationBarTrailing) {
          Button { dismiss() } label: { Label(L("Cancel"), systemImage: "xmark") }
            .labelStyle(.iconOnly)
        }
      }
    }
    .presentationDetents(detents)
    .presentationDragIndicator(.visible)
  }

  @ViewBuilder private var picker: some View {
    let players = matchingPlayers(store.library.players, query: search.libraryQuery)
    SearchBox(text: $search, hint: L("Name or email"))
    TitleWithDetail(title: L("Players") + " · \(selected.count)/\(maximumPlayers)", font: .headline) {
      Button {
        selected.removeAll()
      } label: {
        Label(L("Clear selection"), systemImage: "xmark.circle")
          .font(.footnote.weight(.semibold)).frame(minHeight: 44)
      }.disabled(selected.isEmpty)
    }
    if players.isEmpty {
      EmptyCard(icon: "person", title: L("No players found"))
    }
    LazyVGrid(columns: columns, spacing: 10) {
      ForEach(players) { player in
        let picked = selected.contains(player.id)
        Button {
          store.selectionFeedback()
          if picked { selected.remove(player.id) } else { selected.insert(player.id) }
        } label: {
          HStack(spacing: 8) {
            playerLabel(player)
            Image(systemName: picked ? "checkmark.circle.fill" : "circle")
              .foregroundStyle(picked ? Color.ocean : Color.muted)
              .accessibilityHidden(true)
          }
          .frame(minHeight: 36)
          .matchBox(picked ? Color.selected : Color.paper, edge: picked ? Color.ocean : Color.edge, padding: 11)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
        .disabled(!picked && selected.count >= maximumPlayers)
      }
    }
  }

  private func playerLabel(_ player: Player) -> some View {
    HStack(spacing: 9) {
      Avatar(name: player.name, photo: player.photo, size: 31, avatar: player.avatar, color: player.color)
      Text(player.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var preview: some View {
    LazyVGrid(columns: columns, spacing: 10) {
      ForEach(0..<count, id: \.self) { i in
        let color = Color(hex: RGBColor.profile(hue: initialHue, index: i))
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 7) {
            Image(systemName: "flag.fill").foregroundStyle(color).accessibilityHidden(true)
            TextField(L("Team name"), text: $names[i]).font(.headline)
              .focused($editingTeam, equals: i).submitLabel(.done).frame(minHeight: 44)
            Button { editingTeam = i } label: {
              Image(systemName: "pencil").foregroundStyle(Color.muted)
                .frame(width: 32, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(L("Edit team") + " · " + names[i])
          }
          Divider()
          ForEach(members(i)) { player in playerLabel(player) }
        }.padding(.bottom, 5).card(13)
      }
    }
  }

  @ViewBuilder private var actions: some View {
    if choosing {
      VStack(spacing: 10) {
        if selected.count < 2 {
          Text(L("At least two participants")).font(.footnote).foregroundStyle(Color.muted)
        } else {
          Stepper(value: Binding(get: { count }, set: { requestedTeams = $0 }), in: teamRange) {
            Text(L("Number of teams") + " · \(count)").font(.subheadline.bold()).monospacedDigit()
          }.disabled(teamRange.lowerBound == teamRange.upperBound)
        }
        Button(action: draw) {
          Label(L("Draw teams"), systemImage: "shuffle")
        }.buttonStyle(ActionStyle(primary: true))
          .disabled(selected.count < 2 || selected.count > maximumPlayers)
      }
    } else {
      let layout = textSize > .large ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
      layout {
        Button {
          withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { ordered.shuffle() }
        } label: {
          Label(L("Shuffle"), systemImage: "shuffle")
        }.buttonStyle(ActionStyle(expand: textSize > .large, outline: true))
        Button(action: save) {
          Label(L("Create teams"), systemImage: "checkmark")
        }.buttonStyle(ActionStyle(primary: true))
          .disabled(names.prefix(count).contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
      }.groupedControls()
    }
  }
}

struct PlayerEditor: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let player: Player?
  @State private var name: String
  @State private var email: String
  @FocusState private var emailFocused: Bool
  @Environment(\.verticalSizeClass) private var verticalSize
  @State private var primaryChoice: Bool?
  @StateObject private var picture: ProfilePicture
  @State private var color: String
  @State private var picker = false
  @State private var camera = false
  @State private var requestingCamera = false
  let onSave: (String?) -> Void

  init(player: Player? = nil, onSave: @escaping (String?) -> Void = { _ in }) {
    self.player = player
    self.onSave = onSave
    _name = State(initialValue: player?.name ?? "")
    _picture = StateObject(wrappedValue: ProfilePicture(player: player))
    _color = State(initialValue: player?.color ?? RGBColor.profile())
    _email = State(initialValue: player?.email ?? "")
  }

  private var isPrimary: Bool {
    primaryChoice ?? (player != nil && player?.id == store.primaryPlayerID)
  }

  private var invalidEmail: Bool {
    !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && picture.address == nil
  }

  private var busy: Bool { picture.loading || requestingCamera }

  private var avatar: String { picture.avatar }

  private var emailBinding: Binding<String> {
    Binding(
      get: { email },
      set: {
        email = $0
        picture.updateEmail($0)
      })
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        fields
        actions
      }
      .onDisappear { picture.cancel() }
      .navigationTitle(player == nil ? L("Add player") : L("Edit player"))
      .navigationBarTitleDisplayMode(.inline)
      .photosPicker(isPresented: $picker, selection: selection, matching: .images)
      .task(id: requestingCamera) {
        guard requestingCamera else { return }
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard !Task.isCancelled else { return }
        requestingCamera = false
        if allowed { camera = true } else { picture.problem = .denied }
      }
      .fullScreenCover(isPresented: $camera) {
        CameraPicker { image in
          if let image { picture.load { try await Self.cameraPhoto(image) } }
          camera = false
        }.ignoresSafeArea()
      }
    }
  }

  private var fields: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text(L("Identity").uppercased()).font(.caption.bold()).tracking(1).foregroundStyle(
          Color.muted)
        Text(L("Name")).font(.footnote.bold())
        TextField(L("Name"), text: $name).textContentType(.name).fieldBox()
          .submitLabel(.next).onSubmit { emailFocused = true }
        Toggle(
          L("Primary profile"),
          isOn: Binding(
            get: { isPrimary }, set: { primaryChoice = $0 }))
        Text(L("Stats open on this player on this device.")).helpText()
        Text(L("Email (optional)")).font(.footnote.bold())
        TextField(L("Email (optional)"), text: emailBinding).textContentType(.emailAddress)
          .keyboardType(.emailAddress).textInputAutocapitalization(.never)
          .autocorrectionDisabled().fieldBox().focused($emailFocused).submitLabel(.done)
        if invalidEmail {
          Label(L("Enter a valid email address."), systemImage: "exclamationmark.circle")
            .font(.footnote).foregroundStyle(.red)
        }
        Text(L("Gravatar only receives a hash of the email address when you request a photo."))
          .font(.footnote).foregroundStyle(Color.muted)
        Divider()
        Text(L("Appearance").uppercased()).font(.caption.bold()).tracking(1).foregroundStyle(
          Color.muted)
        HStack(spacing: 18) {
          Avatar(name: name, photo: picture.photo, size: 60, avatar: avatar, color: color)
          if busy { ProgressView() }
          Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
              Button {
                requestingCamera = true
              } label: {
                Label(L("Take a photo"), systemImage: "camera")
              }
            }
            Button {
              picker = true
            } label: {
              Label(L("Photo library"), systemImage: "photo")
            }
            Button {
              if let address = picture.address {
                picture.load(gravatar: address) { try await ProfilePhoto.gravatar(address) }
              }
            } label: {
              Label(L("Load Gravatar"), systemImage: "at")
            }.disabled(picture.address == nil)
            if !picture.photo.isEmpty {
              Button(role: .destructive) {
                picture.choose("initials")
              } label: {
                Label(L("Remove photo"), systemImage: "trash")
              }
            }
          } label: {
            Label(L("Choose a photo"), systemImage: "camera")
          }.buttonStyle(ActionStyle(expand: false)).disabled(busy)
        }
        if let issue = picture.problem {
          Label(issue.message, systemImage: "exclamationmark.circle")
            .font(.footnote).foregroundStyle(.red)
        }
        Text(L("Avatar")).font(.footnote.bold())
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
          ForEach(["initials", "sun", "moon", "star", "leaf", "dice"], id: \.self) { key in
            Button {
              picture.choose(key)
            } label: {
              HStack(spacing: 8) {
                Image(systemName: badges[key] ?? "textformat").frame(width: 20)
                Text(L(key.capitalized)).font(.footnote.bold())
              }.padding(.horizontal, 10).frame(
                maxWidth: .infinity, minHeight: 44, alignment: .leading
              )
              .foregroundStyle(avatar == key ? Color.ocean : Color.ink)
              .background(
                avatar == key ? Color.selected : .clear, in: RoundedRectangle(cornerRadius: 10)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 10).stroke(
                  avatar == key ? Color.ocean : Color.edge))
            }.buttonStyle(.plain).accessibilityLabel(L(key.capitalized))
              .accessibilityAddTraits(avatar == key ? .isSelected : [])
          }
        }
        Palette(selected: $color)
      }.card().page()
    }.scrollDismissesKeyboard(.interactively).background(Color.canvas)
  }

  private var actions: some View {
    let layout = verticalSize == .compact
      ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
    return layout {
      Button {
        guard !busy, !invalidEmail else { return }
        var params: [String: Any] = [
          "name": name, "email": email, "photo": picture.photo, "avatar": avatar,
          "color": color,
        ]
        params["id"] = player?.id
        if let id = store.savePlayer(params, primary: isPrimary) {
          onSave(id)
          dismiss()
        }
      } label: {
        Label(L("Save profile"), systemImage: "checkmark")
      }
      .buttonStyle(ActionStyle(primary: true)).disabled(
        busy || invalidEmail || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      Button {
        picture.cancel()
        dismiss()
      } label: {
        Label(L("Cancel"), systemImage: "xmark")
      }
      .buttonStyle(ActionStyle(outline: true))
    }.groupedControls().padding(.horizontal, 14).padding(.vertical, 8)
  }

  // The picker is a one-shot action. Never preselect the last item after removal.
  private var selection: Binding<PhotosPickerItem?> {
    Binding(
      get: { nil },
      set: { item in
        guard let item else { return }
        picture.load {
          guard let file = try await item.loadTransferable(type: PickedPhoto.self)
          else { throw ProfilePhoto.Failure.invalid }
          return file.payload
        }
      })
  }

  @concurrent private static func cameraPhoto(_ image: UIImage) async throws -> String {
    guard let source = image.cgImage else { throw ProfilePhoto.Failure.invalid }
    try ProfilePhoto.checkSize(source.width, source.height, original: true)
    let side = CGFloat(ProfilePhoto.side)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let ratio = side / min(image.size.width, image.size.height)
    let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
    let result = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
      .image { _ in
        image.draw(
          in: CGRect(
            x: (side - size.width) / 2, y: (side - size.height) / 2,
            width: size.width, height: size.height))
      }
    guard let bitmap = result.cgImage else { throw ProfilePhoto.Failure.invalid }
    return try ProfilePhoto.encode(bitmap)
  }
}

private struct PickedPhoto: Transferable {
  let payload: String

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .image) { file in
      try PickedPhoto(payload: ProfilePhoto.imported(file.file))
    }
  }
}

extension ProfilePhoto.Failure {
  fileprivate var message: String {
    switch self {
    case .denied: return L("Allow camera access in Settings or choose a photo from your library.")
    case .noGravatar: return L("No Gravatar found for this email address.")
    case .unavailable: return L("Gravatar is unavailable. Try again later.")
    case .tooLarge: return L("This photo is too large. Choose a smaller image.")
    case .invalid: return L("Could not load this photo.")
    }
  }
}

private struct CameraPicker: UIViewControllerRepresentable {
  let done: (UIImage?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(done) }
  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate
  {
    let done: (UIImage?) -> Void
    init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    func imagePickerController(
      _ picker: UIImagePickerController,
      didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      done(info[.originalImage] as? UIImage)
    }
  }
}

struct TeamEditor: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let team: Team?
  @State private var name: String
  @State private var members: [String]
  @State private var color: String
  let onSave: (String?) -> Void

  init(team: Team? = nil, members: [String] = [], onSave: @escaping (String?) -> Void = { _ in }) {
    self.team = team
    _name = State(initialValue: team?.name ?? "")
    _members = State(initialValue: team?.members ?? members)
    _color = State(initialValue: team?.color ?? RGBColor.profile())
    self.onSave = onSave
  }

  var body: some View {
    NavigationStack {
      List {
        VStack(alignment: .leading, spacing: 12) {
          Text(L("Team name")).font(.footnote.bold())
          TextField(L("Team name"), text: $name).fieldBox()
          Palette(selected: $color)
        }.padding(.vertical, 8)
        OrderedRoster(
          options: store.library.players.map { Choice(id: $0.id, name: $0.name) },
          ordered: $members, maximum: 32)
      }
      .environment(\.editMode, .constant(.active))
      .navigationTitle(team == nil ? L("Create team") : L("Edit team"))
      .navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 8) {
          Button {
            var params: [String: Any] = ["name": name, "members": members, "color": color]
            params["id"] = team?.id
            if let result = store.run("team", params) {
              onSave(result.savedId)
              dismiss()
            }
          } label: {
            Label(L("Save team"), systemImage: "checkmark")
          }
          .buttonStyle(ActionStyle(primary: true)).disabled(
            !(1...32).contains(members.count)
              || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          Button {
            dismiss()
          } label: {
            Label(L("Cancel"), systemImage: "xmark")
          }
          .buttonStyle(ActionStyle(outline: true))
        }.groupedControls().padding(.horizontal, 14).padding(.vertical, 8)
      }
    }
  }
}
