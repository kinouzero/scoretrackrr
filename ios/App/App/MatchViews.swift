import SwiftUI

typealias FormValues = [String: String]

extension View {
  func matchBox(_ fill: Color = .paper, edge: Color = .clear, padding: CGFloat = 12)
    -> some View
  {
    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
    return self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
      .background(fill, in: shape).overlay(shape.strokeBorder(edge))
  }
}

struct ScoreButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  var primary = false
  var color = Color.ocean
  var compact = false
  var toolbar = false

  @ViewBuilder func makeBody(configuration: Configuration) -> some View {
    let label = configuration.label
      .font(compact ? .footnote.bold() : .subheadline.bold()).multilineTextAlignment(.center)
      .padding(.horizontal, compact && !toolbar ? 4 : 9).padding(.vertical, 5)
      .frame(
        maxWidth: .infinity, minHeight: toolbar ? 50 : 44, maxHeight: toolbar ? .infinity : nil
      )
      .foregroundStyle(!enabled ? Color.muted : primary ? Color.onOcean : color)
    let opacity = configuration.isPressed ? 0.68 : 1.0
    if toolbar || !compact {
      label.contentShape(Capsule())
        .controlSurface(
          in: Capsule(), tint: primary ? color : nil, fill: primary ? color : .paper,
          interactive: true
        )
        .opacity(opacity)
    } else {
      // Keep adjacent score cells flat so their selection is always unambiguous.
      let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
      label.background(primary ? color : Color.paper, in: shape)
        .overlay(shape.strokeBorder(color.opacity(primary ? 0 : 0.18)))
        .contentShape(shape).opacity(enabled ? opacity : 0.52)
    }
  }
}

extension Field {
  func binding(_ values: Binding<FormValues>) -> Binding<String> {
    Binding(get: { values.wrappedValue[id] ?? value }, set: { values.wrappedValue[id] = $0 })
  }
}

struct OptionPicker: View {
  let title: String
  let choices: [Choice]
  @Binding var value: String
  var inline = false
  var hideLabel = false

  var body: some View {
    let layout =
      inline
      ? AnyLayout(HStackLayout(spacing: 10))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
    layout {
      if !hideLabel {
        Text(title).font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .leading)
      }
      Menu {
        Picker(title, selection: $value) {
          ForEach(choices) { option in Text(option.name).tag(option.id) }
        }
      } label: {
        HStack(spacing: 6) {
          Text(choices.first { $0.id == value }?.name ?? value)
            .font(.subheadline.bold()).multilineTextAlignment(.leading)
          Spacer(minLength: 0)
          Image(systemName: "chevron.down").font(.caption.bold())
        }
        .foregroundStyle(.primary).frame(minHeight: 24)
        .matchBox(edge: Color.secondary.opacity(0.35), padding: 10)
      }.buttonStyle(.plain).accessibilityLabel(title)
        .accessibilityValue(choices.first { $0.id == value }?.name ?? value)
    }
  }
}

private struct NumberInput: View {
  let field: Field
  @Binding var value: String
  var compact = false
  var placeholder: String?
  var category: String?
  @FocusState private var editing: Bool
  var body: some View {
    let valid = value.isEmpty || field.accepts(value, category: category)
    // Keep an untouched zero valid, regardless of which side of the digit was tapped.
    let zero = editing && value == "0"
    TextField(
      zero ? "0" : placeholder ?? field.label,
      text: Binding(
        get: { zero ? "" : value }, set: { value = $0 }
      )
    )
    .focused($editing)
    .keyboardType((field.min ?? 0) < 0 ? .numbersAndPunctuation : .numberPad)
    .multilineTextAlignment(.center).font(.body.bold().monospacedDigit())
    .frame(minHeight: 44).padding(.horizontal, 4)
    .frame(maxWidth: compact ? 84 : 130)
    .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
    .overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(
        valid ? Color.secondary.opacity(0.42) : .red)
    )
    .accessibilityLabel(field.label)
  }
}

struct MatchField: View {
  let field: Field
  @Binding var values: FormValues
  var inline = false
  var body: some View {
    let current = field.binding($values)
    switch field.type {
    case "toggle":
      Toggle(
        isOn: Binding(
          get: { current.wrappedValue == "true" },
          set: { current.wrappedValue = String($0) })
      ) {
        Text(field.label).font(.subheadline.bold())
      }.tint(.ocean).matchBox(Color.ocean.opacity(0.055))
    case "select":
      OptionPicker(title: field.label, choices: field.choices ?? [], value: current, inline: inline)
    case "number":
      HStack {
        Text(field.label).font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .leading)
        NumberInput(field: field, value: current)
      }
    default:
      TextField(field.label, text: current).textFieldStyle(.roundedBorder)
    }
  }
}

struct MatchScreen: View {
  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Environment(\.horizontalSizeClass) private var size
  @Environment(\.dynamicTypeSize) private var textSize
  @SceneStorage("awakeMatch") private var awakeMatch = ""
  @AppStorage("gameTheme") private var gameTheme = GameTheme.standard
  let match: Match
  private enum Confirmation {
    case undo(revision: String)
    case cancel(revision: String)

    var title: String {
      switch self {
      case .undo: return L("Undo the last score?")
      case .cancel: return L("Cancel match?")
      }
    }
  }

  @State private var command: Confirmation?
  @State private var voice: RemoteMatch?
  private var live: Bool { match.status == "in_progress" }
  private var keepAwake: Bool { awakeMatch == match.id }
  private var connected: Bool { board.matchID == match.id && board.status == .connected }
  private var boardStatus: GranBoard.Status { board.matchID == match.id ? board.status : .idle }
  private var entries: [ScoreAction] { match.entries(for: boardStatus) }

