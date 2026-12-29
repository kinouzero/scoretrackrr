import Foundation
import JavaScriptCore

struct Game: Decodable, Identifiable {
  let id: String
  let name: String
  let kind: String
  let description: String
  let favorite: Bool
  let min: Int
  let max: Int
  let teams: String
  let options: [Field]
  let rules: String
  let maxLegsPerSet: Int?
  let surprisesMax: Int?
  var quickId: String?

  func quickStart(in library: Library, defaults: UserDefaults = .standard) -> [String: Any]? {
    if let config = defaults.dictionary(forKey: "setup." + id) as? [String: String],
      let members = defaults.stringArray(forKey: "setupOrder." + id)
    {
      let grouped = teams == "only" || (teams == "optional" && config["teams"] == "true")
      let available = Set(library.players.map(\.id))
      let chosen = Set(members)
      let groups = grouped ? library.teams.filter { chosen.contains($0.id) } : []
      let people = grouped ? groups.flatMap(\.members) : members
      var values = restoredOptions(config)
      if id == "times-up", let deck = config["partyDeck"],
        library.partyDecks?.contains(where: { $0.id == deck }) == true
      {
        values["partyDeck"] = deck
      }
      if grouped == (config["teams"] == "true"), members.count >= min,
        members.count <= participantLimit(values), chosen.count == members.count,
        !grouped || (groups.count == members.count && groups.allSatisfy { !$0.members.isEmpty }),
        people.count <= 256, Set(people).count == people.count,
        people.allSatisfy(available.contains),
        id != "belote" || groups.allSatisfy({ $0.members.count == 2 }),
        id != "times-up" || (people.count <= 12 && groups.allSatisfy { $0.members.count >= 2 })
      {
        return ["gameId": id, "teams": grouped, "members": members, "values": values]
      }
    }
    return quickId.map { ["repeatId": $0] }
  }

  func winningLegs(_ values: [String: String]) -> Int {
    guard maxLegsPerSet != nil, let legs = values["legs"] else { return 1 }
    return Int(legs.hasPrefix("bestOf") ? String(legs.dropFirst(6)) : legs) ?? 1
  }

  func allowsSets(_ values: [String: String]) -> Bool {
    guard let limit = maxLegsPerSet else { return false }
    let count = winningLegs(values)
    return count >= 2 && count <= limit
  }

  func usesSurprises(_ values: [String: String]) -> Bool {
    surprisesMax != nil && values["expansion"] == "surprises"
  }

  func participantLimit(_ values: [String: String]) -> Int {
    if winningLegs(values) > 1 { return 2 }
    if usesSurprises(values), let surprisesMax { return surprisesMax }
    return max
  }

  // Changing one option can make other options inapplicable. Never submit hidden values.
  func activeOptions(_ input: [String: String]) -> [String: String] {
    var values = input
    values["cork"] = nil
    if !allowsSets(values) { values["sets"] = nil }
    if winningLegs(values) == 1 { values["startingRule"] = nil }
    if usesSurprises(values) {
      values["passCards"] = "false"
      values["variableRows"] = "false"
    }
    return values
  }

  // Saved presets can outlive a choice in the catalog. Cork is replayed for every match.
  func restoredOptions(_ saved: [String: String]) -> [String: String] {
    var values: [String: String] = [:]
    for field in options where field.id != "cork" {
      if let value = saved[field.id], field.accepts(value) { values[field.id] = value }
    }
    return activeOptions(values)
  }
}

struct SetupLineup {
  var members: [String] = [] {
    didSet {
      adjusted = false
      if members.count < 2 || !members.contains(corkWinner) { corkWinner = "" }
    }
  }
  var corkWinner = ""
  private(set) var adjusted = false
  private var otherMode: [String] = []

  mutating func switchMode() {
    let previous = members
    members = otherMode
    otherMode = previous
    corkWinner = ""
  }

  mutating func add(_ id: String?, limit: Int) {
    guard let id, !id.isEmpty, members.count < limit, !members.contains(id) else { return }
    members.append(id)
  }

