import SwiftUI

private enum Drill: String, CaseIterable {
  case clock, targets, doubles, bobs27, shanghai, killer, halveIt, baseball
  case triples, checkout, sprint, lights, coach, ghost, x01, cricket

  var groupGame: Bool { [.clock, .targets, .shanghai, .killer, .halveIt, .baseball].contains(self) }

  var bot: Bool { self == .x01 || self == .cricket }
  var timed: Bool { self == .sprint || self == .lights }

  var title: String {
    switch self {
    case .clock: L("Around the clock")
    case .targets: L("Target practice")
    case .shanghai: L("Shanghai")
    case .killer: L("Killer")
    case .halveIt: L("Halve-It")
    case .baseball: L("Baseball")
    case .doubles: L("Doubles")
    case .bobs27: L("Bob’s 27")
    case .triples: L("Triples")
    case .checkout: L("Checkout challenge")
    case .sprint: L("Timed scoring")
    case .lights: L("Light challenge")
    case .coach: L("Personal coach")
    case .ghost: L("Ghost opponent")
    case .x01: L("X01 vs. computer")
    case .cricket: L("Cricket vs. computer")
    }
  }

  var hint: String {
    switch self {
    case .targets:
      L(
        "Pick up to 12 targets in order. Each player gets three darts per target and one point per exact hit. Play solo or add players to compare results."
      )
    case .clock: L("Hit 1 through 20 in order, then either bull. Any multiplier counts.")
    case .shanghai:
      L(
        "Play 1 to 7. Only the current number scores. A single, double and triple in one visit win immediately."
      )
    case .killer:
      L(
        "Hit your assigned double to arm. Each double you hit then costs its owner one of three lives, including your own. Last survivor wins."
      )
    case .halveIt:
      L(
        "Score freely once, then aim at 20, 19, any double, 18, 17, any triple, 16, 15 and bull. Three misses halve your score, rounded down."
      )
    case .baseball:
      L(
        "Play nine innings, from 1 to 9. On the current number, earn one run per single, two per double or three per triple."
      )
    case .doubles: L("Hit D1 through D20, then the double bull.")
    case .bobs27:
      L(
        "Start with 27 points. Throw three darts at each double from D1 to D20, then the double bull. Add the double’s value for each hit. Miss all three and subtract its value once. Stay at or above zero to win."
      )
    case .triples: L("Hit T1 through T20 in order.")
    case .checkout:
      L("Finish in three darts or fewer, ending on a double. Each failed visit resets the target.")
    case .sprint: L("Score as many points as possible before time runs out.")
    case .lights:
      L(
        "Every dart changes the target. Yellow accepts any ring. After 3 hits, aim for green doubles. After 6, aim for purple triples. Each hit earns one point."
      )
    case .coach:
      L("Hit each target in order, then repeat the circuit. Any ring counts for a plain number.")
    case .ghost:
      L(
        "Pick a winning leg. You throw first, then the ghost replays one recorded visit after each of yours."
      )
    case .x01: L("You start. The computer plays after each visit. Reach exactly zero to win.")
    case .cricket:
      L(
        "Close 20 through 15 and the bull with three marks each. Finish with at least as many points as the computer."
      )
    }
  }
}

private struct PracticeActionLabel: LabelStyle {
  let stacked: Bool

  func makeBody(configuration: Configuration) -> some View {
    let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 7))
    return layout {
      configuration.icon.font(.body.weight(.medium))
      configuration.title.font(stacked ? .caption.bold() : .footnote.bold())
        .minimumScaleFactor(0.85)
    }
  }
}

struct DartsLab: View {
  let game: GameListing
  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Environment(\.dynamicTypeSize) private var textSize
  @AppStorage("gameTheme") private var theme = GameTheme.standard
  @State private var keepAwake = false
  @AppStorage("dartsPractice.v1") private var saved = ""
  @State private var ghosts = [DartLabView.Ghost]()
  @State private var coaches = [DartLabView.Coach]()
  @State private var ghostID = ""
  @State private var coachID = ""
  private var session: DartLabView.Practice? { store.practiceSession }
  @State private var drill = Drill.clock.rawValue
  @State private var seconds = "0"
  @State private var level = "progressive"
  @State private var players = [String]()
  @State private var history: DartLabView.History?
  @State private var historyFailed = false
  @State private var startScore = "301"
  @State private var finish = "40"
  @State private var doubleOut = true
  @State private var multiplier = 1
  @State private var targets: [Int] = []
  @State private var confirm = false
  @State private var failed = false
  @State private var token = UUID().uuidString