  private func scorecard(_ reader: ScrollViewProxy) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 15) {
        banner
        if let table = store.library.playTables?.first(where: { $0.id == match.id }) {
          TablesButton(table: table.name)
        }
        if match.darts {
          DartsBoard(match: match, connected: connected, theme: gameTheme)
        } else {
          scoreStrip
          if let dealer = match.dealer {
            Label(L("Dealer") + " · " + dealer, systemImage: "rectangle.stack.fill").font(
              .subheadline.bold())
          }
          if live { context }
        }
        if live && !entries.isEmpty {
          ScoreEntry(match: match, entries: entries, submit: submit)
            .id(match.entryRevision)
        }
        if match.status == "finished" { results }
        if !live && match.gameId == "yams" && !match.categories.isEmpty {
          YamsGrid(match: match, category: nil, selection: .constant(""))
        }
        TimelineButton(match: match)
        MatchHistory(match: match) { reader.scrollTo("history-heading", anchor: .top) }
          .id(match.revision + ":" + appLanguage)
        if let game = store.library.games.first(where: { $0.id == match.gameId }) {
          DisclosureGroup {
            Text(game.rules).font(.subheadline).lineSpacing(4).frame(
              maxWidth: .infinity, alignment: .leading
            )
            .padding(.top, 12).textSelection(.enabled)
          } label: {
            Label(L("Rules"), systemImage: "book").font(.subheadline.bold())
          }.matchBox()
        }
      }.page().id("match-top")
    }
  }

  var body: some View {
    ScrollViewReader { reader in
      scorecard(reader).onReceive(
        NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)
      ) { _ in
        if live && match.gameId == "times-up" {
          // Leave room for both the countdown above and the tab bar below the entry.
          reader.scrollTo(match.entryRevision, anchor: UnitPoint(x: 0.5, y: 0.85))
        }
      }
      .onChange(of: match.entryRevision) { _ in
        if match.gameId == "times-up" { reader.scrollTo("match-top", anchor: .top) }
      }
    }
    .background {
      Color.canvas
      if gameTheme != .standard { gameTheme.gradient.opacity(0.06) }
    }
    .scrollDismissesKeyboard(.interactively)
    .sheet(item: $voice) { snapshot in VoiceCommandSheet(match: snapshot) }
    .alert(
      command?.title ?? "",
      isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }),
      presenting: command
    ) { operation in
      Button(L("Confirm"), role: .destructive) {
        command = nil
        switch operation {
        case .cancel(let revision):
          if store.run("cancel", ["id": match.id, "revision": revision]) != nil {
            awakeMatch = ""
            board.stop()
          }
        case .undo(let revision):
          if let reply = store.run("undo", ["id": match.id, "revision": revision]), connected {
            board.corrected(reply)
          }
        }
      }
      Button(L("Back"), role: .cancel) {}
    }
    .onAppear {
      UIApplication.shared.isIdleTimerDisabled = keepAwake && live && store.foreground
      attachBoard()
    }
    .onDisappear {
      UIApplication.shared.isIdleTimerDisabled = false
      if board.matchID == nil || board.matchID == match.id { board.onFrame = nil }
    }
    .onChange(of: store.foreground) { active in
      UIApplication.shared.isIdleTimerDisabled = active && keepAwake && live
      if active { attachBoard() } else if board.matchID == match.id { board.onFrame = nil }
    }
    .onChange(of: match.status) { status in
      if status == "finished" && board.matchID == match.id { board.finish() }
      if status != "in_progress" {
        awakeMatch = ""
        UIApplication.shared.isIdleTimerDisabled = false
      }
    }

  }

  private var banner: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        GameIcon(id: match.gameId, size: 37)
        Text(match.name).font(.title2.bold()).minimumScaleFactor(0.75)
        StatusBadge(status: match.status)
        Spacer(minLength: 0)
        if live {
          if !boardStatus.controlsScoring
            && (match.remote?.score == true || match.remote?.next == true || match.canUndo)
          {
            Button {
              voice = match.remoteMatch(controls: true)
            } label: {
              Label(L("Voice command"), systemImage: "mic.fill").labelStyle(.iconOnly)
            }.buttonStyle(ScoreButton()).frame(width: 44)
          }
          Button {
            let enabled = !keepAwake
            awakeMatch = enabled ? match.id : ""
            UIApplication.shared.isIdleTimerDisabled = enabled
          } label: {
            Label(L("Keep screen awake"), systemImage: keepAwake ? "sun.max.fill" : "sun.max")
              .labelStyle(.iconOnly)
          }.buttonStyle(ScoreButton(primary: keepAwake)).frame(width: 44)
            .accessibilityValue(keepAwake ? L("On") : L("Off"))
        } else {
          Button {
            store.openMatch = nil
            store.area = .matches
          } label: {
            Label(L("Done"), systemImage: "xmark").labelStyle(.iconOnly)
          }.buttonStyle(ScoreButton()).frame(width: 44)
        }
      }
      if !match.darts && !match.options.isEmpty {
        Text(match.options).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      if live {
        Group {
          if textSize.isAccessibilitySize {
            VStack(spacing: 6) { matchActions }
          } else if splitActions {
            LazyVGrid(
              columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6
            ) {
              matchActions
            }
          } else {
            HStack(spacing: 6) { matchActions }
          }
        }.fixedSize(horizontal: false, vertical: true).groupedControls()
        if match.darts && boardStatus != .idle && (!connected || match.pendingOwner == nil) {
          Text(boardDescription).font(.footnote).foregroundStyle(boardColor)
        }
      }
    }
  }

  private var splitActions: Bool {
    match.darts && size != .regular && textSize >= .xLarge
  }

  @ViewBuilder private var matchActions: some View {
    action(L("Undo"), icon: "arrow.uturn.backward") { command = .undo(revision: match.revision) }
      .disabled(!match.canUndo)
    action(L("Pause"), icon: "pause") {
      if store.run("pause", ["id": match.id]) != nil, board.matchID == match.id {
        board.onFrame = nil
        board.clearLights()
      }
    }
    action(L("Cancel"), icon: "xmark.circle") { command = .cancel(revision: match.revision) }
    if match.darts {
      action(
        "GranBoard",
        icon: connected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right",
        color: boardColor, selected: connected
      ) { board.toggle(match.id) }
      .accessibilityValue(boardDescription)
    }
  }

  private func action(
    _ label: String, icon: String, color: Color = .primary, selected: Bool = false,
    perform: @escaping () -> Void
  ) -> some View {
    Button(action: perform) {
      let layout =
        size == .regular || splitActions || textSize.isAccessibilitySize
        ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(spacing: 4))
      layout {
        Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(
          selected ? .onOcean : Color.ocean)
        Text(label).font(size == .regular ? .footnote.bold() : .caption.bold())
          .lineLimit(2).minimumScaleFactor(0.85)
      }
    }.buttonStyle(ScoreButton(primary: selected, color: color, compact: true, toolbar: true))
  }

  private var scoreStrip: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 8)], spacing: 8) {
      ForEach(match.players) { player in
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Avatar(
              name: player.name, photo: player.photo, size: 23, avatar: player.avatar,
              color: player.color)
            Text(player.name).font(.footnote.bold()).lineLimit(2)
            Spacer(minLength: 0)
            if player.winner { Image(systemName: "trophy.fill").foregroundStyle(.orange) }
            Text(player.score).font(.title3.bold().monospacedDigit()).lineLimit(1)
              .minimumScaleFactor(0.65).layoutPriority(1)
          }
          if let progress = player.progress {
            ProgressView(value: min(1, max(0, progress))).tint(.ocean)
          }
          if let detail = player.detail, !detail.isEmpty,
            !["yams", "times-up"].contains(match.gameId), detail != "🏆"
          {
            Text(detail).font(.caption.weight(.medium)).foregroundStyle(.secondary)
          }
        }
        .matchBox(
          player.active ? Color.selected : .paper, edge: player.active ? .ocean : .clear,
          padding: 9)
      }
    }
    .padding(gameTheme == .standard ? 0 : 10)
    .background {
      if gameTheme != .standard {
        RoundedRectangle(cornerRadius: 19).fill(gameTheme.gradient)
      }
    }
  }

  @ViewBuilder private var context: some View {
    if match.gameId == "times-up" {
      TurnClock(match: match)
    } else {
      VStack(alignment: .leading, spacing: 7) {
        if !match.round.isEmpty { Text(match.round).font(.subheadline.bold()) }
        if let active = match.players.first(where: \.active) {
          Label(active.name, systemImage: "play.fill").font(.headline)
          if let member = active.member, !member.isEmpty {
            Text(member).font(.body.bold()).foregroundStyle(Color.ocean)
          }
        }
        if !match.hint.isEmpty && match.gameId != "flip-7" {
          Text(match.hint).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
        }
      }.matchBox(Color.ocean.opacity(0.085))
    }
  }

  private var results: some View {
    VStack(alignment: .leading, spacing: 12) {
      let winners = match.players.filter(\.winner)
      if !winners.isEmpty {
        Label(winners.map(\.name).joined(separator: " · "), systemImage: "trophy.fill")
          .font(.title3.bold()).foregroundStyle(Color.ocean)
          .matchBox(Color.ocean.opacity(0.085))
      }
      let event = store.library.competitions?.first { $0.played.contains { $0.id == match.id } }
      if let event { CompetitionButton(event: event) }
      MatchShare(match: match, theme: gameTheme)
      if let issue = match.rematchIssue {
        Label(issue, systemImage: "person.2").font(.callout).foregroundStyle(Color.muted)
      } else {
        Button {
          board.stop()
          store.run("rematch", ["id": match.id])
        } label: {
          Label(L("Rematch"), systemImage: "arrow.counterclockwise")
        }
        .buttonStyle(ScoreButton(primary: event == nil))
      }
    }
  }

  private var boardColor: Color {
    switch boardStatus {
    case .connected: return .positive
    case .searching, .reconnecting: return .amber
    case .failed: return .negative
    case .idle, .finishing: return .ocean
    }
  }

  private var boardDescription: String {
    switch boardStatus {
    case .connected: return L("Board connected. Press its button to change players.")
    case .searching:
      return L("Looking for your board…") + " " + L("Tap GranBoard to score manually.")
    case .reconnecting: return L("Reconnecting…") + " " + L("Tap GranBoard to score manually.")
    case .failed: return L("Check Bluetooth, permissions and the board, then tap to retry.")
    case .idle, .finishing: return L("Connect via Bluetooth")
    }
  }

  private func attachBoard() {
    if board.matchID != nil && board.matchID != match.id { board.stop() }
    guard live, match.darts, store.foreground else { return }
    let id = match.id
    board.onFrame = { [weak store, weak board] frame in
      guard let store, let board, store.foreground,
        UIApplication.shared.applicationState == .active,
        board.matchID == id, board.status == .connected, store.openMatch == id,
        store.library.match?.id == id, store.library.match?.status == "in_progress"
      else { return }
      board.feedback(store.run("board", ["id": id, "frame": frame]))
    }
    if connected { board.onFrame?("READY") }
  }

  private func submit(_ action: ScoreAction, _ values: FormValues) {
    guard store.openMatch == match.id, entries.contains(where: { $0.id == action.id }),
      let reply = store.run(
        "score",
        [
          "id": match.id, "entryRevision": match.entryRevision, "action": action.id,
          "values": values,
        ]
      )
    else { return }
    if action.id == "nextLeg", board.matchID == match.id { board.advanced() }
    board.feedback(reply)
  }
}