  mutating func apply(_ order: [String], available: Set<String>, limit: Int) {
    var remaining = available
    var lineup: [String] = []
    for id in order {
      guard lineup.count < limit else { break }
      if remaining.remove(id) != nil { lineup.append(id) }
    }
    members = lineup
    corkWinner = ""
    adjusted = members.count != order.count
  }
}

struct Choice: Decodable, Identifiable, Equatable {
  let id: String
  let name: String
}

struct Field: Decodable, Identifiable, Equatable {
  let id: String
  let label: String
  let type: String
  let value: String
  let min: Int?
  let max: Int?
  let choices: [Choice]?
  let scoresByCategory: [String: [Int]]?

  func accepts(_ value: String, category: String? = nil) -> Bool {
    switch type {
    case "number":
      guard let number = Int(value), !value.hasPrefix("+") else { return false }
      if let scoresByCategory {
        guard let category, scoresByCategory[category]?.contains(number) == true else {
          return false
        }
      }
      return number >= (min ?? Int.min) && number <= (max ?? Int.max)
    case "select": return choices?.contains { $0.id == value } == true
    case "toggle": return value == "true" || value == "false"
    case "text": return true
    default: return false
    }
  }
}

struct Player: Decodable, Identifiable {
  let id: String
  let name: String
  let avatar: String
  let color: String
  let email: String?
  let photo: String?
}

struct Team: Decodable, Identifiable {
  let id: String
  let name: String
  let color: String
  let members: [String]
}

struct MatchRecord: Decodable, Identifiable {
  let id: String
  let name: String
  let gameId: String
  let status: String
  let summary: String
  let rematchIssue: String?
  let playerNames: String
  let participants: String
  let tags: [String]
  let updatedAt: String
  let options: String
  var liveDeadline: Int64?
}

struct Statistic: Decodable, Identifiable {
  let id: String
  let name: String
  let wins: Int
  let losses: Int
  let played: Int
  let draws: Int
  let recent: [String]?
  let opponents: [Statistic]?
  var form: PersonalForm?
}

struct PersonalForm: Decodable {
  let current: Int
  let best: Int
  let trend: Int?
  let bestPoints: Double?
}

struct FriendGroup: Decodable, Identifiable {
  let id, name: String
  let members: [String]
}

struct PlayTable: Decodable, Identifiable {
  let matchId, name: String
  let members: [String]
  var id: String { matchId }
}

struct Competition: Decodable, Identifiable {
  struct Standing: Decodable, Identifiable {
    let id, name, group: String
    let points, played, wins, rank: Int
  }
  struct Fixture: Decodable {
    let stage: String
    let ids, names, games: [String]
    var round: Int?
    var bye: String?
    var pairs: [[String]]?
  }
  struct Round: Decodable, Identifiable {
    let id, stage, name, summary: String
    var round: Int?
  }
  let id, name, format, gameId: String
  let teams, finished: Bool
  let champion, pending: String?
  let table: [Standing]
  let next: Fixture?
  let played: [Round]
}

struct ScoreAction: Decodable, Identifiable {
  let id: String
  let label: String
  let fields: [Field]

  func selectedCategory(_ values: [String: String]) -> String? {
    values["category"] ?? fields.first(where: { $0.id == "category" })?.value
  }

  func selectCategory(_ id: String, in values: inout [String: String]) {
    guard selectedCategory(values) != id else { return }
    values["category"] = id
    values["points"] = nil
  }

  func isReady(_ values: [String: String]) -> Bool {
    if id == "visit" && values["total"] == nil { return false }
    if id == "dart" {
      guard let sector = values["sector"],
        DartSelection.allows(values["multiplier"] ?? "1", for: sector)
      else { return false }
    }
    return fields.allSatisfy { field in
      if field.scoresByCategory != nil {
        guard let points = values[field.id] else { return false }
        return field.accepts(points, category: selectedCategory(values))
      }
      return field.accepts(values[field.id] ?? field.value)
    }
  }
}

