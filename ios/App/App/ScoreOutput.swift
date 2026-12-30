import AVFoundation
import Foundation

@MainActor
final class ScoreOutput {
  weak var board: GranBoard?
  weak var store: ScoreStore?
  private var synthesizer: AVSpeechSynthesizer?
  private var voiceLanguage: String?
  private var catalog: Task<AnnouncementVoices, Never>?
  private var pendingSpeech: Task<Void, Never>?
  private var pendingLines = [String]()
  private lazy var reactions = AnnouncementReactions()

  private var repliesEnabled: Bool {
    UserDefaults.standard.object(forKey: "announcementReplies") as? Bool ?? true
  }
  private var live: AnyObject?
  private var previous: Match?

  // Voice enumeration can take longer than a frame. Keep it off the scoring path.
  @discardableResult
  func loadVoices(for language: String, refresh: Bool = false) -> Task<AnnouncementVoices, Never> {
    if !refresh, let catalog, voiceLanguage == language { return catalog }
    if voiceLanguage != language { silence() }
    voiceLanguage = language
    let task = Task.detached { Announcer.voices(for: language) }
    catalog = task
    return task
  }

  func silence() {
    pendingSpeech?.cancel()
    pendingSpeech = nil
    pendingLines.removeAll()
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
    guard let result = store.run("remote", command.parameters) else { return false }
    DartsSound.shared.play(result.sound, audienceSound: result.audienceSound)
    return true
  }

  func publish(store: ScoreStore, operation: String = "") {
    self.store = store
    let prefs = UserDefaults.standard
    let external = store.foreground && prefs.bool(forKey: "externalScores")
    let activity = prefs.bool(forKey: "liveScores")
    let announcements = prefs.bool(forKey: "spokenScores")
    if !store.foreground {
      catalog = nil
    } else if announcements {
      loadVoices(for: appLanguage)
    }
    let current = store.library.match
    let previousMatch = previous
    previous = current
    if !announcements || !store.foreground
      || ["pause", "cancel", "deleteMatch"].contains(operation)
    {
      silence()
    }
    if announcements, store.foreground, !store.listening,
      let match = current, match.suspense != true,
      ["score", "correct", "board", "undo", "create", "resume", "rematch", "remote", "handoff"]
        .contains(operation),
      match.revision != previousMatch?.revision || match.id != previousMatch?.id
    {
      announce(match, after: previousMatch, operation: operation)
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

  private func announce(_ match: Match, after previous: Match?, operation: String) {
    guard match.status == "in_progress" || match.status == "finished" else { return }
    let parts = Announcer.lines(for: match, after: previous, operation: operation)
    let message = reactions.message(
      parts, event: .newScore(match, after: previous, operation: operation),
      style: Announcer.style(), language: appLanguage, enabled: repliesEnabled)
    guard !message.isEmpty else { return }
    // A quick press on the board should not cut off the just-completed visit.
    let handoff =
      previous?.id == match.id && previous?.pendingOwner != nil && match.pendingOwner == nil
      && previous?.draftRevision == match.draftRevision
    speak(message, enqueue: handoff)
  }

  func previewAnnouncement() {
    let message = reactions.preview(
      style: Announcer.style(), language: appLanguage, enabled: repliesEnabled,
      voice: Announcer.selection(appLanguage))
    speak(message)
  }

  private func speak(_ text: String, enqueue: Bool = false) {
    if !enqueue { silence() }
    let language = appLanguage
    let voices = loadVoices(for: language)
    pendingLines.append(text)
    guard pendingSpeech == nil else { return }
    // A board handoff can arrive while the first voice lookup is still in flight.
    pendingSpeech = Task {
      let available = await voices.value
      guard !Task.isCancelled else { return }
      defer {
        pendingSpeech = nil
        pendingLines.removeAll()
      }
      guard language == appLanguage else { return }
      for line in pendingLines {
        guard let speech = Announcer.utterance(line, language: language, voices: available)
        else { continue }
        let voice = synthesizer ?? AVSpeechSynthesizer()
        synthesizer = voice
        voice.usesApplicationAudioSession = false
        voice.speak(speech)
      }
    }
  }
}
