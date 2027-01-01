import Combine
import Foundation

#if os(iOS)
  import UIKit
#endif

enum Area: String, CaseIterable {
  case games, players, matches, stats, settings
}

extension String {
  var libraryQuery: String {
    trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
  }

  func matchesLibraryQuery(_ query: String) -> Bool {
    query.isEmpty || localizedStandardContains(query)
      || (query.contains("'")
        && localizedStandardContains(query.replacingOccurrences(of: "'", with: "’")))
  }
}

struct GameCatalog {
  let active: MatchRecord?
  let recent: [MatchRecord]
  let games: [GameListing]
  let lastPlayedID: String?

  init(_ library: Library, search: String, favorites: Bool, lastPracticeAt: Date? = nil) {
    let current = library.active
    active = current
    recent = Array(library.matches.lazy.filter { $0.id != current?.id }.prefix(3))
    let query = search.libraryQuery
    var listings = library.games.map(\.listing)
    if let practice = library.dartsPractice { listings.append(practice) }
    // History is already newest first. Filtering out the last game should leave alphabetical order.
    let latest = library.matches.first { $0.status != "cancelled" }
    let practiceFirst = lastPracticeAt.map { $0 > (latest?.timestamp ?? .distantPast) } ?? false
    let firstID = practiceFirst ? library.dartsPractice?.id : latest?.gameId
    var visible = listings.filter { game in
      (!favorites || game.favorite)
        && (game.name.matchesLibraryQuery(query) || game.kind.matchesLibraryQuery(query)
          || game.description.matchesLibraryQuery(query))
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    if let index = visible.firstIndex(where: { $0.id == firstID }), index > 0 {
      visible.insert(visible.remove(at: index), at: 0)
    }
    lastPlayedID = firstID
    games = visible
  }
}

struct Transfer: Identifiable {
  let id = UUID()
  let sending: Bool
  let snapshot: CloudDrive.Copy
  let editRevision: UUID
  let preferences: CloudPreferences
  let includesPreferences: Bool
  let local: LibraryOverview
  let remote: LibraryOverview?
  var newCopy: Bool { sending && snapshot.revision == "missing" }
}

@MainActor
final class ScoreStore: ObservableObject {
  enum Opening { case library, recovery }

  @Published private(set) var library = Library.empty
  @Published private(set) var opening: Opening?
  @Published private(set) var loaded = false
  @Published var problem: String?
  @Published var area = Area.games
  @Published var statsFilters = StatsFilters()
  @Published private(set) var primaryPlayerID: String?
  @Published private(set) var lastPracticeAt: Date?
  private let preferences: UserDefaults
  private static let primaryKey = "primaryPlayerID"
  private static let practiceDateKey = "dartsPractice.lastPlayed"
  @Published var recapRevision: String?
  @Published var openMatch: String? {
    didSet {
      if openMatch != nil { upload?.cancel() } else if oldValue != nil { publishScores() }
    }
  }
  @Published var practiceOpen = false {
    didSet {
      if practiceOpen { upload?.cancel() } else { practiceSession = nil }
    }
  }
  @Published var practiceSession: DartLabView.Practice? {
    didSet { publishExternalScore() }
  }
  @Published private(set) var cloudEnabled = false
  @Published private(set) var cloudLinked = false
  @Published private(set) var cloudBusy = false
  @Published private(set) var cloudNeedsAttention = false
  @Published private(set) var cloudMessage = ""
  @Published private(set) var lastCloudTransfer: CloudDrive.LastTransfer?
  @Published var transfer: Transfer?
  @Published var editing = false {
    didSet {
      if editing { upload?.cancel() }
    }
  }
  @Published var foreground = true {
    didSet {
      if !foreground { upload?.cancel() }
      if foreground != oldValue { publishScores() }
    }
  }
  @Published var theme: String {
    didSet { preferences.set(theme, forKey: "theme") }
  }
  @Published var accent: String {
    didSet { preferences.set(accent, forKey: "accent") }
  }
  @Published var language: String {
    didSet {
      preferences.set(language, forKey: "language")
      if loaded { run("view") }
    }
  }