  private var mode: Drill { Drill(rawValue: drill) ?? .clock }
  private var timedOption: Bool {
    !mode.bot && mode != .ghost && (!mode.groupGame || (mode == .clock && players.count < 2))
  }
  private var missing: Bool {
    (mode == .ghost && ghostID.isEmpty) || (mode == .coach && coachID.isEmpty)
      || (mode == .killer && players.count < 2) || (mode == .targets && targets.isEmpty)
  }
  private var ownsBoard: Bool { board.matchID == token }
  private var connection: GranBoard.Status { ownsBoard ? board.status : .idle }
  private var available: Bool {
    store.library.active == nil && store.openMatch == nil && (board.matchID == nil || ownsBoard)
  }

  private var active: Bool { session?.status == "active" }

  var body: some View {
    VStack(spacing: 0) {
      header
      GeometryReader { area in
        let wide = session != nil && PageLayout.wide(area.size.width - 28, textSize)
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if failed {
              Label(
                L("Cannot load this entry. Try again or start a new session."),
                systemImage: "exclamationmark.triangle"
              ).foregroundStyle(Color.negative)
            }
            if let session { practice(session, wide: wide) } else { setup }
            if historyFailed {
              Text(L("Practice history is unavailable.")).foregroundStyle(Color.negative)
            }
            if !active, let history, !history.points.isEmpty {
              PracticeHistory(history: history)
            }
          }
          .frame(maxWidth: wide ? .infinity : 650).frame(maxWidth: .infinity).page()
        }.id(session?.mode ?? "setup").scrollDismissesKeyboard(.interactively)
      }
    }
    .background {
      Color.canvas
      if theme != .standard { theme.gradient.opacity(0.06) }
    }
    .onAppear {
      if players.isEmpty, let id = store.primaryPlayerID { players = [id] }
      if !saved.isEmpty { send("resume") }
    }
    .onChange(of: available) { if !$0 { stop() } }
    .onChange(of: keepAwake && active && store.foreground) {
      UIApplication.shared.isIdleTimerDisabled = $0
    }
    .onDisappear {
      UIApplication.shared.isIdleTimerDisabled = false
      stop()
    }
    .alert(L("Replace this practice session?"), isPresented: $confirm) {
      Button(L("Keep practicing"), role: .cancel) {}
      Button(L("New session"), role: .destructive) { reset() }
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      GameIcon(id: game.id, size: 40)
      VStack(alignment: .leading, spacing: 2) {
        Text(game.name).font(.headline).accessibilityAddTraits(.isHeader)
        if session != nil {
          Text(mode.title).font(.subheadline.bold()).foregroundStyle(Color.ocean)
        }
      }
      Spacer(minLength: 0)
      if active {
        Button { keepAwake.toggle() } label: {
          Label(L("Keep screen awake"), systemImage: keepAwake ? "sun.max.fill" : "sun.max")
            .labelStyle(.iconOnly)
        }.buttonStyle(ScoreButton(primary: keepAwake)).frame(width: 44)
          .accessibilityValue(keepAwake ? L("On") : L("Off"))
      }
      Button { store.practiceOpen = false } label: {
        Label(L("Done"), systemImage: "xmark").labelStyle(.iconOnly)
      }.buttonStyle(ScoreButton()).frame(width: 44)
    }
    .frame(maxWidth: 1120).padding(.horizontal, 14).padding(.vertical, 6)
    .frame(maxWidth: .infinity).background(.regularMaterial)
  }

  private func send(_ action: String, _ values: [String: String] = [:]) {
    do {
      let result = try store.dartsLab(action, values, saved)
      failed = false
      if let ghosts = result.ghosts, let coaches = result.coaches {
        self.ghosts = ghosts
        self.coaches = coaches
        if !ghosts.contains(where: { $0.id == ghostID }) { ghostID = ghosts.first?.id ?? "" }
        if !coaches.contains(where: { $0.id == coachID }) { coachID = coaches.first?.id ?? "" }
      }
      guard let session = result.session, let data = result.data else { return }
      saved = data
      drill = session.mode
      if mode.bot { level = session.progressive ? "progressive" : String(session.level) }
      if session.status != "active" || action == "undo" { loadHistory(data: data) }
      if session.mode == "x01" {
        startScore = String(session.start)
        doubleOut = session.doubleOut
      } else if session.mode == "checkout" {
        finish = String(session.start)
      }
      if mode == .targets {
        multiplier = session.target.hasPrefix("D") ? 2 : session.target.hasPrefix("T") ? 3 : 1
      } else {
        multiplier = mode == .bobs27 ? 2 : 1
      }
      if ownsBoard {
        board.feedback(lights: result.boardWrites, sound: result.sound, audienceSound: result.audienceSound, game: "darts-practice")
        if session.status != "active" { board.finish() }
      } else {
        DartsSound.shared.play(result.sound, audienceSound: result.audienceSound, game: "darts-practice")
      }
    } catch { failed = true }
  }

  private func reset() {
    stop()
    saved = ""
    store.practiceSession = nil
    failed = false
  }

  private func stop() {
    guard ownsBoard else { return }
    board.onFrame = nil
    board.stop()
  }

  private func toggle() {
    if connection.controlsScoring { return stop() }
    guard available else { return }
    board.onFrame = { [weak store, weak board] frame in
      guard let store, let board, store.foreground, board.matchID == token,
        board.status == .connected, available, session?.status == "active"
      else { return }
      send("board", ["frame": frame])
    }
    board.toggle(token)
  }

  private var boardButton: some View {
    Button(action: toggle) {
      Label(
        connection.connecting
          ? L("Connecting…") : connection == .connected ? L("Disconnect") : L("GranBoard"),
        systemImage: connection == .connected
          ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
    }.buttonStyle(ScoreButton(primary: connection.controlsScoring))
  }

  @ViewBuilder private var boardNotice: some View {
    if !available {
      Text(L("Pause your match to use the board for practice.")).helpText()
    } else if connection == .failed {
      Text(L("Could not connect. Check Bluetooth and permissions.")).foregroundStyle(Color.negative)
    }
  }

  private func scores(_ values: [Int]) -> [Choice] {
    values.map { Choice(id: String($0), name: String($0)) }
  }

  private var historyKey: String { "dartsPractice.history." + drill }
  private var records: String { UserDefaults.standard.string(forKey: historyKey) ?? "" }

  private func loadHistory(data: String = "") {
    do {
      history = try store.dartsLab("history", ["mode": drill, "history": records], data).history
      if !data.isEmpty, let history {
        UserDefaults.standard.set(history.records, forKey: historyKey)
      }
      historyFailed = false
    } catch {
      history = nil
      historyFailed = true
    }
  }

  private func prepare() {
    loadHistory()
    if mode.timed && seconds == "0" { seconds = "60" }
    if mode == .ghost || mode == .coach { send("plans") }
  }

  private func recording(_ item: DartLabView.Ghost) -> Choice {
    let game = item.cricket ? "Cricket" : String(item.start)
    let stamp = try? Date(
      item.date, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    let date = stamp?.formatted(date: .numeric, time: .shortened) ?? String(item.date.prefix(10))
    return Choice(id: item.id, name: "\(item.name) · \(game) #\(item.leg) · \(date)")
  }

  @ViewBuilder private var recordings: some View {
    if let ghost = ghosts.first(where: { $0.id == ghostID }) {
      ChoiceMenu(title: L("Recorded leg"), choices: ghosts.map(recording), selected: $ghostID)
      let rules =
        ghost.cricket
        ? (ghost.points ? L("Cricket with points") : L("Cricket without points"))
        : (ghost.doubleOut ? L("Double out") : L("Straight out"))
      metric(rules, L("Visits") + " · \(ghost.count)")
      if ghost.points {
        Text(
          L("The ghost repeats the same darts. Cricket points depend on which targets you close.")
        ).helpText()
      }
    } else {
      Text(L("Finish an X01 or Cricket match to replay a winning leg of up to 100 visits."))
        .helpText()
    }
  }

  @ViewBuilder private var personalPlan: some View {
    if let coach = coaches.first(where: { $0.id == coachID }) {
      ChoiceMenu(
        title: L("Player"), choices: coaches.map { Choice(id: $0.id, name: $0.name) },
        selected: $coachID)
      ForEach([2, 1], id: \.self) { factor in
        let rows = coach.targets.filter { $0.multiplier == factor }
        if !rows.isEmpty {
          Text(factor == 2 ? L("Missed double finishes") : L("Least hit sectors")).font(
            .footnote.bold())
          HStack {
            ForEach(rows, id: \.sector) { row in
              let name = row.sector == 25 ? "Bull" : String(row.sector)
              score(
                factor == 2 ? "\(row.missed) / \(row.attempts)" : "\(row.hits) " + L("Hits"),
                factor == 2 ? "D" + name : name)
            }
          }
        }
      }
    } else {
      Text(L("Finish a match with individual dart entries to get a personal drill.")).helpText()
    }
  }

  private func computerLevel(_ level: Int) -> String {
    level == 1 ? L("Beginner") : level == 2 ? L("Intermediate") : L("Expert")
  }

  @ViewBuilder private var roster: some View {
    if store.library.players.isEmpty {
      if mode == .killer {
        Text(L("Add at least two profiles in Players to play Killer.")).helpText()
      }
    } else {
      DisclosureGroup(
        (mode == .targets ? L("Challenge players") : L("Playing order")) + " · "
          + (players.isEmpty ? L("Solo") : "\(players.count) / 8")
      ) {
        ForEach(store.library.players) { player in
          let place = players.firstIndex(of: player.id)
          Button {
            if let place {
              players.remove(at: place)
            } else if players.count < 8 {
              players.append(player.id)
            }
          } label: {
            HStack {
              Image(systemName: place == nil ? "circle" : "checkmark.circle.fill")
              Text(player.name)
              Spacer()
              if let place { Text(String(place + 1)).bold() }
            }.frame(minHeight: 40).contentShape(Rectangle())
          }
          .disabled(place == nil && players.count >= 8)
          .accessibilityAddTraits(place == nil ? [] : .isSelected)
        }
      }
      if mode == .killer && players.count < 2 { Text(L("Choose 2 to 8 players.")).helpText() }
    }
  }

  @ViewBuilder private var setup: some View {
    VStack(alignment: .leading, spacing: 14) {
      ChoiceMenu(
        title: L("Challenge"),
        choices: Drill.allCases.map { Choice(id: $0.rawValue, name: $0.title) }, selected: $drill
      )
      .onAppear { prepare() }
      .onChange(of: drill) { _ in prepare() }
      Text(mode.hint).helpText()
      if mode.groupGame { roster }
      if mode == .targets {
        metric(L("Target sequence"), "\(targets.count) / 12")
        if !targets.isEmpty {
          Text(targets.map(targetLabel).joined(separator: " · ")).font(.headline).foregroundStyle(Color.ocean)
        }
        practicePad(selecting: true)
      }
      if mode == .ghost { recordings }
      if mode == .coach { personalPlan }
      if mode == .checkout {
        ChoiceMenu(
          title: L("Target"), choices: scores([24, 32, 40, 50, 62, 81, 87, 100, 121, 170]),
          selected: $finish)
      }
      if mode == .x01 {
        ChoiceMenu(
          title: L("Starting score"), choices: scores([101, 201, 301, 401, 501, 601, 701]),
          selected: $startScore)
        Toggle(L("Double out"), isOn: $doubleOut)
      }
      if mode.bot {
        ChoiceMenu(
          title: L("Opponent level"),
          choices: [
            Choice(id: "progressive", name: L("Progressive")),
            Choice(id: "1", name: L("Beginner")), Choice(id: "2", name: L("Intermediate")),
            Choice(id: "3", name: L("Expert")),
          ], selected: $level)
        if level == "progressive" {
          Text(
            L("Win to move up one level. Lose to move down.") + " · "
              + computerLevel(history?.nextLevel ?? 1)
          ).helpText()
        }
      } else if timedOption && !missing {
        ChoiceMenu(
          title: L("Time limit"),
          choices: [0, 30, 60, 120, 180]
            .filter { $0 != 0 || !mode.timed }
            .map { Choice(id: String($0), name: $0 == 0 ? L("No timer") : "\($0) s") },
          selected: $seconds)
        if seconds != "0" {
          Text(L("The clock keeps running if you leave this screen.")).helpText()
        }
      }
    }.card()
    if !missing || ownsBoard {
      if available { boardButton }
      boardNotice
    }
    Button {
      send(
        "start",
        [
          "mode": drill, "level": mode.bot ? level : "2", "seconds": timedOption ? seconds : "0",
          "players": String(
            decoding: (try? JSONEncoder().encode(players)) ?? Data(), as: UTF8.self),
          "history": mode.bot ? records : "",
          "targets": targets.map(String.init).joined(separator: ","),
          "ghost": ghostID, "coach": coachID,
          "start": mode == .checkout ? finish : startScore, "doubleOut": String(doubleOut),
        ])
    } label: {
      Label(L("Start practice"), systemImage: "play.fill")
    }
    .buttonStyle(ActionStyle(primary: true)).disabled(connection.connecting || missing)
    Text(L("Practice history stays on this device. It does not change match standings."))
      .helpText()
  }

  @ViewBuilder private func practice(_ round: DartLabView.Practice, wide: Bool) -> some View {
    let manual = active && !connection.controlsScoring
    ShortcutGrid(compact: !textSize.isAccessibilitySize) {
      if active || (round.darts > 0 && round.status != "expired") {
        Button { send("undo") } label: {
          Label(L("Undo"), systemImage: "arrow.uturn.backward")
        }.buttonStyle(ScoreButton()).disabled(round.darts == 0)
      }
      Button {
        if active { confirm = true } else { reset() }
      } label: {
        Label(L("New session"), systemImage: "arrow.clockwise")
      }.buttonStyle(ScoreButton())
      if active && available { boardButton }
    }
    .labelStyle(PracticeActionLabel(stacked: !wide && !textSize.isAccessibilitySize))
    .groupedControls()
    if active { boardNotice }

    let layout = wide
      ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
      : AnyLayout(VStackLayout(spacing: 12))
    layout {
      VStack(alignment: .leading, spacing: 12) {
        practiceScore(round)
        if round.goal > 0 || mode == .lights {
          metric(L("Target accuracy"), round.darts > 0 ? percent(round.hits, round.darts) : "—")
        }
        if active && round.waiting && !manual {
          Label(L("Press the board button to continue."), systemImage: "button.programmable")
            .font(.headline)
        }
      }.frame(maxWidth: .infinity)
      if manual {
        VStack(spacing: 12) {
          if round.waiting {
            Button { send("next") } label: {
              Label(L("Next visit"), systemImage: "arrow.right")
            }.buttonStyle(ScoreButton(primary: true))
          } else {
            practicePad(selecting: false)
          }
        }.frame(maxWidth: .infinity)
      } else if round.darts > 0 {
        HitMap(rows: round.distribution)
      }
    }
    if manual && round.darts > 0 { HitMap(rows: round.distribution) }
  }

  private func practiceScore(_ round: DartLabView.Practice) -> some View {
    let rival = mode == .ghost ? (round.source ?? L("Ghost opponent")) : L("Computer")
    return VStack(alignment: .leading, spacing: 10) {
      if active, let deadline = round.deadline {
        Countdown(end: Date(timeIntervalSince1970: deadline / 1000)) { send("resume") }
      }
      if mode == .ghost {
        let rules =
          round.game == "cricket"
          ? (round.cricketPoints ? L("Cricket with points") : L("Cricket without points"))
          : "\(round.start) · " + (round.doubleOut ? L("Double out") : L("Straight out"))
        metric(rules, L("Visits") + " · \(round.visits)/\(round.visitCount)")
      } else if mode == .coach, let source = round.source {
        Text(source).helpText()
      } else if mode.bot {
        let difficulty =
          (round.progressive ? L("Progressive") + " · " : "") + computerLevel(round.level)
        let format =
          mode == .cricket
          ? "" : " · " + String(round.start) + (round.doubleOut ? " · " + L("Double out") : "")
        Text(difficulty + format).helpText()
      }
      if let table = round.table {
        gameTable(table, active: active, waiting: round.waiting, aim: round.target)
      } else {
        if !active {
          Label(
            result(round.status),
            systemImage: round.status == "won" ? "trophy.fill" : "flag.checkered"
          )
          .font(.title2.bold()).foregroundStyle(Color.ocean)
        }
        HStack {
          if mode == .bobs27 {
            score(L("Score"), String(round.score))
            score(L("Target"), round.target.isEmpty ? "—" : round.target)
            score(L("Visits"), "\(round.visits)/\(round.visitCount)")
          } else if round.goal > 0 || mode == .lights {
            score(
              L("Target"), round.target.isEmpty ? (round.status == "won" ? "✓" : "—") : round.target
            )
            score(L("Hits"), mode == .lights ? String(round.hits) : "\(round.hits)/\(round.goal)")
          } else {
            score(mode.bot || mode == .ghost ? L("You") : L("Score"), String(round.score))
            if mode.bot || mode == .ghost { score(rival, String(round.opponent)) }
          }
          if mode != .bobs27 { score(L("Darts"), String(round.darts)) }
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
        .background(theme.gradient, in: RoundedRectangle(cornerRadius: 16))
      }
      if mode == .bobs27 {
        metric(L("Hits"), round.darts == 0 ? "—" : "\(round.hits)/\(round.darts)")
      }
      if round.game == "cricket" {
        cricketRow("", ["20", "19", "18", "17", "16", "15", "Bull"], .muted)
        cricketRow(L("You"), round.marks.map(String.init), .ocean).accessibilityLabel(
          L("You") + " " + round.marks.map(String.init).joined(separator: ", "))
        cricketRow(rival, round.opponentMarks.map(String.init), .ink).accessibilityLabel(
          rival + " " + round.opponentMarks.map(String.init).joined(separator: ", "))
      }
      // Keep every keypad row under the same finger throughout a visit.
      if active && (round.game == "x01" || mode == .checkout) {
        Label(
          round.checkout.isEmpty ? "—" : round.checkout.joined(separator: " → "),
          systemImage: "target"
        )
        .font(.headline).foregroundStyle(Color.ocean).lineLimit(1).minimumScaleFactor(0.65)
      }
      metric(
        round.bust ? L("Bust") : round.table == nil ? L("You") : L("Darts"), visit(round.recent)
      )
      .foregroundStyle(round.bust ? Color.negative : .ink)
      if mode.bot || mode == .ghost { metric(rival, visit(round.reply)) }
    }.matchBox()
  }

  @ViewBuilder private func gameTable(
    _ table: DartLabView.Table, active: Bool, waiting: Bool, aim: String
  )
    -> some View
  {
    if active {
      let target: String =
        switch table.goal {
        case _ where mode == .targets: aim
        case -2: L("Double")
        case -3: L("Triple")
        case 0: mode == .killer ? L("Rival doubles") : L("Free scoring")
        case 25: "Bull"
        default: (mode == .killer ? "D" : "") + String(table.goal)
        }
      metric(
        table.rounds > 0 ? "\(table.round) / \(table.rounds)" : L("Target"), waiting ? "—" : target)
    } else {
      Label(
        table.players.contains(where: { $0.winner }) ? L("Finished") : L("300 darts reached"),
        systemImage: "flag.checkered"
      )
      .font(.headline)
    }
    if mode == .targets { Text(L("Target accuracy")).font(.caption.bold()).foregroundStyle(Color.muted) }
    ForEach(table.players.indices, id: \.self) { i in
      let player = table.players[i]
      let current = active && i == table.index
      HStack {
        Image(
          systemName: player.winner ? "trophy.fill" : current ? "arrow.right.circle.fill" : "circle"
        )
        Text(player.name.isEmpty ? L("You") : player.name)
        if mode == .killer {
          Text("D\(player.number)").bold()
          if player.armed && player.score > 0 {
            Image(systemName: "scope").accessibilityLabel(L("Armed"))
          }
        }
        Spacer()
        if mode == .targets {
          Text("\(player.score)/\(player.attempts)").monospacedDigit()
          Text(player.attempts > 0 ? percent(player.score, player.attempts) : "—")
            .font(.headline).monospacedDigit()
        } else {
          Text(String(player.score)).font(.title3.bold()).monospacedDigit()
        }
        if mode == .killer { Image(systemName: "heart.fill") }
      }
      .foregroundStyle(current || player.winner ? Color.ocean : Color.ink)
    }
  }

  private func visit(_ darts: [String]) -> String {
    darts.isEmpty ? "— · — · —" : darts.joined(separator: " · ")
  }

  private func result(_ status: String) -> String {
    switch status {
    case "won": L("You won!")
    case "lost" where mode == .bobs27: L("Below zero")
    case "lost": mode == .ghost ? L("Ghost won") : L("Computer won")
    case "draw": L("Replay ended without a winner")
    case "expired": L("Time’s up")
    default: L("300 darts reached")
    }
  }

  private func score(_ title: String, _ value: String) -> some View {
    let playing = session != nil
    return VStack(spacing: 4) {
      Text(title).font(.caption.bold()).foregroundStyle(playing ? .white.opacity(0.85) : Color.muted)
      Text(value).font(.system(playing ? .largeTitle : .title, design: .rounded, weight: .heavy))
        .foregroundStyle(playing ? Color.white : Color.ocean).minimumScaleFactor(0.6)
        .lineLimit(1)
    }.monospacedDigit().frame(maxWidth: .infinity)
  }

  private func cricketRow(_ heading: String, _ values: [String], _ color: Color) -> some View {
    HStack(spacing: 2) {
      Text(heading).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
        .frame(width: 66, alignment: .leading)
      ForEach(values.indices, id: \.self) { i in
        Text(values[i]).lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: .infinity)
      }
    }.font(.subheadline.bold()).monospacedDigit().foregroundStyle(color)
  }

  private func targetLabel(_ code: Int) -> String {
    let bed = code / 10 == 25 ? L("Bull") : String(code / 10)
    return (code % 10 == 2 ? "D" : code % 10 == 3 ? "T" : "") + bed
  }

  @ViewBuilder private func practicePad(selecting: Bool) -> some View {
    Picker(L("Score"), selection: $multiplier) {
      Text(L("Single")).tag(1)
      Text(L("Double")).tag(2)
      Text(L("Triple")).tag(3)
    }.pickerStyle(.segmented)
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5), spacing: 7) {
      ForEach(1...20, id: \.self) { digit in dart(String(digit), digit, multiplier, selecting) }
    }
    HStack {
      if !selecting { dart(L("Miss"), 0, 1, false) }
      dart(L("Bull"), 25, 1, selecting)
      dart(L("Double bull"), 25, 2, selecting)
    }
  }

  private func dart(_ title: String, _ number: Int, _ factor: Int, _ selecting: Bool) -> some View {
    let code = number * 10 + factor
    let selected = targets.firstIndex(of: code)
    let lit: Bool = switch mode {
    case .targets where selecting: selected != nil
    case .targets, .bobs27: session?.target == targetLabel(code)
    case .lights: session?.target.filter(\.isNumber) == String(number)
    default: false
    }
    let unavailable = selecting && selected == nil && targets.count >= 12
    return Button {
      if !selecting {
        send("throw", ["sector": String(number), "multiplier": String(factor)])
      } else if let selected {
        targets.remove(at: selected)
      } else {
        targets.append(code)
      }
    } label: {
      Text(title).font(.headline).minimumScaleFactor(0.65).lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(lit ? Color.onOcean : .ink)
        .background(lit ? Color.ocean : Color.selected, in: RoundedRectangle(cornerRadius: 13))
    }
    .buttonStyle(.plain).accessibilityAddTraits(lit ? .isSelected : [])
    .disabled(unavailable).opacity(unavailable ? 0.45 : 1)
  }

}