enum DartSelection {
  static func allows(_ multiplier: String, for sector: String?) -> Bool {
    if sector == "0" { return multiplier == "1" }
    return sector != "25" || multiplier != "3"
  }
}

struct Participant: Decodable, Identifiable {
  let id: String
  let name: String
  let score: String
  let active: Bool
  let winner: Bool
  let photo: String?
  let avatar: String?
  let color: String?
  let marks: [Int]?
  let visits: [String]?
  let visitCount: Int?
  let average: String?
  let legs: Int?
  let sets: Int?
  let member: String?
  let progress: Double?
  let grid: [Int?]?
  let detail: String?
}

struct HistoryEntry: Decodable, Identifiable, Equatable {
  let sequence: Int
  let kind: String
  let label: String
  let timestamp: String
  let superseded: Bool
  var correction: [Field]?

  var id: Int { sequence }

  func localTime(locale: Locale, timeZone: TimeZone) -> String? {
    let parser = Date.ISO8601FormatStyle(includingFractionalSeconds: timestamp.contains("."))
    guard let date = try? parser.parse(timestamp) else { return nil }
    return date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale, timeZone: timeZone))
  }
}

struct HistoryPage: Decodable, Equatable {
  let page: Int
  let pages: Int
  let total: Int
  let entries: [HistoryEntry]
}

struct PartyDeck: Decodable, Identifiable {
  let id, name: String
  let count: Int
}

struct PartyDraw: Decodable {
  let name, revision: String
  let points, remaining: Int
  let card: String?
  let undo: Bool
}

// Only this public projection is handed to the external scene. It contains no forms or private cards.
struct AudienceScore: Decodable, Equatable {
  struct Side: Decodable, Equatable, Identifiable {
    enum Role: String, Decodable { case active, winner, waiting, idle }

    let id, name, score, primary, secondary: String
    let role: Role
    let progress: Double?
    let marks: [Int]?
  }

  let title, round, headline, context, highlight: String
  let players: [Side]
  let deadline: Int64?
  let seconds: Int?
}

struct Match: Decodable, Identifiable {
  let audience: AudienceScore?
  var party: PartyDraw?
  var dealer: String?
  let id: String
  let name: String
  let gameId: String
  let status: String
  let round: String
  let playerNames: String
  let participants: String
  let tags: [String]
  let updatedAt: String
  let options: String
  let players: [Participant]
  let hint: String
  let actions: [ScoreAction]
  let canUndo: Bool
  let rematchIssue: String?
  let revision: String
  let entryRevision: String
  let draftRevision: String
  let history: HistoryPage
  let checkouts: [[String]]
  let checkoutPage: Int
  let checkoutTotal: Int
  let dartsThrown: [String]
  let visit: Int?
  let categories: [String]
  let seconds: Int?
  let duration: Int?
  let timer: Int?
  let deadline: Int64?
  let pendingOwner: String?
  let lastThrower: String?
  let waitForButton: String?
  var remote: RemoteRules?
  var darts: Bool { gameId == "darts" || gameId == "cricket" }
}

struct OutcomeEntry: Decodable, Identifiable {
  let id: String
  let name: String
  let outcome: String
}

struct MatchResult: Decodable {
  let gameId: String
  let gameName: String
  let date: String
  let mode: String
  let players: [OutcomeEntry]
  let teams: [OutcomeEntry]
}

struct Ranking: Decodable {
  let stats: [Statistic]
  let teamStats: [Statistic]
}

struct Library: Decodable {
  var partyDecks: [PartyDeck]?
  let results: [MatchResult]
  let byGame: [String: Ranking]
  let games: [Game]
  let players: [Player]
  let teams: [Team]
  var matches: [MatchRecord]
  let stats: [Statistic]
  let teamStats: [Statistic]
  var match: Match?
  var competitions: [Competition]?
  var friendGroups: [FriendGroup]?
  var playTables: [PlayTable]?

  static let empty = Library(
    results: [], byGame: [:], games: [], players: [], teams: [], matches: [], stats: [],
    teamStats: [], match: nil)

