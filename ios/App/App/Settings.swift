import AVFoundation
import SwiftUI

struct SettingsScreen: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.accentPalette) private var palette
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.locale) private var locale
  @AppStorage("dartSoundStyle") private var soundStyle = DartSoundStyle.classic
  @AppStorage("sounds") private var sounds = true
  @AppStorage("leftHanded") private var leftHanded = false
  @AppStorage("haptics") private var haptics = true
  @AppStorage("spokenScores") private var spokenScores = false
  @AppStorage("liveScores") private var liveScores = false
  @AppStorage("externalScores") private var externalScores = false
  @AppStorage("gameTheme") private var gameTheme = GameTheme.standard
  @State private var diagnostic = false

  var body: some View {
    GeometryReader { area in
      if PageLayout.wide(area.size.width, typeSize) {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            heading
            HStack(alignment: .top, spacing: 16) {
              VStack(spacing: 16) {
                general
                appearance
                if area.size.width < 900 { cloud }
              }
              VStack(spacing: 16) {
                darts
                announcements
                if area.size.width < 900 { live }
              }
              if area.size.width >= 900 {
                VStack(spacing: 16) {
                  live
                  cloud
                  about
                }
              }
            }
            if area.size.width < 900 { about }
          }.page()
        }
      } else {
        NavigationStack {
          categories.navigationTitle(L("Settings")).toolbar(.hidden, for: .navigationBar)
        }
      }
    }
    .sheet(
      item: Binding(
        get: { store.transfer },
        set: { value in
          if value == nil, let plan = store.transfer { store.cancelTransfer(plan) }
        })
    ) { plan in
      TransferSheet(plan: plan)
    }
    .onDisappear {
      store.scoreOutput.silence()
      if let plan = store.transfer { store.cancelTransfer(plan) }
    }
    .sheet(isPresented: $diagnostic) { BoardDiagnostics() }
    .onChange(of: [spokenScores, liveScores, externalScores]) { _ in
      store.publishScores()
    }
  }

  private var heading: some View {
    PageHeading(icon: Area.settings.symbol, title: L("Settings"))
  }

  private var categories: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        heading
        VStack(spacing: 0) {
          category(L("General"), "gearshape", L("App language")) { general }
          Divider()
          category(L("Appearance"), "circle.lefthalf.filled", L("Accent color")) { appearance }
        }.card(12)
        VStack(spacing: 0) {
          category(L("Darts"), "target", L("Sound effects") + " · GranBoard") { darts }
          Divider()
          category(L("Live scores"), "waveform", L("Announcements") + " · " + L("External display")) {
            announcements
            live
          }
        }.card(12)
        VStack(spacing: 0) {
          category("iCloud", "icloud", cloudSummary, warning: store.cloudNeedsAttention) { cloud }
          Divider()
          category(L("About"), "info.circle", L("User guide") + " · " + L("Privacy")) { about }
        }.card(12)
      }.page()
    }.background(Color.canvas)
  }

  private func category<Content: View>(
    _ title: String, _ symbol: String, _ detail: String, warning: Bool = false,
    @ViewBuilder destination: @escaping () -> Content
  ) -> some View {
    NavigationLink {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) { destination() }.page()
      }
      .background(Color.canvas)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar(.visible, for: .navigationBar)
      .onDisappear { store.scoreOutput.silence() }
    } label: {
      HStack(spacing: 12) {
        SectionSymbol(icon: symbol)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.headline)
          Text(detail).font(.footnote).foregroundStyle(warning ? Color.negative : Color.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
        if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.negative) }
        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.muted)
      }
      .frame(minHeight: 44).padding(.vertical, 8).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityValue(detail)
  }

  private var lastTransfer: String? {
    guard let transfer = store.lastCloudTransfer else { return nil }
    let label = transfer.sending ? L("Last sent") : L("Last received")
    let date = transfer.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    return label + " · " + date
  }

  private var cloudSummary: String {
    if store.cloudNeedsAttention { return L("Sync needs attention") }
    if let lastTransfer { return lastTransfer }
    if !store.cloudEnabled { return L("Sync off") }
    return store.cloudLinked ? L("Automatic sync") : L("Choose a copy")
  }

  private var general: some View {
    panel(L("General"), "gearshape") {
      ChoiceMenu(
        title: L("App language"),
        choices: [
          Choice(id: "system", name: L("System")), Choice(id: "fr", name: "Français"),
          Choice(id: "en", name: "English"),
        ], selected: $store.language)
      Toggle(L("Left-handed score controls"), isOn: $leftHanded)
      Toggle(L("Haptic feedback"), isOn: $haptics)
    }
  }

  private var appearance: some View {
    panel(L("Appearance"), "circle.lefthalf.filled") {
      ChoiceMenu(
        title: L("Theme"),
        choices: [
          Choice(id: "system", name: L("System")), Choice(id: "light", name: L("Light")),
          Choice(id: "dark", name: L("Dark")),
        ], selected: $store.theme)
      accents
      VStack(alignment: .leading, spacing: 7) {
        Text(L("Game theme")).font(.footnote.bold())
        HStack(spacing: 10) {
          RoundedRectangle(cornerRadius: 13).fill(gameTheme.gradient)
            .frame(width: 46, height: 46).accessibilityHidden(true)
          ChoiceMenu(
            title: L("Game theme"),
            choices: GameTheme.allCases.map { Choice(id: $0.rawValue, name: $0.title) },
            selected: Binding(
              get: { gameTheme.rawValue },
              set: { gameTheme = GameTheme(rawValue: $0) ?? .standard }),
            showsTitle: false)
        }
      }
    }
  }

  private var accents: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(L("Accent color")).font(.footnote.bold())
        Spacer()
        if !palette.id.hasPrefix("#") {
          Text(L(palette.name)).font(.footnote).foregroundStyle(Color.muted)
        }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 0)
      {
        ForEach(AccentPalette.choices) { choice in
          let selected = palette.id == choice.id
          Button {
            store.accent = choice.id
          } label: {
            Capsule().fill(choice.tint).frame(height: 34)
              .overlay {
                if selected { Image(systemName: "checkmark").bold().foregroundStyle(Color.onOcean) }
              }
              .frame(minHeight: 44).contentShape(Rectangle())
          }.buttonStyle(.plain)
            .accessibilityLabel(L(choice.name))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      CustomColorPicker(hex: palette.source) { store.accent = $0 }
    }
  }

  private var darts: some View {
    panel(L("Darts"), "target") {
      Toggle(L("Sound effects"), isOn: $sounds)
      ChoiceMenu(
        title: L("Sound style"),
        choices: DartSoundStyle.allCases.map { Choice(id: $0.rawValue, name: $0.title) },
        selected: Binding(
          get: { soundStyle.rawValue },
          set: { soundStyle = DartSoundStyle(rawValue: $0) ?? .classic }))
      Group {
        if soundStyle == .sitcom {
          VStack(spacing: 6) {
            Menu {
              ForEach(SitcomCue.allCases, id: \.rawValue) { cue in
                Button {
                  DartsSound.shared.play(cue.rawValue)
                } label: {
                  Label(cue.title, systemImage: "play.fill")
                }
              }
            } label: {
              Label(L("Preview a reaction"), systemImage: "speaker.wave.2")
            }.buttonStyle(ActionStyle())
            Text(L("3 clips per event, in random order.")).helpText()
          }
        } else {
          HStack(spacing: 8) {
            Button {
              DartsSound.shared.play("triple")
            } label: {
              Label(L("Triple"), systemImage: "play.fill")
            }.accessibilityLabel(L("Preview a triple"))
            Button {
              DartsSound.shared.play("win")
            } label: {
              Label(L("Victory"), systemImage: "play.fill")
            }.accessibilityLabel(L("Preview a win"))
          }.buttonStyle(ActionStyle())
        }
      }
      .disabled(!sounds)
      .onChange(of: sounds) { enabled in
        if !enabled { Task { await DartsSound.shared.stop() } }
      }
      .onChange(of: soundStyle) { _ in Task { await DartsSound.shared.stop() } }
      Button {
        diagnostic = true
      } label: {
        Label(L("GranBoard diagnostics"), systemImage: "waveform.path.ecg")
      }
      .buttonStyle(ActionStyle(outline: true)).disabled(store.library.active != nil)
      if store.library.active != nil {
        Text(L("Pause or finish your match to test the board.")).helpText()
      }
    }
  }

  private var announcements: some View {
    panel(L("Announcements"), "speaker.wave.2") {
      Toggle(L("Spoken scores"), isOn: $spokenScores)
      AnnouncementControls(language: appLanguage, enabled: spokenScores).id(appLanguage)
    }
  }

  private var live: some View {
    panel(L("Live scores"), "waveform") {
      if #available(iOS 16.2, *) {
        Toggle(L("Live Activities"), isOn: $liveScores)
        if liveScores {
          Text(L("The Lock Screen shows scores without player names.")).helpText()
        }
      }
      Toggle(L("External display"), isOn: $externalScores)
      if externalScores || spokenScores {
        Text(L("Player names and scores are shared with the selected outputs.")).helpText()
      }
    }
  }

  private var cloud: some View {
    panel("iCloud", "icloud") { cloudSection }
  }

  private var about: some View {
    panel(L("About"), "info.circle") {
      let info = Bundle.main.infoDictionary
      let version = info?["CFBundleShortVersionString"] as? String ?? ""
      let build = info?["CFBundleVersion"] as? String ?? ""
      HStack {
        Text("Scoretrackrr").bold()
        Spacer()
        TagList(tags: ["v" + version + " (" + build + ")"])
      }
      TagFlow(gap: 8) {
        Link(destination: URL(string: "https://github.com/kinouzero/scoretrackrr/wiki")!) {
          Label(L("User guide"), systemImage: "book")
        }
        Link(
          destination: URL(string: "https://github.com/kinouzero/scoretrackrr/wiki/Privacy")!
        ) { Label(L("Privacy"), systemImage: "hand.raised") }
        Link(destination: URL(string: "https://github.com/kinouzero/scoretrackrr")!) {
          Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
        }
      }.buttonStyle(ActionStyle(expand: false, outline: true))
    }
  }

  private func panel<Content: View>(
    _ title: String, _ icon: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      SectionHeading(title: title, icon: icon)
      content()
    }.card()
  }

  private var cloudSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      Toggle(
        isOn: Binding(
          get: { store.cloudEnabled },
          set: { enabled in Task { await store.configureCloud(enabled) } }
        )
      ) {
        HStack {
          Label(L("Use iCloud Drive"), systemImage: "icloud")
          if store.cloudBusy {
            ProgressView().accessibilityLabel(L("Syncing with iCloud…"))
          }
        }
      }
      if let transfer = store.lastCloudTransfer, let lastTransfer {
        Label(lastTransfer, systemImage: transfer.sending ? "arrow.up.circle" : "arrow.down.circle")
          .font(.footnote).foregroundStyle(Color.muted)
      }
      if store.cloudNeedsAttention {
        Label(store.cloudMessage, systemImage: "exclamationmark.triangle.fill")
          .font(.subheadline).foregroundStyle(Color.negative)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading).padding(12)
          .background(Color.negative.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
      } else if !store.cloudEnabled || store.library.active == nil {
        Text(cloudHelp).helpText()
      }
      if store.cloudEnabled {
        if store.library.active != nil {
          Text(L("Pause or finish your match to sync.")).foregroundStyle(.secondary)
        } else {
          Button {
            Task { await store.previewTransfer(sending: false) }
          } label: {
            Label(L("Retrieve from iCloud"), systemImage: "icloud.and.arrow.down")
          }
          if store.library.maySendToCloud(linked: store.cloudLinked) {
            Button {
              Task { await store.previewTransfer(sending: true) }
            } label: {
              Label(L("Send to iCloud"), systemImage: "icloud.and.arrow.up")
            }
          } else {
            Text(L("This device is empty. Retrieve your library or add a player before sending."))
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
    }.buttonStyle(ActionStyle()).disabled(store.cloudBusy)
  }

  private var cloudHelp: String {
    if !store.cloudEnabled {
      return L(
        "Sync your library and preferences between your iPhone and iPad using the same Apple Account."
      )
    }
    if !store.cloudLinked {
      return L(
        "Send your library from the first device. Retrieve it on the other device. Sync is automatic after you confirm."
      )
    }
    return L(
      "Sync runs automatically while the app is open. Pause your match before switching devices.")
  }
}

