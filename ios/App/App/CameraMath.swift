import Foundation
import JavaScriptCore

struct CameraPoint: Codable {
  let x: Double
  let y: Double
}

struct CameraReading: Decodable {
  struct Face: Decodable {
    let x: Double
    let y: Double
    let labelY: Double
    let value: Int
  }
  let dice: [Face]
  let corners: [CameraPoint]
  let pins: [CameraPoint]
  let distances: [Double]
  let invalid: Bool

  func choices(count: Int) -> [Int] {
    guard (1...6).contains(count), dice.count <= count else { return [] }
    return dice.map(\.value) + Array(repeating: 0, count: count - dice.count)
  }

  static func merged(_ faces: [Int], expected: Int, into values: [String: String]) -> [String:
    String]?
  {
    guard (1...6).contains(expected), faces.count == expected,
      faces.allSatisfy({ (1...6).contains($0) })
    else { return nil }
    // A reroll changes die positions. Keep the 421 throw count or Yams row, never old keep flags.
    var result = values.filter { $0.key == "category" || $0.key == "throws" }
    for (index, value) in faces.enumerated() { result["d" + String(index + 1)] = String(value) }
    return result
  }
}

// Owned by the serial video queue. No player, profile or game data is loaded into this context.
final class CameraAnalyzer {
  private let analyze: JSValue

  init(script: URL) throws {
    guard let context = JSContext() else { throw EngineFailure.unavailable }
    context.evaluateScript(try String(contentsOf: script, encoding: .utf8), withSourceURL: script)
    guard context.exception == nil,
      let analyze = context.evaluateScript("ScoretrackrrEngine.createCameraAnalyzer()"),
      !analyze.isUndefined, context.exception == nil
    else { throw EngineFailure.unavailable }
    self.analyze = analyze
  }

  func frame(_ bytes: Data, width: Int, height: Int, dice: Bool) throws -> CameraReading {
    try call([
      "mode": dice ? "dice" : "paper", "width": width, "height": height,
      "gray": bytes.base64EncodedString(),
    ])
  }

  func adjust(_ mode: String, corners: [CameraPoint], point: CameraPoint? = nil) throws
    -> CameraReading
  {
    var values: [String: Any] = ["mode": mode, "corners": corners.map { ["x": $0.x, "y": $0.y] }]
    if let point { values["point"] = ["x": point.x, "y": point.y] }
    return try call(values)
  }

  private func call(_ request: [String: Any]) throws -> CameraReading {
    let input = try JSONSerialization.data(withJSONObject: request)
    guard
      let text = analyze.call(withArguments: [String(decoding: input, as: UTF8.self)])?.toString()
    else { throw EngineFailure.invalid }
    return try JSONDecoder().decode(CameraReading.self, from: Data(text.utf8))
  }
}
