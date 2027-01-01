import Foundation
import JavaScriptCore

struct GameListing: Decodable, Identifiable {
  let id: String
  let name: String
  let kind: String
  let description: String
  let favorite: Bool
  var matchGame: Game?
}

struct NamedSetup: Codable, Equatable, Identifiable, Sendable {
  let name: String
  let options: [String: String]
  let order: [String]
  var id: String { name }

  static let limit = 20

  static func read(_ gameID: String, defaults: UserDefaults = .standard) -> [NamedSetup] {
    guard let data = defaults.data(forKey: "namedSetups." + gameID),
      let saved = try? JSONDecoder().decode([NamedSetup].self, from: data)
    else { return [] }
    var seen = Set<String>()
    return saved.prefix(limit).filter {
      (1...40).contains($0.name.count)
        && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && seen.insert($0.name.lowercased()).inserted
    }
  }

  static func write(_ presets: [NamedSetup], for gameID: String, defaults: UserDefaults = .standard) {
    let key = "namedSetups." + gameID
    if presets.isEmpty {
      defaults.removeObject(forKey: key)
    } else if let data = try? JSONEncoder().encode(Array(presets.prefix(limit))) {
      defaults.set(data, forKey: key)
    }
  }

  func replacingPlayer(_ source: String, with keep: String) -> Self {
    guard options["teams"] != "true", order.contains(source) else { return self }
    var seen = Set<String>()
    let next = order.map { $0 == source ? keep : $0 }.filter { seen.insert($0).inserted }
    return Self(name: name, options: options, order: next)
  }
}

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
  var quickParticipants: String?
  var quickSettings: String?

  var listing: GameListing {
    GameListing(
      id: id, name: name, kind: kind, description: description, favorite: favorite, matchGame: self)
  }

  func quickStart(
    in library: Library, defaults: UserDefaults = .standard, preset: NamedSetup? = nil
  ) -> [String: Any]? {
    if let config = preset?.options ?? (defaults.dictionary(forKey: "setup." + id) as? [String: String]),
      let members = preset?.order ?? defaults.stringArray(forKey: "setupOrder." + id)
    {
      let grouped = teams == "only" || (teams == "optional" && config["teams"] == "true")
      let available = Set(library.players.map(\.id))
      let chosen = Set(members)
      let groups = grouped ? library.teams.filter { chosen.contains($0.id) } : []
      let people = grouped ? groups.flatMap(\.members) : members
      var values = restoredOptions(config)
      if id == "skull-king" && members.count == 2 { values["loot"] = "false" }
      if id == "times-up", let deckID = config["partyDeck"], !deckID.isEmpty {
        // A synced draw size can outgrow the private deck on this device.
        guard let deck = library.partyDecks?.first(where: { $0.id == deckID }),
          !deck.exceedsDrawLimit(values["cardCount"])
        else { return nil }
        values["partyDeck"] = deck.id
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
    return preset == nil ? quickId.map { ["repeatId": $0] } : nil
  }

  func quickNames(_ request: [String: Any], in library: Library) -> String {
    guard let members = request["members"] as? [String] else { return quickParticipants ?? "" }
    let names = Dictionary(
      uniqueKeysWithValues: request["teams"] as? Bool == true
        ? library.teams.map { ($0.id, $0.name) } : library.players.map { ($0.id, $0.name) })
    return members.compactMap { names[$0] }.joined(separator: " · ")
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

extension Array {
  func leftHandedRows(columns: Int) -> [Element] {
    guard columns > 1 else { return self }
    return stride(from: 0, to: count, by: columns).flatMap { start in
      self[start..<Swift.min(start + columns, count)].reversed()
    }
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

  mutating func seed(_ owner: String, teams: Bool) {
    if teams && otherMode.isEmpty { otherMode = [owner] }
    if !teams && members.isEmpty { members = [owner] }
  }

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
  var seriesId: String?
  var winnerNames: [String]?
  let rematchIssue: String?
  let playerNames: String
  let participants: String
  let tags: [String]
  let updatedAt: String
  let options: String
  var liveDeadline: Int64?

  var timestamp: Date? {
    (try? Date(updatedAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
      ?? (try? Date(updatedAt, strategy: .iso8601))
  }
}

// Filter first. Keep each rematch series together under its latest visible local day.
struct MatchDay: Identifiable {
  let id: Date
  var groups: [[MatchRecord]]

  static func sections(_ matches: [MatchRecord], calendar: Calendar = .current) -> [MatchDay] {
    var days = [MatchDay]()
    var positions = [Date: Int]()
    var series = [String: (day: Int, group: Int)]()
    for match in matches {
      if let key = match.seriesId, let position = series[key] {
        days[position.day].groups[position.group].append(match)
        continue
      }
      let day = match.timestamp.map { calendar.startOfDay(for: $0) } ?? .distantPast
      let index = positions[day] ?? days.count
      if index == days.count {
        positions[day] = index
        days.append(MatchDay(id: day, groups: []))
      }
      if let key = match.seriesId { series[key] = (index, days[index].groups.count) }
      days[index].groups.append([match])
    }
    return days
  }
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
  struct Pairing: Decodable {
    let name: String
    let count, played: Int
  }
  var rival, partner: Pairing?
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
  struct Vote: Decodable {
    struct Tally: Identifiable, Decodable {
      let id: String
      let count: Int
    }
    let count: Int
    let results: [Tally]
  }
  struct MatchDay: Decodable {
    struct Pairing: Decodable {
      let names: [String]
      let active: Bool
      let summary: String?
    }
    let round, day: Int
    let bye: String?
    let fixtures: [Pairing]
  }
  struct Standing: Decodable, Identifiable {
    let id, name, group: String
    let points, played, wins, rank: Int
  }
  struct Fixture: Decodable {
    struct Preset: Decodable {
      let gameId: String
      let values: [String: String]
    }
    var presets: [Preset]?
    let stage: String
    let ids, names, games: [String]
    var round: Int?
    var bye: String?
    var pairs: [[String]]?
    var vote: Vote?

    func preferredGame(in choices: [Game], selected: String, played: Int) -> Game? {
      if let choice = choices.first(where: { $0.id == selected }) { return choice }
      let allowed = Set(choices.map(\.id))
      let rotation = (presets ?? []).map(\.gameId).filter(allowed.contains)
      guard !rotation.isEmpty else { return choices.first }
      let id = rotation[played % rotation.count]
      return choices.first { $0.id == id }
    }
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
  var members: [String]?
  var schedule: [MatchDay]?
}

struct ScoreAction: Decodable, Identifiable {
  let id: String
  let label: String
  let fields: [Field]

  func selectedCategory(_ values: [String: String]) -> String? {
    values["category"] ?? fields.first(where: { $0.id == "category" })?.value
  }

  func selectCategory(_ id: String, in values: inout [String: String]) {
    if selectedCategory(values) != id { values["points"] = nil }
    values["category"] = id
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
  let rank: Int?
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
  let memberNames: [String]?
  let progress: Double?
  let grid: [Int?]?
  let detail: String?

  var resultPosition: Int { rank ?? (winner ? 1 : .max) }
  var rankedName: String { rank.map { "#\($0) \(name)" } ?? name }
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

  func exceedsDrawLimit(_ cardCount: String?) -> Bool {
    (Int(cardCount ?? "") ?? 40) > count
  }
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
    let memberNames: [String]?
    let role: Role
    let progress: Double?
    let marks: [Int]?
  }

  let title, round, headline, context, highlight: String
  let players: [Side]
  let deadline: Int64?
  let seconds: Int?
}

struct RematchSeries: Decodable {
  struct Side: Decodable {
    let name: String
    let wins: Int
  }
  let played, draws: Int
  let standings: [Side]
}

struct Match: Decodable, Identifiable {
  struct Highlights: Decodable {
    let seconds, entries: Int
  }
  var suspense: Bool?
  var lastScore: String?
  var highlights: Highlights?
  var series: RematchSeries?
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
  let latestIsScore: Bool
  let rematchIssue: String?
  let revision: String
  let entryRevision: String
  let draftRevision: String
  let celebration: String?
  let history: HistoryPage
  let bestCheckout: [String]?
  let checkouts: [[String]]
  let checkoutPage: Int
  let checkoutTotal: Int
  let dartsThrown: [String]
  let dartCorrections: [HistoryEntry]?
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

  var scoreRows: [Participant] {
    guard status == "finished" else { return players }
    return players.sorted { $0.resultPosition < $1.resultPosition }
  }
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
  var dartsPractice: GameListing?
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
      || games.contains(where: \.favorite) || dartsPractice?.favorite == true
      || competitions?.isEmpty == false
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
    let rank, rating, played, wins, seconds, run: Int
    let recentChanges: [Int]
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
  let updatedMatch: MatchRecord?
  let position: Int?
  let competitions: [Competition]?
}

struct MergePreview: Decodable {
  let matches, teams: Int
  let conflict, busy: Bool
  let competition: String?
}

struct PersonalReport: Decodable {
  struct Summary: Decodable {
    let played, wins, streak, best, games, favoriteCount: Int
    let favorite: String?
    var rate: Int { played > 0 ? Int((Double(wins) * 100 / Double(played)).rounded()) : 0 }
  }
  struct Annual: Decodable {
    let year: Int
    let summary: Summary
  }
  struct Challenge: Decodable {
    let kind: String
    let target, progress, days: Int
  }
  struct Dashboard: Decodable {
    let current, prior, overall: Summary
    let daily: Challenge
    let years: [Annual]
  }
  struct Debrief: Decodable {
    let previous: Summary
    let average, points: Int?
    let record, newStreak, win: Bool
    let streak: Int
  }
  let dashboard: Dashboard?
  let debrief: Debrief?
}

struct EngineReply: Decodable {
  fileprivate let base: Int?
  fileprivate let patch: ScorecardUpdate?
  var suggestions: [SuggestedGame]?
  var groups: [[String]]?
  var season: SeasonReport?
  var chart: ScoreTimeline?
  var personal: PersonalReport?
  var merge: MergePreview?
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
  var state: String?
  let statePatch: StatePatch?
  let export: String?
  let boardWrites: [[UInt8]]?
  let sound: String?
  let audienceSound: String?
  let turnChanged: Bool?
  let hits: [DiagnosticHit]?
  let button: Bool?
}

// Reuse spans from the last successful response. Only complete JSON snapshots
// reach LibraryFiles and iCloud, including after a cold launch or rollback.
struct StatePatch: Decodable {
  struct Span: Decodable {
    let text: String
    let start, end: Int
  }
  let spans: [Span]
  let tail: String
  let length: Int

  func apply(to previous: String) throws -> String {
    let source = previous as NSString
    var next = ""
    var cursor = 0
    for span in spans {
      guard span.start >= cursor, span.end > span.start, span.end <= source.length else {
        throw EngineFailure.invalid
      }
      next += span.text
      next += source.substring(with: NSRange(location: span.start, length: span.end - span.start))
      cursor = span.end
    }
    next += tail
    guard next.utf16.count == length else { throw EngineFailure.invalid }
    return next
  }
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
  private var lastState: String?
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
    request["compactMatches"] = true
    request["compactState"] = true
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
    if let delta = reply.statePatch {
      guard let lastState, reply.state == nil, reply.base == base + 1 else { throw EngineFailure.invalid }
      reply.state = try delta.apply(to: lastState)
    }
    if let patch = reply.patch {
      guard var updated = lastView, reply.base == base + 1 else { throw EngineFailure.invalid }
      updated.match = patch.match
      if let matches = patch.matches { updated.matches = matches }
      if let row = patch.updatedMatch {
        guard row.id == patch.match.id, let position = patch.position,
          updated.matches.indices.contains(position),
          let previous = updated.matches.firstIndex(where: { $0.id == row.id })
        else { throw EngineFailure.invalid }
        if previous == position {
          updated.matches[position] = row
        } else {
          updated.matches.remove(at: previous)
          updated.matches.insert(row, at: position)
        }
      }
      if let events = patch.competitions { updated.competitions = events }
      reply.view = updated
    }
    if let view = reply.view {
      if let state = reply.state { lastState = state }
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
  struct History: Decodable {
    struct Point: Decodable, Identifiable {
      let id, status: String
      let date: Double
      let darts, value: Int
    }
    let nextLevel: Int
    let records, metric: String
    let points: [Point]
  }
  struct Table: Decodable {
    struct Player: Decodable {
      let name: String
      let number, score, attempts: Int
      let winner, armed: Bool
    }
    let index, goal, round, rounds: Int
    let players: [Player]
  }
  struct Practice: Decodable {
    let audience: AudienceScore
    let table: Table?
    let progressive: Bool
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
  let history: History?
  let data: String?
  let boardWrites: [[UInt8]]?
  let sound: String?
  let audienceSound: String?
}