private struct AnnouncementControls: View {
  @EnvironmentObject private var store: ScoreStore
  let language: String
  let enabled: Bool
  @Environment(\.scenePhase) private var phase
  @AppStorage("announcementStyle") private var announcementStyle = AnnouncementStyle.natural
  @AppStorage("announcementReplies") private var announcementReplies = true
  @AppStorage private var preferred: AnnouncementVoice
  @State private var voices: AnnouncementVoices?

  init(language: String, enabled: Bool) {
    self.language = language
    self.enabled = enabled
    _preferred = AppStorage(wrappedValue: .female, Announcer.preference(language))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 7) {
        Text(L("Voice")).font(.footnote.bold())
        Picker(L("Voice"), selection: $preferred) {
          ForEach(AnnouncementVoice.allCases, id: \.self) { voice in
            Text(voice.title).tag(voice)
          }
        }
        .pickerStyle(.segmented).controlSize(.large)
        .onChange(of: preferred) { _ in store.scoreOutput.silence() }
        if enabled, let voices, voices.preferred(preferred) == nil {
          if voices.isEmpty {
            Text(L("Install a voice for this language in your device’s speech settings."))
              .helpText()
          } else {
            Text(L("This voice is unavailable. Another voice on this device will be used."))
              .helpText()
          }
        }
      }
      ChoiceMenu(
        title: L("Personality"),
        choices: AnnouncementStyle.allCases.map { Choice(id: $0.rawValue, name: $0.title) },
        selected: Binding(
          get: { announcementStyle.rawValue },
          set: { announcementStyle = AnnouncementStyle(rawValue: $0) ?? .natural }))
      if announcementStyle.hasReactions {
        Toggle(L("Reactions"), isOn: $announcementReplies)
          .onChange(of: announcementReplies) { _ in store.scoreOutput.silence() }
      }
      Button {
        store.scoreOutput.previewAnnouncement()
      } label: {
        Label(L("Preview announcement"), systemImage: "play.fill")
      }.buttonStyle(ActionStyle()).disabled(!enabled || voices?.isEmpty == true)
    }
    .onChange(of: announcementStyle) { _ in store.scoreOutput.silence() }
    .task(id: phase) {
      guard phase == .active else { return }
      if #available(iOS 17, *) {
        // The device can finish loading voices after Settings has already opened.
        let changes = NotificationCenter.default.notifications(
          named: AVSpeechSynthesizer.availableVoicesDidChangeNotification)
        await refresh()
        for await _ in changes {
          guard !Task.isCancelled else { break }
          await refresh()
        }
      } else {
        await refresh()
      }
    }
  }

  private func refresh() async {
    let available = await store.scoreOutput.loadVoices(for: language, refresh: true).value
    if !Task.isCancelled { voices = available }
  }
}