  func audience(for openMatch: String?) -> AudienceScore? {
    guard let match, match.id == openMatch,
      match.status == "in_progress" || match.status == "finished"
    else { return nil }
    return match.audience
  }

  var active: MatchRecord? {
    if let match, match.status == "in_progress",
      let current = matches.first(where: { $0.id == match.id })
    {
      return current
    }
    return matches.first { $0.status == "in_progress" }
  }

  // Only an already-linked device can propagate deletion of its last saved item.
  func maySendToCloud(linked: Bool) -> Bool {
    linked || !players.isEmpty || !teams.isEmpty || !matches.isEmpty
      || games.contains(where: \.favorite) || competitions?.isEmpty == false
  }
}

struct MigratedSettings: Decodable {
  let theme: String?
  let setups: [String: [String: String]]
  let orders: [String: [String]]?

  func apply(to defaults: UserDefaults) {
    if let theme, defaults.object(forKey: "theme") == nil {
      defaults.set(theme, forKey: "theme")
    }
    for (game, options) in setups where defaults.object(forKey: "setup." + game) == nil {
      if let order = orders?[game], defaults.object(forKey: "setupOrder." + game) == nil {
        defaults.set(order, forKey: "setupOrder." + game)
      }
      defaults.set(options, forKey: "setup." + game)
    }
  }
}

struct LibraryOverview: Decodable, Sendable {
  struct Latest: Decodable, Sendable {
    let name: String
    let updatedAt: String
  }
  let players: Int
  let teams: Int
  let matches: Int
  let favorites: Int
  let latest: Latest?
}

struct DiagnosticHit: Decodable, Equatable {
  let sector: Int
  let multiplier: Int
}

struct SuggestedGame: Decodable, Identifiable {
  let id: String
  let samples, minutes: Int
}

struct SeasonReport: Decodable {
  struct Row: Decodable, Identifiable {
    let id, name: String
    let rating, played, wins, seconds, run: Int
    let badges: [String]
  }
  let rows: [Row]
  let seconds, count, average: Int
}

struct ScoreTimeline: Decodable {
  struct Line: Decodable, Identifiable {
    let id, name: String
    let values: [Double]
  }
  struct Lead: Decodable {
    let turn: Int
    let name: String
  }
  let turns: [Int]
  let lines: [Line]
  let changes: [Lead]
  let marks: Bool
  let changeCount, seconds, average, samples: Int
  let remaining: Int?
}

struct NightRecap: Decodable {
  let count, seconds, comeback: Int
  let top: [String]
  let player: String
}

private struct ScorecardUpdate: Decodable {
  let match: Match
  let matches: [MatchRecord]?
  let competitions: [Competition]?
}

struct EngineReply: Decodable {
  fileprivate let base: Int?
  fileprivate let patch: ScorecardUpdate?
  var suggestions: [SuggestedGame]?
  var groups: [[String]]?
  var season: SeasonReport?
  var chart: ScoreTimeline?
  var recap: NightRecap?
  var lab: DartLabView?
  let overview: LibraryOverview?
  let history: HistoryPage?
  let savedId: String?
  let preview: String?
  let migration: MigratedSettings?
  let ok: Bool
  let error: String?
  var view: Library?
  let state: String?
  let export: String?
  let boardWrites: [[UInt8]]?
  let sound: String?
  let hits: [DiagnosticHit]?
  let button: Bool?
}

enum EngineFailure: Error {
  case unavailable
  case rejected(String)
  case invalid, storage
}

// Startup hands its JavaScriptCore context to one owner. Commands never run concurrently.
final class ScoringEngine {
  private let context: JSContext
  private let command: JSValue
  // Only this engine instance can reuse its last successful view. The token
  // never enters the saved library or the cloud file.
  private var lastView: Library?
  private var base = 0