  private let cloud: CloudDrive
  private let files: LibraryFiles
  private let script: URL?
  private var generation = UUID()
  private(set) var editRevision = UUID()
  private var retryCloudStatus = false
  private var upload: Task<String, Error>?
  private var pendingPlan: UUID?
  private var pause: CloudDrive.Pause?
  private var engine: ScoringEngine?
  private var committed: String?
  private var delayedSync: Task<Void, Never>?
  private var defaultsObserver: AnyCancellable?
  private var observedPreferences: CloudPreferences?
  private(set) var canRestore = false
  private let drafts: ScoreDrafts
  private var pendingLiveScore = false

  init(
    files: LibraryFiles = .local, cloud: CloudDrive? = nil, drafts: ScoreDrafts = ScoreDrafts(),
    preferences: UserDefaults = .standard,
    script: URL? = Bundle.main.url(forResource: "scoretrackrr", withExtension: "js")
  ) {
    self.preferences = preferences
    self.lastPracticeAt = Self.practiceDate(in: preferences)
    self.theme = preferences.string(forKey: "theme") ?? "system"
    self.accent = preferences.string(forKey: "accent") ?? "blue"
    self.language = preferences.string(forKey: "language") ?? "system"
    self.files = files
    self.drafts = drafts
    self.cloud = cloud ?? CloudDrive(root: files.root)
    self.script = script
    // A saved lineup or a download can write several keys in one operation.
    defaultsObserver = NotificationCenter.default
      .publisher(for: UserDefaults.didChangeNotification, object: preferences)
      .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
      .sink { [weak self] _ in self?.preferencesChanged() }
  }

  private func reloadAppearance() {
    if let value = preferences.string(forKey: "theme"), theme != value { theme = value }
    if let value = preferences.string(forKey: "accent"), accent != value { accent = value }
    if let value = preferences.string(forKey: "language"), language != value { language = value }
  }

  func launch(recovering: Bool = false) {
    guard !loaded, opening == nil else { return }
    opening = recovering ? .recovery : .library
    let lang = appLanguage
    // A window can disappear or enter the background while the library opens.
    // Complete once for this store without retaining a discarded session.
    Task { [weak self, files, script, cloud] in
      defer { self?.opening = nil }
      do {
        let session = try await files.launch(
          script: script, lang: lang, recovering: recovering, cloud: cloud)
        guard let self else { return }
        reloadAppearance()
        engine = session.engine
        committed = session.state
        editRevision = UUID()
        library = session.library
        setPrimaryPlayer(preferences.string(forKey: Self.primaryKey))
        openMatch = nil
        canRestore = false
        loaded = true
        problem = nil
        drafts.prune(library)
        publishScores()
        if pendingLiveScore { openLiveScore(ScoreActivity.resumeURL) }
      } catch {
        self?.canRestore = files.canRestore
        self?.problem = L("The local library could not be opened. Your files have been kept.")
      }
    }
  }

  @discardableResult
  func validateSelection(_ revision: UUID?) -> Bool {
    guard revision == editRevision else {
      problem = L("The library changed. Review your selection and try again.")
      return false
    }
    return true
  }

