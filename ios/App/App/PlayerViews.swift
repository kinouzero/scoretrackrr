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

private let swatches = ["#2563eb", "#ea580c", "#059669", "#7c3aed", "#db2777", "#0891b2"]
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
          let hex = swatches[i]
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
            .accessibilityLabel(L(["Blue", "Orange", "Green", "Purple", "Pink", "Cyan"][i]))
            .accessibilityAddTraits(selected == hex ? .isSelected : [])
        }
      }
    }
  }
}

struct PeopleScreen: View {
  @EnvironmentObject private var store: ScoreStore
  @State private var teams = false
  @State private var editing: Editing?
  @State private var selection = [String]()
  @State private var selecting = false
  @State private var deleting = [String]()
  @State private var playerSearch = ""
  @FocusState private var searching: Bool
  @State private var teamSearch = ""
  @State private var draw = false
  @Environment(\.dynamicTypeSize) private var textSize

  private func header(_ wide: Bool) -> some View {
    let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
    let searchLayout =
      textSize.isAccessibilitySize || (teams && !wide)
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 8))
    return VStack(alignment: .leading, spacing: 16) {
      if wide || !searching {
        layout {
          PageHeading(
            icon: teams ? "person.3" : Area.players.symbol, title: teams ? L("Teams") : L("Players")
          )
          Button {
            editing = teams ? .team(nil, []) : .person(nil)
          } label: {
            Label(teams ? L("Create team") : L("Add player"), systemImage: "plus")
          }.buttonStyle(ActionStyle(primary: true, expand: !wide))
            .disabled(selecting || (teams && store.library.players.isEmpty))
        }
      }
      PeopleTabs(teams: $teams).frame(maxWidth: wide ? 360 : .infinity)
      if !teams && !selecting { FriendGroupsButton() }
      VStack(alignment: .leading, spacing: 7) {
        Text(teams ? L("Search teams") : L("Search players")).font(.footnote.bold())
        searchLayout {
          SearchBox(
            text: teams ? $teamSearch : $playerSearch,
            hint: teams ? L("Team or player name") : L("Name or email")
          )
          .focused($searching).onSubmit { searching = false }
          if teams {
            if (wide || !searching) && (2...256).contains(store.library.players.count) {
              drawButton
            }
          } else if !store.library.players.isEmpty {
            Button {
              selecting.toggle()
              selection.removeAll()
            } label: {
              Label(selecting ? L("Done") : L("Select"), systemImage: "checkmark")
            }.buttonStyle(ActionStyle(expand: false, outline: true)).fixedSize()
          }
        }
      }
      if selecting {
        TagFlow {
          Button {
            editing = .team(nil, selection)
          } label: {
            Label(L("Create team") + " (\(selection.count))", systemImage: "person.2.badge.plus")
          }.disabled(!(1...32).contains(selection.count))
          if (2...256).contains(selection.count) { drawButton }
          Button {
            deleting = selection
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
      ViewThatFits(in: .horizontal) {
        Label(L("Draw random teams"), systemImage: "shuffle").fixedSize()
        Image(systemName: "shuffle")
      }
    }.accessibilityLabel(L("Draw random teams")).buttonStyle(
      ActionStyle(expand: false, outline: true))
  }

  private func row(
    id: String, name: String, detail: String?, avatar: Avatar, edit: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 2) {
      Button {
        if !selecting {
          edit()
        } else if selection.contains(id) {
          selection.removeAll { $0 == id }
        } else {
          selection.append(id)
        }
      } label: {
        HStack(spacing: 10) {
          if selecting {
            Image(systemName: selection.contains(id) ? "checkmark.square.fill" : "square")
              .foregroundStyle(Color.ocean)
          }
          avatar
          VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.subheadline.bold()).lineLimit(3)
            if let detail { Text(detail).font(.caption).foregroundStyle(Color.muted) }
          }.multilineTextAlignment(.leading)
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
      }.accessibilityAddTraits(selection.contains(id) ? .isSelected : [])
      if !selecting {
        Button(action: edit) {
          Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Color.muted).accessibilityLabel(
          (teams ? L("Edit team") : L("Edit player")) + " · " + name)
        Button {
          deleting = [id]
        } label: {
          Image(systemName: "trash").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Color.negative).accessibilityLabel(L("Delete") + " · " + name)
      }
    }.buttonStyle(.plain)
  }

  private var directory: some View {
    let query = (teams ? teamSearch : playerSearch).libraryQuery
    let members =
      teams
      ? []
      : store.library.players.filter {
        $0.name.matchesLibraryQuery(query) || ($0.email?.matchesLibraryQuery(query) ?? false)
      }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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
    return VStack(alignment: .leading, spacing: 10) {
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
      }
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: teams ? 310 : 320), spacing: 12)], spacing: 12
      ) {
        if teams {
          ForEach(teamList) { team in
            VStack(alignment: .leading, spacing: 10) {
              row(
                id: team.id, name: team.name,
                detail: String(format: L("%d members"), team.members.count),
                avatar: Avatar(name: team.name, photo: nil, avatar: "flag", color: team.color)
              ) {
                editing = .team(team, team.members)
              }
              Divider()
              TagList(tags: team.members.compactMap { names[$0] })
            }.card(12)
          }
        } else {
          ForEach(members) { player in
            row(
              id: player.id, name: player.name,
              detail: nil,
              avatar: Avatar(
                name: player.name, photo: player.photo, avatar: player.avatar, color: player.color)
            ) {
              editing = .person(player)
            }.card(12)
          }
        }
      }
    }
  }

  private func finishSelection() {
    selecting = false
    selection.removeAll()
  }

  var body: some View {
    GeometryReader { geo in
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          header(geo.size.width >= 680)
          directory
        }.page()
      }.scrollDismissesKeyboard(.interactively)
    }
    .onChange(of: teams) { _ in
      searching = false
      finishSelection()
    }
    .confirmationDialog(
      L("Delete permanently?"),
      isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
      titleVisibility: .visible, presenting: deleting
    ) { ids in
      Button(L("Delete"), role: .destructive) {
        if teams, let id = ids.first {
          store.run("deleteTeam", ["id": id])
        } else if store.run("deletePlayers", ["members": ids]) != nil {
          finishSelection()
        }
      }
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
            teams = true
            if team == nil { teamSearch = "" }
          }
        }
      }.editor(store)
    }
    .sheet(isPresented: $draw) {
      TeamDraw(players: store.library.players.filter { teams || selection.contains($0.id) }) {
        finishSelection()
        teams = true
        teamSearch = ""
      }.editor(store)
    }
  }
}

