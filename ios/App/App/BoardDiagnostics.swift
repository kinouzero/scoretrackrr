import CoreBluetooth
import SwiftUI

struct BoardDiagnostics: View {
  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Environment(\.dismiss) private var dismiss
  @AppStorage("sounds") private var sounds = true
  @AppStorage("silentMode") private var silent = false
  @AppStorage("packVolume") private var volume = 1.0
  private var canPreview: Bool { (sounds && !silent && volume > 0) || (connected && board.supportsLights) }
  @State private var tested = Set<Int>()
  @State private var hits = 0
  @State private var presses = 0
  @State private var last = "—"
  @State private var failed = false
  @State private var session = UUID().uuidString

  private var ownsBoard: Bool { board.matchID == session }
  private var status: GranBoard.Status { ownsBoard ? board.status : .idle }
  private var connected: Bool { status == .connected }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          VStack(alignment: .leading, spacing: 12) {
            Label(
              connection,
              systemImage: connected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right"
            )
            .foregroundStyle(connected ? Color.positive : .ink).font(.headline)
            Button(action: toggle) {
              Label(
                status.controlsScoring ? L("Disconnect") : L("Connect via Bluetooth"),
                systemImage: status.controlsScoring
                  ? "xmark.circle" : "dot.radiowaves.left.and.right")
            }.buttonStyle(ActionStyle(primary: !status.controlsScoring))
          }.card()
          segments
          effects
          if failed {
            Label(L("Could not run the test. Try again."), systemImage: "exclamationmark.triangle")
              .foregroundStyle(Color.negative)
          }
        }.page()
      }
      .background(Color.canvas)
      .navigationTitle(L("GranBoard diagnostics"))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button(L("Done")) { dismiss() }
        }
      }
    }
    .onDisappear { stop() }
    .onChange(of: store.library.active?.id) { id in
      if id != nil {
        stop()
        dismiss()
      }
    }
  }

  private var connection: String {
    if ownsBoard {
      switch board.bluetoothState {
      case .poweredOff: return L("Turn on Bluetooth to connect.")
      case .unauthorized: return L("Allow Bluetooth access in Settings.")
      case .unsupported: return L("Bluetooth is unavailable.")
      default: break
      }
    }
    switch status {
    case .searching: return L("Looking for your board…")
    case .connected: return L("Board connected")
    case .reconnecting: return L("Reconnecting…")
    case .failed: return L("Check Bluetooth, permissions and the board, then tap to retry.")
    case .idle, .finishing: return L("Board disconnected")
    }
  }

  private var segments: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(L("Last input")).font(.headline)
        Spacer()
        Text(last).font(.title2.bold()).foregroundStyle(Color.ocean)
      }
      HStack {
        Label("\(hits)", systemImage: "target")
          .accessibilityLabel(L("Hits") + " \(hits)")
        Spacer()
        Label(L("Button") + " · \(presses)", systemImage: "button.programmable")
      }.monospacedDigit()
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 6)], spacing: 6) {
        ForEach(Array(1...20) + [25], id: \.self) { sector in
          let hit = tested.contains(sector)
          Text(sector == 25 ? "Bull" : String(sector))
            .font(.subheadline.bold()).minimumScaleFactor(0.65).lineLimit(1)
            .foregroundStyle(hit ? Color.onOcean : Color.ink)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(hit ? Color.positive : .mist, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityValue(hit ? L("Detected") : L("Untested"))
        }
      }
      Button {
        tested.removeAll()
        hits = 0
        presses = 0
        last = "—"
      } label: {
        Label(L("Reset"), systemImage: "arrow.counterclockwise")
      }
      .buttonStyle(ActionStyle(outline: true)).disabled(hits + presses == 0)
    }.card()
  }

  private var effects: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(L("LED ring")).font(.headline)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
        light("READY", L("Green"), .green)
        light("RED", L("Red"), .red)
        light("BLUE", L("Blue"), .blue)
        light("OFF", L("Off"), .clear)
      }.disabled(!connected || !board.supportsLights)
      if connected && !board.supportsLights {
        Text(L("The board does not report LED controls.")).helpText()
      }
      Button {
        run("TEST")
      } label: {
        Label(L("Preview a triple"), systemImage: "play")
      }.buttonStyle(ActionStyle(outline: true)).disabled(!canPreview)
      Button {
        run("WIN")
      } label: {
        Label(L("Preview a win"), systemImage: "trophy")
      }.buttonStyle(ActionStyle(outline: true)).disabled(!canPreview)
    }.card()
  }

  private func light(_ code: String, _ title: String, _ color: Color) -> some View {
    Button {
      run(code)
    } label: {
      HStack {
        if color == .clear {
          Image(systemName: "power")
        } else {
          Circle().fill(color).frame(width: 14, height: 14)
        }
        Text(title)
      }
    }.buttonStyle(ActionStyle())
  }

  private func run(_ frame: String) {
    do {
      let result = try store.diagnose(frame)
      failed = false
      for hit in result.hits ?? [] {
        hits += 1
        if hit.sector != 0 { tested.insert(hit.sector) }
        let prefix = hit.multiplier == 3 ? "T" : hit.multiplier == 2 ? "D" : ""
        last =
          hit.sector == 0 ? L("Miss") : prefix + (hit.sector == 25 ? "Bull" : String(hit.sector))
      }
      if result.button == true {
        presses += 1
        last = L("Button")
      }
      if ownsBoard {
        board.feedback(result)
      } else {
        DartsSound.shared.play(result.sound, audienceSound: result.audienceSound)
      }
    } catch { failed = true }
  }

  private func toggle() {
    if status.controlsScoring { return stop() }
    board.onFrame = { [weak store, weak board] frame in
      guard let store, let board, store.foreground,
        board.matchID == session, board.status == .connected
      else { return }
      run(frame)
    }
    board.toggle(session)
  }

  private func stop() {
    guard ownsBoard else { return }
    board.onFrame = nil
    board.stop()
  }
}