private struct PracticeHistory: View {
  let history: DartLabView.History

  private var label: String {
    switch history.metric {
    case "wins": L("Win rate · last 5 sessions")
    case "darts": L("Darts")
    case "accuracy": L("Target accuracy")
    default: L("Score")
    }
  }

  private func value(_ point: DartLabView.History.Point) -> String {
    String(point.value) + (history.metric == "accuracy" || history.metric == "wins" ? "%" : "")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(L("Practice history")).font(.headline)
      if let latest = history.points.last { metric(label, value(latest)) }
      if history.points.count > 1 {
        Canvas { context, size in
          let values = history.points.map(\.value)
          let low = values.min() ?? 0
          let span = max(1, (values.max() ?? 0) - low)
          var line = Path()
          for (i, value) in values.enumerated() {
            let x = 4 + (size.width - 8) * CGFloat(i) / CGFloat(values.count - 1)
            let y = size.height - 4 - (size.height - 8) * CGFloat(value - low) / CGFloat(span)
            let point = CGPoint(x: x, y: y)
            if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            context.fill(
              Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(.ocean)
            )
          }
          context.stroke(line, with: .color(.ocean), lineWidth: 2)
        }.frame(height: 75).accessibilityHidden(true)
      }
      DisclosureGroup(L("Sessions") + " · \(history.points.count)") {
        ForEach(history.points.reversed()) { point in
          let date = Date(timeIntervalSince1970: point.date / 1000)
          metric(date.formatted(date: .numeric, time: .shortened), value(point))
        }
      }
    }.card()
  }
}

