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
  let games: [Game]

  init(_ library: Library, search: String, favorites: Bool) {
    let current = library.active
    active = current
    recent = Array(library.matches.lazy.filter { $0.id != current?.id }.prefix(3))
    let query = search.libraryQuery
    games = library.games.filter { game in
      (!favorites || game.favorite)
        && (game.name.matchesLibraryQuery(query) || game.kind.matchesLibraryQuery(query)
          || game.description.matchesLibraryQuery(query))
    }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
}

struct Transfer: Identifiable {
  let id = UUID()
  let sending: Bool
  let snapshot: CloudDrive.Copy
  let editRevision: UUID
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
  @Published var openMatch: String? {
    didSet {
      if openMatch != nil { upload?.cancel() } else if oldValue != nil { publishScores() }
    }
  }
  @Published private(set) var cloudEnabled = false
  @Published private(set) var cloudLinked = false
  @Published private(set) var cloudBusy = false
  @Published private(set) var cloudNeedsAttention = false
  @Published private(set) var cloudMessage = ""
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
  @Published var theme = UserDefaults.standard.string(forKey: "theme") ?? "system" {
    didSet { UserDefaults.standard.set(theme, forKey: "theme") }
  }
  @Published var accent = UserDefaults.standard.string(forKey: "accent") ?? "blue" {
    didSet { UserDefaults.standard.set(accent, forKey: "accent") }
  }
  @Published var language = UserDefaults.standard.string(forKey: "language") ?? "system" {
    didSet {
      UserDefaults.standard.set(language, forKey: "language")
      if loaded { run("view") }
    }
  }

  private let cloud: CloudDrive
  private let files: LibraryFiles
  private let script: URL?
  private var generation = UUID()
  private var editRevision = UUID()
  private var upload: Task<String, Error>?
  private var pendingPlan: UUID?
  private var pause: CloudDrive.Pause?
  private var engine: ScoringEngine?
  private var committed: String?
  private var delayedSync: Task<Void, Never>?
  private(set) var canRestore = false
  private let drafts: ScoreDrafts
  private var pendingLiveScore = false