private struct TurnClock: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var alarm = DartsSound()
  @State private var remaining: Int?
  let match: Match

  var body: some View {
    let time = (match.timer == nil ? nil : remaining) ?? match.seconds ?? 0
    let color = time <= 5 ? Color.negative : Color.ocean
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 10))
    VStack(alignment: .leading, spacing: 8) {
      Text(match.round).font(.subheadline.bold()).foregroundStyle(.secondary)
      layout {
        VStack(alignment: .leading, spacing: 4) {
          if let active = match.players.first(where: \.active) {
            Label(active.name, systemImage: "play.fill").font(.headline)
            if let member = active.member ?? active.detail, !member.isEmpty {
              Text(member).font(.body.bold()).foregroundStyle(Color.ocean)
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        Text(String(format: "%02d:%02d", time / 60, time % 60))
          .font(.system(size: 52, weight: .heavy, design: .rounded)).monospacedDigit()
          .foregroundStyle(color).minimumScaleFactor(0.65).lineLimit(1)
      }
      ProgressView(value: min(1, Double(time) / Double(max(1, match.duration ?? time))))
        .tint(color).accessibilityHidden(true)
      Text(match.hint).font(.footnote.weight(.medium)).foregroundStyle(time == 0 ? color : .muted)
    }.matchBox(Color.ocean.opacity(0.085))
      .task(id: store.foreground ? match.deadline : nil) {
        remaining = nil
        guard store.foreground, let deadline = match.deadline, let initial = match.timer,
          initial > 0
        else { return }
        let end = Date(timeIntervalSince1970: Double(deadline) / 1000)
        while !Task.isCancelled, store.foreground, store.openMatch == match.id,
          store.library.match?.deadline == deadline
        {
          let interval = end.timeIntervalSinceNow
          let seconds = min(initial, max(0, Int(ceil(interval))))
          remaining = seconds
          if seconds == 0 {
            if store.run("view")?.view?.match?.timer == 0 { alarm.play("alarm") }
            return
          }
          // Wake at the next visible second and recalculate from the saved deadline.
          let delay = min(1, max(0.01, interval - Double(seconds - 1) + 0.005))
          try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
      }
  }
}

private struct MatchHistory: View {
  @EnvironmentObject private var store: ScoreStore
  @AccessibilityFocusState private var headingFocused: Bool
  @State private var older: HistoryPage?
  @State private var failedPage: Int?
  @State private var editing: HistoryEntry?
  let match: Match
  let scrollToHeading: () -> Void

  private var current: HistoryPage { older ?? match.history }

  @ViewBuilder var body: some View {
    if !current.entries.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Text(L("Action history")).font(.headline)
          Text(verbatim: String(current.total))
            .font(.caption.bold().monospacedDigit()).foregroundStyle(Color.ocean)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.ocean.opacity(0.1), in: Capsule())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(current.pages > 1 ? pageTitle : "")
        .accessibilityFocused($headingFocused)
        .id("history-heading")
        if let failedPage {
          VStack(alignment: .leading, spacing: 8) {
            Label(
              L("Could not load this page of the action history."),
              systemImage: "exclamationmark.circle"
            )
            .font(.footnote.weight(.medium)).foregroundStyle(Color.negative)
            Button {
              navigate(failedPage)
            } label: {
              Label(L("Try again"), systemImage: "arrow.clockwise")
            }.buttonStyle(ScoreButton())
          }
        }
        if current.pages > 1 { pager }
        VStack(alignment: .leading, spacing: 0) {
          ForEach(current.entries) { entry in
            HStack(alignment: .top, spacing: 4) {
              HistoryRow(entry: entry, last: entry.sequence == current.entries.last?.sequence)
              if entry.correction != nil {
                Spacer(minLength: 0)
                Button {
                  editing = entry
                } label: {
                  Image(systemName: "pencil").font(.body.bold()).foregroundStyle(Color.ocean)
                    .frame(width: 44, height: 44)
                    .background(Color.ocean.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: L("Correct action %d"), entry.sequence))
                .accessibilityIdentifier("history.correct.\(entry.sequence)")
              }
            }
          }
        }
        if current.pages > 1 { pager }
      }
      .onChange(of: current.page) { _ in
        scrollToHeading()
        headingFocused = true
      }
      .sheet(item: $editing) { entry in
        CorrectionEditor(match: match, entry: entry)
      }
    }
  }

  private var pageTitle: String {
    String(format: L("Page %d of %d"), current.page + 1, current.pages)
  }

  private var pageIndicator: some View {
    Text("\(current.page + 1) / \(current.pages)")
      .font(.subheadline.monospacedDigit().bold()).foregroundStyle(.secondary)
      .accessibilityLabel(pageTitle)
  }

  private var pager: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 6) {
        previous
        Spacer(minLength: 0)
        pageIndicator.fixedSize()
        Spacer(minLength: 0)
        next
      }
      VStack(spacing: 4) {
        pageIndicator
        HStack(spacing: 6) {
          previous
          Spacer(minLength: 4)
          next
        }
      }
    }.buttonStyle(ScoreButton())
  }

  @ViewBuilder private var previous: some View {
    if current.pages > 3 { link(0, "backward.end.fill", L("Most recent actions")) }
    link(current.page - 1, "chevron.backward", L("Previous page"))
  }

  @ViewBuilder private var next: some View {
    link(current.page + 1, "chevron.forward", L("Next page"))
    if current.pages > 3 { link(current.pages - 1, "forward.end.fill", L("Oldest actions")) }
  }

  private func link(_ page: Int, _ icon: String, _ label: String) -> some View {
    Button {
      navigate(page)
    } label: {
      Image(systemName: icon)
    }
    .frame(width: 44)
    .disabled(page < 0 || page >= current.pages || page == current.page)
    .accessibilityLabel(label)
    .accessibilityValue(pageTitle)
  }

  private func navigate(_ page: Int) {
    guard page != current.page, page >= 0, page < current.pages else { return }
    do {
      let result = try store.history(id: match.id, revision: match.revision, page: page)
      older = page == 0 ? nil : result
      failedPage = nil
    } catch {
      failedPage = page
      scrollToHeading()
      UIAccessibility.post(
        notification: .announcement, argument: L("Could not load this page of the action history."))
    }
  }
}