private func metric(_ key: String, _ value: String) -> some View {
  HStack {
    Text(key).foregroundStyle(Color.muted)
    Spacer()
    Text(value).fontWeight(.semibold).monospacedDigit()
  }.font(.subheadline)
}

private func percent(_ value: Int, _ total: Int) -> String {
  (Double(value) / Double(max(total, 1))).formatted(.percent.precision(.fractionLength(1)))
}

struct DartsStatistics: View {
  @EnvironmentObject private var store: ScoreStore
  let selectedPlayer: Choice?
  @State private var player = ""
  @State private var reports = [DartLabView.Report]()
  @State private var choices = [Choice]()
  @State private var failed = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if failed {
          Label(
            L("Could not load darts statistics."),
            systemImage: "exclamationmark.triangle"
          ).foregroundStyle(Color.negative)
        } else {
          statistics
        }
      }.frame(maxWidth: 650).page()
    }
    .background(Color.canvas)
    .onAppear {
      do {
        reports = try store.dartsLab("stats", [:], "").reports ?? []
        choices = dartsReportChoices(
          reports.map { Choice(id: $0.id, name: $0.name) }, selected: selectedPlayer)
        player = choices.first?.id ?? ""
        failed = false
      } catch { failed = true }
    }
  }

  @ViewBuilder private var statistics: some View {
    if !choices.isEmpty {
      ChoiceMenu(title: L("Player"), choices: choices, selected: $player)
    }
    if let row = reports.first(where: { $0.id == player }) {
      VStack(alignment: .leading, spacing: 12) {
        if let ppr = row.ppr {
          trend(L("PPR · X01 points per visit"), ppr, row.pprTrend)
          metric(L("Best X01 visit"), String(row.bestVisit))
          metric(L("Highest checkout"), String(row.bestFinish))
        }
        if let mpr = row.mpr { trend(L("MPR · Cricket marks per visit"), mpr, row.mprTrend) }
        Text(
          L(
            "Last eight matches, most recent on the right. Visit totals count toward PPR but cannot place an impact."
          )
        ).helpText()
      }.card()
      if row.darts > 0 {
        VStack(alignment: .leading, spacing: 10) {
          metric(L("Darts"), String(row.darts))
          metric(L("On-board rate"), percent(row.darts - row.misses, row.darts))
          metric(L("Doubles"), String(row.doubles) + " · " + percent(row.doubles, row.darts))
          metric(L("Triples"), String(row.triples) + " · " + percent(row.triples, row.darts))
          if row.attempts > 0 {
            metric(
              L("Double-out success"),
              "\(row.finishes)/\(row.attempts) · " + percent(row.finishes, row.attempts))
            Text(L("Each dart thrown with a possible one-dart double finish counts as a chance."))
              .helpText()
          }
        }.card()
        HitMap(rows: row.distribution)
      } else {
        Text(L("Enter individual darts to see your hit map.")).helpText()
      }
    } else {
      Text(L("Finish a game of X01 or Cricket to see your stats.")).helpText().card()
    }
  }

  @ViewBuilder private func trend(_ title: String, _ average: Double, _ values: [Double])
    -> some View
  {
    metric(title, average.formatted(.number.precision(.fractionLength(2))))
    if values.count > 1 {
      let peak = max(values.max() ?? 1, 0.01)
      HStack(alignment: .bottom, spacing: 6) {
        ForEach(values.indices, id: \.self) { index in
          VStack {
            Text(values[index].formatted(.number.precision(.fractionLength(0...2))))
              .font(.caption2).minimumScaleFactor(0.55).lineLimit(1)
            RoundedRectangle(cornerRadius: 5).fill(Color.ocean)
              .frame(height: max(2, values[index] / peak * 62))
          }
        }
      }
    }
  }
}