  init(
    files: LibraryFiles = .local, cloud: CloudDrive? = nil, drafts: ScoreDrafts = ScoreDrafts(),
    script: URL? = Bundle.main.url(forResource: "scoretrackrr", withExtension: "js")
  ) {
    self.files = files
    self.drafts = drafts
    self.cloud = cloud ?? CloudDrive(root: files.root)
    self.script = script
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
        if let migrated = UserDefaults.standard.string(forKey: "theme"), migrated != theme {
          theme = migrated
        }
        if let migrated = UserDefaults.standard.string(forKey: "language"), migrated != language {
          language = migrated
        }
        engine = session.engine
        committed = session.state
        library = session.library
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
  func run(_ op: String, _ input: [String: Any] = [:]) -> EngineReply? {
    guard loaded else { return nil }
    do {
      let before = library.match
      let reply = try execute(op, input)
      if let match = reply.view?.match,
        ["score", "correct", "board", "undo", "remote"].contains(op),
        match.entryRevision != before?.entryRevision
      {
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

  private enum Feedback { case accepted, victory, error }

  private func feedback(_ event: Feedback) {
    #if os(iOS)
      guard foreground, UserDefaults.standard.object(forKey: "haptics") as? Bool != false else {
        return
      }
      switch event {
      case .accepted: UIImpactFeedbackGenerator(style: .light).impactOccurred()
      case .victory: UINotificationFeedbackGenerator().notificationOccurred(.success)
      case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
      }
    #endif
  }

  #if os(iOS)
    let scoreOutput = ScoreOutput()
    var listening = false

    func currentMatchForDisplay() -> Match? {
      guard loaded, let active = library.active else { return nil }
      if let match = library.match, match.id == active.id { return match }
      return try? engine?.run("match", ["id": active.id], lang: appLanguage).view?.match
    }
  #endif

  func publishScores(_ operation: String = "") {
    #if os(iOS)
      if loaded { scoreOutput.publish(store: self, operation: operation) }
    #endif
  }

  // Only resume the current active game, never a match chosen by a URL parameter.
  func openLiveScore(_ url: URL) {
    guard url == ScoreActivity.resumeURL else { return }
    pendingLiveScore = !loaded
    guard loaded, !editing, transfer == nil, let active = library.active, openMatch != active.id
    else { return }
    show(active)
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

  func dartsLab(_ action: String, _ values: [String: String], _ data: String) throws -> DartLabView
  {
    guard loaded, let engine,
      let result = try engine.run(
        "dartsLab", ["action": action, "values": values, "data": data], lang: appLanguage
      ).lab
    else { throw EngineFailure.invalid }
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
        "view", "competition", "finishNight", "changeNight", "deleteCompetition", "friendGroup",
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
        if !["replace", "partyDeck", "partyCard"].contains(op) && cloudEnabled {
          editRevision = UUID()
          upload?.cancel()
          if !cloudNeedsAttention && !cloudMessage.isEmpty { cloudMessage = "" }
          scheduleSync()
        }
      }
      library = view
      if op == "replace" || op == "deleteMatch" { drafts.prune(view) }
      if let match = view.match { drafts.reconcile(match) }
      switch op {
      case "create", "match", "resume", "rematch":
        openMatch = view.match?.id
      case "closeTable":
        if openMatch == input["id"] as? String { openMatch = nil }
      case "pause", "cancel", "deleteMatch":
        openMatch = nil
        area = .matches
      default: break
      }
      publishScores(op == "remote" && input["action"] as? String == "undo" ? "undo" : op)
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

  private func cloudData() throws -> String {
    guard let engine, let result = try engine.run("snapshot", [:], lang: appLanguage).export
    else { throw EngineFailure.invalid }
    return result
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
    pause = nil
  }

  func accountChanged() {
    guard cloudEnabled || cloudBusy else { return }
    cloudFailure(CloudDrive.Failure.accountChanged)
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
      let status = try await cloud.status()
      guard session == generation, !Task.isCancelled else { return }
      cloudEnabled = status.enabled
      cloudLinked = status.linked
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
      cloudEnabled = enabled
      cloudNeedsAttention = false
      cloudMessage = ""
    }
  }

  private var maySync: Bool {
    cloudEnabled && loaded && foreground && !editing && library.active == nil && openMatch == nil
  }

  private func checkSession(_ session: UUID) throws {
    guard !Task.isCancelled, generation == session, maySync else { throw CancellationError() }
  }

  private func cloudFailure(_ error: Error) {
    cloudNeedsAttention = true
    switch error {
    case CloudDrive.Failure.accountChanged:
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
      let screen = area
      let snapshot = try await cloud.read(includeLegacy: !sending, allowUnreadable: sending)
      try checkSession(session)
      guard area == screen else { return }
      guard sending || snapshot.data != nil else { throw CloudDrive.Failure.missing }
      let language = appLanguage
      var remote: LibraryOverview?
      if let data = snapshot.data {
        // Validate and replay the other library off the UI thread, in a disposable session.
        do {
          remote = try await Task.detached(priority: .userInitiated) { [script] in
            try ScoringEngine(script: script).run("inspect", ["data": data], lang: language)
              .overview
          }.value
          guard remote != nil else { throw EngineFailure.invalid }
        } catch EngineFailure.rejected where sending {
          // A damaged copy is replaceable only through a manual, explicitly warned upload.
          remote = nil
        }
      }
      try checkSession(session)
      guard area == screen else { return }
      guard revision == editRevision else { throw CloudDrive.Failure.stale }
      guard let local = try engine?.run("inspect", [:], lang: language).overview else {
        throw EngineFailure.invalid
      }
      let plan = Transfer(
        sending: sending, snapshot: snapshot, editRevision: revision, local: local, remote: remote)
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
      guard plan.editRevision == editRevision else { throw CloudDrive.Failure.stale }
      let revision = editRevision
      if plan.sending {
        try await send(cloudData(), expected: plan.snapshot.revision)
      } else {
        let latest = try await cloud.read(includeLegacy: true)
        try checkSession(session)
        guard latest.data == plan.snapshot.data, latest.revision == plan.snapshot.revision,
          revision == editRevision
        else { throw CloudDrive.Failure.stale }
        try await receive(latest)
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
    try await cloud.acknowledge(local: revision, remote: revision)
  }

  private func receive(_ copy: CloudDrive.Copy) async throws {
    guard let data = copy.data else { throw CloudDrive.Failure.missing }
    _ = try execute("replace", ["data": data])
    try await cloud.acknowledge(local: digest(Data(try cloudData().utf8)), remote: copy.revision)
  }

  func autoSync() async {
    guard maySync, cloudLinked, pause == nil, pendingPlan == nil else { return }
    await withCloud { session in try await synchronize(session) }
  }

  private func synchronize(_ session: UUID) async throws {
    guard maySync, cloudLinked, pause == nil, pendingPlan == nil else { return }
    guard let checkpoint = try await cloud.checkpoint() else { return }
    try checkSession(session)
    let remote = try await cloud.read()
    try checkSession(session)
    let local = try cloudData()
    let hash = digest(Data(local.utf8))
    let revision = editRevision
    switch try checkpoint.action(local: hash, remote: remote.revision) {
    case .idle: break
    case .send: try await send(local, expected: checkpoint.remote)
    case .receive: try await receive(remote)
    case .acknowledge:
      try await cloud.acknowledge(local: hash, remote: remote.revision)
    }
    synced(session, revision: revision)
  }
}