private struct HistoryRow: View {
  @Environment(\.locale) private var locale
  @Environment(\.timeZone) private var timeZone
  let entry: HistoryEntry
  let last: Bool

  private var symbol: String {
    switch entry.kind {
    case "start": return "flag.fill"
    case "record": return "plus"
    case "undo": return "arrow.uturn.backward"
    case "correct": return "pencil"
    case "pause": return "pause.fill"
    case "resume": return "play.fill"
    case "cancel": return "xmark"
    case "authority_transfer": return "arrow.left.arrow.right"
    default: return "clock"
    }
  }

  private var tint: Color {
    if entry.superseded { return .secondary }
    switch entry.kind {
    case "cancel": return .negative
    case "start", "resume": return .positive
    default: return .ocean
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(spacing: 0) {
        Image(systemName: symbol).font(.caption.bold()).foregroundStyle(tint)
          .frame(minWidth: 28, minHeight: 28)
          .background(tint.opacity(0.1), in: Circle())
        if !last { Rectangle().fill(Color.ocean.opacity(0.18)).frame(width: 1) }
      }.accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: "#\(entry.sequence)").font(.caption.bold().monospacedDigit())
            .foregroundStyle(tint)
            .accessibilityLabel(String(format: L("Action %d"), entry.sequence))
          if let time = entry.localTime(locale: locale, timeZone: timeZone) {
            Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
        }
        Text(entry.label).font(.subheadline.weight(.medium))
          .foregroundStyle(entry.superseded ? Color.secondary : Color.primary)
        if entry.superseded {
          Label(L("Not counted"), systemImage: "minus.circle")
            .font(.caption.bold()).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.secondary.opacity(0.1), in: Capsule())
        }
      }
      .padding(.bottom, last ? 0 : 16)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

