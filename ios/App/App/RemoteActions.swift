import Foundation

// A spoken command is valid only for the turn where it was captured.
struct RemoteRules: Codable, Equatable {
  let score: Bool
  let owner: String
  let next: Bool
  let min: Int
  let max: Int
}

struct RemoteAction: Equatable {
  enum Kind: String { case score, next, undo }
  let id: String
  let entryRevision: String
  let action: Kind
  var points: Int?
  var owner: String?

  var parameters: [String: Any] {
    var values: [String: Any] = [
      "id": id, "entryRevision": entryRevision, "action": action.rawValue,
    ]
    values["points"] = points
    values["owner"] = owner
    return values
  }
}

struct RemoteMatch: Equatable, Identifiable {
  struct Side: Equatable, Identifiable {
    let id: String
    let name: String
    let score: String
    let active: Bool
    var member: String?
  }
  let id: String
  let revision: String
  let title: String
  let players: [Side]
  let rules: RemoteRules?
  let canUndo: Bool
  let deadline: Date?
  let seconds: Int?
  var checkout: [String]?

  var liveScore: ScoreActivity.ContentState {
    ScoreActivity.ContentState(
      title: title, scores: players.map(\.score), turn: players.firstIndex(where: \.active),
      deadline: deadline, seconds: seconds)
  }

  func command(_ action: RemoteAction.Kind, points: Int? = nil, owner: String? = nil)
    -> RemoteAction?
  {
    var target = owner
    switch action {
    case .next: guard rules?.next == true, owner == nil, points == nil else { return nil }
    case .undo: guard canUndo, owner == nil, points == nil else { return nil }
    case .score:
      guard let rules, rules.score, let points, points >= rules.min, points <= rules.max else {
        return nil
      }
      switch rules.owner {
      case "required":
        guard let owner, players.contains(where: { $0.id == owner }) else { return nil }
      case "active":
        guard let active = players.first(where: { $0.active }), owner == nil || owner == active.id
        else { return nil }
        target = active.id
      case "none":
        guard owner == nil else { return nil }
      default: return nil
      }
    }
    return RemoteAction(
      id: id, entryRevision: revision, action: action, points: points, owner: target)
  }

  func accepts(_ input: RemoteAction) -> Bool {
    command(input.action, points: input.points, owner: input.owner) == input
  }
}

extension Match {
  func remoteMatch(controls: Bool) -> RemoteMatch {
    RemoteMatch(
      id: id, revision: entryRevision, title: name,
      players: players.map {
        .init(
          id: $0.id, name: $0.name, score: $0.score, active: $0.active && pendingOwner == nil,
          member: $0.member)
      },
      rules: controls ? remote : nil, canUndo: controls && canUndo,
      deadline: deadline.map { Date(timeIntervalSince1970: Double($0) / 1000) },
      seconds: seconds, checkout: pendingOwner == nil ? checkouts.first : nil)
  }
}

enum SpokenCommand {
  private static func clean(_ text: String) -> String {
    text.folding(
      options: [.diacriticInsensitive, .caseInsensitive],
      locale: Locale(identifier: "en_US_POSIX")
    )
    .replacingOccurrences(of: "’", with: "'")
    .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?")))
    .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  }

  static func parse(_ text: String, match: RemoteMatch, language: String) -> RemoteAction? {
    guard !text.isEmpty, text.utf8.count <= 512 else { return nil }
    let input = clean(text)
    let french = language == "fr"
    let undo =
      french
      ? ["annule", "annuler", "annule le dernier score", "annuler le dernier score"]
      : ["undo", "undo last score", "undo the last score"]
    if undo.contains(input) { return match.command(.undo) }
    if (french
      ? ["suivant", "joueur suivant", "equipe suivante"] : ["next", "next player", "next team"])
      .contains(input)
    {
      return match.command(.next)
    }

    var words = input.split(separator: " ").map(String.init)
    if let prefix = words.first, (french ? ["ajoute", "ajouter"] : ["add"]).contains(prefix) {
      words.removeFirst()
    }
    var owner: String?
    if let at = words.firstIndex(where: {
      (french ? ["a", "pour"] : ["to", "for"]).contains($0)
    }) {
      let name = words.dropFirst(at + 1).joined(separator: " ")
      let candidates = match.players.filter { clean($0.name) == name }
      guard !name.isEmpty, candidates.count == 1 else { return nil }
      owner = candidates[0].id
      words.removeSubrange(at...)
    }
    if words.last == "points" || words.last == "point" { words.removeLast() }
    guard !words.isEmpty else { return nil }
    let amount = words.joined(separator: " ")
    let points: Int
    // French “zéro” is already folded to “zero”, which fr_FR cannot parse.
    if amount == "zero" {
      points = 0
    } else if let value = Int(amount) {
      points = value
    } else {
      let numbers = NumberFormatter()
      numbers.locale = Locale(identifier: french ? "fr_FR" : "en_US")
      numbers.numberStyle = .spellOut
      guard let value = numbers.number(from: amount), let canonical = numbers.string(from: value),
        clean(canonical).replacingOccurrences(of: "-", with: " ")
          == amount.replacingOccurrences(of: "-", with: " ")
      else { return nil }
      points = value.intValue
    }
    return match.command(.score, points: points, owner: owner)
  }
}
