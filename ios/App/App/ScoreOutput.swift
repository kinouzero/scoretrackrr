import Foundation

@MainActor
final class ScoreOutput {
  weak var board: GranBoard?
  weak var store: ScoreStore?
  private var live: AnyObject?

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
    guard let result = store.run("remote", command.parameters) else { return false }
    DartsSound.shared.play(
      result.sound, audienceSound: result.audienceSound, turnChanged: result.turnChanged == true, game: match.gameId)
    return true
  }

  func publish(store: ScoreStore) {
    self.store = store
    let prefs = UserDefaults.standard
    let activity = prefs.bool(forKey: "liveScores")
    store.publishExternalScore()
    if #available(iOS 16.2, *) {
      let controller = live as? LiveScoreController ?? LiveScoreController()
      live = controller
      let snapshot = activity ? store.currentMatchForDisplay()?.remoteMatch(controls: false) : nil
      controller.publish(snapshot, foreground: store.foreground) { [weak store] in
        store?.problem = $0
      }
    }
  }
}