struct Pages: View {
  let index: Int
  let count: Int
  let change: (Int) -> Void
  var body: some View {
    HStack {
      Button {
        change(index - 1)
      } label: {
        Image(systemName: "arrow.left")
      }
      .frame(width: 44).disabled(index == 0).accessibilityLabel(L("Previous page"))
      Spacer()
      Text("\(index + 1) / \(count)").font(.subheadline.monospacedDigit().bold()).foregroundStyle(
        .secondary)
      Spacer()
      Button {
        change(index + 1)
      } label: {
        Image(systemName: "arrow.right")
      }
      .frame(width: 44).disabled(index + 1 >= count).accessibilityLabel(L("Next page"))
    }.buttonStyle(ScoreButton())
  }
}

private struct ScoreEntry: View {
  let match: Match
  let entries: [ScoreAction]
  let submit: (ScoreAction, FormValues) -> Void
  @State private var values: FormValues = [:]
  @State private var mode = ""
  @State private var showBonuses = false
  @State private var collapsed = Set<Int>()

  private var primary: ScoreAction? {
    if let choice = entries.first(where: { $0.id == mode }) { return choice }
    if match.gameId == "times-up" { return entries.first { $0.id == "score" } }
    if match.gameId == "yams" { return entries.first { $0.id == "score" } ?? entries.first }
    return entries.first
  }

  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var preview: (draft: ScoreDraft, text: String)?
  @State private var loadedDraft = false
  @State private var restored: ScoreDraft?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if match.gameId == "times-up" {
        timerControls
      }
      if let party = match.party {
        PartyTurn(match: match, draw: party, score: primary)
      }
      if restored != nil && match.party == nil {
        HStack(spacing: 8) {
          Label(L("Entry restored"), systemImage: "clock.arrow.circlepath").font(.subheadline)
          Spacer(minLength: 0)
          Button {
            mode = ""
            values = [:]
            restored = nil
          } label: {
            Label(L("Clear entry"), systemImage: "eraser")
          }.buttonStyle(ActionStyle(expand: false))
        }
      }
      if match.party == nil, let action = primary {
        if entries.count > 1 && ["petanque", "yams", "scrabble"].contains(match.gameId) {
          actionPicker(action)
        }
        if match.gameId == "petanque" {
          CameraTool(count: 0)
        } else if ["yams", "421", "5000-10000"].contains(match.gameId),
          let roll = entries.first(where: { $0.id == "roll" || $0.id == "dice" })
        {
          let count = roll.fields.filter { $0.id.first == "d" && Int($0.id.dropFirst()) != nil }
            .count
          CameraTool(count: count) { faces in
            guard store.library.match?.id == match.id,
              store.library.match?.entryRevision == match.entryRevision,
              let scanned = CameraReading.merged(faces, expected: count, into: values)
            else { return }
            mode = roll.id
            values = scanned
          }
        }
        if match.gameId == "skull-king" && action.id == "bids" && !action.fields.isEmpty {
          SecretBids(fields: action.fields, values: $values)
        }
        inputs(action)
        let draft = ScoreDraft(action: action.id, values: values)
        let result = preview?.draft == draft ? preview?.text : nil
        let ready = action.isReady(values)
        if !action.fields.isEmpty {
          PreviewBox(
            action: action, values: values, preview: result, validationError: cardError(action)
          )
          .task(id: draft) {
            guard ready else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let text = store.preview(
              match.id, entryRevision: match.entryRevision,
              action: draft.action, values: draft.values)
            preview = (draft, text ?? "")
          }
        }
        let secondary = entries.first { ["bust", "bank"].contains($0.id) }
        HStack(spacing: 8) {
          Group {
            if match.gameId == "yams" {
              button(action, primary: true).accessibilityIdentifier("yams.submit")
            } else {
              button(action, primary: true)
            }
          }.disabled(!ready || result == "")
          if let secondary { button(secondary) }
        }.groupedControls()
      }
    }
    .onAppear {
      guard !loadedDraft, match.party == nil else { return }
      loadedDraft = true
      guard let draft = store.draft(for: match), entries.contains(where: { $0.id == draft.action })
      else { return }
      mode = draft.action
      values = draft.values
      restored = draft
    }
    .onChange(of: ScoreDraft(action: primary?.id ?? "", values: values)) { draft in
      guard loadedDraft, restored != draft else { return }
      restored = nil
      store.saveDraft(draft, for: match)
    }
  }

  private func cardError(_ action: ScoreAction) -> String? {
    guard match.gameId == "times-up",
      let points = action.fields.first(where: { $0.id == "points" }),
      let maximum = points.max, let count = values[points.id], !count.isEmpty,
      !points.accepts(count)
    else { return nil }
    return String(format: L("Enter a number from 0 to %d."), maximum)
  }

  private var timerControls: some View {
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    return layout {
      ForEach(entries.filter { $0.id != "score" }) { action in
        let reset = action.id == "resetTimer"
        let label =
          primary == nil
          ? action.label
          : reset ? L("Reset") : action.id == "pauseTimer" ? L("Pause timer") : L("Resume")
        button(action, primary: !reset, title: label).accessibilityLabel(action.label)
      }
    }.groupedControls()
  }

  private func button(_ action: ScoreAction, primary: Bool = false, title: String? = nil)
    -> some View
  {
    let icons = [
      "bust": "exclamationmark.triangle", "bank": "tray.and.arrow.down",
      "startTimer": "play.fill", "pauseTimer": "pause.fill", "resetTimer": "arrow.counterclockwise",
      "handoff": "arrow.right", "nextLeg": "arrow.right", "nextRound": "arrow.right",
    ]
    return Button {
      if match.gameId == "yams" && !action.isReady(values) { return }
      // Only a new entry revision clears drafts. Rejected saves and timer pauses keep them.
      submit(action, primary && !action.fields.isEmpty ? values : [:])
    } label: {
      Label(title ?? action.label, systemImage: icons[action.id] ?? "checkmark")
    }.buttonStyle(ScoreButton(primary: primary, color: action.id == "bust" ? .negative : .ocean))
  }

  private func actionPicker(_ selected: ScoreAction) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if match.gameId == "petanque" { Text(L("End result")).font(.headline) }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
        ForEach(entries) { item in
          radio(item.label, selected: selected.id == item.id) { mode = item.id }
        }
      }
    }
  }

  private func radio(_ title: String, selected: Bool, perform: @escaping () -> Void) -> some View {
    Button(action: perform) {
      HStack(spacing: 7) {
        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
        Text(title).font(.footnote.bold()).multilineTextAlignment(.leading)
      }
      .foregroundStyle(selected ? Color.ocean : Color.primary)
      .frame(minHeight: 26).matchBox(
        selected ? Color.ocean.opacity(0.09) : .paper,
        edge: selected ? .ocean : .secondary.opacity(0.2), padding: 9)
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private func inputs(_ action: ScoreAction) -> some View {
    switch (match.gameId, action.id) {
    case ("times-up", "score"):
      if let points = action.fields.first(where: { $0.id == "points" }) {
        CardCountInput(field: points, value: points.binding($values))
      }
    case ("darts", "dart"), ("cricket", "dart"):
      if let sector = action.fields.first(where: { $0.id == "sector" }),
        let factor = action.fields.first(where: { $0.id == "multiplier" })
      {
        DartPad(sector: sector, multiplier: factor, values: $values)
      }
    case ("darts", "visit"):
      ForEach(action.fields) { field in
        if field.id == "total" {
          HStack {
            Text(field.label).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            NumberInput(
              field: field,
              value: Binding(
                get: { values[field.id] ?? "" }, set: { values[field.id] = $0 }))
          }
        } else {
          MatchField(field: field, values: $values)
        }
      }
    case ("flip-7", "hand"):
      flipCards(action.fields)
    case ("skull-king", "result"):
      skullFields(action.fields)
    case ("5000-10000", "roll"), ("421", "roll"):
      dice(action.fields)
    case ("yams", _):
      if let category = action.fields.first(where: { $0.id == "category" }) {
        let selection = Binding(
          get: { action.selectedCategory(values) ?? category.value },
          set: { action.selectCategory($0, in: &values) })
        if match.categories.isEmpty {
          OptionPicker(title: category.label, choices: category.choices ?? [], value: selection)
        } else {
          YamsGrid(match: match, category: category, selection: selection)
        }
        if let points = action.fields.first(where: { $0.id == "points" }),
          let choice = category.choices?.first(where: { $0.id == selection.wrappedValue }),
          let scores = points.scoresByCategory?[choice.id], !scores.isEmpty
        {
          YamsPoints(
            field: points, category: choice, scores: scores, value: points.binding($values)
          )
          .id(choice.id)
        }
      }
      if action.id == "dice" { dice(action.fields) }
    case ("petanque", "points"), ("molkky", "score"):
      forPoints(action.fields)
    case ("seven-wonders", _), ("qwixx", _), ("clever", _):
      scoreSheet(action.fields)
    default:
      basicFields(action.fields)
    }
  }

  @ViewBuilder private func basicFields(_ fields: [Field]) -> some View {
    let individual = fields.filter {
      $0.type == "number" && $0.id.first == "p" && Int($0.id.dropFirst()) != nil
    }
    ForEach(fields.filter { field in !individual.contains { $0.id == field.id } }) { field in
      MatchField(field: field, values: $values)
    }
    if !individual.isEmpty {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
        ForEach(individual) { field in
          HStack(spacing: 8) {
            if let i = Int(field.id.dropFirst()), match.players.indices.contains(i) {
              let player = match.players[i]
              Avatar(
                name: player.name, photo: player.photo, size: 25, avatar: player.avatar,
                color: player.color)
            }
            Text(field.label).font(.subheadline.bold()).frame(
              maxWidth: .infinity, alignment: .leading)
            if match.gameId == "skull-king" {
              counter(field)
            } else {
              NumberInput(field: field, value: field.binding($values), compact: true)
            }
          }.matchBox(padding: 9)
        }
      }
    }
  }

  @ViewBuilder private func forPoints(_ fields: [Field]) -> some View {
    ForEach(fields) { field in
      Text(field.label).font(.subheadline.bold())
      let binding = field.binding($values)
      if let choices = field.choices {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 7)], spacing: 7) {
          ForEach(choices) { option in
            radio(option.name, selected: option.id == binding.wrappedValue) {
              binding.wrappedValue = option.id
            }
          }
        }
      } else if let min = field.min, let max = field.max {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: match.gameId == "molkky" ? 48 : 86), spacing: 7)],
          spacing: 7
        ) {
          ForEach(min...max, id: \.self) { number in
            let selected = binding.wrappedValue == String(number)
            Button {
              binding.wrappedValue = String(number)
            } label: {
              Text(number > 0 ? "+ \(number)" : "0").monospacedDigit()
            }.buttonStyle(ScoreButton(primary: selected, compact: true))
              .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      }
    }
  }

  private func counter(_ field: Field) -> some View {
    let amount = Int(values[field.id] ?? field.value) ?? 0
    let min = field.min ?? 0
    let max = field.max ?? 0
    return HStack(spacing: 4) {
      Button {
        values[field.id] = String(amount - 1)
      } label: {
        Image(systemName: "minus")
      }
      .disabled(amount <= min).frame(width: 44).accessibilityLabel("− " + field.label)
      Text("\(amount) / \(max)").monospacedDigit().font(.footnote.bold()).fixedSize()
      Button {
        values[field.id] = String(amount + 1)
      } label: {
        Image(systemName: "plus")
      }
      .disabled(amount >= max).frame(width: 44).accessibilityLabel("+ " + field.label)
    }.buttonStyle(ScoreButton(compact: true))
  }

  @ViewBuilder private func skullFields(_ fields: [Field]) -> some View {
    if let won = fields.first {
      HStack {
        Text(won.label).font(.subheadline.bold())
        Spacer()
        counter(won)
      }
    }
    if fields.count > 1 {
      Button {
        withAnimation { showBonuses.toggle() }
      } label: {
        Label(L("Bonuses and captures"), systemImage: showBonuses ? "chevron.up" : "sparkles")
      }.buttonStyle(ScoreButton(primary: true, color: .positive))
      if showBonuses {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 226), spacing: 9)], spacing: 9) {
          ForEach(Array(fields.dropFirst())) { field in
            let opposite = ["pirates": "king", "king": "pirates"][field.id]
            let blocked = opposite.map { (Int(values[$0] ?? "0") ?? 0) > 0 } ?? false
            HStack(spacing: 8) {
              Text(field.label).font(.footnote.bold()).frame(
                maxWidth: .infinity, alignment: .leading)
              counter(field).disabled(blocked)
            }.matchBox(Color.ocean.opacity(0.06), padding: 9)
          }
        }
      }
    }
  }

  @ViewBuilder private func flipCards(_ fields: [Field]) -> some View {
    let selection = fields.filter { $0.id.hasPrefix("card") && values[$0.id] == "true" }.count
    HStack {
      Text(L("Number cards")).font(.headline)
      Spacer()
      Text("\(selection) / 7").font(.subheadline.bold()).foregroundStyle(Color.ocean)
    }
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5), spacing: 7) {
      ForEach(0...12, id: \.self) { number in
        let key = "card" + String(number)
        let picked = values[key] == "true"
        let unavailable = !fields.contains { $0.id == key } || (selection >= 7 && !picked)
        flipButton(key, label: String(number)).disabled(unavailable)
      }
    }
    if selection == 7 {
      Label(match.hint, systemImage: "sparkles").font(.subheadline.bold())
        .foregroundStyle(Color.positive).matchBox(.positive.opacity(0.10))
    }
    let modifiers = fields.filter { !$0.id.hasPrefix("card") }
    if !modifiers.isEmpty {
      Text(L("Modifiers")).font(.subheadline.bold())
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 43), spacing: 6)], spacing: 6) {
        ForEach(modifiers) { field in
          flipButton(field.id, label: field.id == "double" ? "×2" : field.label)
        }
      }
    }
  }

  private func flipButton(_ key: String, label: String) -> some View {
    let selected = values[key] == "true"
    return Button {
      values[key] = String(!selected)
    } label: {
      Text(label).font(.body.bold().monospacedDigit())
    }.buttonStyle(ScoreButton(primary: selected, compact: true))
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private func dice(_ fields: [Field]) -> some View {
    let diceFields = fields.filter { $0.id.first == "d" && Int($0.id.dropFirst()) != nil }
    let keeps = fields.filter { $0.id.hasPrefix("keep") }
    HStack {
      Text(L("Your roll")).font(.headline)
      Spacer()
      if !keeps.isEmpty {
        Text("\(keeps.filter { values[$0.id] == "true" }.count) / \(keeps.count)")
          .font(.subheadline.bold()).foregroundStyle(Color.ocean)
      }
    }
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 7)], spacing: 9) {
      ForEach(diceFields.indices, id: \.self) { i in
        let field = diceFields[i]
        let choice = field.binding($values)
        VStack(spacing: 6) {
          Text(field.label).font(.caption.bold()).foregroundStyle(.secondary)
          let face = Image(systemName: "die.face.\(choice.wrappedValue).fill")
            .resizable().scaledToFit().frame(width: 36, height: 36)
          if keeps.indices.contains(i) {
            let keep = keeps[i]
            let selected = values[keep.id] == "true"
            Button {
              values[keep.id] = String(!selected)
            } label: {
              VStack(spacing: 4) {
                face
                Text(selected ? L("Kept") : L("Keep")).font(.caption.bold())
              }
            }.buttonStyle(ScoreButton(primary: selected, compact: true))
              .accessibilityLabel(keep.label).accessibilityAddTraits(selected ? .isSelected : [])
            OptionPicker(
              title: field.label, choices: field.choices ?? [], value: choice, hideLabel: true)
          } else {
            Menu {
              Picker(field.label, selection: choice) {
                ForEach(field.choices ?? []) { option in Text(option.name).tag(option.id) }
              }
            } label: {
              VStack(spacing: 5) {
                face
                Text(choice.wrappedValue)
              }
            }.buttonStyle(ScoreButton(compact: true)).accessibilityLabel(field.label)
              .accessibilityValue(choice.wrappedValue)
          }
        }
      }
    }
    if let count = fields.first(where: { $0.id == "throws" }) {
      MatchField(field: count, values: $values)
    }
  }

  private func scoreSheet(_ fields: [Field]) -> some View {
    VStack(spacing: 12) {
      ForEach(match.players.indices, id: \.self) { index in
        let player = match.players[index]
        let prefix = "p\(index)_"
        DisclosureGroup(
          isExpanded: Binding(
            get: { !collapsed.contains(index) },
            set: { expanded in
              if expanded { collapsed.remove(index) } else { collapsed.insert(index) }
            })
        ) {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 208), spacing: 15)], spacing: 8) {
            ForEach(fields.filter { $0.id.hasPrefix(prefix) }) { field in
              let key = String(field.id.dropFirst(prefix.count))
              let color = [
                "yellow": Color.yellow, "blue": .blue, "green": .green, "red": .red,
                "purple": .purple, "orange": .orange,
              ][key]
              HStack {
                if let color { Circle().fill(color).frame(width: 10, height: 10) }
                Text(field.label.components(separatedBy: " · ").last ?? field.label)
                  .font(.subheadline.weight(.medium))
                Spacer()
                NumberInput(field: field, value: field.binding($values), compact: true)
              }
            }
          }.padding(.top, 12)
        } label: {
          HStack {
            Avatar(
              name: player.name, photo: player.photo, size: 28, avatar: player.avatar,
              color: player.color)
            Text(player.name).font(.headline)
          }
        }.matchBox()
      }
    }
  }
}