  @discardableResult
  func run(_ op: String, _ input: [String: Any] = [:], at revision: UUID? = nil) -> EngineReply? {
    guard loaded else { return nil }
    // The scorecard supplies a match revision checked by the engine. List actions
    // must carry the revision of the library that was actually displayed.
    let needsSelection = ["deleteTeam", "deletePlayers", "deletePlayer"].contains(op)
      || ((op == "cancel" || op == "deleteMatch") && input["revision"] as? String == nil)
    if (needsSelection || revision != nil) && !validateSelection(revision) { return nil }
    do {
      let before = library.match
      let reply = try execute(op, input)
      if let match = reply.view?.match,
        ["score", "correct", "board", "undo", "remote"].contains(op),
        match.entryRevision != before?.entryRevision
      {
        if !match.darts, op == "score", UserDefaults.standard.string(forKey: "audioPack." + match.gameId) != nil {
          let changed = before?.players.first(where: { $0.active })?.id != match.players.first(where: { $0.active })?.id
          DartsSound.shared.play(match.status == "finished" ? "win" : changed ? "turn" : "single", game: match.gameId)
        }
        feedback(match.status == "finished" && before?.status != "finished" ? .victory : .accepted)
      }
      return reply
    } catch EngineFailure.rejected(let message) {
      problem = message.isEmpty ? L("Check the entered values.") : message
    } catch {
      problem = L("Could not save your changes. Check the available space and try again.")
    }
    feedback(.error)
    return nil
  }

  // Only commit the device preference after the profile was accepted and persisted.
  func savePlayer(_ fields: [String: Any], primary: Bool) -> String? {
    guard let id = run("player", fields)?.savedId else { return nil }
    if primary || primaryPlayerID == id { setPrimaryPlayer(primary ? id : nil) }
    return id
  }

  private func setPrimaryPlayer(_ id: String?) {
    // Deleted players can still appear in the historical standings.
    let available = id.flatMap { candidate in
      library.players.contains { $0.id == candidate } ? candidate : nil
    }
    if preferences.string(forKey: Self.primaryKey) != available {
      preferences.set(available, forKey: Self.primaryKey)
    }
    guard primaryPlayerID != available else { return }
    primaryPlayerID = available
    statsFilters = StatsFilters(person: available ?? "")
  }

  func matchGoal(for player: String) -> Int {
    let value = preferences.integer(forKey: "matchGoal." + player)
    return (1...100).contains(value) ? value : 10
  }

  func setMatchGoal(_ value: Int, for player: String) {
    preferences.set(min(100, max(1, value)), forKey: "matchGoal." + player)
  }

  private func mergePreferences(from source: String, into keep: String) {
    let oldGoal = "matchGoal." + source
    if preferences.object(forKey: oldGoal) != nil {
      if preferences.object(forKey: "matchGoal." + keep) == nil {
        setMatchGoal(matchGoal(for: source), for: keep)
      }
      preferences.removeObject(forKey: oldGoal)
    }
    for game in library.games {
      let presets = NamedSetup.read(game.id, defaults: preferences)
      let merged = presets.map { $0.replacingPlayer(source, with: keep) }
      if merged != presets { NamedSetup.write(merged, for: game.id, defaults: preferences) }
      let key = "setupOrder." + game.id
      guard let order = preferences.stringArray(forKey: key), order.contains(source),
        preferences.dictionary(forKey: "setup." + game.id)?["teams"] as? String != "true"
      else { continue }
      var seen = Set<String>()
      preferences.set(
        order.map { $0 == source ? keep : $0 }.filter { seen.insert($0).inserted }, forKey: key)
    }
    if primaryPlayerID == source { setPrimaryPlayer(keep) }
    if !statsFilters.teams && statsFilters.person == source { statsFilters.person = keep }
  }

  func selectionFeedback() { feedback(.selection) }

  private enum Feedback { case selection, accepted, victory, error }

  private func feedback(_ event: Feedback) {
    #if os(iOS)
      guard foreground, preferences.object(forKey: "haptics") as? Bool != false else {
        return
      }
      switch event {
      case .selection: UISelectionFeedbackGenerator().selectionChanged()
      case .accepted: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
      case .victory: UINotificationFeedbackGenerator().notificationOccurred(.success)
      case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
      }
    #endif
  }

  #if os(iOS)
    let scoreOutput = ScoreOutput()

    func currentMatchForDisplay() -> Match? {
      guard loaded, let active = library.active else { return nil }
      if let match = library.match, match.id == active.id { return match }
      return try? engine?.run("match", ["id": active.id], lang: appLanguage).view?.match
    }
  #endif