private struct TeamDraw: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let players: [Player]
  let saved: () -> Void
  @State private var ordered: [Player] = []
  @State private var count = 2
  @State private var names: [String] = []
  private var minimumTeams: Int { max(2, (players.count + 31) / 32) }
  private var maximumTeams: Int { max(minimumTeams, min(players.count, 32)) }

  private func members(_ index: Int) -> [Player] {
    ordered.enumerated().compactMap { $0.offset % count == index ? $0.element : nil }
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          Stepper(L("Teams") + " · \(count)", value: $count, in: minimumTeams...maximumTeams)
            .card()
          Button {
            withAnimation { ordered.shuffle() }
          } label: {
            Label(L("Shuffle"), systemImage: "shuffle")
          }.buttonStyle(ActionStyle())
          ForEach(names.indices.prefix(count), id: \.self) { i in
            VStack(alignment: .leading, spacing: 10) {
              TextField(L("Team name"), text: $names[i]).fieldBox()
              TagList(tags: members(i).map(\.name))
            }.card()
          }
          Button {
            let groups: [[String: Any]] = names.indices.prefix(count).map { i in
              [
                "name": names[i], "members": members(i).map(\.id),
                "color": swatches[i % swatches.count],
              ]
            }
            if store.run("createTeams", ["groups": groups]) != nil {
              saved()
              dismiss()
            }
          } label: {
            Label(L("Create teams"), systemImage: "checkmark")
          }.buttonStyle(ActionStyle(primary: true))
            .disabled(
              names.prefix(count).contains {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              })
        }.page()
      }.background(Color.canvas).navigationTitle(L("Draw random teams"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
        }
    }.onAppear {
      if ordered.isEmpty {
        ordered = players.shuffled()
        count = minimumTeams
        names = (0..<maximumTeams).map { L("Team") + " \($0+1+store.library.teams.count)" }
      }
    }
  }
}

struct PlayerEditor: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let player: Player?
  @State private var name: String
  @State private var email: String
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
    _color = State(initialValue: player?.color ?? swatches[0])
    _email = State(initialValue: player?.email ?? "")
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
        Text(L("Email (optional)")).font(.footnote.bold())
        TextField(L("Email (optional)"), text: emailBinding).textContentType(.emailAddress)
          .keyboardType(.emailAddress).textInputAutocapitalization(.never)
          .autocorrectionDisabled().fieldBox()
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
    }.background(Color.canvas)
  }

  private var actions: some View {
    VStack(spacing: 8) {
      Button {
        guard !busy, !invalidEmail else { return }
        var params: [String: Any] = [
          "name": name, "email": email, "photo": picture.photo, "avatar": avatar,
          "color": color,
        ]
        params["id"] = player?.id
        if let result = store.run("player", params) {
          onSave(result.savedId)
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
    _color = State(initialValue: team?.color ?? swatches[0])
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