private struct CardCountInput: View {
  let field: Field
  @Binding var value: String
  @Environment(\.dynamicTypeSize) private var textSize
  @FocusState private var typing: Bool

  var body: some View {
    let count = Int(value)
    let maximum = field.max ?? 0
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
    VStack(alignment: .leading, spacing: 7) {
      Text(field.label).font(.subheadline.bold())
      layout {
        shortcut("0", number: 0).accessibilityLabel(L("No cards guessed"))
        HStack(spacing: 6) {
          Button {
            value = String(min(maximum, (count ?? 0) - 1))
          } label: {
            Image(systemName: "minus")
          }.frame(width: 44).disabled((count ?? 0) <= 0).accessibilityLabel(L("Remove one card"))
          NumberInput(field: field, value: $value, compact: true, placeholder: "0–\(maximum)")
            .frame(width: 84).focused($typing)
          Button {
            value = String(max(0, (count ?? 0) + 1))
          } label: {
            Image(systemName: "plus")
          }.frame(width: 44).disabled((count ?? 0) >= maximum).accessibilityLabel(L("Add one card"))
        }.buttonStyle(ScoreButton(compact: true))
        shortcut(L("All"), number: maximum).accessibilityLabel(L("All remaining cards"))
      }
    }.frame(maxWidth: 500)
  }

