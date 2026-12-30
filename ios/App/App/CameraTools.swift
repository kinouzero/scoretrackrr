import AVFoundation
import CoreImage
import SwiftUI

private struct CameraFrame {
  let image: CGImage
  let reading: CameraReading
}

private final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  private let queue = DispatchQueue(label: "app.scoretrackrr.optics", qos: .userInitiated)
  private let renderer = CIContext(options: [.cacheIntermediates: false])
  private let capture = AVCaptureSession()
  private var last = 0.0
  private var readDice = false
  private var analyzer: CameraAnalyzer?
  private var deliver: (@MainActor (CameraFrame?) -> Void)?

  func start(dice: Bool, angle: CGFloat, show: @escaping @MainActor (CameraFrame?) -> Void) {
    queue.async {
      self.deliver = show
      self.readDice = dice
      do {
        if self.analyzer == nil {
          guard let url = Bundle.main.url(forResource: "scoretrackrr", withExtension: "js")
          else { throw EngineFailure.unavailable }
          self.analyzer = try CameraAnalyzer(script: url)
        }
        if self.capture.inputs.isEmpty {
          guard
            let device = AVCaptureDevice.default(
              .builtInWideAngleCamera, for: .video, position: .back)
          else { throw EngineFailure.unavailable }
          let input = try AVCaptureDeviceInput(device: device)
          let output = AVCaptureVideoDataOutput()
          output.alwaysDiscardsLateVideoFrames = true
          output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
          ]
          output.setSampleBufferDelegate(self, queue: self.queue)
          guard self.capture.canAddInput(input) else { throw EngineFailure.unavailable }
          if self.capture.canSetSessionPreset(.vga640x480) {
            self.capture.sessionPreset = .vga640x480
          }
          self.capture.addInput(input)
          guard self.capture.canAddOutput(output) else {
            self.capture.removeInput(input)
            throw EngineFailure.unavailable
          }
          self.capture.addOutput(output)
        }
        guard let link = self.capture.outputs.first?.connection(with: .video) else {
          throw EngineFailure.unavailable
        }
        if #available(iOS 17, *) {
          if link.isVideoRotationAngleSupported(angle) { link.videoRotationAngle = angle }
        } else if link.isVideoOrientationSupported {
          link.videoOrientation =
            angle == 0 ? .landscapeRight : angle == 180 ? .landscapeLeft : .portrait
        }
        if !self.capture.isRunning { self.capture.startRunning() }
        if !self.capture.isRunning { throw EngineFailure.unavailable }
      } catch {
        DispatchQueue.main.async { show(nil) }
      }
    }
  }

  func stop(discardReference: Bool) {
    queue.async {
      self.deliver = nil
      if self.capture.isRunning { self.capture.stopRunning() }
      if discardReference { self.analyzer = nil }
    }
  }

  func adjust(
    _ mode: String, on frame: CameraFrame, point: CameraPoint? = nil,
    show: @escaping @MainActor (CameraFrame?) -> Void
  ) {
    queue.async {
      let next = try? self.analyzer?.adjust(mode, corners: frame.reading.corners, point: point)
      DispatchQueue.main.async { show(next.map { CameraFrame(image: frame.image, reading: $0) }) }
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let now = ProcessInfo.processInfo.systemUptime
    guard now - last >= 0.16, let deliver, let analyzer,
      let source = CMSampleBufferGetImageBuffer(sample)
    else { return }
    last = now
    let image = CIImage(cvPixelBuffer: source)
    guard let photo = renderer.createCGImage(image, from: image.extent) else { return }
    let factor = 320.0 / Double(max(photo.width, photo.height))
    let width = Int(Double(photo.width) * factor)
    let height = Int(Double(photo.height) * factor)
    var gray = Data(count: width * height)
    let ok = gray.withUnsafeMutableBytes { raw -> Bool in
      guard
        let target = CGContext(
          data: raw.baseAddress, width: width, height: height,
          bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: 0)
      else { return false }
      target.draw(photo, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard ok, let reading = try? analyzer.frame(gray, width: width, height: height, dice: readDice)
    else {
      DispatchQueue.main.async { deliver(nil) }
      return
    }
    let frame = CameraFrame(image: photo, reading: reading)
    DispatchQueue.main.async { deliver(frame) }
  }
}

struct CameraTool: View {
  let count: Int
  var apply: ([Int]) -> Void = { _ in }
  @EnvironmentObject private var store: ScoreStore
  @State private var active = false
  @State private var confirmed: [Int]?

  var body: some View {
    let title = count == 0 ? L("Measure distances") : L("Scan dice")
    Button {
      active = true
    } label: {
      Label(title, systemImage: count == 0 ? "ruler" : "camera.viewfinder")
    }.buttonStyle(ScoreButton())
      .fullScreenCover(isPresented: $active, onDismiss: {
        // A selected Yams cell can open a sheet. Wait until the camera has dismissed.
        guard let faces = confirmed else { return }
        confirmed = nil
        apply(faces)
      }) {
        CameraScreen(count: count, title: title) { confirmed = $0 }.editor(store)
      }
  }
}

private struct CameraScreen: View {
  let count: Int
  let title: String
  let apply: ([Int]) -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var camera = CameraFeed()
  @State private var frame: CameraFrame?
  @State private var fixed = false
  @State private var busy = false
  @State private var problem: String?
  @State private var values: [Int] = []
  @State private var stream = UUID()

  private var measure: Bool { count == 0 }
  private var instructions: String {
    if !measure {
      return fixed
        ? L("Check every die. Tap a value to correct it.")
        : L("Separate the dice on a contrasting mat. Aim straight down in good light.")
    }
    if !fixed {
      return L(
        "Place a white A4 sheet flat near the balls. Keep the entire sheet in view from above.")
    }
    guard let state = frame?.reading, state.corners.count == 4 else {
      return L("Tap the four corners in order, starting with a short edge (21 cm).")
    }
    switch state.pins.count {
    case 0: return L("Tap the ground directly under the jack.")
    case 1: return L("Tap the ground under ball A.")
    case 2: return L("Tap the ground under ball B to compare.")
    default: return L("Approximate center distances. For close calls, use a physical tape measure.")
    }
  }

  var body: some View {
    NavigationStack {
      GeometryReader { area in
        let wide = area.size.width > 650 && area.size.width > area.size.height
        ScrollView {
          let layout =
            wide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(spacing: 14))
          layout {
            if let frame, problem == nil, phase == .active {
              viewfinder(frame).frame(
                maxWidth: wide ? area.size.width * 0.52 : .infinity,
                maxHeight: max(215, area.size.height * (wide ? 0.87 : 0.54)))
            }
            VStack(alignment: .leading, spacing: 12) {
              if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
              } else {
                Text(instructions).font(.subheadline)
                if let frame { controls(frame) } else { ProgressView() }
              }
              Text(L("Images stay in memory on this device and are never saved.")).font(.footnote)
                .foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.padding()
        }
      }
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button(L("Close")) { dismiss() } }
      }
    }
    .task(id: phase) {
      guard phase == .active else {
        if phase == .background || !fixed { clearSession() }
        return
      }
      guard !fixed else { return }
      guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
      else {
        unavailable()
        return
      }
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      guard !Task.isCancelled else { return }
      if granted {
        start()
      } else {
        problem = L("Allow camera access in Settings or use manual entry.")
      }
    }
    .onDisappear { clearSession() }
  }

  private func start() {
    fixed = false
    frame = nil
    problem = nil
    values = []
    let token = UUID()
    stream = token
    let angle: CGFloat =
      switch UIDevice.current.orientation {
      case .landscapeLeft: 0
      case .landscapeRight: 180
      default: 90
      }
    camera.start(dice: !measure, angle: angle) { result in
      guard stream == token else { return }
      guard let result else {
        unavailable()
        return
      }
      frame = result
    }
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(5))
      if stream == token && frame == nil { unavailable() }
    }
  }

  private func unavailable() {
    clearSession()
    problem = L("Camera unavailable. Close this tool to enter the score manually.")
  }

  private func clearSession() {
    stream = UUID()
    camera.stop(discardReference: true)
    frame = nil
    fixed = false
    busy = false
    values = []
  }

  private func adjust(_ command: String, _ snapshot: CameraFrame, at point: CameraPoint? = nil) {
    guard !busy else { return }
    busy = true
    let token = stream
    camera.adjust(command, on: snapshot, point: point) { result in
      guard stream == token else { return }
      busy = false
      guard fixed else { return }
      guard let result else {
        unavailable()
        return
      }
      frame = result
    }
  }

  private func viewfinder(_ frame: CameraFrame) -> some View {
    let state = frame.reading
    return Image(decorative: frame.image, scale: 1)
      .resizable().scaledToFit().overlay {
        GeometryReader { proxy in
          let size = proxy.size
          let corners = state.corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
          let pins = state.pins.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
          Canvas { context, _ in
            var lines = Path()
            lines.addLines(corners)
            if corners.count == 4 { lines.closeSubpath() }
            for p in pins.dropFirst() {
              lines.move(to: pins[0])
              lines.addLine(to: p)
            }
            context.stroke(lines, with: .color(.black), lineWidth: 5)
            context.stroke(lines, with: .color(.mint), lineWidth: 3)
          }
          ForEach(corners.indices, id: \.self) { i in marker(String(i + 1), at: corners[i]) }
          ForEach(pins.indices, id: \.self) { i in marker(["◎", "A", "B"][i], at: pins[i]) }
          if !measure && state.dice.count <= count {
            ForEach(state.dice.indices, id: \.self) { i in
              let face = state.dice[i]
              marker(
                String(i + 1), at: CGPoint(x: face.x * size.width, y: face.labelY * size.height))
            }
          }
        }
      }.contentShape(Rectangle())
      .overlay {
        if measure && fixed {
          GeometryReader { view in
            Color.clear.contentShape(Rectangle()).onTapGesture { p in
              guard state.pins.count < 3 else { return }
              adjust(
                "tap", frame, at: CameraPoint(x: p.x / view.size.width, y: p.y / view.size.height))
            }
          }
        }
      }
  }

  private func marker(_ label: String, at point: CGPoint) -> some View {
    Text(label).font(.caption.bold()).foregroundStyle(.white).frame(width: 23, height: 23)
      .background(.black.opacity(0.84), in: Circle()).overlay(Circle().stroke(.mint, lineWidth: 2))
      .position(point)
  }

  @ViewBuilder private func controls(_ frame: CameraFrame) -> some View {
    let state = frame.reading
    if measure {
      if state.invalid {
        Text(L("Invalid reference. Recalibrate with the whole sheet in view.")).foregroundStyle(
          .orange)
      }
      if state.corners.count != 4 && !fixed {
        Text(L("Sheet not detected. Freeze to mark its corners.")).font(.footnote)
      }
      if !state.distances.isEmpty {
        Text(
          state.distances.enumerated().map { index, d in
            (index == 0 ? "A" : "B") + " ≈ " + d.formatted(.number.precision(.fractionLength(1)))
              + " cm"
          }.joined(separator: "   ·   ")
        ).font(.title2.bold().monospacedDigit())
      }
    } else {
      Text(L("Dice detected") + " · \(state.dice.count)/\(count)").font(.headline)
      if fixed && !values.isEmpty {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 79))]) {
          ForEach(values.indices, id: \.self) { i in
            Menu {
              ForEach(1...6, id: \.self) { number in Button(String(number)) { values[i] = number } }
            } label: {
              Text("#\(i+1) · " + (values[i] == 0 ? "?" : String(values[i]))).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44).background(Color.paper, in: Capsule())
            }
          }
        }
        Button {
          apply(values)
          dismiss()
        } label: {
          Label(L("Use dice"), systemImage: "checkmark")
        }
        .buttonStyle(ScoreButton(primary: true)).disabled(values.contains(0))
      }
    }
    if fixed {
      if measure {
        Button {
          adjust("manual", frame)
        } label: {
          Label(L("Mark A4 corners"), systemImage: "square.dashed")
        }
        .buttonStyle(ScoreButton()).disabled(busy)
        if !state.pins.isEmpty {
          Button {
            adjust("reset", frame)
          } label: {
            Label(L("Clear markers"), systemImage: "eraser")
          }.buttonStyle(ScoreButton()).disabled(busy)
        }
      }
      Button {
        start()
      } label: {
        Label(measure ? L("Resume tracking") : L("Scan again"), systemImage: "arrow.clockwise")
      }.buttonStyle(ScoreButton()).disabled(busy)
    } else {
      Button {
        stream = UUID()
        camera.stop(discardReference: false)
        self.frame = frame
        fixed = true
        if !measure { values = state.choices(count: count) }
      } label: {
        Label(measure ? L("Freeze view") : L("Check dice"), systemImage: "camera")
      }
      .buttonStyle(ScoreButton(primary: true)).disabled(!measure && state.dice.count > count)
    }
  }
}
