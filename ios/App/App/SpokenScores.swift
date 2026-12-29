import AVFoundation
import Speech
import SwiftUI

@MainActor
private final class ScoreDictation: ObservableObject {
  @Published private(set) var listening = false
  @Published private(set) var text = ""
  @Published var problem: String?
  private var engine: AVAudioEngine?
  private var recognition: SFSpeechRecognitionTask?
  private var timeout: Task<Void, Never>?
  private var sessionID: UUID?
  private var audioActive = false

  private func requestAccess() async -> Bool {
    let auth = await withCheckedContinuation { continuation in
      SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
    }
    guard auth == .authorized, sessionID != nil else { return false }
    if #available(iOS 17, *) { return await AVAudioApplication.requestRecordPermission() }
    return await withCheckedContinuation { continuation in
      AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
    }
  }

  func start(language: String) async {
    guard !listening else { return }
    text = ""
    problem = nil
    guard
      let recognizer = SFSpeechRecognizer(
        locale: Locale(identifier: language == "fr" ? "fr_FR" : "en_US")),
      recognizer.supportsOnDeviceRecognition
    else {
      problem = L("On-device speech recognition is unavailable for this language.")
      return
    }
    let id = UUID()
    sessionID = id
    listening = true
    let allowed = await requestAccess()
    guard sessionID == id else { return }
    guard allowed else {
      problem = L("Allow microphone and speech recognition access in iOS Settings.")
      stop()
      return
    }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement)
      audioActive = true
      try session.setActive(true)
      let audio = AVAudioEngine()
      let format = audio.inputNode.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0 else { throw EngineFailure.unavailable }
      let request = SFSpeechAudioBufferRecognitionRequest()
      request.requiresOnDeviceRecognition = true
      request.shouldReportPartialResults = true
      attach(request, to: audio.inputNode, format: format)
      engine = audio
      recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
        let transcript = result?.bestTranscription.formattedString
        let finished = result?.isFinal == true || error != nil
        Task { @MainActor in
          guard let self, self.sessionID == id else { return }
          if let transcript { self.text = transcript }
          if finished { self.stop() }
        }
      }
      audio.prepare()
      try audio.start()
      timeout = Task { [weak self] in
        try? await Task.sleep(for: .seconds(8))
        guard self?.sessionID == id else { return }
        self?.stop()
      }
    } catch {
      problem = L("Microphone unavailable. Try again.")
      stop()
    }
  }

  // Audio buffers arrive on the audio thread, outside the UI actor.
  nonisolated private func attach(
    _ request: SFSpeechAudioBufferRecognitionRequest,
    to node: AVAudioInputNode, format: AVAudioFormat
  ) {
    node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
      request.append(buffer)
    }
  }

  func stop() {
    guard listening else { return }
    sessionID = nil
    timeout?.cancel()
    timeout = nil
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    engine = nil
    recognition?.cancel()
    recognition = nil
    if audioActive {
      audioActive = false
      let session = AVAudioSession.sharedInstance()
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
      try? session.setCategory(.ambient, mode: .default)
    }
    listening = false
    if text.isEmpty, problem == nil { problem = L("No command heard. Try again.") }
  }
}

struct VoiceCommandSheet: View {
  let match: RemoteMatch
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @StateObject private var speech = ScoreDictation()

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let current = store.library.match, current.id == match.id,
            current.entryRevision == match.revision, store.scoreOutput.controlsAllowed(current)
          {
            Text(L("One command at a time, processed on this device. Review before confirming."))
              .helpText()
            if let rules = match.rules, rules.score {
              let name =
                match.players.first(where: { $0.active })?.name ?? match.players.first?.name ?? ""
              let value = String(max(rules.min, min(2, rules.max)))
              Text(L("Add") + " " + value + " " + L("points to") + " " + name).font(.headline)
            }
            if match.canUndo { Text(L("Undo last score")).font(.headline) }
            if match.rules?.next == true { Text(L("Next player")).font(.headline) }
            Button {
              if speech.listening {
                speech.stop()
              } else {
                Task { await speech.start(language: appLanguage) }
              }
            } label: {
              Label(
                speech.listening ? L("Stop listening") : L("Listen"),
                systemImage: speech.listening ? "stop.fill" : "mic.fill")
            }.buttonStyle(ScoreButton(primary: true))
            if let problem = speech.problem { Text(problem).foregroundStyle(.secondary) }
            if !speech.text.isEmpty {
              Text(speech.text).font(.title3.bold()).privacySensitive()
              if !speech.listening {
                if let command = SpokenCommand.parse(
                  speech.text, match: match, language: appLanguage)
                {
                  confirmation(command)
                } else {
                  Text(L("Command unavailable or ambiguous. Try again.")).helpText()
                }
              }
            }
          } else {
            Text(L("Close this sheet and check the current turn or unfinished entry."))
          }
        }.padding()
      }
      .navigationTitle(L("Voice command")).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
      }
    }
    .onAppear {
      store.listening = true
      store.scoreOutput.silence()
    }
    .onChange(of: phase) { value in if value == .background { speech.stop() } }
    .onDisappear {
      speech.stop()
      store.listening = false
    }
  }

  @ViewBuilder private func confirmation(_ command: RemoteAction) -> some View {
    switch command.action {
    case .next: Text(L("Unused darts will count as misses."))
    case .undo: Text(L("Undo the last score?"))
    case .score:
      let name = match.players.first(where: { $0.id == command.owner })?.name ?? match.title
      Text(name + " · " + String(command.points ?? 0)).font(.title2.bold())
    }
    Button {
      store.listening = false
      if store.scoreOutput.apply(command) {
        dismiss()
      } else {
        store.listening = true
        speech.problem = store.problem ?? L("Command unavailable or ambiguous. Try again.")
      }
    } label: {
      Label(L("Confirm"), systemImage: "checkmark")
    }.buttonStyle(ScoreButton(primary: true))
  }
}