  var externalScore: AudienceScore? {
    guard foreground, preferences.bool(forKey: "externalScores") else { return nil }
    return practiceOpen ? practiceSession?.audience : library.audience(for: openMatch)
  }

  func publishExternalScore() {
    #if os(iOS)
      let display = externalScore
      if ExternalScore.shared.match != display { ExternalScore.shared.match = display }
    #endif
  }

  func publishScores() {
    #if os(iOS)
      if loaded { scoreOutput.publish(store: self) }
    #endif
  }

  // Only resume the current active game, never a match chosen by a URL parameter.
  func openLiveScore(_ url: URL) {
    guard url == ScoreActivity.resumeURL else { return }
    pendingLiveScore = !loaded
    guard loaded, !editing, !practiceOpen, transfer == nil, let active = library.active, openMatch != active.id
    else { return }
    show(active)
  }

  func pause(_ match: Match, board: GranBoard) {
    guard run("pause", ["id": match.id, "revision": match.revision]) != nil else { return }
    board.release(match: match.id)
  }

  func closeTable(_ id: String, board: GranBoard) {
    guard run("closeTable", ["id": id]) != nil else { return }
    board.release(match: id)
  }

  func rematch(_ match: Match, board: GranBoard) {
    guard openMatch == match.id, library.match?.id == match.id, match.status == "finished",
      let next = run("rematch", ["id": match.id, "revision": match.revision])?.view?.match
    else { return }
    // A hit can arrive before SwiftUI mounts the replacement scorecard.
    if next.darts, next.status == "in_progress", board.handOff(from: match.id, to: next.id) {
      attachBoard(board, to: next)
    }
  }

  func attachBoard(_ board: GranBoard, to match: Match) {
    let id = match.id
    guard openMatch == id, let current = library.match, current.id == id else { return }
    if board.matchID != nil && board.matchID != id { board.stop() }
    guard foreground, current.darts, current.status == "in_progress" else { return }
    // Reattaching after a rematch would discard the first fragment and send READY twice.
    if board.matchID == id && board.onFrame != nil { return }
    board.onFrame = { [weak self, weak board] frame in
      guard let self, let board, self.foreground, board.matchID == id, board.status == .connected,
        self.openMatch == id, self.library.match?.id == id,
        self.library.match?.status == "in_progress"
      else { return }
      #if os(iOS)
        guard UIApplication.shared.applicationState == .active else { return }
      #endif
      let reply = self.run("board", ["id": id, "frame": frame])
      board.feedback(reply)
      if reply?.view?.match?.status == "finished" { board.onFrame = nil }
    }
    if board.status == .connected { board.onFrame?("READY") }
  }

  func detachBoard(_ board: GranBoard, from match: Match) {
    guard board.matchID == match.id || (board.matchID == nil && openMatch == nil) else { return }
    board.onFrame = nil
    if match.status == "finished" && openMatch != match.id { board.release(match: match.id) }
  }

  func saveDraft(_ draft: ScoreDraft, for match: Match) {
    guard openMatch == match.id, let current = library.match, current.id == match.id,
      current.entryRevision == match.entryRevision
    else { return }
    drafts.save(draft, for: current)
  }

  func draft(for match: Match) -> ScoreDraft? {
    guard openMatch == match.id, let current = library.match, current.id == match.id,
      current.entryRevision == match.entryRevision
    else { return nil }
    return drafts.load(current)
  }

  func insights(_ input: [String: Any]) throws -> EngineReply {
    guard loaded, let engine else { throw EngineFailure.invalid }
    return try engine.run("insights", input, lang: appLanguage)
  }

  private static func practiceDate(in preferences: UserDefaults) -> Date? {
    if let date = preferences.object(forKey: practiceDateKey) as? Date { return date }
    // Older sessions only recorded their start time, in milliseconds.
    struct Session: Decodable { let started: Int64 }
    guard let saved = preferences.string(forKey: "dartsPractice.v1"),
      let session = try? JSONDecoder().decode(Session.self, from: Data(saved.utf8)),
      session.started > 0
    else { return nil }
    return Date(timeIntervalSince1970: Double(session.started) / 1000)
  }

