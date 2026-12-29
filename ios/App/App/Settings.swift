import SwiftUI

struct SettingsScreen: View {
  @EnvironmentObject private var store: ScoreStore
  @AppStorage("sounds") private var sounds = true
  @AppStorage("haptics") private var haptics = true
  @AppStorage("spokenScores") private var spokenScores = false
  @AppStorage("liveScores") private var liveScores = false
  @AppStorage("externalScores") private var externalScores = false
  @AppStorage("gameTheme") private var gameTheme = GameTheme.standard
  @State private var diagnostic = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        PageHeading(icon: Area.settings.symbol, title: L("Settings"))
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 316), spacing: 16, alignment: .top)], spacing: 16
        ) {
          panel(L("General"), "gearshape") {
            ChoiceMenu(
              title: L("App language"),
              choices: [
                Choice(id: "system", name: L("System")), Choice(id: "fr", name: "Français"),
                Choice(id: "en", name: "English"),
              ], selected: $store.language)
            Toggle(L("Haptic feedback"), isOn: $haptics)
          }
          panel(L("Appearance"), "circle.lefthalf.filled") {
            ChoiceMenu(
              title: L("Theme"),
              choices: [
                Choice(id: "system", name: L("System")), Choice(id: "light", name: L("Light")),
                Choice(id: "dark", name: L("Dark")),
              ], selected: $store.theme)
            accents
            ChoiceMenu(
              title: L("Game theme"),
              choices: GameTheme.allCases.map {
                Choice(id: $0.rawValue, name: $0.title)
              },
              selected: Binding(
                get: { gameTheme.rawValue },
                set: {
                  gameTheme = GameTheme(rawValue: $0) ?? .standard
                }))
          }
          panel(L("Darts"), "target") {
            Toggle(L("Sound effects"), isOn: $sounds)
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
          panel(L("Live scores"), "waveform") {
            Toggle(L("Spoken scores"), isOn: $spokenScores)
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
          panel("iCloud", "icloud") { cloudSection }
        }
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
      }.page()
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
      if let plan = store.transfer { store.cancelTransfer(plan) }
    }
    .sheet(isPresented: $diagnostic) { BoardDiagnostics() }
    .onChange(of: [spokenScores, liveScores, externalScores]) { _ in
      store.publishScores()
    }
  }

  private var accents: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(L("Accent color")).font(.footnote.bold())
      let choices = [
        Choice(id: "blue", name: L("Blue")), Choice(id: "emerald", name: L("Emerald")),
        Choice(id: "violet", name: L("Purple")), Choice(id: "coral", name: L("Coral")),
      ]
      HStack(spacing: 8) {
        ForEach(choices) { choice in
          let selected = store.accent == choice.id
          Button {
            store.accent = choice.id
          } label: {
            Capsule().fill(Color.accent(choice.id)).frame(height: 34)
              .overlay {
                if selected { Image(systemName: "checkmark").bold().foregroundStyle(Color.onOcean) }
              }
              .frame(minHeight: 44).contentShape(Rectangle())
          }.buttonStyle(.plain)
            .accessibilityLabel(choice.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
    }
  }

  private func panel<Content: View>(
    _ title: String, _ icon: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 10) {
        Image(systemName: icon).foregroundStyle(Color.ocean).frame(width: 34, height: 34)
          .background(Color.selected, in: RoundedRectangle(cornerRadius: 10))
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      }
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
      if store.cloudNeedsAttention {
        Label(store.cloudMessage, systemImage: "exclamationmark.triangle")
          .font(.subheadline).fixedSize(horizontal: false, vertical: true)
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
      if store.cloudLinked && !store.cloudNeedsAttention
        && store.library.active == nil && !store.cloudMessage.isEmpty
      {
        Label(store.cloudMessage, systemImage: "checkmark.icloud").font(.footnote)
      }
    }.buttonStyle(ActionStyle()).disabled(store.cloudBusy)
  }

  private var cloudHelp: String {
    if !store.cloudEnabled {
      return L(
        "Keep players, teams, favorites and matches in sync on your iPhone and iPad using the same Apple Account."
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

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Text(question).font(.title3.bold())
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