  init(script: URL?) throws {
    guard let script, let context = JSContext() else { throw EngineFailure.unavailable }
    context.evaluateScript(try String(contentsOf: script, encoding: .utf8), withSourceURL: script)
    guard context.exception == nil, let command = context.objectForKeyedSubscript("scoretrackrr"),
      !command.isUndefined
    else { throw EngineFailure.unavailable }
    self.context = context
    self.command = command
  }

  func run(_ operation: String, _ parameters: [String: Any], lang: String) throws -> EngineReply {
    var request = parameters
    request["base"] = base
    request["op"] = operation
    request["lang"] = lang
    let data = try JSONSerialization.data(withJSONObject: request)
    context.exception = nil
    guard let result = command.call(withArguments: [String(decoding: data, as: UTF8.self)]),
      context.exception == nil, result.isString, let json = result.toString()
    else {
      throw EngineFailure.invalid
    }
    var reply = try JSONDecoder().decode(EngineReply.self, from: Data(json.utf8))
    guard reply.ok else { throw EngineFailure.rejected(reply.error ?? "") }
    if let patch = reply.patch {
      guard var updated = lastView, reply.base == base + 1 else { throw EngineFailure.invalid }
      updated.match = patch.match
      if let matches = patch.matches { updated.matches = matches }
      if let events = patch.competitions { updated.competitions = events }
      reply.view = updated
    }
    if let view = reply.view {
      lastView = view
      base = reply.base ?? 0
    }
    return reply
  }
}

struct LibraryFiles {
  let root: URL
  let legacy: URL
  static let local = LibraryFiles(
    root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Scoretrackrr", isDirectory: true),
    legacy: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
  )
  private var current: URL { root.appendingPathComponent("Library.json") }
  private var previous: URL { root.appendingPathComponent("Library.previous.json") }
  private let files = FileManager.default
  private let maxBytes = 24 * 1024 * 1024

  private var locations: [URL] {
    let names = [
      // During a 0.2.0 rotation the staged copy is newer than the backup.
      "scoretrackrr-recovery.json", "scoretrackrr-recovery.pending",
      "scoretrackrr-recovery.previous",
    ]
    return [current, previous] + names.map { legacy.appendingPathComponent($0) }
  }