  func dartsLab(_ action: String, _ values: [String: String], _ data: String) throws -> DartLabView
  {
    guard loaded, let engine,
      let result = try engine.run(
        "dartsLab", ["action": action, "values": values, "data": data], lang: appLanguage
      ).lab
    else { throw EngineFailure.invalid }
    if practiceOpen, let session = result.session { practiceSession = session }
    if let updated = result.data, updated != data,
      ["start", "throw", "next", "board", "undo"].contains(action)
    {
      let now = Date()
      lastPracticeAt = now
      preferences.set(now, forKey: Self.practiceDateKey)
    }
    return result
  }

  func diagnose(_ frame: String) throws -> EngineReply {
    guard loaded, let engine, library.active == nil, openMatch == nil else {
      throw EngineFailure.invalid
    }
    return try engine.run("diagnose", ["frame": frame], lang: appLanguage)
  }

  private func execute(_ op: String, _ input: [String: Any]) throws -> EngineReply {
    guard let engine else { throw EngineFailure.unavailable }
    do {
      var params = input
      if [
        "view", "competition", "finishNight", "changeNight", "voteNight", "finishChampionship",
        "deleteCompetition", "friendGroup",
        "deleteGroup", "closeTable",
      ].contains(op) {
        params["matchId"] = openMatch
      }
      let reply = try engine.run(op, params, lang: appLanguage)
      guard let view = reply.view else { throw EngineFailure.invalid }
      if let state = reply.state, state != committed {
        do {
          try files.save(state, lastValid: committed)
        } catch { throw EngineFailure.storage }
        committed = state
        editRevision = UUID()
        if !["replace", "partyDeck", "partyCard"].contains(op) && cloudEnabled {
          upload?.cancel()
          if !cloudNeedsAttention && !cloudMessage.isEmpty { cloudMessage = "" }
          scheduleSync()
        }
      }
      library = view
      if op == "mergePlayers", let source = input["owner"] as? String, let keep = reply.savedId {
        mergePreferences(from: source, into: keep)
      }
      if op == "replace" || op == "deletePlayers" || op == "deletePlayer" {
        setPrimaryPlayer(primaryPlayerID)
      }
      if op == "replace" || op == "deleteMatch" { drafts.prune(view) }
      if let match = view.match { drafts.reconcile(match) }
      switch op {
      case "create", "match", "resume", "rematch":
        if op == "resume" || (op == "match" && openMatch != view.match?.id) {
          recapRevision = view.match?.draftRevision
        }
        openMatch = view.match?.id
      case "closeTable":
        if openMatch == input["id"] as? String { openMatch = nil }
      case "pause", "cancel", "deleteMatch":
        openMatch = nil
        area = .matches
      default: break
      }
      publishScores()
      return reply
    } catch EngineFailure.rejected(let message) {
      throw EngineFailure.rejected(message)
    } catch {
      // Never keep a mutation in the engine after a failed commit.
      if let committed, (try? engine.run("init", ["state": committed], lang: appLanguage)) == nil {
        self.engine = nil
        self.committed = nil
        canRestore = files.canRestore
        loaded = false
      }
      throw error
    }
  }

  func preview(_ id: String, entryRevision: String, action: String, values: [String: String])
    -> String?
  {
    try? engine?.run(
      "preview", ["id": id, "entryRevision": entryRevision, "action": action, "values": values],
      lang: appLanguage
    ).preview
  }

  // Browsing the journal must not replace the live scorecard, dart suggestions, or score draft.
  func history(id: String, revision: String, page: Int) throws -> HistoryPage {
    guard loaded, let engine, openMatch == id, let match = library.match,
      match.id == id, match.revision == revision,
      page >= 0, page < match.history.pages
    else { throw EngineFailure.invalid }
    if page == 0 { return match.history }
    let reply = try engine.run(
      "history", ["id": id, "revision": revision, "page": page], lang: appLanguage)
    guard let result = reply.history, result.page == page, result.pages == match.history.pages,
      result.total == match.history.total, (1...10).contains(result.entries.count)
    else { throw EngineFailure.invalid }
    return result
  }

