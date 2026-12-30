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

  private var manualDarts: Bool {
    live && match.darts && entries.contains { $0.id == "dart" || $0.id == "visit" }
  }
  private var liveGrid: Bool { live && match.gameId == "yams" && !match.categories.isEmpty }
  private var countdown: Bool { live && match.gameId == "times-up" && (match.timer ?? 0) > 0 }
  @State private var contentWidth: CGFloat = 0

  @ViewBuilder private var editor: some View {
    if live && !entries.isEmpty {
      ScoreEntry(match: match, entries: entries, submit: submit)
        .id(match.entryRevision)
        .frame(maxWidth: .infinity)
    }
  }

  private func scorecard(_ reader: ScrollViewProxy) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 15) {
        if !countdown {
          banner
          if let series = match.series {
            let scores = series.standings.map { $0.name + " " + String($0.wins) }
            Label(
              L("Series wins") + " · " + scores.joined(separator: " · ")
                + (series.draws > 0 ? " · " + L("Draws") + " " + String(series.draws) : ""),
              systemImage: "repeat"
            ).font(.footnote.bold()).foregroundStyle(Color.ocean)
          }
          if let table = store.library.playTables?.first(where: { $0.id == match.id }) {
            TablesButton(table: table.name)
          }
        }
        if match.darts {
          let split = manualDarts && contentWidth >= 680 && !textSize.isAccessibilitySize
          let layout = split
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(spacing: 12))
          layout {
            DartsBoard(match: match, connected: connected, manual: manualDarts, theme: gameTheme)
              .frame(maxWidth: .infinity)
            editor
          }
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        } else {
          if match.status != "finished" && !countdown && !liveGrid { scoreStrip }
          if !countdown, let dealer = match.dealer {
            Label(L("Dealer") + " · " + dealer, systemImage: "rectangle.stack.fill").font(
              .subheadline.bold())
          }
          if live && !liveGrid { context }
          editor
        }
        if !countdown {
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
        }
      }.page().id("match-top")
    }
    .safeAreaInset(edge: .top, spacing: 0) {
      if manualDarts || liveGrid {
        Group {
          if manualDarts {
            DartEntryHeader(match: match, theme: gameTheme)
          } else {
            YamsTotals(match: match)
          }
        }
        .frame(maxWidth: 1120).padding(.horizontal, 14).padding(.vertical, 5)
        .frame(maxWidth: .infinity).background(.regularMaterial)
      }
    }
    .onChange(of: countdown) { started in
      if started { reader.scrollTo("match-top", anchor: .top) }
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
      store.attachBoard(board, to: match)
    }
    .onDisappear {
      UIApplication.shared.isIdleTimerDisabled = false
      store.detachBoard(board, from: match)
    }
    .onChange(of: store.foreground) { active in
      UIApplication.shared.isIdleTimerDisabled = active && keepAwake && live
      if active { store.attachBoard(board, to: match) } else { store.detachBoard(board, from: match) }
    }
    .onChange(of: match.status) { status in
      if status == "in_progress" {
        store.attachBoard(board, to: match)
      } else {
        // Keep the live link through the result screen, but ignore all throws.
        store.detachBoard(board, from: match)
        awakeMatch = ""
        UIApplication.shared.isIdleTimerDisabled = false
      }
    }

  }

  private var banner: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        GameIcon(id: match.gameId, size: 40)
        TitleWithDetail(title: match.name) {
          StatusBadge(status: match.status)
        }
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
      store.pause(match, board: board)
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
      ForEach(match.scoreRows) { player in
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Avatar(
              name: player.name, photo: player.photo, size: 23, avatar: player.avatar,
              color: player.color)
            Text(player.rankedName).font(.footnote.bold()).lineLimit(2)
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
      FinalPodium(match: match)
      let event = store.library.competitions?.first { $0.played.contains { $0.id == match.id } }
      if let event { CompetitionButton(event: event) }
      if let owner = store.primaryPlayerID {
        PersonalResult(playerID: owner, matchID: match.id).id(match.id)
      }
      MatchShare(match: match, theme: gameTheme)
      if let issue = match.rematchIssue {
        Label(issue, systemImage: "person.2").font(.callout).foregroundStyle(Color.muted)
      } else {
        Button {
          store.rematch(match, board: board)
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
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.horizontalSizeClass) private var width
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var remaining: Int?
  let match: Match

  var body: some View {
    let time = (match.timer == nil ? nil : remaining) ?? match.seconds ?? 0
    let color = time <= 5 ? Color.negative : Color.ocean
    let running = (match.timer ?? 0) > 0
    let layout =
      (running && height != .compact && width != .regular) || textSize.isAccessibilitySize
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
          .font(.system(size: running ? (height == .compact ? 72 : 100) : 52, weight: .heavy, design: .rounded)).monospacedDigit()
          .frame(maxWidth: running ? .infinity : nil)
          .foregroundStyle(color).minimumScaleFactor(0.65).lineLimit(1)
      }
      ProgressView(value: min(1, Double(time) / Double(max(1, match.duration ?? time))))
        .tint(color).accessibilityHidden(true)
      Text(match.hint).font(running ? .headline : .footnote.weight(.medium)).foregroundStyle(time == 0 ? color : .muted)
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
            if store.run("view")?.view?.match?.timer == 0 { DartsSound.shared.play("alarm") }
            return
          }
          // Wake at the next visible second and recalculate from the saved deadline.
          let delay = min(1, max(0.01, interval - Double(seconds - 1) + 0.005))
          try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
      }
  }
}
