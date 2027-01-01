import SwiftUI
import UniformTypeIdentifiers

struct PackSettings: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @State private var game = "darts"
  @State private var cue = SitcomCue.single
  @State private var selection = ""
  @State private var packs = [SoundPack]()
  @State private var archive = false
  @State private var importing = false
  @State private var deleting = false
  @State private var working = false
  @State private var failed = false
  @AppStorage("sounds") private var sounds = true
  @AppStorage("silentMode") private var silent = false
  @AppStorage("packVolume") private var volume = 1.0

  private var games: [GameListing] {
    (store.library.games.map(\.listing) + [store.library.dartsPractice].compactMap { $0 })
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  private var active: SoundPack? { packs.first { $0.id.uuidString == selection } }
  private var key: String { "audioPack." + game }
  private var defaults: UserDefaults { .standard }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          ChoiceMenu(
            title: L("Game"), choices: games.map { Choice(id: $0.id, name: $0.name) },
            selected: $game)
          ChoiceMenu(
            title: L("Sound pack"),
            choices: [
              Choice(id: "", name: L("Default")), Choice(id: "classic", name: L("Classic")),
              Choice(id: "fun", name: L("Fun")), Choice(id: "arcade", name: L("Arcade")),
            ] + packs.map { Choice(id: $0.id.uuidString, name: $0.name) },
            selected: Binding(get: { selection }, set: select))
        }
        Section {
          Picker(L("Sound event"), selection: $cue) {
            ForEach(SitcomCue.allCases, id: \.self) { event in
              let count = active?.events[event.rawValue]?.count
              Text(event.title + (count.map { " · \($0)" } ?? "")).tag(event)
            }
          }
          Button {
            Task {
              await DartsSound.shared.stop()
              DartsSound.shared.play(cue.rawValue, game: game)
            }
          } label: {
            Label(L("Preview a reaction"), systemImage: "play.fill")
          }
          .disabled(!sounds || silent || volume == 0)
          Button {
            archive = false
            importing = true
          } label: {
            Label(
              L(active == nil ? "Create with audio files" : "Replace event sounds"),
              systemImage: "waveform.badge.plus")
          }
        } footer: {
          Text(
            L(
              "Select 1–3 MP3, WAV or OGG files up to 10 seconds each. Missing events use the default style."
            ))
        }
        Section {
          Button {
            archive = true
            importing = true
          } label: {
            Label(L("Import a ZIP pack"), systemImage: "square.and.arrow.down")
          }
          if active != nil {
            Button(role: .destructive) {
              deleting = true
            } label: {
              Label(L("Delete pack"), systemImage: "trash")
            }
          }
        } footer: {
          Text(
            L(
              "Only import sounds you have permission to use. Packs stay on this device. Editing a pack affects every game using it."
            ))
        }
        if working { ProgressView() }
      }
      .navigationTitle(L("Sound packs by game"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { Button(L("Close")) { dismiss() } }
      .disabled(working)
      .interactiveDismissDisabled(working)
      .task {
        packs = await Task.detached { SoundPacks.local.list() }.value
        refresh()
      }
      .onChange(of: game) { _ in refresh() }
      .onDisappear { Task { await DartsSound.shared.stop() } }
      .alert(L("Delete pack"), isPresented: $deleting) {
        Button(L("Cancel"), role: .cancel) {}
        Button(L("Delete"), role: .destructive) {
          if let active {
            update {
              try SoundPacks.local.remove(active.id)
              return nil
            }
          }
        }
      } message: {
        Text(L("All games using this pack will return to the default style."))
      }
      .alert(
        L("Could not import or update this pack. Check the files, format and available space."),
        isPresented: $failed
      ) {
        Button(L("Close"), role: .cancel) {}
      }
      .fileImporter(
        isPresented: $importing,
        allowedContentTypes: archive
          ? [.zip] : [.mp3, .wav, UTType(filenameExtension: "ogg") ?? .audio],
        allowsMultipleSelection: !archive
      ) { result in
        guard let urls = try? result.get(), (1...3).contains(urls.count) else {
          failed = true
          return
        }
        if archive, let url = urls.first {
          update { try SoundPacks.local.importArchive(url) }
          return
        }
        let name = L("My sounds") + " · " + (games.first { $0.id == game }?.name ?? game)
        let event = cue.rawValue
        let existing = active
        update { try SoundPacks.local.replace(event, files: urls, in: existing, name: name) }
      }
    }
  }

  private func refresh() {
    selection = defaults.string(forKey: key) ?? ""
    Task { await DartsSound.shared.stop() }
  }

  private func select(_ value: String) {
    if value.isEmpty {
      defaults.removeObject(forKey: key)
    } else {
      defaults.set(value, forKey: key)
    }
    refresh()
  }

  private func update(_ work: @escaping @Sendable () throws -> SoundPack?) {
    working = true
    Task {
      await DartsSound.shared.stop()
      defer { working = false }
      do {
        let (pack, items) = try await Task.detached { (try work(), SoundPacks.local.list()) }.value
        packs = items
        select(pack?.id.uuidString ?? "")
      } catch { failed = true }
    }
  }
}