  func show(_ record: MatchRecord) {
    run(["paused", "draft"].contains(record.status) ? "resume" : "match", ["id": record.id])
  }

  private var cloudPreferences: CloudPreferences {
    CloudPreferences(preferences, library: library)
  }

  private func preferencesChanged() {
    guard loaded, cloudEnabled, foreground, library.active == nil else { return }
    let updated = cloudPreferences
    guard updated != observedPreferences else { return }
    observedPreferences = updated
    upload?.cancel()
    if !cloudNeedsAttention { cloudMessage = "" }
    scheduleSync()
  }

  private func cloudSnapshot() throws -> CloudSnapshot {
    guard let engine, let result = try engine.run("snapshot", [:], lang: appLanguage).export
    else { throw EngineFailure.invalid }
    return CloudSnapshot(library: result, preferences: cloudPreferences)
  }

  private func scheduleSync() {
    guard cloudLinked, pause == nil else { return }
    delayedSync?.cancel()
    delayedSync = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 1_000_000_000)
      if !Task.isCancelled { await self?.autoSync() }
    }
  }

  private func invalidateLink() {
    generation = UUID()
    upload?.cancel()
    delayedSync?.cancel()
    pendingPlan = nil
    transfer = nil
    cloudLinked = false
    cloudEnabled = false
    lastCloudTransfer = nil
    pause = nil
  }

  func accountChanged() {
    if cloudEnabled || cloudBusy { cloudFailure(CloudDrive.Failure.accountChanged) }
    retryCloudStatus = true
  }

  // Every await can yield to another window, a background transition or an account change.
  private func withCloud(_ work: (UUID) async throws -> Void) async {
    guard !cloudBusy, !Task.isCancelled else { return }
    cloudBusy = true
    let session = generation
    defer { cloudBusy = false }
    do {
      try await work(session)
    } catch is CancellationError {
      return
    } catch {
      guard generation == session else { return }
      var issue = error
      // An automatic retry must not reverse the direction of a stale manual confirmation.
      if cloudLinked, pause == nil {
        let reason: CloudDrive.Pause?
        switch error {
        case CloudDrive.Failure.changed: reason = .conflict
        case CloudDrive.Failure.stale: reason = .stale
        default: reason = nil
        }
        if let reason {
          pause = reason
          do { try await cloud.pauseSync(reason) } catch { issue = error }
          guard generation == session else { return }
        }
      }
      cloudFailure(issue)
    }
  }

  func refreshCloud() async {
    guard loaded, pendingPlan == nil else { return }
    await withCloud { session in
      // Retry the binding check on the next foreground tick if the identity is not ready.
      retryCloudStatus = true
      let status = try await cloud.status()
      guard session == generation, !Task.isCancelled else { return }
      if !cloudEnabled && status.enabled {
        cloudNeedsAttention = false
        cloudMessage = ""
      }
      retryCloudStatus = false
      cloudEnabled = status.enabled
      cloudLinked = status.linked
      lastCloudTransfer = status.lastTransfer
      pause = status.pause
      switch pause {
      case .recovered:
        cloudNeedsAttention = true
        cloudMessage = L("Automatic sync is paused after recovery. Choose which copy to keep.")
      case .conflict:
        cloudFailure(CloudDrive.Failure.changed)
      case .stale:
        cloudFailure(CloudDrive.Failure.stale)
      case nil:
        try await synchronize(session)
      }
    }
  }

  func configureCloud(_ enabled: Bool) async {
    await withCloud { session in
      try await cloud.enable(enabled)
      guard session == generation else { return }
      invalidateLink()
      retryCloudStatus = false
      cloudEnabled = enabled
      cloudNeedsAttention = false
      cloudMessage = ""
    }
  }

  private var maySync: Bool {
    cloudEnabled && loaded && foreground && !editing && !practiceOpen
      && library.active == nil && openMatch == nil
  }

  private func checkSession(_ session: UUID) throws {
    guard !Task.isCancelled, generation == session, maySync else { throw CancellationError() }
  }

  private func cloudFailure(_ error: Error) {
    cloudNeedsAttention = true
    switch error {
    case CloudDrive.Failure.accountChanged:
      retryCloudStatus = false
      invalidateLink()
      cloudMessage = L(
        "Your Apple Account changed. Turn on iCloud Drive and choose a copy to continue.")
    case CloudDrive.Failure.pending:
      cloudMessage = L("iCloud is downloading the latest copy.")
    case CloudDrive.Failure.changed:
      cloudMessage = L("Both copies changed. Choose which copy to keep.")
    case CloudDrive.Failure.stale:
      cloudMessage = L("A copy changed. Check both libraries and try again.")
    case CloudDrive.Failure.unresolved:
      cloudMessage = L("Resolve the conflicting file versions in iCloud Drive.")
    case CloudDrive.Failure.missing:
      cloudMessage = L("There is no available iCloud copy.")
    case EngineFailure.invalid, EngineFailure.rejected:
      cloudMessage = L("The iCloud copy could not be opened. Your library has not been replaced.")
    case EngineFailure.storage, CocoaError.fileWriteOutOfSpace:
      cloudMessage = L("Sync did not finish. Check the available space and try again.")
    default:
      cloudMessage = L("Check your Apple Account and iCloud Drive.")
    }
  }

  func previewTransfer(sending: Bool) async {
    guard maySync, pendingPlan == nil else { return }
    guard !sending || library.maySendToCloud(linked: cloudLinked) else { return }
    await withCloud { session in
      let revision = editRevision
      let settings = cloudPreferences
      let screen = area
      let snapshot = try await cloud.read(includeLegacy: !sending, allowUnreadable: sending)
      try checkSession(session)
      guard area == screen else { return }
      guard sending || snapshot.data != nil else { throw CloudDrive.Failure.missing }
      let language = appLanguage
      var remote: LibraryOverview?
      var includesPreferences = sending
      if let data = snapshot.data {
        // Validate and replay the other library off the UI thread, in a disposable session.
        do {
          let inspected = try await Task.detached(priority: .userInitiated) { [script] in
            let copy = try CloudSnapshot(reading: data)
            let overview = try ScoringEngine(script: script)
              .run("inspect", ["data": copy.library], lang: language).overview
            return (overview, copy.iosPreferencesV1 != nil)
          }.value
          remote = inspected.0
          includesPreferences = sending || inspected.1
          guard remote != nil else { throw EngineFailure.invalid }
        } catch EngineFailure.rejected where sending, EngineFailure.invalid where sending {
          // A damaged copy is replaceable only through a manual, explicitly warned upload.
          remote = nil
        }
      }
      try checkSession(session)
      guard area == screen else { return }
      guard revision == editRevision, settings == cloudPreferences else {
        throw CloudDrive.Failure.stale
      }
      guard let local = try engine?.run("inspect", [:], lang: language).overview else {
        throw EngineFailure.invalid
      }
      let plan = Transfer(
        sending: sending, snapshot: snapshot, editRevision: revision, preferences: settings,
        includesPreferences: includesPreferences, local: local, remote: remote)
      pendingPlan = plan.id
      transfer = plan
    }
  }

  func cancelTransfer(_ plan: Transfer) {
    guard pendingPlan == plan.id else { return }
    pendingPlan = nil
    transfer = nil
  }

  func confirmTransfer(_ plan: Transfer) async {
    guard pendingPlan == plan.id else { return }
    cancelTransfer(plan)
    guard maySync else { return }
    await withCloud { session in
      guard plan.editRevision == editRevision, plan.preferences == cloudPreferences else {
        throw CloudDrive.Failure.stale
      }
      var revision = editRevision
      if plan.sending {
        observedPreferences = plan.preferences
        try await send(cloudSnapshot().encoded(), expected: plan.snapshot.revision)
      } else {
        let latest = try await cloud.read(includeLegacy: true)
        try checkSession(session)
        guard latest.data == plan.snapshot.data, latest.revision == plan.snapshot.revision,
          revision == editRevision, plan.preferences == cloudPreferences
        else { throw CloudDrive.Failure.stale }
        revision = try await receive(latest)
      }
      synced(session, revision: revision)
    }
  }

  private func synced(_ session: UUID, revision: UUID) {
    guard generation == session else { return }
    cloudLinked = true
    pause = nil
    cloudNeedsAttention = false
    cloudMessage = revision == editRevision ? L("Synced with iCloud") : ""
    if revision != editRevision { scheduleSync() }
  }

  private func send(_ local: String, expected: String) async throws {
    guard library.maySendToCloud(linked: cloudLinked) else { throw CloudDrive.Failure.stale }
    // A manual transfer can also be interrupted outside the scene's automatic sync task.
    let task = Task { [cloud] in try await cloud.write(local, expected: expected) }
    upload = task
    defer { upload = nil }
    let revision = try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
    // The returned revision is the digest of the bytes actually written.
    try await acknowledgeTransfer(local: revision, remote: revision, sending: true)
  }

  private func receive(_ copy: CloudDrive.Copy) async throws -> UUID {
    guard let data = copy.data else { throw CloudDrive.Failure.missing }
    let snapshot = try CloudSnapshot(reading: data)
    _ = try execute("replace", ["data": snapshot.library])
    // Install preferences only once the validated library is safely on disk.
    if let settings = snapshot.iosPreferencesV1 {
      settings.apply(to: preferences, library: library)
      reloadAppearance()
      publishScores()
    }
    let revision = editRevision
    let installed = try cloudSnapshot()
    observedPreferences = installed.iosPreferencesV1
    try await acknowledgeTransfer(
      local: digest(Data(try installed.encoded().utf8)), remote: copy.revision, sending: false)
    return revision
  }

  private func acknowledgeTransfer(local: String, remote: String, sending: Bool) async throws {
    guard cloudEnabled else { throw CancellationError() }
    let session = generation
    let transfer = CloudDrive.LastTransfer(date: Date(), sending: sending)
    try await cloud.acknowledge(local: local, remote: remote, transfer: transfer)
    if session == generation { lastCloudTransfer = transfer }
  }

  func autoSync() async {
    if retryCloudStatus && foreground {
      await refreshCloud()
      return
    }
    guard maySync, cloudLinked, pause == nil, pendingPlan == nil else { return }
    await withCloud { session in try await synchronize(session) }
  }

  private func synchronize(_ session: UUID) async throws {
    guard maySync, cloudLinked, pause == nil, pendingPlan == nil else { return }
    guard let checkpoint = try await cloud.checkpoint() else { return }
    try checkSession(session)
    let remote = try await cloud.read()
    try checkSession(session)
    let snapshot = try cloudSnapshot()
    observedPreferences = snapshot.iosPreferencesV1
    let local = try snapshot.encoded()
    let hash = digest(Data(local.utf8))
    // Only check earlier formats when both copies appear to have changed.
    let diverged = remote.revision != checkpoint.remote && hash != remote.revision
      && hash != checkpoint.local
    let upgrading = try diverged
      && snapshot.matchesEarlierRevision(checkpoint.local, replacingWith: remote.data)
    var revision = editRevision
    switch try checkpoint.action(local: upgrading ? checkpoint.local : hash, remote: remote.revision) {
    case .idle: break
    case .send: try await send(local, expected: checkpoint.remote)
    case .receive: revision = try await receive(remote)
    case .acknowledge:
      try await cloud.acknowledge(local: hash, remote: remote.revision)
    }
    synced(session, revision: revision)
  }
}
