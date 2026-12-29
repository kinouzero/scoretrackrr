import AVFoundation
import Foundation

@MainActor
final class ScoreOutput {
  weak var board: GranBoard?
  weak var store: ScoreStore?
  private var synthesizer: AVSpeechSynthesizer?
  private var live: AnyObject?
  private var previous: Match?

  func silence() {
    synthesizer?.stopSpeaking(at: .immediate)
  }

  func controlsAllowed(_ match: Match) -> Bool {
    guard let store, store.openMatch == match.id, !store.editing, store.transfer == nil,
      store.draft(for: match) == nil
    else { return false }
    if board?.matchID == match.id && board?.status.controlsScoring == true { return false }
    return match.status == "in_progress"
  }

  @discardableResult
  func apply(_ command: RemoteAction) -> Bool {
    guard let store, let match = store.library.match, controlsAllowed(match),
      match.remoteMatch(controls: true).accepts(command)
    else { return false }
    return store.run("remote", command.parameters) != nil
  }

  func publish(store: ScoreStore, operation: String = "") {
    self.store = store
    let prefs = UserDefaults.standard
    let external = store.foreground && prefs.bool(forKey: "externalScores")
    let activity = prefs.bool(forKey: "liveScores")
    let announcements = prefs.bool(forKey: "spokenScores")
    let current = store.library.match
    let previousMatch = previous
    previous = current
    if !announcements || !store.foreground { silence() }
    if announcements, store.foreground, !store.listening,
      let match = current,
      ["score", "correct", "board", "undo", "create", "resume", "rematch", "remote", "handoff"]
        .contains(operation),
      match.revision != previousMatch?.revision || match.id != previousMatch?.id
    {
      announce(match, after: previousMatch, undo: operation == "undo")
    }
    let display = external ? store.library.audience(for: store.openMatch) : nil
    if ExternalScore.shared.match != display { ExternalScore.shared.match = display }
    if #available(iOS 16.2, *) {
      let controller = live as? LiveScoreController ?? LiveScoreController()
      live = controller
      let snapshot = activity ? store.currentMatchForDisplay()?.remoteMatch(controls: false) : nil
      controller.publish(snapshot, foreground: store.foreground) { [weak store] in
        store?.problem = $0
      }
    }
  }

  private func announce(_ match: Match, after previous: Match?, undo: Bool) {
    guard match.status == "in_progress" || match.status == "finished" else { return }
    let same = previous?.id == match.id
    var parts: [String] = undo ? [L("Score undone")] : []
    let changed = match.players.filter { player in
      same && previous?.players.first(where: { $0.id == player.id })?.score != player.score
    }
    if !changed.isEmpty {
      let suffix = match.gameId == "darts" ? " " + L("points remaining") : ""
      parts.append(changed.map { $0.name + " " + $0.score + suffix }.joined(separator: ", "))
    }
    if match.status == "finished" {
      let winners = match.players.filter(\.winner).map(\.name)
      parts.append(
        winners.isEmpty ? L("Tie") : L("Victory") + " " + winners.joined(separator: ", "))
    } else if match.pendingOwner == nil, let active = match.players.first(where: \.active) {
      let thrower = active.member ?? active.name
      if !same || previous?.players.first(where: \.active)?.id != active.id
        || previous?.players.first(where: \.active)?.member != active.member
        || previous?.pendingOwner != nil
      {
        parts.append(L("Next player") + " " + thrower)
      }
      if match.gameId == "darts", let route = match.checkouts.first {
        let words = route.map { code -> String in
          if code == "DB" || code == "D25" { return L("Double bull") }
          if code == "SB" || code == "B" || code == "25" { return "Bull" }
          guard let first = code.first, ["S", "D", "T"].contains(first),
            Int(code.dropFirst()) != nil
          else { return code }
          let prefix = first == "D" ? L("Double") : first == "T" ? L("Triple") : ""
          return prefix + " " + code.dropFirst()
        }
        parts.append(L("Suggested checkout") + " " + words.joined(separator: ", "))
      }
    }
    guard !parts.isEmpty else { return }
    silence()
    let speech = AVSpeechUtterance(string: parts.joined(separator: ". "))
    speech.voice = AVSpeechSynthesisVoice(language: appLanguage == "fr" ? "fr-FR" : "en-US")
    let voice = synthesizer ?? AVSpeechSynthesizer()
    synthesizer = voice
    voice.usesApplicationAudioSession = false
    voice.speak(speech)
  }
}
