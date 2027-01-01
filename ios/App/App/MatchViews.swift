import SwiftUI

typealias FormValues = [String: String]

extension View {
  func matchBox(_ fill: Color = .paper, edge: Color = .clear, padding: CGFloat = 12)
    -> some View
  {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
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

struct TeamLineup: View {
  let names: [String]?
  var font: Font = .footnote.weight(.medium)

  var body: some View {
    if let names, !names.isEmpty {
      Text(names.joined(separator: " · ")).font(font).fixedSize(horizontal: false, vertical: true)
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
  @Binding var navigationVisible: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @AppStorage("outdoorMode") private var outdoorMode = false
  @Environment(\.scenePhase) private var phase
  @State private var revealed = 0
  @State private var revealPending = false
  private var outdoors: Bool { match.gameId == "petanque" || match.gameId == "molkky" }
  private var sunlight: Bool { outdoors && outdoorMode }
  private var revealing: Bool { revealPending && match.status == "finished" }
  private var conceal: Bool { match.suspense == true && (match.status != "finished" || revealing) }
  @State private var undoOffer: String?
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

  private var split: Bool {
    live && !entries.isEmpty && !textSize.isAccessibilitySize && !liveGrid
      && (!match.darts || manualDarts) && contentWidth >= (match.darts ? 680 : 720)
  }

  private var pinnedRound: Bool {
    live && !liveGrid && !match.darts && !match.round.isEmpty
      && !match.players.contains(where: \.active)
  }

  private var scoreSummary: some View {
    VStack(alignment: .leading, spacing: 12) {
      if match.status != "finished" && !countdown && !liveGrid { scoreStrip }
      if !countdown, let dealer = match.dealer {
        Label(L("Dealer") + " · " + dealer, systemImage: "rectangle.stack.fill")
          .font(.subheadline.bold())
      }
      if live && !liveGrid { context }
    }
  }

  private func scorecard(_ reader: ScrollViewProxy, editor: AnyView) -> some View {
    VStack(spacing: 0) {
      if live { turnBar }
      scrollingContent(reader, editor: editor)
    }
  }

  private func scrollingContent(_ reader: ScrollViewProxy, editor: AnyView) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 15) {
        if !countdown {
          banner
          if live && store.recapRevision == match.draftRevision { recap }
          if !revealing, let series = match.series {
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
        if revealing { revealResults }
        else if match.status == "finished" { results }
        let layout = split
          ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
          : AnyLayout(VStackLayout(spacing: 12))
        layout {
          if match.darts {
            DartsBoard(match: match, connected: connected, manual: manualDarts, theme: gameTheme)
              .frame(maxWidth: .infinity)
          } else if match.status != "finished" && !liveGrid {
            scoreSummary.frame(maxWidth: split ? contentWidth * 0.44 : .infinity)
          }
          if live && !entries.isEmpty { editor }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        if countdown {
          // Keep the timer and scoring controls above the team cards during a timed turn.
          scoreStrip
        } else {
          if !live && match.gameId == "yams" && !match.categories.isEmpty {
            YamsGrid(match: match, category: nil, selection: .constant(""))
          }
          if !conceal { TimelineButton(match: match) }
          if !revealing {
            MatchHistory(match: match) { reader.scrollTo("history-heading", anchor: .top) }
              .id(match.revision + ":" + appLanguage)
          }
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
          Button {
            reader.scrollTo("match-top", anchor: .top)
          } label: {
            Label(L("Back to top"), systemImage: "chevron.up").frame(minHeight: 44)
          }.font(.subheadline.bold()).frame(maxWidth: .infinity)
        }
      }.page().id("match-top")
    }
    .onChange(of: match.status) { status in
      if status == "finished" { reader.scrollTo("match-top", anchor: .top) }
    }
    .onChange(of: countdown) { started in
      if started { reader.scrollTo("match-top", anchor: .top) }
    }
  }

  var body: some View {
    ScrollViewReader { reader in
      ScoreEntry(match: match, entries: live ? entries : [], submit: submit) { editor in
        scorecard(reader, editor: editor)
      }.onReceive(
        NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)
      ) { _ in
        if live && match.gameId == "times-up" {
          // Keep the countdown and fixed score controls clear of the keyboard.
          reader.scrollTo(match.entryRevision, anchor: UnitPoint(x: 0.5, y: 0.85))
        }
      }
      // Handing off the board or restarting a timer changes the revision, not the score.
      .onChange(of: match.draftRevision) { draft in
        guard let current = store.library.match, current.id == match.id,
          current.draftRevision == draft, current.status == "in_progress", current.canUndo,
          current.latestIsScore
        else {
          undoOffer = nil
          return
        }
        undoOffer = current.revision
      }
      .task(id: undoOffer) {
        guard let revision = undoOffer else { return }
        do { try await Task.sleep(nanoseconds: voiceOver ? 12_000_000_000 : 5_000_000_000) }
        catch { return }
        if revision == undoOffer { undoOffer = nil }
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
        case .undo(let revision): undo(revision)
        }
      }
      Button(L("Back"), role: .cancel) {}
    }
    .onChange(of: phase) { phase in
      if phase == .background && live { store.recapRevision = match.draftRevision }
    }
    .onAppear {
      if live && match.suspense == true { revealPending = true }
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
        revealed = 0
        revealPending = match.suspense == true
        store.attachBoard(board, to: match)
      } else {
        // Keep the live link through the result screen, but ignore all throws.
        store.detachBoard(board, from: match)
        awakeMatch = ""
        UIApplication.shared.isIdleTimerDisabled = false
      }
    }

  }

  private func undo(_ revision: String) {
    guard live, store.openMatch == match.id, store.library.match?.revision == revision,
      let reply = store.run("undo", ["id": match.id, "revision": revision])
    else { return }
    undoOffer = nil
    if connected { board.corrected(reply) }
  }

  private var turnBar: some View {
    VStack(spacing: 2) {
      HStack(spacing: 8) {
        Button {
          store.selectionFeedback()
          navigationVisible.toggle()
        } label: {
          Image(systemName: navigationVisible ? "sidebar.left" : "line.3.horizontal")
            .font(.headline).frame(width: 44, height: 44)
            .background(Color.ocean.opacity(0.10), in: Circle())
        }
        .foregroundStyle(Color.ocean)
        .accessibilityLabel(navigationVisible ? L("Hide navigation") : L("Show navigation"))
        if manualDarts {
          DartEntryHeader(match: match, theme: gameTheme)
        } else if liveGrid {
          YamsTotals(match: match)
        } else if let player = match.players.first(where: \.active) {
          HStack(spacing: 10) {
            Avatar(name: player.name, photo: player.photo, size: 30, avatar: player.avatar,
              color: player.color)
            VStack(alignment: .leading, spacing: 1) {
              Text(player.name).font(.headline)
              if let member = player.member, !member.isEmpty {
                Text(member).font(.subheadline.weight(.medium)).foregroundStyle(Color.ocean)
              }
            }.lineLimit(2)
            Spacer(minLength: 0)
            Text(player.score).font((sunlight ? Font.largeTitle : .title2).bold().monospacedDigit())
              .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
          }
          .accessibilityElement(children: .combine)
          .accessibilityHint(L("Current player"))
          .accessibilityIdentifier("match.currentPlayer")
          .id(player.id).transition(.opacity)
        } else {
          Text(pinnedRound ? match.round : match.name).font(.headline).lineLimit(2)
          Spacer(minLength: 0)
        }
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.18),
        value: match.players.first(where: \.active)?.id)
      if let offered = undoOffer, offered == match.revision, match.canUndo {
        HStack(spacing: 6) {
          Label(L("Score saved"), systemImage: "checkmark.circle.fill")
            .foregroundStyle(Color.positive)
          Spacer(minLength: 0)
          Button { undo(offered) } label: {
            Label(L("Undo"), systemImage: "arrow.uturn.backward")
              .frame(minHeight: 44).contentShape(Rectangle())
          }
          .foregroundStyle(Color.ocean).accessibilityIdentifier("score.quickUndo")
        }.font(.footnote.bold())
      }
    }
    .frame(maxWidth: 1120).padding(.horizontal, 14).padding(.vertical, 4)
    .frame(maxWidth: .infinity).background(.regularMaterial)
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
      if live && outdoors {
        Button {
          outdoorMode.toggle()
        } label: {
          Label(L("Outdoor mode"), systemImage: sunlight ? "checkmark.circle.fill" : "sun.horizon.fill")
        }.buttonStyle(ScoreButton(primary: sunlight, compact: true))
          .accessibilityValue(sunlight ? L("On") : L("Off"))
          .accessibilityIdentifier("match.outdoor")
      }
      if live && conceal {
        Label(L("Totals hidden"), systemImage: "eye.slash").font(.subheadline.bold())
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
    action(L("Correct score"), icon: "arrow.uturn.backward") { command = .undo(revision: match.revision) }
      .disabled(!match.canUndo)
    action(L("Pause"), icon: "pause") {
      store.pause(match, board: board)
    }
    action(L("Cancel match"), icon: "xmark.circle", color: .negative) {
      command = .cancel(revision: match.revision)
    }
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
          selected ? .onOcean : color == .primary ? .ocean : color)
        Text(label).font(size == .regular ? .footnote.bold() : .caption.bold())
          .lineLimit(2).minimumScaleFactor(0.85)
      }
    }.buttonStyle(ScoreButton(primary: selected, color: color, compact: true, toolbar: true))
  }

  private var scoreStrip: some View {
    LazyVGrid(columns: [GridItem(textSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 138), spacing: 8)], spacing: 8) {
      ForEach(match.scoreRows) { player in
        if sunlight {
          VStack(alignment: .leading, spacing: 3) {
            HStack {
              if player.active { Image(systemName: "arrowtriangle.right.fill") }
              Text(player.name).font(.headline).lineLimit(2)
            }
            TeamLineup(names: player.memberNames, font: .subheadline.bold())
            Text(player.score).font(.system(.largeTitle, design: .rounded, weight: .black))
              .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            if let detail = player.detail, !detail.isEmpty { Text(detail).font(.subheadline.bold()) }
          }.frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(player.active ? Color.black : Color.white)
            .matchBox(player.active ? .yellow : .black, edge: .white)
            .accessibilityElement(children: .combine)
        } else {
          regularScore(player)
        }
      }
    }
    .padding(gameTheme == .standard || sunlight ? 0 : 10)
    .background {
      if gameTheme != .standard && !sunlight {
        RoundedRectangle(cornerRadius: 19).fill(gameTheme.gradient)
      }
    }
  }

  private func regularScore(_ player: Participant) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Avatar(
          name: player.name, photo: player.photo, size: 23, avatar: player.avatar,
          color: player.color)
        Text(player.rankedName).font(.footnote.bold()).lineLimit(textSize.isAccessibilitySize ? nil : 2)
        Spacer(minLength: 0)
        if player.winner { Image(systemName: "trophy.fill").foregroundStyle(.orange) }
        Text(player.score)
          .font(.system(.title2, design: .rounded, weight: .heavy).monospacedDigit())
          .foregroundStyle(player.active ? Color.ocean : Color.ink).lineLimit(1)
          .minimumScaleFactor(0.65).layoutPriority(1)
          .contentTransition(.numericText())
          .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: player.score)
      }
      TeamLineup(names: player.memberNames).foregroundStyle(Color.muted)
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
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: player.active)
  }

  private var recap: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label(L("Back in play"), systemImage: "clock.arrow.circlepath").font(.headline)
        Spacer()
        Button { store.recapRevision = nil } label: {
          Label(L("Close"), systemImage: "xmark").labelStyle(.iconOnly)
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
      }
      if let last = match.lastScore { Text(L("Last score") + " · " + last) }
      if let next = match.players.first(where: \.active) {
        Text(L("Current player") + " · " + [next.name, next.member].compactMap { $0 }.joined(separator: " · ")).bold()
      }
      if !match.round.isEmpty { Text(match.round) }
      if let waiting = match.waitForButton { Text(waiting) }
      if store.draft(for: match) != nil { Text(L("Entry in progress")).bold() }
    }.font(.subheadline).matchBox(Color.selected).accessibilityIdentifier("match.recap")
  }

  private var revealResults: some View {
    let places = Array(Set(match.players.map(\.resultPosition))).sorted(by: >)
    let visible = Set(places.prefix(revealed))
    let results = match.scoreRows.filter { visible.contains($0.resultPosition) }
    let hidden = match.players.filter { !visible.contains($0.resultPosition) }
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(L("Standings"), systemImage: "list.number").font(.headline)
        Spacer()
        Text("\(results.count) / \(match.players.count)").font(.headline.monospacedDigit())
      }
      ProgressView(value: Double(results.count), total: Double(match.players.count))
      Button {
        if revealed + 1 >= places.count { revealPending = false }
        else { revealed += 1 }
      } label: {
        Label(revealed + 1 >= places.count ? L("Reveal winners") : L("Reveal next place"),
          systemImage: "trophy.fill")
      }.buttonStyle(ScoreButton(primary: true)).accessibilityIdentifier("match.reveal")
      ForEach(results) { row in
        LabeledContent {
          Text(row.score)
        } label: {
          VStack(alignment: .leading, spacing: 3) {
            Text(row.rankedName)
            TeamLineup(names: row.memberNames).foregroundStyle(Color.muted)
          }
        }.font(.headline.monospacedDigit()).matchBox()
      }
      // Hidden players stay in their original seat order, never in finishing order.
      ForEach(hidden) { row in
        HStack(spacing: 10) {
          Avatar(name: row.name, photo: row.photo, size: 32, avatar: row.avatar, color: row.color)
          VStack(alignment: .leading, spacing: 3) {
            Text(row.name).font(.headline)
            TeamLineup(names: row.memberNames).foregroundStyle(Color.muted)
          }
          Spacer()
          Image(systemName: "lock.fill").foregroundStyle(Color.muted)
        }.matchBox().accessibilityElement(children: .combine)
          .accessibilityValue(L("Totals hidden"))
      }
    }
  }

  @ViewBuilder private var context: some View {
    if match.gameId == "times-up" {
      TurnClock(match: match)
    } else {
      let showRound = !pinnedRound && !match.round.isEmpty
      let showHint = !match.hint.isEmpty && match.gameId != "flip-7"
      if showRound || showHint {
        VStack(alignment: .leading, spacing: 7) {
          if showRound { Text(match.round).font(.subheadline.bold()) }
          if showHint {
            Text(match.hint).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
          }
        }.matchBox(Color.ocean.opacity(0.085))
      }
    }
  }

  private var results: some View {
    VStack(alignment: .leading, spacing: 12) {
      FinalPodium(match: match)
      let event = store.library.competitions?.first { $0.played.contains { $0.id == match.id } }
      if let event { CompetitionButton(event: event) }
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
      if let owner = store.primaryPlayerID {
        PersonalResult(playerID: owner, matchID: match.id).id(match.id)
      }
      MatchShare(match: match, theme: gameTheme)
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
      layout {
        Text(match.round).font(.subheadline.bold()).foregroundStyle(Color.muted)
          .frame(maxWidth: .infinity, alignment: .leading)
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