private struct Countdown: View {
  let end: Date
  let expire: () -> Void
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let left = max(0, Int(ceil(end.timeIntervalSince(context.date))))
      Label(String(format: "%d:%02d", left / 60, left % 60), systemImage: "timer")
        .font(.headline).monospacedDigit().foregroundStyle(Color.ocean)
    }.task(id: end) {
      while end.timeIntervalSinceNow > 0 {
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
      }
      expire()
    }
  }
}

private struct HitMap: View {
  let rows: [[Int]]
  private let order = [20, 1, 18, 4, 13, 6, 10, 15, 2, 17, 3, 19, 7, 16, 8, 11, 14, 9, 12, 5]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label(L("Hit map"), systemImage: "target").font(.headline)
        Spacer()
        Text(L("Miss") + " · \(rows[0][0])").font(.subheadline)
      }
      Canvas { context, size in
        let peak = max(1, rows.dropFirst().flatMap { $0 }.max() ?? 1)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let scale = min(size.width, size.height) * 0.45
        func heat(_ count: Int, _ empty: Double) -> Color {
          guard count > 0 else { return .init(white: empty) }
          let ratio = sqrt(Double(count) / Double(peak))
          return Color(red: 1, green: 0.87 - 0.60 * ratio, blue: 0.30 - 0.17 * ratio)
        }
        func circle(_ radius: CGFloat, _ color: Color) {
          let point = center.x - scale * radius
          let top = center.y - scale * radius
          let bounds = CGRect(
            x: point, y: top, width: radius * scale * 2, height: radius * scale * 2)
          context.fill(Path(ellipseIn: bounds), with: .color(color))
        }
        circle(1.11, Color(white: 0.09))
        for (index, digit) in order.enumerated() {
          let angle = Double(index) * 18 - 90
          func band(_ radius: CGFloat, _ width: CGFloat, _ col: Int) {
            var path = Path()
            path.addArc(
              center: center, radius: scale * radius, startAngle: .degrees(angle - 8.6),
              endAngle: .degrees(angle + 8.6), clockwise: false)
            let shade = (index.isMultiple(of: 2) == (col == 0)) ? 0.21 : 0.32
            context.stroke(
              path, with: .color(heat(rows[digit][col], shade)), lineWidth: width * scale)
          }
          band(0.86, 0.08, 1)
          band(0.68, 0.26, 0)
          band(0.50, 0.075, 2)
          band(0.30, 0.30, 0)
          let radians = angle * Double.pi / 180
          let point = CGPoint(
            x: center.x + cos(radians) * scale, y: center.y + sin(radians) * scale)
          context.draw(
            Text(String(digit)).font(.system(size: scale * 0.095, weight: .bold)).foregroundColor(
              .white), at: point)
        }
        circle(0.14, heat(rows[21][0], 0.35))
        circle(0.07, heat(rows[21][1], 0.18))
      }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 380).frame(maxWidth: .infinity)
        .accessibilityHidden(true)
      DisclosureGroup(L("Hits by sector")) {
        Text(L("S · Singles   D · Doubles   T · Triples")).helpText()
        ForEach(1...21, id: \.self) { i in
          HStack {
            Text(i == 21 ? "Bull" : String(i)).fontWeight(.bold).frame(maxWidth: .infinity)
            ForEach(0..<3, id: \.self) { j in
              Text(i == 21 && j == 2 ? "—" : String(rows[i][j])).frame(maxWidth: .infinity)
            }
          }.font(.subheadline).monospacedDigit()
        }
      }
    }.card()
  }
}