extension Text {
  func helpText() -> some View {
    font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
  }
}

private struct TransferSheet: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.locale) private var locale
  let plan: Transfer

  private var title: String {
    plan.sending ? L("Send to iCloud") : L("Retrieve from iCloud")
  }

  private var question: String {
    if plan.newCopy { return L("Save this device’s library to iCloud?") }
    return plan.sending
      ? L("Replace the iCloud copy with this device’s library?")
      : L("Replace this device’s library with the iCloud copy?")
  }

  private var direction: some View {
    HStack(spacing: 10) {
      endpoint(device: plan.sending)
      Image(systemName: "arrow.right").font(.headline).accessibilityHidden(true)
      endpoint(device: !plan.sending)
    }
    .foregroundStyle(Color.ocean).padding(12)
    .background(Color.ocean.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    .accessibilityHidden(true)
  }

  private func endpoint(device: Bool) -> some View {
    VStack(spacing: 6) {
      Image(systemName: device ? "rectangle.portrait" : "icloud").font(.title2)
      Text(device ? L("This device") : "iCloud").font(.subheadline.bold()).multilineTextAlignment(.center)
    }.frame(maxWidth: .infinity)
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          direction
          Text(question).font(.title3.bold())
          if plan.sending {
            Text(L("This copy includes your preferences, saved game setups and player goals.")).helpText()
          } else if plan.includesPreferences {
            Text(
              L("Your preferences will also be replaced, including announcements, Live Activities and external display settings.")
            ).helpText()
          } else {
            Text(L("This copy has no preferences. Your current settings will be kept.")).helpText()
          }
          if !plan.newCopy && plan.remote == nil {
            Label(
              L("The iCloud copy is unreadable. Sending will replace it."),
              systemImage: "exclamationmark.triangle"
            ).foregroundStyle(.red)
          }
          Grid(horizontalSpacing: 14, verticalSpacing: 12) {
            GridRow {
              Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
              Text(L("This device"))
              if plan.remote != nil { Text("iCloud") }
            }.font(.subheadline.bold()).foregroundStyle(Color.ocean)
            Divider()
            metric(L("Players"), \.players)
            metric(L("Teams"), \.teams)
            metric(L("Matches"), \.matches)
            metric(L("Favorites"), \.favorites)
          }.card()
          if plan.local.latest != nil || plan.remote?.latest != nil {
            VStack(alignment: .leading, spacing: 10) {
              Label(L("Last match"), systemImage: "clock").font(.headline)
              latest(plan.local.latest, source: L("This device"))
              latest(plan.remote?.latest, source: "iCloud")
            }
          }
          if let date = plan.snapshot.date {
            Text(L("Last iCloud update") + " · " + format(date)).helpText()
          }
          if !plan.newCopy {
            Text(L("The two copies will not be merged.")).font(.subheadline.bold())
          }
        }.padding(20)
      }
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(L("Cancel")) { store.cancelTransfer(plan) }
        }
      }
      .safeAreaInset(edge: .bottom) {
        Button(role: plan.newCopy ? nil : .destructive) {
          Task { await store.confirmTransfer(plan) }
        } label: {
          Label(title, systemImage: plan.sending ? "icloud.and.arrow.up" : "icloud.and.arrow.down")
            .font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent).tint(plan.newCopy ? Color.ocean : Color.red)
        .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
      }
    }
  }

  private func metric(_ label: String, _ key: KeyPath<LibraryOverview, Int>) -> some View {
    GridRow {
      Text(label).frame(maxWidth: .infinity, alignment: .leading)
      Text(plan.local[keyPath: key], format: .number)
        .accessibilityLabel(L("This device") + ", " + String(plan.local[keyPath: key]))
      if let remote = plan.remote {
        Text(remote[keyPath: key], format: .number)
          .accessibilityLabel("iCloud, " + String(remote[keyPath: key]))
      }
    }.monospacedDigit().accessibilityElement(children: .combine)
  }

  private func format(_ date: Date) -> String {
    date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
  }

  @ViewBuilder private func latest(_ match: LibraryOverview.Latest?, source: String) -> some View {
    if let match {
      let parser = Date.ISO8601FormatStyle(
        includingFractionalSeconds: match.updatedAt.contains("."))
      VStack(alignment: .leading, spacing: 3) {
        Text(source + " · " + match.name).font(.subheadline.bold())
        if let date = try? parser.parse(match.updatedAt) { Text(format(date)).helpText() }
      }.accessibilityElement(children: .combine)
    }
  }
}