  private func shortcut(_ label: String, number: Int) -> some View {
    let selected = Int(value) == number
    return Button {
      value = String(number)
      typing = false
    } label: {
      Text(label)
    }.buttonStyle(ScoreButton(primary: selected, compact: true))
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct PreviewBox: View {
  let action: ScoreAction
  let values: FormValues
  let preview: String?
  let validationError: String?

  private var message: String {
    if let validationError { return validationError }
    if action.id == "dart", values["sector"] == nil { return L("Choose a sector, bull or miss.") }
    if action.id == "visit", values["total", default: ""].isEmpty {
      return L("Enter the visit total.")
    }
    if !action.isReady(values) { return L("Complete the entry to preview the score.") }
    guard let preview else { return L("Calculating…") }
    return preview.isEmpty ? L("Check the entry before saving.") : preview
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(L("Before saving")).textCase(.uppercase).tracking(0.9).font(.caption.bold())
        .foregroundStyle(Color.ocean)
      Text(message).font(.subheadline.weight(.medium))
        .foregroundStyle(validationError != nil || preview == "" ? Color.negative : Color.ink)
    }.matchBox()
  }
}

private struct YamsPoints: View {
  let field: Field
  let category: Choice
  let scores: [Int]
  @Binding var value: String
  @FocusState private var editing: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(category.name).font(.headline)
      if scores.count <= 6 {
        let columns = min(scores.count, textSize.isAccessibilitySize ? 2 : 3)
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8
        ) {
          ForEach(scores, id: \.self) { score in scoreButton(score) }
        }
      } else if let minimum = scores.filter({ $0 > 0 }).min(), let maximum = scores.max() {
        let hint = String(format: L("0 or %d–%d points"), minimum, maximum)
        let valid = value.isEmpty || field.accepts(value, category: category.id)
        HStack(spacing: 10) {
          if scores.contains(0) { scoreButton(0).frame(width: 64) }
          NumberInput(field: field, value: $value, placeholder: "—", category: category.id)
            .focused($editing)
            .accessibilityIdentifier("yams.points.input")
            .accessibilityHint(hint)
          if !textSize.isAccessibilitySize { help(hint, valid: valid) }
        }
        if textSize.isAccessibilitySize { help(hint, valid: valid) }
      }
    }
  }

  private func help(_ hint: String, valid: Bool) -> some View {
    Text(hint).font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(valid ? Color.secondary : Color.negative)
  }

  private func scoreButton(_ score: Int) -> some View {
    let selected = Int(value) == score
    return Button {
      editing = false
      value = String(score)
    } label: {
      Text(verbatim: String(score)).monospacedDigit()
    }
    .buttonStyle(ScoreButton(primary: selected, compact: true))
    .accessibilityIdentifier("yams.points.\(score)")
    .accessibilityLabel(
      String(format: score == 0 ? L("0 points") : score == 1 ? L("1 point") : L("%d points"), score)
    )
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct YamsGrid: View {
  let match: Match
  let category: Field?
  @Binding var selection: String

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      grid
      if match.players.contains(where: { $0.detail?.isEmpty == false }) {
        DisclosureGroup(L("Show more")) {
          ForEach(match.players) { player in
            if let detail = player.detail, !detail.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                Text(player.name).font(.subheadline.bold())
                Text(detail).font(.footnote).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }
          }
        }.font(.subheadline.bold()).matchBox()
      }
    }
  }

  private var grid: some View {
    ScrollView(.horizontal) {
      Grid(horizontalSpacing: 3, verticalSpacing: 3) {
        GridRow {
          Text(category?.label ?? L("Category")).font(.caption.bold()).frame(
            width: 100, alignment: .leading)
          ForEach(match.players) { player in
            Text(player.name).font(.caption.bold()).lineLimit(2)
              .frame(width: 88, height: 42).foregroundStyle(
                player.active ? .onOcean : Color.primary
              )
              .background(
                player.active ? Color.ocean : Color.paper, in: RoundedRectangle(cornerRadius: 7)
              )
          }
        }
        ForEach(match.categories.indices, id: \.self) { index in
          GridRow {
            Text(match.categories[index]).font(.caption.weight(.medium)).frame(
              width: 100, alignment: .leading)
            ForEach(match.players) { player in
              cell(player, index)
            }
          }
        }
        GridRow {
          Text(L("Total")).font(.caption.bold()).frame(width: 100, alignment: .leading)
          ForEach(match.players) { player in
            Text(player.score).font(.body.bold()).frame(width: 88, height: 40)
          }
        }
      }.padding(.vertical, 4)
    }
  }

  @ViewBuilder private func cell(_ player: Participant, _ index: Int) -> some View {
    let selected = selection == String(index)
    let valid = player.active && (category?.choices?.contains { $0.id == String(index) } ?? false)
    let points = player.grid.flatMap { $0.indices.contains(index) ? $0[index] : nil }
    if valid {
      Button {
        selection = String(index)
      } label: {
        Image(systemName: selected ? "checkmark" : "pencil").frame(width: 88, height: 44)
          .foregroundStyle(selected ? .onOcean : Color.ocean)
          .background(
            selected ? Color.ocean : Color.ocean.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 7))
      }.buttonStyle(.plain).accessibilityLabel(player.name + " · " + match.categories[index])
        .accessibilityAddTraits(selected ? .isSelected : [])
    } else {
      Text(points.map(String.init) ?? "·").font(.subheadline.bold().monospacedDigit())
        .frame(width: 88, height: 44).background(Color.paper, in: RoundedRectangle(cornerRadius: 7))
    }
  }
}