  // fileExists also returns false for inaccessible paths and dangling links.
  // Only an absent file can safely be skipped when opening a library.
  static func exists(_ url: URL) throws -> Bool {
    do {
      _ = try FileManager.default.attributesOfItem(atPath: url.path)
      return true
    } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
      return false
    }
  }

  var canRestore: Bool {
    locations.filter { (try? Self.exists($0)) == true }.count > 1
  }

  struct Launch {
    let engine: ScoringEngine
    let state: String
    let library: Library
  }

  // Startup work includes validating every saved match and building the standings.
  // Transfer ownership only after the entire library is ready to publish.
  @concurrent
  func launch(script: URL?, lang: String, recovering: Bool = false, cloud: CloudDrive? = nil)
    async throws -> sending Launch
  {
    let engine = try ScoringEngine(script: script)
    let (original, result) = try open(using: engine, lang: lang, recovering: recovering)
    guard let state = result.state, var library = result.view else { throw EngineFailure.invalid }
    if recovering || needsMigration(state, original: original) {
      if let original, let migration = result.migration {
        let defaults = UserDefaults.standard
        Self.migratePreferences(original, defaults: defaults)
        migration.apply(to: defaults)
        if let choice = defaults.string(forKey: "language"), choice != lang,
          choice == "fr" || choice == "en"
        {
          guard let refreshed = try engine.run("view", [:], lang: choice).view
          else { throw EngineFailure.invalid }
          library = refreshed
        }
      }
      // Never publish a fallback or empty replacement as a local edit to a linked account.
      if try recovering || !Self.exists(current) {
        try await (cloud ?? CloudDrive(root: root)).prepareRecovery()
      }
      // Preferences only fill missing keys. Keep the legacy source active until
      // they have been applied so a failed promotion can be retried safely.
      try save(state, lastValid: nil, recovering: recovering)
    }
    return Launch(engine: engine, state: state, library: library)
  }

  static func read(_ url: URL, maxBytes: Int = 24 * 1024 * 1024) throws -> String {
    let data = try readBytes(url, maxBytes: maxBytes)
    guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
      throw EngineFailure.invalid
    }
    return text
  }

  static func readBytes(_ url: URL, maxBytes: Int = 24 * 1024 * 1024) throws -> Data {
    // Foundation can retain the size of the file that an atomic save replaced.
    var source = url
    source.removeAllCachedResourceValues()
    let metadata = try source.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard let size = metadata.fileSize, size >= 0, size <= maxBytes,
      metadata.isRegularFile == true, metadata.isSymbolicLink != true
    else { throw EngineFailure.invalid }
    let data = try Data(contentsOf: url)
    guard data.count == size else { throw EngineFailure.invalid }
    return data
  }

  func open(using engine: ScoringEngine, lang: String, recovering: Bool = false) throws
    -> (original: String?, result: EngineReply)
  {
    var found = false
    for url in locations {
      guard try Self.exists(url) else { continue }
      if !found {
        found = true
        // Only a user-requested recovery may skip an unreadable primary.
        if recovering { continue }
      }
      do {
        let text = try Self.read(url, maxBytes: maxBytes)
        return (text, try engine.run("init", ["state": text], lang: lang))
      } catch {
        if !recovering { throw error }
      }
    }
    if !found && !recovering { return (nil, try engine.run("init", [:], lang: lang)) }
    throw EngineFailure.invalid
  }

  static func migratePreferences(_ original: String, defaults: UserDefaults) {
    guard let old = try? JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any],
      old["version"] as? Int == 1
    else { return }
    if defaults.object(forKey: "language") == nil,
      let choice = old["language"] as? String, ["en", "fr"].contains(choice)
    {
      defaults.set(choice, forKey: "language")
    }
    if defaults.object(forKey: "sounds") == nil,
      let prefs = old["preferences"] as? [String: Any],
      let value = prefs["scoretrackrr.darts-sound"] as? String, let sound = Bool(value)
    {
      defaults.set(sound, forKey: "sounds")
    }
  }

  func save(_ text: String, lastValid: String?, recovering: Bool = false) throws {
    guard !text.isEmpty, text.utf8.count <= maxBytes else { throw EngineFailure.storage }
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    if recovering, try Self.exists(current) {
      let path = root.appendingPathComponent("Damaged-\(UUID().uuidString).json")
      try files.copyItem(at: current, to: path)
    }
    if let lastValid { try Data(lastValid.utf8).write(to: previous, options: .atomic) }
    try Data(text.utf8).write(to: current, options: .atomic)
  }

  func needsMigration(_ state: String, original: String?) -> Bool {
    !files.fileExists(atPath: current.path) || state != original
  }
}

struct DartLabView: Decodable {
  struct Ghost: Decodable, Identifiable {
    let id, name, date: String
    let leg, start, count: Int
    let cricket, points, doubleOut: Bool
  }
  struct Coach: Decodable, Identifiable {
    struct Target: Decodable {
      let sector, multiplier, attempts, missed, hits: Int
    }
    let id, name: String
    let targets: [Target]
  }
  struct Report: Decodable, Identifiable {
    let id, name: String
    let darts, misses, doubles, triples, bestVisit, bestFinish, finishes, attempts: Int
    let ppr, mpr: Double?
    let pprTrend, mprTrend: [Double]
    let distribution: [[Int]]
  }
  struct Practice: Decodable {
    let mode, game, status, target: String
    let source: String?
    let visits, visitCount: Int
    let cricketPoints: Bool
    let start, level: Int
    let doubleOut: Bool
    let darts, hits, score, opponent, used, goal: Int
    let waiting, bust: Bool
    let deadline: Double?
    let recent, reply, checkout: [String]
    let marks, opponentMarks: [Int]
    let distribution: [[Int]]
  }
  let reports: [Report]?
  let ghosts: [Ghost]?
  let coaches: [Coach]?
  let session: Practice?
  let data: String?
  let boardWrites: [[UInt8]]?
  let sound: String?
}
