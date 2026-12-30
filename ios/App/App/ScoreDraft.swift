import Foundation

// These are local input values, never submitted to the engine or included in iCloud.
struct ScoreDraft: Equatable {
  let action: String
  let values: [String: String]
}

extension ScoreAction {
  // Quick entry is an explicit hit. Never reuse the previous sector or a manual draft.
  func quickDart(sector: String, multiplier: String) -> [String: String]? {
    let values = ["sector": sector, "multiplier": multiplier]
    guard id == "dart", isReady(values) else { return nil }
    return values
  }

  // A collective sheet uses p0, p1, ... or p0_field, p1_field, ... in playing order.
  func scoreFields(excluding collapsed: Set<Int>) -> [String] {
    fields.compactMap { field in
      guard field.type == "number", field.id.first == "p",
        let player = Int(field.id.dropFirst().prefix(while: { $0 != "_" })),
        !collapsed.contains(player)
      else { return nil }
      return field.id
    }
  }
}

struct ScoreDrafts {
  private let defaults: UserDefaults
  private let key = "scoreDrafts.v1"

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  private struct Record: Codable {
    let matchID: String
    let gameID: String
    let revision: String
    let action: String
    let values: [String: String]

    func belongs(to match: Match) -> Bool {
      matchID == match.id && gameID == match.gameId && revision == match.draftRevision
    }
  }

  private var records: [String: Data] {
    defaults.dictionary(forKey: key) as? [String: Data] ?? [:]
  }

  private func record(_ id: String) -> Record? {
    guard let data = records[id] else { return nil }
    return try? JSONDecoder().decode(Record.self, from: data)
  }

  private func write(_ value: Record?, for id: String) {
    var all = records
    if let value {
      all[id] = try? JSONEncoder().encode(value)
    } else {
      guard all.removeValue(forKey: id) != nil else { return }
    }
    if all.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(all, forKey: key) }
  }

  func prune(_ library: Library) {
    let all = records
    guard !all.isEmpty else { return }
    let valid = Set(
      library.matches.lazy.filter { ["in_progress", "paused"].contains($0.status) }.map(\.id))
    let kept = all.filter { valid.contains($0.key) }
    if kept.count != all.count { defaults.set(kept, forKey: key) }
  }

  func contains(_ id: String) -> Bool { records[id] != nil }
  func discard(_ id: String) { write(nil, for: id) }

  private func hasInput(_ values: [String: String], action: String) -> Bool {
    guard action == "visit" else { return !values.isEmpty }
    return values.contains { key, value in
      switch key {
      case "total": return !value.isEmpty
      case "checkout": return value != "false"
      default: return true
      }
    }
  }

  func save(_ draft: ScoreDraft, for match: Match) {
    guard match.status == "in_progress", match.actions.contains(where: { $0.id == draft.action })
    else { return }
    let allowed = Set(match.actions.flatMap { $0.fields.map(\.id) })
    let values = draft.values.filter { allowed.contains($0.key) && $0.value.utf8.count <= 1024 }
    guard hasInput(values, action: draft.action) else { return discard(match.id) }
    write(
      Record(
        matchID: match.id, gameID: match.gameId, revision: match.draftRevision,
        action: draft.action, values: values), for: match.id)
  }

  func load(_ match: Match) -> ScoreDraft? {
    guard match.status == "in_progress" else { return nil }
    guard let saved = record(match.id), saved.belongs(to: match),
      hasInput(saved.values, action: saved.action),
      match.actions.contains(where: { $0.id == saved.action })
    else {
      discard(match.id)
      return nil
    }
    return ScoreDraft(action: saved.action, values: saved.values)
  }

  // The draft revision survives pauses, including an automatic pause when another game starts.
  func reconcile(_ match: Match) {
    guard let saved = record(match.id) else { return }
    if !saved.belongs(to: match) || !["in_progress", "paused"].contains(match.status) {
      discard(match.id)
    }
  }
}
