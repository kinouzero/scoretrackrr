import Foundation

/// Opaque sRGB colors shared by profile frames, theme preferences and their cloud copies.
struct RGBColor: Equatable, Sendable {
  let red: Double
  let green: Double
  let blue: Double

  init(_ red: Double, _ green: Double, _ blue: Double) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  init?(hex: String) {
    guard hex.utf8.count == 7, hex.first == "#", hex.dropFirst().allSatisfy(\.isHexDigit),
      let value = Int(hex.dropFirst(), radix: 16)
    else { return nil }
    self.init(Double(value >> 16) / 255, Double(value >> 8 & 255) / 255, Double(value & 255) / 255)
  }

  var hex: String {
    func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", byte(red), byte(green), byte(blue))
  }

  var luminance: Double {
    func linear(_ value: Double) -> Double {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  func mixed(with other: RGBColor, amount: Double) -> RGBColor {
    RGBColor(
      red + (other.red - red) * amount, green + (other.green - green) * amount,
      blue + (other.blue - blue) * amount)
  }

  // Keep the original shade if legible. Otherwise adjust only as far as necessary.
  func readable(dark: Bool) -> RGBColor {
    func legible(_ color: RGBColor) -> Bool {
      dark ? color.luminance >= 0.50 : color.luminance <= 0.115
    }
    if legible(self) { return self }
    let endpoint = dark ? RGBColor(1, 1, 1) : RGBColor(0, 0, 0)
    var low = 0.0
    var high = 1.0
    for _ in 0..<10 {
      let mid = (low + high) / 2
      if legible(mixed(with: endpoint, amount: mid)) { high = mid } else { low = mid }
    }
    return mixed(with: endpoint, amount: high)
  }

  // Pick a random starting hue once per form. Space teams apart around the color wheel.
  static func profile(hue: Double = .random(in: 0..<1), index: Int = 0) -> String {
    let h = (hue + Double(index) * 0.381966).truncatingRemainder(dividingBy: 1)
    func channel(_ offset: Double) -> Double {
      let x = (h * 6 + offset).truncatingRemainder(dividingBy: 6)
      return 0.86 * (1 - 0.78 * max(0, min(1, x, 4 - x)))
    }
    return RGBColor(channel(5), channel(3), channel(1)).hex
  }
}
